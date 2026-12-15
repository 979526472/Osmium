import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:ffi/ffi.dart';

import '../../core/strings.dart';
import '../../core/models/host_status.dart';
import '../../core/models/osmium_settings.dart';
import '../session/host_capture_config.dart';
import 'native_bindings.dart';

class NativeKeyPair {
  NativeKeyPair({required this.handle, required this.publicKeySpkiDer});

  final Pointer<Void> handle;
  final Uint8List publicKeySpkiDer;

  String get publicKeyBase64 => base64Encode(publicKeySpkiDer);
}

class DerivedSessionMaterial {
  const DerivedSessionMaterial({
    required this.aesKey32,
    required this.authTag32,
  });

  final Uint8List aesKey32;
  final Uint8List authTag32;

  String get authTagBase64 => base64Encode(authTag32);

  Uint8List bindSignalingAuthTag([Uint8List? tag]) => Uint8List.fromList(
    crypto.Hmac(crypto.sha256, aesKey32).convert([
      ...ascii.encode('OSM1-CONNECT-AUTH-V2'),
      ...(tag ?? authTag32),
    ]).bytes,
  );
}

class TransportCreationResult {
  const TransportCreationResult({
    required this.handle,
    required this.candidatesJson,
  });

  final Pointer<Void> handle;
  final String candidatesJson;
}

class P2PConnectResult {
  const P2PConnectResult({
    required this.success,
    required this.route,
    required this.endpoint,
  });

  final bool success;
  final int route;
  final String endpoint;
}

class NativeEngineEvent {
  const NativeEngineEvent({
    required this.type,
    required this.flags,
    required this.payload,
  });

  final int type;
  final int flags;
  final Uint8List payload;
}

class VirtualDisplayCreateResult {
  const VirtualDisplayCreateResult({
    required this.displayId,
    required this.actualWidth,
    required this.actualHeight,
  });

  final int displayId;
  final int actualWidth;
  final int actualHeight;
}

class OsmiumEngine {
  static const int _hostFixedFrameRateFlag = 1 << 4;
  static const int _hostDisplayIdFlag = 1 << 5;

  OsmiumEngine() : _bindings = NativeBindings.tryLoad();

  final NativeBindings? _bindings;

  bool get isAvailable => _bindings != null;

  late final bool supportsAv1 =
      _bindings?.av1DecodeSupported(VideoCodecPref.av1.index) == 1;

  NativeKeyPair? generateKeyPair() {
    final b = _bindings;
    if (b == null) return null;

    final pubBuf = calloc<Uint8>(256);
    final pubLen = calloc<Int32>()..value = 256;
    final outHandle = calloc<Pointer<Void>>();
    try {
      final ok = b.generateKeyPair(pubBuf, pubLen, outHandle);
      if (ok == 0 || outHandle.value == nullptr) return null;
      final len = pubLen.value;
      final bytes = Uint8List.fromList(pubBuf.asTypedList(len));
      return NativeKeyPair(handle: outHandle.value, publicKeySpkiDer: bytes);
    } finally {
      calloc.free(pubBuf);
      calloc.free(pubLen);
      calloc.free(outHandle);
    }
  }

  DerivedSessionMaterial? deriveSessionMaterial({
    required Pointer<Void> keyHandle,
    required Uint8List peerPubSpkiDer,
    required Uint8List sessionToken16,
    required Uint8List challengeNonce,
    required String accessCode,
    bool localIsHost = false,
  }) {
    final b = _bindings;
    if (b == null || keyHandle == nullptr) return null;

    final peerPtr = calloc<Uint8>(peerPubSpkiDer.length);
    final tokenPtr = calloc<Uint8>(16);
    final noncePtr = calloc<Uint8>(challengeNonce.length);
    final code = utf8.encode(accessCode);
    final codePtr = calloc<Uint8>(code.length + 1);
    codePtr.asTypedList(code.length).setAll(0, code);
    code.fillRange(0, code.length, 0);
    final aesOut = calloc<Uint8>(32);
    final tagOut = calloc<Uint8>(32);

    try {
      peerPtr.asTypedList(peerPubSpkiDer.length).setAll(0, peerPubSpkiDer);
      tokenPtr.asTypedList(16).setAll(0, sessionToken16.take(16));
      noncePtr.asTypedList(challengeNonce.length).setAll(0, challengeNonce);

      final derive = localIsHost
          ? b.deriveHostMaterial
          : b.deriveSessionMaterial;
      final ok = derive(
        keyHandle,
        peerPtr,
        peerPubSpkiDer.length,
        tokenPtr,
        noncePtr,
        challengeNonce.length,
        codePtr.cast<Utf8>(),
        aesOut,
        tagOut,
      );
      if (ok == 0) return null;
      return DerivedSessionMaterial(
        aesKey32: Uint8List.fromList(aesOut.asTypedList(32)),
        authTag32: Uint8List.fromList(tagOut.asTypedList(32)),
      );
    } finally {
      calloc.free(peerPtr);
      calloc.free(tokenPtr);
      calloc.free(noncePtr);
      codePtr.asTypedList(code.length).fillRange(0, code.length, 0);
      aesOut.asTypedList(32).fillRange(0, 32, 0);
      tagOut.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(codePtr);
      calloc.free(aesOut);
      calloc.free(tagOut);
    }
  }

