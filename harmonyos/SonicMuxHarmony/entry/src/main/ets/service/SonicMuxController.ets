import {
  AudioGatewayStatus,
  AudioPort,
  CommandDirection,
  CommandLogEntry,
  CommandStatus,
  ControlEnvelope,
  DiscoveredHub,
  HubSnapshot,
  MeterFrame,
  PendingMutation,
  RouteState,
  SceneState,
  TransportEndpoint,
  TransportStatus
} from '../model/SonicMuxModels';
import { SonicMuxStore } from '../model/SonicMuxStore';
import { ProtocolCodec, ProtocolPayloads, SONICMUX_PROTOCOL_VERSION } from '../protocol/SonicMuxProtocol';
import { ControlTransport } from '../transport/ControlTransport';
import { MockTransport } from '../transport/MockTransport';

export type ControllerListener = () => void;

export class SonicMuxController {
  snapshot: HubSnapshot = SonicMuxStore.createInitialSnapshot();
  meterFrame: MeterFrame = { timestamp: 0, meters: [], jitterMs: 0, packetLoss: 0, driftMs: 0 };
  transportStatus: TransportStatus = {
    kind: 'mock', state: 'idle', label: 'Simulation Hub', detail: 'Not connected', timestamp: Date.now()
  };
  discoveredHubs: DiscoveredHub[] = [];
  commandLog: CommandLogEntry[] = [];
  audioGateway: AudioGatewayStatus = {
    captureRequested: false,
    returnRequested: false,
    captureState: 'idle',
    returnState: 'idle',
    localRoute: 'Built-in speaker',
    sampleRate: 48000,
    jitterBufferMs: 30,
    detail: 'Phone audio gateway is ready for a real-device session.'
  };

  private transport: ControlTransport = new MockTransport();
  private listener: ControllerListener = (): void => {};
  private pending: Map<string, PendingMutation> = new Map<string, PendingMutation>();
  private routeGainBaselines: Map<string, number> = new Map<string, number>();
  private routeSceneBaselines: Map<string, string> = new Map<string, string>();
  private outputLevelBaselines: Map<string, number> = new Map<string, number>();
  private outputSceneBaselines: Map<string, string> = new Map<string, string>();
  private visualsActive: boolean = true;
  private desiredEndpoint: TransportEndpoint | undefined = undefined;
  private reconnectTimer: number = -1;
  private reconnectAttempt: number = 0;
  private reconnecting: boolean = false;
  private shouldReconnect: boolean = false;
  private snapshotRefreshNeeded: boolean = false;
  private helloReady: boolean = false;
  private protocolReady: boolean = false;
  private protocolErrorDetail: string = '';
  private connectionEpoch: number = 0;
  private snapshotRevision: number = 0;

  constructor() {
    this.bindTransport(this.transport);
  }

  setListener(listener: ControllerListener): void {
    this.listener = listener;
  }

  setVisualsActive(active: boolean, refreshState: boolean = active): void {
    this.visualsActive = active;
    if (!active) {
      this.discardTransientEdits();
    }
    if (refreshState && this.canControl()) {
      if (this.pending.size > 0) {
        this.snapshotRefreshNeeded = true;
      } else {
        this.sendSimple('state.get', ProtocolPayloads.empty(), false);
      }
    }
  }

  async start(): Promise<void> {
    const endpoint: TransportEndpoint = { host: 'in-app', port: 0, deviceId: 'simulation' };
    await this.connectWithHandshake(endpoint);
  }

  async replaceTransport(transport: ControlTransport, endpoint: TransportEndpoint): Promise<void> {
    this.disableReconnect();
    this.clearPending('Transport changed');
    await this.transport.disconnect();
    this.transport = transport;
    this.discoveredHubs = [];
    this.bindTransport(this.transport);
    await this.connectWithHandshake(endpoint);
  }

  async prepareTransport(transport: ControlTransport): Promise<void> {
    this.disableReconnect();
    this.clearPending('Transport changed');
    await this.transport.disconnect();
    this.transport = transport;
    this.discoveredHubs = [];
    this.bindTransport(this.transport);
    this.listener();
  }

