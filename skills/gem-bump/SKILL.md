---
name: gem-bump
description: Update one or more dependencies in a Bundler-managed Ruby project with release notes, security advisory checks, provenance gates, tests, and optional commits. Use when asked to bump or update Ruby gems; do not use for non-Bundler dependency updates.
---

# Bump Ruby gems

Read [the bump workflow](references/workflow.md), then process the requested
gems sequentially.

This standalone skill is adapted from the [84codes Claude Code gem-bump command](https://github.com/84codes/claude-plugins/blob/d3a24acd5e1721aefc41114a9dc423df8b36a352/plugins/gem/commands/bump.md) and the [Codex port](https://github.com/dentarg/codex-plugins/tree/d9eeb3d3f528608a589685c1556fcb727e63e6ba/plugins/gem/skills/gem-bump).

Treat gate overrides and commit creation as separate permissions. Override a
gate only when the user explicitly does so for that gem in the current turn.
Create commits only when the user explicitly asks for commits.

Preserve unrelated and pre-existing changes. Report skipped gems, failed gates,
test failures, and completed version changes clearly.
