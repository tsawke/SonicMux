const inputs = [
  {
    id: "bt-phone-a",
    name: "BT Phone A",
    role: "Classic A2DP Sink",
    codec: "AAC",
    color: "#2bd6b4",
    gain: 0.82,
    delayMs: 35,
    muted: false,
    source: { type: "sawtooth", frequency: 196 },
  },
  {
    id: "bt-phone-b",
    name: "BT Phone B",
    role: "Classic A2DP Sink",
    codec: "SBC",
    color: "#ff6b5f",
    gain: 0.72,
    delayMs: 48,
    muted: false,
    source: { type: "triangle", frequency: 247 },
  },
  {
    id: "usb-pc",
    name: "USB PC",
    role: "UAC2 Playback",
    codec: "PCM 48k",
    color: "#6db8ff",
    gain: 0.78,
    delayMs: 4,
    muted: false,
    source: { type: "square", frequency: 123 },
  },
  {
    id: "line-in",
    name: "Line In",
    role: "3.5 mm Stereo",
    codec: "ADC 24-bit",
    color: "#f5bd4f",
    gain: 0.62,
    delayMs: 1,
    muted: false,
    source: { type: "noise" },
  },
];

const outputs = [
  {
    id: "monitor",
    name: "Monitor",
    target: "Headphone / Speakers",
    color: "#f5bd4f",
    level: 0.78,
    muted: false,
  },
  {
    id: "bt-out",
    name: "BT Out",
    target: "A2DP Source",
    color: "#a98bff",
    level: 0.72,
    muted: false,
  },
  {
    id: "usb-capture",
    name: "USB Capture",
    target: "UAC2 Record",
    color: "#6db8ff",
    level: 0.7,
    muted: false,
  },
  {
    id: "line-auracast",
    name: "Line/Auracast",
    target: "Line Out / Broadcast",
    color: "#7fd671",
    level: 0.74,
    muted: false,
  },
];

const scenePresets = {
  Desk: {
    label: "Daily desk",
    routes: [
      ["bt-phone-a", "monitor", 1, 0.72],
      ["bt-phone-b", "monitor", 0, 0.62],
      ["usb-pc", "monitor", 1, 0.82],
      ["line-in", "monitor", 1, 0.68],
      ["bt-phone-a", "bt-out", 0, 0.6],
      ["usb-pc", "bt-out", 1, 0.72],
      ["bt-phone-a", "usb-capture", 0, 0.55],
      ["bt-phone-b", "usb-capture", 0, 0.55],
      ["usb-pc", "usb-capture", 1, 0.7],
      ["line-in", "line-auracast", 1, 0.7],
      ["usb-pc", "line-auracast", 1, 0.65],
    ],
  },
  Stream: {
    label: "Game + live",
    routes: [
      ["bt-phone-a", "monitor", 1, 0.62],
      ["bt-phone-b", "monitor", 1, 0.56],
      ["usb-pc", "monitor", 1, 0.86],
      ["line-in", "monitor", 1, 0.72],
      ["bt-phone-a", "usb-capture", 1, 0.58],
      ["bt-phone-b", "usb-capture", 1, 0.58],
      ["usb-pc", "usb-capture", 1, 0.82],
      ["line-in", "usb-capture", 1, 0.72],
      ["usb-pc", "bt-out", 1, 0.6],
      ["line-in", "bt-out", 1, 0.58],
    ],
  },
  Call: {
    label: "Mix-minus",
    routes: [
      ["bt-phone-a", "monitor", 1, 0.72],
      ["bt-phone-b", "monitor", 1, 0.72],
      ["usb-pc", "monitor", 1, 0.62],
      ["line-in", "monitor", 1, 0.84],
      ["bt-phone-a", "usb-capture", 0, 0.5],
      ["bt-phone-b", "usb-capture", 1, 0.6],
      ["usb-pc", "usb-capture", 1, 0.58],
      ["line-in", "usb-capture", 1, 0.82],
      ["bt-phone-b", "bt-out", 0, 0.5],
      ["usb-pc", "bt-out", 1, 0.58],
      ["line-in", "bt-out", 1, 0.82],
    ],
  },
  Broadcast: {
    label: "Shared mix",
    routes: [
      ["bt-phone-a", "monitor", 1, 0.62],
      ["bt-phone-b", "monitor", 1, 0.62],
      ["usb-pc", "monitor", 1, 0.76],
      ["line-in", "monitor", 1, 0.72],
      ["bt-phone-a", "line-auracast", 1, 0.66],
      ["bt-phone-b", "line-auracast", 1, 0.66],
      ["usb-pc", "line-auracast", 1, 0.78],
      ["line-in", "line-auracast", 1, 0.74],
      ["bt-phone-a", "usb-capture", 1, 0.56],
      ["bt-phone-b", "usb-capture", 1, 0.56],
      ["usb-pc", "usb-capture", 1, 0.68],
      ["line-in", "usb-capture", 1, 0.68],
    ],
  },
};

