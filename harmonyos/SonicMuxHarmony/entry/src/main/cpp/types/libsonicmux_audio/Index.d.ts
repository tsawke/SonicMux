export interface NativeGatewayCapabilities {
  playbackCapture: boolean;
  returnRenderer: boolean;
  sampleRate: number;
  channels: number;
  packetMs: number;
  packetHeaderBytes: number;
}

export interface NativeGatewayStatus {
  captureRunning: boolean;
  returnRunning: boolean;
  returnPlaying: boolean;
  packetsSent: number;
  packetsReceived: number;
  packetsDropped: number;
  underruns: number;
  bufferedMs: number;
  jitterTargetMs: number;
  captureError: string;
  returnError: string;
}

interface SonicMuxAudioNative {
  getCapabilities(): NativeGatewayCapabilities;
  startPlaybackCapture(host: string, port: number, token: string): number;
  stopPlaybackCapture(): void;
  startReturnPlayer(host: string, hubPort: number, bindPort: number, token: string): number;
  stopReturnPlayer(): void;
  getStatus(): NativeGatewayStatus;
}

declare const sonicMuxAudio: SonicMuxAudioNative;
export default sonicMuxAudio;
