#!/usr/bin/env python3
"""Run a real-socket SonicMux host integration check and emit JSON evidence."""

from __future__ import annotations

import argparse
import json
import platform
import socket
import statistics
import sys
import threading
import time
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, Optional

from hub_simulator import (
    CAPTURE_PORT,
    CAPTURE_STREAM_ID,
    DEMO_TOKEN,
    PCM_BYTES_PER_PACKET,
    PROTOCOL_VERSION,
    REGISTRATION_STREAM_ID,
    RETURN_REGISTRATION_PAYLOAD,
    RETURN_PORT,
    RETURN_STREAM_ID,
    AudioGatewaySimulator,
    ControlServer,
    FaultConfig,
    HubState,
    Smx1Packet,
)


@dataclass
class CheckResult:
    name: str
    status: str
    detail: str
    duration_ms: float


@dataclass
class Evidence:
    checks: list[CheckResult] = field(default_factory=list)
    ack_latencies_ms: list[float] = field(default_factory=list)
    started: float = field(default_factory=time.perf_counter)

    def run(self, name: str, action: Callable[[], str]) -> None:
        started = time.perf_counter()
        try:
            detail = action()
            status = "PASS"
        except Exception as error:
            detail = f"{type(error).__name__}: {error}"
            status = "FAIL"
        duration = (time.perf_counter() - started) * 1000
        self.checks.append(CheckResult(name, status, detail, round(duration, 2)))
        if status == "FAIL":
            raise AssertionError(f"{name}: {detail}")

    def report(self, error: Optional[str] = None) -> dict[str, Any]:
        duration = round((time.perf_counter() - self.started) * 1000, 2)
        passed = sum(item.status == "PASS" for item in self.checks)
        failed = sum(item.status == "FAIL" for item in self.checks)
        latencies = self.ack_latencies_ms
        sorted_latencies = sorted(latencies)
        p95_index = max(0, int(len(sorted_latencies) * 0.95 + 0.999) - 1)
        metrics = {
            "durationMs": duration,
            "checksPassed": passed,
            "checksFailed": failed,
            "ackSamples": len(latencies),
            "ackMeanMs": round(statistics.fmean(latencies), 2) if latencies else None,
            "ackP95Ms": round(sorted_latencies[p95_index], 2) if latencies else None,
            "ackMaxMs": round(max(latencies), 2) if latencies else None,
        }
        return {
            "schemaVersion": 1,
            "generatedAtUtc": datetime.now(timezone.utc).isoformat(),
            "overall": "PASS" if not error and failed == 0 else "FAIL",
            "error": error,
            "environment": {
                "python": sys.version.split()[0],
                "platform": platform.platform(),
                "transport": "real localhost TCP and UDP sockets",
            },
            "metrics": metrics,
            "checks": [
                {
                    "name": item.name,
                    "status": item.status,
                    "detail": item.detail,
                    "durationMs": item.duration_ms,
                }
                for item in self.checks
            ],
        }


