#!/bin/bash
# Prepare a private copy next to the original so __TESTROOT__ stays valid.
# Run only after verifying the wired destination and supervised pairing window.
set -eu -o pipefail
: "${PHONE_ID:?Set PHONE_ID to the verified device}"
umask 077
[ "$#" -eq 1 ] && [ -f "$1" ] || { echo "Expected one generated iPhone .xctestrun file" >&2; exit 1; }
case "$1" in
    */RemoteClient_iphoneos*.xctestrun) ;;
    *) echo "Use the RemoteClient device build" >&2; exit 1 ;;
esac
results=$(mktemp -d "${TMPDIR:-/tmp}/MacRemotePairing.XXXXXXXX")
temp=$(mktemp "$(dirname "$1")/.pairing.XXXXXXXX")
cleanup() {
    rm -f "$temp" "$temp.xctestrun"
    rm -rf "$results"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
cp "$1" "$temp"
target=RemoteClientUITests
[ "$(plutil -extract "$target.IsUITestBundle" raw "$temp")" = true ]
for key in SystemAttachmentLifetime UserAttachmentLifetime; do
    plutil -replace "$target.$key" -string keepNever "$temp"
    [ "$(plutil -extract "$target.$key" raw "$temp")" = keepNever ]
done
plutil -replace "$target.PreferredScreenCaptureFormat" -string screenshots "$temp"
plutil -insert "$target.EnvironmentVariables.PRIVATE_PAIRING_RUN" -string 1 "$temp"
plutil -lint -s "$temp"
mv "$temp" "$temp.xctestrun"
# Failure diagnostics can include the accessibility tree even with images off.
# Keep only progress and the observer's encrypted output on the local console.
TEST_RUNNER_SUPERVISED_PAIRING=1 NSUnbufferedIO=YES xcodebuild test-without-building \
    -xctestrun "$temp.xctestrun" -destination "platform=iOS,id=$PHONE_ID" \
    -parallel-testing-enabled NO -resultBundlePath "$results/Pairing.xcresult" \
    -only-testing:RemoteClientUITests/SupervisedPairingTests 2>&1 |
    awk '/^Scan [123] (ready|reached comparison)\./ || /^Observation [123] [a-zA-Z0-9+\/=]+$/ {print; fflush()}'
