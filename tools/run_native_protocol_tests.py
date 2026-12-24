#!/usr/bin/env python3
"""Compile and execute the portable SMX1 C++ protocol tests."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
CPP_ROOT = (
    ROOT
    / "harmonyos"
    / "SonicMuxHarmony"
    / "entry"
    / "src"
    / "main"
    / "cpp"
)
PROTOCOL_HEADER = CPP_ROOT / "smx1_protocol.h"
PROTOCOL_SOURCE = CPP_ROOT / "smx1_protocol.cpp"
TEST_SOURCE = ROOT / "tools" / "native_tests" / "smx1_protocol_test.cpp"
EXPECTED_CHECKS = 19
STRESS_ITERATIONS = 70_000
SUMMARY = re.compile(r"SMX1_NATIVE_TESTS checks=(\d+) failures=(\d+)")


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest().upper()


def find_compiler() -> Path:
    candidates = [
        os.environ.get("CXX"),
        shutil.which("clang++"),
        r"C:\Program Files\LLVM\bin\clang++.exe",
    ]
    seen: set[str] = set()
    for candidate in candidates:
        if not candidate:
            continue
        resolved = Path(candidate).resolve()
        key = str(resolved).lower()
        if key not in seen and resolved.is_file():
            return resolved
        seen.add(key)
    raise FileNotFoundError(
        "A host clang++ compiler was not found; install LLVM or set CXX."
    )


def find_windows_asan_runtime(compiler: Path) -> Path | None:
    if os.name != "nt":
        return None
    runtime_root = compiler.parent.parent / "lib" / "clang"
    candidates = sorted(
        runtime_root.glob(
            "*/lib/windows/clang_rt.asan_dynamic-x86_64.dll"
        ),
        key=lambda path: path.as_posix(),
        reverse=True,
    )
    return candidates[0] if candidates else None


def run(
    command: list[str],
    *,
    timeout: int,
    environment: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        command,
        cwd=ROOT,
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=True,
        check=False,
        timeout=timeout,
        env=environment,
    )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, help="write JSON evidence")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    generated_at = datetime.now(timezone.utc).isoformat()
    sources = {
        path.relative_to(ROOT).as_posix(): sha256(path)
        for path in (
            PROTOCOL_HEADER,
            PROTOCOL_SOURCE,
            TEST_SOURCE,
            Path(__file__).resolve(),
        )
    }

    try:
        compiler = find_compiler()
        version = run([str(compiler), "--version"], timeout=30)
        with tempfile.TemporaryDirectory(prefix="sonicmux-native-protocol-") as temp:
            executable = Path(temp) / "smx1_protocol_test.exe"
            compile_command = [
                str(compiler),
                "-std=c++17",
                "-Wall",
                "-Wextra",
                "-Wpedantic",
                "-Werror",
                "-O2",
                "-fno-color-diagnostics",
                "-I",
                str(CPP_ROOT),
                str(PROTOCOL_SOURCE),
                str(TEST_SOURCE),
                "-o",
                str(executable),
            ]
            compiled = run(compile_command, timeout=120)
            executed = (
                run([str(executable)], timeout=30)
                if compiled.returncode == 0 and executable.is_file()
                else None
            )
            summary = (
                SUMMARY.search(executed.stdout)
                if executed is not None
                else None
            )
            checks = int(summary.group(1)) if summary else 0
            failures = int(summary.group(2)) if summary else EXPECTED_CHECKS
            regular_passed = (
                version.returncode == 0
                and compiled.returncode == 0
                and executed is not None
                and executed.returncode == 0
                and checks == EXPECTED_CHECKS
                and failures == 0
            )
            sanitizer_runtime = find_windows_asan_runtime(compiler)
            if sanitizer_runtime is None:
                sanitizer = {
                    "status": "SKIP",
                    "reason": "AddressSanitizer runtime was not found",
                }
            else:
                sanitized_executable = Path(temp) / "smx1_protocol_test_sanitized.exe"
                sanitizer_command = [
                    str(compiler),
                    "-std=c++17",
                    "-Wall",
                    "-Wextra",
                    "-Wpedantic",
                    "-Werror",
                    "-O1",
                    "-g",
                    "-fsanitize=address,undefined",
                    "-fno-omit-frame-pointer",
                    "-fno-color-diagnostics",
                    "-I",
                    str(CPP_ROOT),
                    str(PROTOCOL_SOURCE),
                    str(TEST_SOURCE),
                    "-o",
                    str(sanitized_executable),
                ]
                sanitizer_compiled = run(sanitizer_command, timeout=120)
                sanitizer_environment = os.environ.copy()
                sanitizer_environment["PATH"] = (
                    str(sanitizer_runtime.parent)
                    + os.pathsep
                    + sanitizer_environment.get("PATH", "")
                )
                sanitizer_executed = (
                    run(
                        [str(sanitized_executable)],
                        timeout=120,
                        environment=sanitizer_environment,
                    )
                    if sanitizer_compiled.returncode == 0
                    and sanitized_executable.is_file()
                    else None
                )
                sanitizer_summary = (
                    SUMMARY.search(sanitizer_executed.stdout)
                    if sanitizer_executed is not None
                    else None
                )
                sanitizer_passed = (
                    sanitizer_compiled.returncode == 0
                    and sanitizer_executed is not None
                    and sanitizer_executed.returncode == 0
                    and sanitizer_summary is not None
                    and int(sanitizer_summary.group(1)) == EXPECTED_CHECKS
                    and int(sanitizer_summary.group(2)) == 0
                )
                sanitizer = {
                    "status": "PASS" if sanitizer_passed else "FAIL",
                    "flags": "-fsanitize=address,undefined",
                    "runtimePath": str(sanitizer_runtime),
                    "runtimeSha256": sha256(sanitizer_runtime),
                    "compileExitCode": sanitizer_compiled.returncode,
                    "compileStdout": sanitizer_compiled.stdout.strip(),
                    "compileStderr": sanitizer_compiled.stderr.strip(),
                    "executionExitCode": (
                        sanitizer_executed.returncode
                        if sanitizer_executed is not None
                        else None
                    ),
                    "executionStdout": (
                        sanitizer_executed.stdout.strip()
                        if sanitizer_executed is not None
                        else ""
                    ),
                    "executionStderr": (
                        sanitizer_executed.stderr.strip()
                        if sanitizer_executed is not None
                        else ""
                    ),
                }
            passed = regular_passed and sanitizer.get("status") != "FAIL"
            report = {
                "schemaVersion": 1,
                "generatedAtUtc": generated_at,
                "overall": "PASS" if passed else "FAIL",
                "scope": (
                    "Executes the same portable C++ SMX1 codec used by the HarmonyOS "
                    "NAPI gateway on the Windows host. It does not certify "
                    "OH_AVScreenCapture, OHAudio, UDP, or physical-device runtime."
                ),
                "compiler": {
                    "path": str(compiler),
                    "sha256": sha256(compiler),
                    "version": version.stdout.strip(),
                    "versionExitCode": version.returncode,
                },
                "compile": {
                    "exitCode": compiled.returncode,
                    "strictWarningsAsErrors": True,
                    "stdout": compiled.stdout.strip(),
                    "stderr": compiled.stderr.strip(),
                },
                "execution": {
                    "exitCode": executed.returncode if executed is not None else None,
                    "stdout": executed.stdout.strip() if executed is not None else "",
                    "stderr": executed.stderr.strip() if executed is not None else "",
                },
                "sanitizer": sanitizer,
                "metrics": {
                    "testsRun": checks,
                    "passed": checks - failures if checks >= failures else 0,
                    "failures": failures,
                    "stressIterations": STRESS_ITERATIONS,
                },
                "sources": sources,
            }
    except (FileNotFoundError, OSError, subprocess.SubprocessError) as error:
        report = {
            "schemaVersion": 1,
            "generatedAtUtc": generated_at,
            "overall": "FAIL",
            "error": str(error),
            "sources": sources,
        }

    rendered = json.dumps(report, ensure_ascii=False, indent=2)
    print(rendered)
    if args.report:
        output = args.report
        if not output.is_absolute():
            output = ROOT / output
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(f"{rendered}\n", encoding="utf-8")
    return 0 if report.get("overall") == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
