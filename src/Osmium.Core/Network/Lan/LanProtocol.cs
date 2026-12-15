using System.Buffers.Binary;
using System.Globalization;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace Osmium.Core.Network;

internal enum LanMessage : byte
{
    Probe = 1,
    DeviceName,
    Pair,
    Commitment,
    Reveal,
    PairApproved,
    PairSaved,
    Connect,
    MediaOffer,
    Ready,
    Established,
    Rejected,
    PairQr = 13
}

internal enum LanRejection : byte
{
    PairingClosed = 1,
    Declined,
    NotPaired,
    Busy,
    Unavailable,
    TrustListFull,
    PairingRateLimited = 7,
    InvalidPairingCode = 8
}

public sealed class LanRemoteException(string resourceKey) : IOException(resourceKey)
{
    public string ResourceKey { get; } = resourceKey;
}

internal sealed class LanChannel : IDisposable
{
    private const int MaxPayload = 128;
    private const SslProtocols TlsProtocols = SslProtocols.Tls12 | SslProtocols.Tls13;
    private static readonly SslApplicationProtocol Protocol = new("osmium-lan/1");
    private readonly TcpClient _client;
    private readonly SslStream _stream;

    private LanChannel(TcpClient client, SslStream stream, string peerFingerprint)
    {
        _client = client;
        _stream = stream;
        PeerFingerprint = peerFingerprint;
        Local = (IPEndPoint)client.Client.LocalEndPoint!;
        Remote = (IPEndPoint)client.Client.RemoteEndPoint!;
    }

    public IPEndPoint Local { get; }
    public IPEndPoint Remote { get; }
    public string PeerFingerprint { get; }
    public bool IsMobileController => _stream.RemoteCertificate is X509Certificate2 peer &&
        peer.GetNameInfo(X509NameType.SimpleName, false) == "Osmium Mobile LAN";

    public static async Task<LanChannel> ConnectAsync(IPEndPoint target, X509Certificate2 identity,
        string? expectedFingerprint, CancellationToken cancellation)
    {
        var networks = LanNetwork.GetInterfaces();
        var candidates = networks.Where(item => item.Reaches(target.Address))
            .OrderByDescending(item => item.Mask).DistinctBy(item => (item.Index, item.Address)).ToArray();
        if (candidates.Length == 0 || networks.Any(item => item.Address.Equals(target.Address)))
            throw new LanRemoteException("Lan_ErrorAddress");

        for (int i = 0; i < candidates.Length - 1; i++)
        {
            using var probe = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
            probe.CancelAfter(Math.Min(1200, 3400 / candidates.Length));
            try
            {
                return await ConnectOnAsync(candidates[i], target, identity, expectedFingerprint, probe.Token)
                    .ConfigureAwait(false);
            }
            catch (Exception ex) when (!cancellation.IsCancellationRequested &&
                ex is not LanRemoteException && ex is SocketException or IOException or OperationCanceledException) { }
        }
        return await ConnectOnAsync(candidates[^1], target, identity, expectedFingerprint, cancellation)
            .ConfigureAwait(false);
    }

