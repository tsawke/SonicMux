import {
  AudioPort,
  ConnectionState,
  HubManifest,
  HubSnapshot,
  MeterFrame,
  PortLevelState,
  PortDirection,
  PortKind,
  RouteState,
  SceneState,
  SchedulerAdvice,
  SonicMuxMode,
  TelemetrySummary
} from './SonicMuxModels';

export class SonicMuxStore {
  static createDemoManifest(): HubManifest {
    return {
      hubId: 'sonicmux-evt-01',
      name: 'SonicMux Pocket Hub',
      model: 'SMX-H4',
      firmware: '0.2.0-sim',
      protocolVersion: 1,
      maxInputs: 4,
      maxOutputs: 4,
      supportsBleControl: true,
      supportsTcpDebug: true,
      supportsPhoneGateway: true
    };
  }

  static createDemoPorts(): AudioPort[] {
    return [
      SonicMuxStore.port('phone-local', 'Phone Local', 'input', 'phone', 1, 'Authorized playback capture',
        'PCM 48 kHz', 'phone-local-gateway', 'This phone', '#2BD6B4', 0.82, 0.94, 24,
        ['gain', 'mute', 'capture']),
      SonicMuxStore.port('pc-usb', 'Studio PC', 'input', 'usb', 2, 'USB-C UAC2 playback',
        'PCM 48 kHz', 'usb:desktop-pc', 'DESKTOP-PC', '#62A9FF', 0.84, 0.98, 5,
        ['gain', 'mute', 'delay']),
      SonicMuxStore.port('phone-remote', 'Remote Phone', 'input', 'bluetooth', 3, 'Hub A2DP Sink A',
        'AAC', 'bt:90:4C:E5:70:00:01', 'Mate 70', '#FF7168', 0.76, 0.88, 142,
        ['gain', 'mute', 'delay', 'pair']),
      SonicMuxStore.port('bt-input-b', 'Bluetooth Input B', 'input', 'bluetooth', 4, 'Hub A2DP Sink B',
        'SBC', '', 'Not paired', '#B38CFF', 0.70, 0.0, 0,
        ['gain', 'mute', 'delay', 'pair'], 'offline'),
      SonicMuxStore.port('headset-a', 'Headset A', 'output', 'bluetooth', 1, 'Hub A2DP Source A',
        'AAC', 'bt:A0:11:22:33:44:01', 'FreeBuds Pro', '#F5BD4F', 0.78, 0.93, 178,
        ['level', 'mute', 'pair']),
      SonicMuxStore.port('headset-b', 'Headset B', 'output', 'bluetooth', 2, 'Hub A2DP Source B',
        'SBC', 'bt:A0:11:22:33:44:02', 'Studio Buds', '#8CD56D', 0.76, 0.86, 194,
        ['level', 'mute', 'pair']),
      SonicMuxStore.port('phone-speaker', 'Phone Output', 'output', 'phone', 3, 'Wi-Fi return to system route',
        'PCM 48 kHz', 'phone-system-route', 'Built-in speaker', '#2BD6B4', 0.72, 0.95, 38,
        ['level', 'mute', 'gateway']),
      SonicMuxStore.port('usb-capture', 'USB Capture', 'output', 'usb', 4, 'USB-C UAC2 capture',
        'PCM 48 kHz', 'usb:desktop-pc-capture', 'DESKTOP-PC', '#62A9FF', 0.70, 0.96, 7,
        ['level', 'mute'])
    ];
  }

  static createEmptyRoutes(ports: AudioPort[]): RouteState[] {
    const inputs = SonicMuxStore.inputs(ports);
    const outputs = SonicMuxStore.outputs(ports);
    const routes: RouteState[] = [];
    inputs.forEach((input: AudioPort) => {
      outputs.forEach((output: AudioPort) => {
        routes.push({
          inputId: input.id,
          outputId: output.id,
          enabled: false,
          gain: 0.72,
          muted: false,
          pending: false
        });
      });
    });
    return routes;
  }

