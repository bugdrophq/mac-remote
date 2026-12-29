# Mac Remote

Build a native macOS menu bar host and iPhone client in one repository. Follow the [MVP plan](docs/mvp.md) in order. Use one implementation session and one physical operator. The first change creates the actual apps and UI test target. Keep the project independent of other local checkouts.

## Scope and authority

- For an explicit request for autonomous development, use [$autonomous-work](.agents/skills/autonomous-work/SKILL.md). A review, a plan or a fresh checkout by itself authorizes no device or GitHub actions.
- Read the [experiment log](docs/experiment.md) and, if present, the private `.local/operator-scope.md` before resuming or asking about approvals. Check recorded approvals against the owner's latest instructions, scope and expiry. Reuse valid approvals and bundle only unresolved decisions from section 2 of the plan. Check the worktree and preserve existing edits. Keep owner decisions and device identity private.
- Distinguish local work, physical installs and foreground control, pairing approval, pushes, PR creation, ready status and merges. Respect the actual authorization for each. No distribution or releases are planned.
- Start with one awake, unlocked Mac and one designated physical iPhone. Verify model and current connection each run. Select the exact destination locally. Stop on ambiguity. USB is for Xcode and power. Verify the product uses the local network.
- Keep discovery and authenticated, encrypted sessions on the local link. Require an expiring, single-use invitation, matching verification and explicit owner consent for pairing. Grant control separately from viewing. No automatic approval path, cloud relay, login-screen interaction or production credential handling.

## Physical tests

Use the existing Mac login with disposable content. Close active mirroring before camera tests. Use Calculator, a scratch TextEdit document and a harmless local browser page. Preserve unrelated work, devices and settings. Keep the owner present for initial permissions and pairing. Act on the expected in-app pairing confirmation only within the agreed scope, for the designated phone and a fresh invitation with matching verification codes. Leave OS permission and sign-in dialogs to the owner.

For browser tests, open the bundled reading trial or a verified disposable HTML file directly. Keep navigation within local files and page anchors. Do not start a web server for test pages, even on loopback. A helper can trigger a protected macOS prompt.

Reuse one signed host location for live tests. Keep rollback builds closed. After changing builds, discard old Computer Use handles and helpers that reference them. Even a status check can reopen a previous copy. Verify one running host at the intended path before connecting.

Take responsibility for authorized desktop preparation and cleanup. With sharing off and within the approved scope, use Computer Use to hide or minimize unrelated windows, close test apps and disposable windows, and verify the intended target. Never discard unsaved work. Routine clutter and expected focus changes during setup do not require owner action. Stop on unexpected target changes. Check capture scope separately and continue other authorized work if a test is blocked.

Handle authorized local setup independently within the privacy limits and stop conditions in this guide. Inspect the UI and try safe, documented Computer Use alternatives before asking the owner for help. To foreground Calculator, select its verified Dock icon if available, or try Raise and a direct title-bar click. When the opt-in local Debug host offers **Bring Calculator to Front**, use it while disconnected and sharing off, then Raise the verified Calculator window if needed. On a cleared test desk, Calculator’s **Hide Others** menu action can also bring it forward while sharing is off. Verify the frontmost app independently through the menu bar or `NSWorkspace.shared.frontmostApplication` before typing or starting a control test. App-scoped button clicks in short batches with state checks can prepare Calculator even when another app retains focus. They do not prove activation.

On macOS 27.0, the system permission formerly called Accessibility is **Device Control and Data Access** under **Privacy & Security**. This permission and saved pairing do not authorize a control grant. A test operator specifically authorized to grant control may use Computer Use to select the normal in-app grant for that session. First verify the paired device, live capture scope and actual foreground target. For Calculator-only testing, use **Sharing → Allow This iPhone to Control Calculator**. Never bypass consent or the foreground guard. Leave OS permission decisions to the owner.

During remote interaction tests, send input solely through the phone UI. Observe the resulting Mac state independently, then verify the updated phone image. Keep setup actions separate. Distinguish unit, simulator, physical and owner-observed results. Test a realistic failure and recovery for each change.

If the operator returns, the expected target changes, an unexpected prompt, OS permission or sign-in dialog appears, the device locks or an unknown peer attempts pairing, cease test input immediately. Release any held input safely, end sharing when safe and report the interruption. Do not click through unexpected prompts. Continue independent offline work when possible.

## Public evidence

Update [docs/experiment.md](docs/experiment.md) with the tested revision, expected and observed behavior, failures, retries, human interventions and the next action. Keep raw evidence in ignored local storage. Never commit personal paths, device identifiers, signing details, QR payloads, verification codes, screenshots or raw logs. Inspect the complete diff and PR text before publishing. Report outstanding hardware checks explicitly.
