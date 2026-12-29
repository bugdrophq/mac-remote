# Mac Remote

View and control one awake Mac from an iPhone on the same local network. Pair with a QR code, see the desktop, tap, scroll and type.

**Physical testing is in progress.** The phone has navigated between two Mac desktops, edited text and followed a local link. Two full three-app runs passed on earlier revisions. Intermittent Safari geometry refusals still block three consecutive passes. The [active checklist](docs/execution.md#active-plan) prioritizes an early handheld trial of an everyday task, with independent room-away reconnect tracked separately.

| Change | What the phone should do |
| --- | --- |
| 1. Pair | Scan a fresh invitation, verify both ends and reconnect with saved approval. |
| 2. See | Display live changes from one Mac display. |
| 3. Control | Operate Calculator, TextEdit and a browser through the streamed image. |
| 4. Recover | Reconnect after interruption and work from another room without USB. |

The [MVP plan](docs/mvp.md) covers desk setup, permission checks, acceptance tests and later performance work. The [experiment log](docs/experiment.md) tracks results, including failed attempts.

## Build and test

Use Xcode with a local development signing team. The checked-in project is generated from `project.yml` with XcodeGen. Run `xcodegen generate` after adding files or changing targets. Leave signing settings outside version control.

1. Run `swift test` on macOS for the invitation, QR rendering and encrypted loopback tests. These use synthetic data, temporary in-memory trust and no physical camera.
2. Select the sole wired test iPhone in Xcode. For command-line builds, set `PHONE_ID` privately to its verified destination identifier. Put the signing team in the ignored `.local/Signing.xcconfig` as a `DEVELOPMENT_TEAM` setting. Keep logs, test results and derived data private.
3. Build the development apps and UI test runner from the repository root.

```sh
xcodebuild -project MacRemote.xcodeproj -scheme RemoteHost -configuration Debug \
  -destination 'platform=macOS' -xcconfig .local/Signing.xcconfig \
  -derivedDataPath .local/DerivedData build
xcodebuild -project MacRemote.xcodeproj -scheme RemoteClient -configuration Debug \
  -destination "platform=iOS,id=$PHONE_ID" -xcconfig .local/Signing.xcconfig \
  -derivedDataPath .local/DerivedData build-for-testing
```

Use the same client arguments with `test-without-building` instead of `build-for-testing`. Run `-only-testing:RemoteClientUITests/ScannerTests` with the QR hidden after the owner has handled Camera access. For supervised pairing only, use the private runner below. It disables automatic image retention, filters the local console and removes its temporary result bundle on exit. XCTest failure diagnostics can contain the accessibility tree. Never add manual attachments to pairing tests or keep the raw results. Keep the QR hidden until the phone reports readiness. Stop on a nonzero exit or a missing comparison.

```sh
PHONE_ID="$PHONE_ID" bash docs/run-pairing.sh .local/DerivedData/Build/Products/RemoteClient_iphoneos*.xctestrun
```

The operator must independently time detection, compare both displays, cancel twice and supervise the third approval. A passing UI test alone cannot establish those observations. In Debug builds the Mac displays an upper bound from before QR presentation to receipt of the scanned request. A bound above five seconds needs separate optical timing. Keep the owner present for first-use OS prompts. Stop if any unexpected prompt or device appears.

After pairing, run only `SupervisedRevocationTests/testReconnectThenReject` with `TEST_RUNNER_SUPERVISED_REVOCATION=1` during supervised revocation. Then display a new invitation on the host without scanning it. Use `SupervisedRevocationTests/testRetainedKeyRejected` with `TEST_RUNNER_SUPERVISED_REJECTION=1` and verify the Mac stays unpaired with its listener available. A connection error alone does not prove rejection. Keep phone trust until this check finishes. Only after independently verifying revocation and recording rejection, select `SupervisedRevocationTests/testForgetRevokedMac` with `TEST_RUNNER_SUPERVISED_FORGET_REVOKED=1` to forget the old development pairing before an authorized fresh run.

The first implementation supports one Mac on a private IPv4 LAN and a phone on the same subnet over Wi-Fi. It uses the address in the invitation and a fixed TCP port. Saved pairing assumes a stable Mac LAN address. A network change may require returning to the original network or explicit revocation and a new pairing.

See [agent instructions](AGENTS.md), the [autonomous workflow](.agents/skills/autonomous-work/SKILL.md) and the [handoff checklist](.agents/skills/autonomous-work/handoff-checklist.md).

### Private optical checks

For independent comparison, create a single [display observer](docs/display-observer.js) in an isolated Web Crypto context. Supply only its public key as `TEST_RUNNER_DISPLAY_OBSERVER` for the supervised test. The UI runner reads the visible phone label and emits an encrypted observation per scan. Pass the attempt number, corresponding observation and the current six-digit Mac accessibility label to `compare` in memory. Never print the accessibility tree or labels. Discard the observer after the run. Record only match status and the timing bound. A missing reading, mismatch, loss of focus or expired request stops the run. The observer cannot grant approval. Only the agreed in-app action by the supervised operator can establish trust.

## View-only sessions

Build both apps at the same revision. The video-capable transport adds a bounded binary frame to the encrypted connection and changes message framing. Earlier builds cannot communicate with this version. Saved trust still requires a successful authenticated handshake.

Reconnect from the phone. **Calculator Only** and **TextEdit Only** restrict that connection to the selected window type on both devices. Update both apps together for the scoped reconnect message. On the Mac, the owner handles screen recording permission. Choose **Share Calculator Only** to restrict capture to one visible Calculator window. Ambiguous selection fails closed. **Share Main Display** requires separate confirmation and includes everything on the display. Never use it on a desk with private content. Choose **Stop Sharing** in the host window or menu bar to end viewing. The app does not start a new stream automatically on reconnect.

The physical test `RemoteClientUITests/ViewingTests/testTwoResultsAndStop` requires `TEST_RUNNER_CALCULATOR_ONLY=1` and two distinct fresh three-digit expected results in `TEST_RUNNER_FIRST` and `TEST_RUNNER_SECOND`. Start with a cleared disposable Calculator. After connection, share only Calculator. Compute each result locally and independently check the Mac display before advancing. The runner recognizes the returned phone pixels in memory. Stop sharing and verify that the phone removes the image. Calculator-only coverage leaves full-display acceptance open.

For an independent check of an English-language Calculator-only run, export just the phone app recording from its local XCTest result to ignored storage. Set `CALCULATOR_RECORDING` to the private movie path and `EXPECTED_FIRST` and `EXPECTED_SECOND` to the independently verified Mac answers. Run `swift test --filter RecordedViewTests`. Confirm zero on the Mac before the run. The replay check looks for the visible keypad, samples each answer at least twice in order, then checks the final frames for a cleared image and **Sharing is off** while connected. It assumes the test rig's centered layout and a recording ending just after Stop. Record replay results separately from the live UI test.

The same cropped Calculator reader runs against the private fixtures and the physical test. Wait for the runner to report each verified change before proceeding. For an active-stream disconnect, leave one verified three-digit result on Calculator and run `ViewingTests/testDisconnectWhileLive` with `TEST_RUNNER_CHECK_DISCONNECT=1` and `TEST_RUNNER_FIRST` set to that result. Start Calculator-only sharing when connected. The phone checks the result, disconnects, checks the cleared view, reconnects with sharing off and disconnects again.

## Control

Update both apps together. Every connection starts in view-only mode. The Mac owner grants the signed host system access separately. On macOS 27.0 this setting is called **Device Control and Data Access**. A paired phone still needs explicit permission for each control session. Keep the intended app in front. Once the picture is live, use **Allow This iPhone to Control Calculator** in the Calculator-only host panel or the corresponding action in the Mac **Sharing** menu. Keep the panel clear of the shared window. Control ends on local takeover, an unexpected window change, Stop, disconnect or loss of eligibility. Use **Disable Control** to return to viewing. Never approve control of a personal window for testing.

The live desktop uses the full phone screen while preserving the Mac image proportions. Landscape usually gives a larger picture. Tap the lower-right chevron or swipe up on it for **Fit**, input mode, available app and keyboard controls, and **Disconnect**. Tap **Done** to close. The badge shows whether control is on.

If the badge changes to **View only**, tap it or open the drawer to see the reason. **Request Control** sends a single prompt to the paired Mac during that viewing interval. Someone at the Mac must approve the named target again. A request expires after 30 seconds and can be dismissed. You can keep viewing or disconnect. Once control has ended, prepare any switching destinations again for a new session. An older host may only offer manual approval on the Mac.

**Direct touch** is the default on each new grant. A short pulse marks your tap. In **Trackpad**, slide one finger to aim the ring and tap to click at its center. The ring is local to the phone. It does not move the system cursor or confirm a successful click. Use Direct touch for remote scrolling and dragging when available. In either mode, pinch to zoom and move two fingers together to pan the enlarged image. In Direct touch, you can also pan a zoomed image by swiping from a black margin. Tap to click. On a scrolling target, swipe with one finger to scroll (short swipes apply on lift). While viewing or on a target without remote scrolling, including Calculator and the scratch editor, a one-finger swipe moves the zoomed picture locally. At Fit it leaves the picture in place. On an editable target, hold for 0.4 seconds before moving to drag. A stationary drag releases after one second as a safety measure. For a shared main display, focus an editable field and use **Keyboard** to send up to 64 UTF-8 bytes of plain text or delete one character. Calculator-only sessions exclude keyboard input.

To switch between two or three apps, start disconnected with one eligible window per app. Bring each destination forward in order and select **Add Front Window for Switching** on the Mac. Use **Clear Selection** to start over. Bring the starting app forward, reconnect, select **Share Main Display** and confirm **Share Entire Main Display**. This initially shares the whole display. Check every app name and the order before allowing switching and control. On iPhone, **Switch to** advances to the next approved app and eventually returns to the starting app. Only the selected window appears after each switch, in its desktop position. Input resumes after the new window is verified and the phone has shown a fresh frame. If activation fails, stop and prepare the windows again. No switching permission carries over to a new connection.

**Fit** resets the local viewport. In a focused editor, use **Keys** for Return, Escape, Tab, Select All and Undo. Choose **Keys → Arrows** to move the insertion point. Both shortcuts require a compatible keyboard layout. Use the **Click** menu to make the next tap a double-click or right-click in the focused editor. A right-click ends control because the context menu is outside the selected window. Do not use it to navigate menus.

To reproduce the gesture regression set `TEST_RUNNER_CHECK_SWIPE=1` on the two-window Calculator and TextEdit round trip. The phone verifies the same grant and six sent and acknowledged commands through Fit, a swipe, zoom, a hold and on-image movement. Check the first product, then 7, then 798 on the Mac. Compare the editor and returned result. Separately use `TEST_RUNNER_CHECK_DIAGNOSTICS=refusal` with the fitted Calculator-only Trackpad test. After the readout refusal verify the unchanged result and pending request with control off. Approve only the freshly verified offer, verify 623, disable control and Stop.

For the physical denial check use the active disconnect test with `TEST_RUNNER_CHECK_DENIAL=1`. Leave control off. The runner locates a Calculator key in the live image, taps it on the phone and requires the original result to remain visible. Independently check the unchanged Mac result. For a positive test, the owner must explicitly permit control during that live session. Only the phone may send measured input. Check the Mac independently, then compare the returned phone pixels.

For the supervised basic Calculator multiplication check, clear the disposable window and use `ViewingTests/testOwnerGrantedCalculator` with `TEST_RUNNER_OWNER_CALCULATOR=1`, a fresh one-digit `TEST_RUNNER_FACTOR` and two-digit `TEST_RUNNER_MULTIPLIER` made of 7, 8 or 9. Wait for the runner to verify the view-only keypad before granting control of the foreground Calculator. It uses at least four visible keys across two rows to locate the keypad. For a fitted Calculator-only test add `TEST_RUNNER_CHECK_TRACKPAD=1` to check two-finger tap isolation, aim from the margin and enter the first digit in Trackpad, then complete the calculation in Direct touch. In a separate run add `TEST_RUNNER_ZOOM_PAN=1` for a pinch and margin pan before the first tap. The runner relocates the keys, taps once while zoomed and finishes at the original scale. Verify the Mac result independently. After two matching phone readings, select **Stop Sharing** on the Mac. The runner checks image and control removal before disconnecting.

For a Fit check, add `TEST_RUNNER_CHECK_FIT=1` to the zoomed Calculator-only run with `TEST_RUNNER_ZOOM_PAN=1`. Check the first zoomed tap, the return to the measured baseline grid and the completed answer. A margin swipe does not establish two-finger panning.

For the isolated physical keyboard check, use a new, blank local RTF named `Scratch.rtf` in an owner-only temporary directory named `/private/tmp/MacRemote-<unique suffix>`. Keep the file private to its owner too. Untitled documents can acquire cloud URLs on first edit. Use a large font in the blank editor. Run `ScratchTests/testKeyboardCorrection` with `TEST_RUNNER_SCRATCH_ONLY=1` and a fresh three-digit `TEST_RUNNER_BOAT`. Share only TextEdit and grant keyboard control after confirming the exact window and phone. The phone sends a draft and corrects it using Delete and Send. Verify the Mac text independently, then stop after both returned pixel checks. Close only the disposable file. Third-party keyboard extensions are disabled within the iPhone app.

To extend the isolated editor check, run `ScratchTests/testScratchEditorCommands` with `TEST_RUNNER_SCRATCH_KEYS=1` and a fresh `TEST_RUNNER_BOAT`. Verify the corrected line, replacement with a pier number, restoration with Undo and the separate insertions producing “boat 246” and “boat 2436”. Confirm each independently on the Mac and compare the returned phone readings.

For a separate selection trial, start in landscape with a blank disposable editor. Run `ScratchTests/testScratchSelection` with `TEST_RUNNER_SCRATCH_SELECTION=1` and a fresh `TEST_RUNNER_BOAT`. Check both lines including the tab on Mac. Confirm that a portrait double-click replaces only “harbor” with “anchor”. After returning to landscape, verify a context menu independently on Mac and control off on the phone. Do not select a menu command. Stop sharing and check cleanup.

### Remaining physical checks

Use the local Debug host configuration with `LOCAL_CALCULATOR_SETUP` for the bounded trials. The setup controls never start sharing or approve control. Keep recordings and diagnostic crops private.

- **Local article.** Use **Open Local Reading Trial** with Safari closed. If returning to the existing trial, **Bring Local Reading Trial to Front** requires a verified single page. Confirm the bundled article, focus its body and use **Check Local Reading Trial** before connecting. Select `ReadingTests/testScrollAndLink` with `TEST_RUNNER_READING_ONLY=1`. Share only the reading trial. Independently check scroll movement, arrival at the pier, and the arrival fragment after the phone taps. Stop after two destination readings. A replay fixture cannot establish a live tap.
- **Scratch drag.** Use `WindowDragTests/testMoveScratchWindow` with `TEST_RUNNER_SCRATCH_DRAG=1` and a blank, dark 610 × 860 scratch window on the landscape rig. Compare actual Mac bounds before and after finger lift. For separate interruption runs add `TEST_RUNNER_INTERRUPT_DRAG=title` or `editor`. Select **Stop Sharing** while **Drag in progress** is visible. Require no movement after finger lift. For the empty editor, check the mouse-release indicator and independent button state. An off screen alone does not establish a release.
- **Two fingers.** In a supervised Calculator-only view, pinch to enlarge, then move two fingers together on the image without changing their separation. Check the keypad moves on the phone without changing spacing or the Mac result. A margin swipe is separate evidence.
- **Main display.** Get a separate all-clear for a desktop free of private content and notifications. Use a new large-font scratch document with TextEdit in front and the host panel out of its way. Run only `ScratchTests/testClearedDisplayKeyboard` with `TEST_RUNNER_CLEARED_DISPLAY_EDITOR=1` and a fresh `TEST_RUNNER_BOAT`. Leave `TEST_RUNNER_SCRATCH_ONLY` unset. Confirm **Share Entire Main Display** only on the cleared desk and select the named TextEdit grant after the phone verifies viewing. Observe the draft and correction independently. Stop on any unexpected content. A monitored foreground change ends this stream. Another window needs a new share and approval. Separate grants do not demonstrate phone-driven app switching.


### Cleared-display checks

Check all visible window layers for unexpected prompts before connecting and before each grant. A background service can show a modal alert while a test app stays frontmost. Stop on any unverified overlay, leave OS alerts to the owner and recheck the entire display before resuming. Run only the named test with its corresponding opt-in. Use a fresh session and the named grant for each destination.

| Physical test | Runner environment | Independent Mac checks |
| --- | --- | --- |
| `ViewingTests/testClearedDisplayCalculator` | `TEST_RUNNER_CLEARED_DISPLAY_CALCULATOR=1`, `TEST_RUNNER_FACTOR=8`, `TEST_RUNNER_MULTIPLIER=97` | Center a cleared basic Calculator on the 1920 × 1080 test display. Require zero after the view-only tap before granting. Check the fresh product and the phone’s two readings, then Stop. Choose new factors made of digits 7–9 on subsequent runs. |
| `ReadingTests/testClearedDisplayScrollAndLink` | `TEST_RUNNER_CLEARED_DISPLAY_READING=1` | Use the verified single local page with its body centered and unobscured. Confirm the first scroll, pier, link and arrival fragment. Require two phone readings of Juniper Harbor and Stop. |
| `ScratchTests/testClearedDisplayFocusLoss` | `TEST_RUNNER_CLEARED_DISPLAY_FOCUS=1` | Rehearse hiding a blank local TextEdit document to reveal Calculator while disconnected. Repeat only when the phone has staged an unsent draft. Verify the actual foreground, host stop reason and unchanged apps. Share again and grant Calculator separately. Require an empty phone draft and disabled Send, then Stop. |
| `ScratchTests/testBackgroundWithDraft` | `TEST_RUNNER_BACKGROUND_DRAFT=1` | Use only the verified blank TextEdit window. Grant each session separately. The phone stages a draft, goes Home and reactivates the app. Verify the document stays blank across disconnection, explicit saved reconnect, a fresh grant and Stop. |

For the physical round trip, prepare the same cleared Calculator and an empty private scratch editor. Select TextEdit for switching and return to Calculator before connecting. Run `ViewingTests/testApprovedWindowRoundTrip` with `TEST_RUNNER_WINDOW_ROUND_TRIP=1` and the fresh factor and multiplier variables above. Check the view-only denial before granting both named apps. Observe the product on the Mac, the exact line “total” followed by a space and that product in TextEdit, and the original product after returning. Wait for two phone readings at each stage. Stop sharing and verify clearing. Run first on one desktop, then on two cleared Spaces. Check actual window visibility and foreground on both visits. Never help the phone switch during measurement.

For the integrated run, check the cleared desktop and open only the bundled local trial in Safari, the blank 610 × 860 TextEdit fixture on the second desktop and a cleared, centered Calculator on the first. Verify the article at its beginning. Select Safari and then TextEdit for switching. Return to Calculator. Verify both destinations and the title-bar position before starting. Run only `ViewingTests/testIntegratedDesktop` with `TEST_RUNNER_INTEGRATED_DESKTOP=1`, fresh factor and multiplier values, and `TEST_RUNNER_EDITOR_X` and `TEST_RUNNER_EDITOR_Y` set to the measured window origin in points on the 1920 × 1080 display. Use the signed Debug rig configuration. Confirm view-only denial before approving exactly Calculator, Safari and TextEdit once. Observe both devices independently through calculation, article arrival, correction, replacement, Undo, title drag, return and saved reconnect. A move must yield a fresh picture and grant at the expected displacement. End on a failed assertion, changed target or lost control. Stop sharing if needed. Never restore focus locally to help a measured run pass.

## Recovery

An interruption during viewing or reconnect returns the phone to saved pairing. Reconnect explicitly. The Mac must start sharing again and control needs a fresh decision. A failed connection may show **Back** before **Reconnect**. Stop the current session before updating either app.

Run `ViewingTests/testThreeHostRestarts` with `TEST_RUNNER_CHECK_RESTARTS=1` only when the operator can restart the signed test host at each ready signal. The phone waits up to 90 seconds for each interruption and allows 12 seconds for host relaunch after detecting it. Keep the QR hidden. The test checks three fresh saved reconnects with no stream or control. Record physical interruption during input separately.

For an approved isolated desk or handheld trial, open [the local reading page](docs/trial.html) in a fresh browser window. Read the departure time, scroll to **Boarding pier**, follow **Cross the bay** and check the destination heading. Use disposable content only and follow the [physical plan](docs/mvp.md) for text, drag and owner feedback.
