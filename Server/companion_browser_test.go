//go:build browsertest

package main

import (
	"os"
	"os/exec"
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
			f := local(t, func(a *app) { a.site = site })
			cmd := exec.CommandContext(t.Context(), "node", "../scripts/"+suite+"-smoke.cjs", f.URL)
			cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
			if err := cmd.Run(); err != nil {
				t.Fatal(err)
			}
		})
	}
}
