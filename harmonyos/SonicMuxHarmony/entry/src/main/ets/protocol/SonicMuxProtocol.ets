import { ControlEnvelope } from '../model/SonicMuxModels';

export const SONICMUX_PROTOCOL_VERSION: number = 1;
export const SONICMUX_GATT_SERVICE_UUID: string = '53f00001-3f7e-4c77-9b7a-736f6e69636d';
export const SONICMUX_GATT_RX_UUID: string = '53f00002-3f7e-4c77-9b7a-736f6e69636d';
export const SONICMUX_GATT_TX_UUID: string = '53f00003-3f7e-4c77-9b7a-736f6e69636d';
export const SONICMUX_DEBUG_PORT: number = 8765;
export const SONICMUX_MAX_JSONL_CHARS: number = 262144;

export class BleChunkPlan {
  static payloadSize(mtu: number): number {
    return Math.max(23, Math.floor(mtu)) - 3;
  }

  static chunkCount(byteLength: number, mtu: number): number {
    if (byteLength <= 0) {
      return 0;
    }
    return Math.ceil(byteLength / BleChunkPlan.payloadSize(mtu));
  }
}

export class ProtocolCodec {
  private static nextId: number = 1;

  static create(type: string, payload: Record<string, Object>): ControlEnvelope {
    const id = `c-${Date.now()}-${ProtocolCodec.nextId}`;
    ProtocolCodec.nextId += 1;
    if (ProtocolCodec.nextId > 999999) {
      ProtocolCodec.nextId = 1;
    }
    return {
      v: SONICMUX_PROTOCOL_VERSION,
      id: id,
      type: type,
      payload: payload
    };
  }

  static event(type: string, payload: Record<string, Object>): ControlEnvelope {
    const event = ProtocolCodec.create(type, payload);
    event.id = event.id.replace('c-', 'e-');
    return event;
  }

  static encode(message: ControlEnvelope): string {
    return `${JSON.stringify(message)}\n`;
  }

  static decode(line: string): ControlEnvelope | undefined {
    const trimmed = line.trim();
    if (trimmed.length === 0 || trimmed.length > SONICMUX_MAX_JSONL_CHARS) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(trimmed) as ControlEnvelope;
      if (parsed.v !== SONICMUX_PROTOCOL_VERSION ||
        typeof parsed.id !== 'string' || parsed.id.length === 0 || parsed.id.length > 128 ||
        typeof parsed.type !== 'string' || parsed.type.length === 0 || parsed.type.length > 80 ||
        typeof parsed.payload !== 'object' || parsed.payload === null ||
        Array.isArray(parsed.payload)) {
        return undefined;
      }
      return parsed;
    } catch (error) {
      return undefined;
    }
  }

  static stringValue(payload: Record<string, Object>, key: string, fallback: string = ''): string {
    const value = payload[key];
    return typeof value === 'string' ? value : fallback;
  }

  static numberValue(payload: Record<string, Object>, key: string, fallback: number = 0): number {
    const value = payload[key];
    return typeof value === 'number' ? value : fallback;
  }

  static booleanValue(payload: Record<string, Object>, key: string, fallback: boolean = false): boolean {
    const value = payload[key];
    return typeof value === 'boolean' ? value : fallback;
  }
}

export class JsonLineFramer {
  private buffer: string = '';
  private discardingOversizedLine: boolean = false;

  push(chunk: string): ControlEnvelope[] {
    const messages: ControlEnvelope[] = [];
    let incoming = chunk;
    if (this.discardingOversizedLine) {
      const boundary = incoming.indexOf('\n');
      if (boundary < 0) {
        return messages;
      }
      incoming = incoming.substring(boundary + 1);
      this.discardingOversizedLine = false;
    }
    this.buffer += incoming;
    let newline = this.buffer.indexOf('\n');
    while (newline >= 0) {
      const line = this.buffer.substring(0, newline);
      this.buffer = this.buffer.substring(newline + 1);
      if (line.length <= SONICMUX_MAX_JSONL_CHARS) {
        const decoded = ProtocolCodec.decode(line);
        if (decoded) {
          messages.push(decoded);
        }
      }
      newline = this.buffer.indexOf('\n');
    }
    if (this.buffer.length > SONICMUX_MAX_JSONL_CHARS) {
      this.buffer = '';
      this.discardingOversizedLine = true;
    }
    return messages;
  }

  reset(): void {
    this.buffer = '';
    this.discardingOversizedLine = false;
  }
}

export class ProtocolPayloads {
  static hello(app: string, transport: string): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['app'] = app;
    payload['transport'] = transport;
    payload['protocol'] = SONICMUX_PROTOCOL_VERSION;
    return payload;
  }

  static route(inputId: string, outputId: string, enabled: boolean, gain: number): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['input'] = inputId;
    payload['output'] = outputId;
    payload['enabled'] = enabled;
    payload['gain'] = gain;
    return payload;
  }

  static routeGain(inputId: string, outputId: string, gain: number): Record<string, Object> {
    const payload = ProtocolPayloads.route(inputId, outputId, true, gain);
    payload['target'] = 'route';
    return payload;
  }

  static portLevel(portId: string, value: number): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['port'] = portId;
    payload['value'] = value;
    return payload;
  }

  static mute(portId: string, value: boolean): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['target'] = 'port';
    payload['port'] = portId;
    payload['value'] = value;
    return payload;
  }

  static scene(sceneId: string): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['scene'] = sceneId;
    return payload;
  }

  static device(portId: string, deviceId: string): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['port'] = portId;
    payload['device'] = deviceId;
    return payload;
  }

  static renamePort(portId: string, name: string): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['port'] = portId;
    payload['name'] = name;
    return payload;
  }

  static scanDevices(): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['scope'] = 'audio-accessories';
    return payload;
  }

  static empty(): Record<string, Object> {
    return {};
  }
}