  void destroyKeyPair(Pointer<Void>? handle) {
    if (handle == null || handle == nullptr) return;
    _bindings?.destroyKeyPair(handle);
  }

  Uint8List? deriveAudioKey(Uint8List aesKey32) {
    final b = _bindings;
    if (b == null || aesKey32.length < 32) return null;
    final inPtr = calloc<Uint8>(32);
    final outPtr = calloc<Uint8>(32);
    try {
      inPtr.asTypedList(32).setAll(0, aesKey32.take(32));
      if (b.deriveAudioKey(inPtr, outPtr) == 0) return null;
      return Uint8List.fromList(outPtr.asTypedList(32));
    } finally {
      calloc.free(inPtr);
      calloc.free(outPtr);
    }
  }

  TransportCreationResult? createTransport({
    required String? stunHost,
    required int stunPort,
  }) {
    final b = _bindings;
    if (b == null) return null;

    final hostPtr = stunHost?.toNativeUtf8() ?? nullptr;
    final outTransport = calloc<Pointer<Void>>();
    final jsonBuf = calloc<Uint8>(16384);
    try {
      final ok = b.createTransport(
        hostPtr,
        stunPort,
        outTransport,
        jsonBuf.cast<Utf8>(),
        16384,
      );
      if (ok == 0 || outTransport.value == nullptr) return null;
      final jsonStr = jsonBuf.cast<Utf8>().toDartString();
      return TransportCreationResult(
        handle: outTransport.value,
        candidatesJson: jsonStr,
      );
    } finally {
      if (hostPtr != nullptr) calloc.free(hostPtr);
      calloc.free(outTransport);
      calloc.free(jsonBuf);
    }
  }