  static createDemoScenes(ports: AudioPort[]): SceneState[] {
    const defaultLevels = SonicMuxStore.outputs(ports).map((port: AudioPort): PortLevelState => {
      return { portId: port.id, level: port.level, muted: false };
    });
    return [
      {
        id: 'personal-mux',
        name: 'Personal MUX',
        description: 'Two private headphone mixes plus the phone return.',
        mode: 'Sync',
        routes: [
          SonicMuxStore.route('phone-local', 'headset-a', 0.72),
          SonicMuxStore.route('pc-usb', 'headset-a', 0.84),
          SonicMuxStore.route('pc-usb', 'headset-b', 0.80),
          SonicMuxStore.route('phone-remote', 'headset-b', 0.74),
          SonicMuxStore.route('pc-usb', 'phone-speaker', 0.78)
        ],
        outputLevels: SonicMuxStore.cloneLevels(defaultLevels),
        builtIn: true
      },
      {
        id: 'desk',
        name: 'Desk',
        description: 'PC and phone monitoring on Headset A.',
        mode: 'Low Latency',
        routes: [
          SonicMuxStore.route('phone-local', 'headset-a', 0.66),
          SonicMuxStore.route('pc-usb', 'headset-a', 0.86),
          SonicMuxStore.route('phone-remote', 'phone-speaker', 0.66),
          SonicMuxStore.route('pc-usb', 'usb-capture', 0.78)
        ],
        outputLevels: SonicMuxStore.cloneLevels(defaultLevels),
        builtIn: true
      },
      {
        id: 'shared-listen',
        name: 'Shared',
        description: 'The same stable mix on both Bluetooth outputs.',
        mode: 'Broadcast',
        routes: [
          SonicMuxStore.route('phone-local', 'headset-a', 0.66),
          SonicMuxStore.route('pc-usb', 'headset-a', 0.76),
          SonicMuxStore.route('phone-remote', 'headset-a', 0.64),
          SonicMuxStore.route('phone-local', 'headset-b', 0.66),
          SonicMuxStore.route('pc-usb', 'headset-b', 0.76),
          SonicMuxStore.route('phone-remote', 'headset-b', 0.64)
        ],
        outputLevels: SonicMuxStore.cloneLevels(defaultLevels),
        builtIn: true
      },
      {
        id: 'call',
        name: 'Call',
        description: 'Mix-minus return for a remote conversation.',
        mode: 'Call',
        routes: [
          SonicMuxStore.route('phone-remote', 'headset-a', 0.76),
          SonicMuxStore.route('pc-usb', 'headset-a', 0.62),
          SonicMuxStore.route('phone-local', 'headset-b', 0.72),
          SonicMuxStore.route('pc-usb', 'headset-b', 0.62),
          SonicMuxStore.route('phone-local', 'usb-capture', 0.72),
          SonicMuxStore.route('pc-usb', 'usb-capture', 0.72)
        ],
        outputLevels: SonicMuxStore.cloneLevels(defaultLevels),
        builtIn: true
      }
    ];
  }

  static createInitialSnapshot(): HubSnapshot {
    const ports = SonicMuxStore.createDemoPorts();
    const scenes = SonicMuxStore.createDemoScenes(ports);
    const routes = SonicMuxStore.applyScene(SonicMuxStore.createEmptyRoutes(ports), scenes[0]);
    return {
      manifest: SonicMuxStore.createDemoManifest(),
      ports: ports,
      routes: routes,
      scenes: scenes,
      selectedSceneId: scenes[0].id
    };
  }

  static inputs(ports: AudioPort[]): AudioPort[] {
    return ports.filter((port: AudioPort) => port.direction === 'input').slice(0, 8);
  }

  static outputs(ports: AudioPort[]): AudioPort[] {
    return ports.filter((port: AudioPort) => port.direction === 'output').slice(0, 8);
  }

