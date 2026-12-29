# Mac Remote experiment log

**Current state** — Physical pairing, calibration, ordered Calculator video, Stop, active disconnect and saved reconnect passed. Full-display acceptance pending an isolated desktop. Trust saved. Sharing and control off.

Keep this summary current. Append a dated entry for each significant run, including failures. Reuse the case name and link retries to the first attempt. Record only sanitized observations. Keep private setup details, device selection, approvals and raw results outside version control.

## Entry template

- Run, UTC date, case, tested commit, PR if applicable and setup revision
- Level of evidence (unit, simulator, physical or owner trial)
- Expected result and sanitized reproduction steps
- Observed Mac state, phone state and independent check
- Outcome (pass, fail, blocked, flaky or untested), attempts and duration
- Human intervention and cause
- First failure, hypothesis, change tried and follow-up run
- Lesson, remaining risk and next action

At each milestone, report first-attempt passes over total cases, interventions, time to a verified result and recurring failures. Distinguish product, automation and environment problems.

## Runs

### 2026-12-27 · P1 · setup A · base 257bf31

- Expected one USB iPhone matching the physical Xcode destination. The first device query timed out. Retried with access to device services and matched the bus, CoreDevice and Xcode destinations. Developer Mode and pairing confirmed. The idle tunnel initially appeared disconnected. A direct disk services query succeeded and the refreshed device details showed a connected tunnel with services available.
- The local GitHub CLI failed authentication. The connector read the expected base. No remote changes. The local runner reported no Accessibility or screen capture grant. Foreground operation remains untested.
- First signing check lacked development profiles for the new app and runner. Next, check automatic signing and build for the selected device.

### 2026-12-27 · P2 · acceptance cases before implementation

Prove a fresh local Calculator result and return to Pair. With the code hidden, launch the physical client and open, cancel and reopen the camera. Detect three fresh invitations within five seconds each without moving the phone. Compare both displays, cancel twice and check both ends for absent trust and sessions. Supervise the third approval. Verify live authentication, reconnect, revoke and rejection. Keep manual and automated outcomes separate.

### 2026-12-27 · P2a · local builds and tests · fa7777c · setup A

- Expected the signed host and unsigned device-targeted test build to compile. Both passed on the committed sources, including host signature verification. No simulator or device execution is implied.
- Local tests passed 6/6 on the final run in 16.43 seconds. Five cases passed on first execution. The initial wrong-key test delivered no application request but timed out waiting for closure at five seconds. Bounded the channel handshake to eight seconds and allowed ten seconds for the assertion. The repeated test observed closure and a successful exchange with the right key.
- A synthetic invitation survived QR rendering and decoding. Loopback sessions verified two cancellations without persisted trust, explicit approval, live encrypted request and response, reconnect and stale-key rejection while a fresh invitation was available. These checks use memory-backed stores. They cannot prove camera focus, real Keychain behavior or LAN routing.
- Independent review identified interrupted approval, failed deletion, multiple interfaces, optical timing and missing supervised reconnect checks. The host now waits for the phone save acknowledgment and pauses access on failed deletion. Injected storage failures recovered in tests. Added network selection, a conservative reveal-to-request timing bound and separate opt-in physical tests. Follow-up review found no blocker for a local commit. Check host listener availability independently before attributing a disconnect to rejection.

### 2026-12-27 · P2b · physical prerequisites · setup A · change ending at fa7777c

- Automatic signing reported no available Xcode account twice. No matching profiles for the client or test runner. Owner action requested in Xcode. No signed installation or phone launch attempted. Do not repeat until the account state changes.
- Calculator started. The automation query timed out after 30 seconds and the expected application was not frontmost on recheck. Stopped without entering a calculation or sending input to another app. Asked the owner to check for prompts and confirm the desktop is free. No foreground retry yet.
- The intended code size is about 13.4 cm based on reported display dimensions. Actual placement, glare, framing, focus, OS permissions and all three fresh scans are untested. A local decode cannot establish any of them.
- Resume by refreshing the wired destination, signing and foreground state. Verify a fresh Calculator result and return to Pair, then test the physical scanner with the QR hidden. Keep first permissions and first trust supervised. A scan timing bound above five seconds needs independent optical timing. No PR or merge.

### 2026-12-27 · P2b retry · physical readiness · c5eb5c5 · setup A

