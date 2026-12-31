---
name: agent-timeline
description: Track long-running, multi-stage work automatically on the local desktop. Use for implementation with testing, investigations, deployments, monitoring, explicit progress requests, and tasks that grow complex. 长任务、多阶段开发与验收、排查、部署、持续跟进或明确要求跟踪时自动使用。短问答、单步小改、单纯查进度跳过新建。
---

# AgentTimeline

Use the installed local command below in the main conversation. Track one task across follow-ups, including work delegated to others. Use the user's language for the title, steps and updates. Respect requests to turn off tracking. If execution is unavailable, continue the underlying work and report progress in chat.

```
{{command}} start {{source}} "Review export" "Inspect" "Fix" "Verify"
```

Replace the example with short, sanitized descriptions. Keep the returned task ID for this conversation. Never include raw prompts, customer names, credentials, internal URLs, file paths or logs. Omit step arguments when the plan is unknown. In the commands below, replace ID with the returned ID.

- Update on a verified milestone or resume. The number counts completed steps in order. With no plan use 0 and describe the current action.
  `{{command}} update ID 1 "Applying the fix"`
- When the plan changes, supply the completed count and the entire ordered plan.
  `{{command}} plan ID 1 "Inspect" "Fix" "Verify"`
- Use `{{command}} block ID "Test service unavailable"` only if work has actually stopped.
- Use `{{command}} wait ID "Which release should I test?"` only when the user must answer to proceed. Ask that same question in the final reply. For an ongoing check, an internal decision or a recoverable error, keep working. Resume with update when answered.
- When all requested checks pass, use `{{command}} done ID "Verification passed"`. On cancellation use `{{command}} stop ID`. Read back with `{{command}} show ID` before reporting the final result.

Keep task state consistent with the actual result. Reuse the existing ID when retrying updates. Send progress through this command only for the current task.
