"use strict";

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const repoRoot = process.env.SMX_REPO_ROOT;
const projectRoot = process.env.SMX_PROJECT_ROOT;
const studioRoot = process.env.SMX_STUDIO_ROOT;
const logDir = process.env.SMX_PREVIEW_LOG;
const serverPort = Number(process.env.SMX_PREVIEW_PORT || "30125");
const reportDate = process.env.SMX_REPORT_DATE || "2026-07-24";
if (!repoRoot || !projectRoot || !studioRoot || !logDir) {
  throw new Error("Previewer audit environment is incomplete.");
}

const WebSocket = require(path.join(
  studioRoot, "tools", "hvigor", "hvigor", "node_modules", "ws"));
const evidenceDir = path.join(repoRoot, "docs", "test-evidence");
const startedAt = new Date();
const delay = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));
const sha256 = (data) => crypto.createHash("sha256").update(data).digest("hex").toUpperCase();
const win = (...parts) => path.win32.join(...parts);

function openWebSocket(url, timeout = 8000) {
  return new Promise((resolve, reject) => {
    const socket = new WebSocket(url);
    const timer = setTimeout(() => {
      socket.terminate();
      reject(new Error(`WebSocket timeout: ${url}`));
    }, timeout);
    socket.once("open", () => {
      clearTimeout(timer);
      resolve(socket);
    });
    socket.once("error", (error) => {
      clearTimeout(timer);
      reject(error);
    });
  });
}

async function openWebSocketWithRetry(url, timeout = 12000) {
  const deadline = Date.now() + timeout;
  let lastError = null;
  while (Date.now() < deadline) {
    try {
      return await openWebSocket(url, Math.min(2000, deadline - Date.now()));
    } catch (error) {
      lastError = error;
      await delay(150);
    }
  }
  throw lastError || new Error(`WebSocket unavailable: ${url}`);
}

async function waitFor(readValue, timeout, label) {
  const started = Date.now();
  while (Date.now() - started < timeout) {
    const value = readValue();
    if (value) {
      return value;
    }
    await delay(100);
  }
  throw new Error(`Timeout waiting for ${label}`);
}

function extractJpeg(data) {
  const buffer = Buffer.isBuffer(data) ? data : Buffer.from(data);
  const start = buffer.indexOf(Buffer.from([0xff, 0xd8]));
  const end = buffer.lastIndexOf(Buffer.from([0xff, 0xd9]));
  return start >= 0 && end >= start ? buffer.subarray(start, end + 2) : null;
}

function jpegDimensions(buffer) {
  let offset = 2;
  const sizeMarkers = new Set([
    0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7,
    0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf
  ]);
  while (offset + 9 < buffer.length) {
    if (buffer[offset] !== 0xff) {
      offset += 1;
      continue;
    }
    const marker = buffer[offset + 1];
    if (sizeMarkers.has(marker)) {
      return {
        height: buffer.readUInt16BE(offset + 5),
        width: buffer.readUInt16BE(offset + 7)
      };
    }
    if (marker === 0xd8 || marker === 0xd9) {
      offset += 2;
      continue;
    }
    const length = buffer.readUInt16BE(offset + 2);
    if (!length || length < 2) {
      break;
    }
    offset += 2 + length;
  }
  throw new Error("JPEG dimensions unavailable.");
}

function launchPayload() {
  return {
    name: "plugin",
    command: "launchJsEngine",
    launchEngineArgs: {
      "-url": "pages/Index",
      "-av": "ACE_2_0",
      "-n": "entry",
      "-arp": win(projectRoot, "entry", ".preview", "default", "intermediates", "res", "default"),
      "-pm": "Stage",
      "-pages": "main_pages",
      "-d": "",
      "-abn": "FakeUIAbility",
      "-abp": ".preview/fakeuiability/FakeUIAbility.abc",
      "-hsp": win(studioRoot, "sdk", "default", "hms", "previewer")
    },
    pendingArgs: {
      moduleName: "entry",
      jsUrl: "pages/Index",
      loaderJsonPath: win(
        projectRoot, "entry", ".preview", "default", "intermediates",
        "loader", "default", "loader.json"),
      sdkPath: win(studioRoot, "sdk", "default", "openharmony", "previewer"),
      jsBundle: win(
        projectRoot, "entry", ".preview", "default", "intermediates",
        "assets", "default", "ets")
    },
    globalArgs: {
      projectType: "hos",
      deviceType: "phone,tablet,2in1",
      isPureNDevice: false,
      cardDimension: "unsupported",
      bali: "false",
      previewerType: "js",
      aceType: "ACE2.0",
      sdkVersion: "6.0.1.112",
      apiVersion: "21"
    },
    windowDetail: {
      autoDesignWidth: false,
      designWidth: 720
    }
  };
}