- After owner account setup, the first signed test build referenced a missing runner profile. Retried with a fresh derived data directory. Build passed. Strict signature, development identity, team, bundle, expiration and device inclusion checks passed for both the client and UI runner.
- Confirmed the designated wired phone and installed the client. The first launch command placed its options after the bundle argument and was rejected locally. Corrected the ordering. The device reported launch success and an independent process check found the client running.
- Physical XCUITest opened the app, found Scan and tapped it. The hidden-code case failed on its first run after 18.9 seconds. The app was starting the camera and the test recording confirmed an unanswered Camera permission prompt. No Cancel, reopen or optical scan was proven. No pairing was attempted.
- Next, the owner handles Camera access. Repeat the same hidden-code scanner test, then resume the separate foreground and optical checks under supervision. The earlier Mac foreground interruption remains open.

### 2026-12-27 · P2b retry after Camera access · a2e9009 · setup A

- Rechecked the wired physical destination and repeated the same scanner case with the code hidden using the unchanged signed build from c5eb5c5.
- Pass on attempt two, 11.829 seconds. The runner launched the phone app, tapped Scan, observed Camera ready, tapped Cancel and saw Scan again. Repeated the sequence and confirmed the unpaired starting screen. The owner handled Camera permission between attempts.
- This verifies independent phone UI control and two camera starts. The Mac foreground stayed untouched. No QR, optical decode, Local Network permission, pairing or authenticated session was tested. Next, establish Mac foreground readiness and run supervised optical calibration.

### 2026-12-27 · P2c · physical pairing and revocation · bfeacb0 · setup A

- Recovered the earlier Calculator timeout with the app-specific UI tool. Verified a fresh 73 + 28 = 101, then returned to the signed host and verified the Pair window in front. This was direct Mac setup input. No system settings were changed.
- Three-invitation UI test passed on the first run in 185.631 seconds including human waits. The physical phone reached verification on each fresh invitation. Cancelled twice on the host. Both times the Mac returned to Pair and the phone exposed Scan with no Reconnect. There was no saved approval or authenticated state before the third request.
- The first reveal-to-request upper bound was 6.33 seconds including connection time. The camera left the scanner before confirmation but the exact optical interval and first number comparison were not independently confirmed. Treat that placement result as inconclusive. The next two bounds were 0.42 and 0.37 seconds. The owner confirmed both matches and supervised Allow on the third request. The phone reported authenticated after the live round trip. The Mac retained trust after the test ended, with viewing and control off.
- Relaunch and revocation passed on the first run in 33.059 seconds. The phone reconnected from saved trust without a scan. Independently confirmed the connected Mac UI and established socket routed over Wi-Fi while USB remained attached. Revoked this test pairing. The phone reported revocation and the session ended.
- Retained-key test passed on the first run in 14.318 seconds. Kept a fresh unscanned invitation available, verified the host listener before, during and after the attempt, and observed the old client disconnect with no authenticated state. The host stayed unpaired with the new invitation still available. Cancelled that invitation.
- Three physical test cases passed on their first runs, but the first optical timing and match remain open. Repeat under supervision before calling placement verified. Keep the revoked record until the rejection check is recorded. No PR, screen stream or remote input.

### 2026-12-27 · P2d · calibration preparation · 484eddf · setup A

- The Mac showed Pair and no active listener. The wired phone showed the retained disconnected pairing record on the first read-only UI test (4.588 seconds). No connection, deletion or new invitation. Other windows were present, so the desktop is not cleared for capture.
- Added an opt-in observer to the UI test. Synthetic Swift-to-Web-Crypto comparison passed three matching samples and a deliberate mismatch. Actual three-scan timing and comparison remain pending for the authorized desk run. No changes to production consent or trust.

### 2026-12-27 · P2d retry · 484eddf binaries · setup A

- Confirmed the same wired iPhone, unlocked desk, expected host with no trust, and no mirroring or active listener. The opt-in UI step removed the previously verified rejected record from the phone in 7.096 seconds. No other pairing was touched.
- The repeat passed on its first run in 58.567 seconds. The phone camera was ready before each fresh invitation. Read each phone verification label via physical XCUITest and the Mac label independently via accessibility. Compared only in memory. The conservative bounds from before presentation through the authenticated invitation request were 0.51, 0.46 and 0.46 seconds. All three matched without moving the phone or typing.
- Cancelled on the Mac after each of the first two matches. Both times the Mac returned to Pair, the phone returned to Scan and the runner verified absence of Reconnect. Only after the third fresh match did the operator click Allow. The host showed a connected phone with control off. The client confirmed an authenticated exchange. Left this new trust saved. No manual comparison or OS intervention during the repeat.
- Placement now passes 3/3. The earlier inconclusive scan remains in P2c. Recheck after any desk change. Next, validate saved reconnect across the coordinated view-only builds.

