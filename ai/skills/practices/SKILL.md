---
name: practices
description: General development practices including code style, devops, and database preferences.
---

# Practices

## Preamble 

When you see ALWAYS it means that what follows is an imperative that must be followed with the highest priority.

When you NEVER it means that what follows is something that is forbidden and prohibited and you must never do.

Related skills:
  - Code Organization: load the `code-organization` skill.
  - Golang: when on projects involving `golang`, use the `golang-practices` skill.
  - Vue: when on projects involving `Vue`, use the `vue-practices` skill.
  - Typescript: when on projects involving `TypeScript`, use the `typescript-practices` skill.
  - Personal cloud infrastructure: when working on the `infrastructure-2.0` repo or any app repo that consumes it (secrets, params, the `bitwarden-secrets` Terraform provider, the consumer pattern), load the `infrastructure` skill.
  - Self-improving knowledge: ALWAYS load the `self-improving` skill after fixing a bug, implementing a non-trivial feature, debugging an issue, or discovering a non-obvious solution. Captures lessons so they are never re-learned.
  - Output formatting: load the `i-have-adhd` skill ALWAYS.

## Code Style 

NEVER hardcode things like ports and urls, but rather define them as consts or load those things from environment variables. 

ALWAYS use Nickel for generating configs and envs. We don't want to have a `.env` file but rather an `envs/` directory with various files (that would be loaded by `dotenvx`), e.g: envs/env.dev, envs/env.testing, envs/env.staging, envs/env.prod.

ALWAYS use `dotenvx run` when you need to pass in environment variables.

ALWAYS put project dependencies in a project `flake.nix` and enter the environment with `nix develop` (or `nix develop -c <cmd>` / `nix develop -c make <target>`). The flake is the single source of truth for the toolchain: languages, CLIs and deploy tooling (go, bun, stripe-cli, kubectl, kustomize, dotenvx, bws, …) all live in its `devShell`, and `flake.lock` pins the versions so every machine and every agent session builds with the same tools. NEVER install project tooling ad hoc (`nix profile install`, global bun/npm installs, apt): if a tool is missing while you work, add it to the flake and re-enter the shell. Do not embed backticks or unescaped `$` in `shellHook` strings — they are executed.

ALWAYS use `k` for indexing, otherwise `j`, `l`, `m`, `n`. However, when using more than 2 indices, such as in a nested loop, it is probably better use descriptive names instead.

ALWAYS use bun instead of node/npm.
ALWAYS use bunx instead of npx.

ALWAYS use `uv` to run Python one-liners or scripts that need third-party dependencies. Prefer `uv run --with <pkg> python3 ...` (or `uv run --with <pkg1> --with <pkg2> ...` for multiple) so deps are resolved into an ephemeral env without polluting the system. Examples: `uv run --with pyyaml python3 -c "..."`, `uv run --with requests python3 script.py`. Reserve a venv (`uv venv && source .venv/bin/activate`) only for ongoing project work where the deps live in a committed `pyproject.toml` / `uv.lock`.

ALWAYS use `vue` and not `react`.

ALWAYS use a Makefile for running tasks. The Makefile should have a `.ONESHELL:` declaration at the top and `SHELL := /usr/bin/bash` so the shell is unambiguous regardless of the caller's interactive shell.

ALWAYS use `/usr/bin/bash` for running commands and scripts. Use the absolute path so behavior is consistent across machines (macOS `/bin/bash` is bash 3.2, Linux distros and CI may differ). When invoking scripts directly, prefer `/usr/bin/bash script.sh` over relying on a shebang, and prefer `#!/usr/bin/bash` over `#!/usr/bin/env bash` in scripts you control.

ALWAYS prefer kebab-case over camel-case when doing json, yaml or html.

ALWAYS prefer descriptive comments over no comments.

## Development practices 

ALWAYS load the 'code-organization' skill.

For Go ALWAYS load the skill: 'golang-practices'
For Typescript ALWAYS load the skill: 'typescript-practices'
For Vue ALWAYS load the skill: 'vue-practices'
For personal cloud infrastructure (the `infrastructure-2.0` repo, or any app repo that consumes it) load the skill: 'infrastructure'

## Distributed-systems startup hygiene (long lessons)

These came from real production incidents. They look like generic advice but the failure modes are subtle.

### NEVER block startup on an N×M iteration that touches the network or DB

A startup path that looks like

```go
for _, entity := range entities {           // |entities| can grow with the user
    for _, interval := range intervals {    // |intervals| is small but non-zero
        if err := doRemoteWork(ctx, entity, interval); err != nil { ... }
    }
}
```

is a latent outage when either dimension grows past ~10. **232 assets × 3 intervals = 696 sequential calls** that finished after the watchdog had already killed the process twice. The unit tests passed because they ran with `|entities| = 1`. Production assembled 232 entities from the DB (active assets from a populated `assets` table, agents from a directory service, etc.) and the loop never returned.

**ALWAYS** convert such a loop to a bounded worker pool (`errgroup.Group` with `SetLimit(N)` or an `atomic.Int64` semaphore + `WaitGroup`) and treat each cell of the outer loop as an independent job. A few rules:

