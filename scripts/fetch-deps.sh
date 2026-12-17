#!/bin/zsh
# Downloads the sherpa-onnx runtime libraries (vendor/lib), which CopyPasta does not keep in git.
# The download is pinned to an exact release and checked against a SHA-256 checksum
# before it is unpacked. Nothing is executed from it.
# The speech model is downloaded later, from inside the app (Sources/CopyPasta/ModelDownload.swift).
set -euo pipefail
cd "$(dirname "$0")/.."

BASE=https://github.com/k2-fsa/sherpa-onnx/releases/download
SHERPA_VERSION=v2.0.3

case "$(uname -m)" in
  arm64)
    LIB_NAME=sherpa-onnx-$SHERPA_VERSION-osx-arm64-shared-no-tts-lib
    LIB_SHA=fb8854a17d2abd0704217da577a555a6b4b949f509f54f6e5386ded7c74b8818 ;;
  x86_64)
    LIB_NAME=sherpa-onnx-$SHERPA_VERSION-osx-x64-shared-no-tts-lib
    LIB_SHA=cd652ba19061af79af4c475681ae2a204e413f529d1e696c1d9517ac23214c07 ;;
  *) echo "Unsupported CPU: $(uname -m)" >&2; exit 1 ;;
esac

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# fetch <url> <sha256> <output file>
fetch() {
  echo "Downloading ${1:t} ..."
  curl --fail --location --proto '=https' --tlsv1.2 --progress-bar -o "$3" "$1"
  local actual
  actual=$(shasum -a 256 "$3" | awk '{print $1}')
  if [[ "$actual" != "$2" ]]; then
    echo "Checksum mismatch for ${1:t}" >&2
    echo "  expected $2" >&2
    echo "  got      $actual" >&2
    echo "Refusing to use this download." >&2
    exit 1
  fi
  echo "Checksum OK"
}

if [[ -f vendor/lib/libsherpa-onnx-c-api.dylib && -f vendor/lib/libonnxruntime.dylib ]]; then
  echo "Runtime already present (vendor/lib)"
else
  fetch "$BASE/$SHERPA_VERSION/$LIB_NAME.tar.bz2" "$LIB_SHA" "$TMP/lib.tar.bz2"
  mkdir -p "$TMP/lib" vendor/lib
  tar -xjf "$TMP/lib.tar.bz2" -C "$TMP/lib"
  cp "$TMP/lib/$LIB_NAME/lib/libsherpa-onnx-c-api.dylib" "$TMP/lib/$LIB_NAME/lib/libonnxruntime.dylib" vendor/lib/
fi

echo "Dependencies ready."
