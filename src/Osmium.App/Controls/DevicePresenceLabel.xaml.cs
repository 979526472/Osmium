using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Helpers;
using Osmium.App.Services;

namespace Osmium.App.Controls;

public sealed partial class DevicePresenceLabel : UserControl
{
    private string? _tagColor;

    public DevicePresenceLabel()
    {
        InitializeComponent();
        ActualThemeChanged += (_, _) => RefreshTagColor();
    }

    private void RefreshTagColor()
    {
        if (DeviceAnnotationDialogHelper.GetTagBrush(_tagColor, ActualTheme) is { } brush)
            DeviceName.Foreground = brush;
        else
            DeviceName.ClearValue(TextBlock.ForegroundProperty);
    }

    public IconElement ShortcutIcon
    {
        get => (IconElement)IconSlot.Content;
        set => IconSlot.Content = value;
    }

    internal void SetShortcutName(string name)
    {
        Dot.Opacity = 0;
        DeviceName.Text = name;
        AutomationProperties.SetName(this, name);
    }

    internal void Update(string name, bool online, bool isLocal = false, string? tagColor = null, bool isBeingControlled = false, string? localBadge = null)
    {
        IconSlot.Opacity = online || isLocal ? 1.0 : 0.55;
        DeviceName.Text = name;
        _tagColor = online || isBeingControlled ? tagColor : null;
        RefreshTagColor();
        string? badgeKey = localBadge ?? (isLocal, isBeingControlled) switch
        {
            (true, true) => "Nav_LocalControlledBadge",
            (true, false) => "Nav_LocalDeviceBadge",
            (false, true) => "Nav_ControlledDeviceBadge",
            _ => null
        };
        DeviceBadge.Visibility = badgeKey == null ? Visibility.Collapsed : Visibility.Visible;
        DeviceBadgeText.Text = badgeKey == null ? string.Empty : LocalizationService.GetString(badgeKey);
        string state = localBadge != null ? "ControllingBadge" : isBeingControlled ? "ControlledBadge" : online ? "Online" : "Offline";
        VisualStateManager.GoToState(this, state, false);
        var status = LocalizationService.GetString(online ? "Status_Online" : "Status_Offline");
        string description = isBeingControlled || localBadge != null ? DeviceBadgeText.Text : isLocal ? $"{DeviceBadgeText.Text}, {status}" : status;
        AutomationProperties.SetName(this, $"{name}, {description}");
    }
}