class JsonlClient:
    def __init__(self, host: str, port: int) -> None:
        self.socket = socket.create_connection((host, port), timeout=2.0)
        self.socket.settimeout(0.25)
        self.buffer = bytearray()

    def close(self) -> None:
        try:
            self.socket.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.socket.close()

    def _read_event(self, deadline: float) -> dict[str, Any]:
        while time.monotonic() < deadline:
            newline = self.buffer.find(b"\n")
            if newline >= 0:
                line = bytes(self.buffer[:newline])
                del self.buffer[:newline + 1]
                if not line:
                    continue
                value = json.loads(line.decode("utf-8"))
                if not isinstance(value, dict):
                    raise AssertionError("Hub emitted a non-object JSONL frame")
                return value
            try:
                data = self.socket.recv(65_536)
            except socket.timeout:
                continue
            if not data:
                raise ConnectionError("Hub closed the control socket")
            self.buffer.extend(data)
        raise TimeoutError("Timed out waiting for a Hub event")

    def command(
        self,
        command_id: str,
        message_type: str,
        payload: dict[str, Any],
        *,
        expect_ok: bool = True,
        fragmented: bool = False,
    ) -> tuple[dict[str, Any], list[dict[str, Any]], float]:
        message = {
            "v": PROTOCOL_VERSION,
            "id": command_id,
            "type": message_type,
            "payload": payload,
        }
        encoded = json.dumps(message, separators=(",", ":")).encode("utf-8") + b"\n"
        started = time.perf_counter()
        if fragmented:
            split = max(1, len(encoded) // 2)
            self.socket.sendall(encoded[:split])
            time.sleep(0.01)
            self.socket.sendall(encoded[split:])
        else:
            self.socket.sendall(encoded)

        deadline = time.monotonic() + 2.0
        events: list[dict[str, Any]] = []
        ack: Optional[dict[str, Any]] = None
        matching_error = False
        while time.monotonic() < deadline:
            event = self._read_event(deadline)
            events.append(event)
            payload_value = event.get("payload", {})
            if event.get("type") == "ack" and payload_value.get("replyTo") == command_id:
                ack = event
                if expect_ok or not payload_value.get("ok"):
                    if expect_ok or matching_error:
                        break
            if event.get("type") == "error" and payload_value.get("replyTo") == command_id:
                matching_error = True
                if ack is not None:
                    break

        if ack is None:
            raise TimeoutError(f"No ACK for {command_id}")
        ok = ack["payload"].get("ok")
        if ok is not expect_ok:
            raise AssertionError(f"{command_id} ACK ok={ok}, expected {expect_ok}")
        if not expect_ok and not matching_error:
            raise AssertionError(f"{command_id} rejection did not include error.replyTo")
        latency_ms = (time.perf_counter() - started) * 1000
        return ack, events, latency_ms

    def meter_frames(self, count: int, timeout: float = 1.5) -> list[dict[str, Any]]:
        deadline = time.monotonic() + timeout
        frames: list[dict[str, Any]] = []
        while len(frames) < count:
            event = self._read_event(deadline)
            if event.get("type") == "meter":
                frames.append(event)
        return frames


class ControlCheck:
    def __init__(self, evidence: Evidence) -> None:
        self.evidence = evidence
        self.state = HubState(4, 4)
        self.server = ControlServer(("127.0.0.1", 0), self.state, FaultConfig(quiet=True))
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.host, self.port = self.server.server_address
        self.client = JsonlClient(self.host, self.port)
        self.last_snapshot: Optional[dict[str, Any]] = None

    def close(self) -> None:
        self.client.close()
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=1.0)

    def send(
        self,
        command_id: str,
        message_type: str,
        payload: dict[str, Any],
        *,
        expect_ok: bool = True,
        fragmented: bool = False,
    ) -> list[dict[str, Any]]:
        _, events, latency = self.client.command(
            command_id,
            message_type,
            payload,
            expect_ok=expect_ok,
            fragmented=fragmented,
        )
        self.evidence.ack_latencies_ms.append(latency)
        for event in events:
            if event.get("type") == "state.snapshot":
                self.last_snapshot = event["payload"]["snapshot"]
        return events

    def refresh(self, command_id: str) -> dict[str, Any]:
        self.send(command_id, "state.get", {})
        if self.last_snapshot is None:
            raise AssertionError("state.get did not return state.snapshot")
        return self.last_snapshot

    def hello(self, command_id: str, fragmented: bool = False) -> dict[str, Any]:
        events = self.send(
            command_id,
            "hello",
            {"app": "SonicMux E2E", "transport": "tcp", "protocol": 1},
            fragmented=fragmented,
        )
        types = {event.get("type") for event in events}
        if not {"hello.ok", "state.snapshot", "ack"}.issubset(types):
            raise AssertionError(f"Incomplete hello sequence: {sorted(types)}")
        assert self.last_snapshot is not None
        return self.last_snapshot


def route_sources(snapshot: dict[str, Any], output_id: str) -> set[str]:
    return {
        item["inputId"]
        for item in snapshot["routes"]
        if item["outputId"] == output_id and item["enabled"] and not item["muted"]
    }


