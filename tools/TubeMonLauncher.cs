using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

namespace TubeMon
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\', '/');
            string scriptPath = Path.Combine(baseDir, "tools", "youtube-downloader.ps1");
            if (!File.Exists(scriptPath))
            {
                MessageBox.Show(
                    "TubeMon could not find:\n" + scriptPath + "\n\nKeep TubeMon.exe inside the TubeMon folder next to the 'tools' folder.",
                    "TubeMon",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return 1;
            }

            string psExe = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe"
            );
            if (!File.Exists(psExe))
            {
                psExe = "powershell.exe";
            }

            string ytDlpPath = Path.Combine(baseDir, "yt-dlp.exe");
            string ffmpegPath = Path.Combine(baseDir, "ffmpeg.exe");
            string extraUrl = (args != null && args.Length > 0 && !string.IsNullOrWhiteSpace(args[0]))
                ? " -Url \"" + args[0].Replace("\"", "\\\"") + "\""
                : string.Empty;

            var psi = new ProcessStartInfo
            {
                FileName = psExe,
                Arguments = string.Format(
                    "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File \"{0}\" -YtDlp \"{1}\" -Ffmpeg \"{2}\"{3}",
                    scriptPath, ytDlpPath, ffmpegPath, extraUrl
                ),
                WorkingDirectory = baseDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };

            try
            {
                Process.Start(psi);
                return 0;
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Failed to launch TubeMon:\n" + ex.Message,
                    "TubeMon",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return 1;
            }
        }
    }
}
