#!/usr/bin/env python3
"""Dependency-free SonicMux Hub control and audio-gateway simulator."""

from __future__ import annotations

import argparse
import copy
import json
import math
import random
import signal
import socket
import socketserver
import struct
import threading
import time
from dataclasses import dataclass
from typing import Any, Optional


PROTOCOL_VERSION = 1
CONTROL_PORT = 8765
CAPTURE_PORT = 49152
RETURN_PORT = 49153
REGISTRATION_STREAM_ID = 0
CAPTURE_STREAM_ID = 1
RETURN_STREAM_ID = 2
RETURN_REGISTRATION_PAYLOAD = b"return.v1"
SAMPLE_RATE = 48_000
CHANNELS = 2
PACKET_FRAMES = 240
PCM_BYTES_PER_PACKET = PACKET_FRAMES * CHANNELS * 2
TONE_PACKET_CYCLE = 5
SMX1_HEADER = struct.Struct(">4sBBHIQH16s")
DEMO_TOKEN = "sonicmux-demo-session"
COMMAND_CACHE_SIZE = 256
MAX_CONTROL_LINE_BYTES = 262_144


def token_digest(token: str) -> bytes:
    digest = bytearray()
    for lane in range(4):
        value = (2166136261 ^ ((0x9E3779B9 * (lane + 1)) & 0xFFFFFFFF)) & 0xFFFFFFFF
        for item in token.encode("utf-8"):
            value ^= item + lane
            value = (value * 16777619) & 0xFFFFFFFF
        digest.extend(struct.pack(">I", value))
    return bytes(digest)


def build_test_tone_payloads() -> tuple[bytes, ...]:
    phase = 0.0
    payloads: list[bytes] = []
    for _ in range(TONE_PACKET_CYCLE):
        samples: list[int] = []
        for _ in range(PACKET_FRAMES):
            value = int(0.16 * 32767 * math.sin(phase))
            phase += 2 * math.pi * 440 / SAMPLE_RATE
            if phase > 2 * math.pi:
                phase -= 2 * math.pi
            samples.extend((value, value))
        payloads.append(struct.pack(f"<{len(samples)}h", *samples))
    return tuple(payloads)


def validate_control_envelope(message: Any) -> dict[str, Any]:
    if not isinstance(message, dict):
        raise ValueError("control envelope must be a JSON object")
    version = message.get("v")
    if isinstance(version, bool) or not isinstance(version, int) or version != PROTOCOL_VERSION:
        raise ValueError("unsupported control protocol version")
    if not isinstance(message.get("id"), str) or not message["id"] or len(message["id"]) > 128:
        raise ValueError("control envelope requires an id of 1-128 characters")
    if not isinstance(message.get("type"), str) or not message["type"] or len(message["type"]) > 80:
        raise ValueError("control envelope requires a type of 1-80 characters")
    if not isinstance(message.get("payload"), dict):
        raise ValueError("control envelope payload must be a JSON object")
    return message


def require_string(payload: dict[str, Any], key: str, maximum: int = 120) -> str:
    value = payload.get(key)
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"{key} must be a non-empty string")
    value = value.strip()
    if len(value) > maximum:
        raise ValueError(f"{key} exceeds {maximum} characters")
    return value


def require_bool(payload: dict[str, Any], key: str) -> bool:
    value = payload.get(key)
    if not isinstance(value, bool):
        raise ValueError(f"{key} must be a boolean")
    return value


def require_number(payload: dict[str, Any], key: str, minimum: float, maximum: float) -> float:
    value = payload.get(key)
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ValueError(f"{key} must be a finite number")
    numeric = float(value)
    if numeric < minimum or numeric > maximum:
        raise ValueError(f"{key} must be between {minimum} and {maximum}")
    return numeric


