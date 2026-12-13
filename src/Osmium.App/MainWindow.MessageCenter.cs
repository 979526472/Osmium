using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.App.Views;

namespace Osmium.App;

public sealed partial class MainWindow
{
    private readonly Dictionary<long, MessagePreviewWindow> _messagePreviews = [];

    internal void UpdateMessageCenterBadge()
    {
        bool hasNew = (Application.Current as App)?.MessageCenter?.HasNew == true;
        MessageCenterBadge.Visibility = hasNew ? Visibility.Visible : Visibility.Collapsed;
        var label = LocalizationService.GetString(hasNew ? "MessageCenter_New" : "MessageCenter_Title");
        AutomationProperties.SetName(NavMessageCenterItem, label);
        ToolTipService.SetToolTip(NavMessageCenterItem, label);
    }

    internal void OpenMessageCenter()
    {
        if (!Equals(NavView.SelectedItem, NavMessageCenterItem))
            NavView.SelectedItem = NavMessageCenterItem;
        else
            (Application.Current as App)?.MessageCenter?.MarkInboxSeen();
    }

    internal void ShowMessageNotification(string title, string preview)
    {
        EnsureTrayIcon();
        _trayIcon?.ShowNotification(title, preview);
    }

    internal void ShowMessagePreview(MessageCenterService center, InboxMessage message, ElementTheme theme)
    {
        if (!_messagePreviews.TryGetValue(message.Id, out var preview))
        {
            preview = new MessagePreviewWindow(center, message, theme);
            preview.Closed += (_, _) => _messagePreviews.Remove(message.Id);
            _messagePreviews.Add(message.Id, preview);
        }
        preview.Activate();
    }

    internal void CloseMessagePreviews()
    {
        foreach (var preview in _messagePreviews.Values.ToArray()) preview.Close();
    }

    private void NavView_ItemInvoked(NavigationView sender, NavigationViewItemInvokedEventArgs args)
    {
        if (args.InvokedItemContainer == NavMessageCenterItem && ContentFrame.Content is MessageCenterPage)
            (Application.Current as App)?.MessageCenter?.MarkInboxSeen();
    }
}
