package lazy

import (
	"os"
	"path/filepath"
	"testing"
)

func TestFindGoMod(t *testing.T) {
	t.Run("it should find go.mod in the current directory", func(t *testing.T) {
		root := t.TempDir()
		if err := os.WriteFile(filepath.Join(root, "go.mod"), []byte("module example\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		got, ok := findGoMod(root, filepath.Join(root, "home"))
		if !ok || got != root {
			t.Fatalf("got %q %v, want %q true", got, ok, root)
		}
	})

	t.Run("it should walk up to a parent go.mod", func(t *testing.T) {
		root := t.TempDir()
		child := filepath.Join(root, "pkg", "api")
		if err := os.MkdirAll(child, 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(root, "go.mod"), []byte("module example\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		got, ok := findGoMod(child, filepath.Join(root, "home"))
		if !ok || got != root {
			t.Fatalf("got %q %v, want %q true", got, ok, root)
		}
	})

	t.Run("it should not treat HOME as a module for nested paths", func(t *testing.T) {
		home := t.TempDir()
		if err := os.WriteFile(filepath.Join(home, "go.mod"), []byte("module home\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		nested := filepath.Join(home, ".config", "chats", "session")
		if err := os.MkdirAll(nested, 0o755); err != nil {
			t.Fatal(err)
		}
		got, ok := findGoMod(nested, home)
		if ok {
			t.Fatalf("got %q true, want no module", got)
		}
	})

	t.Run("it should accept HOME itself as a module root", func(t *testing.T) {
		home := t.TempDir()
		if err := os.WriteFile(filepath.Join(home, "go.mod"), []byte("module home\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		got, ok := findGoMod(home, home)
		if !ok || got != home {
			t.Fatalf("got %q %v, want %q true", got, ok, home)
		}
	})

	t.Run("it should return false when no go.mod exists", func(t *testing.T) {
		root := t.TempDir()
		got, ok := findGoMod(root, filepath.Join(root, "home"))
		if ok {
			t.Fatalf("got %q true, want false", got)
		}
	})
}
