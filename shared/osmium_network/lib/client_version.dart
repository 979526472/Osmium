const clientVersion = '1.4.1.0';
const minimumClientVersion = clientVersion;

bool supportsClientVersion(String? raw) {
  if (raw == null) return false;
  final match = RegExp(
    r'^[vV]?(\d{1,9})\.(\d{1,9})\.(\d{1,9})(?:\.(\d{1,9}))?(?:[-+][\w.-]+)?$',
  ).firstMatch(raw.trim());
  if (match == null) return false;
  final minimum = minimumClientVersion.split('.');
  for (var i = 0; i < minimum.length; i++) {
    final part = int.parse(match.group(i + 1) ?? '0');
    final floor = int.parse(minimum[i]);
    if (part != floor) return part > floor;
  }
  return true;
}
