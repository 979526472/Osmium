using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed partial class P2PCoordinator
{
    private string? _sessionVirtualDisplayAccountId;

    private void EnableSessionVirtualDisplayLocked(IntPtr hostHandle, IncomingConnectEventArgs args,
        HostDisplayBehavior behavior, bool encrypted, bool inputAllowed)
    {
        string? controllerUserId = args.ControllerUserId;
        if (!encrypted || !inputAllowed || args.FileTransferOnly || args.ExtendedDisplay ||
            behavior == HostDisplayBehavior.Only || !WindowsCompatibility.SupportsVirtualDisplay ||
            !_account.IsLoggedIn || !_signaling.IsAccountAuthenticated || string.IsNullOrWhiteSpace(controllerUserId) ||
            !string.Equals(controllerUserId, _account.CurrentUserId, StringComparison.Ordinal))
            return;

        const int sessionScreen = 1;
        const int superScreen = 2;
        int permission = sessionScreen;
        if (args.SameAccountVerified && !string.IsNullOrWhiteSpace(args.SameAccountAuthSecret) &&
            behavior is HostDisplayBehavior.Unchanged or HostDisplayBehavior.Mirrored)
            permission |= superScreen;

        try
        {
            NativeMethods.Osmium_HostSetSessionVirtualDisplayPermission(hostHandle, permission);
            _sessionVirtualDisplayAccountId = controllerUserId;
        }
        catch (EntryPointNotFoundException)
        {
            _log.Warn("Session virtual display is unavailable in the installed native engine");
        }
    }

    private void RevokeSessionVirtualDisplayOnAccountChange()
    {
        _hostNativeHandleLock.EnterReadLock();
        try
        {
            IntPtr handle;
            lock (_hostLock)
            {
                if (_sessionVirtualDisplayAccountId == null ||
                    (_account.IsLoggedIn && string.Equals(_sessionVirtualDisplayAccountId,
                        _account.CurrentUserId, StringComparison.Ordinal)))
                    return;

                _sessionVirtualDisplayAccountId = null;
                handle = _activeHostHandle;
            }
            if (handle != IntPtr.Zero)
                NativeMethods.Osmium_HostSetSessionVirtualDisplayPermission(handle, 0);
        }
        finally
        {
            _hostNativeHandleLock.ExitReadLock();
        }
    }
}