const state = {
  mode: "simulation",
  currentScene: "Desk",
  auditionOutput: "monitor",
  selectedRoute: { inputId: "bt-phone-a", outputId: "monitor" },
  routes: {},
  audio: null,
  meters: {
    inputs: Object.fromEntries(inputs.map((input) => [input.id, 0])),
    outputs: Object.fromEntries(outputs.map((output) => [output.id, 0])),
  },
  hardwareMeters: {
    inputs: {},
    outputs: {},
  },
  serial: {
    port: null,
    reader: null,
    writer: null,
    connected: false,
    buffer: "",
  },
  logLines: [],
};

const dom = {};
const encoder = new TextEncoder();
const decoder = new TextDecoder();

document.addEventListener("DOMContentLoaded", init);
window.addEventListener("resize", debounce(updateWires, 80));

function init() {
  cacheDom();
  initializeRoutes();
  loadSavedScene();
  renderAll();
  attachEvents();
  logLine("SYS", "SonicMux UI ready");
}

function cacheDom() {
  dom.inputList = document.getElementById("inputList");
  dom.outputList = document.getElementById("outputList");
  dom.matrixGrid = document.getElementById("matrixGrid");
  dom.flowInputs = document.getElementById("flowInputs");
  dom.flowOutputs = document.getElementById("flowOutputs");
  dom.wireSvg = document.getElementById("wireSvg");
  dom.sceneList = document.getElementById("sceneList");
  dom.healthGrid = document.getElementById("healthGrid");
  dom.serialLog = document.getElementById("serialLog");
  dom.audioStatus = document.getElementById("audioStatus");
  dom.hardwareStatus = document.getElementById("hardwareStatus");
  dom.auditionSelect = document.getElementById("auditionSelect");
  dom.selectedRouteName = document.getElementById("selectedRouteName");
  dom.selectedRouteGain = document.getElementById("selectedRouteGain");
  dom.selectedRouteGainValue = document.getElementById("selectedRouteGainValue");
  dom.startAudioBtn = document.getElementById("startAudioBtn");
  dom.selectOutputBtn = document.getElementById("selectOutputBtn");
  dom.connectSerialBtn = document.getElementById("connectSerialBtn");
  dom.sendHelloBtn = document.getElementById("sendHelloBtn");
  dom.saveSceneBtn = document.getElementById("saveSceneBtn");
  dom.clearLogBtn = document.getElementById("clearLogBtn");
}

function initializeRoutes() {
  inputs.forEach((input) => {
    state.routes[input.id] = {};
    outputs.forEach((output) => {
      state.routes[input.id][output.id] = { enabled: false, gain: 0.7 };
    });
  });
  applyScene(scenePresets.Desk, false);
}

function attachEvents() {
  document.querySelectorAll(".mode-button").forEach((button) => {
    button.addEventListener("click", () => setMode(button.dataset.mode));
  });
  dom.startAudioBtn.addEventListener("click", startAudioEngine);
  dom.selectOutputBtn.addEventListener("click", selectAudioOutput);
  dom.connectSerialBtn.addEventListener("click", toggleSerialConnection);
  dom.sendHelloBtn.addEventListener("click", () => sendHardware("hello", { app: "sonicmux-web", version: 1 }));
  dom.saveSceneBtn.addEventListener("click", saveCurrentScene);
  dom.clearLogBtn.addEventListener("click", () => {
    state.logLines = [];
    renderLog();
  });
  dom.auditionSelect.addEventListener("change", (event) => {
    state.auditionOutput = event.target.value;
    updateAudioGraph();
    renderOutputs();
    updateWires();
  });
  dom.selectedRouteGain.addEventListener("input", (event) => {
    const { inputId, outputId } = state.selectedRoute;
    state.routes[inputId][outputId].gain = Number(event.target.value);
    sendHardware("gain.set", {
      target: "route",
      input: inputId,
      output: outputId,
      value: state.routes[inputId][outputId].gain,
    });
    updateAudioGraph();
    renderMatrix();
    renderInspector();
    updateWires();
  });
}

