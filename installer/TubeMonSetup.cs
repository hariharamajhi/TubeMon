using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

namespace TubeMonSetup
{
    internal static class Program
    {
        [STAThread]
        private static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            if (args != null && args.Length > 0 && string.Equals(args[0], "/uninstall", StringComparison.OrdinalIgnoreCase))
            {
                RunUninstall();
                return;
            }
            Application.Run(new InstallerForm());
        }

        private static void RunUninstall()
        {
            string appDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\', '/');
            var ask = MessageBox.Show(
                "Uninstall TubeMon from:\n" + appDir + "\n\n(Your downloaded files and history will NOT be deleted.)",
                "Uninstall TubeMon",
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Question
            );
            if (ask != DialogResult.Yes) return;

            try
            {
                string desktopLnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "TubeMon.lnk");
                string startLnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "TubeMon.lnk");
                if (File.Exists(desktopLnk)) File.Delete(desktopLnk);
                if (File.Exists(startLnk)) File.Delete(startLnk);

                using (var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall", true))
                {
                    if (key != null) key.DeleteSubKeyTree("TubeMon", false);
                }

                // Self-delete app folder after uninstaller exits
                string cmd = string.Format("/C timeout /t 2 /nobreak >nul & rmdir /S /Q \"{0}\"", appDir);
                Process.Start(new ProcessStartInfo("cmd.exe", cmd) { CreateNoWindow = true, UseShellExecute = false, WindowStyle = ProcessWindowStyle.Hidden });
            }
            catch (Exception ex)
            {
                MessageBox.Show("Uninstall error: " + ex.Message, "TubeMon", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }
    }

    internal sealed class InstallerForm : Form
    {
        private TextBox _pathBox;
        private CheckBox _desktopCheck;
        private CheckBox _startMenuCheck;
        private CheckBox _launchCheck;
        private ProgressBar _progress;
        private Label _statusLabel;
        private Button _installBtn;
        private Button _browseBtn;

        public InstallerForm()
        {
            Text = "TubeMon Setup v1.0.0";
            Size = new Size(500, 380);
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(18, 16, 28);
            ForeColor = Color.FromArgb(240, 240, 250);
            Font = new Font("Segoe UI", 9.5f);

            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            var header = new Panel { Dock = DockStyle.Top, Height = 82, BackColor = Color.FromArgb(28, 24, 44) };
            var logo = new PictureBox { Location = new Point(22, 16), Size = new Size(50, 50), SizeMode = PictureBoxSizeMode.Zoom };
            try { if (Icon != null) logo.Image = Icon.ToBitmap(); } catch { }
            var title = new Label
            {
                Text = "Install TubeMon",
                Font = new Font("Segoe UI", 16f, FontStyle.Bold),
                ForeColor = Color.White,
                Location = new Point(84, 17),
                AutoSize = true
            };
            var sub = new Label
            {
                Text = "v1.0.0  •  All-in-one Video & Audio Studio",
                Font = new Font("Segoe UI", 9.5f),
                ForeColor = Color.FromArgb(175, 170, 210),
                Location = new Point(86, 47),
                AutoSize = true
            };
            header.Controls.AddRange(new Control[] { logo, title, sub });
            Controls.Add(header);

            var pathLbl = new Label { Text = "Install folder:", Location = new Point(24, 102), AutoSize = true, ForeColor = Color.FromArgb(195, 190, 225) };
            string defaultDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "TubeMon");
            _pathBox = new TextBox
            {
                Text = defaultDir,
                Location = new Point(24, 125),
                Width = 352,
                BackColor = Color.FromArgb(32, 28, 50),
                ForeColor = Color.White,
                BorderStyle = BorderStyle.FixedSingle
            };
            _browseBtn = new Button
            {
                Text = "Browse...",
                Location = new Point(386, 123),
                Width = 82,
                Height = 27,
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.FromArgb(46, 40, 72),
                ForeColor = Color.White
            };
            _browseBtn.FlatAppearance.BorderColor = Color.FromArgb(90, 82, 130);
            _browseBtn.Click += (s, e) =>
            {
                using (var dlg = new FolderBrowserDialog { Description = "Choose TubeMon install folder", SelectedPath = _pathBox.Text })
                {
                    if (dlg.ShowDialog() == DialogResult.OK)
                    {
                        string chosen = dlg.SelectedPath;
                        if (!chosen.EndsWith("TubeMon", StringComparison.OrdinalIgnoreCase))
                            chosen = Path.Combine(chosen, "TubeMon");
                        _pathBox.Text = chosen;
                    }
                }
            };

            _desktopCheck = new CheckBox { Text = "Create Desktop shortcut", Checked = true, Location = new Point(24, 166), AutoSize = true, ForeColor = Color.White };
            _startMenuCheck = new CheckBox { Text = "Create Start Menu shortcut", Checked = true, Location = new Point(24, 194), AutoSize = true, ForeColor = Color.White };
            _launchCheck = new CheckBox { Text = "Launch TubeMon after install", Checked = true, Location = new Point(24, 222), AutoSize = true, ForeColor = Color.White };

