# Mac Remote execution checklist

**Goal** — From another room, open the unplugged iPhone app, reconnect over the LAN to an awake Mac, read and scroll a page, follow a link, switch to an editor, correct text and disconnect safely. Record every trip back to the Mac.

Use this checklist with the [MVP specification](mvp.md), [test procedures](../README.md), [experiment log](experiment.md) and [handoff checklist](../.agents/skills/autonomous-work/handoff-checklist.md). The original four changes describe the implementation. Phases 0–6 below track delivery and acceptance of that implementation.

**Next up — desktop step 5.** The owner tried to select Safari’s address bar. The local article guard refused click 4 and ended control. Review how to handle a verified tap on a restricted browser control before another handheld session. Keep automated Safari repeats paused and acceptance open.

## Active plan

Keep this as the single checklist. After each work block update **Next up**, tick only verified items and append the tested revisions, evidence, failures and next action to the [experiment log](experiment.md). Mark blocked or deferred items with the reason. Reopen checks invalidated by a change. Use the earlier phases below as the evidence record.

### Desktop control

**Goal.** Work from the reviewed plan at fd5a2b0. The first useful result is a real tap on a browser icon in the Dock from Calculator, followed by a working click in the browser and a return to Calculator. One explicit Mac decision covers the session. No preselected app list, custom launcher or per-browser adapters in desktop mode.

**Choice on the Mac.** Keep view only as the default and retain selected-window control. Offer **Control Entire Desktop** separately on a live, confirmed main-display share with a compatible paired phone. Explain that it allows opening and operating ordinary apps, including apps with private data, across Spaces on the one unlocked display. Show the active scope on both devices with local Disable Control and Stop Sharing always available. Changing scope requires a fresh local decision. No upgrade through Request Control, app switching, old clients or saved trust. Disconnect ends this permission. Independent reconnect from another room is a separate decision.

**Test boundaries.** One operator may select the normal desktop grant for the verified phone on the cleared rig. First use Calculator, the Dock and a disposable local page in the existing safe browser. Only after step 2 passes, expand to scratch TextEdit, a disposable Finder folder, menus, two cleared Spaces and installed Chrome in an isolated session. Never open a personal browser session, use accounts, touch unrelated content or approve OS dialogs. If a safe Chrome session cannot be established, record that gap. No additional app installs, OS or network changes, publication or optimization.

- [x] **1 · Make a miss recoverable.** In selected-window mode, ignore only a valid single tap clearly outside the approved window but inside the shared display, with stable focus and nothing held. Verify geometry and session before delivery. The failure label alone is insufficient. Show “Outside the selected window” briefly. Advance the sequence once with an ignored result distinct from delivery, never retry. Keep uncertain hits, stale commands, invalid actions and interrupted drags subject to existing safeguards.
  - **Pass** when a phone tap on inert background changes nothing and the next valid tap works exactly once on the same grant. Check both reports, unchanged focus and rejection of duplicate or unsafe packets.
- [x] **2 · Prove the Dock path.** Separate Mac authorization from the gesture hint. Preserve selected-window filters and checks. Use the same desktop path in the product and tests, without fixture-specific app logic.
  - **Before any live desktop grant**, independently review the change and test denial in view only, incompatible clients, stale commands, wrong display, takeover, lock, secure input, unexpected dialogs, loss during drag and attempted remote interaction with host consent or safety controls. Exercise sensitive cases with synthetic inputs. Stop input on uncertainty, release held input once and require fresh approval. Stop sharing and clear the image on lock, unsafe capture, Stop or disconnect.
  - **Switch safely.** Resolve the visible Dock icon and expected application identity before acting. Invalidate prior input before the switch. Discard queued touches and text drafts. Accept only the expected activation and a stable verified destination within a bounded wait. Wrong, ambiguous or unsolicited focus changes and timeouts end control. Repeat the same checks for other transitions as support expands.
  - **Require a fresh picture.** Current display readiness is once per stream. Reuse a fresh stream and input grant under the same desktop permission, or require an equivalent destination-specific display acknowledgment. Old frames, delayed taps, keystrokes and acknowledgments must never carry over. No blind clicks or replay. Prove those cases offline before live use.
  - **Pass** when the physical phone activates a browser through the real Dock, follows a local link and returns to the original calculation without Mac assistance or another approval. Verify the foreground, returned pixels and a fresh working tap after each switch. Check Disable and Stop. Keep cold launch separate from activation. Do not expand until this passes.
