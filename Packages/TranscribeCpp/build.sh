#!/bin/bash
# Builds TranscribeCpp.xcframework for the Mac (Apple GPU on Apple silicon) from a pinned transcribe.cpp commit.
# Needs cmake (brew install cmake). Run it once after cloning, and again when the commit changes.
set -euo pipefail

COMMIT=762cd9f9df42975a91a2690012fa12c3f34d2528
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --quiet https://github.com/anomalyco/transcribe.cpp "$WORK/transcribe.cpp"
git -C "$WORK/transcribe.cpp" checkout --quiet "$COMMIT"
TRANSCRIBE_XCFRAMEWORK_SLICES=macos bash "$WORK/transcribe.cpp/scripts/ci/build_xcframework.sh"

rm -rf "$HERE/TranscribeCpp.xcframework"
cp -R "$WORK/transcribe.cpp/bindings/swift/build-apple/TranscribeCpp.xcframework" "$HERE/"
echo "Built $HERE/TranscribeCpp.xcframework from transcribe.cpp $COMMIT"