  static applyScene(baseRoutes: RouteState[], scene: SceneState): RouteState[] {
    return baseRoutes.map((route: RouteState): RouteState => {
      const match = scene.routes.find((candidate: RouteState) => {
        return candidate.inputId === route.inputId && candidate.outputId === route.outputId;
      });
      if (match) {
        return SonicMuxStore.cloneRoute(match, false);
      }
      return {
        inputId: route.inputId,
        outputId: route.outputId,
        enabled: false,
        gain: route.gain,
        muted: false,
        pending: false
      };
    });
  }

  static matchingSceneId(ports: AudioPort[], routes: RouteState[], scenes: SceneState[]): string {
    const epsilon = 0.0001;
    const matched = scenes.find((scene: SceneState): boolean => {
      const routesMatch = routes.every((current: RouteState): boolean => {
        const expected = scene.routes.find((candidate: RouteState): boolean => {
          return candidate.inputId === current.inputId && candidate.outputId === current.outputId;
        });
        const expectedEnabled = expected ? expected.enabled : false;
        if (current.enabled !== expectedEnabled) {
          return false;
        }
        if (!current.enabled || !expected) {
          return true;
        }
        return Math.abs(current.gain - expected.gain) <= epsilon && current.muted === expected.muted;
      });
      if (!routesMatch) {
        return false;
      }
      const activeSceneRoutesExist = scene.routes.every((expected: RouteState): boolean => {
        if (!expected.enabled) {
          return true;
        }
        return routes.find((current: RouteState): boolean => {
          return current.inputId === expected.inputId && current.outputId === expected.outputId && current.enabled;
        }) !== undefined;
      });
      if (!activeSceneRoutesExist) {
        return false;
      }
      return scene.outputLevels.every((expected): boolean => {
        const current = ports.find((port: AudioPort): boolean => port.id === expected.portId);
        return current !== undefined && Math.abs(current.level - expected.level) <= epsilon &&
          current.muted === expected.muted;
      });
    });
    return matched ? matched.id : 'custom';
  }

  static setRouteEnabled(routes: RouteState[], inputId: string, outputId: string,
    enabled: boolean, pending: boolean = false): RouteState[] {
    return routes.map((route: RouteState): RouteState => {
      if (route.inputId === inputId && route.outputId === outputId) {
        return {
          inputId: route.inputId,
          outputId: route.outputId,
          enabled: enabled,
          gain: route.gain,
          muted: route.muted,
          pending: pending
        };
      }
      return SonicMuxStore.cloneRoute(route, route.pending);
    });
  }

  static setRouteGain(routes: RouteState[], inputId: string, outputId: string,
    gain: number, pending: boolean = false): RouteState[] {
    const safeGain = SonicMuxStore.clamp(gain, 0, 1.4);
    return routes.map((route: RouteState): RouteState => {
      if (route.inputId === inputId && route.outputId === outputId) {
        return {
          inputId: route.inputId,
          outputId: route.outputId,
          enabled: route.enabled,
          gain: safeGain,
          muted: route.muted,
          pending: pending
        };
      }
      return SonicMuxStore.cloneRoute(route, route.pending);
    });
  }

  static settleRoute(routes: RouteState[], inputId: string, outputId: string): RouteState[] {
    return routes.map((route: RouteState): RouteState => {
      if (route.inputId === inputId && route.outputId === outputId) {
        return SonicMuxStore.cloneRoute(route, false);
      }
      return SonicMuxStore.cloneRoute(route, route.pending);
    });
  }

  static setPortLevel(ports: AudioPort[], portId: string, level: number): AudioPort[] {
    return ports.map((port: AudioPort): AudioPort => {
      const copy = SonicMuxStore.clonePort(port);
      if (copy.id === portId) {
        copy.level = SonicMuxStore.clamp(level, 0, 1.2);
      }
      return copy;
    });
  }

  static setPortMuted(ports: AudioPort[], portId: string, muted: boolean): AudioPort[] {
    return ports.map((port: AudioPort): AudioPort => {
      const copy = SonicMuxStore.clonePort(port);
      if (copy.id === portId) {
        copy.muted = muted;
      }
      return copy;
    });
  }

