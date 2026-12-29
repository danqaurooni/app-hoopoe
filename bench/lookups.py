"""The app's lookups (the @ list, the scope and its menu) while slow jobs run: they have threads of their own (0.44.71).
Starts its own server in this process, on the bench's home:
    HOME=<bench home> HOOPOE_FAKE_ENGINE=1 python bench/lookups.py
"""
import asyncio, sys, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import httpx
from hoopoe.library import Library
from hoopoe.server import create_app

SLOW, MANY = 6, 40
Library.running_jobs = lambda *a, **k: time.sleep(SLOW) or []


async def main():
    app = create_app(token="bench")
    ctx = {"context": [{"type": "library"}, {"type": "vault"}]}
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://127.0.0.1", timeout=60,
                                 headers={"X-Hoopoe-Token": "bench"}) as c:
        await c.get("/api/library/search?q=wheels")   # the library read once
        jobs = [asyncio.create_task(c.get("/api/index/jobs")) for _ in range(MANY)]
        await asyncio.sleep(0.5)
        bad = 0
        for what, go in (("the @ list", lambda: c.get("/api/library/search?q=wheels")), ("the scope", lambda: c.post("/api/scope", json=ctx)),
                         ("the scope's menu", lambda: c.post("/api/scope/menu", json={**ctx, "sign": "+", "q": "w"}))):
            t = time.time(); r = await go(); s = time.time() - t
            ok = r.status_code == 200 and s < 1
            bad += not ok
            print(("ok   " if ok else "FAIL ") + f"{what} in {s:.1f} s, {MANY} slow jobs running ({r.status_code})")
        for j in jobs: j.cancel()
    print("all good" if not bad else f"{bad} failed")
    sys.stdout.flush()
    import os; os._exit(bool(bad))


asyncio.run(main())
