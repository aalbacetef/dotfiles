package lazy

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/rpc"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type RPCCall struct {
	Root string
	Name string
	Args json.RawMessage
}

type RPCReply struct {
	Text    string
	IsError bool
	Err     string
}

type rpcAPI struct {
	pool *Pool
	hit  func()
}

func (a *rpcAPI) Call(req RPCCall, reply *RPCReply) error {
	if a.hit != nil {
		a.hit()
	}
	res, err := a.pool.Call(context.Background(), req.Root, req.Name, req.Args)
	if err != nil {
		reply.Err = err.Error()
		return nil
	}
	reply.IsError = res.IsError
	reply.Text = flatten(res)
	return nil
}

func flatten(res *mcp.CallToolResult) string {
	if res == nil {
		return ""
	}
	out := ""
	for i, c := range res.Content {
		if i > 0 {
			out += "\n"
		}
		if t, ok := c.(*mcp.TextContent); ok {
			out += t.Text
		}
	}
	return out
}

func SocketPath() string {
	if v := os.Getenv("GOPLS_MCP_SOCK"); v != "" {
		return v
	}
	dir := os.Getenv("XDG_RUNTIME_DIR")
	if dir == "" {
		dir = filepath.Join(os.TempDir(), "gopls-mcp-lazy-"+strconv.Itoa(os.Getuid()))
	}
	return filepath.Join(dir, "gopls-mcp-lazy.sock")
}

func RunDaemon(opts Options) error {
	sock := opts.Socket
	if sock == "" {
		sock = SocketPath()
	}
	if err := os.MkdirAll(filepath.Dir(sock), 0o700); err != nil {
		return err
	}
	_ = os.Remove(sock)
	ln, err := net.Listen("unix", sock)
	if err != nil {
		return err
	}
	defer func() { _ = ln.Close() }()
	defer func() { _ = os.Remove(sock) }()

	if opts.GoplsPath == "" {
		p, err := ResolveGopls("")
		if err != nil {
			fmt.Fprintf(os.Stderr, "gopls-mcp-lazy: %v\n", err)
		} else {
			opts.GoplsPath = p
		}
	}
	fmt.Fprintf(os.Stderr, "gopls-mcp-lazy: gopls=%s\n", opts.GoplsPath)
	pool := NewPool(opts.Max, opts.Idle, opts.GoplsPath)
	defer func() { _ = pool.Close() }()

	ttl := opts.DaemonTTL
	if ttl == 0 {
		ttl = 2 * time.Minute
	}
	var last atomic.Int64
	last.Store(time.Now().UnixNano())
	api := &rpcAPI{pool: pool, hit: func() { last.Store(time.Now().UnixNano()) }}
	srv := rpc.NewServer()
	if err := srv.RegisterName("Gopls", api); err != nil {
		return err
	}

	done := make(chan struct{})
	go func() {
		ticker := time.NewTicker(time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-done:
				return
			case <-ticker.C:
				if pool.Live() == 0 && time.Since(time.Unix(0, last.Load())) >= ttl {
					_ = ln.Close()
					return
				}
			}
		}
	}()
	defer close(done)
	srv.Accept(ln)
	return nil
}

func EnsureDaemon(bin string, opts Options) (*rpc.Client, error) {
	sock := opts.Socket
	if sock == "" {
		sock = SocketPath()
	}
	if c, err := rpc.Dial("unix", sock); err == nil {
		return c, nil
	}
	if bin == "" {
		bin = os.Args[0]
	}
	if opts.GoplsPath == "" {
		if p, err := ResolveGopls(""); err == nil {
			opts.GoplsPath = p
		}
	}
	if err := startDaemon(bin, sock, opts.GoplsPath); err != nil {
		return nil, err
	}
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if c, err := rpc.Dial("unix", sock); err == nil {
			return c, nil
		}
		time.Sleep(50 * time.Millisecond)
	}
	return nil, fmt.Errorf("daemon did not start at %s", sock)
}

func daemonEnv(base []string, sock, goplsPath string) []string {
	env := append([]string{}, base...)
	env = append(env, "GOPLS_MCP_SOCK="+sock)
	if goplsPath != "" {
		env = append(env, "GOPLS="+goplsPath)
	}
	return env
}

func startDaemon(bin, sock, goplsPath string) error {
	if err := os.MkdirAll(filepath.Dir(sock), 0o700); err != nil {
		return err
	}
	lockPath := sock + ".lock"
	lock, err := os.OpenFile(lockPath, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return err
	}
	defer func() { _ = lock.Close() }()
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX); err != nil {
		return err
	}
	defer func() { _ = syscall.Flock(int(lock.Fd()), syscall.LOCK_UN) }()
	if c, err := rpc.Dial("unix", sock); err == nil {
		_ = c.Close()
		return nil
	}
	logPath := sock + ".log"
	logf, err := os.OpenFile(logPath, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	defer func() { _ = logf.Close() }()
	cmd := exec.Command(bin, "-daemon")
	cmd.Env = daemonEnv(os.Environ(), sock, goplsPath)
	cmd.Stdout = logf
	cmd.Stderr = logf
	cmd.Stdin = nil
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		return err
	}
	return cmd.Process.Release()
}

func DaemonCall(ctx context.Context, bin string, opts Options, root, name string, args json.RawMessage) (*mcp.CallToolResult, error) {
	c, err := EnsureDaemon(bin, opts)
	if err != nil {
		return nil, err
	}
	defer func() { _ = c.Close() }()
	reply := RPCReply{}
	call := c.Go("Gopls.Call", RPCCall{Root: root, Name: name, Args: args}, &reply, nil)
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-call.Done:
		if call.Error != nil {
			return nil, call.Error
		}
	}
	if reply.Err != "" {
		return textResult(reply.Err), nil
	}
	res := textResult(reply.Text)
	res.IsError = reply.IsError
	return res, nil
}
