# Mac Remote execution checklist

**Goal** — From another room, open the unplugged iPhone app, reconnect over the LAN to an awake Mac, read and scroll a page, follow a link, switch to an editor, correct text and disconnect safely. Record every trip back to the Mac.

Use this checklist with the [MVP specification](mvp.md), [test procedures](../README.md), [experiment log](experiment.md) and [handoff checklist](../.agents/skills/autonomous-work/handoff-checklist.md). The original four changes describe the implementation. Phases 0–6 below track delivery and acceptance of that implementation.

**Integrated test passed 3/3** at 51b87d2. The physical iPhone completed [B9](#b9--integrated-everyday-use) with fresh inputs on the same signed builds. Recovery was available and never needed. Its physical behavior is unverified. Independent review passed. After integration, check the current phone process and proceed to [handheld acceptance](#d--handheld-acceptance) before optimization.

## Active plan

Phase 0 and the A–D checklists below replace the previous scheduling order. The earlier milestones remain a record of evidence. A pass on the restricted host does not count toward ordinary desktop acceptance. Track each failure and retest in the [experiment log](experiment.md). A blocked subcase stays open while other safe cases continue.

### Phase 0 · Integrate the existing implementation

- [x] **Inventory.** Check remote identity, main, open draft, local heads, pending edits and original physical evidence. Save a recovery point. Keep the development history, private test data and unfinished A work separate.
- [x] **Pairing.** Reconcile [PR #2](https://github.com/bugdrophq/mac-remote/pull/2) with its tested sources, checks and review. Reuse the draft if it still represents the intended foundation.
- [x] **Viewing.** Bring forward authorized capture, streaming, viewing and teardown. Verify the phone and Mac versions agree on the protocol.
- [x] **Control and recovery.** Review the separate input grant, foreground checks, cancellation and recovery together. Combine dependent changes if an intermediate state is unsuitable to merge.
- [x] **Window switching.** Reconcile the selected-window, navigation, editing, interruption and integration checkpoints. Preserve evidence of partial and failed runs.
- [x] **Handheld controls and diagnostics.** Review gestures, the full-screen layout, scoped reports and recovery behavior.
- [x] **Desktop control.** Review desktop authorization, window targeting, Dock transitions and known limitations. Keep the restricted-host evidence distinct from ordinary desktop acceptance.
- [x] **Reconcile.** Compare the merged tree to the intended implementation and account for every difference. Preserve local recovery refs, move continuing work onto current main and verify the Phase A edits survived. No release or distribution.

**For each PR** check the complete diff, branch ancestry, PR text and publication hygiene. Obtain independent review on the actual change. Verify local tests, both builds where applicable and relevant physical evidence. Address findings and repeat affected checks. Mark ready when useful and monitor CI, required reviews and unresolved feedback. Recheck the base and reviewed head immediately before merge. Respect branch protections. After merging, verify the resulting main tree and post-merge jobs. Record the PR, revision, evidence and any remaining limits in the experiment log. Distinguish absent CI from passing CI.

Keep generated test files, directory inventories, clipboard contents and raw evidence out of commits and PRs. Include only reproducible setup instructions, any reviewed test helpers and sanitized results.

### A · Prepare ordinary desktop control

- [x] **A1 Rollback.** Preserve the restricted signed host and matching client and runner. Check signatures and compare the host executable with the tested copy.
- [x] **A2 Build.** Build and sign the ordinary Debug host without the local setup flag. Retain diagnostics. Confirm the restriction is absent in the build log.
- [x] **A3 Prepare.** Compare both signed builds with the integrated tree. Rebuild affected targets and keep the known-good pair. Verify rollback preserves saved trust with sharing and control off. After any prompt, resolve duplicate hosts and verify one intended signed host, correct wired and unlocked phone, saved trust, no runner competing for input, no prompts, expected foreground and cleared display. Open the host by verified path. Inspect any pending report before replacing the client. Install matching signed builds.
- [x] **A4 Connect.** From the paired phone UI, tap Reconnect. Verify one authenticated LAN session with both sharing and control off. Exercise an already connected phone separately. Record whether runner startup or exit interrupts the app.
- [x] **A5 Operate.** Share only the approved scope from the Mac. A phone tap in view only must leave Calculator unchanged. Use the separate desktop grant, calculate a fresh result through the phone and verify both screens.
- [x] **A6 Reports.** After Stop, capture both reports. Check the same grant and counts, including an incident and its triggering gesture where available. Cover a closed report, an open scrolled report, no report and a mismatched report. Preserve evidence before clearing. Verify a mismatched report survives and the intended clear removes the report on each device.
- [x] **A7 Reset.** Operate Disconnect and Reconnect through the phone UI. Verify no inherited picture or input. Leave paired, sharing and control off. Repeat setup without owner taps, status messages or report transcription.
- [x] **A8 Review.** Rehearse a deliberate UI test failure in the disposable workflow and independently verify that the host ends sharing and releases control. Independently review setup, report handling and safeguards. Prove runner exit leaves a usable phone for handoff, or fix that step before D. Restore the verified builds with sharing off if consent or targeting fails.

#### Disposable files and assets

The operator handles setup and cleanup with sharing and control off. Rehearse this checklist in A and repeat it for each run that uses temporary content in B–D.

- [ ] **Prepare.** Create a unique, local, unsynced temporary folder outside the checkout. Create only the items needed for this run, such as a child folder, two distinct text files, a blank scratch document and linked local pages with synthetic images and forms. Keep a private inventory of the folder and expected changes. Leave measured edits, moves and saves to the iPhone.
- [x] **Rehearse.** Before B2 and B7, rehearse a clipboard change between copy and paste and interrupted cleanup after renaming, moving and saving new files. Resume from the private inventory. Verify unexpected changes are untouched.
- [ ] **Verify.** Check the starting contents and visible windows. Keep raw evidence outside the temporary folder. On success, failure or interruption, release held input, end sharing and confirm control is off before cleanup.
- [ ] **Clean up.** Close only the run's disposable documents, tabs and windows. Remove verified test files, including renamed, moved and newly saved copies, then remove empty test directories. Never follow links, remove unknown items or empty Trash. Verify the folder is gone and record the outcome. If interrupted, retain the inventory, recheck ownership and finish cleanup when safe. Record any unresolved items privately.

### B · Exercise everyday workflows

**For every box** record the build, case, input, independent Mac observation, fresh iPhone image and outcome in the [experiment log](experiment.md). Check the box only for a verified pass on ordinary desktop control. Keep failed, blocked, untested and deferred cases distinct. Record synthetic evidence separately. Use a cleared display and disposable content. Computer Use handles setup and observation. During measurement only the physical phone sends input. A local correction invalidates that attempt. A command receipt alone cannot prove the visible effect.

#### B1 · Browser

Before B1 or B9, isolate the two unexplained Safari interruptions from the restricted build offline. Record what changed or which new diagnostic distinguishes the failing check before retrying it live. Start ordinary desktop acceptance from zero.

- [x] **Address field.** From the known Safari page, tap the toolbar field. Verify focus, the Keyboard option and continued control before typing.
- [x] **Navigate.** Enter a harmless local URL, correct a deliberate typo and verify the exact destination before Return. Confirm a different page heading on both devices.
- [ ] **Cancel.** Begin a second address edit and cancel it. The original page stays put and accepts the next action once.
- [x] **Read.** Scroll down, reverse to the start, then continue to a known landmark. Verify direction and visible displacement. Follow a link and confirm its destination.
- [x] **History.** Use Back, Forward and Reload. Verify the intended page after each and a working action after reload.
- [ ] **Tabs.** Open a disposable second tab, switch both ways, close just the new tab and check the first page survives.
- [ ] **Forms.** On a local page, edit a field, pick a dropdown option, toggle a checkbox and press a button. Verify each value and one visible response with no external submission. Checkbox and ticket button passed on both screens. The field tap was refused before typing. Dropdown selection remains untested.
- [ ] **Second browser.** Repeat address entry, scrolling, link and return in isolated Chrome if available. No personal profiles, suggestions, account use or external search.

#### B2 · Keyboard and editing

- [x] **Text.** In scratch TextEdit enter a fresh sentence with numbers, punctuation and Unicode. Compare the exact result after correcting a typo.
- [x] **Keys.** Insert a line break and tab. Move the caret with arrows and delete one character. Check the surrounding text remains intact.
- [x] **Selection.** Select a word, then a longer span. Replace only the selection. Undo and redo with the expected text after each. Select All, double-click word selection and dragging across two interior words passed, including the unchanged surrounding text.
- [ ] **Clipboard.** From the phone, copy a unique synthetic selection in scratch TextEdit and paste it once. Cut and paste a second selection. Verify source and destination on both screens. Use only the Mac clipboard. Never read or log prior contents. Record only the change count before each copy or cut. Require a new count and an exact match to the expected synthetic selection. Verify the count remains stable through comparison and immediately before paste or cleanup. If it changes unexpectedly, skip the paste and leave the clipboard untouched. During cleanup, clear only the last verified test value if still current and verify removal.
- [x] **Continuity.** Switch away and back. Confirm the saved edit survives. Leave a draft unsent and switch or disconnect. Check neither window receives it. The unsent draft was discarded across suspension and reconnect. Verified the saved correction before switching and the two exact lines after returning to the same document.

#### B3 · Mouse and touch

- [x] **Direct touch.** Verify fresh Calculator results, small controls and edge targets. The ordinary desktop checks covered 801 and 623 across grants, the exposed Finder disclosure near the list edge and the Calculator Dock icon. Checked effects and action counts separately.
- [x] **Trackpad.** Move the aiming ring without clicking, tap to click and return to Direct touch. Record phone feedback separately from Mac cursor movement.
- [ ] **Clicks.** Double-click a word, then right-click a harmless selection. Verify the expected selection and context menu. Dismiss the menu and perform another action on the same grant.
- [x] **Reselect and cancel.** Verify two distinct selection ranges on both devices. Stop during a third sweep. Confirm no third drop, the previous selection intact after lift and the mouse button up. Passed on the ordinary desktop with 14c9d07.
- [ ] **Move selected text.** Drag selected disposable text to a different position, release, then move again without carrying the selection. Verify each effect on both screens.
- [x] **Miss.** Tap verified inert background. Confirm unchanged focus and no delivery. The next valid click must work exactly once without a new grant.

#### B4 · Viewport and gestures

- [x] **Zoom.** Pinch in and out around a landmark. Verify scale changes and no Mac action.
- [ ] **Pan.** Move two fingers together across a zoomed image. Verify viewport translation with stable scale, no Mac scrolling and no accidental click on staggered lift. Record margin panning separately.
- [x] **Scroll.** Perform short and long one-finger swipes in both directions. Verify the document moves and the viewport stays fixed.
- [x] **Accuracy.** After zoom and pan, tap a fresh target and verify a different calculation. Fit restores the whole display and correct tap mapping.
- [x] **Rotation.** In both portrait and landscape verify image proportions, reachable controls and a successful tap after rotation.
- [x] **Controls.** Open and dismiss the drawer by tap and swipe. Verify no remote commands from the drawer, pinch or margin pan. Follow Fit with scrolling and a link tap on the original grant.
- [ ] **Rapid alternation.** Try fast changes between pinch, two-finger pan, scroll and tap without automation pauses in the handheld trial. Check for unintended actions or grant loss.

#### B5 · Applications and windows

- [ ] **Dock.** Launch a closed eligible app. Activate a running one, then return. Verify the foreground, fresh image and next working tap after each switch. The two running Dock apps passed on one Space at 0c2a3c8. Cold launch still needs a safe icon that remains present after Quit.
- [x] **Visible app.** Tap the exposed article behind Calculator. Verify it takes focus without scrolling, then scroll and follow a link. Return through the Calculator Dock icon, verify the result survived and enter new digits.
- [ ] **Same app.** Switch between two disposable windows of one app. Confirm which receives the next action and that the old one remains unchanged. The current single-document guard excludes this case.
- [x] **Geometry.** Resize smaller and larger using the relocated corner. Move and return via the relocated title bar. Compare independent bounds and returned images. Cancel a separate return move before lift.
- [ ] **Window state.** Minimize and restore. Enter and exit full screen. Confirm the intended window and usable controls after each transition.
- [ ] **Menus.** Open and dismiss an application menu and a popover. Invoke a harmless toolbar action once. Check the next tap is delivered to the correct surface.
- [ ] **Close.** Close only a disposable window. Confirm the remaining window is usable and no queued input crosses over.

#### B6 · Spaces

- [x] **App activation.** Use the Dock to reach an app on another cleared Space and return. At b017b02 the physical phone switched from the local article to Calculator and back. Verified two Space changes, both window identities, the fresh calculation, preserved scroll position and a working return link.
- [ ] **Direct navigation.** Change Spaces deliberately without choosing the destination app. Confirm the correct desktop and reverse the move.
- [ ] **Mission Control.** Where supported, select between two cleared Spaces and cancel a second selection. Preserve the desktop arrangement.
- [ ] **After transition.** Verify no stale input during animation and a fresh, correctly mapped tap after settling. Fresh phone taps worked in both directions. Stale input rejection during the animation has synthetic coverage only. Do not credit Dock activation as direct Space selection.

#### B7 · Finder and files

- [ ] **Navigate.** Start in a Finder window opened directly to the run folder. Visit its child and return. Verify the expected synthetic names. Keep all navigation and file operations inside that folder.
- [x] **Single selection and disclosure.** Select a file, expand and collapse a neighboring folder in place without losing the selection, then select a different file. Verify selection and contents on both screens.
- [x] **Multiple selection.** The phone selected all three top-level items with the child folder collapsed, then selected one file again. Both screens matched. Verified unchanged inventory and contents.
- [ ] **Organize.** Create and rename a folder. Move a disposable file into it. Verify it exists once at the destination and no longer at the source.
- [ ] **Open and save.** Open the test file, edit it, save under a fresh name inside the test folder and reopen to verify text. Cancel another dialog and verify no file was created. Never overwrite an existing file.
- [ ] **Reconcile.** Compare the final files with the expected moves and saves. Complete the [cleanup checklist](#disposable-files-and-assets) before closing the case.

#### B8 · Safety and recovery

- [x] **Control lifecycle.** Prove view-only denial, enable, Disable with the image still live, another denied input and a fresh explicit grant. Verify exactly one intended effect after regrant.
- [x] **Interruption.** Stop mid-drag, then separately disconnect mid-drag. Verify release, cleared video, no delayed drop and no inherited action after reconnect.
- [x] **Suspension.** Background the phone with an unsent draft. Resume and reconnect. Verify discarded draft, fresh picture and fresh authorization.
- [x] **Host restart.** Restart only the test host. Verify the old session ends, saved pairing works and neither viewing nor control resumes without approval.
- [x] **Unexpected loss.** On a refused Calculator readout tap, preserve both reports. Verify the explanation, request control once, reauthorize locally and confirm the next tap succeeds without replay.
- [x] **Synthetic safeguards.** Exercise lock, secure input, system prompts, ambiguous targets, local takeover, stale commands, old frames and invalid grants. Assert no delivery and release of held input as applicable.
- [ ] **Deferred.** Physical LAN interruption needs separate scheduling. Keep it distinct from app disconnect and host restart.

#### B9 · Integrated everyday use

Use fresh inputs and one desktop approval per attempt. Check the Mac and returned phone image at each step. Reset the boxes on a failure or relevant change. Count only complete runs on one candidate. The [experiment log](experiment.md) retains the prior runs and fixes.

- **Complete pass** at d7f5fde with the 0faef1b runner in 467.649 s. Four Space changes and nine control intervals. The next attempt stopped at an ignored Calculator tap.
- **Capture stops** after encoding. At 2887275 TextEdit lost window validation during the save wait. At 1cb08b5 Safari failed the window role check after the first switch, before the link tap. The host withheld the frame. Neither failure identifies the underlying cause.
- **Isolated passes** through corrected text and save, then a separate two-Space editor → Calculator → editor run with Safari closed. Neither reproduced the failure or counts toward the streak.
- [x] Isolate the first guide switch with no browser commands. At 379406f the phone saw the newly exposed page and the Mac validated 406 frames. The earlier refusal did not recur.
- [x] **Phase 2 · Active reading.** Switch from the blank editor directly to the local article. Check newly exposed pixels and scroll as the first command on the new grant. Follow the link, return to the same editor, correct a fresh sentence and check the saved text. Require independent Mac and phone evidence, three distinct grants, matched retained reports and verified cleanup. A clean pass permits integrated testing and earns no credit toward the streak.
- **Phase 3 · Integrated acceptance.** Use one signed candidate and fresh content for three consecutive complete runs. Review any failure before retrying. Preserve the first failed read, capture phase and command counts. Keep unknown windows blocked and never replay an ignored tap.
- **First attempt at 512fe14.** The Mac reached Calculator but the new stream failed to start. No calculation occurred. Check that only a typed startup interruption during a verified Space transfer permits one replacement stream. Keep the same deadline. Require a fresh picture receipt and no repeated input.
- **Second attempt at 8fff1bf.** Two Space changes and both saves succeeded. The Mac stopped after encoding on an invalid non-pinned window reference before any drag. The new Mac diagnostic distinguishes the four reads. Keep unknown windows blocked.
- [x] **Isolate the return save.** The 8cac570 phone run passed without Safari or drag. No streak credit for this check.
- **Earlier stop at 8cac570.** The complete attempt stopped after the first save, before the Calculator tap. The Mac reported an invalid non-pinned window at the first subrole read before encoding. The focused save pass does not explain the failure. Keep unknown windows blocked. Independent review and offline refusal tests at 51b87d2 cleared a new attempt.
- [x] **Opt-in recovery.** At a live desktop grant only, let the Mac operator authorize one recheck after a stale non-target subrole read during frame validation. Require the same verified inventory, window, display and uninterrupted session. Clear video and old commands, confirm the phone was idle and wait for a newly displayed picture before restoring input. Keep ordinary grants and one-use startup unchanged.
- [x] **Containment.** Prove refusal without the option, on held or pending input, changes, missing evidence, expired deadline, takeover and repeat failures. Reject late frames and stale grants. Review independently before live testing. Roll back to matched builds at 6aceb6f with sharing off.
- [ ] **Physical recovery if triggered.** None in three passes. Record any extra grant and both sides of a recheck separately. Preserve the original action and picture checks. An uneventful run cannot establish physical recovery.
- [x] Run 1
- [x] Run 2
- [x] Run 3

- [x] Open the browser, navigate to a local page, scroll and follow a link.
- [x] Switch to TextEdit, enter a fresh sentence and correct it.
- [x] Compute an independent result in Calculator, return to the editor and insert the result exactly once.
- [x] Move the scratch window, change Spaces, return to the browser and verify the next action works.
- [x] Disconnect and reconnect with no inherited view or control. End paired with sharing off. Record every intervention.

### C · Fix and verify

Apply this loop to each issue as it appears. Copy the case ID into the experiment log and link first failure, fix and retest. Continue unrelated safe cases while a blocked case is isolated.

- [ ] Preserve the first failure, last good action, expected and actual effects on both screens, revision, build mode and interventions. Compare report labels and command ranges privately before clearing.
- [ ] Isolate setup, test recognition, input refusal, delivery or stale video. After two unexplained failures pause that physical case and reproduce offline.
- [ ] Add a failing regression and a nearby safety check. Make the smallest general fix. Review independently and rerun affected builds and local tests.
- [ ] Repeat the original physical workflow and neighboring cases with fresh test content. Verify cleanup after a normal run and an interrupted run. Close only with evidence that the fault is fixed and protections remain intact. Reopen on recurrence.
- [x] Verify B9 three consecutive times on one candidate with fresh inputs. Reset after a failure or relevant change. Log each attempt separately.
- [x] Independently review the candidate, open gaps and rollback. Identify anything that still prevents the handheld trial. Keep optimization deferred.

#### C · One-use approval for starting from another room

Keep ordinary reconnect unchanged. Test this change separately from B9. Roll back to the previous matched builds with the host stopped and the phone disconnected. Never persist an unused decision.

- [x] From the disconnected Mac, confirm one use by the paired iPhone for the full main display. Warn about private content. Choose desktop control separately, off by default. Pin the starting window and display. Show Cancel and time remaining.
- [x] On the authenticated phone require Start Viewing, then a fresh picture and a separate Start Desktop Control action if approved. Each unused decision expires five minutes from Mac confirmation. Never grant on reconnect, first frame or request alone.
- [x] Verify with synthetic sessions that expiry between actions, wrong scope or pairing, old peers, duplicate or stale requests, cancellation before the first frame, takeover, changed focus, simulated lock, suspension, Stop, disconnect and revocation cannot enable unintended access. Confirm a guarded app transition with a new picture and grant. Lock was simulated.
- [x] Independently review both apps and the safety checks before a physical session. Verify cancellation, a view-only session, phone-only calculation after explicit control and reconnect without inherited access. Check the result on both screens, compare reports and leave paired and off. All three cases passed at 924cba0 on the wired rig.
- [x] Check an unused approval on the Mac across the actual deadline. With the 09cd12a runner verify one-use control from the physical phone across two Spaces, both original windows, the saved correction, a fresh calculation, two confirmed transitions, cleared disconnect and idle reconnect. No browser or integrated pass.
- [ ] Verify unplugged use after leaving the desk in D. Record any return to the Mac.

### C · Recover from a skipped tap

**Goal.** On the paired phone, stay on the live desktop and choose another target after a harmless missed tap. When sharing really ends, explain the cause and the next step. Start from 7f9e565 and retain its matched builds for rollback. This does not authorize a new grant or a return to a closed session.

- [x] **Reproduce.** On the previous builds two Safari web presses worked. Tapping the local Boat field ended the one-use picture with a target refusal while authentication remained. Both reports matched. The original handheld target is unknown.
- [x] **Define the boundary and review it.** Limit the exception to a plain single tap within the current desktop grant on an independently verified Safari web text field with absent subrole, previously refused before delivery. Require the same hit, web ancestry, owner, foreground window and geometry, a fresh deadline and no held input. Never focus, type, replay or relax validation. Keep unknown, secure, changed, stale, modified, partially delivered and interrupted cases on the existing stop path.
- [x] **Protect the next action.** Negotiate support per picture. Consume the skipped command once, record it on both sides and show inline feedback. Cancel stale touches and drafts. Keep the same picture and grant, require a fresh single tap from the phone and block typing into prior focus. Only a newly verified editable focus can restore typing in this grant. Stop on queued input without a fresh acknowledgment. Preserve the Dock return checks and keep the keyboard restriction across a move or resize. Block automatic capture rechecks while restricted. Old peers retain strict behavior. No automatic regrant.
- [x] **Explain real stops.** Preserve the matching one-use refusal on the connected screen and indicate how to obtain fresh Mac approval. Clear stale explanations on a new offer, view or disconnect. Keep intentional Stop, live view-only requests and ordinary reconnect unchanged.
- [x] **Prove locally.** Run focused classification, sequence and compatibility regressions, paired loopback tests and the full isolated suite. Include stale input, repeated skips, lock, takeover, expiry, disconnection, held input, view-only denial and recovery. Build both signed development apps, the physical runner and both Release targets. Require independent review before live grants.
- [x] **Prove physically.** Use the verified wired phone and disposable local page. Check the fresh edition and initial form. Check the box and ticket on both screens. Tap Boat, require unchanged focus and contents, visible feedback and uninterrupted live control. Use a fresh phone tap to change the box and ticket again. Exercise a deliberate hard refusal before delivery, confirm its explanation and cleared picture, then reconnect with no inherited access. Match private reports and verify teardown. Repeat with fresh state. Never focus an address bar on a personal profile.
- [x] **Close the test.** Preserved failures and interventions in the [experiment log](experiment.md#2027-01-01--c--phone-recovery-after-a-skipped-field). Removed disposable assets and left sharing and control off. Two complete physical passes at 3b7a7ee followed a pass with partial Mac evidence at 848576f.
- **Publish and pause.** Follow the PR checkpoints below. Verify CI, the queue and main before returning to D. Keep performance work deferred.

### D · Handheld acceptance

- [ ] Prepare fresh disposable content for the trial. Stage the paired session, end automation and confirm the connection survives runner exit and USB removal. Keep independent room-away connection and authorization as separate proof.
- [ ] Owner browses, edits, switches and disconnects from another room. Record assistance, trips back, confusion and unexpected losses.
- [ ] On return retrieve reports without manual transcription, confirm sharing and control are off and verify cleanup of the trial assets. Reopen failed cases in C. Await owner acceptance before optimization.

### Pull request checkpoints

Follow the Phase 0 review and merge steps throughout A–D, within the agreed publication scope. Use one independently reviewed change at a time against current main. Preserve the existing review commits and compare the integrated contents with the tested tree before advancing.

| Checkpoint | Ready for review when |
|---|---|
| Earlier implementation | Reconcile the pairing draft, then bring forward viewing, control, recovery and subsequent desktop work in dependency order. Verify each integrated snapshot and its evidence. |
| A | Normal desktop build, phone operation, diagnostics and reset pass on the rig. Include the checklist and rollback notes. |
| B and C | Each coherent fix includes a reproducer, regression, independent review and physical retest. Separate changes to consent or target validation. Keep routine run notes with their related change. |
| C exit | Three consecutive B9 passes, safeguards rechecked and explicit gaps. Identify the exact candidate for D. |
| D | Capture the owner verdict and remaining issues. Any resulting fixes repeat C before acceptance. |

## Earlier implementation and evidence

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

## Original Phase 0 — Foundation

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
