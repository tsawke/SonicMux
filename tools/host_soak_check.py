#!/usr/bin/env python3
"""Stress the SonicMux Hub simulator over real TCP/UDP sockets."""

from __future__ import annotations

import argparse
import json
import platform
import random
import socket
import statistics
import sys
import threading
import time
import traceback
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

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
class SoakStats:
    lock: threading.Lock = field(default_factory=threading.Lock)
    ack_latencies_ms: list[float] = field(default_factory=list)
    commands: int = 0
    reconnects: int = 0
    malformed_recoveries: int = 0
    duplicate_replays: int = 0
    meter_frames: int = 0
    worker_errors: list[str] = field(default_factory=list)
    latency_outliers: list[dict[str, Any]] = field(default_factory=list)

    def record_command(
        self,
        latency_ms: float,
        meter_frames: int,
        command_id: str = "",
        message_type: str = "",
        client_cpu_ms: float = 0.0,
    ) -> None:
        with self.lock:
            self.commands += 1
            self.ack_latencies_ms.append(latency_ms)
            self.meter_frames += meter_frames
            if latency_ms > 50 and len(self.latency_outliers) < 20:
                self.latency_outliers.append(
                    {
                        "commandId": command_id,
                        "type": message_type,
                        "wallMs": round(latency_ms, 2),
                        "clientThreadCpuMs": round(client_cpu_ms, 2),
                    }
                )

    def increment(self, field_name: str) -> None:
        with self.lock:
            setattr(self, field_name, int(getattr(self, field_name)) + 1)

    def add_error(self, detail: str) -> None:
        with self.lock:
            self.worker_errors.append(detail)


class RecordingControlServer(ControlServer):
    def __init__(self, address: tuple[str, int], state: HubState, faults: FaultConfig):
        self.handler_errors: list[str] = []
        self.handler_errors_lock = threading.Lock()
        super().__init__(address, state, faults)

    def handle_error(self, request: socket.socket, client_address: tuple[str, int]) -> None:
        del request
        with self.handler_errors_lock:
            self.handler_errors.append(
                f"{client_address[0]}:{client_address[1]}\n{traceback.format_exc()}"
            )


class JsonlSoakClient:
    def __init__(self, host: str, port: int) -> None:
        self.socket = socket.create_connection((host, port), timeout=2.0)
        self.socket.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.socket.settimeout(0.25)
        self.buffer = bytearray()
        self.last_thread_cpu_ms = 0.0

    def close(self) -> None:
        try:
            self.socket.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.socket.close()

    def send_raw(self, data: bytes) -> None:
        self.socket.sendall(data)

    def command(
        self,
        command_id: str,
        message_type: str,
        payload: dict[str, Any],
        *,
        expected_ok: Optional[bool] = True,
        fragmented: bool = False,
    ) -> tuple[bool, list[dict[str, Any]], float, int]:
        envelope = {
            "v": PROTOCOL_VERSION,
            "id": command_id,
            "type": message_type,
            "payload": payload,
        }
        encoded = json.dumps(envelope, separators=(",", ":")).encode("utf-8") + b"\n"
        started = time.perf_counter()
        started_cpu = time.thread_time()
        if fragmented and len(encoded) > 3:
            first = len(encoded) // 3
            second = first * 2
            self.socket.sendall(encoded[:first])
            time.sleep(0.001)
            self.socket.sendall(encoded[first:second])
            time.sleep(0.001)
            self.socket.sendall(encoded[second:])
        else:
            self.socket.sendall(encoded)

        deadline = time.monotonic() + 2.0
        events: list[dict[str, Any]] = []
        ack_ok: Optional[bool] = None
        rejection_seen = False
        meter_frames = 0
        while time.monotonic() < deadline:
            event = self._read_event(deadline)
            events.append(event)
            if event.get("type") == "meter":
                meter_frames += 1
            event_payload = event.get("payload", {})
            if (
                event.get("type") == "ack"
                and event_payload.get("replyTo") == command_id
            ):
                ack_ok = bool(event_payload.get("ok"))
                if ack_ok:
                    break
                if rejection_seen:
                    break
            if (
                event.get("type") == "error"
                and event_payload.get("replyTo") == command_id
            ):
                rejection_seen = True
                if ack_ok is not None:
                    break

        if ack_ok is None:
            raise TimeoutError(f"No ACK for {command_id}")
        if expected_ok is not None and ack_ok is not expected_ok:
            raise AssertionError(
                f"{command_id} ACK ok={ack_ok}, expected {expected_ok}"
            )
        if not ack_ok and not rejection_seen:
            raise AssertionError(f"{command_id} rejection omitted error.replyTo")
        latency_ms = (time.perf_counter() - started) * 1000
        self.last_thread_cpu_ms = (time.thread_time() - started_cpu) * 1000
        return ack_ok, events, latency_ms, meter_frames

    def hello(self, command_id: str) -> tuple[dict[str, Any], float, int]:
        ok, events, latency, meters = self.command(
            command_id,
            "hello",
            {"app": "SonicMux Soak", "transport": "tcp", "protocol": 1},
            fragmented=True,
        )
        if not ok:
            raise AssertionError("hello was rejected")
        event_types = {item.get("type") for item in events}
        if not {"hello.ok", "state.snapshot", "ack"}.issubset(event_types):
            raise AssertionError(f"Incomplete hello sequence: {sorted(event_types)}")
        snapshot = next(
            item["payload"]["snapshot"]
            for item in events
            if item.get("type") == "state.snapshot"
        )
        return snapshot, latency, meters

    def _read_event(self, deadline: float) -> dict[str, Any]:
        while time.monotonic() < deadline:
            newline = self.buffer.find(b"\n")
            if newline >= 0:
                line = bytes(self.buffer[:newline])
                del self.buffer[:newline + 1]
                if not line:
                    continue
                event = json.loads(line.decode("utf-8"))
                if not isinstance(event, dict):
                    raise AssertionError("Hub emitted a non-object JSONL frame")
                if (
                    event.get("v") != PROTOCOL_VERSION
                    or not isinstance(event.get("id"), str)
                    or not isinstance(event.get("type"), str)
                    or not isinstance(event.get("payload"), dict)
                ):
                    raise AssertionError(f"Malformed Hub event: {event}")
                return event
            try:
                data = self.socket.recv(65_536)
            except socket.timeout:
                continue
            if not data:
                raise ConnectionError("Hub closed the control socket")
            self.buffer.extend(data)
        raise TimeoutError("Timed out waiting for a Hub event")


