# MacPulse Local

Native macOS 14+ menu bar utility. Project: `~/Downloads/work/MacPulseLocal`.
Installed app: `/Applications/MacPulse Local.app`.

## Build and open

```sh
cd ~/Downloads/work/MacPulseLocal
./Scripts/install_app.sh
open '/Applications/MacPulse Local.app'
```

Requires Xcode command line tools and a running local Ollama server at
`http://localhost:11434`. Select an installed model in Settings. The app
discovers models when you refresh. Use a vision capable model for image chat.
The installer builds a release bundle, signs it locally and stages the previous
bundle under `.build/install.*`.

## Floating bubble

- Single click: open or close chat near the bubble.
- Double click: rewrite selected text.
- Hold or right click: open the action menu.
- Drag: move the bubble; its position is saved.
- Hover: full opacity. Hide it from the menu and restore it in Settings or the menu bar.
- Press Control + Space to start continuous voice. Press it again or Escape to stop.
- Each 3-second speech pause sends a turn. Voice playback pauses microphone capture
  until the reply finishes.
- Control + Option + Space toggles chat. Command + Shift + R opens rewrite.

Chat accepts images, PDFs and text files (up to four attachments, 8 MB each).
Use the paperclip or drag files into the chat. Rewrite offers polish, shortening,
grammar, reply ideas and a custom instruction. If the target app blocks editing,
copy the result and paste it manually.

Enable Video context in chat to include the current camera frame with each
typed or voice turn. Select a vision capable Ollama model in Settings. The
preview stays visible while enabled; Stop camera or close chat to end capture.

## Voice and screen tools

Voice transcription uses the existing local environment and model under
`~/Downloads/work/ai-video-bot`. Keep its `.toolchain_venv` and
`.toolchain_models/faster-whisper-base` available. Spoken replies use the local
voice bridge when available. Natural Hindi, English and Hinglish requests go
through the local model.

Ask in chat or by voice to capture the current screen to the clipboard, review
its layout, or generate a UI concept. Review and generation send the screenshot
to the configured LAN Studio at `http://192.168.1.9:8766`. That service must be
reachable. The generated concept can be copied or saved from chat. Mouse
actions require a preview and confirmation.

## Storage

Scan apps and caches, select a development folder for stale dependencies, or
select a folder for large files and exact duplicate detection. Results show
sizes and reasons. Pin or exclude file results using the context menu; manage
exclusions from Storage Cleaner. AI explanations use file metadata, not file
contents. Review selected items before moving them to Trash. Duplicate cleanup
keeps at least one copy. Manage Ollama models separately in the model section.
Scan summaries and recent history appear on the dashboard.

## Permissions

In Settings, grant Accessibility for selection and pointer actions, Screen
Recording for screenshots, Microphone for voice input and Camera for video context. Full Disk Access is
optional for protected folders. macOS may require restarting the app after a
permission change. Refresh permission status in Settings.

Reminders, quiet hours, mute and optional idea nudges are configured in
Reminders. Timers run while MacPulse Local is open.

## Source layout

- `Sources/MacPulseLocal/App`: app shell, menu bar, bubble and panels.
- `Sources/MacPulseLocal/Core`: Ollama, routing, permissions, voice, screen,
  mouse and reminders.
- `Sources/MacPulseLocal/Storage`: inventory, duplicate scanning and model management.
- `Sources/MacPulseLocal/UI`: SwiftUI screens.
- `Resources`: bundle metadata, icon and transcription bridge.
- `Scripts`: release installation.
- `ThirdParty`: Freefall attribution and license.
