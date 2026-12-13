# HarmonyOS host mode (被控)

Osmium for HarmonyOS can act as the **controlled** side: devices signed in with the
same account may connect to the phone or tablet directly, or any device that knows
the temporary access code can connect once.

## What is implemented

| Piece | How it works |
| --- | --- |
| Device registration | A dedicated `SignalClient` reconnects with `allowRemote = true`, so the signaling server forwards `incoming_connect` to this device. The 9-digit device code shown on the page is the regular Osmium device id. |
| Session handshake | `incoming_connect` → host `connect_challenge` → client `connect_auth` → host `connect_auth_verified` → `bridge_ready` → UDP punch → `APP_AUTH_REQUEST` / `APP_AUTH_RESPONSE`. The host verifies the bound access tag (same account uses the account secret, cross account uses the 6-digit temporary code). |
| Screen capture permission | Real `ohos.permission.CUSTOM_SCREEN_CAPTURE` request through `abilityAccessCtrl`, followed by the system screen-sharing consent dialog ("允许 “Osmium” 使用你的屏幕？"). |
| Video return | Native `OH_AVScreenCapture` + H.264. Three paths are tried in order: ① platform encoded stream (`OH_ENCODED_STREAM`), ② platform H.264 encoder fed by a capture surface, ③ raw RGBA buffers encoded in-process by the bundled **minih264** software encoder (`mode 2`). Every access unit is split into ≤1200-byte chunks (`VideoChunkHeader`, 28 B) and key frames are sent twice. |
| Pointer injection | `AccessibilityExtensionAbility` + `injectGestureSync`. The UI publishes a common event (`org.osmiumremote.host.input`) that the extension replays as a tap, long press or swipe at display coordinates. Text is injected with `performAction('setText')`. |
| Keyboard | **Not possible.** `ohos.permission.INJECT_INPUT_EVENT` is `system_core`; the page labels it "系统限制" instead of pretending. |

## Screen-capture behaviour per platform

- **Real device**: the platform screen-capture pipeline delivers frames; paths
  ①/② are used. There is **no screenshot based fallback**: the host never calls
  `screenshot.capture()` for video, so the remote picture is a continuous live
  stream rather than periodic stills.
- **Emulator image**: no application-visible H.264/HEVC/AV1 encoder exists
  (`OH_AVCodec_GetCapability*` and `CreateByMime`/`CreateByName` all fail), so the
  bundled software encoder is used. The display is exposed as a virtual HDMI
  screen with `supportWriteBack=false`; `AVScreenCapture` reports `started` and
  creates a capture virtual screen, but RenderService keeps failing to acquire a
  valid fence (`RSUniRenderVirtualProcessor::SetVirtualScreenFenceToRenderThread
  acquireFence not valid!`) and the buffer callback is never invoked. Video
  therefore stays at the "waiting" state on the emulator; **verify the picture on
  a real device**.

## Flow the controller sees

```
controller            signaling             HarmonyOS host
    | connect_request ->|                        |
    |                   |-- incoming_connect --->|
    |                   |<-- connect_challenge --|
    |-- connect_auth --------------------------->|
    |                   |<-- connect_auth_verified
    |                   |<-- bridge_ready -------|
    |<====== UDP bridge (punch) ================>|
    |-- APP_AUTH_REQUEST ----------------------->|
    |<-- APP_AUTH_RESPONSE ----------------------|
    |<-- video chunks / input events ------------|
```

Verified on the emulator: `connect_auth bound=true`, `access tag verified`,
`bridge_ready`, `media auth ok 1320x2856@60`. The Windows client opens a
「HarmonyOS 设备」session window with latency/bitrate counters. On this emulator
the picture stays black because of the capture limitation above; the handshake,
authorization, video channel and input channel are all real.

## 控制器侧的「主机正忙」自动重试

When a host is still tearing down its previous session (for example the host app
was force-stopped or updated mid-session, or the Windows client is still closing
a reverse session), its `connect_challenge` can omit `sameAccountAuthSecret`, or
the signaling server answers `connect_reject` (4005/4009). The HarmonyOS
controller now keeps retrying the connect request every 1.5 s for up to 30 s,
using a fresh session token each time. Only after that window does it report
「主机正忙，可能仍在结束上一次会话，请稍后重试」 instead of the misleading
「访问码无效」. Verified against a Windows host that had just been disconnected
mid-session: two `connect_reject` answers were retried and the session connected
automatically about 13 s later.

## Input mapping

- Mouse move → normalized `[0,1]` coordinates.
- Left down/up → tap; right down/up → long press; down → move → up → swipe.
- `APP_INPUT_TOUCH` (10 bytes per point, up to 10 points) is also accepted.
- Wheel → vertical swipe.