def run_control_checks(evidence: Evidence) -> None:
    control = ControlCheck(evidence)
    try:
        def hello_check() -> str:
            snapshot = control.hello("e2e-hello", fragmented=True)
            manifest = snapshot["manifest"]
            if manifest["maxInputs"] != 4 or manifest["maxOutputs"] != 4:
                raise AssertionError("Expected a 4x4 Hub manifest")
            if len(snapshot["ports"]) != 8 or len(snapshot["routes"]) != 16:
                raise AssertionError("Dynamic manifest did not produce 8 ports and 16 routes")
            active_accessories = [
                port for port in snapshot["ports"]
                if "pair" in port["capabilities"] and port["state"] != "offline"
            ]
            if any(not port.get("deviceId") for port in active_accessories):
                raise AssertionError("An active accessory omitted its stable deviceId")
            return "Fragmented hello produced hello.ok, 4x4 snapshot, and ACK"

        evidence.run("TCP fragmented hello and dynamic snapshot", hello_check)

        def required_scene_check() -> str:
            assert control.last_snapshot is not None
            snapshot = control.last_snapshot
            expected = {
                "headset-a": {"phone-local", "pc-usb"},
                "headset-b": {"pc-usb", "phone-remote"},
                "phone-speaker": {"pc-usb"},
            }
            actual = {target: route_sources(snapshot, target) for target in expected}
            if actual != expected:
                raise AssertionError(f"Personal MUX differs: {actual}")
            return "Headset A=phone+PC; Headset B=PC+remote; phone output=PC"

        evidence.run("Required independent 3x3 Personal MUX scene", required_scene_check)

        def mutation_check() -> str:
            control.send(
                "e2e-route",
                "route.set",
                {"input": "phone-local", "output": "headset-b", "enabled": True, "gain": 0.55},
            )
            control.send(
                "e2e-gain",
                "gain.set",
                {"target": "route", "input": "phone-local", "output": "headset-b", "gain": 0.61},
            )
            control.send(
                "e2e-mute",
                "mute.set",
                {"target": "port", "port": "headset-a", "value": True},
            )
            control.send(
                "e2e-output",
                "output.level",
                {"port": "phone-speaker", "value": 0.63},
            )
            snapshot = control.refresh("e2e-mutated-state")
            selected = next(
                item for item in snapshot["routes"]
                if item["inputId"] == "phone-local" and item["outputId"] == "headset-b"
            )
            headset = next(item for item in snapshot["ports"] if item["id"] == "headset-a")
            speaker = next(item for item in snapshot["ports"] if item["id"] == "phone-speaker")
            if not selected["enabled"] or abs(selected["gain"] - 0.61) > 0.0001:
                raise AssertionError("Route/gain mutation was not preserved")
            if not headset["muted"] or abs(speaker["level"] - 0.63) > 0.0001:
                raise AssertionError("Mute/output mutation was not preserved")
            if snapshot["selectedSceneId"] != "custom":
                raise AssertionError("Manual mutation did not select custom state")
            return "Route, gain, port mute, and output level persisted independently"

        evidence.run("Independent control mutations", mutation_check)

        def scene_check() -> str:
            control.send("e2e-save", "scene.save", {"scene": "custom", "name": "Custom"})
            snapshot = control.last_snapshot
            if snapshot is None or snapshot["selectedSceneId"] != "custom":
                raise AssertionError("Custom scene was not saved")
            control.send("e2e-load", "scene.load", {"scene": "desk"})
            snapshot = control.last_snapshot
            if snapshot is None or snapshot["selectedSceneId"] != "desk":
                raise AssertionError("Desk scene was not restored")
            return "Custom scene saved; built-in Desk scene restored from authoritative snapshot"

        evidence.run("Scene save and authoritative restore", scene_check)

        def rejection_check() -> str:
            events = control.send(
                "e2e-reject",
                "output.level",
                {"port": "pc-usb", "value": 0.5},
                expect_ok=False,
            )
            errors = [
                event for event in events
                if event.get("type") == "error"
                and event.get("payload", {}).get("replyTo") == "e2e-reject"
            ]
            if not errors or errors[0]["payload"].get("code") != "COMMAND_REJECTED":
                raise AssertionError("Rejected command lacked correlated error")
            snapshot = control.refresh("e2e-after-reject")
            pc = next(item for item in snapshot["ports"] if item["id"] == "pc-usb")
            if pc["direction"] != "input" or snapshot["selectedSceneId"] != "desk":
                raise AssertionError("Rejected command changed authoritative state")
            return "Invalid output-on-input command rejected without state mutation"

        evidence.run("Correlated command rejection and unchanged state", rejection_check)

        def device_management_check() -> str:
            scan_events = control.send(
                "e2e-device-scan",
                "device.scan",
                {"scope": "audio-accessories"},
            )
            if not any(event.get("type") == "state.snapshot" for event in scan_events):
                raise AssertionError("Accessory scan did not return current Hub state")

            pair_events = control.send(
                "e2e-device-pair",
                "device.pair",
                {"port": "bt-input-b", "device": "nearest"},
            )
            status_events = [
                event for event in pair_events
                if event.get("type") == "port.status"
                and event.get("payload", {}).get("port", {}).get("id") == "bt-input-b"
            ]
            if not status_events:
                raise AssertionError("Pairing did not emit port.status")
            paired = status_events[-1]["payload"]["port"]
            stable_id = paired.get("deviceId", "")
            if not stable_id or stable_id == paired.get("deviceName"):
                raise AssertionError("Pairing did not separate stable identity from display name")

            control.send(
                "e2e-device-reconnect",
                "device.connect",
                {"port": "bt-input-b", "device": stable_id},
            )
            snapshot = control.refresh("e2e-device-state")
            restored = next(item for item in snapshot["ports"] if item["id"] == "bt-input-b")
            if restored["state"] != "online" or restored["deviceId"] != stable_id:
                raise AssertionError("Stable-ID reconnect was not preserved in the snapshot")
            return f"Scan, pair, port.status, and reconnect preserved {stable_id}"

        evidence.run("Accessory scan, pairing, and stable-ID reconnect", device_management_check)

        def meter_check() -> str:
            frames = control.client.meter_frames(5)
            timestamps = [frame["payload"]["frame"]["timestamp"] for frame in frames]
            intervals = [right - left for left, right in zip(timestamps, timestamps[1:])]
            if any(interval < 50 or interval > 150 for interval in intervals):
                raise AssertionError(f"Unexpected meter intervals: {intervals}")
            if any(len(frame["payload"]["frame"]["meters"]) != 8 for frame in frames):
                raise AssertionError("Meter frame does not cover every dynamic port")
            return f"5 frames, intervals={intervals} ms, all 8 ports represented"

        evidence.run("10-20 Hz complete meter stream", meter_check)

        def reconnect_check() -> str:
            control.client.close()
            control.client = JsonlClient(control.host, control.port)
            snapshot = control.hello("e2e-reconnect")
            if snapshot["selectedSceneId"] != "desk":
                raise AssertionError("Reconnect snapshot did not preserve Hub state")
            return "New TCP session re-handshook and recovered the authoritative Desk snapshot"

        evidence.run("Disconnect, reconnect, and full snapshot", reconnect_check)

        def latency_check() -> str:
            maximum = max(evidence.ack_latencies_ms)
            if maximum > 200:
                raise AssertionError(f"ACK latency {maximum:.2f} ms exceeds 200 ms")
            return f"{len(evidence.ack_latencies_ms)} ACK samples; max={maximum:.2f} ms"

        evidence.run("Local control feedback under 200 ms", latency_check)
    finally:
        control.close()


