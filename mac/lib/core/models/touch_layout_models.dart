import 'dart:convert';

class CloudTouchLayout {
  const CloudTouchLayout({
    required this.id,
    required this.name,
    required this.buttons,
    required this.builtIn,
  });

  final String id;
  final String name;
  final List<dynamic> buttons;
  final bool builtIn;

  factory CloudTouchLayout.fromJson(Map<String, dynamic> json) {
    final rawButtons = json['buttons'];
    return CloudTouchLayout(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      buttons: rawButtons is List ? List<dynamic>.from(rawButtons) : const [],
      builtIn: json['builtIn'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'buttons': buttons,
    'builtIn': builtIn,
  };

  CloudTouchLayout copyWith({String? name, List<dynamic>? buttons}) =>
      CloudTouchLayout(
        id: id,
        name: name ?? this.name,
        buttons: buttons ?? this.buttons,
        builtIn: builtIn,
      );
}

class CloudTouchLayouts {
  const CloudTouchLayouts({
    required this.revision,
    required this.presets,
    this.nextCursor,
  });

  final int revision;
  final List<CloudTouchLayout> presets;
  final String? nextCursor;

  factory CloudTouchLayouts.fromJson(Map<String, dynamic> json) {
    final rawPresets = json['presets'];
    final next = (json['next_cursor'] as String?)?.trim();
    return CloudTouchLayouts(
      revision: (json['revision'] as num?)?.toInt() ?? 0,
      presets: rawPresets is List
          ? rawPresets
                .whereType<Map<String, dynamic>>()
                .map(CloudTouchLayout.fromJson)
                .toList(growable: false)
          : const [],
      nextCursor: (next != null && next.isNotEmpty) ? next : null,
    );
  }
}

class SharedTouchLayout {
  const SharedTouchLayout({
    required this.id,
    required this.name,
    this.game,
    this.description,
    required this.uses,
    required this.shares,
    this.layout,
    this.status,
  });

  final String id;
  final String name;
  final String? game;
  final String? description;
  final int uses;
  final int shares;
  final CloudTouchLayout? layout;
  final String? status;

  factory SharedTouchLayout.fromJson(Map<String, dynamic> json) {
    final rawLayout = json['layout'];
    return SharedTouchLayout(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      game: json['game'] as String?,
      description: json['description'] as String?,
      uses: (json['uses'] as num?)?.toInt() ?? 0,
      shares: (json['shares'] as num?)?.toInt() ?? 0,
      layout: rawLayout is Map<String, dynamic>
          ? CloudTouchLayout.fromJson(rawLayout)
          : null,
      status: json['status'] as String?,
    );
  }
}

class TouchLayoutGame {
  const TouchLayoutGame({required this.id, required this.name});

  final String id;
  final String name;

  factory TouchLayoutGame.fromJson(Map<String, dynamic> json) => TouchLayoutGame(
    id: (json['id'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
  );
}

class TouchLayoutFeed<T> {
  const TouchLayoutFeed({required this.items, this.next});

  final List<T> items;
  final String? next;

  factory TouchLayoutFeed.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) itemParser,
  ) {
    final rawItems = json['items'];
    final next = (json['next'] as String?)?.trim();
    return TouchLayoutFeed(
      items: rawItems is List
          ? rawItems
                .whereType<Map<String, dynamic>>()
                .map(itemParser)
                .toList(growable: false)
          : const [],
      next: (next != null && next.isNotEmpty) ? next : null,
    );
  }
}

/// Pure helpers mirroring Windows `TouchLayoutManager.ButtonNames.cs`.
class TouchLayoutButtonLabels {
  TouchLayoutButtonLabels._();

  static const int maxButtons = 100;
  static const int maxLabelLength = 32;

  static String buttonDisplayLabel(Map<dynamic, dynamic> button) {
    final rawLabel = button['label'];
    if (rawLabel is String && rawLabel.trim().isNotEmpty) {
      return rawLabel;
    }
    final rawKeyLabel = button['keyLabel'];
    if (rawKeyLabel is String) {
      return rawKeyLabel;
    }
    return '';
  }

  /// Returns editable labels if [buttons] is a non-empty list of <= 100 button
  /// maps; otherwise returns `null` (matching Windows `AddButtonNameEditor`).
  static List<String>? extractEditableLabels(List<dynamic> buttons) {
    if (buttons.isEmpty || buttons.length > maxButtons) return null;
    final labels = <String>[];
    for (final item in buttons) {
      if (item is! Map) return null;
      labels.add(buttonDisplayLabel(item));
    }
    return labels;
  }

  static bool _isControlCodeUnit(int codeUnit) =>
      codeUnit <= 0x1F || (codeUnit >= 0x7F && codeUnit <= 0x9F);

  static bool isValidLabel(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > maxLabelLength) return false;
    for (final unit in trimmed.codeUnits) {
      if (_isControlCodeUnit(unit)) return false;
    }
    return true;
  }

  /// Validates [labels] and returns a deep-copied button list with updated
  /// `label` properties, or `invalidIndex` on the first invalid entry.
  static ({List<dynamic>? buttons, int? invalidIndex}) applyLabels(
    List<dynamic> originalButtons,
    List<String> labels,
  ) {
    final trimmed = <String>[];
    for (var i = 0; i < labels.length; i++) {
      final candidate = labels[i].trim();
      if (!isValidLabel(candidate)) {
        return (buttons: null, invalidIndex: i);
      }
      trimmed.add(candidate);
    }

    final cloned = jsonDecode(jsonEncode(originalButtons)) as List<dynamic>;
    for (var i = 0; i < trimmed.length && i < cloned.length; i++) {
      final entry = cloned[i];
      if (entry is Map<String, dynamic>) {
        entry['label'] = trimmed[i];
      }
    }
    return (buttons: cloned, invalidIndex: null);
  }
}
