import 'dart:io' show FileSystemException, Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/strings.dart';
import '../../state/app_controller.dart';
import '../widgets/osmium_dialogs.dart';

Future<bool> showFileDirectoryPicker(
  BuildContext context,
  AppController app,
) async {
  try {
    return await app.chooseStandaloneFileDirectory(
      (initialDirectory) => Platform.isMacOS
          ? app.platformBridge.chooseStandaloneFileDirectory(initialDirectory)
          : FilePicker.platform.getDirectoryPath(
              dialogTitle: tr("允许同账号设备访问此目录"),
              initialDirectory: initialDirectory,
            ),
    );
  } on FileSystemException {
    if (context.mounted) {
      OsmiumToast.show(context, tr("无法访问此目录，请再选择一个目录。"));
    }
  } on PlatformException {
    if (context.mounted) OsmiumToast.show(context, tr("无法打开目录选择窗口。"));
  }
  return false;
}
