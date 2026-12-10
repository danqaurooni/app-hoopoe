"""Hoopoe's own sign-in to Claude: a one-year token from `claude setup-token`, kept in the macOS Keychain and handed to
Claude Code with every answer (CLAUDE_CODE_OAUTH_TOKEN), so Hoopoe doesn't depend on Claude Code's own sign-in, which
lapses now and then. Without the token, Claude Code's sign-in is used, as before.

SignIn runs `claude setup-token` behind a pseudo-terminal (it is an interactive program): it opens Claude's page in the
browser; once you approve, it prints the token, which goes into the Keychain."""
from __future__ import annotations

import os
import re
import select
import subprocess
import threading
import time

SERVICE, ACCOUNT = "Hoopoe Claude token", "hoopoe"
# The items under the earlier names (Hodhod until 0.32, Ibid. until 0.27): copied to the new item on first read.
OLD_ITEMS = (("Hodhod Claude token", "hodhod"), ("Ibid Claude token", "ibid"))
YEAR = 365 * 86400
TOKEN_RE = re.compile(r"sk-ant-oat\d\d-[A-Za-z0-9_\-]*")
URL_RE = re.compile(r"https://\S*(?:claude\.ai|anthropic\.com)/\S*oauth\S*")
# Claude Code draws its screen with Ink: words are placed by cursor moves (ESC[<n>G) rather than spaces, so a move
# becomes a space; every other control sequence goes.
MOVE = re.compile(r"\x1b\[\d*[GC]")
ANSI = re.compile(r"\x1b\[[0-9;?<>=]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()][A-Za-z0-9]|\x1b[78=>]|\r")
BOX = "│┃║╭╮╰╯─━┌┐└┘├┤"


def clean(raw: str) -> str:
    return ANSI.sub("", MOVE.sub(" ", raw))

_cache: dict = {"tok": None, "t": 0.0}


def find_token(text: str, final: bool = False) -> str:
    """The token in Claude Code's output. A long one may be wrapped: lines right after it that hold nothing but token
    characters are its continuation (a line with other words is not)."""
    lines = [ln.strip().strip(BOX).strip() for ln in text.split("\n")]   # a token may sit in a box: │ sk-ant-… │
    for i, line in enumerate(lines):
        m = TOKEN_RE.search(line)
        if not m:
            continue
        tok = m.group(0)
        at_end = m.end() == len(line)
        last = i
        if at_end:   # it reaches the line's end: it may go on below
            for j in range(i + 1, len(lines)):
                if lines[j] and re.fullmatch(r"[A-Za-z0-9_\-]+", lines[j]):
                    tok += lines[j]
                    last = j
                else:
                    break
        # Done once a complete line follows it (the last piece of the output may still be arriving), or at the end.
        complete = len(lines) - 1 > last + 1 or (not at_end and len(lines) - 1 > i)
        return tok if len(tok) >= 40 and (final or complete) else ""
    return ""


def is_auth_problem(text: str) -> bool:
    """Whether an engine error is about the sign-in (expired, revoked, missing)."""
    low = (text or "").lower()
    return any(w in low for w in ("failed to authenticate", "oauth", "401", "invalid api key", "not logged in",
                                  "please run /login", "authentication_error", "invalid bearer token", "token has expired"))


def token() -> str:
    """Hoopoe's token from the Keychain ("" if none). Read once a minute at most: each read is a `security` call."""
    if _cache["tok"] is not None and time.time() - _cache["t"] < 60:
        return _cache["tok"]
    tok = ""
    try:
        p = subprocess.run(["security", "find-generic-password", "-s", SERVICE, "-a", ACCOUNT, "-w"],
                           capture_output=True, text=True, timeout=30)
        tok = p.stdout.strip() if p.returncode == 0 else ""
        for old_service, old_account in OLD_ITEMS if not tok else ():
            # An earlier name's item: copied under the new name; the old one goes once the copy is there.
            o = subprocess.run(["security", "find-generic-password", "-s", old_service, "-a", old_account, "-w"],
                               capture_output=True, text=True, timeout=30)
            if o.returncode == 0 and o.stdout.strip():
                tok = o.stdout.strip()
                w = subprocess.run(["security", "add-generic-password", "-U", "-s", SERVICE, "-a", ACCOUNT, "-w", tok],
                                   capture_output=True, timeout=30)
                again = subprocess.run(["security", "find-generic-password", "-s", SERVICE, "-a", ACCOUNT, "-w"],
                                       capture_output=True, text=True, timeout=30)
                if w.returncode == 0 and again.stdout.strip() == tok:
                    subprocess.run(["security", "delete-generic-password", "-s", old_service, "-a", old_account],
                                   capture_output=True, timeout=30)
                break
    except (OSError, subprocess.SubprocessError):
        pass
    _cache.update(tok=tok, t=time.time())
    return tok


def save(tok: str) -> None:
    subprocess.run(["security", "add-generic-password", "-U", "-s", SERVICE, "-a", ACCOUNT, "-w", tok],
                   capture_output=True, timeout=30, check=True)
    _cache.update(tok=tok, t=time.time())


def forget() -> None:
    subprocess.run(["security", "delete-generic-password", "-s", SERVICE, "-a", ACCOUNT], capture_output=True, timeout=30)
    for old_service, old_account in OLD_ITEMS:
        subprocess.run(["security", "delete-generic-password", "-s", old_service, "-a", old_account], capture_output=True, timeout=30)
    _cache.update(tok="", t=time.time())


