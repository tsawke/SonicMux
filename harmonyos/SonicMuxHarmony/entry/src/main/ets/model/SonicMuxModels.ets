export type PortDirection = 'input' | 'output';
export type PortKind = 'bluetooth' | 'usb' | 'phone' | 'analog' | 'broadcast' | 'network';
export type ConnectionState = 'online' | 'connecting' | 'offline' | 'degraded' | 'permission';
export type TransportKind = 'mock' | 'tcp' | 'ble';
export type TransportState = 'idle' | 'scanning' | 'connecting' | 'connected' | 'error';
export type SonicMuxMode = 'Low Latency' | 'Sync' | 'Broadcast' | 'Call';
export type CommandDirection = 'tx' | 'rx' | 'local';
export type CommandStatus = 'pending' | 'ok' | 'error';

export interface AudioPort {
  id: string;
  name: string;
  direction: PortDirection;
  kind: PortKind;
  slot: number;
  role: string;
  codec: string;
  deviceId: string;
  deviceName: string;
  state: ConnectionState;
  color: string;
  gain: number;
  level: number;
  muted: boolean;
  health: number;
  latencyMs: number;
  meter: number;
  capabilities: string[];
}

export interface RouteState {
  inputId: string;
  outputId: string;
  enabled: boolean;
  gain: number;
  muted: boolean;
  pending: boolean;
}

export interface SceneState {
  id: string;
  name: string;
  description: string;
  mode: SonicMuxMode;
  routes: RouteState[];
  outputLevels: PortLevelState[];
  builtIn: boolean;
}

export interface PortLevelState {
  portId: string;
  level: number;
  muted: boolean;
}

export interface HubManifest {
  hubId: string;
  name: string;
  model: string;
  firmware: string;
  protocolVersion: number;
  maxInputs: number;
  maxOutputs: number;
  supportsBleControl: boolean;
  supportsTcpDebug: boolean;
  supportsPhoneGateway: boolean;
}

export interface HubSnapshot {
  manifest: HubManifest;
  ports: AudioPort[];
  routes: RouteState[];
  scenes: SceneState[];
  selectedSceneId: string;
}

export interface PortMeter {
  portId: string;
  level: number;
}

export interface MeterFrame {
  timestamp: number;
  meters: PortMeter[];
  jitterMs: number;
  packetLoss: number;
  driftMs: number;
}

export interface TelemetrySummary {
  activeRoutes: number;
  totalRoutes: number;
  averageLatencyMs: number;
  weakPorts: number;
  jitterMs: number;
  packetLoss: number;
}

export interface SchedulerAdvice {
  mode: SonicMuxMode;
  title: string;
  reason: string;
  risk: string;
}

export interface ControlEnvelope {
  v: number;
  id: string;
  type: string;
  payload: Record<string, Object>;
}

export interface TransportStatus {
  kind: TransportKind;
  state: TransportState;
  label: string;
  detail: string;
  timestamp: number;
}

export interface TransportEndpoint {
  host: string;
  port: number;
  deviceId: string;
}

export interface DiscoveredHub {
  deviceId: string;
  name: string;
  rssi: number;
}

export interface CommandLogEntry {
  id: string;
  direction: CommandDirection;
  type: string;
  summary: string;
  timestamp: number;
  status: CommandStatus;
}

export interface AudioGatewayStatus {
  captureRequested: boolean;
  returnRequested: boolean;
  captureState: 'idle' | 'permission' | 'streaming' | 'unavailable';
  returnState: 'idle' | 'buffering' | 'playing' | 'unavailable';
  localRoute: string;
  sampleRate: number;
  jitterBufferMs: number;
  detail: string;
}

export interface PendingMutation {
  command: ControlEnvelope;
  kind: string;
  inputId: string;
  outputId: string;
  portId: string;
  previousBoolean: boolean;
  previousNumber: number;
  previousRoutes: RouteState[];
  previousPorts: AudioPort[];
  previousSceneId: string;
  retries: number;
  timerId: number;
}
