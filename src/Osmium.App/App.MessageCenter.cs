using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;
using Osmium.App.Services;
using Osmium.Core.Models;

namespace Osmium.App;

public partial class App
{
    internal MessageCenterService? MessageCenter { get; private set; }
    private AppNotificationManager? _notificationManager;

    private void InitializeMessageCenter(MainWindow window)
    {
        try
        {
            var manager = AppNotificationManager.Default;
            if (AppNotificationManager.IsSupported())
            {
                manager.NotificationInvoked += OnAppNotificationInvoked;
                manager.Register();
                _notificationManager = manager;
            }
        }
        catch
        {
        }
        MessageCenter = new MessageCenterService(Engine.AccountService,
            Engine.SettingsService.Settings, () => Engine.SettingsService.SaveSettings(), message =>
            {
                try
                {
                    if (_notificationManager is { } manager)
                    {
                        manager.Show(new AppNotificationBuilder().SetTag(message.Id.ToString("X"))
                            .AddText(message.Title).AddText(message.Preview).BuildNotification());
                        return;
                    }
                }
                catch
                {
                }
                window.ShowMessageNotification(message.Title, message.Preview);
            });
        MessageCenter.Changed += window.UpdateMessageCenterBadge;
        MessageCenter.DismissNotification += DismissMessageNotification;
        MessageCenter.ScopeChanged += window.CloseMessagePreviews;
        Engine.AccountService.SessionChanged += OnMessageAccountChanged;
        Engine.Signaling.AvatarReviewChanged += OnAvatarReviewChanged;
        Engine.Signaling.MessageCenterChanged += OnMessageCenterChanged;
        _ = MessageCenter.RefreshAsync();
    }

    private void OnAvatarReviewChanged() =>
        MainWindowInstance?.DispatcherQueue.TryEnqueue(() =>
        {
            if (Engine.AccountService.IsLoggedIn) _ = Engine.AccountService.GetAccountStatusAsync();
        });

    private void OnMessageAccountChanged() =>
        MainWindowInstance?.DispatcherQueue.TryEnqueue(() => MessageCenter?.AccountChanged());

    private void OnMessageCenterChanged(string? recipient, long? deletedId, MessageReadProgress? progress) =>
        MainWindowInstance?.DispatcherQueue.TryEnqueue(() => MessageCenter?.InboxChanged(recipient, deletedId, progress));

    private async void DismissMessageNotification(long id)
    {
        if (_notificationManager is not { } manager) return;
        try { await manager.RemoveByTagAsync(id.ToString("X")); }
        catch (Exception error) { Engine.Logging.Warn($"Message notification removal failed: {error.GetType().Name}"); }
    }

    internal bool? TryShowHostConnectionNotification(string title, string body) =>
        _notificationManager is { } manager ? HostConnectionNotification.TryShow(manager, title, body) : null;

    internal void NotifyInputDrivers(string title, string body)
    {
        try
        {
            if (_notificationManager is { } manager)
            {
                if (manager.Setting != AppNotificationSetting.Enabled) return;
                var notification = new AppNotificationBuilder()
                    .AddArgument("notificationType", "inputDrivers")
                    .AddText(title)
                    .AddText(body)
                    .BuildNotification();
                manager.Show(notification);
                if (notification.Id != 0) return;
            }
        }
        catch (Exception ex)
        {
            Engine.Logging.Warn($"Windows driver notification failed: {ex.Message}");
        }
        MainWindowInstance?.ShowMessageNotification(title, body);
    }

    private void OnAppNotificationInvoked(AppNotificationManager sender, AppNotificationActivatedEventArgs args)
    {
        bool isHostConnection = HostConnectionNotification.IsHostConnection(args);
        bool isInputDriver = args.Arguments.TryGetValue("notificationType", out var type) && type == "inputDrivers";
        MainWindowInstance?.DispatcherQueue.TryEnqueue(() =>
        {
            MainWindowInstance?.RestoreFromTray();
            if (isInputDriver) MainWindowInstance?.NavigateToSettings("CaptureSecurity");
            else if (!isHostConnection) MainWindowInstance?.OpenMessageCenter();
        });
    }

    private void StopMessageCenter(MainWindow window)
    {
        Engine.AccountService.SessionChanged -= OnMessageAccountChanged;
        Engine.Signaling.AvatarReviewChanged -= OnAvatarReviewChanged;
        Engine.Signaling.MessageCenterChanged -= OnMessageCenterChanged;
        window.CloseMessagePreviews();
        if (MessageCenter is { } center)
        {
            center.DismissNotification -= DismissMessageNotification;
            center.ScopeChanged -= window.CloseMessagePreviews;
            center.Changed -= window.UpdateMessageCenterBadge;
            center.Dispose();
            MessageCenter = null;
        }
        if (_notificationManager is { } manager)
        {
            manager.NotificationInvoked -= OnAppNotificationInvoked;
            try { manager.Unregister(); } catch { }
            _notificationManager = null;
        }
    }
}