  async connectPrepared(endpoint: TransportEndpoint): Promise<void> {
    this.disableReconnect();
    this.transport.stopScan();
    await this.connectWithHandshake(endpoint);
  }

  async stop(): Promise<void> {
    this.disableReconnect();
    this.clearPending('Controller stopped');
    await this.transport.disconnect();
  }

  async scanForHubs(): Promise<void> {
    this.discoveredHubs = [];
    this.listener();
    await this.transport.startScan();
  }

  toggleRoute(inputId: string, outputId: string): void {
    this.discardTransientEdits();
    const route = this.route(inputId, outputId);
    if (!route || !this.canControl() ||
      this.isMutationBlocked(this.routeTargetKey(inputId, outputId))) {
      return;
    }
    const previousSceneId = this.snapshot.selectedSceneId;
    const enabled = !route.enabled;
    this.snapshot.routes = SonicMuxStore.setRouteEnabled(this.snapshot.routes, inputId, outputId, enabled, true);
    this.snapshot.selectedSceneId = 'custom';
    const command = ProtocolCodec.create('route.set', ProtocolPayloads.route(inputId, outputId, enabled, route.gain));
    this.queueMutation(command, 'route.enabled', inputId, outputId, '', route.enabled, route.gain,
      [], [], previousSceneId);
  }

  setRouteGain(inputId: string, outputId: string, value: number, commit: boolean): void {
    const route = this.route(inputId, outputId);
    if (!route || !this.canControl() ||
      this.isMutationBlocked(this.routeTargetKey(inputId, outputId))) {
      return;
    }
    const key = this.routeTargetKey(inputId, outputId);
    if (!this.routeGainBaselines.has(key)) {
      this.routeGainBaselines.set(key, route.gain);
      this.routeSceneBaselines.set(key, this.snapshot.selectedSceneId);
    }
    const previous = this.routeGainBaselines.get(key) as number;
    const previousSceneId = this.routeSceneBaselines.get(key) as string;
    this.snapshot.routes = SonicMuxStore.setRouteGain(this.snapshot.routes, inputId, outputId, value, commit);
    this.snapshot.selectedSceneId = 'custom';
    if (!commit) {
      this.listener();
      return;
    }
    this.routeGainBaselines.delete(key);
    this.routeSceneBaselines.delete(key);
    const command = ProtocolCodec.create('gain.set', ProtocolPayloads.routeGain(inputId, outputId, value));
    this.queueMutation(command, 'route.gain', inputId, outputId, '', route.enabled, previous,
      [], [], previousSceneId);
  }

  setOutputLevel(portId: string, value: number, commit: boolean): void {
    const port = this.snapshot.ports.find((item: AudioPort) => item.id === portId);
    if (!port || !this.canControl() || this.isMutationBlocked(`port:${portId}`)) {
      return;
    }
    if (!this.outputLevelBaselines.has(portId)) {
      this.outputLevelBaselines.set(portId, port.level);
      this.outputSceneBaselines.set(portId, this.snapshot.selectedSceneId);
    }
    const previous = this.outputLevelBaselines.get(portId) as number;
    const previousSceneId = this.outputSceneBaselines.get(portId) as string;
    this.snapshot.ports = SonicMuxStore.setPortLevel(this.snapshot.ports, portId, value);
    this.snapshot.selectedSceneId = 'custom';
    if (!commit) {
      this.listener();
      return;
    }
    this.outputLevelBaselines.delete(portId);
    this.outputSceneBaselines.delete(portId);
    const command = ProtocolCodec.create('output.level', ProtocolPayloads.portLevel(portId, value));
    this.queueMutation(command, 'port.level', '', '', portId, port.muted, previous,
      [], [], previousSceneId);
  }

  togglePortMute(portId: string): void {
    this.discardTransientEdits();
    const port = this.snapshot.ports.find((item: AudioPort) => item.id === portId);
    if (!port || !this.canControl() || this.isMutationBlocked(`port:${portId}`)) {
      return;
    }
    const previousSceneId = this.snapshot.selectedSceneId;
    const muted = !port.muted;
    this.snapshot.ports = SonicMuxStore.setPortMuted(this.snapshot.ports, portId, muted);
    this.snapshot.selectedSceneId = 'custom';
    const command = ProtocolCodec.create('mute.set', ProtocolPayloads.mute(portId, muted));
    this.queueMutation(command, 'port.mute', '', '', portId, port.muted, port.level,
      [], [], previousSceneId);
  }

