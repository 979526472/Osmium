import 'package:dio/dio.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';

class MobileUpdate {
  const MobileUpdate(
    this.version,
    this.announcementId,
    this.notes,
    this.downloadUri,
  );

  final String version;
  final String announcementId;
  final String notes;
  final Uri? downloadUri;
}

class IosUpdateUnavailable implements Exception {
  const IosUpdateUnavailable();
}

class MobileUpdateService {
  static final _client = Dio(
    BaseOptions(
      baseUrl: OsmiumConstants.defaultApiBaseUrl,
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: false,
      headers: const {'X-Client-Version': OsmiumConstants.protocolVersion},
    ),
  );

  static Future<MobileUpdate?> check(
    int installedVersionCode, {
    required String baseUrl,
    required bool isIos,
  }) async {
    var effectiveBase = baseUrl.trim();
    while (effectiveBase.endsWith('/')) {
      effectiveBase = effectiveBase.substring(0, effectiveBase.length - 1);
    }
    if (effectiveBase.isEmpty) {
      effectiveBase = OsmiumConstants.defaultApiBaseUrl;
    }
    final response = await _client.get<Map<String, dynamic>>(
      '$effectiveBase/api/update',
      queryParameters: {'platform': isHarmonyOS ? 'harmonyos' : isIos ? 'ios' : 'android', 'lang': 'zh-CN'},
      options: isIos
          ? Options(validateStatus: (status) => status == 200 || status == 400)
          : null,
    );
    final manifest = response.data;
    final release = manifest?['data'];
    // Workers deployed before iOS support reject the platform as INVALID_INPUT.
    if (isIos && response.statusCode == 400 && manifest?['code'] == 1001) {
      throw const IosUpdateUnavailable();
    }
    if (manifest?['ok'] != true) {
      throw const FormatException('Invalid update response');
    }
    if (release == null) {
      if (isIos) throw const IosUpdateUnavailable();
      return null;
    }
    if (release is! Map<String, dynamic>) {
      throw const FormatException('Invalid mobile release data');
    }

    final version = release['version'];
    final versionCode = release['versionCode'];
    if (version is! String ||
        !RegExp(r'^(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){2,3}$')
            .hasMatch(version) ||
        versionCode is! int ||
        versionCode < 1 ||
        versionCode > 2147483647) {
      throw const FormatException('Invalid mobile release version');
    }
    if (versionCode <= installedVersionCode) return null;

    final downloads = release['downloads'];
    final link = downloads is Map<String, dynamic>
        ? downloads[isHarmonyOS ? 'hap' : isIos ? 'ipa' : 'apk']
        : null;
    final uri = link is String ? Uri.tryParse(link) : null;
    final notes = release['notes'];
    return MobileUpdate(
      version,
      versionCode.toString(),
      notes is String ? notes.trim() : '',
      uri != null &&
              uri.scheme == 'https' &&
              uri.host.isNotEmpty &&
              uri.userInfo.isEmpty
          ? uri
          : null,
    );
  }
}
