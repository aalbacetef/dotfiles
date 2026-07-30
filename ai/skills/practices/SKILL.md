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