  loadScene(sceneId: string): void {
    this.discardTransientEdits();
    const scene = this.snapshot.scenes.find((item: SceneState) => item.id === sceneId);
    if (!scene || !this.canControl() || this.pending.size > 0) {
      return;
    }
    const previousRoutes = SonicMuxStore.cloneRoutes(this.snapshot.routes);
    const previousPorts = SonicMuxStore.clonePorts(this.snapshot.ports);
    const previousSceneId = this.snapshot.selectedSceneId;
    this.snapshot.routes = SonicMuxStore.applyScene(SonicMuxStore.createEmptyRoutes(this.snapshot.ports), scene);
    scene.outputLevels.forEach((level) => {
      this.snapshot.ports = SonicMuxStore.setPortLevel(this.snapshot.ports, level.portId, level.level);
      this.snapshot.ports = SonicMuxStore.setPortMuted(this.snapshot.ports, level.portId, level.muted);
    });
    this.snapshot.selectedSceneId = scene.id;
    const command = ProtocolCodec.create('scene.load', ProtocolPayloads.scene(scene.id));
    this.queueMutation(command, 'scene.load', '', '', '', false, 0,
      previousRoutes, previousPorts, previousSceneId);
  }

  saveScene(): void {
    this.discardTransientEdits();
    if (!this.canControl() || this.pending.size > 0) {
      return;
    }
    const command = ProtocolCodec.create('scene.save', ProtocolPayloads.scene('custom'));
    this.queueMutation(command, 'scene.save', '', '', '', false, 0,
      [], [], this.snapshot.selectedSceneId);
  }

  connectDevice(portId: string, deviceId: string): void {
    if (!this.canControl() || deviceId.trim().length === 0 ||
      this.isMutationBlocked(`port:${portId}`)) {
      return;
    }
    const command = ProtocolCodec.create('device.connect', ProtocolPayloads.device(portId, deviceId));
    this.queueMutation(command, 'device.connect', '', '', portId, false, 0,
      [], [], this.snapshot.selectedSceneId);
  }

  pairDevice(portId: string): void {
    if (!this.canControl() || this.isMutationBlocked(`port:${portId}`)) {
      return;
    }
    const command = ProtocolCodec.create('device.pair', ProtocolPayloads.device(portId, 'nearest'));
    this.queueMutation(command, 'device.pair', '', '', portId, false, 0,
      [], [], this.snapshot.selectedSceneId);
  }

  scanAudioDevices(): void {
    if (!this.canControl() || this.isMutationBlocked('device:scan')) {
      return;
    }
    const command = ProtocolCodec.create('device.scan', ProtocolPayloads.scanDevices());
    this.queueMutation(command, 'device.scan', '', '', '', false, 0,
      [], [], this.snapshot.selectedSceneId);
  }

  renamePort(portId: string, name: string): void {
    const safeName = name.trim();
    if (!this.canControl() || safeName.length === 0 ||
      this.isMutationBlocked(`port:${portId}`)) {
      return;
    }
    const command = ProtocolCodec.create('port.rename', ProtocolPayloads.renamePort(portId, safeName));
    this.queueMutation(command, 'port.rename', '', '', portId, false, 0,
      [], [], this.snapshot.selectedSceneId);
  }

  setCaptureRequested(enabled: boolean): void {
    this.audioGateway.captureRequested = enabled;
    this.audioGateway.captureState = enabled ? 'permission' : 'idle';
    this.audioGateway.detail = enabled ?
      'Waiting for the HarmonyOS playback-capture consent dialog on a real device.' :
      'Phone playback capture is stopped.';
    this.listener();
  }

  setReturnRequested(enabled: boolean): void {
    this.audioGateway.returnRequested = enabled;
    this.audioGateway.returnState = enabled ? 'buffering' : 'idle';
    this.audioGateway.detail = enabled ?
      'Waiting for SMX1 UDP packets from the Hub.' : 'Phone return playback is stopped.';
    this.listener();
  }

