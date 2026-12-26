---
name: autonomous-work
description: Carry out approved Mac Remote development in sequential changes with physical iPhone checks, independent review and a resumable handoff. Use when the user invokes this skill or opts into autonomous work in this project.
---

# Autonomous work in Mac Remote

## Agree on the outcome

Read [AGENTS.md](../../../AGENTS.md), the [MVP plan](../../../docs/mvp.md) and the [experiment log](../../../docs/experiment.md). Identify the next unfinished change, acceptance cases, owner, rollback and stopping point. Apply existing approvals within scope. Bundle unresolved decisions in section 2 into one request. Continue independent authorized work while waiting. A request to plan or review alone does not start delivery.

Distinguish local development, signing and device installation, foreground control, new pairing, network interruptions, publication and merging. Check automatic effects of pushes and merges before performing them. Keep release, distribution, access changes and unrelated data outside the MVP.

## Check readiness

1. Verify the repository root, branch, upstream, current revision, worktree linkage and all edits, including new files. Preserve other work and identify the last known good revision. Check local build tools and available tests. The initial checkout contains a plan only. Create minimal native targets and shared code in change 1.
2. Before remote actions, verify repository identity, base branch, permissions, required checks, review and merge rules. Use authenticated tooling. Never print credentials or put machine-specific settings into the public checkout.
3. Before physical actions, confirm the test window, current physical model and unique local destination, signing and trust, consent, visible test content and available recovery actions. Confirm no other session is operating the phone or Mac UI. If a prerequisite is missing, report the first affected check and keep working on independent parts.
4. Before implementing the delivery plan, have an independent read-only reviewer challenge the sequence, highest-risk failure, proof and rollback. Reuse a review of the same plan if still applicable. Resolve material findings. Keep reviewers off the devices.

## Work one change at a time

- Start from the agreed base. Write the acceptance case, make the smallest useful change, then run relevant builds and unit or simulator tests. Document reproducible commands once targets exist. Use synthetic content.
- Run the physical checks for the current change in section 4 of the plan. Pair under supervision first. Use saved trust for routine runs. Apply the agreed boundaries for any re-pairing. Never add a test shortcut that bypasses consent. Keep pairing values and UI test attachments private.
- Separate local setup from remote verification. During the measured action, send all input through the phone UI. Observe the Mac independently and check the returned image. Exercise denial, disconnect or another credible failure and recovery. Keep blockers visible. A simulator or manual pass cannot substitute for an automated physical result.
- Use the [handoff checklist](handoff-checklist.md) and update the experiment log. Preserve first failures, retries, tested revisions and unresolved gaps. If results change, explain why. Stop repeated physical attempts after two unexplained failures of the same case and report the smallest reproduction.

## Review, advance and resume

Before publication, inspect the complete change against the actual merge base, including untracked files intended for commit. Obtain independent read-only review of the change, using the Codex PR review toolkit if installed or a focused review subagent otherwise. Validate findings, fix confirmed issues and rerun affected checks. If independent review cannot run, record the gap and hold publication.

Within authorization, push the reviewed branch and open one draft PR per change. Report physical evidence and remaining checks accurately. Check required CI on the final head and any queued merge candidate. Recheck the base and head before advancing. Re-review changed diffs. If merges are on hold, keep dependent changes local on a branch from the tested parent unless stacking is approved. After an authorized merge, verify the target revision and any triggered jobs.

On interruption, stop input, release held keys or buttons safely, end sharing and preserve the working tree. Roll back development changes on a separate branch from the recorded good revision if needed. Reinstall only authorized development builds. Never reset a user's work or delete a pairing to hide a failure. Before retrying uncertain external actions, read back the actual state. On resume, refresh the repository, provider state and device readiness, then repeat checks invalidated by changes to the revision or setup. Stop for the handheld owner trial before optimization.