function renderAll() {
  renderInputs();
  renderOutputs();
  renderAuditionSelect();
  renderFlowLabels();
  renderMatrix();
  renderInspector();
  renderScenes();
  renderHealth();
  renderStatus();
  renderLog();
  requestAnimationFrame(updateWires);
}

function renderInputs() {
  dom.inputList.replaceChildren(
    ...inputs.map((input) => {
      const card = document.createElement("article");
      card.className = "port-card";
      card.innerHTML = `
        <div class="port-card-header">
          <span class="color-dot" style="background:${input.color}; color:${input.color}"></span>
          <div>
            <h3 class="port-name">${input.name}</h3>
            <p class="port-meta">${input.role} / ${input.codec}</p>
          </div>
          <button class="mute-button ${input.muted ? "is-muted" : ""}" type="button" title="Mute ${input.name}" data-input-mute="${input.id}">
            ${input.muted ? "M" : "On"}
          </button>
        </div>
        <div class="port-controls">
          <label class="slider-field">
            <span>Gain</span>
            <input type="range" min="0" max="1.4" step="0.01" value="${input.gain}" data-input-gain="${input.id}">
            <output>${formatGain(input.gain)}</output>
          </label>
          <label class="slider-field">
            <span>Delay</span>
            <input type="range" min="0" max="180" step="1" value="${input.delayMs}" data-input-delay="${input.id}">
            <output>${input.delayMs} ms</output>
          </label>
          <div class="meter" style="color:${input.color}"><span data-input-meter="${input.id}"></span></div>
        </div>
      `;
      return card;
    }),
  );

  dom.inputList.querySelectorAll("[data-input-mute]").forEach((button) => {
    button.addEventListener("click", () => {
      const input = getInput(button.dataset.inputMute);
      input.muted = !input.muted;
      sendHardware("mute.set", { target: "input", id: input.id, value: input.muted });
      updateAudioGraph();
      renderInputs();
    });
  });

  dom.inputList.querySelectorAll("[data-input-gain]").forEach((range) => {
    range.addEventListener("input", () => {
      const input = getInput(range.dataset.inputGain);
      input.gain = Number(range.value);
      range.nextElementSibling.textContent = formatGain(input.gain);
      sendHardware("gain.set", { target: "input", id: input.id, value: input.gain });
      updateAudioGraph();
    });
  });

  dom.inputList.querySelectorAll("[data-input-delay]").forEach((range) => {
    range.addEventListener("input", () => {
      const input = getInput(range.dataset.inputDelay);
      input.delayMs = Number(range.value);
      range.nextElementSibling.textContent = `${input.delayMs} ms`;
      sendHardware("gain.set", { target: "input.delay", id: input.id, value: input.delayMs });
      updateAudioGraph();
    });
  });
}

function renderOutputs() {
  dom.outputList.replaceChildren(
    ...outputs.map((output) => {
      const isAuditioned = output.id === state.auditionOutput;
      const card = document.createElement("article");
      card.className = "port-card";
      card.innerHTML = `
        <div class="port-card-header">
          <span class="color-dot" style="background:${output.color}; color:${output.color}"></span>
          <div>
            <h3 class="port-name">${output.name}</h3>
            <p class="port-meta">${output.target}${isAuditioned ? " / Listen" : ""}</p>
          </div>
          <button class="mute-button ${output.muted ? "is-muted" : ""}" type="button" title="Mute ${output.name}" data-output-mute="${output.id}">
            ${output.muted ? "M" : "On"}
          </button>
        </div>
        <div class="port-controls">
          <label class="slider-field">
            <span>Level</span>
            <input type="range" min="0" max="1.4" step="0.01" value="${output.level}" data-output-level="${output.id}">
            <output>${formatGain(output.level)}</output>
          </label>
          <div class="meter" style="color:${output.color}"><span data-output-meter="${output.id}"></span></div>
        </div>
      `;
      return card;
    }),
  );

  dom.outputList.querySelectorAll("[data-output-mute]").forEach((button) => {
    button.addEventListener("click", () => {
      const output = getOutput(button.dataset.outputMute);
      output.muted = !output.muted;
      sendHardware("mute.set", { target: "output", id: output.id, value: output.muted });
      updateAudioGraph();
      renderOutputs();
    });
  });

  dom.outputList.querySelectorAll("[data-output-level]").forEach((range) => {
    range.addEventListener("input", () => {
      const output = getOutput(range.dataset.outputLevel);
      output.level = Number(range.value);
      range.nextElementSibling.textContent = formatGain(output.level);
      sendHardware("output.level", { output: output.id, value: output.level });
      updateAudioGraph();
    });
  });
}

