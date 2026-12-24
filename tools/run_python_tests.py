#!/usr/bin/env python3
"""Run SonicMux Python tests and emit source-bound JSON evidence."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import platform
import time
import unittest
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[1]
TEST_ROOT = ROOT / "tools" / "tests"
BOUND_SOURCES = (
    ROOT / "tools" / "hub_simulator.py",
    ROOT / "tools" / "tests" / "test_hub_simulator.py",
    Path(__file__).resolve(),
)


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest().upper()


class RecordingResult(unittest.TextTestResult):
    def __init__(self, stream: Any, descriptions: bool, verbosity: int) -> None:
        super().__init__(stream, descriptions, verbosity)
        self.records: list[dict[str, Any]] = []
        self.started: dict[str, float] = {}

    def startTest(self, test: unittest.case.TestCase) -> None:
        self.started[test.id()] = time.perf_counter()
        super().startTest(test)

    def addSuccess(self, test: unittest.case.TestCase) -> None:
        super().addSuccess(test)
        self._record(test, "PASS")

    def addFailure(
        self,
        test: unittest.case.TestCase,
        err: tuple[type[BaseException], BaseException, Any],
    ) -> None:
        super().addFailure(test, err)
        self._record(test, "FAIL", self._exc_info_to_string(err, test))

    def addError(
        self,
        test: unittest.case.TestCase,
        err: tuple[type[BaseException], BaseException, Any],
    ) -> None:
        super().addError(test, err)
        self._record(test, "ERROR", self._exc_info_to_string(err, test))

    def addSkip(self, test: unittest.case.TestCase, reason: str) -> None:
        super().addSkip(test, reason)
        self._record(test, "SKIP", reason)

    def _record(
        self,
        test: unittest.case.TestCase,
        status: str,
        detail: str = "",
    ) -> None:
        started = self.started.pop(test.id(), time.perf_counter())
        self.records.append(
            {
                "id": test.id(),
                "status": status,
                "durationMs": round((time.perf_counter() - started) * 1000, 2),
                "detail": detail,
            }
        )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, help="write JSON evidence to this path")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    suite = unittest.defaultTestLoader.discover(
        str(TEST_ROOT), pattern="test_*.py"
    )
    output = io.StringIO()
    started = time.perf_counter()
    runner = unittest.TextTestRunner(
        stream=output,
        verbosity=2,
        resultclass=RecordingResult,
    )
    result = runner.run(suite)
    duration_ms = round((time.perf_counter() - started) * 1000, 2)
    assert isinstance(result, RecordingResult)
    failures = len(result.failures)
    errors = len(result.errors)
    skipped = len(result.skipped)
    passed = result.testsRun - failures - errors - skipped
    report: dict[str, Any] = {
        "schemaVersion": 1,
        "generatedAtUtc": datetime.now(timezone.utc).isoformat(),
        "overall": "PASS" if result.wasSuccessful() else "FAIL",
        "environment": {
            "python": platform.python_version(),
            "platform": platform.platform(),
        },
        "metrics": {
            "testsRun": result.testsRun,
            "passed": passed,
            "failures": failures,
            "errors": errors,
            "skipped": skipped,
            "durationMs": duration_ms,
        },
        "sources": {
            path.relative_to(ROOT).as_posix(): sha256(path)
            for path in BOUND_SOURCES
        },
        "tests": result.records,
    }
    rendered = json.dumps(report, ensure_ascii=False, indent=2)
    if args.report:
        report_path = args.report
        if not report_path.is_absolute():
            report_path = ROOT / report_path
        report_path.parent.mkdir(parents=True, exist_ok=True)
        report_path.write_text(rendered + "\n", encoding="utf-8")
    print(rendered)
    if not result.wasSuccessful():
        print(output.getvalue())
    return 0 if result.wasSuccessful() else 1


if __name__ == "__main__":
    raise SystemExit(main())
