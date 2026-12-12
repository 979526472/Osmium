using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Network;

namespace Osmium.App.Views;

public sealed partial class FileTransferPage
{
    private void Parallelism_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (_pageLifetime == null || Parallelism.SelectedItem is not int value) return;
        _queue?.SetParallelism(value);
        var settings = App.Engine.SettingsService.Settings;
        if (settings.ParallelFileTransfers == value) return;
        settings.ParallelFileTransfers = value;
        App.Engine.SettingsService.SaveSettings();
    }

    private void CancelAll_Click(object sender, RoutedEventArgs e) { _queue?.Cancel(); RefreshQueue(); }
    private void ClearFinished_Click(object sender, RoutedEventArgs e) { _queue?.ClearFinished(); RefreshQueue(); }

    private void CancelJob_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: long id }) _queue?.Cancel(id);
        RefreshQueue();
    }

    private void RefreshQueue()
    {
        var items = _queue?.Snapshot() ?? [];
        var ids = items.Select(job => job.Id).ToHashSet();
        foreach (var expired in _jobRows.Keys.Where(id => !ids.Contains(id)).ToArray())
        {
            _rows.Remove(_jobRows[expired]);
            _jobRows.Remove(expired);
        }
        foreach (var job in items)
        {
            _jobRows.TryGetValue(job.Id, out var row);
            // Defer each pane independently, even if the user clears the finished jobs.
            if (job.State == FileJobState.Completed && row?.Completed != true)
            {
                if (job.Upload) _refreshRemotePending = true;
                else _refreshLocalPending = true;
            }
            if (row != null)
                row.Update(job);
            else
            {
                _jobRows[job.Id] = row = new FileTransferJobRow(job);
                _rows.Add(row);
            }
        }

        var batch = items.Length == 0 ? [] : items.Where(job => job.Batch == items[^1].Batch).ToArray();
        int done = batch.Count(job => job.State == FileJobState.Completed);
        int failed = batch.Count(job => job.State == FileJobState.Failed);
        int cancelled = batch.Count(job => job.State == FileJobState.Cancelled);
        bool active = batch.Any(job => job.Active);
        decimal total = batch.Sum(job => (decimal)job.Size);
        decimal sent = batch.Sum(job => (decimal)job.Bytes);
        double percentage = Percentage(sent, total, batch.Length > 0 && done == batch.Length);
        string counts = LocalizationService.Format("FileTransfer_CompletedCountFmt", done, batch.Length);
        if (failed > 0) counts += LocalizationService.Format("FileTransfer_FailedCountSuffixFmt", failed);
        if (cancelled > 0) counts += LocalizationService.Format("FileTransfer_CancelledCountSuffixFmt", cancelled);
        var remaining = batch.Where(job => job.Active).Sum(job => (double)Math.Max(0, job.Size - job.Bytes));
        TotalProgress.Value = percentage;
        TotalPercent.Text = $"{percentage:0.00}%";
        TotalStats.Text = $"{counts}  ·  {SpeedAndTime(batch.Sum(job => job.Speed), remaining)}";
        bool hasJobs = items.Length > 0;
        QueueRow.Height = hasJobs ? new GridLength(0.85, GridUnitType.Star) : GridLength.Auto;
        QueueRow.MinHeight = hasJobs ? 132 : 0;
        BatchSummary.Visibility = hasJobs ? Visibility.Visible : Visibility.Collapsed;
        EmptyQueue.Visibility = hasJobs ? Visibility.Collapsed : Visibility.Visible;
        FileJobs.Visibility = hasJobs ? Visibility.Visible : Visibility.Collapsed;
        CancelAll.IsEnabled = active;
        ClearFinished.IsEnabled = !active && items.Any(job => !job.Active);

        if (active || !CanUseWorkspace || _pageLifetime == null) return;
        if (_refreshLocalPending && LocalPathConfirmed && LocalFiles.SelectedItems.Count == 0)
            _ = ReadLocalAsync(_localPath);
        if (_refreshRemotePending && RemotePathConfirmed && RemoteFiles.SelectedItems.Count == 0)
            _ = ReadRemoteAsync(_remote?.Path ?? "", 0);
    }

    internal static double Percentage(decimal bytes, decimal total, bool complete) =>
        complete ? 100 : total <= 0 ? 0 : Math.Clamp((double)(100 * bytes / total), 0, 99.99);

    internal static string SpeedAndTime(double speed, double remaining)
    {
        var eta = remaining > 0 && speed >= 1
            ? TimeSpan.FromSeconds(Math.Min(remaining / speed, TimeSpan.FromDays(365).TotalSeconds)) : (TimeSpan?)null;
        string time = eta is not { } duration ? "—"
            : duration.TotalDays >= 1 ? LocalizationService.Format("FileTransfer_DurationDaysFmt", Math.Ceiling(duration.TotalDays))
            : duration.TotalHours >= 1 ? duration.ToString(@"hh\:mm\:ss")
            : duration.ToString(@"mm\:ss");
        return LocalizationService.Format("FileTransfer_SpeedAndEtaFmt", speed / 1_000_000, time);
    }

    internal static string DisplaySize(long size) => size >= 1_000_000_000_000 ? $"{size / 1e12:0.00} TB"
        : size >= 1_000_000_000 ? $"{size / 1e9:0.00} GB"
        : size >= 1_000_000 ? $"{size / 1e6:0.00} MB"
        : size >= 1000 ? $"{size / 1000.0:0.00} KB" : $"{size} B";

    internal static string Status(FileJobSnapshot job) => job.State switch
    {
        FileJobState.Queued => LocalizationService.GetString("FileTransfer_Queued"),
        FileJobState.Transferring when job.Bytes == job.Size => LocalizationService.GetString("FileTransfer_WaitingForSave"),
        FileJobState.Transferring => LocalizationService.GetString("FileTransfer_Transferring"),
        FileJobState.Completed => LocalizationService.GetString("FileTransfer_Saved"),
        FileJobState.Cancelled => LocalizationService.GetString("FileTransfer_Cancelled"),
        _ => ErrorText(job.Error)
    };

    private static string ErrorText(string? code) => code switch
    {
        "direct" => LocalizationService.GetString("FileTransfer_DirectDisconnected"),
        "unsupported" => LocalizationService.GetString("FileTransfer_UpdateRemote"),
        "denied" => LocalizationService.GetString("FileTransfer_TransferDenied"),
        "target" => LocalizationService.GetString("FileTransfer_DestinationUnavailable"),
        "volume" => LocalizationService.GetString("FileTransfer_UnsupportedVolume"),
        "directoryChanged" => LocalizationService.GetString("FileTransfer_DirectoryChanged"),
        "limit" => LocalizationService.GetString("FileTransfer_DirectoryLimited"),
        "invalidName" => LocalizationService.GetString("FileTransfer_InvalidName"),
        "unsupportedItem" => LocalizationService.GetString("FileTransfer_UnsupportedItem"),
        "emptyFolder" => LocalizationService.GetString("FileTransfer_EmptyFolderSkipped"),
        "source" or "changed" => LocalizationService.GetString("FileTransfer_SourceUnavailable"),
        "size" => LocalizationService.GetString("FileTransfer_SizeRejected"),
        "busy" => LocalizationService.GetString("FileTransfer_RemoteQueueFull"),
        "timeout" => LocalizationService.GetString("FileTransfer_RemoteTimeout"),
        _ => LocalizationService.GetString("FileTransfer_TransferFailed")
    };
}

