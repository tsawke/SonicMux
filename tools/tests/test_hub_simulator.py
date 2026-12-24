import json
import pathlib
import socket
import sys
import threading
import time
import unittest


TOOLS = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))

from hub_simulator import (  # noqa: E402
    FaultConfig,
    HubState,
    Smx1Packet,
    AudioGatewaySimulator,
    CAPTURE_PORT,
    CAPTURE_STREAM_ID,
    ControlServer,
    DEMO_TOKEN,
    MAX_CONTROL_LINE_BYTES,
    PCM_BYTES_PER_PACKET,
    REGISTRATION_STREAM_ID,
    RETURN_REGISTRATION_PAYLOAD,
    RETURN_PORT,
    RETURN_STREAM_ID,
    SMX1_HEADER,
    TONE_PACKET_CYCLE,
    build_test_tone_payloads,
    initial_snapshot,
    token_digest,
    validate_control_envelope,
)


class Smx1PacketTests(unittest.TestCase):
    def test_packet_round_trip(self) -> None:
        source = Smx1Packet(2, 0x01020304, 0x0102030405060708, b"return.v1")
        encoded = source.encode(DEMO_TOKEN)
        decoded = Smx1Packet.decode(encoded, DEMO_TOKEN)
        self.assertEqual(
            encoded.hex(),
            "534d5831010200000102030401020304050607080009"
            "545e6a8389855e03d7f7b9030f7e19a3"
            "72657475726e2e7631",
        )
        self.assertEqual(len(encoded), SMX1_HEADER.size + len(source.payload))
        self.assertEqual(decoded, source)

    def test_wrong_token_is_rejected(self) -> None:
        encoded = Smx1Packet(1, 1, 2, b"pcm").encode(DEMO_TOKEN)
        with self.assertRaisesRegex(ValueError, "token"):
            Smx1Packet.decode(encoded, "different-session")

    def test_precomputed_test_tone_is_phase_continuous_pcm(self) -> None:
        payloads = build_test_tone_payloads()
        self.assertEqual(len(payloads), TONE_PACKET_CYCLE)
        self.assertTrue(all(len(payload) == PCM_BYTES_PER_PACKET for payload in payloads))
        self.assertGreater(len(set(payloads)), 1)

    def test_token_digest_is_stable_and_128_bit(self) -> None:
        self.assertEqual(len(token_digest(DEMO_TOKEN)), 16)
        self.assertEqual(token_digest(DEMO_TOKEN), token_digest(DEMO_TOKEN))


