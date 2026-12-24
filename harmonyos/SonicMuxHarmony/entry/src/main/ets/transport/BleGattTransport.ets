import { util } from '@kit.ArkTS';
import { ble, constant } from '@kit.ConnectivityKit';
import {
  ControlEnvelope,
  DiscoveredHub,
  TransportEndpoint,
  TransportStatus
} from '../model/SonicMuxModels';
import {
  BleChunkPlan,
  JsonLineFramer,
  ProtocolCodec,
  SONICMUX_GATT_RX_UUID,
  SONICMUX_GATT_SERVICE_UUID,
  SONICMUX_GATT_TX_UUID
} from '../protocol/SonicMuxProtocol';
import {
  ControlTransport,
  DiscoveryListener,
  MessageListener,
  StatusListener,
  TransportEvents
} from './ControlTransport';

export class BleGattTransport implements ControlTransport {
  private messageListener: MessageListener = (message: ControlEnvelope): void => {};
  private statusListener: StatusListener = (status: TransportStatus): void => {};
  private discoveryListener: DiscoveryListener = (hubs: DiscoveredHub[]): void => {};
  private client: ble.GattClientDevice | null = null;
  private rxCharacteristic: ble.BLECharacteristic | null = null;
  private txCharacteristic: ble.BLECharacteristic | null = null;
  private connected: boolean = false;
  private scanning: boolean = false;
  private scanCallbackRegistered: boolean = false;
  private scanTimer: number = -1;
  private mtu: number = 23;
  private connectionGeneration: number = 0;
  private writeTail: Promise<void> = Promise.resolve();
  private cancelConnectionWait: (() => void) | undefined = undefined;
  private hubs: DiscoveredHub[] = [];
  private framer: JsonLineFramer = new JsonLineFramer();
  private encoder: util.TextEncoder = util.TextEncoder.create('utf-8');
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');

  private scanCallback = (results: Array<ble.ScanResult>): void => {
    results.forEach((result: ble.ScanResult) => {
      const name = result.deviceName.length > 0 ? result.deviceName : 'SonicMux Hub';
      const existing = this.hubs.findIndex((hub: DiscoveredHub) => hub.deviceId === result.deviceId);
      const candidate: DiscoveredHub = { deviceId: result.deviceId, name: name, rssi: result.rssi };
      if (existing >= 0) {
        this.hubs[existing] = candidate;
      } else {
        this.hubs.push(candidate);
      }
    });
    this.hubs.sort((left: DiscoveredHub, right: DiscoveredHub): number => right.rssi - left.rssi);
    if (this.hubs.length > 24) {
      this.hubs = this.hubs.slice(0, 24);
    }
    this.discoveryListener(this.hubs.slice());
  };

  getKind(): 'ble' {
    return 'ble';
  }

  getLabel(): string {
    return 'BLE GATT';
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
    this.stopScan();
    await this.disconnect();
    this.mtu = 23;
    if (endpoint.deviceId.length === 0) {
      throw new Error('A SonicMux Hub BLE device ID is required');
    }
    this.statusListener(TransportEvents.status('ble', 'connecting', 'BLE GATT', endpoint.deviceId));
    let client: ble.GattClientDevice;
    try {
      client = ble.createGattClientDevice(endpoint.deviceId);
      this.client = client;
      client.on('BLEMtuChange', (mtu: number) => {
        if (Number.isFinite(mtu) && mtu >= 23) {
          this.mtu = Math.min(517, Math.floor(mtu));
        }
      });
      client.on('BLECharacteristicChange', (characteristic: ble.BLECharacteristic) => {
        if (characteristic.characteristicUuid.toLowerCase() !== SONICMUX_GATT_TX_UUID.toLowerCase()) {
          return;
        }
        const text = this.decoder.decodeToString(new Uint8Array(characteristic.characteristicValue), { stream: true });
        const messages = this.framer.push(text);
        messages.forEach((message: ControlEnvelope) => this.messageListener(message));
      });
      client.on('BLEConnectionStateChange', (change: ble.BLEConnectionChangeState) => {
        if (change.state === constant.ProfileConnectionState.STATE_DISCONNECTED) {
          this.failCurrentConnection(this.connectionGeneration, client, 'idle', 'Hub disconnected');
        }
      });
    } catch (error) {
      const failedClient = this.client;
      this.client = null;
      if (failedClient) {
        this.cleanupClient(failedClient);
      }
      const detail = `${error}`;
      this.statusListener(TransportEvents.status('ble', 'error', 'BLE GATT', detail));
      throw new Error(detail);
    }
    try {
      await this.waitForConnection(client);
      try {
        client.setBLEMtuSize(512);
      } catch (error) {
        console.warn(`BLE MTU expansion unavailable; using 23-byte MTU: ${error}`);
      }
      const services = await client.getServices();
      const service = services.find((item: ble.GattService) => {
        return item.serviceUuid.toLowerCase() === SONICMUX_GATT_SERVICE_UUID.toLowerCase();
      });
      if (!service) {
        throw new Error('SonicMux GATT service was not found');
      }
      this.rxCharacteristic = service.characteristics.find((item: ble.BLECharacteristic) => {
        return item.characteristicUuid.toLowerCase() === SONICMUX_GATT_RX_UUID.toLowerCase();
      }) as ble.BLECharacteristic;
      this.txCharacteristic = service.characteristics.find((item: ble.BLECharacteristic) => {
        return item.characteristicUuid.toLowerCase() === SONICMUX_GATT_TX_UUID.toLowerCase();
      }) as ble.BLECharacteristic;
      if (!this.rxCharacteristic || !this.txCharacteristic) {
        throw new Error('SonicMux RX/TX characteristics are incomplete');
      }
      await client.setCharacteristicChangeNotification(this.txCharacteristic, true);
      this.connected = true;
      this.statusListener(TransportEvents.status('ble', 'connected', 'BLE GATT', endpoint.deviceId));
    } catch (error) {
      this.connected = false;
      this.rxCharacteristic = null;
      this.txCharacteristic = null;
      const detail = `${error}`;
      this.statusListener(TransportEvents.status('ble', 'error', 'BLE GATT', detail));
      this.cleanupClient(client);
      this.client = null;
      throw new Error(detail);
    }
  }

