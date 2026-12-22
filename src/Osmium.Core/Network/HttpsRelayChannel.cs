using System.Buffers;
using System.Buffers.Binary;
using System.Net;
using System.Net.WebSockets;

namespace Osmium.Core.Network;

internal enum RelayMessageType { Text, Binary, Close }
internal readonly record struct RelayRead(int Count, RelayMessageType MessageType, bool EndOfMessage);

internal sealed class HttpsRelayChannel : IDisposable
{
    private sealed class Upload(CancellationToken lifetime) : HttpContent
    {
        internal readonly TaskCompletionSource<Stream> Ready = new(TaskCreationOptions.RunContinuationsAsynchronously);

        protected override bool TryComputeLength(out long length)
        {
            length = 0;
            return false;
        }

        protected override Task SerializeToStreamAsync(Stream stream, TransportContext? context)
        {
            Ready.TrySetResult(stream);
            return Task.Delay(Timeout.Infinite, lifetime);
        }
    }

    private readonly CancellationTokenSource _lifetime = new();
    private readonly SemaphoreSlim _writer = new(1);
    private readonly byte[] _prefix = new byte[4];
    private ClientWebSocket? _socket;
    private HttpMessageInvoker? _http;
    private HttpResponseMessage? _response;
    private Stream? _input;
    private BundledHttp3? _http3;
    private Stream? _output;
    private long _lastWrite;
    private int _closed;
    private int _remaining;
    private RelayMessageType _type;

    internal bool Open => Volatile.Read(ref _closed) == 0 &&
        (_socket?.State == WebSocketState.Open || _output != null);
    internal string Protocol => _socket != null ? "WSS" : _http3 != null ? "HTTP/3" :
        _response?.Version.Major == 2 ? "HTTP/2" : "HTTP/1.1";
    internal bool RemoteClosed { get; private set; }
    internal HttpStatusCode HttpStatusCode => _socket?.HttpStatusCode ?? _response?.StatusCode ?? 0;
    internal IReadOnlyDictionary<string, IEnumerable<string>>? HttpResponseHeaders =>
        _socket?.HttpResponseHeaders ?? _response?.Headers.Where(h => !h.Key.Equals("X-Osmium-Channel", StringComparison.OrdinalIgnoreCase))
            .ToDictionary(h => h.Key, h => h.Value, StringComparer.OrdinalIgnoreCase);

    private static HttpRequestMessage Request(Uri uri, HttpMethod method) => new(method, uri)
    {
        Version = HttpVersion.Version20,
        VersionPolicy = HttpVersionPolicy.RequestVersionOrLower
    };

    internal async Task ConnectAsync(Uri uri, SocketsHttpHandler handler, string? ticket, CancellationToken ct, IPAddress? address = null)
    {
        _http = new HttpMessageInvoker(handler);
        if (uri.Scheme is not ("https" or "wss") || uri.UserInfo.Length != 0 || string.IsNullOrEmpty(ticket))
            throw new InvalidDataException("Invalid relay destination.");
        if (uri.Scheme == "wss")
        {
            await ConnectSocketAsync(uri, ticket, ct).ConfigureAwait(false);
            return;
        }
        _http3 = await BundledHttp3.TryOpenAsync(uri, address, "", ticket, ct);
        if (_http3 != null)
        {
            _input = _output = _http3;
            _lastWrite = Environment.TickCount64;
            _ = KeepAliveAsync(_lifetime.Token);
            return;
        }
        _response = await OpenDownloadAsync(uri, ticket, ct).ConfigureAwait(false);
        if (_response == null)
        {
            await ConnectSocketAsync(uri, ticket, ct).ConfigureAwait(false);
            return;
        }
        _response.EnsureSuccessStatusCode();
        if (_response.Content.Headers.ContentType?.MediaType != "application/octet-stream" ||
            !_response.Headers.TryGetValues("X-Osmium-Channel", out var values) ||
            values.SingleOrDefault() is not { Length: 64 } key || !key.All(char.IsAsciiHexDigit))
            throw new InvalidDataException("Invalid relay response.");
        _input = await _response.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
        var upload = new Upload(_lifetime.Token);
        _ = UploadAsync(uri, key, upload, _lifetime.Token);
        _output = await upload.Ready.Task.WaitAsync(ct).ConfigureAwait(false);
        await SendAsync(ReadOnlyMemory<byte>.Empty, RelayMessageType.Binary, ct).ConfigureAwait(false);
        _ = KeepAliveAsync(_lifetime.Token);
    }

    private async Task<HttpResponseMessage?> OpenDownloadAsync(Uri uri, string ticket, CancellationToken ct)
    {
        using var get = Request(uri, HttpMethod.Get);
        get.Headers.Authorization = new("Bearer", ticket);
        using var opening = CancellationTokenSource.CreateLinkedTokenSource(ct);
        opening.CancelAfter(TimeSpan.FromSeconds(4));
        try
        {
            var response = await _http!.SendAsync(get, opening.Token).ConfigureAwait(false);
            if ((int)response.StatusCode is not (404 or 405 or 426 or 501 or 502 or 504)) return response;
            response.Dispose();
            return null;
        }
        catch (OperationCanceledException) when (opening.IsCancellationRequested && !ct.IsCancellationRequested)
        {
            return null;
        }
        catch (HttpRequestException ex) when (!ct.IsCancellationRequested &&
            ex.HttpRequestError is HttpRequestError.ResponseEnded or HttpRequestError.HttpProtocolError)
        {
            return null;
        }
    }