- [ ] **3 · Complete everyday interaction.** Verify a cold launch using a safe app and the original Chrome Dock case when isolated. Reuse Direct touch, Trackpad, zoom and two-finger pan. Explain scrolling and panning in desktop mode. Exercise a menu, a disposable Finder folder, scroll to a landmark, follow a local link, type and correct a fresh sentence, move and resize the scratch window. Recheck focus before keyboard input. Try switching between two existing Spaces via Mission Control using supported system actions.
  - **Pass** each action only with visible results on both devices. Record explicit Spaces navigation separately from activating an app on another Space. Leave unsupported paths open without blocking the core route.
  - [x] Edit and correct a fresh line from the physical phone. Switch from scratch TextEdit to running Calculator on a different Space via the real Dock and verify fresh taps.
  - [x] Resize the blank scratch window smaller and larger, then move it 100 points right. Verified Mac bounds and fresh phone images at cbf0f03. Return failed on cbf0f03. A fresh leftward drag passed on 4282cf9. The cause of the earlier refusal is unknown.
  - [ ] Cold launch needs an eligible icon that stays in the Dock after Quit. Chrome needs a genuinely isolated session. A menu, Finder, true two-finger travel and direct Space selection remain separate.
- [ ] **4 · Demonstrate safe interruption and repeatability.** Physically test Disable, Stop during a scratch drag and app disconnect. Verify no held input, stale picture after Stop, replay or inherited grant after saved reconnect. Run the integrated route three consecutive times with fresh results on the same candidate. Reset the count on failure. Report missing Phase 5 cases separately.
  - [x] Disable in the browser round trip. Stop while a title drag was in progress on 4282cf9. Checked accepted movement, release requested, no drop and unchanged bounds after lift.
  - [x] Desktop route at 3/3 on 25432f3. Correct a fresh sentence → Calculator → Safari link → Calculator → active disconnect → saved reconnect with no view or control. Verify Mac and phone separately. A runner launch failure earns no credit.
  - [x] Rechecked Disable Control and Stop on 25432f3. View only retained the live image. Stop cleared it and the phone disconnected.
  - [ ] Safari → blank editor. On one Space the 9818e9e rehearsal failed the browser window check after the link and before the Dock tap. The disconnected check at arrival did not reproduce the failure. Pause live repeats pending new evidence. The reverse direction across Spaces is also unproved. The unbound hidden editor palette prevents safe offscreen identification. Keep the blank-document requirement.
- [ ] **5 · Owner trial.** After a single Mac grant, stop automation. The owner unplugs USB and works from another room. Disconnect and verify teardown. Record any trip back to the Mac, assistance, unexpected loss or touch confusion. Stop for feedback. These trials cover a session started at the desk.
  - [ ] Next usability check on one Space. Start in the blank editor, enter and correct text, switch through the Dock to Calculator, scroll and follow the local Safari link, then return to Calculator. On a drop preserve both reports before a restart.
  - [ ] Full acceptance remains open. Open the browser via the Dock, read and follow a link, switch to the editor on another Space, edit text and return.

**Evidence and rollback.** Keep each step local and independently reviewed. Run local tests, signed builds and relevant physical checks on the designated phone. During measurement only the phone UI supplies input. Compare Mac observations with fresh phone pixels and redacted outcomes. Record tested revisions, first failures, interventions and remaining gaps in the experiment log. Halt live work on unintended input, broader access, a prompt, takeover or failed release. After two unexplained failures isolate offline. Retain the G4 signed pair and restore it with sharing off if necessary. Verify saved trust, sharing off and no control after rollback.

