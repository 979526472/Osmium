# Osmium 原生串流协议笔记（从官方源码提取）

来源：`Osmium-master`（Windows 端 C++ 引擎 + Android NDK 客户端 + Web 客户端），
参考实现：
- `mobile/lib/services/session/remote_session_controller.dart`
- `native/osmium-engine/src/OsmiumTransport.cpp`
- `mobile/android/app/src/main/cpp/MobileCrypto.cpp`
- `src/Osmium.Core/Network/P2PCoordinator.cs`
- `native/osmium-engine/include/OsmiumProtocol.h`

## 1. 信令

- 地址：`wss://api.osmiumremote.org`
- 文本 JSON。连接后立刻注册本机（客户端也要注册，`allowRemote:false`）：

```json
{ "type":"register", "deviceId":"9位数字", "deviceSecret":"≥16字符",
  "fallbackDeviceSecret":"≥16字符", "instanceId":"random24",
  "supportsDeviceIdReassign":true, "deviceName":"HarmonyOS 设备",
  "allowRemote":false, "clientVersion":"1.3.1.0",
  "osVersion":"HarmonyOS", "ltoken":"..." }
```

- 心跳：每 10s `{"type":"ping","clientTs":...}`。
- 连接设备：
  1. 生成 16 字节 `sessionToken`；`sessionId` = 大写十六进制（32 字符）。
  2. 生成临时 ECDH **P-256** 密钥对；公钥导出为 **SPKI DER** 后 base64。
  3. `connect_request`：
     `{type,sessionId,targetDeviceId,clientName,clientPublicKey,boundAuth:true,
       enableEncryption:true,sameAccountConnect,viewOnly:false,candidates:[],ltoken}`
  4. 收 `connect_challenge`：
     `{sessionId,hostName,hostPublicKey,hostChallengeNonce,enableEncryption,
       encryptionRequired,boundAuth,sameAccountAuthSecret,stunHost,stunPort}`
  5. 发 `connect_auth`：
     `{type,sessionId,targetDeviceId,authTag,candidates,audioCandidates,transportCaps}`
     `transportCaps = ["kcp-v1","audio-sep-v2","community-relay-v2","community-relay-queue","chat-v1"]`
  6. 收 `bridge_ready`：含主机 UDP `candidates`（`[{ip,port,type}]`）、
     `stunHost/stunPort`、`relayToken`、`samePublicNetwork`、`punchDelayMs`、`kcpEnabled`。
  7. 收 `session_established` 后开始传输。

## 2. 密钥派生（必须逐字节一致）

```
rawSecret  = ECDH_P256(localPri, peerPubSpkiDer)            // 32 字节 X 坐标
aesKey32   = HKDF-SHA256(ikm=rawSecret, salt=sessionToken16,
                         info="OSM1-SESSION-KEY-V1", len=32)
codeHash   = SHA256(UTF8(TRIM(UPPER(accessCode))))           // sameAccount 时用 sameAccountAuthSecret
authTag32  = HMAC-SHA256(key=codeHash,
                         msg=sessionToken16 || challengeNonce ||
                             clientPubSpkiDer || hostPubSpkiDer)
```

- `boundAuth:true` 时信令里发的是
  `HMAC-SHA256(key=aesKey32, msg="OSM1-CONNECT-AUTH-V2" || authTag32)`；
- **方向子密钥（AES-GCM 实际使用）**：
  `DeriveDirectionalSubkey(master,label) = HMAC-SHA256(key=master, msg=UTF8(label))`
  ```
  c2hKey = HMAC-SHA256(aesKey32, "OSM1-C2H-AES256-GCM")   // Client -> Host
  h2cKey = HMAC-SHA256(aesKey32, "OSM1-H2C-AES256-GCM")   // Host -> Client
  ```
  客户端：`encryptKey = c2hKey`，`decryptKey = h2cKey`；主机相反。
- 音频 key = `HMAC-SHA256(aesKey32, "OSM2-AUDIO-KEY")`，音频 token = token[15]^0xA5。

## 3. UDP 传输

- 每次会话独立 UDP socket，绑定 0.0.0.0:0。
- 数据包：`EncryptedFrameHeader`（40 字节，pack(1)）：

