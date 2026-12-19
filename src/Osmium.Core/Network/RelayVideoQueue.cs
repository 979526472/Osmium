using System.Buffers;
using System.Runtime.InteropServices;

namespace Osmium.Core.Network;

internal sealed class RelayVideoQueue
{
    private const int QueuedAfterFrameDrop = 3;
    private readonly record struct Chunk(byte[] Buffer, int Length, int Group, long QueuedAt);

    internal readonly record struct Stats(int Bytes, long PeakAgeMs, long Dropped, long Expired,
        long EvictedKeys, bool NeedsKey);

    private readonly Queue<Chunk> _chunks = new();
    private int _bytes;
    private int _startedGroup;
    private int _lastDropped;
    private bool _needsKey;
    private bool _dropPending;
    private long _peakAgeMs, _dropped, _expired, _evictedKeys;

    public int Enqueue(IntPtr source, int length, int group, long now, int byteLimit, int budgetMs)
    {
        bool key = group <= -2;
        lock (_chunks)
        {
            if (!key && _needsKey) return Reject(group);
            bool pressure = false;
            int limit = key ? byteLimit * 2 : byteLimit;
            while (_bytes + length > limit && _chunks.TryPeek(out var head))
            {
                pressure = true;
                if (head.Group < 0 && !key) return Reject(group);
                if (key && head.Group == group) break;
                DropReferenceChain();
                if (!key && _needsKey) return Reject(group);
            }

            if (_chunks.TryPeek(out var first))
            {
                long age = now - first.QueuedAt;
                _peakAgeMs = Math.Max(_peakAgeMs, age);
                pressure |= age >= budgetMs * 2 / 3;
            }
            byte[] rented = ArrayPool<byte>.Shared.Rent(length);
            Marshal.Copy(source, rented, 0, length);
            _chunks.Enqueue(new Chunk(rented, length, group, now));
            _bytes += length;
            if (key) _needsKey = false;
            if (_dropPending)
            {
                _dropPending = false;
                return QueuedAfterFrameDrop;
            }
            return pressure ? 2 : 1;
        }
    }

    public bool TryDequeue(int available, long now, int budgetMs, out (byte[] Buf, int Len) item)
    {
        lock (_chunks)
        {
            while (_chunks.TryPeek(out var next))
            {
                long age = now - next.QueuedAt;
                _peakAgeMs = Math.Max(_peakAgeMs, age);
                if (budgetMs > 0 && next.Group > 0 && next.Group != _startedGroup && age > budgetMs)
                {
                    bool clearsInBatch = _bytes + 2 * _chunks.Count <= available && age <= budgetMs + budgetMs / 3;
                    if (!clearsInBatch)
                    {
                        ++_expired;
                        DropReferenceChain();
                        continue;
                    }
                }
                if (next.Length + 2 > available) break;
                _chunks.Dequeue();
                _bytes -= next.Length;
                _startedGroup = next.Group;
                item = (next.Buffer, next.Length);
                return true;
            }
        }

        item = default;
        return false;
    }

    private int Reject(int group)
    {
        _needsKey = true;
        _dropPending = true;
        if (_lastDropped != group) ++_dropped;
        _lastDropped = group;
        return 0;
    }

    private void DropReferenceChain()
    {
        _dropPending = true;
        do
        {
            int group = _chunks.Peek().Group;
            if (group > 0) ++_dropped;
            else ++_evictedKeys;
            _lastDropped = group;
            do
            {
                var chunk = _chunks.Dequeue();
                _bytes -= chunk.Length;
                ArrayPool<byte>.Shared.Return(chunk.Buffer);
            } while (_chunks.TryPeek(out var tail) && tail.Group == group);
        } while (_chunks.TryPeek(out var dependent) && dependent.Group > 0);
        if (_chunks.Count == 0) _needsKey = true;
    }

    public Stats TakeStats()
    {
        lock (_chunks)
        {
            var snapshot = new Stats(_bytes, _peakAgeMs, _dropped, _expired, _evictedKeys, _needsKey);
            _peakAgeMs = 0;
            return snapshot;
        }
    }

    public void Reset()
    {
        lock (_chunks)
        {
            while (_chunks.TryDequeue(out var chunk)) ArrayPool<byte>.Shared.Return(chunk.Buffer);
            _bytes = _startedGroup = _lastDropped = 0;
            _needsKey = false;
            _dropPending = false;
            _peakAgeMs = 0;
        }
    }
}
