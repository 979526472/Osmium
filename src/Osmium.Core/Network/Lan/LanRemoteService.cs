using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed record LanPeer(string Fingerprint, string Name, string Address, int Port, bool IsPaired, bool IsOnline,
    bool ControllerOnly = false, bool IsMobile = false)
{
    public bool CanControl => IsOnline && !ControllerOnly && !IsMobile;
}

public sealed record LanPairingPrompt(string PeerName, string PeerAddress, string Code);

public sealed class LanRemoteService : IDisposable
{
    public const int DefaultPort = LanDiscovery.Port;
    public const int MaxDiscoveredPeers = LanDiscovery.MaxResults;
    private const int PairingTimeoutSeconds = 90;
    private const int HandshakeTimeoutMs = 4000;
    private const int MaxInboundConnections = 6;
    private const int MinimumListenPort = 1024;
    private const long DiscoveryLifetimeMs = 9_000;

    private readonly SettingsService _settings;
    private readonly P2PCoordinator _coordinator;
    private readonly LoggingService _log;
    private readonly LanIdentityStore _store;
    private readonly CancellationTokenSource _shutdown = new();
    private readonly object _gate = new();
    private readonly Dictionary<string, (LanPeer Peer, long SeenAt)> _detected = new(StringComparer.Ordinal);
    private HostListener? _host;
    private readonly LanRequestLimit _pairingPrompts = new(6, 2, 60_000);
    private int _activePairing;
    private int _activeScan;

    public LanRemoteService(SettingsService settings, P2PCoordinator coordinator, LoggingService log)
    {
        _settings = settings;
        _coordinator = coordinator;
        _log = log;
        _store = new LanIdentityStore(settings.DataDirectory);
    }

    public event Action? DevicesChanged;
    public Func<LanPairingPrompt, CancellationToken, Task<bool>>? ApprovePairingAsync { get; set; }

    public bool IsHosting
    {
        get { lock (_gate) return _host != null; }
    }

    public string? GetPairingCode()
    {
        HostListener? host;
        lock (_gate) host = _host;
        if (host == null || !_coordinator.EffectiveAllowRemoteControl || _coordinator.HasActiveHostPipeline)
            return null;

        var networks = LanNetwork.GetInterfaces();
        lock (_gate)
        {
            if (_host != host) return null;
            return LanPairing.CreateQrPayload(host.Identity.TargetCertificate, host.Port, networks);
        }
    }

    private string LocalName => LanNames.Sanitize(_settings.Identity.DeviceName);

    public void SetHosting(bool enabled, int port)
    {
        lock (_gate)
        {
            _shutdown.Token.ThrowIfCancellationRequested();
            if (!enabled)
            {
                StopHostingLocked();
                return;
            }

            if (port is < MinimumListenPort or > 65535) throw new LanRemoteException("Lan_ErrorListenPort");
            if (_host?.Port == port) return;
            var identity = _store.GetIdentity();
            var context = SslStreamCertificateContext.Create(identity, null, offline: true);
            var listener = new TcpListener(IPAddress.Any, port) { ExclusiveAddressUse = true };
            try
            {
                listener.Start(MaxInboundConnections * 2);
            }
            catch
            {
                listener.Stop();
                throw;
            }

            StopHostingLocked();
            var host = new HostListener(port, listener, BindDiscoverySocket(), context, _shutdown.Token);
            _host = host;
            _ = Task.Run(() => RunHostAsync(host, Convert.FromHexString(LanChannel.Fingerprint(identity))));
        }
    }