```
0..3   magic 'O','S','M','1'
4      version = 2
5      msgType: 0x10 EncryptedData / 0x11 PlainData / 0x06 Punch / 0x07 PunchAck
6..7   flags  = 序号高 16 位
8..11  sequence (u32 LE)
12..23 nonce = noncePrefix(4) || role(1) || seq 的低 7 字节(Little Endian)
24..39 tag (16)
40..   ciphertext / plaintext
```

- AES-256-GCM：密钥用第 2 节的**方向子密钥**（`c2hKey` 发送 / `h2cKey` 接收），
  **AAD = 包头前 12 字节**，nonce = 包头 nonce，tag 16 字节；明文载荷无额外填充。
- `role`：Client=1，Host=2；发送序号从 **1** 开始（0 会被丢弃）。
- 本端发送用 role=1 的 nonce，收到的主机包必须是 role=2，否则丢包。
- 重放窗口 64，序号重复/倒退过多会被丢弃。

- 打洞包（24 字节，明文）：

```
0..3 magic; 4 version; 5 type(0x06 Punch / 0x07 PunchAck);
6 role; 7 flags (bit0 = Nominate); 8..23 sessionToken16
```

  - 客户端向主机 `candidates` 里的每个 `{ip,port}` 反复发 Punch（约 100ms 间隔，
    持续 1.5–2s）。
  - 收到 token 相同、role 不同的 Punch/PunchAck 即认为通路建立；
    对收到的 Punch 回 PunchAck（可带 Nominate），随后即可发送加密数据。
  - 主机按收到的源地址记录客户端端点，因此客户端在 NAT 后也能工作。

## 4. 应用层包（解密后的载荷）

```
AppPacketHeader { u8 type; u8 flags; u16 reserved; }
```

- `0x10 AuthRequest`：`hdr(4) + authTag[32] + i32 desiredWidth/Height/Fps/
  BitrateKbps/codecPreference/enableHdr`（共 60 字节）。
  `hdr.flags` = 本端能力位：VideoFec 0x80 / InputStateSync 0x40 /
  P2pUpgrade 0x20 / GamepadRumble 0x10 / AdaptiveRoute 0x08。
  **不置 0x80 可避免主机发 FEC 包**。
  `authTag` 用第 2 节的 `authTag32`（不是 bound 版本）。
- `0x11 AuthResponse`：`hdr + i32 accepted + i32 errorCode + char message[96]`。
- `0x12 Ping` / `0x13 Pong`：`hdr + u64 timestampUs + u64 hostTimeUs`，
  客户端约每 250ms 发一次。
- `0x14 Disconnect`；`0x21 VideoIdrRequest`（仅 4 字节头，可重复发两次）。
- `0x20 VideoChunk`：

```
hdr(4) frameId u32 chunkIndex u16 totalChunks u16 codecId u8 isKeyFrame u8
width u16 height u16 colorFlags u8 reserved u8 captureTimeUs u64  // 共 28
payload...
```

  同一 `frameId` 的所有 chunk 拼起来就是该帧编码数据（HEVC/H.264 码流）。
- `0x28 VideoFecChunk`：FEC 校验包（先忽略即可）。
- `0x27 VideoKeyChunkNack`：关键帧缺块时请求重传。
- 输入：

```
InputKey          0x30: hdr + u16 vk + u16 scan + u8 down + u8 extended
InputMouseMove    0x31: hdr + u8 absolute + 3B pad + f32 x + f32 y
InputMouseButton  0x32: hdr + u8 button + u8 down
InputMouseWheel   0x33: hdr + i16 dx + i16 dy
InputTouch        0x37: hdr + u8 count + u8 pad + u16 seq + 10*{u8 id,u8 phase,u16 pad,f32 x,f32 y}
```

- `codecPreference`：0=Auto, 1=H264, 2=HEVC, 3=AV1。
- 所有多字节整数均为小端。

## 5. 联调要点

- 客户端需主动向主机下发的 `candidates` 打洞；主机回包经 NAT 映射返回，
  因此客户端主动打洞即可建立双向通路。
- 主机默认使用 HEVC（`hevc_qsv`）。若客户端设备无 HEVC 硬解，可用
  `codecPreference=1` 请求 H.264。
- 主机与客户端应处于可互通的网络；跨 NAT 时依赖信令下发的候选地址与 STUN。
