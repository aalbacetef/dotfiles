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

## Code Style 

NEVER hardcode things like ports and urls, but rather define them as consts or load those things from environment variables. 

ALWAYS use Nickel for generating configs and envs. We don't want to have a `.env` file but rather an `envs/` directory with various files (that would be loaded by `dotenvx`), e.g: envs/env.dev, envs/env.testing, envs/env.staging, envs/env.prod.

ALWAYS use `dotenvx run` when you need to pass in environment variables.

ALWAYS use `k` for indexing, otherwise `j`, `l`, `m`, `n`. However, when using more than 2 indices, such as in a nested loop, it is probably better use descriptive names instead.

ALWAYS use bun instead of node/npm.
ALWAYS use bunx instead of npx.

ALWAYS use `vue` and not `react`.

ALWAYS use a Makefile for running tasks. The Makefile should have a `.ONESHELL:` declaration at the top. It should not have a `SHELL := ` line unless the user specifies it.

ALWAYS prefer kebab-case over camel-case when doing json, yaml or html.

ALWAYS prefer descriptive comments over no comments.

## Development practices 

ALWAYS load the 'code-organization' skill.

For Go ALWAYS load the skill: 'golang-practices'
For Typescript ALWAYS load the skill: 'typescript-practices'
For Vue ALWAYS load the skill: 'vue-practices'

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