    private async Task ConnectSocketAsync(Uri endpoint, string ticket, CancellationToken ct)
    {
        var socket = _socket = new ClientWebSocket();
        socket.Options.HttpVersion = HttpVersion.Version11;
        socket.Options.HttpVersionPolicy = HttpVersionPolicy.RequestVersionExact;
        socket.Options.CollectHttpResponseDetails = true;
        socket.Options.KeepAliveInterval = TimeSpan.FromSeconds(5);
        socket.Options.KeepAliveTimeout = TimeSpan.FromSeconds(10);
        socket.Options.SetRequestHeader("Authorization", $"Bearer {ticket}");
        var uri = new UriBuilder(endpoint) { Scheme = "wss" }.Uri;
        await socket.ConnectAsync(uri, _http!, ct).ConfigureAwait(false);
    }

    private async Task UploadAsync(Uri uri, string key, Upload upload, CancellationToken token)
    {
        try
        {
            using var post = Request(uri, HttpMethod.Post);
            post.Headers.Add("X-Osmium-Channel", key);
            post.Headers.Add("X-Osmium-Stream", "1");
            post.Content = upload;
            upload.Headers.ContentType = new("application/octet-stream");
            using var response = await _http!.SendAsync(post, token).ConfigureAwait(false);
            response.EnsureSuccessStatusCode();
        }
        catch (Exception ex)
        {
            upload.Ready.TrySetException(ex);
        }
        finally
        {
            upload.Ready.TrySetCanceled();
            Abort();
        }
    }

    private async Task KeepAliveAsync(CancellationToken token)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(4));
        try
        {
            while (await timer.WaitForNextTickAsync(token).ConfigureAwait(false))
            {
                if (Environment.TickCount64 - Interlocked.Read(ref _lastWrite) < 3500) continue;
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
                timeout.CancelAfter(TimeSpan.FromSeconds(4));
                await SendAsync(ReadOnlyMemory<byte>.Empty, RelayMessageType.Binary, timeout.Token).ConfigureAwait(false);
            }
        }
        catch (Exception) { Abort(); }
    }

    internal async ValueTask SendAsync(ReadOnlyMemory<byte> data, RelayMessageType type, CancellationToken ct)
    {
        if (data.Length > 131072) throw new InvalidDataException("Relay frame too large.");
        await _writer.WaitAsync(ct).ConfigureAwait(false);
        byte[]? buffer = null;
        try
        {
            if (!Open) throw new IOException("Relay closed.");
            if (_socket != null)
            {
                var kind = type == RelayMessageType.Binary ? WebSocketMessageType.Binary : WebSocketMessageType.Text;
                await _socket.SendAsync(data, kind, true, ct).ConfigureAwait(false);
                return;
            }
            buffer = ArrayPool<byte>.Shared.Rent(data.Length + 4);
            BinaryPrimitives.WriteInt32BigEndian(buffer, type == RelayMessageType.Binary ? data.Length : -data.Length);
            data.CopyTo(buffer.AsMemory(4));
            await _output!.WriteAsync(buffer.AsMemory(0, data.Length + 4), ct).ConfigureAwait(false);
            await _output.FlushAsync(ct).ConfigureAwait(false);
            Interlocked.Exchange(ref _lastWrite, Environment.TickCount64);
        }
        finally
        {
            if (buffer != null) ArrayPool<byte>.Shared.Return(buffer);
            _writer.Release();
        }
    }

    internal async ValueTask<RelayRead> ReceiveAsync(Memory<byte> data, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct, _lifetime.Token);
        if (_socket != null)
        {
            var result = await _socket.ReceiveAsync(data, timeout.Token).ConfigureAwait(false);
            var kind = result.MessageType switch
            {
                WebSocketMessageType.Binary => RelayMessageType.Binary,
                WebSocketMessageType.Text => RelayMessageType.Text,
                _ => RelayMessageType.Close
            };
            RemoteClosed = kind == RelayMessageType.Close;
            return new RelayRead(result.Count, kind, result.EndOfMessage);
        }
        timeout.CancelAfter(TimeSpan.FromSeconds(16));
        while (_remaining == 0)
        {
            int n = await _input!.ReadAtLeastAsync(_prefix, 4, false, timeout.Token).ConfigureAwait(false);
            if (n == 0)
            {
                RemoteClosed = true;
                return new RelayRead(0, RelayMessageType.Close, true);
            }
            if (n != 4) throw new EndOfStreamException();
            int size = BinaryPrimitives.ReadInt32BigEndian(_prefix);
            if (size is < -4096 or > 131072) throw new InvalidDataException("Invalid relay frame.");
            _type = size < 0 ? RelayMessageType.Text : RelayMessageType.Binary;
            _remaining = Math.Abs(size);
            if (size == 0) timeout.CancelAfter(TimeSpan.FromSeconds(16));
        }
        int count = Math.Min(_remaining, data.Length);
        await _input!.ReadExactlyAsync(data[..count], timeout.Token).ConfigureAwait(false);
        _remaining -= count;
        return new RelayRead(count, _type, _remaining == 0);
    }

    internal void Abort()
    {
        if (Interlocked.Exchange(ref _closed, 1) == 0)
        {
            _lifetime.Cancel();
            _socket?.Abort();
            _http3?.Dispose();
            _response?.Dispose();
        }
    }

    public void Dispose()
    {
        Abort();
        _socket?.Dispose();
        _http?.Dispose();
        _lifetime.Dispose();
    }
}