function renderAuditionSelect() {
  dom.auditionSelect.replaceChildren(
    ...outputs.map((output) => {
      const option = document.createElement("option");
      option.value = output.id;
      option.textContent = output.name;
      option.selected = output.id === state.auditionOutput;
      return option;
    }),
  );
}

function renderFlowLabels() {
  dom.flowInputs.replaceChildren(
    ...inputs.map((input) => {
      const label = document.createElement("div");
      label.className = "flow-label";
      label.dataset.flowInput = input.id;
      label.innerHTML = `<span class="color-dot" style="height:18px;width:8px;background:${input.color}"></span><span>${input.name}</span>`;
      return label;
    }),
  );
  dom.flowOutputs.replaceChildren(
    ...outputs.map((output) => {
      const label = document.createElement("div");
      label.className = "flow-label";
      label.dataset.flowOutput = output.id;
      label.innerHTML = `<span>${output.name}</span><span class="color-dot" style="height:18px;width:8px;background:${output.color}"></span>`;
      return label;
    }),
  );
}

function renderMatrix() {
  const cells = [];
  cells.push(makeMatrixLabel(""));
  outputs.forEach((output) => cells.push(makeMatrixLabel(output.name)));

  inputs.forEach((input) => {
    cells.push(makeMatrixLabel(input.name, "row-label"));
    outputs.forEach((output) => {
      const route = state.routes[input.id][output.id];
      const selected = state.selectedRoute.inputId === input.id && state.selectedRoute.outputId === output.id;
      const cell = document.createElement("div");
      cell.className = "matrix-cell";
      cell.style.color = input.color;
      cell.innerHTML = `
        <button class="route-button ${route.enabled ? "is-on" : ""} ${selected ? "is-selected" : ""}" type="button" data-route-toggle="${input.id}:${output.id}">
          <span>${route.enabled ? "ON" : "OFF"}</span>
          <span>${formatGain(route.gain)}</span>
        </button>
        <input class="route-gain" type="range" min="0" max="1.4" step="0.01" value="${route.gain}" data-route-gain="${input.id}:${output.id}" aria-label="${input.name} to ${output.name} gain">
      `;
      cells.push(cell);
    });
  });

  dom.matrixGrid.replaceChildren(...cells);

  dom.matrixGrid.querySelectorAll("[data-route-toggle]").forEach((button) => {
    button.addEventListener("click", () => {
      const [inputId, outputId] = button.dataset.routeToggle.split(":");
      state.selectedRoute = { inputId, outputId };
      const route = state.routes[inputId][outputId];
      route.enabled = !route.enabled;
      sendHardware("route.set", { input: inputId, output: outputId, enabled: route.enabled, gain: route.gain });
      updateAudioGraph();
      renderMatrix();
      renderInspector();
      updateWires();
    });
  });

  dom.matrixGrid.querySelectorAll("[data-route-gain]").forEach((range) => {
    range.addEventListener("input", () => {
      const [inputId, outputId] = range.dataset.routeGain.split(":");
      state.selectedRoute = { inputId, outputId };
      const route = state.routes[inputId][outputId];
      route.gain = Number(range.value);
      sendHardware("gain.set", { target: "route", input: inputId, output: outputId, value: route.gain });
      updateAudioGraph();
      renderMatrix();
      renderInspector();
      updateWires();
    });
  });
}

function makeMatrixLabel(text, extraClass = "") {
  const cell = document.createElement("div");
  cell.className = `matrix-label ${extraClass}`.trim();
  cell.textContent = text;
  return cell;
}

function renderInspector() {
  const { inputId, outputId } = state.selectedRoute;
  const input = getInput(inputId);
  const output = getOutput(outputId);
  const route = state.routes[inputId][outputId];
  dom.selectedRouteName.textContent = `${input.name} -> ${output.name}`;
  dom.selectedRouteGain.value = route.gain;
  dom.selectedRouteGainValue.textContent = formatGain(route.gain);
}