@dataclass(frozen=True)
class Smx1Packet:
    stream_id: int
    sequence: int
    timestamp_ns: int
    payload: bytes
    flags: int = 0

    def encode(self, token: str) -> bytes:
        header = SMX1_HEADER.pack(
            b"SMX1",
            PROTOCOL_VERSION,
            self.stream_id,
            self.flags,
            self.sequence & 0xFFFFFFFF,
            self.timestamp_ns & 0xFFFFFFFFFFFFFFFF,
            len(self.payload),
            token_digest(token),
        )
        return header + self.payload

    @staticmethod
    def decode(data: bytes, token: str) -> "Smx1Packet":
        if len(data) < SMX1_HEADER.size:
            raise ValueError("SMX1 datagram is shorter than its header")
        magic, version, stream_id, flags, sequence, timestamp, length, digest = SMX1_HEADER.unpack_from(data)
        if magic != b"SMX1" or version != PROTOCOL_VERSION:
            raise ValueError("SMX1 magic or version mismatch")
        if digest != token_digest(token):
            raise ValueError("SMX1 session token mismatch")
        payload = data[SMX1_HEADER.size:]
        if len(payload) != length:
            raise ValueError("SMX1 payload length mismatch")
        return Smx1Packet(stream_id, sequence, timestamp, payload, flags)


def route(input_id: str, output_id: str, gain: float) -> dict[str, Any]:
    return {
        "inputId": input_id,
        "outputId": output_id,
        "enabled": True,
        "gain": gain,
        "muted": False,
        "pending": False,
    }


def port(
    port_id: str,
    name: str,
    direction: str,
    kind: str,
    slot: int,
    role: str,
    codec: str,
    device_id: str,
    device_name: str,
    color: str,
    value: float,
    health: float,
    latency_ms: int,
    capabilities: list[str],
    state: str = "online",
) -> dict[str, Any]:
    return {
        "id": port_id,
        "name": name,
        "direction": direction,
        "kind": kind,
        "slot": slot,
        "role": role,
        "codec": codec,
        "deviceId": device_id,
        "deviceName": device_name,
        "state": state,
        "color": color,
        "gain": value if direction == "input" else 1.0,
        "level": value if direction == "output" else 1.0,
        "muted": False,
        "health": health,
        "latencyMs": latency_ms,
        "meter": 0.0,
        "capabilities": capabilities,
    }