    public async Task RefreshDiscoveryAsync(CancellationToken cancellation = default)
    {
        if (Interlocked.Exchange(ref _activeScan, 1) != 0) return;
        try
        {
            using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellation, _shutdown.Token);
            var peers = await LanDiscovery.SearchAsync(lifetime.Token).ConfigureAwait(false);
            bool changed;
            lock (_gate)
            {
                changed = PruneDetectedLocked();
                long now = Environment.TickCount64;
                foreach (var peer in peers)
                {
                    bool known = _detected.TryGetValue(peer.Fingerprint, out var old);
                    if (!known && _detected.Count == MaxDiscoveredPeers) continue;
                    changed |= !known || old.Peer != peer;
                    _detected[peer.Fingerprint] = (peer, now);
                }
            }

            if (changed) DevicesChanged?.Invoke();
        }
        catch (Exception ex) when (ex is SocketException or OperationCanceledException or ObjectDisposedException or
                                   System.Net.NetworkInformation.NetworkInformationException)
        {
            if (ex is not (OperationCanceledException or ObjectDisposedException))
                _log.Warn($"LAN discovery failed ({ex.GetType().Name})");
        }
        finally
        {
            Volatile.Write(ref _activeScan, 0);
        }
    }

    public IReadOnlyList<LanPeer> GetDevices()
    {
        var paired = _store.GetPeers(controllers: false).OrderBy(peer => peer.Name, StringComparer.CurrentCultureIgnoreCase).ToArray();
        var controllers = _store.GetPeers(controllers: true);
        var active = _coordinator.ActiveLanController;
        lock (_gate)
        {
            long now = Environment.TickCount64;
            var devices = new List<LanPeer>(paired.Length + _detected.Count);
            var phones = controllers.Where(peer => peer.IsMobile).Select(peer => peer.Fingerprint).ToHashSet(StringComparer.Ordinal);
            foreach (var trust in paired)
            {
                if (phones.Contains(trust.Fingerprint)) continue;
                if (_detected.TryGetValue(trust.Fingerprint, out var discovered) && now - discovered.SeenAt < DiscoveryLifetimeMs)
                    devices.Add(discovered.Peer with { Name = trust.Name, IsPaired = true });
                else
                    devices.Add(FromTrust(trust));
            }

            foreach (var found in _detected.Values.Where(item => now - item.SeenAt < DiscoveryLifetimeMs)
                         .OrderBy(item => item.Peer.Name, StringComparer.CurrentCultureIgnoreCase))
            {
                if (devices.Count == MaxDiscoveredPeers) break;
                if (!phones.Contains(found.Peer.Fingerprint) &&
                    !paired.Any(trust => trust.Fingerprint == found.Peer.Fingerprint)) devices.Add(found.Peer);
            }

            foreach (var controller in controllers.OrderBy(item => item.Name, StringComparer.CurrentCultureIgnoreCase))
            {
                if (devices.Any(peer => peer.Fingerprint == controller.Fingerprint)) continue;
                devices.Add(FromTrust(controller) with { IsOnline = active == controller.Fingerprint });
            }
            return devices;
        }
    }

    public IReadOnlyList<LanPeer> GetAuthorizedControllers() => _store.GetPeers(controllers: true)
        .OrderBy(peer => peer.Name, StringComparer.CurrentCultureIgnoreCase).Select(FromTrust).ToArray();

    public async Task<LanPeer> ProbeAsync(string address, int port, CancellationToken cancellation)
    {
        var endpoint = ParseEndpoint(address, port);
        using var timeout = CreateTimeout(cancellation, HandshakeTimeoutMs);
        using var channel = await LanChannel.ConnectAsync(endpoint, _store.GetIdentity(), null, timeout.Token).ConfigureAwait(false);
        await channel.SendAsync(LanMessage.Probe, timeout.Token).ConfigureAwait(false);
        string name = LanNames.Decode(await channel.ExpectAsync(LanMessage.DeviceName, null, timeout.Token).ConfigureAwait(false));
        var saved = _store.Find(channel.PeerFingerprint, controller: false);
        var peer = new LanPeer(channel.PeerFingerprint, saved?.Name ?? name, address, port, saved != null, IsOnline: true);
        RememberDetected(peer);
        return peer;
    }

    public async Task<LanPeer> PairAsync(LanPeer peer, IProgress<LanPairingPrompt> progress, CancellationToken cancellation)
    {
        if (!peer.CanControl) throw new LanRemoteException("Lan_ErrorUnavailable");
        var identity = _store.GetIdentity();
        if (!_store.HasCapacity(peer.Fingerprint, controller: false)) throw new LanRemoteException("Lan_ErrorTrustFull");
        using var phase = CreateTimeout(cancellation, HandshakeTimeoutMs);
        using var channel = await LanChannel.ConnectAsync(ParseEndpoint(peer.Address, peer.Port), identity,
            peer.Fingerprint, phase.Token).ConfigureAwait(false);
        await channel.SendAsync(LanMessage.Pair, LanNames.Encode(LocalName), phase.Token).ConfigureAwait(false);
        string hostName = LanNames.Decode(await channel.ExpectAsync(LanMessage.DeviceName, null, phase.Token).ConfigureAwait(false));
        string code = await LanPairing.ExchangeCodeAsync(channel, identity, host: false, phase.Token).ConfigureAwait(false);
        phase.CancelAfter(TimeSpan.FromSeconds(PairingTimeoutSeconds));
        progress.Report(new LanPairingPrompt(hostName, channel.Remote.ToString(), code));
        await channel.ExpectAsync(LanMessage.PairApproved, 0, phase.Token).ConfigureAwait(false);
        phase.Token.ThrowIfCancellationRequested();
        await channel.SendAsync(LanMessage.PairApproved, phase.Token).ConfigureAwait(false);
        await channel.ExpectAsync(LanMessage.PairSaved, 0, phase.Token).ConfigureAwait(false);
        phase.Token.ThrowIfCancellationRequested();
        var trust = new LanIdentityStore.Trust(channel.PeerFingerprint, hostName, false, peer.Address, peer.Port);
        if (!_store.TrySave(trust)) throw new LanRemoteException("Lan_ErrorTrustFull");

        var paired = peer with { Name = hostName, IsPaired = true };
        RememberDetected(paired);
        return paired;
    }

    public async Task ConnectAsync(LanPeer peer, Action? openingWindow, CancellationToken cancellation,
        ClientConnectUiSink? uiSink = null)
    {
        if (!peer.CanControl) throw new LanRemoteException("Lan_ErrorUnavailable");
        var trust = _store.Find(peer.Fingerprint, controller: false) ?? throw new LanRemoteException("Lan_ErrorNotPaired");
        IPEndPoint target = ParseEndpoint(peer.Address, peer.Port);
        using var channel = uiSink?.Recovering == true
            ? await WaitForTrustedHostAsync(trust, cancellation).ConfigureAwait(false)
            : await OpenTrustedHostAsync(target, trust, cancellation).ConfigureAwait(false);
        if (_store.Find(trust.Fingerprint, controller: false) == null) throw new LanRemoteException("Lan_ErrorNotPaired");

        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellation, _shutdown.Token);
        await _coordinator.RunLanControllerAsync(channel, trust.Name,
            () => _store.Find(trust.Fingerprint, controller: false) != null, () =>
        {
            try
            {
                RememberConnectedEndpoint(trust.Fingerprint, channel.Remote);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or CryptographicException)
            {
                _log.Warn($"Could not save the LAN endpoint ({ex.GetType().Name})");
            }
            openingWindow?.Invoke();
        }, lifetime, uiSink).ConfigureAwait(false);
    }

    private async Task<LanChannel> WaitForTrustedHostAsync(LanIdentityStore.Trust trust, CancellationToken cancellation)
    {
        using var wait = CancellationTokenSource.CreateLinkedTokenSource(cancellation, _shutdown.Token);
        var token = wait.Token;
        int delay = 1000;
        while (true)
        {
            token.ThrowIfCancellationRequested();
            trust = _store.Find(trust.Fingerprint, controller: false) ?? throw new LanRemoteException("Lan_ErrorNotPaired");
            var target = ParseEndpoint(trust.Address, trust.Port);
            try
            {
                var peers = await LanDiscovery.SearchAsync(token, trust.Fingerprint).ConfigureAwait(false);
                var found = peers.FirstOrDefault(peer => peer.Fingerprint == trust.Fingerprint && peer.CanControl);
                if (found != null) target = ParseEndpoint(found.Address, found.Port);
            }
            catch (SocketException) { }
            token.ThrowIfCancellationRequested();
            try
            {
                return await OpenTrustedHostAsync(target, trust, token).ConfigureAwait(false);
            }
            catch (LanRemoteException ex) when (ex.ResourceKey == "Lan_ErrorAddress") { }
            catch (SocketException) { }
            catch (IOException ex) when (ex is not LanRemoteException) { }
            catch (OperationCanceledException) when (!token.IsCancellationRequested) { }
            await Task.Delay(delay, token).ConfigureAwait(false);
            delay = Math.Min(delay * 2, 5000);
        }
    }

    private async Task<LanChannel> OpenTrustedHostAsync(IPEndPoint target, LanIdentityStore.Trust trust,
        CancellationToken cancellation)
    {
        var identity = _store.GetIdentity();
        var saved = ParseEndpoint(trust.Address, trust.Port);
        using var phase = CreateTimeout(cancellation, HandshakeTimeoutMs);
        try
        {
            return await LanChannel.ConnectAsync(target, identity, trust.Fingerprint, phase.Token).ConfigureAwait(false);
        }
        catch (Exception ex) when (!target.Equals(saved) && !cancellation.IsCancellationRequested &&
                                   !_shutdown.IsCancellationRequested &&
                                   (ex is IOException or SocketException or AuthenticationException or OperationCanceledException))
        {
            using var retry = CreateTimeout(cancellation, HandshakeTimeoutMs);
            return await LanChannel.ConnectAsync(saved, identity, trust.Fingerprint, retry.Token).ConfigureAwait(false);
        }
    }

    public bool Forget(string fingerprint, bool controller)
    {
        if (!_store.Remove(fingerprint, controller)) return false;
        if (controller) _coordinator.DisconnectLanController(fingerprint);
        else _coordinator.DisconnectLanTarget(fingerprint);
        DevicesChanged?.Invoke();
        return true;
    }

    private async Task RunHostAsync(HostListener host, byte[] fingerprint)
    {
        var limit = new LanRequestLimit(24, 6, 10_000);
        var tasks = new HashSet<Task>();
        var cancellation = host.Cancellation.Token;
        Task discovery = RunResponderAsync(host, fingerprint, cancellation);
        LanNetwork.Interface[] networks = [];
        long nextRefresh = 0;
        try
        {
            while (true)
            {
                var client = await host.Listener.AcceptTcpClientAsync(cancellation).ConfigureAwait(false);
                tasks.RemoveWhere(task => task.IsCompleted);
                long now = Environment.TickCount64;
                if (now >= nextRefresh)
                {
                    networks = LanNetwork.GetInterfaces();
                    nextRefresh = now + 2000;
                }

                if (tasks.Count >= MaxInboundConnections || !_coordinator.EffectiveAllowRemoteControl ||
                    client.Client.RemoteEndPoint is not IPEndPoint peer || client.Client.LocalEndPoint is not IPEndPoint local ||
                    !networks.Any(network => network.Address.Equals(local.Address) && network.Reaches(peer.Address)) ||
                    networks.Any(network => network.Address.Equals(peer.Address)) || !limit.TryAccept(peer.Address))
                {
                    client.Dispose();
                    continue;
                }

                tasks.Add(HandleClientAsync(host, client, cancellation));
            }
        }
        catch (Exception ex) when (ex is OperationCanceledException or SocketException or ObjectDisposedException or
                                   System.Net.NetworkInformation.NetworkInformationException)
        {
            if (!cancellation.IsCancellationRequested) _log.Warn($"LAN listener stopped ({ex.GetType().Name})");
        }
        finally
        {
            lock (_gate)
            {
                if (ReferenceEquals(_host, host)) StopHostingLocked();
            }

            try
            {
                await Task.WhenAll(tasks.Append(discovery)).ConfigureAwait(false);
            }
            finally
            {
                host.Cancellation.Dispose();
            }
        }
    }

    private Socket? BindDiscoverySocket()
    {
        Socket? socket = null;
        try
        {
            socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp)
            {
                ExclusiveAddressUse = true
            };
            socket.Bind(new IPEndPoint(IPAddress.Any, LanDiscovery.Port));
            return socket;
        }
        catch (SocketException ex)
        {
            socket?.Dispose();
            _log.Warn($"Could not bind LAN discovery ({ex.SocketErrorCode})");
            return null;
        }
    }

    private async Task RunResponderAsync(HostListener host, byte[] fingerprint, CancellationToken cancellation)
    {
        if (host.DiscoverySocket is not { } socket) return;
        try
        {
            await LanDiscovery.RespondAsync(socket, host.Port, fingerprint,
                () => _coordinator.EffectiveAllowRemoteControl ? LocalName : null, cancellation).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is OperationCanceledException or SocketException or ObjectDisposedException or
                                   System.Net.NetworkInformation.NetworkInformationException)
        {
            if (!cancellation.IsCancellationRequested) _log.Warn($"LAN discovery responder stopped ({ex.GetType().Name})");
        }
    }

    private async Task HandleClientAsync(HostListener host, TcpClient client, CancellationToken cancellation)
    {
        using (client)
        using (var phase = CreateTimeout(cancellation, HandshakeTimeoutMs))
        {
            try
            {
                using var channel = await LanChannel.AcceptAsync(client, host.Identity, phase.Token).ConfigureAwait(false);
                var request = await channel.ReadAsync(phase.Token).ConfigureAwait(false);
                if (!_coordinator.EffectiveAllowRemoteControl)
                {
                    await channel.RejectAsync(LanRejection.Unavailable, phase.Token).ConfigureAwait(false);
                    return;
                }

                switch (request.Type)
                {
                    case LanMessage.Probe when request.Data.Length == 0:
                        await channel.SendAsync(LanMessage.DeviceName, LanNames.Encode(LocalName), phase.Token).ConfigureAwait(false);
                        break;
                    case LanMessage.Pair:
                        await HandlePairingAsync(channel, request.Data, phase).ConfigureAwait(false);
                        break;
                    case LanMessage.Connect when request.Data.Length == 2:
                        var peer = _store.Find(channel.PeerFingerprint, controller: true);
                        if (peer == null)
                        {
                            await channel.RejectAsync(LanRejection.NotPaired, phase.Token).ConfigureAwait(false);
                            break;
                        }

                        phase.CancelAfter(Timeout.InfiniteTimeSpan);
                        await _coordinator.RunLanHostAsync(channel, request.Data, peer.Name, LocalName,
                            () => _store.Find(channel.PeerFingerprint, controller: true) != null, cancellation).ConfigureAwait(false);
                        break;
                }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or SocketException or AuthenticationException or
                                       OperationCanceledException or ObjectDisposedException or DecoderFallbackException or
                                       CryptographicException or JsonException or UnauthorizedAccessException or
                                       EntryPointNotFoundException or DllNotFoundException)
            {
                if (ex is CryptographicException or JsonException or UnauthorizedAccessException or
                    EntryPointNotFoundException or DllNotFoundException)
                    _log.Warn($"LAN handler could not initialize the session ({ex.GetType().Name})");
            }
        }
    }

    private async Task HandlePairingAsync(LanChannel channel, byte[] name, CancellationTokenSource phase)
    {
        string peerName = LanNames.Decode(name);
        if (_coordinator.HasActiveHostPipeline || Interlocked.CompareExchange(ref _activePairing, 1, 0) != 0)
        {
            await channel.RejectAsync(LanRejection.Busy, phase.Token).ConfigureAwait(false);
            return;
        }

        try
        {
            if (!_store.HasCapacity(channel.PeerFingerprint, controller: true))
            {
                await channel.RejectAsync(LanRejection.TrustListFull, phase.Token).ConfigureAwait(false);
                return;
            }

            await channel.SendAsync(LanMessage.DeviceName, LanNames.Encode(LocalName), phase.Token).ConfigureAwait(false);
            string code = await LanPairing.ExchangeCodeAsync(channel, _store.GetIdentity(), host: true, phase.Token)
                .ConfigureAwait(false);
            phase.Token.ThrowIfCancellationRequested();
            if (!_coordinator.EffectiveAllowRemoteControl || _coordinator.HasActiveHostPipeline ||
                !_pairingPrompts.TryAccept(channel.Remote.Address))
            {
                await channel.RejectAsync(LanRejection.Busy, phase.Token).ConfigureAwait(false);
                return;
            }
            phase.CancelAfter(TimeSpan.FromSeconds(PairingTimeoutSeconds));
            var prompt = new LanPairingPrompt(peerName, channel.Remote.Address.ToString(), code);
            await ConfirmPairingAsync(channel, prompt, phase.Token).ConfigureAwait(false);
            phase.Token.ThrowIfCancellationRequested();
            if (!_coordinator.EffectiveAllowRemoteControl || _coordinator.HasActiveHostPipeline)
            {
                await channel.RejectAsync(LanRejection.Unavailable, phase.Token).ConfigureAwait(false);
                return;
            }

            if (!_store.TrySave(new LanIdentityStore.Trust(channel.PeerFingerprint, peerName, true,
                    channel.Remote.Address.ToString(), channel.Remote.Port, channel.IsMobileController)))
            {
                await channel.RejectAsync(LanRejection.TrustListFull, phase.Token).ConfigureAwait(false);
                return;
            }

            await channel.SendAsync(LanMessage.PairSaved, phase.Token).ConfigureAwait(false);
            DevicesChanged?.Invoke();
        }
        finally
        {
            Volatile.Write(ref _activePairing, 0);
        }
    }

    private async Task ConfirmPairingAsync(LanChannel channel, LanPairingPrompt prompt, CancellationToken cancellation)
    {
        using var approval = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        var remote = channel.ExpectAsync(LanMessage.PairApproved, 0, approval.Token);
        try
        {
            var show = ApprovePairingAsync;
            Task<bool> local = show == null ? Task.FromResult(false) : show(prompt, approval.Token);
            if (await Task.WhenAny(local, remote).ConfigureAwait(false) == remote)
                await remote.ConfigureAwait(false);

            if (!await local.ConfigureAwait(false))
            {
                await channel.RejectAsync(LanRejection.Declined, cancellation).ConfigureAwait(false);
                throw new LanRemoteException("Lan_ErrorPairDeclined");
            }

            await channel.SendAsync(LanMessage.PairApproved, cancellation).ConfigureAwait(false);
            await remote.ConfigureAwait(false);
        }
        finally
        {
            approval.Cancel();
            try { await remote.ConfigureAwait(false); }
            catch (Exception ex) when (ex is IOException or InvalidDataException or OperationCanceledException or SocketException) { }
        }
    }

    private void RememberDetected(LanPeer peer)
    {
        lock (_gate)
        {
            PruneDetectedLocked();
            if (_detected.Count == MaxDiscoveredPeers && !_detected.ContainsKey(peer.Fingerprint))
                _detected.Remove(_detected.MinBy(item => item.Value.SeenAt).Key);
            _detected[peer.Fingerprint] = (peer, Environment.TickCount64);
        }
        DevicesChanged?.Invoke();
    }

    private void RememberConnectedEndpoint(string fingerprint, IPEndPoint target)
    {
        var updated = _store.UpdateHostAddress(fingerprint, target.Address.ToString(), target.Port);
        if (updated != null) RememberDetected(FromTrust(updated) with { IsOnline = true });
    }

    private bool PruneDetectedLocked()
    {
        long now = Environment.TickCount64;
        var expired = _detected.Where(item => now - item.Value.SeenAt >= DiscoveryLifetimeMs).ToArray();
        foreach (var item in expired)
            _detected.Remove(item.Key);
        return expired.Length != 0;
    }

    private static LanPeer FromTrust(LanIdentityStore.Trust peer) =>
        new(peer.Fingerprint, peer.Name, peer.Address, peer.Port, IsPaired: true, IsOnline: false,
            ControllerOnly: peer.CanControlThisPc, IsMobile: peer.IsMobile);

    private static IPEndPoint ParseEndpoint(string address, int port)
    {
        if (port is <= 0 or > 65535 || !LanNetwork.TryParseAddress(address, out var ip))
            throw new LanRemoteException("Lan_ErrorAddress");
        return new IPEndPoint(ip, port);
    }

    private CancellationTokenSource CreateTimeout(CancellationToken caller, int ms)
    {
        var token = CancellationTokenSource.CreateLinkedTokenSource(caller, _shutdown.Token);
        token.CancelAfter(ms);
        return token;
    }

    private void StopHostingLocked()
    {
        if (_host is not { } host) return;
        _host = null;
        host.Cancellation.Cancel();
        host.Listener.Stop();
        host.DiscoverySocket?.Dispose();
    }

    public void Dispose()
    {
        lock (_gate)
        {
            if (_shutdown.IsCancellationRequested) return;
            StopHostingLocked();
            _shutdown.Cancel();
        }
        _store.Dispose();
    }

    private sealed class HostListener(int port, TcpListener listener, Socket? discoverySocket,
        SslStreamCertificateContext identity, CancellationToken cancellation)
    {
        public int Port { get; } = port;
        public TcpListener Listener { get; } = listener;
        public Socket? DiscoverySocket { get; } = discoverySocket;
        public SslStreamCertificateContext Identity { get; } = identity;
        public CancellationTokenSource Cancellation { get; } = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
    }
}