class HubStateTests(unittest.TestCase):
    def test_default_scene_matches_required_three_independent_mixes(self) -> None:
        snapshot = initial_snapshot()
        active = {
            (item["inputId"], item["outputId"])
            for item in snapshot["routes"] if item["enabled"]
        }
        self.assertEqual(active, {
            ("phone-local", "headset-a"),
            ("pc-usb", "headset-a"),
            ("pc-usb", "headset-b"),
            ("phone-remote", "headset-b"),
            ("pc-usb", "phone-speaker"),
        })

    def test_route_mutation_and_scene_restore(self) -> None:
        state = HubState()
        ok, _, _ = state.apply({
            "type": "route.set",
            "payload": {"input": "phone-local", "output": "headset-a", "enabled": False, "gain": 0.4},
        })
        self.assertTrue(ok)
        changed = state._find_route("phone-local", "headset-a")
        self.assertIsNotNone(changed)
        self.assertFalse(changed["enabled"])
        ok, _, events = state.apply({"type": "scene.load", "payload": {"scene": "personal-mux"}})
        self.assertTrue(ok)
        self.assertTrue(state._find_route("phone-local", "headset-a")["enabled"])
        self.assertTrue(any(item["type"] == "state.snapshot" for item in events))

    def test_pcm_packet_size_is_five_ms_stereo_s16(self) -> None:
        self.assertEqual(PCM_BYTES_PER_PACKET, 960)

    def test_dynamic_one_by_one_and_eight_by_eight_manifests(self) -> None:
        minimal = initial_snapshot(1, 1)
        maximal = initial_snapshot(8, 8)
        self.assertEqual(len(minimal["ports"]), 2)
        self.assertEqual(len(minimal["routes"]), 1)
        self.assertEqual(len(maximal["ports"]), 16)
        self.assertEqual(len(maximal["routes"]), 64)
        self.assertEqual(maximal["manifest"]["maxInputs"], 8)
        self.assertEqual(maximal["manifest"]["maxOutputs"], 8)

    def test_output_change_marks_active_scene_custom(self) -> None:
        state = HubState()
        ok, _, _ = state.apply({
            "type": "output.level",
            "payload": {"port": "headset-a", "value": 0.41},
        })
        self.assertTrue(ok)
        self.assertEqual(state.snapshot["selectedSceneId"], "custom")
        self.assertAlmostEqual(state._find_port("headset-a")["level"], 0.41)

    def test_device_identity_is_stable_across_rename_and_reconnect(self) -> None:
        state = HubState()
        output = state._find_port("headset-a")
        stable_id = output["deviceId"]
        display_name = output["deviceName"]

        ok, _, _ = state.apply({
            "type": "port.rename",
            "payload": {"port": "headset-a", "name": "My private monitor"},
        })
        self.assertTrue(ok)
        ok, _, _ = state.apply({
            "type": "device.connect",
            "payload": {"port": "headset-a", "device": stable_id},
        })
        self.assertTrue(ok)
        self.assertEqual(state._find_port("headset-a")["deviceId"], stable_id)
        self.assertEqual(state._find_port("headset-a")["deviceName"], display_name)

        ok, detail, _ = state.apply({
            "type": "device.connect",
            "payload": {"port": "headset-a", "device": display_name},
        })
        self.assertFalse(ok)
        self.assertIn("paired device", detail)

    def test_nearest_pairing_returns_canonical_device_identity(self) -> None:
        state = HubState()
        unpaired = state._find_port("bt-input-b")
        self.assertEqual(unpaired["deviceId"], "")
        ok, _, events = state.apply({
            "type": "device.pair",
            "payload": {"port": "bt-input-b", "device": "nearest"},
        })
        self.assertTrue(ok)
        paired = state._find_port("bt-input-b")
        self.assertEqual(paired["deviceId"], "sim:paired:bt-input-b")
        self.assertEqual(paired["state"], "online")
        self.assertTrue(any(item["type"] == "port.status" for item in events))

    def test_malformed_control_payload_is_rejected(self) -> None:
        with self.assertRaisesRegex(ValueError, "payload"):
            validate_control_envelope({"v": 1, "id": "bad", "type": "state.get", "payload": []})

    def test_overlong_envelope_identifiers_are_rejected(self) -> None:
        with self.assertRaises(ValueError):
            validate_control_envelope({"v": 1, "id": "x" * 129, "type": "state.get", "payload": {}})
        with self.assertRaises(ValueError):
            validate_control_envelope({"v": 1, "id": "ok", "type": "x" * 81, "payload": {}})

    def test_boolean_protocol_versions_are_rejected(self) -> None:
        with self.assertRaisesRegex(ValueError, "version"):
            validate_control_envelope({
                "v": True, "id": "boolean-version", "type": "hello", "payload": {},
            })
        state = HubState()
        ok, detail, events = state.apply({
            "type": "hello",
            "payload": {"app": "test", "transport": "tcp", "protocol": True},
        })
        self.assertFalse(ok)
        self.assertIn("version", detail)
        self.assertEqual(events, [])

    def test_command_payload_types_ranges_and_port_capabilities_are_enforced(self) -> None:
        state = HubState()
        invalid_commands = [
            {"type": "route.set", "payload": {
                "input": "phone-local", "output": "headset-a", "enabled": "false", "gain": 0.4,
            }},
            {"type": "gain.set", "payload": {
                "input": "phone-local", "output": "headset-a", "target": "port", "gain": 0.4,
            }},
            {"type": "output.level", "payload": {"port": "phone-local", "value": 0.4}},
            {"type": "output.level", "payload": {"port": "headset-a", "value": 1.3}},
            {"type": "mute.set", "payload": {"target": "port", "port": "headset-a", "value": "true"}},
            {"type": "device.pair", "payload": {"port": "pc-usb", "device": "Accessory"}},
            {"type": "port.rename", "payload": {"port": "headset-a", "name": "x" * 41}},
        ]
        for command in invalid_commands:
            ok, detail, events = state.apply(command)
            self.assertFalse(ok, command)
            self.assertTrue(detail, command)
            self.assertEqual(events, [], command)

    def test_valid_output_level_and_mute_commands_apply(self) -> None:
        state = HubState()
        ok, _, _ = state.apply({
            "type": "output.level", "payload": {"port": "headset-a", "value": 0.55},
        })
        self.assertTrue(ok)
        ok, _, _ = state.apply({
            "type": "mute.set",
            "payload": {"target": "port", "port": "headset-a", "value": True},
        })
        self.assertTrue(ok)
        output = state._find_port("headset-a")
        self.assertAlmostEqual(output["level"], 0.55)
        self.assertTrue(output["muted"])


class ControlServerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.server = ControlServer(("127.0.0.1", 0), HubState(), FaultConfig(quiet=True))
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=1)

    def test_jsonl_hello_sequence(self) -> None:
        with socket.create_connection(self.server.server_address, timeout=2) as client:
            request = {
                "v": 1,
                "id": "test-hello",
                "type": "hello",
                "payload": {"app": "test", "transport": "tcp", "protocol": 1},
            }
            client.sendall(json.dumps(request).encode() + b"\n")
            stream = client.makefile("rb")
            received = []
            while len(received) < 4:
                message = json.loads(stream.readline().decode())
                received.append(message)
                if message["type"] == "ack":
                    break
            types = {item["type"] for item in received}
            self.assertIn("hello.ok", types)
            self.assertIn("state.snapshot", types)
            ack = next(item for item in received if item["type"] == "ack")
            self.assertEqual(ack["payload"]["replyTo"], "test-hello")
            self.assertTrue(ack["payload"]["ok"])

    def test_rejects_commands_before_connection_handshake(self) -> None:
        with socket.create_connection(self.server.server_address, timeout=2) as client:
            request = {
                "v": 1,
                "id": "pre-handshake-state",
                "type": "state.get",
                "payload": {},
            }
            client.sendall(json.dumps(request).encode() + b"\n")
            stream = client.makefile("rb")
            ack = None
            deadline = time.monotonic() + 2
            while ack is None and time.monotonic() < deadline:
                message = json.loads(stream.readline().decode())
                if message["type"] == "ack" and message["payload"]["replyTo"] == request["id"]:
                    ack = message
            self.assertIsNotNone(ack)
            self.assertFalse(ack["payload"]["ok"])
            self.assertIn("hello", ack["payload"]["detail"])

    def test_duplicate_command_id_replays_without_reapplying(self) -> None:
        request = {
            "v": 1,
            "id": "retry-hello",
            "type": "hello",
            "payload": {"app": "test", "transport": "tcp", "protocol": 1},
        }
        first = self.server.apply_message(request)
        event_counter = self.server.state.event_counter
        second = self.server.apply_message(request)
        self.assertEqual(second, first)
        self.assertEqual(self.server.state.event_counter, event_counter)

        changed = dict(request)
        changed["payload"] = {"app": "different", "transport": "tcp", "protocol": 1}
        ok, detail, events = self.server.apply_message(changed)
        self.assertFalse(ok)
        self.assertIn("reused", detail)
        self.assertEqual(events, [])

    def test_concurrent_duplicate_command_is_applied_once(self) -> None:
        class CountingState(HubState):
            def __init__(self) -> None:
                super().__init__()
                self.apply_count = 0
                self.count_lock = threading.Lock()

            def apply(self, message):
                with self.count_lock:
                    self.apply_count += 1
                time.sleep(0.02)
                return super().apply(message)

        state = CountingState()
        self.server.state = state
        request = {
            "v": 1,
            "id": "concurrent-retry",
            "type": "route.set",
            "payload": {
                "input": "phone-local",
                "output": "headset-a",
                "enabled": True,
                "gain": 0.67,
            },
        }
        barrier = threading.Barrier(8)
        results = [None] * 8

        def invoke(index: int) -> None:
            barrier.wait(timeout=1)
            results[index] = self.server.apply_message(request)

        threads = [threading.Thread(target=invoke, args=(index,)) for index in range(8)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=2)

        self.assertFalse(any(thread.is_alive() for thread in threads))
        self.assertEqual(state.apply_count, 1)
        self.assertTrue(all(result == results[0] for result in results))
        self.assertTrue(results[0][0])

    def test_concurrent_command_id_collision_accepts_exactly_one_content(self) -> None:
        requests = [
            {
                "v": 1,
                "id": "concurrent-collision",
                "type": "route.set",
                "payload": {
                    "input": "phone-local",
                    "output": "headset-b",
                    "enabled": enabled,
                    "gain": 0.58,
                },
            }
            for enabled in (True, False)
        ]
        barrier = threading.Barrier(2)
        results = [None, None]

        def invoke(index: int) -> None:
            barrier.wait(timeout=1)
            results[index] = self.server.apply_message(requests[index])

        threads = [threading.Thread(target=invoke, args=(index,)) for index in range(2)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=2)

        self.assertFalse(any(thread.is_alive() for thread in threads))
        accepted = [index for index, result in enumerate(results) if result[0]]
        rejected = [index for index, result in enumerate(results) if not result[0]]
        self.assertEqual(len(accepted), 1)
        self.assertEqual(len(rejected), 1)
        self.assertIn("reused", results[rejected[0]][1])
        route = self.server.state._find_route("phone-local", "headset-b")
        self.assertEqual(route["enabled"], requests[accepted[0]]["payload"]["enabled"])

    def test_fragmented_and_coalesced_tcp_jsonl_frames(self) -> None:
        hello = {
            "v": 1,
            "id": "fragmented-hello",
            "type": "hello",
            "payload": {"app": "test", "transport": "tcp", "protocol": 1},
        }
        state_get = {"v": 1, "id": "coalesced-state", "type": "state.get", "payload": {}}
        smuggled = {
            "v": 1,
            "id": "must-not-run",
            "type": "route.set",
            "payload": {
                "input": "phone-local",
                "output": "headset-a",
                "enabled": False,
                "gain": 0.9,
            },
        }
        encoded = json.dumps(hello).encode("utf-8") + b"\n" + json.dumps(state_get).encode("utf-8") + b"\n"
        with socket.create_connection(self.server.server_address, timeout=2) as client:
            client.sendall(
                b"x" * (MAX_CONTROL_LINE_BYTES + 1)
                + json.dumps(smuggled).encode("utf-8")
                + b"\n"
            )
            split = len(encoded) // 3
            client.sendall(encoded[:split])
            client.sendall(encoded[split:split * 2])
            client.sendall(encoded[split * 2:])
            stream = client.makefile("rb")
            acknowledged: set[str] = set()
            deadline = time.monotonic() + 2
            while len(acknowledged) < 2 and time.monotonic() < deadline:
                message = json.loads(stream.readline().decode())
                if message["type"] == "ack":
                    acknowledged.add(message["payload"]["replyTo"])
            self.assertEqual(acknowledged, {"fragmented-hello", "coalesced-state"})
            route = self.server.state._find_route("phone-local", "headset-a")
            self.assertTrue(route["enabled"])

    def test_accepts_exact_limit_and_discards_larger_jsonl_line(self) -> None:
        exact = {
            "v": 1,
            "id": "exact-limit-hello",
            "type": "hello",
            "payload": {"app": "test", "transport": "tcp", "protocol": 1},
        }
        encoded = json.dumps(exact).encode("utf-8")
        exact_line = encoded + b" " * (MAX_CONTROL_LINE_BYTES - len(encoded)) + b"\n"
        oversized = encoded + b" " * (MAX_CONTROL_LINE_BYTES + 1 - len(encoded)) + b"\n"
        valid_after = dict(exact)
        valid_after["id"] = "after-oversized-hello"
        with socket.create_connection(self.server.server_address, timeout=2) as client:
            client.sendall(exact_line)
            stream = client.makefile("rb")
            acknowledged: set[str] = set()
            deadline = time.monotonic() + 2
            while exact["id"] not in acknowledged and time.monotonic() < deadline:
                message = json.loads(stream.readline().decode())
                if message["type"] == "ack":
                    acknowledged.add(message["payload"]["replyTo"])
            self.assertIn(exact["id"], acknowledged)

            client.sendall(oversized)
            client.sendall(json.dumps(valid_after).encode("utf-8") + b"\n")
            saw_oversized_error = False
            deadline = time.monotonic() + 2
            while valid_after["id"] not in acknowledged and time.monotonic() < deadline:
                message = json.loads(stream.readline().decode())
                if message["type"] == "error" and "exceeds" in message["payload"]["message"]:
                    saw_oversized_error = True
                if message["type"] == "ack":
                    acknowledged.add(message["payload"]["replyTo"])
            self.assertTrue(saw_oversized_error)
            self.assertIn(valid_after["id"], acknowledged)