@dataclass
class UdpStats:
    lock: threading.Lock = field(default_factory=threading.Lock)
    capture_sent: int = 0
    corrupt_sent: int = 0
    registration_sent: int = 0
    return_received: int = 0
    return_dropped: int = 0
    return_out_of_order: int = 0
    return_invalid: int = 0
    errors: list[str] = field(default_factory=list)

    def add_error(self, detail: str) -> None:
        with self.lock:
            self.errors.append(detail)


class UdpSoak:
    def __init__(self, stop_event: threading.Event) -> None:
        self.stop_event = stop_event
        self.stats = UdpStats()
        self.gateway = AudioGatewaySimulator(
            "127.0.0.1", None, DEMO_TOKEN, quiet=True
        )
        self.receiver = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.receiver.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.receiver.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 * 1024 * 1024)
        self.receiver.bind(("127.0.0.1", RETURN_PORT))
        self.receiver.settimeout(0.2)
        self.sender = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.threads: list[threading.Thread] = []

    def start(self) -> None:
        self.gateway.start()
        self.threads = [
            threading.Thread(target=self._registration_loop, name="soak-udp-register"),
            threading.Thread(target=self._send_loop, name="soak-udp-send"),
            threading.Thread(target=self._receive_loop, name="soak-udp-receive"),
        ]
        for thread in self.threads:
            thread.start()

    def stop(self) -> None:
        for thread in self.threads:
            thread.join(timeout=2.0)
        self.gateway.stop()
        self.sender.close()
        self.receiver.close()
        alive = [thread.name for thread in self.threads if thread.is_alive()]
        if alive:
            self.stats.add_error(f"UDP workers did not stop: {alive}")

    def _send_loop(self) -> None:
        sequence = 0
        deadline = time.perf_counter()
        try:
            while not self.stop_event.is_set():
                packet = Smx1Packet(
                    CAPTURE_STREAM_ID,
                    sequence,
                    time.time_ns(),
                    bytes(PCM_BYTES_PER_PACKET),
                ).encode(DEMO_TOKEN)
                self.sender.sendto(packet, ("127.0.0.1", CAPTURE_PORT))
                with self.stats.lock:
                    self.stats.capture_sent += 1
                if sequence % 40 == 0:
                    corrupt = Smx1Packet(
                        CAPTURE_STREAM_ID, sequence, time.time_ns(), b"invalid-pcm"
                    ).encode(DEMO_TOKEN)
                    self.sender.sendto(corrupt, ("127.0.0.1", CAPTURE_PORT))
                    with self.stats.lock:
                        self.stats.corrupt_sent += 1
                sequence = (sequence + 1) & 0xFFFFFFFF
                deadline += 0.005
                self.stop_event.wait(max(0.0, deadline - time.perf_counter()))
        except OSError as error:
            if not self.stop_event.is_set():
                self.stats.add_error(f"UDP sender: {error}")
                self.stop_event.set()

    def _registration_loop(self) -> None:
        sequence = 0
        try:
            while not self.stop_event.is_set():
                packet = Smx1Packet(
                    REGISTRATION_STREAM_ID,
                    sequence,
                    time.time_ns(),
                    RETURN_REGISTRATION_PAYLOAD,
                ).encode(DEMO_TOKEN)
                self.receiver.sendto(packet, ("127.0.0.1", CAPTURE_PORT))
                with self.stats.lock:
                    self.stats.registration_sent += 1
                sequence = (sequence + 1) & 0xFFFFFFFF
                self.stop_event.wait(1.0)
        except OSError as error:
            if not self.stop_event.is_set():
                self.stats.add_error(f"UDP registration sender: {error}")
                self.stop_event.set()

    def _receive_loop(self) -> None:
        previous: Optional[int] = None
        try:
            while not self.stop_event.is_set():
                try:
                    data, _ = self.receiver.recvfrom(4096)
                except socket.timeout:
                    continue
                try:
                    packet = Smx1Packet.decode(data, DEMO_TOKEN)
                    if (
                        packet.stream_id != RETURN_STREAM_ID
                        or len(packet.payload) != PCM_BYTES_PER_PACKET
                    ):
                        raise ValueError("unexpected return stream or payload size")
                    with self.stats.lock:
                        self.stats.return_received += 1
                        if previous is not None:
                            delta = (packet.sequence - previous) & 0xFFFFFFFF
                            if delta == 0 or delta > 0x7FFFFFFF:
                                self.stats.return_out_of_order += 1
                            elif delta > 1:
                                self.stats.return_dropped += delta - 1
                    previous = packet.sequence
                except ValueError:
                    with self.stats.lock:
                        self.stats.return_invalid += 1
        except OSError as error:
            if not self.stop_event.is_set():
                self.stats.add_error(f"UDP receiver: {error}")
                self.stop_event.set()


