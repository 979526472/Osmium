using System.Buffers.Binary;
using System.Globalization;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace Osmium.Core.Network;

internal static class LanPairing
{
    private const int NonceBytes = 32;

    public static async Task<string> ExchangeCodeAsync(LanChannel channel, X509Certificate2 identity, bool host,
        CancellationToken cancellation)
    {
        string ownFingerprint = LanChannel.Fingerprint(identity);
        if (ownFingerprint == channel.PeerFingerprint) throw new InvalidDataException();
        byte[] controller = Convert.FromHexString(host ? channel.PeerFingerprint : ownFingerprint);
        byte[] controlled = Convert.FromHexString(host ? ownFingerprint : channel.PeerFingerprint);
        byte[] nonce = RandomNumberGenerator.GetBytes(NonceBytes);
        byte[] commitment = Commit(host, controller, controlled, nonce);
        await channel.SendAsync(LanMessage.Commitment, commitment, cancellation).ConfigureAwait(false);
        byte[] peerCommitment = await channel.ExpectAsync(LanMessage.Commitment, 32, cancellation).ConfigureAwait(false);
        await channel.SendAsync(LanMessage.Reveal, nonce, cancellation).ConfigureAwait(false);
        byte[] peerNonce = await channel.ExpectAsync(LanMessage.Reveal, NonceBytes, cancellation).ConfigureAwait(false);
        byte[] expected = Commit(!host, controller, controlled, peerNonce);
        if (!CryptographicOperations.FixedTimeEquals(expected, peerCommitment)) throw new InvalidDataException();

        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        hash.AppendData("Osmium LAN pairing verification v1"u8);
        hash.AppendData(controller);
        hash.AppendData(controlled);
        hash.AppendData(host ? peerNonce : nonce);
        hash.AppendData(host ? nonce : peerNonce);
        ulong value = BinaryPrimitives.ReadUInt64BigEndian(hash.GetHashAndReset()) % 100_000_000UL;
        string digits = value.ToString("D8", CultureInfo.InvariantCulture);
        return $"{digits[..4]} {digits[4..]}";
    }

    private static byte[] Commit(bool host, byte[] controller, byte[] controlled, byte[] nonce)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        hash.AppendData(host ? "Osmium LAN host commitment v1"u8 : "Osmium LAN controller commitment v1"u8);
        hash.AppendData(controller);
        hash.AppendData(controlled);
        hash.AppendData(nonce);
        return hash.GetHashAndReset();
    }
}

internal sealed class LanPairingInvitation(string fingerprint, int port, string targets) : IDisposable
{
    internal static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(1);
    private readonly byte[] _secret = RandomNumberGenerator.GetBytes(32);
    private readonly long _issued = Environment.TickCount64;
    private readonly DateTimeOffset _expires = DateTimeOffset.UtcNow + Lifetime;
    private bool _disposed;

    public string Targets => targets;
    public bool IsValid => !_disposed && Environment.TickCount64 - _issued < Lifetime.TotalMilliseconds &&
                           DateTimeOffset.UtcNow < _expires;
    public string Payload => FormattableString.Invariant($"OSMIUM:LAN:2:{fingerprint}:{port}:{targets}:{Convert.ToHexString(_secret)}");

    public bool Verify(string controller, ReadOnlySpan<byte> request)
    {
        if (!IsValid || controller == fingerprint || request.Length <= SHA256.HashSizeInBytes ||
            request.Length > SHA256.HashSizeInBytes + LanNames.MaxBytes) return false;
        using var mac = IncrementalHash.CreateHMAC(HashAlgorithmName.SHA256, _secret);
        mac.AppendData(Encoding.ASCII.GetBytes($"Osmium LAN QR v2:{fingerprint}:{controller}:"));
        mac.AppendData(request[SHA256.HashSizeInBytes..]);
        return CryptographicOperations.FixedTimeEquals(mac.GetHashAndReset(), request[..SHA256.HashSizeInBytes]);
    }

    public void Dispose()
    {
        _disposed = true;
        CryptographicOperations.ZeroMemory(_secret);
    }
}
