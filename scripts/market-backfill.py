"""One startup pass and post-session repair. DATA owns API retries and storage."""

import os
import subprocess
import sys
import time
from datetime import date, datetime, time as wall_time

from imhear_market_data.core.krx import is_trading_day
from imhear_market_data.kiwoom_rest import SEOUL, symbol_code
from imhear_market_data.storage import connect


def arguments(selected):
    if not all(
        os.getenv(k, "").strip()
        for k in ("KIWOOM_APP_KEY", "KIWOOM_APP_SECRET", "MYSQL_PASSWORD")
    ):
        raise ValueError("Missing paper or history DB credentials")
    symbols = os.environ["MARKET_SYMBOLS"].split(",")
    if (
        not 1 <= len(symbols) <= 10
        or len(set(symbols)) != len(symbols)
        or not set(selected) <= set(symbols)
    ):
        raise ValueError("Expected configured paper symbols")
    for symbol in symbols:
        symbol_code(symbol)
    closed = {
        date.fromisoformat(d)
        for d in os.getenv("MARKET_EXTRA_CLOSED", "").split(",")
        if d
    }
    cmd = ["market-backfill", "--symbols", *(selected or symbols)]
    for day in sorted(closed):
        cmd.extend(["--extra-closed-date", day.isoformat()])
    return cmd, closed


def due(now, last, closed):
    # Avoid the 08:30 reference job and opening subscription window.
    if wall_time(8) <= now.time() < wall_time(9):
        return False
    if last is None:
        return True
    day = now.date()
    return (
        now.time() >= wall_time(20, 10)
        and day not in closed
        and is_trading_day(day)
        and (last.date() < day or last.time() < wall_time(20, 10))
    )


def run(cmd):
    # The lock belongs to this connection and is released on disconnect.
    with connect() as db, db.cursor() as cur:
        cur.execute("SELECT GET_LOCK('imhear_minute_history_paper',0) AS acquired")
        if cur.fetchone()["acquired"] != 1:
            print("backfill_busy")
            return 1
        try:
            return subprocess.run(cmd, timeout=900, check=False).returncode
        except subprocess.TimeoutExpired:
            print("backfill_timeout")
            return 1


def main():
    selected = sys.argv[1:]
    cmd, closed = arguments(selected)
    last = None
    while True:
        now = datetime.now(SEOUL)
        if due(now, last, closed):
            code = run(cmd)
            print(f"backfill_complete day={now.date()} exit={code}")
            if selected:
                return code
            last = now
        elif selected:
            print("backfill_deferred reference_window")
            return 1
        time.sleep(30)


if __name__ == "__main__":
    raise SystemExit(main())
