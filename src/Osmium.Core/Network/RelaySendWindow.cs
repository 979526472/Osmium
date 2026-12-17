namespace Osmium.Core.Network;

internal sealed class RelaySendWindow
{
    private const int MinBytes = 48 * 1024;
    private const int DefaultMaxBytes = 1024 * 1024;
    private const long SampleIntervalMs = 250;
    private readonly int _maxBytes;
    private long _sent, _received, _sampleBytes, _sampleMs;
    private int _limit = 256 * 1024;
    private readonly Queue<(long End, long At)> _pending = new(128);
    private long _minAckMs = long.MaxValue;
    private long _lastAckMs;
    private int _queueBudgetMs = 160;

    public RelaySendWindow(int maxBytes = DefaultMaxBytes)
    {
        _maxBytes = Math.Clamp(maxBytes, 256 * 1024, 4096 * 1024);
    }

    public long InFlight => Math.Max(0, Interlocked.Read(ref _sent) - Interlocked.Read(ref _received));
    public int Available => (int)Math.Max(0, Volatile.Read(ref _limit) - InFlight);

    public int QueueBudgetMs => Volatile.Read(ref _queueBudgetMs);

    public void Sent(int bytes)
    {
        lock (_pending)
        {
            long end = Interlocked.Add(ref _sent, bytes);
            if (_pending.Count == 128) _pending.Dequeue();
            _pending.Enqueue((end, Environment.TickCount64));
        }
    }

    public bool Acknowledge(long received, long nowMs)
    {
        if (received <= _received || received > Interlocked.Read(ref _sent)) return false;
        long sentAt = -1;
        lock (_pending)
        {
            while (_pending.TryPeek(out var batch) && batch.End <= received)
                sentAt = _pending.Dequeue().At;
        }
        if (nowMs - _lastAckMs > 3000)
        {
            _sampleMs = 0;
            _minAckMs = long.MaxValue;
        }
        _lastAckMs = nowMs;
        if (sentAt >= 0 && nowMs >= sentAt)
            _minAckMs = Math.Min(_minAckMs, nowMs - sentAt);
        long elapsed = nowMs - _sampleMs;
        if (_sampleMs == 0 || elapsed >= SampleIntervalMs)
        {
            if (_sampleMs != 0 && elapsed > 0)
            {
                double pathMs = Math.Min(_minAckMs, 360);
                double windowMs = Math.Clamp(pathMs * 1.3 + 65, 95, 500);
                double target = (received - _sampleBytes) * windowMs / elapsed;
                Volatile.Write(ref _limit, (int)Math.Clamp(target, MinBytes, _maxBytes));
                Volatile.Write(ref _queueBudgetMs, (int)Math.Clamp(pathMs + 55, 80, 220));
            }

            _sampleMs = nowMs;
            _sampleBytes = received;
        }

        Interlocked.Exchange(ref _received, received);
        return true;
    }
}
