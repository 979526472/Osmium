using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Windows.Foundation;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private const int NetworkOsdHistoryMs = 30_000;
    private readonly Queue<NetworkOsdSample> _networkOsdSamples = new();

    private readonly record struct NetworkOsdSample(long Time, uint Rtt, int Route);

    private void InitializeNetworkOsd()
    {
        NetworkOsdTitle.Text = LocalizationService.GetString("Session_NetworkOsdTitle");
        NetworkOsdToggleItem.Text = LocalizationService.GetString("Session_NetworkOsd");
        NetworkOsdSizeMenu.Text = LocalizationService.GetString("Session_NetworkOsdSize");
        NetworkOsdSmallItem.Text = LocalizationService.GetString("Session_NetworkOsdSmall");
        NetworkOsdMediumItem.Text = LocalizationService.GetString("Session_NetworkOsdMedium");
        NetworkOsdLargeItem.Text = LocalizationService.GetString("Session_NetworkOsdLarge");
        InitializeOsdPositions();
        UpdateNetworkOsdMenu();
        NetworkOsdPlot.SizeChanged += (_, _) =>
        {
            DrawNetworkOsdGrid();
            DrawNetworkOsdTrend();
        };
    }

    private void UpdateNetworkOsdMenu()
    {
        var settings = App.Engine.SettingsService.Settings;
        var size = settings.NetworkOsdSize;
        OsdPositionLockMenuItem.IsChecked = settings.OsdPositionLocked;
        ResetOsdPositionMenuItem.IsEnabled = !settings.OsdPositionLocked &&
            (_osdLayout.Performance != null || _osdLayout.Network != null);
        NetworkOsdToggleItem.IsChecked = settings.ShowNetworkOsd;
        NetworkOsdSizeMenu.IsEnabled = settings.ShowNetworkOsd;
        NetworkOsdSmallItem.IsChecked = size == NetworkOsdSize.Small;
        NetworkOsdMediumItem.IsChecked = size != NetworkOsdSize.Small && size != NetworkOsdSize.Large;
        NetworkOsdLargeItem.IsChecked = size == NetworkOsdSize.Large;
    }

    private void NetworkOsdToggleItem_Click(object sender, RoutedEventArgs args)
    {
        var service = App.Engine.SettingsService;
        service.Settings.ShowNetworkOsd = NetworkOsdToggleItem.IsChecked;
        if (!service.Settings.ShowNetworkOsd)
        {
            _networkOsdSamples.Clear();
            NetworkOsdArea.Data = null;
            NetworkOsdLine.Data = null;
        }
        else if (_firstVideoFrameSeen)
        {
            SampleNetworkOsd(in _latestStats, Environment.TickCount64);
        }

        service.SaveSettings();
        UpdateNetworkOsdMenu();
        LayoutNetworkOsd();
    }

    private void NetworkOsdSizeItem_Click(object sender, RoutedEventArgs args)
    {
        if (sender is not RadioMenuFlyoutItem { Tag: string tag } ||
            !int.TryParse(tag, out int value) || !Enum.IsDefined((NetworkOsdSize)value))
            return;

        var service = App.Engine.SettingsService;
        service.Settings.NetworkOsdSize = (NetworkOsdSize)value;
        service.SaveSettings();
        UpdateNetworkOsdMenu();
        LayoutNetworkOsd();
    }

    private void LayoutNetworkOsd()
    {
        var settings = App.Engine.SettingsService.Settings;
        bool visible = settings.ShowNetworkOsd && _firstVideoFrameSeen && !_remoteSessionEnded;
        NetworkOsdBorder.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        LayoutOsdPositions();
        if (!visible) return;

        var fontSize = settings.NetworkOsdSize switch
        {
            NetworkOsdSize.Small => 10,
            NetworkOsdSize.Large => 13,
            _ => 11
        };
        NetworkOsdTitle.FontSize = fontSize;
        NetworkOsdLatency.FontSize = fontSize;
        NetworkOsdBitrate.FontSize = fontSize - 1;
        NetworkOsdLoss.FontSize = fontSize - 1;
    }

    private void SampleNetworkOsd(in OsmiumClientStats stats, long timestamp)
    {
        if (!App.Engine.SettingsService.Settings.ShowNetworkOsd)
        {
            if (NetworkOsdBorder.Visibility == Visibility.Visible)
            {
                _networkOsdSamples.Clear();
                LayoutNetworkOsd();
            }
            return;
        }
        if (!_firstVideoFrameSeen || _remoteSessionEnded) return;
        if (_networkOsdSamples.Count != 0 && timestamp <= _networkOsdSamples.Last().Time) return;

        uint rtt = stats.LinkSilentMs < 1500 ? stats.RttMs : 0;
        _networkOsdSamples.Enqueue(new NetworkOsdSample(timestamp, rtt, stats.TransportRoute));
        while (_networkOsdSamples.TryPeek(out var oldest) && timestamp - oldest.Time > NetworkOsdHistoryMs)
            _networkOsdSamples.Dequeue();

        var shown = stats;
        ApplyOsdReadouts(ref shown);
        uint shownRtt = _osdReadoutsHeld ? shown.RttMs : rtt;
        NetworkOsdLatency.Text = shownRtt > 0 ? string.Format(CultureInfo.CurrentCulture, "{0} ms", shownRtt) : "—";
        NetworkOsdBitrate.Text = LocalizationService.Format("Session_NetworkOsdBitrateFmt", Math.Max(0, shown.BitrateMbps));
        NetworkOsdLoss.Text = LocalizationService.Format("Session_NetworkOsdLossFmt", shown.PacketLossPercent);
        if (NetworkOsdBorder.Visibility != Visibility.Visible) LayoutNetworkOsd();
        DrawNetworkOsdTrend();
    }

    private void DrawNetworkOsdGrid()
    {
        var grid = new PathGeometry();
        double width = NetworkOsdPlot.ActualWidth;
        double height = NetworkOsdPlot.ActualHeight;
        for (int i = 1; i < 5; ++i)
        {
            double x = width * i / 5;
            var figure = new PathFigure { IsFilled = false, StartPoint = new Point(x, 0) };
            figure.Segments.Add(new LineSegment { Point = new Point(x, height) });
            grid.Figures.Add(figure);
        }
        for (int i = 1; i < 4; ++i)
        {
            double y = height * i / 4;
            var figure = new PathFigure { IsFilled = false, StartPoint = new Point(0, y) };
            figure.Segments.Add(new LineSegment { Point = new Point(width, y) });
            grid.Figures.Add(figure);
        }
        NetworkOsdGridLines.Data = grid;
    }

    private void DrawNetworkOsdTrend()
    {
        double width = NetworkOsdPlot.ActualWidth;
        double height = NetworkOsdPlot.ActualHeight;
        if (width < 2 || height < 2 || _networkOsdSamples.Count == 0) return;

        var line = new PathGeometry();
        var area = new PathGeometry();
        long end = _networkOsdSamples.Last().Time;
        double maximum = Math.Max(20, _networkOsdSamples.Max(sample => sample.Rtt) * 1.15);
        var points = new List<Point>(_networkOsdSamples.Count);
        int previousRoute = 0;
        foreach (var sample in _networkOsdSamples)
        {
            if (sample.Rtt == 0 || sample.Route != previousRoute)
            {
                AddNetworkOsdRun(line, area, points, width, height);
                points.Clear();
            }
            previousRoute = sample.Route;
            if (sample.Rtt == 0) continue;

            double x = width * (1.0 - (end - sample.Time) / (double)NetworkOsdHistoryMs);
            double y = height - 1 - (height - 2) * sample.Rtt / maximum;
            points.Add(new Point(x, y));
        }
        AddNetworkOsdRun(line, area, points, width, height);
        NetworkOsdLine.Data = line;
        NetworkOsdArea.Data = area;
    }

    private static void AddNetworkOsdRun(
        PathGeometry line, PathGeometry area, List<Point> points, double width, double height)
    {
        if (points.Count == 0) return;
        var first = points[0];
        if (points.Count == 1)
        {
            var marker = new PathFigure { IsFilled = false, StartPoint = new Point(Math.Max(0, first.X - 1), first.Y) };
            marker.Segments.Add(new LineSegment { Point = new Point(Math.Min(width, first.X + 1), first.Y) });
            line.Figures.Add(marker);
            return;
        }

        var trace = new PathFigure { IsFilled = false, StartPoint = first };
        var fill = new PathFigure { IsClosed = true, StartPoint = new Point(first.X, height) };
        fill.Segments.Add(new LineSegment { Point = first });
        for (int i = 1; i < points.Count; ++i)
        {
            var start = points[i - 1];
            var end = points[i];
            double step = (end.X - start.X) / 3;
            double low = Math.Min(start.Y, end.Y);
            double high = Math.Max(start.Y, end.Y);
            double before = points[Math.Max(0, i - 2)].Y;
            double after = points[Math.Min(points.Count - 1, i + 1)].Y;
            var firstControl = new Point(start.X + step, Math.Clamp(start.Y + (end.Y - before) / 6, low, high));
            var secondControl = new Point(end.X - step, Math.Clamp(end.Y - (after - start.Y) / 6, low, high));
            trace.Segments.Add(new BezierSegment { Point1 = firstControl, Point2 = secondControl, Point3 = end });
            fill.Segments.Add(new BezierSegment { Point1 = firstControl, Point2 = secondControl, Point3 = end });
        }
        fill.Segments.Add(new LineSegment { Point = new Point(points[^1].X, height) });
        line.Figures.Add(trace);
        area.Figures.Add(fill);
    }
}
