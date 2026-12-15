using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Osmium.App.Services;

internal sealed class InterruptedSession : IDisposable
{
    internal sealed record Hint(string Run, string Owner, string Target, bool ViewOnly, long Time);
    private static readonly string Run = Guid.NewGuid().ToString("N");
    private static readonly object Sync = new();
    private static string Filename => Path.Combine(App.Engine.SettingsService.DataDirectory, "interrupted-session.json");
    private static string Scope => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(
        $"{App.Engine.AccountService.CurrentUserId}\n{App.Engine.SettingsService.Settings.SignalingServerUrl}")));
    private static InterruptedSession? _latest;
    private readonly System.Threading.Timer _timer;
    private readonly Hint _hint;

    public InterruptedSession(string target, bool viewOnly)
    {
        _hint = new Hint(Run, Scope, target, viewOnly, 0);
        lock (Sync)
        {
            _latest = this;
            _timer = new System.Threading.Timer(Record, null, TimeSpan.Zero, TimeSpan.FromMinutes(5));
        }
    }

    private void Record(object? state)
    {
        lock (Sync)
        {
            if (!ReferenceEquals(_latest, this)) return;
            try
            {
                var value = _hint with { Time = DateTimeOffset.UtcNow.ToUnixTimeSeconds() };
                File.WriteAllText(Filename, JsonSerializer.Serialize(value));
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        }
    }

    public static Hint? Read()
    {
        lock (Sync)
        {
            try
            {
                var file = new FileInfo(Filename);
                if (!file.Exists || file.Length > 1024) return null;
                var hint = JsonSerializer.Deserialize<Hint>(File.ReadAllText(file.FullName));
                if (hint == null || hint.Run == Run || string.IsNullOrEmpty(hint.Target) ||
                    DateTimeOffset.UtcNow.ToUnixTimeSeconds() - hint.Time is < 0 or > 1800) return null;
                if (hint.Target.StartsWith("lan:", StringComparison.Ordinal))
                    return hint.Target.Length == 68 && hint.Target[4..].All(char.IsAsciiHexDigit) ? hint : null;
                return hint.Owner == Scope && hint.Target.Length == 9 && hint.Target.All(char.IsAsciiDigit)
                    ? hint : null;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) { return null; }
        }
    }

    public static void Dismiss(Hint hint)
    {
        lock (Sync)
            if (Read() == hint) Clear();
    }

    private static void Clear()
    {
        try { File.Delete(Filename); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }

    public void Dispose()
    {
        _timer.Dispose();
        lock (Sync)
        {
            if (!ReferenceEquals(_latest, this)) return;
            _latest = null;
            Clear();
        }
    }
}
