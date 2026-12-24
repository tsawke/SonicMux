# SonicMux Project Summary

## One-Line Definition

SonicMux is a portable Bluetooth Audio Matrix Hub that lets users route and mix multiple Bluetooth, USB, and analog audio sources into independent output buses.

## Core Value

The product opportunity is not generic mixing. The value is combining multi-device Bluetooth management with a visible matrix router:

- Manage multiple phones, laptops, earbuds, speakers, and wired sources from one place.
- Route each input to different output buses with different levels.
- Provide scene presets for desk work, streaming, calls, and shared listening.
- Support mix-minus behavior for calls and remote interviews.
- Prepare for Auracast as a shared broadcast output.

## Software Feasibility Result

The included Web prototype proves the control concept:

- 4 by 4 matrix routing is interactive and understandable.
- Virtual audio sources can be mixed, muted, delayed, and metered.
- Output buses can be auditioned through the browser.
- Scenes can be loaded and saved.
- USB CDC JSONL can bridge the app to future hardware.

The prototype deliberately avoids pretending that the browser can become the final multi-Bluetooth audio engine. That work belongs in SonicMux hardware.

## V1 Product Recommendation

Keep the first version focused:

- 2 Bluetooth inputs.
- 1 Bluetooth output.
- Optional Auracast broadcast output.
- 1 USB-C UAC2 interface.
- 2 stereo 3.5 mm inputs.
- Headphone and line outputs.
- 4 stereo input by 4 stereo bus matrix.
- Hardware panel plus Web/Desktop app.

## Highest Risks

- Multi-Bluetooth stability.
- Latency and clock drift.
- Device compatibility across phones, laptops, earbuds, and speakers.
- RF coexistence inside a small enclosure.
- Bluetooth SIG, FCC/CE/RED, codec, and trademark requirements.
- UI complexity if users only need presets rather than full matrix freedom.

## Recommended Next Steps

1. Validate the Web prototype with target users and refine scenes.
2. Build a USB CDC firmware stub that speaks the JSONL protocol.
3. Connect the UI to a development board and confirm route/status round trips.
4. Prototype audio on PC/Linux or embedded Linux using USB audio devices and Bluetooth modules.
5. Move the proven control model into the first hardware/DSP engineering sample.
