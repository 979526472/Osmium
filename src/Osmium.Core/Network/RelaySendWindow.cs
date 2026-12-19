namespace Osmium.Core.Network;

internal sealed class RelaySendWindow
{
    private const int MinBytes = 48 * 1024;
    private const int InitialBytes = 256 * 1024;
    private const int DefaultMaxBytes = 1024 * 1024;
    private const long SampleIntervalMs = 200;
    private const int MaxPendingBatches = 512;
    private readonly int _maxBytes;
    private long _sent, _received, _sampleBytes, _sampleMs;
    private int _limit = InitialBytes;
    private readonly Queue<(long End, long At)> _pending = new(128);
    private long _minAckMs = long.MaxValue;
    private long _sampleMinAckMs = long.MaxValue;
    private long _samplePeakBytes;
    private long _holdGrowthUntil;
    private int _ackMs;
    private long _lastAckMs;
    private int _queueBudgetMs = 160;

    public RelaySendWindow(int maxBytes = DefaultMaxBytes)
    {
        _maxBytes = Math.Clamp(maxBytes, InitialBytes, 4096 * 1024);
    }

    public long InFlight => Math.Max(0, Interlocked.Read(ref _sent) - Interlocked.Read(ref _received));
    public int Limit => Volatile.Read(ref _limit);
    public int Available => (int)Math.Max(0, Limit - InFlight);
    public int AckMs => Volatile.Read(ref _ackMs);
    public int QueueBudgetMs => Volatile.Read(ref _queueBudgetMs);

    public void Sent(int bytes, long nowMs)
    {
        lock (_pending)
        {
            long end = Interlocked.Add(ref _sent, bytes);
            if (_pending.Count == MaxPendingBatches) _pending.Dequeue();
            _pending.Enqueue((end, nowMs));
            _samplePeakBytes = Math.Max(_samplePeakBytes, end - _received);
        }
    }

    public bool Acknowledge(long received, long nowMs)
    {
        lock (_pending)
        {
            if (received <= _received || received > _sent) return false;
            long sentAt = -1;
            while (_pending.TryPeek(out var batch) && batch.End <= received)
                sentAt = _pending.Dequeue().At;
            Interlocked.Exchange(ref _received, received);
            if (nowMs - _lastAckMs > 3000)
            {
                _sampleMs = 0;
                _minAckMs = _sampleMinAckMs = long.MaxValue;
                _samplePeakBytes = _sent - received;
            }
            _lastAckMs = nowMs;
            if (sentAt < 0 || nowMs < sentAt) return true;
            long ackMs = nowMs - sentAt;
            Volatile.Write(ref _ackMs, (int)Math.Min(ackMs, int.MaxValue));
            _minAckMs = Math.Min(_minAckMs, ackMs);
            _sampleMinAckMs = Math.Min(_sampleMinAckMs, ackMs);
            long elapsed = nowMs - _sampleMs;
            if (_sampleMs != 0 && elapsed < SampleIntervalMs) return true;
            if (_sampleMs != 0)
            {
                double windowMs = Math.Clamp(_minAckMs * 1.35 + 50, 95, 500);
                double target = (received - _sampleBytes) * windowMs / elapsed + 32 * 1024;
                int measured = (int)Math.Clamp(target, MinBytes, _maxBytes);
                int limit = _limit;
                bool delayed = _sampleMinAckMs > _minAckMs + Math.Max(35, _minAckMs / 2);
                if (delayed && _samplePeakBytes >= MinBytes / 2)
                {
                    limit = Math.Max(MinBytes, Math.Min(measured, limit * 85 / 100));
                    _holdGrowthUntil = nowMs + 600;
                }
                else if (!delayed && nowMs >= _holdGrowthUntil && _samplePeakBytes >= limit / 2)
                {
                    int growth = _samplePeakBytes >= limit * 3 / 4 ? 32 * 1024 : 0;
                    int maxGrowth = Math.Max(32 * 1024, limit / 2);
                    limit = Math.Min(_maxBytes, Math.Clamp(measured, limit + growth, limit + maxGrowth));
                }
                Volatile.Write(ref _limit, limit);
            }
            Volatile.Write(ref _queueBudgetMs, (int)Math.Clamp(_minAckMs + 55, 80, 220));
            _sampleMs = nowMs;
            _sampleBytes = received;
            _sampleMinAckMs = long.MaxValue;
            _samplePeakBytes = _sent - received;
            return true;
        }
    }
}
