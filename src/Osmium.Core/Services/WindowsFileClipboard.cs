using System.Buffers.Binary;
using Osmium.Core.Network;

namespace Osmium.Core.Services;

internal sealed class WindowsFileClipboard : IDisposable
{
    internal const int MessageSize = 9;
    internal const int StampLength = 32;
    private const int RangeRequestSize = 29;
    private const int PasteIdleMs = 120000;
    private const int MaxConcurrentRanges = 8;

    private enum MessageKind : byte { Offer = 1, Withdraw, OpenPaste = 8, RangeRequest, RangeData, RangeClose }

    private sealed record Selection(uint Revision, uint Sequence, ClipboardFileSource Source)
    {
        public bool Sent { get; set; }
    }

    private sealed class VirtualOffer(uint revision, byte[] stamp, ClipboardFileOffer files)
    {
        public uint Revision { get; } = revision;
        public byte[] Stamp { get; } = stamp;
        public ClipboardFileOffer Files { get; } = files;
        public WindowsVirtualClipboard? Clipboard { get; set; }
    }

    private sealed record SourcePaste(uint Revision, ClipboardFileSource Source)
    {
        public string Summary => Source.Offer.Summary;
        public long TotalBytes => Source.Offer.TotalBytes;
        public long LastReadAt { get; set; } = Environment.TickCount64;
        public int PendingRanges { get; set; }
        public volatile bool Closed;
        public volatile bool Revoked;
        public bool ReportedTransfer { get; set; }
        public RangeProgress Progress { get; } = new();
    }

    private sealed record TargetPaste(uint Revision, uint Id, ClipboardFileOffer Offer)
    {
        public long TotalBytes => Offer.TotalBytes;
        public readonly int FileCount = Offer.Entries.Count(entry => !entry.IsDirectory);
        public volatile bool Closed;
        public long LastReadAt { get; set; } = Environment.TickCount64;
        public RangeProgress Progress { get; } = new();
    }