    private static async Task<LanChannel> ConnectOnAsync(LanNetwork.Interface network, IPEndPoint target,
        X509Certificate2 identity, string? expectedFingerprint, CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        var client = new TcpClient(AddressFamily.InterNetwork) { NoDelay = true };
        SslStream? stream = null;
        try
        {
            network.Bind(client.Client);
            await client.ConnectAsync(target, cancellation).ConfigureAwait(false);
            stream = new SslStream(client.GetStream());
            bool pinMismatch = false;
            string? peerFingerprint = null;
            try
            {
                await stream.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
                {
                    TargetHost = "osmium-lan",
                    EnabledSslProtocols = TlsProtocols,
                    ApplicationProtocols = [Protocol],
                    AllowRenegotiation = false,
                    AllowTlsResume = false,
                    ClientCertificates = [identity],
                    LocalCertificateSelectionCallback = (_, _, _, _, _) => identity,
                    CertificateChainPolicy = CreateChainPolicy(),
                    RemoteCertificateValidationCallback = (_, cert, _, _) =>
                    {
                        if (cert is not X509Certificate2 peer || !IsPeerCertificate(peer)) return false;
                        peerFingerprint = Fingerprint(peer);
                        pinMismatch = expectedFingerprint != null && expectedFingerprint != peerFingerprint;
                        return !pinMismatch;
                    }
                }, cancellation).ConfigureAwait(false);
            }
            catch (AuthenticationException) when (pinMismatch)
            {
                throw new LanRemoteException("Lan_ErrorIdentityChanged");
            }

            return CompleteTls(client, stream, peerFingerprint);
        }
        catch
        {
            stream?.Dispose();
            client.Dispose();
            throw;
        }
    }

    public static async Task<LanChannel> AcceptAsync(TcpClient client, SslStreamCertificateContext identity,
        CancellationToken cancellation)
    {
        client.NoDelay = true;
        var stream = new SslStream(client.GetStream());
        string? peerFingerprint = null;
        try
        {
            await stream.AuthenticateAsServerAsync(new SslServerAuthenticationOptions
            {
                ServerCertificateContext = identity,
                EnabledSslProtocols = TlsProtocols,
                ApplicationProtocols = [Protocol],
                AllowRenegotiation = false,
                AllowTlsResume = false,
                ClientCertificateRequired = true,
                CertificateChainPolicy = CreateChainPolicy(),
                RemoteCertificateValidationCallback = (_, cert, _, _) =>
                {
                    if (cert is not X509Certificate2 peer || !IsPeerCertificate(peer)) return false;
                    peerFingerprint = Fingerprint(peer);
                    return true;
                }
            }, cancellation).ConfigureAwait(false);
            return CompleteTls(client, stream, peerFingerprint);
        }
        catch
        {
            stream.Dispose();
            throw;
        }
    }

    private static LanChannel CompleteTls(TcpClient client, SslStream stream, string? peerFingerprint)
    {
        if (!stream.IsMutuallyAuthenticated || !stream.IsEncrypted || stream.NegotiatedApplicationProtocol != Protocol ||
            peerFingerprint == null)
            throw new AuthenticationException();

        return new LanChannel(client, stream, peerFingerprint);
    }

    private static X509ChainPolicy CreateChainPolicy() => new()
    {
        DisableCertificateDownloads = true,
        RevocationMode = X509RevocationMode.NoCheck
    };

    private static bool IsPeerCertificate(X509Certificate2 peer)
    {
        DateTime now = DateTime.Now;
        if (peer.RawData.Length > 2048 || now < peer.NotBefore || now > peer.NotAfter) return false;
        using var key = peer.GetECDsaPublicKey();
        return key is { KeySize: 256 };
    }

    public static string Fingerprint(X509Certificate2 cert) => Convert.ToHexString(cert.GetCertHash(HashAlgorithmName.SHA256));

    public async Task SendAsync(LanMessage type, ReadOnlyMemory<byte> payload, CancellationToken cancellation)
    {
        if (payload.Length > MaxPayload) throw new ArgumentOutOfRangeException(nameof(payload));
        var frame = new byte[3 + payload.Length];
        frame[0] = (byte)type;
        BinaryPrimitives.WriteUInt16BigEndian(frame.AsSpan(1), (ushort)payload.Length);
        payload.CopyTo(frame.AsMemory(3));
        try
        {
            await _stream.WriteAsync(frame, cancellation).ConfigureAwait(false);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(frame);
        }
    }

    public Task SendAsync(LanMessage type, CancellationToken cancellation) => SendAsync(type, ReadOnlyMemory<byte>.Empty, cancellation);

    public Task RejectAsync(LanRejection reason, CancellationToken cancellation) =>
        SendAsync(LanMessage.Rejected, new byte[] { (byte)reason }, cancellation);

    public async Task<(LanMessage Type, byte[] Data)> ReadAsync(CancellationToken cancellation)
    {
        var header = new byte[3];
        await _stream.ReadExactlyAsync(header, cancellation).ConfigureAwait(false);
        int length = BinaryPrimitives.ReadUInt16BigEndian(header.AsSpan(1));
        if (length > MaxPayload) throw new InvalidDataException();
        var data = new byte[length];
        await _stream.ReadExactlyAsync(data, cancellation).ConfigureAwait(false);
        return ((LanMessage)header[0], data);
    }

    public async Task<byte[]> ExpectAsync(LanMessage type, int? length, CancellationToken cancellation)
    {
        var message = await ReadAsync(cancellation).ConfigureAwait(false);
        if (message.Type == LanMessage.Rejected && message.Data.Length == 1)
        {
            throw new LanRemoteException((LanRejection)message.Data[0] switch
            {
                LanRejection.PairingClosed => "Lan_ErrorPairingClosed",
                LanRejection.Declined => "Lan_ErrorPairDeclined",
                LanRejection.NotPaired => "Lan_ErrorNotPaired",
                LanRejection.Busy => "Lan_ErrorBusy",
                LanRejection.TrustListFull => "Lan_ErrorTrustFull",
                LanRejection.PairingRateLimited => "Lan_ErrorPairingRateLimited",
                LanRejection.InvalidPairingCode => "Lan_ErrorInvalidPairingCode",
                _ => "Lan_ErrorUnavailable"
            });
        }

        if (message.Type != type || (length.HasValue && message.Data.Length != length))
            throw new InvalidDataException();
        return message.Data;
    }

    public async Task WaitForCloseAsync(CancellationToken cancellation)
    {
        if (await _stream.ReadAsync(new byte[1], cancellation).ConfigureAwait(false) != 0)
            throw new InvalidDataException();
    }

    public void Dispose()
    {
        _stream.Dispose();
        _client.Dispose();
    }
}

internal static class LanNames
{
    public const int MaxBytes = 64;
    private static readonly UTF8Encoding Utf8 = new(false, true);

    public static string Sanitize(string name)
    {
        var clean = new StringBuilder();
        int bytes = 0;
        foreach (var rune in name.EnumerateRunes())
        {
            if (Rune.GetUnicodeCategory(rune) is UnicodeCategory.Control or UnicodeCategory.Format or
                UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator) continue;
            if (bytes + rune.Utf8SequenceLength > MaxBytes) break;
            clean.Append(rune.ToString());
            bytes += rune.Utf8SequenceLength;
        }

        string result = clean.ToString().Trim();
        return result.Length == 0 ? "Osmium" : result;
    }

    public static byte[] Encode(string name) => Utf8.GetBytes(Sanitize(name));

    public static string Decode(ReadOnlySpan<byte> name)
    {
        if (name.IsEmpty || name.Length > MaxBytes) throw new InvalidDataException();
        return Sanitize(Utf8.GetString(name));
    }
}