def record_command(
    client: JsonlSoakClient,
    stats: SoakStats,
    command_id: str,
    message_type: str,
    payload: dict[str, Any],
    *,
    expected_ok: Optional[bool] = True,
    fragmented: bool = False,
) -> tuple[bool, list[dict[str, Any]]]:
    ok, events, latency, meters = client.command(
        command_id,
        message_type,
        payload,
        expected_ok=expected_ok,
        fragmented=fragmented,
    )
    stats.record_command(
        latency,
        meters,
        command_id,
        message_type,
        client.last_thread_cpu_ms,
    )
    return ok, events


def run_feedback_probe(
    host: str, port: int, sample_count: int = 200
) -> tuple[list[float], dict[str, Any]]:
    client = JsonlSoakClient(host, port)
    try:
        client.hello("soak-probe-hello")
        latencies: list[float] = []
        for index in range(sample_count):
            _, _, latency, _ = client.command(
                f"soak-probe-{index}",
                "output.level",
                {
                    "port": "phone-speaker",
                    "value": 0.70 if index % 2 == 0 else 0.71,
                },
            )
            latencies.append(latency)
            time.sleep(0.01)
        _, events, _, _ = client.command(
            "soak-probe-final-state", "state.get", {}
        )
        snapshot = next(
            item["payload"]["snapshot"]
            for item in events
            if item.get("type") == "state.snapshot"
        )
        return latencies, snapshot
    finally:
        client.close()


