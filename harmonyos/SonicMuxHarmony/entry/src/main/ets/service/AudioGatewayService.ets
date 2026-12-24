import { audio } from '@kit.AudioKit';
import sonicMuxAudio, { NativeGatewayStatus } from 'libsonicmux_audio.so';
import { AudioGatewayStatus } from '../model/SonicMuxModels';

export type AudioGatewayListener = (status: AudioGatewayStatus) => void;

export class AudioGatewayService {
  private listener: AudioGatewayListener;
  private pollTimer: number = -1;
  private captureRequested: boolean = false;
  private returnRequested: boolean = false;
  private captureCallError: string = '';
  private returnCallError: string = '';
  private started: boolean = false;
  private localRoute: string = 'System media output';
  private routingManager: audio.AudioRoutingManager | undefined = undefined;
  private readonly rendererInfo: audio.AudioRendererInfo = {
    usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
    rendererFlags: 0
  };
  private readonly routeListener = (devices: audio.AudioDeviceDescriptors): void => {
    this.updateRoute(devices);
  };

  constructor(listener: AudioGatewayListener) {
    this.listener = listener;
  }

  start(): void {
    if (this.started) {
      this.setPolling(true);
      return;
    }
    this.started = true;
    this.observeLocalRoute();
    this.publish();
    this.setPolling(true);
  }

  setPolling(enabled: boolean): void {
    if (!enabled) {
      if (this.pollTimer >= 0) {
        clearInterval(this.pollTimer);
        this.pollTimer = -1;
      }
      return;
    }
    if (this.pollTimer < 0) {
      this.pollTimer = setInterval(() => this.publish(), 250);
    }
  }

  stop(): void {
    this.started = false;
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
    try {
      if (this.routingManager) {
        this.routingManager.off('preferOutputDeviceChangeForRendererInfo', this.routeListener);
      }
    } catch (error) {
      console.warn(`Audio route observer stop failed: ${error}`);
    }
    this.routingManager = undefined;
    this.captureRequested = false;
    this.returnRequested = false;
    this.captureCallError = '';
    this.returnCallError = '';
    try {
      sonicMuxAudio.stopPlaybackCapture();
    } catch (error) {
      console.warn(`Playback capture stop failed: ${error}`);
    }
    try {
      sonicMuxAudio.stopReturnPlayer();
    } catch (error) {
      console.warn(`Return player stop failed: ${error}`);
    }
    this.publish();
  }

  setPlaybackCapture(enabled: boolean, hubHost: string, sessionToken: string): void {
    if (!enabled) {
      this.captureRequested = false;
      this.captureCallError = '';
      try {
        sonicMuxAudio.stopPlaybackCapture();
      } catch (error) {
        console.warn(`Playback capture stop failed: ${error}`);
      }
      this.publish();
      return;
    }
    this.captureRequested = true;
    this.captureCallError = '';
    try {
      const code = sonicMuxAudio.startPlaybackCapture(hubHost, 49152, sessionToken);
      if (code !== 0) {
        this.captureCallError = `Playback capture start failed (${code})`;
      }
    } catch (error) {
      this.captureCallError = `Playback capture start failed: ${error}`;
    }
    this.publish();
  }

  setReturnPlayer(enabled: boolean, hubHost: string, sessionToken: string): void {
    if (!enabled) {
      this.returnRequested = false;
      this.returnCallError = '';
      try {
        sonicMuxAudio.stopReturnPlayer();
      } catch (error) {
        console.warn(`Return player stop failed: ${error}`);
      }
      this.publish();
      return;
    }
    this.returnRequested = true;
    this.returnCallError = '';
    try {
      const code = sonicMuxAudio.startReturnPlayer(hubHost, 49152, 49153, sessionToken);
      if (code !== 0) {
        this.returnCallError = `Return player start failed (${code})`;
      }
    } catch (error) {
      this.returnCallError = `Return player start failed: ${error}`;
    }
    this.publish();
  }

  private observeLocalRoute(): void {
    try {
      this.routingManager = audio.getAudioManager().getRoutingManager();
      const preferred = this.routingManager.getPreferredOutputDeviceForRendererInfoSync(this.rendererInfo);
      this.updateRoute(preferred);
      this.routingManager.on('preferOutputDeviceChangeForRendererInfo', this.rendererInfo, this.routeListener);
    } catch (error) {
      this.localRoute = 'System media output';
      console.warn(`Audio route observer unavailable: ${error}`);
    }
  }

  private updateRoute(devices: audio.AudioDeviceDescriptors): void {
    if (devices.length === 0) {
      this.localRoute = 'System media output';
    } else {
      const name = devices[0].name;
      this.localRoute = name.length > 0 ? name : `System device ${devices[0].deviceType}`;
    }
    this.publish();
  }

  private publish(): void {
    let nativeStatus: NativeGatewayStatus;
    try {
      nativeStatus = sonicMuxAudio.getStatus();
    } catch (error) {
      this.listener({
        captureRequested: this.captureRequested,
        returnRequested: this.returnRequested,
        captureState: 'unavailable',
        returnState: 'unavailable',
        localRoute: this.localRoute,
        sampleRate: 48000,
        jitterBufferMs: 30,
        detail: `Native audio gateway unavailable: ${error}`
      });
      return;
    }

    const captureError = nativeStatus.captureError.length > 0 ?
      nativeStatus.captureError : this.captureCallError;
    const returnError = nativeStatus.returnError.length > 0 ?
      nativeStatus.returnError : this.returnCallError;
    const captureState = nativeStatus.captureRunning ? 'streaming' :
      (this.captureRequested ?
        (captureError.length > 0 ? 'unavailable' : 'permission') : 'idle');
    const returnState = nativeStatus.returnPlaying ? 'playing' :
      (nativeStatus.returnRunning ? 'buffering' :
        (this.returnRequested ?
          (returnError.length > 0 ? 'unavailable' : 'buffering') : 'idle'));
    const traffic = `${nativeStatus.packetsSent} up / ${nativeStatus.packetsReceived} down / ` +
      `${nativeStatus.packetsDropped} lost / ${nativeStatus.underruns} underrun`;
    const activeErrors: string[] = [];
    if (this.captureRequested && captureError.length > 0) {
      activeErrors.push(captureError);
    }
    if (this.returnRequested && returnError.length > 0) {
      activeErrors.push(returnError);
    }
    this.listener({
      captureRequested: this.captureRequested,
      returnRequested: this.returnRequested,
      captureState: captureState,
      returnState: returnState,
      localRoute: this.localRoute,
      sampleRate: 48000,
      jitterBufferMs: nativeStatus.jitterTargetMs,
      detail: activeErrors.length > 0 ? activeErrors.join(' | ') : traffic
    });
  }
}
