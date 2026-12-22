using System.Text.Json;

namespace Osmium.Core.Network;

public enum RemoteUpdateStatus
{
    Unavailable,
    Busy,
    Current,
    Started,
    Failed
}

public sealed record RemoteUpdateRequest(string UserId, Func<bool> IsCurrent, Func<RemoteUpdateStatus, Task> RespondAsync);

public sealed partial class SignalingClient
{
    public Action<RemoteUpdateRequest>? RemoteUpdateRequested { private get; set; }

    private bool CanReceiveRemoteUpdate => RemoteUpdateRequested != null &&
        _serverUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase);

    private void ReceiveRemoteUpdate(HttpsSignalChannel socket, JsonElement message)
    {
        var handler = RemoteUpdateRequested;
        if (handler == null || !CanReceiveRemoteUpdate || !IsAccountAuthenticated ||
            !message.TryGetProperty("requestId", out var id) || id.ValueKind != JsonValueKind.String ||
            !Guid.TryParseExact(id.GetString(), "D", out _) ||
            !message.TryGetProperty("expiresAt", out var expires) || expires.ValueKind != JsonValueKind.Number ||
            !expires.TryGetInt64(out long expiresAt) ||
            !message.TryGetProperty("userId", out var user) || user.ValueKind != JsonValueKind.String ||
            user.GetString() is not { Length: > 0 } userId ||
            !message.TryGetProperty("targetDeviceId", out var device) || device.ValueKind != JsonValueKind.String ||
            device.GetString() != _deviceId) return;

        string requestId = id.GetString()!;
        string token = _ltoken;
        string deviceId = _deviceId;
        bool IsCurrent() => token.Length != 0 && ReferenceEquals(socket, _ws) && socket.Open &&
            IsAccountAuthenticated && _ltoken == token && _deviceId == deviceId &&
            DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() < expiresAt;

        async Task RespondAsync(RemoteUpdateStatus status)
        {
            if (!IsCurrent()) return;
            await SendJsonAsync(socket, new
            {
                type = "remote_update_res",
                requestId,
                status = status.ToString().ToLowerInvariant()
            });
        }

        if (IsCurrent()) handler(new RemoteUpdateRequest(userId, IsCurrent, RespondAsync));
    }
}