function renderScenes() {
  const buttons = Object.entries(scenePresets).map(([name, scene]) => {
    const button = document.createElement("button");
    button.className = `scene-button ${state.currentScene === name ? "is-active" : ""}`;
    button.type = "button";
    button.innerHTML = `${name}<span>${scene.label}</span>`;
    button.addEventListener("click", () => loadScene(name));
    return button;
  });
  dom.sceneList.replaceChildren(...buttons);
}

function renderHealth() {
  const items = [
    ["BT In A", "Input / AAC / Stable"],
    ["BT In B", "Input / SBC / Syncing"],
    ["BT Out", "Output / A2DP / Ready"],
    ["USB CDC", state.serial.connected ? "Control / Connected" : "Control / Offline"],
  ];
  dom.healthGrid.replaceChildren(
    ...items.map(([name, detail]) => {
      const card = document.createElement("article");
      card.className = "health-card";
      card.innerHTML = `<strong>${name}</strong><span>${detail}</span>`;
      return card;
    }),
  );
}

function renderStatus() {
  dom.audioStatus.textContent = state.audio ? "Audio live" : "Idle";
  dom.audioStatus.className = `status-pill ${state.audio ? "is-live" : ""}`;
  dom.hardwareStatus.textContent = state.serial.connected ? "Serial live" : state.mode === "hardware" ? "Serial needed" : "Serial off";
  dom.hardwareStatus.className = `status-pill ${state.serial.connected ? "is-live" : state.mode === "hardware" ? "is-warning" : ""}`;
  document.querySelectorAll(".mode-button").forEach((button) => {
    button.classList.toggle("is-active", button.dataset.mode === state.mode);
  });
}

function updateWires() {
  if (!dom.wireSvg) return;
  const svgRect = dom.wireSvg.getBoundingClientRect();
  dom.wireSvg.replaceChildren();

  inputs.forEach((input) => {
    outputs.forEach((output) => {
      const route = state.routes[input.id][output.id];
      if (!route.enabled) return;

      const inputEl = dom.flowInputs.querySelector(`[data-flow-input="${input.id}"]`);
      const outputEl = dom.flowOutputs.querySelector(`[data-flow-output="${output.id}"]`);
      if (!inputEl || !outputEl || svgRect.width === 0) return;

      const inputRect = inputEl.getBoundingClientRect();
      const outputRect = outputEl.getBoundingClientRect();
      const x1 = inputRect.right - svgRect.left + 8;
      const y1 = inputRect.top + inputRect.height / 2 - svgRect.top;
      const x2 = outputRect.left - svgRect.left - 8;
      const y2 = outputRect.top + outputRect.height / 2 - svgRect.top;
      const bend = Math.max(80, Math.abs(x2 - x1) * 0.34);

      const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
      path.setAttribute("class", "wire-path");
      path.setAttribute("d", `M ${x1} ${y1} C ${x1 + bend} ${y1}, ${x2 - bend} ${y2}, ${x2} ${y2}`);
      path.setAttribute("stroke", input.color);
      path.setAttribute("opacity", String(0.25 + Math.min(route.gain, 1) * 0.65));
      dom.wireSvg.appendChild(path);
    });
  });
}

async function startAudioEngine() {
  if (state.audio) {
    if (state.audio.ctx.state === "suspended") await state.audio.ctx.resume();
    return;
  }

  const AudioContextClass = window.AudioContext || window.webkitAudioContext;
  if (!AudioContextClass) {
    logLine("ERR", "Web Audio API unavailable");
    return;
  }

  const ctx = new AudioContextClass({ latencyHint: "interactive" });
  const audio = {
    ctx,
    inputGains: {},
    inputAnalyzers: {},
    outputGains: {},
    outputAuditionGains: {},
    outputAnalyzers: {},
    routeNodes: {},
    meterBuffers: {},
    sources: [],
  };
  state.audio = audio;

  inputs.forEach((input) => {
    const inputGain = ctx.createGain();
    inputGain.gain.value = input.muted ? 0 : input.gain;
    const analyser = ctx.createAnalyser();
    analyser.fftSize = 512;
    audio.meterBuffers[`input:${input.id}`] = new Float32Array(analyser.fftSize);
    inputGain.connect(analyser);
    audio.inputGains[input.id] = inputGain;
    audio.inputAnalyzers[input.id] = analyser;

    const source = createSource(ctx, input);
    source.connect(inputGain);
    audio.sources.push(source);
  });

  outputs.forEach((output) => {
    const outputGain = ctx.createGain();
    outputGain.gain.value = output.muted ? 0 : output.level;
    const auditionGain = ctx.createGain();
    auditionGain.gain.value = output.id === state.auditionOutput ? 1 : 0;
    const analyser = ctx.createAnalyser();
    analyser.fftSize = 512;
    audio.meterBuffers[`output:${output.id}`] = new Float32Array(analyser.fftSize);
    outputGain.connect(analyser);
    outputGain.connect(auditionGain);
    auditionGain.connect(ctx.destination);
    audio.outputGains[output.id] = outputGain;
    audio.outputAuditionGains[output.id] = auditionGain;
    audio.outputAnalyzers[output.id] = analyser;
  });

  inputs.forEach((input) => {
    audio.routeNodes[input.id] = {};
    outputs.forEach((output) => {
      const delay = ctx.createDelay(0.25);
      const gain = ctx.createGain();
      delay.delayTime.value = input.delayMs / 1000;
      gain.gain.value = 0;
      audio.inputGains[input.id].connect(delay);
      delay.connect(gain);
      gain.connect(audio.outputGains[output.id]);
      audio.routeNodes[input.id][output.id] = { delay, gain };
    });
  });

  updateAudioGraph();
  meterLoop();
  logLine("SYS", "Web Audio engine started");
  renderStatus();
}

