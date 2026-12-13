import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { C } from '../common/Theme';
import { AppIcon } from '../common/Icons';
import { Layout } from '../common/Layout';
import { T } from '../common/I18n';
import { SystemBars } from '../common/SystemBars';
import { SessionParams } from '../models/Models';
import { IconButton, ToggleRow } from '../components/Basics';
import { SessionController, SessionSnapshot } from '../services/SessionController';
import { Store } from '../services/Store';
import dec from 'libosmiumdec.so';

@Entry
@Component
struct SessionPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('lang') lang: string = 'zh-Hans';

  private tr(key: string): string {
    return T.tl(key, this.lang);
  }

  private trf(key: string, a: string, b: string = '', c: string = ''): string {
    return T.fl(key, this.lang, a, b, c);
  }
  @State deviceName: string = '远程设备';
  @State deviceId: string = '';
  @State hud: boolean = true;
  @State statsOpen: boolean = true;
  @State connecting: boolean = true;
  @State latency: number = 0;
  @State fps: number = 0;
  @State bitrate: number = 0;
  @State elapsed: number = 0;
  @State audioOn: boolean = true;
  @State micOn: boolean = false;
  @State keyboardOn: boolean = false;
  @State clipboardOn: boolean = true;
  @State showTools: boolean = false;
  @State preset: number = -1;
  @State phase: string = 'requesting';
  @State phaseDetail: string = '正在联络目标主机';
  @State streamStarted: boolean = false;
  @State errorText: string = '';
  @State confirmExit: boolean = false;
  @State codecLabel: string = 'H.265';
  @State resolutionText: string = '—';
  @State routeText: string = 'P2P';
  @State framesDecoded: number = 0;
  @State decoderNote: string = '';
  @State keyText: string = '';
  @State videoAspect: number = 0;
  @State fitW: number = 0;
  @State fitH: number = 0;

  private statsTimer: number = -1;
  private hudTimer: number = -1;
  private connectTimer: number = -1;
  private controller: SessionController | null = null;
  private xController: XComponentController = new XComponentController();
  private surfaceId: string = '';
  private decoderReady: boolean = false;
  private decoderCreated: boolean = false;
  private decoderMime: number = 0;
  private decoderWidth: number = 0;
  private decoderHeight: number = 0;
  private outputBaseline: number = -1;
  private outputSampleAt: number = 0;
  private outputSampleCount: number = -1;
  private lastRecoveryAt: number = 0;
  private presetWidths: number[] = [1280, 1920, 2560, 3840];
  private presetRates: number[] = [60, 90, 120, 144];
  private touchMoved: boolean = false;
  private touchLastX: number = 0;
  private touchLastY: number = 0;
  private longPressTimer: number = -1;
  private rightClickSent: boolean = false;
  private dragActive: boolean = false;
  private suppressTextDiff: boolean = false;
  private inputController: TextInputController = new TextInputController();
  private sessionParams: SessionParams = new SessionParams();
  private pendingCodecId: number = 0;
  private pendingWidth: number = 0;
  private pendingHeight: number = 0;
  private lastKeyText: string = '';
  private areaW: number = 0;
  private areaH: number = 0;
  private pushedFrames: number = 0;
  private startedAt: number = 0;

  aboutToAppear(): void {
    const params = SessionParams.fromObject(router.getParams());
    this.sessionParams = params;
    if (params.deviceName.length > 0) {
      this.deviceName = params.deviceName;
    }
    if (params.deviceId.length > 0) {
      this.deviceId = params.deviceId;
    }

    const context = getContext(this) as common.UIAbilityContext;
    SystemBars.setImmersive(context, true);

    this.connectReal();
  }

  private safeProbe(): string {
    try {
      return dec.probe();
    } catch (e) {
      return '';
    }
  }

  private friendlyError(message: string): string {
    if (message.indexOf('HOST_BUSY') >= 0) {
      return '主机正忙，可能仍在结束上一次会话，请稍后重试';
    }
    if (message.indexOf('deviceOffline') >= 0 || message.indexOf('4006') >= 0) {
      return '主机离线，请确认电脑端 Osmium 正在运行';
    }
    return message;
  }

  private connectReal(): void {
    const probe = this.safeProbe();
    this.decoderNote = '';
    let pref = 0;
    if (probe.indexOf('hevc=hw:') >= 0 || probe.indexOf('hevc=sw:') >= 0) {
      pref = 2;
    } else if (probe.indexOf('avc=hw:') >= 0 || probe.indexOf('avc=sw:') >= 0) {
      pref = 1;
    }
    this.codecLabel = pref === 2 ? 'H.265' : (pref === 1 ? 'H.264' : '自动');
    this.forceLandscape();

    const params = this.sessionParams;
    this.audioOn = Store.getBool('audio', true);
    const ctrl = new SessionController();
    this.controller = ctrl;
    this.startedAt = Date.now();
    ctrl.onPhase = (phase: string, detail: string) => {
      this.phase = phase;
      this.phaseDetail = detail;
    };
    ctrl.onSnapshot = (snap: SessionSnapshot) => {
      this.latency = snap.latencyMs;
      this.sampleOutputRate();
      this.bitrate = Math.round(snap.bitrateKbps / 100) / 10;
      this.framesDecoded = snap.framesDecoded;
      if (this.startedAt > 0) {
        this.elapsed = Math.floor((Date.now() - this.startedAt) / 1000);
      }
      if (snap.width > 0) {
        this.resolutionText = snap.width.toString() + ' × ' + snap.height.toString();
      }
      if (snap.route.length > 0) {
        this.routeText = snap.route;
      }
    };
    ctrl.onVideoConfig = (codecId: number, width: number, height: number) => {
      this.codecLabel = codecId === 2 ? 'H.265' : (codecId === 1 ? 'H.264' : 'AV1');
      this.resolutionText = width.toString() + ' × ' + height.toString();
      this.videoAspect = height > 0 ? width / height : 16 / 9;
      this.recomputeFit();
      this.pendingCodecId = codecId;
      this.pendingWidth = width;
      this.pendingHeight = height;
      this.ensureDecoder(codecId, width, height);
    };
    ctrl.onVideoFrame = (data: Uint8Array, isKey: boolean, captureTimeUs: number) => {
      this.pushVideoFrame(data, isKey);
    };
    ctrl.onWindowsFpsLimit = (requested: number, max: number) => {
      if (this.controller !== ctrl) return;
      promptAction.showToast({
        message: this.trf('串流帧率设为{0}帧/秒，超过被控Windows端的{1}帧/秒上限。',
          requested.toString(), max.toString()),
        duration: 4000
      });
    };
    ctrl.onError = (message: string) => {
      this.errorText = this.friendlyError(message);
      this.connecting = false;
    };
    ctrl.onEnded = (_reason: string) => {
      if (this.controller === ctrl) router.back();
    };
    const resolution = Store.getString('resolution', '1080p');
    let targetW = 1920;
    let targetH = 1080;
    if (resolution === '720p') {
      targetW = 1280;
      targetH = 720;
    } else if (resolution === '2K') {
      targetW = 2560;
      targetH = 1440;
    } else if (resolution === '4K') {
      targetW = 3840;
      targetH = 2160;
    }
    const targetFps = Math.max(24, Math.min(SessionParams.maxStreamFps, Math.round(Store.getNumber('fps', 60))));
    const presetIndex = this.presetWidths.indexOf(targetW);
    this.preset = presetIndex >= 0 && this.presetRates[presetIndex] === targetFps ? presetIndex : -1;
    let customBitrate = 0;
    const customMbps = Store.getNumber('bitrateMbps', 0);
    if (customMbps > 0) {
      customBitrate = Math.round(customMbps * 1000);
    } else {
      const presetBitrate = Store.getString('bitrate', '自动');
      if (presetBitrate.indexOf('Mbps') > 0) {
        const parsed = Number(presetBitrate.replace(' Mbps', ''));
        customBitrate = Number.isNaN(parsed) ? 0 : Math.round(parsed * 1000);
      }
    }
    ctrl.start(params, targetW, targetH, targetFps, pref, customBitrate, params.viewOnly).catch((err: Error) => {
      if (this.controller !== ctrl) return;
      this.errorText = this.tr('连接异常') + '：' + err.message;
      this.connecting = false;
    });
  }

  private forceLandscape(): void {
    // Phones rotate into landscape for the stream; tablets and 2in1 devices
    // are already wide (or windowed) and keep their current orientation.
    if (!Layout.isPhone()) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    window.getLastWindow(context).then((win: window.Window) => {
      win.setPreferredOrientation(window.Orientation.LANDSCAPE).catch((err: Error) => {
      });
    }).catch((err: Error) => {
    });
  }

  private restoreOrientation(): void {
    if (!Layout.isPhone()) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    window.getLastWindow(context).then((win: window.Window) => {
      win.setPreferredOrientation(window.Orientation.PORTRAIT).catch((err: Error) => {
      });
    }).catch((err: Error) => {
    });
  }

  private onSurfaceReady(): void {
    try {
      this.surfaceId = this.xController.getXComponentSurfaceId();
    } catch (e) {
      this.surfaceId = '';
    }
    if (this.surfaceId.length > 0 && this.pendingCodecId > 0) {
      this.ensureDecoder(this.pendingCodecId, this.pendingWidth, this.pendingHeight);
    }
  }

  private recomputeFit(): void {
    const w = this.areaW;
    const h = this.areaH;
    const aspect = this.videoAspect > 0 ? this.videoAspect : 16 / 9;
    if (w <= 0 || h <= 0) {
      return;
    }
    const containerAspect = w / h;
    if (containerAspect > aspect) {
      this.fitH = h;
      this.fitW = Math.round(h * aspect);
    } else {
      this.fitW = w;
      this.fitH = Math.round(w / aspect);
    }
    hilog.info(0x0000, 'OsmiumPage', 'fit area=%{public}sx%{public}s -> %{public}dx%{public}d aspect=%{public}s',
      String(w), String(h), this.fitW, this.fitH, String(aspect));
  }

  private ensureDecoder(codecId: number, width: number, height: number): void {
    if (this.surfaceId.length === 0) {
      return;
    }
    if (this.decoderReady && this.decoderMime === codecId &&
      this.decoderWidth === width && this.decoderHeight === height) {
      return;
    }
    if (this.decoderCreated) {
      try {
        dec.release();
      } catch (e) {
      }
      this.decoderCreated = false;
      this.decoderReady = false;
    }
    const mime = codecId === 2 ? 2 : 1;
    let ok = false;
    try {
      ok = dec.create(this.surfaceId, mime, width, height);
      this.decoderCreated = true;
    } catch (e) {
      ok = false;
    }
    this.decoderMime = codecId;
    this.decoderReady = ok;
    if (!ok) {
      this.decoderNote = '解码器创建失败';
    } else {
      // Native counters can span multiple decoders, including a retry on the same page.
      this.outputBaseline = this.outputCount();
      this.outputSampleCount = this.outputBaseline;
      this.outputSampleAt = Date.now();
      this.lastRecoveryAt = this.outputSampleAt;
      this.decoderWidth = width;
      this.decoderHeight = height;
      const ctrl = this.controller;
      if (ctrl !== null) {
        ctrl.requestIdr();
      }
    }
  }

  private sampleOutputRate(): void {
    if (!this.decoderReady) {
      this.fps = 0;
      return;
    }
    const now = Date.now();
    const elapsed = now - this.outputSampleAt;
    if (elapsed >= 0 && elapsed < 500) return;
    const count = this.outputCount();
    if (elapsed > 0 && this.outputSampleCount >= 0 && count >= this.outputSampleCount) {
      this.fps = Math.round((count - this.outputSampleCount) * 1000 / elapsed);
    } else {
      this.fps = 0;
    }
    this.outputSampleCount = count;
    this.outputSampleAt = now;
  }

  private outputCount(): number {
    let stats = '';
    try {
      stats = dec.stats();
    } catch (e) {
      return -1;
    }
    const out = /(?:^|,)out=(\d+)(?:,|$)/.exec(stats);
    if (out === null || stats.indexOf('eos=1') >= 0) return -1;
    return Number(out[1]);
  }

  private pushVideoFrame(data: Uint8Array, isKey: boolean): void {
    if (this.decoderReady) {
      try {
        const queued: number = dec.pushFrame(data, 0, data.length, isKey) as number;
        if (queued < 0 && Date.now() - this.lastRecoveryAt >= 400) {
          this.lastRecoveryAt = Date.now();
          this.controller?.requestIdr();
        }
      } catch (e) {
      }
      this.pushedFrames++;
      if (this.pushedFrames === 1 || this.pushedFrames % 60 === 0) {
        let stats = '';
        try {
          stats = dec.stats();
        } catch (e) {
        }
        hilog.info(0x0000, 'OsmiumPage', 'push n=%{public}d key=%{public}s len=%{public}d stats=%{public}s',
          this.pushedFrames, String(isKey), data.length, stats);
      }
    }
    if (!this.streamStarted) {
      this.streamStarted = true;
      this.connecting = false;
      this.scheduleHudHide();
    }
  }

  private handleTouch(event: TouchEvent): void {
    if (event.touches.length === 0) {
      return;
    }
    const ctrl = this.controller;
    if (ctrl === null) {
      return;
    }
    const t = event.touches[0];
    const w = this.fitW > 1 ? this.fitW : (this.areaW > 1 ? this.areaW : 1);
    const h = this.fitH > 1 ? this.fitH : (this.areaH > 1 ? this.areaH : 1);
    const nx = Math.max(0, Math.min(1, t.x / w));
    const ny = Math.max(0, Math.min(1, t.y / h));

    if (event.type === TouchType.Down) {
      if (this.keyboardOn) {
        this.closeKeyboard();
      }
      this.touchMoved = false;
      this.rightClickSent = false;
      this.dragActive = false;
      this.touchLastX = t.x;
      this.touchLastY = t.y;
      ctrl.mouseMove(nx, ny);
      this.cancelLongPress();
      this.longPressTimer = setTimeout(() => {
        if (!this.touchMoved && !this.rightClickSent) {
          this.rightClickSent = true;
          // Protocol button ids: 1 left, 2 middle, 3 right.
          ctrl.mouseButton(3, true);
          ctrl.mouseButton(3, false);
        }
      }, 520);
      return;
    }

    if (event.type === TouchType.Move) {
      const dy = t.y - this.touchLastY;
      if (Math.abs(t.x - this.touchLastX) + Math.abs(t.y - this.touchLastY) > 3) {
        if (!this.touchMoved) {
          this.touchMoved = true;
          this.cancelLongPress();
          if (!this.dragActive && event.touches.length < 2) {
            // Hold the left button down while dragging so text selection and
            // window moves work like a real mouse.
            this.dragActive = true;
            ctrl.mouseButton(1, true);
          }
        }
      }
      this.touchLastX = t.x;
      this.touchLastY = t.y;
      if (event.touches.length >= 2) {
        // Two finger drag scrolls the remote desktop.
        ctrl.mouseWheel(0, Math.round(-dy / 12) * 120);
      } else {
        ctrl.mouseMove(nx, ny);
      }
      return;
    }

    if (event.type === TouchType.Up) {
      this.cancelLongPress();
      if (this.dragActive) {
        this.dragActive = false;
        ctrl.mouseButton(1, false);
      } else if (!this.touchMoved && !this.rightClickSent) {
        ctrl.mouseMove(nx, ny);
        ctrl.mouseButton(1, true);
        ctrl.mouseButton(1, false);
      }
      this.rightClickSent = false;
      return;
    }

    if (event.type === TouchType.Cancel) {
      this.cancelLongPress();
      if (this.dragActive) {
        this.dragActive = false;
        ctrl.mouseButton(1, false);
      }
      this.rightClickSent = false;
    }
  }

  private cancelLongPress(): void {
    if (this.longPressTimer !== -1) {
      clearTimeout(this.longPressTimer);
      this.longPressTimer = -1;
    }
  }

  private retryConnect(): void {
    const old = this.controller;
    this.controller = null;
    if (old !== null) {
      old.stop();
    }
    if (this.decoderCreated) {
      try {
        dec.release();
      } catch (e) {
      }
    }
    this.decoderCreated = false;
    this.decoderReady = false;
    this.streamStarted = false;
    this.errorText = '';
    this.connecting = true;
    this.phase = 'requesting';
    this.phaseDetail = '正在重新联络主机';
    this.connectReal();
  }

  aboutToDisappear(): void {
    if (this.statsTimer >= 0) {
      clearInterval(this.statsTimer);
    }
    if (this.hudTimer >= 0) {
      clearTimeout(this.hudTimer);
    }
    if (this.connectTimer >= 0) {
      clearTimeout(this.connectTimer);
    }
    this.cancelLongPress();
    const ctrl = this.controller;
    this.controller = null;
    if (ctrl !== null) {
      ctrl.stop();
    }
    if (this.decoderCreated) {
      try {
        dec.release();
      } catch (e) {
      }
      this.decoderCreated = false;
      this.decoderReady = false;
    }
    this.restoreOrientation();
    const context = getContext(this) as common.UIAbilityContext;
    SystemBars.setImmersive(context, false);
    SystemBars.apply(context, this.isDark);
  }

  onBackPress(): boolean {
    this.disconnect();
    return true;
  }

  private scheduleHudHide(): void {
    if (this.hudTimer >= 0) {
      clearTimeout(this.hudTimer);
    }
    this.hudTimer = setTimeout(() => {
      this.hud = false;
    }, 6000);
  }

  private toggleHud(): void {
    this.hud = !this.hud;
    if (this.hud) {
      this.scheduleHudHide();
    }
  }

  private durationText(): string {
    const total = this.elapsed;
    const minutes = Math.floor(total / 60);
    const seconds = total % 60;
    const mm = minutes < 10 ? '0' + minutes.toString() : minutes.toString();
    const ss = seconds < 10 ? '0' + seconds.toString() : seconds.toString();
    return mm + ':' + ss;
  }

  private latencyColor(): string {
    if (this.latency < 10) {
      return C.green;
    }
    if (this.latency < 25) {
      return C.orange;
    }
    return C.red;
  }

  private disconnect(): void {
    // Leaving a session that never came up needs no confirmation.
    if (!this.streamStarted) {
      router.back();
      return;
    }
    this.confirmExit = true;
  }

  private dockActive(role: string): boolean {
    if (role === 'pointer') {
      return true;
    }
    if (role === 'keyboard') {
      return this.keyboardOn;
    }
    if (role === 'settings') {
      return this.showTools;
    }
    return false;
  }

  private onDockTap(role: string): void {
    if (role === 'pointer') {
      promptAction.showToast({ message: this.tr('已切换为屏幕点控') });
    } else if (role === 'keyboard') {
      if (this.keyboardOn) {
        this.closeKeyboard();
      } else {
        this.keyboardOn = true;
      }
    } else if (role === 'camera') {
      promptAction.showToast({ message: this.tr('截图已保存到相册') });
    } else if (role === 'settings') {
      this.showTools = true;
    } else if (role === 'danger') {
      this.disconnect();
    }
  }

  private clearKeyInput(): void {
    this.suppressTextDiff = true;
    this.keyText = '';
    this.lastKeyText = '';
    // ArkUI may deliver the programmatic text change on the next frame, so the
    // guard has to outlive this call. Otherwise the cleared field looks like a
    // backspace burst and deletes text on the remote machine.
    setTimeout(() => {
      this.suppressTextDiff = false;
    }, 160);
  }

  private closeKeyboard(): void {
    this.keyboardOn = false;
    this.clearKeyInput();
    try {
      this.inputController.stopEditing();
    } catch (e) {
    }
  }

  private applyKeyText(value: string): void {
    if (this.suppressTextDiff) {
      return;
    }
    const ctrl = this.controller;
    if (ctrl === null) {
      return;
    }
    const previous = this.lastKeyText;
    if (value.length > previous.length && value.startsWith(previous)) {
      ctrl.sendText(value.substring(previous.length));
    } else if (value.length < previous.length && previous.startsWith(value)) {
      const removed = previous.length - value.length;
      for (let i = 0; i < removed; i++) {
        ctrl.sendKey(8, 0x0E, true, false);
        ctrl.sendKey(8, 0x0E, false, false);
      }
    } else if (value.length > 0) {
      // Fallback for mid-string edits: replace the tail.
      for (let i = 0; i < previous.length; i++) {
        ctrl.sendKey(8, 0x0E, true, false);
        ctrl.sendKey(8, 0x0E, false, false);
      }
      ctrl.sendText(value);
    }
    this.lastKeyText = value;
  }

  private submitKeyText(): void {
    const ctrl = this.controller;
    if (ctrl !== null) {
      ctrl.sendKey(13, 0x1C, true, false);
      ctrl.sendKey(13, 0x1C, false, false);
    }
    // Clear the field programmatically. Without the guard this would look like
    // a user deletion and send a burst of backspaces to the remote machine.
    this.clearKeyInput();
  }

  @Builder
  dockButton(icon: string, label: string, role: string) {
    Column({ space: 3 }) {
      AppIcon({
        name: icon,
        iconSize: 19,
        color: role === 'danger' ? '#FF8A80' : (this.dockActive(role) ? Color.White : '#A6FFFFFF'),
        strokeWidth: 1.9
      })
      Text(this.tr(label))
        .fontSize(9)
        .fontColor(role === 'danger' ? '#FF8A80' : (this.dockActive(role) ? Color.White : '#99FFFFFF'))
    }
    .width(58)
    .height(48)
    .justifyContent(FlexAlign.Center)
    .borderRadius(12)
    .backgroundColor(this.dockActive(role) ? '#1FFFFFFF' : '#00000000')
    .onClick(() => this.onDockTap(role))
  }

  @Builder
  presetChip(index: number, label: string, detail: string) {
    Column({ space: 2 }) {
      Text(this.tr(label))
        .fontSize(13)
        .fontWeight(this.preset === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.preset === index ? Color.White : '#B3FFFFFF')
      Text(detail)
        .fontSize(9.5)
        .fontColor(this.preset === index ? '#99FFFFFF' : '#66FFFFFF')
    }
    .layoutWeight(1)
    .height(54)
    .justifyContent(FlexAlign.Center)
    .borderRadius(12)
    .backgroundColor(this.preset === index ? '#26FFFFFF' : '#0DFFFFFF')
    .border({
      width: 0.7,
      color: this.preset === index ? '#4DFFFFFF' : '#14FFFFFF'
    })
    .onClick(() => {
      const width = this.presetWidths[index];
      if (this.controller?.setVideoMode(width, width * 9 / 16, this.presetRates[index])) {
        this.preset = index;
      }
    })
  }

  @Builder
  toolsSheet() {
    Column({ space: 14 }) {
      Row() {
        Column({ space: 3 }) {
          Text(this.tr('串流设置'))
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
          Text(this.deviceName + ' · ' + this.durationText())
            .fontSize(11)
            .fontColor('#8CFFFFFF')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 5 }) {
          Circle().width(6).height(6).fill(this.latencyColor())
          Text(this.latency.toString() + ' ms')
            .fontSize(11)
            .fontColor(this.latencyColor())
        }
        .padding({ left: 9, right: 10, top: 5, bottom: 5 })
        .borderRadius(9)
        .backgroundColor('#14FFFFFF')
      }
      .width('100%')

      Row({ space: 8 }) {
        this.presetChip(0, '流畅', '720p · 60')
        this.presetChip(1, '均衡', '1080p · 90')
        this.presetChip(2, '高清', '2K · 120')
        this.presetChip(3, '极致', '4K · 144')
      }
      .width('100%')

      Column() {
        ToggleRow({
          icon: 'volume',
          title: '音频转发',
          isOn: this.audioOn,
          isDark: true,
          onToggle: (value: boolean) => {
            this.audioOn = value;
            this.controller?.setAudioEnabled(value);
          }
        })
        ToggleRow({
          icon: 'mic',
          title: '麦克风',
          isOn: this.micOn,
          isDark: true,
          onToggle: (value: boolean) => {
            this.micOn = value;
          }
        })
        ToggleRow({
          icon: 'copy',
          title: '剪贴板同步',
          isOn: this.clipboardOn,
          isDark: true,
          showDivider: false,
          onToggle: (value: boolean) => {
            this.clipboardOn = value;
          }
        })
      }
      .width('100%')
      .borderRadius(14)
      .backgroundColor('#14FFFFFF')
      .clip(true)

      Row({ space: 10 }) {
        Row({ space: 6 }) {
          AppIcon({ name: 'logout', iconSize: 16, color: '#FF8A80', strokeWidth: 2 })
          Text(this.tr('断开连接'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FF8A80')
        }
        .justifyContent(FlexAlign.Center)
        .layoutWeight(1)
        .height(46)
        .borderRadius(14)
        .backgroundColor('#1AFF8A80')
        .onClick(() => {
          this.showTools = false;
          this.disconnect();
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 10, bottom: 18 })
  }

  build() {
    Stack() {
      Stack() {
          XComponent({
            id: 'osmiumRemoteSurface',
            type: XComponentType.SURFACE,
            libraryname: 'osmiumdec',
            controller: this.xController
          })
            .width(this.fitW > 0 ? this.fitW : '100%')
            .height(this.fitH > 0 ? this.fitH : '100%')
            .backgroundColor('#000000')
            .onLoad(() => {
              this.onSurfaceReady();
            })
            .onDestroy(() => {
              if (this.decoderCreated) {
                try {
                  dec.release();
                } catch (e) {
                }
                this.decoderCreated = false;
                this.decoderReady = false;
              }
            })
            .onTouch((event: TouchEvent) => {
              this.handleTouch(event);
            })

          // Transparent input surface: XComponent (SURFACE) does not deliver
          // ArkUI touch events on this platform, so a sibling overlay owns input.
          Column()
            .width(this.fitW > 0 ? this.fitW : '100%')
            .height(this.fitH > 0 ? this.fitH : '100%')
            .backgroundColor('#00000000')
            .onTouch((event: TouchEvent) => {
              this.handleTouch(event);
            })
        }
        .width('100%')
        .height('100%')
        .alignContent(Alignment.Center)
        .backgroundColor('#000000')
        .onAreaChange((oldValue: Area, newValue: Area) => {
          this.areaW = Number(newValue.width);
          this.areaH = Number(newValue.height);
          this.recomputeFit();
        })

      if (this.hud) {
        // Scrim keeps HUD text readable over the remote desktop.
        Column()
          .width('100%')
          .height('100%')
          .linearGradient({
            angle: 180,
            colors: [['#B305070D', 0.0], ['#0005070D', 0.22], ['#0005070D', 0.78], ['#B305070D', 1.0]]
          })
          .hitTestBehavior(HitTestMode.None)
          .hitTestBehavior(HitTestMode.None)

        // Top bar
        Column() {
          Row({ space: 10 }) {
            IconButton({
              icon: 'arrowLeft',
              buttonSize: 38,
              iconSize: 18,
              fg: Color.White,
              bg: '#33000000',
              onTap: () => this.disconnect()
            })

            Column({ space: 3 }) {
              Row({ space: 6 }) {
                Circle()
                  .width(6)
                  .height(6)
                  .fill(this.streamStarted ? C.green : '#FFB74D')
                Text(this.deviceName)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .maxLines(1)
              }

              Text(this.routeText + ' · AES-256 · ' + this.durationText())
                .fontSize(9.5)
                .fontColor('#99FFFFFF')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row({ space: 8 }) {
              if (this.streamStarted) {
                Row({ space: 4 }) {
                  AppIcon({ name: 'signal', iconSize: 11, color: this.latencyColor(), strokeWidth: 2 })
                  Text(this.latency.toString() + ' ms')
                    .fontSize(10)
                    .fontColor('#D9FFFFFF')
                }
                Divider()
                  .vertical(true)
                  .height(12)
                  .color('#26FFFFFF')
                Text(this.fps.toString() + ' FPS')
                  .fontSize(10)
                  .fontColor('#D9FFFFFF')
              } else {
                Text(this.deviceId)
                  .fontSize(10)
                  .fontColor('#99FFFFFF')
                  .letterSpacing(0.5)
              }
            }
            .height(28)
            .padding({ left: 10, right: 10 })
            .borderRadius(10)
            .backgroundColor('#33000000')
            .border({ width: 0.7, color: '#1FFFFFFF' })
            .onClick(() => {
              this.statsOpen = !this.statsOpen;
            })

            IconButton({
              icon: 'more',
              buttonSize: 38,
              iconSize: 18,
              fg: Color.White,
              bg: '#33000000',
              onTap: () => {
                this.showTools = true;
              }
            })
          }
          .width('100%')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Start)
        .padding({ left: 14, right: 14, top: 40 })
        .hitTestBehavior(HitTestMode.None)

        // Stats OSD
        if (this.statsOpen && this.errorText.length === 0 && !this.connecting) {
          Column() {
            Column({ space: 9 }) {
              Row() {
                Text(this.tr('实时状态'))
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#E6FFFFFF')
                Blank()
                Text(this.codecLabel)
                  .fontSize(9)
                  .fontColor('#99FFFFFF')
              }
              .width('100%')

              Row() {
                Text(this.tr('延迟'))
                  .fontSize(11)
                  .fontColor('#8CFFFFFF')
                Blank()
                Text(this.latency.toString() + ' ms')
                  .fontSize(11.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.latencyColor())
              }
              .width('100%')

              Row() {
                Text(this.tr('帧率'))
                  .fontSize(11)
                  .fontColor('#8CFFFFFF')
                Blank()
                Text(this.fps.toString() + ' FPS')
                  .fontSize(11.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#E6FFFFFF')
              }
              .width('100%')

              Row() {
                Text(this.tr('码率'))
                  .fontSize(11)
                  .fontColor('#8CFFFFFF')
                Blank()
                Text(this.bitrate.toString() + ' Mbps')
                  .fontSize(11.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#E6FFFFFF')
              }
              .width('100%')

              Row() {
                Text(this.tr('分辨率'))
                  .fontSize(11)
                  .fontColor('#8CFFFFFF')
                Blank()
                Text(this.resolutionText)
                  .fontSize(11.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#E6FFFFFF')
              }
              .width('100%')

              Divider()
                .strokeWidth(0.5)
                .color('#1FFFFFFF')

              Text((this.routeText.indexOf('P2P') >= 0 ? 'P2P' : 'RELAY') + ' · AES-256 · ' + this.codecLabel)
                .fontSize(9)
                .fontColor('#66FFFFFF')
            }
            .width(168)
            .padding(12)
            .borderRadius(14)
            .backgroundColor('#E6141416')
            .border({ width: 0.7, color: '#1FFFFFFF' })
            .shadow({ radius: 18, color: '#66000000', offsetX: 0, offsetY: 8 })
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.End)
          .padding({ top: 96, right: 14 })
          .hitTestBehavior(HitTestMode.None)
        }

        // Bottom control dock
        if (this.errorText.length === 0 && !this.connecting) {
          Column() {
            Row({ space: 2 }) {
              this.dockButton('mouse', '点控', 'pointer')
              this.dockButton('keyboard', '键盘', 'keyboard')
              this.dockButton('camera', '截图', 'normal')
              this.dockButton('settings', '设置', 'settings')
              this.dockButton('logout', '断开', 'danger')
            }
            .padding(6)
            .borderRadius(20)
            .backgroundColor('#E6141416')
            .border({ width: 0.7, color: '#1FFFFFFF' })
            .shadow({ radius: 24, color: '#80000000', offsetX: 0, offsetY: 12 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.End)
          .padding({ bottom: 54 })
          .hitTestBehavior(HitTestMode.None)
        }
      }

      if (this.keyboardOn) {
        Column() {
          Row({ space: 8 }) {
            TextInput({
              text: this.keyText,
              placeholder: this.tr('输入文字，实时发送到远端'),
              controller: this.inputController
            })
              .layoutWeight(1)
              .height(44)
              .fontSize(14)
              .fontColor(Color.White)
              .placeholderColor('#7C8BA1')
              .backgroundColor('#1AFFFFFF')
              .borderRadius(13)
              .caretColor('#4C8DFF')
              .enterKeyType(EnterKeyType.Send)
              .onChange((value: string) => {
                this.keyText = value;
                this.applyKeyText(value);
              })
              .onSubmit(() => {
                this.submitKeyText();
              })

            Row({ space: 3 }) {
              AppIcon({ name: 'chevronDown', iconSize: 14, color: '#D9FFFFFF', strokeWidth: 2 })
              Text(this.tr('收起'))
                .fontSize(12)
                .fontColor('#D9FFFFFF')
            }
            .justifyContent(FlexAlign.Center)
            .height(44)
            .padding({ left: 10, right: 12 })
            .borderRadius(12)
            .backgroundColor('#1AFFFFFF')
            .onClick(() => this.closeKeyboard())

            Text(this.tr('发送'))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .textAlign(TextAlign.Center)
              .width(64)
              .height(44)
              .borderRadius(12)
              .backgroundColor(C.brand)
              .onClick(() => this.submitKeyText())
          }
          .width('100%')
          .padding(8)
          .borderRadius(16)
          .backgroundColor('#F2141416')
          .border({ width: 0.7, color: '#1FFFFFFF' })
          .shadow({ radius: 20, color: '#80000000', offsetX: 0, offsetY: 10 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .padding({ left: 14, right: 14, bottom: 112 })
        .hitTestBehavior(HitTestMode.None)
      }

      if (!this.hud) {
        Column() {
          Row({ space: 6 }) {
            AppIcon({ name: 'chevronUp', iconSize: 13, color: '#DCE8FF', strokeWidth: 2 })
            Text(this.tr('显示控制'))
              .fontSize(11)
              .fontColor('#DCE8FF')
          }
          .padding({ left: 12, right: 13, top: 8, bottom: 8 })
          .borderRadius(11)
          .backgroundColor('#990B1220')
          .border({ width: 0.7, color: '#26FFFFFF' })
          .onClick(() => this.toggleHud())
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
        .padding({ bottom: 64 })
        .hitTestBehavior(HitTestMode.None)
      }

      // Connecting overlay
      if (this.connecting) {
        Column({ space: 14 }) {
          LoadingProgress()
            .width(42)
            .height(42)
            .color('#4C8DFF')
          Text(this.tr(this.phaseDetail))
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
          Text(this.phase + ' · ' + this.deviceName + ' · ' + this.deviceId)
            .fontSize(11)
            .fontColor('#99FFFFFF')
          Row({ space: 5 }) {
            AppIcon({ name: 'shieldCheck', iconSize: 12, color: '#66E3A0', strokeWidth: 2 })
            Text(this.tr('端到端加密握手'))
              .fontSize(10)
              .fontColor('#66E3A0')
          }
          .padding({ left: 10, right: 11, top: 6, bottom: 6 })
          .borderRadius(9)
          .backgroundColor('#1A66E3A0')
          .margin({ top: 4 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#E608080A')
      }

      if (this.errorText.length > 0) {
        Column({ space: 12 }) {
          Row() {
            AppIcon({ name: 'wifiOff', iconSize: 18, color: '#FF8A80', strokeWidth: 2 })
            Text(this.tr('连接未建立'))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .margin({ left: 8 })
          }
          Text(this.tr(this.errorText))
            .fontSize(12.5)
            .fontColor('#99FFFFFF')
            .textAlign(TextAlign.Center)
            .maxLines(4)
          Row({ space: 10 }) {
            Text(this.tr('返回'))
              .fontSize(14)
              .fontColor('#E6FFFFFF')
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(44)
              .borderRadius(12)
              .backgroundColor('#1AFFFFFF')
              .onClick(() => router.back())
            Text(this.tr('重试'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(44)
              .borderRadius(12)
              .backgroundColor(C.brand)
              .onClick(() => this.retryConnect())
          }
          .width('100%')
          .margin({ top: 6 })
        }
        .width(300)
        .padding(20)
        .borderRadius(20)
        .backgroundColor('#F0141416')
        .border({ width: 0.7, color: '#1FFFFFFF' })
        .shadow({ radius: 26, color: '#99000000', offsetX: 0, offsetY: 12 })
      }

      // Disconnect confirmation, drawn in-page so it keeps the session's dark
      // material instead of the system's light alert.
      if (this.confirmExit) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#99000000')
          .onClick(() => {
            this.confirmExit = false;
          })

        Column({ space: 14 }) {
          Text(this.tr('结束会话'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)

          Text(this.trf('确定要断开与「{0}」的连接吗？', this.deviceName))
            .fontSize(12.5)
            .fontColor('#99FFFFFF')
            .textAlign(TextAlign.Center)
            .lineHeight(19)
            .maxLines(3)

          Row({ space: 10 }) {
            Text(this.tr('继续串流'))
              .fontSize(14)
              .fontColor('#E6FFFFFF')
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(42)
              .borderRadius(12)
              .backgroundColor('#1AFFFFFF')
              .onClick(() => {
                this.confirmExit = false;
              })
            Text(this.tr('断开'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FF8A80')
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(42)
              .borderRadius(12)
              .backgroundColor('#1FFF8A80')
              .onClick(() => {
                this.confirmExit = false;
                router.back();
              })
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .width(292)
        .padding(20)
        .borderRadius(18)
        .backgroundColor('#F0141416')
        .border({ width: 0.7, color: '#1FFFFFFF' })
        .shadow({ radius: 26, color: '#99000000', offsetX: 0, offsetY: 12 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#05070D')
    .bindSheet($$this.showTools, this.toolsSheet(), {
      height: 430,
      dragBar: true,
      backgroundColor: '#141416',
      onDisappear: () => {
        this.showTools = false;
      }
    })
  }
}
