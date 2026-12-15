//go:build browsertest

package main

import (
	"os"
	"os/exec"
	"strings"
	"testing"
)

// Use a separate loopback listener and empty library for each suite. Never
// reuse an open game, its mail configuration, or a developer's rider data.
func TestCompanionBrowser(t *testing.T) {
	for _, suite := range []string{"website", "auth", "companion"} {
		t.Run(suite, func(t *testing.T) {
			site, err := os.OpenRoot("../Website")
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() { site.Close() })
			if suite == "companion" {
				t.Setenv("OPENBALLERN_ATLAS_DIRECTORY", t.TempDir())
				t.Setenv("OPENBALLERN_ATLAS_WRITER_SHA256", strings.Repeat("0", 64))
			}
			f := local(t, func(a *app) { a.site = site })
			cmd := exec.CommandContext(t.Context(), "node", "../scripts/"+suite+"-smoke.cjs", f.URL)
			if suite == "auth" {
				owner := f.member(t, "organizer")
				club := f.clubChange(t, owner, clubChange{Action: "create", Name: "Morning Ride"}, 200)
				invite := f.clubChange(t, owner, clubChange{Action: "share", ID: club.ID}, 200)
				cmd.Env = append(os.Environ(), "TEST_COMPANION_INVITE="+invite.Token)
			}
			cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
			if err := cmd.Run(); err != nil {
				t.Fatal(err)
			}
		})
	}
}
