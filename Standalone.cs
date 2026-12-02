using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        try
        {
            var directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "HomelabLauncher");
            Directory.CreateDirectory(directory);
            var config = Path.Combine(directory, "devices.json");
            if (!File.Exists(config)) File.WriteAllText(config, ReadResource("devices.json"), new UTF8Encoding(false));
            var script = ReadResource("Launcher.ps1");
            var start = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe"));
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            start.EnvironmentVariables["HOMELAB_LAUNCHER_CONFIG"] = config;
            start.EnvironmentVariables["HOMELAB_LAUNCHER_EXE"] = Assembly.GetExecutingAssembly().Location;
            start.Arguments = "-NoProfile -STA -EncodedCommand " + Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
            using (var process = Process.Start(start)) process.WaitForExit();
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "Homelab Launcher", MessageBoxButtons.OK, MessageBoxIcon.Error); }
    }

    private static string ReadResource(string name)
    {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (var reader = new StreamReader(stream, Encoding.UTF8)) return reader.ReadToEnd();
    }
}