  updateAudioGateway(status: AudioGatewayStatus): void {
    this.audioGateway = status;
    this.listener();
  }

  discardTransientEdits(): void {
    if (this.revertTransientEdits()) {
      this.listener();
    }
  }

  markPermissionDenied(permission: string): void {
    this.transportStatus = {
      kind: this.transport.getKind(),
      state: 'error',
      label: this.transport.getLabel(),
      detail: `${permission} permission was denied`,
      timestamp: Date.now()
    };
    this.addLog('local', 'permission.denied', permission, 'error', `permission-${Date.now()}`);
    this.listener();
  }

  route(inputId: string, outputId: string): RouteState | undefined {
    return this.snapshot.routes.find((item: RouteState) => item.inputId === inputId && item.outputId === outputId);
  }

  isControlReady(): boolean {
    return this.canControl();
  }

  private bindTransport(transport: ControlTransport): void {
    transport.setMessageListener((message: ControlEnvelope) => {
      if (transport === this.transport) {
        this.handleMessage(message);
      }
    });
    transport.setStatusListener((status: TransportStatus) => {
      if (transport !== this.transport) {
        return;
      }
      this.transportStatus = status;
      if (status.state === 'connected') {
        if (this.reconnectTimer >= 0) {
          clearTimeout(this.reconnectTimer);
          this.reconnectTimer = -1;
        }
      } else if (status.state === 'idle' || status.state === 'error') {
        this.helloReady = false;
        this.protocolReady = false;
        if (this.shouldReconnect && this.desiredEndpoint) {
          this.clearPending('Transport disconnected');
          this.scheduleReconnect();
        }
      }
      this.addLog('local', 'transport', `${status.label}: ${status.detail}`,
        status.state === 'error' ? 'error' : 'ok', `transport-${status.timestamp}`);
      this.listener();
    });
    transport.setDiscoveryListener((hubs: DiscoveredHub[]) => {
      if (transport !== this.transport) {
        return;
      }
      this.discoveredHubs = hubs;
      this.addLog('rx', 'device.scan.result', `${hubs.length} Hub candidates`, 'ok', `scan-${Date.now()}`);
      this.listener();
    });
  }

  private queueMutation(command: ControlEnvelope, kind: string, inputId: string, outputId: string,
    portId: string, previousBoolean: boolean, previousNumber: number, previousRoutes: RouteState[],
    previousPorts: AudioPort[], previousSceneId: string): void {
    const mutation: PendingMutation = {
      command: command,
      kind: kind,
      inputId: inputId,
      outputId: outputId,
      portId: portId,
      previousBoolean: previousBoolean,
      previousNumber: previousNumber,
      previousRoutes: previousRoutes,
      previousPorts: previousPorts,
      previousSceneId: previousSceneId,
      retries: 0,
      timerId: -1
    };
    this.pending.set(command.id, mutation);
    this.addLog('tx', command.type, this.commandSummary(command), 'pending', command.id);
    this.listener();
    this.transmit(mutation);
  }

  private async sendSimple(type: string, payload: Record<string, Object>, tracked: boolean): Promise<void> {
    const command = ProtocolCodec.create(type, payload);
    this.addLog('tx', type, this.commandSummary(command), tracked ? 'pending' : 'ok', command.id);
    this.listener();
    try {
      await this.transport.send(command);
    } catch (error) {
      this.addLog('local', 'transport.error', `${error}`, 'error', `error-${Date.now()}`);
      this.listener();
    }
  }

  private async transmit(mutation: PendingMutation): Promise<void> {
    mutation.timerId = setTimeout(() => this.handleTimeout(mutation.command.id), 1000);
    this.pending.set(mutation.command.id, mutation);
    try {
      await this.transport.send(mutation.command);
    } catch (error) {
      this.failMutation(mutation.command.id, `${error}`);
    }
  }

  private handleTimeout(commandId: string): void {
    const mutation = this.pending.get(commandId);
    if (!mutation) {
      return;
    }
    if (mutation.retries < 2 && this.transport.isConnected()) {
      mutation.retries += 1;
      mutation.timerId = -1;
      this.pending.set(commandId, mutation);
      this.transmit(mutation);
      return;
    }
    this.failMutation(commandId, 'No ACK after 3 attempts');
  }