  void setTransportPunchHint({
    required Pointer<Void> transport,
    required int punchDelayMs,
    required bool samePublicNetwork,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    b.setTransportPunchHint(transport, punchDelayMs, samePublicNetwork ? 1 : 0);
  }

  TransportCreationResult? createLocalTransport() {
    final b = _bindings;
    if (b == null) return null;
    final outTransport = calloc<Pointer<Void>>();
    final jsonBuf = calloc<Uint8>(4096);
    try {
      final ok = b.createLocalTransport(
        outTransport,
        jsonBuf.cast<Utf8>(),
        4096,
      );
      if (ok == 0 || outTransport.value == nullptr) return null;
      return TransportCreationResult(
        handle: outTransport.value,
        candidatesJson: jsonBuf.cast<Utf8>().toDartString(),
      );
    } finally {
      calloc.free(outTransport);
      calloc.free(jsonBuf);
    }
  }

  void setNatPunchConservative(bool enabled) {
    final b = _bindings;
    if (b == null) return;
    b.setNatPunchConservative(enabled ? 1 : 0);
  }

  void configureTransportP2pUpgrade({
    required Pointer<Void> transport,
    required bool enabled,
    String? stunHost,
    int stunPort = 0,
    int initialDelayMs = 0,
    int intervalMs = 0,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    final hostPtr = (stunHost != null && stunHost.isNotEmpty)
        ? stunHost.toNativeUtf8()
        : nullptr;
    try {
      b.configureTransportP2pUpgrade(
        transport,
        enabled ? 1 : 0,
        hostPtr,
        stunPort,
        initialDelayMs,
        intervalMs,
      );
    } finally {
      if (hostPtr != nullptr) calloc.free(hostPtr);
    }
  }

  int getTransportRoute(Pointer<Void>? transport) {
    final b = _bindings;
    if (b == null || transport == null || transport == nullptr) return 0;
    return b.getTransportRoute(transport);
  }

  P2PConnectResult connectPeerP2P({
    required Pointer<Void> transport,
    required Uint8List sessionToken16,
    required String peerCandidatesJson,
    int timeoutMs = 4500,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) {
      return const P2PConnectResult(success: false, route: 0, endpoint: '');
    }

    final tokenPtr = calloc<Uint8>(16);
    final candPtr = peerCandidatesJson.toNativeUtf8();
    final outRoute = calloc<Int32>();
    final outEp = calloc<Uint8>(256);
    try {
      tokenPtr.asTypedList(16).setAll(0, sessionToken16.take(16));
      final ok = b.connectPeerP2P(
        transport,
        tokenPtr,
        candPtr,
        timeoutMs,
        outRoute,
        outEp.cast<Utf8>(),
        256,
      );
      return P2PConnectResult(
        success: ok != 0,
        route: outRoute.value,
        endpoint: outEp.cast<Utf8>().toDartString(),
      );
    } finally {
      calloc.free(tokenPtr);
      calloc.free(candPtr);
      calloc.free(outRoute);
      calloc.free(outEp);
    }
  }

  bool enableRelay({
    required Pointer<Void> transport,
    required Uint8List sessionToken16,
    String label = 'wss-relay',
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return false;
    final tokenPtr = calloc<Uint8>(16);
    final labelPtr = label.toNativeUtf8();
    try {
      tokenPtr.asTypedList(16).setAll(0, sessionToken16.take(16));
      return b.enableRelay(transport, tokenPtr, labelPtr) != 0;
    } finally {
      calloc.free(tokenPtr);
      calloc.free(labelPtr);
    }
  }

  bool pushRelayBatch(Pointer<Void> transport, Uint8List bytes) {
    final b = _bindings;
    if (b == null || transport == nullptr || bytes.isEmpty) return false;
    final ptr = calloc<Uint8>(bytes.length);
    try {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
      return b.pushRelayBatch(transport, ptr, bytes.length) != 0;
    } finally {
      calloc.free(ptr);
    }
  }

  Uint8List? pollRelayOutgoing(Pointer<Void> transport) {
    final b = _bindings;
    if (b == null || transport == nullptr) return null;
    // Native returns -len (without popping) when the head packet is larger
    // than the supplied buffer. Grow once and retry so large clipboard/aux
    // packets cannot permanently stall the relay send queue.
    var cap = 4096;
    for (var attempt = 0; attempt < 2; attempt++) {
      final buf = calloc<Uint8>(cap);
      final droppable = calloc<Int32>();
      try {
        final n = b.pollRelayOutgoing(transport, buf, cap, droppable);
        if (n > 0) {
          return Uint8List.fromList(buf.asTypedList(n));
        }
        if (n == 0) return null;
        final required = -n;
        if (required <= cap) return null;
        cap = required;
      } finally {
        calloc.free(buf);
        calloc.free(droppable);
      }
    }
    return null;
  }

  void configureTransportCrypto({
    required Pointer<Void> transport,
    required Uint8List aesKey32,
    required bool enabled,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    final keyPtr = calloc<Uint8>(32);
    try {
      keyPtr.asTypedList(32).setAll(0, aesKey32.take(32));
      b.setTransportKey(transport, keyPtr);
      b.setTransportEncryption(transport, enabled ? 1 : 0);
    } finally {
      keyPtr.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(keyPtr);
    }
  }

  bool setTransportEncryption(Pointer<Void> transport, bool enabled) {
    final b = _bindings;
    if (b == null || transport == nullptr) return false;
    return b.setTransportEncryption(transport, enabled ? 1 : 0) != 0;
  }

  bool setTransportKey(Pointer<Void> transport, Uint8List aesKey32) {
    final b = _bindings;
    if (b == null || transport == nullptr || aesKey32.length < 32) return false;
    final keyPtr = calloc<Uint8>(32);
    try {
      keyPtr.asTypedList(32).setAll(0, aesKey32.take(32));
      return b.setTransportKey(transport, keyPtr) != 0;
    } finally {
      keyPtr.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(keyPtr);
    }
  }

  void setTransportKcpEnabled({
    required Pointer<Void> transport,
    required bool enabled,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    b.setTransportKcpEnabled(transport, enabled ? 1 : 0);
  }

  void setTransportHostRole(Pointer<Void> transport) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    b.setTransportHostRole(transport);
  }

  void closeTransport(Pointer<Void>? transport) {
    if (transport == null || transport == nullptr) return;
    _bindings?.closeTransport(transport);
  }

  int getTransportKcpWaitSnd(Pointer<Void> transport) {
    final b = _bindings;
    if (b == null || transport == nullptr) return 0;
    return b.transportGetKcpWaitSnd(transport);
  }

  bool sendTransportPacket(
    Pointer<Void> transport,
    int packetType,
    Uint8List payload,
  ) {
    final b = _bindings;
    if (b == null || transport == nullptr) return false;
    if (payload.isEmpty) {
      return b.transportSendPacket(transport, packetType & 0xFF, nullptr, 0) !=
          0;
    }
    final ptr = calloc<Uint8>(payload.length);
    try {
      ptr.asTypedList(payload.length).setAll(0, payload);
      return b.transportSendPacket(
            transport,
            packetType & 0xFF,
            ptr,
            payload.length,
          ) !=
          0;
    } finally {
      calloc.free(ptr);
    }
  }

  ({int status, int packetType, Uint8List payload}) receiveTransportPacket(
    Pointer<Void> transport,
    int maxPayloadLen,
    int timeoutMs,
  ) {
    final b = _bindings;
    if (b == null || transport == nullptr || maxPayloadLen < 0) {
      return (status: -1, packetType: 0, payload: Uint8List(0));
    }
    final outType = calloc<Uint8>();
    final outLen = calloc<Int32>();
    final outBuf = maxPayloadLen > 0 ? calloc<Uint8>(maxPayloadLen) : nullptr;
    try {
      final status = b.transportReceivePacket(
        transport,
        outType,
        outBuf,
        maxPayloadLen,
        timeoutMs,
        outLen,
      );
      if (status != 1) {
        return (
          status: status,
          packetType: outType.value,
          payload: Uint8List(0),
        );
      }
      final len = outLen.value.clamp(0, maxPayloadLen);
      final bytes = len > 0
          ? Uint8List.fromList(outBuf.asTypedList(len))
          : Uint8List(0);
      return (status: 1, packetType: outType.value, payload: bytes);
    } finally {
      calloc.free(outType);
      calloc.free(outLen);
      if (outBuf != nullptr) calloc.free(outBuf);
    }
  }

  bool get supportsStandaloneFileHost => _bindings?.waitFileHostAuth != null;

  int waitFileHostAuth(Pointer<Void> transport, Uint8List expectedTag, int timeoutMs) {
    final wait = _bindings?.waitFileHostAuth;
    if (wait == null || transport == nullptr || expectedTag.length != 32) return 0;
    final tag = calloc<Uint8>(32);
    try {
      tag.asTypedList(32).setAll(0, expectedTag);
      return wait(transport, tag, timeoutMs);
    } finally {
      tag.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(tag);
    }
  }

  /// Returns the native status (1 = accepted, 0 = timed out, -1 = rejected by
  /// host) plus the host-supplied error text. Matches Windows
  /// `Osmium_AuthenticateClient`, which retries over the relay on timeout but
  /// not on an explicit rejection.
  (int, String) authenticateClient({
    required Pointer<Void> transport,
    required Uint8List authTag32,
    required OsmiumSettings settings,
    int timeoutMs = 6000,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return (0, appStrings.engineIsnTReady);
    final tagPtr = calloc<Uint8>(32);
    final cfgPtr = _allocConfig(settings);
    final errBuf = calloc<Uint8>(512);
    try {
      tagPtr.asTypedList(32).setAll(0, authTag32.take(32));
      final status = b.authenticateClient(
        transport,
        tagPtr,
        cfgPtr,
        timeoutMs,
        errBuf.cast<Utf8>(),
        512,
      );
      return (status, errBuf.cast<Utf8>().toDartString());
    } finally {
      calloc.free(tagPtr);
      calloc.free(cfgPtr);
      calloc.free(errBuf);
    }
  }

  void setHostRole(Pointer<Void> transport) =>
      _bindings?.setHostRole(transport);

  (int, int) startHost(
    Pointer<Void> transport,
    Uint8List tag,
    bool viewOnly,
    int timeoutMs, {
    bool showCursor = true,
    bool captureAudio = true,
    HostCaptureConfig capture = const HostCaptureConfig(),
  }) {
    final b = _bindings;
    if (b == null || tag.length != 32) return (0, 0);
    final expected = calloc<Uint8>(32);
    final handle = calloc<Pointer<Void>>();
    final options = calloc<Int32>(8);
    // The last argument is platform-specific: XRandR name on Linux, wallpaper on macOS.
    final namedDisplay = Platform.isLinux && capture.x11Monitor.isNotEmpty;
    final displayId = Platform.isMacOS ? capture.macDisplayId : null;
    final extra = Platform.isLinux
        ? (namedDisplay ? capture.x11Monitor.toNativeUtf8() : nullptr)
        : capture.privacyWallpaperPath?.toNativeUtf8() ?? nullptr;
    try {
      options.asTypedList(8).setAll(0, [
        namedDisplay ? -1 : displayId?.toSigned(32) ?? capture.displayIndex,
        capture.maxWidth,
        capture.maxHeight,
        capture.maxFps,
        capture.maxBitrateKbps,
        capture.codec,
        capture.encoder,
        capture.udpVideoMtu,
      ]);
      expected.asTypedList(32).setAll(0, tag);
      final result = b.startHost(
        transport,
        expected,
        (viewOnly ? 1 : 0) |
            (showCursor ? 0 : 2) |
            (captureAudio ? 0 : 4) |
            (capture.allowPrivacyScreen ? 8 : 0) |
            (displayId == null ? 0 : _hostDisplayIdFlag) |
            (Platform.isMacOS && capture.fixedFrameRate
                ? _hostFixedFrameRateFlag
                : 0),
        timeoutMs,
        handle,
        options,
        extra,
      );
      return (result, handle.value.address);
    } finally {
      expected.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(expected);
      calloc.free(handle);
      calloc.free(options);
      if (extra != nullptr) malloc.free(extra);
    }
  }

  int hostStatus(Pointer<Void> host) => _bindings?.hostStatus(host) ?? -1;

  bool requestScreenLock() {
    if (!Platform.isMacOS) return false;
    try {
      return _bindings?.requestScreenLock() == 1;
    } on ArgumentError {
      return false;
    }
  }

  void cancelHostTransport(Pointer<Void> transport) =>
      _bindings?.cancelHostTransport(transport);
  void stopHost(Pointer<Void> host) => _bindings?.stopHost(host);
  void attachHostAudio(Pointer<Void> host, Pointer<Void> transport) =>
      _bindings?.attachHostAudio(host, transport);

  bool get isVirtualDisplaySupported =>
      Platform.isMacOS && _bindings?.isVirtualDisplaySupported() == 1;

  VirtualDisplayCreateResult? createVirtualDisplay({
    required int slotId,
    required int width,
    required int height,
    required int refreshHz,
    int physicalWidthMm = 0,
    int physicalHeightMm = 0,
  }) {
    final b = _bindings;
    if (b == null || !Platform.isMacOS) return null;
    final outDisplayId = calloc<Uint32>();
    final outActualW = calloc<Int32>();
    final outActualH = calloc<Int32>();
    try {
      final ok = b.createVirtualDisplay(
        slotId,
        width,
        height,
        refreshHz,
        physicalWidthMm,
        physicalHeightMm,
        outDisplayId,
        outActualW,
        outActualH,
      );
      if (ok == 0 || outDisplayId.value == 0) return null;
      return VirtualDisplayCreateResult(
        displayId: outDisplayId.value,
        actualWidth: outActualW.value,
        actualHeight: outActualH.value,
      );
    } finally {
      calloc.free(outDisplayId);
      calloc.free(outActualW);
      calloc.free(outActualH);
    }
  }

  void destroyVirtualDisplay(int slotId) {
    if (Platform.isMacOS) _bindings?.destroyVirtualDisplay(slotId);
  }

  void destroyAllVirtualDisplays() {
    if (Platform.isMacOS) _bindings?.destroyAllVirtualDisplays();
  }

  (int, int) startHostExtended(
    Pointer<Void> transport,
    Uint8List tag,
    bool viewOnly,
    int timeoutMs, {
    required int targetDisplayId,
    bool showCursor = true,
    HostCaptureConfig capture = const HostCaptureConfig(),
  }) {
    final b = _bindings;
    if (b == null ||
        !Platform.isMacOS ||
        tag.length != 32 ||
        targetDisplayId <= 0) {
      return (0, 0);
    }
    final expected = calloc<Uint8>(32);
    final handle = calloc<Pointer<Void>>();
    final options = calloc<Int32>(8);
    try {
      options.asTypedList(8).setAll(0, [
        capture.displayIndex,
        capture.maxWidth,
        capture.maxHeight,
        capture.maxFps,
        capture.maxBitrateKbps,
        capture.codec,
        capture.encoder,
        capture.udpVideoMtu,
      ]);
      expected.asTypedList(32).setAll(0, tag);
      final result = b.startHostExtended(
        transport,
        expected,
        (viewOnly ? 1 : 0) |
            (showCursor ? 0 : 2) |
            4 |
            (capture.fixedFrameRate ? _hostFixedFrameRateFlag : 0),
        timeoutMs,
        handle,
        options,
        nullptr,
        targetDisplayId,
      );
      return (result, handle.value.address);
    } finally {
      expected.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(expected);
      calloc.free(handle);
      calloc.free(options);
    }
  }

  bool sendHostAux(Pointer<Void> host, Uint8List data) {
    final bindings = _bindings;
    if (bindings == null || data.isEmpty || data.length > 2048) return false;
    final buffer = calloc<Uint8>(data.length);
    try {
      buffer.asTypedList(data.length).setAll(0, data);
      return bindings.sendHostAux(host, buffer, data.length) != 0;
    } finally {
      calloc.free(buffer);
    }
  }

  bool pollHostAux(Pointer<Void> host, void Function(Uint8List) onPacket) {
    final bindings = _bindings;
    if (bindings == null) return false;
    const capacity = 2048;
    final buffer = calloc<Uint8>(capacity);
    try {
      for (var i = 0; i < 256; i++) {
        final size = bindings.pollHostAux(host, buffer, capacity);
        if (size <= 0 || size > capacity) return false;
        onPacket(buffer.asTypedList(size));
      }
      return true;
    } finally {
      calloc.free(buffer);
    }
  }

  List<Uint8List> pollHostGamepads(Pointer<Void> host) {
    final bindings = _bindings;
    if (bindings == null || !Platform.isMacOS) return const [];
    const capacity = 14;
    final buffer = calloc<Uint8>(capacity);
    try {
      final reports = <Uint8List>[];
      for (var i = 0; i < 4; i++) {
        final size = bindings.pollHostGamepad(host, buffer, capacity);
        if (size != 1 && size != capacity) break;
        reports.add(Uint8List.fromList(buffer.asTypedList(size)));
      }
      return reports;
    } finally {
      calloc.free(buffer);
    }
  }

  void destroyTransport(Pointer<Void>? transport) {
    if (transport == null || transport == nullptr) return;
    _bindings?.destroyTransport(transport);
  }

  Pointer<Void>? startSession({
    required Pointer<Void> transport,
    required int surfaceHandleId,
    required OsmiumSettings settings,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return null;
    final cfgPtr = _allocConfig(settings);
    final outSession = calloc<Pointer<Void>>();
    try {
      final ok = b.startSession(transport, surfaceHandleId, cfgPtr, outSession);
      if (ok == 0 || outSession.value == nullptr) return null;
      return outSession.value;
    } finally {
      calloc.free(cfgPtr);
      calloc.free(outSession);
    }
  }

  void stopSession(Pointer<Void>? session) {
    if (session == null || session == nullptr) return;
    _bindings?.stopSession(session);
  }

  bool attachAudioTransport({
    required Pointer<Void>? session,
    required Pointer<Void>? audioTransport,
  }) {
    final b = _bindings;
    if (b == null ||
        session == null ||
        session == nullptr ||
        audioTransport == null ||
        audioTransport == nullptr) {
      return false;
    }
    return b.attachAudioTransport(session, audioTransport) != 0;
  }

  void updateSurface(Pointer<Void>? session, int surfaceHandleId) {
    if (session == null || session == nullptr) return;
    _bindings?.updateSurface(session, surfaceHandleId);
  }

  SessionStatsSnapshot getStats(Pointer<Void>? session) {
    final b = _bindings;
    if (b == null || session == null || session == nullptr) {
      return const SessionStatsSnapshot();
    }
    final s = calloc<OsmiumMobileStatsStruct>();
    try {
      if (b.getStats(session, s) == 0) return const SessionStatsSnapshot();
      final r = s.ref;
      return SessionStatsSnapshot(
        fps: r.fps,
        rttMs: r.rttMs,
        bitrateKbps: r.bitrateKbps,
        packetLossPercent: r.packetLossPercentX100 / 100.0,
        decodeTimeMs: r.decodeTimeUs / 1000.0,
        videoWidth: r.videoWidth,
        videoHeight: r.videoHeight,
        codecId: r.codecId,
        colorFlags: r.colorFlags,
        transportRoute: r.transportRoute,
        receivedFrames: r.receivedFrames,
        droppedFrames: r.droppedFrames,
        firstFrameRendered: r.firstFrameRendered != 0,
        sessionActive: r.sessionActive != 0,
      );
    } finally {
      calloc.free(s);
    }
  }

  NativeEngineEvent? pollEvent(Pointer<Void>? session) {
    final b = _bindings;
    if (b == null || session == null || session == nullptr) return null;

    final ev = calloc<OsmiumMobileEventStruct>();
    var cap = 4096;
    var buf = calloc<Uint8>(cap);
    try {
      var res = b.pollEvent(session, ev, buf, cap);
      if (res == -1 &&
          ev.ref.payloadLen > cap &&
          ev.ref.payloadLen <= 2 * 1024 * 1024) {
        calloc.free(buf);
        cap = ev.ref.payloadLen;
        buf = calloc<Uint8>(cap);
        res = b.pollEvent(session, ev, buf, cap);
      }
      if (res <= 0) return null;
      final len = ev.ref.payloadLen.clamp(0, cap);
      return NativeEngineEvent(
        type: ev.ref.type,
        flags: ev.ref.flags,
        payload: len > 0
            ? Uint8List.fromList(buf.asTypedList(len))
            : Uint8List(0),
      );
    } finally {
      calloc.free(ev);
      calloc.free(buf);
    }
  }

  void sendMouseMove(
    Pointer<Void>? session, {
    required bool absolute,
    required double x,
    required double y,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.sendMouseMove(session, absolute ? 1 : 0, x, y);
  }

  void sendMouseButton(
    Pointer<Void>? session, {
    required int button,
    required bool isDown,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.sendMouseButton(session, button, isDown ? 1 : 0);
  }

  void sendMouseWheel(
    Pointer<Void>? session, {
    required int dx,
    required int dy,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.sendMouseWheel(session, dx, dy);
  }

  /// Sends one touch frame: every contact on the screen, plus those lifted
  /// since the last frame.
  void sendTouch(
    Pointer<Void>? session, {
    required int seq,
    required List<TouchContact> contacts,
  }) {
    final b = _bindings;
    if (b == null || session == null || session == nullptr) return;
    final count = math.min(contacts.length, TouchContact.maxContacts);
    final buf = _touchBuf ??= calloc<Uint8>(
      TouchContact.maxContacts * TouchContact.byteSize,
    );
    final data = ByteData.sublistView(
      buf.asTypedList(TouchContact.maxContacts * TouchContact.byteSize),
    );
    for (var i = 0; i < count; i++) {
      final c = contacts[i];
      final o = i * TouchContact.byteSize;
      data
        ..setUint8(o, c.id)
        ..setUint8(o + 1, c.phase.index + 1)
        ..setUint16(o + 2, 0, Endian.little)
        ..setFloat32(o + 4, c.x.clamp(0.0, 1.0), Endian.little)
        ..setFloat32(o + 8, c.y.clamp(0.0, 1.0), Endian.little);
    }
    b.sendTouch(session, seq & 0xFFFF, buf, count);
  }

  Pointer<Uint8>? _touchBuf;

  void sendKey(
    Pointer<Void>? session, {
    required int vk,
    required int scan,
    required bool isDown,
    bool isExtended = false,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.sendKey(session, vk, scan, isDown ? 1 : 0, isExtended ? 1 : 0);
  }

  void sendUnicodeText(Pointer<Void>? session, String text) {
    if (session == null || session == nullptr || text.isEmpty) return;
    final bytes = utf8.encode(text);
    final ptr = calloc<Uint8>(bytes.length + 1);
    try {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
      ptr[bytes.length] = 0;
      _bindings?.sendUnicodeText(session, ptr.cast<Utf8>(), bytes.length);
    } finally {
      calloc.free(ptr);
    }
  }

  void sendGamepad(
    Pointer<Void>? session, {
    required int controllerIndex,
    required bool connected,
    required int buttonsMask,
    required int leftTrigger,
    required int rightTrigger,
    required int leftThumbX,
    required int leftThumbY,
    required int rightThumbX,
    required int rightThumbY,
  }) {
    if (session == null || session == nullptr) return;
    final gp = calloc<OsmiumMobileGamepadStateStruct>();
    try {
      gp.ref
        ..controllerIndex = controllerIndex
        ..connected = connected ? 1 : 0
        ..buttonsMask = buttonsMask
        ..leftTrigger = leftTrigger
        ..rightTrigger = rightTrigger
        ..leftThumbX = leftThumbX
        ..leftThumbY = leftThumbY
        ..rightThumbX = rightThumbX
        ..rightThumbY = rightThumbY;
      _bindings?.sendGamepad(session, gp);
    } finally {
      calloc.free(gp);
    }
  }

  void switchDisplay(Pointer<Void>? session, int displayIndex) {
    if (session == null || session == nullptr) return;
    _bindings?.switchDisplay(session, displayIndex);
  }

  bool setHostDisplaySetting(
    Pointer<Void>? session, {
    required int displayToken,
    required int displayIndex,
    required HostDisplaySetting setting,
    required int value,
  }) {
    final b = _bindings;
    if (b == null ||
        session == null ||
        session == nullptr ||
        displayToken == 0 ||
        displayIndex < 0) {
      return false;
    }
    final setSetting = b.setHostDisplaySetting;
    if (setSetting != null) {
      return setSetting(
            session,
            displayToken,
            displayIndex,
            setting.wireValue,
            value,
          ) !=
          0;
    }
    if (setting == HostDisplaySetting.scale) {
      final setScale = b.setHostDisplayScale;
      if (setScale != null) {
        return setScale(session, displayToken, displayIndex, value) != 0;
      }
    }
    return false;
  }

  bool setSessionVirtualDisplay(
    Pointer<Void>? session, {
    required int requestId,
    required int width,
    required int height,
    required int refreshRate,
  }) {
    final fn = _bindings?.setSessionVirtualDisplay;
    if (fn == null ||
        session == null ||
        session == nullptr ||
        requestId <= 0) {
      return false;
    }
    return fn(session, requestId, width, height, refreshRate) != 0;
  }

  void updateVideoParams(
    Pointer<Void>? session, {
    required int width,
    required int height,
    required int fps,
    required int bitrateKbps,
    required bool hdr,
    required bool yuv444,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.updateVideoParams(
      session,
      width,
      height,
      fps,
      bitrateKbps,
      hdr ? 1 : 0,
      yuv444 ? 1 : 0,
    );
  }

  void setMouseMode(
    Pointer<Void>? session, {
    required int mouseMode,
    required bool hideHostCursor,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.setMouseMode(session, mouseMode, hideHostCursor ? 1 : 0);
  }

  void releaseHeldInput(Pointer<Void>? session, {required bool includeKeys}) {
    if (session == null || session == nullptr) return;
    _bindings?.releaseHeldInput(session, includeKeys ? 1 : 0);
  }

  void setAudioMute(Pointer<Void>? session, bool muted) {
    if (session == null || session == nullptr) return;
    _bindings?.setAudioMute(session, muted ? 1 : 0);
  }

  void setAudioVolume(Pointer<Void>? session, double volume) {
    if (session == null || session == nullptr) return;
    _bindings?.setAudioVolume?.call(session, volume.clamp(0.0, 1.0));
  }

  void setVirtualAudio(
    Pointer<Void>? session, {
    required bool virtualSpeaker,
    required bool virtualMic,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.setVirtualAudio(
      session,
      virtualSpeaker ? 1 : 0,
      virtualMic ? 1 : 0,
    );
  }

  bool setMicCaptureEnabled(Pointer<Void>? session, bool enabled) {
    if (session == null || session == nullptr) return false;
    return _bindings?.setMicCaptureEnabled(session, enabled ? 1 : 0) == 1;
  }

  void setTextFocusTracking(Pointer<Void>? session, bool enabled) {
    if (session == null || session == nullptr) return;
    _bindings?.setTextFocusTracking(session, enabled ? 1 : 0);
  }

  void sendSystemAction(Pointer<Void>? session, int action) {
    if (session == null || session == nullptr) return;
    _bindings?.sendSystemAction(session, action);
  }

  bool get supportsLockPin => _bindings?.sendLockPin != null;

  bool sendLockPin(Pointer<Void>? session, int readyAtMs, String pin) {
    final fn = _bindings?.sendLockPin;
    if (fn == null || session == null || session == nullptr) return false;
    final bytes = utf8.encode(pin);
    if (bytes.length < 4 || bytes.length > 127) return false;
    final ptr = calloc<Uint8>(bytes.length);
    try {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
      return fn(session, readyAtMs, ptr, bytes.length) != 0;
    } finally {
      ptr.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
      calloc.free(ptr);
    }
  }

  void requestIdr(Pointer<Void>? session) {
    if (session == null || session == nullptr) return;
    _bindings?.requestIdr(session);
  }

  bool sendAuxData(Pointer<Void>? session, Uint8List data) {
    if (session == null || session == nullptr || data.isEmpty) return false;
    final ptr = calloc<Uint8>(data.length);
    try {
      ptr.asTypedList(data.length).setAll(0, data);
      return (_bindings?.sendAuxData(session, ptr, data.length) ?? 0) != 0;
    } finally {
      calloc.free(ptr);
    }
  }

  Pointer<OsmiumMobileClientConfigStruct> _allocConfig(OsmiumSettings s) {
    final ptr = calloc<OsmiumMobileClientConfigStruct>();
    ptr.ref
      ..desiredWidth = s.desiredWidth
      ..desiredHeight = s.desiredHeight
      ..desiredFps = s.desiredFps
      ..desiredBitrateKbps = s.streamBitrateKbps
      ..codecPreference = s.codecPref.index
      ..enableHdr = s.enableHdr ? 1 : 0
      ..enableYuv444 = s.enableYuv444 ? 1 : 0
      ..enableAudio = s.enableAudio ? 1 : 0
      ..mouseMode = s.smartMouse ? 2 : 0;
    return ptr;
  }
}
