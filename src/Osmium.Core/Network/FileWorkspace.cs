using System.Collections.Concurrent;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed record WorkspaceEntry(string Name, bool Directory, long Size, long Modified);
public sealed record WorkspaceVolume(string Label, string Path);
public sealed record WorkspaceFolder(string Path, IReadOnlyList<WorkspaceEntry> Entries, int? Next,
    bool CanUpload, bool CanDownload, string? Parent = null, bool Limited = false);

public sealed class FileWorkspaceException(string code) : IOException(code)
{
    public string Code { get; } = code;
}

// Per authenticated file session. Only the controller creates job IDs.
public sealed class FileWorkspace : IDisposable
{
    public const int MaxParallelFiles = 8;
    private const int PageSize = 24;
    private const int MaxDirectoryEntries = 24000;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };

    private sealed record Message(uint Id, string Op, string? Path = null, long Size = 0,
        int Offset = 0, string? Error = null, WorkspaceEntry[]? Entries = null,
        int? Next = null, bool CanUpload = false, bool CanDownload = false, string? Parent = null,
        WorkspaceVolume[]? Volumes = null, bool Limited = false, string? Ticket = null,
        long Start = 0, string? Prefix = null);

    private sealed record DirectorySnapshot(string Path, DateTime Modified,
        (string Name, bool Directory)[] Entries, long Accessed);

    private sealed class Grant(string destination, long size, CancellationToken token, string? ticket)
    {
        public readonly string Destination = destination;
        public readonly long Size = size;
        public readonly string? Ticket = ticket;
        public readonly (long Start, string? Prefix) Resume = WorkspacePartial.Inspect(destination, size, ticket);
        public readonly CancellationToken Token = token;
        public readonly long Created = Environment.TickCount64;
        public readonly TaskCompletionSource<string?> Finished = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Action<long>? Progress;
        public bool Opened;
    }

    private readonly AuxTransferChannel _channel;
    private readonly string? _sharedRoot;
    private readonly Func<bool> _direct;
    private readonly Func<bool> _canReceive;
    private readonly Func<bool> _canSend;
    private readonly CancellationTokenSource _lifetime = new();
    private readonly CancellationToken _closed;
    private readonly ConcurrentDictionary<uint, TaskCompletionSource<Message>> _requests = new();
    private readonly ConcurrentDictionary<uint, Grant> _grants = new();
    private readonly ConcurrentDictionary<uint, CancellationTokenSource> _hostJobs = new();
    private readonly SemaphoreSlim _hostSlots = new(MaxParallelFiles, MaxParallelFiles);
    private readonly object _destinationLock = new();
    private readonly object _listingLock = new();
    private DirectorySnapshot? _snapshot;
    private int _activeListings;
    private uint _latestListingId;
    private int _nextId;

    public FileWorkspace(AuxTransferChannel channel, Func<bool> direct, Func<bool> canReceive,
        Func<bool> canSend) : this(channel, null, direct, canReceive, canSend)
    {
    }

    private FileWorkspace(AuxTransferChannel channel, string? sharedRoot, Func<bool> direct,
        Func<bool> canReceive, Func<bool> canSend)
    {
        _channel = channel;
        _sharedRoot = sharedRoot;
        _direct = direct;
        _canReceive = canReceive;
        _canSend = canSend;
        _closed = _lifetime.Token;
        channel.WorkspaceControlReceived = HandleMessage;
        channel.OpenWorkspaceFile = OpenFile;
    }

    internal static FileWorkspace ForHost(AuxTransferChannel channel, string root, Func<bool> direct,
        Func<bool> canReceive, Func<bool> canSend) =>
        new(channel, root, direct, canReceive, canSend);

    public async Task<IReadOnlyList<WorkspaceVolume>> ListRemoteVolumesAsync(CancellationToken cancellationToken)
    {
        var reply = await RequestAsync(new(NextId(), "roots"), cancellationToken).ConfigureAwait(false);
        return reply.Volumes ?? [];
    }

    public async Task<WorkspaceFolder> ListRemoteAsync(string path, int offset, CancellationToken cancellationToken)
    {
        var reply = await RequestAsync(new(NextId(), "list", path, Offset: offset), cancellationToken)
            .ConfigureAwait(false);
        var next = reply.Limited && reply.Next >= MaxDirectoryEntries ? null : reply.Next;
        return new(reply.Path ?? "", reply.Entries ?? [], next, reply.CanUpload, reply.CanDownload, reply.Parent, reply.Limited);
    }

    public Task CreateRemoteFolderAsync(string path, CancellationToken cancellationToken) =>
        RequestAsync(new(NextId(), "mkdir", path), cancellationToken);

    public static IDisposable DeferFolderReveal(string directory) => ReceivedFileFolders.Begin(directory);

    public async Task<string> UploadAsync(string source, string target, long size, Action<long> progress,
        Action<string> destination, CancellationToken cancellationToken, string? ticket = null)
    {
        CheckAccess(_canSend);
        CheckSize(size);
        uint id = NextId();
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(_closed, cancellationToken);
        bool saved = false;
        try
        {
            var reply = await RequestAsync(new(id, "upload", target, size, Ticket: ticket), linked.Token).ConfigureAwait(false);
            if (string.IsNullOrEmpty(reply.Path)) throw new FileWorkspaceException("target");
            destination(reply.Path);
            using var stream = OpenSource(source, size);
            long start = await WorkspacePartial.VerifyAsync(stream, size, reply.Start, reply.Prefix, linked.Token)
                .ConfigureAwait(false);
            progress(start);
            if (!await _channel.SendWorkspaceFileAsync(stream, size - start, id, n => progress(start + n),
                    () => Ready(_canSend), linked.Token)
                .ConfigureAwait(false))
            {
                linked.Token.ThrowIfCancellationRequested();
                throw new FileWorkspaceException("transfer");
            }
            saved = true;
            progress(size);
            return reply.Path;
        }
        finally
        {
            if (!saved) await NotifyCancelAsync(id).ConfigureAwait(false);
        }
    }

    public async Task<string> DownloadAsync(string source, string destinationFolder, long size, Action<long> progress,
        Action<string> destination, CancellationToken cancellationToken, string? ticket = null)
    {
        CheckAccess(_canReceive);
        CheckSize(size);
        string name = source[(source.LastIndexOf('/') + 1)..];
        if (!IsPortableName(name)) throw new FileWorkspaceException("target");
        uint id = NextId();
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(_closed, cancellationToken);
        var grant = ReserveDestination(id, Path.Combine(destinationFolder, name), size, linked.Token, ticket);
        grant.Progress = progress;
        bool saved = false;
        try
        {
            destination(grant.Destination);
            await RequestAsync(new(id, "download", source, size, Start: grant.Resume.Start,
                Prefix: grant.Resume.Prefix), linked.Token).ConfigureAwait(false);
            // The data lane times out independently once it starts. This also handles a peer
            // that acknowledged the request but never opened the data lane.
            while (true)
            {
                try
                {
                    var result = await grant.Finished.Task.WaitAsync(TimeSpan.FromSeconds(1), linked.Token)
                        .ConfigureAwait(false);
                    if (result == null) throw new FileWorkspaceException("transfer");
                    saved = true;
                    return result;
                }
                catch (TimeoutException)
                {
                    CheckAccess(_canReceive);
                    lock (grant)
                        if (!grant.Opened && Environment.TickCount64 - grant.Created > 20000)
                            throw new FileWorkspaceException("timeout");
                }
            }
        }
        finally
        {
            linked.Cancel();
            _grants.TryRemove(id, out _);
            if (!saved) await NotifyCancelAsync(id).ConfigureAwait(false);
        }
    }

    private uint NextId() => unchecked((uint)Interlocked.Increment(ref _nextId));

    private async Task<Message> RequestAsync(Message request, CancellationToken cancellationToken)
    {
        CheckAccess();
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(_closed, cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        var received = new TaskCompletionSource<Message>(TaskCreationOptions.RunContinuationsAsynchronously);
        _requests[request.Id] = received;
        try
        {
            if (!await SendAsync(request, deadline.Token).ConfigureAwait(false) && !received.Task.IsCompleted)
            {
                deadline.Token.ThrowIfCancellationRequested();
                throw new FileWorkspaceException("unsupported");
            }
            var reply = await received.Task.WaitAsync(deadline.Token).ConfigureAwait(false);
            if (reply.Error is { } error) throw new FileWorkspaceException(error);
            return reply;
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested && !_closed.IsCancellationRequested)
        {
            throw new FileWorkspaceException("timeout");
        }
        finally
        {
            _requests.TryRemove(request.Id, out _);
        }
    }

    private async Task NotifyCancelAsync(uint id)
    {
        if (!Ready()) return;
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(_closed);
        timeout.CancelAfter(TimeSpan.FromMilliseconds(500));
        await SendAsync(new(id, "cancel"), timeout.Token).ConfigureAwait(false);
    }

    private bool Ready(Func<bool>? permission = null) =>
        !_closed.IsCancellationRequested && _direct() && (permission?.Invoke() ?? true);

    private void CheckAccess(Func<bool>? permission = null)
    {
        _closed.ThrowIfCancellationRequested();
        if (!_direct()) throw new FileWorkspaceException("direct");
        if (permission?.Invoke() == false) throw new FileWorkspaceException("denied");
    }

    private static void CheckSize(long size)
    {
        if (size < 0) throw new FileWorkspaceException("size");
    }

    private Task<bool> SendAsync(Message message, CancellationToken cancellationToken) =>
        _channel.SendWorkspaceControlAsync(JsonSerializer.SerializeToUtf8Bytes(message, Json), cancellationToken);

    private void HandleMessage(byte[] bytes)
    {
        if (!Ready()) return;
        Message? message;
        try { message = JsonSerializer.Deserialize<Message>(bytes, Json); }
        catch (JsonException) { return; }
        if (message == null || message.Id == 0) return;
        if (_sharedRoot == null)
        {
            if (message.Op == "reply" && _requests.TryGetValue(message.Id, out var request))
                request.TrySetResult(message);
            return;
        }
        _ = ServeAsync(message);
    }

    private async Task ServeAsync(Message request)
    {
        if (request.Op == "cancel")
        {
            if (_hostJobs.TryGetValue(request.Id, out var job))
            {
                try { job.Cancel(); }
                catch (ObjectDisposedException) { }
            }
            _grants.TryRemove(request.Id, out _);
            return;
        }

        string requestedPath = request.Path ?? "";
        Message reply = new(request.Id, "reply");
        Stream? stream = null;
        CancellationTokenSource? uploadOrDownload = null;
        bool added = false;
        bool slot = false;
        try
        {
            if (!Ready(_canSend) && !Ready(_canReceive)) throw new FileWorkspaceException("denied");
            switch (request.Op)
            {
                case "roots":
                    reply = reply with { Volumes = await Task.Run(GetLocalVolumes, _closed).ConfigureAwait(false) };
                    break;
                case "list":
                    // A timed-out network drive can still be blocked in synchronous directory I/O.
                    lock (_listingLock)
                    {
                        if (_activeListings >= 2) throw new FileWorkspaceException("busy");
                        _activeListings++;
                        _latestListingId = request.Id;
                    }
                    try
                    {
                        reply = await Task.Run(() => ListPage(requestedPath, request.Offset, reply), _closed)
                            .ConfigureAwait(false);
                    }
                    finally { lock (_listingLock) _activeListings--; }
                    break;
                case "mkdir":
                    CheckAccess(_canReceive);
                    ResolveRemote(requestedPath, createDirectories: true);
                    break;
                case "upload":
                case "download":
                    bool upload = request.Op == "upload";
                    CheckAccess(upload ? _canReceive : _canSend);
                    CheckSize(request.Size);
                    if (!(slot = _hostSlots.Wait(0))) throw new FileWorkspaceException("busy");
                    uploadOrDownload = CancellationTokenSource.CreateLinkedTokenSource(_closed);
                    if (!(added = _hostJobs.TryAdd(request.Id, uploadOrDownload)))
                        throw new FileWorkspaceException("busy");
                    string path = ResolveRemote(requestedPath, file: true, createDirectories: upload);
                    if (upload)
                    {
                        var grant = ReserveDestination(request.Id, path, request.Size, uploadOrDownload.Token, request.Ticket);
                        uploadOrDownload.CancelAfter(TimeSpan.FromSeconds(25));
                        if (await SendAsync(reply with { Path = ToWirePath(grant.Destination),
                                Start = grant.Resume.Start, Prefix = grant.Resume.Prefix }, _closed).ConfigureAwait(false))
                        {
                            await grant.Finished.Task.WaitAsync(uploadOrDownload.Token).ConfigureAwait(false);
                        }
                    }
                    else
                    {
                        stream = OpenSource(path, request.Size);
                        long start = await WorkspacePartial.VerifyAsync(stream, request.Size, request.Start,
                            request.Prefix, uploadOrDownload.Token).ConfigureAwait(false);
                        CheckAccess(_canSend);
                        if (await SendAsync(reply with { Path = ToWirePath(path), Start = start }, _closed).ConfigureAwait(false))
                        {
                            var transferred = stream;
                            stream = null;
                            await _channel.SendWorkspaceFileAsync(transferred, request.Size - start, request.Id,
                                _ => { }, () => Ready(_canSend), uploadOrDownload.Token).ConfigureAwait(false);
                        }
                    }
                    return;
                default:
                    throw new FileWorkspaceException("unsupported");
            }
        }
        catch (FileWorkspaceException ex) { reply = reply with { Error = ex.Code }; }
        catch (OperationCanceledException) { return; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
        {
            reply = reply with { Error = "target" };
        }
        finally
        {
            if (added)
            {
                _grants.TryRemove(request.Id, out _);
                _hostJobs.TryRemove(request.Id, out _);
            }
            uploadOrDownload?.Dispose();
            stream?.Dispose();
            if (slot) _hostSlots.Release();
        }
        if (Ready()) await SendAsync(reply, _closed).ConfigureAwait(false);
    }

    private WorkspaceFileSink? OpenFile(uint id, long size)
    {
        if (!Ready(_canReceive) || !_grants.TryGetValue(id, out var grant) ||
            (grant.Size != size && grant.Size - grant.Resume.Start != size)) return null;
        lock (grant)
        {
            if (grant.Opened || grant.Token.IsCancellationRequested || Environment.TickCount64 - grant.Created > 25000)
                return null;
            grant.Opened = true;
        }
        try
        {
            if (_hostJobs.TryGetValue(id, out var job)) job.CancelAfter(Timeout.Infinite);
            if (_sharedRoot != null)
                ResolveRemote(grant.Destination, file: true);
            return new WorkspaceFileSink(grant.Destination, () => Ready(_canReceive) && !grant.Token.IsCancellationRequested,
                grant.Progress, grant.Finished, _sharedRoot == null ? null : () =>
                    ResolveRemote(grant.Destination, file: true), grant.Size, grant.Ticket, grant.Size - size);
        }
        catch
        {
            grant.Finished.TrySetResult(null);
            throw;
        }
    }

    public static WorkspaceVolume[] GetLocalVolumes() => DriveInfo.GetDrives()
        .Where(IsAvailableVolume)
        .Select(drive => new WorkspaceVolume(drive.Name[..2], ToWirePath(drive.Name))).ToArray();

    private static bool IsAvailableVolume(DriveInfo drive) =>
        drive.DriveType is DriveType.Fixed or DriveType.Removable or DriveType.CDRom or DriveType.Network or DriveType.Ram &&
        drive.IsReady;

    private static string ToWirePath(string path) => path.Replace('\\', '/');

    private string ResolveRemote(string requestedPath, bool file = false, bool createDirectories = false)
    {
        string absolute = ToWirePath(requestedPath.Length == 0 && !file && !createDirectories
            ? _sharedRoot! : requestedPath);
        if (absolute.Length < 3 || !char.IsAsciiLetter(absolute[0]) || absolute[1] != ':' || absolute[2] != '/')
            throw new FileWorkspaceException("target");
        string root = char.ToUpperInvariant(absolute[0]) + ":/";
        if (!IsAvailableVolume(new DriveInfo(root)))
            throw new FileWorkspaceException("target");
        string relative = file ? absolute[3..] : absolute[3..].TrimEnd('/');
        var parts = SplitRelative(relative, allowEmpty: !file && !createDirectories);
        string path = Path.GetFullPath(root);
        EnsureDirectory(path, create: false);
        for (int index = 0; index < parts.Length; index++)
        {
            path = Path.Combine(path, parts[index]);
            if (file && index == parts.Length - 1)
            {
                if (TryAttributes(path, out var attributes) &&
                    (attributes & (FileAttributes.ReparsePoint | FileAttributes.Device)) != 0)
                    throw new FileWorkspaceException("target");
            }
            else
            {
                EnsureDirectory(path, createDirectories);
            }
        }
        return path;
    }

    private Message ListPage(string path, int offset, Message reply)
    {
        if (offset < 0) throw new FileWorkspaceException("target");
        if (offset >= MaxDirectoryEntries) throw new FileWorkspaceException("limit");
        string folder = ResolveRemote(path);
        DirectorySnapshot? snapshot;
        lock (_listingLock) snapshot = _snapshot;
        if (offset == 0)
            snapshot = new(folder, Directory.GetLastWriteTimeUtc(folder), ReadDirectory(folder, _closed),
                Environment.TickCount64);
        if (snapshot == null || snapshot.Path != folder ||
            Environment.TickCount64 - snapshot.Accessed > TimeSpan.FromMinutes(5).TotalMilliseconds ||
            offset > snapshot.Entries.Length)
            throw new FileWorkspaceException("directoryChanged");

        // In-place writes need not update the parent directory's timestamp.
        var entries = snapshot.Entries;
        var page = entries.Skip(offset).Take(Math.Min(PageSize, MaxDirectoryEntries - offset)).Select(entry =>
        {
            _closed.ThrowIfCancellationRequested();
            string child = Path.Combine(folder, entry.Name);
            FileSystemInfo info = entry.Directory ? new DirectoryInfo(child) : new FileInfo(child);
            if (!info.Exists || (info.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Device)) != 0)
                throw new FileWorkspaceException("directoryChanged");
            return new WorkspaceEntry(entry.Name, entry.Directory, info is FileInfo file ? file.Length : 0,
                new DateTimeOffset(info.LastWriteTimeUtc).ToUnixTimeMilliseconds());
        }).ToArray();
        if (Directory.GetLastWriteTimeUtc(folder) != snapshot.Modified)
            throw new FileWorkspaceException("directoryChanged");
        if (!Ready(_canSend) && !Ready(_canReceive)) throw new FileWorkspaceException("denied");
        lock (_listingLock)
        {
            if (_latestListingId == reply.Id && !_closed.IsCancellationRequested)
                _snapshot = snapshot with { Accessed = Environment.TickCount64 };
        }
        string? parent = Path.GetDirectoryName(folder);
        return reply with
        {
            Path = ToWirePath(folder), Parent = parent == null ? null : ToWirePath(parent),
            Entries = page, Limited = entries.Length > MaxDirectoryEntries,
            Next = offset + page.Length < entries.Length ? offset + page.Length : null,
            CanUpload = _canReceive(), CanDownload = _canSend()
        };
    }

    private static (string Name, bool Directory)[] ReadDirectory(string path, CancellationToken cancellationToken) =>
        new DirectoryInfo(path).EnumerateFileSystemInfos()
            .Where(item =>
            {
                cancellationToken.ThrowIfCancellationRequested();
                return IsPortableName(item.Name) &&
                    (item.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Device)) == 0;
            })
            .Take(MaxDirectoryEntries + 1)
            .Select(item => (item.Name, Directory: item is DirectoryInfo))
            .OrderByDescending(item => item.Directory).ThenBy(item => item.Name, StringComparer.Ordinal).ToArray();

    private static void EnsureDirectory(string path, bool create = true)
    {
        if (create && !TryAttributes(path, out _)) Directory.CreateDirectory(path);
        if (!TryAttributes(path, out var attributes) ||
            (attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != FileAttributes.Directory)
            throw new FileWorkspaceException("target");
    }

    private static bool TryAttributes(string path, out FileAttributes attributes)
    {
        try { attributes = File.GetAttributes(path); return true; }
        catch (FileNotFoundException) { attributes = 0; return false; }
        catch (DirectoryNotFoundException) { attributes = 0; return false; }
    }

    public static bool IsPortableName(string name)
    {
        if (name.Length == 0 || Encoding.UTF8.GetByteCount(name) > 255 || name is "." or ".." ||
            name.EndsWith('.') || name.EndsWith(' ') || name.StartsWith(".osmium-incoming-", StringComparison.OrdinalIgnoreCase) ||
            name.Any(c => c < 32 || "<>:\"/\\|?*".Contains(c))) return false;
        string first = name.Split('.')[0].TrimEnd().ToUpperInvariant();
        return first is not ("CON" or "PRN" or "AUX" or "NUL" or "CONIN$" or "CONOUT$") &&
            !(first.Length == 4 && (first.StartsWith("COM") || first.StartsWith("LPT")) &&
              "123456789¹²³".Contains(first[3]));
    }

    private static string[] SplitRelative(string path, bool allowEmpty)
    {
        if (path.Length == 0 && allowEmpty) return [];
        var parts = path.Split('/');
        if (Encoding.UTF8.GetByteCount(path) > 2048 || parts.Any(part => !IsPortableName(part)))
            throw new FileWorkspaceException("target");
        return parts;
    }

    private Grant ReserveDestination(uint id, string path, long size, CancellationToken token, string? ticket)
    {
        lock (_destinationLock)
        {
            if (TryAttributes(path, out _) || _grants.Values.Any(grant =>
                string.Equals(grant.Destination, path, StringComparison.OrdinalIgnoreCase)))
            {
                string directory = Path.GetDirectoryName(path)!;
                string ext = new(Path.GetExtension(path).EnumerateRunes().Take(24).SelectMany(r => r.ToString()).ToArray());
                string stem = new(Path.GetFileNameWithoutExtension(path).EnumerateRunes().Take(24)
                    .SelectMany(r => r.ToString()).ToArray());
                path = Path.Combine(directory, $"{stem} ({Guid.NewGuid():N}){ext}");
            }
            var grant = new Grant(path, size, token, ticket);
            if (!_grants.TryAdd(id, grant)) throw new FileWorkspaceException("busy");
            return grant;
        }
    }

    private static FileStream OpenSource(string path, long size)
    {
        var attributes = File.GetAttributes(path);
        if ((attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint | FileAttributes.Device)) != 0)
            throw new FileWorkspaceException("source");
        var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 128 * 1024,
            FileOptions.SequentialScan);
        if (stream.Length == size) return stream;
        stream.Dispose();
        throw new FileWorkspaceException("changed");
    }

    public void Dispose()
    {
        _lifetime.Cancel();
        lock (_listingLock) _snapshot = null;
        _channel.WorkspaceControlReceived = null;
        _channel.OpenWorkspaceFile = null;
    }
}

