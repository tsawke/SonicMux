import {
  AudioGatewayStatus,
  AudioPort,
  CommandLogEntry,
  DiscoveredHub,
  HubManifest,
  MeterFrame,
  RouteState,
  SceneState,
  SchedulerAdvice,
  TelemetrySummary,
  TransportStatus
} from '../model/SonicMuxModels';
import { curves } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { SonicMuxStore } from '../model/SonicMuxStore';
import { PermissionService } from '../service/PermissionService';
import { AudioGatewayService } from '../service/AudioGatewayService';
import { SonicMuxController } from '../service/SonicMuxController';
import { BleGattTransport } from '../transport/BleGattTransport';
import { MockTransport } from '../transport/MockTransport';
import { TcpDebugTransport } from '../transport/TcpDebugTransport';
import { DevicesView } from '../view/DevicesView';
import { DiagnosticsView } from '../view/DiagnosticsView';
import { MixerView } from '../view/MixerView';
import { ScenesView } from '../view/ScenesView';

@Entry
@Component
struct Index {
  private controller: SonicMuxController = new SonicMuxController();
  private gatewayService: AudioGatewayService = new AudioGatewayService(
    (status: AudioGatewayStatus) => this.controller.updateAudioGateway(status));
  private readonly gatewaySessionToken: string = 'sonicmux-demo-session';

  @State activePanel: string = 'mixer';
  @State selectedOutputId: string = 'headset-a';
  @State ports: AudioPort[] = SonicMuxStore.createInitialSnapshot().ports;
  @State routes: RouteState[] = SonicMuxStore.createInitialSnapshot().routes;
  @State scenes: SceneState[] = SonicMuxStore.createInitialSnapshot().scenes;
  @State manifest: HubManifest = SonicMuxStore.createDemoManifest();
  @State selectedSceneId: string = 'personal-mux';
  @State meterFrame: MeterFrame = { timestamp: 0, meters: [], jitterMs: 0, packetLoss: 0, driftMs: 0 };
  @State transport: TransportStatus = {
    kind: 'mock', state: 'idle', label: 'Simulation Hub', detail: 'Starting', timestamp: Date.now()
  };
  @State discoveredHubs: DiscoveredHub[] = [];
  @State commandLog: CommandLogEntry[] = [];
  @State gateway: AudioGatewayStatus = {
    captureRequested: false, returnRequested: false,
    captureState: 'idle', returnState: 'idle', localRoute: 'Built-in speaker', sampleRate: 48000,
    jitterBufferMs: 30, detail: 'Phone audio gateway is idle.'
  };
  @State phase: boolean = false;
  @State panelOpacity: number = 1;
  @State panelOffset: number = 0;
  @State debugHost: string = '10.0.2.2';
  @State motionEnabled: boolean = true;
  @State wideLayout: boolean = false;
  @State controlReady: boolean = false;

  private phaseTimer: number = -1;
  private panelTimer: number = -1;
  private pageVisible: boolean = true;

  aboutToAppear(): void {
    this.controller.setListener(() => this.syncController());
    this.controller.start().catch((error: Error) => {
      console.error(`SonicMux start failed: ${error.message}`);
    });
    this.gatewayService.start();
    this.startVisualTimer();
  }

  aboutToDisappear(): void {
    this.stopVisualTimer();
    if (this.panelTimer >= 0) {
      clearTimeout(this.panelTimer);
      this.panelTimer = -1;
    }
    this.controller.setListener((): void => {});
    this.controller.stop().catch((error: Error) => {
      console.error(`SonicMux stop failed: ${error.message}`);
    });
    this.gatewayService.stop();
  }

  onPageShow(): void {
    this.pageVisible = true;
    this.controller.setVisualsActive(this.motionEnabled, true);
    this.gatewayService.setPolling(true);
    this.startVisualTimer();
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.stopVisualTimer();
    this.controller.setVisualsActive(false);
    this.gatewayService.setPolling(false);
  }

  private syncController(): void {
    const nextPorts = this.controller.snapshot.ports.slice();
    this.applyControllerState(nextPorts);
    const hasSelected = SonicMuxStore.outputs(nextPorts).find((port: AudioPort) => port.id === this.selectedOutputId);
    if (!hasSelected && SonicMuxStore.outputs(nextPorts).length > 0) {
      this.selectedOutputId = SonicMuxStore.outputs(nextPorts)[0].id;
    }
  }

  private applyControllerState(nextPorts: AudioPort[]): void {
    this.ports = nextPorts;
    this.routes = this.controller.snapshot.routes.slice();
    this.scenes = this.controller.snapshot.scenes.slice();
    this.manifest = this.controller.snapshot.manifest;
    this.selectedSceneId = this.controller.snapshot.selectedSceneId;
    this.meterFrame = this.controller.meterFrame;
    this.transport = this.controller.transportStatus;
    this.discoveredHubs = this.controller.discoveredHubs.slice();
    this.commandLog = this.controller.commandLog.slice();
    this.gateway = this.controller.audioGateway;
    this.controlReady = this.controller.isControlReady();
  }

