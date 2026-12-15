using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;
using Osmium.App.Helpers;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Core.Services;

namespace Osmium.App.Services;

internal static class HostConnectionNotification
{
    internal const string LaunchArgument = "--host-connect-notification";
    private const string NotificationTypeKey = "notificationType";
    private const string NotificationType = "hostConnection";

    internal static string ResolveControllerName(EngineService engine, HostSessionActiveInfo info)
    {
        var account = engine.AccountService;
        bool isSameAccount = info.IsSameAccount ||
                             (account.IsLoggedIn && !string.IsNullOrWhiteSpace(info.ControllerUserId) &&
                              string.Equals(info.ControllerUserId, account.CurrentUserId, StringComparison.OrdinalIgnoreCase));
        string name = isSameAccount
            ? account.ResolveAccountDeviceName(info.PeerDeviceId, info.ControllerDeviceName)
            : (string.IsNullOrWhiteSpace(info.ControllerDisplayName) ? info.PeerName : info.ControllerDisplayName);
        return string.IsNullOrWhiteSpace(name) ? DeviceIdentity.FormatDeviceId(info.PeerDeviceId) : name;
    }

    internal static (string Title, string Body) GetMessage(string controller) =>
        (LocalizationService.GetString("Host_AlertConnectedTitle"),
         LocalizationService.Format("Host_AlertConnectedBodyFmt", controller));

    internal static (string Title, string Body) GetCleanupMessage() =>
        (LocalizationService.GetString("Host_CleanupDeferredTitle"),
         LocalizationService.GetString("Host_CleanupDeferredBody"));

    internal static bool IsHostConnection(AppNotificationActivatedEventArgs args) =>
        args.Arguments.TryGetValue(NotificationTypeKey, out string? type) && type == NotificationType;

    internal static bool? TryShow(AppNotificationManager manager, string title, string body)
    {
        try
        {
            if (manager.Setting != AppNotificationSetting.Enabled) return false;
            var notification = new AppNotificationBuilder()
                .AddArgument(NotificationTypeKey, NotificationType)
                .AddText(title)
                .AddText(body)
                .BuildNotification();
            manager.Show(notification);
            return notification.Id != 0;
        }
        catch
        {
            return null;
        }
    }

    internal static void ShowFromService(EngineService engine, HostSessionActiveInfo? info)
    {
        var settings = engine.SettingsService.Settings;
        if (info != null && !settings.HostNotifyOnConnect) return;

        try
        {
            if (!ServiceBootHostSupervisor.TryRunHostConnectionNotification(
                    settings.Language, info == null ? null : ResolveControllerName(engine, info), out int error) && error != 0)
            {
                engine.Logging.Warn($"Could not launch the Windows host connection notification (Windows error: {error}).");
            }
        }
        catch (Exception ex)
        {
            engine.Logging.Warn($"Could not launch the Windows host connection notification ({ex.GetType().Name}).");
        }
    }

    internal static int Run(string[] args)
    {
        if (args.Length != 3 || args[2].Length > 1020) return 1;

        string? controller = null;
        try
        {
            if (args[2] != ServiceBootHostSupervisor.CleanupDeferredArgument)
                controller = Encoding.UTF8.GetString(Convert.FromBase64String(args[2]));
        }
        catch (FormatException)
        {
            return 1;
        }

        LocalizationService.Initialize(args[1]);
        var (title, body) = controller == null ? GetCleanupMessage() : GetMessage(controller);
        if (TryShowFromNotificationProcess(title, body) is bool sent) return sent ? 0 : 2;

        Action ignore = static () => { };
        using var tray = new TrayIconHelper(Path.Combine(AppContext.BaseDirectory, "Assets", "osmium.ico"),
            ignore, ignore, ignore, ignore, ignore,
            static () => new TrayMenuSnapshot("", "", false, false, "", "", "Osmium", ShowExit: false));
        bool finished = false;
        tray.NotificationFinished += () => finished = true;
        if (!tray.ShowNotification(title, body)) return 2;

        // Explorer needs the icon and its window to stay alive while displaying the notification.
        var elapsed = Stopwatch.StartNew();
        while (!finished && elapsed.Elapsed < TimeSpan.FromSeconds(30))
        {
            while (PeekMessage(out var message, IntPtr.Zero, 0, 0, 1))
            {
                TranslateMessage(in message);
                DispatchMessage(in message);
            }
            Thread.Sleep(25);
        }

        return 0;
    }

    private static bool? TryShowFromNotificationProcess(string title, string body)
    {
        try
        {
            if (!AppNotificationManager.IsSupported()) return null;
            var manager = AppNotificationManager.Default;
            manager.Register();
            try
            {
                return TryShow(manager, title, body);
            }
            finally
            {
                try { manager.Unregister(); } catch { }
            }
        }
        catch
        {
            return null;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct WindowMessage
    {
        public IntPtr Window;
        public uint Message;
        public UIntPtr WParam;
        public IntPtr LParam;
        public uint Time;
        public int X;
        public int Y;
        public uint Private;
    }

    [DllImport("user32.dll", EntryPoint = "PeekMessageW")]
    private static extern bool PeekMessage(out WindowMessage message, IntPtr window, uint min, uint max, uint remove);

    [DllImport("user32.dll")]
    private static extern bool TranslateMessage(in WindowMessage message);

    [DllImport("user32.dll", EntryPoint = "DispatchMessageW")]
    private static extern IntPtr DispatchMessage(in WindowMessage message);
}