def initial_snapshot(input_count: int = 4, output_count: int = 4) -> dict[str, Any]:
    if not 1 <= input_count <= 8 or not 1 <= output_count <= 8:
        raise ValueError("SonicMux simulator supports 1-8 inputs and 1-8 outputs")
    ports = [
        port("phone-local", "Phone Local", "input", "phone", 1, "Authorized playback capture",
             "PCM 48 kHz", "phone-local-gateway", "This phone", "#2BD6B4", 0.82, 0.94, 24,
             ["gain", "mute", "capture"]),
        port("pc-usb", "Studio PC", "input", "usb", 2, "USB-C UAC2 playback",
             "PCM 48 kHz", "usb:desktop-pc", "DESKTOP-PC", "#62A9FF", 0.84, 0.98, 5,
             ["gain", "mute", "delay"]),
        port("phone-remote", "Remote Phone", "input", "bluetooth", 3, "Hub A2DP Sink A",
             "AAC", "bt:90:4C:E5:70:00:01", "Mate 70", "#FF7168", 0.76, 0.88, 142,
             ["gain", "mute", "delay", "pair"]),
        port("bt-input-b", "Bluetooth Input B", "input", "bluetooth", 4, "Hub A2DP Sink B",
             "SBC", "", "Not paired", "#B38CFF", 0.70, 0.0, 0,
             ["gain", "mute", "delay", "pair"], "offline"),
        port("headset-a", "Headset A", "output", "bluetooth", 1, "Hub A2DP Source A",
             "AAC", "bt:A0:11:22:33:44:01", "FreeBuds Pro", "#F5BD4F", 0.78, 0.93, 178,
             ["level", "mute", "pair"]),
        port("headset-b", "Headset B", "output", "bluetooth", 2, "Hub A2DP Source B",
             "SBC", "bt:A0:11:22:33:44:02", "Studio Buds", "#8CD56D", 0.76, 0.86, 194,
             ["level", "mute", "pair"]),
        port("phone-speaker", "Phone Output", "output", "phone", 3, "Wi-Fi return to system route",
             "PCM 48 kHz", "phone-system-route", "System media output", "#2BD6B4", 0.72, 0.95, 38,
             ["level", "mute", "gateway"]),
        port("usb-capture", "USB Capture", "output", "usb", 4, "USB-C UAC2 capture",
             "PCM 48 kHz", "usb:desktop-pc-capture", "DESKTOP-PC", "#62A9FF", 0.70, 0.96, 7,
             ["level", "mute"]),
    ]
    inputs = [item for item in ports if item["direction"] == "input"]
    outputs = [item for item in ports if item["direction"] == "output"]
    colors = ("#D784FF", "#57D3FF", "#FF936B", "#93D66F")
    for slot in range(5, input_count + 1):
        inputs.append(port(
            f"aux-input-{slot}", f"Aux Input {slot}", "input", "network", slot,
            "Dynamic Hub input", "PCM 48 kHz", f"sim:source:{slot}", f"Simulator source {slot}",
            colors[(slot - 5) % len(colors)], 0.72, 0.91, 18 + slot, ["gain", "mute", "delay"],
        ))
    for slot in range(5, output_count + 1):
        outputs.append(port(
            f"aux-output-{slot}", f"Aux Output {slot}", "output", "network", slot,
            "Dynamic Hub output", "PCM 48 kHz", f"sim:sink:{slot}", f"Simulator sink {slot}",
            colors[(slot - 5) % len(colors)], 0.72, 0.91, 20 + slot, ["level", "mute"],
        ))
    ports = inputs[:input_count] + outputs[:output_count]
    outputs = [item for item in ports if item["direction"] == "output"]
    levels = [{"portId": item["id"], "level": item["level"], "muted": False} for item in outputs]
    scenes = [
        {
            "id": "personal-mux",
            "name": "Personal MUX",
            "description": "Headset A=phone+PC, Headset B=PC+remote phone, phone output=PC.",
            "mode": "Sync",
            "routes": [
                route("phone-local", "headset-a", 0.72),
                route("pc-usb", "headset-a", 0.84),
                route("pc-usb", "headset-b", 0.80),
                route("phone-remote", "headset-b", 0.74),
                route("pc-usb", "phone-speaker", 0.78),
            ],
            "outputLevels": copy.deepcopy(levels),
            "builtIn": True,
        },
        {
            "id": "desk",
            "name": "Desk",
            "description": "PC and phone monitoring on Headset A.",
            "mode": "Low Latency",
            "routes": [
                route("phone-local", "headset-a", 0.66),
                route("pc-usb", "headset-a", 0.86),
                route("phone-remote", "phone-speaker", 0.66),
                route("pc-usb", "usb-capture", 0.78),
            ],
            "outputLevels": copy.deepcopy(levels),
            "builtIn": True,
        },
        {
            "id": "shared-listen",
            "name": "Shared",
            "description": "The same stable mix on both Bluetooth outputs.",
            "mode": "Broadcast",
            "routes": [
                route(source, target, gain)
                for target in ("headset-a", "headset-b")
                for source, gain in (("phone-local", 0.66), ("pc-usb", 0.76), ("phone-remote", 0.64))
            ],
            "outputLevels": copy.deepcopy(levels),
            "builtIn": True,
        },
        {
            "id": "call",
            "name": "Call",
            "description": "Mix-minus return for a remote conversation.",
            "mode": "Call",
            "routes": [
                route("phone-remote", "headset-a", 0.76),
                route("pc-usb", "headset-a", 0.62),
                route("phone-local", "headset-b", 0.72),
                route("pc-usb", "headset-b", 0.62),
                route("phone-local", "usb-capture", 0.72),
                route("pc-usb", "usb-capture", 0.72),
            ],
            "outputLevels": copy.deepcopy(levels),
            "builtIn": True,
        },
    ]
    valid_inputs = {item["id"] for item in ports if item["direction"] == "input"}
    valid_outputs = {item["id"] for item in ports if item["direction"] == "output"}
    for scene in scenes:
        scene["routes"] = [
            item for item in scene["routes"]
            if item["inputId"] in valid_inputs and item["outputId"] in valid_outputs
        ]
        scene["outputLevels"] = [
            item for item in scene["outputLevels"] if item["portId"] in valid_outputs
        ]
    empty_routes = [
        {
            "inputId": source["id"],
            "outputId": target["id"],
            "enabled": False,
            "gain": 0.72,
            "muted": False,
            "pending": False,
        }
        for source in ports if source["direction"] == "input"
        for target in outputs
    ]
    for active in scenes[0]["routes"]:
        for item in empty_routes:
            if item["inputId"] == active["inputId"] and item["outputId"] == active["outputId"]:
                item.update(copy.deepcopy(active))
    return {
        "manifest": {
            "hubId": "sonicmux-sim-01",
            "name": "SonicMux Python Hub",
            "model": "SMX-H4-SIM",
            "firmware": "0.3.0-sim",
            "protocolVersion": PROTOCOL_VERSION,
            "maxInputs": input_count,
            "maxOutputs": output_count,
            "supportsBleControl": True,
            "supportsTcpDebug": True,
            "supportsPhoneGateway": True,
        },
        "ports": ports,
        "routes": empty_routes,
        "scenes": scenes,
        "selectedSceneId": "personal-mux",
    }