def run_concurrency_preflight(
    host: str, port: int, stats: SoakStats
) -> dict[str, Any]:
    clients = [JsonlSoakClient(host, port), JsonlSoakClient(host, port)]
    try:
        for index, client in enumerate(clients):
            _, latency, meters = client.hello(f"soak-preflight-hello-{index}")
            stats.record_command(latency, meters)

        barrier = threading.Barrier(2)
        duplicate_results: list[bool] = []
        duplicate_errors: list[str] = []

        def duplicate_worker(client: JsonlSoakClient) -> None:
            try:
                barrier.wait(timeout=1.0)
                ok, _, latency, meters = client.command(
                    "soak-shared-duplicate",
                    "route.set",
                    {
                        "input": "phone-local",
                        "output": "headset-a",
                        "enabled": True,
                        "gain": 0.73,
                    },
                )
                stats.record_command(latency, meters)
                duplicate_results.append(ok)
            except Exception as error:
                duplicate_errors.append(f"{type(error).__name__}: {error}")

        threads = [
            threading.Thread(target=duplicate_worker, args=(client,))
            for client in clients
        ]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=3.0)
        if duplicate_errors or duplicate_results != [True, True]:
            raise AssertionError(
                f"Concurrent duplicate replay failed: {duplicate_results}, {duplicate_errors}"
            )

        collision_results: list[bool] = []
        collision_errors: list[str] = []
        barrier = threading.Barrier(2)

        def collision_worker(client: JsonlSoakClient, enabled: bool) -> None:
            try:
                barrier.wait(timeout=1.0)
                ok, _, latency, meters = client.command(
                    "soak-shared-collision",
                    "route.set",
                    {
                        "input": "phone-local",
                        "output": "headset-b",
                        "enabled": enabled,
                        "gain": 0.64,
                    },
                    expected_ok=None,
                )
                stats.record_command(latency, meters)
                collision_results.append(ok)
            except Exception as error:
                collision_errors.append(f"{type(error).__name__}: {error}")

        threads = [
            threading.Thread(target=collision_worker, args=(clients[0], True)),
            threading.Thread(target=collision_worker, args=(clients[1], False)),
        ]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=3.0)
        if collision_errors or sorted(collision_results) != [False, True]:
            raise AssertionError(
                f"Command-ID collision was not isolated: {collision_results}, {collision_errors}"
            )
        return {
            "concurrentDuplicateAcks": len(duplicate_results),
            "collisionAccepted": collision_results.count(True),
            "collisionRejected": collision_results.count(False),
        }
    finally:
        for client in clients:
            client.close()