  static setPortConnection(ports: AudioPort[], portId: string, state: ConnectionState,
    deviceId: string, deviceName: string): AudioPort[] {
    return ports.map((port: AudioPort): AudioPort => {
      const copy = SonicMuxStore.clonePort(port);
      if (copy.id === portId) {
        copy.state = state;
        copy.deviceId = deviceId;
        copy.deviceName = deviceName;
        copy.health = state === 'online' ? Math.max(0.84, copy.health) : copy.health;
      }
      return copy;
    });
  }

  static applyMeterFrame(ports: AudioPort[], frame: MeterFrame): AudioPort[] {
    return ports.map((port: AudioPort): AudioPort => {
      const copy = SonicMuxStore.clonePort(port);
      const match = frame.meters.find((meter) => meter.portId === port.id);
      if (match) {
        copy.meter = SonicMuxStore.clamp(match.level, 0, 1);
      }
      return copy;
    });
  }

  static summarize(ports: AudioPort[], routes: RouteState[], frame: MeterFrame): TelemetrySummary {
    const active = routes.filter((route: RouteState) => route.enabled && !route.muted).length;
    const activeInputs: AudioPort[] = [];
    routes.forEach((route: RouteState) => {
      if (!route.enabled) {
        return;
      }
      const input = ports.find((port: AudioPort) => port.id === route.inputId);
      if (input && !activeInputs.find((item: AudioPort) => item.id === input.id)) {
        activeInputs.push(input);
      }
    });
    let latency = 0;
    activeInputs.forEach((port: AudioPort) => latency += port.latencyMs);
    return {
      activeRoutes: active,
      totalRoutes: routes.length,
      averageLatencyMs: activeInputs.length === 0 ? 0 : Math.round(latency / activeInputs.length),
      weakPorts: ports.filter((port: AudioPort) => port.state === 'degraded' ||
        (port.state === 'online' && port.health < 0.82)).length,
      jitterMs: frame.jitterMs,
      packetLoss: frame.packetLoss
    };
  }

  static advise(sceneId: string, summary: TelemetrySummary): SchedulerAdvice {
    if (sceneId === 'call') {
      return {
        mode: 'Call',
        title: 'Mix-minus protection active',
        reason: 'The remote source is excluded from its own return path to reduce echo.',
        risk: summary.packetLoss > 0.02 ? 'The phone gateway is losing packets.' : 'Return topology is healthy.'
      };
    }
    if (summary.weakPorts > 0 || summary.jitterMs > 14) {
      return {
        mode: 'Sync',
        title: 'Sync buffer recommended',
        reason: 'One route is unstable. Aligning faster paths protects the shared listening experience.',
        risk: 'Sync mode adds latency but keeps outputs coherent.'
      };
    }
    return {
      mode: sceneId === 'shared-listen' ? 'Broadcast' : 'Low Latency',
      title: 'All active paths are stable',
      reason: 'Current route load and link health allow responsive control without extra buffering.',
      risk: 'No active transport warning.'
    };
  }

  static cloneSnapshot(snapshot: HubSnapshot): HubSnapshot {
    return {
      manifest: {
        hubId: snapshot.manifest.hubId,
        name: snapshot.manifest.name,
        model: snapshot.manifest.model,
        firmware: snapshot.manifest.firmware,
        protocolVersion: snapshot.manifest.protocolVersion,
        maxInputs: snapshot.manifest.maxInputs,
        maxOutputs: snapshot.manifest.maxOutputs,
        supportsBleControl: snapshot.manifest.supportsBleControl,
        supportsTcpDebug: snapshot.manifest.supportsTcpDebug,
        supportsPhoneGateway: snapshot.manifest.supportsPhoneGateway
      },
      ports: snapshot.ports.map((port: AudioPort) => SonicMuxStore.clonePort(port)),
      routes: snapshot.routes.map((route: RouteState) => SonicMuxStore.cloneRoute(route, route.pending)),
      scenes: snapshot.scenes.map((scene: SceneState) => SonicMuxStore.cloneScene(scene)),
      selectedSceneId: snapshot.selectedSceneId
    };
  }

