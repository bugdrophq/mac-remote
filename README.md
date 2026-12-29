# Mac Remote

View and control one awake Mac from an iPhone on the same local network. Pair with a QR code, see the desktop, tap, scroll and type.

**Change 1 passed physical pairing checks.** The menu bar host and iPhone app paired after two cancelled scans, reconnected with saved trust and rejected revoked access. Viewing and input come later.

| Change | What the phone should do |
| --- | --- |
| 1. Pair | Scan a fresh invitation, verify both ends and reconnect with saved approval. |
| 2. See | Display live changes from one Mac display. |
| 3. Control | Operate Calculator, TextEdit and a browser through the streamed image. |
| 4. Recover | Reconnect after interruption and work from another room without USB. |

The [MVP plan](docs/mvp.md) covers desk setup, permission checks, acceptance tests and later performance work. The [experiment log](docs/experiment.md) tracks results, including failed attempts.

## Build and test

Use Xcode with a local development signing team. The checked-in project is generated from `project.yml` with XcodeGen. Run `xcodegen generate` after adding files or changing targets. Leave signing settings outside version control.

1. Run `swift test` for the invitation, QR rendering and encrypted loopback tests. These use synthetic data, temporary in-memory trust and no physical camera.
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

Use the same client arguments with `test-without-building` instead of `build-for-testing`. Run `-only-testing:RemoteClientUITests/ScannerTests` with the QR hidden after the owner has handled Camera access. For supervised pairing only, use a separate configuration that discards automatic captures even on failure. Never add manual attachments to pairing tests. Xcode can keep explicit attachments despite the retention setting. Keep the original generated run file for other cases. Stop if preparation fails. Keep the QR hidden until the phone reports readiness.

```sh
(
  set -eu
  run=$(sh docs/prepare-pairing.sh .local/DerivedData/Build/Products/RemoteClient_iphoneos*.xctestrun)
  TEST_RUNNER_SUPERVISED_PAIRING=1 xcodebuild test-without-building \
    -xctestrun "$run" -destination "platform=iOS,id=$PHONE_ID" \
    -only-testing:RemoteClientUITests/SupervisedPairingTests
)
```

The operator must independently time detection, compare both displays, cancel twice and supervise the third approval. A passing UI test alone cannot establish those observations. In Debug builds the Mac displays an upper bound from before QR presentation to receipt of the scanned request. A bound above five seconds needs separate optical timing. Keep the owner present for first-use OS prompts. Stop if any unexpected prompt or device appears.

After pairing, run only `SupervisedRevocationTests/testReconnectThenReject` with `TEST_RUNNER_SUPERVISED_REVOCATION=1` during supervised revocation. Then display a new invitation on the host without scanning it. Use `SupervisedRevocationTests/testRetainedKeyRejected` with `TEST_RUNNER_SUPERVISED_REJECTION=1` and verify the Mac stays unpaired with its listener available. A connection error alone does not prove rejection. Keep phone trust until this check finishes. Only after independently verifying revocation and recording rejection, select `SupervisedRevocationTests/testForgetRevokedMac` with `TEST_RUNNER_SUPERVISED_FORGET_REVOKED=1` to forget the old development pairing before an authorized fresh run.

The first implementation supports one Mac on a private IPv4 LAN and a phone on the same subnet over Wi-Fi. It uses the address in the invitation and a fixed TCP port. Saved pairing assumes a stable Mac LAN address. A network change may require returning to the original network or explicit revocation and a new pairing.

See [agent instructions](AGENTS.md), the [autonomous workflow](.agents/skills/autonomous-work/SKILL.md) and the [handoff checklist](.agents/skills/autonomous-work/handoff-checklist.md).

### Private optical checks

For independent comparison, create a single [display observer](docs/display-observer.js) in an isolated Web Crypto context. Supply only its public key as `TEST_RUNNER_DISPLAY_OBSERVER` for the supervised test. The UI runner reads the visible phone label and emits an encrypted observation per scan. Pass the attempt number, corresponding observation and the current six-digit Mac accessibility label to `compare` in memory. Never print the accessibility tree or labels. Discard the observer after the run. Record only match status and the timing bound. A missing reading, mismatch, loss of focus or expired request stops the run. The observer cannot grant approval. Only the agreed in-app action by the supervised operator can establish trust.