### Preserve control across ordinary gestures

**Goal.** After entering digits, pinching out and back in, a one-finger swipe must leave the same grant, same switching order and same calculation intact. A subsequent single tap must work exactly once. A real loss of control must explain how to request a new decision. Start from 7ed0472 and retain the signed 0cb4d50 pair for rollback. One operator, local changes only.

- [x] **G0 — Establish the failure.** The owner saw view only. The Mac recorded six handled clicks and one timely, unsupported scroll. The owner independently confirmed scroll at command 7 in the phone report before returning the phone.
- [x] **G1 — Define permitted input at grant time.** Derive a small input mode from the Mac sink that enforces the existing restriction. Send it on each grant, including after a switch. Never infer capabilities from localized app names on iOS. Use tap only, reading (tap and scroll), editing (keys, clicks and drag) or full input. Default missing or unknown modes to tap only. Hide unavailable tools. Reset on revocation or stream change. Test old/new message decoding, size and unknown values. Neither the hint nor the request path may authorize input. Preserve Mac refusal of unexpected packets, stale grants, invalid targets, takeover and timeouts.
- [x] **G2 — Keep unsupported gestures local.** In Direct touch on a tap-only target, route one finger to viewport pan when zoomed. At Fit absorb swipes without a click. Choose the route at touch-down through final lift. A long hold on a tap-only surface must do nothing. Pan locally while viewing, including when a second contact lifts early. Keep one-finger Trackpad motion local, pinch and two-finger pan local, normal scroll and drag on capable targets. Explain the active mapping in the drawer. Test zoom/fit edges, second contact, cancellation, grant and mode changes, and first tap after a pan. Require zero commands and no receipt change for local motion.
- [x] **G3 — Make recovery visible.** In live view only, show Request Control in the drawer and point to it after a drop. Only offer it on a supporting Mac. Use a Mac-issued nonce for each authenticated view-only interval. Accept it once. Expire the prompt after 30 seconds, on dismissal or when the exact offer is lost. Invalidate pending requests even within a stream. Keep this change independently reversible. Show a passive inline prompt on the Mac and explain on iPhone that Mac approval is required. Reuse the normal named, revalidated grant. No automatic regrant, replay, app activation or restoration of cleared destinations. Ignore duplicates and stale requests. Clear pending state on grant, switch, Stop, disconnect and suspension. Test with no request support, a changed target, a genuine refusal, a fresh explicit grant and no inherited input.
- [x] **G4 — Physical regression.** After independent code review, local tests and signed builds, verify rig and saved trust. With the phone back on USB, use the real app grants and disposable Calculator plus blank TextEdit. Drive input only through the iPhone. Exercise Fit, zoom, one-finger swipe on the image, visible pan and a new calculation. After six handled taps, pinch out, pinch in and swipe. Check the same diagnostic grant label, switch order and six sent and acknowledged commands. Require exactly one new click on the next tap, the Mac result and two fresh phone readings, then switch to TextEdit and back. Exercise an actual loss, request while view only, verify no control until explicit approval, a new result and Stop clearing. Keep failures and evidence separate. Never install over unread incident evidence or interrupt owner use.
- [ ] **G5 — Owner trial.** Reset only disposable content, keep sharing off until ready. Hand over with automation stopped. Repeat the original gesture sequence unplugged, compare both modes, try two-finger travel with staggered lift, edit on the other Space and return. Record any Mac assistance. Disconnect and verify teardown. On a drop preserve both reports before retry. No claim about earlier drops or independent remote recovery without evidence.

**Stop or roll back** on a misdirected command, input after loss, broadened consent, or unexpected activity. Follow AGENTS.md. After two unexplained physical failures stop that case and isolate offline. If needed restore the retained matched pair with sharing off, preserving trust. Verify saved authentication with sharing and control off after rollback. Leave LAN disruption, optimization and publication deferred.

### Diagnose control loss

