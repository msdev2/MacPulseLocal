"""Fast local Piper Hindi/Hinglish TTS worker. One JSON request and response per line."""
import contextlib
import json
import os
import sys
import wave

model_path = sys.argv[1]
protocol = sys.stdout

with contextlib.redirect_stdout(sys.stderr):
    try:
        from piper_tts import PiperVoice
    except ImportError:
        from piper import PiperVoice
    voice = PiperVoice.load(model_path)

protocol.write(json.dumps({"ready": True}) + "\n")
protocol.flush()

for line in sys.stdin:
    try:
        request = json.loads(line)
        text = (request.get("text") or "").strip()
        output = request["output"]
        if not text:
            raise ValueError("Empty text")
        with contextlib.redirect_stdout(sys.stderr):
            with wave.open(output, "wb") as wf:
                voice.synthesize_wav(text, wf)
        response = {"ok": True}
    except Exception as exc:
        response = {"ok": False, "error": str(exc)}
    protocol.write(json.dumps(response, ensure_ascii=False) + "\n")
    protocol.flush()
