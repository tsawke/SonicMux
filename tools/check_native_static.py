#!/usr/bin/env python3
"""Run strict clang-tidy checks for both SonicMux native ABIs."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "harmonyos" / "SonicMuxHarmony"
CPP_ROOT = PROJECT / "entry" / "src" / "main" / "cpp"
SOURCES = (
    CPP_ROOT / "audio_gateway.cpp",
    CPP_ROOT / "napi_init.cpp",
    CPP_ROOT / "smx1_protocol.cpp",
)
ABIS = ("arm64-v8a", "x86_64")
CHECKS = "-*,clang-analyzer-*,bugprone-*,performance-*"
DIAGNOSTIC = re.compile(r":\d+:\d+:\s+(warning|error):")
GENERATED = re.compile(r"(\d+) warnings generated\.")


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest().upper()


def find_sdk_root() -> Path:
    candidates = (
        os.environ.get("HOS_SDK_HOME"),
        os.environ.get("DEVECO_SDK_HOME"),
        r"C:\Program Files\Huawei\DevEco Studio\sdk\default",
    )
    for candidate in candidates:
        if not candidate:
            continue
        root = Path(candidate)
        if (root / "openharmony" / "native" / "llvm" / "bin" / "clang-tidy.exe").is_file():
            return root
        default = root / "default"
        if (
            default
            / "openharmony"
            / "native"
            / "llvm"
            / "bin"
            / "clang-tidy.exe"
        ).is_file():
            return default
    raise FileNotFoundError("DevEco OpenHarmony Native SDK clang-tidy was not found.")


def run_abi(clang_tidy: Path, abi: str) -> dict[str, object]:
    compilation = (
        PROJECT / "entry" / ".cxx" / "default" / "default" / "debug" / abi
    )
    database = compilation / "compile_commands.json"
    if not database.is_file():
        raise FileNotFoundError(
            f"{database} is missing; run assembleHap before native static analysis."
        )
    command = [
        str(clang_tidy),
        *(str(source.relative_to(PROJECT)) for source in SOURCES),
        "-p",
        str(compilation.relative_to(PROJECT)),
        f"-checks={CHECKS}",
        "-warnings-as-errors=*",
        r"--header-filter=.*entry[\\/]src[\\/]main[\\/]cpp.*",
        "--quiet",
    ]
    completed = subprocess.run(
        command,
        cwd=PROJECT,
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=True,
        check=False,
    )
    output = "\n".join(
        part.strip() for part in (completed.stdout, completed.stderr) if part.strip()
    )
    diagnostics = [
        line for line in output.splitlines() if DIAGNOSTIC.search(line)
    ]
    generated = [int(match) for match in GENERATED.findall(output)]
    return {
        "abi": abi,
        "exitCode": completed.returncode,
        "compileDatabaseSha256": sha256(database),
        "translationUnits": len(SOURCES),
        "generatedWarningCounts": generated,
        "emittedProjectDiagnostics": diagnostics,
        "status": (
            "PASS"
            if completed.returncode == 0 and not diagnostics
            else "FAIL"
        ),
    }


def collect_suppressions() -> list[dict[str, object]]:
    suppressions: list[dict[str, object]] = []
    for source in sorted(CPP_ROOT.glob("*.[ch]*")):
        for line_number, line in enumerate(
            source.read_text(encoding="utf-8").splitlines(), start=1
        ):
            match = re.search(r"NOLINT(?:NEXTLINE)?\(([^)]+)\)", line)
            if match:
                suppressions.append(
                    {
                        "file": source.relative_to(ROOT).as_posix(),
                        "line": line_number,
                        "checks": match.group(1).split(","),
                    }
                )
    return suppressions


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, help="write JSON evidence")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        sdk_root = find_sdk_root()
        clang_tidy = (
            sdk_root / "openharmony" / "native" / "llvm" / "bin" / "clang-tidy.exe"
        )
        results = [run_abi(clang_tidy, abi) for abi in ABIS]
        suppressions = collect_suppressions()
        source_hashes = {
            source.relative_to(ROOT).as_posix(): sha256(source) for source in SOURCES
        }
        overall = (
            "PASS"
            if all(result["status"] == "PASS" for result in results)
            and len(suppressions) == 2
            else "FAIL"
        )
        report = {
            "schemaVersion": 1,
            "generatedAtUtc": datetime.now(timezone.utc).isoformat(),
            "overall": overall,
            "sdkRoot": str(sdk_root),
            "clangTidy": str(clang_tidy),
            "checks": CHECKS,
            "warningsAsErrors": True,
            "sources": source_hashes,
            "abis": results,
            "suppressions": suppressions,
        }
    except (FileNotFoundError, OSError) as error:
        report = {
            "schemaVersion": 1,
            "generatedAtUtc": datetime.now(timezone.utc).isoformat(),
            "overall": "FAIL",
            "error": str(error),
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
