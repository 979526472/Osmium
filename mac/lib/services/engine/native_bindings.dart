import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final class OsmiumMobileClientConfigStruct extends Struct {
  @Int32()
  external int desiredWidth;
  @Int32()
  external int desiredHeight;
  @Int32()
  external int desiredFps;
  @Int32()
  external int desiredBitrateKbps;
  @Int32()
  external int codecPreference;
  @Int32()
  external int enableHdr;
  @Int32()
  external int enableYuv444;
  @Int32()
  external int enableAudio;
  @Int32()
  external int mouseMode;
}

final class OsmiumMobileStatsStruct extends Struct {
  @Uint32()
  external int fps;
  @Uint32()
  external int rttMs;
  @Uint32()
  external int bitrateKbps;
  @Uint32()
  external int packetLossPercentX100;
  @Uint32()
  external int decodeTimeUs;
  @Uint32()
  external int videoWidth;
  @Uint32()
  external int videoHeight;
  @Uint32()
  external int codecId;
  @Uint32()
  external int colorFlags;
  @Int32()
  external int transportRoute;
  @Uint32()
  external int receivedFrames;
  @Uint32()
  external int droppedFrames;
  @Int32()
  external int firstFrameRendered;
  @Int32()
  external int sessionActive;
}

final class OsmiumMobileGamepadStateStruct extends Struct {
  @Uint8()
  external int controllerIndex;
  @Uint8()
  external int connected;
  @Uint16()
  external int buttonsMask;
  @Uint8()
  external int leftTrigger;
  @Uint8()
  external int rightTrigger;
  @Int16()
  external int leftThumbX;
  @Int16()
  external int leftThumbY;
  @Int16()
  external int rightThumbX;
  @Int16()
  external int rightThumbY;
}

final class OsmiumMobileEventStruct extends Struct {
  @Int32()
  external int type;
  @Int32()
  external int flags;
  @Int32()
  external int payloadLen;
}

class NativeBindings {
  NativeBindings._(this._lib) {
    generateKeyPair = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Uint8>,
            Pointer<Int32>,
            Pointer<Pointer<Void>>,
          ),
          int Function(Pointer<Uint8>, Pointer<Int32>, Pointer<Pointer<Void>>)
        >('OsmiumMobile_GenerateKeyPair');

