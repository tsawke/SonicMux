#!/usr/bin/env python3
"""Check that SonicMux API calls do not exceed compatibleSdkVersion."""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "harmonyos" / "SonicMuxHarmony" / "build-profile.json5"


@dataclass(frozen=True)
class ApiUse:
    area: str
    file: str
    declaration: str


API_USES = (
    ApiUse(
        "Playback capture",
        "openharmony/native/sysroot/usr/include/multimedia/player_framework/native_avscreen_capture.h",
        "struct OH_AVScreenCapture *OH_AVScreenCapture_Create(void);",
    ),
    ApiUse(
        "Playback capture",
        "openharmony/native/sysroot/usr/include/multimedia/player_framework/native_avscreen_capture.h",
        "OH_AVScreenCapture_SetCallback(struct OH_AVScreenCapture *capture,",
    ),
    ApiUse(
        "Playback capture",
        "openharmony/native/sysroot/usr/include/multimedia/player_framework/native_avscreen_capture.h",
        "OH_AVScreenCapture_SetStateCallback(struct OH_AVScreenCapture *capture,",
    ),
    ApiUse(
        "Playback capture",
        "openharmony/native/sysroot/usr/include/multimedia/player_framework/native_avscreen_capture.h",
        "OH_AVScreenCapture_AcquireAudioBuffer(struct OH_AVScreenCapture *capture,",
    ),
    ApiUse(
        "Playback capture",
        "openharmony/native/sysroot/usr/include/multimedia/player_framework/native_avscreen_capture.h",
        "OH_AVScreenCapture_ReleaseAudioBuffer(struct OH_AVScreenCapture *capture,",
    ),
    ApiUse(
        "Playback capture",
        "openharmony/native/sysroot/usr/include/multimedia/player_framework/native_avscreen_capture.h",
        "OH_AVScreenCapture_SetMicrophoneEnabled(struct OH_AVScreenCapture *capture,",
    ),
    ApiUse(
        "Private return",
        "openharmony/native/sysroot/usr/include/ohaudio/native_audiostreambuilder.h",
        "OH_AudioStreamBuilder_SetRendererPrivacy(OH_AudioStreamBuilder* builder,",
    ),
    ApiUse(
        "Private return",
        "openharmony/native/sysroot/usr/include/ohaudio/native_audiostreambuilder.h",
        "OH_AudioStreamBuilder_SetRendererWriteDataCallback(OH_AudioStreamBuilder* builder,",
    ),
    ApiUse(
        "Private return",
        "openharmony/native/sysroot/usr/include/ohaudio/native_audiorenderer.h",
        "OH_AudioStream_Result OH_AudioRenderer_Start(OH_AudioRenderer* renderer);",
    ),
    ApiUse(
        "Audio route",
        "openharmony/ets/api/@ohos.multimedia.audio.d.ts",
        "getPreferredOutputDeviceForRendererInfoSync(rendererInfo: AudioRendererInfo): AudioDeviceDescriptors;",
    ),
    ApiUse(
        "BLE control",
        "openharmony/ets/api/@ohos.bluetooth.ble.d.ts",
        "function startBLEScan(filters: Array<ScanFilter>, options?: ScanOptions): void;",
    ),
    ApiUse(
        "BLE control",
        "openharmony/ets/api/@ohos.bluetooth.ble.d.ts",
        "setBLEMtuSize(mtu: number): void;",
    ),
    ApiUse(
        "BLE control",
        "openharmony/ets/api/@ohos.bluetooth.ble.d.ts",
        "getServices(): Promise<Array<GattService>>;",
    ),
    ApiUse(
        "BLE control",
        "openharmony/ets/api/@ohos.bluetooth.ble.d.ts",
        "setCharacteristicChangeNotification(characteristic: BLECharacteristic, enable: boolean): Promise<void>;",
    ),
    ApiUse(
        "BLE control",
        "openharmony/ets/api/@ohos.bluetooth.ble.d.ts",
        "writeCharacteristicValue(characteristic: BLECharacteristic, writeType: GattWriteType): Promise<void>;",
    ),
    ApiUse(
        "TCP debug",
        "openharmony/ets/api/@ohos.net.socket.d.ts",
        "function constructTCPSocketInstance(): TCPSocket;",
    ),
    ApiUse(
        "Permission",
        "openharmony/ets/api/@ohos.abilityAccessCtrl.d.ts",
        "requestPermissionsFromUser(context: Context, permissionList: Array<Permissions>): Promise<PermissionRequestResult>;",
    ),
)


def sdk_root() -> Path:
    candidates = [
        Path(value)
        for value in (
            os.environ.get("HOS_SDK_HOME"),
            os.environ.get("DEVECO_SDK_HOME"),
            r"C:\Program Files\Huawei\DevEco Studio\sdk\default",
        )
        if value
    ]
    expanded: list[Path] = []
    for candidate in candidates:
        expanded.append(candidate)
        expanded.append(candidate / "default")
    for candidate in expanded:
        if (candidate / "openharmony").is_dir():
            return candidate.resolve()
    raise FileNotFoundError("HarmonyOS SDK root was not found; set HOS_SDK_HOME")


def compatible_api() -> int:
    text = PROFILE.read_text(encoding="utf-8")
    match = re.search(r'"compatibleSdkVersion"\s*:\s*"[^"]*\((\d+)\)"', text)
    if not match:
        raise ValueError("compatibleSdkVersion API number is missing")
    return int(match.group(1))


def declaration_since(path: Path, needle: str) -> tuple[int, list[int], int]:
    lines = path.read_text(encoding="utf-8").splitlines()
    matches = [index for index, line in enumerate(lines) if needle in line]
    if not matches:
        raise ValueError(f"SDK declaration not found: {needle}")
    index = matches[-1]
    annotations: list[int] = []
    cursor = index - 1
    while cursor >= 0:
        stripped = lines[cursor].strip()
        is_comment = (
            not stripped
            or stripped.startswith(("/**", "/*", "*", "*/", "//"))
        )
        if not is_comment:
            break
        match = re.search(r"@since\s+(\d+)", stripped)
        if match:
            annotations.append(int(match.group(1)))
        cursor -= 1
    if not annotations:
        raise ValueError(f"No @since annotation found for: {needle}")
    return min(annotations), sorted(set(annotations)), index + 1


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, help="write machine-readable JSON evidence")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        sdk = sdk_root()
        compatible = compatible_api()
        checks = []
        for use in API_USES:
            path = sdk / use.file
            since, annotations, line = declaration_since(path, use.declaration)
            checks.append(
                {
                    "area": use.area,
                    "declaration": use.declaration,
                    "header": use.file,
                    "line": line,
                    "availableSinceApi": since,
                    "allAdjacentSinceAnnotations": annotations,
                    "status": "PASS" if since <= compatible else "FAIL",
                }
            )
        maximum = max(item["availableSinceApi"] for item in checks)
        overall = "PASS" if all(item["status"] == "PASS" for item in checks) else "FAIL"
        report = {
            "schemaVersion": 1,
            "generatedAtUtc": datetime.now(timezone.utc).isoformat(),
            "overall": overall,
            "compatibleSdkApi": compatible,
            "maximumRequiredApi": maximum,
            "sdkRoot": str(sdk),
            "note": (
                "The minimum adjacent @since value is the first availability. "
                "Later duplicate annotations add cross-platform or atomic-service metadata."
            ),
            "checks": checks,
        }
    except (FileNotFoundError, OSError, ValueError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1

    rendered = json.dumps(report, ensure_ascii=False, indent=2)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(rendered + "\n", encoding="utf-8")
    print(rendered)
    return 0 if report["overall"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
