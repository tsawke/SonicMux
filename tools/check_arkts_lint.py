#!/usr/bin/env python3
"""Run DevEco CodeLinter with SDK validation and emit bound JSON evidence."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "harmonyos" / "SonicMuxHarmony"
DEFAULT_DEVECO = Path(r"C:\Program Files\Huawei\DevEco Studio")
ACCEPTED_RULE = "@performance/avoid-overusing-custom-component-check"
ACCEPTED_SUGGESTIONS = {
    "entry/src/main/ets/view/DevicesView.ets",
    "entry/src/main/ets/view/DiagnosticsView.ets",
    "entry/src/main/ets/view/MixerView.ets",
    "entry/src/main/ets/view/ScenesView.ets",
}
INCOMPLETE_MARKERS = (
    "Some fatal error occurred",
    "Some error occurred during linting",
    "SDK is not found",
    "eslintAgent no check file",
    "eslintAgent uncheck",
)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def relative_source(path: Path) -> str:
    return path.resolve().relative_to(PROJECT.resolve()).as_posix()


def parse_json_lines(text: str) -> tuple[list[dict[str, Any]], list[str]]:
    records: list[dict[str, Any]] = []
    unparsed: list[str] = []
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        try:
            value = json.loads(line)
        except json.JSONDecodeError:
            unparsed.append(line)
            continue
        if isinstance(value, dict):
            records.append(value)
        else:
            unparsed.append(line)
    return records, unparsed


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--deveco",
        type=Path,
        default=Path(os.environ.get("DEVECO_STUDIO_HOME", DEFAULT_DEVECO)),
        help="DevEco Studio installation root",
    )
    parser.add_argument("--report", type=Path, help="write JSON evidence")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    deveco = args.deveco.resolve()
    node = deveco / "tools" / "node" / "node.exe"
    linter = deveco / "plugins" / "codelinter" / "index.js"
    workdir = deveco / "plugins" / "codelinter"
    config = workdir / "eslintAgent" / "config" / "code-linter.json"
    sdk_root = deveco / "sdk"
    sdk_package = sdk_root / "default" / "sdk-pkg.json"
    required = [node, linter, config, sdk_package, PROJECT / "build-profile.json5"]
    missing = [str(path) for path in required if not path.is_file()]
    if missing:
        print(f"ERROR: missing CodeLinter inputs: {missing}", file=sys.stderr)
        return 1

    sdk_data = json.loads(sdk_package.read_text(encoding="utf-8"))["data"]
    api_version = str(sdk_data["apiVersion"])
    platform_version = str(sdk_data["platformVersion"])
    source_files = sorted(
        (PROJECT / "entry" / "src" / "main" / "ets").rglob("*.ets"),
        key=relative_source,
    )
    source_hashes = {relative_source(path): sha256(path) for path in source_files}
    log_handle = tempfile.NamedTemporaryFile(
        prefix="sonicmux-codelinter-", suffix=".log", delete=False
    )
    log_path = Path(log_handle.name)
    log_handle.close()

    command = [
        str(node),
        str(linter),
        "--dir",
        json.dumps([str(PROJECT)], separators=(",", ":")),
        "--isTooManyFiles",
        "false",
        "--config",
        str(config),
        "--fix",
        "false",
        "--product",
        "default",
        "--incremental",
        "false",
        "--sdkPath",
        str(sdk_root),
        "--sdkNumberVersion",
        api_version,
        "--sdkStringVersion",
        platform_version,
        "--project",
        str(PROJECT),
        "--logPath",
        str(log_path),
        "--workdir",
        str(workdir),
        "--inIde",
        "false",
    ]
    process_error = ""
    try:
        completed = subprocess.run(
            command,
            cwd=PROJECT,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=300,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        completed = None
        process_error = f"{type(error).__name__}: {error}"

    stdout = completed.stdout if completed else ""
    stderr = completed.stderr if completed else ""
    log_text = ""
    try:
        log_text = log_path.read_text(encoding="utf-8", errors="replace")
    finally:
        try:
            log_path.unlink()
        except OSError:
            pass

    stdout_records, stdout_unparsed = parse_json_lines(stdout)
    stderr_records, stderr_unparsed = parse_json_lines(stderr)
    records = stdout_records + stderr_records
    unparsed = stdout_unparsed + stderr_unparsed
    combined = "\n".join((stdout, stderr, log_text))
    incomplete = [marker for marker in INCOMPLETE_MARKERS if marker in combined]

    result_records = [
        item
        for item in records
        if isinstance(item.get("filePath"), str)
        and isinstance(item.get("defects"), list)
    ]
    covered = {
        relative_source(Path(item["filePath"]))
        for item in result_records
        if Path(item["filePath"]).is_file()
        and (PROJECT / "entry" / "src" / "main" / "ets") in Path(item["filePath"]).parents
    }
    project_aggregate = [
        item
        for item in result_records
        if Path(item["filePath"]).resolve() == PROJECT.resolve()
    ]

    defects: list[dict[str, Any]] = []
    for item in result_records:
        file_path = Path(item["filePath"])
        if not file_path.is_file():
            continue
        try:
            source = relative_source(file_path)
        except ValueError:
            source = str(file_path)
        for defect in item["defects"]:
            defects.append(
                {
                    "file": source,
                    "line": defect.get("reportLine"),
                    "column": defect.get("reportColumn"),
                    "severity": defect.get("severity"),
                    "ruleId": defect.get("ruleId"),
                    "engine": defect.get("engineName"),
                    "description": defect.get("description"),
                }
            )

    accepted = [
        item
        for item in defects
        if item["file"] in ACCEPTED_SUGGESTIONS
        and item["ruleId"] == ACCEPTED_RULE
        and item["engine"] == "arkPerfCheck"
        and item["severity"] == 1
    ]
    unexpected = [item for item in defects if item not in accepted]
    checks = [
        {
            "name": "CodeLinter process",
            "status": (
                "PASS"
                if completed is not None
                and completed.returncode == 0
                and not process_error
                else "FAIL"
            ),
            "detail": (
                f"exitCode={completed.returncode}" if completed else process_error
            ),
        },
        {
            "name": "SDK and agent completeness",
            "status": "PASS" if not incomplete else "FAIL",
            "detail": (
                f"HarmonyOS {platform_version}, API {api_version}; no incomplete markers"
                if not incomplete
                else ", ".join(incomplete)
            ),
        },
        {
            "name": "Production ArkTS coverage",
            "status": "PASS" if covered == set(source_hashes) else "FAIL",
            "detail": f"{len(covered)}/{len(source_hashes)} source files reported",
        },
        {
            "name": "ArkTS ESLint result",
            "status": (
                "PASS"
                if project_aggregate
                and all(not item["defects"] for item in project_aggregate)
                else "FAIL"
            ),
            "detail": "project aggregate contains zero ESLint defects",
        },
        {
            "name": "Unexpected CodeLinter defects",
            "status": "PASS" if not unexpected else "FAIL",
            "detail": (
                "none"
                if not unexpected
                else json.dumps(unexpected, ensure_ascii=False, separators=(",", ":"))
            ),
        },
        {
            "name": "Reviewed page-root suggestions",
            "status": (
                "PASS"
                if {item["file"] for item in accepted} == ACCEPTED_SUGGESTIONS
                and len(accepted) == len(ACCEPTED_SUGGESTIONS)
                else "FAIL"
            ),
            "detail": (
                "4 page-root components are single-instance module/state boundaries, "
                "not repeated list children"
            ),
        },
        {
            "name": "Machine output parse",
            "status": "PASS" if not unparsed else "FAIL",
            "detail": (
                f"{len(records)} JSON records"
                if not unparsed
                else json.dumps(unparsed[:5], ensure_ascii=False)
            ),
        },
    ]
    overall = "PASS" if all(item["status"] == "PASS" for item in checks) else "FAIL"
    report = {
        "schemaVersion": 1,
        "generatedAtUtc": datetime.now(timezone.utc).isoformat(),
        "overall": overall,
        "environment": {
            "python": sys.version.split()[0],
            "platform": platform.platform(),
            "devecoRoot": str(deveco),
            "node": str(node),
            "sdkPlatformVersion": platform_version,
            "sdkApiVersion": int(api_version),
        },
        "metrics": {
            "productionArktsFiles": len(source_files),
            "coveredArktsFiles": len(covered),
            "eslintDefects": sum(
                len(item["defects"]) for item in project_aggregate
            ),
            "acceptedPerformanceSuggestions": len(accepted),
            "unexpectedDefects": len(unexpected),
            "jsonRecords": len(records),
        },
        "acceptedSuggestions": accepted,
        "acceptedRationale": (
            "Mixer, Devices, Scenes, and Diagnostics are page-root components used "
            "once each. They own sizeable typed property/callback interfaces and are "
            "not instantiated inside ForEach; retaining them preserves module boundaries."
        ),
        "sources": source_hashes,
        "checks": checks,
    }
    rendered = json.dumps(report, ensure_ascii=False, indent=2)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(rendered + "\n", encoding="utf-8")
    print(rendered)
    return 0 if overall == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
