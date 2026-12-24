import {
  AudioPort,
  ControlEnvelope,
  DiscoveredHub,
  HubSnapshot,
  MeterFrame,
  PortLevelState,
  PortMeter,
  RouteState,
  SceneState,
  TransportEndpoint,
  TransportStatus
} from '../model/SonicMuxModels';
import { SonicMuxStore } from '../model/SonicMuxStore';
import { ProtocolCodec } from '../protocol/SonicMuxProtocol';
import {
  ControlTransport,
  DiscoveryListener,
  MessageListener,
  StatusListener,
  TransportEvents
} from './ControlTransport';

export class MockTransport implements ControlTransport {
  private messageListener: MessageListener = (message: ControlEnvelope): void => {};
  private statusListener: StatusListener = (status: TransportStatus): void => {};
  private discoveryListener: DiscoveryListener = (hubs: DiscoveredHub[]): void => {};
  private connected: boolean = false;
  private meterTimer: number = -1;
  private scanTimer: number = -1;
  private phase: number = 0;
  private snapshot: HubSnapshot = SonicMuxStore.createInitialSnapshot();

  getKind(): 'mock' {
    return 'mock';
  }

  getLabel(): string {
    return 'Simulation Hub';
  }

  setMessageListener(listener: MessageListener): void {
    this.messageListener = listener;
  }

  setStatusListener(listener: StatusListener): void {
    this.statusListener = listener;
  }

  setDiscoveryListener(listener: DiscoveryListener): void {
    this.discoveryListener = listener;
  }

  async connect(endpoint: TransportEndpoint): Promise<void> {
    this.statusListener(TransportEvents.status('mock', 'connecting', 'Simulation Hub', 'Preparing deterministic audio graph'));
    await this.wait(180);
    this.connected = true;
    this.statusListener(TransportEvents.status('mock', 'connected', 'Simulation Hub',
      endpoint.host.length > 0 ? `Local simulator via ${endpoint.host}` : 'In-app simulation is active'));
    this.emitHello();
    this.emitSnapshot();
    this.startMeters();
  }

  async disconnect(): Promise<void> {
    this.connected = false;
    this.stopMeters();
    this.stopScan();
    this.statusListener(TransportEvents.status('mock', 'idle', 'Simulation Hub', 'Simulation stopped'));
  }

  async send(message: ControlEnvelope): Promise<void> {
    if (!this.connected) {
      throw new Error('Mock transport is offline');
    }
    await this.wait(55);
    if (!this.connected) {
      throw new Error('Mock transport disconnected before command delivery');
    }
    const error = this.applyCommand(message);
    const ok = error.length === 0;
    this.emitAck(message.id, ok, ok ? 'Applied by simulator' : error);
    if (!ok) {
      this.emitError(message.id, error);
    }
  }

  async startScan(): Promise<void> {
    this.stopScan();
    this.statusListener(TransportEvents.status('mock', 'scanning', 'Simulation Hub', 'Scanning simulated Hub advertisements'));
    await this.wait(240);
    this.discoveryListener([
      { deviceId: 'SIM:53:F0:00:01', name: 'SonicMux Pocket Hub', rssi: -42 },
      { deviceId: 'SIM:53:F0:00:02', name: 'SonicMux Lab Hub', rssi: -68 }
    ]);
    this.scanTimer = setTimeout(() => {
      if (this.connected) {
        this.statusListener(TransportEvents.status('mock', 'connected', 'Simulation Hub', '2 simulated Hubs discovered'));
      }
      this.scanTimer = -1;
    }, 900);
  }

  stopScan(): void {
    if (this.scanTimer >= 0) {
      clearTimeout(this.scanTimer);
      this.scanTimer = -1;
    }
  }

  isConnected(): boolean {
    return this.connected;
  }