function createSource(ctx, input) {
  if (input.source.type === "noise") {
    const buffer = ctx.createBuffer(1, ctx.sampleRate * 2, ctx.sampleRate);
    const data = buffer.getChannelData(0);
    for (let index = 0; index < data.length; index += 1) {
      data[index] = (Math.random() * 2 - 1) * 0.24;
    }
    const source = ctx.createBufferSource();
    source.buffer = buffer;
    source.loop = true;
    source.start();
    return source;
  }

  const oscillator = ctx.createOscillator();
  oscillator.type = input.source.type;
  oscillator.frequency.value = input.source.frequency;
  const lfo = ctx.createOscillator();
  const lfoGain = ctx.createGain();
  lfo.frequency.value = 1.2 + input.source.frequency / 350;
  lfoGain.gain.value = input.source.frequency * 0.015;
  lfo.connect(lfoGain);
  lfoGain.connect(oscillator.frequency);
  oscillator.start();
  lfo.start();
  return oscillator;
}

function updateAudioGraph() {
  if (!state.audio) return;
  inputs.forEach((input) => {
    state.audio.inputGains[input.id].gain.setTargetAtTime(input.muted ? 0 : input.gain, state.audio.ctx.currentTime, 0.01);
    outputs.forEach((output) => {
      const route = state.routes[input.id][output.id];
      const nodes = state.audio.routeNodes[input.id][output.id];
      nodes.delay.delayTime.setTargetAtTime(input.delayMs / 1000, state.audio.ctx.currentTime, 0.01);
      nodes.gain.gain.setTargetAtTime(route.enabled ? route.gain : 0, state.audio.ctx.currentTime, 0.01);
    });
  });

  outputs.forEach((output) => {
    state.audio.outputGains[output.id].gain.setTargetAtTime(output.muted ? 0 : output.level, state.audio.ctx.currentTime, 0.01);
    state.audio.outputAuditionGains[output.id].gain.setTargetAtTime(output.id === state.auditionOutput ? 1 : 0, state.audio.ctx.currentTime, 0.01);
  });
}

function meterLoop() {
  if (!state.audio) return;

  inputs.forEach((input) => {
    const analyser = state.audio.inputAnalyzers[input.id];
    const buffer = state.audio.meterBuffers[`input:${input.id}`];
    analyser.getFloatTimeDomainData(buffer);
    state.meters.inputs[input.id] = rms(buffer);
  });

  outputs.forEach((output) => {
    const analyser = state.audio.outputAnalyzers[output.id];
    const buffer = state.audio.meterBuffers[`output:${output.id}`];
    analyser.getFloatTimeDomainData(buffer);
    state.meters.outputs[output.id] = rms(buffer);
  });

  paintMeters();
  requestAnimationFrame(meterLoop);
}