public sealed record FileTransferEntryRow(WorkspaceEntry Entry)
{
    public string Glyph => Entry.Directory ? "\uE8B7" : "\uE8A5";
    public string Name => Entry.Name;
    public string Size => Entry.Directory ? "—" : FileTransferPage.DisplaySize(Entry.Size);
    public string Modified => DateTimeOffset.FromUnixTimeMilliseconds(Entry.Modified).ToLocalTime().ToString("g");
}

public sealed class FileTransferJobRow : INotifyPropertyChanged
{
    public long Id => Current.Id;
    internal bool Completed => Current.State == FileJobState.Completed;
    private FileJobSnapshot Current { get; set; }

    internal FileTransferJobRow(FileJobSnapshot job) => Current = job;
    public string Title => (Current.Upload ? "↑ " : "↓ ") + Current.Name;
    public string Paths => Current.Destination.Length == 0 ? Current.Source : $"{Current.Source}  →  {Current.Destination}";
    public double Percent => FileTransferPage.Percentage(Current.Bytes, Current.Size, Current.State == FileJobState.Completed);
    public string PercentText => $"{Percent:0.00}%";
    public string CancelLabel => LocalizationService.GetString("Dialog_Cancel");
    public Visibility CancelVisibility => Current.Active ? Visibility.Visible : Visibility.Collapsed;
    public string Metrics => Current.Destination.Length == 0 ? FileTransferPage.Status(Current) :
        $"{FileTransferPage.Status(Current)}  ·  " +
        $"{FileTransferPage.DisplaySize(Current.Bytes)} / {FileTransferPage.DisplaySize(Current.Size)}  ·  {FileTransferPage.SpeedAndTime(Current.Speed, Current.Size - Current.Bytes)}";

    public event PropertyChangedEventHandler? PropertyChanged;

    internal void Update(FileJobSnapshot next)
    {
        if (next == Current) return;
        Current = next;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Paths)));
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Percent)));
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(PercentText)));
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Metrics)));
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(CancelVisibility)));
    }
}
