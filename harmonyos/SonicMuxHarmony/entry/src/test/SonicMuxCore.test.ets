import { describe, expect, it } from '@ohos/hypium';
import {
  AudioPort,
  ControlEnvelope,
  DiscoveredHub,
  HubSnapshot,
  MeterFrame,
  PortLevelState,
  TransportEndpoint,
  TransportStatus
} from '../main/ets/model/SonicMuxModels';
import { SonicMuxStore } from '../main/ets/model/SonicMuxStore';
import { BleChunkPlan, JsonLineFramer, ProtocolCodec } from '../main/ets/protocol/SonicMuxProtocol';
import { SonicMuxController } from '../main/ets/service/SonicMuxController';
import {
  ControlTransport,
  DiscoveryListener,
  MessageListener,
  StatusListener
} from '../main/ets/transport/ControlTransport';

class ContractTransport implements ControlTransport {
  private messageListener: MessageListener = (message: ControlEnvelope): void => {};
  private statusListener: StatusListener = (status: TransportStatus): void => {};
  private discoveryListener: DiscoveryListener = (hubs: DiscoveredHub[]): void => {};
  private connected: boolean = false;
  rejectRoute: boolean = false;
  dropRouteAck: boolean = false;
  rejectType: string = '';
  routeSendCount: number = 0;
  gainSendCount: number = 0;
  outputLevelSendCount: number = 0;
  muteSendCount: number = 0;
  sceneLoadSendCount: number = 0;
  errorType: string = '';
  reconnectSnapshot: HubSnapshot | undefined = undefined;
  connectCount: number = 0;
  connectDelayMs: number = 0;
  stateGetCount: number = 0;
  helloProtocol: number = 1;
  suppressHello: boolean = false;
  suppressSnapshot: boolean = false;
  invalidMeterBeforeAck: boolean = false;
  lastRouteCommand: ControlEnvelope | undefined = undefined;
  portStatusBeforeAck: AudioPort | undefined = undefined;

  getKind(): 'mock' {
    return 'mock';
  }

  getLabel(): string {
    return 'Contract Test';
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
    this.connectCount += 1;
    if (this.connectDelayMs > 0) {
      await wait(this.connectDelayMs);
    }
    this.connected = true;
    this.statusListener({
      kind: 'mock', state: 'connected', label: 'Contract Test', detail: endpoint.deviceId, timestamp: Date.now()
    });
  }

  async disconnect(): Promise<void> {
    this.connected = false;
  }

  async send(message: ControlEnvelope): Promise<void> {
    if (message.type === 'hello') {
      if (!this.suppressHello) {
        const payload: Record<string, Object> = {};
        payload['hub'] = 'contract-hub';
        payload['firmware'] = 'test';
        payload['protocol'] = this.helloProtocol;
        this.messageListener(ProtocolCodec.event('hello.ok', payload));
      }
    }
    if (message.type === 'state.get') {
      this.stateGetCount += 1;
      if (!this.suppressSnapshot) {
        const snapshotPayload: Record<string, Object> = {};
        snapshotPayload['snapshot'] =
          (this.reconnectSnapshot ? this.reconnectSnapshot : SonicMuxStore.createInitialSnapshot()) as Object;
        this.messageListener(ProtocolCodec.event('state.snapshot', snapshotPayload));
      }
    }
    if (message.type === 'route.set') {
      this.routeSendCount += 1;
      this.lastRouteCommand = message;
      if (this.invalidMeterBeforeAck) {
        const badFrame: MeterFrame = {
          timestamp: Date.now(),
          meters: [{ portId: 'unknown-port', level: 0.5 }],
          jitterMs: 4,
          packetLoss: 0,
          driftMs: 0
        };
        const meterPayload: Record<string, Object> = {};
        meterPayload['frame'] = badFrame as Object;
        this.messageListener(ProtocolCodec.event('meter', meterPayload));
      }
      if (this.dropRouteAck) {
        return;
      }
    } else if (message.type === 'gain.set') {
      this.gainSendCount += 1;
    } else if (message.type === 'output.level') {
      this.outputLevelSendCount += 1;
      if (this.portStatusBeforeAck) {
        const statusPayload: Record<string, Object> = {};
        statusPayload['port'] = this.portStatusBeforeAck as Object;
        this.messageListener(ProtocolCodec.event('port.status', statusPayload));
      }
    } else if (message.type === 'mute.set') {
      this.muteSendCount += 1;
    } else if (message.type === 'scene.load') {
      this.sceneLoadSendCount += 1;
    } else {
      return;
    }
    if (message.type === 'route.set' || message.type === 'gain.set' ||
      message.type === 'output.level' || message.type === 'mute.set' || message.type === 'scene.load') {
      if (message.type === this.errorType) {
        const errorPayload: Record<string, Object> = {};
        errorPayload['replyTo'] = message.id;
        errorPayload['code'] = 'INJECTED_ERROR';
        errorPayload['message'] = 'Injected Hub error';
        this.messageListener(ProtocolCodec.event('error', errorPayload));
        return;
      }
      const ackPayload: Record<string, Object> = {};
      ackPayload['replyTo'] = message.id;
      const rejected = (message.type === 'route.set' && this.rejectRoute) || message.type === this.rejectType;
      ackPayload['ok'] = !rejected;
      ackPayload['detail'] = rejected ? 'Injected rejection' : 'Accepted';
      this.messageListener(ProtocolCodec.event('ack', ackPayload));
    }
  }

