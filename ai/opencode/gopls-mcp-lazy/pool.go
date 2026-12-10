package lazy

import (
	"context"
	"encoding/json"
	"fmt"
	"os/exec"
	"path/filepath"
	"sync"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type toolSession interface {
	CallTool(context.Context, *mcp.CallToolParams) (*mcp.CallToolResult, error)
	Close() error
}

type opener func(ctx context.Context, root string) (toolSession, error)

type slot struct {
	root  string
	sess  toolSession
	inUse int
	last  time.Time
}

type Pool struct {
	max  int
	idle time.Duration
	now  func() time.Time
	open opener

	mu       sync.Mutex
	cond     *sync.Cond
	slots    map[string]*slot
	idleStop *time.Timer
}

func NewPool(max int, idle time.Duration, goplsPath string) *Pool {
	if max <= 0 {
		max = 1
	}
	if idle == 0 {
		idle = 90 * time.Second
	}
	if idle < 0 {
		idle = 0
	}
	p := &Pool{
		max:   max,
		idle:  idle,
		now:   time.Now,
		open:  defaultOpener(goplsPath),
		slots: map[string]*slot{},
	}
	p.cond = sync.NewCond(&p.mu)
	return p
}

func defaultOpener(goplsPath string) opener {
	return func(ctx context.Context, root string) (toolSession, error) {
		cmd, err := goplsCommand(goplsPath, root)
		if err != nil {
			return nil, err
		}
		client := mcp.NewClient(&mcp.Implementation{Name: "gopls-mcp-lazy", Version: "0.2.0"}, nil)
		sess, err := client.Connect(ctx, &mcp.CommandTransport{Command: cmd}, nil)
		if err != nil {
			return nil, fmt.Errorf("start gopls mcp (%s): %w", cmd.Path, err)
		}
		return sess, nil
	}
}

// goplsCommand resolves gopls (PATH, then pinned install locations) and, when
// the MCP environment has no go toolchain, puts the directory of go on PATH.
// gopls shells out to go; finding gopls alone is not enough.
func goplsCommand(goplsPath, root string) (*exec.Cmd, error) {
	bin, err := ResolveGopls(goplsPath)
	if err != nil {
		return nil, err
	}
	cmd := exec.Command(bin, "mcp")
	cmd.Dir = root
	if _, err := exec.LookPath("go"); err != nil {
		goBin, gerr := findGo(bin)
		if gerr != nil {
			return nil, gerr
		}
		cmd.Env = prependPath(filepath.Dir(goBin))
	}
	return cmd, nil
}

func (p *Pool) Live() int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return len(p.slots)
}

func (p *Pool) Close() error {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.idleStop != nil {
		p.idleStop.Stop()
		p.idleStop = nil
	}
	var first error
	for _, s := range p.slots {
		if err := s.sess.Close(); err != nil && first == nil {
			first = err
		}
	}
	p.slots = map[string]*slot{}
	p.cond.Broadcast()
	return first
}

func (p *Pool) Call(ctx context.Context, root, name string, raw json.RawMessage) (*mcp.CallToolResult, error) {
	s, err := p.acquire(ctx, root)
	if err != nil {
		return nil, err
	}
	defer p.release(s)
	args := any(raw)
	if len(raw) == 0 {
		args = map[string]any{}
	}
	return s.sess.CallTool(ctx, &mcp.CallToolParams{Name: name, Arguments: args})
}

func (p *Pool) acquire(ctx context.Context, root string) (*slot, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	for {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		if s := p.slots[root]; s != nil {
			s.inUse++
			s.last = p.now()
			p.armIdleLocked()
			return s, nil
		}
		if victim := p.idleVictimLocked(root); victim != nil {
			p.dropLocked(victim)
			continue
		}
		if len(p.slots) >= p.max {
			if err := p.waitForIdleSlot(ctx); err != nil {
				return nil, err
			}
			continue
		}
		p.mu.Unlock()
		sess, err := p.open(ctx, root)
		p.mu.Lock()
		if err != nil {
			return nil, err
		}
		if s := p.slots[root]; s != nil {
			_ = sess.Close()
			s.inUse++
			s.last = p.now()
			p.armIdleLocked()
			return s, nil
		}
		if extra := p.idleVictimLocked(root); extra != nil {
			p.dropLocked(extra)
		}
		if len(p.slots) >= p.max {
			_ = sess.Close()
			continue
		}
		s := &slot{root: root, sess: sess, inUse: 1, last: p.now()}
		p.slots[root] = s
		p.armIdleLocked()
		return s, nil
	}
}

func (p *Pool) waitForIdleSlot(ctx context.Context) error {
	done := make(chan struct{})
	go func() {
		select {
		case <-ctx.Done():
			p.cond.Broadcast()
		case <-done:
		}
	}()
	p.cond.Wait()
	close(done)
	return ctx.Err()
}

func (p *Pool) idleVictimLocked(keep string) *slot {
	var victim *slot
	for _, s := range p.slots {
		if s.root == keep || s.inUse > 0 {
			continue
		}
		if victim == nil || s.last.Before(victim.last) {
			victim = s
		}
	}
	return victim
}

func (p *Pool) dropLocked(s *slot) {
	delete(p.slots, s.root)
	_ = s.sess.Close()
	p.cond.Broadcast()
}

func (p *Pool) release(s *slot) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.slots[s.root] != s {
		return
	}
	s.inUse--
	s.last = p.now()
	p.armIdleLocked()
	p.cond.Broadcast()
}

func (p *Pool) armIdleLocked() {
	if p.idleStop != nil {
		p.idleStop.Stop()
		p.idleStop = nil
	}
	if p.idle <= 0 || len(p.slots) == 0 {
		return
	}
	p.idleStop = time.AfterFunc(p.idle, p.reap)
}

func (p *Pool) reap() {
	p.mu.Lock()
	defer p.mu.Unlock()
	now := p.now()
	for _, s := range p.slots {
		if s.inUse == 0 && now.Sub(s.last) >= p.idle {
			p.dropLocked(s)
		}
	}
	p.armIdleLocked()
}
