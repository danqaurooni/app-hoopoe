"""When the index updates itself (Settings → Index → the Repeat button), the way Things repeats a to-do:

    never
    daily    every N days, at a time
    weekly   every N weeks, on one or more weekdays, at a time
    monthly  every N months, on a date (1–31, or the last day) or on the first…fourth or last of a weekday, at a time
    after    N hours, days, weeks or months after the last update finished

and, for any of them but never, also when you log in. Hoopoe's server keeps the schedule (it runs whenever you're
logged in): a run missed while the Mac slept happens when it wakes.

A rule is a dict:
    {"kind": "weekly", "every": 1, "time": "03:00", "days": [0], "login": true}
    {"kind": "monthly", "every": 1, "time": "03:00", "on": {"day": 17}}            (day: 1–31, or -1 for the last)
    {"kind": "monthly", "every": 1, "time": "03:00", "on": {"nth": 1, "weekday": 0}} (nth: 1–4, or -1 for the last)
    {"kind": "after", "every": 3, "unit": "days", "login": false}
Weekdays: 0 = Sunday … 6 = Saturday. "anchor" (a date, set when the rule is saved) counts the N in every N.
"""
from __future__ import annotations

import calendar
from datetime import date, datetime, time as dtime, timedelta

KINDS = ("never", "daily", "weekly", "monthly", "after")
UNITS = {"hours": 3600, "days": 86400, "weeks": 7 * 86400}   # months: calendar months
DAY_NAMES = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
NTH = {1: "first", 2: "second", 3: "third", 4: "fourth", -1: "last"}


class RuleError(ValueError):
    pass


def normalize(rule: dict | None, today: date | None = None) -> dict:
    """A clean rule from what the page sent (or {"kind": "never"}); RuleError says what's wrong, plainly."""
    r = dict(rule or {})
    kind = r.get("kind", "never")
    if kind not in KINDS:
        raise RuleError("Repeat is never, daily, weekly, monthly or after completion.")
    if kind == "never":
        return {"kind": "never"}
    try:
        every = int(r.get("every", 1))
    except (TypeError, ValueError):
        raise RuleError("“Every” takes a whole number.")
    if not 1 <= every <= 999:
        raise RuleError("“Every” is between 1 and 999.")
    out = {"kind": kind, "every": every, "login": bool(r.get("login", False))}
    if kind == "after":
        unit = r.get("unit", "days")
        if unit not in (*UNITS, "months"):
            raise RuleError("After completion counts hours, days, weeks or months.")
        out["unit"] = unit
        return out
    t = str(r.get("time", "03:00"))
    try:
        hh, mm = (int(x) for x in t.split(":"))
        assert 0 <= hh < 24 and 0 <= mm < 60
    except Exception:
        raise RuleError("The time is hours:minutes, like 03:00.")
    out["time"] = f"{hh:02d}:{mm:02d}"
    out["anchor"] = r.get("anchor") or (today or date.today()).isoformat()
    if kind == "weekly":
        days = sorted({int(d) for d in (r.get("days") or [0])})
        if not days or any(not 0 <= d <= 6 for d in days):
            raise RuleError("Weekly needs at least one day.")
        out["days"] = days
    if kind == "monthly":
        on = r.get("on") or {"day": 1}
        if "weekday" in on:
            nth, wd = int(on.get("nth", 1)), int(on["weekday"])
            if nth not in NTH or not 0 <= wd <= 6:
                raise RuleError("Monthly: the first, second, third, fourth or last of a weekday.")
            out["on"] = {"nth": nth, "weekday": wd}
        else:
            day = int(on.get("day", 1))
            if not (1 <= day <= 31 or day == -1):
                raise RuleError("Monthly: a day from the 1st to the 31st, or the last.")
            out["on"] = {"day": day}
    return out


def _at(d: date, t: str) -> datetime:
    hh, mm = (int(x) for x in t.split(":"))
    return datetime.combine(d, dtime(hh, mm))


def _weekday(d: date) -> int:          # 0 = Sunday
    return (d.weekday() + 1) % 7


def _month_day(y: int, m: int, on: dict) -> date | None:
    last = calendar.monthrange(y, m)[1]
    if "day" in on:
        day = last if on["day"] == -1 else on["day"]
        return date(y, m, day) if day <= last else date(y, m, last)   # the 31st in a 30-day month: its last day
    days = [date(y, m, d) for d in range(1, last + 1) if _weekday(date(y, m, d)) == on["weekday"]]
    return days[-1] if on["nth"] == -1 else (days[on["nth"] - 1] if on["nth"] <= len(days) else None)


