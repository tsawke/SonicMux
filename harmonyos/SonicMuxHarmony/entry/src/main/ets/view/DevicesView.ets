import {
  AudioGatewayStatus,
  AudioPort,
  DiscoveredHub,
  HubManifest,
  TransportStatus
} from '../model/SonicMuxModels';
import { SonicMuxStore } from '../model/SonicMuxStore';

@Component
export struct DevicesView {
  @Prop manifest: HubManifest = {
    hubId: '', name: 'SonicMux Hub', model: '--', firmware: '--', protocolVersion: 1,
    maxInputs: 4, maxOutputs: 4, supportsBleControl: true, supportsTcpDebug: true,
    supportsPhoneGateway: true
  };
  @Prop ports: AudioPort[] = [];
  @Prop transport: TransportStatus = {
    kind: 'mock', state: 'idle', label: 'Simulation Hub', detail: 'Not connected', timestamp: 0
  };
  @Prop discoveredHubs: DiscoveredHub[] = [];
  @Prop gateway: AudioGatewayStatus = {
    captureRequested: false, returnRequested: false,
    captureState: 'idle', returnState: 'idle', localRoute: 'Built-in speaker', sampleRate: 48000,
    jitterBufferMs: 30, detail: 'Idle'
  };
  @Prop phase: boolean = false;
  @Prop gatewayHost: string = '10.0.2.2';
  @Prop controlEnabled: boolean = false;

  onUseMock: () => void = (): void => {};
  onUseTcp: () => void = (): void => {};
  onScanBle: () => void = (): void => {};
  onConnectBle: (deviceId: string) => void = (deviceId: string): void => {};
  onConnectDevice: (portId: string, deviceId: string) => void =
    (portId: string, deviceId: string): void => {};
  onPairDevice: (portId: string) => void = (portId: string): void => {};
  onScanDevices: () => void = (): void => {};
  onRenamePort: (portId: string, name: string) => void =
    (portId: string, name: string): void => {};
  onCaptureToggle: (enabled: boolean) => void = (enabled: boolean): void => {};
  onReturnToggle: (enabled: boolean) => void = (enabled: boolean): void => {};
  onGatewayHostChange: (host: string) => void = (host: string): void => {};

  build() {
    Column({ space: 20 }) {
      this.HubPanel()
      this.TransportSelector()
      if (this.discoveredHubs.length > 0) {
        this.DiscoveryResults()
      }
      this.GatewayPanel()
      Button('SCAN AUDIO ACCESSORIES')
        .width('100%')
        .height(42)
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor('#0E0F11')
        .backgroundColor('#62A9FF')
        .borderRadius(8)
        .enabled(this.controlEnabled)
        .onClick(this.onScanDevices)
      this.PortSection('INPUT PORTS', SonicMuxStore.inputs(this.ports))
      this.PortSection('OUTPUT PORTS', SonicMuxStore.outputs(this.ports))
    }
    .width('100%')
  }

  @Builder
  HubPanel() {
    Column({ space: 12 }) {
      Row({ space: 11 }) {
        Stack({ alignContent: Alignment.Center }) {
          Text('')
            .width(46)
            .height(46)
            .borderRadius(23)
            .backgroundColor(this.transport.state === 'connected' ? '#14302A' : '#24272C')
          Text('SM')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.transport.state === 'connected' ? '#2BD6B4' : '#888C93')
        }
        .width(46)
        .height(46)

        Column({ space: 3 }) {
          Text(this.manifest.name)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F5F3EE')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${this.manifest.model}  /  FW ${this.manifest.firmware}`)
            .fontSize(10)
            .fontColor('#85888F')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.transport.state.toUpperCase())
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.statusColor())
      }
      .width('100%')

      Row({ space: 8 }) {
        this.HubMetric('INPUTS', `${SonicMuxStore.inputs(this.ports).length}/${this.manifest.maxInputs}`)
        this.HubMetric('OUTPUTS', `${SonicMuxStore.outputs(this.ports).length}/${this.manifest.maxOutputs}`)
        this.HubMetric('PROTO', `v${this.manifest.protocolVersion}`)
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(8)
    .backgroundColor('#1A1C20')
    .border({ width: 1, color: '#2D3036' })
  }

  @Builder
  HubMetric(label: string, value: string) {
    Column({ space: 3 }) {
      Text(label)
        .fontSize(8)
        .fontWeight(FontWeight.Bold)
        .fontColor('#6F737A')
      Text(value)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor('#D9D6CF')
    }
    .layoutWeight(1)
    .height(48)
    .justifyContent(FlexAlign.Center)
    .borderRadius(7)
    .backgroundColor('#121417')
  }

