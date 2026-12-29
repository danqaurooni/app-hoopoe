"""Reranking: the index finds candidate passages by meaning (bge-m3); a reranker then reads each one beside the
question and orders them by how well they answer it. Optional (Settings → Corpus), off by default.

The model is a setting, like the embedding model: any Hugging Face cross-encoder that sentence-transformers can load
(BAAI/bge-reranker-v2-m3, mixedbread-ai/mxbai-rerank-large-v1…), or one of Qwen3's rerankers (0.6B, 4B, 8B), which
are loaded in their sequence-classification form (tomaarsen/Qwen3-Reranker-*-seq-cls) and given the prompt they were
trained with. The default is Qwen/Qwen3-Reranker-4B (Apache 2.0). It runs on this Mac (Apple's GPU when there is one),
in Hoopoe's own process, downloaded once the first time, and is unloaded after 20 minutes without a search.

zotero-mcp has a reranker setting of its own, but it gives the model bare (question, passage) pairs; Qwen3's rerankers
need them wrapped in their prompt, so Hoopoe reranks here instead.
"""
from __future__ import annotations

import re
import threading
import time

DEFAULT_MODEL = "Qwen/Qwen3-Reranker-4B"
INSTRUCTION = ("Given a research question, retrieve passages from scholarly books and articles that answer it, "
               "argue about it, or give evidence for it")
MAX_TOKENS = 1024     # a passage is a few hundred tokens; longer inputs only cost time
IDLE_UNLOAD = 20 * 60

_PREFIX = ('<|im_start|>system\nJudge whether the Document meets the requirements based on the Query and the '
           'Instruct provided. Note that the answer can only be "yes" or "no".<|im_end|>\n<|im_start|>user\n')
_SUFFIX = "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"


def resolve(name: str) -> tuple[str, bool]:
    """(what to load, whether it takes Qwen3's prompt). Qwen's own Qwen3-Reranker ids are causal language models;
    sentence-transformers loads the sequence-classification copies of them."""
    name = (name or DEFAULT_MODEL).strip()
    if m := re.fullmatch(r"(?i)qwen/qwen3-reranker-([0-9.]+b)", name):
        return f"tomaarsen/Qwen3-Reranker-{m.group(1).upper()}-seq-cls", True
    return name, "qwen3-reranker" in name.lower()


class RerankError(Exception):
    pass


class _QwenScorer:
    """Qwen3-Reranker in its sequence-classification form (one logit: yes minus no), given Qwen's prompt directly.
    The passage is what gets cut when the input is too long, never the prompt around it."""

    def __init__(self, path: str, device: str, kwargs: dict):
        from transformers import AutoModelForSequenceClassification, AutoTokenizer
        self.tok = AutoTokenizer.from_pretrained(path, padding_side="left")
        self.model = AutoModelForSequenceClassification.from_pretrained(path, **kwargs).to(device).eval()
        if self.model.config.pad_token_id is None:
            self.model.config.pad_token_id = self.tok.pad_token_id if self.tok.pad_token_id is not None else self.tok.eos_token_id
        self.device = device
        self.head = self.tok.encode(_PREFIX, add_special_tokens=False)
        self.tail = self.tok.encode(_SUFFIX, add_special_tokens=False)

    def score(self, question: str, passages: list[str], batch: int = 8) -> list[float]:
        import torch
        room = MAX_TOKENS - len(self.head) - len(self.tail)
        out: list[float] = []
        for i in range(0, len(passages), batch):
            ids = []
            for p in passages[i:i + batch]:
                body = self.tok.encode(f"<Instruct>: {INSTRUCTION}\n<Query>: {question}\n<Document>: {p}",
                                       add_special_tokens=False)[:room]
                ids.append(self.head + body + self.tail)
            enc = self.tok.pad({"input_ids": ids}, padding=True, return_tensors="pt").to(self.device)
            with torch.no_grad():
                logits = self.model(**enc).logits
            out += torch.sigmoid(logits[:, 0].float()).tolist()
        return out


class Reranker:
    def __init__(self, model_name=lambda: DEFAULT_MODEL):
        self.model_name = model_name   # read at each load: the setting can change
        self._loaded = None            # the name the loaded model was loaded as
        self._qwen = False
        self._model = None
        self._lock = threading.Lock()
        self._last = 0.0
        self.state = "off"         # off · loading · ready · failed
        self.error = ""
        threading.Thread(target=self._unload_when_idle, daemon=True).start()

    def ready(self) -> bool:
        """Loaded, and with the model the setting names now."""
        return self.state == "ready" and self._loaded == (self.model_name() or DEFAULT_MODEL)

    def warm(self):
        """Load (and, the first time, download) the model in the background."""
        if self.state == "loading" or self.ready():
            return
        threading.Thread(target=lambda: self._load_quietly(), daemon=True).start()

    def _load_quietly(self):
        try:
            self._load()
        except RerankError:
            pass

    def _load(self):
        with self._lock:
            name = self.model_name() or DEFAULT_MODEL
            if self._model is not None and self._loaded == name:
                return self._model
            self._model, self.state, self.error = None, "loading", ""
            path, qwen = resolve(name)
            from . import loads
            loads.search()      # numpy whole before torch asks for it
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
                if qwen:
                    # Straight through transformers, with the prompt Qwen trained it on. (sentence-transformers 5
                    # and later wrap pairs in the model's chat template, which Qwen's doesn't take: "cannot carry a
                    # 'query'/'document' pair".)
                    model = _QwenScorer(path, device, kwargs)
                else:
                    try:
                        model = CrossEncoder(path, device=device, max_length=MAX_TOKENS, model_kwargs=kwargs)
                    except TypeError:   # an older sentence-transformers without model_kwargs
                        model = CrossEncoder(path, device=device, max_length=MAX_TOKENS)
            except Exception as e:  # not on Hugging Face, no network for the first download, not enough memory…
                self.state, self.error = "failed", f"couldn't load {name}: {type(e).__name__}: {e}"[:400]
                raise RerankError(self.error)
            self._model, self._loaded, self._qwen, self.state, self._last = model, name, qwen, "ready", time.time()
            return model

    def rerank(self, question: str, passages: list[str]) -> list[float]:
        """A relevance score (0–1) for each passage, in the order given."""
        if not passages:
            return []
        model = self._load()
        self._last = time.time()
        try:
            with self._lock:
                if self._qwen:
                    scores = model.score(question, passages)
                else:
                    scores = model.predict([[question, p] for p in passages], batch_size=8, show_progress_bar=False)
        except Exception as e:   # a reranking problem never fails the search: it goes on in the index's order
            raise RerankError(f"reranking failed: {type(e).__name__}: {e}"[:400])
        self._last = time.time()
        return [float(s) for s in scores]

    def unload(self):
        with self._lock:
            self._model, self._loaded, self.state, self.error = None, None, "off", ""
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