def next_after(rule: dict, after: datetime, last_finished: datetime | None = None) -> datetime | None:
    """The first time the rule fires strictly after `after` (None for never)."""
    kind = rule.get("kind", "never")
    if kind == "never":
        return None
    n = rule.get("every", 1)
    if kind == "after":
        base = last_finished or after
        if rule["unit"] == "months":
            m = base.month - 1 + n
            y, m = base.year + m // 12, m % 12 + 1
            nxt = base.replace(year=y, month=m, day=min(base.day, calendar.monthrange(y, m)[1]))
        else:
            nxt = base + timedelta(seconds=n * UNITS[rule["unit"]])
        return nxt   # may be in the past: the update is overdue
    anchor = date.fromisoformat(rule.get("anchor") or after.date().isoformat())
    d = after.date()
    for _ in range(366 * 3 * max(1, min(n, 12))):      # far enough for every N up to years of searching
        if kind == "daily":
            ok = (d - anchor).days % n == 0
        elif kind == "weekly":
            weeks = ((d - timedelta(days=_weekday(d))) - (anchor - timedelta(days=_weekday(anchor)))).days // 7
            ok = _weekday(d) in rule["days"] and weeks % n == 0
        else:
            months = (d.year - anchor.year) * 12 + d.month - anchor.month
            ok = months % n == 0 and _month_day(d.year, d.month, rule["on"]) == d
        if ok:
            t = _at(d, rule["time"])
            if t > after:
                return t
        d += timedelta(days=1)
    return None


def upcoming(rule: dict, now: datetime, count: int = 4, last_finished: datetime | None = None) -> list[datetime]:
    out, t = [], now
    for i in range(count):
        nxt = next_after(rule, t, last_finished if i == 0 else None)
        if nxt is None:
            break
        out.append(nxt)
        if rule.get("kind") == "after":   # after completion: the next ones depend on when each run finishes
            out[-1] = max(nxt, now)
            break
        t = nxt
    return out


def _clock(t: str) -> str:
    hh, mm = (int(x) for x in t.split(":"))
    return f"{(hh % 12) or 12}:{mm:02d} {'AM' if hh < 12 else 'PM'}"


def describe(rule: dict) -> str:
    """What the index card says: "repeats every Sunday at 3:00 AM", "doesn't repeat"."""
    kind, n = rule.get("kind", "never"), rule.get("every", 1)
    if kind == "never":
        return "doesn't repeat"
    login = " and when you log in" if rule.get("login") else ""
    if kind == "after":
        unit = rule["unit"] if n != 1 else rule["unit"][:-1]
        return f"repeats {n} {unit} after each update{login}"
    at = f" at {_clock(rule['time'])}"
    if kind == "daily":
        return ("repeats every day" if n == 1 else f"repeats every {n} days") + at + login
    if kind == "weekly":
        days = [DAY_NAMES[d] for d in rule["days"]]
        names = days[0] if len(days) == 1 else ", ".join(days[:-1]) + " and " + days[-1]
        return (f"repeats every {names}" if n == 1 else f"repeats every {n} weeks on {names}") + at + login
    on = rule["on"]
    if "day" in on:
        what = "the last day" if on["day"] == -1 else f"the {_ordinal(on['day'])}"
    else:
        what = f"the {NTH[on['nth']]} {DAY_NAMES[on['weekday']]}"
    return (f"repeats on {what} of each month" if n == 1 else f"repeats every {n} months on {what}") + at + login


def _ordinal(n: int) -> str:
    return f"{n}{'th' if 10 <= n % 100 <= 20 else {1: 'st', 2: 'nd', 3: 'rd'}.get(n % 10, 'th')}"


def from_legacy(conf: dict) -> dict:
    """The index tool's old SCHEDULE settings as a rule (twice-daily becomes every 12 hours after each update)."""
    s = conf.get("SCHEDULE", "manual")
    hour = int(conf.get("RUN_HOUR") or 3)
    minute = int(conf.get("RUN_MINUTE") or 0)
    login = conf.get("RUN_AT_LOGIN", "yes") == "yes"
    t = f"{hour:02d}:{minute:02d}"
    if s == "daily":
        return {"kind": "daily", "every": 1, "time": t, "login": login}
    if s == "weekly":
        return {"kind": "weekly", "every": 1, "time": t, "days": [int(conf.get("RUN_WEEKDAY") or 0) % 7], "login": login}
    if s == "twice-daily":
        return {"kind": "after", "every": 12, "unit": "hours", "login": login}
    return {"kind": "never"}


# ---------- running it: a LaunchAgent checks every 10 minutes (and at login) whether an update is due ----------

