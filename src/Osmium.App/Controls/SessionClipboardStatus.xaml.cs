using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Osmium.Core.Network;
using Osmium.Core.Services;
using static Osmium.App.Services.LocalizationService;

namespace Osmium.App.Controls;

public sealed partial class SessionClipboardStatus : UserControl
{
    private readonly Dictionary<(bool Outgoing, uint Id), ClipboardUpdate.File> _active = [];
    private readonly Dictionary<string, TreeViewNode> _nodes = new(StringComparer.OrdinalIgnoreCase);
    private readonly ToolTip _hint = new();
    private ClipboardUpdate.File? _file;
    private ClipboardUpdate? _content;
    private (bool Outgoing, uint Id)? _shownFiles;
    private bool _detailsOpen;
    private bool _indicatorEnabled = true;
    private bool _syncEnabled = true;
    private bool? _hostAllows;
    private bool _lastUpdateWasFile;

    internal void SetIndicatorEnabled(bool enabled)
    {
        _indicatorEnabled = enabled;
        if (!enabled) StatusButton.Flyout?.Hide();
        Render();
    }

    internal void SetSyncEnabled(bool enabled, bool? hostAllows = null)
    {
        if (enabled == _syncEnabled && hostAllows == _hostAllows) return;
        _syncEnabled = enabled;
        _hostAllows = hostAllows;
        Reset();
    }

    internal bool IsHost { get; set; }

    public SessionClipboardStatus()
    {
        InitializeComponent();
        ToolTipService.SetToolTip(StatusButton, _hint);
        Render();
    }

    internal void Apply(ClipboardUpdate update)
    {
        if (!_syncEnabled || _hostAllows == false) return;
        if (update is ClipboardUpdate.File file)
        {
            var key = (file.Outgoing, file.PasteId);
            if (file is { State: ClipboardFileState.Downloading, PasteId: not 0 })
                _active[key] = file;
            else
                _active.Remove(key);

            if (file.State is ClipboardFileState.Unavailable or ClipboardFileState.Released)
            {
                if (_file is { } current && current.Outgoing == file.Outgoing &&
                    (file.PasteId != 0 ? current.PasteId == file.PasteId :
                        current.State == ClipboardFileState.Available && current.Name == file.Name))
                    _file = null;
            }
            else if (file.PasteId != 0 || _file?.State != ClipboardFileState.Downloading)
            {
                _file = file;
                _lastUpdateWasFile = true;
            }
        }
        else
        {
            _content = update is ClipboardUpdate.Content { State: ClipboardContentState.Cancelled }
                ? null : update;
            _lastUpdateWasFile = false;
        }
        Render();
    }

    internal void Reset()
    {
        _file = null;
        _content = null;
        _active.Clear();
        _lastUpdateWasFile = false;
        Render();
    }

    internal void Render()
    {
        var selected = _file is { } latest && _active.TryGetValue((latest.Outgoing, latest.PasteId), out var active)
            ? active : _active.Values.FirstOrDefault() ?? _file;
        bool running = selected?.State == ClipboardFileState.Downloading;
        Heading.Text = GetString("Session_ClipboardIndicator");
        ClipboardIcon.Visibility = running ? Visibility.Collapsed : Visibility.Visible;
        Progress.Visibility = running ? Visibility.Visible : Visibility.Collapsed;
        Progress.IsActive = running;
        Progress.Value = running && selected!.Total > 0 ? selected.Bytes * 100d / selected.Total : 0;
        Progress.IsIndeterminate = running && selected!.Total == 0;
        string content = ContentLabel();
        string detail = selected != null ? FileLabel(selected) : content;
        string status = selected != null && (running || _lastUpdateWasFile)
            ? selected.State switch
            {
                ClipboardFileState.Downloading when selected.Total > 0 => SizePair(selected.Bytes, selected.Total),
                ClipboardFileState.Available => FileAvailabilityLabel(selected),
                _ => detail
            }
            : content;
        StatusText.Text = status;
        AutomationProperties.SetName(StatusButton, status);
        _hint.Content = status;
        DetailText.Text = detail;
        ContentText.Visibility = selected != null && _content != null ? Visibility.Visible : Visibility.Collapsed;
        ContentText.Text = content;
        if (_detailsOpen) RenderFiles(selected, running);
        Visibility = !_indicatorEnabled || (IsHost && selected == null && _content == null)
            ? Visibility.Collapsed : Visibility.Visible;
    }