internal sealed class WorkspaceFileSink : IDisposable
{
    private readonly string _destination;
    private readonly WorkspacePartial _output;
    private int _disposed;
    private readonly Func<bool> _canWrite;
    private readonly Action<long>? _progress;
    private readonly TaskCompletionSource<string?> _finished;
    private readonly Action? _verifyDestination;
    private readonly ReceivedFileFolders.Receipt _receipt;
    private bool _committed;

    public WorkspaceFileSink(string destination, Func<bool> canWrite, Action<long>? progress,
        TaskCompletionSource<string?> finished, Action? verifyDestination, long size, string? ticket, long start)
    {
        _destination = destination;
        _canWrite = canWrite;
        _progress = progress;
        _finished = finished;
        _verifyDestination = verifyDestination;
        string directory = Path.GetDirectoryName(destination)!;
        _output = WorkspacePartial.Open(destination, size, ticket, start);
        _receipt = ReceivedFileFolders.Begin(directory);
    }

    public bool CanWrite => _canWrite();

    public void Write(byte[] bytes)
    {
        if (!CanWrite) throw new FileWorkspaceException("denied");
        _output.Write(bytes);
        _progress?.Invoke(_output.Position);
    }

    public void Commit()
    {
        if (!CanWrite) throw new FileWorkspaceException("denied");
        _output.Publish(_verifyDestination);
        _committed = true;
        _finished.TrySetResult(_destination);
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        if (_committed || !_output.Park()) _output.Dispose();
        _receipt.Finish(_committed);
        if (!_committed) _finished.TrySetResult(null);
    }
}
