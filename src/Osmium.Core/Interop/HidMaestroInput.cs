using System.Collections.Concurrent;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Threading.Channels;
using HIDMaestro;

namespace Osmium.Core.Interop;

public static class HidMaestroInput
{
    private enum Operation { Start = 0, Status = 1, Stop = 2, Key = 3, Button = 4, Move = 5, Wheel = 6 }
    private const int Detached = -2;
    private const int Failed = -1;
    private const int Preparing = 0;
    private const int Ready = 1;
    private readonly record struct Report(Operation Kind, int First, int Second);

    private static readonly ConcurrentDictionary<nint, Session> Sessions = new();
    private static readonly SemaphoreSlim Devices = new(1, 1);

    public static bool IsSupported => RuntimeInformation.OSArchitecture == Architecture.X64 &&
                                      RuntimeInformation.ProcessArchitecture == Architecture.X64;

    public static bool SupportsLocalSetup => IsSupported && HMContext.MachineBackend == HMBackend.Umdf2;

    public static bool CanRun
    {
        get
        {
            if (!IsSupported || !Environment.UserInteractive) return false;
            using var identity = WindowsIdentity.GetCurrent();
            return new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator);
        }
    }

    public static bool HasMatchingDrivers()
    {
        if (!IsSupported) return false;
        try
        {
            var store = Path.Combine(Environment.SystemDirectory, "DriverStore", "FileRepository");
            bool Matches(string name)
            {
                using var expected = typeof(HMContext).Assembly.GetManifestResourceStream("HIDMaestro.Native.x64." + name);
                if (expected == null) return false;
                var hash = SHA256.HashData(expected);
                foreach (var directory in Directory.EnumerateDirectories(store, name + "_*"))
                {
                    var path = Path.Combine(directory, name);
                    if (!File.Exists(path)) continue;
                    using var installed = File.OpenRead(path);
                    if (SHA256.HashData(installed).AsSpan().SequenceEqual(hash)) return true;
                }
                return false;
            }
            return Matches("hidmaestro.inf") && Matches("hidmaestro_xusb.inf");
        }
        catch (Exception ex)
        {
            System.Diagnostics.Trace.TraceWarning("HIDMaestro driver check failed: {0}", ex.Message);
            return false;
        }
    }

    public static bool PrepareLocally()
    {
        if (!CanRun || !SupportsLocalSetup || !Devices.Wait(0)) return false;
        try
        {
            using var context = new HMContext(HMBackend.Umdf2);
            if (!context.IsDriverInstalled || !HasMatchingDrivers()) context.InstallDriver();
            return context.IsDriverInstalled && HasMatchingDrivers();
        }
        finally
        {
            Devices.Release();
        }
    }

    public static bool UninstallLocally(out bool restartRequired)
    {
        restartRequired = false;
        if (!CanRun || !Devices.Wait(0)) return false;
        try
        {
            var result = HMUninstall.Run(new HMUninstallOptions { IncludeUsbip = false });
            restartRequired = result.Status == HMUninstallStatus.RemovedRestartPending;
            return restartRequired || result.Status == HMUninstallStatus.Removed;
        }
        finally
        {
            Devices.Release();
        }
    }

    internal static unsafe void ConfigureHost(nint handle, bool enabled)
    {
        delegate* unmanaged[Cdecl]<nint, int, int, int, int> callback = &Dispatch;
        try
        {
            var useMaestro = enabled && CanRun && HasMatchingDrivers();
            NativeMethods.Osmium_HostConfigureInputDrivers(handle, useMaestro ? (nint)callback : 0);
        }
        catch (EntryPointNotFoundException)
        {
            NativeMethods.Osmium_HostSetVirtualKeyboardPermission(handle, 1);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static int Dispatch(nint id, int operation, int first, int second)
    {
        try
        {
            var kind = (Operation)operation;
            if (kind == Operation.Start)
            {
                var session = new Session();
                if (!Sessions.TryAdd(id, session)) return Failed;
                try { _ = Task.Run(session.RunAsync); }
                catch
                {
                    Sessions.TryRemove(id, out _);
                    throw;
                }
                return 1;
            }
            if (kind == Operation.Stop)
            {
                if (Sessions.TryRemove(id, out var removed)) removed.Stop();
                return 1;
            }
            if (!Sessions.TryGetValue(id, out var current)) return Detached;
            return kind == Operation.Status ? current.State : current.Enqueue(new(kind, first, second));
        }
        catch (Exception ex)
        {
            System.Diagnostics.Trace.TraceWarning("HIDMaestro dispatch failed: {0}", ex.Message);
            return Failed;
        }
    }

    private sealed class Session
    {
        private readonly Channel<Report> _reports = Channel.CreateBounded<Report>(
            new BoundedChannelOptions(512) { SingleReader = true });
        private readonly HMKey[] _keys = new HMKey[224];
        private int _keyCount;
        private HMKeyModifiers _modifiers;
        private HMMouseButtons _buttons;
        private int _state;
        public int State => Volatile.Read(ref _state);

        public int Enqueue(Report report)
        {
            if (State != Ready) return Failed;
            if (_reports.Writer.TryWrite(report)) return 1;
            Stop();
            return Failed;
        }

        public void Stop()
        {
            Interlocked.Exchange(ref _state, Failed);
            _reports.Writer.TryComplete();
        }

        public async Task RunAsync()
        {
            if (!await Devices.WaitAsync(TimeSpan.FromSeconds(10)).ConfigureAwait(false))
            {
                Stop();
                return;
            }
            try
            {
                if (State < 0 || !CanRun || HMContext.MachineBackend != HMBackend.Umdf2) return;
                using var context = new HMContext(HMBackend.Umdf2);
                if (!context.IsDriverInstalled || !HasMatchingDrivers() || State < 0) return;
                var keyboard = context.CreateController(Profile("keyboard", 0x1008, new HidDescriptorBuilder().KeyboardNkro()));
                if (State < 0) return;
                var mouse = context.CreateController(Profile("mouse", 0x1001, new HidDescriptorBuilder().Mouse()));
                try
                {
                    keyboard.SubmitKeyboard(default, []);
                    mouse.SubmitMouse(default);
                    if (Interlocked.CompareExchange(ref _state, Ready, Preparing) != Preparing) return;
                    await foreach (var report in _reports.Reader.ReadAllAsync().ConfigureAwait(false))
                    {
                        if (State != Ready) break;
                        if (report.Kind == Operation.Key) SendKey(keyboard, report.First, report.Second != 0);
                        else SendMouse(mouse, report);
                    }
                }
                finally
                {
                    Stop();
                    try { keyboard.SubmitKeyboard(default, []); }
                    finally { mouse.SubmitMouse(default); }
                }
            }
            catch (Exception ex)
            {
                System.Diagnostics.Trace.TraceWarning("HIDMaestro session failed: {0}", ex.Message);
            }
            finally
            {
                Stop();
                Devices.Release();
            }
        }

        private static HMProfile Profile(string type, ushort product, HidDescriptorBuilder descriptor)
        {
            string name = type == "keyboard" ? "Osmium Virtual Keyboard" : "Osmium Virtual Mouse";
            return new HMProfileBuilder().Id("osmium-" + type).Vendor("Osmium").Name(name)
                .Vid(0xFEED).Pid(product).ManufacturerString("Osmium").ProductString(name)
                .Type(type).Connection("usb").FromDescriptorBuilder(descriptor).Build();
        }

        private void SendKey(HMController keyboard, int usage, bool down)
        {
            if (usage is >= 0xE0 and <= 0xE7)
            {
                var modifier = (HMKeyModifiers)(1 << (usage - 0xE0));
                _modifiers = down ? _modifiers | modifier : _modifiers & ~modifier;
            }
            else if (usage is >= 4 and < 0xE0)
            {
                var key = (HMKey)usage;
                int index = Array.IndexOf(_keys, key, 0, _keyCount);
                if (down && index < 0) _keys[_keyCount++] = key;
                else if (!down && index >= 0) _keys[index] = _keys[--_keyCount];
                else return;
            }
            else return;
            keyboard.SubmitKeyboard(_modifiers, _keys.AsSpan(0, _keyCount));
        }

        private void SendMouse(HMController mouse, Report report)
        {
            HMMouseState state = default;
            switch (report.Kind)
            {
                case Operation.Button:
                    var bit = (HMMouseButtons)report.First;
                    _buttons = report.Second != 0 ? _buttons | bit : _buttons & ~bit;
                    break;
                case Operation.Move:
                    state.X = report.First;
                    state.Y = report.Second;
                    break;
                case Operation.Wheel:
                    state.Wheel = report.First;
                    state.Pan = report.Second;
                    break;
                default:
                    return;
            }
            state.Buttons = _buttons;
            mouse.SubmitMouse(state);
        }
    }
}
