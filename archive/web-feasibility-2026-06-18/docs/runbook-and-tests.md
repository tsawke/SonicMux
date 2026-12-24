# SonicMux Runbook and Test Plan

## Local Run

```powershell
cd archive/web-feasibility-2026-06-18/app
python -m http.server 8000 --bind 127.0.0.1
```

Open:

```text
http://127.0.0.1:8000
```

Use Chrome or Edge for Web Serial. Start audio from the `Audio` button before listening to simulation output.

## Simulation Acceptance Tests

1. Open the app and confirm the Inputs, 4 by 4 Matrix, Outputs, Scenes, Telemetry, and Hardware Log areas render.
2. Click `Audio`; the input and output meters should move.
3. Change the `Listen` bus between Monitor, BT Out, USB Capture, and Line/Auracast; the audible simulated mix should follow the selected bus.
4. Toggle a matrix cell on and off; the wire map and output meter should update.
5. Move a route gain slider; the corresponding output meter should change.
6. Mute an input; all routes from that source should fall silent.
7. Mute an output; that bus meter and audition output should drop.
8. Adjust input delay; the graph should keep running without clicks or UI freezes.
9. Load `Desk`, `Stream`, `Call`, and `Broadcast`; each scene should restore a distinct route pattern.
10. Save a custom scene, refresh the page, and confirm `Custom` remains available.

## Hardware Mode Tests

1. Switch to `Hardware`.
2. Click `Serial` in Chrome or Edge and select a USB CDC device.
3. Confirm the app sends:

```json
{"type":"hello","app":"sonicmux-web","version":1}
```

4. Toggle one route and confirm a `route.set` line is transmitted.
5. Move input gain and output level controls and confirm `gain.set` and `output.level` lines are transmitted.
6. Send sample firmware responses and confirm UI updates:

```json
{"type":"hello.ok","device":"SonicMux EVT","version":"0.1.0"}
{"type":"meter","inputs":{"bt-phone-a":0.45},"outputs":{"monitor":0.38}}
{"type":"port.status","ports":[{"id":"bt-phone-a","name":"BT Phone A","role":"Input","status":"Stable","codec":"AAC"}]}
```

## JSONL Control Protocol

Each message is UTF-8 JSON followed by `\n`.

### Browser to Hardware

```json
{"type":"hello","app":"sonicmux-web","version":1}
{"type":"route.set","input":"bt-phone-a","output":"monitor","enabled":true,"gain":0.72}
{"type":"gain.set","target":"input","id":"bt-phone-a","value":0.82}
{"type":"gain.set","target":"route","input":"bt-phone-a","output":"monitor","value":0.72}
{"type":"mute.set","target":"output","id":"monitor","value":false}
{"type":"output.level","output":"monitor","value":0.78}
{"type":"scene.load","scene":"Stream"}
{"type":"scene.save","scene":"Custom","routes":[["bt-phone-a","monitor",1,0.72]]}
```

### Hardware to Browser

```json
{"type":"hello.ok","device":"SonicMux EVT","version":"0.1.0"}
{"type":"state","routes":[{"input":"bt-phone-a","output":"monitor","enabled":true,"gain":0.72}]}
{"type":"meter","inputs":{"bt-phone-a":0.45},"outputs":{"monitor":0.38}}
{"type":"port.status","ports":[{"id":"bt-phone-a","name":"BT Phone A","role":"Input","status":"Stable","codec":"AAC"}]}
{"type":"error","message":"Invalid route"}
```

## Documentation Acceptance

- `software-feasibility.md` explains the browser and hardware boundary.
- `hardware-design.md` gives the V1 hardware architecture.
- `project-summary.md` can be used directly for a short report or presentation script.
- This file is the runbook for local software and hardware-control validation.