    private sealed record PendingRange(TargetPaste Paste, int Length)
    {
        public TaskCompletionSource<byte[]?> Response { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private sealed class RangeProgress
    {
        private const int MaxExtraRanges = 512;
        private readonly Dictionary<int, List<(long Start, long End)>> _files = [];
        private readonly Dictionary<int, long> _fileBytes = [];
        private int _extraRanges;
        private long _lastReportAt = Environment.TickCount64;
        public long Bytes { get; private set; }
        public int FilesRead => _files.Count;

        public bool Add(int index, long start, int length, long totalBytes)
        {
            if (!_files.TryGetValue(index, out var ranges)) _files[index] = ranges = [];
            long end = start + length;
            int first = 0;
            while (first < ranges.Count && ranges[first].End < start) first++;
            int last = first;
            long previousBytes = 0;
            while (last < ranges.Count && ranges[last].Start <= end)
            {
                var range = ranges[last++];
                start = Math.Min(start, range.Start);
                end = Math.Max(end, range.End);
                previousBytes += range.End - range.Start;
            }

            // Bound bookkeeping for repeated, disjoint seeks. Contiguous reads still merge.
            if (first == last && ranges.Count > 0 && _extraRanges >= MaxExtraRanges) return false;
            long newBytes = end - start - previousBytes;
            if (newBytes <= 0) return false;
            int previousExtra = Math.Max(0, ranges.Count - 1);
            ranges.RemoveRange(first, last - first);
            ranges.Insert(first, (start, end));
            _extraRanges += ranges.Count - 1 - previousExtra;
            Bytes += newBytes;
            _fileBytes[index] = _fileBytes.GetValueOrDefault(index) + newBytes;
            long now = Environment.TickCount64;
            if (Bytes < totalBytes && now - _lastReportAt < 200) return false;
            _lastReportAt = now;
            return true;
        }

        public ClipboardFileProgress[] Snapshot(ClipboardFileOffer offer) =>
            offer.Entries.Select((file, index) =>
                new ClipboardFileProgress(file.RelPath, _fileBytes.GetValueOrDefault(index), file.Size, file.IsDirectory))
                .ToArray();
    }

    private readonly AuxTransferChannel _channel;
    private readonly WindowsClipboardSync _clipboard;
    private readonly LoggingService? _log;
    private readonly Timer _timer;
    private readonly Func<Func<bool>, Task<bool>>? _onClipboardThread;
    private readonly object _gate = new();
    private readonly Dictionary<uint, SourcePaste> _sources = [];
    private readonly Dictionary<uint, TargetPaste> _targets = [];
    private readonly Dictionary<uint, PendingRange> _ranges = [];
    private readonly SemaphoreSlim _rangeSlots = new(MaxConcurrentRanges);
    private readonly Queue<(uint Revision, uint PasteId)> _closedSources = new();
    private Selection? _selection;
    private VirtualOffer? _virtualOffer;
    private uint _revision;
    private uint _remoteRevision;
    private uint _nextRequest;
    private volatile bool _disposed;

    internal WindowsFileClipboard(AuxTransferChannel channel, WindowsClipboardSync clipboard,
        LoggingService? log, Func<Func<bool>, Task<bool>>? onClipboardThread)
    {
        _channel = channel;
        _clipboard = clipboard;
        _log = log;
        _onClipboardThread = onClipboardThread;
        _timer = new Timer(ReapExpired, null, 1000, 1000);
    }

    internal bool CanPublishNative => _onClipboardThread != null;
    private bool CanPublish => !_disposed && _clipboard.CanShareContent && _channel.AllowsClipboardFiles(outgoing: true);
    private bool CanReceive => !_disposed && _clipboard.CanShareContent && _channel.AllowsClipboardFiles(outgoing: false);

    // In a one-way session the sender still needs open/read requests and both peers need cleanup.
    internal bool AcceptsMessage(int itemCount, long length) => CanReceive ||
        (itemCount == 0 && (length == MessageSize || (length == RangeRequestSize && CanPublish)));

    internal async Task<bool> PublishSelectionAsync(Func<bool> keepSending)
    {
        if (!CanPublish || !keepSending()) return true;
        if (!_channel.PeerSupportsClipboardFileRanges || !_channel.PeerCanReceiveDemandClipboard ||
            !_channel.HasClipboardPeer) return false;

        uint sequence = WindowsClipboardHelper.GetSequenceNumber();
        lock (_gate)
        {
            if (_selection is { Sent: true } current && current.Sequence == sequence) return true;
        }

        if (!WindowsClipboardHelper.TryReadDropFiles(out var paths, out uint readSequence, localOnly: true)) return false;
        Selection selection;
        (uint Revision, string Summary)? retired;
        uint revision;
        lock (_gate)
        {
            if (!CanPublish || !keepSending() || WindowsClipboardHelper.GetSequenceNumber() != readSequence) return true;
            if (_selection is { } current && current.Sequence == readSequence) return current.Sent;
            retired = RetireSelection();
            revision = ++_revision;
        }
        SendWithdrawal(retired);

        ClipboardFileSource source;
        byte[] manifest;
        try { source = ClipboardFileSource.Create(paths, out manifest); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
        {
            _log?.Warn($"Clipboard selection could not be opened: {ex.GetType().Name}");
            lock (_gate)
            {
                if (_revision == revision)
                    _channel.RaiseClipboardFileState(true, ClipboardFileState.Unavailable, Path.GetFileName(paths.FirstOrDefault()) ?? "");
            }
            return false;
        }

        lock (_gate)
        {
            if (!CanPublish || !keepSending() || _revision != revision ||
                WindowsClipboardHelper.GetSequenceNumber() != readSequence)
            {
                source.Dispose();
                return true;
            }
            _selection = selection = new Selection(revision, readSequence, source);
        }

        bool SelectionIsCurrent() => keepSending() && CanPublish &&
            ReferenceEquals(Volatile.Read(ref _selection), selection) &&
            WindowsClipboardHelper.GetSequenceNumber() == selection.Sequence;

        byte[] message = Encode(MessageKind.Offer, revision,
            extraBytes: manifest.Length, payload: ClipboardSessionIdentity.Stamp(readSequence));
        manifest.CopyTo(message, MessageSize + StampLength);
        bool sent = await _channel.SendFileClipboardMessageAsync(
            message, offer: true, keepSending: SelectionIsCurrent).ConfigureAwait(false);
        (uint Revision, string Summary)? failedOfferWithdrawal = null;
        lock (_gate)
        {
            if (ReferenceEquals(_selection, selection))
            {
                if (sent)
                {
                    selection.Sent = true;
                    _channel.RaiseClipboardFileState(true, ClipboardFileState.Available,
                        source.Offer.Summary, totalBytes: source.Offer.TotalBytes);
                }
                else
                    failedOfferWithdrawal = RetireSelection();
            }
        }
        SendWithdrawal(failedOfferWithdrawal, source.Offer.TotalBytes);
        return sent;
    }

    internal void WithdrawSelection(Func<bool>? isCurrent = null)
    {
        (uint Revision, string Summary)? retired;
        lock (_gate)
        {
            if (_disposed || isCurrent?.Invoke() == false) return;
            retired = RetireSelection();
            // Invalidate a manifest still being opened for the previous clipboard.
            if (retired == null) ++_revision;
        }
        SendWithdrawal(retired);
    }

    private (uint Revision, string Summary)? RetireSelection()
    {
        if (_selection is not { } selection) return null;
        DisposeSelection();
        return (++_revision, selection.Source.Offer.Summary);
    }

    private void SendWithdrawal((uint Revision, string Summary)? retired, long totalBytes = 0)
    {
        if (retired is not { } offer) return;
        Send(MessageKind.Withdraw, offer.Revision);
        _channel.RaiseClipboardFileState(true, ClipboardFileState.Unavailable, offer.Summary, totalBytes: totalBytes);
    }

    private void DisposeSelection()
    {
        _selection?.Source.Dispose();
        _selection = null;
    }

    internal Task<bool> HandleMessageAsync(byte[] message, uint? expectedSequence, Func<bool> receiving)
    {
        if (_disposed || !receiving() || message.Length < MessageSize) return Task.FromResult(false);
        var kind = (MessageKind)message[0];
        uint revision = BinaryPrimitives.ReadUInt32LittleEndian(message.AsSpan(1));
        uint request = BinaryPrimitives.ReadUInt32LittleEndian(message.AsSpan(5));
        switch (kind)
        {
            case MessageKind.Offer when CanReceive && message.Length > MessageSize + StampLength && request == 0 &&
                _channel.PeerSupportsClipboardFileRanges:
                return PublishVirtualOfferAsync(revision, message.AsSpan(MessageSize), expectedSequence, receiving);
            case MessageKind.Withdraw when message.Length == MessageSize && request == 0:
                ClearVirtualOffer(revision);
                break;
            case MessageKind.OpenPaste when message.Length == MessageSize && request != 0 &&
                _channel.PeerSupportsClipboardFileRanges:
                return Task.FromResult(OpenSourcePaste(revision, request, receiving));
            case MessageKind.RangeRequest when message.Length == RangeRequestSize && request != 0 &&
                _channel.PeerSupportsClipboardFileRanges:
                int entryIndex = BinaryPrimitives.ReadInt32LittleEndian(message.AsSpan(9));
                long offset = BinaryPrimitives.ReadInt64LittleEndian(message.AsSpan(13));
                int count = BinaryPrimitives.ReadInt32LittleEndian(message.AsSpan(21));
                uint pasteId = BinaryPrimitives.ReadUInt32LittleEndian(message.AsSpan(25));
                var source = BeginSourceRead(revision, pasteId, entryIndex, offset, count);
                if (source == null) return Task.FromResult(false);
                _ = ServeRangeAsync(source, request, entryIndex, offset, count, pasteId);
                break;
            case MessageKind.RangeData when CanReceive && request != 0 && message.Length <= MessageSize + ClipboardPasteDownload.RangeSize &&
                _channel.PeerSupportsClipboardFileRanges:
                lock (_gate)
                {
                    if (_ranges.TryGetValue(request, out var range) && range.Paste.Revision == revision)
                    {
                        range.Response.TrySetResult(message.Length == MessageSize + range.Length ? message : null);
                    }
                }
                break;
            case MessageKind.RangeClose when message.Length == MessageSize && request != 0 && _channel.PeerSupportsClipboardFileRanges:
                CloseSource(revision, request);
                break;
            default:
                return Task.FromResult(false);
        }
        return Task.FromResult(true);
    }

    private Task<bool> PublishVirtualOfferAsync(uint revision, ReadOnlySpan<byte> payload,
        uint? expectedSequence, Func<bool> receiving)
    {
        byte[] stamp = payload[..StampLength].ToArray();
        if (!_channel.IsFromClipboardPeer(stamp) || ClipboardFileOffer.Read(payload[StampLength..]) is not { } files ||
            _onClipboardThread == null) return Task.FromResult(false);
        return _onClipboardThread(() => _channel.RunNativeFileClipboardWrite(() =>
        {
            lock (_gate)
            {
                if (!receiving() || !CanReceive || !_channel.IsFromClipboardPeer(stamp)) return false;
                if (unchecked((int)(revision - _remoteRevision)) <= 0) return true;
                if (WindowsClipboardHelper.HasSameOrNewerClipboardCopy(stamp)) return true;
                if (expectedSequence is not uint expected || WindowsClipboardHelper.GetSequenceNumber() != expected) return true;

                var offer = new VirtualOffer(revision, stamp, files);
                var clipboard = new WindowsVirtualClipboard(files, stamp, () => BeginDemand(offer));
                if (!clipboard.Publish()) return false;
                if (!receiving() || !CanReceive)
                {
                    clipboard.ClearIfCurrent();
                    var replaced = _virtualOffer;
                    _virtualOffer = null;
                    if (replaced != null)
                        _channel.RaiseClipboardFileState(false, ClipboardFileState.Unavailable, replaced.Files.Summary);
                    return false;
                }
                offer.Clipboard = clipboard;
                _virtualOffer = offer;
                _remoteRevision = revision;
                _clipboard.RecordRemoteWrite(WindowsClipboardHelper.GetSequenceNumber());
                _channel.RaiseClipboardFileState(false, ClipboardFileState.Available, files.Summary, totalBytes: files.TotalBytes);
                return true;
            }
        }));
    }

    private void ReportPaste(bool outgoing, ClipboardFileState state, uint id, ClipboardFileOffer offer, RangeProgress progress) =>
        _channel.RaiseClipboardFileState(outgoing, state, offer.Summary, progress.Bytes, offer.TotalBytes,
            id, progress.Snapshot(offer));

    private ClipboardPasteDownload? BeginDemand(VirtualOffer offer)
    {
        TargetPaste? claimed = null;
        // Explorer may enter the COM object off the STA that published it.
        bool accepted = _onClipboardThread!(() =>
        {
            lock (_gate)
            {
                if (!CanReceive || !_channel.IsFromClipboardPeer(offer.Stamp) ||
                    _targets.Count >= MaxConcurrentRanges * 4 ||
                    _virtualOffer != offer || offer.Clipboard?.IsCurrent != true) return false;
                claimed = new TargetPaste(offer.Revision, NextRequest(), offer.Files);
                _targets.Add(claimed.Id, claimed);
                return true;
            }
        }).GetAwaiter().GetResult();
        if (!accepted || claimed is not { } paste)
        {
            _log?.Warn("Clipboard file paste could not claim the current offer");
            return null;
        }
        ReportPaste(false, ClipboardFileState.Downloading, paste.Id, paste.Offer, paste.Progress);
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        bool opened = false;
        try
        {
            opened = _channel.SendFileClipboardMessageAsync(Encode(MessageKind.OpenPaste, paste.Revision, paste.Id),
                keepSending: () => CanReceive && !paste.Closed, cancellationToken: deadline.Token).GetAwaiter().GetResult();
        }
        catch (ObjectDisposedException)
        {
            // The session may close while Explorer is waiting for the grant.
        }
        if (!opened || !CanReceive || paste.Closed)
        {
            _log?.Warn("Clipboard file paste was not accepted by the source");
            EndTarget(paste, ClipboardFileState.Failed);
            return null;
        }
        return new ClipboardPasteDownload((index, offset, count) => ReadRemoteRangeAsync(paste, index, offset, count),
            result => EndTarget(paste, result), (index, offset, count) => ReportTargetBytes(paste, index, offset, count));
    }

    private uint NextRequest()
    {
        if (++_nextRequest == 0) ++_nextRequest;
        return _nextRequest;
    }

    private async Task<ReadOnlyMemory<byte>> ReadRemoteRangeAsync(TargetPaste paste, int index, long offset, int count)
    {
        if (paste.Closed || !await _rangeSlots.WaitAsync(TimeSpan.FromSeconds(30)).ConfigureAwait(false))
            return default;
        try { return await RequestRemoteRangeAsync(paste, index, offset, count).ConfigureAwait(false); }
        finally { _rangeSlots.Release(); }
    }

    private async Task<ReadOnlyMemory<byte>> RequestRemoteRangeAsync(TargetPaste paste, int index, long offset, int count)
    {
        uint request;
        var range = new PendingRange(paste, count);
        lock (_gate)
        {
            if (!CanReceive || paste.Closed) return default;
            request = NextRequest();
            paste.LastReadAt = Environment.TickCount64;
            _ranges.Add(request, range);
        }
        try
        {
            var message = Encode(MessageKind.RangeRequest, paste.Revision, request, RangeRequestSize - MessageSize);
            BinaryPrimitives.WriteInt32LittleEndian(message.AsSpan(9), index);
            BinaryPrimitives.WriteInt64LittleEndian(message.AsSpan(13), offset);
            BinaryPrimitives.WriteInt32LittleEndian(message.AsSpan(21), count);
            BinaryPrimitives.WriteUInt32LittleEndian(message.AsSpan(25), paste.Id);
            _ = _channel.SendFileClipboardMessageAsync(message, keepSending: () => CanReceive && !paste.Closed)
                .ContinueWith(ack =>
                {
                    if (!ack.IsCompletedSuccessfully || !ack.Result) range.Response.TrySetResult(null);
                }, TaskScheduler.Default);
            var response = await range.Response.Task.WaitAsync(TimeSpan.FromSeconds(30)).ConfigureAwait(false);
            return CanReceive && !paste.Closed && response != null ? response.AsMemory(MessageSize) : default;
        }
        catch (TimeoutException)
        {
            _log?.Warn("Clipboard source did not return the requested file range");
            return default;
        }
        finally
        {
            lock (_gate)
            {
                _ranges.Remove(request);
                paste.LastReadAt = Environment.TickCount64;
            }
        }
    }

    private bool ReportTargetBytes(TargetPaste paste, int index, long offset, int count)
    {
        lock (_gate)
        {
            if (paste.Closed) throw new IOException("The clipboard file transfer has ended.");
            if (paste.Progress.Add(index, offset, count, paste.TotalBytes))
                ReportPaste(false, ClipboardFileState.Downloading, paste.Id, paste.Offer, paste.Progress);
            return paste.Progress.Bytes == paste.TotalBytes && paste.Progress.FilesRead == paste.FileCount;
        }
    }

    private void EndTarget(TargetPaste paste, ClipboardFileState result, bool releaseIdle = false)
    {
        lock (_gate)
        {
            if (!_targets.Remove(paste.Id)) return;
            paste.Closed = true;
            foreach (var range in _ranges.Values)
                if (ReferenceEquals(range.Paste, paste)) range.Response.TrySetResult(null);
            if (!releaseIdle || paste.Progress.Bytes != paste.TotalBytes)
                ReportPaste(false, result, paste.Id, paste.Offer, paste.Progress);
        }
        Send(MessageKind.RangeClose, paste.Revision, paste.Id);
    }

    private async Task ServeRangeAsync(SourcePaste paste, uint request, int entryIndex, long offset, int count, uint pasteId)
    {
        bool sent = false;
        bool hasPayload = false;
        try
        {
            if (!CanPublish || paste.Closed) return;
            byte[] reply;
            try
            {
                reply = Encode(MessageKind.RangeData, paste.Revision, request, extraBytes: count);
                await Task.Run(() => paste.Source.ReadRange(entryIndex, offset, reply.AsSpan(MessageSize))).ConfigureAwait(false);
                hasPayload = true;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _log?.Warn($"Clipboard file range could not be read: {ex.GetType().Name}");
                reply = Encode(MessageKind.RangeData, paste.Revision, request);
            }

            // Close stops new reads, but it can arrive before the final range ACK.
            sent = await _channel.SendFileClipboardMessageAsync(
                reply, keepSending: () => !paste.Revoked && CanPublish).ConfigureAwait(false);
        }
        finally
        {
            lock (_gate)
            {
                paste.PendingRanges--;
                paste.LastReadAt = Environment.TickCount64;
                if ((!hasPayload || !sent) && !paste.Closed && !paste.ReportedTransfer)
                    ReportPaste(true, ClipboardFileState.Failed, pasteId, paste.Source.Offer, paste.Progress);
                if (hasPayload && sent &&
                    paste.Progress.Add(entryIndex, offset, count, paste.TotalBytes) && !paste.Closed)
                {
                    paste.ReportedTransfer = paste.Progress.Bytes == paste.TotalBytes;
                    ReportPaste(true, paste.ReportedTransfer ? ClipboardFileState.Transferred : ClipboardFileState.Downloading,
                        pasteId, paste.Source.Offer, paste.Progress);
                }
                if (paste.Closed && paste.PendingRanges == 0) FinishSource(pasteId, paste);
            }
        }
    }

    private bool OpenSourcePaste(uint revision, uint pasteId, Func<bool> receiving)
    {
        lock (_gate)
        {
            if (!receiving() || !CanPublish || !_channel.HasClipboardPeer || _closedSources.Contains((revision, pasteId))) return false;
            if (_sources.TryGetValue(pasteId, out var existing)) return !existing.Closed && existing.Revision == revision;
            if (_sources.Count >= MaxConcurrentRanges * 4 ||
                CurrentSelection(revision) is not { Source: { } source }) return false;
            var paste = new SourcePaste(revision, source.Retain());
            _sources.Add(pasteId, paste);
            ReportPaste(true, ClipboardFileState.Downloading, pasteId, paste.Source.Offer, paste.Progress);
            if (receiving() && CanPublish && !paste.Closed) return true;
            if (!paste.Closed) StopSource(pasteId, paste);
            return false;
        }
    }

    private SourcePaste? BeginSourceRead(uint revision, uint pasteId, int entryIndex, long offset, int count)
    {
        lock (_gate)
        {
            if (!CanPublish || count > ClipboardPasteDownload.RangeSize ||
                !_sources.TryGetValue(pasteId, out var paste) || paste.Closed || paste.Revision != revision ||
                !paste.Source.ContainsRange(entryIndex, offset, count) ||
                _sources.Values.Sum(other => other.PendingRanges) >= MaxConcurrentRanges) return null;
            paste.PendingRanges++;
            return paste;
        }
    }

    private void CloseSource(uint revision, uint pasteId)
    {
        lock (_gate)
        {
            _closedSources.Enqueue((revision, pasteId));
            if (_closedSources.Count > MaxConcurrentRanges * 8) _closedSources.Dequeue();
            if (_sources.TryGetValue(pasteId, out var paste) && paste.Revision == revision)
                StopSource(pasteId, paste, revoke: false);
        }
    }

    private void StopSource(uint pasteId, SourcePaste paste, bool revoke = true)
    {
        // In-flight ranges borrow the paste's one retained source.
        if (revoke) paste.Revoked = true;
        paste.Closed = true;
        if (paste.PendingRanges == 0) FinishSource(pasteId, paste);
    }

    private void FinishSource(uint pasteId, SourcePaste paste)
    {
        if (!_sources.Remove(pasteId)) return;
        paste.Source.Dispose();
        // Close carries no paste result. Successful range acknowledgments establish only byte delivery.
        var state = paste.TotalBytes > 0 && paste.Progress.Bytes == paste.TotalBytes
            ? ClipboardFileState.Transferred : ClipboardFileState.Released;
        if (!_disposed && !paste.ReportedTransfer)
            ReportPaste(true, state, pasteId, paste.Source.Offer, paste.Progress);
    }

    private Selection? CurrentSelection(uint revision) =>
        _selection is { } selection && selection.Revision == revision &&
        CanPublish && IsSelectionValid(selection)
            ? selection : null;

    private bool IsSelectionValid(Selection selection) => selection.Sequence == WindowsClipboardHelper.GetSequenceNumber();

    private void Send(MessageKind kind, uint revision, uint request = 0) =>
        _channel.SendFileClipboardMessage(Encode(kind, revision, request));

    private static byte[] Encode(MessageKind kind, uint revision, uint request = 0, int extraBytes = 0,
        ReadOnlySpan<byte> payload = default)
    {
        var message = new byte[MessageSize + payload.Length + extraBytes];
        message[0] = (byte)kind;
        BinaryPrimitives.WriteUInt32LittleEndian(message.AsSpan(1), revision);
        BinaryPrimitives.WriteUInt32LittleEndian(message.AsSpan(5), request);
        payload.CopyTo(message.AsSpan(MessageSize));
        return message;
    }

    private void ClearVirtualOffer(uint revision)
    {
        VirtualOffer? offer;
        lock (_gate)
        {
            if (_disposed || unchecked((int)(revision - _remoteRevision)) < 0) return;
            _remoteRevision = revision;
            offer = _virtualOffer;
            _virtualOffer = null;
        }
        if (offer?.Clipboard is not { } clipboard) return;
        ClearNativeClipboard(clipboard);
        _channel.RaiseClipboardFileState(false, ClipboardFileState.Unavailable, offer.Files.Summary);
    }

    private void ReapExpired(object? state) => RefreshPolicy();

    internal void RefreshPolicy()
    {
        VirtualOffer? revoked = null;
        (uint Revision, string Summary)? retired = null;
        TargetPaste[] expired;
        lock (_gate)
        {
            if (_disposed) return;
            long now = Environment.TickCount64;
            if (_selection is { } selection && (!CanPublish || !IsSelectionValid(selection)))
                retired = RetireSelection();
            foreach (var entry in _sources.ToArray())
            {
                if (CanPublish && (entry.Value.PendingRanges > 0 || now - entry.Value.LastReadAt < PasteIdleMs)) continue;
                StopSource(entry.Key, entry.Value);
            }
            bool receive = CanReceive;
            if (!receive)
            {
                revoked = _virtualOffer;
                _virtualOffer = null;
            }
            expired = _targets.Values.Where(paste => !receive || now - paste.LastReadAt >= PasteIdleMs).ToArray();
        }
        SendWithdrawal(retired);
        foreach (var paste in expired) EndTarget(paste, ClipboardFileState.Failed, releaseIdle: true);
        if (revoked?.Clipboard is { } clipboard)
        {
            ClearNativeClipboard(clipboard);
            _channel.RaiseClipboardFileState(false, ClipboardFileState.Unavailable, revoked.Files.Summary);
        }
    }

    public void Dispose()
    {
        WindowsVirtualClipboard? clipboard;
        lock (_gate)
        {
            if (_disposed) return;
            _disposed = true;
            _timer.Dispose();
            DisposeSelection();
            foreach (var entry in _sources.ToArray()) StopSource(entry.Key, entry.Value);
            foreach (var range in _ranges.Values) range.Response.TrySetResult(null);
            _ranges.Clear();
            foreach (var paste in _targets.Values) paste.Closed = true;
            _targets.Clear();
            clipboard = _virtualOffer?.Clipboard;
            _virtualOffer = null;
        }
        if (clipboard != null) ClearNativeClipboard(clipboard);
    }

    private void ClearNativeClipboard(WindowsVirtualClipboard clipboard)
    {
        _ = _onClipboardThread?.Invoke(() => _channel.RunNativeFileClipboardWrite(() =>
        {
            clipboard.ClearIfCurrent();
            return true;
        }));
    }
}
