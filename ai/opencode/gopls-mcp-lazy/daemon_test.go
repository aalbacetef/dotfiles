package lazy

import (
	"strings"
	"testing"
)

func TestDaemonEnv(t *testing.T) {
	t.Run("it should pass the resolved gopls path to the daemon", func(t *testing.T) {
		env := daemonEnv([]string{"PATH=/usr/bin", "GOPLS="}, "/tmp/sock", "/home/arturo/go/bin/gopls")
		got := ""
		for _, e := range env {
			if strings.HasPrefix(e, "GOPLS=") && e != "GOPLS=" {
				got = e
			}
		}
		if got != "GOPLS=/home/arturo/go/bin/gopls" {
			t.Fatalf("got %q from %v", got, env)
		}
		if !containsEnv(env, "GOPLS_MCP_SOCK=/tmp/sock") {
			t.Fatalf("missing socket in %v", env)
		}
	})

	t.Run("it should omit GOPLS when the path is still unknown", func(t *testing.T) {
		env := daemonEnv([]string{"PATH=/usr/bin"}, "/tmp/sock", "")
		for _, e := range env {
			if strings.HasPrefix(e, "GOPLS=") {
				t.Fatalf("unexpected %q", e)
			}
		}
	})
}

func containsEnv(env []string, want string) bool {
	for _, e := range env {
		if e == want {
			return true
		}
	}
	return false
}
