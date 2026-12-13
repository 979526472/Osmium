using System.IO;
using System.Runtime.InteropServices;
using Osmium.Update;

namespace Osmium.Updater;

internal static class UpdaterDiagnostics
{
    internal static void Record(string stage, Exception error)
    {
        try
        {
            string directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Osmium", "logs");
            string path = Path.Combine(directory, "updater.log");
            ReleaseIndex.RequirePlainPath(path);
            Directory.CreateDirectory(directory);
            var cause = error.GetBaseException();
            File.AppendAllText(path,
                $"[{DateTimeOffset.Now:O}] {stage} {Environment.OSVersion} {RuntimeInformation.ProcessArchitecture} " +
                $"{RuntimeInformation.FrameworkDescription} {cause.GetType().Name} 0x{cause.HResult:X8}\n{cause.StackTrace}\n");
        }
        catch
        {
        }
    }
}
