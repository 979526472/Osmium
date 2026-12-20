using Osmium.Core.Network;

namespace Osmium.Core.Services;

// A paste reads bounded, independently replayable ranges and owns no staging files.
internal sealed class ClipboardPasteDownload(Func<int, long, int, Task<ReadOnlyMemory<byte>>> readRange,
    Action<ClipboardFileState> finish, Func<int, long, int, bool> reportRead)
{
    internal const int RangeSize = 256 * 1024;
    private const int ReadAhead = 2;
    private readonly Dictionary<(int Index, long Offset), Task<ReadOnlyMemory<byte>>> _pending = [];

    internal ReadOnlyMemory<byte> ReadRange(int index, long offset, long size, bool sequential)
    {
        int length = (int)Math.Min(RangeSize, size - offset);
        Task<ReadOnlyMemory<byte>> current;
        lock (_pending)
        {
            if (!_pending.Remove((index, offset), out var request))
                request = readRange(index, offset, length);
            current = request;
            if (sequential)
            {
                long next = offset + length;
                while (next < size && _pending.Count < ReadAhead)
                {
                    int count = (int)Math.Min(RangeSize, size - next);
                    if (!_pending.ContainsKey((index, next)))
                        _pending.Add((index, next), readRange(index, next, count));
                    next += count;
                }
            }
        }
        var bytes = current.GetAwaiter().GetResult();
        if (bytes.Length == length) return bytes;
        throw new IOException("The clipboard source did not provide the requested bytes.");
    }

    internal void Finish(ClipboardFileState result) => finish(result);
    internal bool ReportRead(int entry, long offset, int count) => reportRead(entry, offset, count);
}
