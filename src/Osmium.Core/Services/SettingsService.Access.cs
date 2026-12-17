using Osmium.Core.Models;

namespace Osmium.Core.Services;

public sealed partial class SettingsService
{
    public HostAccessMode AccessMode
    {
        get
        {
            lock (_lock)
            {
                if (Identity.UseFixedAccessCode && !string.IsNullOrWhiteSpace(Identity.FixedAccessCode))
                    return HostAccessMode.Fixed;
                return Settings.RequireApprovalDialog ? HostAccessMode.Approval : HostAccessMode.Temporary;
            }
        }
    }

    public (HostAccessMode Mode, string Code) GetHostAccess()
    {
        lock (_lock)
        {
            var mode = AccessMode;
            return (mode, mode == HostAccessMode.Fixed ? Identity.FixedAccessCode : Identity.TemporaryAccessCode);
        }
    }

    public bool SetAccessMode(HostAccessMode mode, string? newFixedCode = null)
    {
        lock (_lock)
        {
            if (!Enum.IsDefined(mode)) return false;
            if (newFixedCode != null)
            {
                newFixedCode = newFixedCode.Trim();
                if (newFixedCode.Length < 4 || newFixedCode.Any(char.IsControl)) return false;
                Identity.FixedAccessCode = newFixedCode;
            }
            if (mode == HostAccessMode.Fixed && string.IsNullOrWhiteSpace(Identity.FixedAccessCode)) return false;
            Identity.UseFixedAccessCode = mode == HostAccessMode.Fixed;
            Settings.RequireApprovalDialog = mode == HostAccessMode.Approval;
            if (!SaveIdentityCore()) throw new IOException();
            SaveSettings();
            return true;
        }
    }
}