def run_udp_checks(evidence: Evidence) -> None:
    gateway = AudioGatewaySimulator("127.0.0.1", None, DEMO_TOKEN, quiet=True)
    receiver = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sender = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    receiver.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    receiver.bind(("127.0.0.1", RETURN_PORT))
    receiver.settimeout(1.5)
    gateway.start()
    try:
        def udp_check() -> str:
            registration = Smx1Packet(
                REGISTRATION_STREAM_ID,
                1,
                time.time_ns(),
                RETURN_REGISTRATION_PAYLOAD,
            ).encode(DEMO_TOKEN)
            receiver.sendto(registration, ("127.0.0.1", CAPTURE_PORT))
            registration_deadline = time.monotonic() + 1.5
            while gateway.registrations < 1 and time.monotonic() < registration_deadline:
                time.sleep(0.01)
            if gateway.registrations < 1:
                raise AssertionError("Hub did not learn the phone return endpoint")
            capture_payload = bytes(PCM_BYTES_PER_PACKET)
            capture = Smx1Packet(
                CAPTURE_STREAM_ID, 77, time.time_ns(), capture_payload
            ).encode(DEMO_TOKEN)
            sender.sendto(capture, ("127.0.0.1", CAPTURE_PORT))
            deadline = time.monotonic() + 1.5
            while gateway.received < 1 and time.monotonic() < deadline:
                time.sleep(0.01)
            if gateway.received < 1:
                raise AssertionError("Hub did not receive the phone capture datagram")
            returned, _ = receiver.recvfrom(4096)
            packet = Smx1Packet.decode(returned, DEMO_TOKEN)
            if packet.stream_id != RETURN_STREAM_ID:
                raise AssertionError(
                    f"Expected return stream {RETURN_STREAM_ID}, got {packet.stream_id}"
                )
            if len(packet.payload) != PCM_BYTES_PER_PACKET:
                raise AssertionError(
                    f"Expected {PCM_BYTES_PER_PACKET} PCM bytes, got {len(packet.payload)}"
                )
            return (
                f"Return endpoint auto-registered; capture stream 1 accepted; return stream 2 carried "
                f"{len(packet.payload)} bytes (48 kHz stereo PCM16, 5 ms)"
            )

        evidence.run("Real UDP SMX1 capture and private return loop", udp_check)
    finally:
        gateway.stop()
        sender.close()
        receiver.close()


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, help="write the JSON evidence to this path")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    evidence = Evidence()
    error: Optional[str] = None
    try:
        run_control_checks(evidence)
        run_udp_checks(evidence)
    except Exception as caught:
        error = str(caught)
    report = evidence.report(error)
    rendered = json.dumps(report, ensure_ascii=False, indent=2)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(rendered + "\n", encoding="utf-8")
    print(rendered)
    return 0 if report["overall"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
