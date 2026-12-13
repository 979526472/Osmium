using System.ComponentModel;
using System.Diagnostics;
using Osmium.App.Helpers;
using Osmium.Core.Interop;

namespace Osmium.App.Services;

[Flags]
internal enum InputDrivers
{
    None = 0,
    UsbIp = 1,
    HidMaestro = 2,
    Both = UsbIp | HidMaestro
}

internal static class InputDriverSetup
{
    private const int RestartRequired = 3010;
    private const int Cancelled = 1223;
    private static readonly (string Argument, InputDrivers Drivers, bool Install)[] Commands =
    [
        ("--install-input-drivers", InputDrivers.Both, true),
        ("--install-usbip", InputDrivers.UsbIp, true),
        ("--uninstall-usbip", InputDrivers.UsbIp, false),
        ("--install-hidmaestro", InputDrivers.HidMaestro, true),
        ("--uninstall-hidmaestro", InputDrivers.HidMaestro, false)
    ];

    internal static event Action? StateChanged;
    internal static bool IsBusy { get; private set; }

    internal static bool TryRunCommand(string argument, out int exitCode)
    {
        var command = Array.Find(Commands, item => item.Argument == argument);
        exitCode = 0;
        if (command.Drivers == InputDrivers.None) return false;
        exitCode = Apply(command.Drivers, command.Install);
        return true;
    }

    private static int Apply(InputDrivers drivers, bool install)
    {
        if (!Environment.UserInteractive || !SystemServiceHelper.IsCurrentProcessElevated())
            return (int)drivers;
        var failed = InputDrivers.None;
        if (drivers.HasFlag(InputDrivers.UsbIp))
        {
            try
            {
                int ok = install ? NativeMethods.Osmium_InstallUsbIpDriver() : NativeMethods.Osmium_UninstallUsbIpDriver();
                if (ok == 0) failed |= InputDrivers.UsbIp;
            }
            catch (Exception ex)
            {
                Trace.TraceWarning("USBIP-WIN2 setup failed: {0}", ex.Message);
                failed |= InputDrivers.UsbIp;
            }
        }
        if (drivers.HasFlag(InputDrivers.HidMaestro))
        {
            try
            {
                if (install)
                {
                    if (!HidMaestroInput.PrepareLocally()) failed |= InputDrivers.HidMaestro;
                }
                else if (!HidMaestroInput.UninstallLocally(out var restart))
                    failed |= InputDrivers.HidMaestro;
                else if (restart) return RestartRequired;
            }
            catch (Exception ex)
            {
                Trace.TraceWarning("HIDMaestro setup failed: {0}", ex.Message);
                failed |= InputDrivers.HidMaestro;
            }
        }
        return (int)failed;
    }

    private static int Run(InputDrivers drivers, bool install)
    {
        if (SystemServiceHelper.IsCurrentProcessElevated()) return Apply(drivers, install);
        if (string.IsNullOrEmpty(Environment.ProcessPath)) return (int)drivers;
        var command = Array.Find(Commands, item => item.Drivers == drivers && item.Install == install);
        if (command.Drivers == InputDrivers.None) return (int)drivers;
        using var process = Process.Start(new ProcessStartInfo
        {
            FileName = Environment.ProcessPath,
            WorkingDirectory = AppContext.BaseDirectory,
            Arguments = command.Argument,
            UseShellExecute = true,
            Verb = "runas"
        });
        if (process == null) return (int)drivers;
        process.WaitForExit();
        return process.ExitCode;
    }

