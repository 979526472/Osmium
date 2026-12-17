using System.Diagnostics;
using System.Text;
using System.Text.Json;
using Osmium.App.Helpers;
using Osmium.Core.Helpers;
using Osmium.Core.Models;
using Osmium.Core.Services;

namespace Osmium.App.Services;

internal static class DeploymentCli
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull
    };

    private static int Result(object response, int exit = 0)
    {
        Console.WriteLine(JsonSerializer.Serialize(response, Json));
        return exit;
    }

    private static int Error(string key, int exit = 1) =>
        Result(new { ok = false, error = key, message = LocalizationService.GetString(key) }, exit);

    internal static int Run(string[] args)
    {
        try
        {
            Console.OutputEncoding = new UTF8Encoding(false);
            if (args is [] or ["--help"]) return Result(new { help = LocalizationService.GetString("Cli_Help") });
            if (args is ["--status"]) return Status(new SettingsService(forManagement: true));
            var options = DeploymentOptions.Parse(args);
            if (options == null) return Error("Cli_Input", 2);
            if (!SystemServiceHelper.IsCurrentProcessElevated()) return Error("Cli_Elevation", 3);
            using var guard = ServiceAutoStartHelper.AcquireDesktopUiActiveMutex();
            if (guard == null || ServiceAutoStartHelper.IsServiceHostStreaming()) return Error("Cli_Busy", 4);
            var profile = new SettingsService(forManagement: true);
            bool enabled = ServiceAutoStartHelper.IsServiceAutoStartEnabled();
            if (enabled)
            {
                var service = new SettingsService(ServiceAutoStartHelper.GetServiceProfileDirectory(), true, true);
                if (service.HasStoredIdentity && service.Identity.DeviceId != profile.Identity.DeviceId)
                    return Error("Cli_Conflict", 4);
            }
            string? input = null;
            if (options.ReadFixed)
            {
                if (!Console.IsInputRedirected) return Error("Cli_Input", 2);
                Console.InputEncoding = new UTF8Encoding(false, true);
                input = Console.ReadLine()?.Trim();
                if (input is not { Length: >= 4 and <= 128 } || input.Any(char.IsControl))
                    return Error("Cli_Input", 2);
            }
            if (!options.Apply(profile, input, out var generated)) return Error("Cli_NoCode", 2);
            if (options.Install && !InstallService(profile)) return Error("Cli_Failed");
            if (enabled || options.Install)
            {
                var service = new SettingsService(ServiceAutoStartHelper.GetServiceProfileDirectory(), true, true);
                if (!service.HasStoredIdentity || service.Identity.DeviceId != profile.Identity.DeviceId ||
                    service.GetHostAccess() != profile.GetHostAccess() ||
                    service.Settings.HostLimitVideoRates != profile.Settings.HostLimitVideoRates ||
                    service.Settings.HostMaxBitrateKbps != profile.Settings.HostMaxBitrateKbps)
                    return Error("Cli_Failed");
                if (enabled) ServiceAutoStartHelper.SignalServiceHostYield(false);
            }
            return Status(profile, generated);
        }
        catch
        {
            return Error("Cli_Failed");
        }
    }

    private static int Status(SettingsService profile, string? generated = null)
    {
        bool initialized = profile.HasStoredIdentity;
        bool serviceEnabled = ServiceAutoStartHelper.IsServiceAutoStartEnabled();
        bool serviceRunning = SystemServiceHelper.IsServiceReady();
        return Result(new
        {
            ok = true,
            initialized,
            deviceId = initialized ? profile.Identity.DeviceId : null,
            online = initialized && ServiceAutoStartHelper.IsOnline(profile.Identity),
            serviceEnabled,
            serviceRunning,
            allowRemote = initialized && profile.Settings.AllowRemoteControl,
            auth = initialized ? profile.AccessMode.ToString().ToLowerInvariant() : null,
            bitrateKbps = profile.Settings.HostLimitVideoRates ? profile.Settings.HostMaxBitrateKbps : 0,
            generatedCode = generated
        });
    }

    private static bool InstallService(SettingsService profile)
    {
        string? sid = ServiceAutoStartHelper.GetCurrentUserSidString();
        if (string.IsNullOrWhiteSpace(sid)) return false;
        var info = new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, "Osmium.exe"))
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            ArgumentList = { "--enable-boot-service", "--data-dir", profile.DataDirectory, "--owner-sid", sid }
        };
        profile.StageServiceIdentityForElevation();
        try
        {
            using var process = Process.Start(info);
            return process != null && process.WaitForExit(60000) && process.ExitCode == 0;
        }
        finally
        {
            DpapiStorageHelper.SecureDeleteFile(Path.Combine(profile.DataDirectory, ServiceAutoStartHelper.ServiceIdentityFileName));
        }
    }
}

internal sealed record DeploymentOptions(bool Install, HostAccessMode? Mode, bool ReadFixed, bool Rotate, int? Limit)
{
    internal static DeploymentOptions? Parse(string[] args)
    {
        bool install = false, readFixed = false, rotate = false;
        int? limit = null;
        HostAccessMode? mode = null;
        for (int i = 0; i < args.Length; ++i)
        {
            switch (args[i])
            {
                case "--install" when !install: install = true; break;
                case "--rotate" when !rotate: rotate = true; break;
                case "--fixed-stdin" when !readFixed: readFixed = true; break;
                case "--auth" when mode == null && i + 1 < args.Length:
                    mode = args[++i] switch
                    {
                        "fixed" => HostAccessMode.Fixed,
                        "approval" => HostAccessMode.Approval,
                        "temporary" => HostAccessMode.Temporary,
                        _ => null
                    };
                    if (mode == null) return null;
                    break;
                case "--bitrate-kbps" when limit == null && i + 1 < args.Length:
                    if (!int.TryParse(args[++i], out int kbps) || kbps is not (0 or >= 2000 and <= 500000))
                        return null;
                    limit = kbps;
                    break;
                default: return null;
            }
        }
        if (readFixed && (rotate || mode is not (null or HostAccessMode.Fixed))) return null;
        return new(install, mode, readFixed, rotate, limit);
    }

    internal bool Apply(SettingsService profile, string? input, out string? generated)
    {
        generated = null;
        bool freshInstall = Install && !profile.HasStoredIdentity;
        var mode = Mode ?? (ReadFixed || freshInstall ? HostAccessMode.Fixed : profile.AccessMode);
        if (Rotate || (freshInstall && mode == HostAccessMode.Fixed && input == null))
        {
            generated = DeviceIdentity.GenerateAccessCode(mode == HostAccessMode.Fixed ? 20 : 6);
            if (mode == HostAccessMode.Fixed) input = generated;
            else profile.Identity.TemporaryAccessCode = generated;
        }
        if (Limit is int limit)
        {
            if (!profile.Settings.HostLimitVideoRates && limit != 0)
                profile.Settings.HostMaxFps = OsmiumSettings.MaxStreamFps;
            profile.Settings.HostLimitVideoRates = limit != 0;
            if (limit != 0) profile.Settings.HostMaxBitrateKbps = limit;
        }
        Directory.CreateDirectory(profile.DataDirectory);
        return profile.SetAccessMode(mode, input);
    }
}