def worker_loop(
    worker_id: int,
    host: str,
    port: int,
    stop_event: threading.Event,
    stats: SoakStats,
    seed: int,
) -> None:
    rng = random.Random(seed + worker_id * 1009)
    client: Optional[JsonlSoakClient] = None
    sequence = 0
    inputs = ["phone-local", "pc-usb", "phone-remote", "bt-input-b"]
    outputs = ["headset-a", "headset-b", "phone-speaker", "usb-capture"]
    scenes = ["personal-mux", "desk", "shared-listen", "call"]
    try:
        client = JsonlSoakClient(host, port)
        _, latency, meters = client.hello(f"soak-{worker_id}-hello-0")
        stats.record_command(latency, meters)
        while not stop_event.is_set():
            input_id = inputs[(sequence + worker_id) % len(inputs)]
            output_id = outputs[(sequence * 3 + worker_id) % len(outputs)]
            command_id = f"soak-{worker_id}-{sequence}"
            operation = sequence % 7
            if operation == 0:
                message_type = "route.set"
                payload: dict[str, Any] = {
                    "input": input_id,
                    "output": output_id,
                    "enabled": bool((sequence + worker_id) % 2),
                    "gain": round(0.3 + rng.random() * 0.9, 3),
                }
            elif operation == 1:
                message_type = "gain.set"
                payload = {
                    "target": "route",
                    "input": input_id,
                    "output": output_id,
                    "gain": round(0.2 + rng.random() * 1.1, 3),
                }
            elif operation == 2:
                message_type = "output.level"
                payload = {
                    "port": output_id,
                    "value": round(0.2 + rng.random() * 0.9, 3),
                }
            elif operation == 3:
                message_type = "mute.set"
                payload = {
                    "target": "port",
                    "port": output_id,
                    "value": bool((sequence // 7 + worker_id) % 2),
                }
            elif operation == 4:
                message_type = "state.get"
                payload = {}
            elif operation == 5:
                message_type = "scene.load"
                payload = {"scene": scenes[(sequence // 7 + worker_id) % len(scenes)]}
            else:
                message_type = "device.scan"
                payload = {"scope": "audio-accessories"}

            if sequence > 0 and sequence % 43 == 0:
                client.send_raw(b'{"v":1,"id":"broken",\n')
                _, events = record_command(
                    client,
                    stats,
                    f"{command_id}-recover",
                    "state.get",
                    {},
                )
                if not any(
                    event.get("type") == "error"
                    and event.get("payload", {}).get("code") == "BAD_FRAME"
                    for event in events
                ):
                    raise AssertionError("Malformed JSONL recovery omitted BAD_FRAME")
                stats.increment("malformed_recoveries")

            record_command(
                client,
                stats,
                command_id,
                message_type,
                payload,
                fragmented=sequence % 19 == 0,
            )
            if sequence > 0 and sequence % 59 == 0:
                record_command(
                    client,
                    stats,
                    command_id,
                    message_type,
                    payload,
                )
                stats.increment("duplicate_replays")

            if sequence > 0 and sequence % 97 == 0:
                client.close()
                client = JsonlSoakClient(host, port)
                _, latency, meters = client.hello(
                    f"soak-{worker_id}-hello-{sequence}"
                )
                stats.record_command(latency, meters)
                stats.increment("reconnects")
            sequence += 1
            stop_event.wait(0.002)
    except Exception as error:
        stats.add_error(
            f"worker {worker_id}: {type(error).__name__}: {error}"
        )
        stop_event.set()
    finally:
        if client is not None:
            client.close()


def validate_snapshot(snapshot: dict[str, Any]) -> str:
    manifest = snapshot.get("manifest", {})
    ports = snapshot.get("ports", [])
    routes = snapshot.get("routes", [])
    inputs = [item for item in ports if item.get("direction") == "input"]
    outputs = [item for item in ports if item.get("direction") == "output"]
    port_ids = [item.get("id") for item in ports]
    if manifest.get("maxInputs") != 4 or manifest.get("maxOutputs") != 4:
        raise AssertionError("Final manifest is not 4x4")
    if len(inputs) != 4 or len(outputs) != 4 or len(ports) != 8:
        raise AssertionError("Final dynamic port inventory is incomplete")
    if len(set(port_ids)) != len(port_ids):
        raise AssertionError("Final port IDs are not unique")
    input_ids = {item["id"] for item in inputs}
    output_ids = {item["id"] for item in outputs}
    route_keys = {(item.get("inputId"), item.get("outputId")) for item in routes}
    if len(routes) != 16 or len(route_keys) != 16:
        raise AssertionError("Final route matrix is not a unique 4x4 cross-product")
    if route_keys != {(source, target) for source in input_ids for target in output_ids}:
        raise AssertionError("Final routes reference an invalid port direction")
    if any(
        not isinstance(item.get("enabled"), bool)
        or not isinstance(item.get("muted"), bool)
        or not 0.0 <= float(item.get("gain", -1)) <= 1.4
        for item in routes
    ):
        raise AssertionError("Final route state contains an invalid value")
    return (
        f"{len(inputs)} inputs, {len(outputs)} outputs, "
        f"{len(routes)} unique routes remain valid"
    )


def percentile(values: list[float], percentage: float) -> Optional[float]:
    if not values:
        return None
    ordered = sorted(values)
    index = max(0, min(len(ordered) - 1, int(len(ordered) * percentage + 0.999) - 1))
    return round(ordered[index], 2)


def check(status: bool, name: str, detail: str) -> dict[str, str]:
    return {"name": name, "status": "PASS" if status else "FAIL", "detail": detail}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--duration", type=float, default=60.0, help="soak duration in seconds")
    parser.add_argument("--workers", type=int, default=4, help="parallel TCP clients")
    parser.add_argument("--seed", type=int, default=20260724)
    parser.add_argument("--report", type=Path, help="write machine-readable JSON evidence")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    if args.duration < 1.0 or args.duration > 1800:
        raise SystemExit("--duration must be between 1 and 1800 seconds")
    if args.workers < 1 or args.workers > 16:
        raise SystemExit("--workers must be between 1 and 16")

    started = time.perf_counter()
    state = HubState(4, 4)
    server = RecordingControlServer(("127.0.0.1", 0), state, FaultConfig(quiet=True))
    server_thread = threading.Thread(
        target=server.serve_forever, name="soak-control-server"
    )
    server_thread.start()
    host, port = server.server_address
    stats = SoakStats()
    stop_event = threading.Event()
    udp: Optional[UdpSoak] = None
    worker_threads: list[threading.Thread] = []
    preflight: dict[str, Any] = {}
    final_snapshot_detail = ""
    final_snapshot_error = ""
    setup_error = ""

    try:
        preflight = run_concurrency_preflight(host, port, stats)
        udp = UdpSoak(stop_event)
        udp.start()
        worker_threads = [
            threading.Thread(
                target=worker_loop,
                args=(index, host, port, stop_event, stats, args.seed),
                name=f"soak-control-{index}",
            )
            for index in range(args.workers)
        ]
        for thread in worker_threads:
            thread.start()
        stop_event.wait(args.duration)
    except Exception as error:
        setup_error = f"{type(error).__name__}: {error}"
    finally:
        stop_event.set()
        for thread in worker_threads:
            thread.join(timeout=3.0)
        if udp is not None:
            udp.stop()

    alive_workers = [thread.name for thread in worker_threads if thread.is_alive()]
    if alive_workers:
        stats.add_error(f"Control workers did not stop: {alive_workers}")

    feedback_probe: list[float] = []
    try:
        feedback_probe, snapshot = run_feedback_probe(host, port)
        final_snapshot_detail = validate_snapshot(snapshot)
    except Exception as error:
        final_snapshot_error = f"{type(error).__name__}: {error}"

    server.shutdown()
    server.server_close()
    server_thread.join(timeout=2.0)
    if server_thread.is_alive():
        stats.add_error("Control server did not stop")

    actual_duration = time.perf_counter() - started
    latencies = list(stats.ack_latencies_ms)
    stress_over_200 = sum(1 for latency in latencies if latency > 200)
    stress_over_200_rate = (
        stress_over_200 / len(latencies) if latencies else 1.0
    )
    udp_stats = udp.stats if udp is not None else UdpStats()
    return_total = udp_stats.return_received + udp_stats.return_dropped
    return_loss_rate = (
        udp_stats.return_dropped / return_total if return_total > 0 else 1.0
    )
    capture_acceptance = (
        udp.gateway.received / udp_stats.capture_sent
        if udp is not None and udp_stats.capture_sent > 0
        else 0.0
    )
    corrupt_detection = (
        udp.gateway.invalid / udp_stats.corrupt_sent
        if udp is not None and udp_stats.corrupt_sent > 0
        else 0.0
    )
    handler_errors = list(server.handler_errors)
    checks = [
        check(
            not setup_error,
            "Soak setup and requested duration",
            setup_error or f"{args.duration:.1f} s requested; {actual_duration:.2f} s wall time",
        ),
        check(
            preflight.get("concurrentDuplicateAcks") == 2,
            "Concurrent duplicate replay",
            json.dumps(preflight, separators=(",", ":")),
        ),
        check(
            preflight.get("collisionAccepted") == 1
            and preflight.get("collisionRejected") == 1,
            "Concurrent command-ID collision isolation",
            json.dumps(preflight, separators=(",", ":")),
        ),
        check(
            not stats.worker_errors and not handler_errors,
            "TCP worker and server stability",
            (
                f"{stats.commands} ACKed commands, {stats.reconnects} reconnects, "
                f"{stats.malformed_recoveries} malformed-frame recoveries"
                if not stats.worker_errors and not handler_errors
                else f"workers={stats.worker_errors}; handlers={handler_errors}"
            ),
        ),
        check(
            len(latencies) >= max(100, args.workers * 20)
            and (percentile(latencies, 0.99) or 9999) <= 200
            and (max(latencies) if latencies else 9999) < 1000
            and stress_over_200_rate <= 0.001,
            "High-pressure control latency tail",
            (
                f"{len(latencies)} samples; p95={percentile(latencies, 0.95)} ms; "
                f"p99={percentile(latencies, 0.99)} ms; "
                f"max={round(max(latencies), 2) if latencies else None} ms; "
                f"over200={stress_over_200} ({stress_over_200_rate:.6f})"
            ),
        ),
        check(
            len(feedback_probe) == 200
            and (max(feedback_probe) if feedback_probe else 9999) <= 200,
            "Representative control feedback under 200 ms",
            (
                f"{len(feedback_probe)} samples; "
                f"p95={percentile(feedback_probe, 0.95)} ms; "
                f"max={round(max(feedback_probe), 2) if feedback_probe else None} ms"
            ),
        ),
        check(
            not final_snapshot_error,
            "Authoritative final snapshot",
            final_snapshot_error or final_snapshot_detail,
        ),
        check(
            udp is not None
            and not udp_stats.errors
            and udp.gateway.registrations >= max(1, udp_stats.registration_sent - 1)
            and capture_acceptance >= 0.95
            and corrupt_detection >= 0.90,
            "UDP endpoint registration, capture acceptance, and corrupt-packet rejection",
            (
                f"registrations={udp_stats.registration_sent}/"
                f"{udp.gateway.registrations if udp is not None else 0}, "
                f"sent={udp_stats.capture_sent}, accepted="
                f"{udp.gateway.received if udp is not None else 0}, "
                f"corrupt={udp_stats.corrupt_sent}, rejected="
                f"{udp.gateway.invalid if udp is not None else 0}, "
                f"errors={udp_stats.errors}"
            ),
        ),
        check(
            udp_stats.return_received >= max(100, int(args.duration * 100))
            and udp_stats.return_invalid == 0
            and udp_stats.return_out_of_order == 0
            and return_loss_rate <= 0.01,
            "UDP 5 ms return-stream continuity",
            (
                f"received={udp_stats.return_received}, dropped={udp_stats.return_dropped}, "
                f"outOfOrder={udp_stats.return_out_of_order}, invalid="
                f"{udp_stats.return_invalid}, lossRate={return_loss_rate:.6f}"
            ),
        ),
        check(
            stats.malformed_recoveries > 0
            and stats.duplicate_replays > 0
            and stats.reconnects > 0,
            "Fault-path exercise coverage",
            (
                f"malformed={stats.malformed_recoveries}, "
                f"duplicate={stats.duplicate_replays}, reconnect={stats.reconnects}"
            ),
        ),
    ]
    overall = "PASS" if all(item["status"] == "PASS" for item in checks) else "FAIL"
    report = {
        "schemaVersion": 1,
        "generatedAtUtc": datetime.now(timezone.utc).isoformat(),
        "overall": overall,
        "scope": (
            "Host localhost simulator soak; this is not a HarmonyOS device, "
            "BLE radio, physical Hub, or 30-minute end-to-end audio certification."
        ),
        "environment": {
            "python": sys.version.split()[0],
            "platform": platform.platform(),
            "seed": args.seed,
            "workers": args.workers,
            "transport": "real localhost TCP and UDP sockets",
        },
        "metrics": {
            "requestedDurationSec": args.duration,
            "wallDurationSec": round(actual_duration, 2),
            "commandsAcked": stats.commands,
            "ackSamples": len(latencies),
            "ackMeanMs": round(statistics.fmean(latencies), 2) if latencies else None,
            "ackP95Ms": percentile(latencies, 0.95),
            "ackP99Ms": percentile(latencies, 0.99),
            "ackMaxMs": round(max(latencies), 2) if latencies else None,
            "ackOver200": stress_over_200,
            "ackOver200Rate": round(stress_over_200_rate, 8),
            "ackOutliers": list(stats.latency_outliers),
            "feedbackProbeSamples": len(feedback_probe),
            "feedbackProbeP95Ms": percentile(feedback_probe, 0.95),
            "feedbackProbeMaxMs": (
                round(max(feedback_probe), 2) if feedback_probe else None
            ),
            "meterFramesObserved": stats.meter_frames,
            "reconnects": stats.reconnects,
            "malformedRecoveries": stats.malformed_recoveries,
            "duplicateReplays": stats.duplicate_replays,
            "udpCaptureSent": udp_stats.capture_sent,
            "udpCaptureAccepted": udp.gateway.received if udp is not None else 0,
            "udpRegistrationsSent": udp_stats.registration_sent,
            "udpRegistrationsAccepted": udp.gateway.registrations if udp is not None else 0,
            "udpCorruptSent": udp_stats.corrupt_sent,
            "udpCorruptRejected": udp.gateway.invalid if udp is not None else 0,
            "udpReturnReceived": udp_stats.return_received,
            "udpReturnDropped": udp_stats.return_dropped,
            "udpReturnOutOfOrder": udp_stats.return_out_of_order,
            "udpReturnInvalid": udp_stats.return_invalid,
            "udpReturnLossRate": round(return_loss_rate, 8),
        },
        "preflight": preflight,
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