function paintMeters() {
  inputs.forEach((input) => {
    const value = state.mode === "hardware" && state.hardwareMeters.inputs[input.id] != null
      ? state.hardwareMeters.inputs[input.id]
      : state.meters.inputs[input.id];
    const meter = document.querySelector(`[data-input-meter="${input.id}"]`);
    if (meter) meter.style.width = `${Math.min(100, value * 160)}%`;
  });
  outputs.forEach((output) => {
    const value = state.mode === "hardware" && state.hardwareMeters.outputs[output.id] != null
      ? state.hardwareMeters.outputs[output.id]
      : state.meters.outputs[output.id];
    const meter = document.querySelector(`[data-output-meter="${output.id}"]`);
    if (meter) meter.style.width = `${Math.min(100, value * 160)}%`;
  });
}

async function selectAudioOutput() {
  await startAudioEngine();
  if (!navigator.mediaDevices || !navigator.mediaDevices.selectAudioOutput) {
    logLine("WARN", "Audio output picker unavailable in this browser");
    return;
  }

  try {
    const device = await navigator.mediaDevices.selectAudioOutput();
    if (state.audio?.ctx?.setSinkId) {
      await state.audio.ctx.setSinkId(device.deviceId);
      logLine("SYS", `Audio sink selected: ${device.label || device.deviceId}`);
    } else {
      logLine("WARN", "AudioContext.setSinkId unavailable; use system output selector");
    }
  } catch (error) {
    logLine("ERR", error.message);
  }
}

function setMode(mode) {
  state.mode = mode;
  renderStatus();
  paintMeters();
  if (mode === "hardware" && !state.serial.connected) {
    logLine("SYS", "Hardware mode selected");
  }
}

async function toggleSerialConnection() {
  if (state.serial.connected) {
    await disconnectSerial();
    return;
  }
  await connectSerial();
}

async function connectSerial() {
  if (!("serial" in navigator)) {
    logLine("ERR", "Web Serial API unavailable");
    setMode("simulation");
    return;
  }

  try {
    const port = await navigator.serial.requestPort();
    await port.open({ baudRate: 115200 });
    state.serial.port = port;
    state.serial.writer = port.writable.getWriter();
    state.serial.connected = true;
    dom.connectSerialBtn.querySelector("span:last-child").textContent = "Close";
    logLine("SYS", "Serial connected at 115200");
    renderStatus();
    renderHealth();
    readSerialLoop(port);
    await sendHardware("hello", { app: "sonicmux-web", version: 1 });
  } catch (error) {
    logLine("ERR", error.message);
  }
}

async function disconnectSerial() {
  try {
    if (state.serial.reader) {
      await state.serial.reader.cancel();
    }
    if (state.serial.writer) {
      try {
        state.serial.writer.releaseLock();
      } catch {
        // The writer may already be released during browser teardown.
      }
    }
    if (state.serial.port) {
      await state.serial.port.close();
    }
  } catch (error) {
    logLine("ERR", error.message);
  } finally {
    state.serial = { port: null, reader: null, writer: null, connected: false, buffer: "" };
    dom.connectSerialBtn.querySelector("span:last-child").textContent = "Serial";
    renderStatus();
    renderHealth();
    logLine("SYS", "Serial disconnected");
  }
}

async function readSerialLoop(port) {
  while (port.readable && state.serial.connected) {
    const reader = port.readable.getReader();
    state.serial.reader = reader;
    try {
      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        state.serial.buffer += decoder.decode(value, { stream: true });
        drainSerialBuffer();
      }
    } catch (error) {
      if (state.serial.connected) logLine("ERR", error.message);
    } finally {
      try {
        reader.releaseLock();
      } catch {
        // Disconnect can release the lock before the read loop unwinds.
      }
    }
  }
}

function drainSerialBuffer() {
  let newlineIndex = state.serial.buffer.indexOf("\n");
  while (newlineIndex >= 0) {
    const line = state.serial.buffer.slice(0, newlineIndex).trim();
    state.serial.buffer = state.serial.buffer.slice(newlineIndex + 1);
    if (line) handleHardwareLine(line);
    newlineIndex = state.serial.buffer.indexOf("\n");
  }
}

function handleHardwareLine(line) {
  logLine("RX", line);
  try {
    const message = JSON.parse(line);
    if (message.type === "hello.ok") {
      logLine("SYS", `Hardware: ${message.device || "SonicMux"} ${message.version || ""}`.trim());
    }
    if (message.type === "meter") {
      state.hardwareMeters.inputs = { ...state.hardwareMeters.inputs, ...(message.inputs || {}) };
      state.hardwareMeters.outputs = { ...state.hardwareMeters.outputs, ...(message.outputs || {}) };
      paintMeters();
    }
    if (message.type === "port.status") {
      renderHealthFromHardware(message);
    }
    if (message.type === "state" && message.routes) {
      applyHardwareState(message);
    }
    if (message.type === "error") {
      logLine("ERR", message.message || "Hardware error");
    }
  } catch {
    logLine("WARN", "RX line is not JSON");
  }
}

