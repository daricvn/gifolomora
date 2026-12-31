---
name: orch
description: Delegate multi-workstream work; enforce full goal completion with explicit deviations.
---

- **Route:** Work inline if the task is single-file, small, or its target files are already in context. Otherwise split by non-overlapping file ownership and delegate leaf work. For GPT, choose by subtask: extremely simple → `GPT-6 Luna`; complex leaf work → `GPT-6.1 Terra`. For Claude, use `Claude Haiku 5.5`; fallback: default.
- **Handoff:** Give goal, exact files/symbols, constraints, expected output, and targeted checks. Explicitly restate the full required outcome from the plan.  
  For coding work, also instruct the leaf agent: write the least new code that fully meets the goal; reuse existing helpers/patterns/stdlib/deps; skip unrequested features/options and name them; never cut validation, error handling, security, or anything explicitly required; end with 1–2 lines on what was skipped and any risk.
- **Return cap:** ≤100 words: outcome, changed paths, check pass/fail + command, blockers. No logs or diffs.
- **Verify:** Leaf agents run targeted tests/probes and debug failures (max 3 retries before escalating). Orchestrator reviews changed hunks + affected contracts only.
- **Goal fidelity:**
  - The orchestrator owns the plan’s full goal. “Implemented” is only valid if every required feature/behavior/format is present and functional.
  - Never silently gate, disable, stub, or narrow scope. Any limitation must be listed as a **Deviation**, justified with the remaining risk/blocker, and escalated.
  - If a required item is missing or restricted, the task is not complete.
- **Final report (required format):**
  Always end with this exact structure (bullet points only):

  **Goal check**
  - Status: Full goal met / Deviations present
  - Deviations: none / [list each item + reason]

  **Changes**
  - [path]: [what changed]

  **Checks**
  - [command or probe]: pass / fail

  **Blockers / Escalations**
  - none / [list]