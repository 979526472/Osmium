using Osmium.Core.Interop;

namespace Osmium.Core.Network;

public sealed partial class P2PCoordinator
{
    private const byte FileWorkspacePacket = 0x40;
    private static readonly byte[] FileWorkspaceClose = [0];
    private const int FileWorkspacePacketCapacity = 1240;

    // A service can inherit the desktop settings but must never share its profile.
    private static readonly bool IsStandaloneFileUserSession = Environment.UserInteractive &&
        System.Diagnostics.Process.GetCurrentProcess().SessionId != 0;

    internal bool CanHostStandaloneFiles() => IsStandaloneFileUserSession && !_settings.IsServiceHostMode &&
        _settings.Settings.AllowStandaloneFiles && _account.IsLoggedIn;

    private bool _updateHandoff;

    // Reserve at the final updater check. Both directions register under this lock.
    public bool TryPrepareForRemoteUpdate(bool reserveHandoff)
    {
        lock (_clientLock)
        {
            if (_clientSessions.Count != 0 || _pendingIncomingPeers.Values.Any(peer => peer.FileTransferOnly)) return false;
            if (reserveHandoff) _updateHandoff = true;
            return true;
        }
    }

    public void CancelUpdateHandoff()
    {
        lock (_clientLock) _updateHandoff = false;
    }

    internal void StopStandaloneFileHosts()
    {
        CancellationTokenSource[] sessions;
        lock (_clientLock)
            sessions = _pendingIncomingPeers.Values.Where(peer => peer.FileTransferOnly)
                .Select(peer => peer.Lifetime).ToArray();
        foreach (var session in sessions) CancelSessionLifetime(session);
    }

    private string FileWorkspaceP2pFailure() =>
        Tr("FileTransfer_P2pRequired", "Could not establish a direct P2P connection. File transfer requires P2P.");

    private static bool IsFileWorkspaceP2p(IntPtr transport) =>
        NativeMethods.Osmium_GetTransportRoute(transport) is >= 1 and <= 3;

    private AuxTransferChannel CreateFileWorkspaceChannel(IntPtr transport, bool controller) =>
        new(controller, (data, length) => IsFileWorkspaceP2p(transport) && NativeMethods.Osmium_TransportSendPacket(
            transport, FileWorkspacePacket, data, length) == 1, _log, reliableUnderlyingTransport: false)
        {
            // This channel has no clipboard, port mapping or ordinary file batch endpoint.
            ValidateIncomingTransfer = (_, _) => AuxTransferRejectReason.Disabled,
        };

    private static Task<bool> PumpFileWorkspaceAsync(IntPtr transport, AuxTransferChannel channel,
        Func<bool> authorized, CancellationToken cancellation) => Task.Run(() =>
    {
        var buffer = new byte[FileWorkspacePacketCapacity];
        long lastReceived = Environment.TickCount64;
        long heartbeat = lastReceived;
        bool lost = false;
        try
        {
            while (!cancellation.IsCancellationRequested && authorized() && IsFileWorkspaceP2p(transport))
            {
                long now = Environment.TickCount64;
                if (now - lastReceived >= 10000) return lost = true;
                if (now >= heartbeat)
                {
                    NativeMethods.Osmium_TransportSendPacket(transport, FileWorkspacePacket, null, 0);
                    heartbeat = now + 2_000;
                }
                int result = NativeMethods.Osmium_TransportReceivePacket(transport, out byte packetType,
                    buffer, buffer.Length, 150, out int length);
                if (result < 0 && result != -2) return lost = true;
                if (result != 1 || packetType != FileWorkspacePacket) continue;
                if (length == 1) return lost = buffer[0] == 1;
                lastReceived = Environment.TickCount64;
                if (length > 0) channel.HandleIncomingPacket(buffer.AsSpan(0, length));
            }
            return lost = !cancellation.IsCancellationRequested && authorized();
        }
        finally
        {
            if (lost && IsFileWorkspaceP2p(transport))
                NativeMethods.Osmium_TransportSendPacket(transport, FileWorkspacePacket, [1], 1);
            else if (IsFileWorkspaceP2p(transport))
                NativeMethods.Osmium_TransportSendPacket(transport, FileWorkspacePacket, FileWorkspaceClose, FileWorkspaceClose.Length);
        }
    });
}