### 2026-12-27 · V1 · view-only acceptance plan

Start from the pairing checkpoint. Test explicit host start only with an authenticated peer. Render a bounded H.264 stream on the phone, verify two fresh Calculator results through independent Mac observation and the returned phone image in order, then stop and require removal of the last frame. Repeat for disconnect. Use Calculator-only capture if other windows are present and keep full-display coverage pending. No input channel.

### 2026-12-27 · V1 · local view-only checkpoint · 9fc0a17 · setup A

- Dependent branch from the change 1 checkpoint at f62ba0d. Existing pairing binaries retained separately for the calibration repeat. The two versions use different framing. Switch both apps together.
- Initial compile found an unavailable sample attachment property and an invalid optional chain. Corrected both against the installed SDK. Signed Mac, device client and UI runner built successfully. Verified all signatures and device provisioning. No change 2 installation or screen capture.
- Nine local tests passed in 19.58 seconds on the final run. Synthetic H.264 encoding, framing and decoding worked. Malformed and oversized samples were rejected. Encrypted loopback checks verified authentication gates, window-only refusal of full display sharing, consecutive frame delivery, Stop, source failure, disconnect, fresh reconnect without stale frames and revocation.
- Independent review prompted an explicit handshake gate, renderer readiness monitoring, one outstanding video frame with receiver acknowledgment, window-only enforcement at both ends, and scoped screenshot recognition with a baseline. Follow-up review found no local checkpoint blocker.
- At this earlier checkpoint, three timed matches, owner capture permission, two independent Calculator readings and clearing after Stop were outstanding. P2d subsequently closed the three-match gap. Other windows were present. Use only the single-window filter for this setup. Keep full-display acceptance open. No publication or merge.

### 2026-12-27 · V1a · physical reconnect · 117fefc · setup A

- Updated both signed apps together after the calibration pass at d80ad39. The host reopened paired. The phone launched and tapped window-only reconnect without a scan. It authenticated, verified sharing was off, disconnected and returned to the saved pairing. First attempt passed in 7.670 seconds.
- The host reported missing screen recording permission. Requested access through the signed app and paused for the Mac owner. No OS dialog was handled by the test operator. No capture started. Next, confirm the grant and the disposable Calculator window, then compare two fresh results using the phone image.

### 2026-12-27 · V1b · Calculator-only physical attempt 1 · a2a3e23 (117fefc binaries)

- Owner enabled screen recording and relaunched the host. Verified permission through the signed host. Physical client authenticated in window-only mode and the Mac offered only Calculator. The initial Share action stopped before video appeared. The test timed out waiting for Live at 96.399 seconds. No phone result or Stop proof on this attempt.
- Window metadata showed a 66 × 20 layer-zero helper in addition to the 230 × 408 Calculator window. Hypothesis: the single-window guard counted both. Updated the filter to require a visible, normally sized Calculator content window while continuing to reject ambiguity. Added setup-stage errors and size, visibility, identity and layer tests. Ten local tests passed in 19.55 seconds on 4053f3a.
- After updating just the signed host, macOS showed a stale application-closed alert. Paused input for owner dismissal. No full-display capture, permission changes by the runner or input from the phone.

### 2026-12-27 · V1b · Calculator-only physical attempt 2 · ef103fb (4053f3a host, 117fefc client)

- Owner dismissed the stale host alert. Confirmed the same wired phone, zero Calculator baseline, saved trust and no screen prompt. Window-only reconnect passed. The host offered Calculator without a display option.
- The revised selector allowed capture. The phone saw Live at about 16 seconds, verified the stream surface and baseline, then reported ready for the first change. macOS presented a system dialog at capture time. The operator did not interact with it and stopped sharing immediately upon identifying the interruption. The host showed sharing and control off. The phone test failed its live-state guard at 35.964 seconds as expected after the stop.
- This verifies delivery of the initial stream, not the two changed values or final image clearing. Owner action requested for the system dialog. The next attempt keeps the same window-only scope and both independent pixel checks.

### 2026-12-27 · V1b · pre-retry safety check · 99bedb2

- The designated wired phone was available. The Mac console was unlocked and idle on two checks with no detected system dialog. One Calculator window and one host window were present, but the active application and front normal window were outside the approved pair. No UI interaction, capture or test retry. No established product session. Trust unchanged.
- Prior evidence confirms the initial live video and baseline only. Resume once the owner brings the test host to the front. Both ordered numerical comparisons and the final cleared-image check remain pending.

