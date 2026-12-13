using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Principal;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Osmium.Core.Services;

internal static class ReceivedFileFolders
{
    private const int MergeDelayMs = 500;
    private static readonly Dictionary<string, Folder> Pending = new(StringComparer.OrdinalIgnoreCase);
    private static bool _running;

    private sealed class Folder(string directory)
    {
        public string Directory { get; } = directory;
        public int Active;
        public bool Saved;
        public long ReadyAt;
    }

    internal sealed class Receipt(string directory) : IDisposable
    {
        private bool _finished;

        public void Dispose() => Finish(false);

        public void Finish(bool saved)
        {
            lock (Pending)
            {
                if (_finished) return;
                _finished = true;
                var folder = Pending[directory];
                folder.Saved |= saved;
                if (--folder.Active != 0) return;
                if (!folder.Saved)
                {
                    Pending.Remove(directory);
                    return;
                }
                folder.ReadyAt = Environment.TickCount64 + MergeDelayMs;
                if (_running) return;
                try
                {
                    var thread = new Thread(Run) { IsBackground = true, Name = "Osmium received folders" };
                    thread.SetApartmentState(ApartmentState.STA);
                    thread.Start();
                    _running = true;
                }
                catch (Exception ex)
                {
                    Pending.Remove(directory);
                    Trace.TraceWarning("Cannot start folder activation: {0}", ex.GetType().Name);
                }
            }
        }
    }

    public static Receipt Begin(string directory)
    {
        directory = Path.TrimEndingDirectorySeparator(Path.GetFullPath(directory));
        lock (Pending)
        {
            if (!Pending.TryGetValue(directory, out var folder))
                Pending.Add(directory, folder = new Folder(directory));
            folder.Active++;
            return new Receipt(directory);
        }
    }

    public static void Reveal(string directory) => Begin(directory).Finish(true);

    private static void Run()
    {
        while (true)
        {
            string directory;
            lock (Pending)
            {
                var next = Pending.Values.Where(folder => folder.Active == 0).MinBy(folder => folder.ReadyAt);
                if (next == null)
                {
                    _running = false;
                    return;
                }
                long delay = next.ReadyAt - Environment.TickCount64;
                if (delay > 0)
                {
                    Monitor.Wait(Pending, (int)delay);
                    continue;
                }
                directory = next.Directory;
                Pending.Remove(directory);
            }
            try
            {
                using var identity = WindowsIdentity.GetCurrent();
                if (Environment.UserInteractive && !identity.IsSystem && Directory.Exists(directory))
                    Show(directory);
            }
            catch (Exception ex)
            {
                Trace.TraceWarning("Cannot show received folder: {0}", ex.GetType().Name);
            }
        }
    }

    private static void Show(string directory)
    {
        HWND window = FindExplorer(directory);
        if (!window.IsNull && PInvoke.IsWindow(window))
        {
            if (PInvoke.IsIconic(window))
                PInvoke.ShowWindowAsync(window, SHOW_WINDOW_CMD.SW_RESTORE);
            else if (!PInvoke.IsWindowVisible(window))
                PInvoke.ShowWindowAsync(window, SHOW_WINDOW_CMD.SW_SHOW);
            if (PInvoke.GetForegroundWindow() != window)
                PInvoke.SetForegroundWindow(window);
            return;
        }

        string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        if (string.IsNullOrEmpty(windows)) return;
        string explorer = Path.Combine(windows, "explorer.exe");
        using var process = Process.Start(new ProcessStartInfo(explorer)
        {
            UseShellExecute = false,
            ArgumentList = { directory }
        });
    }

    private static HWND FindExplorer(string directory)
    {
        object? collection = null;
        try
        {
            var type = Type.GetTypeFromCLSID(new Guid("9BA05972-F6A8-11CF-A442-00A0C90A8F39"), throwOnError: true)!;
            collection = Activator.CreateInstance(type)!;
            dynamic windows = collection;
            HWND match = default;
            for (int i = (int)windows.Count - 1; i >= 0; i--)
            {
                object? browser = null, document = null, folder = null, item = null;
                try
                {
                    browser = windows.Item(i);
                    if (browser == null) continue;
                    dynamic view = browser;
                    document = view.Document;
                    folder = ((dynamic)document).Folder;
                    item = ((dynamic)folder).Self;
                    string path = ((dynamic)item).Path;
                    if (!string.Equals(Path.TrimEndingDirectorySeparator(path), directory, StringComparison.OrdinalIgnoreCase))
                        continue;
                    object rawHandle = view.HWND;
                    var handle = (HWND)(rawHandle is nint value ? value : (nint)Convert.ToInt64(rawHandle));
                    if (!PInvoke.IsWindow(handle)) continue;
                    if (handle == PInvoke.GetForegroundWindow()) return handle;
                    if (match.IsNull || PInvoke.IsIconic(match)) match = handle;
                }
                catch (Exception ex)
                {
                    Trace.TraceInformation("Skipping shell window: {0}", ex.GetType().Name);
                }
                finally
                {
                    Release(item);
                    Release(folder);
                    Release(document);
                    Release(browser);
                }
            }
            return match;
        }
        catch (Exception ex)
        {
            Trace.TraceWarning("Cannot enumerate shell windows: {0}", ex.GetType().Name);
            return default;
        }
        finally
        {
            Release(collection);
        }
    }

    private static void Release(object? value)
    {
        if (value != null && Marshal.IsComObject(value)) Marshal.ReleaseComObject(value);
    }
}
