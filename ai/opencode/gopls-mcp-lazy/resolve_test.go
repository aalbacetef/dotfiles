package lazy

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func writeExe(t *testing.T, dir, name string) string {
	t.Helper()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	p := filepath.Join(dir, name)
	if err := os.WriteFile(p, []byte("#!/bin/sh\nexit 0\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	return p
}

func isolateResolve(t *testing.T) {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("PATH", t.TempDir())
	t.Setenv("GOBIN", "")
	t.Setenv("GOPATH", filepath.Join(home, "empty-gopath"))
	origExtra := extraToolDirs
	extraToolDirs = nil
	origSelf := selfExecutable
	selfExecutable = func() (string, error) {
		return filepath.Join(t.TempDir(), "gopls-mcp-lazy"), nil
	}
	t.Cleanup(func() {
		extraToolDirs = origExtra
		selfExecutable = origSelf
	})
}

func TestResolveGopls(t *testing.T) {
	t.Run("it should use an explicit executable path", func(t *testing.T) {
		isolateResolve(t)
		want := writeExe(t, t.TempDir(), "gopls")
		got, err := ResolveGopls(want)
		if err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("got %q, want %q", got, want)
		}
	})

	t.Run("it should reject an explicit path that is not executable", func(t *testing.T) {
		isolateResolve(t)
		_, err := ResolveGopls("/nonexistent/gopls")
		if err == nil || !strings.Contains(err.Error(), "/nonexistent/gopls") {
			t.Fatalf("got %v", err)
		}
	})

	t.Run("it should not replace a bad explicit path with PATH", func(t *testing.T) {
		isolateResolve(t)
		dir := t.TempDir()
		writeExe(t, dir, "gopls")
		t.Setenv("PATH", dir)
		_, err := ResolveGopls("/nonexistent/gopls")
		if err == nil || !strings.Contains(err.Error(), "not executable") {
			t.Fatalf("got %v", err)
		}
	})

	t.Run("it should find gopls on PATH", func(t *testing.T) {
		isolateResolve(t)
		dir := t.TempDir()
		want := writeExe(t, dir, "gopls")
		t.Setenv("PATH", dir)
		got, err := ResolveGopls("")
		if err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("got %q, want %q", got, want)
		}
	})

	t.Run("it should find gopls beside this binary when PATH is empty", func(t *testing.T) {
		isolateResolve(t)
		dir := t.TempDir()
		want := writeExe(t, dir, "gopls")
		selfExecutable = func() (string, error) {
			return filepath.Join(dir, "gopls-mcp-lazy"), nil
		}
		got, err := ResolveGopls("")
		if err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("got %q, want %q", got, want)
		}
	})

	t.Run("it should find gopls in the home go bin when PATH is empty", func(t *testing.T) {
		isolateResolve(t)
		home := os.Getenv("HOME")
		want := writeExe(t, filepath.Join(home, "go", "bin"), "gopls")
		got, err := ResolveGopls("")
		if err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("got %q, want %q", got, want)
		}
	})

	t.Run("it should report PATH and the candidates when gopls is missing", func(t *testing.T) {
		isolateResolve(t)
		_, err := ResolveGopls("")
		if err == nil {
			t.Fatal("expected error")
		}
		if !strings.Contains(err.Error(), "not found on PATH") {
			t.Fatalf("got %v", err)
		}
	})
}

func TestGoplsCommand(t *testing.T) {
	t.Run("it should leave PATH alone when go is already on PATH", func(t *testing.T) {
		isolateResolve(t)
		dir := t.TempDir()
		gopls := writeExe(t, dir, "gopls")
		writeExe(t, dir, "go")
		t.Setenv("PATH", dir)
		cmd, err := goplsCommand(gopls, t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		if cmd.Env != nil {
			t.Fatalf("env %v, want inherited", cmd.Env)
		}
		if cmd.Path != gopls {
			t.Fatalf("path %q, want %q", cmd.Path, gopls)
		}
	})

	t.Run("it should put go on PATH when the MCP environment has no go", func(t *testing.T) {
		isolateResolve(t)
		dir := t.TempDir()
		gopls := writeExe(t, dir, "gopls")
		writeExe(t, dir, "go")
		cmd, err := goplsCommand(gopls, t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		path := ""
		for _, e := range cmd.Env {
			if strings.HasPrefix(e, "PATH=") {
				path = strings.TrimPrefix(e, "PATH=")
			}
		}
		prefix := dir + string(os.PathListSeparator)
		if path != dir && !strings.HasPrefix(path, prefix) {
			t.Fatalf("PATH=%q, want prefix %q", path, dir)
		}
	})

	t.Run("it should fail before spawn when gopls is missing", func(t *testing.T) {
		isolateResolve(t)
		_, err := goplsCommand("", t.TempDir())
		if err == nil || !strings.Contains(err.Error(), "gopls not found on PATH") {
			t.Fatalf("got %v", err)
		}
	})
}

func TestFindGo(t *testing.T) {
	t.Run("it should find go beside gopls when PATH has neither", func(t *testing.T) {
		isolateResolve(t)
		dir := t.TempDir()
		want := writeExe(t, dir, "go")
		got, err := findGo(filepath.Join(dir, "gopls"))
		if err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("got %q, want %q", got, want)
		}
	})

	t.Run("it should say go is missing when no candidate exists", func(t *testing.T) {
		isolateResolve(t)
		_, err := findGo(filepath.Join(t.TempDir(), "gopls"))
		if err == nil || !strings.Contains(err.Error(), "go not found on PATH") {
			t.Fatalf("got %v", err)
		}
	})
}
