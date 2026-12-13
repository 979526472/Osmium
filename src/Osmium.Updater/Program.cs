using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Windows;
using Osmium.Update;

namespace Osmium.Updater;

internal static class Program
{
    private static readonly string Root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..")));
    private static readonly string State = ReleaseIndex.StateDirectory(Root);
    private static readonly string Architecture = RuntimeInformation.ProcessArchitecture == System.Runtime.InteropServices.Architecture.Arm64 ? "arm64" : "x64";

    // One release per process. A retry after commit must only finish recovery and cleanup.
    private static bool _filesCommitted;

    [STAThread]
    private static int Main(string[] args)
    {
        bool startup = args.Contains("--startup", StringComparer.Ordinal);
        try
        {
            ReleaseIndex.RequirePlainPath(Root);
            if (args is ["--commit", var state]) return Commit(state);
            if (args is ["--recover"]) return RecoverOnly();
            if (args.Length == 0 || args is ["--launch"] or ["--launch", "--startup"]) return Launch(startup);
            if (args.Length is >= 3 and <= 4 && args[0] == "--launch" && int.TryParse(args[1], out int launcherPid) &&
                long.TryParse(args[2], out long launcherStarted)) return Launch(startup, launcherPid, launcherStarted);
            if (args.Length is >= 3 and <= 4 && args[0] == "--update" && int.TryParse(args[1], out int pid) &&
                long.TryParse(args[2], out long started)) return Update(pid, started, startup);
            return 2;
        }
        catch (Exception error)
        {
            UpdaterDiagnostics.Record("Startup", error);
            if (args is ["--update" or "--launch", _, _, ..] || Application.Current != null) return 2;
            try
            {
                MessageBox.Show(UpdaterStrings.Format("FastUpdate_Failed", $"0x{error.HResult:X8}"),
                    UpdaterStrings.Get("FastUpdate_Title"), MessageBoxButton.OK, MessageBoxImage.Error);
            }
            catch (Exception dialogError) { UpdaterDiagnostics.Record("StartupDialog", dialogError); }
            return 2;
        }
    }

    private static int Launch(bool startup, int parentPid = 0, long started = 0)
    {
        if (WindowsUpdateLocation.IsInstalling(Root)) return 1;
        if (!WindowsUpdateLocation.RequiresRecovery(Root))
        {
            StartOsmium(startup);
            return 0;
        }
        return Show(null, async (progress, token) =>
        {
            if (parentPid > 0) await WaitForParentAsync(parentPid, started, token);
            int result = UpdateTransaction.IsProtectedInstall(Root) && !UpdateTransaction.IsElevated ?
                await ElevatedAsync("--recover") : await RecoverAsync(progress, token);
            if (result == 0) StartOsmium(startup);
            return result;
        });
    }

    private static int Update(int pid, long started, bool startup)
    {
        var envelope = UpdateHandoff.ReadAsync(State, CancellationToken.None).GetAwaiter().GetResult()?.Envelope ?? throw new InvalidDataException();
        var release = ReleaseIndex.Verify(envelope, Architecture);
        string workspace = UpdateHandoff.PackageDirectory(State, release);
        int result = Show(release.Version, async (progress, token) =>
        {
            await WaitForParentAsync(pid, started, CancellationToken.None);
            token.ThrowIfCancellationRequested();
            ReleaseIndex.RequirePlainPath(UpdateHandoff.LockPath(State));
            using (var gate = new FileStream(UpdateHandoff.LockPath(State), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                if (WindowsUpdateLocation.RequiresRecovery(Root))
                {
                    int recovered = UpdateTransaction.IsProtectedInstall(Root) && !UpdateTransaction.IsElevated ?
                        await ElevatedAsync("--recover") : await RecoverAsync(progress, token);
                    if (recovered != 0) return recovered;
                }
                if (!_filesCommitted)
                {
                    await InstalledService.WaitForIdleAsync(progress, token);
                    using var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = Timeout.InfiniteTimeSpan };
                    var download = new UpdateDownloadClient(client);
                    await download.PrepareAsync(release, Root, workspace, progress, token);
                    if (UpdateTransaction.IsProtectedInstall(Root) && !UpdateTransaction.IsElevated)
                    {
                        token.ThrowIfCancellationRequested();
                        int applied = await ElevatedAsync("--commit", State);
                        if (applied != 0) return applied;
                        _filesCommitted = true;
                    }
                    else await ApplyAsync(workspace, envelope, progress, token);
                }
                File.Delete(UpdateHandoff.PendingPath(State));
                CleanCompletedPackage(workspace);
            }
            token.ThrowIfCancellationRequested();
            StartOsmium(startup);
            return 0;
        }, canSkip: true);
        if (result == 1 && !WindowsUpdateLocation.IsInstalling(Root) && !WindowsUpdateLocation.RequiresRecovery(Root))
            StartOsmium(startup, skipUpdate: true);
        return result;
    }

