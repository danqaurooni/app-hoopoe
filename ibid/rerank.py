"""Reranking: the index finds candidate passages by meaning (bge-m3); a reranker then reads each one beside the
question and orders them by how well they answer it. Optional (Settings → Index → Search), off by default.

The model is Qwen3-Reranker-4B (Apache 2.0), in the sequence-classification form sentence-transformers can load
(tomaarsen/Qwen3-Reranker-4B-seq-cls). It runs on this Mac (Apple's GPU when there is one), in Ibid.'s own process:
about 8 GB of memory while loaded, downloaded once (about 8 GB) the first time. It is unloaded after 20 minutes
without a search.

zotero-mcp has a reranker setting of its own, but it gives the model bare (question, passage) pairs; Qwen3's reranker
needs them wrapped in its prompt, so Ibid. reranks here instead.
"""
from __future__ import annotations

import threading
import time

MODEL = "tomaarsen/Qwen3-Reranker-4B-seq-cls"
LABEL = "Qwen3-Reranker-4B"
INSTRUCTION = ("Given a research question, retrieve passages from scholarly books and articles that answer it, "
               "argue about it, or give evidence for it")
MAX_TOKENS = 1024     # a passage is a few hundred tokens; longer inputs only cost time
IDLE_UNLOAD = 20 * 60

_PREFIX = ('<|im_start|>system\nJudge whether the Document meets the requirements based on the Query and the '
           'Instruct provided. Note that the answer can only be "yes" or "no".<|im_end|>\n<|im_start|>user\n')
_SUFFIX = "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"


class RerankError(Exception):
    pass


class Reranker:
    def __init__(self):
        self._model = None
        self._lock = threading.Lock()
        self._last = 0.0
        self.state = "off"         # off · loading · ready · failed
        self.error = ""
        threading.Thread(target=self._unload_when_idle, daemon=True).start()

    def warm(self):
        """Load (and, the first time, download) the model in the background."""
        if self.state in ("loading", "ready"):
            return
        threading.Thread(target=lambda: self._load_quietly(), daemon=True).start()

    def _load_quietly(self):
        try:
            self._load()
        except RerankError:
            pass

    def _load(self):
        with self._lock:
            if self._model is not None:
                return self._model
            self.state, self.error = "loading", ""
            try:
                import torch
                import transformers
                from sentence_transformers import CrossEncoder
            except ImportError as e:
                self.state, self.error = "failed", f"a library the reranker needs is missing ({e.name})"
                raise RerankError(self.error)
            major, minor = (int(x) for x in transformers.__version__.split(".")[:2])
            if (major, minor) < (4, 51):
                self.state = "failed"
                self.error = f"the reranker needs transformers 4.51 or later (this Mac has {transformers.__version__})"
                raise RerankError(self.error)
            device = "mps" if torch.backends.mps.is_available() else "cuda" if torch.cuda.is_available() else "cpu"
            kwargs = {"torch_dtype": torch.float16} if device != "cpu" else {}
            try:
                try:
                    model = CrossEncoder(MODEL, device=device, max_length=MAX_TOKENS, model_kwargs=kwargs)
                except TypeError:   # an older sentence-transformers without model_kwargs
                    model = CrossEncoder(MODEL, device=device, max_length=MAX_TOKENS)
            except Exception as e:  # no network for the first download, not enough memory…
                self.state, self.error = "failed", f"couldn't load {LABEL}: {type(e).__name__}: {e}"[:400]
                raise RerankError(self.error)
            self._model, self.state, self._last = model, "ready", time.time()
            return model

    def rerank(self, question: str, passages: list[str]) -> list[float]:
        """A relevance score (0–1) for each passage, in the order given."""
        if not passages:
            return []
        model = self._load()
        self._last = time.time()
        query = f"{_PREFIX}<Instruct>: {INSTRUCTION}\n<Query>: {question}\n"
        pairs = [[query, f"<Document>: {p}{_SUFFIX}"] for p in passages]
        with self._lock:
            scores = model.predict(pairs, batch_size=8, show_progress_bar=False)
        self._last = time.time()
        return [float(s) for s in scores]

    def unload(self):
        with self._lock:
            self._model, self.state, self.error = None, "off", ""
        try:
            import gc, torch
            gc.collect()
            if torch.backends.mps.is_available():
                torch.mps.empty_cache()
        except Exception:
            pass

    def _unload_when_idle(self):
        while True:
            time.sleep(60)
            if self._model is not None and time.time() - self._last > IDLE_UNLOAD:
                self.unload()
