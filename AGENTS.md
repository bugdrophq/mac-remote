# Mac Remote

Build a native macOS menu bar host and iPhone client in one repository. Follow the [MVP plan](docs/mvp.md) in order. Use one implementation session and one physical operator. The first change creates the actual apps and UI test target. Keep the project independent of other local checkouts.

## Scope and authority

- For an explicit request for autonomous development, use [$autonomous-work](.agents/skills/autonomous-work/SKILL.md). A review, a plan or a fresh checkout by itself authorizes no device or GitHub actions.
- Read the [experiment log](docs/experiment.md) before resuming. Check the worktree and preserve existing edits. Confirm outstanding decisions from section 2 of the plan together. Reuse approvals within their stated scope and test window. Keep owner decisions and device identity private.
- Distinguish local work, physical installs and foreground control, pairing approval, pushes, PR creation, ready status and merges. Respect the actual authorization for each. No distribution or releases are planned.
- Start with one awake, unlocked Mac and one designated physical iPhone. Verify model and current connection each run. Select the exact destination locally. Stop on ambiguity. USB is for Xcode and power. Verify the product uses the local network.
- Keep discovery and authenticated, encrypted sessions on the local link. Require an expiring, single-use invitation, matching verification and explicit owner consent for pairing. Grant control separately from viewing. No automatic approval path, cloud relay, login-screen interaction or production credential handling.

## Physical tests

Use the existing Mac login with disposable content. Close active mirroring before camera tests. Use Calculator, a scratch TextEdit document and a harmless local browser page. Leave unrelated windows, drafts, devices and settings alone. Keep the owner present for initial permissions and pairing. Act on the expected in-app pairing confirmation only within the agreed scope, for the designated phone and a fresh invitation with matching verification codes. Leave OS permission and sign-in dialogs to the owner.

During remote interaction tests, send input solely through the phone UI. Observe the resulting Mac state independently, then verify the updated phone image. Keep setup actions separate. Distinguish unit, simulator, physical and owner-observed results. Test a realistic failure and recovery for each change.

If the operator returns, the expected target changes, an unexpected prompt, OS permission or sign-in dialog appears, the device locks or an unknown peer attempts pairing, cease test input immediately. Release any held input safely, end sharing when safe and report the interruption. Do not click through unexpected prompts. Continue independent offline work when possible.

## Public evidence

Update [docs/experiment.md](docs/experiment.md) with the tested revision, expected and observed behavior, failures, retries, human interventions and the next action. Keep raw evidence in ignored local storage. Never commit personal paths, device identifiers, signing details, QR payloads, verification codes, screenshots or raw logs. Inspect the complete diff and PR text before publishing. Report outstanding hardware checks explicitly.
