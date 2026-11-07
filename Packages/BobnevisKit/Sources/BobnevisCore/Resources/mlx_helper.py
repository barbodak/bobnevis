"""Bobnevis MLX helper: keeps an mlx_whisper model loaded and answers requests.

Protocol: one JSON object per line on stdin, one JSON reply per line on stdout.
  {"cmd": "load", "model": "<hf repo or local path>"}
  {"cmd": "transcribe", "audio": "<path to raw float32 16 kHz mono>", "language": "fa" | null, "final": true}
Progress (frames done/total) is printed by mlx_whisper's tqdm bar on stderr.
"""
import json
import os
import sys

os.environ.setdefault("HF_HUB_OFFLINE", "1")  # use local models only, never download

import threading  # noqa: E402
import time  # noqa: E402

import numpy as np  # noqa: E402

try:
    import mlx_whisper  # noqa: E402
except Exception as exc:  # pragma: no cover
    print(json.dumps({"ok": False, "error": f"mlx_whisper is not installed: {exc}"}), flush=True)
    sys.exit(1)

model_path = None

# --- Memory hygiene -----------------------------------------------------------
# MLX keeps freed GPU buffers in a cache that otherwise only grows (many GB on long
# files). Cap it and empty it after every request.
try:
    import mlx.core as mx
    _set_limit = getattr(mx, "set_cache_limit", None) or getattr(getattr(mx, "metal", None), "set_cache_limit", None)
    _clear = getattr(mx, "clear_cache", None) or getattr(getattr(mx, "metal", None), "clear_cache", None)
    if _set_limit:
        _set_limit(512 * 1024 * 1024)
except Exception:  # pragma: no cover
    _clear = None


def release_memory():
    if _clear:
        try:
            _clear()
        except Exception:
            pass


# Exit if the app/CLI that started us dies (never leave an orphan holding the model).
_parent = os.getppid()


def _watch_parent():
    while True:
        time.sleep(2)
        if os.getppid() != _parent:
            os._exit(0)


threading.Thread(target=_watch_parent, daemon=True).start()


# Replies are the only thing allowed on stdout. Libraries print things like
# "Detected language: English" with automatic language; send all of that to stderr.
_replies = sys.stdout
sys.stdout = sys.stderr


def reply(obj):
    _replies.write(json.dumps(obj, ensure_ascii=False) + "\n")
    _replies.flush()


def transcribe(req):
    audio = np.fromfile(req["audio"], dtype=np.float32)
    if audio.size < 1600:
        return {"ok": True, "text": "", "segments": [], "language": req.get("language")}
    final = req.get("final", True)
    result = mlx_whisper.transcribe(
        audio,
        path_or_hf_repo=model_path,
        language=req.get("language"),
        task="transcribe",
        temperature=(0.0, 0.2, 0.4, 0.6, 0.8, 1.0) if final else 0.0,
        compression_ratio_threshold=2.4,
        logprob_threshold=-1.0,
        no_speech_threshold=0.6,
        condition_on_previous_text=False,  # stops repetition loops from spreading
        initial_prompt=req.get("prompt"),
        **({} if final else {"sample_len": 160}),
        verbose=False if req.get("progress") else None,  # tqdm progress on stderr for files
    )
    segments = [
        {"start": float(s["start"]), "end": float(s["end"]), "text": s["text"].strip()}
        for s in result.get("segments", [])
        if s["text"].strip()
    ]
    return {
        "ok": True,
        "text": " ".join(s["text"] for s in segments),
        "segments": segments,
        "language": result.get("language"),
    }


for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    try:
        req = json.loads(line)
        if req["cmd"] == "load":
            model_path = req["model"]
            # Warm up: load weights and compile with a short silent clip.
            mlx_whisper.transcribe(np.zeros(16000, dtype=np.float32), path_or_hf_repo=model_path,
                                   language="fa", verbose=None)
            release_memory()
            reply({"ok": True})
        elif req["cmd"] == "transcribe":
            try:
                reply(transcribe(req))
            finally:
                release_memory()
        elif req["cmd"] == "ping":
            reply({"ok": True})
        else:
            reply({"ok": False, "error": f"unknown command {req['cmd']}"})
    except Exception as exc:
        reply({"ok": False, "error": str(exc)})
