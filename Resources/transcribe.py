"""Local Whisper worker supporting Apple Silicon MLX (primary) and faster-whisper (fallback).
One JSON request and response per line.
"""
import contextlib
import json
import os
import re
import sys
import time
import unicodedata
import wave

import numpy as np

os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"
os.environ["HF_HUB_OFFLINE"] = "1"

MODEL_PATH = sys.argv[1]
BACKEND = sys.argv[2] if len(sys.argv) > 2 else "faster-whisper"

HINGLISH_PROMPT = (
    "नमस्ते, आज मैं अपने काम के बारे में बात कर रहा हूँ। "
    "Please note down this update, और मुझे बताओ कि next step क्या है।"
)
HINDI_PROMPT = "नमस्ते, मैं हिंदी में बात कर रहा हूँ। कृपया मेरी मदद करें।"
ENGLISH_PROMPT = "Hello, I am speaking in English. Please help me with this request."

# Common Whisper silence hallucinations across Hindi/English.
HALLUCINATION_EXACT = {
    "thank you", "thank you.", "thank you for watching", "thank you for watching.",
    "thanks for watching", "thanks for watching.", "subscribe", "bye", "bye.",
    "धन्यवाद", "धन्यवाद।", "शुक्रिया", "शुक्रिया।", "सब्सक्राइब", "सब्सक्राइब करें।",
    "आपका बहुत-बहुत धन्यवाद", "आपका बहुत-बहुत धन्यवाद।",
    "सब्स्क्राइब", "सब्स्क्राइब करें।",
}


def load_wav_16k_float32(path: str) -> np.ndarray:
    """Load 16 kHz mono 16-bit PCM WAV directly into float32 [-1, 1] without ffmpeg."""
    with wave.open(path, "rb") as wf:
        if wf.getnchannels() == 1 and wf.getsampwidth() == 2 and wf.getframerate() == 16000:
            raw = wf.readframes(wf.getnframes())
            return np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
    raise ValueError("Expected 16kHz mono 16-bit PCM WAV")


def has_foreign_script(text: str) -> bool:
    for c in text:
        if unicodedata.category(c).startswith("L"):
            name = unicodedata.name(c, "")
            if "LATIN" not in name and "DEVANAGARI" not in name:
                return True
    return False


def foreign_letter_ratio(text: str) -> float:
    letters = [c for c in text if unicodedata.category(c).startswith("L")]
    if not letters:
        return 0.0
    foreign = sum(
        1 for c in letters
        if "LATIN" not in unicodedata.name(c, "") and "DEVANAGARI" not in unicodedata.name(c, "")
    )
    return foreign / len(letters)


def clean_text(text: str) -> str:
    text = re.sub(r"([।!?.,])\1+", r"\1", text)
    text = re.sub(r"\s+", " ", text).strip()
    if text.lower() in HALLUCINATION_EXACT:
        return ""
    return text


def has_speech_energy(audio: np.ndarray) -> bool:
    if audio.size < 1600:
        return False
    rms = float(np.sqrt(np.mean(audio * audio)))
    return rms >= 0.004


def make_mlx_worker(model_path: str):
    import mlx.core as mx
    import mlx_whisper
    from mlx_whisper.transcribe import ModelHolder

    # Pre-load weights into Metal unified memory once.
    with contextlib.redirect_stdout(sys.stderr):
        ModelHolder.get_model(model_path, mx.float16)

    def run(audio_path: str, mode: str, preview: bool) -> dict:
        audio = load_wav_16k_float32(audio_path)
        if not has_speech_energy(audio):
            return {"text": "", "language": mode, "backend": "mlx"}

        # For Hinglish, auto-detect language with a code-mixed Devanagari+Latin prompt
        # so pure English stays Latin, pure Hindi stays Devanagari, and mixed speech
        # naturally blends both without forcing English words into Hindi script.
        if mode == "hinglish":
            primary_lang = None
            prompt = HINGLISH_PROMPT
        elif mode == "hi":
            primary_lang = "hi"
            prompt = HINDI_PROMPT
        elif mode == "en":
            primary_lang = "en"
            prompt = ENGLISH_PROMPT
        else:
            primary_lang = None
            prompt = None

        temps = (0.0,) if preview else (0.0, 0.2, 0.4)

        def decode(lang, init_prompt):
            return mlx_whisper.transcribe(
                audio,
                path_or_hf_repo=model_path,
                language=lang,
                task="transcribe",
                initial_prompt=init_prompt,
                temperature=temps,
                condition_on_previous_text=False,
                no_speech_threshold=0.6,
                compression_ratio_threshold=2.4,
                logprob_threshold=-1.0,
                verbose=None,
            )

        with contextlib.redirect_stdout(sys.stderr):
            result = decode(primary_lang, prompt)
            detected = result.get("language") or primary_lang or ""
            text = clean_text(result.get("text", ""))

            # If auto-detect drifted into a non-Latin/non-Devanagari language (e.g. Urdu/Arabic
            # for Hindi audio), retry anchored to Hindi with our Hinglish prompt.
            if mode == "hinglish" and (
                (detected and detected not in ("hi", "en")) or foreign_letter_ratio(text) > 0.05
            ):
                retry_hi = decode("hi", HINGLISH_PROMPT)
                hi_text = clean_text(retry_hi.get("text", ""))
                if hi_text and foreign_letter_ratio(hi_text) <= 0.05:
                    text = hi_text
                    detected = "hi"
                else:
                    retry_en = decode("en", ENGLISH_PROMPT)
                    en_text = clean_text(retry_en.get("text", ""))
                    if en_text and foreign_letter_ratio(en_text) <= 0.05:
                        text = en_text
                        detected = "en"
            elif mode in ("hi", "en") and foreign_letter_ratio(text) > 0.15:
                retry = decode(mode, prompt)
                retry_text = clean_text(retry.get("text", ""))
                if retry_text and foreign_letter_ratio(retry_text) < foreign_letter_ratio(text):
                    text = retry_text

        # Strip rare stray foreign characters only if text is otherwise clean Latin/Devanagari.
        if mode in ("hinglish", "hi", "en") and text:
            if foreign_letter_ratio(text) > 0.35:
                raise ValueError(f"Unexpected script detected ({detected or 'unknown'}); please speak again.")
            if has_foreign_script(text):
                text = "".join(
                    c for c in text
                    if not unicodedata.category(c).startswith("L")
                    or "LATIN" in unicodedata.name(c, "")
                    or "DEVANAGARI" in unicodedata.name(c, "")
                )
                text = clean_text(text)

        return {"text": text, "language": detected, "backend": "mlx"}

    return run


