---
name: typescript-practices
description: TypeScript development practices and project constraints.
---

# Practices

## Preamble 

When you see ALWAYS it means that what follows is an imperative that must be followed with the highest priority.

When you NEVER it means that what follows is something that is forbidden and prohibited and you must never do.

## Code Style 

ALWAYS prefer to use `type` to declare a type instead of an `interface`.

## Packages 

Do not use external packages unless absolutely need. There shouldn't be any deps in the frontend aside from:
  - vue
  - viem
  - pinia
  - oxlint
  - vite
  - arweave stuff
  - dompurify for markdown
  - the types packages.

## Runtime 

ALWAYS use `bun`. If needed use a bunfig for customizing.
