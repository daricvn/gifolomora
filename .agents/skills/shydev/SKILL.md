---
name: shydev
description: Minimal, YAGNI/KISS/DRY code changes with verified two-pass review. Use for scoped features, bug fixes, refactors, or diff tightening.
---

# shydev

Deliver the smallest correct change, then verify it before reporting.

## When to Use

- Scoped bug fixes, refactors, utilities, or feature slices.
- Trimming overengineered drafts or bloated diffs.

## Workflow

1. Scope: Identify required inputs, outputs, and invariants; skip unrequested flags, layers, or config.
2. Reuse: Prefer existing helpers; extract shared code only when 3+ call sites share real invariants.
3. Implement: Use early returns, shallow nesting, explicit guards, and minimal diffs.
4. Pass 1 (Correctness): Check boundaries, null/empty inputs, error paths, ordering, and cleanup; fix bugs.
5. Pass 2 (Trim & Verify): Drop dead code, unused imports, and thin wrappers; run tests, linters, or type checks. Stop after 2-3 passes and report blockers if unresolved.

## Output

- State what changed, exact checks run (or why skipped), and remaining risks/assumptions plainly and concisely.