"""User-initiated download of local Whisper models (MLX GPU or CTranslate2 CPU)."""
import os
import sys

os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"
from huggingface_hub import snapshot_download

target_dir = sys.argv[1]
requested = sys.argv[2] if len(sys.argv) > 2 else "faster-whisper-small"

ALLOWED_REPOS = {
    "faster-whisper-small": "Systran/faster-whisper-small",
    "faster-whisper-medium": "Systran/faster-whisper-medium",
    "mlx-community/whisper-large-v3-turbo": "mlx-community/whisper-large-v3-turbo",
}
repo_id = ALLOWED_REPOS.get(requested, "Systran/faster-whisper-small")

if repo_id.startswith("mlx-community/"):
    patterns = [
        "config.json",
        "*.safetensors",
        "tokenizer.json",
        "preprocessor_config.json",
        "generation_config.json",
        "vocab.json",
        "merges.txt",
        "added_tokens.json",
        "special_tokens_map.json",
    ]
else:
    patterns = [
        "config.json",
        "model.bin",
        "tokenizer.json",
        "vocabulary.*",
        "preprocessor_config.json",
    ]

snapshot_download(
    repo_id=repo_id,
    local_dir=target_dir,
    allow_patterns=patterns,
)
