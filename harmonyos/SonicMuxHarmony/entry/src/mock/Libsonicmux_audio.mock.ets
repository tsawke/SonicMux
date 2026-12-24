interface MockNativeStatus {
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

const previewStatus: MockNativeStatus = {
  captureRunning: false,
  returnRunning: false,
  returnPlaying: false,
  packetsSent: 0,
  packetsReceived: 0,
  packetsDropped: 0,
  underruns: 0,
  bufferedMs: 0,
  jitterTargetMs: 30,
  captureError: 'Playback capture requires a HarmonyOS device.',
  returnError: 'PCM return playback requires a HarmonyOS device.'
};

const NativeMock: Record<string, Object> = {
  'getCapabilities': (): Record<string, Object> => {
    return {
      'playbackCapture': false,
      'returnRenderer': false,
      'sampleRate': 48000,
      'channels': 2,
      'packetMs': 5,
      'packetHeaderBytes': 38
    };
  },
  'startPlaybackCapture': (): number => -100,
  'stopPlaybackCapture': (): void => {},
  'startReturnPlayer': (): number => -100,
  'stopReturnPlayer': (): void => {},
  'getStatus': (): MockNativeStatus => previewStatus
};

export default NativeMock;
