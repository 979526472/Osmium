import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  String get superScreen;

  String get layoutShareEmail;

  String get layoutCopyCode;

  String get layoutCodeInfo;

  String get layoutCodeCopied;

  String get layoutCodeImport;

  String get layoutCodeInvalid;

  String get touchRipples;

  String get switchMapping;

  String get inputModeHelp;
  String get superScreenStart;
  String get superScreenAdjust;
  String get superScreenExit;
  String get superScreenHint;
  String get superScreenLocal;
  String get superScreenPreset;
  String get superScreenInvalid;
  String get superScreenWidth;
  String get superScreenHeight;
  String get superScreenHz;
  String get superScreenDriver;
  String get superScreenPending;
  String get superScreenReady;
  String get superScreenRemoved;
  String get superScreenFailed;
  String get superScreenRestricted;
  String get superScreenTimeout;

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Osmium'**
  String get appTitle;

  /// No description provided for @tabDevices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get tabDevices;

  /// No description provided for @tabLaunch.
  ///
  /// In en, this message translates to:
  /// **'Launch'**
  String get tabLaunch;

  /// No description provided for @tabConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get tabConnect;

  /// No description provided for @tabMe.
  ///
  /// In en, this message translates to:
  /// **'Me'**
  String get tabMe;

  /// No description provided for @actionCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get actionCancel;

  /// No description provided for @actionConfirm.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get actionConfirm;

  /// No description provided for @actionClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get actionClose;

  /// No description provided for @actionApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get actionApply;

  /// No description provided for @actionRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get actionRetry;

  /// No description provided for @actionDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get actionDelete;

  /// No description provided for @actionSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get actionSave;

  /// No description provided for @actionCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get actionCopy;

  /// No description provided for @settingsLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow system'**
  String get languageSystem;

  /// No description provided for @languageChinese.
  ///
  /// In en, this message translates to:
  /// **'简体中文'**
  String get languageChinese;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @serverUnreachableTitle.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the server'**
  String get serverUnreachableTitle;

  /// No description provided for @touchLayoutTitle.
  ///
  /// In en, this message translates to:
  /// **'Touch keys'**
  String get touchLayoutTitle;

  /// No description provided for @showButtons.
  ///
  /// In en, this message translates to:
  /// **'Show buttons'**
  String get showButtons;

  String get hideButtons;

  /// No description provided for @gameMode.
  ///
  /// In en, this message translates to:
  /// **'Right-hand look'**
  String get gameMode;

  /// No description provided for @dragLayout.
  ///
  /// In en, this message translates to:
  /// **'Drag to arrange'**
  String get dragLayout;

  /// No description provided for @newPreset.
  ///
  /// In en, this message translates to:
  /// **'New preset'**
  String get newPreset;

  /// No description provided for @deletePreset.
  ///
  /// In en, this message translates to:
  /// **'Delete current preset'**
  String get deletePreset;

  /// No description provided for @emptyPreset.
  ///
  /// In en, this message translates to:
  /// **'This preset has no keys yet. Add one with the button below.'**
  String get emptyPreset;

  /// No description provided for @addButton.
  ///
  /// In en, this message translates to:
  /// **'Add key'**
  String get addButton;

  /// No description provided for @presetName.
  ///
  /// In en, this message translates to:
  /// **'Preset name'**
  String get presetName;

  /// No description provided for @name.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @size.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get size;

  /// No description provided for @opacity.
  ///
  /// In en, this message translates to:
  /// **'Opacity'**
  String get opacity;

  /// No description provided for @defaultPreset.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get defaultPreset;

  /// No description provided for @vrchatPreset.
  ///
  /// In en, this message translates to:
  /// **'VRChat'**
  String get vrchatPreset;

  /// No description provided for @copyPreset.
  ///
  /// In en, this message translates to:
  /// **'Duplicate current preset'**
  String get copyPreset;

  /// No description provided for @builtInPresetNotice.
  ///
  /// In en, this message translates to:
  /// **'Built-in presets can\'t be deleted. Duplicate one to edit it.'**
  String get builtInPresetNotice;

  /// No description provided for @presetNumberPrefix.
  ///
  /// In en, this message translates to:
  /// **'Preset '**
  String get presetNumberPrefix;

  /// No description provided for @copyPresetShort.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get copyPresetShort;

  /// No description provided for @deletePresetShort.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get deletePresetShort;

  /// No description provided for @exportConfig.
  ///
  /// In en, this message translates to:
  /// **'Export layout'**
  String get exportConfig;

  /// No description provided for @importConfig.
  ///
  /// In en, this message translates to:
  /// **'Import layout'**
  String get importConfig;

  /// No description provided for @sessionDebugMode.
  ///
  /// In en, this message translates to:
  /// **'Debug mode'**
  String get sessionDebugMode;

  /// No description provided for @sessionDebugModeHint.
  ///
  /// In en, this message translates to:
  /// **'Automatically record remote session diagnostics and save them on this device.'**
  String get sessionDebugModeHint;

  /// No description provided for @sessionDebugLogs.
  ///
  /// In en, this message translates to:
  /// **'Remote session logs'**
  String get sessionDebugLogs;

  /// No description provided for @sessionDebugLogsHint.
  ///
  /// In en, this message translates to:
  /// **'View and share saved session logs'**
  String get sessionDebugLogsHint;

  /// No description provided for @sessionDebugLogsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No remote session logs yet'**
  String get sessionDebugLogsEmpty;

  /// No description provided for @sessionDebugLogsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the remote session logs'**
  String get sessionDebugLogsLoadFailed;

  /// No description provided for @sessionDebugLogShare.
  ///
  /// In en, this message translates to:
  /// **'Share log'**
  String get sessionDebugLogShare;

  /// No description provided for @sessionDebugLogShareFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the system share sheet'**
  String get sessionDebugLogShareFailed;

  /// No description provided for @exportDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Save key layout'**
  String get exportDialogTitle;

  /// No description provided for @sessionDebugLogDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete log'**
  String get sessionDebugLogDelete;

  /// No description provided for @sessionDebugLogDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t delete this log'**
  String get sessionDebugLogDeleteFailed;

  /// No description provided for @importDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose a key layout file'**
  String get importDialogTitle;

  /// No description provided for @configFileName.
  ///
  /// In en, this message translates to:
  /// **'osmium-touch-layout.json'**
  String get configFileName;

  /// No description provided for @exportSuccess.
  ///
  /// In en, this message translates to:
  /// **'Layout exported'**
  String get exportSuccess;

  /// No description provided for @importSuccess.
  ///
  /// In en, this message translates to:
  /// **'Layout imported'**
  String get importSuccess;

  /// No description provided for @exportFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to export the layout'**
  String get exportFailed;

  /// No description provided for @importFailed.
  ///
  /// In en, this message translates to:
  /// **'Import failed: invalid file format'**
  String get importFailed;

  /// No description provided for @editButton.
  ///
  /// In en, this message translates to:
  /// **'Edit key'**
  String get editButton;

  /// No description provided for @changeBinding.
  ///
  /// In en, this message translates to:
  /// **'Change binding'**
  String get changeBinding;

  /// No description provided for @horizontalPosition.
  ///
  /// In en, this message translates to:
  /// **'Horizontal position'**
  String get horizontalPosition;

  /// No description provided for @verticalPosition.
  ///
  /// In en, this message translates to:
  /// **'Vertical position'**
  String get verticalPosition;

  /// No description provided for @deleteButton.
  ///
  /// In en, this message translates to:
  /// **'Delete key'**
  String get deleteButton;

  /// No description provided for @placementHint.
  ///
  /// In en, this message translates to:
  /// **'Close the panel, drag the key into place, then tap Apply on the side'**
  String get placementHint;

  /// No description provided for @editPictureButtons.
  ///
  /// In en, this message translates to:
  /// **'Edit on-screen keys'**
  String get editPictureButtons;

  /// No description provided for @dragToReposition.
  ///
  /// In en, this message translates to:
  /// **'Drag the button on the picture to reposition it'**
  String get dragToReposition;

  /// No description provided for @volume.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get volume;

  /// No description provided for @muted.
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get muted;

  /// No description provided for @lookSpeed.
  ///
  /// In en, this message translates to:
  /// **'Look speed'**
  String get lookSpeed;

  /// No description provided for @lookSensitivity.
  ///
  /// In en, this message translates to:
  /// **'Look sensitivity'**
  String get lookSensitivity;

  /// No description provided for @sprintShift.
  ///
  /// In en, this message translates to:
  /// **'Stick + Shift'**
  String get sprintShift;

  /// No description provided for @stickAsWheel.
  ///
  /// In en, this message translates to:
  /// **'Stick as wheel'**
  String get stickAsWheel;

  /// No description provided for @tapAsTouch.
  ///
  /// In en, this message translates to:
  /// **'Touch mode'**
  String get tapAsTouch;

  /// No description provided for @tapAsMouse.
  ///
  /// In en, this message translates to:
  /// **'Mouse mode'**
  String get tapAsMouse;

  /// No description provided for @middleKey.
  ///
  /// In en, this message translates to:
  /// **'Middle button'**
  String get middleKey;

  /// No description provided for @wheelKey.
  ///
  /// In en, this message translates to:
  /// **'Wheel'**
  String get wheelKey;

  /// No description provided for @pickKey.
  ///
  /// In en, this message translates to:
  /// **'Select key'**
  String get pickKey;

  /// No description provided for @singleKey.
  ///
  /// In en, this message translates to:
  /// **'Single key'**
  String get singleKey;

  /// No description provided for @comboKey.
  ///
  /// In en, this message translates to:
  /// **'Combo'**
  String get comboKey;

  String get touchComboHint;

  String get touchKeysAll;

  String get touchKeysMain;

  String get touchKeysModifiers;

  String get touchKeysSymbols;

  String get touchKeysNavigation;

  String get touchKeysFunction;

  String get touchKeysNumpad;

  String get touchKeysMedia;

  String get touchKeysBrowser;

  String get touchKeysInputMethod;

  String get touchKeysExtra;

  String get mouseX1;

  String get mouseX2;

  /// No description provided for @mouse.
  ///
  /// In en, this message translates to:
  /// **'Mouse'**
  String get mouse;

  /// No description provided for @joystick.
  ///
  /// In en, this message translates to:
  /// **'Stick'**
  String get joystick;

  /// No description provided for @mouseLeft.
  ///
  /// In en, this message translates to:
  /// **'Left button'**
  String get mouseLeft;

  /// No description provided for @mouseMiddle.
  ///
  /// In en, this message translates to:
  /// **'Middle button'**
  String get mouseMiddle;

  /// No description provided for @mouseRight.
  ///
  /// In en, this message translates to:
  /// **'Right button'**
  String get mouseRight;

  String get touchWheelUp;

  String get touchWheelDown;

  String get touchToggleButtons;

  /// No description provided for @shortMouseLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get shortMouseLeft;

  /// No description provided for @shortMouseMiddle.
  ///
  /// In en, this message translates to:
  /// **'Middle'**
  String get shortMouseMiddle;

  /// No description provided for @shortMouseRight.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get shortMouseRight;

  /// No description provided for @unbound.
  ///
  /// In en, this message translates to:
  /// **'Not bound'**
  String get unbound;

  /// No description provided for @keys.
  ///
  /// In en, this message translates to:
  /// **'Keys'**
  String get keys;

  /// No description provided for @screenRatio.
  ///
  /// In en, this message translates to:
  /// **'Screen ratio'**
  String get screenRatio;

  /// No description provided for @displayModeFit.
  ///
  /// In en, this message translates to:
  /// **'Fit'**
  String get displayModeFit;

  /// No description provided for @displayModeStretch.
  ///
  /// In en, this message translates to:
  /// **'Stretch'**
  String get displayModeStretch;

  /// No description provided for @displayModeOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get displayModeOriginal;

  /// No description provided for @unableToOpenTheDownloadLink.
  ///
  /// In en, this message translates to:
  /// **'Unable to open the download link'**
  String get unableToOpenTheDownloadLink;

  /// No description provided for @enterThe9DigitDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 9-digit device code'**
  String get enterThe9DigitDeviceCode;

  /// No description provided for @str9DigitDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'9-digit device code'**
  String get str9DigitDeviceCode;

  /// No description provided for @accessPassword.
  ///
  /// In en, this message translates to:
  /// **'Access password'**
  String get accessPassword;

  /// No description provided for @noPassword.
  ///
  /// In en, this message translates to:
  /// **'No password'**
  String get noPassword;

  /// No description provided for @endToEndEncryptionIsOn.
  ///
  /// In en, this message translates to:
  /// **'End-to-end encryption is on'**
  String get endToEndEncryptionIsOn;

  /// No description provided for @endToEndEncryptionIsOff.
  ///
  /// In en, this message translates to:
  /// **'End-to-end encryption is off'**
  String get endToEndEncryptionIsOff;

  /// No description provided for @connectNow.
  ///
  /// In en, this message translates to:
  /// **'Connect now'**
  String get connectNow;

  /// No description provided for @recentConnections.
  ///
  /// In en, this message translates to:
  /// **'Recent connections'**
  String get recentConnections;

  /// No description provided for @viewOnly.
  ///
  /// In en, this message translates to:
  /// **'View only'**
  String get viewOnly;

  /// No description provided for @startViewing.
  ///
  /// In en, this message translates to:
  /// **'Start viewing'**
  String get startViewing;

  /// No description provided for @hostInputNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'The target device hasn’t allowed keyboard and mouse control.'**
  String get hostInputNotAllowed;

  /// No description provided for @deleteRecord.
  ///
  /// In en, this message translates to:
  /// **'Delete record'**
  String get deleteRecord;

  /// No description provided for @checkingTheTargetDeviceSStatusPermissionsAndAppF.
  ///
  /// In en, this message translates to:
  /// **'Checking the target device\'s status, permissions and app folder…'**
  String get checkingTheTargetDeviceSStatusPermissionsAndAppF;

  /// No description provided for @canTLaunch.
  ///
  /// In en, this message translates to:
  /// **'Can\'t launch'**
  String get canTLaunch;

  /// No description provided for @pullToRefresh.
  ///
  /// In en, this message translates to:
  /// **'Pull to refresh'**
  String get pullToRefresh;

  /// No description provided for @releaseToRefresh.
  ///
  /// In en, this message translates to:
  /// **'Release to refresh'**
  String get releaseToRefresh;

  /// No description provided for @refreshing.
  ///
  /// In en, this message translates to:
  /// **'Refreshing…'**
  String get refreshing;

  /// No description provided for @refreshed.
  ///
  /// In en, this message translates to:
  /// **'Refreshed'**
  String get refreshed;

  /// No description provided for @signInToUseQuickLaunch.
  ///
  /// In en, this message translates to:
  /// **'Sign in to use Quick Launch'**
  String get signInToUseQuickLaunch;

  /// No description provided for @onceYouReSignedInToTheSameAccountLaunchTheGamesA.
  ///
  /// In en, this message translates to:
  /// **'Once you\'re signed in to the same account, launch the games and apps you added on your PC with one tap. Remote control opens as soon as the window is ready.'**
  String get onceYouReSignedInToTheSameAccountLaunchTheGamesA;

  /// No description provided for @signIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signIn;

  /// No description provided for @noQuickLaunchAppsYet.
  ///
  /// In en, this message translates to:
  /// **'No Quick Launch apps yet'**
  String get noQuickLaunchAppsYet;

  /// No description provided for @onYourPcOpenQuickLaunchPickAComputerWithTheFeatu.
  ///
  /// In en, this message translates to:
  /// **'On your PC, open Quick Launch, pick a computer with the feature enabled and add apps there. They sync here automatically.'**
  String get onYourPcOpenQuickLaunchPickAComputerWithTheFeatu;

  /// No description provided for @refreshList.
  ///
  /// In en, this message translates to:
  /// **'Refresh list'**
  String get refreshList;

  /// No description provided for @quickLaunch.
  ///
  /// In en, this message translates to:
  /// **'Quick Launch'**
  String get quickLaunch;

  /// No description provided for @gotIt.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get gotIt;

  /// No description provided for @importantNotice.
  ///
  /// In en, this message translates to:
  /// **'Important notice'**
  String get importantNotice;

  /// No description provided for @announcement.
  ///
  /// In en, this message translates to:
  /// **'Announcement'**
  String get announcement;

  /// No description provided for @pleaseReadThisAnnouncement.
  ///
  /// In en, this message translates to:
  /// **'Please read this announcement'**
  String get pleaseReadThisAnnouncement;

  /// No description provided for @gotIt2.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get gotIt2;

  /// No description provided for @wirelessExtendedDisplay.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display'**
  String get wirelessExtendedDisplay;

  /// No description provided for @theVirtualDisplayIsRemovedFromThePcWhenTheSessio.
  ///
  /// In en, this message translates to:
  /// **'The virtual display is removed from the PC when the session ends.'**
  String get theVirtualDisplayIsRemovedFromThePcWhenTheSessio;

  /// No description provided for @decline.
  ///
  /// In en, this message translates to:
  /// **'Decline'**
  String get decline;

  /// No description provided for @useAsExtendedDisplay.
  ///
  /// In en, this message translates to:
  /// **'Use as extended display'**
  String get useAsExtendedDisplay;

  /// No description provided for @aNewVersionIsAvailable.
  ///
  /// In en, this message translates to:
  /// **'A new version is available.'**
  String get aNewVersionIsAvailable;

  /// No description provided for @downloadIpa.
  ///
  /// In en, this message translates to:
  /// **'Download IPA'**
  String get downloadIpa;

  /// No description provided for @downloadApk.
  ///
  /// In en, this message translates to:
  /// **'Download APK'**
  String get downloadApk;

  String get downloadHap;

  String get exportReceivedFile;

  String get noReceivedFiles;

  String get receivedFileSaved;

  String get receivedFileExportFailed;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get copied;

  /// No description provided for @verificationExpiredPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Verification expired. Please try again.'**
  String get verificationExpiredPleaseTryAgain;

  /// No description provided for @verificationExpired.
  ///
  /// In en, this message translates to:
  /// **'Verification expired'**
  String get verificationExpired;

  /// No description provided for @securityCheck.
  ///
  /// In en, this message translates to:
  /// **'Security check'**
  String get securityCheck;

  /// No description provided for @scanTheQrCodeShownInTheOsmiumDesktopApp.
  ///
  /// In en, this message translates to:
  /// **'Scan the QR code shown in the Osmium desktop app'**
  String get scanTheQrCodeShownInTheOsmiumDesktopApp;

  /// No description provided for @cameraAccessIsRequiredToScanQrCodes.
  ///
  /// In en, this message translates to:
  /// **'Camera access is required to scan QR codes'**
  String get cameraAccessIsRequiredToScanQrCodes;

  /// No description provided for @canTStartTheCamera.
  ///
  /// In en, this message translates to:
  /// **'Can\'t start the camera'**
  String get canTStartTheCamera;

  /// No description provided for @qrSignUpFailed.
  ///
  /// In en, this message translates to:
  /// **'QR sign-up failed'**
  String get qrSignUpFailed;

  /// No description provided for @couldnTStartTheSecurityCheck.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start the security check'**
  String get couldnTStartTheSecurityCheck;

  /// No description provided for @theServerReturnedAnInvalidConfirmationToken.
  ///
  /// In en, this message translates to:
  /// **'The server returned an invalid confirmation token'**
  String get theServerReturnedAnInvalidConfirmationToken;

  /// No description provided for @signInConfirmationFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in confirmation failed'**
  String get signInConfirmationFailed;

  /// No description provided for @qrSignIn.
  ///
  /// In en, this message translates to:
  /// **'QR sign-in'**
  String get qrSignIn;

  /// No description provided for @verifyingTheQrCode.
  ///
  /// In en, this message translates to:
  /// **'Verifying the QR code…'**
  String get verifyingTheQrCode;

  /// No description provided for @externalScan.
  ///
  /// In en, this message translates to:
  /// **'External scan'**
  String get externalScan;

  /// No description provided for @signInIp.
  ///
  /// In en, this message translates to:
  /// **'Sign-in IP'**
  String get signInIp;

  /// No description provided for @location.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get location;

  /// No description provided for @unknownLocation.
  ///
  /// In en, this message translates to:
  /// **'Unknown location'**
  String get unknownLocation;

  /// No description provided for @signInTime.
  ///
  /// In en, this message translates to:
  /// **'Sign-in time'**
  String get signInTime;

  /// No description provided for @deviceCode.
  ///
  /// In en, this message translates to:
  /// **'Device code'**
  String get deviceCode;

  /// No description provided for @confirmSignIn.
  ///
  /// In en, this message translates to:
  /// **'Confirm sign-in'**
  String get confirmSignIn;

  /// No description provided for @cancelSignIn.
  ///
  /// In en, this message translates to:
  /// **'Cancel sign-in'**
  String get cancelSignIn;

  /// No description provided for @signInConfirmed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in confirmed'**
  String get signInConfirmed;

  /// No description provided for @qrSignInFailed.
  ///
  /// In en, this message translates to:
  /// **'QR sign-in failed'**
  String get qrSignInFailed;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @launchingName.
  ///
  /// In en, this message translates to:
  /// **'Launching {name}'**
  String launchingName(Object name);

  /// No description provided for @closeCountdown.
  ///
  /// In en, this message translates to:
  /// **'Close ({seconds}s)'**
  String closeCountdown(Object seconds);

  /// No description provided for @updateAvailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Osmium {version} is available'**
  String updateAvailableTitle(Object version);

  /// No description provided for @confirmSignInCountdown.
  ///
  /// In en, this message translates to:
  /// **'Confirm sign-in ({seconds}s)'**
  String confirmSignInCountdown(Object seconds);

  /// No description provided for @extendedDisplayInviteBody.
  ///
  /// In en, this message translates to:
  /// **'{device} wants to use this device as a Windows wireless extended display.\n\nScreen: {width} × {height} @ {refreshRate}Hz\nThe virtual display is removed from the PC when the session ends.'**
  String extendedDisplayInviteBody(
    Object device,
    Object height,
    Object refreshRate,
    Object width,
  );

  /// No description provided for @extDisplayPresetNative.
  ///
  /// In en, this message translates to:
  /// **'Native'**
  String get extDisplayPresetNative;

  /// No description provided for @extDisplayPresetComfortable.
  ///
  /// In en, this message translates to:
  /// **'Scaled'**
  String get extDisplayPresetComfortable;

  /// No description provided for @extDisplayPreset1080p.
  ///
  /// In en, this message translates to:
  /// **'1080P'**
  String get extDisplayPreset1080p;

  /// No description provided for @extDisplayPreset1440p.
  ///
  /// In en, this message translates to:
  /// **'2K'**
  String get extDisplayPreset1440p;

  /// No description provided for @extDisplayScaleLabel.
  ///
  /// In en, this message translates to:
  /// **'Clarity'**
  String get extDisplayScaleLabel;

  /// No description provided for @extDisplayRefreshCapLabel.
  ///
  /// In en, this message translates to:
  /// **'Refresh cap'**
  String get extDisplayRefreshCapLabel;

  /// No description provided for @extDisplayRefreshAuto.
  ///
  /// In en, this message translates to:
  /// **'Native'**
  String get extDisplayRefreshAuto;

  /// No description provided for @extDisplayOrientationLabel.
  ///
  /// In en, this message translates to:
  /// **'Orientation'**
  String get extDisplayOrientationLabel;

  /// No description provided for @extDisplayOrientationFollow.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get extDisplayOrientationFollow;

  /// No description provided for @extDisplayPureDisplayMode.
  ///
  /// In en, this message translates to:
  /// **'Pure display (prevent accidental touch)'**
  String get extDisplayPureDisplayMode;

  /// No description provided for @extDisplayPureDisplayShort.
  ///
  /// In en, this message translates to:
  /// **'Lock touch'**
  String get extDisplayPureDisplayShort;

  /// No description provided for @extDisplayRotate.
  ///
  /// In en, this message translates to:
  /// **'Rotate'**
  String get extDisplayRotate;

  /// No description provided for @extDisplayReconnecting.
  ///
  /// In en, this message translates to:
  /// **'Applying display settings...'**
  String get extDisplayReconnecting;

  /// No description provided for @extDisplayLaunchTitle.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display'**
  String get extDisplayLaunchTitle;

  /// No description provided for @extDisplayLaunchBody.
  ///
  /// In en, this message translates to:
  /// **'Connect this device as a wireless extended display for {device}.\n\nOutput: {width} × {height} @ {refreshRate}Hz'**
  String extDisplayLaunchBody(
    String device,
    int width,
    int height,
    int refreshRate,
  );

  /// No description provided for @extDisplayConnectNow.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get extDisplayConnectNow;

  /// No description provided for @extDisplaySpecSummary.
  ///
  /// In en, this message translates to:
  /// **'Virtual display'**
  String get extDisplaySpecSummary;

  /// No description provided for @restart.
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get restart;

  /// No description provided for @powerOff.
  ///
  /// In en, this message translates to:
  /// **'Power off'**
  String get powerOff;

  /// No description provided for @preset.
  ///
  /// In en, this message translates to:
  /// **'Preset'**
  String get preset;

  /// No description provided for @copySuffix.
  ///
  /// In en, this message translates to:
  /// **'{name} copy'**
  String copySuffix(Object name);

  /// No description provided for @buttonCount.
  ///
  /// In en, this message translates to:
  /// **'{count} keys'**
  String buttonCount(Object count);

  /// No description provided for @portMappingListening.
  ///
  /// In en, this message translates to:
  /// **'{running}/{total} listening'**
  String portMappingListening(Object running, Object total);

  /// No description provided for @portMappingLocal.
  ///
  /// In en, this message translates to:
  /// **'Local :{port}'**
  String portMappingLocal(Object port);

  /// No description provided for @controls.
  ///
  /// In en, this message translates to:
  /// **'Controls'**
  String get controls;

  /// No description provided for @display.
  ///
  /// In en, this message translates to:
  /// **'Display'**
  String get display;

  /// No description provided for @audioTransfer.
  ///
  /// In en, this message translates to:
  /// **'Audio & transfer'**
  String get audioTransfer;

  /// No description provided for @system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get system;

  /// No description provided for @endSession.
  ///
  /// In en, this message translates to:
  /// **'End session'**
  String get endSession;

  /// No description provided for @portrait.
  ///
  /// In en, this message translates to:
  /// **'Portrait'**
  String get portrait;

  /// No description provided for @landscape.
  ///
  /// In en, this message translates to:
  /// **'Landscape'**
  String get landscape;

  /// No description provided for @sound.
  ///
  /// In en, this message translates to:
  /// **'Sound'**
  String get sound;

  /// No description provided for @refreshPicture.
  ///
  /// In en, this message translates to:
  /// **'Refresh picture'**
  String get refreshPicture;

  /// No description provided for @screenTouch.
  ///
  /// In en, this message translates to:
  /// **'Screen touch'**
  String get screenTouch;

  /// No description provided for @mousePointer.
  ///
  /// In en, this message translates to:
  /// **'Mouse pointer'**
  String get mousePointer;

  /// No description provided for @pointerSpeed.
  ///
  /// In en, this message translates to:
  /// **'Pointer speed'**
  String get pointerSpeed;

  /// No description provided for @pointerSize.
  ///
  /// In en, this message translates to:
  /// **'Pointer size'**
  String get pointerSize;

  /// No description provided for @pointerSizeSource.
  ///
  /// In en, this message translates to:
  /// **'Size source'**
  String get pointerSizeSource;

  /// No description provided for @pointerSizeHost.
  ///
  /// In en, this message translates to:
  /// **'Host size'**
  String get pointerSizeHost;

  /// No description provided for @pointerSizeController.
  ///
  /// In en, this message translates to:
  /// **'Controller size'**
  String get pointerSizeController;

  /// No description provided for @magnifier.
  ///
  /// In en, this message translates to:
  /// **'Magnifier'**
  String get magnifier;

  /// No description provided for @bottomMouseBar.
  ///
  /// In en, this message translates to:
  /// **'Bottom mouse bar'**
  String get bottomMouseBar;

  /// No description provided for @pinchToZoom.
  ///
  /// In en, this message translates to:
  /// **'Pinch to zoom'**
  String get pinchToZoom;

  /// No description provided for @autoShowKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Auto-show keyboard'**
  String get autoShowKeyboard;
  String get physicalKeyboardShortcuts;
  String get physicalKeyboardShortcutsHint;
  String get iosPhysicalKeyboardShortcutsHint;
  String get physicalKeyboardShortcutsEnabled;
  String get physicalKeyboardAccessibilityUnavailable;
  String get altCapsLockAsAltTab;
  String get altCapsLockAsAltTabHint;

  /// No description provided for @captureExternalMouse.
  ///
  /// In en, this message translates to:
  /// **'Capture external mouse'**
  String get captureExternalMouse;

  /// No description provided for @externalMouseSensitivity.
  ///
  /// In en, this message translates to:
  /// **'External mouse sensitivity'**
  String get externalMouseSensitivity;

  String get externalScrollSensitivity;

  /// No description provided for @ime.
  ///
  /// In en, this message translates to:
  /// **'IME'**
  String get ime;

  /// No description provided for @phoneIme.
  ///
  /// In en, this message translates to:
  /// **'Phone keyboard'**
  String get phoneIme;

  /// No description provided for @floatingKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Floating keyboard'**
  String get floatingKeyboard;

  /// No description provided for @keyboardShortcuts.
  ///
  /// In en, this message translates to:
  /// **'Shortcuts'**
  String get keyboardShortcuts;

  /// No description provided for @expandFloatingKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Expand floating keyboard'**
  String get expandFloatingKeyboard;

  /// No description provided for @collapseFloatingKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Collapse floating keyboard'**
  String get collapseFloatingKeyboard;

  /// No description provided for @closeKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Close keyboard'**
  String get closeKeyboard;

  /// No description provided for @sendDraftText.
  ///
  /// In en, this message translates to:
  /// **'Send text'**
  String get sendDraftText;

  /// No description provided for @pcKeyboard.
  ///
  /// In en, this message translates to:
  /// **'PC keyboard'**
  String get pcKeyboard;

  /// No description provided for @display2.
  ///
  /// In en, this message translates to:
  /// **'Display'**
  String get display2;

  String get hostDisplayScale;

  String get hostDisplayScaleFailed;

  String get hostDisplayScaleUnconfirmed;

  /// No description provided for @streamResolution.
  ///
  /// In en, this message translates to:
  /// **'Stream resolution'**
  String get streamResolution;

  /// No description provided for @followHostDisplay.
  ///
  /// In en, this message translates to:
  /// **'Follow host'**
  String get followHostDisplay;

  /// No description provided for @followControllerDisplay.
  ///
  /// In en, this message translates to:
  /// **'Follow controller'**
  String get followControllerDisplay;

  /// No description provided for @frameRate.
  ///
  /// In en, this message translates to:
  /// **'Frame rate'**
  String get frameRate;

  /// No description provided for @autoBitrate.
  ///
  /// In en, this message translates to:
  /// **'Auto bitrate'**
  String get autoBitrate;

  String get androidHdrToneMapping;

  String get harmonyKeyboardHint;

  String get harmonySdrHint;
  String get yuv420DecodeFallback;
  String windowsFpsLimitNotice(int requested, int limit);

  /// No description provided for @unlock500MbpsCap.
  ///
  /// In en, this message translates to:
  /// **'Unlock 500 Mbps cap'**
  String get unlock500MbpsCap;

  /// No description provided for @bitrate.
  ///
  /// In en, this message translates to:
  /// **'Bitrate'**
  String get bitrate;

  /// No description provided for @off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off;

  /// No description provided for @compact.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get compact;

  /// No description provided for @standard.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get standard;

  /// No description provided for @detailed.
  ///
  /// In en, this message translates to:
  /// **'Detailed'**
  String get detailed;

  /// No description provided for @microphone.
  ///
  /// In en, this message translates to:
  /// **'Microphone'**
  String get microphone;

  /// No description provided for @micPlaybackHint.
  ///
  /// In en, this message translates to:
  /// **'Your voice may play on the remote device.'**
  String get micPlaybackHint;

  /// No description provided for @virtualAudioDevice.
  ///
  /// In en, this message translates to:
  /// **'Virtual audio device'**
  String get virtualAudioDevice;
  String get inputBackend;
  String get inputSystem;
  String get inputDriver;
  String get inputHidMaestro;
  String get inputHidMaestroDisabled;
  String get inputHidMaestroFallback;
  String get inputDriverNotAllowed;
  String get inputDriverRestricted;
  String get inputDriverMissing;
  String get inputDriverPreparing;
  String get inputDriverUnavailable;

  /// No description provided for @sendClipboard.
  ///
  /// In en, this message translates to:
  /// **'Send clipboard'**
  String get sendClipboard;

  /// No description provided for @sendFile.
  ///
  /// In en, this message translates to:
  /// **'Send file'**
  String get sendFile;

  /// No description provided for @portMapping.
  ///
  /// In en, this message translates to:
  /// **'Port mapping'**
  String get portMapping;

  /// No description provided for @privacyScreen.
  ///
  /// In en, this message translates to:
  /// **'Privacy screen'**
  String get privacyScreen;

  /// No description provided for @taskManager.
  ///
  /// In en, this message translates to:
  /// **'Task Manager'**
  String get taskManager;

  /// No description provided for @lock.
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get lock;
  String get lockPin;
  String get lockPinHint;
  String get lockPinEnabled;
  String get lockPinPaused;
  String get lockPinDigits;
  String get lockPinSave;
  String get lockPinManual;
  String get lockPinNotReady;
  String get lockPinStorageError;
  String get lockPinSaved;
  String get lockPinRemoved;

  /// No description provided for @restartHost.
  ///
  /// In en, this message translates to:
  /// **'Restart host'**
  String get restartHost;

  /// No description provided for @shutDown.
  ///
  /// In en, this message translates to:
  /// **'Shut down'**
  String get shutDown;

  /// No description provided for @remoteHost.
  ///
  /// In en, this message translates to:
  /// **'Remote host'**
  String get remoteHost;

  /// No description provided for @failed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get failed;

  /// No description provided for @completed.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get completed;

  /// No description provided for @listensOnlyOn127001AndLetsTheHostConnectToTheTar.
  ///
  /// In en, this message translates to:
  /// **'Listens only on 127.0.0.1 and lets the host connect to the target'**
  String get listensOnlyOn127001AndLetsTheHostConnectToTheTar;

  /// No description provided for @addRule.
  ///
  /// In en, this message translates to:
  /// **'Add rule'**
  String get addRule;

  /// No description provided for @startAll.
  ///
  /// In en, this message translates to:
  /// **'Start all'**
  String get startAll;

  /// No description provided for @stopAll.
  ///
  /// In en, this message translates to:
  /// **'Stop all'**
  String get stopAll;

  /// No description provided for @rules.
  ///
  /// In en, this message translates to:
  /// **'Rules'**
  String get rules;

  /// No description provided for @noRulesYetAddOneToForwardALocalPortToAnAddressOn.
  ///
  /// In en, this message translates to:
  /// **'No rules yet. Add one to forward a local port to an address on the host.'**
  String get noRulesYetAddOneToForwardALocalPortToAnAddressOn;

  /// No description provided for @localPortMustBeBetween1And65535.
  ///
  /// In en, this message translates to:
  /// **'Local port must be between 1 and 65535'**
  String get localPortMustBeBetween1And65535;

  /// No description provided for @targetPortMustBeBetween1And65535.
  ///
  /// In en, this message translates to:
  /// **'Target port must be between 1 and 65535'**
  String get targetPortMustBeBetween1And65535;

  /// No description provided for @targetAddressIsnTAValidIpOrHostname.
  ///
  /// In en, this message translates to:
  /// **'Target address isn\'t a valid IP or hostname'**
  String get targetAddressIsnTAValidIpOrHostname;

  /// No description provided for @newPortMapping.
  ///
  /// In en, this message translates to:
  /// **'New port mapping'**
  String get newPortMapping;

  /// No description provided for @editPortMapping.
  ///
  /// In en, this message translates to:
  /// **'Edit port mapping'**
  String get editPortMapping;

  /// No description provided for @localPort.
  ///
  /// In en, this message translates to:
  /// **'Local port'**
  String get localPort;

  /// No description provided for @eG8080.
  ///
  /// In en, this message translates to:
  /// **'e.g. 8080'**
  String get eG8080;

  /// No description provided for @targetAddress.
  ///
  /// In en, this message translates to:
  /// **'Target address'**
  String get targetAddress;

  /// No description provided for @targetPort.
  ///
  /// In en, this message translates to:
  /// **'Target port'**
  String get targetPort;

  /// No description provided for @eG80.
  ///
  /// In en, this message translates to:
  /// **'e.g. 80'**
  String get eG80;

  /// No description provided for @nameOptional.
  ///
  /// In en, this message translates to:
  /// **'Name (optional)'**
  String get nameOptional;

  /// No description provided for @eGHomeDashboard.
  ///
  /// In en, this message translates to:
  /// **'e.g. Home dashboard'**
  String get eGHomeDashboard;

  /// No description provided for @keyboard.
  ///
  /// In en, this message translates to:
  /// **'Keyboard'**
  String get keyboard;

  /// No description provided for @desktop.
  ///
  /// In en, this message translates to:
  /// **'Desktop'**
  String get desktop;

  /// No description provided for @taskView.
  ///
  /// In en, this message translates to:
  /// **'Task view'**
  String get taskView;

  /// No description provided for @dragging.
  ///
  /// In en, this message translates to:
  /// **'Dragging'**
  String get dragging;

  /// No description provided for @drag.
  ///
  /// In en, this message translates to:
  /// **'Drag'**
  String get drag;

  /// No description provided for @currentKey.
  ///
  /// In en, this message translates to:
  /// **'Current key'**
  String get currentKey;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @layout.
  ///
  /// In en, this message translates to:
  /// **'Layout'**
  String get layout;

  /// No description provided for @pending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get pending;

  /// No description provided for @hide.
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get hide;

  /// No description provided for @pendingText.
  ///
  /// In en, this message translates to:
  /// **'Pending text'**
  String get pendingText;

  /// No description provided for @waitingForTheFirstFrame.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the first frame'**
  String get waitingForTheFirstFrame;

  /// No description provided for @connectionLost.
  ///
  /// In en, this message translates to:
  /// **'Connection lost'**
  String get connectionLost;

  /// No description provided for @reconnect.
  ///
  /// In en, this message translates to:
  /// **'Reconnect'**
  String get reconnect;

  String get resumeInterruptedSession;

  String get reconnectingNetwork;

  String get waitForPairedLan;

  /// No description provided for @weakNetworkNotice.
  ///
  /// In en, this message translates to:
  /// **'Unstable network. Video and input may be delayed.'**
  String get weakNetworkNotice;

  /// No description provided for @failureTitle.
  ///
  /// In en, this message translates to:
  /// **'{title} failed'**
  String failureTitle(Object title);

  /// No description provided for @remotePowerRequiredBody.
  ///
  /// In en, this message translates to:
  /// **'{device} hasn\'t enabled remote power yet. Turn it on in Settings → Remote power on that PC, and make sure Wake-on-LAN is enabled in the BIOS.'**
  String remotePowerRequiredBody(Object device);

  /// No description provided for @wakeNoMacBody.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the MAC address of {device}. Enable remote power on the target PC while it is online.'**
  String wakeNoMacBody(Object device);

  /// No description provided for @confirmRemoteRestartBody.
  ///
  /// In en, this message translates to:
  /// **'Restart {device} remotely? The target PC will force-restart in about 3 seconds; unsaved work may be lost.'**
  String confirmRemoteRestartBody(Object device);

  /// No description provided for @confirmRemoteShutdownBody.
  ///
  /// In en, this message translates to:
  /// **'Shut down {device} remotely? The target PC will force-shut down in about 3 seconds; unsaved work may be lost.'**
  String confirmRemoteShutdownBody(Object device);

  /// No description provided for @deviceIdOffline.
  ///
  /// In en, this message translates to:
  /// **'{id} | Offline'**
  String deviceIdOffline(Object id);

  /// No description provided for @deviceIdControlled.
  ///
  /// In en, this message translates to:
  /// **'{id} | In session'**
  String deviceIdControlled(Object id);

  /// No description provided for @onlineFirst.
  ///
  /// In en, this message translates to:
  /// **'Online first'**
  String get onlineFirst;

  /// No description provided for @wake.
  ///
  /// In en, this message translates to:
  /// **'Wake'**
  String get wake;

  /// No description provided for @restart2.
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get restart2;

  /// No description provided for @shutDown2.
  ///
  /// In en, this message translates to:
  /// **'Shut down'**
  String get shutDown2;

  /// No description provided for @completeYourAccountSecurity.
  ///
  /// In en, this message translates to:
  /// **'Complete your account security'**
  String get completeYourAccountSecurity;

  /// No description provided for @toProtectYourDevicesBindAnEmailAndSetASignInPass.
  ///
  /// In en, this message translates to:
  /// **'To protect your devices, bind an email and set a sign-in password under Me first. Remote power is available right after that.'**
  String get toProtectYourDevicesBindAnEmailAndSetASignInPass;

  /// No description provided for @remotePowerIsOff.
  ///
  /// In en, this message translates to:
  /// **'Remote power is off'**
  String get remotePowerIsOff;

  /// No description provided for @canTWakeTheDevice.
  ///
  /// In en, this message translates to:
  /// **'Can\'t wake the device'**
  String get canTWakeTheDevice;

  /// No description provided for @computerConnection.
  ///
  /// In en, this message translates to:
  /// **'Computer connection'**
  String get computerConnection;

  /// No description provided for @connectWithDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'Connect with device code'**
  String get connectWithDeviceCode;

  /// No description provided for @searchDevices.
  ///
  /// In en, this message translates to:
  /// **'Search devices'**
  String get searchDevices;

  /// No description provided for @finishAccountSetup.
  ///
  /// In en, this message translates to:
  /// **'Finish account setup'**
  String get finishAccountSetup;

  /// No description provided for @off2.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off2;

  /// No description provided for @noMac.
  ///
  /// In en, this message translates to:
  /// **'No MAC'**
  String get noMac;

  /// No description provided for @remoteControl.
  ///
  /// In en, this message translates to:
  /// **'Remote control'**
  String get remoteControl;

  /// No description provided for @useAsExtendedDisplay2.
  ///
  /// In en, this message translates to:
  /// **'Use as extended display'**
  String get useAsExtendedDisplay2;

  /// No description provided for @wakeWakeOnLan.
  ///
  /// In en, this message translates to:
  /// **'Wake (Wake-on-LAN)'**
  String get wakeWakeOnLan;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @copyDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'Copy device code'**
  String get copyDeviceCode;

  /// No description provided for @forceDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Force disconnect'**
  String get forceDisconnect;

  /// No description provided for @removeDevice.
  ///
  /// In en, this message translates to:
  /// **'Remove device'**
  String get removeDevice;

  /// No description provided for @renameDevice.
  ///
  /// In en, this message translates to:
  /// **'Rename device'**
  String get renameDevice;

  /// No description provided for @deviceName.
  ///
  /// In en, this message translates to:
  /// **'Device name'**
  String get deviceName;

  /// No description provided for @confirmRemoteRestart.
  ///
  /// In en, this message translates to:
  /// **'Confirm remote restart'**
  String get confirmRemoteRestart;

  /// No description provided for @remoteUpdate.
  ///
  /// In en, this message translates to:
  /// **'Update remotely'**
  String get remoteUpdate;

  /// No description provided for @confirmRemoteUpdateBody.
  ///
  /// In en, this message translates to:
  /// **'Check for and install the latest available version on {device}? The device will go offline during the update.'**
  String confirmRemoteUpdateBody(Object device);

  /// No description provided for @remoteUpdateStarted.
  ///
  /// In en, this message translates to:
  /// **'The device has started updating.'**
  String get remoteUpdateStarted;

  /// No description provided for @remoteUpdateCurrent.
  ///
  /// In en, this message translates to:
  /// **'The device is already running the latest available version.'**
  String get remoteUpdateCurrent;

  /// No description provided for @remoteUpdateBusy.
  ///
  /// In en, this message translates to:
  /// **'The device is busy. Try again when it is idle.'**
  String get remoteUpdateBusy;

  /// No description provided for @remoteUpdateUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The device is offline or does not support remote updates.'**
  String get remoteUpdateUnavailable;

  /// No description provided for @remoteUpdateUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'The device did not confirm the request. Check its status again in a moment.'**
  String get remoteUpdateUnconfirmed;

  /// No description provided for @remoteUpdateFailed.
  ///
  /// In en, this message translates to:
  /// **'The remote update could not be started. Try again later.'**
  String get remoteUpdateFailed;

  /// No description provided for @confirmRemoteShutdown.
  ///
  /// In en, this message translates to:
  /// **'Confirm remote shutdown'**
  String get confirmRemoteShutdown;

  /// No description provided for @restartNow.
  ///
  /// In en, this message translates to:
  /// **'Restart now'**
  String get restartNow;

  /// No description provided for @shutDownNow.
  ///
  /// In en, this message translates to:
  /// **'Shut down now'**
  String get shutDownNow;

  /// No description provided for @remotePower.
  ///
  /// In en, this message translates to:
  /// **'Remote power'**
  String get remotePower;

  /// No description provided for @allDevices.
  ///
  /// In en, this message translates to:
  /// **'All devices'**
  String get allDevices;

  /// No description provided for @onlineDevices.
  ///
  /// In en, this message translates to:
  /// **'Online devices'**
  String get onlineDevices;

  /// No description provided for @list.
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get list;

  /// No description provided for @grid.
  ///
  /// In en, this message translates to:
  /// **'Grid'**
  String get grid;

  /// No description provided for @view.
  ///
  /// In en, this message translates to:
  /// **'View'**
  String get view;

  /// No description provided for @powerOn.
  ///
  /// In en, this message translates to:
  /// **'Power on'**
  String get powerOn;

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get more;

  /// No description provided for @signIn2.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signIn2;

  /// No description provided for @noDevicesYet.
  ///
  /// In en, this message translates to:
  /// **'No devices yet'**
  String get noDevicesYet;

  /// No description provided for @noMatchingDevices.
  ///
  /// In en, this message translates to:
  /// **'No matching devices'**
  String get noMatchingDevices;

  /// No description provided for @resetFilters.
  ///
  /// In en, this message translates to:
  /// **'Reset filters'**
  String get resetFilters;

  /// No description provided for @str6DigitAuthenticatorCode.
  ///
  /// In en, this message translates to:
  /// **'6-digit authenticator code'**
  String get str6DigitAuthenticatorCode;

  /// No description provided for @str6DigitEmailCode.
  ///
  /// In en, this message translates to:
  /// **'6-digit email code'**
  String get str6DigitEmailCode;

  /// No description provided for @back2.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back2;

  /// No description provided for @next.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// No description provided for @thePasswordsDonTMatch.
  ///
  /// In en, this message translates to:
  /// **'The passwords don\'t match'**
  String get thePasswordsDonTMatch;

  /// No description provided for @twoStepVerification.
  ///
  /// In en, this message translates to:
  /// **'Two-step verification'**
  String get twoStepVerification;

  /// No description provided for @twoStepVerificationTimedOutPleaseSignInAgain.
  ///
  /// In en, this message translates to:
  /// **'Two-step verification timed out. Please sign in again.'**
  String get twoStepVerificationTimedOutPleaseSignInAgain;

  /// No description provided for @primaryEmail.
  ///
  /// In en, this message translates to:
  /// **'Primary email'**
  String get primaryEmail;

  /// No description provided for @signInWithALoginKey.
  ///
  /// In en, this message translates to:
  /// **'Sign in with a login key'**
  String get signInWithALoginKey;

  /// No description provided for @recoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Recovery email'**
  String get recoveryEmail;

  /// No description provided for @otherSignInOptions.
  ///
  /// In en, this message translates to:
  /// **'Other sign-in options'**
  String get otherSignInOptions;

  /// No description provided for @incorrectAuthenticatorCodePleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Incorrect authenticator code. Please try again.'**
  String get incorrectAuthenticatorCodePleaseTryAgain;

  /// No description provided for @couldnTStartTheSignInPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start the sign-in. Please try again.'**
  String get couldnTStartTheSignInPleaseTryAgain;

  /// No description provided for @sending.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get sending;

  /// No description provided for @couldnTSend.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send'**
  String get couldnTSend;

  /// No description provided for @sendCode.
  ///
  /// In en, this message translates to:
  /// **'Send code'**
  String get sendCode;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @passwordResetSignInWithYourNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Password reset. Sign in with your new password.'**
  String get passwordResetSignInWithYourNewPassword;

  /// No description provided for @passwordMustBe8To128Characters.
  ///
  /// In en, this message translates to:
  /// **'Password must be 8 to 128 characters'**
  String get passwordMustBe8To128Characters;

  /// No description provided for @canTReachTheServerRightNowSoSigningInIsnTPossibl.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the server right now, so signing in isn\'t possible. Check your network and try again.'**
  String get canTReachTheServerRightNowSoSigningInIsnTPossibl;

  /// No description provided for @thisAccountUses2faEnterThe6DigitCodeFromYourAuth.
  ///
  /// In en, this message translates to:
  /// **'This account uses 2FA. Enter the 6-digit code from your authenticator app.'**
  String get thisAccountUses2faEnterThe6DigitCodeFromYourAuth;

  /// No description provided for @wechat.
  ///
  /// In en, this message translates to:
  /// **'WeChat'**
  String get wechat;

  /// No description provided for @recoverAccount.
  ///
  /// In en, this message translates to:
  /// **'Recover account'**
  String get recoverAccount;

  /// No description provided for @submitting.
  ///
  /// In en, this message translates to:
  /// **'Submitting…'**
  String get submitting;

  /// No description provided for @newPassword8128Characters.
  ///
  /// In en, this message translates to:
  /// **'New password (8-128 characters)'**
  String get newPassword8128Characters;

  /// No description provided for @canTSignIn.
  ///
  /// In en, this message translates to:
  /// **'Can\'t sign in?'**
  String get canTSignIn;

  /// No description provided for @displayName.
  ///
  /// In en, this message translates to:
  /// **'Display name'**
  String get displayName;

  /// No description provided for @couldnTOpenTheBrowserCheckYourDefaultBrowserSett.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the browser. Check your default browser settings.'**
  String get couldnTOpenTheBrowserCheckYourDefaultBrowserSett;

  /// No description provided for @lookupFailed.
  ///
  /// In en, this message translates to:
  /// **'Lookup failed'**
  String get lookupFailed;

  /// No description provided for @lookingUp.
  ///
  /// In en, this message translates to:
  /// **'Looking up…'**
  String get lookingUp;

  /// No description provided for @thisServerDoesnTAcceptSignUpsYet.
  ///
  /// In en, this message translates to:
  /// **'This server doesn\'t accept sign-ups yet'**
  String get thisServerDoesnTAcceptSignUpsYet;

  /// No description provided for @signUp.
  ///
  /// In en, this message translates to:
  /// **'Sign up'**
  String get signUp;

  /// No description provided for @signUpFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-up failed'**
  String get signUpFailed;

  /// No description provided for @signUpAndSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign up and sign in'**
  String get signUpAndSignIn;

  /// No description provided for @signIn3.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signIn3;

  /// No description provided for @signingIn.
  ///
  /// In en, this message translates to:
  /// **'Signing in…'**
  String get signingIn;

  /// No description provided for @signInFailed.
  ///
  /// In en, this message translates to:
  /// **'Sign-in failed'**
  String get signInFailed;

  /// No description provided for @loginKey.
  ///
  /// In en, this message translates to:
  /// **'Login key'**
  String get loginKey;

  /// No description provided for @theLoginKeyIsInvalidOrWasRemoved.
  ///
  /// In en, this message translates to:
  /// **'The login key is invalid or was removed'**
  String get theLoginKeyIsInvalidOrWasRemoved;

  /// No description provided for @signInAuthorizationWasnTCompletedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Sign-in authorization wasn\'t completed. Please try again.'**
  String get signInAuthorizationWasnTCompletedPleaseTryAgain;

  /// No description provided for @confirmFullEmail.
  ///
  /// In en, this message translates to:
  /// **'Confirm full email'**
  String get confirmFullEmail;

  /// No description provided for @confirmNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm new password'**
  String get confirmNewPassword;

  /// No description provided for @getCode.
  ///
  /// In en, this message translates to:
  /// **'Get code'**
  String get getCode;

  /// No description provided for @enterThe6DigitAuthenticatorCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit authenticator code'**
  String get enterThe6DigitAuthenticatorCode;

  /// No description provided for @enterThe6DigitEmailCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit email code'**
  String get enterThe6DigitEmailCode;

  /// No description provided for @enterYourFullEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter your full email'**
  String get enterYourFullEmail;

  /// No description provided for @enterAValidEmailAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get enterAValidEmailAddress;

  /// No description provided for @enterAValidEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email'**
  String get enterAValidEmail;

  /// No description provided for @enterYourLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Enter your login key'**
  String get enterYourLoginKey;

  /// No description provided for @enterYourEmailAndPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter your email and password'**
  String get enterYourEmailAndPassword;

  /// No description provided for @enterTheEmailCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the email code'**
  String get enterTheEmailCode;

  /// No description provided for @enterALoginKeyYouCreatedEarlierToSignInQuickly.
  ///
  /// In en, this message translates to:
  /// **'Enter a login key you created earlier to sign in quickly.'**
  String get enterALoginKeyYouCreatedEarlierToSignInQuickly;

  /// No description provided for @enterYourAccountOrRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter your account or recovery email'**
  String get enterYourAccountOrRecoveryEmail;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @emailAddress.
  ///
  /// In en, this message translates to:
  /// **'Email address'**
  String get emailAddress;

  /// No description provided for @resend.
  ///
  /// In en, this message translates to:
  /// **'Resend'**
  String get resend;

  /// No description provided for @reopen.
  ///
  /// In en, this message translates to:
  /// **'Reopen'**
  String get reopen;

  /// No description provided for @resetPassword.
  ///
  /// In en, this message translates to:
  /// **'Reset password'**
  String get resetPassword;

  /// No description provided for @passwordResetFailed.
  ///
  /// In en, this message translates to:
  /// **'Password reset failed'**
  String get passwordResetFailed;

  /// No description provided for @verifying.
  ///
  /// In en, this message translates to:
  /// **'Verifying…'**
  String get verifying;

  /// No description provided for @verifyToContinue.
  ///
  /// In en, this message translates to:
  /// **'Verify to continue'**
  String get verifyToContinue;

  /// No description provided for @verificationExpiredPleaseTryAgain2.
  ///
  /// In en, this message translates to:
  /// **'Verification expired. Please try again.'**
  String get verificationExpiredPleaseTryAgain2;

  /// No description provided for @verifyAndSignIn.
  ///
  /// In en, this message translates to:
  /// **'Verify and sign in'**
  String get verifyAndSignIn;

  /// No description provided for @code.
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get code;

  /// No description provided for @verifyEmail.
  ///
  /// In en, this message translates to:
  /// **'Verify email'**
  String get verifyEmail;

  /// No description provided for @signInWithProvider.
  ///
  /// In en, this message translates to:
  /// **'Sign in with {provider}'**
  String signInWithProvider(Object provider);

  /// No description provided for @completeProviderAuthInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Complete the {provider} sign-in in your browser; you\'ll be returned to Osmium automatically.'**
  String completeProviderAuthInBrowser(Object provider);

  /// No description provided for @receiveEmailAt.
  ///
  /// In en, this message translates to:
  /// **'Receiving at: {email}'**
  String receiveEmailAt(Object email);

  /// No description provided for @codeSentTo.
  ///
  /// In en, this message translates to:
  /// **'Code sent to {email}'**
  String codeSentTo(Object email);

  /// No description provided for @thisServerHasnTPublishedAnIosBuildYet.
  ///
  /// In en, this message translates to:
  /// **'This server hasn\'t published an iOS build yet'**
  String get thisServerHasnTPublishedAnIosBuildYet;

  /// No description provided for @checkFailedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Check failed. Please try again.'**
  String get checkFailedPleaseTryAgain;

  /// No description provided for @youReOnTheLatestVersion.
  ///
  /// In en, this message translates to:
  /// **'You\'re on the latest version'**
  String get youReOnTheLatestVersion;

  /// No description provided for @couldnTStartLinkingPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start linking. Please try again.'**
  String get couldnTStartLinkingPleaseTryAgain;

  /// No description provided for @accountLinkingWasnTCompletedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Account linking wasn\'t completed. Please try again.'**
  String get accountLinkingWasnTCompletedPleaseTryAgain;

  /// No description provided for @couldnTUnlinkTheAccount.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t unlink the account'**
  String get couldnTUnlinkTheAccount;

  /// No description provided for @couldnTReadTheSelectedImage.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the selected image'**
  String get couldnTReadTheSelectedImage;

  /// No description provided for @imageProcessingFailedTryADifferentImage.
  ///
  /// In en, this message translates to:
  /// **'Image processing failed. Try a different image.'**
  String get imageProcessingFailedTryADifferentImage;

  /// No description provided for @couldnTUpdateTheAvatar.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the avatar'**
  String get couldnTUpdateTheAvatar;

  /// No description provided for @avatarUploadFailed.
  ///
  /// In en, this message translates to:
  /// **'Avatar upload failed'**
  String get avatarUploadFailed;

  /// No description provided for @couldnTRemoveTheAvatar.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the avatar'**
  String get couldnTRemoveTheAvatar;

  /// No description provided for @enterADisplayName.
  ///
  /// In en, this message translates to:
  /// **'Enter a display name'**
  String get enterADisplayName;

  /// No description provided for @couldnTChangeTheDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the display name'**
  String get couldnTChangeTheDisplayName;

  /// No description provided for @enterYourCurrentPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter your current password'**
  String get enterYourCurrentPassword;

  /// No description provided for @enterYourCurrentFullEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter your current full email'**
  String get enterYourCurrentFullEmail;

  /// No description provided for @enterAValidNewEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid new email'**
  String get enterAValidNewEmail;

  /// No description provided for @enterTheCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the code'**
  String get enterTheCode;

  /// No description provided for @couldnTBindTheEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t bind the email'**
  String get couldnTBindTheEmail;

  /// No description provided for @couldnTChangeTheEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the email'**
  String get couldnTChangeTheEmail;

  /// No description provided for @couldnTSetThePassword.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t set the password'**
  String get couldnTSetThePassword;

  /// No description provided for @couldnTGetTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t get the login key'**
  String get couldnTGetTheLoginKey;

  /// No description provided for @couldnTRemoveTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the login key'**
  String get couldnTRemoveTheLoginKey;

  /// No description provided for @bindAnEmailBeforeCreatingALoginKey.
  ///
  /// In en, this message translates to:
  /// **'Bind an email before creating a login key'**
  String get bindAnEmailBeforeCreatingALoginKey;

  /// No description provided for @couldnTSendTheCode.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send the code'**
  String get couldnTSendTheCode;

  /// No description provided for @couldnTCreateTheLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t create the login key'**
  String get couldnTCreateTheLoginKey;

  /// No description provided for @enterYourCurrentPassword2.
  ///
  /// In en, this message translates to:
  /// **'Enter your current password'**
  String get enterYourCurrentPassword2;

  /// No description provided for @enterAValidRecoveryEmailAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid recovery email address'**
  String get enterAValidRecoveryEmailAddress;

  /// No description provided for @recoveryEmailRemoved.
  ///
  /// In en, this message translates to:
  /// **'Recovery email removed'**
  String get recoveryEmailRemoved;

  /// No description provided for @recoveryEmailUpdated.
  ///
  /// In en, this message translates to:
  /// **'Recovery email updated'**
  String get recoveryEmailUpdated;

  /// No description provided for @operationFailed.
  ///
  /// In en, this message translates to:
  /// **'Operation failed'**
  String get operationFailed;

  /// No description provided for @enterAValidServerAddressOrLeaveItEmptyForTheOffi.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid server address, or leave it empty for the official server'**
  String get enterAValidServerAddressOrLeaveItEmptyForTheOffi;

  /// No description provided for @thisDevice.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get thisDevice;

  /// No description provided for @thisDeviceSCode.
  ///
  /// In en, this message translates to:
  /// **'This device\'s code'**
  String get thisDeviceSCode;

  /// No description provided for @thisDeviceSName.
  ///
  /// In en, this message translates to:
  /// **'This device\'s name'**
  String get thisDeviceSName;

  /// No description provided for @control.
  ///
  /// In en, this message translates to:
  /// **'Control'**
  String get control;

  /// No description provided for @defaultControlMode.
  ///
  /// In en, this message translates to:
  /// **'Default control mode'**
  String get defaultControlMode;

  /// No description provided for @screenTouch2.
  ///
  /// In en, this message translates to:
  /// **'Screen touch'**
  String get screenTouch2;

  /// No description provided for @precisionMouse.
  ///
  /// In en, this message translates to:
  /// **'Precision mouse'**
  String get precisionMouse;

  String get precisionMouseAcceleration;

  String get defaultPrecisionMouseAcceleration;

  /// No description provided for @precisionMagnifier.
  ///
  /// In en, this message translates to:
  /// **'Precision magnifier'**
  String get precisionMagnifier;

  /// No description provided for @precisionMouseBottomBar.
  ///
  /// In en, this message translates to:
  /// **'Precision mouse bottom bar'**
  String get precisionMouseBottomBar;

  /// No description provided for @haptics.
  ///
  /// In en, this message translates to:
  /// **'Haptics'**
  String get haptics;

  /// No description provided for @picturePerformance.
  ///
  /// In en, this message translates to:
  /// **'Picture & performance'**
  String get picturePerformance;

  /// No description provided for @maxStreamResolution.
  ///
  /// In en, this message translates to:
  /// **'Max stream resolution'**
  String get maxStreamResolution;

  /// No description provided for @unlockHighBitrateCap500Mbps.
  ///
  /// In en, this message translates to:
  /// **'Unlock high bitrate cap (500 Mbps)'**
  String get unlockHighBitrateCap500Mbps;

  /// No description provided for @str150MbpsByDefaultUpTo500MbpsWhenEnabled.
  ///
  /// In en, this message translates to:
  /// **'150 Mbps by default; up to 500 Mbps when enabled'**
  String get str150MbpsByDefaultUpTo500MbpsWhenEnabled;

  /// No description provided for @codec.
  ///
  /// In en, this message translates to:
  /// **'Codec'**
  String get codec;

  /// No description provided for @remoteAudio.
  ///
  /// In en, this message translates to:
  /// **'Remote audio'**
  String get remoteAudio;

  /// No description provided for @connectionMode.
  ///
  /// In en, this message translates to:
  /// **'Connection mode'**
  String get connectionMode;

  /// No description provided for @appliesToConnectionsStartedHerePunchOnlyAndDirec.
  ///
  /// In en, this message translates to:
  /// **'Applies to connections started here; punch-only and direct-only fall back to auto after 2 seconds without a link'**
  String get appliesToConnectionsStartedHerePunchOnlyAndDirec;

  /// No description provided for @punchOnly.
  ///
  /// In en, this message translates to:
  /// **'Punch only'**
  String get punchOnly;

  /// No description provided for @directOnly.
  ///
  /// In en, this message translates to:
  /// **'Direct only'**
  String get directOnly;

  /// No description provided for @relayOnly.
  ///
  /// In en, this message translates to:
  /// **'Relay only'**
  String get relayOnly;

  /// No description provided for @sessionUseRelay.
  ///
  /// In en, this message translates to:
  /// **'Use relay'**
  String get sessionUseRelay;

  /// No description provided for @sessionUseRelayHint.
  ///
  /// In en, this message translates to:
  /// **'Switch the current session to a relay.'**
  String get sessionUseRelayHint;

  String get sessionAutomaticRelayFallback;

  String get sessionAutomaticRelayFallbackHint;

  String get sessionLanDirectOnlyHint;

  /// No description provided for @sessionRelaySwitching.
  ///
  /// In en, this message translates to:
  /// **'Connecting to a relay'**
  String get sessionRelaySwitching;

  /// No description provided for @sessionRelaySwitched.
  ///
  /// In en, this message translates to:
  /// **'Using relay'**
  String get sessionRelaySwitched;

  /// No description provided for @sessionRelaySwitchFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not switch to a relay. Continuing on the current connection.'**
  String get sessionRelaySwitchFailed;

  String get sessionDirectSwitching;

  String get sessionDirectSwitched;

  String get sessionDirectSwitchFailed;

  /// No description provided for @conservativePunching.
  ///
  /// In en, this message translates to:
  /// **'Conservative punching'**
  String get conservativePunching;

  String get ipv6Direct;

  String get ipv6DirectHint;

  String get bypassLocalProxy;

  String get bypassLocalProxyHint;

  /// No description provided for @turnOnWhenTheRouterDropsOrStuttersLowersP2pProbe.
  ///
  /// In en, this message translates to:
  /// **'Turn on when the router drops or stutters; lowers P2P probe concurrency'**
  String get turnOnWhenTheRouterDropsOrStuttersLowersP2pProbe;

  /// No description provided for @clipboardSync.
  ///
  /// In en, this message translates to:
  /// **'Clipboard sync'**
  String get clipboardSync;

  /// No description provided for @serverAddress.
  ///
  /// In en, this message translates to:
  /// **'Server address'**
  String get serverAddress;

  String get showControllerOnlyDevices;

  String get showControllerOnlyDevicesHint;

  /// No description provided for @defaultOfficialServer.
  ///
  /// In en, this message translates to:
  /// **'Default official server'**
  String get defaultOfficialServer;

  /// No description provided for @securityAppearance.
  ///
  /// In en, this message translates to:
  /// **'Security & appearance'**
  String get securityAppearance;

  /// No description provided for @endToEndEncryption.
  ///
  /// In en, this message translates to:
  /// **'End-to-end encryption'**
  String get endToEndEncryption;

  /// No description provided for @performanceOverlay.
  ///
  /// In en, this message translates to:
  /// **'Performance overlay'**
  String get performanceOverlay;

  /// No description provided for @lockOsdPosition.
  ///
  /// In en, this message translates to:
  /// **'Lock OSD position'**
  String get lockOsdPosition;

  /// No description provided for @networkOsd.
  ///
  /// In en, this message translates to:
  /// **'Network status OSD'**
  String get networkOsd;

  /// No description provided for @networkOsdTitle.
  ///
  /// In en, this message translates to:
  /// **'Network status'**
  String get networkOsdTitle;

  String osdSignalProtocol(String protocol);

  String osdRelayProtocol(String protocol);

  /// No description provided for @networkOsdSize.
  ///
  /// In en, this message translates to:
  /// **'Network OSD size'**
  String get networkOsdSize;

  /// No description provided for @networkOsdSmall.
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get networkOsdSmall;

  /// No description provided for @networkOsdMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get networkOsdMedium;

  /// No description provided for @networkOsdLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get networkOsdLarge;

  /// No description provided for @networkOsdBitrate.
  ///
  /// In en, this message translates to:
  /// **'Bitrate {value} Mbps'**
  String networkOsdBitrate(String value);

  /// No description provided for @networkOsdLoss.
  ///
  /// In en, this message translates to:
  /// **'Loss {value}%'**
  String networkOsdLoss(String value);

  /// No description provided for @compact2.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get compact2;

  /// No description provided for @standard2.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get standard2;

  /// No description provided for @detailed2.
  ///
  /// In en, this message translates to:
  /// **'Detailed'**
  String get detailed2;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get light;

  /// No description provided for @dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get dark;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  String get aboutGithubRepository;

  String get aboutGithubContributors;

  String get aboutViewContributors;

  String get aboutVersion;

  String get aboutBuildHash;

  String get aboutBuildInfoUnavailable;

  String get aboutOpenSourceLicenses;

  String get aboutLinkFailed;

  /// No description provided for @checkForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get checkForUpdates;

  /// No description provided for @checking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get checking;

  /// No description provided for @signOut.
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get signOut;

  /// No description provided for @restoreTheDefaultServer.
  ///
  /// In en, this message translates to:
  /// **'Restore the default server'**
  String get restoreTheDefaultServer;

  /// No description provided for @changeDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Change display name'**
  String get changeDisplayName;

  /// No description provided for @saving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saving;

  /// No description provided for @bindEmail.
  ///
  /// In en, this message translates to:
  /// **'Bind email'**
  String get bindEmail;

  /// No description provided for @changeEmail.
  ///
  /// In en, this message translates to:
  /// **'Change email'**
  String get changeEmail;

  /// No description provided for @currentEmail.
  ///
  /// In en, this message translates to:
  /// **'Current email'**
  String get currentEmail;

  /// No description provided for @currentPassword.
  ///
  /// In en, this message translates to:
  /// **'Current password'**
  String get currentPassword;

  /// No description provided for @newEmail.
  ///
  /// In en, this message translates to:
  /// **'New email'**
  String get newEmail;

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirm;

  /// No description provided for @setSignInPassword.
  ///
  /// In en, this message translates to:
  /// **'Set sign-in password'**
  String get setSignInPassword;

  /// No description provided for @confirmEmail.
  ///
  /// In en, this message translates to:
  /// **'Confirm email'**
  String get confirmEmail;

  /// No description provided for @emailCode.
  ///
  /// In en, this message translates to:
  /// **'Email code'**
  String get emailCode;

  /// No description provided for @signInPassword8128Characters.
  ///
  /// In en, this message translates to:
  /// **'Sign-in password (8-128 characters)'**
  String get signInPassword8128Characters;

  /// No description provided for @confirmSignInPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm sign-in password'**
  String get confirmSignInPassword;

  /// No description provided for @exit.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exit;

  /// No description provided for @youLlReturnToTheAppAutomaticallyOnceAuthorized.
  ///
  /// In en, this message translates to:
  /// **'You\'ll return to the app automatically once authorized'**
  String get youLlReturnToTheAppAutomaticallyOnceAuthorized;

  /// No description provided for @unlinkAccount.
  ///
  /// In en, this message translates to:
  /// **'Unlink account'**
  String get unlinkAccount;

  /// No description provided for @working.
  ///
  /// In en, this message translates to:
  /// **'Working…'**
  String get working;

  /// No description provided for @unlink.
  ///
  /// In en, this message translates to:
  /// **'Unlink'**
  String get unlink;

  /// No description provided for @aLoginKeyLetsYouSignInToOsmiumWithoutAPasswordOr.
  ///
  /// In en, this message translates to:
  /// **'A login key lets you sign in to Osmium without a password or two-step verification.'**
  String get aLoginKeyLetsYouSignInToOsmiumWithoutAPasswordOr;

  /// No description provided for @noLoginKeysYet.
  ///
  /// In en, this message translates to:
  /// **'No login keys yet'**
  String get noLoginKeysYet;

  /// No description provided for @newKey.
  ///
  /// In en, this message translates to:
  /// **'New key'**
  String get newKey;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @createLoginKey.
  ///
  /// In en, this message translates to:
  /// **'Create login key'**
  String get createLoginKey;

  /// No description provided for @keyNameOptional.
  ///
  /// In en, this message translates to:
  /// **'Key name (optional)'**
  String get keyNameOptional;

  /// No description provided for @creating.
  ///
  /// In en, this message translates to:
  /// **'Creating…'**
  String get creating;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @loginKeyCreated.
  ///
  /// In en, this message translates to:
  /// **'Login key created'**
  String get loginKeyCreated;

  /// No description provided for @thisKeyIsShownOnlyOnceCopyAndStoreItSomewhereSaf.
  ///
  /// In en, this message translates to:
  /// **'This key is shown only once. Copy and store it somewhere safe before closing.'**
  String get thisKeyIsShownOnlyOnceCopyAndStoreItSomewhereSaf;

  /// No description provided for @copyKey.
  ///
  /// In en, this message translates to:
  /// **'Copy key'**
  String get copyKey;

  /// No description provided for @iVeSavedIt.
  ///
  /// In en, this message translates to:
  /// **'I\'ve saved it'**
  String get iVeSavedIt;

  /// No description provided for @manageRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Manage recovery email'**
  String get manageRecoveryEmail;

  /// No description provided for @addRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Add recovery email'**
  String get addRecoveryEmail;

  /// No description provided for @change.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get change;

  /// No description provided for @newRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'New recovery email'**
  String get newRecoveryEmail;

  /// No description provided for @remove2.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove2;

  /// No description provided for @osmiumUser.
  ///
  /// In en, this message translates to:
  /// **'Osmium user'**
  String get osmiumUser;

  /// No description provided for @noEmailBound.
  ///
  /// In en, this message translates to:
  /// **'No email bound'**
  String get noEmailBound;

  /// No description provided for @incomplete.
  ///
  /// In en, this message translates to:
  /// **'Incomplete'**
  String get incomplete;

  /// No description provided for @locked.
  ///
  /// In en, this message translates to:
  /// **'Locked'**
  String get locked;

  /// No description provided for @forYourAccountSSecurityBindAnEmailAndSetASignInP.
  ///
  /// In en, this message translates to:
  /// **'For your account\'s security, bind an email and set a sign-in password first. Remote power and profile edits unlock right after.'**
  String get forYourAccountSSecurityBindAnEmailAndSetASignInP;

  /// No description provided for @forYourAccountSSecuritySetASignInPasswordFirstRe.
  ///
  /// In en, this message translates to:
  /// **'For your account\'s security, set a sign-in password first. Remote power and profile edits unlock right after.'**
  String get forYourAccountSSecuritySetASignInPasswordFirstRe;

  /// No description provided for @changeAvatar.
  ///
  /// In en, this message translates to:
  /// **'Change avatar'**
  String get changeAvatar;

  String get avatarTitle;

  String get downloadAvatar;

  String get avatarSaved;

  String get avatarSaveFailed;

  String get removeAvatarConfirm;

  String get noAvatar;

  String get avatarProfileRequired;

  /// No description provided for @passwordRequired.
  ///
  /// In en, this message translates to:
  /// **'Password required'**
  String get passwordRequired;

  /// No description provided for @completeYourAccount.
  ///
  /// In en, this message translates to:
  /// **'Complete your account'**
  String get completeYourAccount;

  /// No description provided for @removeAvatar.
  ///
  /// In en, this message translates to:
  /// **'Remove avatar'**
  String get removeAvatar;

  /// No description provided for @notSet.
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get notSet;

  /// No description provided for @bindAnEmailFirst.
  ///
  /// In en, this message translates to:
  /// **'Bind an email first'**
  String get bindAnEmailFirst;

  /// No description provided for @linkedPlatforms.
  ///
  /// In en, this message translates to:
  /// **'Linked platforms'**
  String get linkedPlatforms;

  /// No description provided for @tapToRetry.
  ///
  /// In en, this message translates to:
  /// **'Tap to retry'**
  String get tapToRetry;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading…'**
  String get loading;

  /// No description provided for @googleAccount.
  ///
  /// In en, this message translates to:
  /// **'Google account'**
  String get googleAccount;

  /// No description provided for @qqAccount.
  ///
  /// In en, this message translates to:
  /// **'QQ account'**
  String get qqAccount;

  /// No description provided for @wechatAccount.
  ///
  /// In en, this message translates to:
  /// **'WeChat account'**
  String get wechatAccount;

  /// No description provided for @linked.
  ///
  /// In en, this message translates to:
  /// **'Linked'**
  String get linked;

  /// No description provided for @link.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get link;

  /// No description provided for @newVersionAvailable.
  ///
  /// In en, this message translates to:
  /// **'New version {version} available'**
  String newVersionAvailable(Object version);

  /// No description provided for @linkedProviderAccount.
  ///
  /// In en, this message translates to:
  /// **'Linked your {provider} account. You can now sign in with {provider}.'**
  String linkedProviderAccount(Object provider);

  /// No description provided for @unlinkedProviderAccount.
  ///
  /// In en, this message translates to:
  /// **'Unlinked your {provider} account'**
  String unlinkedProviderAccount(Object provider);

  /// No description provided for @currentEmailValue.
  ///
  /// In en, this message translates to:
  /// **'Current email: {email}'**
  String currentEmailValue(Object email);

  /// No description provided for @linkProviderAccount.
  ///
  /// In en, this message translates to:
  /// **'Link {provider} account'**
  String linkProviderAccount(Object provider);

  /// No description provided for @completeProviderLinkInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Complete the {provider} account authorization in the browser you opened'**
  String completeProviderLinkInBrowser(Object provider);

  /// No description provided for @confirmUnlinkProvider.
  ///
  /// In en, this message translates to:
  /// **'Unlink your {provider} account? You won\'t be able to sign in to this account with {provider} afterwards.'**
  String confirmUnlinkProvider(Object provider);

  /// No description provided for @lastUsedSuffix.
  ///
  /// In en, this message translates to:
  /// **' | Last used {time}'**
  String lastUsedSuffix(Object time);

  /// No description provided for @currentRecoveryEmailValue.
  ///
  /// In en, this message translates to:
  /// **'Current recovery email: {email}'**
  String currentRecoveryEmailValue(Object email);

  /// No description provided for @serverAddressHint.
  ///
  /// In en, this message translates to:
  String serverAddressHint(Object url);

  /// No description provided for @auto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get auto;

  /// No description provided for @audioTransfer2.
  ///
  /// In en, this message translates to:
  /// **'Audio & transfer'**
  String get audioTransfer2;

  /// No description provided for @durationHoursMinutes.
  ///
  /// In en, this message translates to:
  /// **'{hours} h {minutes} min'**
  String durationHoursMinutes(Object hours, Object minutes);

  /// No description provided for @durationHours.
  ///
  /// In en, this message translates to:
  /// **'{hours} h'**
  String durationHours(Object hours);

  /// No description provided for @durationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String durationMinutes(Object minutes);

  /// No description provided for @durationSeconds.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s'**
  String durationSeconds(Object seconds);

  String nameChangeCooldownWait(Object wait);

  String avatarChangeCooldownWait(Object wait);

  /// No description provided for @emailChangeCooldownWait.
  ///
  /// In en, this message translates to:
  /// **'Email can be changed once every 24 hours. Try again in {wait}.'**
  String emailChangeCooldownWait(Object wait);

  /// No description provided for @recoveryEmailCooldownWait.
  ///
  /// In en, this message translates to:
  /// **'Recovery email can only be changed once every 24 hours. Try again in {wait}.'**
  String recoveryEmailCooldownWait(Object wait);

  /// No description provided for @passwordResetCooldownWait.
  ///
  /// In en, this message translates to:
  /// **'Password can be reset once every 24 hours. Try again in {wait}.'**
  String passwordResetCooldownWait(Object wait);

  /// No description provided for @networkError.
  ///
  /// In en, this message translates to:
  /// **'Network error: {error}'**
  String networkError(Object error);

  /// No description provided for @requestFailedWithStatus.
  ///
  /// In en, this message translates to:
  /// **'Request failed ({status})'**
  String requestFailedWithStatus(Object status);

  /// No description provided for @remotePowerFailedWithStatus.
  ///
  /// In en, this message translates to:
  /// **'Remote power action failed ({status})'**
  String remotePowerFailedWithStatus(Object status);

  /// No description provided for @dailySignUpLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Daily sign-up limit reached'**
  String get dailySignUpLimitReached;

  String get displayNameChangeCooldown;

  String get avatarChangeCooldown;

  /// No description provided for @emailCanBeChangedOnceEvery24HoursTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Email can be changed once every 24 hours. Try again later.'**
  String get emailCanBeChangedOnceEvery24HoursTryAgainLater;

  /// No description provided for @recoveryEmailCanBeChangedOnlyOnceEvery24Hours.
  ///
  /// In en, this message translates to:
  /// **'Recovery email can be changed only once every 24 hours.'**
  String get recoveryEmailCanBeChangedOnlyOnceEvery24Hours;

  /// No description provided for @passwordCanBeResetOnceEvery24HoursTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Password can be reset once every 24 hours. Try again later.'**
  String get passwordCanBeResetOnceEvery24HoursTryAgainLater;

  /// No description provided for @enterAValidEmailAddress2.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get enterAValidEmailAddress2;

  /// No description provided for @theEmailAddressesDonTMatch.
  ///
  /// In en, this message translates to:
  /// **'The email addresses don\'t match'**
  String get theEmailAddressesDonTMatch;

  /// No description provided for @noRecoveryEmailSet.
  ///
  /// In en, this message translates to:
  /// **'No recovery email set'**
  String get noRecoveryEmailSet;

  /// No description provided for @thisEmailIsAlreadyInUse.
  ///
  /// In en, this message translates to:
  /// **'This email is already in use'**
  String get thisEmailIsAlreadyInUse;

  /// No description provided for @theRecoveryEmailCanTBeTheSameAsThePrimaryEmail.
  ///
  /// In en, this message translates to:
  /// **'The recovery email can\'t be the same as the primary email'**
  String get theRecoveryEmailCanTBeTheSameAsThePrimaryEmail;

  /// No description provided for @tooManyIncorrectEmailAttemptsTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Too many incorrect email attempts. Try again later.'**
  String get tooManyIncorrectEmailAttemptsTryAgainLater;

  /// No description provided for @thePasswordCanTMatchYourUsernameOrEmail.
  ///
  /// In en, this message translates to:
  /// **'The password can\'t match your username or email'**
  String get thePasswordCanTMatchYourUsernameOrEmail;

  /// No description provided for @enterAValidDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid display name'**
  String get enterAValidDisplayName;

  /// No description provided for @theAvatarImageIsInvalidOrTooLarge.
  ///
  /// In en, this message translates to:
  /// **'The avatar image is invalid or too large'**
  String get theAvatarImageIsInvalidOrTooLarge;

  /// No description provided for @incorrectEmailOrPassword.
  ///
  /// In en, this message translates to:
  /// **'Incorrect email or password'**
  String get incorrectEmailOrPassword;

  /// No description provided for @thisEmailIsAlreadyRegistered.
  ///
  /// In en, this message translates to:
  /// **'This email is already registered'**
  String get thisEmailIsAlreadyRegistered;

  /// No description provided for @noAccountFoundForThisEmail.
  ///
  /// In en, this message translates to:
  /// **'No account found for this email'**
  String get noAccountFoundForThisEmail;

  /// No description provided for @theAccountIsLockedUnlockItFirst.
  ///
  /// In en, this message translates to:
  /// **'The account is locked. Unlock it first.'**
  String get theAccountIsLockedUnlockItFirst;

  /// No description provided for @theCodeExpiredRequestANewOne.
  ///
  /// In en, this message translates to:
  /// **'The code expired. Request a new one.'**
  String get theCodeExpiredRequestANewOne;

  /// No description provided for @incorrectCode.
  ///
  /// In en, this message translates to:
  /// **'Incorrect code'**
  String get incorrectCode;

  /// No description provided for @tooManyIncorrectCodesRequestANewOne.
  ///
  /// In en, this message translates to:
  /// **'Too many incorrect codes. Request a new one.'**
  String get tooManyIncorrectCodesRequestANewOne;

  /// No description provided for @codesAreBeingRequestedTooOftenTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Codes are being requested too often. Try again later.'**
  String get codesAreBeingRequestedTooOftenTryAgainLater;

  /// No description provided for @thisServerHasnTConfiguredEmailDeliveryYet.
  ///
  /// In en, this message translates to:
  /// **'This server hasn\'t configured email delivery yet'**
  String get thisServerHasnTConfiguredEmailDeliveryYet;

  /// No description provided for @couldnTSendTheCodeEmailTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send the code email. Try again later.'**
  String get couldnTSendTheCodeEmailTryAgainLater;

  /// No description provided for @theMailServerTimedOutTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'The mail server timed out. Try again later.'**
  String get theMailServerTimedOutTryAgainLater;

  /// No description provided for @tooManyRequestsTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Too many requests. Try again later.'**
  String get tooManyRequestsTryAgainLater;

  /// No description provided for @theServiceIsTemporarilyUnavailableTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'The service is temporarily unavailable. Try again later.'**
  String get theServiceIsTemporarilyUnavailableTryAgainLater;

  /// No description provided for @bindAnEmailAndSetASignInPasswordBeforeDoingThis.
  ///
  /// In en, this message translates to:
  /// **'Bind an email and set a sign-in password before doing this'**
  String get bindAnEmailAndSetASignInPasswordBeforeDoingThis;

  /// No description provided for @thisAccountAlreadyHasASignInPassword.
  ///
  /// In en, this message translates to:
  /// **'This account already has a sign-in password'**
  String get thisAccountAlreadyHasASignInPassword;

  /// No description provided for @thisAccountIsAlreadyLinkedToAnotherOsmiumAccount.
  ///
  /// In en, this message translates to:
  /// **'This account is already linked to another Osmium account'**
  String get thisAccountIsAlreadyLinkedToAnotherOsmiumAccount;

  /// No description provided for @thisAccountIsAlreadyLinkedToThatPlatform.
  ///
  /// In en, this message translates to:
  /// **'This account is already linked to that platform'**
  String get thisAccountIsAlreadyLinkedToThatPlatform;

  /// No description provided for @thisSignInMethodIsnTSupported.
  ///
  /// In en, this message translates to:
  /// **'This sign-in method isn\'t supported'**
  String get thisSignInMethodIsnTSupported;

  /// No description provided for @signInAuthorizationTimedOutPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Sign-in authorization timed out. Please try again.'**
  String get signInAuthorizationTimedOutPleaseTryAgain;

  /// No description provided for @thisSignInMethodIsnTAvailableYetTryAgainLaterOrS.
  ///
  /// In en, this message translates to:
  /// **'This sign-in method isn\'t available yet. Try again later or sign in with email.'**
  String get thisSignInMethodIsnTAvailableYetTryAgainLaterOrS;

  /// No description provided for @youVeReachedTheLoginKeyLimit10.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached the login key limit (10)'**
  String get youVeReachedTheLoginKeyLimit10;

  /// No description provided for @thisAppVersionIsNoLongerSupportedUpdateToTheLate.
  ///
  /// In en, this message translates to:
  /// **'This app version is no longer supported. Update to the latest version.'**
  String get thisAppVersionIsNoLongerSupportedUpdateToTheLate;

  /// No description provided for @deviceIdConflictPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Device ID conflict. Please try again.'**
  String get deviceIdConflictPleaseTryAgain;

  /// No description provided for @yourSessionExpiredPleaseSignInAgain.
  ///
  /// In en, this message translates to:
  /// **'Your session expired. Please sign in again.'**
  String get yourSessionExpiredPleaseSignInAgain;

  /// No description provided for @verificationFailed.
  ///
  /// In en, this message translates to:
  /// **'Verification failed'**
  String get verificationFailed;

  /// No description provided for @canTReachTheAccountServiceCheckYourNetworkAndTry.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the account service. Check your network and try again.'**
  String get canTReachTheAccountServiceCheckYourNetworkAndTry;

  /// No description provided for @authorizationWasnTCompletedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Authorization wasn\'t completed. Please try again.'**
  String get authorizationWasnTCompletedPleaseTryAgain;

  /// No description provided for @notSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Not signed in'**
  String get notSignedIn;

  /// No description provided for @couldnTLoadLinkedPlatformAccounts.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load linked platform accounts'**
  String get couldnTLoadLinkedPlatformAccounts;

  /// No description provided for @couldnTUnlinkPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t unlink. Please try again.'**
  String get couldnTUnlinkPleaseTryAgain;

  /// No description provided for @yourSignInCredentialsExpired.
  ///
  /// In en, this message translates to:
  /// **'Your sign-in credentials expired'**
  String get yourSignInCredentialsExpired;

  /// No description provided for @theQrCodeExpiredRefreshItOnThePcAndScanAgain.
  ///
  /// In en, this message translates to:
  /// **'The QR code expired. Refresh it on the PC and scan again.'**
  String get theQrCodeExpiredRefreshItOnThePcAndScanAgain;

  /// No description provided for @theSignInQrCodeDoesnTExistOrHasExpired.
  ///
  /// In en, this message translates to:
  /// **'The sign-in QR code doesn\'t exist or has expired'**
  String get theSignInQrCodeDoesnTExistOrHasExpired;

  /// No description provided for @qrCodeSignatureCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'QR code signature check failed'**
  String get qrCodeSignatureCheckFailed;

  /// No description provided for @theQrCodeChangedPleaseScanAgain.
  ///
  /// In en, this message translates to:
  /// **'The QR code changed. Please scan again.'**
  String get theQrCodeChangedPleaseScanAgain;

  /// No description provided for @checkTheSignInDetailsBeforeConfirming.
  ///
  /// In en, this message translates to:
  /// **'Check the sign-in details before confirming'**
  String get checkTheSignInDetailsBeforeConfirming;

  /// No description provided for @thisSignInRequestWasCancelled.
  ///
  /// In en, this message translates to:
  /// **'This sign-in request was cancelled'**
  String get thisSignInRequestWasCancelled;

  /// No description provided for @theAccountIsLockedSoQrSignInCanTBeAuthorized.
  ///
  /// In en, this message translates to:
  /// **'The account is locked, so QR sign-in can\'t be authorized'**
  String get theAccountIsLockedSoQrSignInCanTBeAuthorized;

  /// No description provided for @tooManyAttemptsTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again later.'**
  String get tooManyAttemptsTryAgainLater;

  /// No description provided for @signInToYourOsmiumAccountFirst.
  ///
  /// In en, this message translates to:
  /// **'Sign in to your Osmium account first'**
  String get signInToYourOsmiumAccountFirst;

  /// No description provided for @theVerificationAddressHasAnUnexpectedDomainReque.
  ///
  /// In en, this message translates to:
  /// **'The verification address has an unexpected domain. Request denied.'**
  String get theVerificationAddressHasAnUnexpectedDomainReque;

  /// No description provided for @couldnTLoadTheAccount.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the account'**
  String get couldnTLoadTheAccount;

  /// No description provided for @couldnTUpdateTheProfile.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the profile'**
  String get couldnTUpdateTheProfile;

  /// No description provided for @couldnTFindTheAccount.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t find the account'**
  String get couldnTFindTheAccount;

  /// No description provided for @couldnTUpdateTheEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the email'**
  String get couldnTUpdateTheEmail;

  /// No description provided for @couldnTUpdateTheRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update the recovery email'**
  String get couldnTUpdateTheRecoveryEmail;

  /// No description provided for @couldnTRemoveTheRecoveryEmail.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the recovery email'**
  String get couldnTRemoveTheRecoveryEmail;

  /// No description provided for @couldnTLoadTheDeviceList.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the device list'**
  String get couldnTLoadTheDeviceList;

  /// No description provided for @couldnTLoadQuickLaunchApps.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load Quick Launch apps'**
  String get couldnTLoadQuickLaunchApps;

  /// No description provided for @remotePowerIsOffOnTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'Remote power is off on the target PC'**
  String get remotePowerIsOffOnTheTargetPc;

  /// No description provided for @theTargetDeviceDoesnTSupportRemotePowerYetOrItsM.
  ///
  /// In en, this message translates to:
  /// **'The target device doesn\'t support remote power yet, or its MAC address is unknown'**
  String get theTargetDeviceDoesnTSupportRemotePowerYetOrItsM;

  /// No description provided for @tooManyPowerActionsWaitAFewSecondsAndTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Too many power actions. Wait a few seconds and try again.'**
  String get tooManyPowerActionsWaitAFewSecondsAndTryAgain;

  /// No description provided for @theTargetPcIsOfflineSoItCanTBeShutDownOrRestarte.
  ///
  /// In en, this message translates to:
  /// **'The target PC is offline, so it can\'t be shut down or restarted'**
  String get theTargetPcIsOfflineSoItCanTBeShutDownOrRestarte;

  /// No description provided for @remotePowerCanTBeAppliedToThisDevice.
  ///
  /// In en, this message translates to:
  /// **'Remote power can\'t be applied to this device'**
  String get remotePowerCanTBeAppliedToThisDevice;

  /// No description provided for @theAccountIsLockedSoRemotePowerIsnTAvailable.
  ///
  /// In en, this message translates to:
  /// **'The account is locked, so remote power isn\'t available'**
  String get theAccountIsLockedSoRemotePowerIsnTAvailable;

  /// No description provided for @toProtectYourDevicesBindAnEmailAndSetASignInPass2.
  ///
  /// In en, this message translates to:
  /// **'To protect your devices, bind an email and set a sign-in password under Me first. Remote power is available right after.'**
  String get toProtectYourDevicesBindAnEmailAndSetASignInPass2;

  /// No description provided for @onlyDevicesSignedInToTheSameAccountCanControlThe.
  ///
  /// In en, this message translates to:
  /// **'Only devices signed in to the same account can control the target PC'**
  String get onlyDevicesSignedInToTheSameAccountCanControlThe;

  /// No description provided for @yourSessionIsInvalidOrYouCanTControlThisDevice.
  ///
  /// In en, this message translates to:
  /// **'Your session is invalid or you can\'t control this device'**
  String get yourSessionIsInvalidOrYouCanTControlThisDevice;

  /// No description provided for @signInToTheSameAccountBeforeUsingRemotePower.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account before using remote power'**
  String get signInToTheSameAccountBeforeUsingRemotePower;

  /// No description provided for @missingSignInCredentialsPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Missing sign-in credentials. Please try again.'**
  String get missingSignInCredentialsPleaseTryAgain;

  /// No description provided for @onlySignedInAccountsInGoodStandingCanStartARemot.
  ///
  /// In en, this message translates to:
  /// **'Only signed-in accounts in good standing can start a remote session; the host doesn\'t need to sign in'**
  String get onlySignedInAccountsInGoodStandingCanStartARemot;

  /// No description provided for @youVeReachedTheDailyRemoteSessionSecurityThresho.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached the daily remote-session security threshold. Complete the human verification first.'**
  String get youVeReachedTheDailyRemoteSessionSecurityThresho;

  /// No description provided for @thisAccountIsLockedUnlockItFirst.
  ///
  /// In en, this message translates to:
  /// **'This account is locked. Unlock it first.'**
  String get thisAccountIsLockedUnlockItFirst;

  /// No description provided for @theHostAccountBlockedYouSoYouCanTStartARemoteSes.
  ///
  /// In en, this message translates to:
  /// **'The host account blocked you, so you can\'t start a remote session'**
  String get theHostAccountBlockedYouSoYouCanTStartARemoteSes;

  /// No description provided for @theTargetDeviceIsOffline.
  ///
  /// In en, this message translates to:
  /// **'The target device is offline'**
  String get theTargetDeviceIsOffline;

  /// No description provided for @remoteControlIsDisabledOnTheTargetDevice.
  ///
  /// In en, this message translates to:
  /// **'Remote control is disabled on the target device'**
  String get remoteControlIsDisabledOnTheTargetDevice;

  /// No description provided for @incompatibleRemoteVersions.
  ///
  /// In en, this message translates to:
  /// **'The two devices use incompatible Osmium versions. Update Osmium on both devices and try again.'**
  String get incompatibleRemoteVersions;

  /// No description provided for @youCanTConnectToThisDeviceItself.
  ///
  /// In en, this message translates to:
  /// **'You can\'t connect to this device itself'**
  String get youCanTConnectToThisDeviceItself;

  /// No description provided for @encryptionSettingsDonTMatchTheHostAndTheControll.
  ///
  /// In en, this message translates to:
  /// **'Encryption settings don\'t match: the host and the controller must both enable or disable it'**
  String get encryptionSettingsDonTMatchTheHostAndTheControll;

  /// No description provided for @incorrectAccessCodeTheHostDeclinedTheConnection.
  ///
  /// In en, this message translates to:
  /// **'Incorrect access code; the host declined the connection'**
  String get incorrectAccessCodeTheHostDeclinedTheConnection;

  /// No description provided for @anotherDeviceIsAlreadyControllingTheTarget.
  ///
  /// In en, this message translates to:
  /// **'Another device is already controlling the target'**
  String get anotherDeviceIsAlreadyControllingTheTarget;

  /// No description provided for @theOtherSideDeclinedThisConnection.
  ///
  /// In en, this message translates to:
  /// **'The other side declined this connection'**
  String get theOtherSideDeclinedThisConnection;

  /// No description provided for @thePcDoesnTHaveTheVirtualExtendedDisplayDriverYe.
  ///
  /// In en, this message translates to:
  /// **'The PC doesn\'t have the virtual extended display driver yet. Install it and try again.'**
  String get thePcDoesnTHaveTheVirtualExtendedDisplayDriverYe;

  /// No description provided for @thePcCouldnTCreateTheVirtualExtendedDisplayPleas.
  ///
  /// In en, this message translates to:
  /// **'The PC couldn\'t create the virtual extended display. Please try again.'**
  String get thePcCouldnTCreateTheVirtualExtendedDisplayPleas;

  /// No description provided for @wirelessExtendedDisplayOnlyWorksBetweenDevicesOn.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display only works between devices on the same account'**
  String get wirelessExtendedDisplayOnlyWorksBetweenDevicesOn;

  /// No description provided for @theTargetDeviceDoesnTSupportWirelessExtendedDisp.
  ///
  /// In en, this message translates to:
  /// **'The target device doesn\'t support wireless extended display (Windows PCs only)'**
  String get theTargetDeviceDoesnTSupportWirelessExtendedDisp;

  /// No description provided for @thePcCouldnTStartExtendedScreenStreaming.
  ///
  /// In en, this message translates to:
  /// **'The PC couldn\'t start extended-screen streaming'**
  String get thePcCouldnTStartExtendedScreenStreaming;

  /// No description provided for @theHostDeclinedTheConnection.
  ///
  /// In en, this message translates to:
  /// **'The host declined the connection'**
  String get theHostDeclinedTheConnection;

  /// No description provided for @failedToLoadTheNativeEngineLibraryOnlyAndroidDev.
  ///
  /// In en, this message translates to:
  /// **'Failed to load the native engine library; only Android devices are supported'**
  String get failedToLoadTheNativeEngineLibraryOnlyAndroidDev;

  /// No description provided for @notConnectedToSignalingCheckYourNetworkAndTryAga.
  ///
  /// In en, this message translates to:
  /// **'Not connected to signaling. Check your network and try again.'**
  String get notConnectedToSignalingCheckYourNetworkAndTryAga;

  /// No description provided for @contactingTheHost.
  ///
  /// In en, this message translates to:
  /// **'Contacting the host'**
  String get contactingTheHost;

  /// No description provided for @keyGenerationFailed.
  ///
  /// In en, this message translates to:
  /// **'Key generation failed'**
  String get keyGenerationFailed;

  /// No description provided for @signalingDisconnectedPleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Signaling disconnected. Please try again.'**
  String get signalingDisconnectedPleaseTryAgain;

  /// No description provided for @connectionTimedOutMakeSureTheTargetDeviceIsOnlin.
  ///
  /// In en, this message translates to:
  /// **'Connection timed out. Make sure the target device is online.'**
  String get connectionTimedOutMakeSureTheTargetDeviceIsOnlin;

  /// No description provided for @encryptionMismatchTheHostAndControllerMustBothEn.
  ///
  /// In en, this message translates to:
  /// **'Encryption mismatch: the host and controller must both enable or disable encryption'**
  String get encryptionMismatchTheHostAndControllerMustBothEn;

  /// No description provided for @verifyingTheSecurityKey.
  ///
  /// In en, this message translates to:
  /// **'Verifying the security key'**
  String get verifyingTheSecurityKey;

  /// No description provided for @invalidAccessCode.
  ///
  /// In en, this message translates to:
  /// **'Invalid access code'**
  String get invalidAccessCode;

  /// No description provided for @keyNegotiationFailed.
  ///
  /// In en, this message translates to:
  /// **'Key negotiation failed'**
  String get keyNegotiationFailed;

  /// No description provided for @probingForADirectConnection.
  ///
  /// In en, this message translates to:
  /// **'Probing for a direct connection'**
  String get probingForADirectConnection;

  /// No description provided for @failedToInitializeTheTransport.
  ///
  /// In en, this message translates to:
  /// **'Failed to initialize the transport'**
  String get failedToInitializeTheTransport;

  /// No description provided for @establishingADirectConnection.
  ///
  /// In en, this message translates to:
  /// **'Establishing a direct connection'**
  String get establishingADirectConnection;

  /// No description provided for @connectingToTheCloudRelay.
  ///
  /// In en, this message translates to:
  /// **'Connecting to the cloud relay'**
  String get connectingToTheCloudRelay;

  /// No description provided for @connectionTimedOutBackToAutoMode.
  ///
  /// In en, this message translates to:
  /// **'Connection timed out; back to auto mode'**
  String get connectionTimedOutBackToAutoMode;

  /// No description provided for @cloudRelayConnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Cloud relay connection failed'**
  String get cloudRelayConnectionFailed;

  /// No description provided for @bothDirectAndRelayConnectionsFailed.
  ///
  /// In en, this message translates to:
  /// **'Both direct and relay connections failed'**
  String get bothDirectAndRelayConnectionsFailed;

  /// No description provided for @startingHardwareLowLatencyDecoding.
  ///
  /// In en, this message translates to:
  /// **'Starting hardware low-latency decoding'**
  String get startingHardwareLowLatencyDecoding;

  /// No description provided for @streamAuthenticationFailed.
  ///
  /// In en, this message translates to:
  /// **'Stream authentication failed'**
  String get streamAuthenticationFailed;

  /// No description provided for @failedToInitializeTheVideoCanvas.
  ///
  /// In en, this message translates to:
  /// **'Failed to initialize the video canvas'**
  String get failedToInitializeTheVideoCanvas;

  /// No description provided for @failedToStartTheDecoder.
  ///
  /// In en, this message translates to:
  /// **'Failed to start the decoder'**
  String get failedToStartTheDecoder;

  /// No description provided for @wirelessExtendedDisplayConnected.
  ///
  /// In en, this message translates to:
  /// **'Wireless extended display connected'**
  String get wirelessExtendedDisplayConnected;

  /// No description provided for @connected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connected;

  /// No description provided for @refreshingSignInState.
  ///
  /// In en, this message translates to:
  /// **'Refreshing sign-in state'**
  String get refreshingSignInState;

  /// No description provided for @securityCheckCancelled.
  ///
  /// In en, this message translates to:
  /// **'Security check cancelled'**
  String get securityCheckCancelled;

  /// No description provided for @theHostCouldnTToggleMutePleaseTryAgain.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t toggle mute. Please try again.'**
  String get theHostCouldnTToggleMutePleaseTryAgain;

  /// No description provided for @theHostCouldnTAttachTheVirtualAudioDevicePleaseT.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t attach the virtual audio device. Please try again.'**
  String get theHostCouldnTAttachTheVirtualAudioDevicePleaseT;

  /// No description provided for @theHostSVirtualAudioDriverIsnTReadySoItCanTBeEna.
  ///
  /// In en, this message translates to:
  /// **'The host\'s virtual audio driver isn\'t ready, so it can\'t be enabled'**
  String get theHostSVirtualAudioDriverIsnTReadySoItCanTBeEna;

  /// No description provided for @theHostEndedTheSession.
  ///
  /// In en, this message translates to:
  /// **'The host ended the session'**
  String get theHostEndedTheSession;

  /// No description provided for @theHostCouldnTStartScreenCapture.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t start screen capture'**
  String get theHostCouldnTStartScreenCapture;

  /// No description provided for @hardwareEncodingIsnTAvailableOnTheHostSwitchToAu.
  ///
  /// In en, this message translates to:
  /// **'Hardware encoding isn\'t available on the host. Switch to auto or check the GPU driver.'**
  String get hardwareEncodingIsnTAvailableOnTheHostSwitchToAu;

  /// No description provided for @theHostDoesnTSupportThisEncodingConfiguration.
  ///
  /// In en, this message translates to:
  /// **'The host doesn\'t support this encoding configuration'**
  String get theHostDoesnTSupportThisEncodingConfiguration;

  /// No description provided for @theHostSVideoEncoderFailedToStart.
  ///
  /// In en, this message translates to:
  /// **'The host\'s video encoder failed to start'**
  String get theHostSVideoEncoderFailedToStart;

  /// No description provided for @grantMicrophoneAccess.
  ///
  /// In en, this message translates to:
  /// **'Grant microphone access'**
  String get grantMicrophoneAccess;

  /// No description provided for @canTStartTheMicrophone.
  ///
  /// In en, this message translates to:
  /// **'Can\'t start the microphone'**
  String get canTStartTheMicrophone;

  /// No description provided for @connectAnExternalMouseThatSupportsCapture.
  ///
  /// In en, this message translates to:
  /// **'Connect an external mouse that supports capture'**
  String get connectAnExternalMouseThatSupportsCapture;

  /// No description provided for @clipboardIsEmpty.
  ///
  /// In en, this message translates to:
  /// **'Clipboard is empty'**
  String get clipboardIsEmpty;

  /// No description provided for @theRemoteSessionEnded.
  ///
  /// In en, this message translates to:
  /// **'The remote session ended.'**
  String get theRemoteSessionEnded;

  /// No description provided for @thatFolderDoesnTExistOnTheTargetPcCheckThePath.
  ///
  /// In en, this message translates to:
  /// **'That folder doesn\'t exist on the target PC. Check the path.'**
  String get thatFolderDoesnTExistOnTheTargetPcCheckThePath;

  /// No description provided for @noRunnableExecutableFoundInTheTargetFolder.
  ///
  /// In en, this message translates to:
  /// **'No runnable executable found in the target folder'**
  String get noRunnableExecutableFoundInTheTargetFolder;

  /// No description provided for @theAppExitedBeforeAWindowAppeared.
  ///
  /// In en, this message translates to:
  /// **'The app exited before a window appeared'**
  String get theAppExitedBeforeAWindowAppeared;

  /// No description provided for @timedOutWaitingForTheAppWindowCheckTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'Timed out waiting for the app window. Check the target PC.'**
  String get timedOutWaitingForTheAppWindowCheckTheTargetPc;

  /// No description provided for @theTargetPcIsInAnotherRemoteSessionTryAgainLater.
  ///
  /// In en, this message translates to:
  /// **'The target PC is in another remote session. Try again later.'**
  String get theTargetPcIsInAnotherRemoteSessionTryAgainLater;

  /// No description provided for @noPermissionToAccessThatFolderOnTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'No permission to access that folder on the target PC'**
  String get noPermissionToAccessThatFolderOnTheTargetPc;

  /// No description provided for @theTargetPcIsOfflineSoTheAppCanTBeVerifiedAndLau.
  ///
  /// In en, this message translates to:
  /// **'The target PC is offline, so the app can\'t be verified and launched'**
  String get theTargetPcIsOfflineSoTheAppCanTBeVerifiedAndLau;

  /// No description provided for @theTargetDeviceIsnTOnTheSignedInAccount.
  ///
  /// In en, this message translates to:
  /// **'The target device isn\'t on the signed-in account'**
  String get theTargetDeviceIsnTOnTheSignedInAccount;

  /// No description provided for @quickLaunchIsDisabledOnTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'Quick Launch is disabled on the target PC'**
  String get quickLaunchIsDisabledOnTheTargetPc;

  /// No description provided for @remoteControlIsnTAllowedOnTheTargetPc.
  ///
  /// In en, this message translates to:
  /// **'Remote control isn\'t allowed on the target PC'**
  String get remoteControlIsnTAllowedOnTheTargetPc;

  /// No description provided for @youCanTStartARemoteSessionOnThisDevice.
  ///
  /// In en, this message translates to:
  /// **'You can\'t start a remote session on this device'**
  String get youCanTStartARemoteSessionOnThisDevice;

  /// No description provided for @signInToTheSameAccountBeforeUsingQuickLaunch.
  ///
  /// In en, this message translates to:
  /// **'Sign in to the same account before using Quick Launch'**
  String get signInToTheSameAccountBeforeUsingQuickLaunch;

  /// No description provided for @launchFailedCheckYourNetworkAndTheTargetPcThenTr.
  ///
  /// In en, this message translates to:
  /// **'Launch failed. Check your network and the target PC, then try again.'**
  String get launchFailedCheckYourNetworkAndTheTargetPcThenTr;

  /// No description provided for @notConnectedToSignalingYetTryAgainShortly.
  ///
  /// In en, this message translates to:
  /// **'Not connected to signaling yet. Try again shortly.'**
  String get notConnectedToSignalingYetTryAgainShortly;

  /// No description provided for @checksPassedLaunchingTheAppAndWaitingForItsWindo.
  ///
  /// In en, this message translates to:
  /// **'Checks passed. Launching the app and waiting for its window…'**
  String get checksPassedLaunchingTheAppAndWaitingForItsWindo;

  /// No description provided for @signalingIsnTAvailableTryAgainShortly.
  ///
  /// In en, this message translates to:
  /// **'Signaling isn\'t available. Try again shortly.'**
  String get signalingIsnTAvailableTryAgainShortly;

  /// No description provided for @theAppWindowIsReadyStartingRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'The app window is ready. Starting remote control…'**
  String get theAppWindowIsReadyStartingRemoteControl;

  /// No description provided for @remotePowerWorksOnlyOnComputersOnTheSameAccount.
  ///
  /// In en, this message translates to:
  /// **'Remote power works only on computers on the same account'**
  String get remotePowerWorksOnlyOnComputersOnTheSameAccount;

  /// No description provided for @remotePowerActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Remote power action failed'**
  String get remotePowerActionFailed;

  /// No description provided for @tooManyAttemptsWait.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again in {seconds} seconds.'**
  String tooManyAttemptsWait(Object seconds);

  /// No description provided for @directRetry.
  ///
  /// In en, this message translates to:
  /// **'Retrying the direct connection ({attempt}/{max})…'**
  String directRetry(Object attempt, Object max);

  /// No description provided for @relayQueue.
  ///
  /// In en, this message translates to:
  /// **'The relay is busy. You are #{position} in a queue of {total}.'**
  String relayQueue(Object position, Object total);

  /// No description provided for @backToAutoMode.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s until it falls back to auto mode…'**
  String backToAutoMode(Object seconds);

  /// No description provided for @connectionError.
  ///
  /// In en, this message translates to:
  /// **'Connection error: {error}'**
  String connectionError(Object error);

  /// No description provided for @savedFilesToOsmiumFolder.
  ///
  /// In en, this message translates to:
  /// **'Saved {count} files to OsmiumReceived in Files'**
  String savedFilesToOsmiumFolder(Object count);

  /// No description provided for @receivedFiles.
  ///
  /// In en, this message translates to:
  /// **'Received {count} files'**
  String receivedFiles(Object count);

  /// No description provided for @codecHardwareUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The host can\'t start {codec} hardware encoding. Switch codec or use auto.'**
  String codecHardwareUnavailable(Object codec);

  /// No description provided for @codecModeUnsupported.
  ///
  /// In en, this message translates to:
  /// **'The host doesn\'t support {codec} mode'**
  String codecModeUnsupported(Object codec);

  /// No description provided for @codecInitFailed.
  ///
  /// In en, this message translates to:
  /// **'The host\'s {codec} encoder failed to start'**
  String codecInitFailed(Object codec);

  /// No description provided for @switchingDisplay.
  ///
  /// In en, this message translates to:
  /// **'Switching to display {index}'**
  String switchingDisplay(Object index);

  /// No description provided for @connectionDeclinedWithCode.
  ///
  /// In en, this message translates to:
  /// **'Connection declined - {code}'**
  String connectionDeclinedWithCode(Object code);

  /// No description provided for @deviceAlreadyOnline.
  ///
  /// In en, this message translates to:
  /// **'{name} is already online; no wake needed.'**
  String deviceAlreadyOnline(Object name);

  /// No description provided for @wakeRelayed.
  ///
  /// In en, this message translates to:
  /// **'Sent a wake signal to {name} (over the local network and with help from {count} online device(s)). Please wait 15-60 seconds.'**
  String wakeRelayed(Object count, Object name);

  /// No description provided for @wakeLocal.
  ///
  /// In en, this message translates to:
  /// **'Sent a wake signal to {name} over the local network. If it isn\'t on the same Wi-Fi/LAN, an online PC on that network must help wake it.'**
  String wakeLocal(Object name);

  /// No description provided for @restartSent.
  ///
  /// In en, this message translates to:
  /// **'Sent a restart command to {name}; the target PC will restart in about {seconds} seconds.'**
  String restartSent(Object name, Object seconds);

  /// No description provided for @shutdownSent.
  ///
  /// In en, this message translates to:
  /// **'Sent a shutdown command to {name}; the target PC will shut down in about {seconds} seconds.'**
  String shutdownSent(Object name, Object seconds);

  /// No description provided for @enterAValidAddressAndPort.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid address and port.'**
  String get enterAValidAddressAndPort;

  /// No description provided for @thisRuleIsAlreadyInUse.
  ///
  /// In en, this message translates to:
  /// **'This rule is already in use.'**
  String get thisRuleIsAlreadyInUse;

  /// No description provided for @theRemoteSideDoesnTSupportPortMappingOrTheTransp.
  ///
  /// In en, this message translates to:
  /// **'The remote side doesn\'t support port mapping, or the transport channel is unavailable.'**
  String get theRemoteSideDoesnTSupportPortMappingOrTheTransp;

  /// No description provided for @theHostRejectedThisMapping.
  ///
  /// In en, this message translates to:
  /// **'The host rejected this mapping.'**
  String get theHostRejectedThisMapping;

  /// No description provided for @theHostCanTEnableThisMappingRightNow.
  ///
  /// In en, this message translates to:
  /// **'The host can\'t enable this mapping right now.'**
  String get theHostCanTEnableThisMappingRightNow;

  /// No description provided for @theLocalPortIsInUseOrCanTBeBound.
  ///
  /// In en, this message translates to:
  /// **'The local port is in use or can\'t be bound.'**
  String get theLocalPortIsInUseOrCanTBeBound;

  /// No description provided for @timedOutWaitingForTheHostToConfirm.
  ///
  /// In en, this message translates to:
  /// **'Timed out waiting for the host to confirm.'**
  String get timedOutWaitingForTheHostToConfirm;

  /// No description provided for @chat.
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get chat;

  /// No description provided for @radial.
  ///
  /// In en, this message translates to:
  /// **'Radial'**
  String get radial;

  /// No description provided for @mic.
  ///
  /// In en, this message translates to:
  /// **'Mic'**
  String get mic;

  /// No description provided for @menu.
  ///
  /// In en, this message translates to:
  /// **'Menu'**
  String get menu;

  /// No description provided for @thirdPerson.
  ///
  /// In en, this message translates to:
  /// **'Third person'**
  String get thirdPerson;

  /// No description provided for @crouch.
  ///
  /// In en, this message translates to:
  /// **'Crouch'**
  String get crouch;

  /// No description provided for @prone.
  ///
  /// In en, this message translates to:
  /// **'Prone'**
  String get prone;

  /// No description provided for @jump.
  ///
  /// In en, this message translates to:
  /// **'Jump'**
  String get jump;

  /// No description provided for @engineIsnTReady.
  ///
  /// In en, this message translates to:
  /// **'Engine isn\'t ready'**
  String get engineIsnTReady;

  /// No description provided for @theHostRefusedTheTransfer.
  ///
  /// In en, this message translates to:
  /// **'The host refused the transfer'**
  String get theHostRefusedTheTransfer;

  /// No description provided for @transferTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Transfer timed out'**
  String get transferTimedOut;

  /// No description provided for @fileTooLarge.
  ///
  /// In en, this message translates to:
  /// **'File is too large (max {maxMb} MB)'**
  String fileTooLarge(int maxMb);

  /// No description provided for @couldnTReadSelectedFile.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the selected file'**
  String get couldnTReadSelectedFile;

  /// No description provided for @hostDisabledFileTransfer.
  ///
  /// In en, this message translates to:
  /// **'File transfer is disabled on the host'**
  String get hostDisabledFileTransfer;

  /// No description provided for @receiverFailedToSaveFile.
  ///
  /// In en, this message translates to:
  /// **'The host couldn\'t save the file'**
  String get receiverFailedToSaveFile;

  /// No description provided for @grantStorageAccess.
  ///
  /// In en, this message translates to:
  /// **'Please grant file access permission'**
  String get grantStorageAccess;

  /// No description provided for @sessionEnded.
  ///
  /// In en, this message translates to:
  /// **'Session ended'**
  String get sessionEnded;

  /// No description provided for @portMappingSummary.
  ///
  /// In en, this message translates to:
  /// **'Local :{localPort} → {targetAddress}:{targetPort}'**
  String portMappingSummary(
    int localPort,
    String targetAddress,
    int targetPort,
  );

  /// No description provided for @touchLayoutLimit.
  ///
  /// In en, this message translates to:
  /// **'You can save up to {limit} layouts.'**
  String touchLayoutLimit(int limit);

  /// No description provided for @touchLayoutTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Each layout must fit within 16 KB.'**
  String get touchLayoutTooLarge;

  /// No description provided for @touchLayoutButtonLimit.
  ///
  /// In en, this message translates to:
  /// **'Each layout can have up to 100 controls.'**
  String get touchLayoutButtonLimit;

  /// No description provided for @touchLayoutsOffline.
  ///
  /// In en, this message translates to:
  /// **'Cloud layouts are unavailable. Saved layouts on this device can still be used.'**
  String get touchLayoutsOffline;

  /// No description provided for @touchLayoutsConflict.
  ///
  /// In en, this message translates to:
  /// **'Layouts were refreshed. Apply your changes again.'**
  String get touchLayoutsConflict;

  /// No description provided for @touchLayoutsSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t save the layout. Try again.'**
  String get touchLayoutsSaveFailed;

  /// No description provided for @touchLayoutsSync.
  ///
  /// In en, this message translates to:
  /// **'Refresh cloud layouts'**
  String get touchLayoutsSync;

  /// No description provided for @touchLayoutsOnDevice.
  ///
  /// In en, this message translates to:
  /// **'Import layouts from this device'**
  String get touchLayoutsOnDevice;

  /// No description provided for @touchLayoutsMy.
  ///
  /// In en, this message translates to:
  /// **'My layouts'**
  String get touchLayoutsMy;

  /// No description provided for @touchLayoutsBuiltIn.
  ///
  /// In en, this message translates to:
  /// **'Built-in layouts'**
  String get touchLayoutsBuiltIn;

  /// No description provided for @touchLayoutsSearch.
  ///
  /// In en, this message translates to:
  /// **'Search layouts'**
  String get touchLayoutsSearch;

  /// No description provided for @touchLayoutsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} / {limit} layouts'**
  String touchLayoutsCount(int count, int limit);

  /// No description provided for @touchLayoutsNone.
  ///
  /// In en, this message translates to:
  /// **'No matching layouts'**
  String get touchLayoutsNone;

  /// No description provided for @touchLayoutToggle.
  ///
  /// In en, this message translates to:
  /// **'Tap to toggle'**
  String get touchLayoutToggle;

  /// No description provided for @touchLayoutAimDrag.
  ///
  /// In en, this message translates to:
  /// **'Aim while holding'**
  String get touchLayoutAimDrag;

  String get touchButtonName;

  String get touchButtonReset;

  String get touchRenamePreset;

  String get touchButtonTextRejected;

  /// No description provided for @touchLayoutConfirmDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete this layout?'**
  String get touchLayoutConfirmDelete;

  /// No description provided for @touchLayoutSaved.
  ///
  /// In en, this message translates to:
  /// **'Layout saved.'**
  String get touchLayoutSaved;

  /// No description provided for @touchLayoutDeleted.
  ///
  /// In en, this message translates to:
  /// **'Layout deleted.'**
  String get touchLayoutDeleted;

  /// No description provided for @touchEditorBlank.
  ///
  /// In en, this message translates to:
  /// **'New blank layout'**
  String get touchEditorBlank;

  /// No description provided for @touchEditorCopyAndEdit.
  ///
  /// In en, this message translates to:
  /// **'Make a copy and edit'**
  String get touchEditorCopyAndEdit;

  /// No description provided for @touchEditorDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard unsaved edits?'**
  String get touchEditorDiscard;

  /// No description provided for @touchEditorDiscardAction.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get touchEditorDiscardAction;

  /// No description provided for @touchEditorNameLength.
  ///
  /// In en, this message translates to:
  /// **'Enter a name with 1 to {max} characters.'**
  String touchEditorNameLength(int max);

  /// No description provided for @touchToolbarMove.
  ///
  /// In en, this message translates to:
  /// **'Drag toolbar'**
  String get touchToolbarMove;

  /// No description provided for @touchToolbarExpand.
  ///
  /// In en, this message translates to:
  /// **'Expand toolbar'**
  String get touchToolbarExpand;

  /// No description provided for @touchToolbarCollapse.
  ///
  /// In en, this message translates to:
  /// **'Collapse toolbar'**
  String get touchToolbarCollapse;

  /// No description provided for @layoutExchangeTitle.
  ///
  /// In en, this message translates to:
  /// **'Key layouts'**
  String get layoutExchangeTitle;

  String get layoutExchangeDetails;

  String get layoutExchangePublisher;

  String get layoutExchangeComponents;

  String get layoutExchangeLike;

  String get layoutExchangeUnlike;

  String get layoutExchangeFavorite;

  String get layoutExchangeUnfavorite;

  String get layoutExchangeFavoritesOnly;

  String get layoutExchangeUpdate;

  String get layoutExchangeUpdated;

  String get layoutExchangeUpdateRejected;

  String get layoutExchangeTemplateEmpty;

  /// No description provided for @layoutExchangeInbox.
  ///
  /// In en, this message translates to:
  /// **'Inbox'**
  String get layoutExchangeInbox;

  /// No description provided for @layoutExchangeMarket.
  ///
  /// In en, this message translates to:
  /// **'Marketplace'**
  String get layoutExchangeMarket;

  /// No description provided for @layoutExchangeMine.
  ///
  /// In en, this message translates to:
  /// **'Submissions'**
  String get layoutExchangeMine;

  /// No description provided for @layoutExchangeShare.
  ///
  /// In en, this message translates to:
  /// **'Share by email'**
  String get layoutExchangeShare;

  /// No description provided for @layoutExchangePublish.
  ///
  /// In en, this message translates to:
  /// **'Publish to marketplace'**
  String get layoutExchangePublish;

  /// No description provided for @layoutExchangeRecipient.
  ///
  /// In en, this message translates to:
  /// **'Recipient’s account email'**
  String get layoutExchangeRecipient;

  /// No description provided for @layoutExchangeDescription.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get layoutExchangeDescription;

  /// No description provided for @layoutExchangeDescriptionLimit.
  ///
  /// In en, this message translates to:
  /// **'Enter up to 300 characters.'**
  String get layoutExchangeDescriptionLimit;

  /// No description provided for @layoutExchangeEmailInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address.'**
  String get layoutExchangeEmailInvalid;

  /// No description provided for @layoutExchangeIcon.
  ///
  /// In en, this message translates to:
  /// **'Choose an icon'**
  String get layoutExchangeIcon;

  /// No description provided for @layoutExchangeIconInvalid.
  ///
  /// In en, this message translates to:
  /// **'Select a JPG or PNG image under 8 MB.'**
  String get layoutExchangeIconInvalid;

  /// No description provided for @layoutExchangeRemoveIcon.
  ///
  /// In en, this message translates to:
  /// **'Remove icon'**
  String get layoutExchangeRemoveIcon;

  /// No description provided for @layoutExchangeAccept.
  ///
  /// In en, this message translates to:
  /// **'Accept layout'**
  String get layoutExchangeAccept;

  /// No description provided for @layoutExchangeAcceptPrompt.
  ///
  /// In en, this message translates to:
  /// **'Accept this layout and add it to your account?'**
  String get layoutExchangeAcceptPrompt;

  /// No description provided for @layoutExchangeAdd.
  ///
  /// In en, this message translates to:
  /// **'Add to my layouts'**
  String get layoutExchangeAdd;

  /// No description provided for @layoutExchangeImported.
  ///
  /// In en, this message translates to:
  /// **'Added to your layouts.'**
  String get layoutExchangeImported;

  /// No description provided for @layoutExchangePublished.
  ///
  /// In en, this message translates to:
  /// **'Published'**
  String get layoutExchangePublished;

  /// No description provided for @layoutExchangeRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected in review'**
  String get layoutExchangeRejected;

  /// No description provided for @layoutExchangeDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete listing'**
  String get layoutExchangeDelete;

  /// No description provided for @layoutExchangeDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this public submission?'**
  String get layoutExchangeDeleteConfirm;

  /// No description provided for @layoutExchangeDeleted.
  ///
  /// In en, this message translates to:
  /// **'Listing deleted.'**
  String get layoutExchangeDeleted;

  /// No description provided for @layoutExchangeShareSubmitted.
  ///
  /// In en, this message translates to:
  /// **'Share request submitted.'**
  String get layoutExchangeShareSubmitted;

  /// No description provided for @layoutExchangeShareLimit.
  ///
  /// In en, this message translates to:
  /// **'You have reached the daily limit of 1,000 shares.'**
  String get layoutExchangeShareLimit;

  /// No description provided for @layoutExchangeMarketLimit.
  ///
  /// In en, this message translates to:
  /// **'You have reached the daily limit of five marketplace submissions.'**
  String get layoutExchangeMarketLimit;

  /// No description provided for @layoutExchangeMore.
  ///
  /// In en, this message translates to:
  /// **'Next page'**
  String get layoutExchangeMore;

  /// No description provided for @layoutExchangePrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous page'**
  String get layoutExchangePrevious;

  /// No description provided for @layoutExchangeGame.
  ///
  /// In en, this message translates to:
  /// **'Official game name'**
  String get layoutExchangeGame;

  /// No description provided for @layoutExchangeGameRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the official name of the game.'**
  String get layoutExchangeGameRequired;

  /// No description provided for @layoutExchangeGameFilter.
  ///
  /// In en, this message translates to:
  /// **'Filter by game'**
  String get layoutExchangeGameFilter;

  /// No description provided for @layoutExchangeAllGames.
  ///
  /// In en, this message translates to:
  /// **'All games'**
  String get layoutExchangeAllGames;

  /// No description provided for @layoutExchangeSearch.
  ///
  /// In en, this message translates to:
  /// **'Search by name or ID'**
  String get layoutExchangeSearch;

  /// No description provided for @layoutExchangeIdentifier.
  ///
  /// In en, this message translates to:
  /// **'ID: {id}'**
  String layoutExchangeIdentifier(String id);

  /// No description provided for @layoutExchangeEngagement.
  ///
  /// In en, this message translates to:
  /// **'{uses} users - {shares} accepted shares'**
  String layoutExchangeEngagement(int uses, int shares);

  /// No description provided for @extendedDisplayResolution.
  ///
  /// In en, this message translates to:
  /// **'Extended display resolution'**
  String get extendedDisplayResolution;

  /// No description provided for @extendedDisplayCustomResolution.
  ///
  /// In en, this message translates to:
  /// **'Custom resolution'**
  String get extendedDisplayCustomResolution;

  /// No description provided for @extendedDisplayConfigureInvite.
  ///
  /// In en, this message translates to:
  /// **'{device} wants to use this phone as a Windows extended display.'**
  String extendedDisplayConfigureInvite(String device);

  /// No description provided for @extendedDisplayNativeResolution.
  ///
  /// In en, this message translates to:
  /// **'Phone resolution {width}×{height}'**
  String extendedDisplayNativeResolution(int width, int height);

  /// No description provided for @extendedDisplayInvalidResolution.
  ///
  /// In en, this message translates to:
  /// **'Enter even pixel values. Width 320–8192, height 320–4320.'**
  String get extendedDisplayInvalidResolution;

  /// No description provided for @extendedDisplayWidth.
  ///
  /// In en, this message translates to:
  /// **'Width (px)'**
  String get extendedDisplayWidth;

  /// No description provided for @extendedDisplayHeight.
  ///
  /// In en, this message translates to:
  /// **'Height (px)'**
  String get extendedDisplayHeight;

  /// No description provided for @extendedDisplayApplyAndReconnect.
  ///
  /// In en, this message translates to:
  /// **'Apply and reconnect'**
  String get extendedDisplayApplyAndReconnect;

  /// No description provided for @extendedDisplayChange.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get extendedDisplayChange;

  /// No description provided for @layoutWorkshopCloudQuota.
  ///
  /// In en, this message translates to:
  /// **'Cloud quota'**
  String get layoutWorkshopCloudQuota;

  /// No description provided for @layoutWorkshopCloudUsage.
  ///
  /// In en, this message translates to:
  /// **'{used}/{limit} used - {remaining} remaining'**
  String layoutWorkshopCloudUsage(int used, int limit, int remaining);

  /// No description provided for @layoutWorkshopQuotaSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in to see your cloud quota'**
  String get layoutWorkshopQuotaSignIn;

  /// No description provided for @layoutWorkshopQuotaLoading.
  ///
  /// In en, this message translates to:
  /// **'Checking cloud quota…'**
  String get layoutWorkshopQuotaLoading;

  /// No description provided for @layoutWorkshopQuotaUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Cloud quota unavailable'**
  String get layoutWorkshopQuotaUnavailable;

  /// No description provided for @layoutWorkshopBuiltIn.
  ///
  /// In en, this message translates to:
  /// **'Built-in layout'**
  String get layoutWorkshopBuiltIn;

  /// No description provided for @layoutWorkshopOnCloud.
  ///
  /// In en, this message translates to:
  /// **'Saved to cloud'**
  String get layoutWorkshopOnCloud;

  /// No description provided for @layoutWorkshopLocalOnly.
  ///
  /// In en, this message translates to:
  /// **'Local only'**
  String get layoutWorkshopLocalOnly;

  /// No description provided for @layoutWorkshopCloudStatusUnknown.
  ///
  /// In en, this message translates to:
  /// **'Cloud status unconfirmed'**
  String get layoutWorkshopCloudStatusUnknown;
  String get layoutWorkshopUploadToCloud;
  String get layoutWorkshopRemoveFromCloud;
  String get layoutWorkshopRemoveFromCloudHint;
  String get layoutWorkshopRemovedFromCloud;
  String get clipboardInlineLimit;
  String get clipboardInlineLimitDetails;
  String clipboardSettingRange(int maximum);
  String get clipboardSyncing;
  String get clipboardSynced;
  String get clipboardTooLargeToPaste;
  String get clipboardTransferFailed;
  String get clipboardHostDenied;
  String get clipboardTransferDisabled;
  String get themeColor;
  String get themeColorCustom;
  String get themeColorReset;
  String get themeColorHexHint;
  String get themeColorInvalidHex;
  String get themeColorPreview;
  String get themeColorTiffanyCream;
  String get themeColorMint;
  String get themeColorSkyBlue;
  String get themeColorIndigo;
  String get themeColorViolet;
  String get themeColorSakura;
  String get themeColorCoral;
  String get themeColorAmber;
  String get themeColorEmerald;
  String get themeColorSlate;
  String get cropAvatarTitle;
  String get cropAvatarHint;
  String get cropAvatarRotate;
  String get cropAvatarReset;
  String get cropAvatarCancel;
  String get cropAvatarConfirm;

  String get editDeviceAnnotations;

  String get deviceNote;

  String get deviceTagColor;

  String get deviceAnnotationsSaveFailed;

  String get deviceTagNone;

  String get deviceTagBlue;

  String get deviceTagGreen;

  String get deviceTagOrange;

  String get deviceTagRed;

  String get deviceTagPurple;

  String deviceNoteLimit(int limit);

  String get messageCenter;

  String get messageCenterUnread;

  String get messageCenterEmpty;

  String get messageCenterLoadFailed;

  String get messageCenterMore;

  String get avatarReviewPending;

  String get avatarReviewApproved;

  String get avatarReviewRejected;

  String get avatarReviewUnavailable;

  String get avatarReviewRejectedTitle;

  String get layoutIconPending;

  String get layoutIconUnavailable;

  String get layoutIconUpdateRejected;

  String get layoutIconRejectedTitle;

  String get layoutIconRejectedBody;

  String get avatarReviewRejectedBody;

  String get layoutShareMessageTitle;

  String layoutShareMessageBody(String name);

  String get layoutShareGuide;

  String get layoutShareAccepted;

  String get layoutShareSender;

  String get layoutShareMissingEmail;

  String get layoutShareDisclosure;

  String get messageCenterMarkAllRead;

  String get messageCenterDelete;

  String get messageCenterDeleteTitle;

  String get messageCenterDeleteBody;

  String get messageCenterDeleteFailed;

  String get messageCenterDeleteSignIn;

  String get appBackground;

  String get appBackgroundHint;

  String get appBackgroundFile;

  String get appBackgroundUrl;

  String get appBackgroundUrlHint;

  String get appBackgroundImportError;

  String get appBackgroundRemoveError;

  String get appBackgroundAccent;

  String get appBackgroundAccentHint;

  String get signInToSyncDevices;

  String get lanDevices;

  String get lanTab;

  String get lanScanSettings;

  String get lanLayout;

  String get lanTabLayout;

  String get lanHomeLayout;

  String get lanEmpty;

  String get offlineDevices;

  String get lanPairedTab;

  String get scanQrCode;

  String get scanFromAlbum;

  String get noQrCodeInImage;

  String get invalidQrCode;

  String get lanScanPair;

  String get lanScanHint;

  String get lanAlreadyPaired;

  String get lanPairSuccess;

  String get lanEntryHint;

  String get lanIntro;

  String get lanSearch;

  String get lanScanning;

  String get lanNearby;

  String get lanSaved;

  String get lanOffline;

  String get lanNoPeers;

  String get lanManual;

  String get lanAddress;

  String get lanPort;

  String get lanProbe;

  String get lanPair;

  String get lanVerify;

  String get lanVerifyHint;


  String get lanReject;

  String get lanForget;

  String get lanForgetHint;

  String get lanControl;

  String get lanUnavailable;

  String get lanInvalidAddress;

  String get lanIdentityMismatch;

  String get lanPairClosed;

  String get lanDenied;

  String get lanRevoked;

  String get lanBusy;

  String get lanPairingRateLimited;

  String get lanInvalidPairingCode;

  String get lanFull;

  String get lanStorage;

  String get lanMedia;

  String get lanTimeout;

  String get appBackgroundNeutral;

  String get vpnConnectionWarning;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
