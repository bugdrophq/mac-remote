# Mac Remote experiment log

**Current state** — Physical pairing acceptance passed, including three consecutive timed matches. The final pairing is saved. No screen viewing or input in this change.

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

### 2026-12-29 · Phase 0 · Pairing review

- Rechecked PR #2 at 9526efa against 2ecc5f5. The application and test sources matched 484eddf. All six local tests passed and the unsigned Mac build and iOS build for testing passed. The previous three physical matches, cancellations, reconnect and revocation remain the hardware evidence.
- Review found that a failed supervised run could retain automatic attachments. Use a separate generated pairing configuration with both attachment lifetimes set to discard, and require it before the supervised test opens the camera. The synthetic channel test now binds to loopback. No new physical pairing or permission changes.
- A deliberately failing simulator test on a blank unpaired app produced no automatic capture. A deliberately added manual screenshot did survive the retention setting, so supervised pairing must never add explicit attachments. No QR, camera or pairing values were involved.
- A second synthetic failure with a missing UI element retained two text diagnostics, including the accessibility tree, despite discarding automatic images. The supervised runner now filters output and removes the entire temporary result bundle at exit. Keep the original build configuration unchanged.