import json
import os
import subprocess
import urllib.request
from pathlib import Path

LABEL = "local.hoopoe.repeat"
OLD_LABELS = ("local.hodhod.repeat", "local.ibid.repeat")   # until 0.32 and 0.27
PLIST = Path.home() / "Library" / "LaunchAgents" / f"{LABEL}.plist"
STATE = Path.home() / ".config" / "hoopoe" / "repeat-state.json"
LOG = Path.home() / "Library" / "Logs" / "Hoopoe" / "repeat.log"


def has_old() -> bool:
    """A scheduled check still under an earlier name (it's replaced by one under this name at startup)."""
    return any((PLIST.parent / f"{old}.plist").exists() for old in OLD_LABELS)


def install(cli_path: str, on: bool) -> str:
    """Put the checker in place (or take it away when the rule is never). Returns what happened, for the log."""
    try:
        return _install(cli_path, on)
    except (OSError, subprocess.SubprocessError) as e:   # not a Mac (tests), or launchctl refused
        return f"Couldn't set up the repeat check: {e}"


def _install(cli_path: str, on: bool) -> str:
    uid = os.getuid()
    subprocess.run(["launchctl", "bootout", f"gui/{uid}/{LABEL}"], capture_output=True)
    # The check under an earlier name goes: this one replaces it.
    for old in OLD_LABELS:
        subprocess.run(["launchctl", "bootout", f"gui/{uid}/{old}"], capture_output=True)
        (PLIST.parent / f"{old}.plist").unlink(missing_ok=True)
    if not on:
        PLIST.unlink(missing_ok=True)
        return "Repeat is off: no scheduled check."
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    LOG.parent.mkdir(parents=True, exist_ok=True)
    PLIST.write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>{LABEL}</string>
  <key>ProgramArguments</key><array><string>{cli_path}</string><string>repeat-check</string></array>
  <key>StartInterval</key><integer>600</integer>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>{LOG}</string>
  <key>StandardErrorPath</key><string>{LOG}</string>
</dict></plist>
""")
    r = subprocess.run(["launchctl", "bootstrap", f"gui/{uid}", str(PLIST)], capture_output=True, text=True)
    return "Repeat check installed." if r.returncode == 0 else f"Couldn't install the repeat check: {r.stderr.strip()}"


def _state() -> dict:
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {}


def _boot_time() -> int:
    out = subprocess.run(["sysctl", "-n", "kern.boottime"], capture_output=True, text=True).stdout
    m = __import__("re").search(r"sec = (\d+)", out)
    return int(m.group(1)) if m else 0


def check(rule: dict, last_finished: datetime | None, running: bool, start) -> str:
    """One check: start an update if one is due (or if this is the first check since the Mac started and the rule
    says also at login). `start()` starts it; returns a line for the log."""
    now = datetime.now()
    st = _state()
    if rule.get("kind", "never") == "never":
        return "never"
    key = json.dumps(rule, sort_keys=True)
    boot = _boot_time()
    login = rule.get("login") and boot and st.get("boot") != boot
    # After completion counts from the last update's end, whoever started it; the others keep their planned time.
    nxt = st.get("next") if st.get("rule") == key and rule["kind"] != "after" else None
    if nxt is None:
        n = next_after(rule, now, last_finished)
        nxt = n.timestamp() if n else None
    due = (nxt is not None and now.timestamp() >= nxt) or login
    msg = "not due"
    if due and running:
        msg = "due, but an update is already running: skipped"
        nxt = None
    elif due:
        msg = start()
        nxt = None   # worked out again once this update has finished (after completion needs its end)
    st.update(rule=key, next=nxt, boot=boot or st.get("boot"), checked=now.timestamp())
    STATE.parent.mkdir(parents=True, exist_ok=True)
    STATE.write_text(json.dumps(st))
    return msg


def start_via_server() -> str | None:
    """Start the update through Hoopoe's server when it's running (so the app shows its progress)."""
    info = Path.home() / ".config" / "hoopoe" / "server.json"
    try:
        s = json.loads(info.read_text())
        req = urllib.request.Request(f"http://127.0.0.1:{s['port']}/api/maintenance/update", method="POST",
                                     headers={"x-hoopoe-token": s["token"], "content-type": "application/json"}, data=b'{"scheduled": true}')
        with urllib.request.urlopen(req, timeout=10) as r:
            if json.loads(r.read() or b"{}").get("skipped") == "paused":
                return "due, but the last update is paused: waiting for Continue"
            return "started through Hoopoe's server"
    except Exception:
        return None
