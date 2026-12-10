package lazy

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// selfExecutable is this process's path. Tests replace it so a sibling
// gopls can be planted without depending on the test binary's directory.
var selfExecutable = os.Executable

// extraToolDirs are absolute directories checked after home-relative
// locations. OpenCode's MCP environment often has a PATH that does not
// include ~/go/bin or the nix profile, so LookPath alone misses gopls.
// Tests clear this so a machine-local binary cannot satisfy a miss.
var extraToolDirs = []string{
	"/nix/var/nix/profiles/default/bin",
	"/run/current-system/sw/bin",
	"/usr/local/bin",
	"/usr/bin",
}

// ResolveGopls returns an executable gopls binary.
// explicit (the GOPLS env var) is used as-is when set; a bad value is an
// error, not a cue to search elsewhere. Otherwise PATH is tried first, then
// the directory of this binary, GOBIN, GOPATH/bin, and the usual user and
// nix install locations.
func ResolveGopls(explicit string) (string, error) {
	return resolveTool("gopls", explicit)
}

func resolveTool(name, explicit string) (string, error) {
	if explicit != "" {
		if isExecutable(explicit) {
			return explicit, nil
		}
		return "", fmt.Errorf("%s not found: %s is not executable", name, explicit)
	}
	if p, err := exec.LookPath(name); err == nil {
		return p, nil
	}
	tried := toolCandidates(name)
	for _, p := range tried {
		if isExecutable(p) {
			return p, nil
		}
	}
	if len(tried) == 0 {
		return "", fmt.Errorf("%s not found on PATH", name)
	}
	return "", fmt.Errorf("%s not found on PATH or at %s", name, strings.Join(tried, ", "))
}

func toolCandidates(name string) []string {
	var dirs []string
	if exe, err := selfExecutable(); err == nil {
		dirs = append(dirs, filepath.Dir(exe))
	}
	if v := os.Getenv("GOBIN"); v != "" {
		dirs = append(dirs, v)
	}
	if v := os.Getenv("GOPATH"); v != "" {
		for _, gopath := range filepath.SplitList(v) {
			if gopath != "" {
				dirs = append(dirs, filepath.Join(gopath, "bin"))
			}
		}
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		dirs = append(dirs,
			filepath.Join(home, "go", "bin"),
			filepath.Join(home, ".local", "bin"),
			filepath.Join(home, ".nix-profile", "bin"),
		)
	}
	dirs = append(dirs, extraToolDirs...)

	seen := map[string]bool{}
	out := make([]string, 0, len(dirs))
	for _, dir := range dirs {
		if dir == "" || seen[dir] {
			continue
		}
		seen[dir] = true
		out = append(out, filepath.Join(dir, name))
	}
	return out
}

func isExecutable(path string) bool {
	info, err := os.Stat(path)
	if err != nil || info.IsDir() {
		return false
	}
	return info.Mode()&0o111 != 0
}

// findGo locates the go toolchain gopls shells out to. A stripped MCP PATH
// can contain neither name; gopls then fails with "executable file not found
// in $PATH" even after we found gopls itself.
func findGo(goplsBin string) (string, error) {
	if p, err := exec.LookPath("go"); err == nil {
		return p, nil
	}
	if p, err := resolveTool("go", ""); err == nil {
		return p, nil
	}
	sibling := filepath.Join(filepath.Dir(goplsBin), "go")
	if isExecutable(sibling) {
		return sibling, nil
	}
	return "", fmt.Errorf("go not found on PATH or beside %s", goplsBin)
}

func prependPath(dir string) []string {
	path := os.Getenv("PATH")
	if path == "" {
		path = dir
	} else {
		path = dir + string(os.PathListSeparator) + path
	}
	env := os.Environ()
	out := make([]string, 0, len(env)+1)
	for _, e := range env {
		if strings.HasPrefix(e, "PATH=") {
			continue
		}
		out = append(out, e)
	}
	return append(out, "PATH="+path)
}
