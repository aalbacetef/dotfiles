package lazy

import (
	"context"
	"encoding/json"
	"os"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

const notGoWorkspace = "This is not a Go workspace. To work on Go code, open a directory inside a Go module."

type Options struct {
	CWD       string
	GoplsPath string
	Idle      time.Duration
	Max       int
	DaemonTTL time.Duration
	Socket    string
	Bin       string
	UseDaemon bool
}

type caller func(ctx context.Context, root, name string, args json.RawMessage) (*mcp.CallToolResult, error)

type Proxy struct {
	cwd    string
	call   caller
	closer func() error
}

func New(opts Options) *Proxy {
	if opts.CWD == "" {
		opts.CWD, _ = os.Getwd()
	}
	if opts.GoplsPath == "" {
		// Best effort. A miss stays empty so a non-Go directory still answers
		// without gopls; the opener reports the search when a module is opened.
		opts.GoplsPath, _ = ResolveGopls("")
	}
	if opts.Idle == 0 {
		opts.Idle = 90 * time.Second
	}
	if opts.Max <= 0 {
		opts.Max = 1
	}
	p := &Proxy{cwd: opts.CWD}
	if opts.UseDaemon {
		o := opts
		p.call = func(ctx context.Context, root, name string, args json.RawMessage) (*mcp.CallToolResult, error) {
			return DaemonCall(ctx, o.Bin, o, root, name, args)
		}
		return p
	}
	pool := NewPool(opts.Max, opts.Idle, opts.GoplsPath)
	p.call = pool.Call
	p.closer = pool.Close
	return p
}

func (p *Proxy) Close() error {
	if p.closer != nil {
		return p.closer()
	}
	return nil
}

func (p *Proxy) handle(ctx context.Context, req *mcp.CallToolRequest) (*mcp.CallToolResult, any, error) {
	root, ok := FindGoMod(p.cwd)
	if !ok {
		return textResult(notGoWorkspace), nil, nil
	}
	res, err := p.call(ctx, root, req.Params.Name, req.Params.Arguments)
	if err != nil {
		return textResult(err.Error()), nil, nil
	}
	return res, nil, nil
}

func textResult(text string) *mcp.CallToolResult {
	return &mcp.CallToolResult{
		Content: []mcp.Content{&mcp.TextContent{Text: text}},
	}
}