- Worker count: `min(runtime.GOMAXPROCS(0), 8)` is almost always right; never block on a single goroutine when work is embarrassingly parallel.
- All workers must respect `ctx.Done()` — without that, a slow upstream becomes a frozen startup that the orchestrator eventually SIGKILLs.
- Per-job errors get logged and counted, not returned. One failed entity must not block the rest.
- Add a startup deadline (`ctx, cancel := context.WithTimeout(parentCtx, 5*time.Minute)`) so an infinite-retry path can't park the process forever.
- The startup loop should also log a "starting" message before it begins and a "completed" message after; if the second log never appears in the buffer, the loop is hung.

### NEVER let production HTTP middleware drown application logs

`chi/middleware.Logger`, `gin.Default()`, Express `morgan`, etc. all write one line per request to `stdout`. With a UI that polls every second across a dozen slices, that's ~60 lines/sec from the middleware alone. The kubelet `PodLog` buffer is bounded (~10MB) and the middleware lines evict the application logs that diagnose why the dashboard isn't working. After 15-20 minutes the only thing in the buffer is request noise.

**ALWAYS** choose one of:

- Move request-access logs to a dedicated, suppressed logger (e.g. `slog.New(slog.NewJSONHandler(io.Discard, nil))` for `middleware.LoggerFormatter`).
- Use a structured logger that filters by status code (e.g. only log 4xx/5xx, or only POSTs, or only authenticated requests).
- Send request logs to stderr at the same level as application logs and keep stderr separate from kubelet by capturing it.

The application logs are the diagnostic surface — keep them clear.

### ALWAYS add a regression test when adding a new code path, even if existing tests pass

If you add a new branch (e.g. a second profile, a new goroutine, a new env-var-gated subsystem) the existing tests will *still pass* because they exercise the original path. The new branch has zero coverage until you add a test for it. A common failure mode:

> "Profile isolation added. All existing tests pass." → tests passed because they only ever exercised the default profile. New profile path was broken in production.

For any of: new feature flag, new profile/tenant/namespace, new env-var-gated code, new goroutine lifecycle, new error path that was previously impossible — write a test that exercises the new path *before* declaring done. The test should fail if you delete the new code.

### Diagnostic staleness: surface "is X running?" probes via HTTP

When `kubectl logs` is unreliable (proxy nodes, missing syslog, evicted pods), the only reliable way to know whether a goroutine actually started is to ask it via a debug endpoint. Add a small `/api/_debug/status` that reports goroutine counts, subscription counts, "last eval at", "last candle received at" — values that no log shows. Even if you never call it in production, it pays for itself the first time the queue is dead and you need a fast answer.

### NEVER `rm -rf <dir>/*` followed by `mv <dir>/*` to "preserve state" across a destructive operation

This was the exact anti-pattern that wiped the live `resources/do-cluster` Terraform state on 2026-08-02 (incident recorded in `docs/TODO-devops.md` "State loss incident (2026-08-02)"). The sequence

```bash
mv resources/do-cluster resources/do-cluster.bak       # state moves into .bak
git submodule add ... resources/do-cluster              # fresh clone at the original path
mv .bak/.bw-provider-state, env.rc, .terraform -> ...   # safe files restored
rm -rf .bak/clusters/do-cluster-ams3/*                 # <-- DESTROYS cluster.tfstate + .plan + backups
mv .bak/clusters/do-cluster-ams3/* ...                 # nothing left to move; mv errors silently
```

**always** loses the contents of `.bak/clusters/.../*`. Shell runs commands left-to-right and `rm -rf` has no undo, so by the time `mv` runs the source is gone. The `mv` failing with "No such file or directory" is not a warning the user will catch while piping output through `tail`.

**ALWAYS** use the copy-then-verify-then-destruct-then-cleanup pattern when you need to preserve state across a destructive operation:

```bash
cp -a src dst                # 1. copy (non-destructive, idempotent)
diff -r src dst >/dev/null   # 2. verify (catches cp failures, ENOSPC, ...)
# ... do the destructive operation on src ...
rm -rf src                   # 3. only after the destructive op + the diff verified clean
```

The `cp -a` + `diff -r` pair replaces the mv+rm idiom entirely — it's slower (copies instead of moving) but the cost of one full copy is dwarfed by the cost of losing Terraform state and having to `terraform import` every resource against the live cluster.

**For Terraform state specifically: NEVER keep state in the local backend longer than necessary.** Local state is a single point of failure — it lives in exactly one place (the file), it isn't synced anywhere by default, and a misapplied `rm -rf` deletes it permanently with no copy to fall back to. The migration to an S3/Spaces backend must happen BEFORE any structural refactor of a root (submodule split, rename, dir move), not as an afterthought. The monitoring root (`resources/monitoring/terraform.tf`) is the reference implementation.

### NEVER execute a destructive operation against a directory that holds the only copy of something you can't regenerate

This is the broader lesson above, in the abstract. The specific cases in this repo:

