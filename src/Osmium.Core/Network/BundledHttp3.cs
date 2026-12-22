using System.Net;
using System.Runtime.InteropServices;
using System.Threading.Channels;

namespace Osmium.Core.Network;

internal sealed class BundledHttp3 : Stream
{
    private const string Library = "osmium_h3";

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void OnEvent(ulong handle, int kind, IntPtr bytes, nuint size, IntPtr owner);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "osmium_h3_open")]
    private static extern ulong Start([MarshalAs(UnmanagedType.LPUTF8Str)] string url,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string address, [MarshalAs(UnmanagedType.LPUTF8Str)] string version,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string ticket, OnEvent callback);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "osmium_h3_send")]
    private static extern unsafe int Send(ulong handle, byte* bytes, nuint length, ulong ack);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "osmium_h3_close")]
    private static extern void Stop(ulong handle);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "osmium_h3_release")]
    private static extern void Release(IntPtr owner);

    private readonly Channel<byte[]> _input = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(1024)
    {
        SingleReader = true,
        SingleWriter = true
    });
    private readonly TaskCompletionSource<bool> _ready = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private ReadOnlyMemory<byte> _current;
    private GCHandle _root;
    private ulong _handle;
    private int _queued;
    private int _closed;

    internal static async Task<BundledHttp3?> TryOpenAsync(Uri url, IPAddress? address, string version,
        string ticket, CancellationToken ct)
    {
        if (address == null && !LocalProxyPolicy.Instance.IsBypassed(url)) return null;
        var stream = new BundledHttp3();
        OnEvent callback = stream.Receive;
        stream._root = GCHandle.Alloc(callback);
        try
        {
            stream._handle = Start(url.AbsoluteUri, address?.ToString() ?? "", version, ticket, callback);
            if (stream._handle != 0 && await stream._ready.Task.WaitAsync(ct).ConfigureAwait(false))
                return stream;
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException or BadImageFormatException) { }
        catch
        {
            stream.Dispose();
            throw;
        }
        finally
        {
            if (stream._handle == 0) stream.ReleaseCallback();
        }
        stream.Dispose();
        return null;
    }

    private void ReleaseCallback() => _root.Free();

    private void Receive(ulong handle, int kind, IntPtr bytes, nuint size, IntPtr owner)
    {
        if (kind == 0)
        {
            _ready.TrySetResult(false);
            _input.Writer.TryComplete();
            _root.Free();
            return;
        }
        if (kind == 1)
        {
            _ready.TrySetResult(true);
            return;
        }
        try
        {
            if (Volatile.Read(ref _closed) != 0) return;
            if (size > 2 * 1024 * 1024 || Interlocked.Add(ref _queued, (int)size) > 4 * 1024 * 1024)
            {
                Stop(handle);
                return;
            }
            var buffer = GC.AllocateUninitializedArray<byte>((int)size);
            Marshal.Copy(bytes, buffer, 0, buffer.Length);
            if (!_input.Writer.TryWrite(buffer)) Stop(handle);
        }
        finally
        {
            Release(owner);
        }
    }

    internal unsafe void WriteMessage(ReadOnlySpan<byte> bytes, ulong ack)
    {
        fixed (byte* p = bytes)
        {
            if (Send(_handle, p, (nuint)bytes.Length, ack) == 0) throw new IOException("HTTP/3 upload closed");
        }
    }

    public override ValueTask WriteAsync(ReadOnlyMemory<byte> bytes, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        WriteMessage(bytes.Span, 0);
        return ValueTask.CompletedTask;
    }

    public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken ct = default)
    {
        while (_current.IsEmpty)
        {
            if (!await _input.Reader.WaitToReadAsync(ct).ConfigureAwait(false)) return 0;
            if (!_input.Reader.TryRead(out var packet)) continue;
            Interlocked.Add(ref _queued, -packet.Length);
            _current = packet;
        }
        int n = Math.Min(buffer.Length, _current.Length);
        _current[..n].CopyTo(buffer);
        _current = _current[n..];
        return n;
    }

    public override Task<int> ReadAsync(byte[] buffer, int offset, int count, CancellationToken ct) =>
        ReadAsync(buffer.AsMemory(offset, count), ct).AsTask();

    protected override void Dispose(bool disposing)
    {
        if (disposing && Interlocked.Exchange(ref _closed, 1) == 0 && _handle != 0)
            Stop(_handle);
        base.Dispose(disposing);
    }

    public override bool CanRead => true;
    public override bool CanWrite => true;
    public override bool CanSeek => false;
    public override long Length => throw new NotSupportedException();
    public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
    public override void Flush() { }
    public override Task FlushAsync(CancellationToken ct) => Task.CompletedTask;
    public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
    public override void SetLength(long value) => throw new NotSupportedException();
}
