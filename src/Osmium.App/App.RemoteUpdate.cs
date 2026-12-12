using Osmium.App.Services;
using Osmium.Core.Network;
using Osmium.Core.Services;

namespace Osmium.App;

public partial class App
{
    private bool _remoteUpdateInProgress;

    private void QueueRemoteUpdate(RemoteUpdateRequest request)
    {
        var window = MainWindowInstance;
        if (window == null || !window.DispatcherQueue.TryEnqueue(() => _ = RunRemoteUpdateAsync(window, request)))
        {
            _ = request.RespondAsync(RemoteUpdateStatus.Unavailable);
        }
    }

    private async Task RunRemoteUpdateAsync(MainWindow window, RemoteUpdateRequest request)
    {
        var account = Engine.AccountService;
        RemoteUpdateStatus? GetBlockedStatus(bool handoff = false)
        {
            if (!request.IsCurrent() || _updateLifetime.IsCancellationRequested || !account.IsLoggedIn ||
                account.IsLocked || account.CurrentUserId != request.UserId) return RemoteUpdateStatus.Unavailable;
            if (IsRemoteControlInProgress || Engine.Coordinator.HasActiveHostPipeline ||
                ServiceAutoStartHelper.IsServiceHostStreaming() || RestartRequested || Volatile.Read(ref _executingRestart) != 0 ||
                !Engine.Coordinator.TryPrepareForRemoteUpdate(handoff))
            {
                return RemoteUpdateStatus.Busy;
            }
            return null;
        }

        if (_remoteUpdateInProgress)
        {
            await request.RespondAsync(RemoteUpdateStatus.Busy);
            return;
        }

        _remoteUpdateInProgress = true;
        var status = RemoteUpdateStatus.Failed;
        try
        {
            if (GetBlockedStatus() is { } blocked) status = blocked;
            else
            {
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(_updateLifetime.Token);
                deadline.CancelAfter(TimeSpan.FromSeconds(8));
                status = await StartupWindowsUpdate.TryStartRemoteUpdateAsync(account.GetServiceBaseUri(),
                    GetBlockedStatus, Program.LaunchedAtStartup, deadline.Token);
            }
        }
        catch (NotSupportedException)
        {
            status = RemoteUpdateStatus.Unavailable;
        }
        catch (Exception ex)
        {
            Engine.Logging.Warn($"Remote Windows update could not start ({ex.GetType().Name}).");
        }

        try
        {
            await request.RespondAsync(status);
        }
        finally
        {
            if (status == RemoteUpdateStatus.Started) window.ForceExit();
            else
            {
                Engine.Coordinator.CancelUpdateHandoff();
                _remoteUpdateInProgress = false;
            }
        }
    }
}