    private static InputDrivers Missing(InputDrivers requested)
    {
        var missing = InputDrivers.None;
        var folder = Path.Combine(AppContext.BaseDirectory, "drivers", "usbip2_ude");
        if (requested.HasFlag(InputDrivers.UsbIp) && OperatingSystem.IsWindowsVersionAtLeast(10, 0, 17763) &&
            File.Exists(Path.Combine(folder, "usbip2_ude.inf")) &&
            File.Exists(Path.Combine(folder, "usbip2_ude.cat")) &&
            File.Exists(Path.Combine(folder, "usbip2_ude.sys")) &&
            NativeMethods.Osmium_GetDriverStatus(out int installed, out _, out _) != 0 && installed == 0)
            missing |= InputDrivers.UsbIp;
        try
        {
            if (requested.HasFlag(InputDrivers.HidMaestro) && HidMaestroInput.SupportsLocalSetup &&
                !HidMaestroInput.HasMatchingDrivers())
                missing |= InputDrivers.HidMaestro;
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"HIDMaestro availability check failed: {ex.Message}");
        }
        return missing;
    }

    internal static async Task InstallMissingOnLaunchAsync()
    {
        if (!Environment.UserInteractive || !HidMaestroInput.IsSupported) return;
        var settings = App.Engine.SettingsService.Settings;
        var requested = InputDrivers.None;
        if (settings.AutoInstallUsbIp) requested |= InputDrivers.UsbIp;
        if (settings.AutoInstallHidMaestro && settings.HostAllowHidMaestro) requested |= InputDrivers.HidMaestro;
        if (requested == InputDrivers.None) return;
        await ExecuteAsync(requested, install: true, automatic: true);
    }

    internal static async Task ExecuteAsync(InputDrivers drivers, bool install, bool automatic = false)
    {
        if (IsBusy || App.Engine.Coordinator.IsHostSettingsLocked) return;
        IsBusy = true;
        try
        {
            StateChanged?.Invoke();
            if (automatic) drivers = await Task.Run(() => Missing(drivers));
            if (drivers == InputDrivers.None || App.Engine.Coordinator.IsHostSettingsLocked ||
                App.Engine.Coordinator.IsHostStreaming || App.RestartRequested) return;

            if (install)
                Notify("InputSetup_Starting", drivers.HasFlag(InputDrivers.HidMaestro)
                    ? "InputSetup_HidNotice" : "InputSetup_UsbNotice", drivers);
            int result;
            try
            {
                result = await Task.Run(() => Run(drivers, install));
            }
            catch (Win32Exception ex) when (ex.NativeErrorCode == Cancelled)
            {
                result = Cancelled;
            }
            catch (Exception ex)
            {
                App.Engine.Logging.Warn($"Input driver operation failed: {ex.Message}");
                result = (int)drivers;
            }

            if (install)
            {
                var partialFailure = drivers == InputDrivers.Both &&
                    (result == (int)InputDrivers.HidMaestro || result == (int)InputDrivers.UsbIp);
                var message = result switch
                {
                    0 => "InputSetup_Ready",
                    Cancelled => "InputSetup_Cancelled",
                    _ when partialFailure => "InputSetup_Partial",
                    _ => "InputSetup_Failed"
                };
                Notify(result == 0 ? "InputSetup_Completed" : "InputSetup_Incomplete",
                    message, partialFailure ? (InputDrivers)result : drivers);
            }
            else if (result != Cancelled)
            {
                Notify("Host_DriversUninstallTitle", result switch
                {
                    0 => "InputSetup_Removed",
                    RestartRequired => "InputSetup_Restart",
                    _ => "InputSetup_RemoveFailed"
                }, drivers);
            }
            if (automatic && result == Cancelled)
                SavePreference(drivers, enabled: false, updatePermission: false);
            else if (!automatic && result is 0 or RestartRequired)
                SavePreference(drivers, enabled: install, updatePermission: true);
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Input driver setup failed: {ex.Message}");
        }
        finally
        {
            IsBusy = false;
            StateChanged?.Invoke();
        }
    }

    private static void SavePreference(InputDrivers drivers, bool enabled, bool updatePermission)
    {
        var settings = App.Engine.SettingsService.Settings;
        if (drivers.HasFlag(InputDrivers.UsbIp)) settings.AutoInstallUsbIp = enabled;
        if (drivers.HasFlag(InputDrivers.HidMaestro))
        {
            settings.AutoInstallHidMaestro = enabled;
            if (updatePermission) settings.HostAllowHidMaestro = enabled;
        }
        App.Engine.SettingsService.SaveSettings();
    }

    private static void Notify(string titleKey, string bodyKey, InputDrivers drivers)
    {
        var driverName = LocalizationService.GetString(drivers switch
        {
            InputDrivers.HidMaestro => "Session_HidMaestro",
            InputDrivers.UsbIp => "Session_UsbIp",
            _ => "InputSetup_Both"
        });
        try
        {
            App.CurrentApp?.NotifyInputDrivers(LocalizationService.GetString(titleKey),
                LocalizationService.Format(bodyKey, driverName));
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Input driver notification failed: {ex.Message}");
        }
    }
}
