"""JSON-lines bridge to AI Cartoon Studio's local Chatterbox Hindi voice."""
from pathlib import Path
import contextlib
import json
import os
import sys

root = Path(sys.argv[1]).expanduser().resolve()
sys.path.insert(0, str(root))
os.environ["HF_HUB_OFFLINE"] = "1"
protocol = sys.stdout

with contextlib.redirect_stdout(sys.stderr):
    import soundfile as sf
    from studio.hindi_voice import synthesize

for line in sys.stdin:
    try:
        request = json.loads(line)
        text = request["text"]
        # The studio's multilingual model accepts Hindi mixed with Latin English.
        # English-only text uses its English language conditioning.
        mode = request.get("language", "hinglish")
        language = ("en" if mode == "en" else "hi") if mode != "auto" else (
            "hi" if any("\u0900" <= c <= "\u097f" for c in text) else "en")
        voice = request.get("voice", "Chatterbox Hindi Female")
        if voice not in ("Chatterbox Hindi Female", "Chatterbox Hindi Male"):
            voice = "Chatterbox Hindi Male" if voice == "Rishi" else "Chatterbox Hindi Female"
        with contextlib.redirect_stdout(sys.stderr):
            audio = synthesize(text, language, pace=1, kind="explain", voice=voice)
            sf.write(request["output"], audio, 24000)
        response = {"ok": True}
    except Exception as exc:
        response = {"ok": False, "error": str(exc)}
    protocol.write(json.dumps(response, ensure_ascii=False) + "\n")
    protocol.flush()
