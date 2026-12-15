using System.Net;

namespace Osmium.Core.Network;

internal sealed class LanPairingPromptLimit
{
    private const int MaxTotal = 6;
    private const int MaxPerAddress = 2;
    private readonly List<Attempt> _recent = [];

    private sealed record Attempt(IPAddress Address, string Fingerprint, long Started)
    {
        public bool Declined { get; set; }
    }

    public bool TryAccept(IPAddress address, string fingerprint)
    {
        lock (_recent)
        {
            long now = Environment.TickCount64;
            _recent.RemoveAll(attempt => now - attempt.Started >= 60_000);
            if (_recent.Count >= MaxTotal || _recent.Count(attempt =>
                    attempt.Address.Equals(address) && !(attempt.Declined && attempt.Fingerprint == fingerprint)) >= MaxPerAddress)
                return false;
            _recent.Add(new Attempt(address, fingerprint, now));
            return true;
        }
    }

    public void Declined(string fingerprint)
    {
        lock (_recent)
        {
            var attempt = _recent.LastOrDefault(entry => entry.Fingerprint == fingerprint);
            if (attempt != null) attempt.Declined = true;
        }
    }

    public void Clear(string fingerprint)
    {
        lock (_recent) _recent.RemoveAll(attempt => attempt.Fingerprint == fingerprint);
    }
}
