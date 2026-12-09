package lazy

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func TestGoWorkspaceWithoutModule(t *testing.T) {
	t.Run("it should not spawn gopls when cwd has no go.mod", func(t *testing.T) {
		called := false
		p := New(Options{CWD: t.TempDir(), GoplsPath: "/nonexistent/gopls", Idle: -1, UseDaemon: false})
		p.call = func(context.Context, string, string, json.RawMessage) (*mcp.CallToolResult, error) {
			called = true
			return textResult("spawned"), nil
		}
		t.Cleanup(func() { _ = p.Close() })

		server := NewServer(p)
		t1, t2 := mcp.NewInMemoryTransports()
		ctx := context.Background()
		ss, err := server.Connect(ctx, t1, nil)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = ss.Close() })

		client := mcp.NewClient(&mcp.Implementation{Name: "test"}, nil)
		cs, err := client.Connect(ctx, t2, nil)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = cs.Close() })

		res, err := cs.CallTool(ctx, &mcp.CallToolParams{Name: "go_workspace"})
		if err != nil {
			t.Fatal(err)
		}
		if len(res.Content) == 0 {
			t.Fatal("empty result")
		}
		text, ok := res.Content[0].(*mcp.TextContent)
		if !ok {
			t.Fatalf("content type %T", res.Content[0])
		}
		if !strings.Contains(text.Text, "not a Go workspace") {
			t.Fatalf("got %q", text.Text)
		}
		if called {
			t.Fatal("forwarded a non-Go workspace to gopls")
		}
	})
}
