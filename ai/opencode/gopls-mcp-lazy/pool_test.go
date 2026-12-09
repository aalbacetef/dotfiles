package lazy

import (
	"context"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type fakeSession struct {
	root    string
	closed  *[]string
	mu      *sync.Mutex
	started *[]string
	delay   time.Duration
	calls   atomic.Int32
}

func (f *fakeSession) CallTool(ctx context.Context, params *mcp.CallToolParams) (*mcp.CallToolResult, error) {
	f.calls.Add(1)
	if f.delay > 0 {
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(f.delay):
		}
	}
	return textResult(f.root + ":" + params.Name), nil
}

func (f *fakeSession) Close() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	*f.closed = append(*f.closed, f.root)
	return nil
}

func newTestPool(t *testing.T, max int, idle time.Duration) (*Pool, *[]string, *[]string) {
	t.Helper()
	var (
		mu      sync.Mutex
		closed  []string
		started []string
	)
	p := NewPool(max, idle, "")
	p.open = func(_ context.Context, root string) (toolSession, error) {
		mu.Lock()
		started = append(started, root)
		mu.Unlock()
		return &fakeSession{root: root, closed: &closed, mu: &mu, started: &started}, nil
	}
	t.Cleanup(func() { _ = p.Close() })
	return p, &closed, &started
}

func TestPool(t *testing.T) {
	t.Run("it should evict the idle LRU slot when at max", func(t *testing.T) {
		p, closed, started := newTestPool(t, 1, -1)
		ctx := context.Background()
		if _, err := p.Call(ctx, "/mod/a", "go_workspace", nil); err != nil {
			t.Fatal(err)
		}
		if _, err := p.Call(ctx, "/mod/b", "go_workspace", nil); err != nil {
			t.Fatal(err)
		}
		if p.Live() != 1 {
			t.Fatalf("live=%d", p.Live())
		}
		if len(*started) != 2 || (*started)[0] != "/mod/a" || (*started)[1] != "/mod/b" {
			t.Fatalf("started %v", *started)
		}
		if len(*closed) != 1 || (*closed)[0] != "/mod/a" {
			t.Fatalf("closed %v", *closed)
		}
	})

	t.Run("it should reap a slot after idle", func(t *testing.T) {
		p, closed, _ := newTestPool(t, 1, 30*time.Millisecond)
		if _, err := p.Call(context.Background(), "/mod/a", "go_workspace", nil); err != nil {
			t.Fatal(err)
		}
		deadline := time.Now().Add(time.Second)
		for p.Live() > 0 && time.Now().Before(deadline) {
			time.Sleep(10 * time.Millisecond)
		}
		if p.Live() != 0 {
			t.Fatalf("live=%d after idle", p.Live())
		}
		if len(*closed) != 1 || (*closed)[0] != "/mod/a" {
			t.Fatalf("closed %v", *closed)
		}
	})

	t.Run("it should not reap a slot that is in use", func(t *testing.T) {
		p, _, _ := newTestPool(t, 1, 20*time.Millisecond)
		var delayMu sync.Mutex
		var delayClosed []string
		p.open = func(_ context.Context, root string) (toolSession, error) {
			return &fakeSession{root: root, closed: &delayClosed, mu: &delayMu, delay: 80 * time.Millisecond}, nil
		}
		errCh := make(chan error, 1)
		go func() {
			_, err := p.Call(context.Background(), "/mod/a", "go_workspace", nil)
			errCh <- err
		}()
		time.Sleep(40 * time.Millisecond)
		if p.Live() != 1 {
			t.Fatalf("live=%d while in use", p.Live())
		}
		if err := <-errCh; err != nil {
			t.Fatal(err)
		}
		if len(delayClosed) != 0 {
			t.Fatalf("closed during in-use: %v", delayClosed)
		}
	})

	t.Run("it should reuse a live slot for the same module", func(t *testing.T) {
		p, _, started := newTestPool(t, 1, -1)
		ctx := context.Background()
		if _, err := p.Call(ctx, "/mod/a", "go_workspace", nil); err != nil {
			t.Fatal(err)
		}
		if _, err := p.Call(ctx, "/mod/a", "go_search", nil); err != nil {
			t.Fatal(err)
		}
		if len(*started) != 1 {
			t.Fatalf("started %v", *started)
		}
	})
}
