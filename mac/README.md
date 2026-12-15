# Osmium for macOS

独立的 Flutter 桌面工程，与 `mobile/` 同级。Mac 可控制其他设备，也可被远程控制。导航、页面分组和主要控件参照 Windows 客户端，保留 macOS 原生窗口和系统权限流程。

在「设置 → 常规 → 界面语言」中选择跟随系统、English 或简体中文。设置会立即生效并保存。跟随系统时，中文系统使用简体中文，其他系统使用 English。

To switch languages, open **Settings → General → Language**. Choose **English**, **简体中文**, or follow the system language.

- 「局域网设备 → 添加与管理」会自动查找同一局域网内的电脑，也可手动输入IPv4地址和端口，或展示局域网配对二维码供手机扫码配对。首次连接需在被控端核对配对码并允许配对，之后可直接连接，无需登录账号或输入设备码。
- 「端口映射」的规则保存在本机。启用时需要加密的可控制会话和对端确认。仅监听 `127.0.0.1`，会话结束后停止监听。
- 「设置 → 常规」支持自定义主窗口背景图、透明遮罩、基于背景自动取色以及主题色选择；「设置 → 采集与安全」与「设置 → 网络」支持管理本机与云端 Shell 协助登录凭据。
- 「账户 → 键位模板」支持查看、重命名、编辑按键文本与删除云端键位模板，并可浏览模板商城、收件箱与发布记录。
- 控制支持相关能力的被控端时，会话工具栏支持调整 Windows 系统显示设置、按需创建/调整/关闭会话虚拟屏幕，以及在独立终端视图中发起远程 Shell 协助。

## 开启受控

在 macOS 12.3 或更新版本打开「本机」或「开始协助」，开启「允许远程控制」。首次使用时在系统设置授予屏幕录制和辅助功能权限，再打开开关。将设备码和临时验证码给控制端，验证通过后直接连接；会话结束后验证码更新。受控默认关闭，应用退出后不会继续接受连接。

受控端使用 ScreenCaptureKit 和 VideoToolbox，支持切换显示器、H.264 / HEVC、键鼠、仅观看、P2P 直连和云端中继。直连视频的配置上限为 3840×2160、120 FPS 和 60 Mbps，中继为 1920×1080、60 FPS 和 8 Mbps。实际表现取决于显示器、编码器和网络。

macOS 13 起可共享系统声音。在启用声音采集且会话音频通道已就绪时，控制端可在 Mac 扬声器上播放麦克风声音。macOS 15 起可创建受控端虚拟手柄。控制端可按手柄型号保存按键和轴映射，也可经辅助功能授权捕获会话内的系统快捷键。

控制窗口获得焦点时自动同步剪贴板文字和图片。已允许文件传输时，可以复制文件或文件夹发给对端，也可以用「传输」菜单选择。「设置 → 常规」可限定文件传输方向。Mac 受控端需要同时开启「允许同步本机剪贴板」和「允许与本机传输文件」才会自动发送复制的文件。接收的文件保存在 `OsmiumReceived`，并可直接粘贴到 Finder。

快速启动和远程电源需要同一账号与完整的账号资料，且由受控端分别开启。快速启动可浏览应用程序目录并启动 `.app`。关机和重启需要系统设置中的「自动化」权限。网络唤醒需要支持该功能的 Mac、活动的有线网络以及开启「唤醒以供网络访问」，具体可唤醒的电源状态取决于硬件和系统。

「设置 → 常规」可启用关闭窗口后保留菜单栏图标，以及 macOS 13 起的登录时启动。「设置 → 采集与安全」支持安装/卸载无人值守系统服务（`LoginWindow` 与 `Aqua` `LaunchAgent`），将受控配置同步到 `/Library/Application Support/Osmium/unattended-host.json`，重启或注销后在登录界面即可连接并输入登录密码；也可直接安装 `.pkg` 安装包预配置上述服务。为发送远程输入，DMG 与 PKG 版均使用非沙盒构建，仍需授予 macOS 的屏幕录制和辅助功能权限（启用 FileVault 时需先解锁磁盘进入 macOS 登录界面）。

## 本地构建

目标系统为 macOS 12 或更新版本。构建需要 Mac、Xcode、Flutter 3.47.9 / Dart 3.13.7 和 CMake 3.22+（可用 `brew install cmake` 安装）。从仓库根目录运行：

```sh
git submodule update --init --recursive
cd mac
flutter pub get
flutter run -d macos
# 或构建 Release
flutter build macos --release
```

Release 应用位于 `mac/build/macos/Build/Products/Release/Osmium.app`。Xcode 自动构建并嵌入 `libosmium_mac_engine.dylib`，无需手动复制。C++ 传输、加密、重组和 Opus 音频处理与 Android 共用；macOS 的解码、纹理和音频 I/O 使用 VideoToolbox、Flutter Texture 和 Core Audio。麦克风直通只在会话内开启时申请权限。

## GitHub Actions

`Build Mac` 将 Release 应用打包为同时支持 Apple Silicon 和 Intel 的 `.dmg` 以及带无人值守系统服务的 `.pkg` 安装包。在运行详情的 Artifacts 中下载安装包和 SHA-256 校验文件。产物使用临时签名，供测试使用。本地可使用 `bash macos/packaging/build_pkg.sh build/macos/Build/Products/Release/Osmium.app build/Osmium.pkg` 构建 `.pkg`。

## 验证

```sh
cd mac
flutter analyze
flutter test
flutter test tool/screenshots_test.dart
```

界面测试使用模拟数据，截图位于 `mac/build/screenshots/`，覆盖中英文、浅色和深色主题及多种窗口尺寸。

在 Mac 上构建后，先用 H.264、1080p/60 FPS 分别联调局域网直连与「仅使用云端中继」，然后检查 HEVC、声音、鼠标锁定（Esc 退出）、手柄、剪贴板、文件传输和第三方登录。支持 AV1 硬件解码的 Mac 会显示对应的编码选项。

当前视频使用 SDR，受控端尚缺少隐私屏幕和供其他应用选择的虚拟音频设备。GPU 由 macOS 和 VideoToolbox 选择。手柄映射在 Mac 上使用系统 Game Controller 按键和轴。大文件传输仍会占用与文件批次大小相应的内存。

Flutter 分析和单元测试可在 Windows 上运行。Swift 和 Objective-C++ 编译、双向实机互控、系统权限、网络唤醒、DMG/PKG 安装以及登录前 `LoginWindow` 无人值守连接仍需在 Mac 上验证。