    private static int Commit(string state)
    {
        if (!UpdateTransaction.IsProtectedInstall(Root) || !UpdateTransaction.IsElevated) return 2;
        ReleaseIndex.RequirePlainPath(state);
        var envelope = UpdateHandoff.ReadAsync(state, CancellationToken.None).GetAwaiter().GetResult()?.Envelope ?? throw new InvalidDataException();
        var release = ReleaseIndex.Verify(envelope, Architecture);
        string workspace = UpdateHandoff.PackageDirectory(state, release);
        return Show(release.Version, async (progress, token) =>
        {
            if (_filesCommitted) return await RecoverAsync(progress, token);
            await ApplyAsync(workspace, envelope, progress, token);
            return 0;
        });
    }

    private static int RecoverOnly()
    {
        if (!UpdateTransaction.IsProtectedInstall(Root) || !UpdateTransaction.IsElevated) return 2;
        return Show(null, RecoverAsync);
    }

    private static async Task<int> RecoverAsync(IProgress<UpdateProgress> progress, CancellationToken token)
    {
        using var transaction = OpenInstallLock();
        using var service = InstalledService.Open(Root);
        try
        {
            if (service != null && UpdateTransaction.HasJournal(Root)) await service.StopAsync(progress, token);
            await Task.Run(() => UpdateTransaction.Recover(Root), token);
            // A service removed or moved since the interruption is no longer ours to start.
            if (service == null && !WindowsUpdateLocation.OwnsSystemService(Root))
            {
                string marker = WindowsUpdateLocation.ServiceRestartPath(Root);
                ReleaseIndex.RequirePlainPath(marker);
                File.Delete(marker);
            }
            return 0;
        }
        finally { if (service != null) await service.RestoreAsync(); }
    }

    private static async Task ApplyAsync(string workspace, UpdateEnvelope envelope, IProgress<UpdateProgress> progress, CancellationToken token)
    {
        using var transaction = OpenInstallLock();
        using var service = InstalledService.Open(Root);
        try
        {
            if (service != null) await service.StopAsync(progress, token);
            await Task.Run(() => UpdateTransaction.InstallAsync(Root, workspace, envelope, Architecture, progress, token), token);
            _filesCommitted = true;
        }
        finally { if (service != null) await service.RestoreAsync(); }
    }

    private static FileStream OpenInstallLock()
    {
        string path = WindowsUpdateLocation.InstallLock(Root);
        ReleaseIndex.RequirePlainPath(path);
        return new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    private static void CleanCompletedPackage(string workspace)
    {
        if (!string.Equals(Path.GetDirectoryName(workspace), Path.Combine(State, "packages"), StringComparison.OrdinalIgnoreCase) ||
            !ReleaseIndex.IsHash(Path.GetFileName(workspace))) return;
        try
        {
            ReleaseIndex.RequirePlainPath(workspace);
            Directory.Delete(workspace, recursive: true);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private static int Show(string? version, Func<IProgress<UpdateProgress>, CancellationToken, Task<int>> action,
        bool canSkip = false)
    {
        var app = new Application();
        return app.Run(new MainWindow(version, action, canSkip));
    }

    private static async Task<int> ElevatedAsync(params string[] args)
    {
        var window = Application.Current.MainWindow;
        window.Hide();
        try
        {
            var info = new ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = true, Verb = "runas" };
            foreach (string arg in args) info.ArgumentList.Add(arg);
            using var child = Process.Start(info) ?? throw new IOException();
            await child.WaitForExitAsync();
            return child.ExitCode;
        }
        catch (Win32Exception error) when (error.NativeErrorCode == 1223) { return 1; }
        finally { window.Show(); }
    }

    private static async Task WaitForParentAsync(int pid, long started, CancellationToken token)
    {
        try
        {
            using var parent = Process.GetProcessById(pid);
            if (parent.StartTime.ToUniversalTime().Ticks != started) return;
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(20));
            await parent.WaitForExitAsync(deadline.Token);
        }
        catch (ArgumentException) { }
        catch (InvalidOperationException) { }
    }

    private static void StartOsmium(bool startup, bool skipUpdate = false)
    {
        string executable = ReleaseIndex.FilePath(Root, "Osmium.exe");
        var info = new ProcessStartInfo(executable) { WorkingDirectory = Root, UseShellExecute = false };
        if (startup) info.ArgumentList.Add("--startup");
        if (skipUpdate) info.ArgumentList.Add("--skip-update");
        using var process = Process.Start(info) ?? throw new IOException();
    }
}
