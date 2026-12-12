using Osmium.Core.Models;

namespace Osmium.Core.Services;

public sealed partial class AccountService
{
    public async Task<AccountApiResult<AccountDeviceAnnotationsData>> UpdateDeviceAnnotationsAsync(
        string deviceId, string? note, string? tagColor)
    {
        string normalizedId = DeviceIdentity.NormalizeDeviceId(deviceId);
        long generation = LoginGeneration;
        var result = await SendAuthenticatedJsonAsync<AccountDeviceAnnotationsData>(HttpMethod.Post,
            "/api/account/devices/annotations", new { device_id = normalizedId, note, tag_color = tagColor });
        if (!result.Ok || result.Data is not { } data) return result;

        IReadOnlyList<AccountDeviceDto>? devices = null;
        lock (_sessionLock)
        {
            if (_loginGeneration == generation && _sameAccountDevices.Find(item => item.DeviceId == normalizedId) is { } device)
            {
                device.Note = data.Note;
                device.TagColor = data.TagColor;
                devices = _sameAccountDevices.ToArray();
            }
        }
        if (devices != null) SameAccountDevicesChanged?.Invoke(devices);
        return result;
    }
}
