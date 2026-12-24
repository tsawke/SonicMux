import {
  AudioGatewayStatus,
  CommandLogEntry,
  HubManifest,
  MeterFrame,
  TelemetrySummary,
  TransportStatus
} from '../model/SonicMuxModels';

@Component
export struct DiagnosticsView {
  @Prop manifest: HubManifest = {
    hubId: '', name: 'SonicMux Hub', model: '--', firmware: '--', protocolVersion: 1,
    maxInputs: 4, maxOutputs: 4, supportsBleControl: true, supportsTcpDebug: true,
    supportsPhoneGateway: true
  };
  @Prop transport: TransportStatus = {
    kind: 'mock', state: 'idle', label: 'Simulation Hub', detail: 'Not connected', timestamp: 0
  };
  @Prop gateway: AudioGatewayStatus = {
    captureRequested: false, returnRequested: false,
    captureState: 'idle', returnState: 'idle', localRoute: 'Built-in speaker', sampleRate: 48000,
    jitterBufferMs: 30, detail: 'Idle'
  };
  @Prop frame: MeterFrame = { timestamp: 0, meters: [], jitterMs: 0, packetLoss: 0, driftMs: 0 };
  @Prop summary: TelemetrySummary = {
    activeRoutes: 0, totalRoutes: 0, averageLatencyMs: 0, weakPorts: 0, jitterMs: 0, packetLoss: 0
  };
  @Prop logs: CommandLogEntry[] = [];
  @Prop reducedMotion: boolean = false;
  onReducedMotionChange: (enabled: boolean) => void = (enabled: boolean): void => {};

  build() {
    Column({ space: 18 }) {
      this.PlaneOverview()
      this.NetworkMetrics()
      this.ProtocolPanel()
      this.RuntimePanel()
      this.LogPanel()
    }
    .width('100%')
  }

