# Freefall comparison

Reference: the MIT licensed checkout at `~/Downloads/work/freefall`.
MacPulse uses its own local planner and the adapted mouse event code credited
in `ThirdParty/Freefall`.

## Available in MacPulse

- Background, Drive, Dry run and Guide screen modes. Drive requires an explicit
  setting. Background targets a visible app window using Accessibility and
  process events; apps that do not accept these events may need Drive.
- Screen observations during a task, change detection, a fresh observation
  before dispatch, and a visible cursor. Guide can point, highlight, draw
  arrows and lines, and label controls.
- Click, double/right click, drag, scroll in four directions, type, keyboard
  shortcuts, open apps, and copy a screen region. Each mutating screen step
  asks for approval. Esc twice stops the task; Drive also stops on user input.
- Website, email draft/send, settings and local reminder actions.
- Optional authenticated loopback MCP tools for observation, tasks, status
  and stopping. Enable in Settings > Local MCP and copy the connection
  configuration. Screen access and task requests require local approval.
- Local action timings: `~/Library/Application Support/MacPulse Local/agent-timing.jsonl`.
  The log contains timings and action names, not screen images or typed text.

## Differences from Freefall

- MacPulse uses local Ollama vision and Whisper transcription. Freefall's hosted
  provider adapters, ChatGPT sign-in, realtime audio, live speech interruption,
  and separate decision providers are not bundled.
- MacPulse plans one step at a time. It does not stream model command lines,
  expose Freefall's complete command grammar or implement its external pointer
  service, standalone brain server, CLI, replay or benchmark tools.
- Guide marks are temporary. Freefall's full ink editing, persistent drawing
  IDs and held-key/button commands are not available.
- Background capture requires a visible, unminimized window. Some menus and
  applications do not expose usable Accessibility controls. Screen Recording
  is required for screen observation; Accessibility is required for input.