class HubState:
    def __init__(self, input_count: int = 4, output_count: int = 4) -> None:
        self.snapshot = initial_snapshot(input_count, output_count)
        self.lock = threading.RLock()
        self.phase = 0.0
        self.event_counter = 0

    def event(self, event_type: str, payload: dict[str, Any]) -> dict[str, Any]:
        with self.lock:
            self.event_counter += 1
            return {
                "v": PROTOCOL_VERSION,
                "id": f"sim-{int(time.time() * 1000)}-{self.event_counter}",
                "type": event_type,
                "payload": payload,
            }

    def snapshot_event(self) -> dict[str, Any]:
        with self.lock:
            return self.event("state.snapshot", {"snapshot": copy.deepcopy(self.snapshot)})

    def meter_event(self) -> dict[str, Any]:
        with self.lock:
            self.phase += 0.22
            meters: list[dict[str, Any]] = []
            for index, item in enumerate(self.snapshot["ports"]):
                level = 0.0
                if item["state"] == "online" and not item["muted"]:
                    wave = 0.5 + 0.5 * math.sin(self.phase + index * 0.83)
                    pulse = 0.5 + 0.5 * math.sin(self.phase * 2.7 + index * 0.41)
                    level = min(0.96, 0.08 + wave * 0.46 + pulse * 0.18)
                    if item["direction"] == "output":
                        active = any(
                            candidate["outputId"] == item["id"] and candidate["enabled"] and not candidate["muted"]
                            for candidate in self.snapshot["routes"]
                        )
                        level = level * item["level"] if active else 0.015
                    else:
                        level *= item["gain"]
                meters.append({"portId": item["id"], "level": level})
            frame = {
                "timestamp": int(time.time() * 1000),
                "meters": meters,
                "jitterMs": 6 + round(3 * (0.5 + 0.5 * math.sin(self.phase * 0.37))),
                "packetLoss": 0.001 + 0.002 * (0.5 + 0.5 * math.sin(self.phase * 0.21)),
                "driftMs": 2 * math.sin(self.phase * 0.18),
            }
            return self.event("meter", {"frame": frame})

    def apply(self, message: dict[str, Any]) -> tuple[bool, str, list[dict[str, Any]]]:
        command = str(message.get("type", ""))
        payload = message.get("payload", {})
        events: list[dict[str, Any]] = []
        with self.lock:
            try:
                if command == "hello":
                    require_string(payload, "app", 80)
                    require_string(payload, "transport", 16)
                    hello_protocol = payload.get("protocol")
                    if isinstance(hello_protocol, bool) or not isinstance(hello_protocol, int) or \
                            hello_protocol != PROTOCOL_VERSION:
                        raise ValueError("hello protocol version is incompatible")
                    manifest = self.snapshot["manifest"]
                    events.append(self.event("hello.ok", {
                        "hub": manifest["name"], "model": manifest["model"],
                        "firmware": manifest["firmware"], "protocol": PROTOCOL_VERSION,
                    }))
                    events.append(self.snapshot_event())
                elif command == "state.get":
                    events.append(self.snapshot_event())
                elif command in ("route.set", "gain.set"):
                    input_id = require_string(payload, "input", 80)
                    output_id = require_string(payload, "output", 80)
                    selected = self._find_route(input_id, output_id)
                    if selected is None:
                        raise ValueError("Unknown input/output route")
                    if command == "route.set":
                        selected["enabled"] = require_bool(payload, "enabled")
                    elif payload.get("target") != "route":
                        raise ValueError("gain.set target must be route")
                    selected["gain"] = require_number(payload, "gain", 0.0, 1.4)
                    selected["pending"] = False
                    self.snapshot["selectedSceneId"] = "custom"
                elif command == "output.level":
                    selected_port = self._find_port(require_string(payload, "port", 80))
                    if selected_port is None or selected_port["direction"] != "output" or \
                            "level" not in selected_port["capabilities"]:
                        raise ValueError("output.level requires a level-capable output port")
                    selected_port["level"] = require_number(payload, "value", 0.0, 1.2)
                    self.snapshot["selectedSceneId"] = "custom"
                elif command == "mute.set":
                    if payload.get("target") != "port":
                        raise ValueError("mute.set target must be port")
                    selected_port = self._find_port(require_string(payload, "port", 80))
                    if selected_port is None or "mute" not in selected_port["capabilities"]:
                        raise ValueError("mute.set requires a mute-capable port")
                    selected_port["muted"] = require_bool(payload, "value")
                    self.snapshot["selectedSceneId"] = "custom"
                elif command == "scene.load":
                    scene = self._find_scene(require_string(payload, "scene", 80))
                    if scene is None:
                        raise ValueError("Unknown scene")
                    self._apply_scene(scene)
                    events.append(self.snapshot_event())
                elif command == "scene.save":
                    scene_id = require_string(payload, "scene", 80)
                    existing = self._find_scene(scene_id)
                    if existing is not None and existing.get("builtIn"):
                        raise ValueError("Built-in scenes cannot be overwritten")
                    if scene_id != "custom":
                        raise ValueError("The simulator saves the editable custom scene only")
                    self._save_custom_scene()
                    events.append(self.snapshot_event())
                elif command in ("device.pair", "device.connect"):
                    selected_port = self._find_port(require_string(payload, "port", 80))
                    requested_id = require_string(payload, "device", 128)
                    if selected_port is None or "pair" not in selected_port["capabilities"]:
                        raise ValueError(f"{command} requires a pair-capable port")
                    if command == "device.connect":
                        if not selected_port["deviceId"] or requested_id != selected_port["deviceId"]:
                            raise ValueError("Unknown paired device")
                        device_id = requested_id
                        device_name = selected_port["deviceName"]
                    else:
                        device_id = (
                            f"sim:paired:{selected_port['id']}"
                            if requested_id == "nearest" else requested_id
                        )
                        device_name = (
                            f"Paired accessory {selected_port['slot']}"
                            if requested_id == "nearest" else requested_id
                        )
                    selected_port["state"] = "online"
                    selected_port["deviceId"] = device_id
                    selected_port["deviceName"] = device_name
                    selected_port["health"] = max(0.84, float(selected_port["health"]))
                    events.append(self.event("port.status", {"port": copy.deepcopy(selected_port)}))
                elif command == "port.rename":
                    selected_port = self._find_port(require_string(payload, "port", 80))
                    name = require_string(payload, "name", 40)
                    if selected_port is None:
                        raise ValueError("Unknown port")
                    selected_port["name"] = name
                    events.append(self.event("port.status", {"port": copy.deepcopy(selected_port)}))
                elif command == "device.scan":
                    if payload.get("scope") != "audio-accessories":
                        raise ValueError("device.scan scope must be audio-accessories")
                    events.append(self.snapshot_event())
                elif command == "scene.list":
                    events.append(self.snapshot_event())
                else:
                    raise ValueError(f"Unsupported command: {command}")
            except ValueError as error:
                return False, str(error), events
        return True, "Applied by Python Hub", events

    def _find_route(self, input_id: str, output_id: str) -> Optional[dict[str, Any]]:
        return next((item for item in self.snapshot["routes"]
                     if item["inputId"] == input_id and item["outputId"] == output_id), None)

    def _find_port(self, port_id: str) -> Optional[dict[str, Any]]:
        return next((item for item in self.snapshot["ports"] if item["id"] == port_id), None)

    def _find_scene(self, scene_id: str) -> Optional[dict[str, Any]]:
        return next((item for item in self.snapshot["scenes"] if item["id"] == scene_id), None)

    def _apply_scene(self, scene: dict[str, Any]) -> None:
        by_key = {(item["inputId"], item["outputId"]): item for item in scene["routes"]}
        for item in self.snapshot["routes"]:
            active = by_key.get((item["inputId"], item["outputId"]))
            item.update(copy.deepcopy(active) if active else {
                "enabled": False, "gain": item["gain"], "muted": False, "pending": False,
            })
        for setting in scene["outputLevels"]:
            selected = self._find_port(setting["portId"])
            if selected:
                selected["level"] = setting["level"]
                selected["muted"] = setting["muted"]
        self.snapshot["selectedSceneId"] = scene["id"]

    def _save_custom_scene(self) -> None:
        custom = {
            "id": "custom",
            "name": "Custom",
            "description": "Saved from the current independent mixes.",
            "mode": "Sync",
            "routes": copy.deepcopy(self.snapshot["routes"]),
            "outputLevels": [
                {"portId": item["id"], "level": item["level"], "muted": item["muted"]}
                for item in self.snapshot["ports"] if item["direction"] == "output"
            ],
            "builtIn": False,
        }
        self.snapshot["scenes"] = [item for item in self.snapshot["scenes"] if item["id"] != "custom"]
        self.snapshot["scenes"].append(custom)
        self.snapshot["selectedSceneId"] = "custom"