    deriveSessionMaterial = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Int32,
            Pointer<Uint8>,
            Pointer<Uint8>,
            Int32,
            Pointer<Utf8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            int,
            Pointer<Uint8>,
            Pointer<Uint8>,
            int,
            Pointer<Utf8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          )
        >('OsmiumMobile_DeriveSessionMaterial');

    destroyKeyPair = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_DestroyKeyPair');

    deriveAudioKey = _lib
        .lookupFunction<
          Int32 Function(Pointer<Uint8>, Pointer<Uint8>),
          int Function(Pointer<Uint8>, Pointer<Uint8>)
        >('OsmiumMobile_DeriveAudioKey');

    createSessionTransport = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Utf8>,
            Uint16,
            Int32,
            Int32,
            Pointer<Pointer<Void>>,
            Pointer<Utf8>,
            Int32,
          ),
          int Function(
            Pointer<Utf8>,
            int,
            int,
            int,
            Pointer<Pointer<Void>>,
            Pointer<Utf8>,
            int,
          )
        >('OsmiumMobile_CreateSessionTransport');

    setNatPunchConservative = _lib
        .lookupFunction<Void Function(Int32), void Function(int)>(
          'OsmiumMobile_SetNatPunchConservative',
        );

    configureTransportP2pUpgrade = _lib
        .lookupFunction<
          Void Function(
            Pointer<Void>,
            Int32,
            Pointer<Utf8>,
            Uint16,
            Int32,
            Int32,
          ),
          void Function(Pointer<Void>, int, Pointer<Utf8>, int, int, int)
        >('OsmiumMobile_ConfigureTransportP2pUpgrade');

    getTransportRoute = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('OsmiumMobile_GetTransportRoute');

    connectPeerP2P = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<Utf8>,
            Int32,
            Pointer<Int32>,
            Pointer<Utf8>,
            Int32,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<Utf8>,
            int,
            Pointer<Int32>,
            Pointer<Utf8>,
            int,
          )
        >('OsmiumMobile_ConnectPeerP2P');

    setTransportPunchHint = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Int32),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SetTransportPunchHint');

    enableRelay = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Pointer<Utf8>),
          int Function(Pointer<Void>, Pointer<Uint8>, Pointer<Utf8>)
        >('OsmiumMobile_EnableRelay');

    pushRelayBatch = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
          int Function(Pointer<Void>, Pointer<Uint8>, int)
        >('OsmiumMobile_PushRelayBatch');

    pollRelayOutgoing = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32, Pointer<Int32>),
          int Function(Pointer<Void>, Pointer<Uint8>, int, Pointer<Int32>)
        >('OsmiumMobile_PollRelayOutgoing');

    setTransportKey = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>),
          int Function(Pointer<Void>, Pointer<Uint8>)
        >('OsmiumMobile_SetTransportKey');

    setTransportEncryption = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)
        >('OsmiumMobile_SetTransportEncryption');

    setTransportKcpEnabled = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)
        >('OsmiumMobile_SetTransportKcpEnabled');

    setTransportHostRole = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_SetTransportHostRole');

    closeTransport = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_CloseTransport');

    transportGetKcpWaitSnd = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('OsmiumMobile_TransportGetKcpWaitSnd');

    transportSendPacket = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Uint8, Pointer<Uint8>, Int32),
          int Function(Pointer<Void>, int, Pointer<Uint8>, int)
        >('OsmiumMobile_TransportSendPacket');

    transportReceivePacket = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<Uint8>,
            Int32,
            Int32,
            Pointer<Int32>,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<Uint8>,
            int,
            int,
            Pointer<Int32>,
          )
        >('OsmiumMobile_TransportReceivePacket');

    authenticateClient = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<OsmiumMobileClientConfigStruct>,
            Int32,
            Pointer<Utf8>,
            Int32,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<OsmiumMobileClientConfigStruct>,
            int,
            Pointer<Utf8>,
            int,
          )
        >('OsmiumMobile_AuthenticateClient');

    try {
      waitFileHostAuth = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >('OsmiumMobile_WaitFileHostAuth');
    } on ArgumentError {
      waitFileHostAuth = null;
    }

    destroyTransport = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_DestroyTransport');

    startSession = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Int64,
            Pointer<OsmiumMobileClientConfigStruct>,
            Pointer<Pointer<Void>>,
          ),
          int Function(
            Pointer<Void>,
            int,
            Pointer<OsmiumMobileClientConfigStruct>,
            Pointer<Pointer<Void>>,
          )
        >('OsmiumMobile_StartSession');

    stopSession = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_StopSession');

    attachAudioTransport = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Void>),
          int Function(Pointer<Void>, Pointer<Void>)
        >('OsmiumMobile_AttachAudioTransport');

    updateSurface = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int64),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_UpdateSurface');

    getStats = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<OsmiumMobileStatsStruct>),
          int Function(Pointer<Void>, Pointer<OsmiumMobileStatsStruct>)
        >('OsmiumMobile_GetStats');

    pollEvent = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<OsmiumMobileEventStruct>,
            Pointer<Uint8>,
            Int32,
          ),
          int Function(
            Pointer<Void>,
            Pointer<OsmiumMobileEventStruct>,
            Pointer<Uint8>,
            int,
          )
        >('OsmiumMobile_PollEvent');

    sendMouseMove = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Float, Float),
          void Function(Pointer<Void>, int, double, double)
        >('OsmiumMobile_SendMouseMove');

    sendMouseButton = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Uint8, Int32),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SendMouseButton');

    sendMouseWheel = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int16, Int16),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SendMouseWheel');

    sendKey = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Uint16, Uint16, Int32, Int32),
          void Function(Pointer<Void>, int, int, int, int)
        >('OsmiumMobile_SendKey');

    sendUnicodeText = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Pointer<Utf8>, Int32),
          void Function(Pointer<Void>, Pointer<Utf8>, int)
        >('OsmiumMobile_SendUnicodeText');

    sendGamepad = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Pointer<OsmiumMobileGamepadStateStruct>),
          void Function(Pointer<Void>, Pointer<OsmiumMobileGamepadStateStruct>)
        >('OsmiumMobile_SendGamepad');

    sendTouch = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Uint16, Pointer<Uint8>, Int32),
          void Function(Pointer<Void>, int, Pointer<Uint8>, int)
        >('OsmiumMobile_SendTouch');

    switchDisplay = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SwitchDisplay');

    try {
      setHostDisplaySetting = _lib
          .lookupFunction<
            Int32 Function(Pointer<Void>, Uint32, Int32, Int32, Int32),
            int Function(Pointer<Void>, int, int, int, int)
          >('OsmiumMobile_SetHostDisplaySetting');
    } on ArgumentError {
      setHostDisplaySetting = null;
    }

    try {
      setHostDisplayScale = _lib
          .lookupFunction<
            Int32 Function(Pointer<Void>, Uint32, Int32, Int32),
            int Function(Pointer<Void>, int, int, int)
          >('OsmiumMobile_SetHostDisplayScale');
    } on ArgumentError {
      setHostDisplayScale = null;
    }

    try {
      setSessionVirtualDisplay = _lib
          .lookupFunction<
            Int32 Function(Pointer<Void>, Uint32, Int32, Int32, Int32),
            int Function(Pointer<Void>, int, int, int, int)
          >('OsmiumMobile_SetSessionVirtualDisplay');
    } on ArgumentError {
      setSessionVirtualDisplay = null;
    }

    updateVideoParams = _lib
        .lookupFunction<
          Void Function(
            Pointer<Void>,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
          ),
          void Function(Pointer<Void>, int, int, int, int, int, int)
        >('OsmiumMobile_UpdateVideoParams');

    setMouseMode = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Int32),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SetMouseMode');

    setAudioMute = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SetAudioMute');

    try {
      setAudioVolume = _lib
          .lookupFunction<
            Void Function(Pointer<Void>, Float),
            void Function(Pointer<Void>, double)
          >('OsmiumMobile_SetAudioVolume');
    } on ArgumentError {
      setAudioVolume = null;
    }

    releaseHeldInput = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_ReleaseHeldInput');

    setVirtualAudio = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Int32),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SetVirtualAudio');

    setMicCaptureEnabled = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)
        >('OsmiumMobile_SetMicCaptureEnabled');

    setTextFocusTracking = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SetTextFocusTracking');

    sendSystemAction = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SendSystemAction');

    try {
      sendLockPin = _lib
          .lookupFunction<
            Int32 Function(Pointer<Void>, Uint64, Pointer<Uint8>, Int32),
            int Function(Pointer<Void>, int, Pointer<Uint8>, int)
          >('OsmiumMobile_SendLockPin');
    } on ArgumentError {
      sendLockPin = null;
    }

    requestIdr = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_RequestIdr');

    sendAuxData = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
          int Function(Pointer<Void>, Pointer<Uint8>, int)
        >('OsmiumMobile_SendAuxData');

    if (Platform.isLinux) {
      final probe = _lib.lookupFunction<Int32 Function(), int Function()>(
        'OsmiumLinux_IsAv1DecodeSupported',
      );
      av1DecodeSupported = (_) => probe();
    } else {
      av1DecodeSupported = _lib
          .lookupFunction<Int32 Function(Int32), int Function(int)>(
            'OsmiumMac_IsHardwareDecodeSupported',
          );
    }
  }

  final DynamicLibrary _lib;

  static String _hostSymbol(String name) =>
      '${Platform.isLinux ? 'OsmiumLinux' : 'OsmiumMac'}_$name';

  late final deriveHostMaterial = _lib
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Uint8>,
          Int32,
          Pointer<Uint8>,
          Pointer<Uint8>,
          Int32,
          Pointer<Utf8>,
          Pointer<Uint8>,
          Pointer<Uint8>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Uint8>,
          int,
          Pointer<Uint8>,
          Pointer<Uint8>,
          int,
          Pointer<Utf8>,
          Pointer<Uint8>,
          Pointer<Uint8>,
        )
      >(_hostSymbol('DeriveHostMaterial'));
  late final setHostRole = _lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >(_hostSymbol('SetHostRole'));
  late final startHost = _lib
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Uint8>,
          Int32,
          Int32,
          Pointer<Pointer<Void>>,
          Pointer<Int32>,
          Pointer<Utf8>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Uint8>,
          int,
          int,
          Pointer<Pointer<Void>>,
          Pointer<Int32>,
          Pointer<Utf8>,
        )
      >(_hostSymbol('StartHostConfigured'));
  late final hostStatus = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >(_hostSymbol('HostStatus'));
  late final requestScreenLock = _lib
      .lookupFunction<Int32 Function(), int Function()>(
        'OsmiumMac_RequestScreenLock',
      );
  late final cancelHostTransport = _lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >(_hostSymbol('CancelHostTransport'));
  late final stopHost = _lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >(_hostSymbol('StopHost'));
  late final sendHostAux = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >(_hostSymbol('SendHostAux'));
  late final pollHostAux = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >(_hostSymbol('PollHostAux'));
  late final pollHostGamepad = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >('OsmiumMac_PollHostGamepad');
  late final attachHostAudio = _lib
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Void>),
        void Function(Pointer<Void>, Pointer<Void>)
      >(_hostSymbol('AttachHostAudio'));
  late final isVirtualDisplaySupported = _lib
      .lookupFunction<Int32 Function(), int Function()>(
        'OsmiumMac_IsVirtualDisplaySupported',
      );
  late final createVirtualDisplay = _lib
      .lookupFunction<
        Int32 Function(
          Uint32,
          Int32,
          Int32,
          Int32,
          Int32,
          Int32,
          Pointer<Uint32>,
          Pointer<Int32>,
          Pointer<Int32>,
        ),
        int Function(
          int,
          int,
          int,
          int,
          int,
          int,
          Pointer<Uint32>,
          Pointer<Int32>,
          Pointer<Int32>,
        )
      >('OsmiumMac_CreateVirtualDisplay');
  late final destroyVirtualDisplay = _lib
      .lookupFunction<Void Function(Uint32), void Function(int)>(
        'OsmiumMac_DestroyVirtualDisplay',
      );
  late final destroyAllVirtualDisplays = _lib
      .lookupFunction<Void Function(), void Function()>(
        'OsmiumMac_DestroyAllVirtualDisplays',
      );
  late final startHostExtended = _lib
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Uint8>,
          Int32,
          Int32,
          Pointer<Pointer<Void>>,
          Pointer<Int32>,
          Pointer<Utf8>,
          Uint32,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Uint8>,
          int,
          int,
          Pointer<Pointer<Void>>,
          Pointer<Int32>,
          Pointer<Utf8>,
          int,
        )
      >('OsmiumMac_StartHostExtended');

  late final int Function(int) av1DecodeSupported;

  static NativeBindings? _instance;

  static String get engineLibraryPath {
    final executableDir = File(Platform.resolvedExecutable).parent;
    return Platform.isLinux
        ? '${executableDir.path}/lib/libosmium_linux_engine.so'
        : '${executableDir.parent.path}/Frameworks/libosmium_mac_engine.dylib';
  }

  static NativeBindings? tryLoad() {
    if (_instance != null) return _instance;
    if (!Platform.isMacOS && !Platform.isLinux) return null;
    try {
      final lib = DynamicLibrary.open(engineLibraryPath);
      _instance = NativeBindings._(lib);
      return _instance;
    } catch (_) {
      return null;
    }
  }

  late final int Function(
    Pointer<Uint8>,
    Pointer<Int32>,
    Pointer<Pointer<Void>>,
  )
  generateKeyPair;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    Pointer<Uint8>,
    int,
    Pointer<Utf8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
  )
  deriveSessionMaterial;
  late final void Function(Pointer<Void>) destroyKeyPair;
  late final int Function(Pointer<Uint8>, Pointer<Uint8>) deriveAudioKey;

  late final int Function(
    Pointer<Utf8>,
    int,
    int,
    int,
    Pointer<Pointer<Void>>,
    Pointer<Utf8>,
    int,
  )
  createSessionTransport;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    Pointer<Utf8>,
    int,
    Pointer<Int32>,
    Pointer<Utf8>,
    int,
  )
  connectPeerP2P;
  late final void Function(Pointer<Void>, int, int) setTransportPunchHint;
  late final int Function(Pointer<Void>, Pointer<Uint8>, Pointer<Utf8>)
  enableRelay;
  late final int Function(Pointer<Void>, Pointer<Uint8>, int) pushRelayBatch;
  late final int Function(Pointer<Void>, Pointer<Uint8>, int, Pointer<Int32>)
  pollRelayOutgoing;
  late final int Function(Pointer<Void>, Pointer<Uint8>) setTransportKey;
  late final int Function(Pointer<Void>, int) setTransportEncryption;
  late final int Function(Pointer<Void>, int) setTransportKcpEnabled;
  late final void Function(Pointer<Void>) setTransportHostRole;
  late final void Function(Pointer<Void>) closeTransport;
  late final int Function(Pointer<Void>) transportGetKcpWaitSnd;
  late final int Function(Pointer<Void>, int, Pointer<Uint8>, int)
  transportSendPacket;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    int,
    int,
    Pointer<Int32>,
  )
  transportReceivePacket;
  late final void Function(int) setNatPunchConservative;
  late final void Function(Pointer<Void>, int, Pointer<Utf8>, int, int, int)
  configureTransportP2pUpgrade;
  late final int Function(Pointer<Void>) getTransportRoute;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    Pointer<OsmiumMobileClientConfigStruct>,
    int,
    Pointer<Utf8>,
    int,
  )
  authenticateClient;
  late final int Function(Pointer<Void>, Pointer<Uint8>, int)? waitFileHostAuth;
  late final void Function(Pointer<Void>) destroyTransport;

  late final int Function(
    Pointer<Void>,
    int,
    Pointer<OsmiumMobileClientConfigStruct>,
    Pointer<Pointer<Void>>,
  )
  startSession;
  late final void Function(Pointer<Void>) stopSession;
  late final int Function(Pointer<Void>, Pointer<Void>) attachAudioTransport;
  late final void Function(Pointer<Void>, int) updateSurface;
  late final int Function(Pointer<Void>, Pointer<OsmiumMobileStatsStruct>)
  getStats;
  late final int Function(
    Pointer<Void>,
    Pointer<OsmiumMobileEventStruct>,
    Pointer<Uint8>,
    int,
  )
  pollEvent;

  late final void Function(Pointer<Void>, int, double, double) sendMouseMove;
  late final void Function(Pointer<Void>, int, int) sendMouseButton;
  late final void Function(Pointer<Void>, int, int) sendMouseWheel;
  late final void Function(Pointer<Void>, int, int, int, int) sendKey;
  late final void Function(Pointer<Void>, Pointer<Utf8>, int) sendUnicodeText;
  late final void Function(
    Pointer<Void>,
    Pointer<OsmiumMobileGamepadStateStruct>,
  )
  sendGamepad;
  late final void Function(Pointer<Void>, int, Pointer<Uint8>, int) sendTouch;
  late final void Function(Pointer<Void>, int) switchDisplay;
  late final int Function(Pointer<Void>, int, int, int, int)?
  setHostDisplaySetting;
  late final int Function(Pointer<Void>, int, int, int, int)? setSuperScreen =
      _lib.providesSymbol('OsmiumMobile_SetSuperScreen')
      ? _lib.lookupFunction<
          Int32 Function(Pointer<Void>, Uint32, Int32, Int32, Int32),
          int Function(Pointer<Void>, int, int, int, int)
        >('OsmiumMobile_SetSuperScreen')
      : null;
  late final int Function(Pointer<Void>, int, int, int)? setHostDisplayScale;
  late final int Function(Pointer<Void>, int, int, int, int)?
  setSessionVirtualDisplay;
  late final void Function(Pointer<Void>, int, int, int, int, int, int)
  updateVideoParams;
  late final void Function(Pointer<Void>, int, int) setMouseMode;
  late final void Function(Pointer<Void>, int) setAudioMute;
  late final void Function(Pointer<Void>, double)? setAudioVolume;
  late final void Function(Pointer<Void>, int) releaseHeldInput;
  late final void Function(Pointer<Void>, int, int) setVirtualAudio;
  late final int Function(Pointer<Void>, int) setMicCaptureEnabled;
  late final void Function(Pointer<Void>, int) setTextFocusTracking;
  late final void Function(Pointer<Void>, int) sendSystemAction;
  late final int Function(Pointer<Void>, int, Pointer<Uint8>, int)? sendLockPin;
  late final void Function(Pointer<Void>) requestIdr;
  late final int Function(Pointer<Void>, Pointer<Uint8>, int) sendAuxData;
}
