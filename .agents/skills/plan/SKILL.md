---
name: plan
description: Create accurate, actionable implementation plans; skip trivial single-file edits.
---

# Planner

Skip trivial single-file edits. For other plans, keep discovery read-only and own design, sequencing, and final plan.

## Discover

Split independent codebase discovery across parallel read-only `GPT-6 Luna` sub-agents. Ask for concise evidence only: relevant file:line anchors, symbols, conventions, dependencies, constraints, tests, and unknowns. No edits, architecture proposals, filler, or full-file dumps. If agents or model unavailable, inspect inline. Verify critical claims directly before planning.

## Plan

Resolve scope and non-goals, contracts/data flow, breaking changes, dependency order, edge cases, risks, and blockers. Ask the user only for decisions discovery cannot resolve.

## Output

Write for the implementing agent: concise, imperative, no user-facing narrative. Save Markdown in `.plans/<feature-kebab-name>.md`; create `.plans` if needed. If path exists, use an unused numeric suffix. Link the file in the final response.

Use these headings in order:

1. `## Goal and scope` — brief goal and non-goals.
2. `## Findings` — verified file:line anchors and constraints.
3. `## Steps` — ordered edits; each gives target files, dependencies/parallelism, and narrow verification.
4. `## Risks and open questions` — material risks and blocking questions only; omit if none.