@dataclass
class FaultConfig:
    ack_delay_ms: int = 0
    drop_rate: float = 0.0
    quiet: bool = False


class ControlHandler(socketserver.StreamRequestHandler):
    server: "ControlServer"

    def setup(self) -> None:
        super().setup()
        self.send_lock = threading.Lock()
        self.alive = threading.Event()
        self.alive.set()
        self.handshake_complete = False
        self.request.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

    def handle(self) -> None:
        if not self.server.faults.quiet:
            print(f"[control] connected {self.client_address[0]}:{self.client_address[1]}")
        meter_thread = threading.Thread(target=self._meter_loop, daemon=True)
        meter_thread.start()
        try:
            while self.alive.is_set():
                line = self.rfile.readline(MAX_CONTROL_LINE_BYTES + 1)
                if not line:
                    break
                content_length = len(line) - 1 if line.endswith(b"\n") else len(line)
                if content_length > MAX_CONTROL_LINE_BYTES:
                    if not line.endswith(b"\n"):
                        while line and not line.endswith(b"\n"):
                            line = self.rfile.readline(MAX_CONTROL_LINE_BYTES + 1)
                    self.send_event(self.server.state.event("error", {
                        "code": "BAD_FRAME",
                        "message": "control line exceeds 262144 bytes",
                    }))
                    continue
                try:
                    message = validate_control_envelope(json.loads(line.decode("utf-8")))
                    if message["type"] != "hello" and not self.handshake_complete:
                        ok, detail, events = False, "hello handshake is required before commands", []
                    else:
                        ok, detail, events = self.server.apply_message(message)
                    if message["type"] == "hello" and ok:
                        self.handshake_complete = True
                    for event in events:
                        self.send_event(event)
                    if self.server.faults.ack_delay_ms:
                        time.sleep(self.server.faults.ack_delay_ms / 1000)
                    if random.random() >= self.server.faults.drop_rate:
                        self.send_event(self.server.state.event("ack", {
                            "replyTo": message["id"], "ok": ok, "detail": detail,
                        }))
                    if not ok:
                        self.send_event(self.server.state.event("error", {
                            "code": "COMMAND_REJECTED", "message": detail, "replyTo": message["id"],
                        }))
                except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as error:
                    self.send_event(self.server.state.event("error", {
                        "code": "BAD_FRAME", "message": str(error),
                    }))
        except OSError:
            # A peer closing/resetting the socket is a normal end-of-session path.
            pass
        finally:
            self.alive.clear()
            meter_thread.join(timeout=0.3)

    def finish(self) -> None:
        if not self.server.faults.quiet:
            print(f"[control] disconnected {self.client_address[0]}:{self.client_address[1]}")
        super().finish()

    def send_event(self, message: dict[str, Any]) -> None:
        data = json.dumps(message, separators=(",", ":"), ensure_ascii=False).encode("utf-8") + b"\n"
        try:
            with self.send_lock:
                self.wfile.write(data)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            self.alive.clear()

    def _meter_loop(self) -> None:
        while self.alive.is_set():
            time.sleep(0.08)
            if not self.alive.is_set():
                break
            self.send_event(self.server.state.meter_event())


class ControlServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, address: tuple[str, int], state: HubState, faults: FaultConfig):
        self.state = state
        self.faults = faults
        self.command_cache: dict[
            str, tuple[str, tuple[bool, str, list[dict[str, Any]]]]
        ] = {}
        self.command_cache_lock = threading.Lock()
        super().__init__(address, ControlHandler)

    def apply_message(self, message: dict[str, Any]) -> tuple[bool, str, list[dict[str, Any]]]:
        command_id = message["id"]
        fingerprint = json.dumps(message, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
        with self.command_cache_lock:
            cached = self.command_cache.get(command_id)
            if cached:
                if cached[0] != fingerprint:
                    return False, "Command ID was reused with different content", []
                return copy.deepcopy(cached[1])
            result = self.state.apply(message)
            self.command_cache[command_id] = (fingerprint, copy.deepcopy(result))
            while len(self.command_cache) > COMMAND_CACHE_SIZE:
                oldest = next(iter(self.command_cache))
                self.command_cache.pop(oldest)
            return result


class AudioGatewaySimulator:
    def __init__(self, bind_host: str, phone_host: Optional[str], token: str, quiet: bool):
        self.bind_host = bind_host
        self.phone_host = phone_host
        self.token = token
        self.quiet = quiet
        self.running = threading.Event()
        self.capture_socket: Optional[socket.socket] = None
        self.return_socket: Optional[socket.socket] = None
        self.last_phone_host: Optional[str] = phone_host
        self.last_phone_endpoint: Optional[tuple[str, int]] = (
            (phone_host, RETURN_PORT) if phone_host else None
        )
        self.received = 0
        self.registrations = 0
        self.invalid = 0
        self.sent = 0
        self.return_payloads = build_test_tone_payloads()
        self._threads: list[threading.Thread] = []

    def start(self) -> None:
        self.capture_socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.capture_socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.capture_socket.bind((self.bind_host, CAPTURE_PORT))
        self.capture_socket.settimeout(0.2)
        self.return_socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.running.set()
        self._threads = [
            threading.Thread(target=self._capture_loop, daemon=True),
            threading.Thread(target=self._return_loop, daemon=True),
        ]
        for item in self._threads:
            item.start()

    def stop(self) -> None:
        self.running.clear()
        if self.capture_socket:
            self.capture_socket.close()
        if self.return_socket:
            self.return_socket.close()
        for item in self._threads:
            item.join(timeout=0.5)

    def _capture_loop(self) -> None:
        assert self.capture_socket is not None
        while self.running.is_set():
            try:
                data, address = self.capture_socket.recvfrom(4096)
                packet = Smx1Packet.decode(data, self.token)
                if (
                    packet.stream_id == REGISTRATION_STREAM_ID
                    and packet.payload == RETURN_REGISTRATION_PAYLOAD
                ):
                    self.last_phone_host = address[0]
                    self.last_phone_endpoint = address
                    self.registrations += 1
                    continue
                if packet.stream_id != CAPTURE_STREAM_ID or len(packet.payload) != PCM_BYTES_PER_PACKET:
                    raise ValueError("unexpected capture stream or PCM payload size")
                self.last_phone_host = address[0]
                if (
                    self.last_phone_endpoint is None
                    or self.last_phone_endpoint[0] != address[0]
                ):
                    self.last_phone_endpoint = (address[0], RETURN_PORT)
                self.received += 1
            except socket.timeout:
                continue
            except (OSError, ValueError):
                if self.running.is_set():
                    self.invalid += 1

    def _return_loop(self) -> None:
        assert self.return_socket is not None
        sequence = 0
        deadline = time.perf_counter()
        while self.running.is_set():
            payload = self.return_payloads[sequence % len(self.return_payloads)]
            destination = self.last_phone_endpoint
            if destination:
                packet = Smx1Packet(
                    RETURN_STREAM_ID, sequence, time.time_ns(), payload
                ).encode(self.token)
                try:
                    self.return_socket.sendto(packet, destination)
                    self.sent += 1
                except OSError:
                    pass
            sequence = (sequence + 1) & 0xFFFFFFFF
            deadline += 0.005
            time.sleep(max(0.0, deadline - time.perf_counter()))


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="SonicMux Hub control/PCM simulator")
    parser.add_argument("--bind", default="127.0.0.1", help="control and capture bind address")
    parser.add_argument("--control-port", type=int, default=CONTROL_PORT)
    parser.add_argument("--phone-host", help="phone/emulator IP for UDP return; learned from capture when omitted")
    parser.add_argument("--token", default=DEMO_TOKEN)
    parser.add_argument("--ack-delay-ms", type=int, default=0)
    parser.add_argument("--drop-rate", type=float, default=0.0, help="ACK drop probability from 0 to 1")
    parser.add_argument("--inputs", type=int, default=4, choices=range(1, 9), help="dynamic input count (1-8)")
    parser.add_argument("--outputs", type=int, default=4, choices=range(1, 9), help="dynamic output count (1-8)")
    parser.add_argument("--no-udp", action="store_true", help="run only the JSONL control plane")
    parser.add_argument("--quiet", action="store_true")
    return parser


