using System.Security.Cryptography;

namespace Osmium.Core.Network;

internal sealed class WorkspacePartial : IDisposable
{
    private static readonly object Sync = new();
    private static readonly Dictionary<string, WorkspacePartial> Pending = new(StringComparer.Ordinal);
    private readonly string _destination;
    private readonly long _size;
    private readonly string? _ticket;
    private readonly string _path;
    private readonly FileStream _stream;
    private readonly IncrementalHash? _hash;
    private bool _published;
    private bool _failed;
    private long _expires;

    private WorkspacePartial(string destination, long size, string? ticket)
    {
        _destination = destination;
        _size = size;
        _ticket = Valid(ticket) ? ticket : null;
        _path = Path.Combine(Path.GetDirectoryName(destination)!, $".osmium-incoming-{Guid.NewGuid():N}");
        _stream = new FileStream(_path, FileMode.CreateNew, FileAccess.Write, FileShare.None, 128 * 1024);
        if (_ticket != null) _hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
    }

    private static bool Valid(string? ticket) => ticket is { Length: 64 } && ticket.All(char.IsAsciiHexDigit);
    public long Position => _stream.Position;

    private static WorkspacePartial? Find(string destination, long size, string? ticket)
    {
        if (!Valid(ticket) || !Pending.TryGetValue(ticket!, out var part) || part._destination != destination ||
            part._size != size || part._expires <= Environment.TickCount64) return null;
        return part;
    }

    public static (long Start, string? Prefix) Inspect(string destination, long size, string? ticket)
    {
        lock (Sync)
        {
            var part = Find(destination, size, ticket);
            return part == null ? (0, null) : (part.Position, Convert.ToHexString(part._hash!.GetCurrentHash()));
        }
    }

    public static WorkspacePartial Open(string destination, long size, string? ticket, long start)
    {
        WorkspacePartial? part;
        lock (Sync)
        {
            part = Find(destination, size, ticket);
            if (start != 0 && part?.Position != start) throw new FileWorkspaceException("changed");
            if (part != null) Pending.Remove(ticket!);
        }
        if (start != 0) return part!;
        part?.Dispose();
        return new WorkspacePartial(destination, size, ticket);
    }

    public void Write(byte[] bytes)
    {
        try
        {
            if (bytes.Length > _size - Position) throw new FileWorkspaceException("size");
            _stream.Write(bytes);
            _hash?.AppendData(bytes);
        }
        catch
        {
            _failed = true;
            throw;
        }
    }

    public void Publish(Action? verify)
    {
        _failed = true;
        if (Position != _size) throw new FileWorkspaceException("size");
        _stream.Dispose();
        verify?.Invoke();
        File.Move(_path, _destination);
        _published = true;
    }

    public bool Park()
    {
        if (_failed || _ticket == null || Position <= 0 || Position >= _size) return false;
        lock (Sync)
        {
            if (Pending.Count >= FileWorkspace.MaxParallelFiles || !Pending.TryAdd(_ticket, this)) return false;
            _expires = Environment.TickCount64 + 300000;
        }
        _ = ExpireAsync(_expires);
        return true;
    }

    private async Task ExpireAsync(long expires)
    {
        await Task.Delay(TimeSpan.FromMinutes(5)).ConfigureAwait(false);
        lock (Sync)
        {
            if (_expires != expires || !Pending.TryGetValue(_ticket!, out var part) ||
                !ReferenceEquals(part, this)) return;
            Pending.Remove(_ticket!);
        }
        Dispose();
    }

    public static async Task<long> VerifyAsync(Stream stream, long size, long start, string? prefix,
        CancellationToken token)
    {
        if (start == 0) return 0;
        if (start < 0 || start >= size || !Valid(prefix)) throw new FileWorkspaceException("changed");
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buffer = new byte[128 * 1024];
        while (stream.Position < start)
        {
            int count = (int)Math.Min(buffer.Length, start - stream.Position);
            int read = await stream.ReadAsync(buffer.AsMemory(0, count), token).ConfigureAwait(false);
            if (read == 0) throw new FileWorkspaceException("changed");
            hash.AppendData(buffer.AsSpan(0, read));
        }
        if (!CryptographicOperations.FixedTimeEquals(hash.GetHashAndReset(), Convert.FromHexString(prefix!)))
            throw new FileWorkspaceException("changed");
        return start;
    }

    public void Dispose()
    {
        _hash?.Dispose();
        try { _stream.Dispose(); } catch (IOException) { }
        if (_published) return;
        try { File.Delete(_path); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }
}
