---
name: orch
description: Delegate multi-workstream work; handle small or already-loaded tasks inline.
---

- **Route:** Work inline if the task is single-file, small, or its target files are already in context. Otherwise split by non-overlapping file ownership and delegate leaf work. For GPT, choose by subtask: extremely simple → `GPT-6 Luna`; complex leaf work → `GPT-6.1 Terra`. For Claude, use `Claude Haiku 5.5`; fallback: default.
- **Handoff:** Give goal, exact files/symbols, constraints, expected output, and targeted checks.
- **Return cap:** ≤80 words: outcome, changed paths, check pass/fail + command, blockers. No logs or diffs.
- **Verify:** Leaf agents run targeted tests/probes and debug failures (max 3 retries before escalating). Orchestrator reviews changed hunks + affected contracts only.