  private applyCommand(message: ControlEnvelope): string {
    if (message.type === 'hello' || message.type === 'state.get') {
      if (message.type === 'hello') {
        this.emitHello();
      }
      this.emitSnapshot();
      return '';
    }
    if (message.type === 'route.set') {
      const inputId = ProtocolCodec.stringValue(message.payload, 'input');
      const outputId = ProtocolCodec.stringValue(message.payload, 'output');
      if (!this.snapshot.routes.find((route: RouteState) => {
        return route.inputId === inputId && route.outputId === outputId;
      })) {
        return 'Unknown route';
      }
      const enabled = ProtocolCodec.booleanValue(message.payload, 'enabled');
      const gain = ProtocolCodec.numberValue(message.payload, 'gain', 0.72);
      this.snapshot.routes = SonicMuxStore.setRouteEnabled(this.snapshot.routes, inputId, outputId, enabled);
      this.snapshot.routes = SonicMuxStore.setRouteGain(this.snapshot.routes, inputId, outputId, gain);
      this.snapshot.selectedSceneId = 'custom';
      return '';
    }
    if (message.type === 'gain.set') {
      const inputId = ProtocolCodec.stringValue(message.payload, 'input');
      const outputId = ProtocolCodec.stringValue(message.payload, 'output');
      if (!this.snapshot.routes.find((route: RouteState) => {
        return route.inputId === inputId && route.outputId === outputId;
      })) {
        return 'Unknown route';
      }
      const gain = ProtocolCodec.numberValue(message.payload, 'gain', 0.72);
      this.snapshot.routes = SonicMuxStore.setRouteGain(this.snapshot.routes, inputId, outputId, gain);
      this.snapshot.selectedSceneId = 'custom';
      return '';
    }
    if (message.type === 'output.level') {
      const portId = ProtocolCodec.stringValue(message.payload, 'port');
      if (!this.snapshot.ports.find((port: AudioPort) => port.id === portId)) {
        return 'Unknown port';
      }
      const value = ProtocolCodec.numberValue(message.payload, 'value', 0.72);
      this.snapshot.ports = SonicMuxStore.setPortLevel(this.snapshot.ports, portId, value);
      this.snapshot.selectedSceneId = 'custom';
      return '';
    }
    if (message.type === 'mute.set') {
      const portId = ProtocolCodec.stringValue(message.payload, 'port');
      if (!this.snapshot.ports.find((port: AudioPort) => port.id === portId)) {
        return 'Unknown port';
      }
      const value = ProtocolCodec.booleanValue(message.payload, 'value');
      this.snapshot.ports = SonicMuxStore.setPortMuted(this.snapshot.ports, portId, value);
      this.snapshot.selectedSceneId = 'custom';
      return '';
    }
    if (message.type === 'scene.load') {
      const sceneId = ProtocolCodec.stringValue(message.payload, 'scene');
      const scene = this.snapshot.scenes.find((item: SceneState) => item.id === sceneId);
      if (scene) {
        this.snapshot.routes = SonicMuxStore.applyScene(
          SonicMuxStore.createEmptyRoutes(this.snapshot.ports), scene);
        scene.outputLevels.forEach((level) => {
          this.snapshot.ports = SonicMuxStore.setPortLevel(this.snapshot.ports, level.portId, level.level);
          this.snapshot.ports = SonicMuxStore.setPortMuted(this.snapshot.ports, level.portId, level.muted);
        });
        this.snapshot.selectedSceneId = scene.id;
        this.emitSnapshot();
        return '';
      }
      return 'Unknown scene';
    }
    if (message.type === 'scene.save') {
      this.saveCustomScene();
      this.emitSnapshot();
      return '';
    }
    if (message.type === 'device.connect' || message.type === 'device.pair') {
      const portId = ProtocolCodec.stringValue(message.payload, 'port');
      const port = this.snapshot.ports.find((item: AudioPort) => item.id === portId);
      if (!port || port.capabilities.indexOf('pair') < 0) {
        return `${message.type} requires a pair-capable port`;
      }
      const requestedId = ProtocolCodec.stringValue(message.payload, 'device').trim();
      if (requestedId.length === 0) {
        return 'Device identifier is required';
      }
      let deviceId = requestedId;
      let deviceName = port.deviceName;
      if (message.type === 'device.pair') {
        deviceId = requestedId === 'nearest' ? `mock:paired:${portId}` : requestedId;
        deviceName = requestedId === 'nearest' ? `Paired accessory ${port.slot}` : requestedId;
      } else if (port.deviceId.length === 0 || requestedId !== port.deviceId) {
        return 'Unknown paired device';
      }
      this.snapshot.ports = SonicMuxStore.setPortConnection(
        this.snapshot.ports, portId, 'online', deviceId, deviceName);
      this.emitPortStatus(portId);
      return '';
    }
    if (message.type === 'port.rename') {
      const portId = ProtocolCodec.stringValue(message.payload, 'port');
      const name = ProtocolCodec.stringValue(message.payload, 'name');
      if (!this.snapshot.ports.find((port: AudioPort) => port.id === portId) || name.trim().length === 0) {
        return 'Invalid port rename';
      }
      this.snapshot.ports = this.snapshot.ports.map((port: AudioPort): AudioPort => {
        if (port.id !== portId || name.length === 0) {
          return port;
        }
        const changed = SonicMuxStore.clonePorts([port])[0];
        changed.name = name.trim().substring(0, 40);
        return changed;
      });
      this.emitPortStatus(portId);
      return '';
    }
    if (message.type === 'device.scan' || message.type === 'scene.list') {
      this.emitSnapshot();
      return '';
    }
    return `Unsupported command: ${message.type}`;
  }

