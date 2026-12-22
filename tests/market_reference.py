"""Run with DATA's Python. No provider requests or database required."""

import os
import runpy
import unittest
from pathlib import Path
from unittest.mock import patch

command = runpy.run_path(
    str(Path(__file__).resolve().parents[1] / "scripts/market-reference.py")
)["command"]


@patch.dict(
    os.environ,
    {
        "KIWOOM_APP_KEY": "fixture",
        "KIWOOM_APP_SECRET": "fixture",
        "MYSQL_PASSWORD": "fixture",
        "MARKET_SYMBOLS": "005930,000660",
        "MARKET_EXTRA_CLOSED": "2026-12-23,2026-12-24",
    },
    clear=True,
)
class ReferenceTests(unittest.TestCase):
    def test_schedule_and_manual_run(self):
        closed = ["--extra-closed-date", "2026-12-23", "--extra-closed-date", "2026-12-24"]
        self.assertEqual(
            command([]),
            ["market-reference", "--at", "08:30", "--symbols", "005930", "000660", *closed],
        )
        self.assertEqual(
            command(["000660"]),
            ["market-reference", "--once", "--symbols", "000660", *closed],
        )

    def test_missing_keys_block_launch(self):
        for key in ("KIWOOM_APP_KEY", "KIWOOM_APP_SECRET", "MYSQL_PASSWORD"):
            with patch.dict(os.environ, {key: ""}), self.assertRaises(ValueError):
                command([])

    def test_reject_unknown_symbol_or_malformed_calendar(self):
        with self.assertRaises(ValueError):
            command(["999999"])
        os.environ["MARKET_EXTRA_CLOSED"] = "2026-02-30"
        with self.assertRaises(ValueError):
            command([])


if __name__ == "__main__":
    unittest.main()