def make_faster_whisper_worker(model_path: str):
    from faster_whisper import WhisperModel

    with contextlib.redirect_stdout(sys.stderr):
        model = WhisperModel(
            model_path,
            device="cpu",
            compute_type="int8",
            cpu_threads=min(8, os.cpu_count() or 4),
            local_files_only=True,
        )

    def run(audio_path: str, mode: str, preview: bool) -> dict:
        if mode == "hinglish":
            primary_lang = None
            prompt = HINGLISH_PROMPT
        elif mode == "hi":
            primary_lang = "hi"
            prompt = HINDI_PROMPT
        elif mode == "en":
            primary_lang = "en"
            prompt = ENGLISH_PROMPT
        else:
            primary_lang = None
            prompt = None

        def decode(lang, init_prompt):
            segments, info = model.transcribe(
                audio_path,
                language=lang,
                task="transcribe",
                initial_prompt=init_prompt,
                beam_size=1 if preview else 5,
                temperature=0.0 if preview else [0.0, 0.2, 0.4],
                condition_on_previous_text=False,
                vad_filter=True,
                vad_parameters={"min_silence_duration_ms": 700, "speech_pad_ms": 300},
            )
            return clean_text(" ".join(s.text.strip() for s in segments)), (info.language or lang or "")

        with contextlib.redirect_stdout(sys.stderr):
            text, detected = decode(primary_lang, prompt)
            if mode == "hinglish" and (
                (detected and detected not in ("hi", "en")) or foreign_letter_ratio(text) > 0.05
            ):
                hi_text, hi_lang = decode("hi", HINGLISH_PROMPT)
                if hi_text and foreign_letter_ratio(hi_text) <= 0.05:
                    text, detected = hi_text, hi_lang
                else:
                    en_text, en_lang = decode("en", ENGLISH_PROMPT)
                    if en_text and foreign_letter_ratio(en_text) <= 0.05:
                        text, detected = en_text, en_lang

        if mode in ("hinglish", "hi", "en") and text:
            if foreign_letter_ratio(text) > 0.35:
                raise ValueError(f"Unexpected script detected ({detected or 'unknown'}); please speak again.")
            if has_foreign_script(text):
                text = "".join(
                    c for c in text
                    if not unicodedata.category(c).startswith("L")
                    or "LATIN" in unicodedata.name(c, "")
                    or "DEVANAGARI" in unicodedata.name(c, "")
                )
                text = clean_text(text)

        return {"text": text, "language": detected, "backend": "faster-whisper"}

    return run


try:
    if BACKEND == "mlx":
        transcribe_fn = make_mlx_worker(MODEL_PATH)
    else:
        transcribe_fn = make_faster_whisper_worker(MODEL_PATH)
    print(json.dumps({"ready": True, "backend": BACKEND}), flush=True)
except Exception as exc:
    print(json.dumps({"ready": False, "error": f"Model load failed ({BACKEND}): {exc}"}), flush=True)
    sys.exit(1)

for line in sys.stdin:
    try:
        request = json.loads(line)
        mode = request.get("language", "hinglish")
        preview = bool(request.get("preview"))
        start = time.monotonic()
        result = transcribe_fn(request["audio"], mode, preview)
        result["ms"] = int((time.monotonic() - start) * 1000)
        response = result
    except Exception as exc:
        response = {"error": str(exc)}
    print(json.dumps(response, ensure_ascii=False), flush=True)