def verify(cli: str, tok: str) -> tuple[bool, str]:
    """One tiny request through Claude Code with the token: (works, what Claude Code said if not)."""
    env = {k: v for k, v in os.environ.items() if k != "ANTHROPIC_API_KEY"}
    env["CLAUDE_CODE_OAUTH_TOKEN"] = tok
    try:
        p = subprocess.run([cli, "-p", "Reply with exactly: OK", "--max-turns", "1"], capture_output=True, text=True,
                           env=env, timeout=120)
    except (OSError, subprocess.SubprocessError) as e:
        return False, str(e)
    said = (p.stdout + p.stderr).strip()
    return (p.returncode == 0 and not is_auth_problem(said)), said[-300:] or f"exit {p.returncode}"


def env() -> dict:
    """What Claude Code gets in its environment for Hoopoe's sign-in (nothing: Claude Code's own)."""
    tok = token()
    return {"CLAUDE_CODE_OAUTH_TOKEN": tok} if tok else {}


class SignIn:
    """One `claude setup-token` run at a time. state: idle | waiting | done | failed (with error)."""

    def __init__(self):
        self.state, self.error, self.url = "idle", "", ""
        self.needs_code = False   # Claude Code asked for the code Claude's page shows (it couldn't come back by itself)
        self._proc: subprocess.Popen | None = None
        self._fd = -1
        self._lock = threading.Lock()

    def status(self) -> dict:
        return {"state": self.state, "error": self.error, "url": self.url, "needs_code": self.needs_code}

    def start(self, cli: str | None, on_done=None) -> dict:
        with self._lock:
            if self.state == "waiting":
                return self.status()
            if not cli:
                self.state, self.error = "failed", "Claude Code isn't installed on this Mac (Hoopoe answers through it)."
                return self.status()
            self.state, self.error, self.url, self.needs_code = "waiting", "", "", False
        threading.Thread(target=self._run, args=(cli, on_done), daemon=True).start()
        return self.status()

    def send(self, code: str) -> None:
        """The code Claude's page shows, for when the browser can't hand it back to Claude Code by itself."""
        if self.state == "waiting" and self._fd >= 0 and code.strip():
            os.write(self._fd, (code.strip() + "\r").encode())

    def cancel(self) -> None:
        p = self._proc
        if p and p.poll() is None:
            p.terminate()
        if self.state == "waiting":
            self.state, self.error = "idle", ""

    def _accept(self, cli: str, tok: str, on_done) -> None:
        """The token only counts once Claude Code answers with it: a token read wrongly from the screen (or refused)
        would otherwise send every answer back to signing in."""
        ok, why = verify(cli, tok)
        if not ok:
            # The token's shape (never the token) helps tell a misread from a refusal.
            self.state, self.error = "failed", (f"Claude didn't accept the new sign-in: {why} "
                                                f"(read a token of {len(tok)} characters, …{tok[-4:]})")
            return
        save(tok)
        self.state = "done"
        if on_done:
            on_done()

    def _run(self, cli: str, on_done) -> None:
        import pty
        master, slave = pty.openpty()
        import fcntl
        import struct
        import termios
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 500, 0, 0))   # wide: the token on one line
        self._fd = master
        out, opened = "", False
        try:
            env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_API_KEY")}
            env.update(TERM="xterm-256color", COLUMNS="400", LINES="50")
            self._proc = subprocess.Popen([cli, "setup-token"], stdin=slave, stdout=slave, stderr=slave, env=env,
                                          start_new_session=True, close_fds=True)
            os.close(slave)
            slave = -1
            deadline = time.time() + 15 * 60
            while time.time() < deadline:
                r, _, _ = select.select([master], [], [], 1.0)
                if r:
                    try:
                        chunk = os.read(master, 65536).decode("utf-8", "replace")
                    except OSError:
                        chunk = ""
                    out += chunk
                    clean_ = clean(out)
                    if not self.needs_code and re.search(r"paste\s+(the\s+)?code|authorization code", clean_, re.I):
                        self.needs_code = True
                    tok = find_token(clean_)
                    if tok:
                        self._accept(cli, tok, on_done)
                        break
                    u = URL_RE.search(clean_)
                    if u and not opened:   # Claude Code opens the browser itself; this is in case it couldn't
                        self.url = u.group(0)
                        opened = True
                if self._proc.poll() is not None and not r:
                    clean_ = clean(out).strip()
                    tok = find_token(clean_ + "\n", final=True)
                    if tok and self.state == "waiting":
                        self._accept(cli, tok, on_done)
                        break
                    if self.state == "waiting":
                        self.state = "failed"
                        self.error = "Sign-in didn't finish." + (f" Claude Code said: {clean_[-300:]}" if clean_ else "")
                    break
            else:
                self.state, self.error = "failed", "Sign-in took too long (15 minutes). Try again."
        except Exception as e:  # noqa: BLE001 - shown to the person, who can try again
            self.state, self.error = "failed", f"Couldn't start Claude's sign-in: {e}"
        finally:
            self._fd = -1
            if self._proc and self._proc.poll() is None:
                self._proc.terminate()
            for fd in (master, slave):
                if fd >= 0:
                    try:
                        os.close(fd)
                    except OSError:
                        pass