### 2026-12-27 · V1b · Calculator-only physical attempt 3 · 17f605e (4053f3a host, 117fefc client)

- Relaunched only the idle Mac Remote host to restore foreground focus. Verified a clear console, one unambiguous Calculator with zero on its display, saved trust and the exact USB phone. The phone reconnected with the full-display option unavailable. Calculator-only capture reached the phone and the runner passed the baseline check.
- One bounded retry failed at 76.045 seconds. The Mac UI automation tool hit its interaction limit midway through entering 333 + 206 and its session reset. The phone timed out looking for 539. No complete result was entered. No second calculation or explicit Stop test ran.
- Independent evidence: Mac Calculator read 333 + 2 on recovery. Local OCR on the failure recording of the phone app read the same partial expression at 22, 28, 40 and 74 seconds. This confirms a live change in the stream. It does not satisfy either completed result assertion. The Mac showed the saved pairing with sharing and control off after the test ended. Cleared only the disposable calculation back to zero.
- Next run: split each Mac calculation into small action batches with an intermediate state check. Require both final values on both devices and confirm Stop removes the phone surface and stale pixels. Preserve this first automation failure separately from the earlier filter and prompt interruptions.

### 2026-12-27 · V1b · Calculator-only physical attempt 4 · d651ea3 (4053f3a host, 117fefc client and runner)

- After the owner returned the host to the foreground, checked the exact wired iPhone, saved trust and the two permitted Mac windows. Raise, Bring All to Front and direct window or title-bar clicks left the host active. Dock lookup timed out. Used native Computer Use clicks scoped to Calculator buttons in small batches with state checks. No shell launch or keystrokes. With sharing off, rehearsed 7 × 34 = 238 and cleared to zero.
- Reconnected in window-only mode and started Calculator sharing on the Mac. Read 9 × 28 = 252 and then 8 × 46 = 368 directly from Mac Calculator. Both appeared in order in the phone recording. Stopped sharing from the Mac after the second result. The runner had not registered the first result and attempted to capture the removed stream element. Live test failed at 50.930 seconds.
- The recording showed rotated backing pixels. Changed only the runner to read the stable app screenshot and account for orientation. Rebuilt and signed for the same phone. The next run tests that hypothesis.

### 2026-12-27 · V1b · Calculator-only physical attempt 5 · c5e29bf (4053f3a host, updated runner)

- Rechecked the designated USB phone and cleared Calculator. The authenticated phone again reached the Calculator-only baseline. Independently read 8 × 58 = 464 and then 9 × 43 = 387 on the Mac. Both appeared in order in the phone recording. The operator stopped sharing on the Mac. Live test failed at 47.431 seconds when its live-state guard detected the end of sharing while still waiting for the first answer.
- One operator ran both devices. No owner intervention during either run, new prompt, full-display capture or remote input. After each run the host showed saved trust with sharing and control off, Calculator was cleared and no established product connection remained.
- Both tests stopped before the runner reached its own Stop assertions. The orientation change did not resolve recognition. Paused physical retries after two misses. To reproduce, run the window-only test on a cleared Calculator, show a three-digit result, and compare live recognition with the corresponding phone recording. Next isolate the live snapshot geometry and image content using counts and dimensions only. Keep Stop verification independent of recognition success.

### 2026-12-27 · V1b · offline verification · e10e1fa · setup A

- Compared the Mac readings with actual phone recording frames. Independent review prompted checking for ambiguous or reversed answers and decoding the final frames sequentially. A seek near the end had shown only a black transition with a Live label. The next frame in both recordings shows Mac connected, Disconnect and Sharing is off.
- Attempt 4 first sampled 252 at 23.48 s and 368 at 44.48 s. The central Calculator area went black at 50.73 s and the off status appeared at 50.76 s. Attempt 5 first sampled 464 at 23.48 s and 387 at 41.42 s. The area went black at 47.12 s and the off status appeared at 47.15 s. Times are recording offsets, not transmission delays.
- Automated replay passed 2/2. Each answer appeared in at least two separate samples. Reversing the expected order correctly failed. Initial zero was read on the Mac. Replay checked the visible keypad, the central image and the final phone status, without a pixel-by-pixel comparison of the whole surface. The default local suite passed ten tests in 19.57 seconds and skipped the optional recording check.
- Live UI test passes remained at 0/2 on these two runs. Preserve the earlier interruptions. Full-display viewing and physical disconnect during streaming remain open. No publication.