class AudioGatewaySimulatorTests(unittest.TestCase):
    def test_real_udp_capture_and_return_loop(self) -> None:
        receiver = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        receiver.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        receiver.bind(("127.0.0.1", RETURN_PORT))
        receiver.settimeout(2)
        gateway = AudioGatewaySimulator("127.0.0.1", "127.0.0.1", DEMO_TOKEN, True)
        sender = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            gateway.start()
            invalid_capture = Smx1Packet(
                CAPTURE_STREAM_ID, 2, 123456788, b"short"
            ).encode(DEMO_TOKEN)
            sender.sendto(invalid_capture, ("127.0.0.1", CAPTURE_PORT))
            capture = Smx1Packet(
                CAPTURE_STREAM_ID, 3, 123456789, bytes(PCM_BYTES_PER_PACKET)
            ).encode(DEMO_TOKEN)
            sender.sendto(capture, ("127.0.0.1", CAPTURE_PORT))
            returned, _ = receiver.recvfrom(2048)
            decoded = Smx1Packet.decode(returned, DEMO_TOKEN)
            deadline = time.monotonic() + 1
            while gateway.received < 1 and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertEqual(gateway.received, 1)
            self.assertGreaterEqual(gateway.invalid, 1)
            self.assertEqual(decoded.stream_id, RETURN_STREAM_ID)
            self.assertEqual(len(decoded.payload), PCM_BYTES_PER_PACKET)
            self.assertGreaterEqual(gateway.sent, 1)
        finally:
            gateway.stop()
            sender.close()
            receiver.close()

    def test_return_registration_learns_bound_phone_endpoint(self) -> None:
        receiver = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        receiver.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        receiver.bind(("127.0.0.1", RETURN_PORT))
        receiver.settimeout(1.5)
        gateway = AudioGatewaySimulator("127.0.0.1", None, DEMO_TOKEN, True)
        gateway.start()
        try:
            registration = Smx1Packet(
                REGISTRATION_STREAM_ID,
                1,
                time.time_ns(),
                RETURN_REGISTRATION_PAYLOAD,
            ).encode(DEMO_TOKEN)
            receiver.sendto(registration, ("127.0.0.1", CAPTURE_PORT))
            returned, source = receiver.recvfrom(4096)
            decoded = Smx1Packet.decode(returned, DEMO_TOKEN)
            self.assertEqual(decoded.stream_id, RETURN_STREAM_ID)
            self.assertEqual(len(decoded.payload), PCM_BYTES_PER_PACKET)
            self.assertEqual(source[0], "127.0.0.1")
            self.assertEqual(gateway.registrations, 1)
            self.assertEqual(gateway.last_phone_endpoint, ("127.0.0.1", RETURN_PORT))
        finally:
            gateway.stop()
            receiver.close()


if __name__ == "__main__":
    unittest.main()