  static cloneRoutes(routes: RouteState[]): RouteState[] {
    return routes.map((route: RouteState) => SonicMuxStore.cloneRoute(route, route.pending));
  }

  static clonePorts(ports: AudioPort[]): AudioPort[] {
    return ports.map((port: AudioPort) => SonicMuxStore.clonePort(port));
  }

  static validateSnapshot(snapshot: HubSnapshot): string {
    if (!snapshot || !snapshot.manifest || !Array.isArray(snapshot.ports) ||
      !Array.isArray(snapshot.routes) || !Array.isArray(snapshot.scenes)) {
      return 'Snapshot is missing manifest, ports, routes, or scenes';
    }
    const manifest = snapshot.manifest;
    if (manifest.protocolVersion !== 1) {
      return `Unsupported Hub protocol v${manifest.protocolVersion}`;
    }
    if (typeof manifest.hubId !== 'string' || manifest.hubId.length === 0 || manifest.hubId.length > 128 ||
      typeof manifest.name !== 'string' || manifest.name.length === 0 || manifest.name.length > 80 ||
      typeof manifest.model !== 'string' || manifest.model.length === 0 || manifest.model.length > 80 ||
      typeof manifest.firmware !== 'string' || manifest.firmware.length === 0 || manifest.firmware.length > 80 ||
      typeof manifest.maxInputs !== 'number' || typeof manifest.maxOutputs !== 'number' ||
      Math.floor(manifest.maxInputs) !== manifest.maxInputs ||
      Math.floor(manifest.maxOutputs) !== manifest.maxOutputs ||
      manifest.maxInputs < 1 || manifest.maxInputs > 8 ||
      manifest.maxOutputs < 1 || manifest.maxOutputs > 8 ||
      typeof manifest.supportsBleControl !== 'boolean' ||
      typeof manifest.supportsTcpDebug !== 'boolean' ||
      typeof manifest.supportsPhoneGateway !== 'boolean') {
      return 'Hub manifest is incomplete or outside the 1-8 port contract';
    }

    const inputIds: string[] = [];
    const outputIds: string[] = [];
    const portIds: string[] = [];
    const slotKeys: string[] = [];
    for (let index = 0; index < snapshot.ports.length; index += 1) {
      const port = snapshot.ports[index];
      const portError = SonicMuxStore.validatePort(port);
      if (portError.length > 0) {
        return `Invalid port ${index + 1}: ${portError}`;
      }
      if (portIds.indexOf(port.id) >= 0) {
        return `Duplicate port ID: ${port.id}`;
      }
      const slotKey = `${port.direction}:${port.slot}`;
      if (slotKeys.indexOf(slotKey) >= 0) {
        return `Duplicate physical slot: ${slotKey}`;
      }
      portIds.push(port.id);
      slotKeys.push(slotKey);
      if (port.direction === 'input') {
        inputIds.push(port.id);
      } else {
        outputIds.push(port.id);
      }
    }
    if (inputIds.length < 1 || inputIds.length > 8 || outputIds.length < 1 || outputIds.length > 8 ||
      inputIds.length > manifest.maxInputs || outputIds.length > manifest.maxOutputs) {
      return 'Snapshot port counts exceed the negotiated 1-8 input/output limits';
    }
    if (snapshot.routes.length !== inputIds.length * outputIds.length) {
      return 'Route table is not a complete input/output matrix';
    }

    const routeKeys: string[] = [];
    for (let index = 0; index < snapshot.routes.length; index += 1) {
      const route = snapshot.routes[index];
      const routeError = SonicMuxStore.validateRoute(route, inputIds, outputIds);
      if (routeError.length > 0) {
        return `Invalid route ${index + 1}: ${routeError}`;
      }
      const key = SonicMuxStore.routeKey(route.inputId, route.outputId);
      if (routeKeys.indexOf(key) >= 0) {
        return `Duplicate route: ${key}`;
      }
      routeKeys.push(key);
    }

    if (snapshot.scenes.length > 32) {
      return 'Snapshot exceeds the 32-scene control limit';
    }
    const sceneIds: string[] = [];
    for (let sceneIndex = 0; sceneIndex < snapshot.scenes.length; sceneIndex += 1) {
      const scene = snapshot.scenes[sceneIndex];
      if (!scene || typeof scene.id !== 'string' || scene.id.length === 0 || scene.id.length > 80 ||
        typeof scene.name !== 'string' || scene.name.length === 0 || scene.name.length > 80 ||
        typeof scene.description !== 'string' || scene.description.length > 240 ||
        ['Low Latency', 'Sync', 'Broadcast', 'Call'].indexOf(scene.mode) < 0 ||
        typeof scene.builtIn !== 'boolean' ||
        !Array.isArray(scene.routes) || !Array.isArray(scene.outputLevels)) {
        return `Invalid scene ${sceneIndex + 1}`;
      }
      if (sceneIds.indexOf(scene.id) >= 0) {
        return `Duplicate scene ID: ${scene.id}`;
      }
      sceneIds.push(scene.id);
      const sceneRouteKeys: string[] = [];
      for (let routeIndex = 0; routeIndex < scene.routes.length; routeIndex += 1) {
        const sceneRoute = scene.routes[routeIndex];
        const routeError = SonicMuxStore.validateRoute(sceneRoute, inputIds, outputIds);
        if (routeError.length > 0) {
          return `Invalid route in scene ${scene.id}: ${routeError}`;
        }
        const routeKey = SonicMuxStore.routeKey(sceneRoute.inputId, sceneRoute.outputId);
        if (sceneRouteKeys.indexOf(routeKey) >= 0) {
          return `Duplicate route in scene ${scene.id}: ${routeKey}`;
        }
        sceneRouteKeys.push(routeKey);
      }
      if (scene.outputLevels.length !== outputIds.length) {
        return `Scene ${scene.id} does not define every output level`;
      }
      const sceneLevelIds: string[] = [];
      for (let levelIndex = 0; levelIndex < scene.outputLevels.length; levelIndex += 1) {
        const level = scene.outputLevels[levelIndex];
        if (!level || outputIds.indexOf(level.portId) < 0 || typeof level.level !== 'number' ||
          !Number.isFinite(level.level) || level.level < 0 || level.level > 1.2 ||
          typeof level.muted !== 'boolean') {
          return `Invalid output level in scene ${scene.id}`;
        }
        if (sceneLevelIds.indexOf(level.portId) >= 0) {
          return `Duplicate output level in scene ${scene.id}: ${level.portId}`;
        }
        sceneLevelIds.push(level.portId);
      }
    }
    if (typeof snapshot.selectedSceneId !== 'string' || snapshot.selectedSceneId.length > 80 ||
      (snapshot.selectedSceneId !== 'custom' && sceneIds.indexOf(snapshot.selectedSceneId) < 0)) {
      return 'Selected scene does not exist';
    }
    return '';
  }

