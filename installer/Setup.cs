using System;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

internal sealed class SetupWindow : Form
{
    private const string LayoutName = "US QWERTY – Turkish & German";
    private static readonly string[] Payload = {
        "scripts/install.ps1", "scripts/add-keyboard.ps1", "scripts/uninstall.ps1", "scripts/layout.ps1",
        "artifacts/x64/kbdusdet.dll", "artifacts/x64/build-info.json"
    };

    private enum Action { Install, AddKeyboard, Uninstall }
    private readonly Button install = new Button { Text = "&Install", AutoSize = true };
    private readonly Button addKeyboard = new Button { Text = "&Add keyboard", AutoSize = true, Visible = false };
    private readonly Button languageSettings = new Button { Text = "&Language settings", AutoSize = true, Visible = false };
    private readonly Button uninstall = new Button { Text = "&Uninstall", AutoSize = true };
    private readonly Button close = new Button { Text = "&Close", AutoSize = true };
    private readonly Label status = new Label { AutoSize = true, Dock = DockStyle.Fill, UseMnemonic = false };
    private readonly ProgressBar progress = new ProgressBar { Dock = DockStyle.Top, Visible = false, Height = 10 };
    private readonly TextBox details = new TextBox {
        AccessibleName = "Setup details", ReadOnly = true, Multiline = true, Visible = false,
        ScrollBars = ScrollBars.Vertical, Dock = DockStyle.Fill
    };
    private bool busy;
    private string preferredLanguageTag;

