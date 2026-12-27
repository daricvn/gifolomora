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

Review the sub-agent's actual code diff and contracts against the request and edge cases; don’t rubber-stamp. Keep code review scoped to changed hunks—do not pull full files, raw test logs, or heavy artifacts/images into the main context.

Delegate execution, verification, and failure diagnosis: have the owning leaf agent (or a verifier sub-agent) run tests/builds, reproduce failures, run diagnostic commands/probes (e.g., inspecting CLI/binary output, logs, test resources, or images), and return root-cause findings + pass/fail verdicts with exact references. If a check fails or gaps remain, do not investigate or debug inline—delegate the diagnosis, fix, and re-check to the owner, then review the revised diff.

## Final examples

- Inline: “Changed `X`. Self-reviewed and fixed `Y`. Check: `Z`.”
- Delegated: “Completed `X`. Reviewed agent changes; fixed `Y`. Checks: `Z`.”