  private failMutation(commandId: string, detail: string, reconcile: boolean = true): void {
    const mutation = this.pending.get(commandId);
    if (!mutation) {
      return;
    }
    if (mutation.timerId >= 0) {
      clearTimeout(mutation.timerId);
    }
    if (mutation.kind === 'route.enabled') {
      this.snapshot.routes = SonicMuxStore.setRouteEnabled(this.snapshot.routes, mutation.inputId,
        mutation.outputId, mutation.previousBoolean, false);
    } else if (mutation.kind === 'route.gain') {
      this.snapshot.routes = SonicMuxStore.setRouteGain(this.snapshot.routes, mutation.inputId,
        mutation.outputId, mutation.previousNumber, false);
    } else if (mutation.kind === 'port.level') {
      this.snapshot.ports = SonicMuxStore.setPortLevel(this.snapshot.ports, mutation.portId, mutation.previousNumber);
    } else if (mutation.kind === 'port.mute') {
      this.snapshot.ports = SonicMuxStore.setPortMuted(this.snapshot.ports, mutation.portId,
        mutation.previousBoolean);
    } else if (mutation.kind === 'scene.load') {
      this.snapshot.routes = SonicMuxStore.cloneRoutes(mutation.previousRoutes);
      this.snapshot.ports = SonicMuxStore.clonePorts(mutation.previousPorts);
      this.snapshot.selectedSceneId = mutation.previousSceneId;
    }
    if (mutation.kind === 'route.enabled' || mutation.kind === 'route.gain' ||
      mutation.kind === 'port.level' || mutation.kind === 'port.mute') {
      this.snapshot.selectedSceneId = SonicMuxStore.matchingSceneId(
        this.snapshot.ports, this.snapshot.routes, this.snapshot.scenes);
    }
    this.pending.delete(commandId);
    this.updateLog(commandId, 'error', detail);
    this.listener();
    if (reconcile && this.transport.isConnected()) {
      this.snapshotRefreshNeeded = true;
    }
    this.refreshSnapshotIfNeeded();
  }