  async startScan(): Promise<void> {
    this.discoveryListener([]);
  }

  stopScan(): void {}

  isConnected(): boolean {
    return this.connected;
  }

  simulateDisconnect(): void {
    this.connected = false;
    this.statusListener({
      kind: 'mock', state: 'idle', label: 'Contract Test',
      detail: 'Injected disconnect', timestamp: Date.now()
    });
  }

  emitSnapshot(snapshot: HubSnapshot): void {
    const payload: Record<string, Object> = {};
    payload['snapshot'] = snapshot as Object;
    this.messageListener(ProtocolCodec.event('state.snapshot', payload));
  }

  acknowledgeLastRoute(ok: boolean): void {
    if (!this.lastRouteCommand) {
      return;
    }
    const payload: Record<string, Object> = {};
    payload['replyTo'] = this.lastRouteCommand.id;
    payload['ok'] = ok;
    payload['detail'] = ok ? 'Accepted later' : 'Rejected later';
    this.messageListener(ProtocolCodec.event('ack', payload));
  }
}

function wait(milliseconds: number): Promise<void> {
  return new Promise<void>((resolve) => setTimeout(() => resolve(), milliseconds));
}

export default function sonicMuxCoreTest(): void {
  describe('SonicMuxCore', () => {
    it('buildsDynamicRouteCounts', 0, () => {
      const demo = SonicMuxStore.createDemoPorts();
      const inputs = demo.filter((port: AudioPort) => port.direction === 'input');
      const outputs = demo.filter((port: AudioPort) => port.direction === 'output');
      expect(SonicMuxStore.createEmptyRoutes([inputs[0], outputs[0]]).length).assertEqual(1);
      expect(SonicMuxStore.createEmptyRoutes(demo).length).assertEqual(16);
    });

    it('acceptsEightByEightNamespacedPortManifest', 0, () => {
      const base = SonicMuxStore.createInitialSnapshot();
      const ports: AudioPort[] = [];
      for (let index = 0; index < 8; index += 1) {
        const input = SonicMuxStore.clonePorts([base.ports[0]])[0];
        input.id = index === 0 ? 'a' : (index === 1 ? 'a:b' : `source:${index + 1}`);
        input.name = `Input ${index + 1}`;
        input.slot = index + 1;
        input.deviceId = `input-device:${index + 1}`;
        ports.push(input);
      }
      for (let index = 0; index < 8; index += 1) {
        const output = SonicMuxStore.clonePorts([base.ports[4]])[0];
        output.id = index === 0 ? 'b:c' : (index === 1 ? 'c' : `bus:${index + 1}`);
        output.name = `Output ${index + 1}`;
        output.slot = index + 1;
        output.deviceId = `output-device:${index + 1}`;
        ports.push(output);
      }
      base.manifest.maxInputs = 8;
      base.manifest.maxOutputs = 8;
      base.ports = ports;
      base.routes = SonicMuxStore.createEmptyRoutes(ports);
      base.scenes = [];
      base.selectedSceneId = 'custom';
      expect(base.routes.length).assertEqual(64);
      expect(SonicMuxStore.validateSnapshot(base)).assertEqual('');
    });

    it('matchesRequiredPersonalMux', 0, () => {
      const snapshot = SonicMuxStore.createInitialSnapshot();
      const active = snapshot.routes.filter((item) => item.enabled);
      expect(active.length).assertEqual(5);
      expect(active.find((item) => item.inputId === 'phone-local' && item.outputId === 'headset-a') !== undefined)
        .assertTrue();
      expect(active.find((item) => item.inputId === 'pc-usb' && item.outputId === 'headset-b') !== undefined)
        .assertTrue();
      expect(active.find((item) => item.inputId === 'phone-remote' && item.outputId === 'headset-b') !== undefined)
        .assertTrue();
      expect(active.find((item) => item.inputId === 'pc-usb' && item.outputId === 'phone-speaker') !== undefined)
        .assertTrue();
    });

    it('keepsStableDeviceIdentitySeparateFromDisplayNames', 0, () => {
      const snapshot = SonicMuxStore.createInitialSnapshot();
      const before = snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      expect(before !== undefined).assertTrue();
      if (!before) {
        return;
      }
      const changed = SonicMuxStore.setPortConnection(
        snapshot.ports, before.id, 'online', before.deviceId, 'Renamed headphones');
      const after = changed.find((port: AudioPort) => port.id === before.id);
      expect(after !== undefined).assertTrue();
      if (!after) {
        return;
      }
      expect(after.deviceId).assertEqual(before.deviceId);
      expect(after.deviceName).assertEqual('Renamed headphones');

      const invalid = SonicMuxStore.cloneSnapshot(snapshot);
      const activeAccessory = invalid.ports.find((port: AudioPort) => port.id === 'headset-a');
      if (activeAccessory) {
        activeAccessory.deviceId = '';
      }
      expect(SonicMuxStore.validateSnapshot(invalid).length > 0).assertTrue();

      const unpaired = snapshot.ports.find((port: AudioPort) => port.id === 'bt-input-b');
      expect(unpaired !== undefined && unpaired.deviceId.length === 0 &&
        unpaired.state === 'offline').assertTrue();
    });

    it('restoresSceneFromArbitraryRouteState', 0, () => {
      const snapshot = SonicMuxStore.createInitialSnapshot();
      const scene = snapshot.scenes.find((item) => item.id === 'personal-mux');
      expect(scene !== undefined).assertTrue();
      if (scene) {
        const empty = SonicMuxStore.createEmptyRoutes(snapshot.ports);
        const restored = SonicMuxStore.applyScene(empty, scene);
        expect(restored.filter((item) => item.enabled).length).assertEqual(5);
      }
    });

    it('reassemblesFragmentedJsonLines', 0, () => {
      const first = ProtocolCodec.create('state.get', {});
      const second = ProtocolCodec.create('scene.load', { 'scene': 'desk' });
      const firstLine = ProtocolCodec.encode(first);
      const encoded = firstLine + ProtocolCodec.encode(second);
      const framer = new JsonLineFramer();
      const split = Math.floor(firstLine.length / 2);
      expect(framer.push(encoded.substring(0, split)).length).assertEqual(0);
      const decoded = framer.push(encoded.substring(split));
      expect(decoded.length).assertEqual(2);
      expect(decoded[0].type).assertEqual('state.get');
      expect(decoded[1].type).assertEqual('scene.load');
    });

    it('plansBleChunksForNegotiatedMtu', 0, () => {
      expect(BleChunkPlan.payloadSize(23)).assertEqual(20);
      expect(BleChunkPlan.payloadSize(185)).assertEqual(182);
      expect(BleChunkPlan.payloadSize(512)).assertEqual(509);
      expect(BleChunkPlan.chunkCount(1000, 23)).assertEqual(50);
      expect(BleChunkPlan.chunkCount(1000, 185)).assertEqual(6);
      expect(BleChunkPlan.chunkCount(1000, 512)).assertEqual(2);
      expect(BleChunkPlan.chunkCount(0, 185)).assertEqual(0);
    });

    it('recoversAfterOversizedOrInvalidJsonLine', 0, () => {
      const framer = new JsonLineFramer();
      expect(framer.push('x'.repeat(262145)).length).assertEqual(0);
      const smuggled = ProtocolCodec.create('scene.load', { 'scene': 'desk' });
      expect(framer.push(ProtocolCodec.encode(smuggled)).length).assertEqual(0);
      const valid = ProtocolCodec.create('state.get', {});
      const decoded = framer.push('not-json\n' + ProtocolCodec.encode(valid));
      expect(decoded.length).assertEqual(1);
      expect(decoded[0].id).assertEqual(valid.id);
    });

    it('rejectsOverlongEnvelopeIdentifiers', 0, () => {
      const overlongId = `{"v":1,"id":"${'i'.repeat(129)}","type":"ack","payload":{}}`;
      const overlongType = `{"v":1,"id":"ok","type":"${'t'.repeat(81)}","payload":{}}`;
      expect(ProtocolCodec.decode(overlongId) === undefined).assertTrue();
      expect(ProtocolCodec.decode(overlongType) === undefined).assertTrue();
    });

    it('rejectsEnvelopeWithoutPayload', 0, () => {
      const decoded = ProtocolCodec.decode('{"v":1,"id":"e-test","type":"ack"}');
      expect(decoded === undefined).assertTrue();
    });

    it('rejectsIncompleteAuthoritativeSnapshot', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      const snapshot = SonicMuxStore.createInitialSnapshot();
      snapshot.manifest.name = 'Must Not Replace Valid State';
      snapshot.routes = [];
      transport.reconnectSnapshot = snapshot;
      let rejected = false;
      try {
        await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'invalid-snapshot' });
      } catch (error) {
        rejected = true;
      }
      expect(rejected).assertTrue();
      expect(controller.snapshot.manifest.name).assertEqual('SonicMux Pocket Hub');
      expect(controller.transportStatus.state).assertEqual('error');
      controller.toggleRoute('phone-local', 'headset-a');
      expect(transport.routeSendCount).assertEqual(0);
      await controller.stop();
    });

    it('timesOutWhenHubDoesNotReturnHello', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.suppressHello = true;
      let rejected = false;
      try {
        await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'silent-hello' });
      } catch (error) {
        rejected = true;
      }
      expect(rejected).assertTrue();
      expect(transport.stateGetCount).assertEqual(0);
      expect(transport.isConnected()).assertFalse();
      expect(controller.isControlReady()).assertFalse();
      expect(controller.transportStatus.state).assertEqual('error');
      expect(controller.transportStatus.detail.indexOf('hello.ok') >= 0).assertTrue();
      await controller.stop();
    });

    it('timesOutWhenHubDoesNotReturnSnapshot', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.suppressSnapshot = true;
      let rejected = false;
      const attempt = controller.replaceTransport(
        transport, { host: 'test', port: 0, deviceId: 'silent-snapshot' });
      await wait(30);
      expect(controller.isControlReady()).assertFalse();
      controller.toggleRoute('phone-local', 'headset-a');
      expect(transport.routeSendCount).assertEqual(0);
      try {
        await attempt;
      } catch (error) {
        rejected = true;
      }
      expect(rejected).assertTrue();
      expect(transport.stateGetCount).assertEqual(1);
      expect(transport.isConnected()).assertFalse();
      expect(controller.isControlReady()).assertFalse();
      expect(controller.transportStatus.state).assertEqual('error');
      expect(controller.transportStatus.detail.indexOf('state.snapshot') >= 0).assertTrue();
      await controller.stop();
    });

    it('rejectsOutOfRangePortAndDuplicateSceneOutput', 0, () => {
      const badPort = SonicMuxStore.createInitialSnapshot();
      badPort.ports[0].health = 1.5;
      expect(SonicMuxStore.validateSnapshot(badPort).length > 0).assertTrue();

      const badScene = SonicMuxStore.createInitialSnapshot();
      const duplicate: PortLevelState = badScene.scenes[0].outputLevels[0];
      const duplicateCopy: PortLevelState = {
        portId: duplicate.portId,
        level: duplicate.level,
        muted: duplicate.muted
      };
      badScene.scenes[0].outputLevels.push(duplicateCopy);
      expect(SonicMuxStore.validateSnapshot(badScene).length > 0).assertTrue();
    });

    it('rejectsUnsafeVisualStateDuplicateSlotsAndPendingHubRoutes', 0, () => {
      const badColor = SonicMuxStore.createInitialSnapshot();
      badColor.ports[0].color = 'not-a-color';
      expect(SonicMuxStore.validateSnapshot(badColor).length > 0).assertTrue();

      const duplicateSlot = SonicMuxStore.createInitialSnapshot();
      duplicateSlot.ports[1].slot = duplicateSlot.ports[0].slot;
      expect(SonicMuxStore.validateSnapshot(duplicateSlot).length > 0).assertTrue();

      const pendingRoute = SonicMuxStore.createInitialSnapshot();
      pendingRoute.routes[0].pending = true;
      expect(SonicMuxStore.validateSnapshot(pendingRoute).length > 0).assertTrue();
    });

    it('rejectsUnknownOrDuplicateMeterPorts', 0, () => {
      const snapshot = SonicMuxStore.createInitialSnapshot();
      const unknownFrame: MeterFrame = {
        timestamp: Date.now(),
        meters: [{ portId: 'not-a-port', level: 0.5 }],
        jitterMs: 8,
        packetLoss: 0,
        driftMs: 0
      };
      expect(SonicMuxStore.validateMeterFrame(unknownFrame, snapshot.ports).length > 0).assertTrue();
      unknownFrame.meters = [
        { portId: 'phone-local', level: 0.4 },
        { portId: 'phone-local', level: 0.6 }
      ];
      expect(SonicMuxStore.validateMeterFrame(unknownFrame, snapshot.ports).length > 0).assertTrue();
    });

    it('rollsBackRejectedRouteMutation', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.rejectRoute = true;
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'rollback' });
      const before = controller.route('phone-local', 'headset-a');
      expect(before !== undefined).assertTrue();
      const previous = before ? before.enabled : false;
      controller.toggleRoute('phone-local', 'headset-a');
      await wait(20);
      const after = controller.route('phone-local', 'headset-a');
      expect(after !== undefined).assertTrue();
      expect(after ? after.enabled : !previous).assertEqual(previous);
      expect(controller.snapshot.selectedSceneId).assertEqual('personal-mux');
      await controller.stop();
    });

    it('immediatelyRollsBackPendingMutationOnProtocolValidationFailure', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.invalidMeterBeforeAck = true;
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'bad-meter' });
      const before = controller.route('phone-local', 'headset-a');
      const previous = before ? before.enabled : false;
      controller.toggleRoute('phone-local', 'headset-a');
      await wait(20);
      const after = controller.route('phone-local', 'headset-a');
      expect(after ? after.enabled : !previous).assertEqual(previous);
      expect(controller.transportStatus.state).assertEqual('error');
      expect(controller.isControlReady()).assertFalse();
      expect(transport.routeSendCount).assertEqual(1);
      await controller.stop();
    });

    it('rollsBackHubErrorReplyWithoutWaitingForTimeout', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.errorType = 'route.set';
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'error-reply' });
      const before = controller.route('phone-local', 'headset-a');
      const previous = before ? before.enabled : false;
      controller.toggleRoute('phone-local', 'headset-a');
      await wait(20);
      const after = controller.route('phone-local', 'headset-a');
      expect(after ? after.enabled : !previous).assertEqual(previous);
      expect(controller.snapshot.selectedSceneId).assertEqual('personal-mux');
      expect(controller.transportStatus.state).assertEqual('error');
      expect(transport.routeSendCount).assertEqual(1);
      await controller.stop();
    });

    it('doesNotRetryAnImmediateSuccessfulAck', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'immediate-ack' });
      controller.toggleRoute('phone-local', 'headset-a');
      await wait(1100);
      expect(transport.routeSendCount).assertEqual(1);
      await controller.stop();
    });

    it('rejectsControlForAnIncompatibleHubProtocol', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.helloProtocol = 2;
      let rejected = false;
      try {
        await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'protocol-v2' });
      } catch (error) {
        rejected = true;
      }
      expect(rejected).assertTrue();
      controller.toggleRoute('phone-local', 'headset-a');
      await wait(20);
      expect(transport.routeSendCount).assertEqual(0);
      expect(controller.transportStatus.state).assertEqual('error');
      expect(controller.transportStatus.detail.indexOf('incompatible') >= 0).assertTrue();
      await controller.stop();
    });

    it('serializesMutationsForTheSameRouteTarget', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.dropRouteAck = true;
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'serialize-route' });
      const before = controller.route('phone-local', 'headset-a');
      const previous = before ? before.enabled : false;
      controller.toggleRoute('phone-local', 'headset-a');
      controller.toggleRoute('phone-local', 'headset-a');
      await wait(20);
      const pending = controller.route('phone-local', 'headset-a');
      expect(transport.routeSendCount).assertEqual(1);
      expect(pending ? pending.enabled : previous).assertEqual(!previous);
      expect(pending ? pending.pending : false).assertTrue();
      await controller.stop();
    });

    it('discardsInterruptedRouteGainBeforeToggle', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'interrupted-gain' });
      const before = controller.route('pc-usb', 'headset-a');
      const previousGain = before ? before.gain : 0;
      controller.setRouteGain('pc-usb', 'headset-a', 0.21, false);
      controller.toggleRoute('pc-usb', 'headset-a');
      await wait(20);
      const after = controller.route('pc-usb', 'headset-a');
      expect(after ? after.gain : -1).assertEqual(previousGain);
      expect(controller.snapshot.selectedSceneId).assertEqual('custom');
      await controller.stop();
    });

    it('discardsTransientOutputLevelWhenVisualsStop', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'background-level' });
      const before = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      const previousLevel = before ? before.level : 0;
      controller.setOutputLevel('headset-a', 0.17, false);
      controller.setVisualsActive(false);
      const after = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      expect(after ? after.level : -1).assertEqual(previousLevel);
      expect(controller.snapshot.selectedSceneId).assertEqual('personal-mux');
      await controller.stop();
    });

    it('refreshesStateOnResumeWhenReducedMotionKeepsVisualsStopped', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'resume-reduced-motion' });
      const before = transport.stateGetCount;
      controller.setVisualsActive(false);
      controller.setVisualsActive(false, true);
      await wait(20);
      expect(transport.stateGetCount).assertEqual(before + 1);
      await controller.stop();
    });

    it('defersStaleSnapshotUntilPendingMutationSettles', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.dropRouteAck = true;
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'defer-snapshot' });
      const stale = SonicMuxStore.createInitialSnapshot();
      controller.toggleRoute('phone-local', 'headset-a');
      transport.emitSnapshot(stale);
      await wait(20);
      const optimistic = controller.route('phone-local', 'headset-a');
      expect(optimistic ? optimistic.enabled : true).assertFalse();
      expect(optimistic ? optimistic.pending : false).assertTrue();

      const authoritative = SonicMuxStore.createInitialSnapshot();
      authoritative.routes = SonicMuxStore.setRouteEnabled(
        authoritative.routes, 'phone-local', 'headset-a', false, false);
      authoritative.selectedSceneId = 'custom';
      transport.reconnectSnapshot = authoritative;
      transport.acknowledgeLastRoute(true);
      await wait(30);
      const reconciled = controller.route('phone-local', 'headset-a');
      expect(reconciled ? reconciled.enabled : true).assertFalse();
      expect(reconciled ? reconciled.pending : true).assertFalse();
      expect(controller.snapshot.selectedSceneId).assertEqual('custom');
      await controller.stop();
    });

    it('defersStalePortStatusUntilPendingMutationSettles', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'defer-port-status' });
      const staleSnapshot = SonicMuxStore.createInitialSnapshot();
      const stalePort = staleSnapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      expect(stalePort !== undefined).assertTrue();
      if (stalePort) {
        stalePort.level = 0.34;
        transport.portStatusBeforeAck = stalePort;
      }
      const authoritative = SonicMuxStore.createInitialSnapshot();
      authoritative.ports = SonicMuxStore.setPortLevel(authoritative.ports, 'headset-a', 1.07);
      authoritative.selectedSceneId = 'custom';
      transport.reconnectSnapshot = authoritative;
      const stateGetsBeforeMutation = transport.stateGetCount;

      controller.setOutputLevel('headset-a', 1.07, true);
      await wait(30);

      const reconciled = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      expect(reconciled ? reconciled.level : -1).assertEqual(1.07);
      expect(controller.snapshot.selectedSceneId).assertEqual('custom');
      expect(transport.stateGetCount).assertEqual(stateGetsBeforeMutation + 1);
      await controller.stop();
    });

    it('rollsBackRouteGainToPreDragValue', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.rejectType = 'gain.set';
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'gain-rollback' });
      const before = controller.route('pc-usb', 'headset-a');
      expect(before !== undefined).assertTrue();
      const previous = before ? before.gain : 0;
      controller.setRouteGain('pc-usb', 'headset-a', 0.2, false);
      controller.setRouteGain('pc-usb', 'headset-a', 1.1, true);
      await wait(20);
      const after = controller.route('pc-usb', 'headset-a');
      expect(after ? after.gain : -1).assertEqual(previous);
      expect(transport.gainSendCount).assertEqual(1);
      expect(controller.snapshot.selectedSceneId).assertEqual('personal-mux');
      await controller.stop();
    });

    it('rollsBackOutputLevelToPreDragValue', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.rejectType = 'output.level';
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'level-rollback' });
      const before = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      expect(before !== undefined).assertTrue();
      const previous = before ? before.level : 0;
      controller.setOutputLevel('headset-a', 0.25, false);
      controller.setOutputLevel('headset-a', 1.05, true);
      await wait(20);
      const after = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      expect(after ? after.level : -1).assertEqual(previous);
      expect(transport.outputLevelSendCount).assertEqual(1);
      expect(controller.snapshot.selectedSceneId).assertEqual('personal-mux');
      await controller.stop();
    });

    it('rollsBackRejectedOutputMute', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.rejectType = 'mute.set';
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'mute-rollback' });
      const before = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      const previous = before ? before.muted : false;
      controller.togglePortMute('headset-a');
      await wait(20);
      const after = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      expect(after ? after.muted : !previous).assertEqual(previous);
      expect(controller.snapshot.selectedSceneId).assertEqual('personal-mux');
      expect(transport.muteSendCount).assertEqual(1);
      await controller.stop();
    });

    it('restoresWholeStateWhenSceneLoadIsRejected', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.rejectType = 'scene.load';
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'scene-rollback' });
      const target = controller.snapshot.scenes.find((scene) => scene.id === 'desk');
      expect(target !== undefined).assertTrue();
      if (target && target.outputLevels.length > 0) {
        target.outputLevels[0].level = 0.21;
        target.outputLevels[0].muted = true;
      }
      const previousScene = controller.snapshot.selectedSceneId;
      const previousRoutes = SonicMuxStore.cloneRoutes(controller.snapshot.routes);
      const beforePort = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      controller.loadScene('desk');
      await wait(20);
      const afterPort = controller.snapshot.ports.find((port: AudioPort) => port.id === 'headset-a');
      expect(controller.snapshot.selectedSceneId).assertEqual(previousScene);
      expect(controller.snapshot.routes.filter((route) => route.enabled).length)
        .assertEqual(previousRoutes.filter((route) => route.enabled).length);
      expect(afterPort ? afterPort.level : -1).assertEqual(beforePort ? beforePort.level : -2);
      expect(afterPort ? afterPort.muted : true).assertEqual(beforePort ? beforePort.muted : false);
      expect(transport.sceneLoadSendCount).assertEqual(1);
      await controller.stop();
    });

    it('retriesAndRollsBackTimedOutRouteMutation', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      transport.dropRouteAck = true;
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'timeout' });
      const before = controller.route('phone-local', 'headset-a');
      expect(before !== undefined).assertTrue();
      const previous = before ? before.enabled : false;
      controller.toggleRoute('phone-local', 'headset-a');
      await wait(20);
      const optimistic = controller.route('phone-local', 'headset-a');
      expect(optimistic ? optimistic.enabled : previous).assertEqual(!previous);
      await wait(3150);
      const after = controller.route('phone-local', 'headset-a');
      expect(after !== undefined).assertTrue();
      expect(after ? after.enabled : !previous).assertEqual(previous);
      await controller.stop();
    });

    it('acceptsAuthoritativeSnapshotAfterReconnect', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      const snapshot = SonicMuxStore.createInitialSnapshot();
      snapshot.manifest.name = 'Reconnected Test Hub';
      snapshot.ports = [snapshot.ports[0], snapshot.ports[4]];
      snapshot.routes = SonicMuxStore.createEmptyRoutes(snapshot.ports);
      snapshot.scenes = [];
      snapshot.selectedSceneId = 'custom';
      transport.reconnectSnapshot = snapshot;
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'reconnect' });
      await wait(20);
      expect(controller.snapshot.manifest.name).assertEqual('Reconnected Test Hub');
      expect(controller.snapshot.ports.length).assertEqual(2);
      await controller.stop();
    });

    it('automaticallyReconnectsAndRequestsAuthoritativeSnapshot', 0, async () => {
      const controller = new SonicMuxController();
      const transport = new ContractTransport();
      await controller.replaceTransport(transport, { host: 'test', port: 0, deviceId: 'auto-reconnect' });
      const snapshot = SonicMuxStore.createInitialSnapshot();
      snapshot.manifest.name = 'Auto Reconnected Hub';
      transport.reconnectSnapshot = snapshot;
      transport.simulateDisconnect();
      await wait(700);
      expect(transport.connectCount).assertEqual(2);
      expect(controller.snapshot.manifest.name).assertEqual('Auto Reconnected Hub');
      await controller.stop();
    });

    it('doesNotLetSupersededConnectionAffectReplacementTransport', 0, async () => {
      const controller = new SonicMuxController();
      const slow = new ContractTransport();
      slow.connectDelayMs = 180;
      const slowAttempt = controller.replaceTransport(
        slow, { host: 'slow', port: 0, deviceId: 'slow-hub' }).then(
        (): boolean => false,
        (): boolean => true);
      await wait(20);

      const replacement = new ContractTransport();
      await controller.replaceTransport(
        replacement, { host: 'fast', port: 0, deviceId: 'replacement-hub' });
      expect(await slowAttempt).assertTrue();
      await wait(200);

      expect(replacement.isConnected()).assertTrue();
      expect(replacement.stateGetCount).assertEqual(1);
      expect(controller.isControlReady()).assertTrue();
      expect(controller.transportStatus.detail).assertEqual('replacement-hub');
      await controller.stop();
    });
  });
}