  async disconnect(): Promise<void> {
    this.stopScan();
    const cancelWait = this.cancelConnectionWait;
    this.cancelConnectionWait = undefined;
    if (cancelWait) {
      cancelWait();
    }
    this.connectionGeneration += 1;
    this.connected = false;
    this.writeTail = Promise.resolve();
    this.mtu = 23;
    this.framer.reset();
    this.decoder = util.TextDecoder.create('utf-8');
    this.rxCharacteristic = null;
    this.txCharacteristic = null;
    if (this.client) {
      const closing = this.client;
      this.client = null;
      this.cleanupClient(closing);
    }
  }

  async send(message: ControlEnvelope): Promise<void> {
    if (!this.connected || !this.client || !this.rxCharacteristic) {
      throw new Error('BLE GATT transport is offline');
    }
    const bytes = this.encoder.encodeInto(ProtocolCodec.encode(message));
    const generation = this.connectionGeneration;
    const client = this.client;
    const characteristic = this.rxCharacteristic;
    const operation = this.writeTail.then(
      (): Promise<void> => this.writeBytes(bytes, generation, client, characteristic),
      (): Promise<void> => this.writeBytes(bytes, generation, client, characteristic));
    this.writeTail = operation.then(
      (): void => {},
      (): void => {});
    await operation;
  }

  async startScan(): Promise<void> {
    this.stopScan();
    this.hubs = [];
    this.discoveryListener([]);
    this.statusListener(TransportEvents.status('ble', 'scanning', 'BLE GATT', 'Looking for SonicMux Hub'));
    try {
      ble.on('BLEDeviceFind', this.scanCallback);
      this.scanCallbackRegistered = true;
      ble.startBLEScan([{ serviceUuid: SONICMUX_GATT_SERVICE_UUID }], {
        interval: 0,
        dutyMode: ble.ScanDuty.SCAN_MODE_LOW_LATENCY,
        matchMode: ble.MatchMode.MATCH_MODE_AGGRESSIVE
      });
      this.scanning = true;
      this.scanTimer = setTimeout(() => {
        this.stopScan();
        this.statusListener(TransportEvents.status('ble', 'idle', 'BLE GATT',
          this.hubs.length > 0 ? `${this.hubs.length} Hub candidates` : 'No Hub found'));
      }, 8000);
    } catch (error) {
      this.detachScanCallback();
      this.scanning = false;
      const detail = `${error}`;
      this.statusListener(TransportEvents.status('ble', 'error', 'BLE GATT',
        detail.indexOf('201') >= 0 ? 'Bluetooth permission is required' : detail));
      throw new Error(detail);
    }
  }

  stopScan(): void {
    if (this.scanTimer >= 0) {
      clearTimeout(this.scanTimer);
      this.scanTimer = -1;
    }
    const wasScanning = this.scanning;
    this.scanning = false;
    if (wasScanning) {
      try {
        ble.stopBLEScan();
      } catch (error) {
        console.warn(`BLE scan stop ignored: ${error}`);
      }
    }
    this.detachScanCallback();
  }

  isConnected(): boolean {
    return this.connected;
  }

