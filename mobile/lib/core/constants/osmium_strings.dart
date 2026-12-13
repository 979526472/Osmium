import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

/// User-facing strings shared by the touch-key layout feature (#11) and the
/// picture placement controls (#9).
///
/// Kept as a single façade so the rail, editor, picker and overlay all show the
/// same labels. Every value comes from the generated [AppLocalizations], so it
/// follows the app language; widgets should prefer `context.l10n` directly when
/// they can, and this class only exists for code without a `BuildContext` and
/// for the feature's historical call sites.
class OsmiumStrings {
  OsmiumStrings._();

  static AppLocalizations get _l => OsmiumI18n.current;

  // Touch layout editor.
  static String get touchLayoutTitle => _l.touchLayoutTitle;
  static String get showButtons => _l.showButtons;
  static String get gameMode => _l.gameMode;
  static String get dragLayout => _l.dragLayout;
  static String get newPreset => _l.newPreset;
  static String get deletePreset => _l.deletePreset;
  static String get emptyPreset => _l.emptyPreset;
  static String get addButton => _l.addButton;
  static String get presetName => _l.presetName;
  static String get name => _l.name;
  static String get cancel => _l.actionCancel;
  static String get confirm => _l.actionConfirm;
  static String get size => _l.size;
  static String get opacity => _l.opacity;
  static String get defaultPreset => _l.defaultPreset;
  static String get vrchatPreset => _l.vrchatPreset;
  static String get copyPreset => _l.copyPreset;
  static String get builtInPresetNotice => _l.builtInPresetNotice;
  static String get presetNumberPrefix => _l.presetNumberPrefix;

  // Short labels for the panel's quick-tile row.
  static String get copyPresetShort => _l.copyPresetShort;
  static String get deletePresetShort => _l.deletePresetShort;

  // Config export / import.
  static String get exportConfig => _l.exportConfig;
  static String get importConfig => _l.importConfig;
  static String get exportDialogTitle => _l.exportDialogTitle;
  static String get importDialogTitle => _l.importDialogTitle;
  static String get configFileName => _l.configFileName;
  static String get exportSuccess => _l.exportSuccess;
  static String get importSuccess => _l.importSuccess;
  static String get exportFailed => _l.exportFailed;
  static String get importFailed => _l.importFailed;

  // Single button editor.
  static String get editButton => _l.editButton;
  static String get changeBinding => _l.changeBinding;
  static String get horizontalPosition => _l.horizontalPosition;
  static String get verticalPosition => _l.verticalPosition;
  static String get deleteButton => _l.deleteButton;
  static String get placementHint => _l.placementHint;
  static String get apply => _l.actionApply;
  static String get editPictureButtons => _l.editPictureButtons;
  static String get close => _l.actionClose;
  static String get dragToReposition => _l.dragToReposition;

  // Session audio.
  static String get volume => _l.volume;
  static String get muted => _l.muted;

  // Right-finger look tuning.
  static String get lookSpeed => _l.lookSpeed;
  static String get lookSensitivity => _l.lookSensitivity;
  static String get sprintShift => _l.sprintShift;
  static String get stickAsWheel => _l.stickAsWheel;
  static String get tapAsTouch => _l.tapAsTouch;
  static String get tapAsMouse => _l.tapAsMouse;
  static String get middleKey => _l.middleKey;
  static String get wheelKey => _l.wheelKey;

  // Key picker.
  static String get pickKey => _l.pickKey;
  static String get singleKey => _l.singleKey;
  static String get comboKey => _l.comboKey;
  static String get mouse => _l.mouse;
  static String get joystick => _l.joystick;
  static String get mouseLeft => _l.mouseLeft;
  static String get mouseMiddle => _l.mouseMiddle;
  static String get mouseRight => _l.mouseRight;
  static String get mouseX1 => _l.mouseX1;
  static String get mouseX2 => _l.mouseX2;
  static String get touchWheelUp => _l.touchWheelUp;
  static String get touchWheelDown => _l.touchWheelDown;
  static String get touchToggleButtons => _l.touchToggleButtons;
  static String get shortMouseLeft => _l.shortMouseLeft;
  static String get shortMouseMiddle => _l.shortMouseMiddle;
  static String get shortMouseRight => _l.shortMouseRight;
  static String get unbound => _l.unbound;

  // Session controls.
  static String get keys => _l.keys;
  static String get screenRatio => _l.screenRatio;
  static List<String> get displayModes =>
      [_l.displayModeFit, _l.displayModeStretch, _l.displayModeOriginal];
}
