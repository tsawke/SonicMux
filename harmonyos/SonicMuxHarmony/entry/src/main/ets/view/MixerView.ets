import {
  AudioPort,
  RouteState,
  SchedulerAdvice,
  TelemetrySummary
} from '../model/SonicMuxModels';
import { SonicMuxStore } from '../model/SonicMuxStore';

@Component
export struct MixerView {
  @Prop ports: AudioPort[] = [];
  @Prop routes: RouteState[] = [];
  @Prop selectedOutputId: string = '';
  @Prop phase: boolean = false;
  @Prop wideLayout: boolean = false;
  @Prop controlEnabled: boolean = false;
  @Prop summary: TelemetrySummary = {
    activeRoutes: 0,
    totalRoutes: 0,
    averageLatencyMs: 0,
    weakPorts: 0,
    jitterMs: 0,
    packetLoss: 0
  };
  @Prop advice: SchedulerAdvice = {
    mode: 'Low Latency',
    title: 'Waiting for state',
    reason: 'The Hub has not reported its routing graph.',
    risk: 'No telemetry.'
  };

  onSelectOutput: (outputId: string) => void = (outputId: string): void => {};
  onToggleRoute: (inputId: string, outputId: string) => void =
    (inputId: string, outputId: string): void => {};
  onRouteGain: (inputId: string, outputId: string, value: number, commit: boolean) => void =
    (inputId: string, outputId: string, value: number, commit: boolean): void => {};
  onOutputLevel: (outputId: string, value: number, commit: boolean) => void =
    (outputId: string, value: number, commit: boolean): void => {};
  onOutputMute: (outputId: string) => void = (outputId: string): void => {};

  private inputs(): AudioPort[] {
    return SonicMuxStore.inputs(this.ports);
  }

  private outputs(): AudioPort[] {
    return SonicMuxStore.outputs(this.ports);
  }

  private selectedOutput(): AudioPort {
    const match = this.outputs().find((port: AudioPort) => port.id === this.selectedOutputId);
    if (match) {
      return match;
    }
    return this.outputs()[0];
  }

  private route(inputId: string): RouteState {
    const match = this.routes.find((route: RouteState) => {
      return route.inputId === inputId && route.outputId === this.selectedOutputId;
    });
    if (match) {
      return match;
    }
    return {
      inputId: inputId,
      outputId: this.selectedOutputId,
      enabled: false,
      gain: 0.72,
      muted: false,
      pending: false
    };
  }

  private matrixRoute(inputId: string, outputId: string): RouteState {
    const match = this.routes.find((route: RouteState) => {
      return route.inputId === inputId && route.outputId === outputId;
    });
    if (match) {
      return match;
    }
    return {
      inputId: inputId,
      outputId: outputId,
      enabled: false,
      gain: 0.72,
      muted: false,
      pending: false
    };
  }

  private matrixWidth(): number {
    return 104 + this.outputs().length * 70;
  }

  build() {
    Column({ space: 20 }) {
      this.TelemetryBand()
      this.OutputSelector()
      if (this.outputs().length > 0) {
        this.OutputMaster(this.selectedOutput())
        if (this.wideLayout) {
          this.FullMatrix()
        } else {
          this.SignalFlow()
        }
        this.InputMixer()
      }
      this.AdviceBand()
    }
    .width('100%')
  }

  @Builder
  TelemetryBand() {
    Row({ space: 8 }) {
      this.Metric('ROUTES', `${this.summary.activeRoutes}/${this.summary.totalRoutes}`, '#F5BD4F')
      this.Metric('LATENCY', `${this.summary.averageLatencyMs} ms`, '#62A9FF')
      this.Metric('JITTER', `${this.summary.jitterMs} ms`, '#2BD6B4')
    }
    .width('100%')
  }