  static validateMeterFrame(frame: MeterFrame, ports: AudioPort[] = []): string {
    if (!frame || !Array.isArray(frame.meters) || frame.meters.length > 16 ||
      typeof frame.timestamp !== 'number' || !Number.isFinite(frame.timestamp) || frame.timestamp < 0 ||
      typeof frame.jitterMs !== 'number' || !Number.isFinite(frame.jitterMs) ||
      frame.jitterMs < 0 || frame.jitterMs > 60000 ||
      typeof frame.packetLoss !== 'number' || !Number.isFinite(frame.packetLoss) ||
      frame.packetLoss < 0 || frame.packetLoss > 1 ||
      typeof frame.driftMs !== 'number' || !Number.isFinite(frame.driftMs) ||
      Math.abs(frame.driftMs) > 60000) {
      return 'Meter frame header is invalid';
    }
    const portIds = ports.map((port: AudioPort): string => port.id);
    const meterIds: string[] = [];
    for (let index = 0; index < frame.meters.length; index += 1) {
      const meter = frame.meters[index];
      if (!meter || typeof meter.portId !== 'string' || meter.portId.length === 0 ||
        typeof meter.level !== 'number' || !Number.isFinite(meter.level) ||
        meter.level < 0 || meter.level > 1) {
        return `Meter value ${index + 1} is invalid`;
      }
      if (meterIds.indexOf(meter.portId) >= 0) {
        return `Duplicate meter port: ${meter.portId}`;
      }
      if (portIds.length > 0 && portIds.indexOf(meter.portId) < 0) {
        return `Meter references an unknown port: ${meter.portId}`;
      }
      meterIds.push(meter.portId);
    }
    return '';
  }

