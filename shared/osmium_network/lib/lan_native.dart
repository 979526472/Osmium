import 'dart:ffi';
import 'dart:io';

class LanNative {
  static final library = _open();

  static DynamicLibrary _open() {
    if (Platform.isIOS) return DynamicLibrary.process();
    if (Platform.isAndroid || Platform.operatingSystem == 'ohos') {
      return DynamicLibrary.open('libosmium_mobile_engine.so');
    }
    final bin = File(Platform.resolvedExecutable).parent;
    return DynamicLibrary.open(
      Platform.isLinux
          ? '${bin.path}/lib/libosmium_linux_engine.so'
          : '${bin.parent.path}/Frameworks/libosmium_mac_engine.dylib',
    );
  }

  static final markInterrupted = library.providesSymbol('OsmiumMobile_MarkInterrupted')
      ? library.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
          'OsmiumMobile_MarkInterrupted',
        )
      : null;

  static final pollRecovery = library.providesSymbol('OsmiumMobile_PollRecovery')
      ? library.lookupFunction<Int32 Function(Pointer<Void>, Int32), int Function(Pointer<Void>, int)>(
          'OsmiumMobile_PollRecovery',
        )
      : null;

  static final silenceMs = library.providesSymbol('OsmiumMobile_GetLanSilenceMs')
      ? library.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
          'OsmiumMobile_GetLanSilenceMs',
        )
      : null;

  static final interfaces = library
      .lookupFunction<Int32 Function(Pointer<Uint8>, Int32), int Function(Pointer<Uint8>, int)>(
        'OsmiumMobile_LanInterfaces',
      );
  static final generateIdentity = library
      .lookupFunction<Int32 Function(Pointer<Uint8>, Int32), int Function(Pointer<Uint8>, int)>(
        'OsmiumMobile_GenerateLanIdentity',
      );
  static final checkCertificate = library
      .lookupFunction<Int32 Function(Pointer<Uint8>, Int32), int Function(Pointer<Uint8>, int)>(
        'OsmiumMobile_CheckLanCertificate',
      );
}
