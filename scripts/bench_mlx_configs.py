"""Dev experiment: compare mlx_whisper decoding settings on FLEURS Persian clips.

usage: python3 scripts/bench_mlx_configs.py TSV WAVDIR MODEL_REPO N
Prints WER/CER per config. Scoring removes punctuation, diacritics and ZWNJ and
maps Arabic letters to Persian (standard Persian WER practice).
"""
import json
import os
import re
import sys
import time

os.environ["HF_HUB_OFFLINE"] = "1"
import mlx_whisper  # noqa: E402

tsv, wavdir, model, n = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])

samples = []
for line in open(tsv, encoding="utf-8"):
    cols = line.rstrip("\n").split("\t")
    if len(cols) >= 3 and os.path.exists(os.path.join(wavdir, cols[1])):
        samples.append((os.path.join(wavdir, cols[1]), cols[2]))
    if len(samples) >= n:
        break


def norm(s):
    s = s.replace("ي", "ی").replace("ك", "ک").replace("‌", "").replace("ـ", "")
    s = re.sub(r"[ً-ٰٟ]", "", s)
    s = re.sub(r"[^\w\s]", " ", s)
    s = s.translate(str.maketrans("0123456789٠١٢٣٤٥٦٧٨٩", "۰۱۲۳۴۵۶۷۸۹۰۱۲۳۴۵۶۷۸۹"))
    return re.sub(r"\s+", " ", s).strip()


def ed(a, b):
    prev = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        cur = [i] + [0] * len(b)
        for j in range(1, len(b) + 1):
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] != b[j - 1]))
        prev = cur
    return prev[-1]


PROMPT = "سلام. این یک متن فارسی با نگارش درست، نیم‌فاصله و علائم نگارشی است."
configs = {
    "baseline(cond=False)": dict(condition_on_previous_text=False),
    "cond=True": dict(condition_on_previous_text=True),
    "no_timestamps": dict(condition_on_previous_text=False, without_timestamps=True),
    "prompt": dict(condition_on_previous_text=False, initial_prompt=PROMPT),
    "no_timestamps+prompt": dict(condition_on_previous_text=False, without_timestamps=True, initial_prompt=PROMPT),
    "no_logprob_fallback": dict(condition_on_previous_text=False, logprob_threshold=None, no_speech_threshold=None),
}
only = os.environ.get("CONFIGS")
if only:
    configs = {k: v for k, v in configs.items() if k in only.split(",")}

out = {}
for name, cfg in configs.items():
    we = wn = ce = cn = 0
    t0 = time.time()
    hyps = []
    for path, ref in samples:
        r = mlx_whisper.transcribe(path, path_or_hf_repo=model, language="fa", verbose=None, **cfg)
        hyp = r["text"]
        hyps.append(hyp)
        rn, hn = norm(ref), norm(hyp)
        we += ed(rn.split(), hn.split()); wn += len(rn.split())
        ce += ed(rn.replace(" ", ""), hn.replace(" ", "")); cn += len(rn.replace(" ", ""))
    dt = time.time() - t0
    print(f"{name:24s} WER {100*we/wn:5.2f}%  CER {100*ce/cn:5.2f}%  ({dt:.0f}s)", flush=True)
    out[name] = hyps
json.dump(out, open(f"build/bench/configs-{model.split('/')[-1]}.json", "w"), ensure_ascii=False)