- `*.tfstate` and `*.tfstate.backup` files. Terraform state cannot be reconstructed from git history (it's gitignored) and cannot be reconstructed from the live infra alone (state includes resource IDs, dependency order, provider configuration, output values — none of which are queryable from the DO API alone). Recovery is `terraform import` for every resource, which requires manual lookup of every resource ID.
- Any credentials / tokens / API keys. Even if a bws entry exists, rotating the value cascades into every consumer.
- Database snapshots / pg_dump outputs. Same reasoning — one copy on a single volume is a single point of failure.

When you find yourself typing `rm -rf` and the path contains any of the above, STOP and back up first. The reflex should be: **copy, verify, diff, then delete** — not the inverse order.



There is a knowledge base managed by the researcher agent in the directory referenced by the environment variable: `RESEARCHER_KNOWLEDGE_DIR`. 

You may access this directory in a READ ONLY mode. You may never write to it.
The file at `$RESEARCHER_KNOWLEDGE_DIR/index.md` contains an index of the knowledge base. Use this to figure out what information you can access from there.

## LSP / language-server navigation

ALWAYS prefer the project's language server over text-search tools (`grep`, `rg`) when navigating code in a language with a fast, available LSP (Go → `gopls`, TypeScript → `tsserver`/`vtsls`, Rust → `rust-analyzer`, Python → `pyright`/`basedpyright`, etc.). The LSP gives you symbol tables, cross-file references, definitions, and renames that text search cannot reliably reproduce.

Common useful commands (run via the project's installed LSP binary):
- **Symbols in a file**: `gopls symbols <path>` / `tsserver documentSymbol` — lists every struct, field, method, function with file:line:col ranges. Use this to build a structural map before editing instead of grepping line ranges.
- **Find references**: `gopls references <path>:<line>:<col>` — finds every read/write of a symbol across the workspace. Use this to size a refactor's blast radius before touching call sites.
- **Definition / implementation**: `gopls definition <path>:<line>:<col>` and `gopls implementation <path>:<line>:<col>` — jump to the canonical declaration.
- **Workspace symbol search**: `gopls workspace_symbol <query>` — fuzzy-search every exported symbol in the project. Use this when you know the name but not the file.
- **Workspace-wide check**: `gopls check` (or the equivalent `tsc --noEmit`, `cargo check`, etc.) — runs the same diagnostics the editor uses. Treat its output as authoritative for compile correctness; LSP diagnostics in the chat are often stale and lag behind edits.

Text search (`grep`, `rg`) is still appropriate for:
- Searching across non-code artefacts (config, docs, shell scripts, commit messages, log output).
- Locating string literals, identifiers in generated files the LSP doesn't index, or one-off pattern matches that don't correspond to a named symbol.
- Quick sanity checks when you don't need cross-file precision.

When in doubt, prefer the LSP for anything tied to a *named* symbol (function, type, field, method) and reserve text search for *patterns* across arbitrary text.

## Git branches

ALWAYS name the default branch `master`. NEVER `main`.

This applies to new repositories, branch renames, worktrees, CI triggers, deployment
filters, docs and tooling defaults. If a repo or tool defaults to `main`, change it
rather than accepting the default. Remote branches follow the same rule.

## Session close (git)

ALWAYS end a session with the working tree committed: every file created or edited in the session (code, docs, specs, brain/handoff updates) is `git add`ed and committed before the session's last reply. Committing is the default closing action, NEVER a question for the user.

Files the session did NOT create or edit (pre-existing dirty tree, scratch) are classified in the final summary — committed as coherent work product or named as left-untracked with the reason — rather than answered with a question. The only thing that justifies pausing before a commit is a likely secret (credentials, tokens, tfstate): flag it, never commit it.

NEVER push unless the user asks; in deploy-on-push repos a push is a release.

## Knowledge Base 

There is a knowledge base managed by the researcher agent in the directory referenced by the environment variable: `RESEARCHER_KNOWLEDGE_DIR`. 

You may access this directory in a READ ONLY mode. You may never write to it.
The file at `$RESEARCHER_KNOWLEDGE_DIR/index.md` contains an index of the knowledge base. Use this to figure out what information you can access from there.

## LLM practices

Use a docs/ directory at the project root (unless changed by the user) in which to store documentation about the project and your ongoing work. In particular, the following files should be there:
  - `docs/PLAN.md`: a detailed plan of what exactly the overall project/product
  - `docs/TODO.md`: an ongoing checklist of task items 
  - `docs/feature-<index>-<name>.md`: for every feature, there should be an accompanying feature file containing its detailed implementation. This file should be updated after the feature implementation to summarize the implementation and note any design decisions that came up during the implementation
  - `docs/HANDOFF.md`: a document that holds the summary of what you did in the previous session, should be overwritten, not appended to.

## Devops 

When it comes to provisioning and deployments, please use Terraform for orchestrating infrastructure (e.g: spinning up boxes).

When it comes to actually configuring the boxes, use Ansible.

There is a collection of Terraform and Ansible modules under the `$INFRA_MODULES` directory.

ALWAYS use podman as the containerization tech.

If working on a project that spans several running services, use kubernetes, with the local/dev node running in lima.

## Databases 

Prefer postgres over other databases, run it in podman.

