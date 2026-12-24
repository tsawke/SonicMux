# SonicMux Hardware Design Recommendation

## V1 Target

Build the first hardware version as a controlled, finite-port Bluetooth Audio Matrix Hub:

| Area | V1 Recommendation |
| --- | --- |
| Bluetooth input | 2 Classic A2DP Sink ports |
| Bluetooth output | 1 Classic A2DP Source port |
| Broadcast | Optional LE Audio/Auracast TX mix |
| USB | 1 USB-C UAC2 device, at least 4-in/4-out |
| Analog input | 2 stereo 3.5 mm line inputs |
| Analog output | 1 headphone output plus 1 line output |
| Matrix | 4 stereo inputs by 4 stereo output buses |
| DSP | 48 kHz, 24-bit I/O, 32-bit internal processing |
| Control | USB CDC JSONL, hardware buttons, encoder/OLED, later BLE/Wi-Fi app |

## Audio Architecture

Every physical input should become a synchronized PCM stream before entering the matrix:

```text
BT Modules / USB / ADC
        |
        v
Input buffers + ASRC / adaptive resampling
        |
        v
4x4 DSP matrix: route, gain, mute, delay, limiter, mix-minus
        |
        v
DAC / USB capture / BT encoder / Auracast transmitter
```

## Bluetooth Strategy

- Use one Bluetooth audio resource per simultaneous Classic Bluetooth stream in V1.
- Prefer proven modules for the first engineering sample instead of a single highly integrated multi-role Bluetooth SoC.
- Treat Auracast as a broadcast output for one shared mix, not as a replacement for multiple independent Classic outputs.
- Display each port as a product-level object: role, paired device, codec, RSSI/quality, buffer health, and reconnect state.

## Timing and Delay

V1 firmware should include:

- Per-input jitter buffer.
- Adaptive resampling or ASRC for Bluetooth/USB/ADC clock domains.
- Input delay compensation with user-facing low-latency and sync modes.
- Buffer health telemetry exposed to the app as `Stable`, `Syncing`, or `Weak`.

## Mix-Minus

Communication routes need mix-minus presets. Example:

```text
Return to Phone A = Line In + USB PC + BT Phone B
USB Capture = Line In + USB PC + BT Phone A + BT Phone B
```

Do not send a caller's own decoded audio back to the same caller.

## RF and Layout

- Keep Bluetooth antennas physically separated.
- Reserve antenna windows in the enclosure from the start.
- Keep USB 3.0, DC/DC power, displays, and dense digital traces away from RF sections where practical.
- Test with phones, laptops, earbuds, speakers, and crowded 2.4 GHz environments before freezing industrial design.

## Recommended V1 Control Transport

Use USB CDC serial at 115200 baud for the engineering prototype. The Web app sends JSONL control commands and receives JSONL status. This keeps firmware simple and lets the same UI run in a browser or future desktop wrapper.