def main() -> int:
    args = build_parser().parse_args()
    if not 0.0 <= args.drop_rate <= 1.0:
        raise SystemExit("--drop-rate must be between 0 and 1")
    state = HubState(args.inputs, args.outputs)
    faults = FaultConfig(max(0, args.ack_delay_ms), args.drop_rate, args.quiet)
    server = ControlServer((args.bind, args.control_port), state, faults)
    audio_gateway: Optional[AudioGatewaySimulator] = None
    if not args.no_udp:
        audio_gateway = AudioGatewaySimulator(args.bind, args.phone_host, args.token, args.quiet)
        audio_gateway.start()

    stop_event = threading.Event()

    def request_stop(*_: object) -> None:
        stop_event.set()

    signal.signal(signal.SIGINT, request_stop)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, request_stop)
    server_thread = threading.Thread(target=server.serve_forever, daemon=True)
    server_thread.start()
    if not args.quiet:
        print(f"SonicMux Hub simulator: TCP {args.bind}:{args.control_port}")
        print(f"SMX1 phone capture : UDP {args.bind}:{CAPTURE_PORT}")
        print(f"SMX1 phone return  : UDP <phone>:{RETURN_PORT} (440 Hz private test bus)")
        print("Emulator App host  : 10.0.2.2")
        print("Press Ctrl+C to stop.")

    try:
        while not stop_event.wait(1.0):
            if audio_gateway and not args.quiet:
                print(
                    f"[audio] up={audio_gateway.received} down={audio_gateway.sent} "
                    f"invalid={audio_gateway.invalid} registrations={audio_gateway.registrations} "
                    f"phone={audio_gateway.last_phone_endpoint or 'waiting'}",
                    end="\r",
                    flush=True,
                )
    finally:
        server.shutdown()
        server.server_close()
        if audio_gateway:
            audio_gateway.stop()
        server_thread.join(timeout=1.0)
        if not args.quiet:
            print("\nSonicMux Hub simulator stopped.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