  static validatePort(port: AudioPort): string {
    if (!port || typeof port.id !== 'string' || port.id.length === 0 ||
      typeof port.name !== 'string' || typeof port.role !== 'string' ||
      typeof port.codec !== 'string' || typeof port.deviceId !== 'string' ||
      typeof port.deviceName !== 'string' ||
      typeof port.color !== 'string' || !Array.isArray(port.capabilities) ||
      port.id.length > 80 || port.name.length === 0 || port.name.length > 40 ||
      port.role.length > 120 || port.codec.length > 80 || port.deviceId.length > 128 ||
      port.deviceName.length > 120 ||
      port.color.length > 32 || port.capabilities.length > 16) {
      return 'required text or capabilities are missing';
    }
    if (!SonicMuxStore.isHexColor(port.color)) {
      return 'color must use #RRGGBB';
    }
    if (port.direction !== 'input' && port.direction !== 'output') {
      return 'direction must be input or output';
    }
    if (['bluetooth', 'usb', 'phone', 'analog', 'broadcast', 'network'].indexOf(port.kind) < 0) {
      return 'kind is unsupported';
    }
    if (['online', 'connecting', 'offline', 'degraded', 'permission'].indexOf(port.state) < 0) {
      return 'connection state is unsupported';
    }
    if (port.capabilities.indexOf('pair') >= 0 && port.state !== 'offline' &&
      port.deviceId.length === 0) {
      return 'paired or active audio accessories require a stable device identifier';
    }
    if (typeof port.slot !== 'number' || !Number.isFinite(port.slot) ||
      Math.floor(port.slot) !== port.slot || port.slot < 1 || port.slot > 8 ||
      typeof port.gain !== 'number' || !Number.isFinite(port.gain) ||
      port.gain < 0 || port.gain > 1.4 ||
      typeof port.level !== 'number' || !Number.isFinite(port.level) ||
      port.level < 0 || port.level > 1.2 ||
      typeof port.health !== 'number' || !Number.isFinite(port.health) ||
      port.health < 0 || port.health > 1 ||
      typeof port.latencyMs !== 'number' || !Number.isFinite(port.latencyMs) ||
      port.latencyMs < 0 || port.latencyMs > 60000 ||
      typeof port.meter !== 'number' || !Number.isFinite(port.meter) ||
      port.meter < 0 || port.meter > 1 ||
      typeof port.muted !== 'boolean') {
      return 'numeric or mute state is invalid';
    }
    for (let index = 0; index < port.capabilities.length; index += 1) {
      const capability = port.capabilities[index];
      if (typeof capability !== 'string' || capability.length === 0 || capability.length > 40) {
        return 'capabilities contain an invalid value';
      }
    }
    return '';
  }

  static formatGain(value: number): string {
    if (value < 0.01) {
      return '-inf dB';
    }
    const db = 20 * Math.log(value) / Math.LN10;
    return `${db >= 0 ? '+' : ''}${db.toFixed(1)} dB`;
  }

