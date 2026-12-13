package main

import (
	"cmp"
	"crypto/tls"
	"errors"
	"fmt"
	"net"
	"net/mail"
	"net/smtp"
	"net/url"
	"os"
	"strings"
	"time"
)

type codeSender func(address, action, token, code string) error

// Credentials never enter the process environment or command line.
func mailFromEnv() (codeSender, error) {
	dir := os.Getenv("CREDENTIALS_DIRECTORY")
	if os.Getenv("SMTP_USER") != "" || os.Getenv("SMTP_PASSWORD") != "" {
		return nil, errors.New("plaintext SMTP environment variables are unsupported")
	}
	if dir == "" {
		if os.Getenv("OPENBALLERN_REQUIRE_MAIL") == "1" {
			return nil, errors.New("missing systemd mail credentials")
		}
		return nil, nil
	}
	login, err := loadMailLogin(dir)
	if err != nil {
		return nil, err
	}
	return mailSender(login)
}

func mailSender(login mailLogin) (codeSender, error) {
	user, password := login.User, login.Password
	host := cmp.Or(os.Getenv("SMTP_HOST"), "mail.finn.wtf")
	port := cmp.Or(os.Getenv("SMTP_PORT"), "465")
	origin := strings.TrimRight(cmp.Or(os.Getenv("APP_URL"), "https://ballern.finn.wtf"), "/")
	u, err := url.Parse(origin)
	if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.Path != "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return nil, errors.New("APP_URL must be an HTTPS origin")
	}
	from, err := mail.ParseAddress(cmp.Or(os.Getenv("SMTP_FROM"), "openballern <"+user+">"))
	if user == "" || password == "" || err != nil || normalizeEmail(from.Address) == "" {
		return nil, errors.New("check the mail login and SMTP_FROM address")
	}
	return func(address, action, token, code string) error {
		if normalizeEmail(address) == "" {
			return errors.New("invalid recipient")
		}
		subject, body := authMessage(origin, action, token, code)
		msg := fmt.Sprintf("From: %s\r\nTo: %s\r\nDate: %s\r\nMessage-ID: <%s@%s>\r\nSubject: %s\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n%s\r\n",
			from.String(), address, time.Now().Format(time.RFC1123Z), randomID(16), u.Hostname(), subject, strings.ReplaceAll(body, "\n", "\r\n"))
		deadline := time.Now().Add(8 * time.Second)
		conn, err := net.DialTimeout("tcp", net.JoinHostPort(host, port), 5*time.Second)
		if err != nil {
			return err
		}
		defer conn.Close()
		if err = conn.SetDeadline(deadline); err != nil {
			return err
		}
		config := &tls.Config{ServerName: host, MinVersion: tls.VersionTLS12}
		if port == "465" {
			conn = tls.Client(conn, config)
		}
		c, err := smtp.NewClient(conn, host)
		if err != nil {
			return err
		}
		defer c.Close()
		if port != "465" {
			if err = c.StartTLS(config); err != nil {
				return err
			}
		}
		if err = c.Auth(smtp.PlainAuth("", user, password, host)); err != nil {
			return err
		}
		if err = c.Mail(from.Address); err != nil {
			return err
		}
		if err = c.Rcpt(address); err != nil {
			return err
		}
		data, err := c.Data()
		if err != nil {
			return err
		}
		if _, err = data.Write([]byte(msg)); err != nil {
			return err
		}
		if err = data.Close(); err != nil {
			return err
		}
		c.Quit()
		return nil
	}, nil
}

func authMessage(origin, action, token, code string) (string, string) {
	subject := "Verify your openballern email"
	text := "Confirm your new rider account within 24 hours.\n\n" + origin + "/verify#token=" + token + "\n\nOr enter this code where you signed up"
	switch action {
	case "link":
		text = "To add this email to your existing openballern account, enter this code in the app or browser where you signed in"
	case "reset":
		subject = "Reset your openballern password"
		text = "Choose a new password within one hour.\n\n" + origin + "/reset#token=" + token + "\n\nOr enter this code where you requested the reset"
	}
	return subject, text + " within 15 minutes.\n\n" + code + "\n\nIf you didn't request this, ignore this email. Never share your code."
}
