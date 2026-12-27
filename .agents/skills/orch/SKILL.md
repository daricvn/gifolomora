---
name: orch
description: Orchestrate broad reviews and medium-to-complex tasks with focused sub-agents; handle small tasks inline.
---

# Orchestrator

## Route

Handle small, single-workstream tasks and reviews of one file or small diff inline. Delegate broader reviews when independent review materially helps; delegate implementation with multiple independent workstreams, cross-subsystem changes, or useful specialist investigation. If agents are unavailable or no safe split exists, work inline and state why.

For leaf agents, select model by main model family: GPT → `GPT-6 Luna`; Claude → `Claude Haiku 5.5`. If family or model is unavailable, use default agent model.

## Delegate and review

Keep ownership of scope, coordination, integration, and final review. Handoffs state goal, context, allowed files/scope, constraints/contracts, expected output, and requested checks/evidence. Give files one owner; sequence dependent work. Request a ≤120-word status: outcome/findings, file references, evidence/checks, blockers. No full logs or diffs.

Inspect actual changes and evidence, not summaries. Check request, contracts, and edge cases; don’t rubber-stamp. If gaps remain, send specific fixes to the owner and review revisions. If none, state evidence reviewed.

Run permitted checks that materially improve confidence. Don’t add or run tests unless user asks. Report checks run or skipped, verified outcomes, and material risks.

## Final examples

- Inline: “Changed `X`. Self-reviewed and fixed `Y`. Check: `Z`.”
- Delegated: “Completed `X`. Reviewed agent changes; fixed `Y`. Checks: `Z`.”
