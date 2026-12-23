"""The models the Corpus settings offer, looked up each time the pane asks (no list kept in the code):

- embedding models: the ones Ollama has on this Mac (localhost:11434/api/tags), then Ollama's catalog of embedding
  models (ollama.com/search?c=embedding), most popular first;
- reranking models: Hugging Face's text-ranking models, most downloaded first (huggingface.co/api/models), marking
  those already downloaded to this Mac (the Hugging Face cache).

A source that doesn't answer (offline, Ollama not running) is left out and named in "errors"; the setting's current
value is always offered, so the list never loses what is chosen.
"""
from __future__ import annotations

import json
import os
import re
import urllib.request
from pathlib import Path

TIMEOUT = 6
UA = {"User-Agent": "Hoopoe (research assistant; model list)"}


def _get(url: str, timeout: float = TIMEOUT) -> bytes:
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=timeout) as r:
        return r.read()


def _hf_cached() -> set[str]:
    home = Path(os.environ.get("HF_HOME") or Path.home() / ".cache" / "huggingface")
    hub = Path(os.environ.get("HF_HUB_CACHE") or home / "hub")
    return {p.name[len("models--"):].replace("--", "/") for p in hub.glob("models--*")} if hub.exists() else set()


def embedding_models(current: str = "") -> dict:
    options, errors, seen = [], [], set()

    def add(name: str, note: str):
        base = name[:-len(":latest")] if name.endswith(":latest") else name   # keep a size tag (qwen3-embedding:4b)
        if base and base not in seen:
            seen.add(base)
            options.append({"id": base, "note": note})

    installed = set()
    try:
        tags = json.loads(_get("http://127.0.0.1:11434/api/tags", timeout=2))
        for m in tags.get("models", []):
            name = m.get("name") or m.get("model") or ""
            fam = " ".join(m.get("details", {}).get("families") or []).lower()
            # Ollama doesn't flag embedding models as such: keep the ones whose name or family says so.
            if re.search(r"embed|bge|e5|minilm|arctic|gte|bert", name.lower() + " " + fam):
                installed.add(name[:-len(":latest")] if name.endswith(":latest") else name)
                add(name, "on this Mac")
    except Exception:
        errors.append("Ollama on this Mac didn't answer (is it running?)")
    try:
        html = _get("https://ollama.com/search?c=embedding").decode("utf-8", "replace")
        for name in re.findall(r'href="(?:https://ollama\.com)?/library/([\w.\-]+)"', html):
            add(name, "on this Mac" if name in installed else "Ollama library: downloaded when the Corpus is rebuilt")
    except Exception:
        errors.append("Ollama's model list (ollama.com) couldn't be reached")
    if current and current not in seen:
        options.insert(0, {"id": current, "note": "current"})
    return {"options": options, "errors": errors}


def reranking_models(current: str = "", default: str = "") -> dict:
    options, errors, seen = [], [], set()
    cached = _hf_cached()

    def add(name: str, note: str = ""):
        if name and name not in seen:
            seen.add(name)
            options.append({"id": name, "note": note or ("on this Mac" if name in cached else "")})

    try:
        data = json.loads(_get("https://huggingface.co/api/models?pipeline_tag=text-ranking&sort=downloads&direction=-1&limit=40"))
        for m in data:
            mid = m.get("id") or m.get("modelId") or ""
            # Only what this Mac can run as a reranker here: not quantized files for other runtimes, not image rerankers.
            if re.search(r"(?i)gguf|mlx|onnx|-vl-", mid) or m.get("library_name") not in (None, "sentence-transformers", "transformers"):
                continue
            dl = m.get("downloads")
            add(mid, ("on this Mac · " if mid in cached else "") + (f"{dl:,} downloads last month" if isinstance(dl, int) else ""))
    except Exception:
        errors.append("Hugging Face's model list couldn't be reached")
    for name in (default, current):
        if name and name not in seen:
            options.insert(0, {"id": name, "note": "current" if name == current else "default"})
            seen.add(name)
    return {"options": options, "errors": errors}
