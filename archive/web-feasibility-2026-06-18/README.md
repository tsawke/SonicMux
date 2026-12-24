# SonicMux

SonicMux is a feasibility prototype for a Bluetooth Audio Matrix Hub. The current repository contains a static Web control surface and engineering documents for validating the software path before hardware is available.

## Run

```powershell
cd archive/web-feasibility-2026-06-18/app
python -m http.server 8000 --bind 127.0.0.1
```

Open `http://127.0.0.1:8000`.

Use a Chromium-based browser for the Web Serial hardware path. The simulation path works without hardware.

## Contents

- `app/` - static Web prototype with Web Audio simulation and Web Serial control.
- `docs/software-feasibility.md` - what the prototype proves and where browser limits begin.
- `docs/hardware-design.md` - V1 hardware architecture and module recommendations.
- `docs/runbook-and-tests.md` - local runbook, protocol checks, and acceptance tests.
- `docs/project-summary.md` - concise project summary and report-ready talking points.

## Hardware Boundary

The Web app is the control surface. Real multi-Bluetooth audio capture and mixing should happen in SonicMux hardware/DSP. The USB serial channel carries JSONL control and status only; it does not carry PCM audio.
