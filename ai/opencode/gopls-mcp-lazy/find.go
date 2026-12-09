package lazy

import (
	"os"
	"path/filepath"
)

func FindGoMod(dir string) (string, bool) {
	home, err := os.UserHomeDir()
	if err != nil {
		home = ""
	}
	return findGoMod(dir, home)
}

func findGoMod(dir, home string) (string, bool) {
	dir = filepath.Clean(dir)
	if home != "" {
		home = filepath.Clean(home)
	}
	for {
		if _, err := os.Stat(filepath.Join(dir, "go.mod")); err == nil {
			return dir, true
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return "", false
		}
		if home != "" && dir != home && parent == home {
			return "", false
		}
		dir = parent
	}
}
