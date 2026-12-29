"""Every part of Hoopoe asking for the big libraries at the same moment, in fresh programs (hoopoe/loads.py, 0.44.74):
    python bench/loads.py [how many times]
"""
import subprocess, sys
from pathlib import Path

ONE = '''
import sys, threading
sys.path.insert(0, %r); sys.setswitchinterval(1e-5)
from hoopoe import loads
errs, gate = [], threading.Barrier(9)
def a(): loads.search(); import chromadb; chromadb.PersistentClient
def b(): loads.search(); from zotero_mcp.semantic_search import create_semantic_search
def c(): loads.reader(); from zotero_mcp.local_db import LocalZoteroReader
def go(f):
    gate.wait()
    try: f()
    except BaseException as e: errs.append(f"{type(e).__name__}: {e}"[:120])
ts = [threading.Thread(target=go, args=(f,)) for f in (a, b, c) * 3]
[t.start() for t in ts]; [t.join() for t in ts]
import numpy as np; np.linalg.norm(np.asarray([[1, 2]], dtype=np.float32))
print("; ".join(errs) or "fine")
''' % str(Path(__file__).resolve().parent.parent)
n = int(sys.argv[1]) if len(sys.argv) > 1 else 10
bad = [o for o in (subprocess.run([sys.executable, "-c", ONE], capture_output=True, text=True) for _ in range(n)) if o.stdout.strip() != "fine"]
print(f"{n - len(bad)} of {n} fine" + "".join(f"\n{(o.stdout + o.stderr)[-300:]}" for o in bad[:3]))
sys.exit(bool(bad))
