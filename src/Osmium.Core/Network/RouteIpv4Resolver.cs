using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using Osmium.Core.Models;

namespace Osmium.Core.Network;

internal sealed class RouteIpv4Resolver
{
    private static readonly string[] Sources =
    [
        "https://myip4.ipip.net/s",
        "https://ip.3322.net/",
        "https://ddns.oray.com/checkip",
        "https://ipv4.ddnspod.com/",
        "https://ip9.com.cn/get",
        "https://ip.ustc.edu.cn/myip.php",
        "https://v4.ip.zxinc.org/getip",
        "https://whois.pconline.com.cn/ipJson.jsp?json=true"
    ];

    private static readonly HttpClient Client = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
        UseCookies = false,
        UseProxy = false,
        MaxResponseHeadersLength = 16,
        PooledConnectionLifetime = TimeSpan.FromSeconds(10),
        ConnectCallback = async (context, token) =>
        {
            var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
            try
            {
                var endpoint = context.DnsEndPoint;
                await socket.ConnectAsync(endpoint.Host, endpoint.Port, token).ConfigureAwait(false);
                return new NetworkStream(socket, ownsSocket: true);
            }
            catch
            {
                socket.Dispose();
                throw;
            }
        }
    }) { MaxResponseContentBufferSize = 4096, Timeout = TimeSpan.FromSeconds(2) };

    private readonly object _gate = new();
    private Task? _pending;
    private long _updatedAt;
    private bool _refreshSoon;
    private string? _address;

    public string? Address
    {
        get
        {
            lock (_gate) return Environment.TickCount64 - _updatedAt < 20 * 60_000 ? _address : null;
        }
    }

    public Task RefreshAsync(bool reconnect = false)
    {
        lock (_gate)
        {
            if (_pending is { IsCompleted: false }) return _pending;
            _refreshSoon |= reconnect;
            long lifetime = _refreshSoon || _address == null ? 60_000 : 15 * 60_000;
            if (_pending != null && Environment.TickCount64 - _updatedAt < lifetime) return Task.CompletedTask;
            if (reconnect) _address = null;
            _refreshSoon = false;
            return _pending = Task.Run(RefreshCoreAsync);
        }
    }

    private async Task RefreshCoreAsync()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(2));
        var lookups = Sources.Select(url => QueryAsync(url, deadline.Token)).ToList();
        var votes = new Dictionary<string, int>(StringComparer.Ordinal);
        while (lookups.Count > 0)
        {
            var finished = await Task.WhenAny(lookups).ConfigureAwait(false);
            lookups.Remove(finished);
            if (await finished.ConfigureAwait(false) is not { } ip) continue;
            votes[ip] = votes.GetValueOrDefault(ip) + 1;
            if (votes[ip] > Sources.Length / 2)
            {
                deadline.Cancel();
                break;
            }
        }
        var top = votes.OrderByDescending(v => v.Value).Take(2).ToArray();
        lock (_gate)
        {
            _address = top.Length == 1 || top.Length == 2 && top[0].Value > top[1].Value ? top[0].Key : null;
            _updatedAt = Environment.TickCount64;
        }
    }

    private static async Task<string?> QueryAsync(string url, CancellationToken token)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd($"Osmium/{AppVersionInfo.Current}");
            request.Headers.CacheControl = new() { NoCache = true };
            using var response = await Client.SendAsync(request, token).ConfigureAwait(false);
            if (response.StatusCode != HttpStatusCode.OK) return null;
            var bytes = await response.Content.ReadAsByteArrayAsync(token).ConfigureAwait(false);
            string body = Encoding.UTF8.GetString(bytes).Trim();
            string? ip = body;
            if (body.StartsWith('{'))
            {
                using var doc = JsonDocument.Parse(body, new JsonDocumentOptions { MaxDepth = 8 });
                var root = doc.RootElement;
                ip = request.RequestUri!.Host switch
                {
                    "ip9.com.cn" when root.GetProperty("ret").GetInt32() == 200 =>
                        root.GetProperty("data").GetProperty("ip").GetString(),
                    "ip.ustc.edu.cn" => root.GetProperty("myip").GetString(),
                    "whois.pconline.com.cn" => root.GetProperty("ip").GetString(),
                    _ => null
                };
            }
            else if (request.RequestUri!.Host == "ddns.oray.com" && body.StartsWith("Current IP Address:", StringComparison.Ordinal))
            {
                ip = body["Current IP Address:".Length..].Trim();
            }
            return IsPublic(ip) ? ip : null;
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException or
            JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        {
            return null;
        }
    }

    private static bool IsPublic(string? ip)
    {
        if (ip is not { Length: >= 7 and <= 15 } || !IPAddress.TryParse(ip, out var address) ||
            address.AddressFamily != AddressFamily.InterNetwork || address.ToString() != ip) return false;
        return address.GetAddressBytes() is not
            [0 or 10 or 127 or >= 224, _, _, _] and not [100, >= 64 and <= 127, _, _] and not
            [169, 254, _, _] and not [172, >= 16 and <= 31, _, _] and not [192, 168, _, _] and not
            [192, 0, 0 or 2, _] and not [192, 88, 99, _] and not [198, 18 or 19, _, _] and not
            [198, 51, 100, _] and not [203, 0, 113, _];
    }
}
