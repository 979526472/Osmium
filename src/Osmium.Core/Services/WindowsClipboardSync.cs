using System.Security.Cryptography;
using Osmium.Core.Network;

namespace Osmium.Core.Services;

public enum ClipboardContentState { Downloading, Completed, Cancelled, Unavailable }

internal enum ClipboardWriteResult { Unavailable, Written, Superseded, TooLarge }

public sealed class WindowsClipboardSync(
    AuxTransferChannel channel, Func<bool> isActive, Func<bool> canShare, Func<bool> imagesEnabled, Func<long> maxBytes,
    Func<bool>? canWatch = null)
{
    internal const int MaxContentBytes = 64 * 1024 * 1024;
    private const int MiB = 1024 * 1024;
    private const int MaxAttempts = 3;

    private readonly object _gate = new();
    private uint? _scheduledSequence;
    private uint? _initialSequence;
    private bool _sharingEnabled;
    private int _generation;
    private volatile bool _stopped;
    private long _remoteWriteSequence = -1;
    private const int TextEchoWindowMs = 3000;
    private byte[]? _lastText;
    private long _lastTextAt;

    // Other clipboard managers may rewrite plain text without our origin stamp.
    // Compare portable bytes only, never collapse a rich item into plain text.
    private static byte[]? TextDigest(ClipboardRawBundle? item)
    {
        if (item == null) return null;
        ReadOnlySpan<byte> text = default;
        int offset = 0;
        foreach (var format in item.Formats)
        {
            if (format.Id is ClipboardRaw.PlainText or "text/plain")
                text = item.Body.Span.Slice(offset, format.Size);
            else if (format.Id != ClipboardRaw.WinText) return null;
            offset += format.Size;
        }
        return text.IsEmpty ? null : SHA256.HashData(text);
    }

    internal int AutoLimitMb => (int)Math.Clamp(maxBytes() / MiB, 1, 64);
    private long InlineLimit => (long)Math.Min(AutoLimitMb, channel.PeerClipboardAutoLimitMb) * MiB;
    internal bool CanShareContent => !_stopped && isActive() && canShare();

    public void Bind(Func<Func<bool>, Task<bool>>? onClipboardThread = null)
    {
        _sharingEnabled = canShare();
        _initialSequence = WindowsClipboardHelper.GetSequenceNumber();
        channel.AttachWindowsClipboard(this, onClipboardThread);
    }

    public void RecordRemoteWrite(uint sequence) => Volatile.Write(ref _remoteWriteSequence, sequence);

    public bool IsOwnWrite(uint sequence) => sequence == Volatile.Read(ref _remoteWriteSequence);

    public void Check(bool refresh = false, bool refreshFiles = false)
    {
        lock (_gate)
        {
            if (_stopped) return;
            bool sharing = canShare();
            if (_sharingEnabled != sharing)
            {
                // A toggle can occur while the window is in the background.
                _sharingEnabled = sharing;
                _initialSequence = WindowsClipboardHelper.GetSequenceNumber();
                _scheduledSequence = null;
                _lastText = null;
                Interlocked.Increment(ref _generation);
                return;
            }
            if (!sharing || !isActive() || !channel.HasClipboardPeer || canWatch?.Invoke() == false) return;
            uint sequence = WindowsClipboardHelper.GetSequenceNumber();
            if (_initialSequence == sequence || IsOwnWrite(sequence) || WindowsClipboardHelper.HasRemoteOrigin()) return;
            _initialSequence = null;

            bool hasFiles = WindowsClipboardHelper.HasDropFiles();
            bool preferImage = hasFiles && channel.PeerSupportsRawClipboard && imagesEnabled() &&
                WindowsClipboardHelper.HasImageClipboardFormats();
            if (!refresh && !(refreshFiles && hasFiles) && _scheduledSequence == sequence) return;

            if (hasFiles) _lastText = null;
            _scheduledSequence = sequence;
            int generation = Interlocked.Increment(ref _generation);
            _ = Task.Run(() => SyncAsync(generation, sequence, hasFiles, preferImage, refresh));
        }
    }

    public void Stop()
    {
        lock (_gate)
        {
            _stopped = true;
            Interlocked.Increment(ref _generation);
        }
    }

    private async Task SyncAsync(int generation, uint sequence, bool hasFiles, bool preferImage, bool refresh)
    {
        bool IsCurrent() => generation == Volatile.Read(ref _generation) && !_stopped && isActive() &&
            WindowsClipboardHelper.GetSequenceNumber() == sequence;
        bool MaySend() => IsCurrent() && canShare();

        try
        {
            if (hasFiles && !preferImage)
            {
                for (int attempt = 1; attempt <= MaxAttempts && IsCurrent(); attempt++)
                {
                    if (await channel.PublishWindowsFileClipboardAsync(IsCurrent).ConfigureAwait(false)) return;
                    if (attempt < MaxAttempts) await Task.Delay(150 * attempt).ConfigureAwait(false);
                }
                return;
            }

            channel.WithdrawWindowsFileClipboard(IsCurrent);
            if (!MaySend() || !channel.PeerSupportsRawClipboard) return;

            byte[]? packet = null;
            for (int attempt = 1; attempt <= MaxAttempts && MaySend(); attempt++)
            {
                packet = WindowsClipboardHelper.ReadRawClipboardPacket(sequence, imagesEnabled(), InlineLimit, out bool tooLarge, preferImage);
                if (tooLarge)
                {
                    if (MaySend())
                    {
                        channel.ReportClipboard(new ClipboardUpdate.TooLarge(true));
                    }
                    return;
                }
                if (packet != null) break;
                if (attempt < MaxAttempts) await Task.Delay(60 * attempt).ConfigureAwait(false);
            }

            if (packet == null || !MaySend()) return;
            var text = TextDigest(ClipboardRaw.ReadPacket(packet));
            Task<ClipboardContentState> pending;
            lock (_gate)
            {
                if (!MaySend()) return;
                long now = Environment.TickCount64;
                if (!refresh && text != null && now - _lastTextAt < TextEchoWindowMs && text.AsSpan().SequenceEqual(_lastText))
                {
                    _lastTextAt = now;
                    return;
                }
                _lastText = null;
                Report(true, ClipboardContentState.Downloading);
                pending = channel.SendClipboardAsync(packet, MaySend);
            }
            var result = await pending.ConfigureAwait(false);
            lock (_gate)
            {
                if (!MaySend()) return;
                if (result == ClipboardContentState.Completed)
                {
                    _lastText = text;
                    _lastTextAt = Environment.TickCount64;
                }
                Report(true, result);
            }
        }
        catch (ObjectDisposedException)
        {
            // The session can close during a native read or AUX delivery.
        }
    }

    internal AuxTransferRejectReason ValidateIncoming(long bytes)
    {
        if (!CanShareContent || !channel.PeerSupportsRawClipboard) return AuxTransferRejectReason.Disabled;
        if (bytes <= ClipboardRaw.MinPacketHeaderBytes + 1) return AuxTransferRejectReason.IoError;
        if (bytes <= InlineLimit + ClipboardRaw.MaxPacketHeaderBytes) return AuxTransferRejectReason.None;

        channel.ReportClipboard(new ClipboardUpdate.TooLarge(false));
        return AuxTransferRejectReason.TooLarge;
    }

    internal ClipboardWriteResult WriteContent(byte[] payload, uint? expectedSequence, Func<bool> receiving)
    {
        if (!CanShareContent || expectedSequence is not uint sequence || payload.Length < ClipboardRaw.StampBytes ||
            !channel.IsFromClipboardPeer(payload.AsSpan(0, ClipboardRaw.StampBytes)) ||
            ClipboardRaw.ReadPacket(payload) is not { } bundle) return ClipboardWriteResult.Unavailable;
        if (bundle.Body.Length > InlineLimit) return ClipboardWriteResult.TooLarge;
        var result = WindowsClipboardHelper.WriteRawClipboard(bundle, sequence, imagesEnabled(), RecordRemoteWrite,
            () => CanShareContent && receiving());
        if (result == ClipboardWriteResult.Written)
        {
            var text = TextDigest(bundle);
            lock (_gate)
            {
                _lastText = text;
                _lastTextAt = Environment.TickCount64;
            }
        }
        return result;
    }

    internal void OnIncomingStarted() => Report(false, ClipboardContentState.Downloading);

    internal void OnIncomingFinished(ClipboardWriteResult result)
    {
        if (result == ClipboardWriteResult.TooLarge)
            channel.ReportClipboard(new ClipboardUpdate.TooLarge(false));
        else
            Report(false, result switch
            {
                ClipboardWriteResult.Written => ClipboardContentState.Completed,
                ClipboardWriteResult.Superseded => ClipboardContentState.Cancelled,
                _ => ClipboardContentState.Unavailable
            });
    }

    private void Report(bool outgoing, ClipboardContentState state) =>
        channel.ReportClipboard(new ClipboardUpdate.Content(outgoing, state));
}