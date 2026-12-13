package main

import (
	"bytes"
	"filippo.io/age"
	"os"
	"path/filepath"
	"testing"
)

func TestMailEnvelope(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("CREDENTIALS_DIRECTORY", dir)
	t.Setenv("SMTP_PASSWORD", "")
	t.Setenv("SMTP_USER", "")
	t.Setenv("APP_URL", "https://example.com")
	t.Setenv("OPENBALLERN_REQUIRE_MAIL", "1")
	t.Setenv("SMTP_FROM", "")
	id, err := age.GenerateHybridIdentity()
	if err != nil {
		t.Fatal(err)
	}
	write := func(file string, b []byte) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, file), b, 0600); err != nil {
			t.Fatal(err)
		}
	}
	reject := func() {
		t.Helper()
		if sender, err := mailFromEnv(); err == nil || sender != nil {
			t.Fatal("missing or invalid credentials accepted")
		}
	}
	reject()
	write("mail.identity", []byte(id.String()+"\n"))
	var buf bytes.Buffer
	w, err := age.Encrypt(&buf, id.Recipient())
	if err != nil {
		t.Fatal(err)
	}
	if _, err = w.Write([]byte(`{"user":"test@example.com","password":"dummy"}`)); err != nil {
		t.Fatal(err)
	}
	if err = w.Close(); err != nil {
		t.Fatal(err)
	}
	write("mail.age", buf.Bytes())
	if sender, err := mailFromEnv(); err != nil || sender == nil {
		t.Fatal("valid envelope rejected", err)
	}
	write("mail.age", buf.Bytes()[:buf.Len()-1])
	reject()
	write("mail.age", buf.Bytes())
	id, err = age.GenerateHybridIdentity()
	if err != nil {
		t.Fatal(err)
	}
	write("mail.identity", []byte(id.String()))
	reject()
	t.Setenv("CREDENTIALS_DIRECTORY", "")
	reject()
	t.Setenv("OPENBALLERN_REQUIRE_MAIL", "")
	t.Setenv("SMTP_PASSWORD", "plaintext")
	reject()
}
