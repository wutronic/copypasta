#!/bin/zsh
# Builds CopyPasta.app into ./dist  (run ./install.sh for the full setup)
set -euo pipefail
cd "$(dirname "$0")"

if [[ ! -f vendor/lib/libsherpa-onnx-c-api.dylib ]]; then
  echo "Missing speech runtime. Run ./install.sh (or scripts/fetch-deps.sh) first." >&2
  exit 1
fi

swift build -c release
APP=dist/CopyPasta.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp .build/release/CopyPasta "$APP/Contents/MacOS/CopyPasta"
cp Resources/CopyPasta.icns "$APP/Contents/Resources/"

# sherpa-onnx runtime
cp vendor/lib/libsherpa-onnx-c-api.dylib vendor/lib/libonnxruntime.dylib "$APP/Contents/Frameworks/"

# Canary 180M Flash model -> ~/Library/Application Support/CopyPasta/models (installed once)
MODEL_DST="$HOME/Library/Application Support/CopyPasta/models/canary-180m-flash"
MODEL_SRC=models/canary-180m-flash
if [[ ! -f "$MODEL_DST/tokens.txt" && -d "$MODEL_SRC" ]]; then
  mkdir -p "$MODEL_DST"
  cp "$MODEL_SRC"/encoder.int8.onnx "$MODEL_SRC"/decoder.int8.onnx "$MODEL_SRC"/tokens.txt "$MODEL_DST/"
  echo "Installed model to $MODEL_DST"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>CopyPasta</string>
  <key>CFBundleIdentifier</key><string>local.copypasta</string>
  <key>CFBundleExecutable</key><string>CopyPasta</string>
  <key>CFBundleIconFile</key><string>CopyPasta.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>CopyPasta listens while you hold the talk shortcut and transcribes your speech on this Mac.</string>
</dict></plist>
PLIST

# Keep macOS privacy approvals across local builds when a development identity is available.
# Without one the app is ad-hoc signed ("-"): it works, but Accessibility must be re-granted after each rebuild.
sign_identity=${COPYPASTA_SIGN_IDENTITY:-}
if [[ -z "$sign_identity" ]]; then
  sign_identity=$(security find-identity -v -p codesigning 2>/dev/null | awk '
    /"Apple Development:/ { identity = $2; count++ }
    END { print (count == 1 ? identity : "-") }
  ')
fi
codesign --force --sign "$sign_identity" "$APP"/Contents/Frameworks/*.dylib
codesign --force --sign "$sign_identity" "$APP"
echo "Built $APP"
