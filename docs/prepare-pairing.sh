#!/bin/sh
# Prepare a private copy next to the original so __TESTROOT__ stays valid.
# This script neither starts a test nor interacts with a device.
set -eu
umask 077
[ "$#" -eq 1 ] && [ -f "$1" ] || { echo "Expected one generated iPhone .xctestrun file" >&2; exit 1; }
case "$1" in
    */RemoteClient_iphoneos*.xctestrun) ;;
    *) echo "Use the RemoteClient device build" >&2; exit 1 ;;
esac
dest="$(dirname "$1")/SupervisedPairing.xctestrun"
temp=$(mktemp "$dest.XXXXXX")
trap 'rm -f "$temp"' EXIT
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
mv "$temp" "$dest"
printf '%s\n' "$dest"
