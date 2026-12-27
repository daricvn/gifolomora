---
name: review
description: Review code or a change for intent gaps, bugs, edge cases, security, and missing tests. Use when asked to review.
---

# Code review

Review requested scope. Inspect diff and nearby code; use repo guidance as needed. Treat request/spec as intent; if absent, mark alignment unverified. Don’t edit code.

Check, in order:
1. Acceptance criteria and intent alignment.
2. Error and edge cases: empty, missing, invalid, unexpected input.
3. Data flow, state changes, side effects.
4. Security, privacy, performance bottlenecks.
5. Test and documentation gaps; suggest smallest useful test additions.

Also check overengineering: apply YAGNI, KISS, DRY. Flag needless abstraction, complexity, or duplication only with concrete cost; suggest smallest simplification.

Before verdict, run second pass over every candidate finding: reopen cited code, confirm trigger and impact, check nearby callers/tests, and ensure issue isn’t already handled. Verify low-confidence claims against evidence; drop claims you can’t substantiate. Report only verified findings.

Report only actionable findings. For each, give severity (Critical/High/Medium/Low), precise file:line, failure condition, impact, and concise fix. Calibrate severity by impact: Critical severe/widespread; High serious; Medium material/bounded; Low minor/rare. Order by severity. Say “No findings” if none. Mention scope limits when review incomplete.

Output examples:

```text
High — [src/cache.dart:42](src/cache.dart:42): Missing cache key lets one user receive another user’s data. Include user ID in key.
```

```text
No findings. Reviewed changed files and relevant call sites.
```

Use short, user-friendly shorthand. Keep findings clear and transparent. For vulnerabilities or critical issues, use plain, unambiguous language; state exposure and impact directly.

If change spans more than 9 files, split review by coherent area and delegate areas to subagents when available. Give each agent its scope and same review order. Consolidate, remove duplicates, and verify findings against code before reporting.