  private saveCustomScene(): void {
    const outputLevels = SonicMuxStore.outputs(this.snapshot.ports).map((port: AudioPort): PortLevelState => {
      return { portId: port.id, level: port.level, muted: port.muted };
    });
    const custom: SceneState = {
      id: 'custom',
      name: 'Custom',
      description: 'Saved from the current independent mixes.',
      mode: 'Sync',
      routes: SonicMuxStore.cloneRoutes(this.snapshot.routes),
      outputLevels: outputLevels,
      builtIn: false
    };
    this.snapshot.scenes = this.snapshot.scenes.filter((scene: SceneState) => scene.id !== 'custom');
    this.snapshot.scenes.push(custom);
    this.snapshot.selectedSceneId = custom.id;
  }

  private emitHello(): void {
    const payload: Record<string, Object> = {};
    payload['hub'] = this.snapshot.manifest.name;
    payload['model'] = this.snapshot.manifest.model;
    payload['firmware'] = this.snapshot.manifest.firmware;
    payload['protocol'] = this.snapshot.manifest.protocolVersion;
    this.messageListener(ProtocolCodec.event('hello.ok', payload));
  }

  private emitSnapshot(): void {
    const payload: Record<string, Object> = {};
    payload['snapshot'] = SonicMuxStore.cloneSnapshot(this.snapshot) as Object;
    this.messageListener(ProtocolCodec.event('state.snapshot', payload));
  }

  private emitAck(replyTo: string, ok: boolean, detail: string): void {
    const payload: Record<string, Object> = {};
    payload['replyTo'] = replyTo;
    payload['ok'] = ok;
    payload['detail'] = detail;
    this.messageListener(ProtocolCodec.event('ack', payload));
  }

  private emitError(replyTo: string, detail: string): void {
    const payload: Record<string, Object> = {};
    payload['code'] = 'COMMAND_REJECTED';
    payload['message'] = detail;
    payload['replyTo'] = replyTo;
    this.messageListener(ProtocolCodec.event('error', payload));
  }

  private emitPortStatus(portId: string): void {
    const port = this.snapshot.ports.find((item: AudioPort) => item.id === portId);
    if (!port) {
      return;
    }
    const payload: Record<string, Object> = {};
    payload['port'] = port as Object;
    this.messageListener(ProtocolCodec.event('port.status', payload));
  }

  private startMeters(): void {
    this.stopMeters();
    this.meterTimer = setInterval(() => {
      if (!this.connected) {
        return;
      }
      this.phase += 0.22;
      const meters: PortMeter[] = [];
      this.snapshot.ports.forEach((port: AudioPort, index: number) => {
        let level = 0;
        if (port.state === 'online' && !port.muted) {
          const wave = 0.5 + 0.5 * Math.sin(this.phase + index * 0.83);
          const pulse = 0.5 + 0.5 * Math.sin(this.phase * 2.7 + index * 0.41);
          level = Math.min(0.96, 0.08 + wave * 0.46 + pulse * 0.18);
          if (port.direction === 'output') {
            const hasRoute = this.snapshot.routes.find((route: RouteState) => {
              return route.outputId === port.id && route.enabled && !route.muted;
            });
            level = hasRoute ? level * port.level : 0.015;
          } else {
            level *= port.gain;
          }
        }
        meters.push({ portId: port.id, level: level });
      });
      const frame: MeterFrame = {
        timestamp: Date.now(),
        meters: meters,
        jitterMs: 6 + Math.round(3 * (0.5 + 0.5 * Math.sin(this.phase * 0.37))),
        packetLoss: 0.001 + 0.002 * (0.5 + 0.5 * Math.sin(this.phase * 0.21)),
        driftMs: 2 * Math.sin(this.phase * 0.18)
      };
      const payload: Record<string, Object> = {};
      payload['frame'] = frame as Object;
      this.messageListener(ProtocolCodec.event('meter', payload));
    }, 80);
  }

  private stopMeters(): void {
    if (this.meterTimer >= 0) {
      clearInterval(this.meterTimer);
      this.meterTimer = -1;
    }
  }

  private wait(milliseconds: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(() => resolve(), milliseconds);
    });
  }
}
