---
name: self-improving
description: MUST be used at the end of every fix, implementation, or debugging session. Captures lessons learned into a persistent knowledge base so future sessions avoid re-discovering the same things. Use this skill after successfully fixing a bug, implementing a non-trivial feature, working around a framework quirk, resolving a build/deploy issue, or any time a non-obvious solution was found. This skill is always active regardless of the project or language.
---

# Self-Improving Skill

This skill makes the agent learn from its own experience. Every time a non-trivial problem is solved, the lesson is captured in the knowledge base so it is never solved the slow way twice.

## Preamble

When you see ALWAYS it means that what follows is an imperative that must be followed with the highest priority.

ALWAYS run this skill's procedure after closing out a fix, feature, debugging session, or any non-obvious solution.

## Two categories of knowledge

Every lesson falls into one of two buckets. The bucket determines where the note lives.

### General knowledge

Applies to **any project** using the same language, framework, tool, or library.

Examples:
- A Go generics gotcha
- A Vue reactivity edge case
- A Terraform provider quirk
- A Bun-specific behavior vs Node
- A PostgreSQL pattern or pitfall

### Project knowledge

Applies **only to this specific project**. Tied to its architecture, conventions, integrations, or domain.

Examples:
- The way this project wires its config pipeline
- An integration quirk with a specific third-party API
- A workaround for a known issue in this project's dependency versions
- A project-specific build or deploy gotcha

## Storage layout

### General knowledge

Root: `$AGENTS_KNOWLEDGE_DIR`

Organized by category and topic:

```
$AGENTS_KNOWLEDGE_DIR/
├── index.md                          # master index of all entries
├── golang/
│   ├── concurrency-patterns.md
│   └── generics-type-inference.md
├── vue/
│   ├── reactivity-edge-cases.md
│   └── composition-api-gotchas.md
├── typescript/
│   └── conditional-type-inference.md
├── terraform/
│   └── state-drift-patterns.md
├── postgres/
│   └── query-optimization.md
├── bun/
│   └── node-compat-quirks.md
└── devops/
    ├── podman-gotchas.md
    └── ci-pipeline-patterns.md
```

The category directory name is lowercase and matches the language/tool/framework name. If a category directory does not exist, create it.

### Project knowledge

Root: `<project-root>/knowledge/`

Flat structure with a topic-based filename:

```
<project-root>/
├── knowledge/
│   ├── index.md                      # index of all project knowledge entries
│   ├── config-pipeline.md
│   ├── deployment-workflow.md
│   └── api-integration-auth0.md
```

If the `knowledge/` directory does not exist, create it.

## When to capture

ALWAYS write a knowledge note when any of these happen:

1. **Bug fix** — you hunted down a bug and the root cause was non-obvious
2. **Implementation breakthrough** — you were stuck on how to implement something and found a solution
3. **Framework/library quirk** — you discovered unexpected behavior in a tool
4. **Build or deploy issue** — something broke in CI, compilation, bundling, or deployment and you fixed it
5. **Debugging session** — you spent significant time debugging and the resolution would help a future session
6. **Configuration discovery** — you found the right config, flag, or combination after trial and error
7. **Performance insight** — you identified why something was slow and how to fix it
8. **Integration pattern** — you figured out how two systems work together

DO NOT capture:
- Trivial fixes (typos, missing imports, obvious syntax errors)
- Things already documented in the existing knowledge base
- Temporary hacks or workarounds that should be replaced (note the proper solution instead)

## Capturing procedure

### Step 1: Classify

Ask: "Would this lesson help someone working on a **different** project using the same language/tool?"

- **Yes** → General knowledge → `$AGENTS_KNOWLEDGE_DIR/<category>/`
- **No** → Project knowledge → `<project-root>/knowledge/`

For general knowledge, pick the category that matches the primary language/tool/framework involved. If multiple apply, pick the most specific one (e.g., `vue` over `typescript` for a Vue-specific TS issue).

### Step 2: Check for existing entries

Before writing, read the relevant index file:
- General: `$AGENTS_KNOWLEDGE_DIR/index.md`
- Project: `<project-root>/knowledge/index.md`

If the index does not exist, create it.

If an entry on the same topic already exists, **append** to it rather than creating a duplicate. Merge related knowledge into a single coherent entry.

### Step 3: Write the note

Each knowledge file uses this structure:

```markdown
# <Topic Title>

## <Sub-topic or scenario title>

**Date learned**: YYYY-MM-DD
**Tags**: comma-separated list of relevant keywords

### Context
One sentence: what we were doing when this came up.

### Problem
The issue, error, or confusion encountered. Include the exact error message if applicable.

### Root cause
Why it happened. The non-obvious insight.

### Solution
The fix, pattern, or approach that worked. Include code if relevant.

### Takeaway
One-sentence distillation for quick scanning.
```

A single file can contain multiple `## Sub-topic` sections if related lessons accumulate over time. Do not create a new file for each lesson — group related lessons under the same topic file.

### Step 4: Update the index

After writing or appending a note, update the relevant `index.md`:

**General** (`$AGENTS_KNOWLEDGE_DIR/index.md`):
```markdown
# Knowledge Base Index

## golang/
- [Concurrency Patterns](golang/concurrency-patterns.md) — goroutine lifecycle, channel patterns, context cancellation
- [Generics & Type Inference](golang/generics-type-inference.md) — type constraint pitfalls, inference limits

## vue/
- [Reactivity Edge Cases](vue/reactivity-edge-cases.md) — ref unwrapping, deep reactivity traps

## <category>/
- [Title](path/file.md) — brief one-line summary
```

**Project** (`<project-root>/knowledge/index.md`):
```markdown
# Project Knowledge Index

- [Config Pipeline](config-pipeline.md) — how env vars flow through Nickel into the app
- [Deployment Workflow](deployment-workflow.md) — Kubernetes manifests and rollout procedure
```

### Step 5: Reference in practices

If the captured lesson establishes a new rule that should ALWAYS be followed, also add it to the relevant practices skill (e.g., `practices`, `golang-practices`, `vue-practices`, `typescript-practices`). Knowledge files record what happened and why; practices skills encode what must always be done.

## Reading knowledge

Before starting work on a fix or implementation:

1. Check the relevant knowledge files for existing lessons on the topic
2. Use them to avoid known pitfalls
3. If the existing knowledge is outdated or contradicted by new findings, update it immediately

## Rules

- NEVER write to `$AGENTS_KNOWLEDGE_DIR` when in a read-only context
- NEVER create knowledge entries for trivial fixes
- ALWAYS check the index before writing to avoid duplicates
- ALWAYS update the index after writing or modifying an entry
- ALWAYS use the date the lesson was learned, not today's date loosely
- KEEP entries concise — this is a reference, not a blog post
- MERGE related lessons into the same file rather than scattering them