  private handleMessage(message: ControlEnvelope): void {
    if (message.type !== 'meter') {
      this.addLog('rx', message.type, this.commandSummary(message), 'ok', message.id);
    }
    if (message.type === 'hello.ok') {
      const protocol = ProtocolCodec.numberValue(message.payload, 'protocol', -1);
      if (protocol !== SONICMUX_PROTOCOL_VERSION) {
        this.helloReady = false;
        this.protocolReady = false;
        this.setProtocolError(`Hub protocol v${protocol} is incompatible with App protocol v${SONICMUX_PROTOCOL_VERSION}`);
        this.disableReconnect();
        this.clearPending('Hub protocol is incompatible');
      } else {
        this.helloReady = true;
      }
    } else if (message.type === 'ack') {
      const replyTo = ProtocolCodec.stringValue(message.payload, 'replyTo');
      const ok = ProtocolCodec.booleanValue(message.payload, 'ok');
      if (ok) {
        this.settleMutation(replyTo);
      } else {
        this.failMutation(replyTo, ProtocolCodec.stringValue(message.payload, 'detail', 'Hub rejected command'));
      }
    } else if (message.type === 'state.snapshot' && this.helloReady) {
      const raw = message.payload['snapshot'];
      if (raw) {
        try {
          const candidate = raw as HubSnapshot;
          const validation = SonicMuxStore.validateSnapshot(candidate);
          if (validation.length > 0) {
            this.setProtocolError(validation);
          } else if (this.pending.size > 0) {
            this.snapshotRefreshNeeded = true;
          } else {
            this.snapshot = SonicMuxStore.cloneSnapshot(candidate);
            this.snapshotRevision += 1;
            this.protocolReady = true;
          }
        } catch (error) {
          this.setProtocolError(`Malformed Hub snapshot: ${error}`);
        }
      } else {
        this.setProtocolError('Hub snapshot payload is missing');
      }
    } else if (message.type === 'meter' && this.protocolReady && this.visualsActive) {
      const raw = message.payload['frame'];
      if (raw) {
        const frame = raw as MeterFrame;
        const validation = SonicMuxStore.validateMeterFrame(frame, this.snapshot.ports);
        if (validation.length > 0) {
          this.setProtocolError(validation);
        } else {
          this.meterFrame = frame;
          this.snapshot.ports = SonicMuxStore.applyMeterFrame(this.snapshot.ports, this.meterFrame);
        }
      }
    } else if (message.type === 'port.status' && this.protocolReady) {
      const raw = message.payload['port'];
      if (raw) {
        const changed = raw as AudioPort;
        const validation = SonicMuxStore.validatePort(changed);
        const current = this.snapshot.ports.find((port: AudioPort) => port.id === changed.id);
        if (validation.length > 0 || !current || current.direction !== changed.direction) {
          this.setProtocolError(validation.length > 0 ? validation : 'Port status references an unknown port');
        } else if (this.isMutationBlocked(`port:${changed.id}`)) {
          this.snapshotRefreshNeeded = true;
        } else {
          const safeChanged = SonicMuxStore.clonePorts([changed])[0];
          this.snapshot.ports = this.snapshot.ports.map((port: AudioPort): AudioPort => {
            return port.id === safeChanged.id ? safeChanged : port;
          });
        }
      }
    } else if (message.type === 'error') {
      const detail = ProtocolCodec.stringValue(message.payload, 'message', 'Hub error');
      const replyTo = ProtocolCodec.stringValue(message.payload, 'replyTo');
      if (replyTo.length > 0) {
        this.failMutation(replyTo, detail);
      }
      this.transportStatus = {
        kind: this.transport.getKind(),
        state: 'error',
        label: this.transport.getLabel(),
        detail: detail,
        timestamp: Date.now()
      };
    }
    this.listener();
  }

  private setProtocolError(detail: string): void {
    this.helloReady = false;
    this.protocolReady = false;
    this.protocolErrorDetail = detail;
    this.transportStatus = {
      kind: this.transport.getKind(),
      state: 'error',
      label: this.transport.getLabel(),
      detail: detail,
      timestamp: Date.now()
    };
    this.addLog('local', 'protocol.error', detail, 'error', `protocol-${Date.now()}`);
    this.clearPending('Protocol validation failed');
  }

  private async connectWithHandshake(endpoint: TransportEndpoint): Promise<void> {
    const transport = this.transport;
    const epoch = this.connectionEpoch + 1;
    this.connectionEpoch = epoch;
    this.helloReady = false;
    this.protocolReady = false;
    this.protocolErrorDetail = '';
    this.desiredEndpoint = {
      host: endpoint.host,
      port: endpoint.port,
      deviceId: endpoint.deviceId
    };
    this.shouldReconnect = true;
    try {
      await transport.connect(this.desiredEndpoint);
      this.ensureCurrentConnection(epoch, transport);
      await this.sendRequired(transport, 'hello',
        ProtocolPayloads.hello('sonicmux-harmony', this.transport.getKind()));
      await this.waitForHandshake(epoch, transport, (): boolean => this.helloReady,
        'Hub did not return a compatible hello.ok within 1 second');
      const snapshotRevision = this.snapshotRevision;
      await this.sendRequired(transport, 'state.get', ProtocolPayloads.empty());
      await this.waitForHandshake(epoch, transport,
        (): boolean => this.protocolReady && this.snapshotRevision > snapshotRevision,
        'Hub did not return a valid state.snapshot within 1 second');
      this.reconnectAttempt = 0;
      this.reconnecting = false;
    } catch (error) {
      const detail = `${error}`;
      try {
        await transport.disconnect();
      } catch (disconnectError) {
        console.warn(`Reconnect cleanup ignored: ${disconnectError}`);
      }
      const isCurrent = epoch === this.connectionEpoch && transport === this.transport;
      if (isCurrent && this.protocolErrorDetail.length === 0) {
        this.transportStatus = {
          kind: transport.getKind(),
          state: 'error',
          label: transport.getLabel(),
          detail: detail,
          timestamp: Date.now()
        };
        this.addLog('local', 'handshake.error', detail, 'error', `handshake-${Date.now()}`);
        this.listener();
      }
      if (isCurrent) {
        this.scheduleReconnect();
      }
      throw new Error(detail);
    }
  }

