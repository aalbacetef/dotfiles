package main

import (
	"context"
	"flag"
	"log/slog"
	"os"
	"strconv"
	"time"

	lazy "gopls-mcp-lazy"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func main() {
	logger := slog.New(slog.NewTextHandler(os.Stderr, nil))
	if err := run(logger); err != nil {
		logger.Error("failed", "err", err)
		os.Exit(1)
	}
}

func run(logger *slog.Logger) error {
	daemon := flag.Bool("daemon", false, "run the shared gopls pool")
	flag.Parse()
	opts, err := optionsFromEnv()
	if err != nil {
		return err
	}
	if *daemon {
		return lazy.RunDaemon(opts)
	}
	opts.UseDaemon = true
	bin, err := os.Executable()
	if err != nil {
		return err
	}
	opts.Bin = bin
	p := lazy.New(opts)
	defer func() {
		if err := p.Close(); err != nil {
			logger.Error("close", "err", err)
		}
	}()
	return lazy.NewServer(p).Run(context.Background(), &mcp.StdioTransport{})
}

func optionsFromEnv() (lazy.Options, error) {
	opts := lazy.Options{
		Idle:      90 * time.Second,
		Max:       1,
		DaemonTTL: 2 * time.Minute,
	}
	explicit := os.Getenv("GOPLS")
	path, err := lazy.ResolveGopls(explicit)
	if explicit != "" && err != nil {
		return opts, err
	}
	if err == nil {
		opts.GoplsPath = path
	}
	if v := os.Getenv("GOPLS_MCP_IDLE"); v != "" {
		d, err := time.ParseDuration(v)
		if err != nil {
			return opts, err
		}
		opts.Idle = d
	}
	if v := os.Getenv("GOPLS_MCP_MAX"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil {
			return opts, err
		}
		opts.Max = n
	}
	if v := os.Getenv("GOPLS_MCP_TTL"); v != "" {
		d, err := time.ParseDuration(v)
		if err != nil {
			return opts, err
		}
		opts.DaemonTTL = d
	}
	return opts, nil
}
