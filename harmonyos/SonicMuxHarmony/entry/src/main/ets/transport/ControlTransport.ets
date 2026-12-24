import {
  ControlEnvelope,
  DiscoveredHub,
  TransportEndpoint,
  TransportKind,
  TransportState,
  TransportStatus
} from '../model/SonicMuxModels';

export type MessageListener = (message: ControlEnvelope) => void;
export type StatusListener = (status: TransportStatus) => void;
export type DiscoveryListener = (hubs: DiscoveredHub[]) => void;

export interface ControlTransport {
  getKind(): TransportKind;
  getLabel(): string;
  setMessageListener(listener: MessageListener): void;
  setStatusListener(listener: StatusListener): void;
  setDiscoveryListener(listener: DiscoveryListener): void;
  connect(endpoint: TransportEndpoint): Promise<void>;
  disconnect(): Promise<void>;
  send(message: ControlEnvelope): Promise<void>;
  startScan(): Promise<void>;
  stopScan(): void;
  isConnected(): boolean;
}

export class TransportEvents {
  static status(kind: TransportKind, state: TransportState, label: string, detail: string): TransportStatus {
    return {
      kind: kind,
      state: state,
      label: label,
      detail: detail,
      timestamp: Date.now()
    };
  }
}
