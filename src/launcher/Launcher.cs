// PC Tune-up Toolkit launcher (NosBuilds). Opens Toolkit\Gui.ps1 (the window version) with
// Windows PowerShell, with no console window. The app starts as a standard user (asInvoker). The window can ask Windows for admin once via Run as administrator.
// All paths are relative to this .exe, so it works from any drive letter (USB, Desktop, ...).
// If the window version can't start, the text menu (Toolkit\Main.ps1) opens in a normal console.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("PC Tune-up Toolkit")]
[assembly: AssemblyDescription("PC Tune-up Toolkit")]
[assembly: AssemblyCompany("NosBuilds")]
[assembly: AssemblyProduct("PC Tune-up Toolkit")]
[assembly: AssemblyCopyright("\u00A9 2026 NosBuilds")]
[assembly: AssemblyVersion("3.9.1.0")]
[assembly: AssemblyFileVersion("3.9.1.0")]
[assembly: AssemblyInformationalVersion("3.9.1.0")]

namespace NosBuilds
{
    public static class Launcher
    {
        public static string Root() { return AppDomain.CurrentDomain.BaseDirectory; }
        public static string PowerShellExe() { return Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"); }
        public static string GuiScript(string root) { return Path.Combine(root, @"Toolkit\Gui.ps1"); }
        public static string TextScript(string root) { return Path.Combine(root, @"Toolkit\Main.ps1"); }
        public static string GuiArgs(string root) { return "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + GuiScript(root) + "\""; }
        public static string TextArgs(string root) { return "-NoProfile -ExecutionPolicy Bypass -File \"" + TextScript(root) + "\""; }

        // Dry run for testing: what would be started, without starting anything.
        public static string Plan(string root)
        {
            return "powershell=" + PowerShellExe() + " (exists=" + File.Exists(PowerShellExe()) + ")\n" +
                   "gui=" + GuiScript(root) + " (exists=" + File.Exists(GuiScript(root)) + ")\n" +
                   "text=" + TextScript(root) + " (exists=" + File.Exists(TextScript(root)) + ")\n" +
                   "guiArgs=" + GuiArgs(root) + "\n" +
                   "textArgs=" + TextArgs(root);
        }

        static void OpenTextMode(string root)
        {
            ProcessStartInfo t = new ProcessStartInfo(PowerShellExe(), TextArgs(root));
            t.UseShellExecute = true;          // a normal, visible console window
            t.WorkingDirectory = root;
            Process.Start(t);
        }

        [STAThread]
        static int Main(string[] args)
        {
            string root = Root();
            if (!File.Exists(GuiScript(root)))
            {
                MessageBox.Show("Can't find the Toolkit folder next to this app:\n" + GuiScript(root) +
                    "\n\nKeep \"PC Tune-up Toolkit.exe\" in the same folder as the Toolkit folder.",
                    "PC Tune-up Toolkit", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return 1;
            }
            try
            {
                ProcessStartInfo p = new ProcessStartInfo(PowerShellExe(), GuiArgs(root));
                p.UseShellExecute = false;
                p.CreateNoWindow = true;           // no console flash
                p.WorkingDirectory = root;
                DateTime started = DateTime.Now;
                using (Process proc = Process.Start(p))
                {
                    proc.WaitForExit();
                    int code = proc.ExitCode;
                    // 2 = the window version said it can't start. 1 within a few seconds = it crashed while starting.
                    if (code == 2 || (code == 1 && (DateTime.Now - started).TotalSeconds < 20))
                    {
                        OpenTextMode(root);
                    }
                    return 0;
                }
            }
            catch (Exception ex)
            {
                MessageBox.Show("The toolkit could not start PowerShell:\n" + ex.Message +
                    "\n\nTry Start.cmd in the same folder instead.", "PC Tune-up Toolkit",
                    MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }
    }
}
