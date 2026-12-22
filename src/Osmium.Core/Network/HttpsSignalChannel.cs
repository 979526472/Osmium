using System.Net;
using System.Text;
using Osmium.Core.Models;

namespace Osmium.Core.Network;

internal sealed class HttpsSignalChannel : IDisposable
{
    private readonly HttpMessageInvoker _http;
    private readonly Uri _endpoint;
    private readonly CancellationTokenSource _lifetime = new();
    private HttpResponseMessage? _response;
    private StreamReader? _reader;
    private BundledHttp3? _http3;
    private string? _channel;
    private long _sequence;
    private long _received;
    private bool _poll;
    private int _closed;

    internal HttpsSignalChannel(Uri server, HttpMessageInvoker http)
    {
        if (server.Scheme != Uri.UriSchemeHttps || server.UserInfo.Length != 0)
            throw new ArgumentException("HTTPS is required.", nameof(server));
        _endpoint = new Uri(server.AbsoluteUri.TrimEnd('/') + "/api/v2/signal");
        _http = http;
    }

    internal bool Open => Volatile.Read(ref _closed) == 0 && (_channel != null || _http3 != null);
    internal string Protocol => _http3 != null ? "HTTP/3" :
        _response?.Version.Major == 2 ? "HTTP/2" : "HTTP/1.1";

    private HttpRequestMessage Request(HttpMethod method)
    {
        var request = new HttpRequestMessage(method, _endpoint)
        {
            Version = HttpVersion.Version20,
            VersionPolicy = HttpVersionPolicy.RequestVersionOrLower
        };
        request.Headers.Add("X-Client-Version", AppVersionInfo.Current);
        if (_channel != null)
        {
            request.Headers.Add("X-Osmium-Channel", _channel);
            request.Headers.Add("X-Osmium-Ack", Interlocked.Read(ref _received).ToString());
        }
        if (_poll) request.Headers.Add("X-Osmium-Poll", "1");
        return request;
    }

    internal async Task ConnectAsync(CancellationToken ct)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct, _lifetime.Token);
        deadline.CancelAfter(TimeSpan.FromSeconds(4));
        try
        {
            _http3 = await BundledHttp3.TryOpenAsync(_endpoint, null, AppVersionInfo.Current, "", deadline.Token);
            if (_http3 != null)
            {
                _reader = new StreamReader(_http3, Encoding.UTF8, false, 8192);
                if (await _reader.ReadLineAsync(deadline.Token) != ": open")
                    throw new InvalidDataException("Missing signal handshake.");
                return;
            }
            await AttachAsync(deadline.Token);
        }
        catch (Exception e) when (!ct.IsCancellationRequested && !Open &&
            (e is OperationCanceledException or IOException || e is HttpRequestException { StatusCode: null }))
        {
            _poll = true;
            await AttachAsync(ct);
        }
    }

    private async Task AttachAsync(CancellationToken ct)
    {
        _reader?.Dispose();
        _response?.Dispose();
        using var request = Request(HttpMethod.Get);
        _response = await _http.SendAsync(request, ct);
        _response.EnsureSuccessStatusCode();
        if (_response.Content.Headers.ContentType?.MediaType != "text/event-stream" ||
            !_response.Headers.TryGetValues("X-Osmium-Channel", out var values) ||
            values.SingleOrDefault() is not { Length: 64 } key || !key.All(char.IsAsciiHexDigit) ||
            _channel != null && key != _channel)
            throw new InvalidDataException("Invalid signal stream.");
        _reader = new StreamReader(await _response.Content.ReadAsStreamAsync(ct), Encoding.UTF8, false, 8192);
        if (_channel == null)
        {
            if (await _reader.ReadLineAsync(ct) != ": open")
                throw new InvalidDataException("Missing signal handshake.");
            _channel = key;
        }
    }

    internal async Task<string?> ReceiveAsync(CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token, ct);
        var token = timeout.Token;
        while (Open)
        {
            timeout.CancelAfter(TimeSpan.FromSeconds(26));
            string? line;
            try
            {
                line = await _reader!.ReadLineAsync(token);
                if (line is { Length: > 0 })
                {
                    if (line[0] == ':') continue;
                    if (line == "event: close") return null;
                    if (!line.StartsWith("id: ", StringComparison.Ordinal) || !long.TryParse(line.AsSpan(4), out long id))
                        throw new InvalidDataException("Invalid signal event.");
                    string? data = await _reader.ReadLineAsync(token);
                    if (data == null) line = null;
                    else
                    {
                        if (id != _received + 1 || data.Length > 2097152 || !data.StartsWith("data: ", StringComparison.Ordinal))
                            throw new InvalidDataException("Invalid signal sequence.");
                        Interlocked.Exchange(ref _received, id);
                        return data[6..];
                    }
                }
            }
            catch (IOException) when (!_poll && !token.IsCancellationRequested)
            {
                line = null;
            }
            if (line != null) continue;
            if (_http3 != null) return null;
            _poll = true;
            await AttachAsync(token);
        }
        return null;
    }

    internal async Task SendAsync(byte[] bytes, CancellationToken ct)
    {
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct, _lifetime.Token);
        if (_http3 != null)
        {
            linked.Token.ThrowIfCancellationRequested();
            _http3.WriteMessage(bytes, (ulong)Interlocked.Read(ref _received));
            return;
        }
        string next = Interlocked.Increment(ref _sequence).ToString();
        for (int attempt = 0; ; attempt++)
        {
            using var request = Request(HttpMethod.Post);
            request.Headers.Add("X-Osmium-Seq", next);
            request.Content = new ByteArrayContent(bytes);
            request.Content.Headers.ContentType = new("application/json");
            try
            {
                using var response = await _http.SendAsync(request, linked.Token);
                response.EnsureSuccessStatusCode();
                return;
            }
            catch (HttpRequestException e) when (e.StatusCode == null && attempt == 0 && !ct.IsCancellationRequested) { }
        }
    }

    internal void Abort()
    {
        if (Interlocked.Exchange(ref _closed, 1) == 0)
        {
            _lifetime.Cancel();
            _http3?.Dispose();
        }
    }

    public void Dispose()
    {
        Abort();
        _response?.Dispose();
        _reader?.Dispose();
        _lifetime.Dispose();
    }
}
