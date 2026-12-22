"""Run with the DATA interpreter, no network or API key required."""

import os
import runpy
import unittest
from datetime import datetime
from pathlib import Path
from unittest.mock import Mock, patch

session = runpy.run_path(
    str(Path(__file__).resolve().parents[1] / "scripts/market-session.py")
)


def at(value):
    return datetime.fromisoformat(value).replace(tzinfo=session["SEOUL"])


@patch.dict(
    os.environ,
    {
        "KIWOOM_APP_KEY": "fixture",
        "KIWOOM_APP_SECRET": "fixture",
        "MARKET_SYMBOLS": "005930,000660",
        "MARKET_START": "08:50",
        "MARKET_END": "15:40",
        "MARKET_EXTRA_CLOSED": "2026-12-24",
    },
    clear=True,
)
class SessionTests(unittest.TestCase):
    def simulate(self, times, *children):
        stop = Mock()
        stop.is_set.side_effect = [False] * len(times) + [True]
        launch = Mock(side_effect=children)
        self.health = Mock()
        session["run"](stop, iter(map(at, times)).__next__, launch, self.health)
        return [c.args[0] for c in launch.call_args_list]

    def test_window_closure_rollover_and_shutdown(self):
        first, second = Mock(), Mock()
        first.poll.return_value = None
        commands = self.simulate(
            [
                "2026-12-23T08:49",
                "2026-12-23T08:50",
                "2026-12-23T15:39",
                "2026-12-23T15:40",
                "2026-12-24T10:00",
                "2026-12-25T10:00",
                "2026-12-26T10:00",
                "2026-12-28T10:00",
            ],
            first,
            second,
        )
        self.assertEqual([cmd[3] for cmd in commands], ["2026-12-23", "2026-12-28"])
        self.assertEqual(commands[0][4:7], ["--symbols", "005930", "000660"])
        self.assertNotEqual(commands[0][-1], commands[1][-1])
        for child in (first, second):
            child.terminate.assert_called_once()
            child.wait.assert_called_once()

    def test_failed_collector_does_not_loop(self):
        first, second = Mock(), Mock()
        first.poll.return_value = first.returncode = 1
        commands = self.simulate(
            [
                "2026-12-22T09:00",
                "2026-12-22T09:05",
                "2026-12-22T14:00",
                "2026-12-23T09:00",
            ],
            first,
            second,
        )
        self.assertEqual([cmd[3] for cmd in commands], ["2026-12-22", "2026-12-23"])
        self.assertEqual(
            [call.args[0] for call in self.health.call_args_list],
            [True, False, False, True],
        )

    def test_invalid_config_fails_before_start(self):
        for key, value in [
            ("KIWOOM_APP_KEY", ""),
            ("MARKET_END", "08:50"),
            ("MARKET_SYMBOLS", "005930,005930"),
            ("MARKET_SYMBOLS", "00593x"),
        ]:
            with (
                self.subTest(key=key),
                patch.dict(os.environ, {key: value}),
                self.assertRaises(ValueError),
            ):
                session["schedule"]()


if __name__ == "__main__":
    unittest.main()