  private ensureCurrentConnection(epoch: number, transport: ControlTransport): void {
    if (epoch !== this.connectionEpoch || transport !== this.transport || !this.shouldReconnect) {
      throw new Error('Connection attempt was superseded');
    }
    if (!transport.isConnected()) {
      throw new Error(this.transportStatus.detail.length > 0 ?
        this.transportStatus.detail : 'Hub transport disconnected during handshake');
    }
  }

  private async waitForHandshake(epoch: number, transport: ControlTransport,
    predicate: () => boolean, timeoutDetail: string): Promise<void> {
    const deadline = Date.now() + 1000;
    while (Date.now() < deadline) {
      this.ensureCurrentConnection(epoch, transport);
      if (this.protocolErrorDetail.length > 0) {
        throw new Error(this.protocolErrorDetail);
      }
      if (predicate()) {
        return;
      }
      await new Promise<void>((resolve) => setTimeout(() => resolve(), 25));
    }
    throw new Error(timeoutDetail);
  }

  private async sendRequired(transport: ControlTransport,
    type: string, payload: Record<string, Object>): Promise<void> {
    const command = ProtocolCodec.create(type, payload);
    this.addLog('tx', type, this.commandSummary(command), 'ok', command.id);
    this.listener();
    await transport.send(command);
  }

