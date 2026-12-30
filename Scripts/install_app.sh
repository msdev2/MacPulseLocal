#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
swift build -c release
STAGE=$(mktemp -d "$ROOT/.build/install.XXXXXX")
APP="$STAGE/MacPulse Local.app"
TARGET="/Applications/MacPulse Local.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/MacPulseLocal "$APP/Contents/MacOS/MacPulseLocal"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/transcribe.py "$APP/Contents/Resources/transcribe.py"
cp Resources/speech_worker.py "$APP/Contents/Resources/speech_worker.py"
cp Resources/studio_voice.py "$APP/Contents/Resources/studio_voice.py"
cp Resources/piper_voice.py "$APP/Contents/Resources/piper_voice.py"
cp Resources/download_whisper.py "$APP/Contents/Resources/download_whisper.py"
if [ -d Resources/Explain ]; then
    mkdir -p "$APP/Contents/Resources/Explain"
    cp Resources/Explain/*.png "$APP/Contents/Resources/Explain/" 2>/dev/null || true
fi
chmod +x "$APP/Contents/MacOS/MacPulseLocal"
SIGNING_ID=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { print $2; exit }')
if [ -z "$SIGNING_ID" ]; then
    SIGNING_ID=-
    printf '%s\n' "No Apple Development identity found; using ad hoc signing. macOS may require permissions again."
fi
codesign --force --sign "$SIGNING_ID" --identifier com.macpulse.local "$APP"
if [ -e "$TARGET" ]; then
    mv "$TARGET" "$STAGE/Previous MacPulse Local.app"
fi
mv "$APP" "$TARGET"
printf '%s\n' "$TARGET" "Previous bundle (if present): $STAGE"
