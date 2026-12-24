import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { socket } from '@kit.NetworkKit';
import {
  ControlEnvelope,
  DiscoveredHub,
  TransportEndpoint,
  TransportStatus
} from '../model/SonicMuxModels';
import { JsonLineFramer, ProtocolCodec } from '../protocol/SonicMuxProtocol';
import {
  ControlTransport,
  DiscoveryListener,
  MessageListener,
  StatusListener,
  TransportEvents
} from './ControlTransport';

export class TcpDebugTransport implements ControlTransport {
  private messageListener: MessageListener = (message: ControlEnvelope): void => {};
  private statusListener: StatusListener = (status: TransportStatus): void => {};
  private discoveryListener: DiscoveryListener = (hubs: DiscoveredHub[]): void => {};
  private client: socket.TCPSocket | null = null;
  private connected: boolean = false;
  private connectionGeneration: number = 0;
  private writeTail: Promise<void> = Promise.resolve();
  private framer: JsonLineFramer = new JsonLineFramer();
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');

  getKind(): 'tcp' {
    return 'tcp';
  }

  getLabel(): string {
    return 'TCP Debug';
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
    await this.disconnect();
    this.statusListener(TransportEvents.status('tcp', 'connecting', 'TCP Debug',
      `${endpoint.host}:${endpoint.port}`));
    const client = socket.constructTCPSocketInstance();
    const generation = this.connectionGeneration;
    this.client = client;
    client.on('message', (info: socket.SocketMessageInfo) => {
      if (generation !== this.connectionGeneration || client !== this.client) {
        return;
      }
      const text = this.decoder.decodeToString(new Uint8Array(info.message), { stream: true });
      const messages = this.framer.push(text);
      messages.forEach((message: ControlEnvelope) => this.messageListener(message));
    });
    client.on('close', () => {
      this.failCurrentConnection(generation, client, 'idle', 'Server closed the connection');
    });
    client.on('error', (error: BusinessError) => {
      this.failCurrentConnection(generation, client, 'error', error.message);
    });
    try {
      await client.bind({ address: '0.0.0.0', port: 0 });
      await client.connect({ address: { address: endpoint.host, port: endpoint.port }, timeout: 4000 });
      await client.setExtraOptions({ TCPNoDelay: true, keepAlive: true, reuseAddress: true });
      if (generation !== this.connectionGeneration || client !== this.client) {
        throw new Error('TCP connection was superseded');
      }
      this.connected = true;
      this.statusListener(TransportEvents.status('tcp', 'connected', 'TCP Debug',
        `${endpoint.host}:${endpoint.port}`));
    } catch (error) {
      const detail = `${error}`;
      if (generation === this.connectionGeneration && client === this.client) {
        this.statusListener(TransportEvents.status('tcp', 'error', 'TCP Debug', detail));
        await this.disconnect();
      }
      throw new Error(detail);
    }
  }

  async disconnect(): Promise<void> {
    this.connectionGeneration += 1;
    this.connected = false;
    this.writeTail = Promise.resolve();
    this.framer.reset();
    this.decoder = util.TextDecoder.create('utf-8');
    if (this.client) {
      const closing = this.client;
      this.client = null;
      closing.off('message');
      closing.off('close');
      closing.off('error');
      try {
        await closing.close();
      } catch (error) {
        console.warn(`TCP close ignored: ${error}`);
      }
    }
  }

  async send(message: ControlEnvelope): Promise<void> {
    if (!this.connected || !this.client) {
      throw new Error('TCP debug transport is offline');
    }
    const generation = this.connectionGeneration;
    const client = this.client;
    const operation = this.writeTail.then(
      (): Promise<void> => this.writeMessage(message, generation, client),
      (): Promise<void> => this.writeMessage(message, generation, client));
    this.writeTail = operation.then(
      (): void => {},
      (): void => {});
    await operation;
  }

  async startScan(): Promise<void> {
    this.discoveryListener([]);
    this.statusListener(TransportEvents.status('tcp', this.connected ? 'connected' : 'idle',
      'TCP Debug', 'TCP uses a configured host instead of discovery'));
  }

  stopScan(): void {}

  isConnected(): boolean {
    return this.connected;
  }

  private async writeMessage(message: ControlEnvelope, generation: number,
    client: socket.TCPSocket): Promise<void> {
    if (generation !== this.connectionGeneration || !this.connected || client !== this.client) {
      throw new Error('TCP connection changed before write');
    }
    try {
      await client.send({ data: ProtocolCodec.encode(message), encoding: 'UTF-8' });
    } catch (error) {
      const detail = `TCP send failed: ${error}`;
      this.failCurrentConnection(generation, client, 'error', detail);
      throw new Error(detail);
    }
  }

  private failCurrentConnection(generation: number, client: socket.TCPSocket,
    state: 'idle' | 'error', detail: string): void {
    if (generation !== this.connectionGeneration || client !== this.client) {
      return;
    }
    this.connectionGeneration += 1;
    this.connected = false;
    this.writeTail = Promise.resolve();
    this.framer.reset();
    this.decoder = util.TextDecoder.create('utf-8');
    this.client = null;
    client.off('message');
    client.off('close');
    client.off('error');
    client.close().catch((error: BusinessError) => {
      console.warn(`TCP failure cleanup ignored: ${error.message}`);
    });
    this.statusListener(TransportEvents.status('tcp', state, 'TCP Debug', detail));
  }
}