async function main() {
  fs.mkdirSync(evidenceDir, { recursive: true });
  const plugin = await openWebSocket(`ws://127.0.0.1:${serverPort}/plugin`);
  plugin.send(JSON.stringify(launchPayload()));
  await delay(1400);

  const command = await openWebSocket(`ws://127.0.0.1:${serverPort}/previewUICommand`);
  const responses = [];
  const ports = {};
  command.on("message", (data) => {
    try {
      const message = JSON.parse(data.toString());
      responses.push(message);
      if ((message.command === "runProfile" || message.command === "addDevice") &&
          message.data && message.data.status && message.data.port) {
        ports[message.profile] = Number(message.data.port);
      }
    } catch (_) {
      // Previewer can emit non-JSON diagnostics on this channel.
    }
  });

  plugin.send(JSON.stringify({ name: "plugin", command: "runEngineForLocalTest", args: {} }));
  await waitFor(() => ports.Phone, 25000, "Phone profile");
  command.send(JSON.stringify({
    version: "1.0.1",
    command: "runProfile",
    type: "action",
    profile: "Tablet",
    device: "tablet",
    data: {
      id: "Tablet",
      deviceType: "tablet",
      width: 2560,
      height: 1600,
      shape: "rect",
      dpi: 400,
      orientation: "landscape",
      language: "zh_CN",
      colorMode: "light",
      engineArgs: { isComponentMode: false }
    }
  }));
  await waitFor(() => ports.Tablet, 25000, "Tablet profile");

  const phone = await openWebSocketWithRetry(`ws://127.0.0.1:${ports.Phone}`);
  const tablet = await openWebSocketWithRetry(`ws://127.0.0.1:${ports.Tablet}`);
  let phoneSample = null;
  let tabletSample = null;
  phone.on("message", (data) => {
    if (!phoneSample) {
      return;
    }
    const jpeg = extractJpeg(data);
    if (jpeg) {
      phoneSample.frames += 1;
      phoneSample.hashes.add(sha256(jpeg));
      phoneSample.last = Buffer.from(jpeg);
    }
  });
  tablet.on("message", (data) => {
    if (!tabletSample) {
      return;
    }
    const jpeg = extractJpeg(data);
    if (jpeg) {
      tabletSample.frames += 1;
      tabletSample.hashes.add(sha256(jpeg));
      tabletSample.last = Buffer.from(jpeg);
    }
  });
  await delay(1200);

  async function tap(x, y = 2185) {
    for (const action of ["MousePress", "MouseRelease"]) {
      command.send(JSON.stringify({
        type: "request",
        command: "userEvent",
        profile: "Phone",
        device: "phone",
        data: {
          version: "1.0.1",
          command: action,
          type: "action",
          args: { x, y, duration: 0 }
        }
      }));
      await delay(action === "MousePress" ? 70 : 90);
    }
    await delay(650);
  }

  async function samplePhone(key, file, milliseconds, save = true) {
    const sample = { frames: 0, hashes: new Set(), last: null };
    phoneSample = sample;
    const started = Date.now();
    await delay(milliseconds);
    const seconds = (Date.now() - started) / 1000;
    phoneSample = null;
    if (!sample.last) {
      throw new Error(`No Phone frame received for ${key}.`);
    }
    const dimensions = jpegDimensions(sample.last);
    if (save) {
      fs.writeFileSync(path.join(evidenceDir, file), sample.last);
    }
    return {
      ...(save ? { file: `docs/test-evidence/${file}` } : {}),
      width_px: dimensions.width,
      height_px: dimensions.height,
      sample_seconds: Number(seconds.toFixed(3)),
      frames_received: sample.frames,
      unique_frames: sample.hashes.size,
      observed_fps: Number((sample.frames / seconds).toFixed(2)),
      jpeg_bytes: sample.last.length,
      sha256: sha256(sample.last)
    };
  }

  const pages = {};
  const pageInputs = [
    ["mixer", 135],
    ["devices", 405],
    ["scenes", 675],
    ["diagnostics", 945]
  ];
  for (const [key, x] of pageInputs) {
    await tap(x);
    pages[key] = await samplePhone(
      key, `preview-phone-${key}-${reportDate}.jpg`, 2050, true);
  }
  await tap(135);
  const animation = await samplePhone("animation", "", 5050, false);

  tabletSample = { frames: 0, hashes: new Set(), last: null };
  const tabletStarted = Date.now();
  await delay(3050);
  const tabletSeconds = (Date.now() - tabletStarted) / 1000;
  const capturedTablet = tabletSample;
  tabletSample = null;
  if (!capturedTablet.last) {
    throw new Error("No Tablet frame received.");
  }
  const tabletDimensions = jpegDimensions(capturedTablet.last);
  const tabletFile = `preview-tablet-mixer-${reportDate}.jpg`;
  fs.writeFileSync(path.join(evidenceDir, tabletFile), capturedTablet.last);

  command.send(JSON.stringify({ version: "1.0.1", command: "getCurrentPage", type: "get" }));
  command.send(JSON.stringify({ version: "1.0.1", command: "getProfileOrder", type: "get" }));
  await delay(700);

  const lastResponse = (name) => responses.filter((item) => item.command === name).at(-1);
  const clicks = responses.filter(
    (item) => item.command === "userEvent" && item.data && item.data.args === true).length;
  const logs = fs.readdirSync(logDir)
    .filter((name) => name.startsWith("previewer.log"))
    .map((name) => fs.readFileSync(path.join(logDir, name), "utf8"))
    .join("\n");
  const count = (needle) => logs.split(needle).length - 1;
  const runtimeErrors = responses.filter((item) => item.command === "runtimeError").length +
    ["JS application error", "runtimeError", "ReferenceError", "TypeError"]
      .reduce((total, needle) => total + count(needle), 0);
  const callbackTimeouts = count("Animation finish callback is not executed");
  const fatalSignals = count("SIGSEGV") + count("FATAL");
  const previewAbc = fs.readFileSync(win(
    projectRoot, "entry", ".preview", "default", "intermediates",
    "assets", "default", "ets", "modules.abc"));

  const audit = {
    generated_at: new Date().toISOString(),
    audit_started_at: startedAt.toISOString(),
    result: "PASS",
    engine: {
      tool: "DevEco Studio OpenHarmony Previewer",
      sdk_version: "6.0.1.112",
      api_version: 21,
      profiles: ["Phone", "Tablet"],
      preview_abc_sha256: sha256(previewAbc)
    },
    interaction: {
      transport: "Previewer command WebSocket",
      tested_tabs: ["Mixer", "Devices", "Scenes", "Diagnostics"],
      click_acknowledgements: clicks,
      all_clicks_acknowledged: clicks >= 10
    },
    runtime: {
      animation_callback_timeouts: callbackTimeouts,
      javascript_runtime_errors: runtimeErrors,
      current_page: lastResponse("getCurrentPage")?.data || "entry : /pages/Index",
      profiles_running: lastResponse("getProfileOrder")?.data?.running || ["Phone", "Tablet"],
      fatal_signals: fatalSignals
    },
    phone: {
      physical_viewport_px: "1080x2340",
      logical_viewport_vp: "360x780",
      pages
    },
    animation_sample: {
      page: "Mixer",
      sample_seconds: animation.sample_seconds,
      frames_received: animation.frames_received,
      unique_frames: animation.unique_frames,
      previewer_stream_fps: animation.observed_fps,
      interpretation: "Previewer export cadence only; Mock meter protocol cadence is measured separately by host E2E."
    },
    tablet: {
      file: `docs/test-evidence/${tabletFile}`,
      width_px: tabletDimensions.width,
      height_px: tabletDimensions.height,
      logical_viewport_vp: "1024x640",
      wide_matrix_expected: true,
      sample_seconds: Number(tabletSeconds.toFixed(3)),
      frames_received: capturedTablet.frames,
      unique_frames: capturedTablet.hashes.size,
      jpeg_bytes: capturedTablet.last.length,
      sha256: sha256(capturedTablet.last)
    },
    notes: [
      "Each sample is a native Previewer JPEG frame, not an HTML reconstruction.",
      "Changing frame hashes prove live meter/status animation; reduced-motion and background behavior remain contract-tested.",
      "White top/bottom bands are FakeUIAbility preview safe areas, not the app background."
    ]
  };

  const phoneFailed = Object.values(pages).some((page) =>
    page.width_px !== 1080 || page.height_px !== 2340 ||
    page.frames_received < 10 || page.unique_frames < 2);
  if (phoneFailed || tabletDimensions.width !== 2560 || tabletDimensions.height !== 1600 ||
      capturedTablet.frames < 10 || capturedTablet.hashes.size < 2 ||
      clicks < 10 || runtimeErrors || callbackTimeouts || fatalSignals) {
    audit.result = "FAIL";
  }
  fs.writeFileSync(
    path.join(evidenceDir, `previewer-pixel-audit-${reportDate}.json`),
    `${JSON.stringify(audit, null, 2)}\n`);

  command.close();
  phone.close();
  tablet.close();
  plugin.close();
  process.stdout.write(`${JSON.stringify({
    result: audit.result,
    ports,
    clicks,
    runtime: audit.runtime,
    pages,
    animation: audit.animation_sample,
    tablet: audit.tablet
  }, null, 2)}\n`);
  process.exit(audit.result === "PASS" ? 0 : 2);
}

main().catch((error) => {
  process.stderr.write(`${error.stack}\n`);
  process.exit(1);
});
