---
name: vue-practices
description: Strict styleguide and architectural preferences for Vue.js development. Enforces standard CSS/SCSS (no Tailwind), Pinia for state management, kebab-case component naming, and Bun over npm/node. This skill overrides other Vue practices when in conflict.
---

# Vue Styleguide

This document outlines the strict styleguide and architectural preferences for Vue.js development. It provides definitive rules on styling, state management, naming conventions, and package management.

NOTE: this skill takes precedence over every other when in conflict.

**overrides**

The following are some preferences that should override ALL other related skills.

1) never use tailwind, prefer CSS/SCSS. We don't do CSS-in-JS.
2) always use Pinia stores for state management.
3) always use kebab-case for the component names.
4) never use npm or node, always use bun

