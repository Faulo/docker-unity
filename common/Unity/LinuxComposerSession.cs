using System.Diagnostics;
using System.Runtime.Versioning;
using System.Security.Cryptography;

namespace Unity;

[SupportedOSPlatform("linux")]
sealed class LinuxComposerSession : IDisposable {
    readonly string directory;

    internal LinuxComposerSession(string invocationId) {
        directory = Directory.CreateTempSubdirectory($"unity-keyring-{invocationId}-").FullName;
    }

    internal ProcessStartInfo Wrap(ProcessStartInfo composer) {
        var session = new ProcessStartInfo("dbus-run-session") {
            UseShellExecute = false,
            WorkingDirectory = composer.WorkingDirectory
        };
        session.Environment.Clear();
        foreach (var variable in composer.Environment) {
            session.Environment[variable.Key] = variable.Value;
        }
        session.Environment.Remove("GNOME_KEYRING_CONTROL");
        session.ArgumentList.Add("--");
        session.ArgumentList.Add(Path.Combine(AppContext.BaseDirectory, "unity-sidecar"));
        session.ArgumentList.Add("composer-session");
        session.ArgumentList.Add(directory);
        foreach (string argument in composer.ArgumentList) {
            session.ArgumentList.Add(argument);
        }
        return session;
    }

    internal static async Task<int> RunAsync(string directory, string[] arguments) {
        string control = Path.Combine(directory, "control");
        Directory.CreateDirectory(control, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        var keyring = new ProcessStartInfo("gnome-keyring-daemon") {
            UseShellExecute = false,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true
        };
        keyring.ArgumentList.Add("--unlock");
        keyring.ArgumentList.Add("--components=secrets");
        keyring.ArgumentList.Add("--control-directory=" + control);
        // Isolate only the daemon's storage; Unity must retain its normal license paths.
        keyring.Environment["XDG_DATA_HOME"] = Path.Combine(directory, "data");
        keyring.Environment["XDG_RUNTIME_DIR"] = directory;
        keyring.Environment.Remove("GNOME_KEYRING_CONTROL");
        using var daemon = Process.Start(keyring) ?? throw new InvalidOperationException("Could not start the private keyring.");
        var output = daemon.StandardOutput.ReadToEndAsync();
        var error = daemon.StandardError.ReadToEndAsync();
        await daemon.StandardInput.WriteAsync(Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)));
        daemon.StandardInput.Close();
        await daemon.WaitForExitAsync();
        await output;
        await error;
        if (daemon.ExitCode != 0) {
            throw new InvalidOperationException("Could not unlock the private keyring.");
        }
        await WaitForKeyringAsync();

        var composer = Program.ComposerStartInfo(arguments);
        // .NET searches its own directory first; env preserves the launcher's PATH lookup.
        composer.ArgumentList.Insert(0, composer.FileName);
        composer.FileName = "/usr/bin/env";
        composer.Environment["GNOME_KEYRING_CONTROL"] = control;
        using var job = Process.Start(composer) ?? throw new InvalidOperationException("Could not start Composer in the private session.");
        await job.WaitForExitAsync();
        return job.ExitCode;
    }

    static async Task WaitForKeyringAsync() {
        // The daemon releases its parent before it finishes registering Secret Service.
        // Query ownership without activating a second, locked daemon through D-Bus.
        for (int attempt = 0; attempt < 100; attempt++) {
            var startInfo = new ProcessStartInfo("/usr/bin/dbus-send") {
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                ArgumentList = {
                    "--session", "--print-reply", "--reply-timeout=1000",
                    "--dest=org.freedesktop.DBus", "/org/freedesktop/DBus",
                    "org.freedesktop.DBus.NameHasOwner", "string:org.freedesktop.secrets"
                }
            };
            using var probe = Process.Start(startInfo) ?? throw new InvalidOperationException("Could not query the private keyring.");
            var output = probe.StandardOutput.ReadToEndAsync();
            var error = probe.StandardError.ReadToEndAsync();
            await probe.WaitForExitAsync();
            string response = await output;
            await error;
            if (probe.ExitCode != 0) {
                throw new InvalidOperationException("Could not query the private keyring.");
            }
            if (response.Contains("boolean true", StringComparison.Ordinal)) {
                return;
            }
            await Task.Delay(100);
        }
        throw new TimeoutException("The private keyring did not register Secret Service.");
    }

    public void Dispose() {
        RemoveDirectory(directory);
    }

    internal static void CleanupInvocation(string invocationId) {
        if (invocationId.Length != 12 || !invocationId.All(char.IsAsciiHexDigit)) {
            return;
        }
        foreach (string path in Directory.EnumerateDirectories(Path.GetTempPath(), $"unity-keyring-{invocationId}-*")) {
            RemoveDirectory(path);
        }
    }

    static void RemoveDirectory(string path) {
        try {
            Directory.Delete(path, true);
        } catch (DirectoryNotFoundException) {
            // The supervisor can reconcile the same completed invocation.
        }
    }
}
