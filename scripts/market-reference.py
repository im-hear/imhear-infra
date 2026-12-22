"""Translate the paper collector settings into DATA's daily reference CLI."""

import os
import sys
from datetime import date

from imhear_market_data.kiwoom_rest import symbol_code


def command(once_symbols):
    if not all(
        os.getenv(key, "").strip()
        for key in ("KIWOOM_APP_KEY", "KIWOOM_APP_SECRET", "MYSQL_PASSWORD")
    ):
        raise ValueError("Missing paper or reference DB credentials")
    symbols = os.environ["MARKET_SYMBOLS"].split(",")
    selected = once_symbols or symbols
    if (
        not 1 <= len(symbols) <= 10
        or len(set(symbols)) != len(symbols)
        or not set(selected).issubset(symbols)
    ):
        raise ValueError("Expected configured paper symbols")
    for symbol in symbols:
        symbol_code(symbol)
    mode = ["--once"] if once_symbols else ["--at", "08:30"]
    args = ["market-reference", *mode, "--symbols", *selected]
    for day in os.getenv("MARKET_EXTRA_CLOSED", "").split(","):
        if day:
            args.extend(["--extra-closed-date", date.fromisoformat(day).isoformat()])
    return args


if __name__ == "__main__":
    os.umask(0o077)
    os.execvp("market-reference", command(sys.argv[1:]))
