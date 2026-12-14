using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Osmium.App.Services;
using Windows.UI.ViewManagement;

namespace Osmium.App.Views;

public sealed partial class MessageCenterPage : Page
{
    private sealed record MessageRow(InboxMessage Message, Border View, Ellipse UnreadDot);

    private readonly List<MessageRow> _rows = [];
    private readonly bool _animationsEnabled = new UISettings().AnimationsEnabled;
    private MessageCenterService? _center;
    private bool _confirming;

    public MessageCenterPage()
    {
        InitializeComponent();
        PageTitle.Text = Label("Title");
        MarkAllReadButton.Content = Label("MarkAllRead");
        RefreshButton.Content = Label("Refresh");
        LoadMoreButton.Content = Label("More");
    }

    private void Page_Loaded(object sender, RoutedEventArgs args)
    {
        if (_center is not null || (Application.Current as App)?.MessageCenter is not { } center) return;
        _center = center;
        center.Changed += Render;
        Render();
        _ = center.EnterAsync();
    }

    private void Page_Unloaded(object sender, RoutedEventArgs args)
    {
        if (_center is { } center) center.Changed -= Render;
        _center = null;
    }

    private async void Refresh_Click(object sender, RoutedEventArgs args)
    {
        if (_center is { } center) await center.RefreshAsync();
    }

    private void MarkAllRead_Click(object sender, RoutedEventArgs args) => _center?.MarkAllRead();

    private static string Label(string field) => LocalizationService.GetString("MessageCenter_" + field);

    private void Render()
    {
        if (_center is not { } center) return;
        UpdateRows(center);
        StatusText.Text = center.Failed ? Label("Failed") :
            !center.HasLoaded ? Label("Loading") : center.Messages.Count == 0 ? Label("Empty") : string.Empty;
        StatusText.Visibility = string.IsNullOrEmpty(StatusText.Text) ? Visibility.Collapsed : Visibility.Visible;
        LoadMoreButton.Visibility = center.HasMore ? Visibility.Visible : Visibility.Collapsed;
        MarkAllReadButton.IsEnabled = center.CanMarkAllRead;
    }

    private void UpdateRows(MessageCenterService center)
    {
        var messages = center.Messages;
        int sharedCount = Math.Min(messages.Count, _rows.Count);
        int index = 0;
        while (index < sharedCount && _rows[index].Message == messages[index])
        {
            _rows[index].UnreadDot.Opacity = center.IsUnread(messages[index]) ? 1 : 0;
            index++;
        }

        for (int i = _rows.Count - 1; i >= index; i--)
        {
            MessageList.Items.RemoveAt(i);
            _rows.RemoveAt(i);
        }

        for (; index < messages.Count; index++)
        {
            var message = messages[index];
            var row = CreateRow(message, center.IsUnread(message));
            _rows.Add(row);
            MessageList.Items.Add(row.View);
        }
    }

    private MessageRow CreateRow(InboxMessage message, bool unread)
    {
        var secondaryTextStyle = (Style)Application.Current.Resources["OsmiumSecondaryTextStyle"];
        var title = new TextBlock
        {
            Text = message.Title,
            FontWeight = FontWeights.Medium,
            TextTrimming = TextTrimming.CharacterEllipsis,
            VerticalAlignment = VerticalAlignment.Center
        };
        var dot = new Ellipse
        {
            Width = 8,
            Height = 8,
            VerticalAlignment = VerticalAlignment.Center,
            Fill = new SolidColorBrush(Microsoft.UI.Colors.IndianRed),
            Opacity = unread ? 1 : 0
        };
        var time = new TextBlock
        {
            Style = secondaryTextStyle,
            Text = DateTimeOffset.FromUnixTimeMilliseconds(message.PublishedAt).ToLocalTime().ToString("g"),
            FontSize = 12,
            VerticalAlignment = VerticalAlignment.Center
        };
        var heading = new Grid
        {
            ColumnSpacing = 8,
            ColumnDefinitions =
            {
                new ColumnDefinition(),
                new ColumnDefinition { Width = GridLength.Auto },
                new ColumnDefinition { Width = GridLength.Auto }
            },
            Children = { title, time, dot }
        };
        Grid.SetColumn(time, 1);
        Grid.SetColumn(dot, 2);
        var content = new StackPanel { Spacing = 3, Children = { heading } };
        if (!string.IsNullOrWhiteSpace(message.Preview))
        {
            content.Children.Add(new TextBlock
            {
                Style = secondaryTextStyle,
                Text = message.Preview,
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap,
                MaxLines = 2
            });
        }
        if (_animationsEnabled)
            dot.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(150) };

        var card = new Border
        {
            Style = (Style)Application.Current.Resources["OsmiumCardContainerStyle"],
            Tag = message,
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(14, 10, 14, 10),
            Child = content
        };
        var delete = new MenuFlyoutItem { Text = Label("Delete"), Icon = new SymbolIcon(Symbol.Delete) };
        delete.Click += async (_, _) => await ConfirmDeleteAsync(message);
        card.ContextFlyout = new MenuFlyout { Items = { delete } };
        return new MessageRow(message, card, dot);
    }

    private async Task ConfirmDeleteAsync(InboxMessage message)
    {
        if (_confirming || _center is not { } center || XamlRoot == null) return;
        if (!center.SignedIn)
        {
            StatusText.Text = Label("DeleteSignIn");
            StatusText.Visibility = Visibility.Visible;
            return;
        }
        _confirming = true;
        var version = center.ScopeVersion;
        try
        {
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot,
                RequestedTheme = ActualTheme,
                Title = Label("DeleteTitle"),
                Content = Label("DeleteBody"),
                PrimaryButtonText = Label("Delete"),
                CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
                DefaultButton = ContentDialogButton.Close
            };
            if (await dialog.ShowAsync() == ContentDialogResult.Primary && _center == center &&
                version == center.ScopeVersion && center.Messages.Contains(message))
                await center.DeleteAsync(message, version);
        }
        catch (Exception error) when (error is HttpRequestException or System.Text.Json.JsonException or
            OperationCanceledException or InvalidDataException or System.Runtime.InteropServices.COMException)
        {
            if (_center != center || version != center.ScopeVersion) return;
            StatusText.Text = Label("DeleteFailed");
            StatusText.Visibility = Visibility.Visible;
        }
        finally { _confirming = false; }
    }

    private async void LoadMore(object sender, RoutedEventArgs args)
    {
        if (_center is not { } center) return;
        LoadMoreButton.IsEnabled = false;
        try { await center.LoadMoreAsync(); }
        catch (Exception error) when (error is HttpRequestException or System.Text.Json.JsonException or
            OperationCanceledException or InvalidDataException)
        {
            StatusText.Text = Label("Failed");
            StatusText.Visibility = Visibility.Visible;
        }
        finally { LoadMoreButton.IsEnabled = true; }
    }

    private void ShowMessage(object sender, ItemClickEventArgs args)
    {
        if (_center is not { } center || args.ClickedItem is not FrameworkElement { Tag: InboxMessage message }) return;
        App.MainWindowInstance?.ShowMessagePreview(center, message, ActualTheme);
    }
}
