using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using Osmium.Core.Network;
using Osmium.Update;
using Windows.Win32;
using Windows.Win32.Foundation;

namespace Osmium.App.Services;

internal static partial class StartupWindowsUpdate
{
    private static async Task<RemoteUpdateStatus> StartUpdaterAsync(string action, bool atStartup,
        CancellationToken token, Func<RemoteUpdateStatus?>? getBlockedStatus = null)
    {
        ReleaseIndex.RequirePlainPath(Updater);
        var info = new ProcessStartInfo(Updater)
        {
            UseShellExecute = false,
            WorkingDirectory = Path.GetDirectoryName(Updater)!
        };
        using var current = Process.GetCurrentProcess();
        info.ArgumentList.Add(action);
        info.ArgumentList.Add(current.Id.ToString(CultureInfo.InvariantCulture));
        info.ArgumentList.Add(current.StartTime.ToUniversalTime().Ticks.ToString(CultureInfo.InvariantCulture));
        if (atStartup) info.ArgumentList.Add("--startup");

        using var child = Process.Start(info) ?? throw new IOException();
        bool accepted = false;
        try
        {
            var elapsed = Stopwatch.StartNew();
            while (elapsed.Elapsed < TimeSpan.FromSeconds(4))
            {
                token.ThrowIfCancellationRequested();
                child.Refresh();
                if (child.HasExited) throw new IOException("Updater exited before initialization.", child.ExitCode);
                if (IsUpdaterWindow(child.MainWindowHandle) && child.WaitForInputIdle(0))
                {
                    if (getBlockedStatus?.Invoke() is { } blocked) return blocked;
                    if (child.HasExited) throw new IOException("Updater exited before handoff.", child.ExitCode);
                    accepted = true;
                    return RemoteUpdateStatus.Started;
                }
                await Task.Delay(50, token).ConfigureAwait(getBlockedStatus != null);
            }
            throw new TimeoutException();
        }
        finally
        {
            if (!accepted)
            {
                try { if (!child.HasExited) child.Kill(); }
                catch (InvalidOperationException) { }
                catch (Win32Exception) { }
            }
        }
    }

    private static unsafe bool IsUpdaterWindow(nint window)
    {
        if (window == 0) return false;
        const int capacity = 256;
        char* buffer = stackalloc char[capacity];
        int length = PInvoke.GetClassNameW((HWND)window, new PWSTR(buffer), capacity);
        return new ReadOnlySpan<char>(buffer, length).StartsWith("HwndWrapper[", StringComparison.Ordinal);
    }
}
