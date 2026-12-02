using System;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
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
            var directory = Environment.GetEnvironmentVariable("HOMELAB_LAUNCHER_DATA_DIR");
            if (String.IsNullOrEmpty(directory)) directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "HomelabLauncher");
            Directory.CreateDirectory(directory);
            var config = Path.Combine(directory, "devices.json");
            if (!File.Exists(config)) File.WriteAllText(config, ReadResource("devices.json"), new UTF8Encoding(false));
            var script = ReadResource("Launcher.ps1");
            Environment.SetEnvironmentVariable("HOMELAB_LAUNCHER_CONFIG", config);
            Environment.SetEnvironmentVariable("HOMELAB_LAUNCHER_EXE", Assembly.GetExecutingAssembly().Location);
            using (var runspace = RunspaceFactory.CreateRunspace())
            {
                runspace.ApartmentState = System.Threading.ApartmentState.STA;
                runspace.ThreadOptions = PSThreadOptions.UseCurrentThread;
                runspace.Open();
                using (var powershell = PowerShell.Create())
                {
                    powershell.Runspace = runspace;
                    powershell.AddScript(script);
                    powershell.Invoke();
                    if (powershell.HadErrors) throw new Exception(powershell.Streams.Error[0].ToString());
                }
            }
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "Homelab Launcher", MessageBoxButtons.OK, MessageBoxIcon.Error); }
    }

    private static string ReadResource(string name)
    {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (var reader = new StreamReader(stream, Encoding.UTF8)) return reader.ReadToEnd();
    }
}