function renderHealthFromHardware(message) {
  const cards = (message.ports || []).slice(0, 8).map((port) => {
    const card = document.createElement("article");
    card.className = "health-card";
    card.innerHTML = `<strong>${port.name || port.id}</strong><span>${port.role || "Port"} / ${port.status || "Unknown"} / ${port.codec || "Codec"}</span>`;
    return card;
  });
  if (cards.length) dom.healthGrid.replaceChildren(...cards);
}

function applyHardwareState(message) {
  message.routes.forEach((route) => {
    if (state.routes[route.input]?.[route.output]) {
      state.routes[route.input][route.output].enabled = Boolean(route.enabled);
      state.routes[route.input][route.output].gain = Number(route.gain ?? state.routes[route.input][route.output].gain);
    }
  });
  renderMatrix();
  renderInspector();
  updateAudioGraph();
  updateWires();
}

async function sendHardware(type, payload = {}) {
  const message = { type, ...payload, ts: Date.now() };
  const line = `${JSON.stringify(message)}\n`;
  if (state.serial.connected && state.serial.writer) {
    try {
      await state.serial.writer.write(encoder.encode(line));
      logLine("TX", line.trim());
    } catch (error) {
      logLine("ERR", error.message);
    }
  } else if (state.mode === "hardware") {
    logLine("TX", `${line.trim()} [offline]`);
  }
}

function loadScene(name) {
  const scene = scenePresets[name];
  if (!scene) return;
  applyScene(scene, true);
  state.currentScene = name;
  sendHardware("scene.load", { scene: name });
  renderAll();
}

function applyScene(scene, reset = true) {
  if (reset) {
    inputs.forEach((input) => {
      outputs.forEach((output) => {
        state.routes[input.id][output.id] = { enabled: false, gain: 0.7 };
      });
    });
  }
  scene.routes.forEach(([inputId, outputId, enabled, gain]) => {
    if (state.routes[inputId]?.[outputId]) {
      state.routes[inputId][outputId] = { enabled: Boolean(enabled), gain };
    }
  });
  updateAudioGraph();
}

function saveCurrentScene() {
  const snapshot = {
    label: "Local snapshot",
    routes: inputs.flatMap((input) =>
      outputs.map((output) => [
        input.id,
        output.id,
        state.routes[input.id][output.id].enabled ? 1 : 0,
        state.routes[input.id][output.id].gain,
      ]),
    ),
  };
  scenePresets.Custom = snapshot;
  state.currentScene = "Custom";
  localStorage.setItem("sonicmux.customScene", JSON.stringify(snapshot));
  sendHardware("scene.save", { scene: "Custom", routes: snapshot.routes });
  renderScenes();
  logLine("SYS", "Custom scene saved");
}

function loadSavedScene() {
  const saved = localStorage.getItem("sonicmux.customScene");
  if (!saved) return;
  try {
    scenePresets.Custom = JSON.parse(saved);
  } catch {
    localStorage.removeItem("sonicmux.customScene");
  }
}

function logLine(channel, message) {
  const time = new Date().toLocaleTimeString();
  state.logLines.push(`[${time}] ${channel} ${message}`);
  if (state.logLines.length > 80) state.logLines.shift();
  renderLog();
}

function renderLog() {
  dom.serialLog.textContent = state.logLines.join("\n");
  dom.serialLog.scrollTop = dom.serialLog.scrollHeight;
}

function getInput(id) {
  return inputs.find((input) => input.id === id);
}

function getOutput(id) {
  return outputs.find((output) => output.id === id);
}

function formatGain(value) {
  if (value <= 0.001) return "-inf";
  const db = 20 * Math.log10(value);
  return `${db >= 0 ? "+" : ""}${db.toFixed(db > -10 ? 1 : 0)} dB`;
}

function rms(buffer) {
  let sum = 0;
  for (let index = 0; index < buffer.length; index += 1) {
    sum += buffer[index] * buffer[index];
  }
  return Math.sqrt(sum / buffer.length);
}

function debounce(fn, delay) {
  let timer = null;
  return (...args) => {
    clearTimeout(timer);
    timer = setTimeout(() => fn(...args), delay);
  };
}