Follow the [diagnostics design and test cases](diagnostics.md). The handheld repeat follows G5 above. Keep each checkpoint local with an independent read-only review. Use the paired builds at client 9e59580 and host fc92bb5 as rollback. Keep the consent and targeting rules intact.

- [x] **D0 — Establish the baseline.** Two drops in one stream, one retained error. Trace the code paths and review the plan. No individual attribution yet.
- [x] **D1 — Record the Mac decision.** Add typed outcomes to the existing hit, delivery and timer checks. Done when fixture failures identify the first failed check, preserve normal behavior and release held input exactly once.
- [x] **D2 — Connect the phone evidence.** Add gesture summaries, grant labels, optional reason delivery and a view-only explanation. Done when two losses in one loopback stream can be matched independently, including the timer case, with no stale reason or inherited input.
- [x] **D3 — Recover and audit.** Start with bounded in-memory histories. Test redaction, keyboard timing suppression, overflow, clearing and recovery before quit. Defer persistent storage unless needed. Done when a reviewer can identify injected causes and spot missing evidence from the sanitized records. Verify retrieval from a signed phone with synthetic data before real incidents.
- [x] **D4 — Prove it on the rig.** Use the real iPhone and Mac for a known success, safe refusal, regrant, explicit disable, Stop and recovery. Done when the two reports agree with independent observations, the phone explains each change and the session ends safely. Mark any skipped negative check explicitly.
- [x] **D5 rehearsal.** Calculator to TextEdit on another Space and back passed on the physical phone.
- [ ] **D5 — Return to C1–C3.** The owner tests unplugged. Done when the task outcome and any Mac assistance are recorded, and a drop can be explained or the missing evidence named. Keep any product fix separate and verify it before claiming resolution.

### A — Find the shortest useful route

**Owner of work** — Codex, using the existing apps and physical phone. Start with evidence already collected. Spend at most one short diagnostic session on new comparisons before deciding what the owner can try.