  private waitForConnection(client: ble.GattClientDevice): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      let settled = false;
      let timeout: number = -1;
      let cancel: () => void = (): void => {};
      const clearRegistration = (): void => {
        if (this.cancelConnectionWait === cancel) {
          this.cancelConnectionWait = undefined;
        }
      };
      const detachCallback = (): void => {
        try {
          client.off('BLEConnectionStateChange', callback);
        } catch (error) {
          console.warn(`BLE connection callback cleanup ignored: ${error}`);
        }
      };
      const callback = (change: ble.BLEConnectionChangeState): void => {
        if (settled) {
          return;
        }
        if (change.state === constant.ProfileConnectionState.STATE_CONNECTED) {
          settled = true;
          clearTimeout(timeout);
          clearRegistration();
          detachCallback();
          resolve();
        } else if (change.state === constant.ProfileConnectionState.STATE_DISCONNECTED) {
          settled = true;
          clearTimeout(timeout);
          clearRegistration();
          detachCallback();
          reject(new Error('BLE connection was rejected'));
        }
      };
      cancel = (): void => {
        if (!settled) {
          settled = true;
          if (timeout >= 0) {
            clearTimeout(timeout);
          }
          clearRegistration();
          detachCallback();
          reject(new Error('BLE connection was canceled'));
        }
      };
      this.cancelConnectionWait = cancel;
      try {
        client.on('BLEConnectionStateChange', callback);
        timeout = setTimeout(() => {
          if (!settled) {
            settled = true;
            clearRegistration();
            detachCallback();
            reject(new Error('BLE connection timed out'));
          }
        }, 10000);
        client.connect();
      } catch (error) {
        if (!settled) {
          settled = true;
          if (timeout >= 0) {
            clearTimeout(timeout);
          }
          clearRegistration();
          detachCallback();
          reject(new Error(`BLE connection could not start: ${error}`));
        }
      }
    });
  }

  private async writeBytes(bytes: Uint8Array, generation: number, client: ble.GattClientDevice,
    characteristic: ble.BLECharacteristic): Promise<void> {
    const chunkSize = BleChunkPlan.payloadSize(this.mtu);
    try {
      for (let offset = 0; offset < bytes.length; offset += chunkSize) {
        if (generation !== this.connectionGeneration || !this.connected ||
          client !== this.client || characteristic !== this.rxCharacteristic) {
          throw new Error('BLE connection changed during write');
        }
        const chunk = bytes.slice(offset, Math.min(bytes.length, offset + chunkSize));
        const value = new ArrayBuffer(chunk.length);
        new Uint8Array(value).set(chunk);
        characteristic.characteristicValue = value;
        await client.writeCharacteristicValue(characteristic, ble.GattWriteType.WRITE);
      }
    } catch (error) {
      const detail = `BLE write failed: ${error}`;
      this.failCurrentConnection(generation, client, 'error', detail);
      throw new Error(detail);
    }
  }

  private failCurrentConnection(generation: number, client: ble.GattClientDevice,
    state: 'idle' | 'error', detail: string): void {
    if (generation !== this.connectionGeneration || client !== this.client) {
      return;
    }
    this.connectionGeneration += 1;
    this.connected = false;
    this.writeTail = Promise.resolve();
    this.mtu = 23;
    this.framer.reset();
    this.decoder = util.TextDecoder.create('utf-8');
    this.rxCharacteristic = null;
    this.txCharacteristic = null;
    this.client = null;
    this.cleanupClient(client);
    this.statusListener(TransportEvents.status('ble', state, 'BLE GATT', detail));
  }

  private detachScanCallback(): void {
    if (!this.scanCallbackRegistered) {
      return;
    }
    this.scanCallbackRegistered = false;
    try {
      ble.off('BLEDeviceFind', this.scanCallback);
    } catch (error) {
      console.warn(`BLE scan callback cleanup ignored: ${error}`);
    }
  }

  private cleanupClient(client: ble.GattClientDevice): void {
    try {
      client.off('BLECharacteristicChange');
    } catch (error) {
      console.warn(`BLE characteristic callback cleanup ignored: ${error}`);
    }
    try {
      client.off('BLEConnectionStateChange');
    } catch (error) {
      console.warn(`BLE connection callback cleanup ignored: ${error}`);
    }
    try {
      client.off('BLEMtuChange');
    } catch (error) {
      console.warn(`BLE MTU callback cleanup ignored: ${error}`);
    }
    try {
      client.disconnect();
    } catch (error) {
      console.warn(`BLE disconnect ignored: ${error}`);
    }
    try {
      client.close();
    } catch (error) {
      console.warn(`BLE close ignored: ${error}`);
    }
  }
}
