# SonicMux Software Feasibility

## Conclusion

The SonicMux software path is feasible if the product is defined as a hardware-first audio matrix hub with a Web/Desktop control surface. The browser can validate the matrix UI, route editing, scene logic, telemetry, and command protocol. It should not be treated as the final multi-Bluetooth audio engine.

## What This Prototype Proves

- A 4 input by 4 output matrix is understandable and operable as a first-screen control surface.
- Per-route gain, input mute, output level, input delay, output audition, and scene switching can be represented cleanly.
- Web Audio can simulate independent sources and route them through a modular gain/delay graph.
- Web Serial can provide a realistic hardware control bridge over USB CDC using newline-delimited JSON.
- Hardware telemetry can update meters, port state, codec labels, and connection quality without changing the UI architecture.

## What This Prototype Does Not Claim

- Browsers do not expose Classic Bluetooth A2DP/HFP audio streams as independent programmable inputs.
- Web Bluetooth is useful for BLE/GATT device control, not for receiving arbitrary phone/headphone audio.
- Browser audio output selection is limited by permissions and browser support.
- Real Bluetooth latency, codec behavior, packet loss, clock drift, ASRC, and RF coexistence must be validated on hardware.

## Recommended Product Split

- Hardware/DSP owns PCM capture, matrix mixing, delay compensation, ASRC, limiter, output encoding, and Bluetooth roles.
- Web/Desktop app owns routing, scene editing, pairing/status display, firmware settings, test tones, and monitoring.
- USB CDC JSONL is the V1 control path because it is easy to implement in firmware and works from Chromium via Web Serial.

## Browser API Fit

- Web Audio API: suitable for simulation, gain/delay routing, bus metering, and audition output.
- Web Serial API: suitable for USB CDC control and telemetry.
- Audio output selection: useful when available, but must degrade to the system default output.
- Web Bluetooth API: optional future control channel for BLE settings; not the V1 audio path.

## Feasibility Verdict

The software is feasible as a control and validation layer. The main product risk remains hardware-side: stable multi-Bluetooth resources, latency management, codec compatibility, RF coexistence, and certification.
