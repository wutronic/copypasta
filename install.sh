#!/bin/zsh
# One-step install: download dependencies, build, copy to /Applications, launch.
#   ./install.sh              full install
#   ./install.sh --build-only build into ./dist without installing
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]]; then
  echo "CopyPasta needs macOS 14 (Sonoma) or newer." >&2; exit 1
fi
if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift is missing. Install Apple's command line tools first:" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi

scripts/fetch-deps.sh
./build.sh

if [[ "${1:-}" == "--build-only" ]]; then
  echo "Done. The app is at dist/CopyPasta.app"
  exit 0
fi

DEST=/Applications
[[ -w "$DEST" ]] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }

pkill -x CopyPasta 2>/dev/null || true
rm -rf "$DEST/CopyPasta.app"
ditto dist/CopyPasta.app "$DEST/CopyPasta.app"
open "$DEST/CopyPasta.app"

echo
echo "Installed to $DEST/CopyPasta.app and launched."
echo "Look for the clipboard icon in your menu bar, then follow 'First run' in the README."
