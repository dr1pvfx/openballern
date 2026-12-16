package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestWindowsObjectDirectoryRejected(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "objects")
	if f, err := openLocalFiles(dir, defaultFileLimit); err == nil || f != nil {
		t.Fatal("an explicitly requested Unix object store must fail closed")
	}
	if _, err := os.Stat(dir); !os.IsNotExist(err) {
		t.Fatal("unsupported object store touched the directory")
	}
}
