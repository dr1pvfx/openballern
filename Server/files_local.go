//go:build !windows

package main

import (
	"context"
	"errors"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"syscall"
	"time"
)

// A directory belongs to a single database. Keep an exclusive writer lock
// across indexing, publication, quota accounting and garbage collection.
type localObjects struct {
	root *os.Root
	lock *os.File
}

func openLocalFiles(dir string, limit int64) (*privateFiles, error) {
	if dir == "" || limit < 1 {
		return nil, errors.New("set a private file directory and positive byte limit")
	}
	dir = filepath.Clean(dir)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	info, err := os.Lstat(dir)
	if err != nil {
		return nil, err
	}
	if !info.IsDir() || info.Mode().Perm()&0077 != 0 {
		return nil, errors.New("file directory must be private (0700) and cannot be a symlink")
	}
	root, err := os.OpenRoot(dir)
	if err != nil {
		return nil, err
	}
	lock, err := root.Open(".")
	if err != nil {
		root.Close()
		return nil, err
	}
	objects := &localObjects{root: root, lock: lock}
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		objects.Close()
		return nil, errors.New("cannot acquire exclusive file store lock")
	}
	if err = objects.directory("v1", true); err != nil {
		objects.Close()
		return nil, err
	}
	files := &privateFiles{objects: objects, limit: limit, orphans: make(map[string]time.Time)}
	err = files.recount()
	if err != nil {
		objects.Close()
		return nil, err
	}
	return files, nil
}

func (l *localObjects) Close() error {
	return errors.Join(l.root.Close(), l.lock.Close())
}

func (l *localObjects) syncDir(dir string) error {
	d, err := l.root.Open(dir)
	if err != nil {
		return err
	}
	defer d.Close()
	return d.Sync()
}

func (l *localObjects) directory(dir string, create bool) error {
	if create {
		if err := l.root.Mkdir(dir, 0700); err == nil {
			return l.syncDir(path.Dir(dir))
		} else if !errors.Is(err, fs.ErrExist) {
			return err
		}
	}
	info, err := l.root.Lstat(dir)
	if err != nil {
		return err
	}
	if !info.IsDir() || info.Mode().Perm()&0077 != 0 {
		return errObject
	}
	return nil
}

// Publish only fully synced objects. Linking rather than replacing an old
// name ensures that even a duplicate key cannot overwrite a backup source.
func (l *localObjects) Put(ctx context.Context, key string, data []byte) error {
	if !validObjectKey(key) || len(data) == 0 || len(data) > maxStoredBytes {
		return errObject
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	dir := path.Dir(key)
	if err := l.directory("v1", false); err != nil {
		return err
	}
	if err := l.directory(dir, true); err != nil {
		return err
	}
	tmp := path.Join(dir, ".upload-"+randomID(16))
	f, err := l.root.OpenFile(tmp, os.O_EXCL|os.O_CREATE|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	defer l.root.Remove(tmp)
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	if err = errors.Join(err, f.Close(), ctx.Err()); err != nil {
		return err
	}
	if err = l.root.Link(tmp, key); err != nil {
		return err
	}
	if err = l.syncDir(dir); err != nil {
		l.root.Remove(key)
		return err
	}
	return nil
}

func (l *localObjects) check(key string) error {
	if !validObjectKey(key) {
		return errObject
	}
	if err := l.directory("v1", false); err != nil {
		return err
	}
	if err := l.directory(path.Dir(key), false); err != nil {
		return err
	}
	info, err := l.root.Lstat(key)
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() || info.Mode().Perm()&0077 != 0 || info.Size() < 1 || info.Size() > maxStoredBytes {
		return errObject
	}
	return nil
}

func (l *localObjects) Get(ctx context.Context, key string) ([]byte, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if err := l.check(key); err != nil {
		return nil, err
	}
	f, err := l.root.Open(key)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, maxStoredBytes+1))
	if len(data) > maxStoredBytes {
		return nil, errObject
	}
	return data, err
}

func (l *localObjects) Delete(ctx context.Context, key string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if err := l.check(key); err != nil {
		return err
	}
	return l.root.Remove(key)
}

var objectDir = regexp.MustCompile(`^v1/[a-f0-9]{2}$`)
var unfinishedUpload = regexp.MustCompile(`^\.upload-[a-zA-Z0-9_-]{22}$`)

func (l *localObjects) Walk(ctx context.Context, visit func(string, int64) error) error {
	// Walk runs under the publication lock. An unfinished temporary name
	// can only be left over from an interrupted write.
	return fs.WalkDir(l.root.FS(), "v1", func(key string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if err = ctx.Err(); err != nil {
			return err
		}
		if d.IsDir() && (key == "v1" || objectDir.MatchString(key)) {
			return l.directory(key, false)
		}
		if d.Type().IsRegular() && unfinishedUpload.MatchString(d.Name()) && objectDir.MatchString(path.Dir(key)) {
			return l.root.Remove(key)
		}
		if err = l.check(key); err != nil {
			return err
		}
		info, err := d.Info()
		if err != nil {
			return err
		}
		return visit(key, info.Size())
	})
}