  private scheduleReconnect(): void {
    if (!this.shouldReconnect || !this.desiredEndpoint || this.reconnecting || this.reconnectTimer >= 0) {
      return;
    }
    const exponent = Math.min(4, this.reconnectAttempt);
    const delay = Math.min(8000, 500 * Math.pow(2, exponent));
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      if (!this.shouldReconnect || !this.desiredEndpoint) {
        return;
      }
      const endpoint: TransportEndpoint = {
        host: this.desiredEndpoint.host,
        port: this.desiredEndpoint.port,
        deviceId: this.desiredEndpoint.deviceId
      };
      this.reconnecting = true;
      this.reconnectAttempt += 1;
      this.addLog('local', 'transport.reconnect', `Attempt ${this.reconnectAttempt}`, 'pending',
        `reconnect-${Date.now()}`);
      this.listener();
      this.connectWithHandshake(endpoint).then(() => {
        this.reconnecting = false;
        this.listener();
      }).catch((error: Error) => {
        this.reconnecting = false;
        this.addLog('local', 'transport.reconnect', error.message, 'error', `reconnect-${Date.now()}`);
        this.listener();
        this.scheduleReconnect();
      });
    }, delay);
  }

  private disableReconnect(): void {
    this.connectionEpoch += 1;
    this.helloReady = false;
    this.protocolReady = false;
    this.shouldReconnect = false;
    this.desiredEndpoint = undefined;
    this.reconnecting = false;
    this.reconnectAttempt = 0;
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }

  private settleMutation(commandId: string): void {
    const mutation = this.pending.get(commandId);
    if (!mutation) {
      return;
    }
    if (mutation.timerId >= 0) {
      clearTimeout(mutation.timerId);
    }
    if (mutation.inputId.length > 0 && mutation.outputId.length > 0) {
      this.snapshot.routes = SonicMuxStore.settleRoute(this.snapshot.routes, mutation.inputId, mutation.outputId);
    }
    this.pending.delete(commandId);
    this.updateLog(commandId, 'ok', 'Hub ACK');
    this.refreshSnapshotIfNeeded();
  }

  private clearPending(detail: string): void {
    this.snapshotRefreshNeeded = false;
    this.revertTransientEdits();
    const commandIds: string[] = [];
    this.pending.forEach((mutation: PendingMutation) => commandIds.push(mutation.command.id));
    commandIds.forEach((commandId: string) => this.failMutation(commandId, detail, false));
    this.routeGainBaselines.clear();
    this.routeSceneBaselines.clear();
    this.outputLevelBaselines.clear();
    this.outputSceneBaselines.clear();
    this.snapshotRefreshNeeded = false;
  }

  private isMutationBlocked(targetKey: string): boolean {
    let blocked = false;
    this.pending.forEach((mutation: PendingMutation) => {
      const pendingTarget = this.mutationTarget(mutation);
      if (pendingTarget === targetKey || pendingTarget === 'scene:global') {
        blocked = true;
      }
    });
    return blocked;
  }

  private mutationTarget(mutation: PendingMutation): string {
    if (mutation.kind === 'route.enabled' || mutation.kind === 'route.gain') {
      return this.routeTargetKey(mutation.inputId, mutation.outputId);
    }
    if (mutation.kind === 'scene.load' || mutation.kind === 'scene.save') {
      return 'scene:global';
    }
    if (mutation.kind === 'device.scan') {
      return 'device:scan';
    }
    return `port:${mutation.portId}`;
  }

  private routeTargetKey(inputId: string, outputId: string): string {
    return `route:${inputId.length}:${inputId}${outputId}`;
  }

  private revertTransientEdits(): boolean {
    if (this.routeGainBaselines.size === 0 && this.outputLevelBaselines.size === 0) {
      return false;
    }
    const routes = SonicMuxStore.cloneRoutes(this.snapshot.routes);
    routes.forEach((route: RouteState) => {
      const key = this.routeTargetKey(route.inputId, route.outputId);
      if (this.routeGainBaselines.has(key)) {
        route.gain = this.routeGainBaselines.get(key) as number;
        route.pending = false;
      }
    });
    const ports = SonicMuxStore.clonePorts(this.snapshot.ports);
    ports.forEach((port: AudioPort) => {
      if (this.outputLevelBaselines.has(port.id)) {
        port.level = this.outputLevelBaselines.get(port.id) as number;
      }
    });
    this.snapshot.routes = routes;
    this.snapshot.ports = ports;
    this.routeGainBaselines.clear();
    this.routeSceneBaselines.clear();
    this.outputLevelBaselines.clear();
    this.outputSceneBaselines.clear();
    this.snapshot.selectedSceneId = SonicMuxStore.matchingSceneId(
      this.snapshot.ports, this.snapshot.routes, this.snapshot.scenes);
    return true;
  }

  private refreshSnapshotIfNeeded(): void {
    if (!this.snapshotRefreshNeeded || this.pending.size > 0 || !this.canControl()) {
      return;
    }
    this.snapshotRefreshNeeded = false;
    this.sendSimple('state.get', ProtocolPayloads.empty(), false);
  }

  private canControl(): boolean {
    return this.protocolReady && this.transport.isConnected();
  }

  private commandSummary(message: ControlEnvelope): string {
    if (message.type === 'route.set' || message.type === 'gain.set') {
      return `${ProtocolCodec.stringValue(message.payload, 'input')} -> ${ProtocolCodec.stringValue(message.payload, 'output')}`;
    }
    if (message.type === 'output.level' || message.type === 'mute.set') {
      return ProtocolCodec.stringValue(message.payload, 'port');
    }
    if (message.type === 'scene.load' || message.type === 'scene.save') {
      return ProtocolCodec.stringValue(message.payload, 'scene');
    }
    return this.transport.getLabel();
  }

  private addLog(direction: CommandDirection, type: string, summary: string,
    status: CommandStatus, id: string): void {
    const entry: CommandLogEntry = {
      id: id,
      direction: direction,
      type: type,
      summary: summary,
      timestamp: Date.now(),
      status: status
    };
    const next: CommandLogEntry[] = [entry];
    this.commandLog.forEach((item: CommandLogEntry) => {
      if (next.length < 30 && item.id !== id) {
        next.push(item);
      }
    });
    this.commandLog = next;
  }

  private updateLog(id: string, status: CommandStatus, summary: string): void {
    this.commandLog = this.commandLog.map((entry: CommandLogEntry): CommandLogEntry => {
      if (entry.id === id) {
        return {
          id: entry.id,
          direction: entry.direction,
          type: entry.type,
          summary: summary,
          timestamp: entry.timestamp,
          status: status
        };
      }
      return entry;
    });
  }
}
