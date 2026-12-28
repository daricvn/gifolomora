---
name: advisor
description: Escalate a high-stakes trade-off, architecture choice, or 2+-failure debugging deadlock to one sub-agent for a bounded second opinion. Skip for routine lookups, edits, or verifiable facts.
---

# Advisor

Run **at most 1** advisor sub-agent per distinct question; do not re-ask with reworded framing.

## Model & Mode
- Pass a configured advisor/reasoning model if supported (e.g., `GPT 6.2 Sol` / `Opus 5.6` equivalents); otherwise omit and use default.
- Keep the advisor **read-only / no-edit**; only grant file/tool reads if a pointer cannot be summarized in the packet.

## Handoff Packet (no raw logs/diffs)
- **Question:** 1 falsifiable decision or failure hypothesis.
- **State:** ≤ 6 bullets of verified facts, versions, exact errors.
- **Candidate:** Current stance/A-B options (if any).
- **Check:** 1–2 assumptions most likely to be wrong (and file/symbol refs).

## Required Output (strict cap)
- **Verdict:** 1 sentence.
- **Why:** ≤ 5 short bullets.
- **Falsifier:** 1 condition that flips the verdict.
- **Missing:** Only facts needed to change it (omit if none).

## Merge
Present `Verdict` + `Falsifier`; label advisor claims as **unverified judgment** until checked against code, tests, or static/MCP tools. On timeout/error, continue with stated assumptions.