### 2026-12-27 · V1c · isolation and disconnect · setup A

- The prior OCR found all four answers on the Mac across three orientations and four scales. The shared cropped reader at 8c97ed1 passed both private recordings and rejected reversed expectations. The new physical baseline failed at 20.785 seconds with zero recognized tokens across 13 screenshots. The phone recording showed a keypad. No numbers were entered. Stopped the session.
- At e6e1364, normalized screenshot pixels and retained one diagnostic crop on failure. Both fixture checks passed again. Set up 8 × 72 = 576 directly on Calculator with sharing off. On the physical phone, disconnected during Calculator video, reconnected with saved trust and disconnected again. The UI returned to paired, the stream element disappeared and reconnect showed sharing off. The 18.136-second test failed its deferred keypad assertion. Every byte in the live grayscale crop was zero.
- Independent recording check found 576 at 10.47 s, the paired screen without that image at 13.41 s and a connected off screen at 15.11 s. The host returned to paired and sharing off. Cleared Calculator. No network changes, remote input or human intervention. The screenshot path lost the pixels before OCR. Next, test a foreground-only phone screen sample against the same recognition and clearing assertions. Keep the Mac capture window-only.

### 2026-12-27 · V1c · physical recovery · f582dae · setup A

- Changed the UI test to read foreground phone screen PNG pixels under app and connection checks. Kept the host in Calculator-only mode. The live cropped region now had 44% lit pixels and a recognizable keypad. The earlier app screenshot crop was black. A synthetic black image failed the keypad and answer checks as required.
- First retry read 7 × 61 = 427 on the Mac and phone. A Computer Use action limit reset the operator session during a combined batch. The test timed out after 137.070 seconds awaiting Stop. The Mac recovered paired with sharing off. Cleared only Calculator.
- Kept each button batch to three clicks or fewer per tool call and checked the independent Mac display between batches. The live test passed in 30.851 seconds. Read 8 × 54 = 432 and 9 × 63 = 567. Waited for two consecutive matching phone pixel samples per result. Stopped on the Mac. The phone showed sharing off, with no stream surface, keypad or old result.
- With 567 still visible, a fresh live disconnect test passed in 15.223 seconds. Verified the same answer on the phone, tapped Disconnect there, verified the stream and keypad disappeared, reconnected with sharing off and disconnected again. The Mac was paired with control and sharing off. Cleared Calculator. No human intervention, remote input, network change or full-display capture.
- Final live cases passed 2/2 after recovery. Earlier failures remain above. Eleven default local tests passed in 19.64 seconds with the private replay skipped. Independent static review recommended a generic failure message to avoid printing unexpected OCR. Applied that message-only change and rebuilt the signed runner. The dedicated phone must remain free of unrelated overlays during screenshot tests. Full-display coverage pending. No publication.
- Both private recording tests passed the final reader and the reversed-order negative check failed as expected.

### 2026-12-29 · Phase 0 · Pairing review

- Rechecked PR #2 at 9526efa against 2ecc5f5. The application and test sources matched 484eddf. All six local tests passed and the unsigned Mac build and iOS build for testing passed. The previous three physical matches, cancellations, reconnect and revocation remain the hardware evidence.
- Review found that a failed supervised run could retain automatic attachments. Use a separate generated pairing configuration with both attachment lifetimes set to discard, and require it before the supervised test opens the camera. The synthetic channel test now binds to loopback. No new physical pairing or permission changes.
- A deliberately failing simulator test on a blank unpaired app produced no automatic capture. A deliberately added manual screenshot did survive the retention setting, so supervised pairing must never add explicit attachments. No QR, camera or pairing values were involved.
- A second synthetic failure with a missing UI element retained two text diagnostics, including the accessibility tree, despite discarding automatic images. The supervised runner now filters output and removes the entire temporary result bundle at exit. Keep the original build configuration unchanged.

### 2026-12-29 · Phase 0 · View-only review

- Rebuilt the isolated 3c5e27e tree. Eleven tests passed, the optional private recording test was skipped and both unsigned builds passed. The Mac and iPhone application sources match the earlier view-only checkpoint. Physical evidence remains the two independent Calculator results, Stop, live disconnect and saved reconnect above.
- The Swift package runs the tests on macOS and now declares that platform. The iPhone app and its runner continue to build through the native Xcode scheme. The control milestone must bound input while a changed frame awaits a receipt, even if the peer still sends heartbeats.
