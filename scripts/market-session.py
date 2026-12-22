"""Run one paper collector per KRX session. DATA owns WebSocket retries."""

import fcntl
import os
import re
import signal
import subprocess
from datetime import date, datetime, time
from pathlib import Path
from threading import Event
from zoneinfo import ZoneInfo

from imhear_market_data.core.krx import is_trading_day

SEOUL = ZoneInfo("Asia/Seoul")
CAPTURES = Path("/captures")


def schedule():
    if not all(
        os.environ.get(k, "").strip() for k in ("KIWOOM_APP_KEY", "KIWOOM_APP_SECRET")
    ):
        raise ValueError("Missing paper credentials")
    symbols = os.environ["MARKET_SYMBOLS"].split(",")
    if not (1 <= len(symbols) <= 10 and len(set(symbols)) == len(symbols)) or not all(
        re.fullmatch("[0-9]{6}", symbol) for symbol in symbols
    ):
        raise ValueError("Expected 1-10 unique six-digit symbols")
    start = time.fromisoformat(os.environ["MARKET_START"])
    end = time.fromisoformat(os.environ["MARKET_END"])
    if start.tzinfo or end.tzinfo or start >= end:
        raise ValueError("Expected a same-day Seoul collection window")
    closed = {
        date.fromisoformat(d)
        for d in os.getenv("MARKET_EXTRA_CLOSED", "").split(",")
        if d
    }
    return symbols, start, end, closed


def active(now, start, end, closed):
    return (
        start <= now.time() < end
        and now.date() not in closed
        and is_trading_day(now.date())
    )


def command(now, symbols):
    return [
        "market-data",
        "collect",
        "--business-date",
        now.date().isoformat(),
        "--symbols",
        *symbols,
        "--capture",
        str(CAPTURES / now.strftime("%Y%m%d-%H%M%S-%f.jsonl")),
    ]


def run(stop, clock, launch, health):
    symbols, start, end, closed = schedule()
    child = day = failed = None
    try:
        while not stop.is_set():
            now = clock()
            today = now.date()
            if child is not None and child.poll() is not None:
                # Do not turn invalid credentials or exhausted retries into a restart loop.
                print(f"collector_failed day={day} exit={child.returncode}", flush=True)
                failed = day
                child = None
            eligible = active(now, start, end, closed)
            if child is not None and (today != day or not eligible):
                finish(child)
                child = None
            if eligible and child is None and failed != today:
                child = launch(command(now, symbols))
                day = today
                print(f"collector_started day={day}", flush=True)
            health(not eligible or child is not None)
            stop.wait(5)
    finally:
        if child is not None:
            finish(child)


def finish(child):
    child.terminate()
    try:
        child.wait(timeout=38)
    except subprocess.TimeoutExpired:
        child.kill()
        child.wait()
        print("collector_forced_stop recovery=unverified", flush=True)


def health(ok):
    marker = Path("/tmp/session-ready")
    if ok:
        marker.touch()
    else:
        marker.unlink(missing_ok=True)


if __name__ == "__main__":
    os.umask(0o077)
    stopping = Event()
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, lambda *_: stopping.set())
    with (CAPTURES / ".session.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        run(stopping, lambda: datetime.now(SEOUL), subprocess.Popen, health)
