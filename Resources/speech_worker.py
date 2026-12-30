"""Local Kokoro speech worker. One JSON request and response per line."""
import contextlib
import json
import os
import re
import sys

studio = sys.argv[1]
sys.path.insert(0, studio)
with contextlib.redirect_stdout(sys.stderr):
    import numpy as np
    import soundfile as sf
    import torch
    from kokoro import KPipeline
    torch.set_num_threads(4)
    pipeline = KPipeline(lang_code="h")

# Roman Hindi in user-entered reminders needs Hindi pronunciation in the Hindi voice.
HINDI = {
    "thoda": "थोड़ा", "thodi": "थोड़ी", "paani": "पानी", "pani": "पानी",
    "piyein": "पिएँ", "piya": "पिया", "karein": "करें", "karo": "करो",
    "aur": "और", "hai": "है", "hain": "हैं", "ho": "हो", "nahi": "नहीं",
    "ab": "अब", "aap": "आप", "ka": "का", "ki": "की", "ke": "के",
    "mein": "में", "se": "से", "liye": "लिए", "liyein": "लिएँ",
    "subah": "सुबह", "shaam": "शाम", "raat": "रात", "baje": "बजे",
    "dobara": "दोबारा", "khul": "खुल", "gaya": "गया", "gayi": "गई",
    "raha": "रहा", "rahi": "रही", "chahiye": "चाहिए", "batayein": "बताएँ",
}
ROMAN_HINDI = re.compile(r"(?<![A-Za-z0-9_])(?:" + "|".join(HINDI) + r")(?![A-Za-z0-9_])", re.I)

for line in sys.stdin:
    try:
        request = json.loads(line)
        voice = "hm_omega" if request.get("voice") == "Rishi" else "hf_alpha"
        text = ROMAN_HINDI.sub(lambda match: HINDI[match.group().lower()], request["text"])
        # Give each sentence room to breathe while keeping the same speaker.
        sentences = re.split(r"(?<=[।!?])\s+|(?<=\.)\s+(?=[A-Z\u0900-\u097F])", text.strip())
        chunks = []
        with contextlib.redirect_stdout(sys.stderr):
            for sentence in filter(None, sentences):
                speed = 1.02 if len(sentence) < 140 else 0.98
                part = [audio.detach().cpu().numpy()
                        for _, _, audio in pipeline(sentence, voice=voice, speed=speed)]
                if part and chunks:
                    chunks.append(np.zeros(3600, dtype=np.float32))
                chunks.extend(part)
            if not chunks:
                raise RuntimeError("No speech generated")
            sf.write(request["output"], np.concatenate(chunks), 24000)
        response = {"ok": True}
    except Exception as exc:
        response = {"ok": False, "error": str(exc)}
    print(json.dumps(response, ensure_ascii=False), flush=True)