  static connectionLabel(state: ConnectionState): string {
    if (state === 'online') {
      return 'ONLINE';
    }
    if (state === 'connecting') {
      return 'CONNECTING';
    }
    if (state === 'degraded') {
      return 'WEAK';
    }
    if (state === 'permission') {
      return 'PERMISSION';
    }
    return 'OFFLINE';
  }

  private static port(id: string, name: string, direction: PortDirection, kind: PortKind,
    slot: number, role: string, codec: string, deviceId: string, deviceName: string, color: string, value: number,
    health: number, latencyMs: number, capabilities: string[], state: ConnectionState = 'online'): AudioPort {
    return {
      id: id,
      name: name,
      direction: direction,
      kind: kind,
      slot: slot,
      role: role,
      codec: codec,
      deviceId: deviceId,
      deviceName: deviceName,
      state: state,
      color: color,
      gain: direction === 'input' ? value : 1,
      level: direction === 'output' ? value : 1,
      muted: false,
      health: health,
      latencyMs: latencyMs,
      meter: 0,
      capabilities: capabilities
    };
  }

  private static route(inputId: string, outputId: string, gain: number): RouteState {
    return { inputId: inputId, outputId: outputId, enabled: true, gain: gain, muted: false, pending: false };
  }

  private static validateRoute(route: RouteState, inputIds: string[], outputIds: string[]): string {
    if (!route || inputIds.indexOf(route.inputId) < 0 || outputIds.indexOf(route.outputId) < 0) {
      return 'route references an unknown input or output';
    }
    if (typeof route.enabled !== 'boolean' || typeof route.muted !== 'boolean' ||
      typeof route.pending !== 'boolean' || typeof route.gain !== 'number' ||
      !Number.isFinite(route.gain) || route.gain < 0 || route.gain > 1.4) {
      return 'route state or gain is invalid';
    }
    if (route.pending) {
      return 'authoritative routes cannot contain a pending mutation';
    }
    return '';
  }

  private static isHexColor(value: string): boolean {
    if (value.length !== 7 || value.charAt(0) !== '#') {
      return false;
    }
    const digits = '0123456789abcdefABCDEF';
    for (let index = 1; index < value.length; index += 1) {
      if (digits.indexOf(value.charAt(index)) < 0) {
        return false;
      }
    }
    return true;
  }

  private static routeKey(inputId: string, outputId: string): string {
    return `${inputId.length}:${inputId}${outputId}`;
  }

  private static clonePort(port: AudioPort): AudioPort {
    return {
      id: port.id,
      name: port.name,
      direction: port.direction,
      kind: port.kind,
      slot: port.slot,
      role: port.role,
      codec: port.codec,
      deviceId: port.deviceId,
      deviceName: port.deviceName,
      state: port.state,
      color: port.color,
      gain: port.gain,
      level: port.level,
      muted: port.muted,
      health: port.health,
      latencyMs: port.latencyMs,
      meter: port.meter,
      capabilities: port.capabilities.slice()
    };
  }

  private static cloneRoute(route: RouteState, pending: boolean): RouteState {
    return {
      inputId: route.inputId,
      outputId: route.outputId,
      enabled: route.enabled,
      gain: route.gain,
      muted: route.muted,
      pending: pending
    };
  }

  private static cloneScene(scene: SceneState): SceneState {
    return {
      id: scene.id,
      name: scene.name,
      description: scene.description,
      mode: scene.mode,
      routes: scene.routes.map((route: RouteState) => SonicMuxStore.cloneRoute(route, false)),
      outputLevels: SonicMuxStore.cloneLevels(scene.outputLevels),
      builtIn: scene.builtIn
    };
  }

  private static cloneLevels(levels: PortLevelState[]): PortLevelState[] {
    return levels.map((level: PortLevelState): PortLevelState => {
      return { portId: level.portId, level: level.level, muted: level.muted };
    });
  }

  private static clamp(value: number, minimum: number, maximum: number): number {
    return Math.max(minimum, Math.min(maximum, value));
  }
}
