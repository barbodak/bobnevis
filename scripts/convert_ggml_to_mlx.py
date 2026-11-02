"""Convert a whisper.cpp ggml model (e.g. a Persian fine-tune) to MLX format for mlx_whisper.

usage: python3 scripts/convert_ggml_to_mlx.py GGML_FILE OUT_DIR [--dtype float16]

ggml whisper files store tensors under OpenAI's names (encoder.blocks.0.attn.query.weight,
mlp.0/mlp.2 …). MLX expects the same names except mlp1/mlp2, convolutions with the
kernel axis last, and no encoder positional embedding (MLX computes it).
Only numpy and mlx are needed.
"""
import json
import os
import struct
import sys

import mlx.core as mx
import numpy as np

src, out_dir = sys.argv[1], sys.argv[2]
dtype = mx.float16
if "--dtype" in sys.argv and sys.argv[sys.argv.index("--dtype") + 1] == "float32":
    dtype = mx.float32


def read(f, fmt):
    size = struct.calcsize(fmt)
    return struct.unpack(fmt, f.read(size))


weights = {}
with open(src, "rb") as f:
    (magic,) = read(f, "<i")
    assert magic == 0x67676D6C, f"not a ggml file (magic {magic:#x})"
    hp = read(f, "<11i")
    keys = ["n_vocab", "n_audio_ctx", "n_audio_state", "n_audio_head", "n_audio_layer",
            "n_text_ctx", "n_text_state", "n_text_head", "n_text_layer", "n_mels", "ftype"]
    hparams = dict(zip(keys, hp))
    print("hparams:", hparams)

    n_mel, n_fft = read(f, "<2i")
    f.seek(n_mel * n_fft * 4, os.SEEK_CUR)          # mel filters (unused)
    (n_tokens,) = read(f, "<i")
    for _ in range(n_tokens):                       # vocabulary (mlx_whisper has its own)
        (length,) = read(f, "<i")
        f.seek(length, os.SEEK_CUR)

    while True:
        header = f.read(12)
        if len(header) < 12:
            break
        n_dims, name_len, ftype = struct.unpack("<3i", header)
        dims = read(f, f"<{n_dims}i")
        name = f.read(name_len).decode("utf-8")
        shape = tuple(reversed(dims))               # ggml lists the fastest axis first
        if ftype == 0:
            dt, nbytes = np.float32, 4
        elif ftype == 1:
            dt, nbytes = np.float16, 2
        else:
            raise SystemExit(f"unsupported tensor type {ftype} for {name} (quantized models aren't supported)")
        count = int(np.prod(shape))
        data = np.frombuffer(f.read(count * nbytes), dtype=dt).reshape(shape)
        weights[name] = data

print(f"read {len(weights)} tensors")

converted = {}
for name, value in weights.items():
    if name == "encoder.positional_embedding":
        continue                                    # MLX computes sinusoids itself
    key = name.replace("mlp.0", "mlp1").replace("mlp.2", "mlp2")
    if name in ("encoder.conv1.bias", "encoder.conv2.bias") and value.ndim == 2:
        value = value.reshape(-1)                   # ggml stores these as (n, 1)
    if "conv" in key and value.ndim == 3:
        value = value.swapaxes(1, 2)                # (out, in, k) → (out, k, in)
    converted[key] = mx.array(value.astype(np.float32)).astype(dtype)

os.makedirs(out_dir, exist_ok=True)
mx.save_safetensors(os.path.join(out_dir, "weights.safetensors"), converted)
config = {k: v for k, v in hparams.items() if k != "ftype"}
config["model_type"] = "whisper"
with open(os.path.join(out_dir, "config.json"), "w") as f:
    json.dump(config, f, indent=2)
print("wrote", out_dir)