            _progress = new ProgressBar { Location = new Point(24, 260), Width = 444, Height = 12, Style = ProgressBarStyle.Continuous };
            _statusLabel = new Label { Text = "Ready to install TubeMon (no admin required).", Location = new Point(24, 280), Width = 320, ForeColor = Color.FromArgb(170, 165, 205) };

            _installBtn = new Button
            {
                Text = "Install",
                Location = new Point(358, 282),
                Width = 110,
                Height = 36,
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.FromArgb(124, 92, 255),
                ForeColor = Color.White,
                Font = new Font("Segoe UI", 10f, FontStyle.Bold)
            };
            _installBtn.FlatAppearance.BorderSize = 0;
            _installBtn.Click += async (s, e) => await RunInstallAsync();

            Controls.AddRange(new Control[] { pathLbl, _pathBox, _browseBtn, _desktopCheck, _startMenuCheck, _launchCheck, _progress, _statusLabel, _installBtn });
        }

        private async Task RunInstallAsync()
        {
            string targetDir = _pathBox.Text.Trim();
            if (string.IsNullOrWhiteSpace(targetDir)) return;

            _installBtn.Enabled = false;
            _browseBtn.Enabled = false;
            _pathBox.Enabled = false;
            _desktopCheck.Enabled = false;
            _startMenuCheck.Enabled = false;
            _statusLabel.Text = "Extracting TubeMon files...";

            try
            {
                bool makeDesktop = _desktopCheck.Checked;
                bool makeStart = _startMenuCheck.Checked;
                bool launch = _launchCheck.Checked;

                await Task.Run(() =>
                {
                    Directory.CreateDirectory(targetDir);
                    using (Stream resStream = Assembly.GetExecutingAssembly().GetManifestResourceStream("TubeMonPayload.zip"))
                    {
                        if (resStream == null) throw new InvalidOperationException("Embedded payload missing.");
                        using (var archive = new ZipArchive(resStream, ZipArchiveMode.Read))
                        {
                            int total = Math.Max(1, archive.Entries.Count);
                            int done = 0;
                            foreach (var entry in archive.Entries)
                            {
                                string destPath = Path.Combine(targetDir, entry.FullName.Replace('/', Path.DirectorySeparatorChar));
                                if (string.IsNullOrEmpty(entry.Name))
                                {
                                    Directory.CreateDirectory(destPath);
                                }
                                else
                                {
                                    Directory.CreateDirectory(Path.GetDirectoryName(destPath));
                                    entry.ExtractToFile(destPath, true);
                                }
                                done++;
                                int pct = Math.Min(95, (done * 95) / total);
                                Invoke((Action)(() => { _progress.Value = pct; }));
                            }
                        }
                    }

                    // Copy self as uninstaller
                    string uninstPath = Path.Combine(targetDir, "Uninstall TubeMon.exe");
                    File.Copy(Application.ExecutablePath, uninstPath, true);

                    string exePath = Path.Combine(targetDir, "TubeMon.exe");
                    string icoPath = Path.Combine(targetDir, "tools", "tubemon.ico");

                    if (makeDesktop)
                    {
                        string lnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "TubeMon.lnk");
                        CreateShortcut(lnk, exePath, targetDir, icoPath);
                    }
                    if (makeStart)
                    {
                        string lnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "TubeMon.lnk");
                        CreateShortcut(lnk, exePath, targetDir, icoPath);
                    }

                    // Register uninstaller in HKCU (no admin required)
                    using (var key = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\TubeMon"))
                    {
                        key.SetValue("DisplayName", "TubeMon");
                        key.SetValue("DisplayVersion", "1.0.0");
                        key.SetValue("Publisher", "TubeMon");
                        key.SetValue("DisplayIcon", exePath);
                        key.SetValue("InstallLocation", targetDir);
                        key.SetValue("UninstallString", "\"" + uninstPath + "\" /uninstall");
                        key.SetValue("NoModify", 1, RegistryValueKind.DWord);
                        key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                    }
                });

                _progress.Value = 100;
                _statusLabel.Text = "Installation complete!";
                _statusLabel.ForeColor = Color.FromArgb(110, 235, 165);

                if (launch)
                {
                    string exePath = Path.Combine(targetDir, "TubeMon.exe");
                    if (File.Exists(exePath))
                    {
                        Process.Start(new ProcessStartInfo(exePath) { WorkingDirectory = targetDir, UseShellExecute = true });
                    }
                }
                await Task.Delay(700);
                Close();
            }
            catch (Exception ex)
            {
                _statusLabel.Text = "Install failed.";
                _statusLabel.ForeColor = Color.FromArgb(255, 110, 120);
                MessageBox.Show("Installation failed:\n" + ex.Message, "TubeMon Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
                _installBtn.Enabled = true;
                _browseBtn.Enabled = true;
                _pathBox.Enabled = true;
            }
        }

        private static void CreateShortcut(string linkPath, string targetExe, string workDir, string iconPath)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null) return;
            object shell = Activator.CreateInstance(shellType);
            object shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { linkPath });
            Type scType = shortcut.GetType();
            scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { targetExe });
            scType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { workDir });
            scType.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut, new object[] { "TubeMon — Video & Audio Studio" });
            if (File.Exists(iconPath))
                scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { iconPath + ",0" });
            scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
        }
    }
}
