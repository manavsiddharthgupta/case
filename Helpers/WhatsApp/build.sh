#!/bin/bash
# Builds the WhatsApp helper for every architecture Xcode is building, and signs it so Case.app's signature stays whole.
# Usage: build.sh <output path>. Xcode runs it from the "Build the WhatsApp helper" phase.
set -euo pipefail

output="$1"
here="$(cd "$(dirname "$0")" && pwd)"
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:$PATH"
command -v go >/dev/null || { echo "error: Go isn't installed. Run: brew install go" >&2; exit 1; }

archs="${ARCHS:-$(uname -m)}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

slices=()
for arch in $archs; do
  goarch="$arch"
  [ "$arch" = "x86_64" ] && goarch="amd64"
  (cd "$here" && CGO_ENABLED=1 GOOS=darwin GOARCH="$goarch" CC="clang -arch $arch" \
    MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-26.0}" \
    go build -mod=readonly -trimpath -ldflags="-s -w" -o "$work/case-whatsapp-$arch" .)
  slices+=("$work/case-whatsapp-$arch")
done

mkdir -p "$(dirname "$output")"
lipo -create "${slices[@]}" -output "$output"
codesign --force --options runtime --timestamp=none --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$output"
