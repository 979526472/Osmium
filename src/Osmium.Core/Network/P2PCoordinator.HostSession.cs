using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Services;
using Windows.Win32;

namespace Osmium.Core.Network;

public sealed partial class P2PCoordinator : IDisposable
{
    public Func<IntPtr, bool>? IsRemoteClipboardWindow { get; set; }
    public Func<Func<bool>, Task<bool>>? OnClipboardThread { get; set; }
    public event Action<ClipboardUpdate>? HostClipboardChanged;

    private const string ApprovalTimeoutCode = "APPROVAL_TIMEOUT";

    private const int HostVideoStallTimeoutMs = 8000;
    // 会话刚建立时编码器可能还在初始化（锁屏/切换显示拓扑等），这段宽限期稍长。
    private const int HostVideoStartupGraceMs = 20000;
    private const int HostVideoWatchdogPollMs = 1000;

    private uint? _activeHostDisplaySlot;
    private CancellationTokenSource? _hostVideoWatchdogCts;
    private long _hostVideoWatchdogFrames = -1;
    private long _hostVideoWatchdogLastStatsTickMs;

    private Task RejectTunnelAuthAsync(IncomingConnectEventArgs args, int result)
    {
        bool invalid = result == -1;
        string reason = invalid ? "Tunnel access code verification failed" : "Tunnel authentication timed out";
        _log.Warn($"Rejected incoming connection from {args.ClientDeviceId}: {reason}");
        return _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId,
            invalid ? "INVALID_ACCESS_CODE" : "AUTH_TIMEOUT", reason);
    }

    private void OnIncomingConnect(IncomingConnectEventArgs args)
    {
        // A later preference change may narrow this request, never grant it more access.
        bool viewOnly = args.ViewOnlyRequested || !EffectiveAllowInputControl;
        _ = Task.Run(() => HandleIncomingConnectAsync(args, viewOnly));
    }

    private async Task HandleIncomingConnectAsync(IncomingConnectEventArgs args, bool viewOnly)
    {
        if (args.SessionId.StartsWith(LanSessionPrefix, StringComparison.Ordinal)) return;
        string peerId = DeviceIdentity.NormalizeDeviceId(args.ClientDeviceId);
        using var lifetime = new CancellationTokenSource();
        var pending = new PendingIncomingPeer(peerId, args.ExtendedDisplay, lifetime, args.FileTransferOnly);
        PendingIncomingPeer? previous = null;
        string? rejectionCode = null;
        string rejectionReason = string.Empty;
        lock (_clientLock)
        {
            if (_pendingIncomingPeers.ContainsKey(args.SessionId)) return;
            if (args.FileTransferOnly && _updateHandoff)
            {
                rejectionCode = "HOST_BUSY";
                rejectionReason = "An update is starting";
            }
            else if (!args.FileTransferOnly && IsControllingDeviceLocked(peerId))
            {
                rejectionCode = OsmiumErrorCode.ReverseSession.ToString();
            }
            else if (pending.ReservesControlSlot)
            {
                foreach (var other in _pendingIncomingPeers)
                {
                    if (!other.Value.ReservesControlSlot) continue;
                    if (previous != null || other.Value.PeerId != peerId || !other.Value.HandshakeStarted)
                    {
                        rejectionCode = "HOST_BUSY";
                        rejectionReason = "Another remote control session is already active";
                        break;
                    }
                    previous = other.Value;
                }
            }

            if (rejectionCode == null) _pendingIncomingPeers.Add(args.SessionId, pending);
        }

        if (rejectionCode != null)
        {
            await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, rejectionCode, rejectionReason);
            return;
        }

        try
        {
            if (args.ExtendedDisplay && !args.FileTransferOnly)
            {
                await HandleIncomingExtendedDisplayConnectAsync(args);
            }
            else
            {
                await HandleIncomingHostConnectAsync(args, pending, previous, viewOnly);
            }
        }
        finally
        {
            ReleaseIncomingPeer(args.SessionId, pending);
        }
    }

    private void MarkHostInputStarting(PendingIncomingPeer pending)
    {
        pending.StartingWithInput = true;
        HostSettingsLockChanged?.Invoke();
    }

    private void ReleaseIncomingPeer(string sessionId, PendingIncomingPeer pending)
    {
        lock (_clientLock) _pendingIncomingPeers.Remove(sessionId);
        pending.Released.TrySetResult();
        if (pending.StartingWithInput && !HasActiveHostPipeline) HostSettingsLockChanged?.Invoke();
    }

    private async Task HandleIncomingHostConnectAsync(IncomingConnectEventArgs args,
        PendingIncomingPeer pending, PendingIncomingPeer? previous, bool requestedViewOnly)
    {
        var lifetime = pending.Lifetime.Token;
        string peerId = pending.PeerId;
        try
        {
            if (args.FileTransferOnly && args.RelayOnly)
            {
                await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "FILE_TRANSFER_P2P_REQUIRED",
                    "File transfer requires a direct P2P connection");
                return;
            }
            if (args.FileTransferOnly && (!args.SameAccountVerified || string.IsNullOrWhiteSpace(args.SameAccountAuthSecret) ||
                !args.EnableEncryption || args.WebRtcRequested || args.ViewOnlyRequested || args.ExtendedDisplay || !CanHostStandaloneFiles()))
            {
                await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "FILE_TRANSFER_NOT_ALLOWED",
                    "Standalone file transfer is not authorized");
                return;
            }

            if (!args.FileTransferOnly && !EffectiveAllowRemoteControl)
            {
                await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "REMOTE_DISABLED",
                    "Host disabled remote control");
                return;
            }

            if (!args.FileTransferOnly && HasActiveHostPipeline)
            {
                bool sameController;
                lock (_hostLock)
                {
                    sameController = _activeHostHandle == IntPtr.Zero
                        ? previous != null
                        : string.Equals(_activeHostPeerId, peerId, StringComparison.Ordinal);
                }

                // The same controller is allowed to re-authenticate so it can replace a
                // session that has not hit its keepalive timeout yet. Different devices
                // are still rejected before any authentication work is done.
                if (!sameController)
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "HOST_BUSY",
                        "Another remote control session is already active");
                    return;
                }
            }

            bool relayOnly = !args.FileTransferOnly && (_settings.Settings.RelayOnly || args.RelayOnly);
            // The host enforces its own connection method too: unless it allows the relay, it will
            // neither honour an explicit relay request nor bind a relay when the controller falls
            // back, so "direct only" really means no relay traffic on this machine.
            var hostMode = _settings.Settings.ConnectionMode;
            bool hostRelayAllowed = !args.FileTransferOnly && (hostMode is RemoteConnectionMode.Auto or RemoteConnectionMode.RelayOnly);
            if (args.RelayOnly && !hostRelayAllowed)
            {
                await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "RELAY_NOT_ALLOWED",
                    "Host connection method does not allow the Cloud Relay");
                return;
            }

            bool hostEncrypt = args.FileTransferOnly || args.EncryptionRequired || _settings.Settings.EnableEncryption;
            if (args.EnableEncryption != hostEncrypt)
            {
                await _signaling.SendConnectRejectAsync(
                    args.SessionId,
                    args.ClientDeviceId,
                    "ENCRYPTION_MISMATCH",
                    "Encryption setting mismatch between host and controller");
                return;
            }

            if (!args.SameAccountVerified && _settings.Settings.RequireApprovalDialog &&
                ConfirmIncomingConnectionAsync is { } confirmIncoming)
            {
                using var approvalTimeout = CancellationTokenSource.CreateLinkedTokenSource(lifetime);
                approvalTimeout.CancelAfter(TimeSpan.FromSeconds(20));
                bool allowed = false;
                try
                {
                    requestedViewOnly |= !EffectiveAllowInputControl;
                    allowed = await confirmIncoming(args, requestedViewOnly, approvalTimeout.Token).WaitAsync(approvalTimeout.Token);
                }
                catch (OperationCanceledException) when (approvalTimeout.IsCancellationRequested)
                {
                }

                if (approvalTimeout.IsCancellationRequested)
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId,
                        ApprovalTimeoutCode, string.Empty);
                    return;
                }

                if (!allowed)
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "USER_DECLINED",
                        "Host user declined connection");
                    return;
                }

                if (!EffectiveAllowRemoteControl)
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "REMOTE_DISABLED",
                        "Host disabled remote control");
                    return;
                }
            }

            byte[] sessionToken = Convert.FromHexString(args.SessionId);
            if (sessionToken.Length != 16)
            {
                await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "BAD_TOKEN",
                    "Invalid session token");
                return;
            }

            using var hostEcdh = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
            byte[] hostPubBytes = hostEcdh.PublicKey.ExportSubjectPublicKeyInfo();
            byte[] challengeNonce = RandomNumberGenerator.GetBytes(16);
            byte[] clientPubBytes = Convert.FromBase64String(args.ClientPublicKeyBase64);

            var id = _settings.Identity;
            string primaryCode = args.SameAccountVerified && !string.IsNullOrWhiteSpace(args.SameAccountAuthSecret)
                ? args.SameAccountAuthSecret
                : id.TemporaryAccessCode;
            if (args.FileTransferOnly) primaryCode = FileWorkspaceSignaling.AccessCode(primaryCode);
            byte[] tempTag =
                ComputeAccessAuthTag(primaryCode, sessionToken, challengeNonce, clientPubBytes, hostPubBytes);
            bool hasFixed = !args.FileTransferOnly && id.UseFixedAccessCode && !string.IsNullOrWhiteSpace(id.FixedAccessCode);
            byte[] fixedTag = hasFixed
                ? ComputeAccessAuthTag(id.FixedAccessCode, sessionToken, challengeNonce, clientPubBytes, hostPubBytes)
                : new byte[32];
            byte[] audioSessionToken = DeriveAudioSessionToken(sessionToken);
            byte[]? aesKey = null;
            IntPtr transport = IntPtr.Zero;
            IntPtr audioTransport = IntPtr.Zero;
            Task<(IntPtr Handle, string CandidatesJson)>? preTransportTask = null;
            Task<(IntPtr Handle, string CandidatesJson)>? preAudioTransportTask = null;
            CloudRelayTransport? hostRelay = null;
            CloudRelayTransport? hostAudioRelay = null;
            CancellationTokenSource? hostAudioCts = null;
            Task? hostAudioTask = null;
            var hostAudioAttachLock = new object();
            IntPtr activeHostHandleForAudio = IntPtr.Zero;
            bool audioTransportReady = false;
            bool audioTransportAttached = false;
            WebRtcPeerTransport? hostWebRtc = null;
            bool startedHost = false;
            IntPtr startingHostHandle = IntPtr.Zero;
            uint? startingDisplaySlot = null;
            int nativeHostEnded = 0;

            var authTcs =
                new TaskCompletionSource<ConnectAuthEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var bridgeReadyTcs =
                new TaskCompletionSource<BridgeReadyEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var relayFallbackTcs =
                new TaskCompletionSource<RelayFallbackEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var webrtcOfferTcs =
                new TaskCompletionSource<WebRtcSdpEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var earlyWebRtcIce = new List<WebRtcIceEventArgs>();
            var earlyIceLock = new object();

            void OnAuth(ConnectAuthEventArgs a)
            {
                if (a.SessionId == args.SessionId) authTcs.TrySetResult(a);
            }

            void OnBridgeReady(BridgeReadyEventArgs br)
            {
                if (br.SessionId == args.SessionId) bridgeReadyTcs.TrySetResult(br);
            }

            void OnRelayFallback(RelayFallbackEventArgs rf)
            {
                if (rf.SessionId == args.SessionId &&
                    !string.Equals(rf.Channel, "audio", StringComparison.OrdinalIgnoreCase))
                {
                    relayFallbackTcs.TrySetResult(rf);
                }
            }

            void OnWebRtcOffer(WebRtcSdpEventArgs offer)
            {
                if (offer.SessionId == args.SessionId) webrtcOfferTcs.TrySetResult(offer);
            }

            void OnWebRtcIce(WebRtcIceEventArgs ice)
            {
                if (ice.SessionId != args.SessionId) return;
                WebRtcPeerTransport? rtc;
                lock (earlyIceLock)
                {
                    rtc = hostWebRtc;
                    if (rtc == null)
                    {
                        earlyWebRtcIce.Add(ice);
                        return;
                    }
                }

                rtc.AddRemoteIceCandidate(ice.Candidate, ice.SdpMid, ice.SdpMLineIndex);
            }

            _signaling.ConnectAuthReceived += OnAuth;
            _signaling.BridgeReady += OnBridgeReady;
            if (!args.FileTransferOnly) _signaling.RelayFallbackReceived += OnRelayFallback;
            _signaling.WebRtcOfferReceived += OnWebRtcOffer;
            _signaling.WebRtcIceReceived += OnWebRtcIce;

            int transportRoute = 0;
            var epSb = new StringBuilder(128);
            OsmiumClientConfig negotiatedProfile;
            bool bridgeReadyReached = false;
            try
            {
                pending.HandshakeStarted = true;
                requestedViewOnly |= !EffectiveAllowInputControl;
                await _signaling.SendConnectChallengeAsync(
                    args.SessionId,
                    args.ClientDeviceId,
                    Convert.ToBase64String(hostPubBytes),
                    (args.FileTransferOnly ? FileWorkspaceSignaling.ChallengePrefix : "") + Convert.ToBase64String(challengeNonce),
                    hostEncrypt,
                    relayOnly: relayOnly, viewOnly: !args.FileTransferOnly && requestedViewOnly);

                var (stunHost, stunPort) = relayOnly ? (null, (ushort)0) : GetStunEndpoint();
                if (!relayOnly && _settings.Settings.StunPortOverride <= 0 &&
                    !string.IsNullOrWhiteSpace(args.StunHost) && args.StunPort > 0)
                {
                    (stunHost, stunPort) = (args.StunHost, args.StunPort);
                }

                bool warmVideo = !args.FileTransferOnly && !args.WebRtcRequested && !args.ExtendedDisplay;
                if (warmVideo && args.SameAccountVerified) PrepareVideoAdapter(_settings.Settings.PreferredEncoderGpuId);
                bool interfaceOnly = !args.FileTransferOnly && !args.WebRtcRequested && !relayOnly &&
                    hostMode == RemoteConnectionMode.DirectOnly;
                preTransportTask = Task.Run(() => CreateSessionTransport(stunHost, stunPort, interfaceOnly));
                if (!args.FileTransferOnly && (args.WebRtcRequested || !args.MultiplexedAudioOnly))
                    preAudioTransportTask = preTransportTask.ContinueWith(
                        _ => CreateSessionTransport(stunHost, stunPort, interfaceOnly),
                        TaskScheduler.Default);

                ConnectAuthEventArgs authMsg;
                using (var authTimeout = CancellationTokenSource.CreateLinkedTokenSource(lifetime))
                using (authTimeout.Token.Register(() => authTcs.TrySetCanceled()))
                {
                    authTimeout.CancelAfter(TimeSpan.FromSeconds(15));
                    try
                    {
                        authMsg = await authTcs.Task;
                    }
                    catch (OperationCanceledException) when (!lifetime.IsCancellationRequested)
                    {
                        _log.Warn($"Timed out waiting for access code auth from {args.ClientDeviceId}");
                        return;
                    }
                }

                byte[] receivedTag;
                try
                {
                    receivedTag = Convert.FromBase64String(authMsg.AuthTagBase64);
                }
                catch
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "INVALID_ACCESS_CODE",
                        "Invalid remote access code");
                    return;
                }

                byte[] expectedTemp = tempTag;
                byte[] expectedFixed = fixedTag;
                if (authMsg.BoundAuth || args.FileTransferOnly)
                {
                    aesKey = DeriveSessionAesKey(hostEcdh, clientPubBytes, sessionToken);
                    expectedTemp = BindSignalingAuthTag(aesKey, tempTag);
                    if (hasFixed) expectedFixed = BindSignalingAuthTag(aesKey, fixedTag);
                }
                bool tagMatched = receivedTag.Length == 32 &&
                                  (CryptographicOperations.FixedTimeEquals(receivedTag, expectedTemp) ||
                                   (hasFixed && CryptographicOperations.FixedTimeEquals(receivedTag, expectedFixed)));
                if (!tagMatched)
                {
                    _log.Warn($"Rejected incoming connection from {args.ClientDeviceId}: invalid access code");
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "INVALID_ACCESS_CODE",
                        "Invalid remote access code");
                    return;
                }

                lifetime.ThrowIfCancellationRequested();
                if (warmVideo && !args.SameAccountVerified) PrepareVideoAdapter(_settings.Settings.PreferredEncoderGpuId);
                if (previous != null && !previous.Released.Task.IsCompleted)
                {
                    // The new request is authenticated. Let the previous attempt finish releasing
                    // the shared capture and input resources before starting this one.
                    CancelSessionLifetime(previous.Lifetime);
                    await previous.Released.Task.WaitAsync(lifetime);
                }

                if (!args.FileTransferOnly && HasActiveHostPipeline)
                {
                    string? staleSessionId;
                    bool sameController;
                    lock (_hostLock)
                    {
                        sameController = _activeHostHandle != IntPtr.Zero &&
                                         string.Equals(_activeHostPeerId, peerId, StringComparison.Ordinal);
                        staleSessionId = _activeHostSessionId;
                    }

                    if (!sameController)
                    {
                        await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "HOST_BUSY",
                            "Another remote control session is already active");
                        return;
                    }

                    // The controller already proved it owns the access code. Its previous
                    // session can be stuck waiting for the 15-35 second peer keepalive
                    // timeout after a media path drop, so replace it with this new session.
                    _log.Info($"Controller {peerId} reconnected; replacing host session {staleSessionId}");
                    StopHostSession(notifyPeer: true,
                        notifyEndedReason: "Controller reconnected with a new session",
                        expectedSessionId: staleSessionId);
                    if (HasActiveHostPipeline)
                    {
                        await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "HOST_BUSY",
                            "Another remote control session is already active");
                        return;
                    }
                }

                string localCandidatesJson;
                string localAudioCandidatesJson = "[]";
                using (var probeTimeout = new CancellationTokenSource(GetEffectiveProbeTimeout()))
                {
                    var videoProbe = preTransportTask;
                    preTransportTask = null;
                    (transport, localCandidatesJson) =
                        await CompleteTransportProbeAsync(videoProbe, relayOnly, probeTimeout.Token);
                    var audioProbe = preAudioTransportTask;
                    preAudioTransportTask = null;
                    if (audioProbe != null)
                        (audioTransport, localAudioCandidatesJson) =
                            await CompleteTransportProbeAsync(audioProbe, relayOnly, probeTimeout.Token);
                }

                if (transport == IntPtr.Zero)
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "TRANSPORT_ERROR",
                        "Host failed to bind UDP socket");
                    return;
                }


                string advertisedVideo = relayOnly ? "[]" : localCandidatesJson;
                string? advertisedAudio = audioTransport == IntPtr.Zero ? null : relayOnly ? "[]" : localAudioCandidatesJson;
                if (!await _signaling.SendConnectAuthVerifiedAsync(
                        args.SessionId,
                        args.ClientDeviceId,
                        AppVersionInfo.Current,
                        args.WebRtcRequested ? null : advertisedVideo,
                        args.WebRtcRequested ? null : advertisedAudio, fileWorkspace: args.FileTransferOnly))
                {
                    return;
                }


                bool reliableUnderlying = false;
                if (args.WebRtcRequested)
                {
                    if (relayOnly)
                    {
                        await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId,
                            "TRANSPORT_ERROR", "Cloud relay only mode does not support WebRTC clients");
                        return;
                    }

                    bridgeReadyReached = true;
                    aesKey ??= DeriveSessionAesKey(hostEcdh, clientPubBytes, sessionToken);
                    if (audioTransport != IntPtr.Zero)
                    {
                        byte[] audioAesKey = DeriveAudioAesKey(aesKey);
                        try
                        {
                            NativeMethods.Osmium_SetTransportEncryption(audioTransport, hostEncrypt ? 1 : 0);
                            if (hostEncrypt)
                            {
                                NativeMethods.Osmium_SetTransportKey(audioTransport, audioAesKey);
                            }

                            NativeMethods.Osmium_SetTransportKcpEnabled(audioTransport, 0);
                        }
                        finally
                        {
                            CryptographicOperations.ZeroMemory(audioAesKey);
                        }
                    }

                    string rtcStunHost = !string.IsNullOrWhiteSpace(args.StunHost)
                        ? args.StunHost
                        : (stunHost ?? string.Empty);
                    ushort rtcStunPort = args.StunPort > 0 ? args.StunPort : stunPort;

                    var rtc = new WebRtcPeerTransport(transport, audioTransport, _signaling, args.SessionId, _log);
                    if (!rtc.InitializePeerConnection(rtcStunHost, rtcStunPort, sessionToken, audioSessionToken))
                    {
                        rtc.Dispose();
                        await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "TRANSPORT_ERROR",
                            "Host failed to initialize WebRTC transport");
                        return;
                    }

                    audioTransportReady = audioTransport != IntPtr.Zero;

                    List<WebRtcIceEventArgs> bufferedIce;
                    lock (earlyIceLock)
                    {
                        hostWebRtc = rtc;
                        bufferedIce = [.. earlyWebRtcIce];
                        earlyWebRtcIce.Clear();
                    }

                    foreach (var ice in bufferedIce)
                    {
                        rtc.AddRemoteIceCandidate(ice.Candidate, ice.SdpMid, ice.SdpMLineIndex);
                    }

                    WebRtcSdpEventArgs offer;
                    using (var offerTimeout = CancellationTokenSource.CreateLinkedTokenSource(lifetime))
                    using (offerTimeout.Token.Register(() => webrtcOfferTcs.TrySetCanceled()))
                    {
                        offerTimeout.CancelAfter(TimeSpan.FromSeconds(18));
                        try
                        {
                            offer = await webrtcOfferTcs.Task;
                        }
                        catch (OperationCanceledException) when (!lifetime.IsCancellationRequested)
                        {
                            _log.Warn($"Timed out waiting for WebRTC offer for session {args.SessionId}");
                            return;
                        }
                    }

                    lifetime.ThrowIfCancellationRequested();
                    string? answerSdp = await rtc.HandleRemoteOfferAndCreateAnswerAsync(offer.Sdp);
                    lifetime.ThrowIfCancellationRequested();
                    if (string.IsNullOrWhiteSpace(answerSdp))
                    {
                        await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "TRANSPORT_ERROR",
                            "Host failed to generate WebRTC answer");
                        return;
                    }

                    await _signaling.SendWebRtcAnswerAsync(args.SessionId, answerSdp);

                    bool rtcReady = await rtc.WaitForChannelsReadyAsync(18000, lifetime);
                    if (!rtcReady)
                    {
                        _log.Warn($"WebRTC P2P channels failed to open for session {args.SessionId}");
                        return;
                    }

                    transportRoute = 3;
                    reliableUnderlying = true;
                    epSb.Clear();
                    epSb.Append(rtc.EndpointLabel);

                    NativeMethods.Osmium_SetTransportEncryption(transport, hostEncrypt ? 1 : 0);
                    if (hostEncrypt)
                    {
                        NativeMethods.Osmium_SetTransportKey(transport, aesKey);
                    }

                    NativeMethods.Osmium_SetTransportKcpEnabled(transport, 0);

                    lifetime.ThrowIfCancellationRequested();
                    int rtcAuthOk = NativeMethods.Osmium_WaitClientAuthHost(
                        transport,
                        tempTag,
                        fixedTag,
                        hasFixed ? 1 : 0,
                        12000,
                        out negotiatedProfile);

                    CryptographicOperations.ZeroMemory(aesKey);
                    aesKey = null;

                    lifetime.ThrowIfCancellationRequested();
                    if (rtcAuthOk != 1)
                    {
                        await RejectTunnelAuthAsync(args, rtcAuthOk);
                        return;
                    }
                }
                else
                {
                    BridgeReadyEventArgs bridge;
                    using (var bridgeTimeout = CancellationTokenSource.CreateLinkedTokenSource(lifetime))
                    using (bridgeTimeout.Token.Register(() => bridgeReadyTcs.TrySetCanceled()))
                    {
                        bridgeTimeout.CancelAfter(TimeSpan.FromSeconds(18));
                        try
                        {
                            while (!bridgeReadyTcs.Task.IsCompleted && !bridgeTimeout.IsCancellationRequested)
                            {
                                using var retryDelayCts =
                                    CancellationTokenSource.CreateLinkedTokenSource(bridgeTimeout.Token);
                                var retryDelay = Task.Delay(TimeSpan.FromSeconds(4), retryDelayCts.Token);
                                var step = await Task.WhenAny(bridgeReadyTcs.Task, retryDelay);
                                if (step == bridgeReadyTcs.Task)
                                {
                                    retryDelayCts.Cancel();
                                    break;
                                }

                                if (!bridgeTimeout.IsCancellationRequested)
                                {
                                    if (!await _signaling.SendBridgeCandidatesAsync(
                                            args.SessionId,
                                            advertisedVideo, advertisedAudio,
                                            bridgeTimeout.Token, fileWorkspace: args.FileTransferOnly)) return;
                                }
                            }

                            bridge = await bridgeReadyTcs.Task;
                            bridgeReadyReached = true;
                        }
                        catch (OperationCanceledException) when (!lifetime.IsCancellationRequested)
                        {
                            _log.Warn($"Timed out waiting for bridge candidates for session {args.SessionId}");
                            return;
                        }
                    }

                    aesKey ??= DeriveSessionAesKey(hostEcdh, clientPubBytes, sessionToken);

                    NativeMethods.Osmium_SetNatPunchConservative(_settings.Settings.ConservativeNatPunch ? 1 : 0);
                    NativeMethods.Osmium_SetTransportPunchHint(transport, bridge.PunchDelayMs,
                        bridge.SamePublicNetwork ? 1 : 0);
                    if (audioTransport != IntPtr.Zero)
                    {
                        NativeMethods.Osmium_SetTransportPunchHint(audioTransport, 0, bridge.SamePublicNetwork ? 1 : 0);
                    }

                    var videoPunchDoneTcs =
                        new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
                    bool hasSymmetricNat =
                        localCandidatesJson.Contains("\"nat-s", StringComparison.Ordinal) ||
                        (!string.IsNullOrWhiteSpace(bridge.CandidatesJson) &&
                         bridge.CandidatesJson.Contains("\"nat-s", StringComparison.Ordinal));
                    bool bothHardSym =
                        localCandidatesJson.Contains("\"nat-sh\"", StringComparison.Ordinal) &&
                        !string.IsNullOrWhiteSpace(bridge.CandidatesJson) &&
                        bridge.CandidatesJson.Contains("\"nat-sh\"", StringComparison.Ordinal);


                    if (audioTransport != IntPtr.Zero && bridge.SeparateAudioNegotiated)
                    {
                        byte[] audioAesKey = DeriveAudioAesKey(aesKey);
                        try
                        {
                            NativeMethods.Osmium_SetTransportEncryption(audioTransport, hostEncrypt ? 1 : 0);
                            if (hostEncrypt)
                            {
                                NativeMethods.Osmium_SetTransportKey(audioTransport, audioAesKey);
                            }

                            NativeMethods.Osmium_SetTransportKcpEnabled(audioTransport, 0);
                        }
                        finally
                        {
                            CryptographicOperations.ZeroMemory(audioAesKey);
                        }

                        hostAudioCts = new CancellationTokenSource();
                        CancellationToken audioCt = hostAudioCts.Token;
                        string sidForAudio = args.SessionId;
                        IntPtr audioTxLocal = audioTransport;
                        hostAudioTask = Task.Run(async () =>
                        {
                            var audioFbTcs = new TaskCompletionSource<RelayFallbackEventArgs>(
                                TaskCreationOptions.RunContinuationsAsynchronously);

                            void OnAudioFb(RelayFallbackEventArgs rf)
                            {
                                if (rf.SessionId == sidForAudio &&
                                    string.Equals(rf.Channel, "audio", StringComparison.OrdinalIgnoreCase))
                                {
                                    audioFbTcs.TrySetResult(rf);
                                }
                            }

                            _signaling.RelayFallbackReceived += OnAudioFb;
                            try
                            {
                                if (!relayOnly && !audioCt.IsCancellationRequested)
                                {
                                    int staggerMs = hasSymmetricNat ? 5500 : 80;
                                    try
                                    {
                                        await Task.WhenAny(videoPunchDoneTcs.Task, Task.Delay(staggerMs, audioCt));
                                    }
                                    catch (OperationCanceledException)
                                    {
                                        return;
                                    }
                                }

                                bool videoDirectSucceeded =
                                    videoPunchDoneTcs.Task.IsCompletedSuccessfully && videoPunchDoneTcs.Task.Result;
                                int aRoute = 0;
                                var aEpSb = new StringBuilder(128);
                                int aPunchOk = 0;
                                bool skipDirectAudio =
                                    relayOnly || localAudioCandidatesJson == "[]" ||
                                    string.IsNullOrWhiteSpace(bridge.AudioCandidatesJson) ||
                                    bridge.AudioCandidatesJson == "[]" || (bothHardSym && !videoDirectSucceeded);
                                if (bothHardSym && !videoDirectSucceeded && !relayOnly)
                                {
                                    _log.Info(
                                        "Host skipping direct audio punch after failed double-hard-symmetric video punch to avoid extra router NAT pressure");
                                }

                                int maxAudioAttempts = bothHardSym ? 1 : GetEffectiveP2pMaxAttempts();
                                int audioPunchTimeoutMs = GetEffectiveP2pPunchTimeoutMs();
                                if (!skipDirectAudio)
                                {
                                    for (int aAttempt = 1;
                                         aAttempt <= maxAudioAttempts && !audioCt.IsCancellationRequested;
                                         aAttempt++)
                                    {
                                        aEpSb.Clear();
                                        aPunchOk = NativeMethods.Osmium_ConnectPeerP2P(
                                            audioTxLocal,
                                            audioSessionToken,
                                            2,
                                            bridge.AudioCandidatesJson,
                                            audioPunchTimeoutMs,
                                            out aRoute,
                                            aEpSb,
                                            aEpSb.Capacity);
                                        if (aPunchOk != 0 || audioFbTcs.Task.IsCompleted) break;
                                    }
                                }

                                bool aReady = aPunchOk != 0;
                                if (!aReady && !hostRelayAllowed)
                                {
                                    _log.Info("Host independent audio skipped: connection method forbids the Cloud Relay");
                                }

                                bool CanUseAudioRelay() => NativeMethods.Osmium_GetTransportRoute(transport) != 1;
                                if (!aReady && hostRelayAllowed && !audioCt.IsCancellationRequested && CanUseAudioRelay())
                                {
                                    try
                                    {
                                        if (!skipDirectAudio || string.IsNullOrWhiteSpace(bridge.AudioRelayToken))
                                        {
                                            await _signaling.SendRelayFallbackAsync(sidForAudio, "audio");
                                        }
                                    }
                                    catch
                                    {
                                    }

                                    RelayFallbackEventArgs? allocation = null;
                                    string arToken = bridge.AudioRelayToken;
                                    string arPath = string.IsNullOrWhiteSpace(bridge.AudioRelayPath)
                                        ? "/relay-audio"
                                        : bridge.AudioRelayPath;
                                    if (string.IsNullOrWhiteSpace(arToken))
                                    {
                                        try
                                        {
                                            var rf = allocation = await _signaling.WaitForRelayAllocationAsync(
                                                audioFbTcs.Task, sidForAudio, "audio", audioCt);
                                            arToken = rf.AudioRelayToken;
                                            if (!string.IsNullOrWhiteSpace(rf.AudioRelayPath))
                                                arPath = rf.AudioRelayPath;
                                        }
                                        catch
                                        {
                                        }
                                    }

                                    if (!string.IsNullOrWhiteSpace(arToken) && !audioCt.IsCancellationRequested)
                                    {
                                        string sigNorm = SignalingClient.NormalizeServerUrl(
                                            _settings.Settings.SignalingServerUrl);
                                        var relayUri = CloudRelayTransport.BuildRelayUri(
                                            sigNorm, arPath, sidForAudio, "host", arToken);
                                        var aRelay = new CloudRelayTransport(audioTxLocal, "Audio Relay", _log);
                                        bool relayOk = await aRelay.ConnectAndBindAsync(
                                            relayUri, audioSessionToken, 2, GetEffectiveRelayConnectTimeoutMs(), audioCt, _signaling,
                                            allocation, canOpen: CanUseAudioRelay);
                                        if (relayOk && !audioCt.IsCancellationRequested)
                                        {
                                            lock (_hostLock)
                                            {
                                                if (_activeHostAudioTransport == audioTxLocal)
                                                {
                                                    _activeHostAudioRelay = aRelay;
                                                }
                                                else
                                                {
                                                    hostAudioRelay = aRelay;
                                                }
                                            }

                                            aReady = true;
                                            _log.Info($"Host independent audio connected via {arPath}");
                                        }
                                        else
                                        {
                                            aRelay.Dispose();
                                        }
                                    }
                                }
                                else if (aReady)
                                {
                                    _log.Info($"Host independent audio connected direct (route={aRoute}, ep={aEpSb})");
                                }

                                if (aReady && !audioCt.IsCancellationRequested)
                                {
                                    IntPtr attachTarget = IntPtr.Zero;
                                    lock (hostAudioAttachLock)
                                    {
                                        audioTransportReady = true;
                                        if (activeHostHandleForAudio != IntPtr.Zero && !audioTransportAttached)
                                        {
                                            attachTarget = activeHostHandleForAudio;
                                            audioTransportAttached = true;
                                        }
                                    }

                                    if (attachTarget != IntPtr.Zero)
                                    {
                                        _hostNativeHandleLock.EnterReadLock();
                                        try
                                        {
                                            bool stillActive;
                                            lock (_hostLock) stillActive = (_activeHostHandle == attachTarget);
                                            if (stillActive)
                                            {
                                                NativeMethods.Osmium_AttachHostAudioTransport(attachTarget,
                                                    audioTxLocal);
                                            }
                                        }
                                        finally
                                        {
                                            _hostNativeHandleLock.ExitReadLock();
                                        }
                                    }
                                }
                            }
                            catch (Exception ex)
                            {
                                _log.Warn($"Host independent audio setup failed (video unaffected): {ex.Message}");
                            }
                            finally
                            {
                                _signaling.RelayFallbackReceived -= OnAudioFb;
                            }
                        }, CancellationToken.None);
                    }

                    bool skipDirectVideo = relayOnly || localCandidatesJson == "[]" ||
                                           string.IsNullOrWhiteSpace(bridge.CandidatesJson) ||
                                           bridge.CandidatesJson == "[]";
                    int maxDirectAttempts = GetEffectiveP2pMaxAttempts();
                    int p2pPunchTimeoutMs = GetEffectiveP2pPunchTimeoutMs();
                    async Task<bool> TryDirectVideoAsync()
                    {
                        int punchOk = 0;
                        for (int attempt = 1; !skipDirectVideo && attempt <= maxDirectAttempts; attempt++)
                        {
                            if (attempt > 1)
                            {
                                try
                                {
                                    await _signaling.SendBridgeCandidatesAsync(args.SessionId, advertisedVideo,
                                        advertisedAudio, lifetime, fileWorkspace: args.FileTransferOnly);
                                }
                                catch
                                {
                                }
                            }

                            long attemptStartMs = Environment.TickCount64;
                            epSb.Clear();
                            punchOk = await Task.Run(() => NativeMethods.Osmium_ConnectPeerP2P(
                                transport,
                                sessionToken,
                                2,
                                bridge.CandidatesJson,
                                p2pPunchTimeoutMs,
                                out transportRoute,
                                epSb,
                                epSb.Capacity));

                            if (punchOk != 0)
                            {
                                _log.Info(
                                    $"Host video direct P2P succeeded (attempt={attempt}, route={transportRoute}, ep={epSb})");
                                break;
                            }

                            if (Environment.TickCount64 - attemptStartMs < 200 || relayFallbackTcs.Task.IsCompleted)
                            {
                                break;
                            }
                        }
                        return punchOk != 0;
                    }

                    NativeMethods.Osmium_SetTransportEncryption(transport, hostEncrypt ? 1 : 0);
                    if (hostEncrypt)
                    {
                        NativeMethods.Osmium_SetTransportKey(transport, aesKey);
                    }

                    async Task<bool> SwitchHostToCloudRelayAsync()
                    {
                        if (NativeMethods.Osmium_GetTransportRoute(transport) == 1) return false;
                        if (!hostRelayAllowed)
                        {
                            _log.Warn(
                                $"Host connection method {hostMode} forbids the Cloud Relay; ending session {args.SessionId}");
                            _ = _signaling.SendSessionEndAsync(args.SessionId, args.ClientDeviceId,
                                "HOST_RELAY_BLOCKED", role: "host");
                            return false;
                        }

                        try
                        {
                            if (string.IsNullOrWhiteSpace(bridge.RelayToken) && !relayFallbackTcs.Task.IsCompleted)
                            {
                                await _signaling.SendRelayFallbackAsync(args.SessionId);
                            }
                        }
                        catch
                        {
                        }

                        RelayFallbackEventArgs? allocation = null;
                        string rToken = bridge.RelayToken;
                        string rPath = string.IsNullOrWhiteSpace(bridge.RelayPath) ? "/relay" : bridge.RelayPath;
                        if (string.IsNullOrWhiteSpace(rToken))
                        {
                            try
                            {
                                var rf = allocation = await _signaling.WaitForRelayAllocationAsync(
                                    relayFallbackTcs.Task, args.SessionId, "video", lifetime);
                                rToken = rf.RelayToken;
                                if (!string.IsNullOrWhiteSpace(rf.RelayPath)) rPath = rf.RelayPath;
                            }
                            catch
                            {
                            }
                        }

                        if (string.IsNullOrWhiteSpace(rToken)) return false;

                        hostRelay?.Dispose();
                        string sigNorm = SignalingClient.NormalizeServerUrl(_settings.Settings.SignalingServerUrl);
                        var relayUri =
                            CloudRelayTransport.BuildRelayUri(sigNorm, rPath, args.SessionId, "host", rToken);
                        hostRelay = new CloudRelayTransport(transport, "Relay", _log);
                        bool relayOk = await hostRelay.ConnectAndBindAsync(relayUri, sessionToken, 2,
                            GetEffectiveRelayConnectTimeoutMs(), lifetime, _signaling, allocation);
                        if (!relayOk)
                        {
                            hostRelay.Dispose();
                            hostRelay = null;
                            return false;
                        }

                        transportRoute = 4;
                        epSb.Clear();
                        epSb.Append(hostRelay.EndpointLabel);
                        bool allowUpgrade = GetEffectiveRelayAutoUpgrade(relayOnly);
                        var (upgStunHost, upgStunPort) = allowUpgrade ? GetStunEndpoint() : (null, (ushort)0);
                        NativeMethods.Osmium_ConfigureTransportP2pUpgrade(
                            transport,
                            allowUpgrade ? 1 : 0,
                            upgStunHost,
                            upgStunPort,
                            GetEffectiveRelayUpgradeInitialDelayMs(),
                            GetEffectiveRelayUpgradeIntervalMs());
                        return true;
                    }

                    bool punched = false;
                    try
                    {
                        punched = await TryDirectVideoAsync();
                    }
                    finally
                    {
                        videoPunchDoneTcs.TrySetResult(punched);
                    }

                    bool connected = punched || (!args.FileTransferOnly && await SwitchHostToCloudRelayAsync());

                    if (args.FileTransferOnly && (!connected || !IsFileWorkspaceP2p(transport)))
                    {
                        await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId,
                            "FILE_TRANSFER_P2P_REQUIRED", "File transfer requires a direct P2P connection");
                        return;
                    }
                    if (!connected)
                    {
                        _log.Warn(skipDirectVideo
                            ? $"Host failed to connect to Cloud Relay for {args.ClientDeviceId}"
                            : $"Host failed both direct P2P and Cloud Relay for {args.ClientDeviceId}");
                        return;
                    }

                    bool effectiveKcp = !args.FileTransferOnly && bridge.KcpEnabled && transportRoute != 4 && GetEffectiveKcpAllowed();
                    NativeMethods.Osmium_SetTransportKcpEnabled(transport, effectiveKcp ? 1 : 0);

                    int hostAuthTimeoutMs = transportRoute == 4
                        ? 12000
                        : (relayFallbackTcs.Task.IsCompleted ? 2500 : 5500);
                    lifetime.ThrowIfCancellationRequested();
                    int authOk = NativeMethods.Osmium_WaitClientAuthHost(
                        transport,
                        tempTag,
                        fixedTag,
                        hasFixed ? 1 : 0,
                        hostAuthTimeoutMs,
                        out negotiatedProfile);

                    lifetime.ThrowIfCancellationRequested();
                    if (!args.FileTransferOnly && authOk == 0 && transportRoute is 2 or 3)
                    {
                        if (await SwitchHostToCloudRelayAsync())
                        {
                            effectiveKcp = false;
                            NativeMethods.Osmium_SetTransportKcpEnabled(transport, 0);
                            lifetime.ThrowIfCancellationRequested();
                            authOk = NativeMethods.Osmium_WaitClientAuthHost(
                                transport,
                                tempTag,
                                fixedTag,
                                hasFixed ? 1 : 0,
                                12000,
                                out negotiatedProfile);
                        }
                    }

                    CryptographicOperations.ZeroMemory(aesKey);
                    aesKey = null;

                    lifetime.ThrowIfCancellationRequested();
                    if (authOk != 1)
                    {
                        await RejectTunnelAuthAsync(args, authOk);
                        return;
                    }

                    reliableUnderlying = transportRoute == 4 || effectiveKcp;
                }

                var s = _settings.Settings;
                if (args.FileTransferOnly)
                {
                    bool Allowed() => !lifetime.IsCancellationRequested && CanHostStandaloneFiles();
                    if (!IsFileWorkspaceP2p(transport)) return;
                    using var files = CreateFileWorkspaceChannel(transport, controller: false);
                    using var workspace = FileWorkspace.ForHost(files,
                        Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                        () => true, Allowed, Allowed);
                    bridgeReadyReached = false;
                    bool interrupted = false;
                    try { interrupted = await PumpFileWorkspaceAsync(transport, files, Allowed, lifetime); }
                    finally
                    {
                        await _signaling.SendSessionEndAsync(args.SessionId, args.ClientDeviceId,
                            interrupted ? "NETWORK_PATH_LOST" : "File transfer closed", role: "host");
                    }
                    return;
                }

                bool isWebClient = args.WebRtcRequested ||
                                   string.Equals(args.ClientName, "Osmium Web", StringComparison.Ordinal);
                var hostCfg = CreateHostCaptureConfig(s, requestedViewOnly, isWebClient);
                bool viewOnly = hostCfg.AllowInputControl == 0;
                if (!viewOnly) MarkHostInputStarting(pending);

                AuxTransferChannel? auxChannel = new AuxTransferChannel(
                    isController: false,
                    sendRaw: (data, len) =>
                    {
                        _hostNativeHandleLock.EnterReadLock();
                        try
                        {
                            IntPtr h;
                            lock (_hostLock) h = _activeHostSessionId == args.SessionId ? _activeHostHandle : IntPtr.Zero;
                            if (h == IntPtr.Zero) return false;
                            return NativeMethods.Osmium_HostSendAuxData(h, data, len) != 0;
                        }
                        finally
                        {
                            _hostNativeHandleLock.ExitReadLock();
                        }
                    },
                    log: _log,
                    reliableUnderlyingTransport: reliableUnderlying);

                if (hostEncrypt && !viewOnly && ConfirmPortMappingAsync is { } confirmMapping)
                {
                    string peer = string.IsNullOrWhiteSpace(args.ClientName)
                        ? DeviceIdentity.FormatDeviceId(args.ClientDeviceId)
                        : args.ClientName;
                    var confirmShell = ConfirmShellAsync;
                    auxChannel.EnablePortMappingHost((address, port, cancellation) =>
                        confirmMapping(peer, address, port, cancellation), confirmShell == null ? null :
                        async (direct, cancellation) =>
                        {
                            if (direct && !IsCurrentShellHostSession()) return false;
                            return await confirmShell(peer, direct, cancellation).ConfigureAwait(false) &&
                                (!direct || IsCurrentShellHostSession());
                        });
                    bool IsCurrentShellHostSession()
                    {
                        lock (_hostLock)
                            return _activeHostSessionId == args.SessionId && _hostSessionEstablished &&
                                EffectiveAllowInputControl;
                    }
                }

                auxChannel.GetHostAllowsFileTransfer = () =>
                    !viewOnly && EffectiveAllowInputControl && _settings.Settings.HostAllowFileTransfer;

                auxChannel.ValidateIncomingTransfer = (type, totalBytes) =>
                {
                    if (viewOnly || !EffectiveAllowInputControl) return AuxTransferRejectReason.Disabled;

                    if (type == AuxTransferType.FileBatch)
                    {
                        if (!_settings.Settings.HostAllowFileTransfer || !_hostRemoteFileTransferEnabled)
                            return AuxTransferRejectReason.Disabled;

                        var dir = (FileTransferDirection)_hostRemoteFileTransferDirection;
                        if (dir == FileTransferDirection.HostToControllerOnly)
                            return AuxTransferRejectReason.DirectionNotAllowed;

                        long maxFiles = (long)Math.Clamp(_hostRemoteMaxFileTransferMb, 1, 4096) * 1024 * 1024 +
                                        4L * 1024 * 1024;
                        return totalBytes <= maxFiles
                            ? AuxTransferRejectReason.None
                            : AuxTransferRejectReason.TooLarge;
                    }

                    return AuxTransferRejectReason.Disabled;
                };

                if (!viewOnly) BindHostClipboard(auxChannel, lan: false);

                _hostStatsDelegate = (in OsmiumHostStats stats) =>
                {
                    RecordHostVideoStats(in stats);
                };
                _hostEndedDelegate = (code, msg) =>
                {
                    Volatile.Write(ref nativeHostEnded, 1);
                    _log.Info($"Host session ended ({code}): {msg}");
                    _ = Task.Run(() => StopHostSession(notifyPeer: true, notifyEndedReason: msg,
                        expectedSessionId: args.SessionId));
                };
                _hostDriverConfirmDelegate = actionType =>
                {
                    if (ConfirmDriverActionAsync == null) return 0;
                    try
                    {
                        bool isInstall = actionType == 1;
                        var task = ConfirmDriverActionAsync(isInstall, args.ClientName);
                        if (task.Wait(45000))
                        {
                            return task.Result ? 1 : 0;
                        }

                        return 0;
                    }
                    catch
                    {
                        return 0;
                    }
                };
                _hostAuxDataDelegate = (dataPtr, length) =>
                {
                    if (dataPtr == IntPtr.Zero || length <= 0) return;
                    var ch = Volatile.Read(ref _hostAuxChannel);
                    if (!ReferenceEquals(ch, auxChannel)) return;
                    byte[] copy = new byte[length];
                    System.Runtime.InteropServices.Marshal.Copy(dataPtr, copy, 0, length);
                    ch.HandleIncomingPacket(copy);
                };

                var callbacks = new OsmiumHostCallbacks
                {
                    OnStatsUpdated =
                        System.Runtime.InteropServices.Marshal.GetFunctionPointerForDelegate(_hostStatsDelegate),
                    OnEnded = System.Runtime.InteropServices.Marshal.GetFunctionPointerForDelegate(_hostEndedDelegate),
                    OnLog = IntPtr.Zero,
                    OnConfirmDriverAction =
                        System.Runtime.InteropServices.Marshal
                            .GetFunctionPointerForDelegate(_hostDriverConfirmDelegate),
                    OnAuxData =
                        System.Runtime.InteropServices.Marshal.GetFunctionPointerForDelegate(_hostAuxDataDelegate)
                };

                if (!EffectiveAllowRemoteControl)
                {
                    auxChannel.Dispose();
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "REMOTE_DISABLED",
                        "Host disabled remote control");
                    return;
                }

                if (lifetime.IsCancellationRequested)
                {
                    auxChannel.Dispose();
                    return;
                }
                Volatile.Write(ref _hostAuxChannel, auxChannel);
                PrepareHostEnvironment(peerId, args.ControllerUserId);
                var displayBehavior = s.HostDisplayBehavior;
                if (displayBehavior is HostDisplayBehavior.Extend or HostDisplayBehavior.Primary or HostDisplayBehavior.Only)
                {
                    if (!await EnsureVirtualDisplayDriverInstalledAsync())
                    {
                        await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId,
                            "VIRTUAL_DISPLAY_DRIVER_UNAVAILABLE", "Virtual display driver is unavailable on host");
                        return;
                    }

                    lifetime.ThrowIfCancellationRequested();
                    if (!TryBeginHostDisplayBehavior(peerId, displayBehavior, negotiatedProfile, out var display))
                    {
                        await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId,
                            "VIRTUAL_DISPLAY_PLUG_FAILED", "Could not apply the host display behavior");
                        return;
                    }

                    startingDisplaySlot = display.SlotId;
                    hostCfg.DisplayIndex = display.DisplayIndex;
                    hostCfg.TargetDisplayDeviceName = display.DeviceName;
                    lifetime.ThrowIfCancellationRequested();
                }

                if (transportRoute is 2 or 3 && !relayOnly && hostMode != RemoteConnectionMode.DirectOnly)
                {
                    var (recoveryStunHost, recoveryStunPort) = GetStunEndpoint();
                    NativeMethods.Osmium_ConfigureTransportP2pUpgrade(transport, 1, recoveryStunHost,
                        recoveryStunPort, GetEffectiveRelayUpgradeInitialDelayMs(), GetEffectiveRelayUpgradeIntervalMs());
                }
                if (!EffectiveAllowRemoteControl || (!viewOnly && !EffectiveAllowInputControl)) return;
                lifetime.ThrowIfCancellationRequested();
                bool mirrorDisplay = displayBehavior == HostDisplayBehavior.Mirrored &&
                    WindowsCompatibility.SupportsVirtualDisplay && !_settings.IsServiceHostMode &&
                    !isWebClient && !viewOnly && hostEncrypt && args.SameAccountVerified &&
                    _account.IsLoggedIn && _signaling.IsAccountAuthenticated &&
                    !string.IsNullOrWhiteSpace(args.ControllerUserId) &&
                    string.Equals(args.ControllerUserId, _account.CurrentUserId, StringComparison.Ordinal);
                if (NativeMethods.Osmium_StartHostSession(transport, in hostCfg, in negotiatedProfile, in callbacks,
                        out startingHostHandle, fixedFrameRate: s.HostFixedFrameRate, mirrorPhysicalDisplay: mirrorDisplay) == 0 ||
                    startingHostHandle == IntPtr.Zero)
                {
                    Interlocked.Exchange(ref _hostAuxChannel, null)?.Dispose();
                    return;
                }
                lifetime.ThrowIfCancellationRequested();
                IntPtr hostHandle = startingHostHandle;

                if (s.HostAllowVirtualKeyboard && hostCfg.AllowInputControl != 0)
                    HidMaestroInput.ConfigureHost(hostHandle, s.HostAllowHidMaestro);

                if (WindowsCompatibility.SupportsPrivacyScreen && s.HostAllowPrivacyScreen &&
                    hostCfg.AllowInputControl != 0)
                {
                    string? wallpaper = s.HostUsePrivacyWallpaper
                        ? Path.Combine(_settings.DataDirectory, WindowsWallpaperHelper.PrivacyWallpaperFileName)
                        : null;
                    try
                    {
                        NativeMethods.Osmium_HostAllowPrivacyScreen(hostHandle, wallpaper);
                    }
                    catch (EntryPointNotFoundException)
                    {
                        _log.Warn("Privacy screen unavailable in the installed native engine");
                    }
                }

                bool isSameAccount = args.SameAccountVerified ||
                                     (_account.IsLoggedIn &&
                                      !string.IsNullOrWhiteSpace(args.ControllerUserId) &&
                                      string.Equals(args.ControllerUserId, _account.CurrentUserId,
                                          StringComparison.OrdinalIgnoreCase));

                string rawControllerDev = !string.IsNullOrWhiteSpace(args.ControllerDeviceName)
                    ? args.ControllerDeviceName
                    : args.ClientName;
                string controllerDeviceName = isSameAccount
                    ? _account.ResolveAccountDeviceName(args.ClientDeviceId, rawControllerDev)
                    : rawControllerDev;
                string localDeviceName = _account.GetEffectiveLocalDeviceName();

                string controllerDisplay = isSameAccount
                    ? controllerDeviceName
                    : (!string.IsNullOrWhiteSpace(args.ControllerUserName) ? args.ControllerUserName : args.ClientName);
                string localHostDisplay = isSameAccount
                    ? localDeviceName
                    : (!string.IsNullOrWhiteSpace(_account.CurrentUsername)
                        ? _account.CurrentUsername
                        : localDeviceName);

                var activeInfo = new HostSessionActiveInfo
                {
                    SessionId = args.SessionId,
                    PeerDeviceId = args.ClientDeviceId,
                    PeerName = controllerDisplay,
                    ControllerUserId = args.ControllerUserId,
                    ControllerDeviceName = controllerDeviceName,
                    IsSameAccount = isSameAccount,
                    ControllerDisplayName = controllerDisplay,
                    HostDisplayName = localHostDisplay,
                    ActiveEndpoint = epSb.ToString(),
                    TransportRoute = transportRoute,
                };

                var confirmWatchdogCts = new CancellationTokenSource();
                var videoWatchdogCts = new CancellationTokenSource();
                var videoWatchdogToken = videoWatchdogCts.Token;
                lock (_hostLock)
                {
                    lifetime.ThrowIfCancellationRequested();
                    _activeHostRecovery = !relayOnly && hostRelayAllowed && transportRoute != 1
                        ? new DirectRelayRecovery(_signaling, _log, args.SessionId,
                            SignalingClient.NormalizeServerUrl(_settings.Settings.SignalingServerUrl), sessionToken,
                            transport, 2, GetEffectiveRelayConnectTimeoutMs(),
                            hasExistingRelay: () => hostRelay?.ConnectionInfo != null)
                        : null;
                    _activeHostHandle = hostHandle;
                    _hostViewOnlySession = viewOnly;
                    _activeHostDisplaySlot = startingDisplaySlot;
                    _activeHostTransport = transport;
                    _activeHostAudioTransport = audioTransport;
                    _activeHostRelay = hostRelay;
                    if (hostAudioRelay != null && _activeHostAudioRelay == null)
                    {
                        _activeHostAudioRelay = hostAudioRelay;
                    }

                    _activeHostAudioCts = hostAudioCts;
                    _activeHostAudioTask = hostAudioTask;
                    _activeHostWebRtc = hostWebRtc;
                    _activeHostSessionId = args.SessionId;
                    startedHost = true;
                    startingHostHandle = IntPtr.Zero;
                    startingDisplaySlot = null;
                    if (mirrorDisplay)
                    {
                        if (_account.IsLoggedIn && _signaling.IsAccountAuthenticated &&
                            string.Equals(args.ControllerUserId, _account.CurrentUserId, StringComparison.Ordinal))
                            _sessionVirtualDisplayAccountId = args.ControllerUserId;
                        else
                            NativeMethods.Osmium_HostSetSessionVirtualDisplayPermission(hostHandle, 0);
                    }
                    else
                    {
                        EnableSessionVirtualDisplayLocked(hostHandle, args.ControllerUserId, hostEncrypt,
                            displayBehavior != HostDisplayBehavior.Only && !isWebClient && hostCfg.AllowInputControl != 0);
                    }
                    Volatile.Write(ref _activeHostPeerId, peerId);
                    _hostSessionEstablished = false;
                    _pendingHostSessionInfo = activeInfo;
                    _pendingHostRefreshTempCode = !args.SameAccountVerified &&
                                                  _settings.Identity.RefreshPolicy ==
                                                  AccessCodeRefreshPolicy.AfterEachSession;
                    _hostConfirmTimeoutCts?.Cancel();
                    _hostConfirmTimeoutCts?.Dispose();
                    _hostConfirmTimeoutCts = confirmWatchdogCts;
                    _hostVideoWatchdogCts?.Cancel();
                    _hostVideoWatchdogCts?.Dispose();
                    _hostVideoWatchdogCts = videoWatchdogCts;
                    Volatile.Write(ref _hostVideoWatchdogFrames, -1);
                    Volatile.Write(ref _hostVideoWatchdogLastStatsTickMs, Environment.TickCount64);
                    HostSessionStartedAtUtc = null;
                    ActiveHostSessionInfo = null;
                }

                if (viewOnly) HostSettingsLockChanged?.Invoke();
                if (lifetime.IsCancellationRequested || Volatile.Read(ref nativeHostEnded) != 0)
                {
                    StopHostSession(notifyPeer: !lifetime.IsCancellationRequested,
                        notifyEndedReason: "Host capture stopped during startup", expectedSessionId: args.SessionId);
                    return;
                }

                bool attachAudioNow = false;
                lock (hostAudioAttachLock)
                {
                    activeHostHandleForAudio = hostHandle;
                    if (audioTransportReady && !audioTransportAttached && audioTransport != IntPtr.Zero)
                    {
                        audioTransportAttached = true;
                        attachAudioNow = true;
                    }
                }

                if (attachAudioNow)
                {
                    _hostNativeHandleLock.EnterReadLock();
                    try
                    {
                        bool stillActive;
                        lock (_hostLock) stillActive = (_activeHostHandle == hostHandle);
                        if (stillActive)
                        {
                            NativeMethods.Osmium_AttachHostAudioTransport(hostHandle, audioTransport);
                        }
                    }
                    finally
                    {
                        _hostNativeHandleLock.ExitReadLock();
                    }
                }

                string confirmSid = args.SessionId;
                await _signaling.SendSessionConfirmAsync(confirmSid);

                _ = Task.Run(async () =>
                {
                    try
                    {
                        await Task.Delay(TimeSpan.FromSeconds(2), confirmWatchdogCts.Token);
                        bool stillPending;
                        lock (_hostLock)
                        {
                            stillPending = _activeHostHandle != IntPtr.Zero &&
                                           !_hostSessionEstablished &&
                                           string.Equals(_activeHostSessionId, confirmSid, StringComparison.Ordinal);
                        }

                        if (stillPending)
                        {
                            await _signaling.SendSessionConfirmAsync(confirmSid);
                        }

                        await Task.Delay(TimeSpan.FromSeconds(13), confirmWatchdogCts.Token);
                        bool timedOut;
                        lock (_hostLock)
                        {
                            timedOut = _activeHostHandle != IntPtr.Zero &&
                                       !_hostSessionEstablished &&
                                       string.Equals(_activeHostSessionId, confirmSid, StringComparison.Ordinal);
                        }

                        if (timedOut)
                        {
                            _log.Warn(
                                $"Host session {confirmSid} timed out waiting for controller mutual confirmation");
                            StopHostSession(notifyPeer: true, notifyEndedReason: "Mutual confirmation timed out",
                                expectedSessionId: confirmSid);
                        }
                    }
                    catch (OperationCanceledException)
                    {
                    }
                    catch
                    {
                    }
                });

                // 视频停滞看门狗：编码线程一旦卡在编码器调用里就不会再回调统计，
                // 依赖 native 自身的“连续错误计数”永远等不到第 8 次，会话会一直假在线。
                // 这里在托管侧兜底结束会话（放弃同步 join），让控制端能重新连接。
                StartHostVideoWatchdog(args.SessionId, videoWatchdogToken);
            }
            catch
            {
                if (startedHost)
                    StopHostSession(notifyPeer: true, notifyEndedReason: "Host session startup failed",
                        expectedSessionId: args.SessionId);
                throw;
            }
            finally
            {
                _signaling.ConnectAuthReceived -= OnAuth;
                _signaling.BridgeReady -= OnBridgeReady;
                _signaling.RelayFallbackReceived -= OnRelayFallback;
                _signaling.WebRtcOfferReceived -= OnWebRtcOffer;
                _signaling.WebRtcIceReceived -= OnWebRtcIce;
                if (aesKey != null) CryptographicOperations.ZeroMemory(aesKey);
                CryptographicOperations.ZeroMemory(tempTag);
                CryptographicOperations.ZeroMemory(fixedTag);
                if (!startedHost)
                {
                    StopNativeHostSession(startingHostHandle);
                    RestoreHostDisplayBehavior(startingDisplaySlot);
                    if (bridgeReadyReached)
                    {
                        _ = _signaling.SendSessionEndAsync(args.SessionId, args.ClientDeviceId,
                            "Host failed to establish session", role: "host", failed: true);
                    }

                    ReleaseTransportWhenReady(preTransportTask);
                    ReleaseTransportWhenReady(preAudioTransportTask);

                    try
                    {
                        hostAudioCts?.Cancel();
                    }
                    catch
                    {
                    }

                    if (audioTransport != IntPtr.Zero)
                    {
                        IntPtr audioToDestroy = audioTransport;
                        var audioRelayToDispose = hostAudioRelay;
                        var audioCtsToDispose = hostAudioCts;
                        if (hostAudioTask != null && !hostAudioTask.IsCompleted)
                        {
                            _ = hostAudioTask.ContinueWith(_ =>
                            {
                                audioRelayToDispose?.Dispose();
                                audioCtsToDispose?.Dispose();
                                NativeMethods.Osmium_DestroyTransport(audioToDestroy);
                            }, TaskScheduler.Default);
                        }
                        else
                        {
                            audioRelayToDispose?.Dispose();
                            audioCtsToDispose?.Dispose();
                            NativeMethods.Osmium_DestroyTransport(audioToDestroy);
                        }
                    }
                    else
                    {
                        hostAudioRelay?.Dispose();
                        hostAudioCts?.Dispose();
                    }

                    if (transport != IntPtr.Zero)
                    {
                        if (!args.FileTransferOnly) Interlocked.Exchange(ref _hostAuxChannel, null)?.Dispose();
                        hostRelay?.Dispose();
                        hostWebRtc?.Dispose();
                        NativeMethods.Osmium_DestroyTransport(transport);
                    }
                }
            }
        }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            _log.Error($"HandleIncomingConnectAsync error: {ex}");
        }
    }

    private void OnSignalingSessionEstablished(SessionEstablishedEventArgs args)
    {
        if (string.IsNullOrWhiteSpace(args.SessionId) || args.SessionId.StartsWith(LanSessionPrefix, StringComparison.Ordinal)) return;
        MarkHostSessionEstablished(args.SessionId);

        bool matchesClient = false;
        lock (_clientLock)
        {
            if (_clientSessions.TryGetValue(args.SessionId, out var clientState))
            {
                clientState.Established = true;
                matchesClient = true;
            }
        }

        if (matchesClient)
        {
            _log.Info($"Client session mutually confirmed by both peers: {args.SessionId}");
            ClientSessionEstablished?.Invoke(args.SessionId, args.StartedAtUnixMs);
        }
    }

    private bool MarkHostSessionEstablished(string sessionId)
    {
        HostSessionActiveInfo? confirmedHostInfo = null;
        bool shouldRefreshTempCode = false;
        AuxTransferChannel? auxCh = null;
        CancellationTokenSource? confirmCts = null;

        lock (_hostLock)
        {
            if (_activeHostHandle != IntPtr.Zero &&
                _pendingHostSessionInfo != null && EffectiveAllowRemoteControl &&
                (_hostViewOnlySession || EffectiveAllowInputControl) &&
                !_hostSessionEstablished &&
                string.Equals(_activeHostSessionId, sessionId, StringComparison.Ordinal))
            {
                _hostSessionEstablished = true;
                confirmedHostInfo = _pendingHostSessionInfo;
                _pendingHostSessionInfo = null;
                shouldRefreshTempCode = _pendingHostRefreshTempCode;
                _pendingHostRefreshTempCode = false;
                confirmCts = _hostConfirmTimeoutCts;
                _hostConfirmTimeoutCts = null;
                HostSessionStartedAtUtc = DateTimeOffset.UtcNow;
                ActiveHostSessionInfo = confirmedHostInfo;
                if (!_hostViewOnlySession) auxCh = Volatile.Read(ref _hostAuxChannel);
                var retainedPower = ResumeHostEnvironment(confirmedHostInfo);
                if (_settings.Settings.HostDisableEnergySaverDuringSession)
                    _hostEnergySaverSession = retainedPower ?? WindowsEnergySaverSession.TryStart(_settings.DataDirectory, _log);
                else retainedPower?.Dispose();
            }
        }

        if (confirmedHostInfo != null)
        {
            if (confirmCts != null)
            {
                try
                {
                    confirmCts.Cancel();
                }
                catch
                {
                }

                confirmCts.Dispose();
            }

            if (auxCh != null)
            {
                StartHostClipboardWatcher();
                if (!sessionId.StartsWith(LanSessionPrefix, StringComparison.Ordinal)) SendHostDesktopWallpaper(auxCh);
            }

            if (shouldRefreshTempCode)
            {
                _settings.RefreshTemporaryAccessCode();
                _log.Info("Temporary access code rotated for new connections after host session confirmation");
            }

            _log.Info($"Host session mutually confirmed by both peers: {sessionId}");
            HostSessionStarted?.Invoke(confirmedHostInfo);
            RemoteSessionStateChanged?.Invoke();
        }

        return confirmedHostInfo != null;
    }

    private void RecordHostVideoStats(in OsmiumHostStats stats)
    {
        Volatile.Write(ref _hostVideoWatchdogFrames, stats.EncodedFrames);
        Volatile.Write(ref _hostVideoWatchdogLastStatsTickMs, Environment.TickCount64);
        HostStatsUpdated?.Invoke(stats);
    }

    private void StartHostVideoWatchdog(string sessionId, CancellationToken cancellation)
    {
        _ = Task.Run(async () =>
        {
            try
            {
                while (!cancellation.IsCancellationRequested)
                {
                    await Task.Delay(HostVideoWatchdogPollMs, cancellation).ConfigureAwait(false);
                    lock (_hostLock)
                    {
                        if (_activeHostHandle == IntPtr.Zero || _activeHostSessionId != sessionId) return;
                    }

                    long encodedFrames = Volatile.Read(ref _hostVideoWatchdogFrames);
                    long stalledMs = Environment.TickCount64 - Volatile.Read(ref _hostVideoWatchdogLastStatsTickMs);
                    long thresholdMs = encodedFrames < 0 ? HostVideoStartupGraceMs : HostVideoStallTimeoutMs;
                    if (stalledMs < thresholdMs) continue;

                    _log.Warn($"Host video pipeline has not reported statistics for {stalledMs}ms (encodedFrames={encodedFrames}); ending session {sessionId}");
                    StopHostSession(notifyPeer: true, notifyEndedReason: "HOST_VIDEO_STALLED",
                        expectedSessionId: sessionId, abandonNative: true);
                    return;
                }
            }
            catch (OperationCanceledException)
            {
            }
            catch (Exception ex)
            {
                _log.Error($"Host video watchdog error: {ex}");
            }
        });
    }

    private void OnSignalingSessionEnded(string sessionId, string fromDeviceId, string reason)
    {
        if (sessionId.StartsWith(LanSessionPrefix, StringComparison.Ordinal)) return;
        if (HandleExtendedDisplaySignalingSessionEnded(sessionId, reason))
        {
            return;
        }

        bool peerSignalingOffline = string.Equals(reason, SignalingClient.PeerOfflineReason, StringComparison.Ordinal);

        bool matchesHost;
        bool hostDirect;
        lock (_hostLock)
        {
            matchesHost = _activeHostHandle != IntPtr.Zero &&
                          !string.IsNullOrEmpty(sessionId) &&
                          string.Equals(_activeHostSessionId, sessionId, StringComparison.Ordinal);
            hostDirect = _activeHostTransport != IntPtr.Zero &&
                         NativeMethods.Osmium_GetTransportRoute(_activeHostTransport) is >= 1 and <= 3;
        }

        bool keepHostMedia = matchesHost && peerSignalingOffline && hostDirect;
        if (keepHostMedia)
        {
            _log.Info($"Peer signaling dropped ({sessionId}); keeping direct media session alive");
            matchesHost = false;
        }

        if (!keepHostMedia)
        {
            CancellationTokenSource? incomingLifetime = null;
            lock (_clientLock)
            {
                if (_pendingIncomingPeers.TryGetValue(sessionId, out var pending))
                    incomingLifetime = pending.Lifetime;
            }
            if (incomingLifetime != null) CancelSessionLifetime(incomingLifetime);
        }

        if (matchesHost)
        {
            _log.Info($"Peer signaled session_end ({sessionId}): {reason}");
            _ = Task.Run(() => StopHostSession(notifyPeer: false, notifyEndedReason: reason,
                expectedSessionId: sessionId));
        }

        bool matchesClient = false;
        ClientSessionState? endedClientState = null;
        string clientEndReason;
        lock (_clientLock)
        {
            matchesClient = !string.IsNullOrEmpty(sessionId) &&
                            _clientSessions.TryGetValue(sessionId, out endedClientState);
            if (matchesClient && peerSignalingOffline && endedClientState!.DirectRoute)
            {
                _log.Info($"Host signaling dropped ({sessionId}); keeping direct media session alive");
                matchesClient = false;
            }

            if (matchesClient && !endedClientState!.PeerEnded)
            {
                endedClientState.PeerEnded = true;
                endedClientState.PeerInterrupted = NetworkInterruption(reason) ||
                    reason == "HOST_VIDEO_STALLED";
            }
            else
            {
                matchesClient = false;
            }
        }

        if (matchesClient)
        {
            CancelSessionLifetime(endedClientState!.Lifetime);
            clientEndReason = string.IsNullOrWhiteSpace(reason) ? "Host ended the session" : reason;
            _log.Info($"Host signaled session_end ({sessionId}): {clientEndReason}");
            ClientSessionEnded?.Invoke(sessionId, clientEndReason);
        }
    }

    private static void CancelSessionLifetime(CancellationTokenSource lifetime)
    {
        try
        {
            _ = lifetime.CancelAsync();
        }
        catch (ObjectDisposedException)
        {
        }
    }

    public void EnforceHostPermissions()
    {
        if (!EffectiveAllowRemoteControl || !EffectiveAllowInputControl) EndHostGrace();
        if (EffectiveAllowInputControl) return;

        // A native host can be receiving input before its confirmation arrives.
        lock (_clientLock)
        {
            foreach (var peer in _pendingIncomingPeers.Values)
                if (!peer.ExtendedDisplay && !peer.FileTransferOnly &&
                    (peer.StartingWithInput || !EffectiveAllowRemoteControl))
                    CancelSessionLifetime(peer.Lifetime);
        }

        string? sessionId;
        lock (_hostLock)
        {
            if (_hostViewOnlySession && EffectiveAllowRemoteControl) return;
            sessionId = _activeHostSessionId;
            // A late confirmation cannot reinstate a revoked startup while native cleanup runs.
            _pendingHostSessionInfo = null;
        }
        if (sessionId != null)
            _ = Task.Run(() => StopHostSession(true, "Host permissions changed", expectedSessionId: sessionId));
    }

    public void StopHostSession() => StopHostSession(notifyPeer: true, notifyEndedReason: "Host stopped session");

    public void StopHostSession(string reason) => StopHostSession(notifyPeer: true,
        notifyEndedReason: string.IsNullOrWhiteSpace(reason) ? "Host stopped session" : reason);

    private void SendHostDesktopWallpaper(AuxTransferChannel channel)
    {
        _ = Task.Run(async () =>
        {
            try
            {
                byte[]? jpeg = await WindowsWallpaperHelper.TryGetCompressedWallpaperJpegAsync();
                if (jpeg == null || jpeg.Length == 0) return;
                if (!ReferenceEquals(Volatile.Read(ref _hostAuxChannel), channel)) return;
                channel.SendDesktopWallpaper(jpeg);
            }
            catch (Exception ex)
            {
                _log.Warn($"SendHostDesktopWallpaper failed: {ex.Message}");
            }
        });
    }

    private void BindHostClipboard(AuxTransferChannel channel, bool lan)
    {
        _hostRemoteSharedClipboardEnabled = false;
        _hostRemoteFileTransferEnabled = false;
        _hostRemoteFileTransferDirection = (int)FileTransferDirection.Bidirectional;
        _hostRemoteMaxFileTransferMb = 256;
        _ = Task.Run(() => WindowsClipboardHelper.CleanupOldStagingDirs(TimeSpan.FromHours(6)));
        var clipboard = new WindowsClipboardSync(channel,
            isActive: () => EffectiveAllowInputControl && ReferenceEquals(Volatile.Read(ref _hostAuxChannel), channel) &&
                            (!lan || (_hostSessionEstablished && !_hostViewOnlySession)),
            canShare: () => _hostRemoteSharedClipboardEnabled,
            imagesEnabled: () => _settings.Settings.SharedClipboardSyncImages,
            maxBytes: () => (long)Math.Clamp(_settings.Settings.SharedClipboardMaxSizeMb, 1, 64) * 1024 * 1024,
            canWatch: () => IsRemoteClipboardWindow?.Invoke((IntPtr)PInvoke.GetForegroundWindow()) != true);
        clipboard.Bind(OnClipboardThread);
        Volatile.Write(ref _hostClipboardSync, clipboard);
        channel.ClipboardChanged += update =>
        {
            if (ReferenceEquals(Volatile.Read(ref _hostClipboardSync), clipboard))
                HostClipboardChanged?.Invoke(update);
        };
        channel.RemoteFeatureConfigReceived += cfg =>
        {
            if (!ReferenceEquals(Volatile.Read(ref _hostAuxChannel), channel)) return;
            _hostRemoteSharedClipboardEnabled = cfg.SharedClipboardEnabled;
            _hostRemoteFileTransferEnabled = cfg.FileTransferEnabled;
            _hostRemoteFileTransferDirection = (int)cfg.FileTransferDirection;
            _hostRemoteMaxFileTransferMb = Math.Clamp(cfg.MaxFileTransferMb, 1, 4096);
            if (!cfg.FileTransferEnabled) channel.CancelAllFileTransfers();
            clipboard.Check(refreshFiles: true);
        };
    }

    private void StartHostClipboardWatcher()
    {
        StopHostClipboardWatcher();
        var cts = new CancellationTokenSource();
        Volatile.Write(ref _hostClipboardWatchCts, cts);
        CancellationToken ct = cts.Token;

        _ = Task.Run(async () =>
        {
            var clipboard = Volatile.Read(ref _hostClipboardSync);
            while (!ct.IsCancellationRequested)
            {
                try
                {
                    await Task.Delay(200, ct);
                }
                catch (OperationCanceledException)
                {
                    break;
                }

                clipboard?.Check();
            }
        }, ct);
    }

    private void StopHostClipboardWatcher()
    {
        var cts = Interlocked.Exchange(ref _hostClipboardWatchCts, null);
        if (cts != null)
        {
            try
            {
                cts.Cancel();
            }
            catch
            {
            }

            cts.Dispose();
        }
    }

    private bool TryBeginHostDisplayBehavior(
        string peer, HostDisplayBehavior behavior, OsmiumClientConfig profile, out OsmiumVirtualDisplayInfo display)
    {
        if (ReuseHostDisplay(peer, behavior, profile, out display)) return true;
        try
        {
            if (NativeMethods.Osmium_BeginHostDisplayBehavior(
                (int)behavior, profile.TargetWidth, profile.TargetHeight, profile.Fps, out display) == 0) return false;
            _displayLease = new DisplayLease(behavior, profile.TargetWidth, profile.TargetHeight, profile.Fps, display);
            return true;
        }
        catch (EntryPointNotFoundException)
        {
            _log.Warn("Host display behavior is unavailable in the installed native engine");
            display = default;
            return false;
        }
    }

    private void RestoreHostDisplayBehavior(uint? slot)
    {
        if (slot is not { } slotId) return;
        try
        {
            if (NativeMethods.Osmium_EndHostDisplayBehavior(slotId) == 0)
                _log.Warn($"Could not fully restore the host display topology for slot {slotId}");
        }
        catch (Exception ex)
        {
            _log.Error($"Could not end host display behavior for slot {slotId}: {ex.Message}");
        }
    }

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool LockWorkStation();

    private void StopNativeHostSession(IntPtr handle)
    {
        if (handle == IntPtr.Zero) return;
        try
        {
            NativeMethods.Osmium_StopHostSession(handle);
        }
        catch (Exception ex)
        {
            _log.Error($"Osmium_StopHostSession failed: {ex}");
        }
    }

    private void StopHostSession(bool notifyPeer, string notifyEndedReason, string? expectedSessionId = null,
        bool abandonNative = false)
    {
        IntPtr handle;
        IntPtr transport;
        IntPtr audioTransport;
        CloudRelayTransport? hostRelay;
        DirectRelayRecovery? hostRecovery;
        CloudRelayTransport? hostAudioRelay;
        CancellationTokenSource? hostAudioCts;
        Task? hostAudioTask;
        WebRtcPeerTransport? hostWebRtc;
        CancellationTokenSource? confirmCts;
        CancellationTokenSource? videoWatchdogCts;
        WindowsEnergySaverSession? energySaverSession;
        LanHostSession? lanSession;
        uint? displaySlot;
        string? sid;
        string? peerId;
        bool hadSession;
        bool wasEstablished;
        bool lockScreen;
        if (expectedSessionId == null) EndHostGrace();
        lock (_hostLock)
        {
            if (expectedSessionId != null &&
                !string.Equals(_activeHostSessionId, expectedSessionId, StringComparison.Ordinal)) return;
            handle = _activeHostHandle;
            transport = _activeHostTransport;
            audioTransport = _activeHostAudioTransport;
            hostRelay = _activeHostRelay;
            hostRecovery = _activeHostRecovery;
            hostAudioRelay = _activeHostAudioRelay;
            hostAudioCts = _activeHostAudioCts;
            hostAudioTask = _activeHostAudioTask;
            hostWebRtc = _activeHostWebRtc;
            confirmCts = _hostConfirmTimeoutCts;
            videoWatchdogCts = _hostVideoWatchdogCts;
            energySaverSession = _hostEnergySaverSession;
            _hostEnergySaverSession = null;
            lanSession = _lanHostSession;
            _lanHostSession = null;
            sid = _activeHostSessionId;
            peerId = _activeHostPeerId;
            wasEstablished = _hostSessionEstablished;
            lockScreen = wasEstablished && _settings.Settings.HostLockScreenAfterSession;
            hadSession = handle != IntPtr.Zero || transport != IntPtr.Zero || audioTransport != IntPtr.Zero ||
                         hostRelay != null || hostAudioRelay != null || hostWebRtc != null ||
                         _activeHostDisplaySlot.HasValue;
            if (hadSession) _stoppingHost = true;
            displaySlot = _activeHostDisplaySlot;
            if (wasEstablished && !abandonNative && hostWebRtc == null && peerId != null &&
                NetworkInterruption(notifyEndedReason) && EffectiveAllowRemoteControl &&
                (displaySlot == null || _displayLease?.Info.SlotId == displaySlot))
            {
                HoldHostEnvironment(peerId, ActiveHostSessionInfo?.ControllerUserId, displaySlot, energySaverSession, lockScreen);
                displaySlot = null;
                energySaverSession = null;
                lockScreen = false;
            }
            _displayLease = null;
            _activeHostDisplaySlot = null;
            _activeHostHandle = IntPtr.Zero;
            _sessionVirtualDisplayAccountId = null;
            _activeHostTransport = IntPtr.Zero;
            _activeHostAudioTransport = IntPtr.Zero;
            _activeHostRelay = null;
            _activeHostRecovery = null;
            _activeHostAudioRelay = null;
            _activeHostAudioCts = null;
            _activeHostAudioTask = null;
            _activeHostWebRtc = null;
            _hostConfirmTimeoutCts = null;
            _hostVideoWatchdogCts = null;
            _activeHostSessionId = null;
            Volatile.Write(ref _activeHostPeerId, null);
            _hostSessionEstablished = false;
            _pendingHostSessionInfo = null;
            _pendingHostRefreshTempCode = false;
            HostSessionStartedAtUtc = null;
            ActiveHostSessionInfo = null;
        }

        energySaverSession?.Dispose();
        if (lanSession != null) CancelSessionLifetime(lanSession.Lifetime);

        if (confirmCts != null)
        {
            try
            {
                confirmCts.Cancel();
            }
            catch
            {
            }

            confirmCts.Dispose();
        }

        if (videoWatchdogCts != null)
        {
            try
            {
                videoWatchdogCts.Cancel();
            }
            catch
            {
            }

            videoWatchdogCts.Dispose();
        }

        if (hostAudioCts != null)
        {
            try
            {
                hostAudioCts.Cancel();
            }
            catch
            {
            }
        }

        if (!hadSession)
        {
            hostAudioCts?.Dispose();
            return;
        }

        if (lanSession == null && !string.IsNullOrEmpty(sid))
        {
            if (notifyPeer && !string.IsNullOrEmpty(peerId))
                _ = _signaling.SendSessionEndAsync(sid, peerId, notifyEndedReason, role: "host", failed: !wasEstablished);
            else
                _signaling.ForgetLiveSession(sid);
        }

        StopHostClipboardWatcher();
        Interlocked.Exchange(ref _hostClipboardSync, null)?.Stop();
        Interlocked.Exchange(ref _hostAuxChannel, null)?.Dispose();

        void ReleaseSessionResources()
        {
            try
            {
                if (handle != IntPtr.Zero)
                {
                    _hostNativeHandleLock.EnterWriteLock();
                    _hostNativeHandleLock.ExitWriteLock();

                    StopNativeHostSession(handle);
                }

                hostRecovery?.Dispose();
                hostRelay?.Dispose();
                hostWebRtc?.Dispose();

                if (audioTransport != IntPtr.Zero)
                {
                    if (hostAudioTask != null && !hostAudioTask.IsCompleted)
                    {
                        _ = hostAudioTask.ContinueWith(_ =>
                        {
                            hostAudioRelay?.Dispose();
                            hostAudioCts?.Dispose();
                            NativeMethods.Osmium_DestroyTransport(audioTransport);
                        }, TaskScheduler.Default);
                    }
                    else
                    {
                        hostAudioRelay?.Dispose();
                        hostAudioCts?.Dispose();
                        NativeMethods.Osmium_DestroyTransport(audioTransport);
                    }
                }
                else
                {
                    hostAudioRelay?.Dispose();
                    hostAudioCts?.Dispose();
                }

                if (transport != IntPtr.Zero)
                {
                    NativeMethods.Osmium_DestroyTransport(transport);
                }
            }
            catch (Exception ex)
            {
                _log.Error($"Host session resource release failed: {ex}");
            }
            finally
            {
                GC.KeepAlive(lanSession);
            }
        }

        try
        {
            if (abandonNative)
            {
                // 编码线程卡在编码器调用里时，Osmium_StopHostSession 会无限等待它退出。
                // 放弃同步等待，把清理移到后台：本机立刻可以接受新的远控连接，
                // 旧会话的资源在线程真正退出后再回收。
                _log.Warn($"Host session {sid} abandoned: releasing native resources asynchronously");
                uint? slotToRestore = displaySlot;
                _ = Task.Run(() =>
                {
                    ReleaseSessionResources();
                    RestoreHostDisplayBehavior(slotToRestore);
                });
            }
            else
            {
                ReleaseSessionResources();
            }
        }
        finally
        {
            // abandon 模式下显示拓扑要等旧的原生会话释放后再恢复，
            // 否则可能卡在这里，让 _stoppingHost 一直为 true 而拒绝新连接。
            if (!abandonNative) RestoreHostDisplayBehavior(displaySlot);
            if (lockScreen && !LockWorkStation())
            {
                _log.Warn($"Windows screen-lock request failed: {Marshal.GetLastPInvokeError()}");
            }
            _stoppingHost = false;
            if (wasEstablished)
            {
                HostSessionEnded?.Invoke(notifyEndedReason);
                RemoteSessionStateChanged?.Invoke();
            }
            else HostSettingsLockChanged?.Invoke();
        }
    }

    public void StopClientSession() => NativeMethods.Osmium_StopClientSession();
    public void ToggleClientOverlay() => NativeMethods.Osmium_ToggleClientOverlay();

    public void Dispose()
    {
        _account.SessionChanged -= RevokeSessionVirtualDisplayOnAccountChange;
        _signaling.IncomingConnect -= OnIncomingConnect;
        _signaling.SessionEnded -= OnSignalingSessionEnded;
        _signaling.SessionEstablishedReceived -= OnSignalingSessionEstablished;
        _signaling.ConnectCooldownUpdated -= OnSignalingConnectCooldownUpdated;
        DisconnectAllExtendedDisplays(notifyPeers: true);
        StopHostSession();
    }
}
