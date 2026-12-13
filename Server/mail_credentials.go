package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"

	"filippo.io/age"
)

type mailLogin struct {
	User     string `json:"user"`
	Password string `json:"password"`
}

// systemd unwraps only the service's hybrid identity. The separate mail
// envelope remains encrypted until the service authenticates its final chunk.
func loadMailLogin(dir string) (mailLogin, error) {
	var login mailLogin
	failed := errors.New("unable to open encrypted mail credentials")
	key, err := os.ReadFile(filepath.Join(dir, "mail.identity"))
	if err != nil {
		return login, failed
	}
	defer clear(key)
	identity, err := age.ParseHybridIdentity(strings.TrimSpace(string(key)))
	if err != nil {
		return login, failed
	}
	ciphertext, err := os.ReadFile(filepath.Join(dir, "mail.age"))
	if err != nil {
		return login, failed
	}
	reader, err := age.Decrypt(bytes.NewReader(ciphertext), identity)
	if err != nil {
		return login, failed
	}
	plain, err := io.ReadAll(io.LimitReader(reader, 8193))
	defer clear(plain)
	if err != nil || len(plain) > 8192 || json.Unmarshal(plain, &login) != nil ||
		normalizeEmail(login.User) == "" || login.Password == "" || strings.ContainsAny(login.Password, "\x00\r\n") {
		return mailLogin{}, failed
	}
	return login, nil
}