- [x] Separate existing results. Calculator → editor → Calculator worked on one desktop and across two Spaces. Direct browser scrolling and navigation passed at `9def2b7`. Two earlier three-app runs finished, with independent answers 783 and 696. Switched browser validation still fails intermittently. See [run history](experiment.md#2026-12-27--phase-5--swipe-delivery-and-integrated-acceptance-at-9def2b7).
- [x] **A1 — Trace one input end to end.** Follow a swipe and a tap from phone coordinates through the session grant, target validation, delivery and returned image. Mark which checks protect all users, which restrict the disposable fixtures and which only grade the test. Identify the smallest shared path already available. No rewrite.
- [x] **A2 — Choose the minimum comparison.** Use the table below. Record each outcome as verified, blocked or deferred. Change one variable at a time. Skip a case if it needs new software, a new grant scope or a special product path.
- [x] **A3 — Decide what to hand over.** Pick one useful task that can run safely on the current pair of builds. If only a specific app or test reader fails, set it aside. If input goes to the wrong target, content escapes the selected scope, or Stop fails, halt live work and fix that first.

| Question | Smallest check | Evidence that answers it |
|---|---|---|
| Can the phone navigate and edit across Spaces? | Reuse the two-window round trip. Refresh once on the candidate builds in B. | Same result on return, exact edit on both devices, no local focus help. |
| Can a page be read and scrolled directly? | Reuse the single-window and direct-display evidence. Refresh the direct path only if needed for handoff. | Visible heading moves, the link reaches its destination and the Mac and phone agree. |
| Does switching matter? | Compare direct, same-Space switch and cross-Space switch using the same page. Keep switched browser attempts paused until a supported fix is reviewed. | Record where the first refusal occurs. Direct and switched capture validate different things. |
| Is scrolling generally affected? | Prefer a disposable long document with two visible landmarks if an existing permitted path supports it. | The Mac and phone show the second landmark after a swipe and the first after reversing. A receipt alone is insufficient. |
| Is the browser or page the variable? | Only if it changes a decision, try one simpler local page or an already supported, installed and authorized browser. | Compare the same read, scroll and link task. A second browser is optional. |

The current local Debug setup restricts browser input to the bundled Safari page. Its scratch editor starts empty and rejects scroll events. Record those limits instead of adding another browser adapter, installing tools, changing build modes to evade restrictions or treating a denied gesture as a general scrolling failure.

**Done when** the log names one safe handoff route, the evidence for choosing it and any capability it leaves untested. An unexplained browser issue can stay open.

### B — Simplify only what blocks that route

- [x] **B1 — Decide whether code is needed.** Default to the existing approved-window path. If the chosen task already works, go directly to B3. An automation miss belongs in the test evidence. A new dependency or app-specific workaround needs a demonstrated benefit to the room-away task.
- [ ] **B2 — If blocked, make one narrow change.** Skipped for now. The two-window route already exists. Prefer the existing display mapping and native input delivery. Keep app-specific test setup and pixel recognition out of ordinary input handling. Keep verified foreground, window identity, capture boundaries, grant freshness, time limits and input release. Reject uncertain input immediately. Never replay it after recovery.
- [x] **B3 — Verify the chosen route.** Record both revisions. For every route check view-only denial, explicit grant, the task result on the Mac and in fresh phone pixels, disconnect and clearing. Saved reconnect must restore authentication with sharing and control off. For two windows, reuse the physical round trip with a new result, phone-driven switch, exact edit and return. For one editor, verify typing and correction. For direct reading, verify scroll and link arrival. Run affected local tests and independent review for changes.
- [ ] **B4 — Choose the fallback.** Skipped because the round trip passed. If switching fails safely, use one verified editor window for a narrower trial. Apply B3 to that route independently. Record the additional Mac setup and missing coverage. Stop if no safe route works.

**Done when** the chosen route works on the candidate builds, its refusal or disconnect behavior is verified, and the operator can explain exactly what needs Mac-side help. Keep a local checkpoint with the evidence and rollback pair. No new framework, service or general-purpose test app.

### C — Early handheld trial with the owner

**Handoff** — Codex prepares the cleared desk, checks the paired phone and establishes the normal session while the owner is ready. The owner takes over the phone. Stop automation before handoff. Never leave a live grant waiting for someone.

- [x] **First feedback.** Owner reported a small desktop, no apparent pointer movement and difficulty panning. Disconnect confirmed on return. Unplugged task completion was not established.
- [x] **New controls on the physical phone.** Full-height landscape, swipe-up drawer, relative pointer, direct taps, pinch, margin pan, Fit, keyboard and both switches passed. Two-finger tap isolation passed separately.
- [ ] **Hands-on pan.** In landscape zoom in, lift, then move two fingers together on the picture. Check that the image moves without changing scale, clicking or scrolling the Mac. Repeat in portrait. Try Trackpad with one finger and compare with Direct touch.
- [ ] **C1 — Start at the desk.** Confirm the current session requires a Mac-side share and control decision. Record that assistance. Unplug USB while the app is open and confirm a fresh change is visible over the LAN.
- [ ] **C2 — Work from another room.** Try a fresh calculation, switch to the editor on the other Space, type the result into a sentence, correct a word and return. For an editor-only trial, write and correct a new sentence. Try pinch, true two-finger pan, a precise tap and Fit. Record any skipped action or local intervention.
- [ ] **C3 — Close each session.** Disconnect from the phone. Check image clearing, input release and the Mac's off state. If trying saved reconnect, record where it stops and leave sharing off.
- [ ] **C4 — Try reading if available.** After C3, use only a separately verified direct browser session with a fresh explicit grant. Read the departure time, scroll to the boarding heading and follow the link. Record the destination and whether the text was comfortable to read. Repeat C3. Skip this task if blocked and preserve the editing result.
- [ ] **C5 — Debrief.** Ask what felt awkward first, what needed help and whether the owner could finish the intended task.

**Done when** the owner has tried the route and the log records completed, assisted, failed and skipped tasks plus the highest-priority obstacle. A session started at the desk proves only that mode of use. **Pause for owner feedback.** Keep performance work deferred until the Phase 6 owner trial and feedback.

### After feedback — Close the remaining gaps

- [ ] Rank fixes by whether they prevent finishing the room-away task, require walking back, or make an everyday action difficult. Address the highest-impact problem first and rerun only its affected checks.
- [ ] Treat independent room-away reconnect as a separate product decision. Saved pairing currently authenticates a connection. Starting a new view and granting control still require the Mac. Any change to that consent model needs explicit review and authorization.
- [ ] Keep [Phase 5](#phase-5--integrated-acceptance) and [Phase 6](#phase-6--handheld-owner-trial) open. Resume the failed integrated case only with a supported fix and independent review. Keep supervised LAN interruption deferred until authorized. Report any remaining gaps before claiming MVP acceptance.

## How to run each phase

- One implementation session operates both devices. Use [AGENTS.md](../AGENTS.md) for scope, setup and stop conditions. Keep standing permissions and device details local. The checklist grants no access.
- Before physical work verify the exact wired iPhone, unlocked Mac, safe visible content, signing and the session scope. Use saved trust first. Only a fresh pairing needs the rear camera aligned with the display.
- Handle routine preparation and cleanup using Computer Use with sharing off. During measurement, drive the actual product through the physical phone UI. Independently observe the Mac, then check returned phone pixels. Keep automated, replay, simulated and human results distinct.
- Use the smallest change that resolves a demonstrated gap. Test the positive case and a credible failure. After two unexplained physical failures of the same case, pause that case, report the reproduction and continue independent work. Keep failures and interventions in the log.
- At each checkpoint, build affected targets, run relevant checks, review the entire diff and obtain independent read-only review. Fix findings and rerun affected cases. Prepare focused draft PRs at meaningful boundaries within publication authority. Include tested revision, evidence, open gaps and rollback. Verify required checks and merge authority separately. Keep dependent work local if needed.
- End every run with held input released, sharing and control off, trust preserved unless testing revocation, and disposable content cleaned up. Record the next action. Keep a known-compatible host and client pair. If display or switching safeguards fail, stop sharing, restore both verified builds and return to single-window operation. Preserve the failing revision and evidence.

## Phase 0 — Foundation

- [x] Physical baseline established for three optical scans, cancellation, pairing, reconnect, revocation rejection, Calculator streaming and taps, TextEdit correction, scrolling, window movement and Stop. See the [run history](experiment.md) for limitations.
- [x] Verify the pairing, view and control branches are ancestors of recovery and compare integration with main.
- [x] Rebuild the signed host, phone and UI runner in separate build directories. All 40 local tests passed with private fixtures at `61479a9`.
- [x] Review the foundation diff against main. Remove obsolete diagnostics that no longer help reproduce a failure. Keep private artifacts out of commits.

**Done when** the integrated baseline is reproducible and reviewed, with unresolved hardware cases visible. Prepare foundation PRs in pairing, viewing, control and recovery order where practical.

## Phase 1 — Full desktop

- [x] Confirm a cleared test desktop and authorized display scope. Verify a fresh saved reconnect, explicit sharing, view-only denial and a separate named grant.
- [x] Repeat the cleared-display keyboard case with a new private, local blank editor. Compare the draft and correction exactly on both devices with the phone keyboard hidden. Require both fresh visible changes. Clean repeat passed at 23c294e.
- [x] Verify a new Calculator result, including an accurate zoomed tap. Scroll the local article, follow **Cross the bay** and verify the arrival fragment on the Mac and **Juniper Harbor** on the phone.
- [x] Verify cross-app focus loss, draft cancellation, fresh approval and Stop. Stale packet rejection is covered by loopback.
- [ ] Exercise focus loss between two disposable windows in one app if the second window can be isolated. Deferred to preserve the one-document rule.

**Done when** the full display supports these real interactions and safe termination. Separate sessions are acceptable here. Window-only passes do not establish desktop coverage. Checkpoint the desktop PR.

## Phase 2 — Applications and Spaces

Start transfer work only after physical Phase 1 focus-loss and fresh-grant recovery checks pass.

- [x] Require explicit approval for each destination within the live session. On a phone-requested switch, release held input, invalidate the prior grant and reject queued actions. Keep the unexpected-focus stop rule.
- [x] Prepare two cleared Spaces off-stream. Start with approved apps on different desktops. Suspend input and video during transitions. Require no unrelated frames during switching. Verify the exact destination, a fresh displayed frame and a valid new grant before accepting input. Abort safely on ambiguity.
- [x] From the phone, calculate on desktop A, switch to B, type the result and return to A. Independently verify the original result, the edit and absence of input on the wrong desktop. Clean up only test Spaces.

**Done when** the phone completes the round trip without local focus assistance and no stale action crosses targets. Checkpoint the navigation PR.

## Phase 3 — Essential interaction

- [x] Prove single-click, double-click, right-click, precision targeting and moving a disposable window.
- [ ] General drag and drop and minimize/restore remain deferred. The target must stay visible and in front. Do not weaken that guard for file transfers or hidden windows.
- [x] Verify pinch, margin pan, Fit and accurate taps before and after Fit.
- [x] Check targeting after orientation changes in both directions.
- [ ] Check true two-finger pan and tap accuracy by hand. The automated margin gesture uses one finger.
- [x] Verify deletion, Left, Right, typing after shortcuts, Select All and Undo in disposable content.
- [x] Verify Return and Tab in the editor. Keep the toolbar compact.
- [ ] Up and Down and visible Escape dismissal remain unverified. An Escape receipt on a blank document only proves dispatch.

**Done when** an everyday editing and navigation task succeeds entirely from the phone. Log any nonessential deferral with its reason. Reserve gestures unavailable to public automation for supervised physical proof. Checkpoint the interaction PR.

## Phase 4 — Recovery

- [x] On the integrated build, verify backgrounding, reopening, explicit saved reconnect and host restart. Preserve the earlier three physical restart passes.
- [x] Interrupt a drag and typing. Verify release, image clearing, no replay and no inherited grant. Check revocation rejection against existing evidence and repeat only if affected and authorized.
- [ ] Track supervised phone-only LAN interruption separately until authorized. Leave USB and the Mac network alone.

**Done when** routine interruptions recover safely and deferred cases are explicitly identified. Saved trust authenticates the phone. Unattended control after reconnect requires a separate design and authorization. Checkpoint the recovery PR.

## Phase 5 — Integrated acceptance

Run with fresh content each time. Connect, verify the desktop, calculate, browse and follow a link, switch to the editor, type and correct a sentence containing the result, select and undo, move a window, switch Spaces and return, disconnect and reconnect. After reconnect, verify authenticated state, sharing off, no inherited grant and no replay. End the run there. Record the initial Mac grant as setup. Any later grant starts a separate session. Record each run in the log.

- [ ] Run 1 — reset after independent complete passes (783 and 696) on earlier revisions
- [ ] Run 2
- [ ] Run 3

**Done when** three consecutive runs pass without local assistance during the measured actions. Record independent Mac and phone evidence, any interventions and cleanup. Restart the count after a failed run. Checkpoint integration fixes and acceptance documentation.

## Phase 6 — Handheld owner trial

- [ ] Reuse the early trial evidence for unchanged tasks. Record exactly which actions required Mac-side assistance.
- [ ] Verify the full goal with USB unplugged. From another room open the app, reconnect, obtain the authorized view and control, navigate apps and Spaces, read and follow a link, edit text and disconnect without a trip back. Keep this open if the current consent model requires local help.
- [ ] Verify any remaining physical gestures, record owner feedback and confirm the Mac and phone end in a safe state.

**Stop here.** The owner evaluates usability. Report the result of a preauthorized handheld session separately from an independent reconnect in another room. Do not claim complete MVP acceptance while required checks such as LAN interruption remain deferred. Keep optimization, extra services and distribution out of these phases.
