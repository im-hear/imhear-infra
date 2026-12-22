import os
import runpy
import unittest
from datetime import date, datetime
from pathlib import Path
from unittest.mock import patch

worker = runpy.run_path(
    str(Path(__file__).resolve().parents[1] / "scripts/market-backfill.py")
)
due = worker["due"]
arguments = worker["arguments"]


class BackfillTest(unittest.TestCase):
    def test_scheduler(self):
        start = datetime(2026, 12, 22, 14)
        end = start.replace(hour=20, minute=10)
        self.assertTrue(due(start, None, set()))
        self.assertFalse(due(start.replace(hour=8), None, set()))
        self.assertFalse(due(end.replace(minute=9), start, set()))
        self.assertTrue(due(end, start, set()))
        self.assertFalse(due(end, end, set()))
        self.assertFalse(due(end, start, {end.date()}))
        self.assertFalse(due(end.replace(day=26), start, set()))

    @patch.dict(
        os.environ,
        {
            "KIWOOM_APP_KEY": "fixture",
            "KIWOOM_APP_SECRET": "fixture",
            "MYSQL_PASSWORD": "fixture",
            "MARKET_SYMBOLS": "005930,000660",
            "MARKET_EXTRA_CLOSED": "2026-12-23",
        },
        clear=True,
    )
    def test_scoped_manual_command(self):
        cmd, closed = arguments(["000660"])
        self.assertEqual(
            cmd,
            [
                "market-backfill",
                "--symbols",
                "000660",
                "--extra-closed-date",
                "2026-12-23",
            ],
        )
        self.assertEqual(closed, {date(2026, 12, 23)})
        with self.assertRaises(ValueError):
            arguments(["999999"])
        os.environ["KIWOOM_APP_KEY"] = ""
        with self.assertRaises(ValueError):
            arguments([])


if __name__ == "__main__":
    unittest.main()