  @Builder
  Metric(label: string, value: string, color: string) {
    Column({ space: 5 }) {
      Text(label)
        .fontSize(9)
        .fontWeight(FontWeight.Bold)
        .fontColor('#777B82')
        .letterSpacing(0)
      Text(value)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(color)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    .height(62)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 11, right: 8 })
    .borderRadius(8)
    .backgroundColor('#191B1F')
    .border({ width: 1, color: '#292C31' })
  }

  @Builder
  OutputSelector() {
    Column({ space: 10 }) {
      this.SectionHeading('OUTPUT MIX', `${this.outputs().length} buses`)
      Scroll() {
        Row({ space: 9 }) {
          ForEach(this.outputs(), (output: AudioPort) => {
            this.OutputChip(output)
          }, (output: AudioPort) => output.id)
        }
      }
      .width('100%')
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
  }

  @Builder
  OutputChip(output: AudioPort) {
    Column({ space: 8 }) {
      Row({ space: 7 }) {
        Text('')
          .width(8)
          .height(8)
          .borderRadius(4)
          .backgroundColor(output.state === 'online' ? output.color : '#555960')
          .opacity(output.state === 'online' && this.phase ? 1 : 0.62)
          .animation({ duration: 640, curve: Curve.EaseInOut })
        Text(output.state === 'online' ? 'LIVE' : 'OFF')
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor(output.state === 'online' ? output.color : '#777B82')
        Blank()
        Text(`${output.slot}`)
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor('#777B82')
      }
      .width('100%')

      Text(output.name)
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor('#F5F3EE')
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(output.deviceName)
        .fontSize(10)
        .fontColor('#8B8E95')
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(148)
    .height(92)
    .padding(11)
    .borderRadius(8)
    .backgroundColor(this.selectedOutputId === output.id ? '#24272C' : '#17191C')
    .border({ width: 1, color: this.selectedOutputId === output.id ? output.color : '#282B30' })
    .scale({
      x: this.selectedOutputId === output.id ? 1 : 0.97,
      y: this.selectedOutputId === output.id ? 1 : 0.97
    })
    .accessibilityGroup(true)
    .accessibilityText(`${output.name}，${output.deviceName}${this.selectedOutputId === output.id ? '，selected' : ''}`)
    .onClick(() => this.onSelectOutput(output.id))
  }

  @Builder
  OutputMaster(output: AudioPort) {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 3 }) {
          Text(output.name)
            .fontSize(21)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F5F3EE')
            .maxLines(1)
          Text(`${output.role}  /  ${output.codec}`)
            .fontSize(10)
            .fontColor('#8B8E95')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button(output.muted ? 'UNMUTE' : 'MUTE')
          .height(34)
          .padding({ left: 12, right: 12 })
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor(output.muted ? '#0E0F11' : '#FF7168')
          .backgroundColor(output.muted ? '#FF7168' : '#241B1B')
          .border({ width: 1, color: '#67302D' })
          .borderRadius(8)
          .enabled(this.controlEnabled)
          .onClick(() => this.onOutputMute(output.id))
      }
      .width('100%')

      Row({ space: 10 }) {
        this.LevelMeter(output.meter, output.color, 96)
        Slider({ value: output.level, min: 0, max: 1.2, step: 0.01 })
          .layoutWeight(1)
          .accessibilityText(`${output.name} output level`)
          .selectedColor(output.color)
          .trackColor('#30343A')
          .blockColor('#F5F3EE')
          .enabled(this.controlEnabled)
          .onChange((value: number, mode: SliderChangeMode) => {
            this.onOutputLevel(output.id, value,
              mode === SliderChangeMode.End || mode === SliderChangeMode.Click);
          })
        Text(SonicMuxStore.formatGain(output.level))
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(output.color)
          .width(60)
          .textAlign(TextAlign.End)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 15, bottom: 15 })
    .backgroundColor('#1B1D21')
    .border({ width: 1, color: '#30343A' })
    .borderRadius(8)
  }

  @Builder
  SignalFlow() {
    Column({ space: 8 }) {
      this.SectionHeading('SIGNAL FLOW', this.selectedOutput().name)
      ForEach(this.inputs(), (input: AudioPort, index: number) => {
        this.FlowLine(input, this.route(input.id), index)
      }, (input: AudioPort) => `${this.selectedOutputId}-${input.id}`)
    }
    .width('100%')
  }

  @Builder
  FullMatrix() {
    Column({ space: 10 }) {
      this.SectionHeading('FULL MATRIX', `${this.inputs().length} inputs / ${this.outputs().length} outputs`)
      Scroll() {
        Column({ space: 0 }) {
          Row() {
            Text('IN / OUT')
              .width(104)
              .padding({ left: 10 })
              .fontSize(9)
              .fontWeight(FontWeight.Bold)
              .fontColor('#777B82')
            ForEach(this.outputs(), (output: AudioPort) => {
              Text(output.name)
                .width(70)
                .height(42)
                .padding({ left: 5, right: 5 })
                .fontSize(9)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.selectedOutputId === output.id ? output.color : '#A0A3A9')
                .textAlign(TextAlign.Center)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .onClick(() => this.onSelectOutput(output.id))
            }, (output: AudioPort) => `matrix-head-${output.id}`)
          }
          .width(this.matrixWidth())
          .height(42)
          .backgroundColor('#17191C')

          ForEach(this.inputs(), (input: AudioPort, index: number) => {
            Row() {
              Row({ space: 7 }) {
                Text('')
                  .width(7)
                  .height(7)
                  .borderRadius(4)
                  .backgroundColor(input.state === 'online' ? input.color : '#555960')
                Text(input.name)
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(input.state === 'offline' ? '#686B72' : '#D9D6CF')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width(104)
              .height(52)
              .padding({ left: 10, right: 6 })

              ForEach(this.outputs(), (output: AudioPort) => {
                this.MatrixCell(input, output, this.matrixRoute(input.id, output.id))
              }, (output: AudioPort) => `matrix-${input.id}-${output.id}`)
            }
            .width(this.matrixWidth())
            .height(52)
            .backgroundColor(index % 2 === 0 ? '#1B1D21' : '#17191C')
          }, (input: AudioPort) => `matrix-row-${input.id}`)
        }
        .width(this.matrixWidth())
      }
      .width('100%')
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
    .border({ width: { top: 1, bottom: 1 }, color: '#292C31' })
  }

  @Builder
  MatrixCell(input: AudioPort, output: AudioPort, route: RouteState) {
    Column({ space: 3 }) {
      Text(route.pending ? '...' : (route.enabled ? 'ON' : '-'))
        .fontSize(9)
        .fontWeight(FontWeight.Bold)
        .fontColor(route.enabled ? output.color : '#5D6168')
      Text(route.enabled ? SonicMuxStore.formatGain(route.gain) : '')
        .height(11)
        .fontSize(8)
        .fontColor(route.enabled ? input.color : '#5D6168')
        .maxLines(1)
    }
    .width(70)
    .height(52)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(route.enabled ? '#24272C' : Color.Transparent)
    .border({
      width: route.enabled ? 1 : 0,
      color: route.pending ? '#F5BD4F' : output.color
    })
    .opacity(input.state === 'offline' || output.state === 'offline' ? 0.45 : 1)
    .accessibilityGroup(true)
    .accessibilityText(`${input.name} to ${output.name}，${route.enabled ? 'on' : 'off'}`)
    .onClick(() => {
      if (this.controlEnabled && !route.pending &&
        input.state !== 'offline' && output.state !== 'offline') {
        this.onToggleRoute(input.id, output.id);
      }
    })
  }

  @Builder
  FlowLine(input: AudioPort, route: RouteState, index: number) {
    Row({ space: 9 }) {
      Text(input.name)
        .fontSize(10)
        .fontWeight(FontWeight.Medium)
        .fontColor(route.enabled ? '#D9D6CF' : '#666A71')
        .width(84)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(2)
          .backgroundColor(route.enabled ? input.color : '#30333A')
          .opacity(route.enabled ? 0.55 : 0.35)
        if (route.enabled) {
          Text('')
            .width(28)
            .height(4)
            .borderRadius(2)
            .backgroundColor(input.color)
            .shadow({ radius: 8, color: input.color, offsetX: 0, offsetY: 0 })
            .translate({ x: this.phase ? 112 + index * 6 : 8 + index * 3 })
            .opacity(route.pending ? 0.45 : 0.9)
            .animation({ duration: 640, curve: Curve.EaseInOut })
        }
      }
      .layoutWeight(1)
      .height(40)
      .clip(true)

      Text(route.enabled ? 'ON' : 'OFF')
        .fontSize(9)
        .fontWeight(FontWeight.Bold)
        .fontColor(route.enabled ? this.selectedOutput().color : '#666A71')
        .width(28)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .height(40)
    .accessibilityGroup(true)
    .accessibilityText(`${input.name} to ${this.selectedOutput().name}，${route.enabled ? 'on' : 'off'}`)
    .onClick(() => {
      if (this.controlEnabled && !route.pending && input.state !== 'offline' &&
        this.selectedOutput().state !== 'offline') {
        this.onToggleRoute(input.id, this.selectedOutputId);
      }
    })
  }

  @Builder
  InputMixer() {
    Column({ space: 10 }) {
      this.SectionHeading('INPUTS', `${this.selectedOutput().name} mix`)
      ForEach(this.inputs(), (input: AudioPort) => {
        this.InputChannel(input, this.route(input.id))
      }, (input: AudioPort) => `${this.selectedOutputId}-${input.id}`)
    }
    .width('100%')
  }

  @Builder
  InputChannel(input: AudioPort, route: RouteState) {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 3 }) {
          Row({ space: 7 }) {
            Text('')
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(input.state === 'online' ? input.color : '#555960')
            Text(input.name)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F5F3EE')
              .maxLines(1)
          }
          Text(`${input.deviceName}  /  ${input.codec}`)
            .fontSize(10)
            .fontColor('#85888F')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(route.pending ? 'SYNC' : (route.enabled ? 'ROUTED' : 'MUTED'))
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor(route.enabled ? '#2BD6B4' : '#6C7077')

        Toggle({ type: ToggleType.Switch, isOn: route.enabled })
          .accessibilityText(`${input.name} to ${this.selectedOutput().name}`)
          .selectedColor('#2BD6B4')
          .switchPointColor('#F5F3EE')
          .enabled(this.controlEnabled && !route.pending && input.state !== 'offline' &&
            this.selectedOutput().state !== 'offline')
          .onChange(() => this.onToggleRoute(input.id, this.selectedOutputId))
      }
      .width('100%')

      Row({ space: 10 }) {
        this.LevelMeter(input.meter, input.color, 62)
        Slider({ value: route.gain, min: 0, max: 1.4, step: 0.01 })
          .layoutWeight(1)
          .accessibilityText(`${input.name} gain to ${this.selectedOutput().name}`)
          .enabled(this.controlEnabled && route.enabled && !route.pending && input.state !== 'offline')
          .selectedColor(route.enabled ? input.color : '#4A4D53')
          .trackColor('#30343A')
          .blockColor('#F5F3EE')
          .onChange((value: number, mode: SliderChangeMode) => {
            this.onRouteGain(input.id, this.selectedOutputId, value,
              mode === SliderChangeMode.End || mode === SliderChangeMode.Click);
          })
        Text(SonicMuxStore.formatGain(route.gain))
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(route.enabled ? input.color : '#666A71')
          .width(60)
          .textAlign(TextAlign.End)
      }
      .width('100%')
    }
    .width('100%')
    .padding(13)
    .borderRadius(8)
    .backgroundColor(route.enabled ? '#1F2227' : '#17191C')
    .border({ width: 1, color: route.enabled ? '#363A41' : '#272A2F' })
    .opacity(input.state === 'offline' ? 0.55 : 1)
    .scale({ x: route.enabled ? 1 : 0.988, y: route.enabled ? 1 : 0.988 })
  }

  @Builder
  LevelMeter(level: number, color: string, widthValue: number) {
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width(widthValue)
        .height(5)
        .borderRadius(3)
        .backgroundColor('#30343A')
      Row()
        .width(Math.max(3, widthValue * Math.min(1, level)))
        .height(5)
        .borderRadius(3)
        .backgroundColor(color)
        .shadow({ radius: level > 0.72 ? 8 : 0, color: color, offsetX: 0, offsetY: 0 })
        .animation({ duration: 72, curve: Curve.EaseOut })
    }
    .width(widthValue)
    .height(12)
  }

  @Builder
  AdviceBand() {
    Row({ space: 11 }) {
      Column({ space: 3 }) {
        Text(this.advice.mode.toUpperCase())
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor('#2BD6B4')
        Text(this.advice.title)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F5F3EE')
          .maxLines(2)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(this.summary.weakPorts > 0 ? 'CHECK' : 'STABLE')
        .fontSize(9)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.summary.weakPorts > 0 ? '#FF7168' : '#8CD56D')
        .padding({ left: 10, right: 10, top: 7, bottom: 7 })
        .borderRadius(8)
        .backgroundColor(this.summary.weakPorts > 0 ? '#2A1B1B' : '#172319')
    }
    .width('100%')
    .padding(13)
    .borderRadius(8)
    .backgroundColor('#17191C')
    .border({ width: 1, color: '#282B30' })
  }

  @Builder
  SectionHeading(title: string, trailing: string) {
    Row({ space: 10 }) {
      Text(title)
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#D9D6CF')
      Text(trailing)
        .fontSize(10)
        .fontColor('#72767D')
        .layoutWeight(1)
        .textAlign(TextAlign.End)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }
}