  private startVisualTimer(): void {
    if (!this.motionEnabled || this.phaseTimer >= 0) {
      return;
    }
    this.phaseTimer = setInterval(() => {
      this.phase = !this.phase;
    }, 900);
  }

  private stopVisualTimer(): void {
    if (this.phaseTimer >= 0) {
      clearInterval(this.phaseTimer);
      this.phaseTimer = -1;
    }
  }

  private setMotionEnabled(enabled: boolean): void {
    this.motionEnabled = enabled;
    this.controller.setVisualsActive(enabled && this.pageVisible);
    if (enabled) {
      this.startVisualTimer();
    } else {
      this.stopVisualTimer();
      this.phase = false;
    }
  }

  private summary(): TelemetrySummary {
    return SonicMuxStore.summarize(this.ports, this.routes, this.meterFrame);
  }

  private advice(): SchedulerAdvice {
    return SonicMuxStore.advise(this.selectedSceneId, this.summary());
  }

  private choosePanel(panel: string): void {
    if (panel === this.activePanel) {
      return;
    }
    if (this.panelTimer >= 0) {
      clearTimeout(this.panelTimer);
    }
    if (!this.motionEnabled) {
      this.activePanel = panel;
      this.panelOpacity = 1;
      this.panelOffset = 0;
      return;
    }
    this.getUIContext().animateTo({ duration: 110, curve: Curve.EaseIn }, () => {
      this.panelOpacity = 0;
      this.panelOffset = 7;
    });
    this.panelTimer = setTimeout(() => {
      this.panelOffset = -7;
      this.getUIContext().animateTo({ duration: 230, curve: Curve.EaseOut }, () => {
        this.activePanel = panel;
        this.panelOpacity = 1;
        this.panelOffset = 0;
      });
      this.panelTimer = -1;
    }, 115);
  }

  private useMock(): void {
    this.controller.replaceTransport(new MockTransport(), {
      host: 'in-app', port: 0, deviceId: 'simulation'
    }).catch((error: Error) => console.error(`Mock connect failed: ${error.message}`));
  }

  private useTcp(): void {
    this.controller.replaceTransport(new TcpDebugTransport(), {
      host: this.debugHost, port: 8765, deviceId: 'debug-server'
    }).catch((error: Error) => console.error(`TCP connect failed: ${error.message}`));
  }

  private scanBle(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (!hostContext) {
      this.controller.markPermissionDenied('Bluetooth context');
      return;
    }
    const context = hostContext as common.UIAbilityContext;
    PermissionService.requestBluetooth(context).then((granted: boolean) => {
      if (!granted) {
        this.controller.markPermissionDenied('Bluetooth');
        return;
      }
      this.controller.prepareTransport(new BleGattTransport()).then(() => {
        this.controller.scanForHubs().catch((error: Error) => {
          console.error(`BLE scan failed: ${error.message}`);
        });
      }).catch((error: Error) => console.error(`BLE prepare failed: ${error.message}`));
    }).catch((error: Error) => {
      this.controller.markPermissionDenied('Bluetooth');
      console.error(`Bluetooth permission failed: ${error.message}`);
    });
  }

  private connectBle(deviceId: string): void {
    this.controller.connectPrepared({ host: '', port: 0, deviceId: deviceId }).catch((error: Error) => {
      console.error(`BLE connect failed: ${error.message}`);
    });
  }