  @Builder
  TransportSelector() {
    Column({ space: 10 }) {
      this.SectionHeading('CONTROL LINK', this.transport.detail)
      Row({ space: 7 }) {
        this.TransportButton('SIM', 'mock', this.onUseMock)
        this.TransportButton('TCP', 'tcp', this.onUseTcp)
        this.TransportButton(this.transport.state === 'scanning' ? 'SCANNING' : 'BLE', 'ble', this.onScanBle)
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  TransportButton(label: string, kind: string, action: () => void) {
    Button(label)
      .height(42)
      .layoutWeight(1)
      .fontSize(11)
      .fontWeight(FontWeight.Bold)
      .fontColor(this.transport.kind === kind ? '#0E0F11' : '#96999F')
      .backgroundColor(this.transport.kind === kind ? '#F5BD4F' : '#1B1D21')
      .border({ width: 1, color: this.transport.kind === kind ? '#F5BD4F' : '#2D3036' })
      .borderRadius(8)
      .onClick(action)
  }

  @Builder
  DiscoveryResults() {
    Column({ space: 9 }) {
      this.SectionHeading('DISCOVERED HUBS', `${this.discoveredHubs.length} found`)
      ForEach(this.discoveredHubs, (hub: DiscoveredHub) => {
        Row({ space: 10 }) {
          Text('')
            .width(9)
            .height(9)
            .borderRadius(5)
            .backgroundColor(hub.rssi > -60 ? '#8CD56D' : '#F5BD4F')
            .opacity(this.phase ? 1 : 0.58)
            .animation({ duration: 640, curve: Curve.EaseInOut })
          Column({ space: 2 }) {
            Text(hub.name)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F5F3EE')
            Text(`${hub.deviceId}  /  ${hub.rssi} dBm`)
              .fontSize(9)
              .fontColor('#777B82')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Button('CONNECT')
            .height(38)
            .padding({ left: 11, right: 11 })
            .fontSize(9)
            .fontWeight(FontWeight.Bold)
            .fontColor('#0E0F11')
            .backgroundColor('#2BD6B4')
            .borderRadius(7)
            .onClick(() => this.onConnectBle(hub.deviceId))
        }
        .width('100%')
        .padding(11)
        .borderRadius(8)
        .backgroundColor('#181A1E')
        .border({ width: 1, color: '#292C31' })
      }, (hub: DiscoveredHub) => hub.deviceId)
    }
    .width('100%')
  }

  @Builder
  GatewayPanel() {
    Column({ space: 12 }) {
      this.SectionHeading('PHONE AUDIO GATEWAY', this.gateway.localRoute)
      TextInput({ text: this.gatewayHost, placeholder: 'Hub IPv4 address' })
        .width('100%')
        .height(40)
        .fontSize(12)
        .fontColor('#D9D6CF')
        .placeholderColor('#646970')
        .backgroundColor('#0F1514')
        .border({ width: 1, color: '#28514A' })
        .borderRadius(7)
        .maxLength(253)
        .onChange((value: string) => this.onGatewayHostChange(value.trim()))
      this.GatewayRow('LOCAL PLAYBACK', this.gateway.captureState.toUpperCase(),
        this.gateway.captureRequested,
        this.onCaptureToggle)
      this.GatewayRow('HUB RETURN', this.gateway.returnState.toUpperCase(),
        this.gateway.returnRequested,
        this.onReturnToggle)
      Row() {
        Text(`${this.gateway.sampleRate / 1000} kHz PCM16`)
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor('#62A9FF')
        Text(`${this.gateway.jitterBufferMs} ms buffer`)
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor('#2BD6B4')
          .layoutWeight(1)
          .textAlign(TextAlign.End)
      }
      .width('100%')
      Text(this.gateway.detail)
        .width('100%')
        .fontSize(9)
        .fontColor('#737E7B')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding(13)
    .borderRadius(8)
    .backgroundColor('#151D1C')
    .border({ width: 1, color: '#28514A' })
  }

  @Builder
  GatewayRow(label: string, state: string, enabled: boolean, action: (enabled: boolean) => void) {
    Row({ space: 9 }) {
      Text(label)
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#D9D6CF')
        .layoutWeight(1)
      Text(state)
        .fontSize(9)
        .fontWeight(FontWeight.Bold)
        .fontColor(enabled ? '#2BD6B4' : '#777B82')
      Toggle({ type: ToggleType.Switch, isOn: enabled })
        .accessibilityText(label)
        .selectedColor('#2BD6B4')
        .switchPointColor('#F5F3EE')
        .onChange((value: boolean) => action(value))
    }
    .width('100%')
  }

  @Builder
  PortSection(title: string, ports: AudioPort[]) {
    Column({ space: 9 }) {
      this.SectionHeading(title, `${ports.filter((port: AudioPort) => port.state === 'online').length} online`)
      ForEach(ports, (port: AudioPort) => {
        DevicePortRow({
          port: port,
          controlEnabled: this.controlEnabled,
          onPair: (portId: string) => this.onPairDevice(portId),
          onReconnect: (portId: string, deviceId: string) => this.onConnectDevice(portId, deviceId),
          onRename: (portId: string, name: string) => this.onRenamePort(portId, name)
        })
      }, (port: AudioPort) => port.id)
    }
    .width('100%')
  }

  private statusColor(): string {
    if (this.transport.state === 'connected') {
      return '#2BD6B4';
    }
    if (this.transport.state === 'error') {
      return '#FF7168';
    }
    if (this.transport.state === 'scanning' || this.transport.state === 'connecting') {
      return '#F5BD4F';
    }
    return '#777B82';
  }

  @Builder
  SectionHeading(title: string, trailing: string) {
    Row({ space: 10 }) {
      Text(title)
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#D9D6CF')
      Text(trailing)
        .fontSize(9)
        .fontColor('#72767D')
        .layoutWeight(1)
        .textAlign(TextAlign.End)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }
}

@Component
struct DevicePortRow {
  @Prop @Watch('onPortChanged') port: AudioPort;
  @Prop controlEnabled: boolean = false;
  @State draftName: string = '';
  @State observedPortName: string = '';

  onPair: (portId: string) => void = (portId: string): void => {};
  onReconnect: (portId: string, deviceId: string) => void =
    (portId: string, deviceId: string): void => {};
  onRename: (portId: string, name: string) => void =
    (portId: string, name: string): void => {};

  aboutToAppear(): void {
    this.draftName = this.port.name;
    this.observedPortName = this.port.name;
  }

  private onPortChanged(): void {
    if (this.port.name !== this.observedPortName) {
      this.observedPortName = this.port.name;
      this.draftName = this.port.name;
    }
  }

  private commitRename(): void {
    const name = this.draftName.trim();
    if (name.length > 0 && name !== this.port.name) {
      this.onRename(this.port.id, name);
    }
    this.draftName = this.port.name;
  }

  build() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(`${this.port.slot}`)
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0E0F11')
      }
      .width(28)
      .height(28)
      .justifyContent(FlexAlign.Center)
      .borderRadius(7)
      .backgroundColor(this.port.state === 'online' ? this.port.color : '#555960')

      Column({ space: 3 }) {
        TextInput({ text: this.draftName })
          .height(30)
          .accessibilityText(`Rename ${this.port.name}`)
          .padding(0)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F5F3EE')
          .backgroundColor(Color.Transparent)
          .maxLines(1)
          .maxLength(40)
          .enabled(this.controlEnabled)
          .onChange((value: string) => this.draftName = value)
          .onSubmit(() => this.commitRename())
          .onBlur(() => this.commitRename())
        Text(`${this.port.deviceName}  /  ${this.port.codec}`)
          .fontSize(9)
          .fontColor('#777B82')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 3 }) {
        Text(SonicMuxStore.connectionLabel(this.port.state))
          .fontSize(8)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.port.state === 'online' ? this.port.color : '#777B82')
        Text(this.port.latencyMs > 0 ? `${this.port.latencyMs} ms` : '--')
          .fontSize(9)
          .fontColor('#777B82')
      }
      .alignItems(HorizontalAlign.End)

      if (this.port.state !== 'online' && this.port.capabilities.indexOf('pair') >= 0 &&
        this.port.deviceId.length === 0) {
        Button('PAIR')
          .height(36)
          .padding({ left: 9, right: 9 })
          .fontSize(8)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0E0F11')
          .backgroundColor('#F5BD4F')
          .borderRadius(7)
          .enabled(this.controlEnabled)
          .onClick(() => this.onPair(this.port.id))
      } else if ((this.port.state === 'offline' || this.port.state === 'degraded' ||
        this.port.state === 'connecting') && this.port.deviceId.length > 0) {
        Button('RETRY')
          .height(36)
          .padding({ left: 9, right: 9 })
          .fontSize(8)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0E0F11')
          .backgroundColor('#F5BD4F')
          .borderRadius(7)
          .enabled(this.controlEnabled)
          .onClick(() => this.onReconnect(this.port.id, this.port.deviceId))
      } else if (this.port.state === 'online' && this.port.capabilities.indexOf('pair') >= 0) {
        Button('REPLACE')
          .height(36)
          .padding({ left: 9, right: 9 })
          .fontSize(8)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0E0F11')
          .backgroundColor('#F5BD4F')
          .borderRadius(7)
          .enabled(this.controlEnabled)
          .onClick(() => this.onPair(this.port.id))
      }
    }
    .width('100%')
    .height(68)
    .padding(11)
    .borderRadius(8)
    .backgroundColor('#181A1E')
    .border({ width: 1, color: '#292C31' })
  }

}
