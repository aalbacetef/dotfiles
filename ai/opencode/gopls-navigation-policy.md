# Go code navigation — gopls MCP tools first

In any Go workspace, the gopls MCP server's tools (opencode exposes them
prefixed as `gopls_go_*`) are the PREFERRED way to navigate and understand
Go code. grep/glob are text tools: they cannot resolve symbols, follow
references across packages, or know what a symbol is. Do not use them to
answer questions about code structure.

## Tool mapping — use the gopls tool instead of grep/glob when you need to:

| Need | Use |
|---|---|
| Locate a type, function, method, or var (even a partial/fuzzy name) | `gopls_go_search` |
| Know what a file uses from sibling files in its package | `gopls_go_file_context` — run after reading any .go file for the first time |
| Understand a package's public API (incl. third-party deps) | `gopls_go_package_api` |
| Find every usage before changing a symbol's signature/definition | `gopls_go_symbol_references` |
| Verify the build after edits | `gopls_go_diagnostics` — after every edit to .go files |
| Rename a symbol across the workspace | `gopls_go_rename_symbol` |
| Dependency or vulnerability questions | `gopls_go_vulncheck` |
| Workspace/module layout | `gopls_go_workspace` |

## grep/glob remain the right tool only for text-level search:

comments, string literals, log messages, TODO/FIXME markers, build tags,
directive comments, and finding files by name. Never to locate where a
symbol is defined or used — that is `gopls_go_search` /
`gopls_go_symbol_references`.

## Failure policy

The first gopls call in a cold workspace may be slow (it loads and indexes
packages). Retry a failed or timed-out call once before falling back. If
you must fall back to grep for symbol navigation, state in one line why
you did.