  build() {
    Column() {
      this.Header()

      Scroll() {
        Column() {
          if (this.activePanel === 'mixer') {
            MixerView({
              ports: this.ports,
              routes: this.routes,
              selectedOutputId: this.selectedOutputId,
              phase: this.phase,
              wideLayout: this.wideLayout,
              controlEnabled: this.controlReady,
              summary: this.summary(),
              advice: this.advice(),
              onSelectOutput: (outputId: string) => {
                if (this.motionEnabled) {
                  this.getUIContext().animateTo({ curve: curves.springMotion(0.28, 0.86, 0.15) }, () => {
                    this.selectedOutputId = outputId;
                  });
                } else {
                  this.selectedOutputId = outputId;
                }
              },
              onToggleRoute: (inputId: string, outputId: string) => this.controller.toggleRoute(inputId, outputId),
              onRouteGain: (inputId: string, outputId: string, value: number, commit: boolean) => {
                this.controller.setRouteGain(inputId, outputId, value, commit);
              },
              onOutputLevel: (outputId: string, value: number, commit: boolean) => {
                this.controller.setOutputLevel(outputId, value, commit);
              },
              onOutputMute: (outputId: string) => this.controller.togglePortMute(outputId)
            })
          } else if (this.activePanel === 'devices') {
            DevicesView({
              manifest: this.manifest,
              ports: this.ports,
              transport: this.transport,
              discoveredHubs: this.discoveredHubs,
              gateway: this.gateway,
              gatewayHost: this.debugHost,
              phase: this.phase,
              controlEnabled: this.controlReady,
              onUseMock: () => this.useMock(),
              onUseTcp: () => this.useTcp(),
              onScanBle: () => this.scanBle(),
              onConnectBle: (deviceId: string) => this.connectBle(deviceId),
              onConnectDevice: (portId: string, deviceId: string) => {
                this.controller.connectDevice(portId, deviceId);
              },
              onPairDevice: (portId: string) => this.controller.pairDevice(portId),
              onScanDevices: () => this.controller.scanAudioDevices(),
              onRenamePort: (portId: string, name: string) => this.controller.renamePort(portId, name),
              onGatewayHostChange: (host: string) => this.debugHost = host,
              onCaptureToggle: (enabled: boolean) => {
                this.gatewayService.setPlaybackCapture(enabled, this.debugHost, this.gatewaySessionToken);
              },
              onReturnToggle: (enabled: boolean) => {
                this.gatewayService.setReturnPlayer(enabled, this.debugHost, this.gatewaySessionToken);
              }
            })
          } else if (this.activePanel === 'scenes') {
            ScenesView({
              scenes: this.scenes,
              ports: this.ports,
              routes: this.routes,
              selectedSceneId: this.selectedSceneId,
              phase: this.phase,
              controlEnabled: this.controlReady,
              onLoadScene: (sceneId: string) => this.controller.loadScene(sceneId),
              onSaveScene: () => this.controller.saveScene()
            })
          } else {
            DiagnosticsView({
              manifest: this.manifest,
              transport: this.transport,
              gateway: this.gateway,
              frame: this.meterFrame,
              summary: this.summary(),
              logs: this.commandLog,
              reducedMotion: !this.motionEnabled,
              onReducedMotionChange: (reduced: boolean) => this.setMotionEnabled(!reduced)
            })
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 14, bottom: 28 })
        .opacity(this.panelOpacity)
        .translate({ y: this.panelOffset })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      this.BottomNavigation()
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0E0F11')
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const width = Number(newValue.width);
      this.wideLayout = width >= 620;
    })
  }

  @Builder
  Header() {
    Row({ space: 11 }) {
      Column({ space: 1 }) {
        Text('SONICMUX')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F5F3EE')
          .letterSpacing(0)
        Text('HARMONY AUDIO MATRIX')
          .fontSize(8)
          .fontWeight(FontWeight.Bold)
          .fontColor('#74787F')
          .letterSpacing(0)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Row({ space: 7 }) {
        Text('')
          .width(8)
          .height(8)
          .borderRadius(4)
          .backgroundColor(this.transportColor())
          .opacity(this.phase ? 1 : 0.56)
          .scale({ x: this.phase ? 1.16 : 0.88, y: this.phase ? 1.16 : 0.88 })
          .animation({ duration: 640, curve: Curve.EaseInOut })
        Column({ space: 1 }) {
          Text(this.transport.kind.toUpperCase())
            .fontSize(8)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.transportColor())
          Text(this.transport.state.toUpperCase())
            .fontSize(7)
            .fontColor('#74787F')
        }
        .alignItems(HorizontalAlign.Start)
      }
      .height(36)
      .padding({ left: 10, right: 10 })
      .borderRadius(8)
      .backgroundColor('#17191C')
      .border({ width: 1, color: '#292C31' })
    }
    .width('100%')
    .height(64)
    .padding({ left: 15, right: 15, top: 10, bottom: 8 })
    .backgroundColor('#0E0F11')
    .border({ width: { bottom: 1 }, color: '#24272C' })
  }

  @Builder
  BottomNavigation() {
    Row({ space: 5 }) {
      this.NavItem('mixer', 'MIX', '混音')
      this.NavItem('devices', 'DEV', '设备')
      this.NavItem('scenes', 'SCENE', '场景')
      this.NavItem('diagnostics', 'LOG', '诊断')
    }
    .width('100%')
    .height(66)
    .padding({ left: 8, right: 8, top: 7, bottom: 7 })
    .backgroundColor('#131518')
    .border({ width: { top: 1 }, color: '#292C31' })
  }

  @Builder
  NavItem(panel: string, code: string, label: string) {
    Column({ space: 2 }) {
      Text(code)
        .fontSize(8)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.activePanel === panel ? '#0E0F11' : '#777B82')
      Text(label)
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.activePanel === panel ? '#0E0F11' : '#A0A3A9')
    }
    .layoutWeight(1)
    .height(50)
    .justifyContent(FlexAlign.Center)
    .borderRadius(8)
    .backgroundColor(this.activePanel === panel ? '#F5F3EE' : '#1D1F23')
    .scale({ x: this.activePanel === panel ? 1 : 0.96, y: this.activePanel === panel ? 1 : 0.96 })
    .accessibilityGroup(true)
    .accessibilityText(`${label}${this.activePanel === panel ? '，当前页面' : ''}`)
    .onClick(() => this.choosePanel(panel))
  }

  private transportColor(): string {
    if (this.transport.state === 'connected') {
      return '#2BD6B4';
    }
    if (this.transport.state === 'error') {
      return '#FF7168';
    }
    if (this.transport.state === 'connecting' || this.transport.state === 'scanning') {
      return '#F5BD4F';
    }
    return '#74787F';
  }
}
