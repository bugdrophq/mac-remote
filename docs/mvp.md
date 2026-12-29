# Control a Mac from an iPhone

**Mac Remote · MVP plan** · [Repository guide](../README.md) · [Experiment log](experiment.md)

The goal is to walk into another room, open the iPhone app, reconnect to an awake Mac, read a browser page, click a control and type. Everything between the two apps stays on the same local network. The tripod is for development. The phone should work just as well in your hand.

**Start with one Mac, one iPhone, one repository and one Codex session.** The Mac runs Codex, Xcode and the menu bar host. The reference client is a physical iPhone 11. Confirm its local name and model before use. USB supplies power and connects Xcode. The product uses Wi-Fi on the phone and Wi-Fi or Ethernet on the Mac. Use the existing Mac login and built-in apps for testing.

Resume with the [active checklist](execution.md#active-plan) and use the [experiment log](experiment.md) for observed results. Start with Phase 0 to integrate the existing work through reviewed pull requests. Use phases A–C for ordinary desktop preparation, physical workflows and fixes. Phase D is the handheld owner trial. Track independent room-away reconnect separately from a session approved at the desk. The setup guidance and proposed thresholds below are the original baseline.

## 1. Set up the desk

1. Mount the phone upright with its rear camera looking squarely at the middle of the display. Leave enough slack in the USB cable that it can't twist the phone. Keep the camera lens clear of the clamp.
2. Start about 40–60 cm from the display with a roughly 12–15 cm square QR code. Show black on white with a generous white border. Keep the pairing window in the same place. Only the code and its border need to fit in the camera view.
3. Close iPhone Mirroring and Xcode Device Hub's interactive **View Screen** session. Both can interfere with camera access. Keep the phone unlocked and the app in front. Keep the Mac awake and logged in for the test window.
4. If a quick check is useful before any code exists, display a harmless QR containing plain text in the intended spot. Check the framing and focus in Camera. The actual app's scanner decides whether placement passes.
5. If scanning struggles, clean the lens, remove glare and enlarge the code before moving the tripod. Adjust one thing at a time. Once reliable, mark the tripod feet and record the working distance, QR size, display scale and window position. Recheck after moving anything.

## 2. Agree on the scope before unattended work

Use one initial decision for recurring actions. Record the agreed scope and expiry in the session or an ignored local note in `.local/`. Local notes help with handoff. Verify approval against the owner’s instructions before acting. Leave items pending until the owner makes the decision.

| Decision | Proposed scope |
|---|---|
| Hardware and workspace | Confirm the target Mac, physical iPhone 11, repo, signing team and distinct development bundle IDs. Confirm the phone can be used exclusively during a run. Leave unrelated apps and their pairings untouched. |
| Local work | Allow edits, builds, local branches and commits, installing and launching these development builds, UI tests and restarting these apps. State the available test hours and when the owner needs the desktop back. |
| Foreground control | During that window, allow interaction with a fresh Calculator session, a new unsaved TextEdit document and a test-only local page in a fresh browser window. Save or move aside personal work first. Stop if the foreground target changes unexpectedly. |
| Pairing | Supervise the first real pairing. For unattended re-pairing, separately authorize the runner to click Allow only for this phone, this run's fresh invitation and matching verification codes. Otherwise reuse the saved pairing. Never add an automatic approval path to the shipping app. |
| Evidence | Keep short, redacted results in the repo. Keep any needed raw test bundles and cropped screenshots in ignored local storage. Suppress automatic attachments during pairing where possible. Exclude pairing material, credentials, personal windows and device IDs. Specify any retention preference. |
| GitHub | Confirm repository and base branch. Decide separately whether Codex may push branches, open draft PRs, mark ready or merge. Default to local commits until authorized. No beta distribution or releases in this plan. |

**Owner-assisted setup.** Connect by USB and trust the Mac. Check Xcode signing, Developer Mode and any device automation prompts. Grant Camera and Local Network to the iOS app when requested. On the Mac, grant screen capture and Accessibility to the signed host as those features arrive. Approve only the specific testing tools and local network or firewall prompts needed. Keep signing identities and install locations stable. Some prompts only appear on first use of a feature, so plan a short supervised run then.

**Stop conditions.** Release held buttons and modifiers and stop input immediately if the owner resumes using the desktop, the app loses the expected target, the phone locks, an unexpected device tries to pair, or an unexpected prompt, OS permission or sign-in dialog appears. Only the agreed, matching in-app pairing confirmation is eligible for approval by the runner. Do not interact with passwords, personal data, login screens or security settings. Preserve a brief record and continue independent code or unit-test work where possible. For normal shutdown, end sharing from the host menu bar or quit the host. Confirm that this actually cuts off control before extended runs.

## 3. Prove the setup in the first product change

Use the real host's pairing window, the real phone scanner and a small XCUITest target. No separate test application, camera monitor or orchestration service. Run from the Mac with the physical device explicitly selected. Keep the owner present for initial permissions. Before installing anything, use Xcode or `xcrun devicectl list devices` to check the physical model and connection. Select that device explicitly for each run and stop if the name is ambiguous.

| Check | Action | What counts as proof |
|---|---|---|
| Mac control | Locally operate Calculator to compute a fresh sum. Read the result, then return to the host and open Pair. | Correct visible answer and the actual pairing window in front. Record that this was a local action. |
| Phone control | Install and launch the development build. Tap Scan through XCUITest. Cancel, confirm the starting screen and reopen Scan. Keep the QR hidden until ready. | Read each UI state on the physical phone. A successful build alone is insufficient. |
| Scan 1 · Reject | Start with no saved trust for this development pair. Scan a fresh invitation, compare both displays, then cancel on the Mac while the request is pending. | The phone returns to an unpaired state. No approval is saved and no authenticated session is available. Verify denial before continuing. |
| Scan 2 · Retry | Without moving the phone, issue a new invitation. Scan, compare both displays and cancel again. | The new request reaches confirmation. Both sides remain unpaired after cancellation. |
| Scan 3 · Approve | Issue a third invitation and scan it. Only if both displays match and the expected device is present, have the owner supervise Codex clicking Allow on the Mac. Read the resulting state on the phone. | The Mac identifies the approved phone and the phone shows the expected Mac. Both sides confirm a live authenticated request. |

**Placement passes** after three consecutive correct scans without moving the phone or typing. Allow five seconds per scan from the moment the code and scanner are both visible to detection. Exclude human confirmation time. Record only match or mismatch and elapsed time. For an already paired installation, reuse saved trust for routine tests. Repeat clean pairing only with permission to revoke this development pairing.

If camera access under XCUITest fails, run the scanner by hand once with all mirroring closed. This separates positioning and permissions from automation failures. A manual pass leaves the automation check open. If fresh pairing works but repeated automation is flaky, use the saved pairing for unrelated work and track the defect.

**What this proves.** Codex can switch between the two devices, and the camera can read the real code. Until the remote control test below passes, we have no evidence that an iPhone touch can operate the Mac.

## 4. Build in four reviewable changes

Keep a single repo with a Mac target, an iOS target, shared protocol code and tests. Start with Apple's native frameworks. Use standard platform security APIs, independent per-device credentials and explicit approval. Keep the protocol self-contained. No other project or machine is required.

| Change | Deliverable | Acceptance on the physical setup |
|---|---|---|
| **1 · Pair** | Installable apps, expiring QR invitation, matching confirmation, saved trust, authenticated encrypted local connection and revoke. | Complete section 3. Relaunch and reconnect without a scan. Revoke and prove the old device can no longer connect. Re-pair under the agreed scope. |
| **2 · See** | Capture one display with ScreenCaptureKit, encode H.264 using VideoToolbox and render on iPhone. Show a sharing indicator and Stop action from the first live stream. Start with an aspect-preserving fit within 1080p at up to 30 fps. | Change a large, harmless value on the Mac twice. Read both changes in order in phone screenshots. Stop sharing and check the phone clears or marks the stale view. |
| **3 · Control** | Tap to click, pinch to zoom, pan, scroll, drag and keyboard input. Use a clear gesture distinction between panning the view and dragging on the Mac. Require explicit control permission for the paired device. A view-only connection must reject input. | Check denial in view-only mode, then pass Calculator, TextEdit, scrolling and drag checks with control enabled. Repeat a click after zoom and pan. Stop sharing during a drag and verify the mouse is released and subsequent input is ignored. |
| **4 · Recover and use** | Handle backgrounding, interrupted connections, host restart and revoked access. Bound queued video and discard stale input. | Restart the host and reconnect three times without rescanning. Stop or revoke during a session and confirm video and control end. No old clicks or text replay on reconnect. Complete the handheld trial. |

Use local interfaces only, restrict the listener to the local link and require authenticated peers. Check the actual connection path on both ends. With USB still connected, interrupt the app’s LAN path once under supervision and with approval. Streaming and control must stop. Restore the LAN and confirm recovery. Do not disrupt the Mac's management connection. A final unplugged trial confirms the product does not depend on USB.

### How to prove the product works

Before each run, confirm that only the intended test window is visible and the phone shows the current Mac session. During each measured action, the runner can observe the Mac but must send input **only through the phone UI**. Direct Mac control is reserved for setup, reading results and cleanup. Use the streamed pixels to locate targets. A video image of Calculator doesn't expose its buttons as native iOS controls.

- **Calculator.** Start cleared. Pick a fresh calculation, tap the keys in the streamed image and check the independently computed answer on both screens. Repeat zoomed and panned. An incorrect result on either device fails the run.
- **TextEdit.** Use a fresh scratch document. Enter a unique harmless sentence from the iPhone, correct one word and compare the final text exactly on the Mac. Never populate it directly from the Mac test runner.
- **Browser and drag.** Scroll an innocuous local document to a known heading and click a link. Move a scratch window by its title bar and verify its frame changed. Use only temporary content. Avoid live account sign-ins and synced Notes for unattended runs.
- **Owner trial.** Take the phone off the tripod and unplug it. From another room on the LAN, reconnect, read a browser page, follow a link, edit text and disconnect. Note the first point where the interface feels awkward. Stop here for owner feedback before performance work.

**MVP boundary.** One awake, unlocked Mac and one iPhone. Test copy, cut and paste within the Mac and Finder operations on [disposable files](execution.md#disposable-files-and-assets). Defer cross-device clipboard sync, file transfer between devices, audio, dictation, multiple monitors, internet access, remote wake and login. No performance dashboard or additional test app.

## 5. Run the work with Codex

### Recommended first setup

Open the repository in one Codex session on the test Mac. Follow [AGENTS.md](../AGENTS.md) and the [autonomous work skill](../.agents/skills/autonomous-work/SKILL.md). Keep personal configuration and approvals local. Keep milestone status and the next action in `docs/experiment.md`. A fresh session can resume from those files. An always-running manager is unnecessary.

For each change, branch from the agreed base, record the intended test first, implement the smallest working slice, run fast local tests, then run the relevant physical test. Inspect the diff and save the result against the exact commit. Fix a failure and rerun the same case before broadening coverage. Keep the first failure visible even after a successful retry.

**Starting the next session.** Give it this file, the last tested commit and the current log. Before resuming physical testing, reconfirm the selected device and, if already paired, check the connection with a fresh phone-side action. Repeat camera alignment only if the setup moved or pairing changed.

**Review policy.** If publishing is approved, open one draft PR per change with the test result, limitations and next decision. If merging requires review, leave the PR open. Continue dependent work on a local branch from the tested commit, recording its parent. Publish stacked PRs only if agreed. Rerun affected checks on the integrated revision. Never infer merge permission from permission to open a PR.

**Pause and report** after two unsuccessful attempts at the same unexplained physical failure, a scope or trust change, or a need for in-person action. Include the smallest reproducible case and what remains possible. At the end of a run, release any held input, stop sharing, close only disposable test content and leave the desktop usable.

### When parallel sessions become worthwhile

Split only if independent Mac and iOS work is regularly waiting on the other side. A stable video format and an agreed input contract after change 2 are a reasonable point to reconsider.

| Session | Owns | Boundaries |
|---|---|---|
| Coordinator | Shared wire format, versioned examples, integration, physical devices, acceptance evidence and PR order | Sole operator of the display and iPhone. Integrates tested commits and resolves protocol changes first. |
| Mac | Capture, encode and input handling | Separate branch and Git worktree. Unit tests or recorded synthetic examples only. No foreground control or install. |
| iOS | Rendering, viewport math and gestures | Separate branch and Git worktree. Unit tests and simulator tests only. No physical deployment. |

Give each worker the same baseline commit, expected inputs and outputs, files it may change and a test case. Return the commit, tests, outstanding assumptions and any proposed contract change. The coordinator integrates both and repeats the physical test. If the overhead exceeds the time saved, return to one session.

## 6. Record what we learn

Use [the experiment log](experiment.md). Keep personal hardware details and raw evidence local. Keep the current status at the top, followed by dated entries. Keep a private setup baseline in `.local/` with Mac model, macOS, Xcode, iOS, display scale, QR geometry, LAN path and app versions. Update it when the setup changes. Publish only the setup revision and relevant non-identifying details.

Copy this block for a meaningful run or investigation. Use the same case name on retries.

```text
Run ID / date / commit / PR / setup revision
Case and expected result
Observed on Mac | observed on phone | independent evidence
Outcome (pass, fail, blocked, flaky or untested) | attempts and duration
Human intervention and why | sanitized evidence reference
Hypothesis | one change tried | rerun ID and result
Lesson or regression test added | next step
```

At each PR, summarize first-attempt passes out of total runs, time to a verified result, human interventions and recurring failure causes. Distinguish product defects from test failures, environmental problems and missing approvals. These results tell us whether the automation is saving time and whether an extra session would help. A recovered failure still counts toward the intervention or retry total.

## 7. Optimize after the handheld trial

1. **Establish a baseline.** Fix display scale, LAN conditions and device position. Replay the same three workloads on the iPhone 11 — static small text, scrolling a long page and repeated Calculator taps. Record resolution, frame rate, bitrate, stalls, test duration and warmth. Keep a screenshot of harmless sample text for visual comparison.
2. **Improve responsiveness.** Measure from the phone accepting a tap until the corresponding visible result appears in a returned frame. Use the same phone clock at both ends and a repeatable visual change. Label this an estimate of app response time. UI test polling and screenshots add overhead. Avoid subtracting unsynchronized Mac and iPhone timestamps. Collect enough repeated samples, for example 100 taps, to compare median and slowest 5% behavior. Check for queued frames and delayed input before changing codecs.
3. **Find the best readable resolution.** Compare 720p and 1080p at 30 fps, holding the scene and other settings constant. Then vary bitrate at the preferred resolution. Check text, scrolling artifacts, bandwidth and tap response together. Try 60 fps only if motion remains a problem and the phone has headroom.
4. **Test sustained use.** Repeat the winning configuration for 20–30 minutes, including a weaker Wi-Fi location. Check heat, battery drain unplugged, stalls, reconnects and missed inputs. Add adaptive quality only if fixed settings fail under realistic conditions.

Change one variable at a time. Record before and after, including regressions. Keep the simplest configuration that makes the owner's actual browser and editing tasks comfortable.

## Starting on the test Mac

From the local checkout, read the [repository guide](../README.md#build-and-test) and start at **Next up** in the [living checklist](execution.md).

## Apple references

- [Setting up physical devices in Xcode](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub/) and [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device/)
- [XCUIAutomation](https://developer.apple.com/documentation/xcuiautomation) and camera constraints in [Device Hub](https://developer.apple.com/documentation/xcode/interacting-with-your-app-in-device-hub) and [iPhone Mirroring](https://support.apple.com/en-us/120421)
- [Camera authorization](https://developer.apple.com/documentation/avfoundation/requesting-authorization-to-capture-and-save-media), [local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) and [local-link listeners](https://developer.apple.com/documentation/network/nwparameters/acceptlocalonly)
- [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos), [Mac Accessibility access](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac) and [low-latency H.264 encoding](https://developer.apple.com/videos/play/wwdc2021/10158/)
