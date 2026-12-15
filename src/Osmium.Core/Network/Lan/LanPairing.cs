using System.Buffers.Binary;
using System.Globalization;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace Osmium.Core.Network;

internal static class LanPairing
{
    private const int NonceBytes = 32;

    public static string? CreateQrPayload(X509Certificate2 identity, int port, IEnumerable<LanNetwork.Interface> networks)
    {
        var addresses = networks.Select(network => network.Address).Where(LanNetwork.IsPrivate).Distinct();
        string targets = string.Join(",", addresses);
        if (targets.Length == 0 || port is < 1024 or > 65535) return null;
        return FormattableString.Invariant($"OSMIUM:LAN:1:{LanChannel.Fingerprint(identity)}:{port}:{targets}");
    }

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
