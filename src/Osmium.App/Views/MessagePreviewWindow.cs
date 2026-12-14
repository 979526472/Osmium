using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Controls;
using Osmium.App.Helpers;
using Osmium.App.Services;
using FontStyle = Windows.UI.Text.FontStyle;

namespace Osmium.App.Views;

internal sealed partial class MessagePreviewWindow : Window
{
    private const int InitialWidth = 857;
    private const int InitialHeight = 681;

    private readonly CancellationTokenSource _lifetime = new();
    private readonly FontFamily _font = (FontFamily)Application.Current.Resources["AppGlobalFont"];
    private readonly StackPanel _body = new() { Spacing = 12, Padding = new Thickness(24, 16, 24, 24) };

    public MessagePreviewWindow(MessageCenterService center, InboxMessage message, ElementTheme theme)
    {
        Title = message.Title;
        var titleBar = CreateTitleBar();
        var heading = new TextBlock
        {
            Text = message.Title,
            FontFamily = _font,
            FontSize = 24,
            FontWeight = FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap
        };
        var date = new TextBlock
        {
            Style = (Style)Application.Current.Resources["OsmiumSecondaryTextStyle"],
            Text = DateTimeOffset.FromUnixTimeMilliseconds(message.PublishedAt).ToLocalTime().ToString("g")
        };
        var header = new StackPanel { Padding = new Thickness(24, 20, 24, 10), Spacing = 5, Children = { heading, date } };
        var scroll = new ScrollViewer { Content = _body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var layout = new Grid
        {
            RequestedTheme = theme,
            RowDefinitions = {
                new RowDefinition { Height = GridLength.Auto },
                new RowDefinition { Height = GridLength.Auto },
                new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }
            },
            Children = { titleBar, header, scroll }
        };
        Grid.SetRow(header, 1);
        Grid.SetRow(scroll, 2);
        Content = layout;

        try
        {
            SystemBackdrop = new MicaBackdrop();
        }
        catch
        {
            layout.Background = (Brush)Application.Current.Resources["ApplicationPageBackgroundThemeBrush"];
        }
        ImmersiveWindowHelper.SetCustomTitleBar(this, titleBar);
        if (!ExtendsContentIntoTitleBar) titleBar.Visibility = Visibility.Collapsed;
        ImmersiveWindowHelper.ApplyImmersiveFrame(this, layout.ActualTheme == ElementTheme.Dark);
        layout.ActualThemeChanged += (_, _) =>
            ImmersiveWindowHelper.ApplyImmersiveFrame(this, layout.ActualTheme == ElementTheme.Dark);
        Activated += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        SizeChanged += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);

        WindowManagerHelper.ResizeWithDpi(AppWindow, this, InitialWidth, InitialHeight);
        WindowManagerHelper.CenterWindowOnScreen(AppWindow, InitialWidth, InitialHeight);
        Closed += (_, _) => { _lifetime.Cancel(); _lifetime.Dispose(); };
        _ = LoadAsync(center, message, _lifetime.Token);
    }

    private Grid CreateTitleBar()
    {
        var caption = new TextBlock
        {
            Text = LocalizationService.GetString("MessageCenter_Title"),
            FontFamily = _font,
            FontSize = 12,
            FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center
        };
        return new Grid
        {
            Height = 38,
            Padding = new Thickness(16, 0, 140, 0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            Children =
            {
                new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Spacing = 8,
                    VerticalAlignment = VerticalAlignment.Center,
                    Children = { new OsmiumLogoControl { Width = 16, Height = 16 }, caption }
                }
            }
        };
    }

    private async Task LoadAsync(MessageCenterService center, InboxMessage message, CancellationToken token)
    {
        _body.Children.Add(new ProgressRing { IsActive = true, Width = 32, Height = 32 });
        try
        {
            var doc = await center.OpenAsync(message, token);
            if (token.IsCancellationRequested) return;
            _body.Children.Clear();
            if (doc.Kind is "avatar_rejected" or "layout_icon_rejected")
            {
                _body.Children.Add(new TextBlock
                {
                    Text = message.Preview,
                    FontFamily = _font, TextWrapping = TextWrapping.Wrap
                });
                return;
            }
            if (doc.Sender is { } sender)
            {
                await RenderLayoutShareAsync(sender, doc.LayoutName ?? message.Preview, doc.Accepted, token);
                return;
            }
            foreach (var block in doc.Blocks)
                RenderBlock(block, token);
        }
        catch (Exception error) when (error is HttpRequestException or System.Text.Json.JsonException or
            OperationCanceledException or InvalidDataException)
        {
            if (token.IsCancellationRequested) return;
            _body.Children.Clear();
            _body.Children.Add(new TextBlock { Text = LocalizationService.GetString("MessageCenter_Failed"), FontFamily = _font });
        }
    }

    private void RenderBlock(MessageBlock block, CancellationToken token)
    {
        if (block.Kind == "rule")
        {
            _body.Children.Add(new Border
            {
                Height = 1,
                Background = (Brush)Application.Current.Resources["ControlStrokeColorDefaultBrush"]
            });
            return;
        }
        TextBlock CreateParagraph() => new()
        {
            TextWrapping = TextWrapping.Wrap,
            IsTextSelectionEnabled = true,
            Margin = new Thickness(Math.Clamp(block.Indent, 0, 8) * 16 + (block.Kind == "quote" ? 12 : 0), 0, 0, 0),
            FontSize = block.Kind == "heading" ? (block.Level <= 2 ? 21 : 17) : 14,
            FontWeight = block.Kind is "heading" or "code" ? FontWeights.SemiBold : FontWeights.Normal,
            FontStyle = block.Kind == "quote" ? FontStyle.Italic : FontStyle.Normal,
            FontFamily = _font
        };

        var text = CreateParagraph();
        if (!string.IsNullOrEmpty(block.Marker)) text.Inlines.Add(new Run { Text = block.Marker + "  " });
        foreach (var run in block.Runs)
        {
            if (SafeHttps(run.Image) is { } imageUri)
            {
                if (text.Inlines.Count != 0) _body.Children.Add(text);
                _body.Children.Add(CreateImagePreview(imageUri, run.Text, token));
                text = CreateParagraph();
                continue;
            }
            var inline = new Run { Text = run.Text };
            if (run.Bold) inline.FontWeight = FontWeights.Bold;
            else if (run.Code) inline.FontWeight = FontWeights.SemiBold;
            if (run.Italic) inline.FontStyle = FontStyle.Italic;
            if (SafeHttps(run.Link) is { } uri)
            {
                var link = new Hyperlink { NavigateUri = uri };
                link.Inlines.Add(inline);
                text.Inlines.Add(link);
            }
            else text.Inlines.Add(inline);
        }
        if (text.Inlines.Count != 0) _body.Children.Add(text);
    }

    private static Uri? SafeHttps(string? value) =>
        value is { Length: <= 2048 } && Uri.TryCreate(value, UriKind.Absolute, out var uri)
            && uri.Scheme == Uri.UriSchemeHttps && !string.IsNullOrEmpty(uri.Host) && string.IsNullOrEmpty(uri.UserInfo) ? uri : null;
}