    private void RenderFiles(ClipboardUpdate.File? file, bool running)
    {
        var key = file is { Items.Count: > 0 } ? (file.Outgoing, file.PasteId) : ((bool, uint)?)null;
        if (_shownFiles != key)
        {
            _shownFiles = key;
            _nodes.Clear();
            FileTree.RootNodes.Clear();
            if (key != null)
            {
                foreach (var item in file!.Items!.OrderBy(item => item.Path, StringComparer.OrdinalIgnoreCase))
                {
                    string path = item.Path;
                    int slash = path.LastIndexOf('/');
                    var node = new TreeViewNode();
                    _nodes.Add(path, node);
                    if (slash >= 0 && _nodes.TryGetValue(path[..slash], out var parent))
                        parent.Children.Add(node);
                    else
                        FileTree.RootNodes.Add(node);
                }
            }
        }
        if (key != null)
        {
            foreach (var item in file!.Items!)
            {
                string name = item.Path[(item.Path.LastIndexOf('/') + 1)..];
                string text = item.IsDirectory ? name
                    : running ? $"{name}   {SizePair(item.Bytes, item.Total)}"
                    : file.State is ClipboardFileState.Completed or ClipboardFileState.Transferred ? $"{name}   ✓" : name;
                if (!Equals(_nodes[item.Path].Content, text)) _nodes[item.Path].Content = text;
            }
        }
        FileTree.Visibility = key == null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void DetailsOpened(object sender, object args)
    {
        _detailsOpen = true;
        Render();
    }

    private void DetailsClosed(object sender, object args) => _detailsOpen = false;

    private string ContentLabel() => _content switch
    {
        null when _syncEnabled && !IsHost && _hostAllows == null => GetString("Session_ClipboardPending"),
        null when _syncEnabled && _hostAllows == false => GetString("Session_ClipboardHostDenied"),
        null => GetString(_syncEnabled ? "Session_ClipboardEnabled" : "Session_ClipboardDisabled"),
        ClipboardUpdate.TooLarge => GetString("Session_ClipboardTooLarge"),
        ClipboardUpdate.Content { State: ClipboardContentState.Completed } content =>
            Format(content.Outgoing ? "Session_ClipboardSyncedTo" : "Session_ClipboardSyncedFrom", Peer),
        ClipboardUpdate.Content { State: ClipboardContentState.Downloading } content =>
            WithDirection(GetString("Session_ClipboardSyncing"), content.Outgoing),
        _ => GetString("Session_ClipboardSyncFailed"),
    };

    private static string FileAvailabilityLabel(ClipboardUpdate.File file) =>
        GetString(file.Outgoing ? "Session_ClipboardFileAwaitingPaste" : "Session_ClipboardFileReady");

    private string FileLabel(ClipboardUpdate.File file) => file.State switch
    {
        ClipboardFileState.Available => Format("Session_ClipboardStatusFmt", FileAvailabilityLabel(file), file.Name),
        ClipboardFileState.Downloading => WithDirection(GetString("Session_ClipboardFileSyncing"), file.Outgoing),
        ClipboardFileState.Completed or ClipboardFileState.Transferred => GetString("Session_ClipboardFileDone"),
        ClipboardFileState.Cancelled => GetString("Session_ClipboardFileCancelled"),
        _ => GetString("Session_ClipboardFileSyncFailed"),
    };

    private static string SizePair(long bytes, long total)
    {
        string[] units = ["B", "kB", "MB", "GB", "TB", "PB", "EB"];
        int unit = 0;
        double scale = 1;
        while (unit < units.Length - 1 && total / scale >= 1000)
        {
            scale *= 1000;
            unit++;
        }
        string precision = unit == 0 ? "0" : "0.00";
        return $"{(bytes / scale).ToString(precision)} / {(total / scale).ToString(precision)} {units[unit]}";
    }

    private string Peer => GetString(IsHost ? "Session_ClipboardController" : "Session_ClipboardHost");

    private string WithDirection(string label, bool outgoing) => Format("Session_ClipboardStatusFmt", label,
        Format(outgoing ? "Session_ClipboardSending" : "Session_ClipboardReceiving", Peer));
}
