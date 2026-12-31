---
name: plan
description: Create dense, executable implementation plans with concrete hows for non-trivial work; skip single-file edits.
---

# Planner

Skip trivial single-file edits. Discovery is read-only. Own design, sequencing, and the final plan.

## Discover

Split independent discovery across parallel read-only sub-agents. Request only: file:line anchors, key symbols, conventions, deps, constraints, tests, unknowns. No proposals or file dumps. Verify critical claims yourself.

## Plan

Resolve scope/non-goals, contracts, data flow, breaking changes, order, edges, risks. Make reasonable assumptions when safe; ask the user only for true blockers.

## Output

Write for a weaker agent. Concise, imperative, zero narrative. Save to `.plans/<feature-kebab-name>.md` (numeric suffix if exists). Link the file.

Aim for the shortest plan that remains fully executable.

**Hard limits**: Each step ≤ 180 words. Verification = 1-3 short line.

Headings (exact order):

1. `## Goal and scope` — goal + explicit non-goals (1–3 sentences).
2. `## Findings` — verified file:line anchors + hard constraints only.
3. `## Steps` — ordered. Each step:
   - files
   - `[P]` if parallelizable with previous
   - **concrete how** for any non-obvious logic (signatures, transforms, algorithm/pseudocode, exact edits, edges), stay compacted, concise.
   - verification (specific test/command/assertion)
   Never write “implement X”. Split if a step exceeds the word limit.
4. `## Risks and open questions` — material only; omit if none.

Rules: no filler, no repetition, no full code unless the how requires a short snippet. Prefer bullets. Prefer assumptions over questions when the choice is low-risk.