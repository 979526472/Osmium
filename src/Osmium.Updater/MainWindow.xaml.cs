using System.ComponentModel;
using System.Globalization;
using System.Windows;
using Osmium.Update;

namespace Osmium.Updater;

public partial class MainWindow : Window
{
    private readonly Func<IProgress<UpdateProgress>, CancellationToken, Task<int>> _run;
    private CancellationTokenSource? _operation;
    private bool _closing;
    private long _lastPaint;
    private UpdateStage? _lastStage;

    internal MainWindow(string? version, Func<IProgress<UpdateProgress>, CancellationToken, Task<int>> run, bool canSkip)
    {
        InitializeComponent();
        _run = run;
        Title = Brand.Text = UpdaterStrings.Get("FastUpdate_Title");
        Cancel.Content = UpdaterStrings.Get(canSkip ? "FastUpdate_Skip" : "FastUpdate_Cancel");
        Retry.Content = UpdaterStrings.Get("FastUpdate_Retry");
        VersionLabel.Text = version == null ? "" : UpdaterStrings.Format("FastUpdate_Version", version);
        Stage.Text = UpdaterStrings.Get("FastUpdate_Starting");
        Loaded += (_, _) => Run();
    }

    private async void Run()
    {
        if (_operation != null) return;
        using var operation = new CancellationTokenSource();
        _operation = operation;
        Retry.Visibility = Visibility.Collapsed;
        Cancel.IsEnabled = true;
        Stage.Text = UpdaterStrings.Get("FastUpdate_Starting");
        Progress.IsIndeterminate = true;
        try
        {
            int exit = await _run(new System.Progress<UpdateProgress>(ShowProgress), operation.Token);
            if (exit == 2) { ShowFailure(); return; }
            Finish(exit);
        }
        catch (OperationCanceledException) when (operation.IsCancellationRequested) { Finish(1); }
        catch (Exception error)
        {
            UpdaterDiagnostics.Record(_lastStage?.ToString() ?? "Preparing", error);
            ShowFailure(error is ServiceRestartException ? UpdaterStrings.Get("FastUpdate_ServiceRestartFailed") : null);
        }
        finally { _operation = null; }
    }

    private void ShowFailure(string? message = null)
    {
        Progress.IsIndeterminate = false;
        Stage.Text = message ?? UpdaterStrings.Format("FastUpdate_Failed", "UP-001");
        Retry.Visibility = Visibility.Visible;
        Cancel.IsEnabled = true;
    }

    private void ShowProgress(UpdateProgress update)
    {
        if (_operation is not { IsCancellationRequested: false }) return;
        var now = Environment.TickCount64;
        if (_lastStage == update.Stage && update.Current < update.Total && now - _lastPaint < 100) return;
        _lastPaint = now;
        _lastStage = update.Stage;
        Stage.Text = UpdaterStrings.Get("FastUpdate_" + update.Stage);
        Progress.IsIndeterminate = update.Total <= 0;
        if (Progress.IsIndeterminate) { Percentage.Text = ""; return; }
        Progress.Value = Math.Clamp(100.0 * update.Current / update.Total, 0, 100);
        Percentage.Text = (Progress.Value / 100).ToString("P0", CultureInfo.CurrentCulture);
    }

    private void Finish(int code)
    {
        _closing = true;
        System.Windows.Application.Current.Shutdown(code);
    }

    private void CancelClicked(object sender, RoutedEventArgs e) => CancelUpdate();

    private void RetryClicked(object sender, RoutedEventArgs e) => Run();

    private void CancelUpdate()
    {
        if (_operation == null) { Finish(1); return; }
        Cancel.IsEnabled = false;
        Stage.Text = UpdaterStrings.Get("FastUpdate_Cancelling");
        _operation.Cancel();
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (!_closing)
        {
            e.Cancel = true;
            CancelUpdate();
        }
        base.OnClosing(e);
    }
}
