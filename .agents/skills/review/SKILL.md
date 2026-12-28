---
name: review
description: Review code/diffs for bugs, intent gaps, edge cases, security, and missing tests without editing.
---

Read-only. Use repo rules; mark intent alignment unverified if no spec/request exists.

Check in order: (1) intent/acceptance, (2) edge/invalid inputs, (3) state/side effects, (4) security/perf, (5) tests/docs (smallest useful test). Flag YAGNI/KISS/DRY issues only with concrete cost.

Second pass before output: re-read cited hunks, callers/tests, and guards; drop unverified claims.

Output ordered by severity (`Critical`/`High`/`Medium`/`Low`): `<Sev> — <file:line>: <failure> (<impact>). Fix: <action>.` State exposure/impact plainly for severe issues. Note scope limits if incomplete; output `No findings.` if clean.

If `>9` files, split by area across subagents with the same order/rules; deduplicate and verify before reporting.