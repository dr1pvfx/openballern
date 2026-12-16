package main

import "errors"

// The optional object directory relies on POSIX mode checks, directory
// locking and directory fsync. Never silently fall back for an existing
// installation that explicitly requested -files.
func openLocalFiles(string, int64) (*privateFiles, error) {
	return nil, errors.New("-files requires a Unix server. For a new local Windows installation, omit -files to store attachments in SQLite")
}