  @Builder
  PlaneOverview() {
    Column({ space: 10 }) {
      this.SectionHeading('SYSTEM PLANES', this.manifest.model)
      Row({ space: 8 }) {
        this.Plane('PHONE', 'CONTROL', this.transport.state === 'connected' ? '#2BD6B4' : '#F5BD4F')
        Column({ space: 3 }) {
          Text(this.controlLinkLabel())
            .fontSize(8)
            .fontWeight(FontWeight.Bold)
            .fontColor('#777B82')
          Text('CONTROL LINK')
            .fontSize(7)
            .fontWeight(FontWeight.Bold)
            .fontColor('#4D5158')
        }
        this.Plane('HUB', 'PCM + DSP', '#F5BD4F')
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row({ space: 8 }) {
        this.StatusPill('CONTROL', this.transport.state.toUpperCase(), this.statusColor())
        this.StatusPill('CAPTURE', this.gateway.captureState.toUpperCase(), '#62A9FF')
        this.StatusPill('RETURN', this.gateway.returnState.toUpperCase(), '#8CD56D')
      }
      .width('100%')
    }
    .width('100%')
    .padding(13)
    .borderRadius(8)
    .backgroundColor('#191B1F')
    .border({ width: 1, color: '#2B2E34' })
  }

  @Builder
  Plane(title: string, detail: string, color: string) {
    Column({ space: 4 }) {
      Text(title)
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor('#F5F3EE')
      Text(detail)
        .fontSize(8)
        .fontWeight(FontWeight.Bold)
        .fontColor(color)
    }
    .width(104)
    .height(62)
    .justifyContent(FlexAlign.Center)
    .borderRadius(8)
    .backgroundColor('#111316')
    .border({ width: 1, color: '#2A2D32' })
  }

  @Builder
  StatusPill(label: string, value: string, color: string) {
    Column({ space: 3 }) {
      Text(label)
        .fontSize(8)
        .fontWeight(FontWeight.Bold)
        .fontColor('#6F737A')
      Text(value)
        .fontSize(9)
        .fontWeight(FontWeight.Bold)
        .fontColor(color)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height(48)
    .justifyContent(FlexAlign.Center)
    .borderRadius(7)
    .backgroundColor('#111316')
  }

  @Builder
  NetworkMetrics() {
    Column({ space: 10 }) {
      this.SectionHeading('AUDIO GATEWAY', 'SMX1 / PCM16 / 5 ms')
      Row({ space: 8 }) {
        this.Metric('JITTER', `${this.frame.jitterMs} ms`, '#2BD6B4')
        this.Metric('LOSS', `${(this.frame.packetLoss * 100).toFixed(2)}%`, '#FF7168')
        this.Metric('DRIFT', `${this.frame.driftMs.toFixed(1)} ms`, '#62A9FF')
      }
      .width('100%')
      Text(this.gateway.detail)
        .fontSize(10)
        .fontColor('#85888F')
        .lineHeight(15)
        .width('100%')
        .maxLines(3)
    }
    .width('100%')
  }

  @Builder
  Metric(label: string, value: string, color: string) {
    Column({ space: 4 }) {
      Text(label)
        .fontSize(8)
        .fontWeight(FontWeight.Bold)
        .fontColor('#6F737A')
      Text(value)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(color)
    }
    .layoutWeight(1)
    .height(54)
    .justifyContent(FlexAlign.Center)
    .borderRadius(8)
    .backgroundColor('#181A1E')
    .border({ width: 1, color: '#292C31' })
  }

  @Builder
  ProtocolPanel() {
    Column({ space: 8 }) {
      this.SectionHeading('PROTOCOL', `v${this.manifest.protocolVersion}`)
      Row() {
        Text('ACK TIMEOUT')
          .fontSize(9)
          .fontColor('#777B82')
        Text('1000 ms / 2 retries')
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor('#D9D6CF')
          .layoutWeight(1)
          .textAlign(TextAlign.End)
      }
      Row() {
        Text('AUDIO TRANSPORT')
          .fontSize(9)
          .fontColor('#777B82')
        Text('Wi-Fi UDP, never BLE')
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor('#D9D6CF')
          .layoutWeight(1)
          .textAlign(TextAlign.End)
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor('#17191C')
    .border({ width: 1, color: '#282B30' })
  }

  @Builder
  RuntimePanel() {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text('REDUCE MOTION')
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor('#D9D6CF')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.reducedMotion })
        .accessibilityText('Reduce motion')
        .selectedColor('#62A9FF')
        .switchPointColor('#F5F3EE')
        .onChange((value: boolean) => this.onReducedMotionChange(value))
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor('#17191C')
    .border({ width: 1, color: '#282B30' })
  }

  @Builder
  LogPanel() {
    Column({ space: 9 }) {
      this.SectionHeading('CONTROL LOG', `${this.logs.length} events`)
      ForEach(this.logs.slice(0, 14), (entry: CommandLogEntry) => {
        Row({ space: 9 }) {
          Text(entry.direction.toUpperCase())
            .fontSize(8)
            .fontWeight(FontWeight.Bold)
            .fontColor(entry.direction === 'tx' ? '#F5BD4F' : (entry.direction === 'rx' ? '#62A9FF' : '#8CD56D'))
            .width(28)
          Column({ space: 2 }) {
            Text(entry.type)
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor('#D9D6CF')
            Text(entry.summary)
              .fontSize(9)
              .fontColor('#777B82')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text(entry.status.toUpperCase())
            .fontSize(8)
            .fontWeight(FontWeight.Bold)
            .fontColor(entry.status === 'error' ? '#FF7168' : (entry.status === 'pending' ? '#F5BD4F' : '#2BD6B4'))
        }
        .width('100%')
        .height(48)
        .padding({ left: 10, right: 10, top: 7, bottom: 7 })
        .borderRadius(7)
        .backgroundColor('#17191C')
      }, (entry: CommandLogEntry) => `${entry.id}-${entry.status}`)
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
    return '#F5BD4F';
  }

  private controlLinkLabel(): string {
    if (this.transport.kind === 'mock') {
      return 'SIM';
    }
    return this.transport.kind.toUpperCase();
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
