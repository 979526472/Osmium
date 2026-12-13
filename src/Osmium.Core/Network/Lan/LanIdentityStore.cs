using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using Osmium.Core.Helpers;

namespace Osmium.Core.Network;

internal sealed class LanIdentityStore(string directory) : IDisposable
{
    public const int MaxPeersPerDirection = 32;
    private const int MaxIdentityBytes = 16 * 1024;
    private const int MaxTrustBytes = 64 * 1024;
    private static readonly byte[] IdentityEntropy = "Osmium LAN identity v1"u8.ToArray();
    private static readonly byte[] TrustEntropy = "Osmium LAN pairing v1"u8.ToArray();

    private readonly object _gate = new();
    private readonly string _identityPath = Path.Combine(directory, "lan-identity.dat");
    private readonly string _trustPath = Path.Combine(directory, "lan-pairings.dat");
    private X509Certificate2? _identity;
    private Trust[]? _trust;
    private bool _disposed;

    internal sealed record Trust(string Fingerprint, string Name, bool CanControlThisPc, string Address, int Port,
        bool IsMobile = false);

    public X509Certificate2 GetIdentity()
    {
        lock (_gate)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (_identity != null) return _identity;

            var pfx = ReadProtected(_identityPath, MaxIdentityBytes, IdentityEntropy);
            if (pfx == null)
            {
                using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
                var request = new CertificateRequest("CN=Osmium LAN", key, HashAlgorithmName.SHA256);
                request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, critical: true));
                request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, critical: true));
                request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(new OidCollection
                {
                    new("1.3.6.1.5.5.7.3.1"),
                    new("1.3.6.1.5.5.7.3.2")
                }, critical: false));
                DateTimeOffset now = DateTimeOffset.UtcNow;
                using var created = request.CreateSelfSigned(now.AddDays(-1), now.AddYears(10));
                pfx = created.Export(X509ContentType.Pkcs12);
            }

            try
            {
                var identity = X509CertificateLoader.LoadPkcs12(pfx, null, X509KeyStorageFlags.UserKeySet);
                try
                {
                    if (!File.Exists(_identityPath)) WriteProtected(_identityPath, pfx, IdentityEntropy);
                    return _identity = identity;
                }
                catch
                {
                    identity.Dispose();
                    throw;
                }
            }
            finally
            {
                CryptographicOperations.ZeroMemory(pfx);
            }
        }
    }

    public Trust[] GetPeers(bool controllers)
    {
        lock (_gate) return ReadTrust().Where(entry => entry.CanControlThisPc == controllers).ToArray();
    }

    public Trust? Find(string fingerprint, bool controller)
    {
        lock (_gate) return ReadTrust().FirstOrDefault(entry =>
            entry.Fingerprint == fingerprint && entry.CanControlThisPc == controller);
    }

    public bool HasCapacity(string fingerprint, bool controller)
    {
        lock (_gate)
        {
            var entries = ReadTrust().Where(entry => entry.CanControlThisPc == controller).ToArray();
            return entries.Length < MaxPeersPerDirection || entries.Any(entry => entry.Fingerprint == fingerprint);
        }
    }

    public bool TrySave(Trust trust)
    {
        lock (_gate)
        {
            if (!HasCapacity(trust.Fingerprint, trust.CanControlThisPc)) return false;
            var entries = ReadTrust();
            var old = entries.FirstOrDefault(entry => Matches(entry, trust.Fingerprint, trust.CanControlThisPc));
            if (old == trust) return true;
            SaveTrust(entries.Where(entry => !Matches(entry, trust.Fingerprint, trust.CanControlThisPc)).Append(trust).ToArray());
            return true;
        }
    }

    public bool Remove(string fingerprint, bool controller)
    {
        lock (_gate)
        {
            var entries = ReadTrust();
            var next = entries.Where(entry => !Matches(entry, fingerprint, controller)).ToArray();
            if (next.Length == entries.Length) return false;
            SaveTrust(next);
            return true;
        }
    }

    public Trust? UpdateHostAddress(string fingerprint, string address, int port)
    {
        lock (_gate)
        {
            var entry = Find(fingerprint, controller: false);
            if (entry == null) return null;
            var updated = entry with { Address = address, Port = port };
            TrySave(updated);
            return updated;
        }
    }

    private static bool Matches(Trust entry, string fingerprint, bool controller) =>
        entry.Fingerprint == fingerprint && entry.CanControlThisPc == controller;

    private Trust[] ReadTrust()
    {
        if (_trust != null) return _trust;
        var bytes = ReadProtected(_trustPath, MaxTrustBytes, TrustEntropy);
        if (bytes == null) return _trust = [];
        try
        {
            var entries = JsonSerializer.Deserialize<Trust[]>(bytes) ?? [];
            _trust = entries.Where(entry => entry is { Fingerprint.Length: 64, Name.Length: > 0, Port: > 0 and <= 65535 } &&
                entry.Fingerprint.All(c => char.IsAsciiHexDigitUpper(c)) &&
                LanNetwork.TryParseAddress(entry.Address ?? "", out _))
                .GroupBy(entry => entry.CanControlThisPc)
                .SelectMany(group => group.DistinctBy(entry => entry.Fingerprint).Take(MaxPeersPerDirection)).ToArray();
            return _trust;
        }
        finally
        {
            CryptographicOperations.ZeroMemory(bytes);
        }
    }

    private void SaveTrust(Trust[] entries)
    {
        var data = JsonSerializer.SerializeToUtf8Bytes(entries);
        try
        {
            WriteProtected(_trustPath, data, TrustEntropy);
            _trust = entries;
        }
        finally
        {
            CryptographicOperations.ZeroMemory(data);
        }
    }

    private static byte[]? ReadProtected(string path, int maxBytes, byte[] entropy)
    {
        if (!File.Exists(path)) return null;
        using var file = File.OpenRead(path);
        if (file.Length is <= 0 || file.Length > maxBytes) throw new InvalidDataException();
        var bytes = new byte[(int)file.Length];
        file.ReadExactly(bytes);
        return DpapiStorageHelper.UnprotectBytes(bytes, entropy) ?? throw new CryptographicException();
    }

    private static void WriteProtected(string path, byte[] value, byte[] entropy)
    {
        var encrypted = DpapiStorageHelper.ProtectBytes(value, entropy, "Osmium LAN", localMachineScope: false) ??
            throw new CryptographicException();
        DpapiStorageHelper.WriteBytesAtomic(path, encrypted);
    }

    public void Dispose()
    {
        lock (_gate)
        {
            _disposed = true;
            _identity?.Dispose();
            _identity = null;
        }
    }
}