    [STAThread]
    private static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new SetupWindow());
    }

    private SetupWindow()
    {
        Text = "US AltGr Setup";
        Icon = SystemIcons.Application;
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.Font;
        Font = SystemFonts.MessageBoxFont;
        ClientSize = new Size(565, 140);
        MinimumSize = new Size(500, 170);
        MaximizeBox = false;

        var title = new Label {
            Text = LayoutName, AutoSize = true, UseMnemonic = false,
            Font = new Font(Font.FontFamily, 15, FontStyle.Bold)
        };
        status.Text = "Installs the layout. Choose Add keyboard afterward to enable it.";
        var buttons = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft };
        buttons.Controls.AddRange(new Control[] { close, uninstall, languageSettings, addKeyboard, install });
        install.TabIndex = 0;
        addKeyboard.TabIndex = 1;
        languageSettings.TabIndex = 2;
        uninstall.TabIndex = 3;
        close.TabIndex = 4;
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(18), ColumnCount = 1, RowCount = 5 };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.Controls.Add(title, 0, 0);
        layout.Controls.Add(status, 0, 1);
        layout.Controls.Add(progress, 0, 2);
        layout.Controls.Add(details, 0, 3);
        layout.Controls.Add(buttons, 0, 4);
        Controls.Add(layout);
        AcceptButton = install;
        CancelButton = close;

        install.Click += async (sender, args) => await RunOperation(Action.Install);
        addKeyboard.Click += async (sender, args) => await RunOperation(Action.AddKeyboard);
        uninstall.Click += async (sender, args) => await RunOperation(Action.Uninstall);
        languageSettings.Click += (sender, args) => {
            try { Process.Start(new ProcessStartInfo("ms-settings:regionlanguage") { UseShellExecute = true }); }
            catch (Exception error) { details.Text = error.Message; }
        };
        close.Click += (sender, args) => Close();
        Shown += (sender, args) => install.Select();
        FormClosing += (sender, args) => { if (busy) args.Cancel = true; };
    }

    private async Task RunOperation(Action action)
    {
        busy = true;
        install.Enabled = addKeyboard.Enabled = languageSettings.Enabled = uninstall.Enabled = close.Enabled = false;
        progress.Style = ProgressBarStyle.Marquee;
        progress.Visible = true;
        details.Visible = true;
        ClientSize = new Size(ClientSize.Width, Math.Max(ClientSize.Height, 355));
        details.Clear();
        switch (action) {
            case Action.Install: status.Text = "Installing the keyboard layout…"; break;
            case Action.AddKeyboard: status.Text = "Adding the keyboard to your preferred language…"; break;
            default: status.Text = "Removing the keyboard layout…"; break;
        }
        try {
            var languageTag = preferredLanguageTag;
            var result = await Task.Run(() => RunScript(action, languageTag));
            details.Text = result.Output;
            if (result.ExitCode != 0) {
                status.Text = "Setup could not finish. Details are shown below.";
            } else if (action == Action.Install) {
                preferredLanguageTag = PreferredLanguageTag();
                addKeyboard.Visible = languageSettings.Visible = true;
                AcceptButton = addKeyboard;
                status.Text = "Installed. Click Add keyboard to use it under " + LanguageName(preferredLanguageTag) + ".";
            } else if (action == Action.AddKeyboard) {
                status.Text = "Keyboard added. Press Win+Space and select " + LayoutName + ".";
                if (result.Output.IndexOf("not yet available through this Windows session", StringComparison.OrdinalIgnoreCase) >= 0)
                    status.Text = "Keyboard added. Sign out and back in to refresh Win+Space.";
            } else {
                addKeyboard.Visible = languageSettings.Visible = false;
                AcceptButton = install;
                status.Text = "Removed. Your other keyboards are available.";
            }
        } catch (Exception error) {
            status.Text = "Setup could not finish. Details are shown below.";
            details.Text = error.Message;
        } finally {
            busy = false;
            progress.Visible = false;
            install.Enabled = addKeyboard.Enabled = languageSettings.Enabled = uninstall.Enabled = close.Enabled = true;
        }
    }

    private static string PreferredLanguageTag()
    {
        try {
            using (var profile = Registry.CurrentUser.OpenSubKey(@"Control Panel\International\User Profile")) {
                var languages = profile == null ? null : profile.GetValue("Languages") as string[];
                if (languages != null && languages.Length > 0 && Regex.IsMatch(languages[0], @"\A[A-Za-z0-9-]+\z"))
                    return languages[0];
            }
        } catch (System.Security.SecurityException) {
        } catch (UnauthorizedAccessException) {
        }
        return null;
    }

    private static string LanguageName(string tag)
    {
        if (tag == null) return "your preferred language";
        try { return CultureInfo.GetCultureInfo(tag).DisplayName; }
        catch (CultureNotFoundException) { return tag; }
    }

    private sealed class ScriptResult
    {
        internal int ExitCode;
        internal string Output;
    }

    private static ScriptResult RunScript(Action action, string languageTag)
    {
        var root = Path.Combine(Path.GetTempPath(), "us-altgr-tr-de-" + Guid.NewGuid().ToString("N"));
        try {
            Directory.CreateDirectory(root);
            foreach (var resource in Payload) {
                var target = PayloadPath(root, resource);
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                using (var source = Assembly.GetExecutingAssembly().GetManifestResourceStream(resource)) {
                    if (source == null) throw new InvalidOperationException("The setup is missing " + resource + ".");
                    using (var destination = new FileStream(target, FileMode.CreateNew, FileAccess.Write))
                        source.CopyTo(destination);
                }
            }

            var powershell = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
            string scriptName;
            switch (action) {
                case Action.Install: scriptName = "scripts/install.ps1"; break;
                case Action.AddKeyboard: scriptName = "scripts/add-keyboard.ps1"; break;
                default: scriptName = "scripts/uninstall.ps1"; break;
            }
            var script = PayloadPath(root, scriptName);
            var arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File \"" + script + "\"";
            if (action == Action.AddKeyboard && languageTag != null)
                arguments += " -LanguageTag " + languageTag;
            var settings = new ProcessStartInfo(powershell) {
                WorkingDirectory = root,
                Arguments = arguments,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            };
            // Use this Windows PowerShell installation's modules even when
            // Setup was launched from a PowerShell 7 session.
            settings.EnvironmentVariables["PSModulePath"] = Path.Combine(Path.GetDirectoryName(powershell), "Modules");
            using (var process = Process.Start(settings)) {
                var output = process.StandardOutput.ReadToEndAsync();
                var error = process.StandardError.ReadToEndAsync();
                process.WaitForExit();
                return new ScriptResult {
                    ExitCode = process.ExitCode,
                    Output = String.Join(Environment.NewLine, output.Result.TrimEnd(), error.Result.TrimEnd()).Trim()
                };
            }
        } finally {
            CleanPayload(root);
        }
    }

    private static string PayloadPath(string root, string resource)
    {
        return Path.Combine(root, resource.Replace('/', Path.DirectorySeparatorChar));
    }

    private static void CleanPayload(string root)
    {
        try {
            foreach (var resource in Payload) File.Delete(PayloadPath(root, resource));
            foreach (var directory in new[] { "artifacts/x64", "artifacts", "scripts", "" }) {
                var target = PayloadPath(root, directory);
                if (Directory.Exists(target)) Directory.Delete(target);
            }
        } catch (IOException) {
            // A cleanup error must not hide the installer result.
        } catch (UnauthorizedAccessException) {
        }
    }
}
