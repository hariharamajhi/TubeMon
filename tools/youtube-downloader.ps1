param(
    [string]$Url = '',
    [string]$YtDlp = '',
    [string]$Ffmpeg = ''
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:RootPath = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($YtDlp)) { $YtDlp = Join-Path $script:RootPath 'yt-dlp.exe' }
if ([string]::IsNullOrWhiteSpace($Ffmpeg)) { $Ffmpeg = Join-Path $script:RootPath 'ffmpeg.exe' }
$script:YtDlp = [System.IO.Path]::GetFullPath($YtDlp)
$script:Ffmpeg = [System.IO.Path]::GetFullPath($Ffmpeg)
$script:DiagnosticLogPath = Join-Path ([System.IO.Path]::GetTempPath()) 'tubemon.log'

# Auto-detect JS runtime (deno / node) for yt-dlp YouTube signature solving (fixes HTTP 403!)
$script:YtDlpJsRuntimeArgs = @()
try {
    $denoCmd = Get-Command deno -ErrorAction SilentlyContinue
    if ($denoCmd -and $denoCmd.Source) {
        $script:YtDlpJsRuntimeArgs = @('--js-runtimes', ('deno:' + $denoCmd.Source))
    } elseif (Test-Path -LiteralPath (Join-Path $env:USERPROFILE '.deno\bin\deno.exe') -PathType Leaf) {
        $script:YtDlpJsRuntimeArgs = @('--js-runtimes', ('deno:' + (Join-Path $env:USERPROFILE '.deno\bin\deno.exe')))
    } else {
        $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
        if ($nodeCmd -and $nodeCmd.Source) {
            $script:YtDlpJsRuntimeArgs = @('--js-runtimes', ('node:' + $nodeCmd.Source))
        } elseif (Test-Path -LiteralPath 'C:\Program Files\nodejs\node.exe' -PathType Leaf) {
            $script:YtDlpJsRuntimeArgs = @('--js-runtimes', 'node:C:\Program Files\nodejs\node.exe')
        } elseif (Test-Path -LiteralPath 'C:\Program Files (x86)\nodejs\node.exe' -PathType Leaf) {
            $script:YtDlpJsRuntimeArgs = @('--js-runtimes', 'node:C:\Program Files (x86)\nodejs\node.exe')
        }
    }
} catch { $script:YtDlpJsRuntimeArgs = @() }
$script:MetadataOutput = New-Object System.Collections.Generic.List[string]
$script:UpdateOutput = New-Object System.Collections.Generic.List[string]
$script:YtDlpVersion = ''
$script:Metadata = $null
$script:ChannelUrl = ''
$script:ThumbnailUrl = ''
$script:ThumbnailPreviewDirectory = ''
$script:ReadyStatus = 'Paste a music or video link to get started.'
$script:CurrentProcess = $null
$script:CurrentKind = ''
$script:CurrentJob = $null
$script:Jobs = @()
$script:JobIndex = 0
$script:Cancelled = $false
$script:UiBusy = $false
$script:MusicLinkClient = $null
$script:MusicLinkTask = $null
$script:MusicLookupStage = ''
$script:SourceMusicUrl = ''
$script:SourceTrack = $null
$script:MatchedYouTubeTitle = ''
$script:MusicSearchMode = ''
$script:AudioItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:SubtitleItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:SuppressAudioCheckSync = $false
$script:TrimClips = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:TrimStreamUrl = ''
$script:TrimStreamForUrl = ''
$script:TrimDuration = 0.0
$script:TrimIsPlaying = $false
$script:TrimSuppressSliderSync = $false
$script:TrimStreamOutput = New-Object System.Collections.Generic.List[string]
$script:TrimIsDraggingSeek = $false
$script:TrimStreamFailedForUrl = ''
$script:TrimPreviewDirectory = ''
$script:TrimPreviewFilePath = ''
$script:MergeTempDirectory = ''
$script:ThumbClient = $null
$script:ThumbTask = $null
$script:OEmbedClient = $null
$script:OEmbedTask = $null
$script:ThumbnailLoadedForUrl = ''
$script:LastLyricsText = ''
$script:LastLyricsFolder = ''
$script:LastLyricsBaseName = ''
$script:DownloadStartTime = [DateTime]::MinValue
$script:ActiveDownloadFolder = ''
$script:HistoryItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:HistoryFilteredItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:HistoryFilter = 'All'
$localAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
$script:HistoryFilePath = Join-Path $localAppData 'TubeMon\history.json'
$legacyHistoryPath = Join-Path $localAppData 'MediaDesk\history.json'
if (-not (Test-Path -LiteralPath $script:HistoryFilePath) -and (Test-Path -LiteralPath $legacyHistoryPath)) {
    try {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $script:HistoryFilePath))
        Copy-Item -LiteralPath $legacyHistoryPath -Destination $script:HistoryFilePath -Force
    } catch { }
}
$script:ActiveHistoryItem = $null
$script:PausedState = $null
$script:RetryState = $null
$script:IsPausing = $false
$script:PendingVideoBitrateMbps = 0.0
$script:AsFilePath = ''
$script:AsDuration = 0.0
$script:AsCoverTempPath = ''
$script:AsTrimClips = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:AsIsPlaying = $false
$script:AsIsDraggingSeek = $false
$script:AsSuppressSliderSync = $false
$script:AsSearchResults = @()
$script:VsFilePath = ''
$script:VsSourceBitrateKbps = 0
$script:VsSuppressBitrateSync = $false
$script:TrimLocalVideoPath = ''

function Write-Diagnostic {
    param([string]$Text)
    try {
        [System.IO.File]::AppendAllText($script:DiagnosticLogPath, ('[{0}] {1}{2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Text, [Environment]::NewLine))
    } catch { }
}

trap {
    $record = $_
    Write-Diagnostic ('Unhandled PowerShell error: ' + $record.ToString() + ' | ' + [string]$record.ScriptStackTrace)
    try { [System.Windows.MessageBox]::Show([string]$record.Exception.Message, 'TubeMon — Error', 'OK', 'Error') | Out-Null } catch { }
    break
}

$runnerSource = @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Text;

namespace MpvYoutubeDownloader {
    public sealed class OutputLine {
        public string Stream { get; private set; }
        public string Text { get; private set; }
        public OutputLine(string stream, string text) { Stream = stream; Text = text; }
    }

    public sealed class ProcessRunner : IDisposable {
        private readonly ConcurrentQueue<OutputLine> output = new ConcurrentQueue<OutputLine>();
        private Process process;

        public void Start(string fileName, string arguments, string workingDirectory) {
            var info = new ProcessStartInfo();
            info.FileName = fileName;
            info.Arguments = arguments;
            info.WorkingDirectory = workingDirectory;
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardOutput = true;
            info.RedirectStandardError = true;
            info.StandardOutputEncoding = new UTF8Encoding(false);
            info.StandardErrorEncoding = new UTF8Encoding(false);
            process = new Process();
            process.StartInfo = info;
            process.OutputDataReceived += (sender, args) => {
                if (args.Data != null) output.Enqueue(new OutputLine("out", args.Data));
            };
            process.ErrorDataReceived += (sender, args) => {
                if (args.Data != null) output.Enqueue(new OutputLine("err", args.Data));
            };
            if (!process.Start()) throw new InvalidOperationException("yt-dlp did not start.");
            process.BeginOutputReadLine();
            process.BeginErrorReadLine();
        }

        public bool HasExited { get { return process != null && process.HasExited; } }
        public int ExitCode { get { return process.ExitCode; } }
        public int ProcessId { get { return process == null ? 0 : process.Id; } }

        public OutputLine[] Drain() {
            var lines = new List<OutputLine>();
            OutputLine line;
            while (output.TryDequeue(out line)) lines.Add(line);
            return lines.ToArray();
        }

        public void WaitForExit() { if (process != null) process.WaitForExit(); }
        public void Kill() {
            if (process == null) return;
            try {
                if (!process.HasExited) {
                    var tk = new ProcessStartInfo("taskkill.exe", "/PID " + process.Id + " /T /F");
                    tk.UseShellExecute = false;
                    tk.CreateNoWindow = true;
                    using (var kp = Process.Start(tk)) {
                        if (kp != null) kp.WaitForExit(1500);
                    }
                }
            } catch { }
            try { if (!process.HasExited) process.Kill(); } catch { }
        }
        public void Dispose() { if (process != null) { process.Dispose(); process = null; } }
    }

    public sealed class SelectableItem : INotifyPropertyChanged {
        private bool isChecked;
        public event PropertyChangedEventHandler PropertyChanged;
        public event EventHandler CheckChanged;

        public bool IsChecked {
            get { return isChecked; }
            set {
                if (isChecked == value) return;
                isChecked = value;
                var pc = PropertyChanged;
                if (pc != null) pc(this, new PropertyChangedEventArgs("IsChecked"));
                var cc = CheckChanged;
                if (cc != null) cc(this, EventArgs.Empty);
            }
        }

        public string Label { get; set; }
        public string SubLabel { get; set; }
        public string Badge { get; set; }
        public string Language { get; set; }
        public string Name { get; set; }
        public string FormatId { get; set; }
        public string Codec { get; set; }
        public string Size { get; set; }
        public string Code { get; set; }
        public bool Manual { get; set; }
        public bool Automatic { get; set; }
        public string Source { get; set; }
    }

    public sealed class TrimClip : INotifyPropertyChanged {
        private string indexLabel;
        public event PropertyChangedEventHandler PropertyChanged;

        public string IndexLabel {
            get { return indexLabel; }
            set {
                if (indexLabel == value) return;
                indexLabel = value;
                var pc = PropertyChanged;
                if (pc != null) pc(this, new PropertyChangedEventArgs("IndexLabel"));
            }
        }
        public double StartSeconds { get; set; }
        public double EndSeconds { get; set; }
        public string StartFormatted { get; set; }
        public string EndFormatted { get; set; }
        public string RangeText { get; set; }
        public string DurationText { get; set; }
    }

    public sealed class HistoryItem : INotifyPropertyChanged {
        private string status;
        private string progressText;
        private bool canRetry;
        private string actionLabel;
        public event PropertyChangedEventHandler PropertyChanged;

        private void Raise(string name) {
            var pc = PropertyChanged;
            if (pc != null) pc(this, new PropertyChangedEventArgs(name));
        }

        public string Id { get; set; }
        public string Title { get; set; }
        public string Url { get; set; }
        public string FormatLabel { get; set; }
        public string Folder { get; set; }
        public string Timestamp { get; set; }
        public string[] JobArguments { get; set; }

        public string Status {
            get { return status; }
            set { if (status != value) { status = value; Raise("Status"); } }
        }
        public string ProgressText {
            get { return progressText; }
            set { if (progressText != value) { progressText = value; Raise("ProgressText"); } }
        }
        public bool CanRetry {
            get { return canRetry; }
            set { if (canRetry != value) { canRetry = value; Raise("CanRetry"); } }
        }
        public string ActionLabel {
            get { return actionLabel; }
            set { if (actionLabel != value) { actionLabel = value; Raise("ActionLabel"); } }
        }
    }
}
'@
Add-Type -TypeDefinition $runnerSource -Language CSharp -ErrorAction Stop

# ---------------------------------------------------------------------------
# Glassmorphic Gradient Themes
# ---------------------------------------------------------------------------
$script:Themes = [ordered]@{
    'Midnight · Violet' = @{
        Canvas        = '#0A0914'
        CanvasGrad2   = '#131029'
        Sidebar       = '#100E1E'
        Card          = '#D9171429'
        CardAlt       = '#D91E1A33'
        Field         = '#231E3B'
        FieldHover    = '#2E284D'
        Border        = '#33FFFFFF'
        GlassBorder   = '#26FFFFFF'
        Text          = '#F7F5FF'
        Muted         = '#A79EC7'
        Accent        = '#8B5CF6'
        Accent2       = '#3B82F6'
        AccentHover   = '#A78BFA'
        AccentSoft    = '#302359'
        Selected      = '#2D2152'
        Footer        = '#E0110E20'
        Danger        = '#FB7185'
        Success       = '#34D399'
        BadgeBg       = '#2C244A'
    }
    'Clean · Light' = @{
        Canvas        = '#EEF2FA'
        CanvasGrad2   = '#E0EAFF'
        Sidebar       = '#F7F9FF'
        Card          = '#EFFFFFFF'
        CardAlt       = '#F4F7FE'
        Field         = '#EEF2FA'
        FieldHover    = '#E2E9F7'
        Border        = '#CFD9EE'
        GlassBorder   = '#FFFFFF'
        Text          = '#142038'
        Muted         = '#607091'
        Accent        = '#6366F1'
        Accent2       = '#3B82F6'
        AccentHover   = '#4F46E5'
        AccentSoft    = '#E8EDFF'
        Selected      = '#E6EEFF'
        Footer        = '#F2FFFFFF'
        Danger        = '#DC2626'
        Success       = '#059669'
        BadgeBg       = '#E6ECFA'
    }
    'Ocean · Blue' = @{
        Canvas        = '#07111D'
        CanvasGrad2   = '#0D2136'
        Sidebar       = '#0A1624'
        Card          = '#D9112134'
        CardAlt       = '#D9162B42'
        Field         = '#19304A'
        FieldHover    = '#213D5E'
        Border        = '#2AFFFFFF'
        GlassBorder   = '#22FFFFFF'
        Text          = '#ECF7FF'
        Muted         = '#8BB0CF'
        Accent        = '#0EA5E9'
        Accent2       = '#22D3EE'
        AccentHover   = '#38BDF8'
        AccentSoft    = '#103552'
        Selected      = '#123857'
        Footer        = '#E00B1828'
        Danger        = '#FB7185'
        Success       = '#2DD4BF'
        BadgeBg       = '#1B3552'
    }
    'Forest · Emerald' = @{
        Canvas        = '#07130F'
        CanvasGrad2   = '#0F261E'
        Sidebar       = '#0B1A15'
        Card          = '#D912241D'
        CardAlt       = '#D9172E25'
        Field         = '#1A362C'
        FieldHover    = '#224639'
        Border        = '#26FFFFFF'
        GlassBorder   = '#20FFFFFF'
        Text          = '#EEFAF4'
        Muted         = '#8AB3A1'
        Accent        = '#10B981'
        Accent2       = '#06B6D4'
        AccentHover   = '#34D399'
        AccentSoft    = '#113A2D'
        Selected      = '#133F31'
        Footer        = '#E00B1B16'
        Danger        = '#FB7185'
        Success       = '#34D399'
        BadgeBg       = '#1B3A2F'
    }
    'Sunset · Rose' = @{
        Canvas        = '#120A14'
        CanvasGrad2   = '#28132B'
        Sidebar       = '#180E1B'
        Card          = '#D9241427'
        CardAlt       = '#D92D1A31'
        Field         = '#361E3B'
        FieldHover    = '#45274B'
        Border        = '#2AFFFFFF'
        GlassBorder   = '#22FFFFFF'
        Text          = '#FFF1F7'
        Muted         = '#C49BB8'
        Accent        = '#EC4899'
        Accent2       = '#8B5CF6'
        AccentHover   = '#F472B6'
        AccentSoft    = '#471B3A'
        Selected      = '#441B36'
        Footer        = '#E0190E1C'
        Danger        = '#FB7185'
        Success       = '#34D399'
        BadgeBg       = '#3A203E'
    }
}

$script:BrushConverter = New-Object System.Windows.Media.BrushConverter
function ConvertTo-Brush {
    param([string]$Hex)
    $brush = $script:BrushConverter.ConvertFromString($Hex)
    if ($brush.CanFreeze) { $brush.Freeze() }
    return $brush
}

function New-LinearGradBrush {
    param([string]$Hex1, [string]$Hex2, [double]$X1 = 0, [double]$Y1 = 0, [double]$X2 = 1, [double]$Y2 = 1)
    [System.Windows.Media.Color]$c1 = [System.Windows.Media.ColorConverter]::ConvertFromString($Hex1)
    [System.Windows.Media.Color]$c2 = [System.Windows.Media.ColorConverter]::ConvertFromString($Hex2)
    $gb = New-Object System.Windows.Media.LinearGradientBrush
    $gb.StartPoint = New-Object System.Windows.Point($X1, $Y1)
    $gb.EndPoint = New-Object System.Windows.Point($X2, $Y2)
    [void]$gb.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c1, 0.0)))
    [void]$gb.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c2, 1.0)))
    if ($gb.CanFreeze) { $gb.Freeze() }
    return [System.Windows.Media.Brush]$gb
}

function Apply-UiTheme {
    param([string]$ThemeName)
    if (-not $script:Themes.Contains($ThemeName)) { return }
    $palette = $script:Themes[$ThemeName]
    $script:CurrentThemeName = $ThemeName
    $res = $script:Window.Resources
    foreach ($key in $palette.Keys) {
        $b = ConvertTo-Brush $palette[$key]
        $res[$key + 'Brush'] = $b
    }
    $gCanvas = New-LinearGradBrush $palette['Canvas'] $palette['CanvasGrad2'] 0 0 1 1
    $gAccent = New-LinearGradBrush $palette['Accent'] $palette['Accent2'] 0 0 1 0
    $gHover  = New-LinearGradBrush $palette['AccentHover'] $palette['Accent'] 0 0 1 0
    $gHero   = New-LinearGradBrush $palette['AccentSoft'] $palette['Card'] 0 0 0.7 1
    $res['CanvasGradientBrush'] = $gCanvas
    $res['AccentGradientBrush'] = $gAccent
    $res['AccentGradientHoverBrush'] = $gHover
    $res['HeroCardGradientBrush'] = $gHero
}

# ---------------------------------------------------------------------------
# Modern WPF XAML Definition
# ---------------------------------------------------------------------------
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="TubeMon"
        Width="1180" Height="740"
        MinWidth="1000" MinHeight="650"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        Foreground="{DynamicResource TextBrush}"
        FontFamily="Segoe UI"
        FontSize="13"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display">
    <Window.Resources>
        <!-- Slim ScrollBar -->
        <Style x:Key="SlimScrollThumb" TargetType="Thumb">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Thumb">
                        <Border Background="{DynamicResource GlassBorderBrush}" CornerRadius="3" Margin="2"/>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="ScrollBar">
            <Setter Property="Width" Value="7"/>
            <Setter Property="MinWidth" Value="7"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Track x:Name="PART_Track" IsDirectionReversed="True">
                            <Track.Thumb><Thumb Style="{StaticResource SlimScrollThumb}"/></Track.Thumb>
                        </Track>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Height" Value="7"/>
                    <Setter Property="MinHeight" Value="7"/>
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="Template">
                        <Setter.Value>
                            <ControlTemplate TargetType="ScrollBar">
                                <Track x:Name="PART_Track" IsDirectionReversed="False">
                                    <Track.Thumb><Thumb Style="{StaticResource SlimScrollThumb}"/></Track.Thumb>
                                </Track>
                            </ControlTemplate>
                        </Setter.Value>
                    </Setter>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- Gradient Pill Primary Button -->
        <Style x:Key="PrimaryButton" TargetType="Button">
            <Setter Property="Background" Value="{DynamicResource AccentGradientBrush}"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="18,9"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="14" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentGradientHoverBrush}"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.86"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Secondary Surface Button -->
        <Style x:Key="SecondaryButton" TargetType="Button">
            <Setter Property="Background" Value="{DynamicResource FieldBrush}"/>
            <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource GlassBorderBrush}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="13,7"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="11" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource FieldHoverBrush}"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.84"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Small Ghost Chip Button -->
        <Style x:Key="ChipButton" TargetType="Button">
            <Setter Property="Background" Value="{DynamicResource BadgeBgBrush}"/>
            <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="10,4"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource FieldHoverBrush}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Window Chrome Icon Button -->
        <Style x:Key="ChromeBtn" TargetType="Button">
            <Setter Property="Width" Value="32"/>
            <Setter Property="Height" Value="28"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{DynamicResource MutedBrush}"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
            <Setter Property="FontSize" Value="10"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="8">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource FieldHoverBrush}"/>
                                <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Window Close Button -->
        <Style x:Key="ChromeCloseBtn" TargetType="Button" BasedOn="{StaticResource ChromeBtn}">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="8">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#E11D48"/>
                                <Setter Property="Foreground" Value="White"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Segmented Pill RadioButton (Mode / Tabs) -->
        <Style x:Key="SegmentPill" TargetType="RadioButton">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{DynamicResource MutedBrush}"/>
            <Setter Property="Padding" Value="13,6"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="9" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentGradientBrush}"/>
                                <Setter Property="Foreground" Value="White"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Floating Sidebar Nav Button -->
        <Style x:Key="NavButton" TargetType="RadioButton">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{DynamicResource MutedBrush}"/>
            <Setter Property="Padding" Value="12,10"/>
            <Setter Property="Margin" Value="0,2"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="11" Padding="{TemplateBinding Padding}">
                            <ContentPresenter VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource FieldBrush}"/>
                                <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentGradientBrush}"/>
                                <Setter Property="Foreground" Value="White"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Rounded TextBox -->
        <Style x:Key="ModernTextBox" TargetType="TextBox">
            <Setter Property="Background" Value="{DynamicResource FieldBrush}"/>
            <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
            <Setter Property="CaretBrush" Value="{DynamicResource AccentBrush}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource GlassBorderBrush}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="11,6"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="SelectionBrush" Value="{DynamicResource AccentBrush}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10">
                            <ScrollViewer x:Name="PART_ContentHost" Margin="0" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource AccentBrush}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Modern ComboBox -->
        <Style x:Key="ModernComboBox" TargetType="ComboBox">
            <Setter Property="Background" Value="{DynamicResource FieldBrush}"/>
            <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource GlassBorderBrush}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton x:Name="ToggleButton"
                                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                                          Focusable="False" ClickMode="Press"
                                          Background="{TemplateBinding Background}"
                                          BorderBrush="{TemplateBinding BorderBrush}"
                                          BorderThickness="{TemplateBinding BorderThickness}">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10">
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="26"/>
                                                </Grid.ColumnDefinitions>
                                                <TextBlock Grid.Column="1" Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="9.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Grid>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource FieldHoverBrush}"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter x:Name="ContentSite" IsHitTestVisible="False"
                                              Content="{TemplateBinding SelectionBoxItem}"
                                              ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                              Margin="11,0,28,0" VerticalAlignment="Center" HorizontalAlignment="Left"
                                              TextElement.Foreground="{TemplateBinding Foreground}"/>
                            <Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="None">
                                <Border Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Margin="0,4,0,0" Padding="4"
                                        MinWidth="{TemplateBinding ActualWidth}" MaxHeight="260">
                                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                                        <StackPanel IsItemsHost="True"/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Setter Property="ItemContainerStyle">
                <Setter.Value>
                    <Style TargetType="ComboBoxItem">
                        <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
                        <Setter Property="Padding" Value="9,7"/>
                        <Setter Property="Cursor" Value="Hand"/>
                        <Setter Property="Template">
                            <Setter.Value>
                                <ControlTemplate TargetType="ComboBoxItem">
                                    <Border x:Name="bd" Background="Transparent" CornerRadius="7" Padding="{TemplateBinding Padding}">
                                        <ContentPresenter/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsHighlighted" Value="True">
                                            <Setter TargetName="bd" Property="Background" Value="{DynamicResource FieldHoverBrush}"/>
                                        </Trigger>
                                        <Trigger Property="IsSelected" Value="True">
                                            <Setter TargetName="bd" Property="Background" Value="{DynamicResource SelectedBrush}"/>
                                            <Setter Property="FontWeight" Value="SemiBold"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Setter.Value>
                        </Setter>
                    </Style>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Toggle Switch -->
        <Style x:Key="ToggleSwitch" TargetType="CheckBox">
            <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Background="Transparent">
                            <Grid Width="34" Height="18" Margin="0,0,8,0">
                                <Border x:Name="track" Background="{DynamicResource FieldHoverBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="9"/>
                                <Ellipse x:Name="thumb" Width="12" Height="12" Fill="{DynamicResource MutedBrush}" HorizontalAlignment="Left" Margin="3,0,0,0"/>
                            </Grid>
                            <ContentPresenter VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="track" Property="Background" Value="{DynamicResource AccentGradientBrush}"/>
                                <Setter TargetName="track" Property="BorderThickness" Value="0"/>
                                <Setter TargetName="thumb" Property="Fill" Value="White"/>
                                <Setter TargetName="thumb" Property="HorizontalAlignment" Value="Right"/>
                                <Setter TargetName="thumb" Property="Margin" Value="0,0,3,0"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Row CheckBox -->
        <Style x:Key="RowCheckBox" TargetType="CheckBox">
            <Setter Property="Foreground" Value="{DynamicResource TextBrush}"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <Border x:Name="row" Background="Transparent" CornerRadius="8" Padding="8,6" Margin="0,1">
                            <StackPanel Orientation="Horizontal">
                                <Border x:Name="box" Width="16" Height="16" CornerRadius="4.5" Background="{DynamicResource FieldBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" Margin="0,0,9,0" VerticalAlignment="Center">
                                    <TextBlock x:Name="chk" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="9.5" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0"/>
                                </Border>
                                <ContentPresenter VerticalAlignment="Center"/>
                            </StackPanel>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="row" Property="Background" Value="{DynamicResource FieldHoverBrush}"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="box" Property="Background" Value="{DynamicResource AccentGradientBrush}"/>
                                <Setter TargetName="box" Property="BorderThickness" Value="0"/>
                                <Setter TargetName="chk" Property="Opacity" Value="1"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Modern Glowing Slider -->
        <Style TargetType="Slider">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Slider">
                        <Grid VerticalAlignment="Center" Height="22">
                            <Border Height="5" CornerRadius="2.5" Background="{DynamicResource FieldHoverBrush}" VerticalAlignment="Center"/>
                            <Track x:Name="PART_Track">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton Command="Slider.DecreaseLarge" Focusable="False">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Height="5" CornerRadius="2.5" Background="{DynamicResource AccentGradientBrush}" VerticalAlignment="Center"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.DecreaseRepeatButton>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton Command="Slider.IncreaseLarge" Focusable="False">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Height="5" Background="Transparent"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.IncreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Width="14" Height="14">
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Ellipse x:Name="th" Fill="White" Stroke="{DynamicResource AccentBrush}" StrokeThickness="2.5"/>
                                                <ControlTemplate.Triggers>
                                                    <Trigger Property="IsMouseOver" Value="True">
                                                        <Setter TargetName="th" Property="StrokeThickness" Value="3.5"/>
                                                    </Trigger>
                                                </ControlTemplate.Triggers>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Opposite-side End Slider (fills from RIGHT edge to thumb) -->
        <Style x:Key="EndSlider" TargetType="Slider">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Slider">
                        <Grid VerticalAlignment="Center" Height="22">
                            <Border Height="5" CornerRadius="2.5" Background="{DynamicResource FieldHoverBrush}" VerticalAlignment="Center"/>
                            <Track x:Name="PART_Track">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton Command="Slider.DecreaseLarge" Focusable="False">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Height="5" Background="Transparent"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.DecreaseRepeatButton>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton Command="Slider.IncreaseLarge" Focusable="False">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Height="5" CornerRadius="2.5" Background="{DynamicResource AccentGradientBrush}" VerticalAlignment="Center"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.IncreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Width="14" Height="14">
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Ellipse x:Name="th" Fill="White" Stroke="{DynamicResource AccentBrush}" StrokeThickness="2.5"/>
                                                <ControlTemplate.Triggers>
                                                    <Trigger Property="IsMouseOver" Value="True">
                                                        <Setter TargetName="th" Property="StrokeThickness" Value="3.5"/>
                                                    </Trigger>
                                                </ControlTemplate.Triggers>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Gradient ProgressBar -->
        <Style x:Key="ModernProgressBar" TargetType="ProgressBar">
            <Setter Property="Height" Value="6"/>
            <Setter Property="Background" Value="{DynamicResource FieldBrush}"/>
            <Setter Property="Foreground" Value="{DynamicResource AccentGradientBrush}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ProgressBar">
                        <Grid>
                            <Border x:Name="PART_Track" Background="{TemplateBinding Background}" CornerRadius="3"/>
                            <Border x:Name="PART_Indicator" HorizontalAlignment="Left" Background="{TemplateBinding Foreground}" CornerRadius="3"/>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Glass Bento Card -->
        <Style x:Key="Card" TargetType="Border">
            <Setter Property="Background" Value="{DynamicResource CardBrush}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource GlassBorderBrush}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="16"/>
            <Setter Property="Padding" Value="15"/>
        </Style>
    </Window.Resources>

    <!-- OUTER ROUNDED FRAMELESS SHELL -->
    <Border CornerRadius="20" Background="{DynamicResource CanvasGradientBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" ClipToBounds="True">
        <Grid Margin="12">
            <Grid.RowDefinitions>
                <RowDefinition Height="38"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>

            <!-- MINIMAL CUSTOM TITLE BAR -->
            <Grid x:Name="TitleBarDrag" Grid.Row="0" Background="Transparent" Margin="4,0,2,8">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Border x:Name="AppLogoBadge" Width="28" Height="28" CornerRadius="8" Background="{DynamicResource AccentGradientBrush}" Margin="0,0,9,0" ClipToBounds="True">
                        <Grid>
                            <TextBlock x:Name="AppLogoFallback" Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            <Image x:Name="AppLogoImage" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
                        </Grid>
                    </Border>
                    <TextBlock Text="TubeMon" FontSize="13.5" FontWeight="Bold" Foreground="{DynamicResource TextBrush}" VerticalAlignment="Center"/>
                    <Border Background="{DynamicResource BadgeBgBrush}" CornerRadius="6" Padding="7,2" Margin="8,0,0,0" VerticalAlignment="Center">
                        <TextBlock Text="STUDIO" FontSize="9" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}"/>
                    </Border>
                </StackPanel>

                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                    <ComboBox x:Name="ThemeBox" Style="{StaticResource ModernComboBox}" Width="148" Height="28" FontSize="11.5" Margin="0,0,10,0"/>
                    <Button x:Name="WinMinBtn" Style="{StaticResource ChromeBtn}" Content="&#xE921;" ToolTip="Minimize"/>
                    <Button x:Name="WinMaxBtn" Style="{StaticResource ChromeBtn}" Content="&#xE922;" ToolTip="Maximize"/>
                    <Button x:Name="WinCloseBtn" Style="{StaticResource ChromeCloseBtn}" Content="&#xE8BB;" ToolTip="Close"/>
                </StackPanel>
            </Grid>

            <!-- BODY: FLOATING SIDEBAR + MAIN WORKSPACE -->
            <Grid Grid.Row="1">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="196"/>
                    <ColumnDefinition Width="12"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <!-- FLOATING GLASS SIDEBAR -->
                <Border Grid.Column="0" Style="{StaticResource Card}" Padding="12" CornerRadius="18">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <StackPanel Grid.Row="0">
                            <TextBlock Text="MENU" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource MutedBrush}" Margin="10,2,0,8"/>
                            <RadioButton x:Name="NavStudio" Style="{StaticResource NavButton}" IsChecked="True" GroupName="Nav">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE80F;" FontFamily="Segoe MDL2 Assets" FontSize="14" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Studio" VerticalAlignment="Center"/>
                                </StackPanel>
                            </RadioButton>
                            <RadioButton x:Name="NavVideo" Style="{StaticResource NavButton}" GroupName="Nav">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE714;" FontFamily="Segoe MDL2 Assets" FontSize="14" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Video Studio" VerticalAlignment="Center"/>
                                </StackPanel>
                            </RadioButton>
                            <RadioButton x:Name="NavAudioStudio" Style="{StaticResource NavButton}" GroupName="Nav">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE8D6;" FontFamily="Segoe MDL2 Assets" FontSize="14" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="Audio Studio" VerticalAlignment="Center"/>
                                </StackPanel>
                            </RadioButton>
                            <RadioButton x:Name="NavHistory" Style="{StaticResource NavButton}" GroupName="Nav">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock Text="&#xE81C;" FontFamily="Segoe MDL2 Assets" FontSize="14" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                    <TextBlock Text="History" VerticalAlignment="Center"/>
                                </StackPanel>
                            </RadioButton>
                        </StackPanel>

                        <!-- Settings Button (bottom of sidebar) -->
                        <RadioButton Grid.Row="2" x:Name="NavSettings" Style="{StaticResource NavButton}" GroupName="Nav" VerticalAlignment="Bottom" Margin="0,6,0,0">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock Text="&#xE713;" FontFamily="Segoe MDL2 Assets" FontSize="14" Margin="0,0,10,0" VerticalAlignment="Center"/>
                                <TextBlock Text="Settings" VerticalAlignment="Center"/>
                            </StackPanel>
                        </RadioButton>
                    </Grid>
                </Border>

                <!-- RIGHT WORKSPACE -->
                <Grid Grid.Column="2">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <!-- MAIN BENTO STUDIO VIEW (NO-SCROLL ALL-IN-ONE!) -->
                    <ScrollViewer x:Name="MainScroll" Grid.Row="0" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                        <StackPanel>
                            <!-- FLOATING OMNIBOX URL BAR -->
                            <Border x:Name="SourceCard" Background="{DynamicResource HeroCardGradientBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="22" Padding="6" Margin="0,0,0,12">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="Auto"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBlock Grid.Column="0" Text="&#xE71B;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center" Margin="14,0,8,0"/>
                                    <Grid Grid.Column="1">
                                        <TextBox x:Name="UrlBox" Background="Transparent" BorderThickness="0" Foreground="{DynamicResource TextBrush}" CaretBrush="{DynamicResource AccentBrush}" FontSize="13.5" Height="36" VerticalContentAlignment="Center"/>
                                        <TextBlock Text="Paste any link — YouTube, Bilibili, TikTok, Instagram, Spotify..." IsHitTestVisible="False" Foreground="{DynamicResource MutedBrush}" FontSize="13" VerticalAlignment="Center" Margin="2,0,0,0" Opacity="0.72">
                                            <TextBlock.Style>
                                                <Style TargetType="TextBlock">
                                                    <Setter Property="Visibility" Value="Collapsed"/>
                                                    <Style.Triggers>
                                                        <DataTrigger Binding="{Binding Text, ElementName=UrlBox}" Value="">
                                                            <Setter Property="Visibility" Value="Visible"/>
                                                        </DataTrigger>
                                                    </Style.Triggers>
                                                </Style>
                                            </TextBlock.Style>
                                        </TextBlock>
                                    </Grid>
                                    <Button x:Name="ClearUrlButton" Grid.Column="2" Style="{StaticResource ChipButton}" Height="30" Padding="10,0" Margin="6,0,0,0" ToolTip="Clear link box">
                                        <TextBlock Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" VerticalAlignment="Center"/>
                                    </Button>
                                    <Button x:Name="PasteButton" Grid.Column="3" Style="{StaticResource SecondaryButton}" Height="34" Padding="13,0" Margin="6,0,6,0" ToolTip="Paste from clipboard">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE77F;" FontFamily="Segoe MDL2 Assets" FontSize="12" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                            <TextBlock Text="Paste" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                    <Button x:Name="RefreshButton" Grid.Column="4" Style="{StaticResource PrimaryButton}" Height="34" Padding="18,0">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="12" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                            <TextBlock Text="Load" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                </Grid>
                            </Border>

                            <!-- HERO MEDIA BANNER CARD -->
                            <Border Style="{StaticResource Card}" Padding="14" Margin="0,0,0,12">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="284"/>
                                        <ColumnDefinition Width="16"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>

                                    <!-- 16:9 Thumbnail Hero -->
                                    <Border Grid.Column="0" Background="{DynamicResource FieldBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="13" Height="160" ClipToBounds="True">
                                        <Grid>
                                            <StackPanel x:Name="ThumbnailPlaceholder" HorizontalAlignment="Center" VerticalAlignment="Center">
                                                <TextBlock Text="&#xE714;" FontFamily="Segoe MDL2 Assets" FontSize="28" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" Opacity="0.45"/>
                                                <TextBlock Text="Paste a link to preview" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" Margin="0,6,0,0" Opacity="0.65"/>
                                            </StackPanel>
                                            <Image x:Name="ThumbnailPreviewImage" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
                                            <Button x:Name="HeroOnlinePreviewBtn" Style="{StaticResource ChipButton}" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="8" Padding="9,5" Opacity="0.92" ToolTip="Watch online in standalone window (0 storage)">
                                                <StackPanel Orientation="Horizontal">
                                                    <TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="10" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                                    <TextBlock Text="Watch" FontSize="11" VerticalAlignment="Center"/>
                                                </StackPanel>
                                            </Button>
                                        </Grid>
                                    </Border>

                                    <!-- Title + Mode Pills + Quality -->
                                    <StackPanel Grid.Column="2" VerticalAlignment="Center">
                                        <Grid Margin="0,0,0,8">
                                            <TextBlock Text="MEDIA DETAILS" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                            <Button x:Name="ChannelProfileButton" Style="{StaticResource ChipButton}" HorizontalAlignment="Right" IsEnabled="False" Padding="9,3">
                                                <StackPanel Orientation="Horizontal">
                                                    <TextBlock Text="&#xE77B;" FontFamily="Segoe MDL2 Assets" FontSize="10.5" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                                    <TextBlock x:Name="ChannelProfileText" Text="Open channel" FontSize="11" VerticalAlignment="Center"/>
                                                </StackPanel>
                                            </Button>
                                        </Grid>

                                        <!-- Editable Title -->
                                        <Grid Margin="0,0,0,12">
                                            <TextBox x:Name="TitleBox" Style="{StaticResource ModernTextBox}" FontSize="14.5" FontWeight="SemiBold" Height="38" ToolTip="Edit custom filename / title"/>
                                            <TextBlock Text="Video or song title (editable)..." IsHitTestVisible="False" Foreground="{DynamicResource MutedBrush}" FontSize="13.5" VerticalAlignment="Center" Margin="12,0,12,0" Opacity="0.55">
                                                <TextBlock.Style>
                                                    <Style TargetType="TextBlock">
                                                        <Setter Property="Visibility" Value="Collapsed"/>
                                                        <Style.Triggers>
                                                            <DataTrigger Binding="{Binding Text, ElementName=TitleBox}" Value="">
                                                                <Setter Property="Visibility" Value="Visible"/>
                                                            </DataTrigger>
                                                        </Style.Triggers>
                                                    </Style>
                                                </TextBlock.Style>
                                            </TextBlock>
                                        </Grid>

                                        <!-- Quick Quality + Mode Row -->
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="Auto"/>
                                                <ColumnDefinition Width="12"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>

                                            <Border Grid.Column="0" Background="{DynamicResource FieldBrush}" CornerRadius="10" Padding="3" VerticalAlignment="Center">
                                                <StackPanel Orientation="Horizontal">
                                                    <RadioButton x:Name="ModeVideoBtn" Style="{StaticResource SegmentPill}" Content="Video" IsChecked="True" GroupName="QuickMode"/>
                                                    <RadioButton x:Name="ModeAudioBtn" Style="{StaticResource SegmentPill}" Content="Audio" GroupName="QuickMode"/>
                                                </StackPanel>
                                            </Border>

                                            <ComboBox x:Name="VideoQualityBox" Grid.Column="2" Style="{StaticResource ModernComboBox}" Height="36">
                                                <ComboBox.ItemTemplate>
                                                    <DataTemplate>
                                                        <TextBlock Text="{Binding Label}" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis"/>
                                                    </DataTemplate>
                                                </ComboBox.ItemTemplate>
                                            </ComboBox>
                                        </Grid>
                                    </StackPanel>
                                </Grid>
                            </Border>

                            <!-- 3-COLUMN BENTO GRID (NO SCROLLING!) -->
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="1.22*"/>
                                    <ColumnDefinition Width="12"/>
                                    <ColumnDefinition Width="1*"/>
                                    <ColumnDefinition Width="12"/>
                                    <ColumnDefinition Width="0.95*"/>
                                </Grid.ColumnDefinitions>

                                <!-- COL 1: TABBED AUDIO & SUBTITLES -->
                                <Border x:Name="AudioCard" Grid.Column="0" Style="{StaticResource Card}">
                                    <Grid>
                                        <Grid.RowDefinitions>
                                            <RowDefinition Height="Auto"/>
                                            <RowDefinition Height="*"/>
                                        </Grid.RowDefinitions>

                                        <Grid Grid.Row="0" Margin="0,0,0,10">
                                            <Border Background="{DynamicResource FieldBrush}" CornerRadius="10" Padding="3" HorizontalAlignment="Left">
                                                <StackPanel Orientation="Horizontal">
                                                    <RadioButton x:Name="TabAudioBtn" Style="{StaticResource SegmentPill}" Content="Audio" IsChecked="True" GroupName="TrackTabs" Padding="10,4"/>
                                                    <RadioButton x:Name="TabSubsBtn" Style="{StaticResource SegmentPill}" Content="Subtitles" GroupName="TrackTabs" Padding="10,4"/>
                                                    <RadioButton x:Name="TabLyricsBtn" Style="{StaticResource SegmentPill}" Content="Lyrics" GroupName="TrackTabs" Padding="10,4"/>
                                                </StackPanel>
                                            </Border>
                                        </Grid>

                                        <!-- Audio Tab Panel -->
                                        <Grid x:Name="AudioTabPanel" Grid.Row="1">
                                            <Grid.RowDefinitions>
                                                <RowDefinition Height="Auto"/>
                                                <RowDefinition Height="*"/>
                                            </Grid.RowDefinitions>
                                            <StackPanel Grid.Row="0" Orientation="Horizontal" Margin="0,0,0,8">
                                                <Button x:Name="AudioSelectAllButton" Style="{StaticResource ChipButton}" Content="All" Margin="0,0,5,0"/>
                                                <Button x:Name="AudioClearButton" Style="{StaticResource ChipButton}" Content="Clear" Margin="0,0,10,0"/>
                                                <CheckBox x:Name="AudioNoAudioCheck" Style="{StaticResource ToggleSwitch}" Content="Mute"/>
                                            </StackPanel>
                                            <Border Grid.Row="1" Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Padding="4" Height="162">
                                                <Grid>
                                                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                                                        <ItemsControl x:Name="AudioTracksList">
                                                            <ItemsControl.ItemTemplate>
                                                                <DataTemplate>
                                                                    <CheckBox Style="{StaticResource RowCheckBox}" IsChecked="{Binding IsChecked, Mode=TwoWay}">
                                                                        <TextBlock Text="{Binding Label}" FontSize="11.5" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis"/>
                                                                    </CheckBox>
                                                                </DataTemplate>
                                                            </ItemsControl.ItemTemplate>
                                                        </ItemsControl>
                                                    </ScrollViewer>
                                                    <TextBlock x:Name="AudioEmptyHint" Text="No audio tracks yet." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.7"/>
                                                </Grid>
                                            </Border>
                                        </Grid>

                                        <!-- Subtitles Tab Panel -->
                                        <Grid x:Name="SubsTabPanel" Grid.Row="1" Visibility="Collapsed">
                                            <Grid.RowDefinitions>
                                                <RowDefinition Height="Auto"/>
                                                <RowDefinition Height="*"/>
                                            </Grid.RowDefinitions>
                                            <Grid Grid.Row="0" Margin="0,0,0,8">
                                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Left">
                                                    <Button x:Name="SubtitleSelectAllButton" Style="{StaticResource ChipButton}" Content="All" Margin="0,0,5,0"/>
                                                    <Button x:Name="SubtitleClearButton" Style="{StaticResource ChipButton}" Content="Clear"/>
                                                </StackPanel>
                                                <Button x:Name="QuickSubDownloadBtn" Style="{StaticResource ChipButton}" HorizontalAlignment="Right" Padding="9,3" ToolTip="Download selected subtitle(s) only" IsEnabled="False">
                                                    <StackPanel Orientation="Horizontal">
                                                        <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="10.5" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                                        <TextBlock Text="Download" FontSize="10.5" VerticalAlignment="Center"/>
                                                    </StackPanel>
                                                </Button>
                                            </Grid>
                                            <Border Grid.Row="1" Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Padding="4" Height="162">
                                                <Grid>
                                                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                                                        <ItemsControl x:Name="SubtitlesList">
                                                            <ItemsControl.ItemTemplate>
                                                                <DataTemplate>
                                                                    <CheckBox Style="{StaticResource RowCheckBox}" IsChecked="{Binding IsChecked, Mode=TwoWay}">
                                                                        <TextBlock Text="{Binding Label}" FontSize="11.5" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis"/>
                                                                    </CheckBox>
                                                                </DataTemplate>
                                                            </ItemsControl.ItemTemplate>
                                                        </ItemsControl>
                                                    </ScrollViewer>
                                                    <TextBlock x:Name="SubtitlesEmptyHint" Text="No subtitles loaded." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.7"/>
                                                </Grid>
                                            </Border>
                                        </Grid>

                                        <!-- Lyrics Tab Panel -->
                                        <Grid x:Name="LyricsTabPanel" Grid.Row="1" Visibility="Collapsed">
                                            <Grid.RowDefinitions>
                                                <RowDefinition Height="Auto"/>
                                                <RowDefinition Height="*"/>
                                            </Grid.RowDefinitions>
                                            <StackPanel Grid.Row="0" Orientation="Horizontal" Margin="0,0,0,7">
                                                <CheckBox x:Name="DownloadLyricsCheck" Style="{StaticResource ToggleSwitch}" Content="Save file" IsChecked="False" Margin="0,0,9,0"/>
                                                <CheckBox x:Name="EmbedLyricsCheck" Style="{StaticResource ToggleSwitch}" Content="Embed" IsChecked="False"/>
                                            </StackPanel>
                                            <Border Grid.Row="1" Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Padding="8,6" Height="162">
                                                <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="0,0,2,0">
                                                    <StackPanel x:Name="LyricsOptionsPanel" Margin="0,0,0,6">
                                                        <CheckBox x:Name="LyricsWordSyncCheck" Style="{StaticResource ToggleSwitch}" Content="Word-by-word sync (.lrc)" IsChecked="True" Margin="0,1,0,5"/>
                                                        <CheckBox x:Name="LyricsPlainCheck" Style="{StaticResource ToggleSwitch}" Content="Plain text fallback (.txt)" IsChecked="True" Margin="0,1,0,7"/>
                                                        <Border Height="1" Background="{DynamicResource GlassBorderBrush}" Opacity="0.5" Margin="0,0,0,6"/>
                                                        <TextBlock Text="PUBLIC SOURCES (TRIED IN ORDER)" FontSize="9" FontWeight="Bold" Foreground="{DynamicResource MutedBrush}" Margin="0,0,0,5"/>
                                                        <CheckBox x:Name="SrcLyricsPlusCheck" Style="{StaticResource ToggleSwitch}" IsChecked="True" Margin="0,1,0,5">
                                                            <StackPanel Orientation="Horizontal">
                                                                <TextBlock Text="LyricsPlus" FontSize="11.5" Foreground="{DynamicResource TextBrush}"/>
                                                                <Border Background="{DynamicResource AccentSoftBrush}" CornerRadius="4" Padding="5,1" Margin="6,0,0,0">
                                                                    <TextBlock Text="WORD" FontSize="8.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}"/>
                                                                </Border>
                                                            </StackPanel>
                                                        </CheckBox>
                                                        <CheckBox x:Name="SrcLrclibCheck" Style="{StaticResource ToggleSwitch}" IsChecked="True" Margin="0,1,0,5">
                                                            <StackPanel Orientation="Horizontal">
                                                                <TextBlock Text="LRCLIB" FontSize="11.5" Foreground="{DynamicResource TextBrush}"/>
                                                                <Border Background="{DynamicResource BadgeBgBrush}" CornerRadius="4" Padding="5,1" Margin="6,0,0,0">
                                                                    <TextBlock Text="LRC" FontSize="8.5" FontWeight="Bold" Foreground="{DynamicResource MutedBrush}"/>
                                                                </Border>
                                                            </StackPanel>
                                                        </CheckBox>
                                                        <CheckBox x:Name="SrcKugouCheck" Style="{StaticResource ToggleSwitch}" IsChecked="True" Margin="0,1,0,5">
                                                            <StackPanel Orientation="Horizontal">
                                                                <TextBlock Text="KuGou" FontSize="11.5" Foreground="{DynamicResource TextBrush}"/>
                                                                <Border Background="{DynamicResource BadgeBgBrush}" CornerRadius="4" Padding="5,1" Margin="6,0,0,0">
                                                                    <TextBlock Text="LRC" FontSize="8.5" FontWeight="Bold" Foreground="{DynamicResource MutedBrush}"/>
                                                                </Border>
                                                            </StackPanel>
                                                        </CheckBox>
                                                        <CheckBox x:Name="SrcLyricsOvhCheck" Style="{StaticResource ToggleSwitch}" IsChecked="True" Margin="0,1,0,5">
                                                            <StackPanel Orientation="Horizontal">
                                                                <TextBlock Text="lyrics.ovh" FontSize="11.5" Foreground="{DynamicResource TextBrush}"/>
                                                                <Border Background="{DynamicResource BadgeBgBrush}" CornerRadius="4" Padding="5,1" Margin="6,0,0,0">
                                                                    <TextBlock Text="PLAIN" FontSize="8.5" FontWeight="Bold" Foreground="{DynamicResource MutedBrush}"/>
                                                                </Border>
                                                            </StackPanel>
                                                        </CheckBox>
                                                        <TextBlock x:Name="LyricsStatusText" Text="Enable Save file or Embed above." FontSize="10.5" Foreground="{DynamicResource MutedBrush}" TextWrapping="Wrap" Margin="0,4,0,4"/>
                                                    </StackPanel>
                                                </ScrollViewer>
                                            </Border>
                                        </Grid>
                                    </Grid>
                                </Border>

                                <!-- COL 2: FORMAT & OPTIONS -->
                                <Border x:Name="OutputCard" Grid.Column="2" Style="{StaticResource Card}">
                                    <StackPanel>
                                        <TextBlock Text="FORMAT &amp; OPTIONS" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,2,0,12"/>

                                        <Grid Margin="0,0,0,8">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="74"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Video" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="ContainerBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="30" FontSize="12"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,7">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="74"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="V-Bitrate" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="VideoBitrateBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="28" FontSize="11.5"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,7">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="74"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Audio" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="AudioFormatBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="28" FontSize="11.5"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,10">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="74"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="A-Bitrate" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="AudioQualityBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="28" FontSize="11.5"/>
                                        </Grid>

                                        <CheckBox x:Name="EmbedSubsCheck" Style="{StaticResource ToggleSwitch}" Content="Embed subtitles" IsChecked="True" Margin="0,0,0,8"/>
                                        <CheckBox x:Name="EmbedThumbnailCheck" Style="{StaticResource ToggleSwitch}" Content="Embed cover art" IsChecked="True" Margin="0,0,0,9"/>

                                        <Grid Margin="0,0,0,8">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="84"/>
                                                <ColumnDefinition Width="32"/>
                                            </Grid.ColumnDefinitions>
                                            <CheckBox x:Name="DownloadThumbnailCheck" Grid.Column="0" Style="{StaticResource ToggleSwitch}" Content="Save thumb" IsEnabled="False"/>
                                            <ComboBox x:Name="ThumbnailFormatBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="26" FontSize="11" IsEnabled="False"/>
                                            <Button x:Name="QuickThumbDownloadBtn" Grid.Column="2" Style="{StaticResource SecondaryButton}" Height="26" Width="28" Padding="0" Margin="4,0,0,0" HorizontalAlignment="Right" ToolTip="Download thumbnail only" IsEnabled="False">
                                                <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="11.5" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Button>
                                        </Grid>
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="84"/>
                                                <ColumnDefinition Width="32"/>
                                            </Grid.ColumnDefinitions>
                                            <CheckBox x:Name="DownloadProfileImageCheck" Grid.Column="0" Style="{StaticResource ToggleSwitch}" Content="Save avatar" IsEnabled="False"/>
                                            <ComboBox x:Name="ProfileImageFormatBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="26" FontSize="11" IsEnabled="False"/>
                                            <Button x:Name="QuickAvatarDownloadBtn" Grid.Column="2" Style="{StaticResource SecondaryButton}" Height="26" Width="28" Padding="0" Margin="4,0,0,0" HorizontalAlignment="Right" ToolTip="Download channel avatar only" IsEnabled="False">
                                                <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="11.5" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                            </Button>
                                        </Grid>
                                    </StackPanel>
                                </Border>

                                <!-- COL 3: TRIM & SAVE LOCATION -->
                                <StackPanel Grid.Column="4">
                                    <Border x:Name="VideoCard" Style="{StaticResource Card}" Margin="0,0,0,12">
                                        <StackPanel>
                                            <TextBlock Text="QUICK TRIM" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,2,0,10"/>
                                            <Grid Margin="0,0,0,10">
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="8"/>
                                                    <ColumnDefinition Width="*"/>
                                                </Grid.ColumnDefinitions>
                                                <StackPanel Grid.Column="0">
                                                    <TextBlock Text="Start" FontSize="11" Foreground="{DynamicResource MutedBrush}" Margin="2,0,0,3"/>
                                                    <Grid>
                                                        <TextBox x:Name="TrimStartBox" Style="{StaticResource ModernTextBox}" Height="30" FontSize="12" FontFamily="Consolas" ToolTip="HH:MM:SS, MM:SS, or seconds (blank = start)"/>
                                                        <TextBlock Text="00:00:00" IsHitTestVisible="False" Foreground="{DynamicResource MutedBrush}" FontFamily="Consolas" FontSize="11.5" VerticalAlignment="Center" Margin="12,0,0,0" Opacity="0.55">
                                                            <TextBlock.Style>
                                                                <Style TargetType="TextBlock">
                                                                    <Setter Property="Visibility" Value="Collapsed"/>
                                                                    <Style.Triggers>
                                                                        <DataTrigger Binding="{Binding Text, ElementName=TrimStartBox}" Value="">
                                                                            <Setter Property="Visibility" Value="Visible"/>
                                                                        </DataTrigger>
                                                                    </Style.Triggers>
                                                                </Style>
                                                            </TextBlock.Style>
                                                        </TextBlock>
                                                    </Grid>
                                                </StackPanel>
                                                <StackPanel Grid.Column="2">
                                                    <TextBlock Text="End" FontSize="11" Foreground="{DynamicResource MutedBrush}" Margin="2,0,0,3"/>
                                                    <Grid>
                                                        <TextBox x:Name="TrimEndBox" Style="{StaticResource ModernTextBox}" Height="30" FontSize="12" FontFamily="Consolas" ToolTip="HH:MM:SS, MM:SS, or seconds (blank = end)"/>
                                                        <TextBlock Text="00:00:00" IsHitTestVisible="False" Foreground="{DynamicResource MutedBrush}" FontFamily="Consolas" FontSize="11.5" VerticalAlignment="Center" Margin="12,0,0,0" Opacity="0.55">
                                                            <TextBlock.Style>
                                                                <Style TargetType="TextBlock">
                                                                    <Setter Property="Visibility" Value="Collapsed"/>
                                                                    <Style.Triggers>
                                                                        <DataTrigger Binding="{Binding Text, ElementName=TrimEndBox}" Value="">
                                                                            <Setter Property="Visibility" Value="Visible"/>
                                                                        </DataTrigger>
                                                                    </Style.Triggers>
                                                                </Style>
                                                            </TextBlock.Style>
                                                        </TextBlock>
                                                    </Grid>
                                                </StackPanel>
                                            </Grid>

                                            <Border x:Name="MainTrimQueueBar" Visibility="Collapsed" Background="{DynamicResource AccentSoftBrush}" BorderBrush="{DynamicResource AccentBrush}" BorderThickness="1" CornerRadius="9" Padding="8,6" Margin="0,0,0,8">
                                                <Grid>
                                                    <TextBlock x:Name="MainTrimQueueText" Text="" FontSize="11" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                                                    <Button x:Name="MainClearTrimBtn" Style="{StaticResource ChipButton}" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="9" Padding="6,3" HorizontalAlignment="Right" ToolTip="Clear queued clips"/>
                                                </Grid>
                                            </Border>

                                            <Button x:Name="MainOpenTrimBtn" Style="{StaticResource SecondaryButton}" Height="31" Content="Open Video Studio →"/>
                                        </StackPanel>
                                    </Border>

                                    <Border x:Name="SaveCard" Style="{StaticResource Card}">
                                        <StackPanel>
                                            <TextBlock Text="SAVE LOCATION" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,2,0,9"/>
                                            <TextBox x:Name="OutputFolderBox" Style="{StaticResource ModernTextBox}" FontSize="11.5" Height="32" Margin="0,0,0,8"/>
                                            <Grid>
                                                <Grid.ColumnDefinitions>
                                                    <ColumnDefinition Width="*"/>
                                                    <ColumnDefinition Width="8"/>
                                                    <ColumnDefinition Width="*"/>
                                                </Grid.ColumnDefinitions>
                                                <Button x:Name="BrowseOutputButton" Grid.Column="0" Style="{StaticResource SecondaryButton}" Height="30" Content="Browse"/>
                                                <Button x:Name="OpenFolderButton" Grid.Column="2" Style="{StaticResource SecondaryButton}" Height="30" Content="Open"/>
                                            </Grid>
                                        </StackPanel>
                                    </Border>
                                </StackPanel>
                            </Grid>
                        </StackPanel>
                    </ScrollViewer>

                    <!-- VIDEO & TRIM STUDIO VIEW -->
                    <ScrollViewer x:Name="TrimStudioView" Grid.Row="0" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                        <StackPanel>
                            <Grid Margin="0,0,0,12">
                                <StackPanel>
                                    <TextBlock Text="Video Studio" FontSize="19" FontWeight="Bold" Foreground="{DynamicResource TextBrush}"/>
                                    <TextBlock x:Name="TrimVideoTitle" Text="Load a video link to trim, or convert &amp; compress local videos." FontSize="12" Foreground="{DynamicResource MutedBrush}" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                                </StackPanel>
                                <Button x:Name="BackToStudioButton" Style="{StaticResource SecondaryButton}" HorizontalAlignment="Right" VerticalAlignment="Center" Height="32" Padding="13,0">
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock Text="&#xE72B;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                        <TextBlock Text="Back to Studio" VerticalAlignment="Center"/>
                                    </StackPanel>
                                </Button>
                            </Grid>

                            <!-- Shared Local Video Details Card (applies to BOTH Trim & Merge + Convert & Compress!) -->
                            <Border Style="{StaticResource Card}" Padding="13" Margin="0,0,0,12">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="Auto"/>
                                    </Grid.ColumnDefinitions>
                                    <StackPanel Grid.Column="0" Margin="0,0,14,0" VerticalAlignment="Center">
                                        <TextBlock Text="LOCAL VIDEO FILE" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,3"/>
                                        <TextBlock x:Name="VsTrimFileInfoText" Text="No local video selected (or use loaded Studio link)." FontSize="12.5" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis"/>
                                        <TextBlock x:Name="VsTrimFileMetaText" Text="Supports MP4, MKV, MOV, WebM, AVI, FLV" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                                    </StackPanel>
                                    <Button Grid.Column="1" x:Name="VsTrimOpenLocalBtn" Style="{StaticResource PrimaryButton}" HorizontalAlignment="Right" VerticalAlignment="Center" Height="34" Padding="15,0">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE8E5;" FontFamily="Segoe MDL2 Assets" FontSize="12" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                            <TextBlock Text="Open Video File" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                </Grid>
                            </Border>

                            <!-- Video Studio Mode Tabs -->
                            <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="12" Padding="5" Margin="0,0,0,12" HorizontalAlignment="Left">
                                <StackPanel Orientation="Horizontal">
                                    <RadioButton x:Name="VsTabTrimBtn" Style="{StaticResource SegmentPill}" Content="Trim &amp; Merge" IsChecked="True" GroupName="VsTabs" Padding="14,6"/>
                                    <RadioButton x:Name="VsTabConvertBtn" Style="{StaticResource SegmentPill}" Content="Convert &amp; Compress" GroupName="VsTabs" Padding="14,6"/>
                                    <RadioButton x:Name="VsTabAudioBtn" Style="{StaticResource SegmentPill}" Content="Convert to Audio" GroupName="VsTabs" Padding="14,6"/>
                                    <RadioButton x:Name="VsTabAddAudioBtn" Style="{StaticResource SegmentPill}" Content="Add Audio" GroupName="VsTabs" Padding="14,6"/>
                                    <RadioButton x:Name="VsTabSubBtn" Style="{StaticResource SegmentPill}" Content="Subtitles" GroupName="VsTabs" Padding="14,6"/>
                                </StackPanel>
                            </Border>

                            <StackPanel x:Name="VsTrimPanel">

                            <Border Style="{StaticResource Card}" Padding="13" Margin="0,0,0,12">
                                <StackPanel>
                                    <Border Background="#09080E" CornerRadius="12" Height="260" ClipToBounds="True" Margin="0,0,0,11">
                                        <Grid>
                                            <Image x:Name="TrimBackdropThumb" Stretch="Uniform" Opacity="0.38"/>
                                            <MediaElement x:Name="TrimPlayer" LoadedBehavior="Manual" UnloadedBehavior="Manual" Stretch="Uniform" ScrubbingEnabled="False"/>
                                            <StackPanel x:Name="TrimPlayerOverlay" HorizontalAlignment="Center" VerticalAlignment="Center">
                                                <Border Background="#CC12101C" CornerRadius="14" Padding="20,16" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1">
                                                    <StackPanel HorizontalAlignment="Center">
                                                        <TextBlock Text="&#xE714;" FontFamily="Segoe MDL2 Assets" FontSize="26" Foreground="{DynamicResource AccentBrush}" HorizontalAlignment="Center"/>
                                                        <TextBlock x:Name="TrimPlayerStatus" Text="Stream online like YouTube (0 disk storage, works on live streams)." FontSize="12" Foreground="{DynamicResource TextBrush}" HorizontalAlignment="Center" TextAlignment="Center" MaxWidth="360" TextWrapping="Wrap" Margin="0,6,0,12"/>
                                                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
                                                            <Button x:Name="TrimOnlinePreviewButton" Style="{StaticResource PrimaryButton}" Height="34" Padding="16,0" Margin="0,0,8,0">
                                                                <StackPanel Orientation="Horizontal">
                                                                    <TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="11.5" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                                    <TextBlock Text="Online Preview" VerticalAlignment="Center"/>
                                                                </StackPanel>
                                                            </Button>
                                                            <Button x:Name="TrimLocalPreviewButton" Style="{StaticResource SecondaryButton}" Height="34" Padding="13,0" ToolTip="Downloads a small temp 360p file for in-app playback">
                                                                <TextBlock Text="Local 360p Preview" VerticalAlignment="Center"/>
                                                            </Button>
                                                        </StackPanel>
                                                    </StackPanel>
                                                </Border>
                                            </StackPanel>
                                        </Grid>
                                    </Border>

                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="Auto"/>
                                            <ColumnDefinition Width="Auto"/>
                                            <ColumnDefinition Width="Auto"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <Button x:Name="TrimPlayPauseButton" Grid.Column="0" Style="{StaticResource PrimaryButton}" Width="38" Height="34" Padding="0">
                                            <TextBlock x:Name="TrimPlayPauseIcon" Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="12.5"/>
                                        </Button>
                                        <Button x:Name="TrimMuteButton" Grid.Column="1" Style="{StaticResource SecondaryButton}" Width="34" Height="34" Padding="0" Margin="6,0,0,0">
                                            <TextBlock x:Name="TrimMuteIcon" Text="&#xE767;" FontFamily="Segoe MDL2 Assets" FontSize="12.5"/>
                                        </Button>
                                        <TextBlock x:Name="TrimCurrentTimeText" Grid.Column="2" Text="00:00" FontFamily="Consolas" FontSize="12" Foreground="{DynamicResource TextBrush}" VerticalAlignment="Center" Margin="11,0,10,0"/>
                                        <Slider x:Name="TrimSeekSlider" Grid.Column="3" Minimum="0" Maximum="100" Value="0" VerticalAlignment="Center" IsMoveToPointEnabled="True"/>
                                        <TextBlock x:Name="TrimTotalTimeText" Grid.Column="4" Text="00:00" FontFamily="Consolas" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" Margin="10,0,11,0"/>
                                        <Button x:Name="TrimPlusButton" Grid.Column="5" Style="{StaticResource PrimaryButton}" Height="34" Padding="14,0">
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Text="&#xE710;" FontFamily="Segoe MDL2 Assets" FontSize="11.5" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                <TextBlock Text="Add Trim" VerticalAlignment="Center"/>
                                            </StackPanel>
                                        </Button>
                                    </Grid>
                                </StackPanel>
                            </Border>

                            <Border x:Name="TrimEditorCard" Visibility="Collapsed" Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource AccentBrush}" BorderThickness="1.2" CornerRadius="14" Padding="14" Margin="0,0,0,12">
                                <StackPanel>
                                    <Grid Margin="0,0,0,10">
                                        <TextBlock Text="SELECT PART TO TRIM" FontSize="10.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                        <TextBlock x:Name="TrimEditorDurationBadge" Text="Clip length: 0s" FontSize="11.5" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                                    </Grid>
                                    <Grid Margin="0,0,0,9">
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="48"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="80"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBlock Grid.Column="0" Text="Start" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                        <Slider x:Name="TrimRangeStartSlider" Grid.Column="1" Minimum="0" Maximum="100" Value="0" VerticalAlignment="Center" Margin="0,0,10,0" IsMoveToPointEnabled="True"/>
                                        <TextBox x:Name="TrimRangeStartBox" Grid.Column="2" Style="{StaticResource ModernTextBox}" Height="29" FontSize="12" FontFamily="Consolas"/>
                                        <Button x:Name="TrimSetInButton" Grid.Column="3" Style="{StaticResource ChipButton}" Content="Use playhead" Margin="8,0,0,0" Height="29"/>
                                    </Grid>
                                    <Grid Margin="0,0,0,10">
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="48"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="80"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBlock Grid.Column="0" Text="End" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                        <Slider x:Name="TrimRangeEndSlider" Grid.Column="1" Style="{StaticResource EndSlider}" Minimum="0" Maximum="100" Value="10" VerticalAlignment="Center" Margin="0,0,10,0" IsMoveToPointEnabled="True"/>
                                        <TextBox x:Name="TrimRangeEndBox" Grid.Column="2" Style="{StaticResource ModernTextBox}" Height="29" FontSize="12" FontFamily="Consolas"/>
                                        <Button x:Name="TrimSetOutButton" Grid.Column="3" Style="{StaticResource ChipButton}" Content="Use playhead" Margin="8,0,0,0" Height="29"/>
                                    </Grid>
                                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                        <Button x:Name="TrimEditorCancelButton" Style="{StaticResource SecondaryButton}" Content="Cancel" Height="31" Padding="13,0" Margin="0,0,7,0"/>
                                        <Button x:Name="TrimEditorPreviewButton" Style="{StaticResource SecondaryButton}" Content="Preview part" Height="31" Padding="13,0" Margin="0,0,7,0"/>
                                        <Button x:Name="TrimConfirmButton" Style="{StaticResource PrimaryButton}" Height="31" Padding="16,0" Content="Trim This"/>
                                    </StackPanel>
                                </StackPanel>
                            </Border>

                            <Border Style="{StaticResource Card}">
                                <StackPanel>
                                    <Grid Margin="0,0,0,9">
                                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                            <TextBlock Text="MERGED TIMELINE" FontSize="10.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                            <Border Background="{DynamicResource BadgeBgBrush}" CornerRadius="6" Padding="8,2" Margin="9,0,0,0">
                                                <TextBlock x:Name="TrimSummaryText" Text="0 clips • 00:00 total" FontSize="11" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}"/>
                                            </Border>
                                        </StackPanel>
                                        <Button x:Name="TrimClearAllClipsButton" Style="{StaticResource ChipButton}" Content="Clear all" HorizontalAlignment="Right"/>
                                    </Grid>
                                    <Border Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Padding="9" MinHeight="82">
                                        <Grid>
                                            <ScrollViewer HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Disabled">
                                                <ItemsControl x:Name="TrimClipsList">
                                                    <ItemsControl.ItemsPanel>
                                                        <ItemsPanelTemplate><StackPanel Orientation="Horizontal"/></ItemsPanelTemplate>
                                                    </ItemsControl.ItemsPanel>
                                                    <ItemsControl.ItemTemplate>
                                                        <DataTemplate>
                                                            <Border Background="{DynamicResource AccentSoftBrush}" BorderBrush="{DynamicResource AccentBrush}" BorderThickness="1" CornerRadius="10" Padding="10,8" Margin="0,0,8,0" MinWidth="150">
                                                                <StackPanel>
                                                                    <Grid Margin="0,0,0,3">
                                                                        <TextBlock Text="{Binding IndexLabel}" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}"/>
                                                                        <TextBlock Text="{Binding DurationText}" FontSize="10" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Right"/>
                                                                    </Grid>
                                                                    <TextBlock Text="{Binding RangeText}" FontFamily="Consolas" FontSize="12" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" Margin="0,0,0,6"/>
                                                                    <StackPanel Orientation="Horizontal">
                                                                        <Button Uid="Play" Tag="{Binding}" Content="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="9.5" Width="25" Height="21" Padding="0" Margin="0,0,4,0" Style="{StaticResource ChipButton}"/>
                                                                        <Button Uid="Remove" Tag="{Binding}" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="9" Width="25" Height="21" Padding="0" Style="{StaticResource ChipButton}"/>
                                                                    </StackPanel>
                                                                </StackPanel>
                                                            </Border>
                                                        </DataTemplate>
                                                    </ItemsControl.ItemTemplate>
                                                </ItemsControl>
                                            </ScrollViewer>
                                            <TextBlock x:Name="TrimEmptyHint" Text="No clips yet. Click + Add Trim to add parts to merge." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.75"/>
                                        </Grid>
                                    </Border>
                                    <Grid x:Name="VsTrimLocalExportBar" Visibility="Collapsed" Margin="0,10,0,0">
                                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                            <TextBlock Text="Export format" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                            <ComboBox x:Name="VsTrimLocalFmtBox" Style="{StaticResource ModernComboBox}" Width="100" Height="30"/>
                                        </StackPanel>
                                        <Button x:Name="VsTrimExportLocalBtn" Style="{StaticResource PrimaryButton}" HorizontalAlignment="Right" Height="32" Padding="16,0" Content="Export &amp; Merge Local"/>
                                    </Grid>
                                </StackPanel>
                            </Border>
                            </StackPanel>

                            <!-- TAB 2: VIDEO CONVERT & COMPRESS -->
                            <StackPanel x:Name="VsConvertPanel" Visibility="Collapsed">
                                <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                    <StackPanel>
                                        <TextBlock Text="CONVERT &amp; COMPRESS OPTIONS" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,12"/>

                                        <Grid Margin="0,0,0,10">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="120"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Format" FontSize="12.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="VsFormatBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="34"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,10">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="120"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Compress / Quality" FontSize="12.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="VsCompressBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="34"/>
                                        </Grid>
                                        <Grid x:Name="VsCustomBitrateRow" Margin="0,0,0,4">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="120"/>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="74"/>
                                                <ColumnDefinition Width="46"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Custom Bitrate" FontSize="12.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <Slider x:Name="VsCustomBitrateSlider" Grid.Column="1" Minimum="200" Maximum="15000" Value="2500" TickFrequency="100" IsSnapToTickEnabled="True" VerticalAlignment="Center" Margin="0,0,10,0" IsMoveToPointEnabled="True"/>
                                            <TextBox x:Name="VsCustomBitrateBox" Grid.Column="2" Style="{StaticResource ModernTextBox}" Height="30" FontSize="12" FontFamily="Consolas" Text="2500"/>
                                            <TextBlock Grid.Column="3" Text="kbps" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" Margin="6,0,0,0"/>
                                        </Grid>
                                        <TextBlock x:Name="VsCustomBitrateHint" Text="Inactive in CRF / Remux mode — drag slider to switch to Custom bitrate." FontSize="10.5" Foreground="{DynamicResource MutedBrush}" Opacity="0.8" Margin="120,0,0,10"/>
                                        <Grid Margin="0,0,0,16">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="120"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Resolution" FontSize="12.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="VsResolutionBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="34"/>
                                        </Grid>

                                        <Grid>
                                            <TextBlock x:Name="VsStatusText" Text="Original file is never overwritten — saved as [converted]." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                            <Button x:Name="VsConvertRunBtn" Style="{StaticResource PrimaryButton}" HorizontalAlignment="Right" Height="36" Padding="20,0" Content="Convert &amp; Compress"/>
                                        </Grid>
                                    </StackPanel>
                                </Border>
                            </StackPanel>

                            <!-- TAB 3: CONVERT TO AUDIO (DEDICATED AUDIO EXTRACTION) -->
                            <StackPanel x:Name="VsAudioPanel" Visibility="Collapsed">
                                <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                    <StackPanel>
                                        <TextBlock Text="CONVERT TO AUDIO OPTIONS" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,12"/>

                                        <Grid Margin="0,0,0,10">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="120"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Format" FontSize="12.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="VsAudioFormatBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="34"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,16">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="120"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Quality / Bitrate" FontSize="12.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="VsAudioQualityBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="34"/>
                                        </Grid>

                                        <Grid>
                                            <TextBlock x:Name="VsAudioStatusText" Text="Original video is never overwritten — saved as [audio]." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                            <Button x:Name="VsAudioRunBtn" Style="{StaticResource PrimaryButton}" HorizontalAlignment="Right" Height="36" Padding="20,0" Content="Convert to Audio"/>
                                        </Grid>
                                    </StackPanel>
                                </Border>
                            </StackPanel>

                            <!-- TAB 4: EXTRACT SUBTITLES -->
                            <StackPanel x:Name="VsSubPanel" Visibility="Collapsed">
                                <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                    <StackPanel>
                                        <Grid Margin="0,0,0,10">
                                            <TextBlock Text="EMBEDDED SUBTITLES" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                                <Button x:Name="VsSubAllBtn" Style="{StaticResource ChipButton}" Content="All" Margin="0,0,6,0"/>
                                                <Button x:Name="VsSubClearBtn" Style="{StaticResource ChipButton}" Content="Clear"/>
                                            </StackPanel>
                                        </Grid>

                                        <Border Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Padding="6" Height="150" Margin="0,0,0,12">
                                            <Grid>
                                                <ScrollViewer VerticalScrollBarVisibility="Auto">
                                                    <ItemsControl x:Name="VsSubTracksList">
                                                        <ItemsControl.ItemTemplate>
                                                            <DataTemplate>
                                                                <CheckBox Style="{StaticResource RowCheckBox}" IsChecked="{Binding IsChecked, Mode=TwoWay}">
                                                                    <TextBlock Text="{Binding Label}" FontSize="12" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis"/>
                                                                </CheckBox>
                                                            </DataTemplate>
                                                        </ItemsControl.ItemTemplate>
                                                    </ItemsControl>
                                                </ScrollViewer>
                                                <TextBlock x:Name="VsSubEmptyHint" Text="Open a video file to inspect embedded subtitles." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.75"/>
                                            </Grid>
                                        </Border>

                                        <Grid Margin="0,0,0,14">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="120"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Subtitle Format" FontSize="12.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <ComboBox x:Name="VsSubFormatBox" Grid.Column="1" Style="{StaticResource ModernComboBox}" Height="34"/>
                                        </Grid>

                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" x:Name="VsSubStatusText" Text="Select subtitle track(s) and format to extract." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                            <StackPanel Grid.Column="1" Orientation="Horizontal">
                                                <Button x:Name="VsSubOpenFolderBtn" Style="{StaticResource SecondaryButton}" Height="36" Padding="14,0" Margin="0,0,8,0" Content="Open Folder"/>
                                                <Button x:Name="VsSubRunBtn" Style="{StaticResource PrimaryButton}" Height="36" Padding="20,0" Content="Extract Subtitles"/>
                                            </StackPanel>
                                        </Grid>
                                    </StackPanel>
                                </Border>

                                <!-- ADD / MUX MULTIPLE SUBTITLES WITH PER-TRACK SYNC -->
                                <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                    <StackPanel>
                                        <Grid Margin="0,0,0,10">
                                            <TextBlock Text="ADD SUBTITLES TO VIDEO (WITH SYNC)" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                                <Button x:Name="VsAddSubFileBtn" Style="{StaticResource SecondaryButton}" Height="28" Padding="11,0" Margin="0,0,6,0" FontSize="11.5" Content="+ Add Subtitle"/>
                                                <Button x:Name="VsAddSubClearBtn" Style="{StaticResource ChipButton}" Content="Clear"/>
                                            </StackPanel>
                                        </Grid>

                                        <Border Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Padding="6" MinHeight="96" MaxHeight="180" Margin="0,0,0,12">
                                            <Grid>
                                                <ScrollViewer VerticalScrollBarVisibility="Auto">
                                                    <ItemsControl x:Name="VsAddSubList">
                                                        <ItemsControl.ItemTemplate>
                                                            <DataTemplate>
                                                                <Grid Margin="2,3,2,3">
                                                                    <Grid.ColumnDefinitions>
                                                                        <ColumnDefinition Width="*"/>
                                                                        <ColumnDefinition Width="96"/>
                                                                        <ColumnDefinition Width="26"/>
                                                                        <ColumnDefinition Width="58"/>
                                                                        <ColumnDefinition Width="26"/>
                                                                        <ColumnDefinition Width="24"/>
                                                                        <ColumnDefinition Width="28"/>
                                                                    </Grid.ColumnDefinitions>
                                                                    <TextBlock Grid.Column="0" Text="{Binding FileName}" FontSize="11.5" Foreground="{DynamicResource TextBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="4,0,8,0" ToolTip="{Binding FilePath}"/>
                                                                    <ComboBox Grid.Column="1" Style="{StaticResource ModernComboBox}" ItemsSource="{Binding LanguageChoices}" SelectedItem="{Binding LanguageLabel, Mode=TwoWay}" Height="26" FontSize="11" ToolTip="Track language" Margin="0,0,6,0"/>
                                                                    <Button Grid.Column="2" Style="{StaticResource ChipButton}" Content="−" Padding="0" Width="24" Height="24" FontSize="12" Tag="{Binding DecTag}" ToolTip="Shift -100 ms"/>
                                                                    <TextBox Grid.Column="3" Text="{Binding OffsetMs, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" Style="{StaticResource ModernTextBox}" Height="26" FontSize="11" FontFamily="Consolas" Padding="4,0" HorizontalContentAlignment="Center" ToolTip="Sync offset in ms (+ delays, - advances)" Margin="2,0,2,0"/>
                                                                    <Button Grid.Column="4" Style="{StaticResource ChipButton}" Content="+" Padding="0" Width="24" Height="24" FontSize="12" Tag="{Binding IncTag}" ToolTip="Shift +100 ms"/>
                                                                    <TextBlock Grid.Column="5" Text="ms" FontSize="10" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" HorizontalAlignment="Center"/>
                                                                    <Button Grid.Column="6" Style="{StaticResource ChipButton}" Content="×" Padding="0" Width="24" Height="24" Tag="{Binding DelTag}" ToolTip="Remove"/>
                                                                </Grid>
                                                            </DataTemplate>
                                                        </ItemsControl.ItemTemplate>
                                                    </ItemsControl>
                                                </ScrollViewer>
                                                <TextBlock x:Name="VsAddSubEmptyHint" Text="Click '+ Add Subtitle' to attach one or more .srt / .ass / .vtt files." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.75"/>
                                            </Grid>
                                        </Border>

                                        <Grid Margin="0,0,0,10">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Existing tracks load automatically — click × to remove any old track." FontSize="10.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <TextBlock Grid.Column="1" Text="Sync: + delays  /  - advances" FontSize="10.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                        </Grid>

                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" x:Name="VsAddSubStatusText" Text="Soft-sub mux (lossless, original untouched) — saves to Muxed\Videos." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                            <StackPanel Grid.Column="1" Orientation="Horizontal">
                                                <Button x:Name="VsAddSubOpenFolderBtn" Style="{StaticResource SecondaryButton}" Height="36" Padding="14,0" Margin="0,0,8,0" Content="Open Folder"/>
                                                <Button x:Name="VsAddSubRunBtn" Style="{StaticResource PrimaryButton}" Height="36" Padding="20,0" Content="Add to Video"/>
                                            </StackPanel>
                                        </Grid>
                                    </StackPanel>
                                </Border>
                            </StackPanel>

                            <!-- TAB 5: ADD AUDIO TRACKS TO VIDEO (WITH PER-TRACK SYNC) -->
                            <StackPanel x:Name="VsAddAudioPanel" Visibility="Collapsed">
                                <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                    <StackPanel>
                                        <Grid Margin="0,0,0,10">
                                            <TextBlock Text="ADD AUDIO TRACKS TO VIDEO (WITH SYNC)" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                                <Button x:Name="VsAddAudioFileBtn" Style="{StaticResource SecondaryButton}" Height="28" Padding="11,0" Margin="0,0,6,0" FontSize="11.5" Content="+ Add Audio"/>
                                                <Button x:Name="VsAddAudioClearBtn" Style="{StaticResource ChipButton}" Content="Clear"/>
                                            </StackPanel>
                                        </Grid>

                                        <Border Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Padding="6" MinHeight="120" MaxHeight="200" Margin="0,0,0,12">
                                            <Grid>
                                                <ScrollViewer VerticalScrollBarVisibility="Auto">
                                                    <ItemsControl x:Name="VsAddAudioList">
                                                        <ItemsControl.ItemTemplate>
                                                            <DataTemplate>
                                                                <Grid Margin="2,3,2,3">
                                                                    <Grid.ColumnDefinitions>
                                                                        <ColumnDefinition Width="*"/>
                                                                        <ColumnDefinition Width="96"/>
                                                                        <ColumnDefinition Width="26"/>
                                                                        <ColumnDefinition Width="58"/>
                                                                        <ColumnDefinition Width="26"/>
                                                                        <ColumnDefinition Width="24"/>
                                                                        <ColumnDefinition Width="28"/>
                                                                    </Grid.ColumnDefinitions>
                                                                    <TextBlock Grid.Column="0" Text="{Binding FileName}" FontSize="11.5" Foreground="{DynamicResource TextBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="4,0,8,0" ToolTip="{Binding FilePath}"/>
                                                                    <ComboBox Grid.Column="1" Style="{StaticResource ModernComboBox}" ItemsSource="{Binding LanguageChoices}" SelectedItem="{Binding LanguageLabel, Mode=TwoWay}" Height="26" FontSize="11" ToolTip="Track language" Margin="0,0,6,0"/>
                                                                    <Button Grid.Column="2" Style="{StaticResource ChipButton}" Content="−" Padding="0" Width="24" Height="24" FontSize="12" Tag="{Binding DecTag}" ToolTip="Shift -100 ms"/>
                                                                    <TextBox Grid.Column="3" Text="{Binding OffsetMs, Mode=TwoWay, UpdateSourceTrigger=PropertyChanged}" Style="{StaticResource ModernTextBox}" Height="26" FontSize="11" FontFamily="Consolas" Padding="4,0" HorizontalContentAlignment="Center" ToolTip="Sync offset in ms (+ delays, - advances)" Margin="2,0,2,0"/>
                                                                    <Button Grid.Column="4" Style="{StaticResource ChipButton}" Content="+" Padding="0" Width="24" Height="24" FontSize="12" Tag="{Binding IncTag}" ToolTip="Shift +100 ms"/>
                                                                    <TextBlock Grid.Column="5" Text="ms" FontSize="10" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" HorizontalAlignment="Center"/>
                                                                    <Button Grid.Column="6" Style="{StaticResource ChipButton}" Content="×" Padding="0" Width="24" Height="24" Tag="{Binding DelTag}" ToolTip="Remove"/>
                                                                </Grid>
                                                            </DataTemplate>
                                                        </ItemsControl.ItemTemplate>
                                                    </ItemsControl>
                                                </ScrollViewer>
                                                <TextBlock x:Name="VsAddAudioEmptyHint" Text="Click '+ Add Audio' to attach one or more .mp3 / .m4a / .wav / .flac files." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.75"/>
                                            </Grid>
                                        </Border>

                                        <Grid Margin="0,0,0,12">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Existing tracks load automatically — click × to remove any old track." FontSize="10.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <TextBlock Grid.Column="1" Text="Sync: + delays  /  - advances" FontSize="10.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                        </Grid>

                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" x:Name="VsAddAudioStatusText" Text="Lossless audio mux (original untouched) — saves to Muxed\Videos." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                            <StackPanel Grid.Column="1" Orientation="Horizontal">
                                                <Button x:Name="VsAddAudioOpenFolderBtn" Style="{StaticResource SecondaryButton}" Height="36" Padding="14,0" Margin="0,0,8,0" Content="Open Folder"/>
                                                <Button x:Name="VsAddAudioRunBtn" Style="{StaticResource PrimaryButton}" Height="36" Padding="20,0" Content="Add Audio to Video"/>
                                            </StackPanel>
                                        </Grid>
                                    </StackPanel>
                                </Border>
                            </StackPanel>
                        </StackPanel>
                    </ScrollViewer>

                    <!-- SETTINGS VIEW -->
                    <ScrollViewer x:Name="SettingsView" Grid.Row="0" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                        <StackPanel Margin="0,0,4,0">
                            <StackPanel Margin="0,0,0,14">
                                <TextBlock Text="Settings" FontSize="20" FontWeight="Bold" Foreground="{DynamicResource TextBrush}"/>
                                <TextBlock Text="Manage TubeMon preferences, folders, and engine updates." FontSize="12" Foreground="{DynamicResource MutedBrush}" Margin="0,2,0,0"/>
                            </StackPanel>

                            <!-- GENERAL SETTINGS CARD -->
                            <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                <StackPanel>
                                    <TextBlock Text="GENERAL" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,10"/>
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <StackPanel Grid.Column="0" Margin="0,0,14,0" VerticalAlignment="Center">
                                            <TextBlock Text="Default Download Folder" FontSize="13" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}"/>
                                            <TextBlock x:Name="SettingsOutputFolderText" Text="" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                                            <Button x:Name="SettingsBrowseFolderBtn" Style="{StaticResource SecondaryButton}" Height="32" Padding="13,0" Margin="0,0,6,0" Content="Browse"/>
                                            <Button x:Name="SettingsOpenFolderBtn" Style="{StaticResource SecondaryButton}" Height="32" Padding="13,0" Content="Open"/>
                                        </StackPanel>
                                    </Grid>
                                </StackPanel>
                            </Border>

                            <!-- ENGINES & UPDATES CARD -->
                            <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                <StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,0,0,12">
                                        <TextBlock Text="&#xE895;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{DynamicResource AccentBrush}" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                        <TextBlock Text="ENGINES &amp; UPDATES" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                    </StackPanel>

                                    <!-- TubeMon App row -->
                                    <Grid Margin="0,0,0,12">
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <StackPanel Grid.Column="0" Margin="0,0,14,0" VerticalAlignment="Center">
                                            <TextBlock x:Name="AppVersionText" Text="TubeMon App: v1.0.0" FontSize="13" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}"/>
                                            <TextBlock x:Name="AppUpdateStatus" Text="Check GitHub for latest version" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" Margin="0,2,0,0"/>
                                        </StackPanel>
                                        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                                            <Button x:Name="OpenAppReleaseButton" Style="{StaticResource SecondaryButton}" Height="34" Padding="13,0" Margin="0,0,6,0" Visibility="Collapsed" Content="Get Update"/>
                                            <Button x:Name="CheckAppUpdateButton" Style="{StaticResource PrimaryButton}" Height="34" Padding="15,0">
                                                <StackPanel Orientation="Horizontal">
                                                    <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                                    <TextBlock Text="Check Update" VerticalAlignment="Center"/>
                                                </StackPanel>
                                            </Button>
                                        </StackPanel>
                                    </Grid>

                                    <Border Height="1" Background="{DynamicResource GlassBorderBrush}" Opacity="0.45" Margin="0,0,0,12"/>

                                    <!-- yt-dlp row -->
                                    <Grid Margin="0,0,0,12">
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <StackPanel Grid.Column="0" Margin="0,0,14,0" VerticalAlignment="Center">
                                            <TextBlock x:Name="YtDlpVersionText" Text="yt-dlp: Checking..." FontSize="13" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}"/>
                                            <TextBlock x:Name="YtDlpUpdateStatus" Text="Keep downloads fresh" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" Margin="0,2,0,0"/>
                                        </StackPanel>
                                        <Button Grid.Column="1" x:Name="CheckUpdateButton" Style="{StaticResource PrimaryButton}" Height="34" Padding="15,0">
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                                <TextBlock Text="Check &amp; Update" VerticalAlignment="Center"/>
                                            </StackPanel>
                                        </Button>
                                    </Grid>

                                    <Border Height="1" Background="{DynamicResource GlassBorderBrush}" Opacity="0.45" Margin="0,0,0,12"/>

                                    <!-- FFmpeg row -->
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <StackPanel Grid.Column="0" Margin="0,0,14,0" VerticalAlignment="Center">
                                            <TextBlock x:Name="FfmpegVersionText" Text="FFmpeg &amp; FFprobe: Checking..." FontSize="13" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}"/>
                                            <TextBlock x:Name="FfmpegUpdateStatus" Text="Check latest release build" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" Margin="0,2,0,0"/>
                                        </StackPanel>
                                        <Button Grid.Column="1" x:Name="CheckFfmpegUpdateButton" Style="{StaticResource PrimaryButton}" Height="34" Padding="15,0">
                                            <StackPanel Orientation="Horizontal">
                                                <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                                <TextBlock Text="Check &amp; Update" VerticalAlignment="Center"/>
                                            </StackPanel>
                                        </Button>
                                    </Grid>

                                </StackPanel>
                            </Border>

                            <!-- ABOUT CARD -->
                            <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                <StackPanel>
                                    <TextBlock Text="ABOUT" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,8"/>
                                    <TextBlock Text="TubeMon" FontSize="14" FontWeight="Bold" Foreground="{DynamicResource TextBrush}"/>
                                    <TextBlock Text="All-in-one video &amp; audio downloader, converter, trimmer, subtitle extractor, and tag editor. Powered by yt-dlp &amp; FFmpeg." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" TextWrapping="Wrap" Margin="0,3,0,0"/>
                                </StackPanel>
                            </Border>
                        </StackPanel>
                    </ScrollViewer>

                    <!-- DOWNLOAD HISTORY VIEW -->
                    <Grid x:Name="HistoryView" Grid.Row="0" Visibility="Collapsed">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <!-- Header -->
                        <Grid Grid.Row="0" Margin="0,0,0,12">
                            <StackPanel>
                                <TextBlock Text="Download History" FontSize="19" FontWeight="Bold" Foreground="{DynamicResource TextBrush}"/>
                                <TextBlock x:Name="HistorySubtitle" Text="Track completed, paused, and failed downloads." FontSize="12" Foreground="{DynamicResource MutedBrush}" Margin="0,2,0,0"/>
                            </StackPanel>
                            <Button x:Name="ClearHistoryButton" Style="{StaticResource SecondaryButton}" HorizontalAlignment="Right" VerticalAlignment="Center" Height="32" Padding="13,0" Content="Clear history"/>
                        </Grid>

                        <!-- Filter Pills -->
                        <Border Grid.Row="1" Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="12" Padding="5" Margin="0,0,0,12" HorizontalAlignment="Left">
                            <StackPanel Orientation="Horizontal">
                                <RadioButton x:Name="HistFilterAll" Style="{StaticResource SegmentPill}" Content="All" IsChecked="True" GroupName="HistFilter" Padding="12,5"/>
                                <RadioButton x:Name="HistFilterCompleted" Style="{StaticResource SegmentPill}" Content="Completed" GroupName="HistFilter" Padding="12,5"/>
                                <RadioButton x:Name="HistFilterPaused" Style="{StaticResource SegmentPill}" Content="Paused" GroupName="HistFilter" Padding="12,5"/>
                                <RadioButton x:Name="HistFilterFailed" Style="{StaticResource SegmentPill}" Content="Failed" GroupName="HistFilter" Padding="12,5"/>
                            </StackPanel>
                        </Border>

                        <!-- History List -->
                        <Border Grid.Row="2" Style="{StaticResource Card}" Padding="10">
                            <Grid>
                                <ScrollViewer VerticalScrollBarVisibility="Auto">
                                    <ItemsControl x:Name="HistoryList">
                                        <ItemsControl.ItemTemplate>
                                            <DataTemplate>
                                                <Border Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="12" Padding="13,11" Margin="0,0,0,8">
                                                    <Grid>
                                                        <Grid.ColumnDefinitions>
                                                            <ColumnDefinition Width="*"/>
                                                            <ColumnDefinition Width="Auto"/>
                                                        </Grid.ColumnDefinitions>

                                                        <StackPanel Grid.Column="0" Margin="0,0,12,0">
                                                            <StackPanel Orientation="Horizontal" Margin="0,0,0,3">
                                                                <TextBlock Text="{Binding Title}" FontSize="13" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis" MaxWidth="460"/>
                                                                <Border Background="{DynamicResource BadgeBgBrush}" CornerRadius="6" Padding="7,2" Margin="8,0,0,0" VerticalAlignment="Center">
                                                                    <TextBlock Text="{Binding Status}" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}"/>
                                                                </Border>
                                                            </StackPanel>
                                                            <StackPanel Orientation="Horizontal">
                                                                <TextBlock Text="{Binding FormatLabel}" FontSize="11.5" Foreground="{DynamicResource MutedBrush}"/>
                                                                <TextBlock Text="  •  " FontSize="11.5" Foreground="{DynamicResource MutedBrush}"/>
                                                                <TextBlock Text="{Binding ProgressText}" FontSize="11.5" Foreground="{DynamicResource MutedBrush}"/>
                                                                <TextBlock Text="  •  " FontSize="11.5" Foreground="{DynamicResource MutedBrush}"/>
                                                                <TextBlock Text="{Binding Timestamp}" FontSize="11.5" Foreground="{DynamicResource MutedBrush}"/>
                                                            </StackPanel>
                                                        </StackPanel>

                                                        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                                                            <Button Uid="RetryItem" Tag="{Binding}" Content="{Binding ActionLabel}" Style="{StaticResource ChipButton}" Padding="10,5" Margin="0,0,6,0" IsEnabled="{Binding CanRetry}"/>
                                                            <Button Uid="OpenItem" Tag="{Binding}" Content="&#xE8B7;" FontFamily="Segoe MDL2 Assets" FontSize="11" Width="30" Height="26" Padding="0" Margin="0,0,5,0" Style="{StaticResource ChipButton}" ToolTip="Open output folder"/>
                                                            <Button Uid="DeleteItem" Tag="{Binding}" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="9.5" Width="28" Height="26" Padding="0" Style="{StaticResource ChipButton}" ToolTip="Remove from history"/>
                                                        </StackPanel>
                                                    </Grid>
                                                </Border>
                                            </DataTemplate>
                                        </ItemsControl.ItemTemplate>
                                    </ItemsControl>
                                </ScrollViewer>
                                <TextBlock x:Name="HistoryEmptyHint" Text="No downloads in this category yet." FontSize="12.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.72"/>
                            </Grid>
                        </Border>
                    </Grid>

                    <!-- AUDIO STUDIO VIEW (AUTO TAGS & COVER + TRIM & MERGE) -->
                    <ScrollViewer x:Name="AudioStudioView" Grid.Row="0" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                        <StackPanel>
                            <!-- Header -->
                            <StackPanel Margin="0,0,0,12">
                                <TextBlock Text="Audio Studio" FontSize="19" FontWeight="Bold" Foreground="{DynamicResource TextBrush}"/>
                                <TextBlock Text="Fix official tags &amp; album cover, or trim &amp; merge local audio files." FontSize="12" Foreground="{DynamicResource MutedBrush}" Margin="0,2,0,0"/>
                            </StackPanel>

                            <!-- Local Audio Details Card (matches Convert & Compress!) -->
                            <Border Style="{StaticResource Card}" Padding="13" Margin="0,0,0,12">
                                <Grid>
                                    <StackPanel Margin="0,0,14,0">
                                        <TextBlock Text="LOCAL AUDIO FILE" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,3"/>
                                        <TextBlock x:Name="AsFileSubtitle" Text="No audio file selected yet." FontSize="12.5" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis"/>
                                        <TextBlock x:Name="AsFileMetaText" Text="Supports MP3, M4A, FLAC, WAV, OGG, OPUS, AAC" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" Margin="0,2,0,0"/>
                                    </StackPanel>
                                    <Button x:Name="AsBrowseFileBtn" Style="{StaticResource PrimaryButton}" HorizontalAlignment="Right" VerticalAlignment="Center" Height="34" Padding="15,0">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE8E5;" FontFamily="Segoe MDL2 Assets" FontSize="12" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                            <TextBlock Text="Open Audio File" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                </Grid>
                            </Border>

                            <!-- Mode Switcher -->
                            <Border Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="12" Padding="5" Margin="0,0,0,12" HorizontalAlignment="Left">
                                <StackPanel Orientation="Horizontal">
                                    <RadioButton x:Name="AsTabTagsBtn" Style="{StaticResource SegmentPill}" Content="Auto Tags &amp; Cover" IsChecked="True" GroupName="AsTabs" Padding="14,6"/>
                                    <RadioButton x:Name="AsTabTrimBtn" Style="{StaticResource SegmentPill}" Content="Trim &amp; Merge" GroupName="AsTabs" Padding="14,6"/>
                                </StackPanel>
                            </Border>

                            <!-- TAB 1: AUTO TAGS & COVER EDITOR -->
                            <Grid x:Name="AsTagsPanel">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="228"/>
                                    <ColumnDefinition Width="12"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>

                                <!-- Cover Art Card -->
                                <Border Grid.Column="0" Style="{StaticResource Card}" Padding="13">
                                    <StackPanel>
                                        <TextBlock Text="ALBUM COVER" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,9"/>
                                        <Border Background="{DynamicResource FieldBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="12" Width="196" Height="196" ClipToBounds="True" Margin="0,0,0,10">
                                            <Grid>
                                                <StackPanel x:Name="AsCoverPlaceholder" HorizontalAlignment="Center" VerticalAlignment="Center">
                                                    <TextBlock Text="&#xE8D6;" FontFamily="Segoe MDL2 Assets" FontSize="32" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" Opacity="0.45"/>
                                                    <TextBlock Text="No cover art" FontSize="11" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" Margin="0,6,0,0" Opacity="0.65"/>
                                                </StackPanel>
                                                <Image x:Name="AsCoverImage" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
                                            </Grid>
                                        </Border>
                                        <Grid Margin="0,0,0,7">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="6"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <Button x:Name="AsAutoCoverBtn" Grid.Column="0" Style="{StaticResource PrimaryButton}" Height="31" Padding="6,0" FontSize="11.5" Content="Auto Cover"/>
                                            <Button x:Name="AsPickCoverBtn" Grid.Column="2" Style="{StaticResource SecondaryButton}" Height="31" Padding="6,0" FontSize="11.5" Content="Pick Image"/>
                                        </Grid>
                                        <TextBlock x:Name="AsCoverInfoText" Text="Auto-fetches real official album art (iTunes / Cover Art Archive)." FontSize="10.5" Foreground="{DynamicResource MutedBrush}" TextWrapping="Wrap"/>
                                    </StackPanel>
                                </Border>

                                <!-- Auto-Fetch + Tag Fields Card -->
                                <Border Grid.Column="2" Style="{StaticResource Card}">
                                    <StackPanel>
                                        <TextBlock Text="AUTO-MATCH REAL TAGS (ITUNES)" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,8"/>
                                        <Grid Margin="0,0,0,9">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBox x:Name="AsSearchBox" Grid.Column="0" Style="{StaticResource ModernTextBox}" Height="34" FontSize="12.5" ToolTip="Type song name + artist to fetch official tags &amp; cover"/>
                                            <Button x:Name="AsAutoFetchBtn" Grid.Column="1" Style="{StaticResource PrimaryButton}" Height="34" Padding="15,0" Margin="8,0,0,0">
                                                <StackPanel Orientation="Horizontal">
                                                    <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                    <TextBlock Text="Auto Fetch" VerticalAlignment="Center"/>
                                                </StackPanel>
                                            </Button>
                                        </Grid>

                                        <ComboBox x:Name="AsMatchCombo" Style="{StaticResource ModernComboBox}" Height="32" Margin="0,0,0,12" Visibility="Collapsed">
                                            <ComboBox.ItemTemplate>
                                                <DataTemplate>
                                                    <TextBlock Text="{Binding Label}" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis"/>
                                                </DataTemplate>
                                            </ComboBox.ItemTemplate>
                                        </ComboBox>

                                        <Grid Margin="0,0,0,8">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="64"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Title" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <TextBox x:Name="AsTagTitleBox" Grid.Column="1" Style="{StaticResource ModernTextBox}" Height="32" FontSize="12.5"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,8">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="64"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Artist" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <TextBox x:Name="AsTagArtistBox" Grid.Column="1" Style="{StaticResource ModernTextBox}" Height="32" FontSize="12.5"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,8">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="64"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Album" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <TextBox x:Name="AsTagAlbumBox" Grid.Column="1" Style="{StaticResource ModernTextBox}" Height="32" FontSize="12.5"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,10">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="64"/>
                                                <ColumnDefinition Width="110"/>
                                                <ColumnDefinition Width="16"/>
                                                <ColumnDefinition Width="48"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Year" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <TextBox x:Name="AsTagYearBox" Grid.Column="1" Style="{StaticResource ModernTextBox}" Height="32" FontSize="12.5"/>
                                            <TextBlock Grid.Column="3" Text="Genre" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <TextBox x:Name="AsTagGenreBox" Grid.Column="4" Style="{StaticResource ModernTextBox}" Height="32" FontSize="12.5"/>
                                        </Grid>

                                        <StackPanel Orientation="Horizontal" Margin="0,0,0,11">
                                            <CheckBox x:Name="AsFetchLyricsCheck" Style="{StaticResource ToggleSwitch}" Content="Embed lyrics (word/LRC/plain)" IsChecked="True" Margin="0,0,14,0"/>
                                            <CheckBox x:Name="AsSaveLyricsFileCheck" Style="{StaticResource ToggleSwitch}" Content="Also save .lrc/.txt" IsChecked="False"/>
                                        </StackPanel>

                                        <Grid>
                                            <TextBlock x:Name="AsTagStatusText" Text="Tags &amp; cover save directly into the selected audio file." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
                                            <Button x:Name="AsSaveTagsBtn" Style="{StaticResource PrimaryButton}" HorizontalAlignment="Right" Height="34" Padding="18,0" Content="Save Tags &amp; Cover"/>
                                        </Grid>
                                    </StackPanel>
                                </Border>
                            </Grid>

                            <!-- TAB 2: AUDIO TRIM & MERGE -->
                            <StackPanel x:Name="AsTrimPanel" Visibility="Collapsed">
                                <MediaElement x:Name="AsPlayer" LoadedBehavior="Manual" UnloadedBehavior="Manual" Width="1" Height="1" Opacity="0"/>

                                <Border Style="{StaticResource Card}" Margin="0,0,0,12">
                                    <StackPanel>
                                        <TextBlock Text="AUDIO TIMELINE" FontSize="9.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,10"/>
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="Auto"/>
                                                <ColumnDefinition Width="Auto"/>
                                                <ColumnDefinition Width="Auto"/>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <Button x:Name="AsPlayPauseBtn" Grid.Column="0" Style="{StaticResource PrimaryButton}" Width="38" Height="34" Padding="0">
                                                <TextBlock x:Name="AsPlayPauseIcon" Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="12.5"/>
                                            </Button>
                                            <Button x:Name="AsMuteBtn" Grid.Column="1" Style="{StaticResource SecondaryButton}" Width="34" Height="34" Padding="0" Margin="6,0,0,0">
                                                <TextBlock x:Name="AsMuteIcon" Text="&#xE767;" FontFamily="Segoe MDL2 Assets" FontSize="12.5"/>
                                            </Button>
                                            <TextBlock x:Name="AsCurrentTimeText" Grid.Column="2" Text="00:00" FontFamily="Consolas" FontSize="12" Foreground="{DynamicResource TextBrush}" VerticalAlignment="Center" Margin="11,0,10,0"/>
                                            <Slider x:Name="AsSeekSlider" Grid.Column="3" Minimum="0" Maximum="100" Value="0" VerticalAlignment="Center" IsMoveToPointEnabled="True"/>
                                            <TextBlock x:Name="AsTotalTimeText" Grid.Column="4" Text="00:00" FontFamily="Consolas" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" Margin="10,0,11,0"/>
                                            <Button x:Name="AsPlusTrimBtn" Grid.Column="5" Style="{StaticResource PrimaryButton}" Height="34" Padding="14,0">
                                                <StackPanel Orientation="Horizontal">
                                                    <TextBlock Text="&#xE710;" FontFamily="Segoe MDL2 Assets" FontSize="11.5" Margin="0,0,6,0" VerticalAlignment="Center"/>
                                                    <TextBlock Text="Add Trim" VerticalAlignment="Center"/>
                                                </StackPanel>
                                            </Button>
                                        </Grid>
                                    </StackPanel>
                                </Border>

                                <Border x:Name="AsTrimEditorCard" Visibility="Collapsed" Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource AccentBrush}" BorderThickness="1.2" CornerRadius="14" Padding="14" Margin="0,0,0,12">
                                    <StackPanel>
                                        <Grid Margin="0,0,0,10">
                                            <TextBlock Text="SELECT AUDIO PART" FontSize="10.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                            <TextBlock x:Name="AsTrimDurBadge" Text="Clip length: 0s" FontSize="11.5" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" HorizontalAlignment="Right"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,9">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="48"/>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="80"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="Start" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <Slider x:Name="AsRangeStartSlider" Grid.Column="1" Minimum="0" Maximum="100" Value="0" VerticalAlignment="Center" Margin="0,0,10,0" IsMoveToPointEnabled="True"/>
                                            <TextBox x:Name="AsRangeStartBox" Grid.Column="2" Style="{StaticResource ModernTextBox}" Height="29" FontSize="12" FontFamily="Consolas"/>
                                            <Button x:Name="AsSetInBtn" Grid.Column="3" Style="{StaticResource ChipButton}" Content="Use playhead" Margin="8,0,0,0" Height="29"/>
                                        </Grid>
                                        <Grid Margin="0,0,0,10">
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="48"/>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="80"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <TextBlock Grid.Column="0" Text="End" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                            <Slider x:Name="AsRangeEndSlider" Grid.Column="1" Style="{StaticResource EndSlider}" Minimum="0" Maximum="100" Value="10" VerticalAlignment="Center" Margin="0,0,10,0" IsMoveToPointEnabled="True"/>
                                            <TextBox x:Name="AsRangeEndBox" Grid.Column="2" Style="{StaticResource ModernTextBox}" Height="29" FontSize="12" FontFamily="Consolas"/>
                                            <Button x:Name="AsSetOutBtn" Grid.Column="3" Style="{StaticResource ChipButton}" Content="Use playhead" Margin="8,0,0,0" Height="29"/>
                                        </Grid>
                                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                            <Button x:Name="AsTrimCancelBtn" Style="{StaticResource SecondaryButton}" Content="Cancel" Height="31" Padding="13,0" Margin="0,0,7,0"/>
                                            <Button x:Name="AsTrimPreviewBtn" Style="{StaticResource SecondaryButton}" Content="Preview part" Height="31" Padding="13,0" Margin="0,0,7,0"/>
                                            <Button x:Name="AsTrimConfirmBtn" Style="{StaticResource PrimaryButton}" Height="31" Padding="16,0" Content="Trim This"/>
                                        </StackPanel>
                                    </StackPanel>
                                </Border>

                                <Border Style="{StaticResource Card}">
                                    <StackPanel>
                                        <Grid Margin="0,0,0,9">
                                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                                <TextBlock Text="MERGED AUDIO TIMELINE" FontSize="10.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" VerticalAlignment="Center"/>
                                                <Border Background="{DynamicResource BadgeBgBrush}" CornerRadius="6" Padding="8,2" Margin="9,0,0,0">
                                                    <TextBlock x:Name="AsTrimSummaryText" Text="0 clips • 00:00 total" FontSize="11" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}"/>
                                                </Border>
                                            </StackPanel>
                                            <Button x:Name="AsClearClipsBtn" Style="{StaticResource ChipButton}" Content="Clear all" HorizontalAlignment="Right"/>
                                        </Grid>

                                        <Border Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="11" Padding="9" MinHeight="82" Margin="0,0,0,12">
                                            <Grid>
                                                <ScrollViewer HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Disabled">
                                                    <ItemsControl x:Name="AsTrimClipsList">
                                                        <ItemsControl.ItemsPanel>
                                                            <ItemsPanelTemplate><StackPanel Orientation="Horizontal"/></ItemsPanelTemplate>
                                                        </ItemsControl.ItemsPanel>
                                                        <ItemsControl.ItemTemplate>
                                                            <DataTemplate>
                                                                <Border Background="{DynamicResource AccentSoftBrush}" BorderBrush="{DynamicResource AccentBrush}" BorderThickness="1" CornerRadius="10" Padding="10,8" Margin="0,0,8,0" MinWidth="150">
                                                                    <StackPanel>
                                                                        <Grid Margin="0,0,0,3">
                                                                            <TextBlock Text="{Binding IndexLabel}" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}"/>
                                                                            <TextBlock Text="{Binding DurationText}" FontSize="10" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Right"/>
                                                                        </Grid>
                                                                        <TextBlock Text="{Binding RangeText}" FontFamily="Consolas" FontSize="12" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" Margin="0,0,0,6"/>
                                                                        <StackPanel Orientation="Horizontal">
                                                                            <Button Uid="Play" Tag="{Binding}" Content="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="9.5" Width="25" Height="21" Padding="0" Margin="0,0,4,0" Style="{StaticResource ChipButton}"/>
                                                                            <Button Uid="Remove" Tag="{Binding}" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="9" Width="25" Height="21" Padding="0" Style="{StaticResource ChipButton}"/>
                                                                        </StackPanel>
                                                                    </StackPanel>
                                                                </Border>
                                                            </DataTemplate>
                                                        </ItemsControl.ItemTemplate>
                                                    </ItemsControl>
                                                </ScrollViewer>
                                                <TextBlock x:Name="AsTrimEmptyHint" Text="No clips yet. Click + Add Trim to cut &amp; merge audio parts." FontSize="11.5" Foreground="{DynamicResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center" Opacity="0.75"/>
                                            </Grid>
                                        </Border>

                                        <Grid>
                                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                                <TextBlock Text="Export format" FontSize="12" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                                <ComboBox x:Name="AsExportFormatBox" Style="{StaticResource ModernComboBox}" Width="110" Height="32"/>
                                            </StackPanel>
                                            <Button x:Name="AsExportMergeBtn" Style="{StaticResource PrimaryButton}" HorizontalAlignment="Right" Height="34" Padding="18,0" Content="Export &amp; Merge"/>
                                        </Grid>
                                    </StackPanel>
                                </Border>
                            </StackPanel>
                        </StackPanel>
                    </ScrollViewer>

                    <!-- COLLAPSIBLE LOG DRAWER -->
                    <Border x:Name="LogDrawer" Grid.Row="1" Visibility="Collapsed" Background="{DynamicResource CardAltBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="14" Padding="12" Margin="0,10,0,0">
                        <StackPanel>
                            <Grid Margin="0,0,0,6">
                                <TextBlock Text="ACTIVITY LOG" FontSize="10" FontWeight="Bold" Foreground="{DynamicResource MutedBrush}" VerticalAlignment="Center"/>
                                <Button x:Name="ClearLogButton" Style="{StaticResource ChipButton}" Content="Clear" HorizontalAlignment="Right"/>
                            </Grid>
                            <TextBox x:Name="LogBox" Style="{StaticResource ModernTextBox}" IsReadOnly="True" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top" Height="96" FontFamily="Consolas" FontSize="11" Padding="9,7" Foreground="{DynamicResource MutedBrush}"/>
                        </StackPanel>
                    </Border>

                    <!-- FLOATING ACTION DOCK -->
                    <Border Grid.Row="2" Background="{DynamicResource FooterBrush}" BorderBrush="{DynamicResource GlassBorderBrush}" BorderThickness="1" CornerRadius="16" Padding="16,11" Margin="0,12,0,0">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <ProgressBar x:Name="ProgressBar" Grid.Row="0" Style="{StaticResource ModernProgressBar}" Minimum="0" Maximum="100" Value="0" Margin="0,0,0,9"/>
                            <Grid Grid.Row="1">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock x:Name="StatusLabel" Grid.Column="0" Text="Paste a music or video link to get started." FontSize="12" Foreground="{DynamicResource MutedBrush}" TextTrimming="CharacterEllipsis" VerticalAlignment="Center" Margin="0,0,14,0"/>
                                <StackPanel Grid.Column="1" Orientation="Horizontal">
                                    <Button x:Name="PauseResumeButton" Style="{StaticResource SecondaryButton}" Margin="0,0,7,0" Height="34" Padding="12,0" Visibility="Collapsed">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock x:Name="PauseResumeIcon" Text="&#xE769;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                            <TextBlock x:Name="PauseResumeText" Text="Pause" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                    <Button x:Name="RetryButton" Style="{StaticResource SecondaryButton}" Margin="0,0,7,0" Height="34" Padding="12,0" Visibility="Collapsed">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                            <TextBlock Text="Retry" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                    <Button x:Name="ClearStudioButton" Style="{StaticResource SecondaryButton}" Margin="0,0,7,0" Height="34" Padding="11,0" ToolTip="Clear main Studio details for a new download">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                            <TextBlock Text="Clear" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                    <Button x:Name="ToggleLogButton" Style="{StaticResource SecondaryButton}" Margin="0,0,7,0" Height="34" Padding="11,0">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE756;" FontFamily="Segoe MDL2 Assets" FontSize="11.5" Margin="0,0,5,0" VerticalAlignment="Center"/>
                                            <TextBlock Text="Log" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                    <Button x:Name="CancelCloseButton" Style="{StaticResource SecondaryButton}" Margin="0,0,7,0" Height="34" MinWidth="70" Content="Close"/>
                                    <Button x:Name="DownloadButton" Style="{StaticResource PrimaryButton}" Height="34" Padding="18,0">
                                        <StackPanel Orientation="Horizontal">
                                            <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="12.5" Margin="0,0,7,0" VerticalAlignment="Center"/>
                                            <TextBlock Text="Download &amp; Save" VerticalAlignment="Center"/>
                                        </StackPanel>
                                    </Button>
                                </StackPanel>
                            </Grid>
                        </Grid>
                    </Border>
                </Grid>
            </Grid>
        </Grid>
    </Border>
</Window>
'@

# ---------------------------------------------------------------------------
# Helpers & Core Logic
# ---------------------------------------------------------------------------
function Set-Status {
    param([string]$Text)
    if ($script:StatusLabel) { $script:StatusLabel.Text = $Text }
}

function Write-Log {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text) -or -not $script:LogBox) { return }
    $script:LogBox.AppendText($Text + [Environment]::NewLine)
    if ($script:LogBox.Text.Length -gt 150000) {
        $script:LogBox.Text = $script:LogBox.Text.Substring($script:LogBox.Text.Length - 100000)
    }
    $script:LogBox.ScrollToEnd()
}

function Show-UiError {
    param([object]$ErrorRecord, [string]$Context = 'Error')
    $message = $Context + ': ' + [string]$ErrorRecord.Exception.Message
    Set-Status $message
    Write-Log $message
    Write-Diagnostic $message
    if ($ErrorRecord.ScriptStackTrace) { Write-Log ([string]$ErrorRecord.ScriptStackTrace) }
}

function Update-EmptyHints {
    if ($script:AudioEmptyHint) {
        $script:AudioEmptyHint.Visibility = if ($script:AudioItems.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
    if ($script:SubtitlesEmptyHint) {
        $script:SubtitlesEmptyHint.Visibility = if ($script:SubtitleItems.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
}

function Update-OutputControls {
    if (-not $script:VideoQualityBox -or -not $script:VideoQualityBox.SelectedItem) { return }
    $hasLink = -not [string]::IsNullOrWhiteSpace($script:Url)
    $isPlaceholder = [bool]$script:VideoQualityBox.SelectedItem.IsPlaceholder
    $audioOnly = [bool]$script:VideoQualityBox.SelectedItem.IsNoVideo
    $activeMedia = $hasLink -and -not $isPlaceholder
    if ($script:AudioFormatBox) { $script:AudioFormatBox.IsEnabled = $activeMedia -and $audioOnly -and -not $script:UiBusy }
    if ($script:AudioQualityBox) {
        $lossless = [string]$script:AudioFormatBox.SelectedItem -in @('FLAC', 'WAV', 'ALAC', 'Original')
        $script:AudioQualityBox.IsEnabled = $activeMedia -and $audioOnly -and -not $lossless -and -not $script:UiBusy
    }
    if ($script:ContainerBox) { $script:ContainerBox.IsEnabled = $activeMedia -and -not $audioOnly -and -not $script:UiBusy }
    if ($script:VideoBitrateBox) { $script:VideoBitrateBox.IsEnabled = $activeMedia -and -not $audioOnly -and -not $script:UiBusy }
    if ($script:EmbedSubsCheck) { $script:EmbedSubsCheck.IsEnabled = $activeMedia -and -not $audioOnly -and -not $script:UiBusy }
    if ($script:ChannelProfileButton) { $script:ChannelProfileButton.IsEnabled = -not $script:UiBusy -and -not [string]::IsNullOrWhiteSpace($script:ChannelUrl) }
    if ($script:DownloadProfileImageCheck) { $script:DownloadProfileImageCheck.IsEnabled = -not $script:UiBusy -and -not [string]::IsNullOrWhiteSpace($script:ChannelUrl) }
    if ($script:DownloadThumbnailCheck) { $script:DownloadThumbnailCheck.IsEnabled = -not $script:UiBusy -and -not [string]::IsNullOrWhiteSpace($script:ThumbnailUrl) }
    if ($script:ThumbnailFormatBox) { $script:ThumbnailFormatBox.IsEnabled = -not $script:UiBusy -and -not [string]::IsNullOrWhiteSpace($script:ThumbnailUrl) }
    if ($script:ProfileImageFormatBox) { $script:ProfileImageFormatBox.IsEnabled = -not $script:UiBusy -and -not [string]::IsNullOrWhiteSpace($script:ChannelUrl) }
    if ($script:QuickThumbDownloadBtn) { $script:QuickThumbDownloadBtn.IsEnabled = -not $script:UiBusy -and -not [string]::IsNullOrWhiteSpace($script:ThumbnailUrl) }
    if ($script:QuickAvatarDownloadBtn) { $script:QuickAvatarDownloadBtn.IsEnabled = -not $script:UiBusy -and -not [string]::IsNullOrWhiteSpace($script:ChannelUrl) }
    if ($script:QuickSubDownloadBtn) { $script:QuickSubDownloadBtn.IsEnabled = -not $script:UiBusy -and $script:SubtitleItems.Count -gt 0 -and $hasLink }
    if ($script:DownloadButton) {
        $inVs = ($script:TrimStudioView -and $script:TrimStudioView.Visibility -eq 'Visible' -and -not [string]::IsNullOrWhiteSpace($script:VsFilePath))
        $inAs = ($script:AudioStudioView -and $script:AudioStudioView.Visibility -eq 'Visible' -and -not [string]::IsNullOrWhiteSpace($script:AsFilePath))
        $canAct = (-not $script:UiBusy) -and ($activeMedia -or $inVs -or $inAs)
        $script:DownloadButton.IsEnabled = $canAct
        if ($inVs) {
            $script:DownloadButton.ToolTip = 'Save all Video Studio edits (audio + subtitles) to Muxed\Videos'
        } elseif ($inAs) {
            $inAsTrim = ($script:AsTrimPanel -and $script:AsTrimPanel.Visibility -eq 'Visible' -and $script:AsTrimClips.Count -gt 0)
            $script:DownloadButton.ToolTip = if ($inAsTrim) { 'Export & Merge trimmed audio clips' } else { 'Save Tags & Cover to original audio file' }
        } elseif ($activeMedia) {
            $script:DownloadButton.ToolTip = 'Download & save current selection'
        } else {
            $script:DownloadButton.ToolTip = 'Load a link or open a local file first'
        }
    }
}

function Update-LyricsControls {
    $enabled = ($script:DownloadLyricsCheck -and [bool]$script:DownloadLyricsCheck.IsChecked) -or ($script:EmbedLyricsCheck -and [bool]$script:EmbedLyricsCheck.IsChecked)
    if ($script:LyricsOptionsPanel) {
        $script:LyricsOptionsPanel.IsEnabled = $enabled
        $script:LyricsOptionsPanel.Opacity = if ($enabled) { 1.0 } else { 0.45 }
    }
    if ($script:LyricsStatusText) {
        $script:LyricsStatusText.Text = if ($enabled) { 'Saved next to your downloaded file or embedded.' } else { 'Enable Save file or Embed above.' }
    }
}

function Set-UiBusy {
    param([bool]$Busy)
    $script:UiBusy = $Busy
    foreach ($control in @(
        $script:RefreshButton, $script:PasteButton, $script:UrlBox, $script:VideoQualityBox,
        $script:ChannelProfileButton, $script:AudioTracksList, $script:AudioSelectAllButton,
        $script:AudioClearButton, $script:AudioNoAudioCheck, $script:ContainerBox, $script:VideoBitrateBox,
        $script:AudioFormatBox, $script:AudioQualityBox, $script:EmbedSubsCheck,
        $script:EmbedThumbnailCheck, $script:DownloadThumbnailCheck, $script:ThumbnailFormatBox,
        $script:DownloadProfileImageCheck, $script:ProfileImageFormatBox,
        $script:QuickThumbDownloadBtn, $script:QuickAvatarDownloadBtn, $script:QuickSubDownloadBtn,
        $script:TrimStartBox, $script:TrimEndBox, $script:SubtitlesList,
        $script:SubtitleSelectAllButton, $script:SubtitleClearButton,
        $script:OutputFolderBox, $script:BrowseOutputButton, $script:DownloadButton,
        $script:CheckUpdateButton, $script:CheckFfmpegUpdateButton
    )) {
        if ($control) { $control.IsEnabled = -not $Busy }
    }
    if ($script:CancelCloseButton) {
        $script:CancelCloseButton.Content = if ($Busy) { 'Cancel' } else { 'Close' }
        $script:CancelCloseButton.IsEnabled = $true
    }
    Update-OutputControls
}

function Set-ProgressIndeterminate {
    param([bool]$Indeterminate)
    if (-not $script:ProgressBar) { return }
    $script:ProgressBar.IsIndeterminate = $Indeterminate
    if (-not $Indeterminate) { $script:ProgressBar.Value = 0 }
}

function Remove-ThumbnailPreviewFiles {
    $directory = $script:ThumbnailPreviewDirectory
    if ([string]::IsNullOrWhiteSpace($directory) -or -not (Test-Path -LiteralPath $directory -PathType Container)) {
        $script:ThumbnailPreviewDirectory = ''
        return
    }
    try {
        foreach ($file in @(Get-ChildItem -LiteralPath $directory -File -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $directory -Force -ErrorAction SilentlyContinue
    } catch { Write-Diagnostic ('Could not clean thumbnail preview files: ' + $_.Exception.Message) }
    $script:ThumbnailPreviewDirectory = ''
}

function Clear-ThumbnailPreviewImage {
    if ($script:ThumbnailPreviewImage) { $script:ThumbnailPreviewImage.Source = $null }
    if ($script:TrimBackdropThumb) { $script:TrimBackdropThumb.Source = $null }
    if ($script:ThumbnailPlaceholder) { $script:ThumbnailPlaceholder.Visibility = 'Visible' }
    if ($script:ThumbClient) { try { $script:ThumbClient.CancelAsync(); $script:ThumbClient.Dispose() } catch { }; $script:ThumbClient = $null }
    $script:ThumbTask = $null
    Remove-ThumbnailPreviewFiles
}

function Start-ThumbnailPreview {
    if ([string]::IsNullOrWhiteSpace($script:ThumbnailUrl)) { return }
    # Fast direct HTTP download (~0.2s instead of spawning yt-dlp for 13s!)
    try {
        if ($script:ThumbClient) { try { $script:ThumbClient.CancelAsync(); $script:ThumbClient.Dispose() } catch { } }
        $client = New-Object System.Net.WebClient
        $client.Headers[[System.Net.HttpRequestHeader]::UserAgent] = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
        $script:ThumbClient = $client
        $script:ThumbTask = $client.DownloadDataTaskAsync([Uri]$script:ThumbnailUrl)
        Write-Diagnostic ('Fast thumbnail download started: ' + $script:ThumbnailUrl)
    } catch {
        Write-Diagnostic ('Fast thumbnail download could not start: ' + $_.Exception.Message)
    }
}

function Complete-FastThumbnailPreview {
    if (-not $script:ThumbTask -or -not $script:ThumbTask.IsCompleted) { return }
    $task = $script:ThumbTask
    $client = $script:ThumbClient
    $script:ThumbTask = $null
    $script:ThumbClient = $null
    try { if ($client) { $client.Dispose() } } catch { }
    if ($task.IsFaulted -or $task.IsCanceled) {
        # Fallback from maxresdefault.jpg -> mqdefault.jpg (true 16:9, zero black bars!)
        if ($script:ThumbnailUrl -match '/maxresdefault\.jpg$') {
            $script:ThumbnailUrl = $script:ThumbnailUrl -replace '/maxresdefault\.jpg$', '/mqdefault.jpg'
            Write-Diagnostic ('maxresdefault unavailable; trying 16:9 mqdefault: ' + $script:ThumbnailUrl)
            Start-ThumbnailPreview
            return
        }
        Write-Diagnostic 'Fast thumbnail download failed; falling back to yt-dlp.'
        if (-not $script:CurrentProcess -and -not [string]::IsNullOrWhiteSpace($script:ThumbnailUrl)) {
            $previewDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-preview-' + [Guid]::NewGuid().ToString('N'))
            try {
                [void][System.IO.Directory]::CreateDirectory($previewDirectory)
                $script:ThumbnailPreviewDirectory = $previewDirectory
                $outputTemplate = Join-Path $previewDirectory 'thumbnail.%(ext)s'
                Start-BackgroundProcess -Kind 'preview' -Arguments @('--ignore-config', '--skip-download', '--write-thumbnail', '--convert-thumbnails', 'jpg', '--no-playlist', '--no-progress', '--no-warnings', '--windows-filenames', '--ffmpeg-location', $script:Ffmpeg, '-o', $outputTemplate, $script:Url)
            } catch { Remove-ThumbnailPreviewFiles }
        }
        return
    }
    try {
        $bytes = $task.GetAwaiter().GetResult()
        if ($bytes -and $bytes.Length -gt 0) {
            $ms = New-Object System.IO.MemoryStream(,$bytes)
            $bitmap = New-Object System.Windows.Media.Imaging.BitmapImage
            $bitmap.BeginInit()
            $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bitmap.StreamSource = $ms
            $bitmap.EndInit()
            $bitmap.Freeze()
            $ms.Dispose()
            $script:ThumbnailPreviewImage.Source = $bitmap
            $script:ThumbnailPlaceholder.Visibility = 'Collapsed'
            if ($script:TrimBackdropThumb) { $script:TrimBackdropThumb.Source = $bitmap }
            Write-Diagnostic ('Fast thumbnail loaded (' + $bytes.Length + ' bytes).')
        }
    } catch {
        Write-Diagnostic ('Fast thumbnail decode failed: ' + $_.Exception.Message)
    }
}

function Quote-ProcessArgument {
    param([AllowEmptyString()][string]$Value)
    if ($null -eq $Value) { return '""' }
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]92) { $slashes++; continue }
        if ($character -eq [char]34) {
            [void]$builder.Append([char]92, ($slashes * 2) + 1)
            [void]$builder.Append([char]34)
            $slashes = 0
            continue
        }
        if ($slashes -gt 0) { [void]$builder.Append([char]92, $slashes) }
        [void]$builder.Append($character)
        $slashes = 0
    }
    if ($slashes -gt 0) { [void]$builder.Append([char]92, $slashes * 2) }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Get-SizeLabel {
    param([object]$Format, [object]$Duration = $null)
    $bytes = 0.0
    if ($Format.filesize) { $bytes = [double]$Format.filesize }
    elseif ($Format.filesize_approx) { $bytes = [double]$Format.filesize_approx }
    elseif ($Format.tbr -and $Duration) { $bytes = ([double]$Format.tbr * 1000.0 / 8.0) * [double]$Duration }
    elseif ($Format.abr -and $Duration) { $bytes = ([double]$Format.abr * 1000.0 / 8.0) * [double]$Duration }
    if ($bytes -le 0) { return 'size n/a' }
    if ($bytes -ge 1GB) { return ('~{0:N2} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('~{0:N1} MB' -f ($bytes / 1MB)) }
    if ($bytes -ge 1KB) { return ('~{0:N0} KB' -f ($bytes / 1KB)) }
    return ('~{0:N0} bytes' -f $bytes)
}

function Get-LanguageName {
    param([string]$Code)
    if ([string]::IsNullOrWhiteSpace($Code) -or $Code -eq 'und') { return 'Unknown language' }
    try { return [Globalization.CultureInfo]::GetCultureInfo($Code).EnglishName }
    catch { return $Code }
}

function Clear-Selections {
    $script:VideoQualityBox.Items.Clear()
    $script:AudioItems.Clear()
    $script:SubtitleItems.Clear()
    [void]$script:VideoQualityBox.Items.Add([pscustomobject]@{ Label = 'No video (Audio only)'; IsNoVideo = $true; FormatId = ''; Height = 0; Tag = 'No video'; Width = 0; HasAudio = $false })
    $script:VideoQualityBox.SelectedIndex = 0
    $script:AudioNoAudioCheck.IsChecked = $false
    Update-EmptyHints
    Set-Status 'Reading available video, audio, and subtitle options...'
}

function Start-BackgroundProcess {
    param([string]$Kind, [string[]]$Arguments, [string]$Executable = '')
    $exePath = if ([string]::IsNullOrWhiteSpace($Executable)) { $script:YtDlp } else { $Executable }
    if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) { throw "Executable was not found: $exePath" }
    $argumentLine = ($Arguments | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' '
    $process = New-Object MpvYoutubeDownloader.ProcessRunner
    try {
        $process.Start($exePath, $argumentLine, $script:RootPath)
        $script:CurrentProcess = $process
        $script:CurrentKind = $Kind
        Write-Diagnostic ('Started ' + $Kind + ' process. PID=' + $process.ProcessId + '; exe=' + $exePath + '; args=' + $argumentLine)
    } catch {
        $process.Dispose()
        throw
    }
}

function Format-ShortTime {
    param([double]$Seconds)
    if ($Seconds -lt 0 -or [double]::IsNaN($Seconds) -or [double]::IsInfinity($Seconds)) { $Seconds = 0 }
    $ts = [TimeSpan]::FromSeconds([math]::Floor($Seconds))
    if ($ts.TotalHours -ge 1) { return ('{0}:{1:D2}:{2:D2}' -f [int]$ts.TotalHours, $ts.Minutes, $ts.Seconds) }
    return ('{0:D2}:{1:D2}' -f $ts.Minutes, $ts.Seconds)
}

function Remove-MergeTempFiles {
    $dir = $script:MergeTempDirectory
    if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir -PathType Container)) {
        $script:MergeTempDirectory = ''
        return
    }
    try {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    } catch { Write-Diagnostic ('Could not clean merge temp files: ' + $_.Exception.Message) }
    $script:MergeTempDirectory = ''
}

function Update-TrimSummary {
    $count = $script:TrimClips.Count
    $total = 0.0
    for ($i = 0; $i -lt $count; $i++) {
        $clip = $script:TrimClips[$i]
        $clip.IndexLabel = ('CLIP {0}' -f ($i + 1))
        $total += [math]::Max(0.0, ($clip.EndSeconds - $clip.StartSeconds))
    }
    $totalText = Format-ShortTime $total
    if ($script:TrimSummaryText) {
        $word = if ($count -eq 1) { 'clip' } else { 'clips' }
        $script:TrimSummaryText.Text = ('{0} {1} • {2} total' -f $count, $word, $totalText)
    }
    if ($script:TrimEmptyHint) {
        $script:TrimEmptyHint.Visibility = if ($count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
    if ($script:MainTrimQueueBar) {
        if ($count -gt 0) {
            $word = if ($count -eq 1) { 'clip' } else { 'clips' }
            $script:MainTrimQueueBar.Visibility = 'Visible'
            $script:MainTrimQueueText.Text = ('{0} trim {1} queued ({2}) — will merge on Download' -f $count, $word, $totalText)
        } else {
            $script:MainTrimQueueBar.Visibility = 'Collapsed'
        }
    }
}

function Update-TrimEditorDurationBadge {
    try {
        $s = Convert-TrimTimeToSeconds ([string]$script:TrimRangeStartBox.Text) 'Start'
        $e = Convert-TrimTimeToSeconds ([string]$script:TrimRangeEndBox.Text) 'End'
        if ($null -ne $s -and $null -ne $e -and $e -gt $s) {
            $script:TrimEditorDurationBadge.Text = ('Clip length: ' + (Format-ShortTime ($e - $s)))
        } else {
            $script:TrimEditorDurationBadge.Text = 'End must be after Start'
        }
    } catch {
        $script:TrimEditorDurationBadge.Text = 'Invalid time format'
    }
}

function Stop-TrimPlayer {
    try {
        if ($script:TrimPlayer) {
            $script:TrimPlayer.Pause()
            $script:TrimIsPlaying = $false
            if ($script:TrimPlayPauseIcon) { $script:TrimPlayPauseIcon.Text = [char]0xE768 }
        }
    } catch { }
}

function Load-DownloadHistory {
    $script:HistoryItems.Clear()
    try {
        if (-not (Test-Path -LiteralPath $script:HistoryFilePath -PathType Leaf)) { return }
        $raw = Get-Content -Raw -Encoding UTF8 -LiteralPath $script:HistoryFilePath
        if ([string]::IsNullOrWhiteSpace($raw)) { return }
        # Properly unwrap PowerShell 5.1 ConvertFrom-Json arrays!
        $parsed = ConvertFrom-Json -InputObject $raw
        $arr = if ($parsed -is [System.Array]) { $parsed } else { @($parsed) }
        foreach ($entry in $arr) {
            if (-not $entry -or [string]::IsNullOrWhiteSpace([string]$entry.Title)) { continue }
            if ([string]$entry.Status -eq 'Cancelled') { continue }
            $hi = New-Object MpvYoutubeDownloader.HistoryItem
            $hi.Id = [string]$entry.Id
            $hi.Title = [string]$entry.Title
            $hi.Url = [string]$entry.Url
            $hi.FormatLabel = [string]$entry.FormatLabel
            $hi.Folder = [string]$entry.Folder
            $hi.Timestamp = [string]$entry.Timestamp
            $hi.Status = [string]$entry.Status
            $hi.ProgressText = [string]$entry.ProgressText
            $hi.CanRetry = ($hi.Status -in @('Paused', 'Failed')) -and -not [string]::IsNullOrWhiteSpace($hi.Url)
            $hi.ActionLabel = if ($hi.Status -eq 'Paused') { 'Resume' } else { 'Retry' }
            if ($entry.JobArguments) { $hi.JobArguments = [string[]]@($entry.JobArguments) }
            $script:HistoryItems.Add($hi)
        }
    } catch { Write-Diagnostic ('Could not load history: ' + $_.Exception.Message) }
    Refresh-HistoryView
}

function Save-DownloadHistory {
    try {
        $dir = Split-Path -Parent $script:HistoryFilePath
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($dir) }
        $export = @($script:HistoryItems | Select-Object -First 150 | ForEach-Object {
            [pscustomobject]@{
                Id = $_.Id
                Title = $_.Title
                Url = $_.Url
                FormatLabel = $_.FormatLabel
                Folder = $_.Folder
                Timestamp = $_.Timestamp
                Status = $_.Status
                ProgressText = $_.ProgressText
                JobArguments = $_.JobArguments
            }
        })
        $json = ConvertTo-Json -InputObject $export -Depth 4
        [System.IO.File]::WriteAllText($script:HistoryFilePath, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Diagnostic ('Could not save history: ' + $_.Exception.Message) }
}

function Refresh-HistoryView {
    if ($null -eq $script:HistoryFilteredItems) { return }
    $script:HistoryFilteredItems.Clear()
    $filter = $script:HistoryFilter
    foreach ($item in $script:HistoryItems) {
        if ($filter -eq 'All' -or $item.Status -eq $filter) {
            $script:HistoryFilteredItems.Add($item)
        }
    }
    if ($script:HistoryEmptyHint) {
        $script:HistoryEmptyHint.Visibility = if ($script:HistoryFilteredItems.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
    if ($script:HistorySubtitle) {
        $cAll = $script:HistoryItems.Count
        $cDone = @($script:HistoryItems | Where-Object { $_.Status -eq 'Completed' }).Count
        $cPaused = @($script:HistoryItems | Where-Object { $_.Status -eq 'Paused' }).Count
        $cFail = @($script:HistoryItems | Where-Object { $_.Status -eq 'Failed' }).Count
        $script:HistorySubtitle.Text = ('{0} total  •  {1} completed  •  {2} paused  •  {3} failed' -f $cAll, $cDone, $cPaused, $cFail)
    }
}

function Update-DockActionButtons {
    if ($script:PauseResumeButton) {
        if ($script:CurrentProcess -and $script:CurrentKind -eq 'download') {
            $script:PauseResumeButton.Visibility = 'Visible'
            $script:PauseResumeIcon.Text = [char]0xE769
            $script:PauseResumeText.Text = 'Pause'
        } elseif ($script:PausedState) {
            $script:PauseResumeButton.Visibility = 'Visible'
            $script:PauseResumeIcon.Text = [char]0xE768
            $script:PauseResumeText.Text = 'Resume'
        } else {
            $script:PauseResumeButton.Visibility = 'Collapsed'
        }
    }
    if ($script:RetryButton) {
        $showRetry = (-not $script:CurrentProcess) -and ($null -ne $script:RetryState)
        $script:RetryButton.Visibility = if ($showRetry) { 'Visible' } else { 'Collapsed' }
    }
}

function Stop-AudioStudioPlayer {
    try {
        if ($script:AsPlayer) {
            $script:AsPlayer.Pause()
            $script:AsIsPlaying = $false
            if ($script:AsPlayPauseIcon) { $script:AsPlayPauseIcon.Text = [char]0xE768 }
        }
    } catch { }
}

function Show-AudioStudioView {
    Stop-TrimPlayer
    if ($script:MainScroll) { $script:MainScroll.Visibility = 'Collapsed' }
    if ($script:TrimStudioView) { $script:TrimStudioView.Visibility = 'Collapsed' }
    if ($script:HistoryView) { $script:HistoryView.Visibility = 'Collapsed' }
    if ($script:SettingsView) { $script:SettingsView.Visibility = 'Collapsed' }
    if ($script:AudioStudioView) { $script:AudioStudioView.Visibility = 'Visible' }
    Update-AsTrimSummary
    Update-OutputControls
}

function Show-HistoryView {
    Stop-TrimPlayer
    Stop-AudioStudioPlayer
    if ($script:MainScroll) { $script:MainScroll.Visibility = 'Collapsed' }
    if ($script:TrimStudioView) { $script:TrimStudioView.Visibility = 'Collapsed' }
    if ($script:AudioStudioView) { $script:AudioStudioView.Visibility = 'Collapsed' }
    if ($script:SettingsView) { $script:SettingsView.Visibility = 'Collapsed' }
    if ($script:HistoryView) { $script:HistoryView.Visibility = 'Visible' }
    Refresh-HistoryView
    Update-OutputControls
}

function Show-SettingsView {
    Stop-TrimPlayer
    Stop-AudioStudioPlayer
    if ($script:MainScroll) { $script:MainScroll.Visibility = 'Collapsed' }
    if ($script:TrimStudioView) { $script:TrimStudioView.Visibility = 'Collapsed' }
    if ($script:AudioStudioView) { $script:AudioStudioView.Visibility = 'Collapsed' }
    if ($script:HistoryView) { $script:HistoryView.Visibility = 'Collapsed' }
    if ($script:SettingsView) { $script:SettingsView.Visibility = 'Visible' }
    if ($script:SettingsOutputFolderText -and $script:OutputFolderBox) {
        $script:SettingsOutputFolderText.Text = $script:OutputFolderBox.Text
    }
    Update-OutputControls
}

function Show-MainStudioView {
    Stop-TrimPlayer
    Stop-AudioStudioPlayer
    if ($script:TrimStudioView) { $script:TrimStudioView.Visibility = 'Collapsed' }
    if ($script:HistoryView) { $script:HistoryView.Visibility = 'Collapsed' }
    if ($script:AudioStudioView) { $script:AudioStudioView.Visibility = 'Collapsed' }
    if ($script:SettingsView) { $script:SettingsView.Visibility = 'Collapsed' }
    if ($script:MainScroll) { $script:MainScroll.Visibility = 'Visible' }
    Update-OutputControls
}

function Update-AsTrimSummary {
    $count = $script:AsTrimClips.Count
    $total = 0.0
    for ($i = 0; $i -lt $count; $i++) {
        $c = $script:AsTrimClips[$i]
        $c.IndexLabel = ('CLIP {0}' -f ($i + 1))
        $total += [math]::Max(0.0, ($c.EndSeconds - $c.StartSeconds))
    }
    if ($script:AsTrimSummaryText) {
        $w = if ($count -eq 1) { 'clip' } else { 'clips' }
        $script:AsTrimSummaryText.Text = ('{0} {1} • {2} total' -f $count, $w, (Format-ShortTime $total))
    }
    if ($script:AsTrimEmptyHint) {
        $script:AsTrimEmptyHint.Visibility = if ($count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
}

function Set-AsCoverPreview {
    param([string]$ImagePath)
    if ([string]::IsNullOrWhiteSpace($ImagePath) -or -not (Test-Path -LiteralPath $ImagePath -PathType Leaf)) { return }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($ImagePath)
        $ms = New-Object System.IO.MemoryStream(,$bytes)
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.StreamSource = $ms
        $bmp.EndInit()
        $bmp.Freeze()
        $ms.Dispose()
        $script:AsCoverImage.Source = $bmp
        $script:AsCoverPlaceholder.Visibility = 'Collapsed'
        $script:AsCoverTempPath = $ImagePath
    } catch { Write-Diagnostic ('Cover preview load failed: ' + $_.Exception.Message) }
}

function Open-AudioStudioFile {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Audio files|*.mp3;*.m4a;*.flac;*.wav;*.ogg;*.opus;*.aac;*.alac|All files|*.*'
    $dlg.Title = 'Choose an audio file'
    if ($dlg.ShowDialog() -ne $true -or [string]::IsNullOrWhiteSpace($dlg.FileName)) { return }

    Stop-AudioStudioPlayer
    $path = $dlg.FileName
    $script:AsFilePath = $path
    $script:AsTrimClips.Clear()
    $script:AsDuration = 0.0
    $script:AsCoverTempPath = ''
    $script:AsCoverImage.Source = $null
    $script:AsCoverPlaceholder.Visibility = 'Visible'
    $script:AsMatchCombo.Visibility = 'Collapsed'
    $script:AsMatchCombo.Items.Clear()
    $script:AsFileSubtitle.Text = [System.IO.Path]::GetFileName($path)

    # Read existing duration & tags with ffprobe
    $baseClean = [regex]::Replace([System.IO.Path]::GetFileNameWithoutExtension($path), '\s*\[[^\]]+\]\s*$', '').Trim()
    $script:AsTagTitleBox.Text = $baseClean
    $script:AsTagArtistBox.Text = ''
    $script:AsTagAlbumBox.Text = ''
    $script:AsTagYearBox.Text = ''
    $script:AsTagGenreBox.Text = ''

    $ffprobePath = Join-Path $script:RootPath 'ffprobe.exe'
    if (Test-Path -LiteralPath $ffprobePath -PathType Leaf) {
        try {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $ffprobePath
            $psi.Arguments = '-v quiet -print_format json -show_format ' + (Quote-ProcessArgument $path)
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
            $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
            $p = [System.Diagnostics.Process]::Start($psi)
            $json = $p.StandardOutput.ReadToEnd()
            $p.WaitForExit()
            $p.Dispose()
            if (-not [string]::IsNullOrWhiteSpace($json)) {
                $info = ConvertFrom-Json -InputObject $json
                if ($info.format.duration) { $script:AsDuration = [double]$info.format.duration }
                if ($info.format.tags) {
                    $tags = $info.format.tags
                    foreach ($prop in $tags.PSObject.Properties) {
                        $k = $prop.Name.ToLowerInvariant()
                        $v = [string]$prop.Value
                        if ($k -eq 'title' -and $v) { $script:AsTagTitleBox.Text = $v }
                        elseif ($k -eq 'artist' -and $v) { $script:AsTagArtistBox.Text = $v }
                        elseif ($k -eq 'album' -and $v) { $script:AsTagAlbumBox.Text = $v }
                        elseif ($k -in @('date', 'year') -and $v) { $script:AsTagYearBox.Text = ($v -replace '^(\d{4}).*$', '$1') }
                        elseif ($k -eq 'genre' -and $v) { $script:AsTagGenreBox.Text = $v }
                    }
                }
            }
        } catch { Write-Diagnostic ('ffprobe read error: ' + $_.Exception.Message) }
    }

    $script:AsSearchBox.Text = (($script:AsTagArtistBox.Text + ' ' + $script:AsTagTitleBox.Text).Trim())
    if ($script:AsDuration -gt 0) {
        $script:AsSeekSlider.Maximum = $script:AsDuration
        $script:AsRangeStartSlider.Maximum = $script:AsDuration
        $script:AsRangeEndSlider.Maximum = $script:AsDuration
        $script:AsTotalTimeText.Text = Format-ShortTime $script:AsDuration
    }
    if ($script:AsFileMetaText) {
        $aSizeMb = (Get-Item -LiteralPath $path).Length / 1MB
        $aMeta = ('Size: {0:N1} MB' -f $aSizeMb)
        if ($script:AsDuration -gt 0) { $aMeta += ('  •  ' + (Format-ShortTime $script:AsDuration)) }
        $aExt = [System.IO.Path]::GetExtension($path).TrimStart('.').ToUpperInvariant()
        if ($aExt) { $aMeta += ('  •  ' + $aExt) }
        $script:AsFileMetaText.Text = $aMeta
    }
    try {
        $script:AsPlayer.Close()
        $script:AsPlayer.Source = New-Object System.Uri($path)
    } catch { }
    Update-AsTrimSummary
    Update-OutputControls
    $script:AsTagStatusText.Text = 'Loaded! Click Auto Fetch to find real tags & cover.'
    $script:AsTagStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
}

function Invoke-AsAutoCoverFetch {
    $q = (($script:AsTagArtistBox.Text + ' ' + $script:AsTagTitleBox.Text).Trim())
    if ([string]::IsNullOrWhiteSpace($q)) { $q = ([string]$script:AsSearchBox.Text).Trim() }
    if ([string]::IsNullOrWhiteSpace($q)) {
        $script:AsCoverInfoText.Text = 'Enter a song Title/Artist first.'
        return
    }
    $script:AsCoverInfoText.Text = 'Searching official album cover...'
    $script:Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = New-Object System.Text.UTF8Encoding($false)
    $wc.Headers[[System.Net.HttpRequestHeader]::UserAgent] = 'TubeMon/2.0 (Windows)'
    $artUrl = ''
    $srcName = ''

    try {
        # 1. iTunes Search API (official 600x600 artwork — reliable across all tracks!)
        try {
            $json = $wc.DownloadString('https://itunes.apple.com/search?term=' + [Uri]::EscapeDataString($q) + '&entity=song&limit=5')
            $res = ConvertFrom-Json -InputObject $json
            $hit = @($res.results | Where-Object { $_ -and $_.artworkUrl100 } | Select-Object -First 1)
            if ($hit.Count -gt 0) {
                $artUrl = ([string]$hit[0].artworkUrl100) -replace '100x100bb', '600x600bb'
                $srcName = 'iTunes'
            }
        } catch { Write-Diagnostic ('iTunes cover search failed: ' + $_.Exception.Message) }

        # 2. Fallback: MusicBrainz + Cover Art Archive
        if ([string]::IsNullOrWhiteSpace($artUrl)) {
            try {
                $mbUrl = 'https://musicbrainz.org/ws/2/release/?query=' + [Uri]::EscapeDataString($q) + '&fmt=json&limit=3'
                $mbJson = $wc.DownloadString($mbUrl)
                $mb = ConvertFrom-Json -InputObject $mbJson
                foreach ($rel in @($mb.releases)) {
                    if ($rel -and $rel.id) {
                        $artUrl = 'https://coverartarchive.org/release/' + [string]$rel.id + '/front-500'
                        $srcName = 'Cover Art Archive'
                        break
                    }
                }
            } catch { Write-Diagnostic ('MusicBrainz cover search failed: ' + $_.Exception.Message) }
        }

        if (-not [string]::IsNullOrWhiteSpace($artUrl)) {
            $bytes = $wc.DownloadData($artUrl)
            if ($bytes -and $bytes.Length -gt 500) {
                $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-cover-' + [Guid]::NewGuid().ToString('N') + '.jpg')
                [System.IO.File]::WriteAllBytes($tmp, $bytes)
                Set-AsCoverPreview $tmp
                $script:AsCoverImage.UpdateLayout()
                $script:AsCoverInfoText.Text = ('Real cover fetched ({0})!' -f $srcName)
                $script:AsTagStatusText.Text = 'Cover updated! Click Save Tags & Cover.'
                $script:AsTagStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                Write-Log ('Fetched official album cover from ' + $srcName + (' ({0:N0} KB).' -f ($bytes.Length / 1KB)))
                Write-Diagnostic ('Auto cover loaded from ' + $srcName + ': ' + $artUrl + ' (' + $bytes.Length + ' bytes)')
            } else {
                $script:AsCoverInfoText.Text = 'Cover image was empty. Try Pick Image.'
            }
        } else {
            $script:AsCoverInfoText.Text = 'No official cover found. Try Pick Image.'
        }
    } catch {
        $script:AsCoverInfoText.Text = 'Cover fetch failed. Try Pick Image.'
        Write-Diagnostic ('Auto cover download error: ' + $_.Exception.Message)
    } finally { $wc.Dispose() }
}

function Update-VsAudioControls {
    if (-not $script:VsAudioFormatBox -or -not $script:VsAudioFormatBox.SelectedItem) { return }
    $fmt = ([string]$script:VsAudioFormatBox.SelectedItem).ToLowerInvariant()
    $isLossless = $fmt -in @('wav', 'flac')
    if ($script:VsAudioQualityBox) { $script:VsAudioQualityBox.IsEnabled = -not $isLossless }
    if ($script:VsAudioRunBtn) { $script:VsAudioRunBtn.Content = 'Convert to ' + $fmt.ToUpperInvariant() }
}

$script:VsAddSubItems = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:VsAddAudioItems = New-Object System.Collections.ObjectModel.ObservableCollection[object]

function Update-VsMuxEmptyHints {
    if ($script:VsAddSubEmptyHint) {
        $script:VsAddSubEmptyHint.Visibility = if ($script:VsAddSubItems.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
    if ($script:VsAddAudioEmptyHint) {
        $script:VsAddAudioEmptyHint.Visibility = if ($script:VsAddAudioItems.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    }
}

$script:VsMuxLanguageChoices = @(
    'Auto (und)',
    'English (eng)',
    'Hindi (hin)',
    'Japanese (jpn)',
    'Spanish (spa)',
    'French (fra)',
    'German (deu)',
    'Korean (kor)',
    'Chinese (zho)',
    'Arabic (ara)',
    'Portuguese (por)',
    'Russian (rus)',
    'Italian (ita)',
    'Tamil (tam)',
    'Telugu (tel)',
    'Bengali (ben)'
)

function Get-VsMuxLangCodeFromLabel {
    param([string]$Label)
    if ($Label -match '\((?<code>[a-z]{3})\)') { return $Matches.code }
    return 'und'
}

function Get-VsMuxLabelFromCode {
    param([string]$Code)
    if ([string]::IsNullOrWhiteSpace($Code)) { return 'Auto (und)' }
    $c = $Code.Trim().ToLowerInvariant()
    $map = @{
        'en' = 'eng'; 'hi' = 'hin'; 'ja' = 'jpn'; 'es' = 'spa'; 'fr' = 'fra'; 'de' = 'deu'
        'ko' = 'kor'; 'zh' = 'zho'; 'ar' = 'ara'; 'pt' = 'por'; 'ru' = 'rus'; 'it' = 'ita'
        'ta' = 'tam'; 'te' = 'tel'; 'bn' = 'ben'
    }
    if ($map.ContainsKey($c)) { $c = $map[$c] }
    foreach ($choice in $script:VsMuxLanguageChoices) {
        if ($choice -like ('*(' + $c + ')')) { return $choice }
    }
    return 'Auto (und)'
}

function Add-VsSubtitleFiles {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Subtitle files|*.srt;*.ass;*.ssa;*.vtt;*.sub;*.sup|All files|*.*'
    $dlg.Multiselect = $true
    $dlg.Title = 'Select subtitle file(s) to add'
    if ($dlg.ShowDialog() -ne $true) { return }
    foreach ($f in $dlg.FileNames) {
        $id = [Guid]::NewGuid().ToString('N')
        $script:VsAddSubItems.Add([pscustomobject]@{
            Id              = $id
            DecTag          = 'dec|' + $id
            IncTag          = 'inc|' + $id
            DelTag          = 'del|' + $id
            IsExisting      = $false
            StreamIndex     = -1
            FilePath        = $f
            FileName        = [System.IO.Path]::GetFileName($f)
            LanguageChoices = $script:VsMuxLanguageChoices
            LanguageLabel   = 'Auto (und)'
            OffsetMs        = '0'
        })
    }
    Update-VsMuxEmptyHints
}

function Add-VsAudioFiles {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Audio files|*.mp3;*.m4a;*.aac;*.wav;*.flac;*.opus;*.ogg;*.wma|All files|*.*'
    $dlg.Multiselect = $true
    $dlg.Title = 'Select audio file(s) to add'
    if ($dlg.ShowDialog() -ne $true) { return }
    foreach ($f in $dlg.FileNames) {
        $id = [Guid]::NewGuid().ToString('N')
        $script:VsAddAudioItems.Add([pscustomobject]@{
            Id              = $id
            DecTag          = 'dec|' + $id
            IncTag          = 'inc|' + $id
            DelTag          = 'del|' + $id
            IsExisting      = $false
            StreamIndex     = -1
            FilePath        = $f
            FileName        = [System.IO.Path]::GetFileName($f)
            LanguageChoices = $script:VsMuxLanguageChoices
            LanguageLabel   = 'Auto (und)'
            OffsetMs        = '0'
        })
    }
    Update-VsMuxEmptyHints
}

function Start-VsSaveAllInOne {
    if ($script:CurrentProcess) { Set-Status 'Wait for the active operation to finish first.'; return }
    if ([string]::IsNullOrWhiteSpace($script:VsFilePath) -or -not (Test-Path -LiteralPath $script:VsFilePath -PathType Leaf)) {
        Set-Status 'Open a local video file first!'
        return
    }
    $audItems = @($script:VsAddAudioItems)
    $subItems = @($script:VsAddSubItems)

    $dir = Get-FeatureOutputFolder 'Muxed\Videos'
    $base = [System.IO.Path]::GetFileNameWithoutExtension($script:VsFilePath)
    $srcExt = [System.IO.Path]::GetExtension($script:VsFilePath).TrimStart('.').ToLowerInvariant()
    $outExt = if ($srcExt -notin @('mkv', 'mp4', 'mov')) { 'mkv' } else { $srcExt }
    $outStem = Get-UniqueOutputStem -Folder $dir -BaseName ($base + ' [edited]') -Extension $outExt
    $outPath = Join-Path $dir ($outStem + '.' + $outExt)

    $audioTracks = @()
    foreach ($it in $audItems) {
        $off = 0.0; [void][double]::TryParse(([string]$it.OffsetMs).Trim(), [ref]$off)
        $audioTracks += [pscustomobject]@{
            IsExisting  = [bool]$it.IsExisting
            StreamIndex = [int]$it.StreamIndex
            FilePath    = [string]$it.FilePath
            Language    = (Get-VsMuxLangCodeFromLabel ([string]$it.LanguageLabel))
            OffsetSec   = [math]::Round($off / 1000.0, 3)
        }
    }
    $subTracks = @()
    foreach ($it in $subItems) {
        $off = 0.0; [void][double]::TryParse(([string]$it.OffsetMs).Trim(), [ref]$off)
        $subTracks += [pscustomobject]@{
            IsExisting  = [bool]$it.IsExisting
            StreamIndex = [int]$it.StreamIndex
            FilePath    = [string]$it.FilePath
            Language    = (Get-VsMuxLangCodeFromLabel ([string]$it.LanguageLabel))
            OffsetSec   = [math]::Round($off / 1000.0, 3)
        }
    }

    $payload = [pscustomobject]@{
        Ffmpeg      = $script:Ffmpeg
        Source      = $script:VsFilePath
        OutPath     = $outPath
        OutExt      = $outExt
        AudioTracks = $audioTracks
        SubTracks   = $subTracks
    }
    $tempJobs = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-alljobs-' + [Guid]::NewGuid().ToString('N') + '.json')
    $tempPs1  = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-all-' + [Guid]::NewGuid().ToString('N') + '.ps1')
    [System.IO.File]::WriteAllText($tempJobs, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))

    $runnerCode = @'
param([string]$JobFile)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try {
    $data = Get-Content -Raw -LiteralPath $JobFile -Encoding UTF8 | ConvertFrom-Json
    $aList = if ($null -eq $data.AudioTracks) { @() } elseif ($data.AudioTracks -is [System.Array]) { $data.AudioTracks } else { @($data.AudioTracks) }
    $sList = if ($null -eq $data.SubTracks)   { @() } elseif ($data.SubTracks   -is [System.Array]) { $data.SubTracks }   else { @($data.SubTracks) }

    $ffArgs = New-Object System.Collections.Generic.List[string]
    $ffArgs.Add('-y'); $ffArgs.Add('-v'); $ffArgs.Add('error')
    $ffArgs.Add('-i'); $ffArgs.Add([string]$data.Source)

    $nextIdx = 1
    $aMaps = New-Object System.Collections.Generic.List[string]
    foreach ($t in $aList) {
        if ([bool]$t.IsExisting) { $aMaps.Add('0:' + [string]$t.StreamIndex) }
        else {
            $off = [double]$t.OffsetSec
            if ([math]::Abs($off) -gt 0.0001) { $ffArgs.Add('-itsoffset'); $ffArgs.Add($off.ToString([System.Globalization.CultureInfo]::InvariantCulture)) }
            $ffArgs.Add('-i'); $ffArgs.Add([string]$t.FilePath)
            $aMaps.Add($nextIdx.ToString() + ':a:0'); $nextIdx++
        }
    }
    $sMaps = New-Object System.Collections.Generic.List[string]
    foreach ($t in $sList) {
        if ([bool]$t.IsExisting) { $sMaps.Add('0:' + [string]$t.StreamIndex) }
        else {
            $off = [double]$t.OffsetSec
            if ([math]::Abs($off) -gt 0.0001) { $ffArgs.Add('-itsoffset'); $ffArgs.Add($off.ToString([System.Globalization.CultureInfo]::InvariantCulture)) }
            $ffArgs.Add('-i'); $ffArgs.Add([string]$t.FilePath)
            $sMaps.Add($nextIdx.ToString() + ':0'); $nextIdx++
        }
    }

    $ffArgs.Add('-map'); $ffArgs.Add('0:v:0')
    foreach ($m in $aMaps) { $ffArgs.Add('-map'); $ffArgs.Add($m) }
    foreach ($m in $sMaps) { $ffArgs.Add('-map'); $ffArgs.Add($m) }

    $ffArgs.Add('-c:v'); $ffArgs.Add('copy')
    if ($data.OutExt -in @('mp4', 'mov')) {
        $ffArgs.Add('-c:a'); $ffArgs.Add('aac'); $ffArgs.Add('-b:a'); $ffArgs.Add('192k')
        $ffArgs.Add('-c:s'); $ffArgs.Add('mov_text')
    } else {
        $ffArgs.Add('-c:a'); $ffArgs.Add('copy')
        $ffArgs.Add('-c:s'); $ffArgs.Add('copy')
    }
    for ($i = 0; $i -lt $aList.Count; $i++) {
        $lang = [string]$aList[$i].Language
        if ($lang) { $ffArgs.Add('-metadata:s:a:' + $i.ToString()); $ffArgs.Add('language=' + $lang) }
    }
    for ($i = 0; $i -lt $sList.Count; $i++) {
        $lang = [string]$sList[$i].Language
        if ($lang) { $ffArgs.Add('-metadata:s:s:' + $i.ToString()); $ffArgs.Add('language=' + $lang) }
    }
    $ffArgs.Add([string]$data.OutPath)

    $errText = (& ([string]$data.Ffmpeg) @ffArgs 2>&1 | Out-String).Trim()
    $ec = $LASTEXITCODE
    $exists = Test-Path -LiteralPath ([string]$data.OutPath) -PathType Leaf
    $sz = if ($exists) { (Get-Item -LiteralPath ([string]$data.OutPath)).Length } else { 0 }
    if ($ec -eq 0 -and $exists -and $sz -gt 0) {
        Write-Output ('MUX_DONE|1|' + $sz + '|' + [System.IO.Path]::GetFileName([string]$data.OutPath))
    } else {
        Write-Output ('MUX_DONE|0|0|' + [System.IO.Path]::GetFileName([string]$data.OutPath))
        if ($errText) { Write-Output ('  ffmpeg: ' + $errText) }
    }
} catch {
    Write-Output ('MUX_ERROR: ' + $_.Exception.Message)
    Write-Output 'MUX_DONE|0|0|'
} finally {
    if (Test-Path -LiteralPath $JobFile) { Remove-Item -LiteralPath $JobFile -Force -ErrorAction SilentlyContinue }
    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) { Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue }
}
'@
    [System.IO.File]::WriteAllText($tempPs1, $runnerCode, (New-Object System.Text.UTF8Encoding($true)))

    $script:UpdateOutput.Clear()
    $script:VsMuxMode = 'all'
    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    Set-Status ('Saving all edits (audio + subtitles) -> ' + [System.IO.Path]::GetFileName($outPath))
    Write-Log ('Video Studio Save All: ' + $audioTracks.Count + ' audio, ' + $subTracks.Count + ' sub(s) -> ' + $outPath)
    try {
        $psExe = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { $psExe = 'powershell.exe' }
        Start-BackgroundProcess -Kind 'video-mux' -Executable $psExe -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tempPs1, '-JobFile', $tempJobs)
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Show-UiError $_ 'Could not save combined edits'
    }
}

function Start-VsMuxOperation {
    param([ValidateSet('subs', 'audio')][string]$Mode)
    if ($script:CurrentProcess) { Set-Status 'Wait for the active operation to finish first.'; return }
    $statusCtrl = if ($Mode -eq 'subs') { $script:VsAddSubStatusText } else { $script:VsAddAudioStatusText }
    if ([string]::IsNullOrWhiteSpace($script:VsFilePath) -or -not (Test-Path -LiteralPath $script:VsFilePath -PathType Leaf)) {
        if ($statusCtrl) { $statusCtrl.Text = 'Open a video file first!' }
        return
    }
    $items = if ($Mode -eq 'subs') { @($script:VsAddSubItems) } else { @($script:VsAddAudioItems) }
    if ($items.Count -eq 0) {
        if ($statusCtrl) { $statusCtrl.Text = if ($Mode -eq 'subs') { 'Add at least one subtitle file first!' } else { 'Add at least one audio file first!' } }
        return
    }
    $dir = Get-FeatureOutputFolder 'Muxed\Videos'
    $base = [System.IO.Path]::GetFileNameWithoutExtension($script:VsFilePath)
    $srcExt = [System.IO.Path]::GetExtension($script:VsFilePath).TrimStart('.').ToLowerInvariant()
    $outExt = if ($Mode -eq 'subs' -and $srcExt -notin @('mkv', 'mp4', 'mov')) { 'mkv' } elseif ($Mode -eq 'audio' -and $srcExt -notin @('mkv', 'mp4', 'mov', 'webm')) { 'mkv' } else { $srcExt }
    $tag = if ($Mode -eq 'subs') { ' [subbed]' } else { ' [multi-audio]' }
    $outStem = Get-UniqueOutputStem -Folder $dir -BaseName ($base + $tag) -Extension $outExt
    $outPath = Join-Path $dir ($outStem + '.' + $outExt)

    $tracks = @()
    foreach ($it in $items) {
        $off = 0.0
        $rawOff = ([string]$it.OffsetMs).Trim()
        [void][double]::TryParse($rawOff, [ref]$off)
        $lang = Get-VsMuxLangCodeFromLabel ([string]$it.LanguageLabel)
        $tracks += [pscustomobject]@{
            IsExisting  = [bool]$it.IsExisting
            StreamIndex = [int]$it.StreamIndex
            FilePath    = [string]$it.FilePath
            Language    = $lang
            OffsetSec   = [math]::Round($off / 1000.0, 3)
        }
    }
    $payload = [pscustomobject]@{
        Mode     = $Mode
        Ffmpeg   = $script:Ffmpeg
        Source   = $script:VsFilePath
        OutPath  = $outPath
        OutExt   = $outExt
        Tracks   = $tracks
    }
    $tempJobs = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-muxjobs-' + [Guid]::NewGuid().ToString('N') + '.json')
    $tempPs1  = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-mux-' + [Guid]::NewGuid().ToString('N') + '.ps1')
    [System.IO.File]::WriteAllText($tempJobs, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))

    $runnerCode = @'
param([string]$JobFile)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try {
    $data = Get-Content -Raw -LiteralPath $JobFile -Encoding UTF8 | ConvertFrom-Json
    $tracks = if ($data.Tracks -is [System.Array]) { $data.Tracks } else { @($data.Tracks) }
    $ffArgs = New-Object System.Collections.Generic.List[string]
    $ffArgs.Add('-y'); $ffArgs.Add('-v'); $ffArgs.Add('error')
    $ffArgs.Add('-i'); $ffArgs.Add([string]$data.Source)
    $extMapList = New-Object System.Collections.Generic.List[string]
    $nextInputIdx = 1
    foreach ($t in $tracks) {
        if ([bool]$t.IsExisting) {
            $extMapList.Add('0:' + [string]$t.StreamIndex)
        } else {
            $off = [double]$t.OffsetSec
            if ([math]::Abs($off) -gt 0.0001) {
                $ffArgs.Add('-itsoffset')
                $ffArgs.Add($off.ToString([System.Globalization.CultureInfo]::InvariantCulture))
            }
            $ffArgs.Add('-i'); $ffArgs.Add([string]$t.FilePath)
            $spec = if ($data.Mode -eq 'subs') { $nextInputIdx.ToString() + ':0' } else { $nextInputIdx.ToString() + ':a:0' }
            $extMapList.Add($spec)
            $nextInputIdx++
        }
    }
    if ($data.Mode -eq 'subs') {
        $ffArgs.Add('-map'); $ffArgs.Add('0:v')
        $ffArgs.Add('-map'); $ffArgs.Add('0:a?')
        foreach ($m in $extMapList) { $ffArgs.Add('-map'); $ffArgs.Add($m) }
        $ffArgs.Add('-c:v'); $ffArgs.Add('copy')
        $ffArgs.Add('-c:a'); $ffArgs.Add('copy')
        if ($data.OutExt -in @('mp4', 'mov')) {
            $ffArgs.Add('-c:s'); $ffArgs.Add('mov_text')
        } else {
            $ffArgs.Add('-c:s'); $ffArgs.Add('copy')
        }
        for ($i = 0; $i -lt $tracks.Count; $i++) {
            $lang = [string]$tracks[$i].Language
            if ($lang) {
                $ffArgs.Add('-metadata:s:s:' + $i.ToString())
                $ffArgs.Add('language=' + $lang)
            }
        }
    } else {
        $ffArgs.Add('-map'); $ffArgs.Add('0:v')
        foreach ($m in $extMapList) { $ffArgs.Add('-map'); $ffArgs.Add($m) }
        $ffArgs.Add('-map'); $ffArgs.Add('0:s?')
        $ffArgs.Add('-c:v'); $ffArgs.Add('copy')
        if ($data.OutExt -in @('mp4', 'mov')) {
            $ffArgs.Add('-c:a'); $ffArgs.Add('aac')
            $ffArgs.Add('-b:a'); $ffArgs.Add('192k')
        } else {
            $ffArgs.Add('-c:a'); $ffArgs.Add('copy')
        }
        $ffArgs.Add('-c:s'); $ffArgs.Add('copy')
        for ($i = 0; $i -lt $tracks.Count; $i++) {
            $lang = [string]$tracks[$i].Language
            if ($lang) {
                $ffArgs.Add('-metadata:s:a:' + $i.ToString())
                $ffArgs.Add('language=' + $lang)
            }
        }
    }
    $ffArgs.Add([string]$data.OutPath)
    $errText = (& ([string]$data.Ffmpeg) @ffArgs 2>&1 | Out-String).Trim()
    $ec = $LASTEXITCODE
    $exists = Test-Path -LiteralPath ([string]$data.OutPath) -PathType Leaf
    $sz = if ($exists) { (Get-Item -LiteralPath ([string]$data.OutPath)).Length } else { 0 }
    if ($ec -eq 0 -and $exists -and $sz -gt 0) {
        Write-Output ('MUX_DONE|1|' + $sz + '|' + [System.IO.Path]::GetFileName([string]$data.OutPath))
    } else {
        Write-Output ('MUX_DONE|0|0|' + [System.IO.Path]::GetFileName([string]$data.OutPath))
        if ($errText) { Write-Output ('  ffmpeg: ' + $errText) }
    }
} catch {
    Write-Output ('MUX_ERROR: ' + $_.Exception.Message)
    Write-Output 'MUX_DONE|0|0|'
} finally {
    if (Test-Path -LiteralPath $JobFile) { Remove-Item -LiteralPath $JobFile -Force -ErrorAction SilentlyContinue }
    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) { Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue }
}
'@
    [System.IO.File]::WriteAllText($tempPs1, $runnerCode, (New-Object System.Text.UTF8Encoding($true)))

    $script:UpdateOutput.Clear()
    $script:VsMuxMode = $Mode
    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    $msg = if ($Mode -eq 'subs') { 'Adding ' + $tracks.Count + ' subtitle(s) to video...' } else { 'Adding ' + $tracks.Count + ' audio track(s) to video...' }
    if ($statusCtrl) {
        $statusCtrl.Text = $msg
        $statusCtrl.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
    }
    Set-Status $msg
    Write-Log ('Video Studio mux (' + $Mode + '): ' + [System.IO.Path]::GetFileName($outPath))
    try {
        $psExe = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { $psExe = 'powershell.exe' }
        Start-BackgroundProcess -Kind 'video-mux' -Executable $psExe -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tempPs1, '-JobFile', $tempJobs)
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Show-UiError $_ 'Could not start muxing'
    }
}

$script:VsSubItems = New-Object System.Collections.ObjectModel.ObservableCollection[object]
function Start-VideoSubtitleExtract {
    if ($script:CurrentProcess) { Set-Status 'Wait for the active operation to finish first.'; return }
    if ([string]::IsNullOrWhiteSpace($script:VsFilePath) -or -not (Test-Path -LiteralPath $script:VsFilePath -PathType Leaf)) {
        if ($script:VsSubStatusText) { $script:VsSubStatusText.Text = 'Open a video file first!' }
        return
    }
    $selected = @($script:VsSubItems | Where-Object { $_.IsChecked })
    if ($selected.Count -eq 0) {
        if ($script:VsSubStatusText) { $script:VsSubStatusText.Text = 'Check at least one subtitle track first!' }
        return
    }
    $fmtChoice = [string]$script:VsSubFormatBox.SelectedItem
    $dir = Get-FeatureOutputFolder 'Subtitles'
    $base = [System.IO.Path]::GetFileNameWithoutExtension($script:VsFilePath)

    $extractJobs = New-Object System.Collections.Generic.List[string]
    foreach ($t in $selected) {
        $codec = ([string]$t.Codec).ToLowerInvariant()
        $outExt = 'srt'
        $subCodecArgs = @('-c:s', 'srt')
        if ($fmtChoice -eq 'Original') {
            switch ($codec) {
                'subrip'            { $outExt = 'srt'; $subCodecArgs = @('-c:s', 'copy') }
                'ass'               { $outExt = 'ass'; $subCodecArgs = @('-c:s', 'copy') }
                'ssa'               { $outExt = 'ssa'; $subCodecArgs = @('-c:s', 'copy') }
                'webvtt'            { $outExt = 'vtt'; $subCodecArgs = @('-c:s', 'copy') }
                'hdmv_pgs_subtitle' { $outExt = 'sup'; $subCodecArgs = @('-c:s', 'copy') }
                'dvd_subtitle'      { $outExt = 'sub'; $subCodecArgs = @('-c:s', 'copy') }
                'mov_text'          { $outExt = 'srt'; $subCodecArgs = @('-c:s', 'srt') }
                default             { $outExt = 'mks'; $subCodecArgs = @('-c:s', 'copy') }
            }
        } elseif ($fmtChoice -eq 'SRT') { $outExt = 'srt'; $subCodecArgs = @('-c:s', 'srt') }
        elseif ($fmtChoice -eq 'ASS')   { $outExt = 'ass'; $subCodecArgs = @('-c:s', 'ass') }
        elseif ($fmtChoice -eq 'VTT')   { $outExt = 'vtt'; $subCodecArgs = @('-c:s', 'webvtt') }
        elseif ($fmtChoice -eq 'SSA')   { $outExt = 'ssa'; $subCodecArgs = @('-c:s', 'ass') }

        $langTag = if (-not [string]::IsNullOrWhiteSpace([string]$t.Language)) { [string]$t.Language } else { 'und' }
        $safeStem = Get-UniqueOutputStem -Folder $dir -BaseName ($base + ' [sub #' + $t.SubIndex + ' ' + $langTag + ']') -Extension $outExt
        $outPath = Join-Path $dir ($safeStem + '.' + $outExt)
        $extractJobs.Add(($t.StreamIndex.ToString() + '|' + ($subCodecArgs -join ' ') + '|' + $outPath))
    }

    $script:VsSubOutputCount = $extractJobs.Count
    $script:UpdateOutput.Clear()
    $ffmpegExe = $script:Ffmpeg
    $srcPath = $script:VsFilePath

    $tempPs1 = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-subext-' + [Guid]::NewGuid().ToString('N') + '.ps1')
    $tempJobs = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-subjobs-' + [Guid]::NewGuid().ToString('N') + '.json')
    $jobPayload = foreach ($j in $extractJobs) {
        $parts = $j.Split('|', 3)
        [pscustomobject]@{
            StreamIndex = [int]$parts[0]
            CodecArgs   = @($parts[1].Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries))
            OutPath     = [string]$parts[2]
        }
    }
    $jobMeta = [pscustomobject]@{
        Ffmpeg = $ffmpegExe
        Source = $srcPath
        Jobs   = @($jobPayload)
    }
    [System.IO.File]::WriteAllText($tempJobs, ($jobMeta | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))

    $runnerCode = @'
param([string]$JobFile)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$ok = 0; $fail = 0
try {
    $data = Get-Content -Raw -LiteralPath $JobFile -Encoding UTF8 | ConvertFrom-Json
    $jobs = if ($data.Jobs -is [System.Array]) { $data.Jobs } else { @($data.Jobs) }
    foreach ($j in $jobs) {
        $outPath = [string]$j.OutPath
        $codecArgs = if ($j.CodecArgs -is [System.Array]) { @($j.CodecArgs) } else { @([string]$j.CodecArgs) }
        $argsList = @('-y', '-v', 'error', '-i', [string]$data.Source, '-map', ('0:' + [string]$j.StreamIndex)) + $codecArgs + @($outPath)
        $errText = (& ([string]$data.Ffmpeg) @argsList 2>&1 | Out-String).Trim()
        $ec = $LASTEXITCODE
        $exists = (Test-Path -LiteralPath $outPath -PathType Leaf)
        $size = if ($exists) { (Get-Item -LiteralPath $outPath).Length } else { 0 }
        if ($ec -eq 0 -and $exists -and $size -gt 0) {
            $ok++
            Write-Output ('EXTRACTED: ' + [System.IO.Path]::GetFileName($outPath) + ' (' + $size + ' bytes)')
        } else {
            $fail++
            Write-Output ('FAILED: ' + [System.IO.Path]::GetFileName($outPath) + ' (exit=' + $ec + ', bytes=' + $size + ')')
            if ($errText) { Write-Output ('  ffmpeg: ' + $errText) }
        }
    }
} catch {
    $fail++
    Write-Output ('EXTRACTOR_ERROR: ' + $_.Exception.Message)
} finally {
    if (Test-Path -LiteralPath $JobFile) { Remove-Item -LiteralPath $JobFile -Force -ErrorAction SilentlyContinue }
    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) { Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue }
}
Write-Output ('SUB_DONE|' + $ok + '|' + $fail)
'@
    [System.IO.File]::WriteAllText($tempPs1, $runnerCode, (New-Object System.Text.UTF8Encoding($true)))

    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    if ($script:VsSubStatusText) {
        $script:VsSubStatusText.Text = ('Extracting ' + $extractJobs.Count + ' subtitle track(s)...')
        $script:VsSubStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
    }
    Set-Status ('Extracting ' + $extractJobs.Count + ' subtitle track(s)...')
    Write-Log ('Video Studio: extracting ' + $extractJobs.Count + ' subtitle(s) as ' + $fmtChoice)
    try {
        $psExe = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { $psExe = 'powershell.exe' }
        Start-BackgroundProcess -Kind 'video-sub-extract' -Executable $psExe -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tempPs1, '-JobFile', $tempJobs)
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Show-UiError $_ 'Could not extract subtitles'
    }
}

function Start-VideoToAudioConvert {
    if ($script:CurrentProcess) { Set-Status 'Wait for the active operation to finish first.'; return }
    if ([string]::IsNullOrWhiteSpace($script:VsFilePath) -or -not (Test-Path -LiteralPath $script:VsFilePath -PathType Leaf)) {
        if ($script:VsAudioStatusText) { $script:VsAudioStatusText.Text = 'Open a video file first!' }
        return
    }
    $fmt = ([string]$script:VsAudioFormatBox.SelectedItem).ToLowerInvariant()
    $qual = [string]$script:VsAudioQualityBox.SelectedItem
    $ak = if ($qual -match '(?<num>\d+)\s*kbps') { [int]$Matches.num } else { 192 }
    $dir = Get-FeatureOutputFolder 'Converted\Audio'
    $base = [System.IO.Path]::GetFileNameWithoutExtension($script:VsFilePath)
    $outStem = Get-UniqueOutputStem -Folder $dir -BaseName ($base + ' [audio]') -Extension $fmt
    $outPath = Join-Path $dir ($outStem + '.' + $fmt)
    $origMb = (Get-Item -LiteralPath $script:VsFilePath).Length / 1MB

    $ffArgs = @('-y', '-i', $script:VsFilePath, '-vn')
    switch ($fmt) {
        'mp3'  { $ffArgs += @('-c:a', 'libmp3lame', '-b:a', ($ak.ToString() + 'k')) }
        'm4a'  { $ffArgs += @('-c:a', 'aac', '-b:a', ($ak.ToString() + 'k')) }
        'aac'  { $ffArgs += @('-c:a', 'aac', '-b:a', ($ak.ToString() + 'k')) }
        'opus' { $ffArgs += @('-c:a', 'libopus', '-b:a', ($ak.ToString() + 'k')) }
        'ogg'  { $ffArgs += @('-c:a', 'libvorbis', '-b:a', ($ak.ToString() + 'k')) }
        'wav'  { $ffArgs += @('-c:a', 'pcm_s16le') }
        'flac' { $ffArgs += @('-c:a', 'flac') }
    }
    $ffArgs += $outPath
    $script:VsOutputPath = $outPath
    $script:VsOrigMb = $origMb

    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    if ($script:VsAudioStatusText) {
        $script:VsAudioStatusText.Text = ('Converting audio to ' + $fmt.ToUpperInvariant() + '...')
        $script:VsAudioStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
    }
    Set-Status ('Extracting audio -> ' + [System.IO.Path]::GetFileName($outPath))
    Write-Log ('Video Studio: audio extract ' + [System.IO.Path]::GetFileName($script:VsFilePath) + ' -> ' + $fmt.ToUpperInvariant() + ' (' + $qual + ')')
    try {
        Start-BackgroundProcess -Kind 'video-audio-convert' -Executable $script:Ffmpeg -Arguments $ffArgs
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Show-UiError $_ 'Could not start audio conversion'
    }
}

function Start-VideoConvertCompress {
    if ($script:CurrentProcess) { Set-Status 'Wait for the active operation to finish first.'; return }
    if ([string]::IsNullOrWhiteSpace($script:VsFilePath) -or -not (Test-Path -LiteralPath $script:VsFilePath -PathType Leaf)) {
        $script:VsStatusText.Text = 'Open a video file first!'
        return
    }
    $fmt = ([string]$script:VsFormatBox.SelectedItem).ToLowerInvariant()
    $preset = [string]$script:VsCompressBox.SelectedItem
    $resChoice = [string]$script:VsResolutionBox.SelectedItem
    $dir = Get-FeatureOutputFolder 'Converted\Videos'
    $base = [System.IO.Path]::GetFileNameWithoutExtension($script:VsFilePath)
    $outStem = Get-UniqueOutputStem -Folder $dir -BaseName ($base + ' [converted]') -Extension $fmt
    $outPath = Join-Path $dir ($outStem + '.' + $fmt)
    $origMb = (Get-Item -LiteralPath $script:VsFilePath).Length / 1MB

    $ffArgs = @('-y', '-i', $script:VsFilePath)
    $isCopy = ($preset -like 'No compression*') -and ($resChoice -eq 'Original')
    if ($isCopy) {
        $ffArgs += @('-c', 'copy')
    } else {
        if ($resChoice -match '^(?<h>\d+)p$') {
            $ffArgs += @('-vf', ('scale=-2:' + $Matches.h))
        }
        if ($fmt -eq 'webm') {
            $ffArgs += @('-c:v', 'libvpx-vp9', '-row-mt', '1')
            if ($preset -like 'Custom bitrate*') {
                $ck = [math]::Max(200, [int][math]::Round([double]$script:VsCustomBitrateSlider.Value))
                $ffArgs += @('-b:v', ($ck.ToString() + 'k'))
            } elseif ($preset -match 'CRF\s*(?<crf>\d+)') { $ffArgs += @('-crf', $Matches.crf, '-b:v', '0') }
            elseif ($preset -match '(?<num>\d+(?:\.\d+)?)\s*Mbps') { $k = [int]([double]$Matches.num * 1000); $ffArgs += @('-b:v', ($k.ToString() + 'k')) }
            elseif ($preset -match '(?<num>\d+)\s*kbps') { $k = [int]$Matches.num; $ffArgs += @('-b:v', ($k.ToString() + 'k')) }
            else { $ffArgs += @('-crf', '28', '-b:v', '0') }
            $ffArgs += @('-c:a', 'libopus')
        } else {
            $ffArgs += @('-c:v', 'libx264', '-preset', 'veryfast', '-pix_fmt', 'yuv420p')
            if ($preset -like 'Custom bitrate*') {
                $ck = [math]::Max(200, [int][math]::Round([double]$script:VsCustomBitrateSlider.Value))
                $ffArgs += @('-b:v', ($ck.ToString() + 'k'), '-maxrate', ($ck.ToString() + 'k'), '-bufsize', (($ck * 2).ToString() + 'k'))
            } elseif ($preset -match 'CRF\s*(?<crf>\d+)') { $ffArgs += @('-crf', $Matches.crf) }
            elseif ($preset -match '(?<num>\d+(?:\.\d+)?)\s*Mbps') { $k = [int]([double]$Matches.num * 1000); $ffArgs += @('-b:v', ($k.ToString() + 'k'), '-maxrate', ($k.ToString() + 'k'), '-bufsize', (($k * 2).ToString() + 'k')) }
            elseif ($preset -match '(?<num>\d+)\s*kbps') { $k = [int]$Matches.num; $ffArgs += @('-b:v', ($k.ToString() + 'k'), '-maxrate', ($k.ToString() + 'k'), '-bufsize', (($k * 2).ToString() + 'k')) }
            else { $ffArgs += @('-crf', '24') }
            $ffArgs += @('-c:a', 'aac', '-b:a', '128k')
        }
    }
    $ffArgs += $outPath
    $script:VsOutputPath = $outPath
    $script:VsOrigMb = $origMb

    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    $script:VsStatusText.Text = ('Converting / compressing to ' + $fmt.ToUpperInvariant() + '...')
    $script:VsStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
    Set-Status ('Converting video -> ' + [System.IO.Path]::GetFileName($outPath))
    Write-Log ('Video Studio: converting ' + [System.IO.Path]::GetFileName($script:VsFilePath) + ' -> ' + $fmt.ToUpperInvariant() + ' (' + $preset + ')')
    try {
        Start-BackgroundProcess -Kind 'video-convert' -Executable $script:Ffmpeg -Arguments $ffArgs
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Show-UiError $_ 'Could not start video convert'
    }
}

function Invoke-AsAutoFetch {
    $q = ([string]$script:AsSearchBox.Text).Trim()
    if ([string]::IsNullOrWhiteSpace($q)) {
        $script:AsTagStatusText.Text = 'Enter a song name or artist to search.'
        return
    }
    $script:AsTagStatusText.Text = 'Searching official tags & cover...'
    $script:Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = New-Object System.Text.UTF8Encoding($false)
    $wc.Headers[[System.Net.HttpRequestHeader]::UserAgent] = 'TubeMon/2.0'
    try {
        $url = 'https://itunes.apple.com/search?term=' + [Uri]::EscapeDataString($q) + '&entity=song&limit=8'
        $json = $wc.DownloadString($url)
        $res = ConvertFrom-Json -InputObject $json
        $items = @($res.results | Where-Object { $_ -and $_.trackName })
        if ($items.Count -eq 0) {
            $script:AsTagStatusText.Text = 'No matches found. Try simpler keywords.'
            return
        }
        $script:AsMatchCombo.Items.Clear()
        foreach ($it in $items) {
            $artUrl = ([string]$it.artworkUrl100) -replace '100x100bb', '600x600bb'
            $yr = if ($it.releaseDate -and ([string]$it.releaseDate).Length -ge 4) { ([string]$it.releaseDate).Substring(0, 4) } else { '' }
            $obj = [pscustomobject]@{
                Label = ('{0}  •  {1}  ({2})' -f [string]$it.trackName, [string]$it.artistName, $yr)
                Title = [string]$it.trackName
                Artist = [string]$it.artistName
                Album = [string]$it.collectionName
                Year = $yr
                Genre = [string]$it.primaryGenreName
                CoverUrl = $artUrl
            }
            [void]$script:AsMatchCombo.Items.Add($obj)
        }
        $script:AsMatchCombo.Visibility = 'Visible'
        $script:AsMatchCombo.SelectedIndex = 0
        $script:AsTagStatusText.Text = ('Found {0} match(es)! Review & click Save Tags.' -f $items.Count)
        $script:AsTagStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
    } catch {
        $script:AsTagStatusText.Text = 'Search failed: ' + $_.Exception.Message
        $script:AsTagStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'DangerBrush')
    } finally { $wc.Dispose() }
}

function Apply-AsSelectedMatch {
    $sel = $script:AsMatchCombo.SelectedItem
    if (-not $sel) { return }
    $script:AsTagTitleBox.Text = [string]$sel.Title
    $script:AsTagArtistBox.Text = [string]$sel.Artist
    $script:AsTagAlbumBox.Text = [string]$sel.Album
    $script:AsTagYearBox.Text = [string]$sel.Year
    $script:AsTagGenreBox.Text = [string]$sel.Genre
    if (-not [string]::IsNullOrWhiteSpace([string]$sel.CoverUrl)) {
        try {
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-cover-' + [Guid]::NewGuid().ToString('N') + '.jpg')
            $wc = New-Object System.Net.WebClient
            $wc.DownloadFile([string]$sel.CoverUrl, $tmp)
            $wc.Dispose()
            Set-AsCoverPreview $tmp
            $script:AsCoverInfoText.Text = 'Official 600x600 cover ready to embed.'
        } catch { Write-Diagnostic ('Cover download failed: ' + $_.Exception.Message) }
    }
}

function Save-AudioTagsAndCover {
    if ([string]::IsNullOrWhiteSpace($script:AsFilePath) -or -not (Test-Path -LiteralPath $script:AsFilePath -PathType Leaf)) {
        $script:AsTagStatusText.Text = 'Open an audio file first!'
        return
    }
    Stop-AudioStudioPlayer
    try { $script:AsPlayer.Close(); $script:AsPlayer.Source = $null } catch { }
    Start-Sleep -Milliseconds 120

    # Save tags, cover, & optional fetched lyrics directly into the file, then rename cleanly to Title!
    $ext = [System.IO.Path]::GetExtension($script:AsFilePath).ToLowerInvariant()
    $outDir = Split-Path -Parent $script:AsFilePath
    $cleanTitleName = Get-SafeOutputFileName ($script:AsTagTitleBox.Text.Trim())
    $targetRenamePath = if (-not [string]::IsNullOrWhiteSpace($script:AsTagTitleBox.Text.Trim())) { Join-Path $outDir ($cleanTitleName + $ext) } else { $script:AsFilePath }
    $outPath = $script:AsFilePath
    $tmpOut = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-tagged-' + [Guid]::NewGuid().ToString('N') + $ext)
    $metaPath = ''
    $lyricsText = ''
    $lyricsSrc = ''
    $lyricsExt = '.lrc'
    $hasCover = (-not [string]::IsNullOrWhiteSpace($script:AsCoverTempPath) -and (Test-Path -LiteralPath $script:AsCoverTempPath -PathType Leaf) -and $ext -in @('.mp3', '.m4a', '.alac', '.flac'))

    # Optional: Fetch word-sync / LRC / plain lyrics using edited Title & Artist
    if ($script:AsFetchLyricsCheck -and [bool]$script:AsFetchLyricsCheck.IsChecked -and -not [string]::IsNullOrWhiteSpace($script:AsTagTitleBox.Text.Trim())) {
        $lTitle = $script:AsTagTitleBox.Text.Trim()
        $lArtist = $script:AsTagArtistBox.Text.Trim()
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
        $lwc = New-Object System.Net.WebClient
        $lwc.Encoding = New-Object System.Text.UTF8Encoding($false)
        $lwc.Headers[[System.Net.HttpRequestHeader]::UserAgent] = 'TubeMon/2.0 (Windows)'
        try {
            # 1. LyricsPlus (word-by-word)
            foreach ($mirror in @('https://lyricsplus.prjktla.workers.dev/v2/lyrics/get', 'https://lyricsplus-seven.vercel.app/v2/lyrics/get')) {
                if (-not [string]::IsNullOrWhiteSpace($lyricsText)) { break }
                try {
                    $q = '?title=' + [Uri]::EscapeDataString($lTitle) + '&artist=' + [Uri]::EscapeDataString($lArtist)
                    if ($script:AsDuration -gt 0) { $q += '&duration=' + [int][math]::Round($script:AsDuration) }
                    $obj = ConvertFrom-Json -InputObject ($lwc.DownloadString($mirror + $q))
                    if ($obj -and $obj.lyrics -and @($obj.lyrics).Count -gt 0) {
                        $sb = New-Object System.Text.StringBuilder
                        foreach ($line in @($obj.lyrics)) {
                            $lt = Format-LrcTimestamp ([double]$line.time)
                            if ($line.syllabus -and @($line.syllabus).Count -gt 0) {
                                $parts = New-Object System.Collections.Generic.List[string]
                                foreach ($syl in @($line.syllabus)) { $parts.Add('<' + (Format-LrcTimestamp ([double]$syl.time)) + '>' + [string]$syl.text) }
                                [void]$sb.AppendLine('[' + $lt + ']' + ($parts -join ''))
                            } else { [void]$sb.AppendLine('[' + $lt + ']' + [string]$line.text) }
                        }
                        $lyricsText = $sb.ToString().Trim()
                        if ($lyricsText) { $lyricsSrc = 'LyricsPlus (word-sync)'; $lyricsExt = '.lrc' }
                    }
                } catch { }
            }
            # 2. LRCLIB (synced / plain)
            if ([string]::IsNullOrWhiteSpace($lyricsText)) {
                try {
                    $q = 'track_name=' + [Uri]::EscapeDataString($lTitle)
                    if ($lArtist) { $q += '&artist_name=' + [Uri]::EscapeDataString($lArtist) }
                    if ($script:AsDuration -gt 0) { $q += '&duration=' + [int][math]::Round($script:AsDuration) }
                    $obj = ConvertFrom-Json -InputObject ($lwc.DownloadString('https://lrclib.net/api/get?' + $q))
                    if ($obj.syncedLyrics) { $lyricsText = [string]$obj.syncedLyrics; $lyricsSrc = 'LRCLIB (synced)'; $lyricsExt = '.lrc' }
                    elseif ($obj.plainLyrics) { $lyricsText = [string]$obj.plainLyrics; $lyricsSrc = 'LRCLIB (plain)'; $lyricsExt = '.txt' }
                } catch {
                    try {
                        $sq = [Uri]::EscapeDataString(($lArtist + ' ' + $lTitle).Trim())
                        $arr = @(ConvertFrom-Json -InputObject ($lwc.DownloadString('https://lrclib.net/api/search?q=' + $sq)))
                        if ($arr.Count -gt 0) {
                            if ($arr[0].syncedLyrics) { $lyricsText = [string]$arr[0].syncedLyrics; $lyricsSrc = 'LRCLIB (synced)'; $lyricsExt = '.lrc' }
                            elseif ($arr[0].plainLyrics) { $lyricsText = [string]$arr[0].plainLyrics; $lyricsSrc = 'LRCLIB (plain)'; $lyricsExt = '.txt' }
                        }
                    } catch { }
                }
            }
            # 3. KuGou (synced)
            if ([string]::IsNullOrWhiteSpace($lyricsText)) {
                try {
                    $kw = [Uri]::EscapeDataString(($lArtist + ' ' + $lTitle).Trim())
                    $sj = ConvertFrom-Json -InputObject ($lwc.DownloadString('https://lyrics.kugou.com/search?ver=1&man=yes&client=pc&keyword=' + $kw))
                    if ($sj.candidates -and @($sj.candidates).Count -gt 0) {
                        $c = $sj.candidates[0]
                        $dj = ConvertFrom-Json -InputObject ($lwc.DownloadString('https://lyrics.kugou.com/download?ver=1&client=pc&id=' + $c.id + '&accesskey=' + $c.accesskey + '&fmt=lrc&charset=utf8'))
                        if ($dj.content) {
                            $lyricsText = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$dj.content)).Trim()
                            if ($lyricsText) { $lyricsSrc = 'KuGou (synced)'; $lyricsExt = '.lrc' }
                        }
                    }
                } catch { }
            }
            # 4. lyrics.ovh (plain)
            if ([string]::IsNullOrWhiteSpace($lyricsText) -and $lArtist) {
                try {
                    $oo = ConvertFrom-Json -InputObject ($lwc.DownloadString('https://api.lyrics.ovh/v1/' + [Uri]::EscapeDataString($lArtist) + '/' + [Uri]::EscapeDataString($lTitle)))
                    if ($oo.lyrics) { $lyricsText = ([string]$oo.lyrics).Trim(); $lyricsSrc = 'lyrics.ovh (plain)'; $lyricsExt = '.txt' }
                } catch { }
            }
        } finally { $lwc.Dispose() }
    }

    try {
        $ffArgs = @('-y', '-i', $script:AsFilePath)
        $nextInputIdx = 1
        $coverIdx = -1
        $metaIdx = -1
        if ($hasCover) {
            $ffArgs += @('-i', $script:AsCoverTempPath)
            $coverIdx = $nextInputIdx; $nextInputIdx++
        }
        if (-not [string]::IsNullOrWhiteSpace($lyricsText) -and $ext -ne '.wav') {
            $metaPath = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-aslyrics-' + [Guid]::NewGuid().ToString('N') + '.ffmeta')
            $escL = ConvertTo-FfMetadataValue $lyricsText
            [System.IO.File]::WriteAllText($metaPath, (";FFMETADATA1`nlyrics=" + $escL + "`nlyrics-eng=" + $escL + "`n"), (New-Object System.Text.UTF8Encoding($false)))
            $ffArgs += @('-i', $metaPath)
            $metaIdx = $nextInputIdx; $nextInputIdx++
        }
        $ffArgs += @('-map', '0:a:0')
        if ($coverIdx -ge 0) { $ffArgs += @('-map', ($coverIdx.ToString() + ':0')) }
        $ffArgs += @('-map_metadata', '0')
        if ($metaIdx -ge 0) { $ffArgs += @('-map_metadata', $metaIdx.ToString()) }
        $ffArgs += @('-c', 'copy')
        if ($ext -eq '.mp3') {
            $ffArgs += @('-id3v2_version', '3')
            if ($coverIdx -ge 0) { $ffArgs += @('-metadata:s:v', 'title=Album cover', '-metadata:s:v', 'comment=Cover (front)') }
        } elseif ($coverIdx -ge 0) {
            $ffArgs += @('-disposition:v:0', 'attached_pic')
        }
        $ffArgs += @(
            '-metadata', ('title=' + $script:AsTagTitleBox.Text.Trim()),
            '-metadata', ('artist=' + $script:AsTagArtistBox.Text.Trim()),
            '-metadata', ('album=' + $script:AsTagAlbumBox.Text.Trim()),
            '-metadata', ('date=' + $script:AsTagYearBox.Text.Trim()),
            '-metadata', ('genre=' + $script:AsTagGenreBox.Text.Trim()),
            $tmpOut
        )
        $argLine = ($ffArgs | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' '
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:Ffmpeg; $psi.Arguments = $argLine
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $err = $p.StandardError.ReadToEnd()
        $p.WaitForExit()
        $ffExit = [int]$p.ExitCode
        $p.Dispose()
        if ($ffExit -eq 0 -and (Test-Path -LiteralPath $tmpOut -PathType Leaf) -and (Get-Item -LiteralPath $tmpOut).Length -gt 0) {
            Copy-Item -LiteralPath $tmpOut -Destination $outPath -Force
            # Rename file on disk cleanly to match edited Title!
            if ($targetRenamePath -ne $outPath -and -not (Test-Path -LiteralPath $targetRenamePath)) {
                try {
                    Rename-Item -LiteralPath $outPath -NewName ([System.IO.Path]::GetFileName($targetRenamePath)) -Force
                    $outPath = $targetRenamePath
                    $script:AsFilePath = $targetRenamePath
                    $script:AsFileSubtitle.Text = [System.IO.Path]::GetFileName($targetRenamePath)
                    Write-Log ('Renamed audio file to: ' + [System.IO.Path]::GetFileName($targetRenamePath))
                } catch { Write-Diagnostic ('Rename failed: ' + $_.Exception.Message) }
            }
            # Optionally save separate .lrc / .txt file next to renamed audio
            if ($lyricsText -and $script:AsSaveLyricsFileCheck -and [bool]$script:AsSaveLyricsFileCheck.IsChecked) {
                $lrcOut = Join-Path $outDir ([System.IO.Path]::GetFileNameWithoutExtension($outPath) + $lyricsExt)
                [System.IO.File]::WriteAllText($lrcOut, $lyricsText, (New-Object System.Text.UTF8Encoding($false)))
                Write-Log ('Saved lyrics file: ' + [System.IO.Path]::GetFileName($lrcOut))
            }
            $lNote = if ($lyricsSrc) { ' + lyrics (' + $lyricsSrc + ')' } else { '' }
            $script:AsTagStatusText.Text = ('Saved: ' + [System.IO.Path]::GetFileName($outPath) + $lNote)
            $script:AsTagStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
            Write-Log ('Saved tags, cover' + $lNote + ' into: ' + [System.IO.Path]::GetFileName($outPath))
            Set-Status ('Updated: ' + [System.IO.Path]::GetFileName($outPath) + $lNote)
        } else {
            $script:AsTagStatusText.Text = 'Save failed (see Log).'
            Write-Diagnostic ('Tag save failed: ' + $err)
        }
    } finally {
        if ($metaPath -and (Test-Path -LiteralPath $metaPath)) { Remove-Item -LiteralPath $metaPath -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $tmpOut) { Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue }
        try { $script:AsPlayer.Source = New-Object System.Uri($script:AsFilePath) } catch { }
    }
}

function Export-MergedAudioClips {
    if ([string]::IsNullOrWhiteSpace($script:AsFilePath) -or -not (Test-Path -LiteralPath $script:AsFilePath -PathType Leaf)) {
        Set-Status 'Open an audio file in Audio Studio first.'
        return
    }
    if ($script:AsTrimClips.Count -eq 0) {
        Set-Status 'Add at least one clip with + Add Trim first.'
        return
    }
    $fmt = ([string]$script:AsExportFormatBox.SelectedItem).ToLowerInvariant()
    $outDir = Get-FeatureOutputFolder 'Trimmed\Audio'
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($script:AsFilePath)
    $outPath = Join-Path $outDir ($baseName + ' [trimmed].' + $fmt)
    $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-atrim-' + [Guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($tmpDir)
    try {
        Set-Status ('Exporting {0} audio clip(s)...' -f $script:AsTrimClips.Count)
        $clipPaths = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $script:AsTrimClips.Count; $i++) {
            $c = $script:AsTrimClips[$i]
            $cp = Join-Path $tmpDir ('clip_{0:D3}.{1}' -f ($i + 1), $fmt)
            $clipPaths.Add($cp)
            $dur = [math]::Max(0.1, ($c.EndSeconds - $c.StartSeconds))
            $argsList = @('-y', '-ss', (Format-TrimTime $c.StartSeconds), '-i', $script:AsFilePath, '-t', ([string]$dur), '-vn', $cp)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:Ffmpeg
            $psi.Arguments = ($argsList | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' '
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardError.ReadToEnd()
            $p.WaitForExit(); $p.Dispose()
        }
        if ($clipPaths.Count -eq 1) {
            Copy-Item -LiteralPath $clipPaths[0] -Destination $outPath -Force
        } else {
            $listPath = Join-Path $tmpDir 'concat.txt'
            $lines = @($clipPaths | ForEach-Object { "file '" + $_.Replace("'", "'\''") + "'" })
            [System.IO.File]::WriteAllLines($listPath, $lines, (New-Object System.Text.UTF8Encoding($false)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:Ffmpeg
            $psi.Arguments = ('-y -f concat -safe 0 -i ' + (Quote-ProcessArgument $listPath) + ' -c copy ' + (Quote-ProcessArgument $outPath))
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardError.ReadToEnd()
            $p.WaitForExit(); $p.Dispose()
        }
        if (Test-Path -LiteralPath $outPath -PathType Leaf) {
            Write-Log ('Exported trimmed audio: ' + $outPath)
            Set-Status ('Saved merged audio: ' + [System.IO.Path]::GetFileName($outPath))
        }
    } finally {
        if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Remove-TrimPreviewFile {
    try {
        if ($script:TrimPlayer) {
            $script:TrimPlayer.Close()
            $script:TrimPlayer.Source = $null
        }
    } catch { }
    $dir = $script:TrimPreviewDirectory
    if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir -PathType Container)) {
        $script:TrimPreviewDirectory = ''
        $script:TrimPreviewFilePath = ''
        return
    }
    try {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    } catch { Write-Diagnostic ('Could not clean trim preview temp files: ' + $_.Exception.Message) }
    $script:TrimPreviewDirectory = ''
    $script:TrimPreviewFilePath = ''
}

function Start-TrimStreamFetch {
    if ([string]::IsNullOrWhiteSpace($script:Url)) {
        if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Load a link first to preview and trim.' }
        return
    }
    # Already have local preview cached for this URL
    if ($script:TrimStreamForUrl -eq $script:Url -and -not [string]::IsNullOrWhiteSpace($script:TrimPreviewFilePath) -and (Test-Path -LiteralPath $script:TrimPreviewFilePath -PathType Leaf)) {
        return
    }
    if ($script:CurrentProcess -or $script:MusicLinkTask -or $script:TrimStreamFailedForUrl -eq $script:Url) { return }

    Remove-TrimPreviewFile
    $previewDir = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-trim-preview-' + [Guid]::NewGuid().ToString('N'))
    try {
        [void][System.IO.Directory]::CreateDirectory($previewDir)
        $script:TrimPreviewDirectory = $previewDir
        $outTemplate = Join-Path $previewDir 'preview.%(ext)s'
        $script:TrimStreamOutput.Clear()
        if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
        if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Loading quick local preview (360p)...' }
        Set-ProgressIndeterminate $false
        $script:ProgressBar.Value = 0
        Set-Status 'Preparing fast local preview for Video Studio...'
        Write-Log 'Downloading lightweight local preview (360p MP4) for smooth Video Studio playback...'
        Start-BackgroundProcess -Kind 'trim-stream' -Arguments @(
            '--ignore-config', '--no-playlist', '--newline', '--progress', '--no-warnings',
            '--ffmpeg-location', $script:Ffmpeg,
            '-f', '18/best[ext=mp4][vcodec^=avc][height<=480][acodec!=none]/best[ext=mp4][height<=360]/worst[ext=mp4][acodec!=none]/140/bestaudio[ext=m4a]/best',
            '-o', $outTemplate,
            $script:Url
        )
    } catch {
        Remove-TrimPreviewFile
        Set-ProgressIndeterminate $false
        $script:TrimStreamFailedForUrl = $script:Url
        if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Preview unavailable — you can still scrub & trim using the timeline.' }
        Write-Log ('Could not start trim preview download: ' + $_.Exception.Message)
    }
}

function Get-YouTubeVideoId {
    param([string]$InputUrl)
    if ([string]::IsNullOrWhiteSpace($InputUrl)) { return '' }
    if ($InputUrl -match '(?:youtu\.be/|youtube\.com/(?:watch\?.*?v=|embed/|shorts/|live/))([A-Za-z0-9_-]{11})') {
        return [string]$Matches[1]
    }
    if ($script:Metadata -and $script:Metadata.id -and [string]$script:Metadata.id -match '^[A-Za-z0-9_-]{11}$') {
        return [string]$script:Metadata.id
    }
    return ''
}

function Open-OnlinePreviewPlayer {
    if ([string]::IsNullOrWhiteSpace($script:Url)) {
        Set-Status 'Load a link first to open Online Preview.'
        return
    }
    $videoId = Get-YouTubeVideoId $script:Url
    $playerUrl = if (-not [string]::IsNullOrWhiteSpace($videoId)) {
        'https://www.youtube.com/watch?v=' + $videoId
    } else {
        $script:Url
    }
    $edgeCandidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')
    )
    $edgeExe = $edgeCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
    try {
        if ($edgeExe) {
            Start-Process -FilePath $edgeExe -ArgumentList @('--app=' + $playerUrl, '--window-size=920,560')
            Set-Status 'Online YouTube preview opened (streaming live, 0 disk storage used).'
        } else {
            Start-Process -FilePath $playerUrl
            Set-Status 'Opened video in browser for online preview.'
        }
        Write-Diagnostic ('Opened online preview player: ' + $playerUrl)
    } catch {
        Show-UiError $_ 'Could not open online preview'
    }
}

function Open-LocalVideoForTrim {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Video files|*.mp4;*.mkv;*.mov;*.webm;*.avi;*.flv;*.m4v|All files|*.*'
    $dlg.Title = 'Open a custom video to play & trim'
    if ($dlg.ShowDialog() -ne $true -or [string]::IsNullOrWhiteSpace($dlg.FileName)) { return }

    Stop-TrimPlayer
    Remove-TrimPreviewFile
    $path = $dlg.FileName
    $script:TrimLocalVideoPath = $path
    $script:VsFilePath = $path
    $script:TrimClips.Clear()
    $script:TrimDuration = 0.0

    $fileName = [System.IO.Path]::GetFileName($path)
    $metaInfo = $fileName
    $sizeMb = (Get-Item -LiteralPath $path).Length / 1MB
    $cardMeta = ('Size: {0:N1} MB' -f $sizeMb)
    $ffprobePath = Join-Path $script:RootPath 'ffprobe.exe'
    if (Test-Path -LiteralPath $ffprobePath -PathType Leaf) {
        try {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $ffprobePath
            $psi.Arguments = '-v quiet -print_format json -show_format -show_streams ' + (Quote-ProcessArgument $path)
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $json = $p.StandardOutput.ReadToEnd()
            $null = $p.WaitForExit(3000)
            $p.Dispose()
            if (-not [string]::IsNullOrWhiteSpace($json)) {
                $info = ConvertFrom-Json -InputObject $json
                if ($info.format.duration) {
                    $script:TrimDuration = [double]$info.format.duration
                    $cardMeta += ('  •  ' + (Format-ShortTime $script:TrimDuration))
                }
                $vs = @($info.streams | Where-Object { $_.codec_type -eq 'video' } | Select-Object -First 1)
                if ($vs.Count -gt 0 -and $vs[0].width) {
                    $resTxt = ('{0}x{1}' -f $vs[0].width, $vs[0].height)
                    $metaInfo += ('  •  ' + $resTxt)
                    $cardMeta += ('  •  ' + $resTxt)
                }
                $script:VsSubItems.Clear()
                $script:VsAddSubItems.Clear()
                $script:VsAddAudioItems.Clear()
                $script:VsLocalVideoCodec = if ($vs.Count -gt 0 -and $vs[0].codec_name) { ([string]$vs[0].codec_name).ToLowerInvariant() } else { '' }
                $script:VsLocalVideoPixFmt = if ($vs.Count -gt 0 -and $vs[0].pix_fmt) { ([string]$vs[0].pix_fmt).ToLowerInvariant() } else { '' }

                $audioStreams = @($info.streams | Where-Object { $_.codec_type -eq 'audio' })
                $audNum = 0
                foreach ($as in $audioStreams) {
                    $audNum++
                    $aLang = if ($as.tags -and $as.tags.language) { [string]$as.tags.language } else { '' }
                    $aTitle = if ($as.tags -and $as.tags.title) { [string]$as.tags.title } else { '' }
                    $aCodec = if ($as.codec_name) { [string]$as.codec_name } else { 'audio' }
                    $aName = ('[Existing #{0}] {1}' -f $audNum, $(if ($aTitle) { $aTitle } else { 'Audio' })) + (' ({0})' -f $aCodec)
                    $aid = [Guid]::NewGuid().ToString('N')
                    $script:VsAddAudioItems.Add([pscustomobject]@{
                        Id              = $aid
                        DecTag          = 'dec|' + $aid
                        IncTag          = 'inc|' + $aid
                        DelTag          = 'del|' + $aid
                        IsExisting      = $true
                        StreamIndex     = [int]$as.index
                        FilePath        = $path
                        FileName        = $aName
                        LanguageChoices = $script:VsMuxLanguageChoices
                        LanguageLabel   = (Get-VsMuxLabelFromCode $aLang)
                        OffsetMs        = '0'
                    })
                }

                $subStreams = @($info.streams | Where-Object { $_.codec_type -eq 'subtitle' })
                $subNum = 0
                foreach ($ss in $subStreams) {
                    $subNum++
                    $sLang = if ($ss.tags -and $ss.tags.language) { [string]$ss.tags.language } else { '' }
                    $sTitle = if ($ss.tags -and $ss.tags.title) { [string]$ss.tags.title } else { '' }
                    $sCodec = if ($ss.codec_name) { [string]$ss.codec_name } else { 'unknown' }
                    $langLabel = if ($sLang) { (Get-LanguageName $sLang) + ' (' + $sLang + ')' } else { 'Unknown language' }
                    $label = ('#{0}  •  {1}' -f $subNum, $langLabel)
                    if ($sTitle) { $label += ('  •  ' + $sTitle) }
                    $label += ('  [{0}]' -f $sCodec)
                    $script:VsSubItems.Add([pscustomobject]@{
                        StreamIndex = [int]$ss.index
                        SubIndex    = $subNum
                        Language    = $sLang
                        Title       = $sTitle
                        Codec       = $sCodec
                        Label       = $label
                        IsChecked   = $true
                    })
                    $sid = [Guid]::NewGuid().ToString('N')
                    $sName = ('[Existing #{0}] {1}' -f $subNum, $(if ($sTitle) { $sTitle } else { 'Subtitle' })) + (' ({0})' -f $sCodec)
                    $script:VsAddSubItems.Add([pscustomobject]@{
                        Id              = $sid
                        DecTag          = 'dec|' + $sid
                        IncTag          = 'inc|' + $sid
                        DelTag          = 'del|' + $sid
                        IsExisting      = $true
                        StreamIndex     = [int]$ss.index
                        FilePath        = $path
                        FileName        = $sName
                        LanguageChoices = $script:VsMuxLanguageChoices
                        LanguageLabel   = (Get-VsMuxLabelFromCode $sLang)
                        OffsetMs        = '0'
                    })
                }
                Update-VsMuxEmptyHints
                if ($script:VsSubEmptyHint) {
                    $script:VsSubEmptyHint.Text = if ($subNum -eq 0) { 'No embedded subtitles found in this video.' } else { '' }
                    $script:VsSubEmptyHint.Visibility = if ($subNum -eq 0) { 'Visible' } else { 'Collapsed' }
                }
                if ($script:VsSubStatusText) {
                    $script:VsSubStatusText.Text = if ($subNum -eq 0) { 'No embedded subtitles found.' } else { ('Found ' + $subNum + ' subtitle track(s). Select & extract.') }
                    $script:VsSubStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
                }
                $srcBrKbps = 0
                if ($vs.Count -gt 0 -and $vs[0].bit_rate) {
                    $srcBrKbps = [int][math]::Round([double]$vs[0].bit_rate / 1000.0)
                } elseif ($info.format.bit_rate) {
                    $srcBrKbps = [int][math]::Round([double]$info.format.bit_rate / 1000.0)
                }
                $script:VsSourceBitrateKbps = $srcBrKbps
                if ($srcBrKbps -gt 0) {
                    $mbpsLbl = if ($srcBrKbps -ge 1000) { (' ({0:N1} Mbps)' -f ($srcBrKbps / 1000.0)) } else { '' }
                    $cardMeta += ('  •  {0:N0} kbps{1}' -f $srcBrKbps, $mbpsLbl)
                    $script:VsSuppressBitrateSync = $true
                    if ($srcBrKbps -gt $script:VsCustomBitrateSlider.Maximum) {
                        $script:VsCustomBitrateSlider.Maximum = [math]::Ceiling($srcBrKbps / 1000.0) * 1000
                    }
                    $clamped = [math]::Max([int]$script:VsCustomBitrateSlider.Minimum, [math]::Min([int]$script:VsCustomBitrateSlider.Maximum, $srcBrKbps))
                    $script:VsCustomBitrateSlider.Value = $clamped
                    $script:VsCustomBitrateBox.Text = [string]$clamped
                    $script:VsSuppressBitrateSync = $false
                }
            }
        } catch { }
    }
    $script:TrimVideoTitle.Text = $metaInfo
    if ($script:VsTrimFileInfoText) { $script:VsTrimFileInfoText.Text = $fileName }
    if ($script:VsTrimFileMetaText) { $script:VsTrimFileMetaText.Text = $cardMeta }
    if ($script:TrimDuration -gt 0) {
        $script:TrimSeekSlider.Maximum = $script:TrimDuration
        $script:TrimRangeStartSlider.Maximum = $script:TrimDuration
        $script:TrimRangeEndSlider.Maximum = $script:TrimDuration
        $script:TrimTotalTimeText.Text = Format-ShortTime $script:TrimDuration
    }
    Update-OutputControls
    if ($script:VsTrimLocalExportBar) { $script:VsTrimLocalExportBar.Visibility = 'Visible' }
    Update-TrimSummary
    try {
        # Keep video open instant — only load/convert preview when user taps Play or Preview!
        $script:TrimPlayer.Close()
        $script:TrimPlayer.Source = $null
        $script:TrimPlayerNeedsLoad = $true
        $script:TrimIsPlaying = $false
        if ($script:TrimPlayPauseIcon) { $script:TrimPlayPauseIcon.Text = [char]0xE768 }
        if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
        if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = ('Ready: ' + $fileName + ' — click Local 360p Preview or Play to watch.') }
        if ($script:VsStatusText) {
            $script:VsStatusText.Text = 'Choose format / compression preset and click Convert & Compress.'
            $script:VsStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
        }
        Set-Status ('Loaded local video: ' + $fileName)
        Write-Log ('Loaded local video into Video Studio: ' + $path)
        Update-OutputControls
    } catch {
        if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
        if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Could not play codec — you can still trim using timeline sliders.' }
        Write-Diagnostic ('Local trim video load error: ' + $_.Exception.Message)
    }
}

function Open-LocalTrimPlayback {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    $codec = ([string]$script:VsLocalVideoCodec).ToLowerInvariant()
    $pixFmt = ([string]$script:VsLocalVideoPixFmt).ToLowerInvariant()
    $isNativeWpf = ($ext -in @('.mp4', '.m4v', '.mov')) -and ($codec -in @('', 'h264')) -and ($pixFmt -in @('', 'yuv420p'))
    if ($isNativeWpf -or -not (Test-Path -LiteralPath $script:Ffmpeg -PathType Leaf)) {
        $script:TrimPlayer.Close()
        $script:TrimPlayer.Source = New-Object System.Uri($Path)
        $script:TrimPlayer.Play()
        $script:TrimIsPlaying = $true
        if ($script:TrimPlayPauseIcon) { $script:TrimPlayPauseIcon.Text = [char]0xE769 }
        if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Collapsed' }
        return
    }
    if ($script:CurrentProcess) { return }
    Remove-TrimPreviewFile
    $tmpPrev = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-prev-' + [Guid]::NewGuid().ToString('N') + '.mp4')
    $script:TrimPreviewFile = $tmpPrev
    if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
    $canRemuxVideo = ($codec -eq 'h264') -and ($pixFmt -in @('', 'yuv420p'))
    if ($script:TrimPlayerStatus) {
        $script:TrimPlayerStatus.Text = if ($canRemuxVideo) { 'Fast remuxing MKV preview (~1 sec)...' } else { 'Preparing fast preview...' }
    }
    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    Set-Status 'Preparing fast video preview...'
    if ($canRemuxVideo) {
        # Instant 0.2s remux when MKV/AVI/WebM already contains H.264 video!
        $ffArgs = @('-y', '-v', 'error', '-i', $Path, '-map', '0:v:0', '-map', '0:a:0?', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '128k', '-movflags', '+faststart', $tmpPrev)
    } else {
        # Ultra-fast 640px preview for HEVC / VP9 / AV1 / 10-bit codecs
        $ffArgs = @('-y', '-v', 'error', '-threads', '0', '-i', $Path, '-map', '0:v:0', '-map', '0:a:0?', '-vf', "scale='min(640,iw)':-2", '-c:v', 'libx264', '-preset', 'ultrafast', '-tune', 'zerolatency', '-crf', '32', '-g', '60', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '96k', '-movflags', '+faststart', $tmpPrev)
    }
    Start-BackgroundProcess -Kind 'local-trim-preview' -Executable $script:Ffmpeg -Arguments $ffArgs
}

function Export-MergedLocalVideoClips {
    if ([string]::IsNullOrWhiteSpace($script:TrimLocalVideoPath) -or -not (Test-Path -LiteralPath $script:TrimLocalVideoPath -PathType Leaf)) {
        Set-Status 'Open a local video first.'
        return
    }
    if ($script:TrimClips.Count -eq 0) {
        Set-Status 'Add at least one clip with + Add Trim first.'
        return
    }
    $fmt = ([string]$script:VsTrimLocalFmtBox.SelectedItem).ToLowerInvariant()
    $outDir = Get-FeatureOutputFolder 'Trimmed\Videos'
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($script:TrimLocalVideoPath)
    $outPath = Join-Path $outDir ($baseName + ' [trimmed].' + $fmt)
    $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-lvtrim-' + [Guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($tmpDir)
    try {
        Set-Status ('Exporting {0} local video clip(s)...' -f $script:TrimClips.Count)
        $clipPaths = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $script:TrimClips.Count; $i++) {
            $c = $script:TrimClips[$i]
            $cp = Join-Path $tmpDir ('clip_{0:D3}.{1}' -f ($i + 1), $fmt)
            $clipPaths.Add($cp)
            $dur = [math]::Max(0.1, ($c.EndSeconds - $c.StartSeconds))
            $argsList = @('-y', '-ss', (Format-TrimTime $c.StartSeconds), '-i', $script:TrimLocalVideoPath, '-t', ([string]$dur), '-c:v', 'libx264', '-preset', 'veryfast', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '128k', $cp)
            if ($fmt -eq 'webm') {
                $argsList = @('-y', '-ss', (Format-TrimTime $c.StartSeconds), '-i', $script:TrimLocalVideoPath, '-t', ([string]$dur), '-c:v', 'libvpx-vp9', '-crf', '28', '-b:v', '0', '-c:a', 'libopus', $cp)
            }
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:Ffmpeg
            $psi.Arguments = ($argsList | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' '
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardError.ReadToEnd()
            $p.WaitForExit(); $p.Dispose()
        }
        if ($clipPaths.Count -eq 1) {
            Copy-Item -LiteralPath $clipPaths[0] -Destination $outPath -Force
        } else {
            $listPath = Join-Path $tmpDir 'concat.txt'
            $lines = @($clipPaths | ForEach-Object { "file '" + $_.Replace("'", "'\''") + "'" })
            [System.IO.File]::WriteAllLines($listPath, $lines, (New-Object System.Text.UTF8Encoding($false)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:Ffmpeg
            $psi.Arguments = ('-y -f concat -safe 0 -i ' + (Quote-ProcessArgument $listPath) + ' -c copy ' + (Quote-ProcessArgument $outPath))
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $null = $p.StandardError.ReadToEnd()
            $p.WaitForExit(); $p.Dispose()
        }
        if (Test-Path -LiteralPath $outPath -PathType Leaf) {
            Write-Log ('Exported merged local video: ' + $outPath)
            Set-Status ('Saved trimmed video: ' + [System.IO.Path]::GetFileName($outPath))
        } else {
            Set-Status 'Local video export failed (see Log).'
        }
    } finally {
        if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Show-TrimStudioView {
    Stop-AudioStudioPlayer
    if ($script:MainScroll) { $script:MainScroll.Visibility = 'Collapsed' }
    if ($script:HistoryView) { $script:HistoryView.Visibility = 'Collapsed' }
    if ($script:AudioStudioView) { $script:AudioStudioView.Visibility = 'Collapsed' }
    if ($script:SettingsView) { $script:SettingsView.Visibility = 'Collapsed' }
    if ($script:TrimStudioView) { $script:TrimStudioView.Visibility = 'Visible' }
    if ($script:TrimVideoTitle) {
        $script:TrimVideoTitle.Text = if ($script:Metadata -and $script:Metadata.title) { [string]$script:Metadata.title } else { 'Load a video link first to preview and add trim clips.' }
    }
    if ($script:TrimDuration -gt 0) {
        $script:TrimSeekSlider.Maximum = $script:TrimDuration
        $script:TrimRangeStartSlider.Maximum = $script:TrimDuration
        $script:TrimRangeEndSlider.Maximum = $script:TrimDuration
        $script:TrimTotalTimeText.Text = Format-ShortTime $script:TrimDuration
    }
    Update-OutputControls
    Update-TrimSummary
    # Zero auto-download! Only stream online or download local 360p when the user clicks a preview button.
    if ([string]::IsNullOrWhiteSpace($script:Url)) {
        if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Load a link first to preview and trim.' }
    } elseif ($script:TrimStreamForUrl -ne $script:Url) {
        if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
        if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Stream online like YouTube (0 disk storage, works on live streams).' }
    }
}

function Reset-MetadataView {
    $script:Metadata = $null
    $script:ChannelUrl = ''
    $script:ThumbnailUrl = ''
    $script:MetadataOutput.Clear()
    $script:TitleBox.Text = ''
    $script:TrimStartBox.Text = ''
    $script:TrimEndBox.Text = ''
    $script:ChannelProfileText.Text = 'Open channel'
    $script:ChannelProfileButton.IsEnabled = $false
    $script:DownloadProfileImageCheck.IsChecked = $false
    $script:DownloadProfileImageCheck.IsEnabled = $false
    $script:DownloadThumbnailCheck.IsChecked = $false
    $script:DownloadThumbnailCheck.IsEnabled = $false
    Clear-ThumbnailPreviewImage
    Remove-TrimPreviewFile
    $script:TrimLocalVideoPath = ''
    if ($script:VsTrimLocalExportBar) { $script:VsTrimLocalExportBar.Visibility = 'Collapsed' }
    $script:TrimClips.Clear()
    $script:TrimStreamUrl = ''
    $script:TrimStreamForUrl = ''
    $script:TrimStreamFailedForUrl = ''
    $script:TrimDuration = 0.0
    $script:ActiveHistoryItem = $null
    $script:PausedState = $null
    $script:RetryState = $null
    $script:LastLyricsText = ''
    $script:PendingVideoBitrateMbps = 0.0
    Update-DockActionButtons
    if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
    if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Load a link to play preview here.' }
    if ($script:TrimEditorCard) { $script:TrimEditorCard.Visibility = 'Collapsed' }
    Update-TrimSummary
    Clear-Selections
}

function Test-IsYouTubeUrl {
    param([string]$Value)
    try {
        $uri = [Uri]$Value
        return ($uri.Scheme -in @('http', 'https') -and $uri.Host -match '(^|\.)(youtube\.com|youtu\.be|youtube-nocookie\.com)$')
    } catch { return $false }
}

function Test-IsMusicServiceUrl {
    param([string]$Value)
    if ($Value -match '^spotify:(track|album|episode):') { return $true }
    try {
        $uri = [Uri]$Value
        if ($uri.Scheme -notin @('http', 'https')) { return $false }
        return ($uri.Host -match '(^|\.)(open\.spotify\.com|spotify\.link|tidal\.com|music\.amazon\.[a-z.]+|music\.apple\.com|deezer\.com)$')
    } catch { return $false }
}

function ConvertTo-MusicPageUrl {
    param([string]$Value)
    if ($Value -match '^spotify:(track|album|episode):([A-Za-z0-9]+)$') {
        return ('https://open.spotify.com/{0}/{1}' -f $Matches[1], $Matches[2])
    }
    return $Value
}

function Get-SpotifyEmbedPageUrl {
    param([string]$SourceUrl, [string]$OEmbedHtml)
    $sourceMatch = [regex]::Match([string]$OEmbedHtml, '(?i)\bsrc\s*=\s*"(?<url>https?://open\.spotify\.com/embed/[^" ]+)"')
    if ($sourceMatch.Success) { return [System.Net.WebUtility]::HtmlDecode([string]$sourceMatch.Groups['url'].Value) }
    try {
        $sourceUri = [Uri]$SourceUrl
        if ($sourceUri.Host -match '(^|\.)open\.spotify\.com$' -and $sourceUri.AbsolutePath -match '^/(?<kind>track|album|playlist|episode|show)/(?<id>[A-Za-z0-9]+)$') {
            return ('https://open.spotify.com/embed/{0}/{1}' -f $Matches.kind, $Matches.id)
        }
    } catch { }
    return $SourceUrl
}

function Start-MusicWebRequest {
    param([string]$RequestUrl, [string]$Stage)
    if ($script:MusicLinkClient) { $script:MusicLinkClient.Dispose() }
    $client = New-Object System.Net.WebClient
    $client.Encoding = New-Object System.Text.UTF8Encoding($false)
    $client.Headers[[System.Net.HttpRequestHeader]::UserAgent] = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124 Safari/537.36'
    $client.Headers[[System.Net.HttpRequestHeader]::Accept] = 'text/html,application/json,application/xhtml+xml,*/*;q=0.8'
    $script:MusicLinkClient = $client
    $script:MusicLookupStage = $Stage
    $script:MusicLinkTask = $client.DownloadStringTaskAsync([Uri]$RequestUrl)
}

function Start-MusicLinkLookup {
    param([string]$SourceUrl)
    $pageUrl = ConvertTo-MusicPageUrl $SourceUrl
    try { $pageUri = [Uri]$pageUrl }
    catch { throw 'Paste a valid public music track URL.' }
    if ($pageUri.Scheme -notin @('http', 'https')) { throw 'Only public HTTP or HTTPS music links can be matched.' }

    $script:SourceMusicUrl = $SourceUrl
    $script:MusicSourcePageUrl = $pageUri.AbsoluteUri
    $script:SpotifyEmbedTitle = ''
    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    $script:TitleBox.Text = 'Looking up track details...'
    Set-Status 'Reading public track details from the music link...'
    Write-Log ('Resolving music link: ' + $SourceUrl)

    if ($pageUri.Host -match '(^|\.)(open\.spotify\.com|spotify\.link)$') {
        $spotifyEntityUrl = $pageUri.AbsoluteUri
        if ($pageUri.Host -match '(^|\.)open\.spotify\.com$') { $spotifyEntityUrl = $pageUri.GetLeftPart([UriPartial]::Path) }
        $embedUrl = 'https://open.spotify.com/oembed?url=' + [Uri]::EscapeDataString($spotifyEntityUrl)
        Start-MusicWebRequest -RequestUrl $embedUrl -Stage 'music-oembed'
    } else {
        Start-MusicWebRequest -RequestUrl $pageUri.AbsoluteUri -Stage 'music-page'
    }
}

function Get-MetaValues {
    param([string]$Html)
    $values = @{}
    foreach ($tagMatch in [regex]::Matches($Html, '(?is)<meta\b[^>]*>')) {
        $tag = [string]$tagMatch.Value
        $attributes = @{}
        foreach ($attributeMatch in [regex]::Matches($tag, '(?is)(?<name>[a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*"(?<value>[^"]*)"')) {
            $attributes[[string]$attributeMatch.Groups['name'].Value.ToLowerInvariant()] = [System.Net.WebUtility]::HtmlDecode([string]$attributeMatch.Groups['value'].Value)
        }
        foreach ($attributeMatch in [regex]::Matches($tag, "(?is)(?<name>[a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*'(?<value>[^']*)'")) {
            $attributes[[string]$attributeMatch.Groups['name'].Value.ToLowerInvariant()] = [System.Net.WebUtility]::HtmlDecode([string]$attributeMatch.Groups['value'].Value)
        }
        $key = [string]$attributes['property']
        if ([string]::IsNullOrWhiteSpace($key)) { $key = [string]$attributes['name'] }
        if (-not [string]::IsNullOrWhiteSpace($key) -and -not [string]::IsNullOrWhiteSpace([string]$attributes['content'])) {
            $values[$key.ToLowerInvariant()] = [string]$attributes['content']
        }
    }
    return $values
}

function Get-SpotifyEmbedMetadata {
    param([string]$Html)
    $nextDataMatch = [regex]::Match([string]$Html, '(?is)<script\b(?=[^>]*\bid\s*=\s*["'']__NEXT_DATA__["''])[^>]*>(?<json>.*?)</script>')
    if (-not $nextDataMatch.Success) { return $null }
    try {
        $nextData = ConvertFrom-Json -InputObject ([string]$nextDataMatch.Groups['json'].Value)
        $entity = $nextData.props.pageProps.state.data.entity
        if (-not $entity -or [string]$entity.type -ne 'track') { return $null }
        $artistNames = New-Object System.Collections.Generic.List[string]
        foreach ($artist in @($entity.artists)) {
            if ($artist -and -not [string]::IsNullOrWhiteSpace([string]$artist.name)) { $artistNames.Add([string]$artist.name) }
        }
        $artistText = $artistNames.ToArray() -join ', '
        if ([string]::IsNullOrWhiteSpace($artistText)) { $artistText = [string]$entity.subtitle }
        $duration = if ($entity.duration -and [double]$entity.duration -gt 0) { [double]$entity.duration / 1000.0 } else { 0.0 }
        if ([string]::IsNullOrWhiteSpace([string]$entity.name)) { return $null }
        return [pscustomobject]@{ Title = [string]$entity.name; Artist = $artistText; Duration = $duration }
    } catch { return $null }
}

function Parse-MusicText {
    param([string]$Value)
    $text = [System.Net.WebUtility]::HtmlDecode([string]$Value)
    $text = [regex]::Replace($text, '(?is)<[^>]+>', ' ')
    $text = [regex]::Replace($text, '\s+', ' ').Trim()
    $text = $text -replace '\s*(?:-|\p{Pd}|\|)\s*(Spotify|TIDAL|Amazon Music|Apple Music|Deezer|YouTube Music)\s*$', ''
    if ($text -match '(?i)\bListen to\s+(?<track>.+?)\s+by\s+(?<artist>.+?)(?:\s+on\s+.+)?$') {
        return [pscustomobject]@{ Track = $Matches.track.Trim([char[]]@(' ', '"', "'")); Artist = $Matches.artist.Trim([char[]]@(' ', '"', "'")) }
    }
    if ($text -match '(?i)^(?<track>.+?)\s*[-\p{Pd}]\s*(?:letra(?:s)?\s+y\s+m[u\u00FA]sica\s+de|lyrics(?:\s+and\s+music)?\s+by)\s*(?<artist>.+)$') {
        return [pscustomobject]@{ Track = $Matches.track.Trim([char[]]@(' ', '"', "'")); Artist = $Matches.artist.Trim([char[]]@(' ', '"', "'")) }
    }
    if ($text -match '(?i)^(?<track>.+?)\s*[-\p{Pd}]\s*(?:song|track)(?:\s+and\s+lyrics)?\s+by\s+(?<artist>.+?)$') {
        return [pscustomobject]@{ Track = $Matches.track.Trim([char[]]@(' ', '"', "'")); Artist = $Matches.artist.Trim([char[]]@(' ', '"', "'")) }
    }
    if ($text -match '(?i)^(?<track>.+?)\s+by\s+(?<artist>.+?)(?:\s+on\s+.+)?$') {
        return [pscustomobject]@{ Track = $Matches.track.Trim([char[]]@(' ', '"', "'")); Artist = $Matches.artist.Trim([char[]]@(' ', '"', "'")) }
    }
    if ($text -match '^(?<track>.+?)\s+(?:\u00B7|\u2022)\s+(?<artist>.+)$') {
        return [pscustomobject]@{ Track = $Matches.track.Trim([char[]]@(' ', '"', "'")); Artist = $Matches.artist.Trim([char[]]@(' ', '"', "'")) }
    }
    return [pscustomobject]@{ Track = $text; Artist = '' }
}

function Test-IsGenericMusicTitle {
    param([string]$Value)
    $text = [System.Net.WebUtility]::HtmlDecode([string]$Value)
    $text = [regex]::Replace($text, '\s+', ' ').Trim().Trim([char[]]@(' ', '|', '-', ':'))
    return ($text -match '(?i)^(Spotify|TIDAL|Amazon Music|Apple Music|Deezer|YouTube Music)(?:\s*(?:-|\p{Pd}|[|:]|\s+).*)?$|^Listen on (Spotify|TIDAL|Amazon Music|Apple Music|Deezer)$')
}

function Get-StructuredMusicMetadata {
    param([string]$Html)
    foreach ($scriptMatch in [regex]::Matches($Html, '(?is)<script\b(?=[^>]*type\s*=\s*["'']application/ld\+json["''])[^>]*>(?<json>.*?)</script>')) {
        try {
            $rootItems = @(ConvertFrom-Json -InputObject ([System.Net.WebUtility]::HtmlDecode([string]$scriptMatch.Groups['json'].Value)))
            $nodes = New-Object System.Collections.Generic.List[object]
            foreach ($rootItem in $rootItems) {
                $nodes.Add($rootItem)
                $graphProperty = $rootItem.PSObject.Properties['@graph']
                if ($graphProperty) { foreach ($node in @($graphProperty.Value)) { $nodes.Add($node) } }
            }
            foreach ($node in $nodes) {
                $typeProperty = $node.PSObject.Properties['@type']
                $typeText = if ($typeProperty) { @($typeProperty.Value) -join ' ' } else { '' }
                if ($typeText -notmatch '(?i)MusicRecording|MusicAlbum') { continue }
                $trackTitle = [string]$node.name
                if ([string]::IsNullOrWhiteSpace($trackTitle)) { continue }
                $artistNames = New-Object System.Collections.Generic.List[string]
                $artistProperty = $node.PSObject.Properties['byArtist']
                if ($artistProperty) {
                    foreach ($artistItem in @($artistProperty.Value)) {
                        if ($artistItem -is [string]) { $artistNames.Add([string]$artistItem) }
                        elseif ($artistItem.name) { $artistNames.Add([string]$artistItem.name) }
                    }
                }
                $duration = 0.0
                if ([string]$node.duration -match '^PT(?:(?<h>\d+)H)?(?:(?<m>\d+)M)?(?:(?<s>\d+(?:\.\d+)?)S)?$') {
                    $duration = ([double]$Matches.h * 3600) + ([double]$Matches.m * 60) + [double]$Matches.s
                }
                return [pscustomobject]@{ Title = $trackTitle; Artist = ($artistNames.ToArray() -join ', '); Duration = $duration }
            }
        } catch { }
    }
    return $null
}

function Get-MusicSourceTrack {
    param([string]$Html, [string]$EmbedTitle)
    $spotifyEmbed = Get-SpotifyEmbedMetadata $Html
    if ($spotifyEmbed -and -not [string]::IsNullOrWhiteSpace([string]$spotifyEmbed.Artist)) { return $spotifyEmbed }
    $meta = Get-MetaValues $Html
    $structured = Get-StructuredMusicMetadata $Html
    $pageTitle = [string]$meta['og:title']
    if ([string]::IsNullOrWhiteSpace($pageTitle)) { $pageTitle = [string]$meta['twitter:title'] }
    if ([string]::IsNullOrWhiteSpace($pageTitle)) {
        $titleMatch = [regex]::Match($Html, '(?is)<title\b[^>]*>(?<title>.*?)</title>')
        if ($titleMatch.Success) { $pageTitle = [System.Net.WebUtility]::HtmlDecode([regex]::Replace($titleMatch.Groups['title'].Value, '<[^>]+>', ' ')).Trim() }
    }
    if (Test-IsGenericMusicTitle $pageTitle) { $pageTitle = '' }
    $description = [string]$meta['og:description']
    if ([string]::IsNullOrWhiteSpace($description)) { $description = [string]$meta['description'] }
    if (Test-IsGenericMusicTitle $description) { $description = '' }

    $titleTrack = if (-not [string]::IsNullOrWhiteSpace($pageTitle)) { Parse-MusicText $pageTitle } else { $null }
    $embedTrack = if (-not [string]::IsNullOrWhiteSpace($EmbedTitle)) { Parse-MusicText $EmbedTitle } else { $null }
    if ($embedTrack -and (Test-IsGenericMusicTitle ([string]$embedTrack.Track))) { $embedTrack = $null }
    $descriptionTrack = $null
    if (-not [string]::IsNullOrWhiteSpace($description)) {
        if ($description -match '(?i)\bby\s+.+') { $descriptionTrack = Parse-MusicText $description }
        $spotifyDescriptionArtist = [regex]::Match($description, '(?i)(?:^|[.!]\s*|\u00B7\s*|\u2022\s*)(?<artist>[^.|\u00B7\u2022]+?)\s*(?:\u00B7|\u2022)\s*(?:song|track|canci[o\u00F3]n)\b')
        if ($spotifyDescriptionArtist.Success) {
            $descriptionTitle = if ($titleTrack -and -not [string]::IsNullOrWhiteSpace([string]$titleTrack.Track)) { [string]$titleTrack.Track } elseif ($structured) { [string]$structured.Title } else { '' }
            if (-not [string]::IsNullOrWhiteSpace($descriptionTitle)) {
                $descriptionTrack = [pscustomobject]@{ Track = $descriptionTitle; Artist = $spotifyDescriptionArtist.Groups['artist'].Value.Trim() }
            }
        }
    }
    $parsed = $null
    if ($descriptionTrack -and -not [string]::IsNullOrWhiteSpace([string]$descriptionTrack.Artist)) { $parsed = $descriptionTrack }
    elseif ($titleTrack -and -not [string]::IsNullOrWhiteSpace([string]$titleTrack.Artist)) { $parsed = $titleTrack }
    elseif ($embedTrack -and -not [string]::IsNullOrWhiteSpace([string]$embedTrack.Artist)) { $parsed = $embedTrack }
    elseif ($structured) { $parsed = [pscustomobject]@{ Track = [string]$structured.Title; Artist = [string]$structured.Artist } }
    elseif ($titleTrack -and -not [string]::IsNullOrWhiteSpace([string]$titleTrack.Track)) { $parsed = $titleTrack }
    elseif ($embedTrack -and -not [string]::IsNullOrWhiteSpace([string]$embedTrack.Track)) { $parsed = $embedTrack }
    elseif (-not [string]::IsNullOrWhiteSpace($description)) { $parsed = Parse-MusicText $description }
    if (-not $parsed) { $parsed = [pscustomobject]@{ Track = ''; Artist = '' } }

    $duration = if ($structured -and [double]$structured.Duration -gt 0) { [double]$structured.Duration } else { 0.0 }
    $durationText = [string]$meta['music:duration']
    if ($duration -le 0 -and $durationText -match '^\d+(?:\.\d+)?$') { $duration = [double]::Parse($durationText, [Globalization.CultureInfo]::InvariantCulture) }
    elseif ($duration -le 0 -and $Html -match '(?i)"duration"\s*:\s*"PT(?:(?<h>\d+)H)?(?:(?<m>\d+)M)?(?:(?<s>\d+(?:\.\d+)?)S)?"') {
        $duration = ([double]$Matches.h * 3600) + ([double]$Matches.m * 60) + [double]$Matches.s
    }
    if ([string]::IsNullOrWhiteSpace([string]$parsed.Track)) { throw 'This music page did not expose a readable track title. Try a public track link from the service.' }
    return [pscustomobject]@{ Title = ([string]$parsed.Track).Trim(); Artist = ([string]$parsed.Artist).Trim(); Duration = $duration }
}

function Get-MusicTokens {
    param([string]$Value)
    $normalized = ([string]$Value).Normalize([Text.NormalizationForm]::FormD).ToLowerInvariant()
    $normalized = [regex]::Replace($normalized, '\p{Mn}', '')
    $normalized = [regex]::Replace($normalized, '\b(official|audio|video|lyrics?|visualizer|mv|hd|4k|remaster(?:ed)?|topic|vevo|radio edit|extended)\b', ' ')
    $normalized = [regex]::Replace($normalized, '[^a-z0-9]+', ' ')
    $stopWords = @('the', 'a', 'an', 'and', 'of', 'on', 'with', 'from', 'to', 'feat', 'featuring', 'ft')
    return @($normalized -split '\s+' | Where-Object { $_ -notin $stopWords } | Select-Object -Unique)
}

function Get-TokenSimilarity {
    param([string[]]$Left, [string[]]$Right)
    if ($Left.Count -eq 0 -or $Right.Count -eq 0) { return 0.0 }
    $matches = 0
    foreach ($token in $Left) { if ($Right -contains $token) { $matches++ } }
    return ([double]$matches / [double][math]::Max($Left.Count, $Right.Count))
}

function Get-MusicCandidateArtist {
    param([object]$Entry)
    foreach ($propertyName in @('artist', 'artists', 'artist_name', 'artist_names', 'album_artist', 'creator', 'uploader', 'channel', 'channel_name')) {
        $property = $Entry.PSObject.Properties[$propertyName]
        if (-not $property -or $null -eq $property.Value) { continue }
        $parts = New-Object System.Collections.Generic.List[string]
        foreach ($value in @($property.Value)) {
            if ($value -is [string]) { $parts.Add([string]$value) }
            elseif ($value.name) { $parts.Add([string]$value.name) }
            elseif ($value.title) { $parts.Add([string]$value.title) }
        }
        if ($parts.Count -gt 0) { return ($parts.ToArray() -join ', ') }
    }
    return ''
}

function Get-MusicCandidateUrl {
    param([object]$Entry)
    foreach ($propertyName in @('webpage_url', 'url')) {
        $property = $Entry.PSObject.Properties[$propertyName]
        if ($property -and -not [string]::IsNullOrWhiteSpace([string]$property.Value)) {
            $value = [string]$property.Value
            if ($value -match '^https?://') { return $value }
            if ($value -match '^[A-Za-z0-9_-]{11}$') { return ('https://www.youtube.com/watch?v=' + $value) }
        }
    }
    if ($Entry.id -and [string]$Entry.id -match '^[A-Za-z0-9_-]{11}$') { return ('https://www.youtube.com/watch?v=' + [string]$Entry.id) }
    return ''
}

function Get-MusicCandidateDuration {
    param([object]$Entry)
    foreach ($propertyName in @('duration', 'duration_seconds')) {
        $property = $Entry.PSObject.Properties[$propertyName]
        if ($property -and $property.Value -and [double]$property.Value -gt 0) { return [double]$property.Value }
    }
    return 0.0
}

function Get-MusicCandidateTitle {
    param([object]$Entry)
    $title = ''
    if ($Entry.track) {
        if ($Entry.track.name) { $title = [string]$Entry.track.name }
        else { $title = [string]$Entry.track }
    }
    if ([string]::IsNullOrWhiteSpace($title)) { $title = [string]$Entry.title }
    return $title
}

function Get-MusicCandidateScore {
    param([object]$Entry)
    $candidateTitle = Get-MusicCandidateTitle $Entry
    $candidateArtist = Get-MusicCandidateArtist $Entry
    $titleScore = Get-TokenSimilarity (Get-MusicTokens ([string]$script:SourceTrack.Title)) (Get-MusicTokens $candidateTitle)
    $artistScore = Get-TokenSimilarity (Get-MusicTokens ([string]$script:SourceTrack.Artist)) (Get-MusicTokens $candidateArtist)
    $score = if ([string]::IsNullOrWhiteSpace([string]$script:SourceTrack.Artist)) { $titleScore } else { (0.65 * $titleScore) + (0.35 * $artistScore) }
    $sourceDuration = [double]$script:SourceTrack.Duration
    $candidateDuration = Get-MusicCandidateDuration $Entry
    if ($sourceDuration -gt 0 -and $candidateDuration -gt 0) {
        $durationScore = [math]::Max(0.0, 1.0 - ([math]::Abs($sourceDuration - $candidateDuration) / 90.0))
        $score = (0.86 * $score) + (0.14 * $durationScore)
    }
    return [double]$score
}

function Select-MusicMatch {
    param([object[]]$Candidates)
    [xml]$modalXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Confirm YouTube Music Match"
        Width="660" Height="480"
        MinWidth="520" MinHeight="380"
        WindowStartupLocation="CenterOwner"
        ResizeMode="CanResize"
        FontFamily="Segoe UI" FontSize="13">
    <Grid Margin="20">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <StackPanel Grid.Row="0" Margin="0,0,0,14">
            <TextBlock Text="CONFIRM YOUTUBE MUSIC MATCH" FontSize="10.5" FontWeight="Bold" Foreground="{DynamicResource AccentBrush}" Margin="0,0,0,4"/>
            <TextBlock x:Name="SourceSummary" FontSize="14" FontWeight="SemiBold" Foreground="{DynamicResource TextBrush}" TextWrapping="Wrap"/>
            <TextBlock Text="Choose the exact recording below before loading download options." FontSize="12" Foreground="{DynamicResource MutedBrush}" Margin="0,3,0,0"/>
        </StackPanel>
        <Border Grid.Row="1" Background="{DynamicResource CardBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="11" Padding="6">
            <ListBox x:Name="MatchList" Background="Transparent" BorderThickness="0" Foreground="{DynamicResource TextBrush}" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemContainerStyle>
                    <Style TargetType="ListBoxItem">
                        <Setter Property="Padding" Value="10,9"/>
                        <Setter Property="Margin" Value="0,1"/>
                        <Setter Property="Cursor" Value="Hand"/>
                        <Setter Property="Template">
                            <Setter.Value>
                                <ControlTemplate TargetType="ListBoxItem">
                                    <Border x:Name="bd" Background="Transparent" CornerRadius="8" Padding="{TemplateBinding Padding}">
                                        <ContentPresenter/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="bd" Property="Background" Value="{DynamicResource FieldHoverBrush}"/>
                                        </Trigger>
                                        <Trigger Property="IsSelected" Value="True">
                                            <Setter TargetName="bd" Property="Background" Value="{DynamicResource SelectedBrush}"/>
                                            <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource AccentBrush}"/>
                                            <Setter TargetName="bd" Property="BorderThickness" Value="1"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Setter.Value>
                        </Setter>
                    </Style>
                </ListBox.ItemContainerStyle>
                <ListBox.ItemTemplate>
                    <DataTemplate>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0" Margin="0,0,12,0">
                                <TextBlock Text="{Binding Title}" FontWeight="SemiBold" FontSize="13" Foreground="{DynamicResource TextBrush}" TextTrimming="CharacterEllipsis"/>
                                <TextBlock Text="{Binding Artist}" FontSize="11.5" Foreground="{DynamicResource MutedBrush}" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                            </StackPanel>
                            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                                <Border Background="{DynamicResource BadgeBgBrush}" CornerRadius="6" Padding="8,3" Margin="0,0,6,0">
                                    <TextBlock Text="{Binding DurationText}" FontSize="11" Foreground="{DynamicResource TextBrush}"/>
                                </Border>
                                <Border Background="{DynamicResource AccentSoftBrush}" CornerRadius="6" Padding="8,3">
                                    <TextBlock Text="{Binding MatchText}" FontSize="11" FontWeight="SemiBold" Foreground="{DynamicResource AccentBrush}"/>
                                </Border>
                            </StackPanel>
                        </Grid>
                    </DataTemplate>
                </ListBox.ItemTemplate>
            </ListBox>
        </Border>
        <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,14,0,0">
            <Button x:Name="CancelBtn" Content="Cancel" Width="92" Height="35" Margin="0,0,8,0"/>
            <Button x:Name="OkBtn" Content="Use selected match" Padding="18,0" Height="35"/>
        </StackPanel>
    </Grid>
</Window>
'@
    $reader = New-Object System.Xml.XmlNodeReader $modalXaml
    $dialog = [Windows.Markup.XamlReader]::Load($reader)
    $dialog.Owner = $script:Window
    $dialog.Resources = $script:Window.Resources
    $dialog.Background = $script:Window.Resources['CanvasBrush']
    $dialog.Foreground = $script:Window.Resources['TextBrush']
    $summary = $dialog.FindName('SourceSummary')
    $list = $dialog.FindName('MatchList')
    $okBtn = $dialog.FindName('OkBtn')
    $cancelBtn = $dialog.FindName('CancelBtn')
    $okBtn.Style = $script:Window.Resources['PrimaryButton']
    $cancelBtn.Style = $script:Window.Resources['SecondaryButton']
    $summary.Text = ('{0}{1}{2}' -f $script:SourceTrack.Title, $(if ($script:SourceTrack.Artist) { '  —  ' } else { '' }), $script:SourceTrack.Artist)

    foreach ($candidate in $Candidates) {
        $durText = if ($candidate.Duration -gt 0) { [TimeSpan]::FromSeconds($candidate.Duration).ToString('m\:ss') } else { '—' }
        $pct = [int][math]::Round([math]::Max(0.0, [math]::Min(1.0, [double]$candidate.Score)) * 100.0)
        $item = [pscustomobject]@{
            Title = [string]$candidate.Title
            Artist = if (-not [string]::IsNullOrWhiteSpace([string]$candidate.Artist)) { [string]$candidate.Artist } else { 'Artist / channel unavailable' }
            DurationText = $durText
            MatchText = ('{0}% match' -f $pct)
            Original = $candidate
        }
        [void]$list.Items.Add($item)
    }
    if ($list.Items.Count -gt 0) { $list.SelectedIndex = 0 }

    $okBtn.Add_Click({ if ($list.SelectedItem) { $dialog.DialogResult = $true; $dialog.Close() } })
    $cancelBtn.Add_Click({ $dialog.DialogResult = $false; $dialog.Close() })
    $list.Add_MouseDoubleClick({ if ($list.SelectedItem) { $dialog.DialogResult = $true; $dialog.Close() } })

    $result = $dialog.ShowDialog()
    if ($result -eq $true -and $list.SelectedItem) { return $list.SelectedItem.Original }
    return $null
}

function Start-YouTubeMusicSearch {
    param([switch]$Fallback)
    $searchText = ([string]$script:SourceTrack.Artist + ' ' + [string]$script:SourceTrack.Title).Trim()
    if ($Fallback) {
        $script:MusicSearchMode = 'youtube-fallback'
        $searchUrl = 'ytsearch12:' + $searchText
        Set-Status ('Trying YouTube search for: ' + $searchText)
    } else {
        $script:MusicSearchMode = 'youtube-music'
        $searchUrl = 'https://music.youtube.com/search?q=' + [Uri]::EscapeDataString($searchText) + '#songs'
        Set-Status ('Searching YouTube Music songs for: ' + $searchText)
    }
    $script:MetadataOutput.Clear()
    Write-Log ('Searching YouTube Music: ' + $searchText)
    Start-BackgroundProcess -Kind 'music-search' -Arguments (@('--ignore-config', '--force-ipv4', '--socket-timeout', '10') + $script:YtDlpJsRuntimeArgs + @('--dump-single-json', '--playlist-end', '12', '--skip-download', '--no-warnings', $searchUrl))
}

function Start-YouTubeMetadataRequest {
    param([string]$VideoUrl)
    $script:Url = $VideoUrl
    $script:MetadataOutput.Clear()
    Set-Status 'Reading available video, audio, and subtitle options...'
    if ($script:SourceTrack -and -not [string]::IsNullOrWhiteSpace($script:MatchedYouTubeTitle)) {
        Write-Log ('Reading formats for matched YouTube Music result: ' + $VideoUrl)
    } else {
        Write-Log ('Reading formats for YouTube link: ' + $VideoUrl)
    }
    Start-BackgroundProcess -Kind 'metadata' -Arguments (@('--ignore-config', '--force-ipv4', '--socket-timeout', '10') + $script:YtDlpJsRuntimeArgs + @('--dump-single-json', '--skip-download', '--no-warnings', '--no-playlist', $VideoUrl))
}

function Start-InstantYouTubeOEmbed {
    param([string]$VideoUrl)
    try {
        if ($script:OEmbedClient) { try { $script:OEmbedClient.CancelAsync(); $script:OEmbedClient.Dispose() } catch { } }
        $client = New-Object System.Net.WebClient
        $client.Encoding = New-Object System.Text.UTF8Encoding($false)
        $client.Headers[[System.Net.HttpRequestHeader]::UserAgent] = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
        $script:OEmbedClient = $client
        $oembedUrl = 'https://www.youtube.com/oembed?url=' + [Uri]::EscapeDataString($VideoUrl) + '&format=json'
        $script:OEmbedTask = $client.DownloadStringTaskAsync([Uri]$oembedUrl)
    } catch { }
}

function Complete-InstantYouTubeOEmbed {
    if (-not $script:OEmbedTask -or -not $script:OEmbedTask.IsCompleted) { return }
    $task = $script:OEmbedTask
    $client = $script:OEmbedClient
    $script:OEmbedTask = $null
    $script:OEmbedClient = $null
    try { if ($client) { $client.Dispose() } } catch { }
    if ($task.IsFaulted -or $task.IsCanceled) { return }
    try {
        $data = ConvertFrom-Json -InputObject ([string]$task.GetAwaiter().GetResult())
        if ($data.title -and [string]::IsNullOrWhiteSpace($script:TitleBox.Text)) {
            $script:TitleBox.Text = [string]$data.title
            if ($script:TrimVideoTitle) { $script:TrimVideoTitle.Text = [string]$data.title }
        }
        if ($data.author_name -and $script:ChannelProfileText -and $script:ChannelProfileText.Text -eq 'Open channel') {
            $script:ChannelProfileText.Text = [string]$data.author_name
        }
        if ($data.author_url -and [string]::IsNullOrWhiteSpace($script:ChannelUrl)) {
            $script:ChannelUrl = [string]$data.author_url
            $script:ChannelProfileButton.IsEnabled = $true
        }
    } catch { }
}

function Start-MetadataRequest {
    param([string]$InputUrl = '', [switch]$KeepSourceTrack)
    if ($script:CurrentProcess -or $script:MusicLinkTask) { return }
    if ([string]::IsNullOrWhiteSpace($InputUrl)) { $InputUrl = $script:UrlBox.Text.Trim() }
    if ([string]::IsNullOrWhiteSpace($InputUrl)) {
        Set-Status 'Paste a YouTube, Spotify, TIDAL, Amazon Music, or other public music link.'
        return
    }

    if (-not $KeepSourceTrack) {
        $script:SourceMusicUrl = ''
        $script:SourceTrack = $null
        $script:MatchedYouTubeTitle = ''
        $script:Url = ''
    }
    $inputUrl = ConvertTo-MusicPageUrl $InputUrl.Trim()
    Reset-MetadataView

    if (-not (Test-IsMusicServiceUrl $inputUrl)) {
        $script:Url = $inputUrl
        Set-UiBusy $true
        Set-ProgressIndeterminate $true
        if (Test-IsYouTubeUrl $inputUrl) {
            # Load thumbnail & title immediately in parallel for YouTube links!
            $instantId = Get-YouTubeVideoId $inputUrl
            if (-not [string]::IsNullOrWhiteSpace($instantId)) {
                $cleanUrl = 'https://www.youtube.com/watch?v=' + $instantId
                $script:ThumbnailUrl = 'https://i.ytimg.com/vi/' + $instantId + '/maxresdefault.jpg'
                $script:ThumbnailLoadedForUrl = $inputUrl
                Start-ThumbnailPreview
                Start-InstantYouTubeOEmbed $cleanUrl
            }
        }
        Write-Log ('Reading formats for: ' + $inputUrl)
        try { Start-YouTubeMetadataRequest $inputUrl }
        catch {
            Set-ProgressIndeterminate $false
            Set-UiBusy $false
            $script:TitleBox.Text = 'Title unavailable'
            Show-UiError $_ 'Could not read video information'
        }
        return
    }

    try {
        Start-MusicLinkLookup -SourceUrl $inputUrl
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        $script:TitleBox.Text = 'Track details unavailable'
        Show-UiError $_ 'Could not read music link'
    }
}

function Complete-MusicLinkLookup {
    if (-not $script:MusicLinkTask -or -not $script:MusicLinkTask.IsCompleted) { return }
    $stage = $script:MusicLookupStage
    $task = $script:MusicLinkTask
    $client = $script:MusicLinkClient
    $script:MusicLinkTask = $null
    $script:MusicLinkClient = $null
    $script:MusicLookupStage = ''
    try { if ($client) { $client.Dispose() } } catch { }

    if ($script:Cancelled) {
        $script:Cancelled = $false
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Set-Status 'Operation cancelled.'
        Write-Log 'Music link lookup cancelled by user.'
        return
    }

    if ($stage -eq 'music-oembed') {
        $oembedHtml = ''
        if (-not $task.IsFaulted -and -not $task.IsCanceled) {
            try {
                $oembed = ConvertFrom-Json -InputObject ([string]$task.GetAwaiter().GetResult())
                $oembedHtml = [string]$oembed.html
                $script:SpotifyEmbedTitle = [string]$oembed.title
                if (Test-IsGenericMusicTitle $script:SpotifyEmbedTitle) {
                    $iframeTitle = [regex]::Match([string]$oembed.html, '(?i)\btitle\s*=\s*"(?<title>[^"]+)"')
                    if ($iframeTitle.Success) {
                        $embedLabel = [string]$iframeTitle.Groups['title'].Value
                        $embedLabel = $embedLabel -replace '^Spotify Embed:\s*', ''
                        $script:SpotifyEmbedTitle = [System.Net.WebUtility]::HtmlDecode($embedLabel)
                    }
                }
            } catch { Write-Log ('Spotify did not return embed details: ' + $_.Exception.Message) }
        } else { Write-Log 'Spotify embed details were unavailable; trying the public track page.' }
        try {
            $musicDetailsUrl = Get-SpotifyEmbedPageUrl -SourceUrl $script:MusicSourcePageUrl -OEmbedHtml $oembedHtml
            Write-Log ('Reading Spotify track metadata from embed page: ' + $musicDetailsUrl)
            Start-MusicWebRequest -RequestUrl $musicDetailsUrl -Stage 'music-page'
        } catch {
            Set-ProgressIndeterminate $false
            Set-UiBusy $false
            Set-Status 'Could not open the music service page. Check the link and try Load link.'
            Write-Log ('Could not start music page lookup: ' + $_.Exception.Message)
        }
        return
    }

    if ($task.IsFaulted -or $task.IsCanceled) {
        $detail = 'The music service did not provide public track details.'
        if ($task.Exception) { $detail = $task.Exception.GetBaseException().Message }
        $script:TitleBox.Text = 'Track details unavailable'
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Set-Status 'Could not read this music link. It may require sign-in or hide its track details.'
        Write-Log ('Music link details could not be read: ' + $detail)
        Write-Diagnostic ('Music link details could not be read: ' + $detail)
        return
    }

    try {
        $html = [string]$task.GetAwaiter().GetResult()
        $script:SourceTrack = Get-MusicSourceTrack -Html $html -EmbedTitle $script:SpotifyEmbedTitle
        $artistText = if ([string]::IsNullOrWhiteSpace([string]$script:SourceTrack.Artist)) { '' } else { ' - ' + [string]$script:SourceTrack.Artist }
        $script:TitleBox.Text = [string]$script:SourceTrack.Title
        Write-Log ('Source track: ' + [string]$script:SourceTrack.Title + $artistText)
        Start-YouTubeMusicSearch
    } catch {
        $script:TitleBox.Text = 'Track details unavailable'
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Set-Status 'Could not identify a track from this link. Try a public song or single-track link.'
        Write-Log ('Could not identify source track: ' + $_.Exception.Message)
        Write-Diagnostic ('Could not identify source track: ' + $_.ToString())
    }
}

function Complete-MusicSearch {
    param([int]$ExitCode)
    if ($ExitCode -ne 0 -and $script:MusicSearchMode -eq 'youtube-music') {
        Write-Log 'YouTube Music search was unavailable; trying regular YouTube search for song matches.'
        try { Start-YouTubeMusicSearch -Fallback; return }
        catch {
            Set-ProgressIndeterminate $false
            Set-UiBusy $false
            Set-Status 'Could not search YouTube Music. Check yt-dlp and try again.'
            Write-Log ('Could not start fallback search: ' + $_.Exception.Message)
            return
        }
    }

    if ($ExitCode -ne 0) {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Set-Status 'No YouTube music matches could be loaded. Check the log and try again.'
        Write-Log ('Music search failed with yt-dlp exit code ' + $ExitCode + '.')
        return
    }

    try {
        $raw = [string]::Join([Environment]::NewLine, $script:MetadataOutput.ToArray())
        $jsonStart = $raw.IndexOf('{')
        if ($jsonStart -lt 0) { throw 'yt-dlp did not return any search results.' }
        $searchInfo = ConvertFrom-Json -InputObject $raw.Substring($jsonStart)
        $entries = @($searchInfo.entries | Where-Object { $_ })
        if ($entries.Count -eq 0 -and $searchInfo.id) { $entries = @($searchInfo) }
        $candidates = New-Object System.Collections.Generic.List[object]
        foreach ($entry in $entries) {
            $candidateUrl = Get-MusicCandidateUrl $entry
            if ([string]::IsNullOrWhiteSpace($candidateUrl)) { continue }
            $candidateTitle = [string]$entry.track
            if ($entry.track -and $entry.track.name) { $candidateTitle = [string]$entry.track.name }
            if ([string]::IsNullOrWhiteSpace($candidateTitle)) { $candidateTitle = [string]$entry.title }
            if ([string]::IsNullOrWhiteSpace($candidateTitle)) { continue }
            $candidateArtist = Get-MusicCandidateArtist $entry
            $duration = Get-MusicCandidateDuration $entry
            $durationLabel = if ($duration -gt 0) { '  [' + [TimeSpan]::FromSeconds($duration).ToString('m\:ss') + ']' } else { '' }
            $artistLabel = if (-not [string]::IsNullOrWhiteSpace($candidateArtist)) { ' | ' + $candidateArtist } else { ' | Artist/channel unavailable' }
            $candidates.Add([pscustomobject]@{
                Label = ($candidateTitle + $artistLabel + $durationLabel)
                Title = $candidateTitle
                Artist = $candidateArtist
                Url = $candidateUrl
                Duration = $duration
                Score = (Get-MusicCandidateScore $entry)
            })
        }
        if ($candidates.Count -eq 0 -and $script:MusicSearchMode -eq 'youtube-music') {
            Write-Log 'YouTube Music returned no playable song entries; trying regular YouTube search.'
            Start-YouTubeMusicSearch -Fallback
            return
        }
        if ($candidates.Count -eq 0) { throw 'No playable song results were returned.' }
        $ranked = @($candidates | Sort-Object Score -Descending | Select-Object -First 12)
        $selected = Select-MusicMatch $ranked
        if (-not $selected) {
            Set-ProgressIndeterminate $false
            Set-UiBusy $false
            Set-Status 'Match selection cancelled. Paste another link or press Load link to search again.'
            return
        }
        $script:MatchedYouTubeTitle = [string]$selected.Title
        Write-Log ('Selected YouTube Music result: ' + [string]$selected.Label)
        Set-Status ('Loading formats for match: ' + [string]$selected.Label)
        Start-YouTubeMetadataRequest ([string]$selected.Url)
    } catch {
        $script:TitleBox.Text = 'No match selected'
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Set-Status 'Could not find YouTube Music matches for this track. Check the log.'
        Write-Log ('Could not load music search results: ' + $_.Exception.Message)
        Write-Diagnostic ('Could not load music search results: ' + $_.ToString())
    }
}

function Add-VideoOptions {
    param([object]$Info)
    $formats = @($Info.formats | Where-Object { $_.vcodec -and $_.vcodec -ne 'none' -and $_.height -and -not $_.has_drm })
    $heightGroups = @($formats | Group-Object { [int]$_.height } | Sort-Object { [int]$_.Name } -Descending)
    $videoChoices = New-Object System.Collections.Generic.List[object]
    foreach ($group in $heightGroups) {
        $candidates = @($group.Group | ForEach-Object {
            $rank = 0.0
            if ($_.tbr) { $rank = [double]$_.tbr }
            elseif ($_.filesize) { $rank = [double]$_.filesize }
            elseif ($_.filesize_approx) { $rank = [double]$_.filesize_approx }
            [pscustomobject]@{ Format = $_; Rank = $rank; HasAudio = ($_.acodec -and $_.acodec -ne 'none') }
        })
        $videoOnly = @($candidates | Where-Object { -not $_.HasAudio })
        if ($videoOnly.Count -gt 0) { $candidates = $videoOnly }
        # Prefer reliable direct HTTPS/DASH formats over fragile HLS m3u8 (e.g. 616) that can timeout!
        $nonHls = @($candidates | Where-Object { [string]$_.Format.protocol -notmatch 'm3u8' })
        if ($nonHls.Count -gt 0) { $candidates = $nonHls }
        $choice = $candidates | Sort-Object Rank -Descending | Select-Object -First 1
        $format = $choice.Format
        $height = [int]$format.height
        $width = if ($format.width) { [int]$format.width } else { 0 }
        $sizeTxt = Get-SizeLabel $format $Info.duration
        $vbrTxt = ''
        if ($format.vbr -and [double]$format.vbr -gt 0) {
            $vbrVal = [double]$format.vbr
            $vbrTxt = if ($vbrVal -ge 1000) { ('  •  {0:N1} Mbps' -f ($vbrVal / 1000.0)) } else { ('  •  {0:N0} kbps' -f $vbrVal) }
        } elseif ($format.tbr -and [double]$format.tbr -gt 0) {
            $tbrVal = [double]$format.tbr
            $vbrTxt = if ($tbrVal -ge 1000) { ('  •  {0:N1} Mbps' -f ($tbrVal / 1000.0)) } else { ('  •  {0:N0} kbps' -f $tbrVal) }
        }
        $label = ('{0}p{1}  •  {2}' -f $height, $vbrTxt, $sizeTxt)
        $videoChoices.Add([pscustomobject]@{ Label = $label; IsNoVideo = $false; FormatId = [string]$format.format_id; Height = $height; Tag = ('{0}p' -f $height); Width = $width; HasAudio = [bool]$choice.HasAudio; Size = $sizeTxt })
    }
    foreach ($choice in $videoChoices) { [void]$script:VideoQualityBox.Items.Add($choice) }
    if ($videoChoices.Count -gt 0) {
        $top = $videoChoices[0]
        $best = [pscustomobject]@{ Label = ('Best available ({0})  •  {1}' -f $top.Tag, $top.Size); IsNoVideo = $false; FormatId = $top.FormatId; Height = $top.Height; Tag = $top.Tag; Width = $top.Width; HasAudio = $top.HasAudio; Size = $top.Size }
        $script:VideoQualityBox.Items.Insert(1, $best)
        $script:VideoQualityBox.SelectedIndex = 1
    } else {
        $script:VideoQualityBox.SelectedIndex = 0
        Set-Status 'No video formats were listed. Audio-only download may still be available.'
    }
}

function Add-AudioOptions {
    param([object]$Info)
    $formats = @($Info.formats | Where-Object { $_.acodec -and $_.acodec -ne 'none' -and $_.vcodec -eq 'none' -and -not $_.has_drm })
    $groups = @{}
    foreach ($format in $formats) {
        $language = [string]$format.language
        if ([string]::IsNullOrWhiteSpace($language)) { $language = 'und' }
        if (-not $groups.ContainsKey($language)) { $groups[$language] = New-Object System.Collections.ArrayList }
        $rank = 0.0
        if ($format.abr) { $rank = [double]$format.abr }
        elseif ($format.tbr) { $rank = [double]$format.tbr }
        elseif ($format.filesize) { $rank = [double]$format.filesize }
        elseif ($format.filesize_approx) { $rank = [double]$format.filesize_approx }
        [void]$groups[$language].Add([pscustomobject]@{ Format = $format; Rank = $rank })
    }
    foreach ($language in @($groups.Keys | Sort-Object)) {
        $best = $groups[$language] | Sort-Object Rank -Descending | Select-Object -First 1
        $format = $best.Format
        $codec = [string]$format.acodec
        if ($codec.Length -gt 18) { $codec = $codec.Substring(0, 18) }
        $bitrate = if ($format.abr) { (' {0:N0} kbps' -f [double]$format.abr) } else { '' }
        $sizeLabel = Get-SizeLabel $format $Info.duration
        $langName = Get-LanguageName $language
        $item = New-Object MpvYoutubeDownloader.SelectableItem
        $item.IsChecked = $true
        $item.Label = ('{0} ({1})  •  {2}{3}  •  {4}' -f $langName, $language, $codec, $bitrate, $sizeLabel)
        $item.Language = $language
        $item.Name = $langName
        $item.FormatId = [string]$format.format_id
        $item.Codec = [string]$format.acodec
        $item.Size = $sizeLabel
        $item.add_CheckChanged({
            param($s, $e)
            if (-not $script:SuppressAudioCheckSync -and $s.IsChecked -and $script:AudioNoAudioCheck) {
                $script:AudioNoAudioCheck.IsChecked = $false
            }
        })
        $script:AudioItems.Add($item)
    }
}

function Add-SubtitleOptions {
    param([object]$Info)
    $manualChoices = New-Object System.Collections.Generic.List[object]
    $automaticChoices = New-Object System.Collections.Generic.List[object]
    $manualTable = $Info.subtitles
    $automaticTable = $Info.automatic_captions

    if ($manualTable) {
        foreach ($code in @($manualTable.PSObject.Properties.Name | Sort-Object)) {
            $name = Get-LanguageName $code
            $entries = @($manualTable.$code)
            if ($entries.Count -gt 0 -and $entries[0].name) { $name = [string]$entries[0].name }
            $item = New-Object MpvYoutubeDownloader.SelectableItem
            $item.IsChecked = $false
            $item.Code = $code
            $item.Manual = $true
            $item.Automatic = $false
            $item.Source = 'Original'
            $item.Name = $name
            $item.Label = ('Original  •  {0} ({1})' -f $name, $code)
            [void]$manualChoices.Add($item)
        }
    }
    if ($automaticTable) {
        foreach ($code in @($automaticTable.PSObject.Properties.Name | Sort-Object)) {
            $name = Get-LanguageName $code
            $entries = @($automaticTable.$code)
            if ($entries.Count -gt 0 -and $entries[0].name) { $name = [string]$entries[0].name }
            $item = New-Object MpvYoutubeDownloader.SelectableItem
            $item.IsChecked = $false
            $item.Code = $code
            $item.Manual = $false
            $item.Automatic = $true
            $item.Source = 'Auto'
            $item.Name = $name
            $item.Label = ('Auto  •  {0} ({1})' -f $name, $code)
            [void]$automaticChoices.Add($item)
        }
    }

    $manualChoices = @($manualChoices | Sort-Object Name, Code)
    $automaticChoices = @($automaticChoices | Sort-Object Name, Code)
    foreach ($choice in $manualChoices) { $script:SubtitleItems.Add($choice) }
    foreach ($choice in $automaticChoices) { $script:SubtitleItems.Add($choice) }

    # Default selection: ONLY proper manual subtitles (never auto-generated / auto-translated!)
    $defaultChoices = @($manualChoices | Where-Object { $_.Code -match '^(en|hi)(-|$)' })
    if ($defaultChoices.Count -eq 0 -and $manualChoices.Count -gt 0) {
        $defaultChoices = @($manualChoices | Select-Object -First 1)
    }
    foreach ($choice in $defaultChoices) { $choice.IsChecked = $true }
}

function Populate-Options {
    param([object]$Info)
    $script:Metadata = $Info
    $script:VideoQualityBox.Items.Clear()
    [void]$script:VideoQualityBox.Items.Add([pscustomobject]@{ Label = 'No video (Audio only)'; IsNoVideo = $true; FormatId = ''; Height = 0; Tag = 'No video'; Width = 0; HasAudio = $false })
    Add-VideoOptions $Info
    $script:AudioItems.Clear()
    Add-AudioOptions $Info
    $script:SubtitleItems.Clear()
    Add-SubtitleOptions $Info
    Update-EmptyHints
    if ($script:SourceTrack -and -not [string]::IsNullOrWhiteSpace($script:MatchedYouTubeTitle)) {
        $script:VideoQualityBox.SelectedIndex = 0
        $script:AudioNoAudioCheck.IsChecked = $false
    }
    $title = [string]$Info.title
    $script:TitleBox.Text = $title
    $script:TrimDuration = if ($Info.duration -and [double]$Info.duration -gt 0) { [double]$Info.duration } else { 0.0 }
    if ($script:TrimVideoTitle) { $script:TrimVideoTitle.Text = $title }
    if ($script:TrimDuration -gt 0 -and $script:TrimSeekSlider) {
        $script:TrimSeekSlider.Maximum = $script:TrimDuration
        $script:TrimRangeStartSlider.Maximum = $script:TrimDuration
        $script:TrimRangeEndSlider.Maximum = $script:TrimDuration
        $script:TrimTotalTimeText.Text = Format-ShortTime $script:TrimDuration
    }
    $channelName = [string]$Info.channel
    if ([string]::IsNullOrWhiteSpace($channelName)) { $channelName = [string]$Info.uploader }
    $script:ChannelUrl = [string]$Info.channel_url
    if ([string]::IsNullOrWhiteSpace($script:ChannelUrl)) { $script:ChannelUrl = [string]$Info.uploader_url }
    $script:ChannelProfileButton.IsEnabled = -not [string]::IsNullOrWhiteSpace($script:ChannelUrl)
    $script:ChannelProfileText.Text = if (-not [string]::IsNullOrWhiteSpace($channelName)) { $channelName } else { 'Open channel' }
    $script:DownloadProfileImageCheck.IsEnabled = -not [string]::IsNullOrWhiteSpace($script:ChannelUrl)
    $script:ThumbnailUrl = [string]$Info.thumbnail
    if ([string]::IsNullOrWhiteSpace($script:ThumbnailUrl) -and $Info.thumbnails) {
        $bestThumbnail = @($Info.thumbnails | Sort-Object { [int]$_.width } -Descending | Select-Object -First 1)
        if ($bestThumbnail.Count -gt 0) { $script:ThumbnailUrl = [string]$bestThumbnail[0].url }
    }
    $script:DownloadThumbnailCheck.IsEnabled = -not [string]::IsNullOrWhiteSpace($script:ThumbnailUrl)
    $statusChannel = if (-not [string]::IsNullOrWhiteSpace($channelName)) { '  •  ' + $channelName } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($script:MatchedYouTubeTitle) -and $script:SourceTrack) {
        $sourceDescription = [string]$script:SourceTrack.Title
        if (-not [string]::IsNullOrWhiteSpace([string]$script:SourceTrack.Artist)) { $sourceDescription += ' - ' + [string]$script:SourceTrack.Artist }
        $script:ReadyStatus = 'Matched: ' + $title + $statusChannel + '  •  Ready to download'
    } else {
        $script:ReadyStatus = 'Ready: ' + $title + $statusChannel
    }
    Set-Status $script:ReadyStatus
    Write-Log ('Loaded ' + $script:VideoQualityBox.Items.Count + ' video choices, ' + $script:AudioItems.Count + ' audio track(s), and ' + $script:SubtitleItems.Count + ' subtitle option(s).')
}

function Handle-DownloadLine {
    param([string]$Line)
    $line = $Line.TrimEnd([char]13)
    if ([string]::IsNullOrWhiteSpace($line)) { return }
    if ($line -match '\[download\]\s+(?<pct>\d{1,3}(?:\.\d+)?)%') {
        $percent = [math]::Min(100.0, [math]::Max(0.0, [double]$Matches.pct))
        $jobCount = [math]::Max(1, $script:Jobs.Count)
        $overall = [int][math]::Round((($script:JobIndex - 1 + ($percent / 100.0)) / $jobCount) * 100.0)
        $script:ProgressBar.Value = [math]::Min(100, [math]::Max(0, $overall))
        Set-Status ('Downloading ({0}/{1}): {2:N1}%  •  {3}' -f $script:JobIndex, $jobCount, $percent, $script:CurrentJob.Label)
        if ($script:ActiveHistoryItem) {
            $script:ActiveHistoryItem.ProgressText = ('{0:N0}%' -f $overall)
        }
        return
    }
    Write-Log $line
}

function Remove-YtDlpOldFiles {
    try {
        foreach ($pattern in @('yt-dlp*.old', 'ffmpeg*.old', 'ffprobe*.old')) {
            foreach ($oldFile in @(Get-ChildItem -LiteralPath $script:RootPath -File -Filter $pattern -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $oldFile.FullName -Force -ErrorAction SilentlyContinue
                Write-Diagnostic ('Removed old engine file: ' + $oldFile.Name)
            }
        }
    } catch {
        Write-Diagnostic ('Could not remove old engine file: ' + $_.Exception.Message)
    }
}

function Start-FfmpegVersionCheck {
    if (-not (Test-Path -LiteralPath $script:Ffmpeg -PathType Leaf)) {
        if ($script:FfmpegVersionText) { $script:FfmpegVersionText.Text = 'FFmpeg: missing' }
        $script:FfmpegInstalledVersion = ''
        return
    }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:Ffmpeg
        $psi.Arguments = '-version'
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        if ($p.WaitForExit(2000)) {
            $first = $p.StandardOutput.ReadLine()
            $p.Dispose()
            if ($first -match 'ffmpeg version\s+([0-9]+(?:\.[0-9]+)*)') {
                $script:FfmpegInstalledVersion = $Matches[1]
                if ($script:FfmpegVersionText) { $script:FfmpegVersionText.Text = 'FFmpeg & FFprobe: ' + $Matches[1] }
            } else {
                $script:FfmpegInstalledVersion = ''
                if ($script:FfmpegVersionText) { $script:FfmpegVersionText.Text = 'FFmpeg & FFprobe: installed' }
            }
        } else {
            try { $p.Kill() } catch { }
            $p.Dispose()
            if ($script:FfmpegVersionText -and $script:FfmpegVersionText.Text -like '*Checking*') {
                $script:FfmpegVersionText.Text = 'FFmpeg & FFprobe: installed'
            }
        }
    } catch {
        $script:FfmpegInstalledVersion = ''
        if ($script:FfmpegVersionText) { $script:FfmpegVersionText.Text = 'FFmpeg: unknown' }
    }
}

function Start-FfmpegUpdate {
    if ($script:CurrentProcess -or $script:MusicLinkTask) { return }
    $script:UpdateOutput.Clear()
    $script:Cancelled = $false
    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    if ($script:FfmpegUpdateStatus) {
        $script:FfmpegUpdateStatus.Text = 'Checking for updates...'
        $script:FfmpegUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
    }
    Set-Status 'Checking for FFmpeg updates...'
    Write-Log 'Checking for FFmpeg updates (gyan.dev release)...'

    $rootEsc = $script:RootPath.Replace("'", "''")
    $curVer = ([string]$script:FfmpegInstalledVersion).Replace("'", "''")
    $psCmd = @"
`$ErrorActionPreference = 'Stop'
`$ProgressPreference = 'SilentlyContinue'
`$root = '$rootEsc'
`$cur = '$curVer'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
`$wc = New-Object System.Net.WebClient
`$latest = (`$wc.DownloadString('https://www.gyan.dev/ffmpeg/builds/release-version')).Trim()
`$wc.Dispose()
Write-Output ("Latest FFmpeg release: " + `$latest + " (installed: " + `$cur + ")")
if (`$cur -and (`$latest -eq `$cur)) {
    Write-Output ("FFMPEG_UP_TO_DATE|" + `$latest)
    exit 0
}
`$zipPath = Join-Path `$env:TEMP ('tubemon-ffmpeg-' + [Guid]::NewGuid().ToString('N') + '.zip')
`$extDir  = Join-Path `$env:TEMP ('tubemon-ffmpeg-' + [Guid]::NewGuid().ToString('N'))

function Download-WithProgress([string]`$url, [string]`$dest) {
    `$curlExe = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'curl.exe'
    if (Test-Path -LiteralPath `$curlExe -PathType Leaf) {
        `$total = [long]0
        try {
            `$hPsi = New-Object System.Diagnostics.ProcessStartInfo
            `$hPsi.FileName = `$curlExe
            `$hPsi.Arguments = '-4 -sI -L --max-time 10 "' + `$url + '"'
            `$hPsi.UseShellExecute = `$false; `$hPsi.CreateNoWindow = `$true; `$hPsi.RedirectStandardOutput = `$true
            `$hp = [System.Diagnostics.Process]::Start(`$hPsi)
            `$hdr = `$hp.StandardOutput.ReadToEnd()
            `$hp.WaitForExit(); `$hp.Dispose()
            `$matchesLen = [regex]::Matches(`$hdr, '(?im)^content-length:\s*(\d+)')
            if (`$matchesLen.Count -gt 0) { `$total = [long]`$matchesLen[`$matchesLen.Count - 1].Groups[1].Value }
        } catch { }

        `$psi = New-Object System.Diagnostics.ProcessStartInfo
        `$psi.FileName = `$curlExe
        `$psi.Arguments = '-4 -L -sS --fail --connect-timeout 15 -o "' + `$dest + '" "' + `$url + '"'
        `$psi.UseShellExecute = `$false; `$psi.CreateNoWindow = `$true; `$psi.RedirectStandardError = `$true
        `$p = [System.Diagnostics.Process]::Start(`$psi)
        while (-not `$p.HasExited) {
            Start-Sleep -Milliseconds 400
            if (Test-Path -LiteralPath `$dest) {
                `$done = (Get-Item -LiteralPath `$dest).Length
                `$doneMb = [math]::Round(`$done / 1MB, 1)
                if (`$total -gt 0) {
                    `$totMb = [math]::Round(`$total / 1MB, 1)
                    `$pct = [math]::Min(99, [math]::Round((`$done * 100.0) / `$total, 0))
                    Write-Output ("FFMPEG_PROG|" + `$pct + "|" + `$doneMb + "|" + `$totMb)
                } else {
                    Write-Output ("FFMPEG_PROG|-1|" + `$doneMb + "|0")
                }
            }
        }
        `$errOut = `$p.StandardError.ReadToEnd()
        `$ec = [int]`$p.ExitCode
        `$p.Dispose()
        if (`$ec -ne 0) { throw ('curl failed (exit ' + `$ec + '): ' + `$errOut.Trim()) }
        if (`$total -gt 0) {
            `$totMb = [math]::Round(`$total / 1MB, 1)
            Write-Output ("FFMPEG_PROG|100|" + `$totMb + "|" + `$totMb)
        }
        return
    }
    `$req = [System.Net.HttpWebRequest]::Create(`$url)
    `$req.Timeout = 30000
    `$req.ReadWriteTimeout = 30000
    `$req.AllowAutoRedirect = `$true
    `$req.UserAgent = 'TubeMon/2.0'
    `$resp = `$req.GetResponse()
    try {
        `$total = `$resp.ContentLength
        `$inStream = `$resp.GetResponseStream()
        `$outStream = [System.IO.File]::Create(`$dest)
        try {
            `$buf = New-Object byte[] 65536
            `$done = [long]0
            `$lastEmit = [DateTime]::MinValue
            while ((`$read = `$inStream.Read(`$buf, 0, `$buf.Length)) -gt 0) {
                `$outStream.Write(`$buf, 0, `$read)
                `$done += `$read
                `$now = [DateTime]::UtcNow
                if ((`$now - `$lastEmit).TotalMilliseconds -ge 350) {
                    `$lastEmit = `$now
                    `$doneMb = [math]::Round(`$done / 1MB, 1)
                    if (`$total -gt 0) {
                        `$totMb = [math]::Round(`$total / 1MB, 1)
                        `$pct = [math]::Min(100, [math]::Round((`$done * 100.0) / `$total, 0))
                        Write-Output ("FFMPEG_PROG|" + `$pct + "|" + `$doneMb + "|" + `$totMb)
                    } else {
                        Write-Output ("FFMPEG_PROG|-1|" + `$doneMb + "|0")
                    }
                }
            }
            if (`$total -gt 0) {
                `$totMb = [math]::Round(`$total / 1MB, 1)
                Write-Output ("FFMPEG_PROG|100|" + `$totMb + "|" + `$totMb)
            }
        } finally {
            `$outStream.Close(); `$outStream.Dispose()
            `$inStream.Close(); `$inStream.Dispose()
        }
    } finally {
        `$resp.Close(); `$resp.Dispose()
    }
}

try {
    `$urls = @(
        ("https://github.com/GyanD/codexffmpeg/releases/download/" + `$latest + "/ffmpeg-" + `$latest + "-essentials_build.zip"),
        'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip'
    )
    `$downloaded = `$false
    foreach (`$u in `$urls) {
        try {
            Write-Output ("FFMPEG_PHASE|Connecting to mirror...")
            Write-Output ("Downloading from: " + `$u)
            Download-WithProgress `$u `$zipPath
            if ((Test-Path -LiteralPath `$zipPath) -and ((Get-Item -LiteralPath `$zipPath).Length -gt 10MB)) {
                `$downloaded = `$true
                break
            }
        } catch {
            Write-Output ("Mirror failed: " + `$_.Exception.Message)
            if (Test-Path -LiteralPath `$zipPath) { Remove-Item -LiteralPath `$zipPath -Force -ErrorAction SilentlyContinue }
        }
    }
    if (-not `$downloaded) { throw 'Could not download FFmpeg from any mirror.' }
    Write-Output 'FFMPEG_PHASE|Extracting FFmpeg & FFprobe...'
    Write-Output 'Extracting FFmpeg & FFprobe binaries...'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory(`$zipPath, `$extDir)
    `$newFf = Get-ChildItem -Path `$extDir -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1
    `$newFp = Get-ChildItem -Path `$extDir -Recurse -Filter 'ffprobe.exe' | Select-Object -First 1
    if (-not `$newFf) { throw 'ffmpeg.exe not found inside downloaded archive.' }
    Write-Output 'FFMPEG_PHASE|Installing & cleaning old files...'
    foreach (`$pair in @(@('ffmpeg.exe', `$newFf.FullName), @('ffprobe.exe', `$newFp.FullName))) {
        if (-not `$pair[1]) { continue }
        `$dst = Join-Path `$root `$pair[0]
        `$old = Join-Path `$root (`$pair[0] + '.old')
        if (Test-Path -LiteralPath `$old) { Remove-Item -LiteralPath `$old -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath `$dst) { Rename-Item -LiteralPath `$dst -NewName (`$pair[0] + '.old') -Force }
        Copy-Item -LiteralPath `$pair[1] -Destination `$dst -Force
        if (Test-Path -LiteralPath `$old) { Remove-Item -LiteralPath `$old -Force -ErrorAction SilentlyContinue }
    }
    Write-Output ("FFMPEG_UPDATED|" + `$latest)
} finally {
    if (Test-Path -LiteralPath `$zipPath) { Remove-Item -LiteralPath `$zipPath -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath `$extDir)  { Remove-Item -LiteralPath `$extDir -Recurse -Force -ErrorAction SilentlyContinue }
}
"@
    try {
        $psExe = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { $psExe = 'powershell.exe' }
        $tempScript = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-ffupd-' + [Guid]::NewGuid().ToString('N') + '.ps1')
        [System.IO.File]::WriteAllText($tempScript, $psCmd, (New-Object System.Text.UTF8Encoding($false)))
        Start-BackgroundProcess -Kind 'ffmpeg-update' -Executable $psExe -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tempScript)
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        if ($script:FfmpegUpdateStatus) { $script:FfmpegUpdateStatus.Text = 'Update could not start.' }
        Show-UiError $_ 'Could not start FFmpeg update'
    }
}

$script:AppVersion = '1.0.0'
$script:AppRepoReleasesApi = 'https://api.github.com/repos/hariharamajhi/TubeMon/releases/latest'
$script:AppRepoReleasesPage = 'https://github.com/hariharamajhi/TubeMon/releases'
$script:LatestAppReleaseUrl = ''

function Start-AppUpdateCheck {
    if ($script:CurrentProcess -or $script:MusicLinkTask) { return }
    $script:UpdateOutput.Clear()
    $script:Cancelled = $false
    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    if ($script:AppUpdateStatus) {
        $script:AppUpdateStatus.Text = 'Checking GitHub Releases...'
        $script:AppUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
    }
    Set-Status 'Checking for TubeMon updates...'
    Write-Log 'Checking GitHub Releases for latest TubeMon version...'

    $apiUrl = $script:AppRepoReleasesApi
    $curlExe = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'curl.exe'
    $psCmd = @"
`$ErrorActionPreference = 'Stop'
`$ProgressPreference = 'SilentlyContinue'
`$curl = '$($curlExe.Replace("'", "''"))'
`$url = '$($apiUrl.Replace("'", "''"))'
try {
    if (Test-Path -LiteralPath `$curl -PathType Leaf) {
        `$json = (& `$curl -4 -sS -L --max-time 12 -H 'User-Agent: TubeMon/1.0' -H 'Accept: application/vnd.github+json' `$url | Out-String)
    } else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        `$wc = New-Object System.Net.WebClient
        `$wc.Headers[[System.Net.HttpRequestHeader]::UserAgent] = 'TubeMon/1.0'
        `$json = `$wc.DownloadString(`$url)
        `$wc.Dispose()
    }
    if (`$json -match '"message"\s*:\s*"Not Found"') {
        Write-Output 'APP_NO_RELEASE'
        exit 0
    }
    `$obj = ConvertFrom-Json -InputObject `$json
    `$tag = ([string]`$obj.tag_name).Trim()
    `$html = ([string]`$obj.html_url).Trim()
    if (-not `$tag) { Write-Output 'APP_NO_RELEASE'; exit 0 }
    Write-Output ("APP_RELEASE|" + `$tag + "|" + `$html)
} catch {
    Write-Output ("APP_CHECK_ERR|" + `$_.Exception.Message)
    exit 1
}
"@
    try {
        $psExe = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { $psExe = 'powershell.exe' }
        $tempScript = Join-Path ([System.IO.Path]::GetTempPath()) ('tubemon-appchk-' + [Guid]::NewGuid().ToString('N') + '.ps1')
        [System.IO.File]::WriteAllText($tempScript, $psCmd, (New-Object System.Text.UTF8Encoding($false)))
        Start-BackgroundProcess -Kind 'app-update' -Executable $psExe -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tempScript)
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        if ($script:AppUpdateStatus) { $script:AppUpdateStatus.Text = 'Update check could not start.' }
        Show-UiError $_ 'Could not check TubeMon updates'
    }
}

function Start-YtDlpVersionCheck {
    if ($script:CurrentProcess -or $script:MusicLinkTask) { return }
    if (-not (Test-Path -LiteralPath $script:YtDlp -PathType Leaf)) {
        if ($script:YtDlpVersionText) { $script:YtDlpVersionText.Text = 'yt-dlp missing' }
        return
    }
    $script:UpdateOutput.Clear()
    try {
        Start-BackgroundProcess -Kind 'version' -Arguments @('--version')
    } catch {
        if ($script:YtDlpVersionText) { $script:YtDlpVersionText.Text = 'Version: unknown' }
        Write-Diagnostic ('Could not check yt-dlp version: ' + $_.Exception.Message)
    }
}

function Start-YtDlpUpdate {
    if ($script:CurrentProcess -or $script:MusicLinkTask) { return }
    if (-not (Test-Path -LiteralPath $script:YtDlp -PathType Leaf)) {
        Set-Status 'yt-dlp.exe was not found in the app folder.'
        if ($script:YtDlpUpdateStatus) { $script:YtDlpUpdateStatus.Text = 'yt-dlp.exe not found.' }
        return
    }
    $script:UpdateOutput.Clear()
    $script:Cancelled = $false
    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    if ($script:YtDlpUpdateStatus) {
        $script:YtDlpUpdateStatus.Text = 'Checking for updates...'
        $script:YtDlpUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
    }
    Set-Status 'Checking for yt-dlp updates...'
    Write-Log 'Checking for yt-dlp updates (yt-dlp -U)...'
    try {
        Start-BackgroundProcess -Kind 'update' -Arguments @('--update')
    } catch {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        if ($script:YtDlpUpdateStatus) { $script:YtDlpUpdateStatus.Text = 'Update could not start.' }
        Show-UiError $_ 'Could not start yt-dlp update'
    }
}

function Drain-ProcessOutput {
    if (-not $script:CurrentProcess) { return }
    foreach ($entry in $script:CurrentProcess.Drain()) {
        $line = [string]$entry.Text
        if ($script:CurrentKind -in @('metadata', 'music-search')) {
            if ($entry.Stream -eq 'out') { $script:MetadataOutput.Add($line) }
            elseif (-not [string]::IsNullOrWhiteSpace($line)) { Write-Log $line }
        } elseif ($script:CurrentKind -eq 'version') {
            if ($entry.Stream -eq 'out' -and -not [string]::IsNullOrWhiteSpace($line)) { $script:UpdateOutput.Add($line.Trim()) }
        } elseif ($script:CurrentKind -eq 'app-update') {
            if ($line -match '^(#< CLIXML|<Objs|</Objs)') { continue }
            $script:UpdateOutput.Add($line)
            if (-not [string]::IsNullOrWhiteSpace($line) -and $line -notmatch '^APP_') { Write-Log $line }
        } elseif ($script:CurrentKind -eq 'video-mux') {
            if ($line -match '^(#< CLIXML|<Objs|</Objs)') { continue }
            $script:UpdateOutput.Add($line)
            if (-not [string]::IsNullOrWhiteSpace($line) -and $line -notmatch '^MUX_DONE\|') { Write-Log $line }
        } elseif ($script:CurrentKind -eq 'video-sub-extract') {
            if ($line -match '^(#< CLIXML|<Objs|</Objs)') { continue }
            $script:UpdateOutput.Add($line)
            if (-not [string]::IsNullOrWhiteSpace($line) -and $line -notmatch '^SUB_DONE\|') { Write-Log $line }
        } elseif ($script:CurrentKind -eq 'ffmpeg-update') {
            if ($line -match '^(#< CLIXML|<Objs|</Objs)') { continue }
            if ($line -match '^FFMPEG_PROG\|(?<pct>-?\d+)\|(?<done>[\d\.]+)\|(?<tot>[\d\.]+)$') {
                $p = [int]$Matches.pct
                $d = $Matches.done
                $t = $Matches.tot
                if ($p -ge 0) {
                    Set-ProgressIndeterminate $false
                    $script:ProgressBar.Value = [math]::Min(100, [math]::Max(0, $p))
                    $msg = ('Downloading FFmpeg & FFprobe: {0}% ({1} / {2} MB)' -f $p, $d, $t)
                } else {
                    Set-ProgressIndeterminate $true
                    $msg = ('Downloading FFmpeg & FFprobe: {0} MB...' -f $d)
                }
                Set-Status $msg
                if ($script:FfmpegUpdateStatus) { $script:FfmpegUpdateStatus.Text = $msg }
                continue
            }
            if ($line -match '^FFMPEG_PHASE\|(?<msg>.+)$') {
                Set-ProgressIndeterminate $true
                Set-Status $Matches.msg
                if ($script:FfmpegUpdateStatus) { $script:FfmpegUpdateStatus.Text = $Matches.msg }
                continue
            }
            $script:UpdateOutput.Add($line)
            if (-not [string]::IsNullOrWhiteSpace($line)) { Write-Log $line }
        } elseif ($script:CurrentKind -eq 'update') {
            if (-not [string]::IsNullOrWhiteSpace($line)) {
                $script:UpdateOutput.Add($line.Trim())
                Write-Log $line
            }
        } elseif ($script:CurrentKind -eq 'trim-stream') {
            if ($line -match '\[download\]\s+(?<pct>\d{1,3}(?:\.\d+)?)%') {
                $pct = [math]::Min(100.0, [math]::Max(0.0, [double]$Matches.pct))
                $script:ProgressBar.Value = [int][math]::Round($pct)
                if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = ('Loading quick preview... {0:N0}%' -f $pct) }
                Set-Status ('Preparing Trim preview: {0:N0}%' -f $pct)
            } elseif (-not [string]::IsNullOrWhiteSpace($line)) { Write-Log $line }
        } elseif ($script:CurrentKind -eq 'preview') {
            if (-not [string]::IsNullOrWhiteSpace($line)) { Write-Log $line }
        } else {
            Handle-DownloadLine $line
        }
    }
}

function Complete-CurrentProcess {
    $process = $script:CurrentProcess
    $kind = $script:CurrentKind
    if (-not $process) { return }
    $exitCode = -1
    try {
        $process.WaitForExit()
        Drain-ProcessOutput
        $exitCode = [int]$process.ExitCode
    } catch {
        Write-Log ('Could not collect process result: ' + $_.Exception.Message)
        Write-Diagnostic ('Could not collect ' + $kind + ' process result: ' + $_.ToString())
    } finally {
        $process.Dispose()
        $script:CurrentProcess = $null
        $script:CurrentKind = ''
    }
    Write-Diagnostic ('Finished ' + $kind + ' process. Exit code=' + $exitCode)
    if ($script:Cancelled) {
        $script:Cancelled = $false
        $script:Jobs = @()
        $script:JobIndex = 0
        if ($kind -eq 'preview') { Remove-ThumbnailPreviewFiles }
        if ($kind -eq 'trim-stream') { Remove-TrimPreviewFile }
        Remove-MergeTempFiles
        Remove-PartialDownloadFiles
        Set-ProgressIndeterminate $false
        $script:ProgressBar.Value = 0
        Set-UiBusy $false
        Set-Status 'Cancelled — partial files removed.'
        Write-Log 'Operation cancelled by user.'
        return
    }
    if ($kind -eq 'metadata') {
        $metadataLoaded = $false
        try {
            if ($exitCode -ne 0) {
                $script:TitleBox.Text = 'Title unavailable'
                Set-Status ('Could not load formats (yt-dlp exit code ' + $exitCode + '). Open Log for details.')
                Write-Log ('Metadata request failed with exit code ' + $exitCode + '.')
                if ($script:MetadataOutput.Count -eq 0) { Write-Log 'yt-dlp returned no video data. Check the error details above and confirm yt-dlp is up to date.' }
                return
            }
            $rawMetadata = [string]::Join([Environment]::NewLine, $script:MetadataOutput.ToArray())
            $jsonStart = $rawMetadata.IndexOf('{')
            if ($jsonStart -lt 0) { throw 'yt-dlp did not return video information.' }
            $info = ConvertFrom-Json -InputObject $rawMetadata.Substring($jsonStart)
            Populate-Options $info
            $metadataLoaded = $true
        } catch {
            $script:TitleBox.Text = 'Title unavailable'
            Show-UiError $_ 'Could not read format details'
        } finally {
            Set-ProgressIndeterminate $false
            Set-UiBusy $false
        }
        if ($metadataLoaded -and -not [string]::IsNullOrWhiteSpace($script:ThumbnailUrl) -and $script:ThumbnailLoadedForUrl -ne $script:Url) { Start-ThumbnailPreview }
        return
    }
    if ($kind -eq 'trim-stream') {
        Set-ProgressIndeterminate $false
        $script:ProgressBar.Value = 0
        $previewFile = @()
        if (-not [string]::IsNullOrWhiteSpace($script:TrimPreviewDirectory) -and (Test-Path -LiteralPath $script:TrimPreviewDirectory -PathType Container)) {
            $previewFile = @(Get-ChildItem -LiteralPath $script:TrimPreviewDirectory -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.mp4', '.m4a', '.mkv', '.webm', '.mov') } | Sort-Object Length -Descending | Select-Object -First 1)
        }
        if ($exitCode -eq 0 -and $previewFile.Count -gt 0) {
            $localPath = [string]$previewFile[0].FullName
            $script:TrimPreviewFilePath = $localPath
            $script:TrimStreamUrl = $localPath
            $script:TrimStreamForUrl = $script:Url
            $script:TrimStreamFailedForUrl = ''
            $isAudioOnly = ($previewFile[0].Extension -eq '.m4a')
            Write-Diagnostic ('Local trim preview ready: ' + $localPath + ' (' + $previewFile[0].Length + ' bytes)')
            try {
                $script:TrimPlayer.Source = New-Object System.Uri($localPath)
                $script:TrimPlayer.Play()
                $script:TrimIsPlaying = $true
                if ($script:TrimPlayPauseIcon) { $script:TrimPlayPauseIcon.Text = [char]0xE769 }
                if ($isAudioOnly) {
                    if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
                    if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Playing audio preview (ready to trim)' }
                } else {
                    if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Collapsed' }
                }
                Set-Status 'Preview ready! Play or slide the timeline and click + Add Trim.'
            } catch {
                Write-Diagnostic ('Local trim preview failed to open: ' + $_.ToString())
                if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
                if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Preview codec unavailable — you can still trim using the timeline.' }
            }
        } else {
            Remove-TrimPreviewFile
            $script:TrimStreamFailedForUrl = $script:Url
            if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
            if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Preview unavailable — you can still trim using the timeline sliders.' }
            Set-Status 'Preview unavailable. You can still set trim times using the timeline.'
            Write-Log ('Could not download trim preview (exit code ' + $exitCode + ').')
        }
        return
    }
    if ($kind -eq 'music-search') {
        Complete-MusicSearch -ExitCode $exitCode
        return
    }
    if ($kind -eq 'local-trim-preview') {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        if ($exitCode -eq 0 -and $script:TrimPreviewFile -and (Test-Path -LiteralPath $script:TrimPreviewFile -PathType Leaf)) {
            try {
                $script:TrimPlayer.Close()
                $script:TrimPlayer.Source = New-Object System.Uri($script:TrimPreviewFile)
                $script:TrimPlayer.Play()
                $script:TrimIsPlaying = $true
                if ($script:TrimPlayPauseIcon) { $script:TrimPlayPauseIcon.Text = [char]0xE769 }
                if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Collapsed' }
                Set-Status 'Smooth video preview ready!'
            } catch {
                if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Could not load preview.' }
            }
        } else {
            if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Preview convert failed — you can still trim with sliders.' }
            Set-Status 'Could not convert preview.'
        }
        return
    }
    if ($kind -eq 'app-update') {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        $outText = [string]::Join([Environment]::NewLine, $script:UpdateOutput.ToArray())
        if ($outText -match 'APP_RELEASE\|(?<tag>[^|\r\n]+)\|(?<url>[^\r\n]*)') {
            $rawTag = $Matches.tag.Trim()
            $cleanTag = $rawTag.TrimStart('v', 'V')
            $relUrl = if ($Matches.url.Trim()) { $Matches.url.Trim() } else { $script:AppRepoReleasesPage }
            $isNewer = $false
            try {
                $vRemote = [version]($cleanTag -replace '[^0-9\.]', '')
                $vLocal  = [version]$script:AppVersion
                $isNewer = ($vRemote -gt $vLocal)
            } catch {
                $isNewer = ($cleanTag -ne $script:AppVersion)
            }
            if ($isNewer) {
                $script:LatestAppReleaseUrl = $relUrl
                if ($script:OpenAppReleaseButton) { $script:OpenAppReleaseButton.Visibility = 'Visible' }
                if ($script:AppUpdateStatus) {
                    $script:AppUpdateStatus.Text = ('New update available: v' + $cleanTag + '!')
                    $script:AppUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                }
                Set-Status ('TubeMon v' + $cleanTag + ' is available! Click Get Update in Settings.')
                Write-Log ('New TubeMon release found: ' + $rawTag + ' (' + $relUrl + ')')
            } else {
                if ($script:OpenAppReleaseButton) { $script:OpenAppReleaseButton.Visibility = 'Collapsed' }
                if ($script:AppUpdateStatus) {
                    $script:AppUpdateStatus.Text = ('Up to date! (v' + $script:AppVersion + ')')
                    $script:AppUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                }
                Set-Status ('TubeMon v' + $script:AppVersion + ' is up to date!')
            }
        } elseif ($outText -match 'APP_NO_RELEASE') {
            if ($script:OpenAppReleaseButton) { $script:OpenAppReleaseButton.Visibility = 'Collapsed' }
            if ($script:AppUpdateStatus) {
                $script:AppUpdateStatus.Text = ('You are on v' + $script:AppVersion + ' (no releases published yet).')
                $script:AppUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
            }
            Set-Status ('TubeMon v' + $script:AppVersion + ' — no newer GitHub release found.')
        } else {
            if ($script:AppUpdateStatus) {
                $script:AppUpdateStatus.Text = 'Could not check GitHub updates (check internet).'
                $script:AppUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'DangerBrush')
            }
            Set-Status 'Could not check for TubeMon updates.'
        }
        return
    }
    if ($kind -eq 'video-mux') {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        $outText = [string]::Join([Environment]::NewLine, $script:UpdateOutput.ToArray())
        $statusCtrl = if ($script:VsMuxMode -eq 'subs') { $script:VsAddSubStatusText } else { $script:VsAddAudioStatusText }
        if ($outText -match 'MUX_DONE\|1\|(?<sz>\d+)\|(?<name>[^\r\n]+)') {
            $mb = [math]::Round([double]$Matches.sz / 1MB, 1)
            $msg = ('Saved: ' + $Matches.name + ' (' + $mb + ' MB) in Muxed\Videos')
            if ($statusCtrl) {
                $statusCtrl.Text = $msg
                $statusCtrl.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
            }
            $script:ProgressBar.Value = 100
            Set-Status $msg
        } else {
            $msg = 'Mux failed (see Log for ffmpeg details).'
            if ($statusCtrl) {
                $statusCtrl.Text = $msg
                $statusCtrl.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'DangerBrush')
            }
            $script:ProgressBar.Value = 0
            Set-Status $msg
        }
        return
    }
    if ($kind -eq 'video-sub-extract') {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        $outText = [string]::Join([Environment]::NewLine, $script:UpdateOutput.ToArray())
        $okCount = 0; $failCount = 0
        if ($outText -match 'SUB_DONE\|(?<ok>\d+)\|(?<fail>\d+)') {
            $okCount = [int]$Matches.ok
            $failCount = [int]$Matches.fail
        }
        if ($okCount -gt 0 -and $failCount -eq 0) {
            $script:ProgressBar.Value = 100
            $savedDir = Get-FeatureOutputFolder 'Subtitles'
            $msg = ('Saved ' + $okCount + ' subtitle(s) in: ' + $savedDir)
            if ($script:VsSubStatusText) {
                $script:VsSubStatusText.Text = $msg
                $script:VsSubStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
            }
            Set-Status $msg
        } elseif ($okCount -gt 0 -and $failCount -gt 0) {
            $script:ProgressBar.Value = 100
            $msg = ('Extracted ' + $okCount + ', failed ' + $failCount + '. See Log.')
            if ($script:VsSubStatusText) {
                $script:VsSubStatusText.Text = $msg
                $script:VsSubStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
            }
            Set-Status $msg
        } else {
            $script:ProgressBar.Value = 0
            $msg = 'No subtitles saved (check Log for ffmpeg details).'
            if ($script:VsSubStatusText) {
                $script:VsSubStatusText.Text = $msg
                $script:VsSubStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'DangerBrush')
            }
            Set-Status $msg
        }
        return
    }
    if ($kind -eq 'ffmpeg-update') {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Remove-YtDlpOldFiles
        $outText = [string]::Join([Environment]::NewLine, $script:UpdateOutput.ToArray())
        if ($exitCode -eq 0) {
            if ($outText -match 'FFMPEG_UP_TO_DATE\|([^\r\n]+)') {
                $ver = $Matches[1].Trim()
                $script:FfmpegInstalledVersion = $ver
                if ($script:FfmpegVersionText) { $script:FfmpegVersionText.Text = 'FFmpeg & FFprobe: ' + $ver }
                if ($script:FfmpegUpdateStatus) {
                    $script:FfmpegUpdateStatus.Text = 'Already up to date!'
                    $script:FfmpegUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                }
                Set-Status ('FFmpeg & FFprobe ' + $ver + ' is already up to date.')
            } elseif ($outText -match 'FFMPEG_UPDATED\|([^\r\n]+)') {
                $ver = $Matches[1].Trim()
                $script:FfmpegInstalledVersion = $ver
                if ($script:FfmpegVersionText) { $script:FfmpegVersionText.Text = 'FFmpeg & FFprobe: ' + $ver }
                if ($script:FfmpegUpdateStatus) {
                    $script:FfmpegUpdateStatus.Text = 'Updated successfully!'
                    $script:FfmpegUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                }
                Set-Status ('FFmpeg & FFprobe updated to ' + $ver + '!')
            } else {
                if ($script:FfmpegUpdateStatus) {
                    $script:FfmpegUpdateStatus.Text = 'Update finished. See Log.'
                    $script:FfmpegUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                }
                Set-Status 'FFmpeg update finished.'
            }
        } else {
            if ($script:FfmpegUpdateStatus) {
                $script:FfmpegUpdateStatus.Text = 'Update failed. Check Log.'
                $script:FfmpegUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'DangerBrush')
            }
            Set-Status ('FFmpeg update failed (exit code ' + $exitCode + '). Open Log for details.')
            Write-Log ('FFmpeg update failed with exit code ' + $exitCode + '.')
        }
        return
    }
    if ($kind -eq 'video-audio-convert') {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        if ($exitCode -eq 0 -and $script:VsOutputPath -and (Test-Path -LiteralPath $script:VsOutputPath -PathType Leaf)) {
            $newMb = (Get-Item -LiteralPath $script:VsOutputPath).Length / 1MB
            $msg = ('Done! {0:N1} MB -> {1:N1} MB ({2})' -f $script:VsOrigMb, $newMb, [System.IO.Path]::GetFileName($script:VsOutputPath))
            if ($script:VsAudioStatusText) {
                $script:VsAudioStatusText.Text = $msg
                $script:VsAudioStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
            }
            $script:ProgressBar.Value = 100
            Set-Status $msg
            Write-Log ('Video Studio audio extract complete: ' + $msg)
        } else {
            if ($script:VsAudioStatusText) {
                $script:VsAudioStatusText.Text = ('Audio convert failed (exit ' + $exitCode + '). See Log.')
                $script:VsAudioStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'DangerBrush')
            }
            Set-Status ('Audio convert failed (exit ' + $exitCode + ').')
            Write-Log ('Audio convert failed with exit code ' + $exitCode + '.')
        }
        return
    }
    if ($kind -eq 'video-convert') {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        if ($exitCode -eq 0 -and $script:VsOutputPath -and (Test-Path -LiteralPath $script:VsOutputPath -PathType Leaf)) {
            $newMb = (Get-Item -LiteralPath $script:VsOutputPath).Length / 1MB
            $msg = ('Done! {0:N1} MB -> {1:N1} MB ({2})' -f $script:VsOrigMb, $newMb, [System.IO.Path]::GetFileName($script:VsOutputPath))
            if ($script:VsStatusText) {
                $script:VsStatusText.Text = $msg
                $script:VsStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
            }
            $script:ProgressBar.Value = 100
            Set-Status $msg
            Write-Log ('Video Studio complete: ' + $msg)
        } else {
            if ($script:VsStatusText) {
                $script:VsStatusText.Text = ('Convert failed (exit ' + $exitCode + '). See Log.')
                $script:VsStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'DangerBrush')
            }
            Set-Status ('Video convert failed (exit ' + $exitCode + ').')
            Write-Log ('Video convert failed with exit code ' + $exitCode + '.')
        }
        return
    }
    if ($kind -eq 'version') {
        $ver = ($script:UpdateOutput.ToArray() -join '').Trim()
        if ($exitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($ver)) {
            $script:YtDlpVersion = $ver
            if ($script:YtDlpVersionText) { $script:YtDlpVersionText.Text = 'Version: ' + $ver }
        } elseif ($script:YtDlpVersionText) {
            $script:YtDlpVersionText.Text = 'Version: unknown'
        }
        return
    }
    if ($kind -eq 'update') {
        $updateText = ($script:UpdateOutput.ToArray() -join [Environment]::NewLine)
        Remove-YtDlpOldFiles
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        if ($exitCode -eq 0) {
            if ($updateText -match '(?i)is up to date') {
                if ($script:YtDlpUpdateStatus) {
                    $script:YtDlpUpdateStatus.Text = 'Already up to date!'
                    $script:YtDlpUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                }
                Set-Status 'yt-dlp is already up to date.'
            } elseif ($updateText -match '(?i)Updated yt-dlp to\s+([^\r\n]+)') {
                $newVer = $Matches[1].Trim()
                if ($script:YtDlpUpdateStatus) {
                    $script:YtDlpUpdateStatus.Text = 'Updated successfully!'
                    $script:YtDlpUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                }
                if ($script:YtDlpVersionText) { $script:YtDlpVersionText.Text = 'Updated: ' + $newVer }
                Set-Status ('yt-dlp updated to ' + $newVer + '!')
            } else {
                if ($script:YtDlpUpdateStatus) {
                    $script:YtDlpUpdateStatus.Text = 'Update finished. See Log.'
                    $script:YtDlpUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
                }
                Set-Status 'yt-dlp update check finished.'
            }
            Start-YtDlpVersionCheck
Start-FfmpegVersionCheck
Update-OutputControls
Update-LyricsControls
try {
    $appIconPng = Join-Path $PSScriptRoot 'tubemon-icon.png'
    if (Test-Path -LiteralPath $appIconPng -PathType Leaf) {
        $iconBytes = [System.IO.File]::ReadAllBytes($appIconPng)
        $iconMs = New-Object System.IO.MemoryStream(,$iconBytes)
        $iconBmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $iconBmp.BeginInit()
        $iconBmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $iconBmp.StreamSource = $iconMs
        $iconBmp.EndInit()
        $iconBmp.Freeze()
        $iconMs.Dispose()
        $script:Window.Icon = $iconBmp
        $imgEl = $script:Window.FindName('AppLogoImage')
        $fbEl = $script:Window.FindName('AppLogoFallback')
        if ($imgEl) { $imgEl.Source = $iconBmp }
        if ($fbEl) { $fbEl.Visibility = 'Collapsed' }
    }
} catch { Write-Diagnostic ('Could not load custom TubeMon logo: ' + $_.Exception.Message) }
if (-not (Test-Path -LiteralPath $script:YtDlp -PathType Leaf) -or -not (Test-Path -LiteralPath $script:Ffmpeg -PathType Leaf)) {
    Set-Status 'Missing yt-dlp.exe or ffmpeg.exe — open Settings -> Check & Update to download.'
}
        } else {
            if ($script:YtDlpUpdateStatus) {
                $script:YtDlpUpdateStatus.Text = 'Update failed. Check Log.'
                $script:YtDlpUpdateStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'DangerBrush')
            }
            Set-Status ('yt-dlp update failed (exit code ' + $exitCode + '). Open Log for details.')
            Write-Log ('yt-dlp update failed with exit code ' + $exitCode + '.')
        }
        return
    }
    if ($kind -eq 'preview') {
        $previewLoaded = $false
        try {
            if ($exitCode -ne 0) { throw ('yt-dlp returned exit code ' + $exitCode + '.') }
            $imageFile = @(Get-ChildItem -LiteralPath $script:ThumbnailPreviewDirectory -File -ErrorAction Stop | Where-Object { $_.Extension -in @('.jpg', '.jpeg') } | Select-Object -First 1)
            if ($imageFile.Count -eq 0) { throw 'yt-dlp did not create a JPG thumbnail.' }
            $bytes = [System.IO.File]::ReadAllBytes($imageFile[0].FullName)
            $ms = New-Object System.IO.MemoryStream(,$bytes)
            $bitmap = New-Object System.Windows.Media.Imaging.BitmapImage
            $bitmap.BeginInit()
            $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bitmap.StreamSource = $ms
            $bitmap.EndInit()
            $bitmap.Freeze()
            $ms.Dispose()
            $script:ThumbnailPreviewImage.Source = $bitmap
            if ($script:TrimBackdropThumb) { $script:TrimBackdropThumb.Source = $bitmap }
            $script:ThumbnailPlaceholder.Visibility = 'Collapsed'
            $previewLoaded = $true
        } catch {
            Write-Log ('Thumbnail preview unavailable: ' + $_.Exception.Message)
            Write-Diagnostic ('Thumbnail preview unavailable: ' + $_.ToString())
        } finally {
            Remove-ThumbnailPreviewFiles
            Set-ProgressIndeterminate $false
            Set-UiBusy $false
        }
        if ($previewLoaded) { Set-Status $script:ReadyStatus }
        else { Set-Status ($script:ReadyStatus + ' (preview unavailable)') }
        return
    }
    if ($kind -eq 'quickasset') {
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        $label = if ([string]::IsNullOrWhiteSpace($script:QuickAssetLabel)) { 'file' } else { $script:QuickAssetLabel }
        if ($exitCode -eq 0) {
            $script:ProgressBar.Value = 100
            Set-Status ('Saved ' + $label + ' to your output folder!')
            Write-Log ('Quick download finished: ' + $label)
        } else {
            $script:ProgressBar.Value = 0
            Set-Status ('Could not save ' + $label + ' (exit code ' + $exitCode + '). Open Log for details.')
            Write-Log ('Quick download failed (' + $label + '), exit code ' + $exitCode + '.')
        }
        return
    }
    if ($exitCode -ne 0) {
        if ($script:ActiveHistoryItem) {
            $script:ActiveHistoryItem.Status = 'Failed'
            $script:ActiveHistoryItem.CanRetry = $true
            $script:ActiveHistoryItem.ActionLabel = 'Retry'
            $script:RetryState = [pscustomobject]@{
                Jobs = $script:Jobs
                JobIndex = $script:JobIndex
                Folder = $script:ActiveDownloadFolder
                Url = $script:Url
                HistoryItem = $script:ActiveHistoryItem
            }
            Save-DownloadHistory
            Refresh-HistoryView
        }
        $script:Jobs = @()
        $script:JobIndex = 0
        $script:CurrentJob = $null
        Remove-MergeTempFiles
        Remove-PartialDownloadFiles -IncludeLeftovers
        Set-ProgressIndeterminate $false
        $script:ProgressBar.Value = 0
        Set-UiBusy $false
        Update-DockActionButtons
        Set-Status ('Download failed (exit code ' + $exitCode + ') — leftover files cleaned.')
        Write-Log ('Operation failed with exit code ' + $exitCode + '. Leftover temp files removed.')
        return
    }
    if ($script:JobIndex -lt $script:Jobs.Count) {
        $script:JobIndex++
        Start-CurrentDownloadJob
        return
    }
    Remove-MergeTempFiles
    Apply-TargetVideoBitrate
    Embed-SavedLyricsIntoAudio
    # When Embed subtitles is ON, delete any stray .vtt/.srt/.ass sidecar files left in the output folder
    if ($script:EmbedSubsCheck -and [bool]$script:EmbedSubsCheck.IsChecked -and -not [string]::IsNullOrWhiteSpace($script:ActiveDownloadFolder) -and (Test-Path -LiteralPath $script:ActiveDownloadFolder -PathType Container)) {
        try {
            $subCutoff = if ($script:DownloadStartTime -gt [DateTime]::MinValue) { $script:DownloadStartTime.AddSeconds(-3) } else { (Get-Date).AddMinutes(-10) }
            foreach ($sf in @(Get-ChildItem -LiteralPath $script:ActiveDownloadFolder -File -ErrorAction SilentlyContinue | Where-Object {
                $_.LastWriteTime -ge $subCutoff -and $_.Name -match '\.(vtt|srt|ass|ttml)$'
            })) {
                Remove-Item -LiteralPath $sf.FullName -Force -ErrorAction SilentlyContinue
                Write-Diagnostic ('Removed stray embedded subtitle sidecar: ' + $sf.Name)
            }
        } catch { }
    }
    if ($script:ActiveHistoryItem) {
        $script:ActiveHistoryItem.Status = 'Completed'
        $script:ActiveHistoryItem.ProgressText = '100%'
        $script:ActiveHistoryItem.CanRetry = $false
        $script:ActiveHistoryItem.ActionLabel = 'Done'
        $script:ActiveHistoryItem = $null
        Save-DownloadHistory
        Refresh-HistoryView
    }
    $script:PausedState = $null
    $script:RetryState = $null
    Set-ProgressIndeterminate $false
    $script:ProgressBar.Value = 100
    Set-UiBusy $false
    Update-DockActionButtons
    Set-Status 'Download complete! Saved to your output folder.'
    Write-Log 'All selected downloads finished.'
    $script:Jobs = @()
    $script:JobIndex = 0
    $script:CurrentJob = $null
}

function Start-CurrentDownloadJob {
    if ($script:JobIndex -lt 1 -or $script:JobIndex -gt $script:Jobs.Count) { return }
    $script:CurrentJob = $script:Jobs[$script:JobIndex - 1]
    $jobKind = if ($script:CurrentJob.Kind) { [string]$script:CurrentJob.Kind } else { 'download' }
    $jobExe = if ($script:CurrentJob.Executable) { [string]$script:CurrentJob.Executable } else { $script:YtDlp }
    if ($jobKind -eq 'ffmpeg-merge') {
        Set-ProgressIndeterminate $true
        Set-Status ('Merging {0} clip(s) into final file...' -f $script:TrimClips.Count)
    } else {
        Set-ProgressIndeterminate $false
        Set-Status ('Starting ({0}/{1}): {2}' -f $script:JobIndex, $script:Jobs.Count, $script:CurrentJob.Label)
    }
    Write-Log ('Starting: ' + $script:CurrentJob.Label)
    try {
        if ($script:CurrentJob.PrepareConcatList) {
            $listPath = [string]$script:CurrentJob.ConcatListPath
            $lines = New-Object System.Collections.Generic.List[string]
            foreach ($clipPath in @($script:CurrentJob.ClipPaths)) {
                $escaped = ([string]$clipPath).Replace("'", "'\''")
                $lines.Add("file '$escaped'")
            }
            [System.IO.File]::WriteAllLines($listPath, $lines.ToArray(), (New-Object System.Text.UTF8Encoding($false)))
        }
        Start-BackgroundProcess -Kind $jobKind -Arguments $script:CurrentJob.Arguments -Executable $jobExe
    } catch {
        Remove-MergeTempFiles
        Set-ProgressIndeterminate $false
        Show-UiError $_ 'Could not start download'
        $script:Jobs = @()
        $script:JobIndex = 0
        Set-UiBusy $false
    }
}

function Get-SelectedSubtitles {
    return @($script:SubtitleItems | Where-Object { $_.IsChecked })
}

function Convert-TrimTimeToSeconds {
    param([string]$Value, [string]$FieldName)
    $valueText = if ($null -eq $Value) { '' } else { $Value.Trim() }
    if ([string]::IsNullOrWhiteSpace($valueText)) { return $null }
    $parts = $valueText.Split(':')
    $culture = [Globalization.CultureInfo]::InvariantCulture
    if ($parts.Count -eq 1) {
        if ($valueText -notmatch '^\d+(?:\.\d+)?$') { throw ($FieldName + ' time must be seconds, MM:SS, or HH:MM:SS.') }
        return [double]::Parse($valueText, $culture)
    }
    if ($parts.Count -eq 2) {
        if ($parts[0] -notmatch '^\d+$' -or $parts[1] -notmatch '^\d{1,2}(?:\.\d+)?$') { throw ($FieldName + ' time must be seconds, MM:SS, or HH:MM:SS.') }
        $minutes = [double]::Parse($parts[0], $culture)
        $seconds = [double]::Parse($parts[1], $culture)
        if ($seconds -ge 60) { throw ($FieldName + ' seconds must be less than 60.') }
        return ($minutes * 60) + $seconds
    }
    if ($parts.Count -eq 3) {
        if ($parts[0] -notmatch '^\d+$' -or $parts[1] -notmatch '^\d{1,2}$' -or $parts[2] -notmatch '^\d{1,2}(?:\.\d+)?$') { throw ($FieldName + ' time must be seconds, MM:SS, or HH:MM:SS.') }
        $hours = [double]::Parse($parts[0], $culture)
        $minutes = [double]::Parse($parts[1], $culture)
        $seconds = [double]::Parse($parts[2], $culture)
        if ($minutes -ge 60) { throw ($FieldName + ' minutes must be less than 60 in HH:MM:SS format.') }
        if ($seconds -ge 60) { throw ($FieldName + ' seconds must be less than 60.') }
        return ($hours * 3600) + ($minutes * 60) + $seconds
    }
    throw ($FieldName + ' time must be seconds, MM:SS, or HH:MM:SS.')
}

function Format-TrimTime {
    param([double]$TotalSeconds)
    $hours = [long][math]::Floor($TotalSeconds / 3600)
    $minutes = [int][math]::Floor(($TotalSeconds - ($hours * 3600)) / 60)
    $seconds = $TotalSeconds - ($hours * 3600) - ($minutes * 60)
    $secondsText = $seconds.ToString('00.###', [Globalization.CultureInfo]::InvariantCulture)
    return ('{0}:{1:D2}:{2}' -f $hours, $minutes, $secondsText)
}

function Get-TrimSection {
    $startText = [string]$script:TrimStartBox.Text
    $endText = [string]$script:TrimEndBox.Text
    $start = Convert-TrimTimeToSeconds $startText 'Start'
    $end = Convert-TrimTimeToSeconds $endText 'End'
    if ($null -eq $start -and $null -eq $end) { return $null }
    if ($null -eq $start) { $start = 0.0 }
    if ($null -ne $end -and $end -le $start) { throw 'End time must be later than start time.' }
    $startFormatted = Format-TrimTime ([double]$start)
    $endFormatted = if ($null -eq $end) { 'inf' } else { Format-TrimTime ([double]$end) }
    return ('*{0}-{1}' -f $startFormatted, $endFormatted)
}

function Get-SafeOutputFileName {
    param([string]$RawTitle)
    $name = if ([string]::IsNullOrWhiteSpace($RawTitle)) { 'media' } else { $RawTitle }
    foreach ($c in [System.IO.Path]::GetInvalidFileNameChars()) { $name = $name.Replace($c, '_') }
    $name = $name.Trim(' ', '.')
    if ($name.Length -gt 120) { $name = $name.Substring(0, 120).Trim() }
    if ([string]::IsNullOrWhiteSpace($name)) { $name = 'media' }
    return $name
}

function Get-CustomOutputTitleBase {
    $edited = if ($script:TitleBox) { ([string]$script:TitleBox.Text).Trim() } else { '' }
    $ignored = @('Looking up track details...', 'Title unavailable', 'Track details unavailable', 'No match selected')
    if (-not [string]::IsNullOrWhiteSpace($edited) -and $edited -notin $ignored) {
        return (Get-SafeOutputFileName $edited)
    }
    if ($script:Metadata -and -not [string]::IsNullOrWhiteSpace([string]$script:Metadata.title)) {
        return (Get-SafeOutputFileName ([string]$script:Metadata.title))
    }
    return '%(title)s'
}

function Get-FeatureOutputFolder {
    param([string]$SubFolder = '')
    $base = if ($script:OutputFolderBox -and -not [string]::IsNullOrWhiteSpace($script:OutputFolderBox.Text)) {
        $script:OutputFolderBox.Text.Trim()
    } else {
        $script:RootPath
    }
    $target = if ([string]::IsNullOrWhiteSpace($SubFolder)) { $base } else { Join-Path $base $SubFolder }
    if (-not (Test-Path -LiteralPath $target -PathType Container)) {
        [void][System.IO.Directory]::CreateDirectory($target)
    }
    return $target
}

function Get-UniqueOutputStem {
    param([string]$Folder, [string]$BaseName, [string]$Extension = '')
    if ([string]::IsNullOrWhiteSpace($Folder) -or [string]::IsNullOrWhiteSpace($BaseName) -or $BaseName -like '*%(*)*') { return $BaseName }
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { return $BaseName }
    if (-not [string]::IsNullOrWhiteSpace($Extension)) {
        $ext = if ($Extension.StartsWith('.')) { $Extension } else { '.' + $Extension }
        if (-not (Test-Path -LiteralPath (Join-Path $Folder ($BaseName + $ext)) -PathType Leaf)) { return $BaseName }
        $n = 1
        while ($true) {
            $stem = ('{0} ({1})' -f $BaseName, $n)
            if (-not (Test-Path -LiteralPath (Join-Path $Folder ($stem + $ext)) -PathType Leaf)) { return $stem }
            $n++
        }
    }
    $existing = @(Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -ieq $BaseName })
    if ($existing.Count -eq 0) { return $BaseName }
    $n = 1
    while ($true) {
        $stem = ('{0} ({1})' -f $BaseName, $n)
        $exists = @(Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -ieq $stem })
        if ($exists.Count -eq 0) { return $stem }
        $n++
    }
}

function Build-DownloadJobs {
    param([object]$Video, [object[]]$AudioTracks, [object[]]$Subtitles, [string]$Folder)
    $jobs = New-Object System.Collections.Generic.List[object]
    $hasMediaJob = ($Video -and -not $Video.IsNoVideo) -or ($AudioTracks.Count -gt 0)
    $multiClipMerge = ($hasMediaJob -and $script:TrimClips.Count -gt 1)
    $singleTrimSection = if ($hasMediaJob -and $script:TrimClips.Count -eq 1) {
        $c = $script:TrimClips[0]
        ('*{0}-{1}' -f (Format-TrimTime $c.StartSeconds), (Format-TrimTime $c.EndSeconds))
    } elseif ($hasMediaJob -and $script:TrimClips.Count -eq 0) {
        Get-TrimSection
    } else { $null }

    # Add --continue --force-ipv4 + generous retries/timeout for reliable downloads!
    $outputTitleBase = Get-CustomOutputTitleBase
    $common = @('--no-playlist', '--continue', '--force-ipv4', '--socket-timeout', '25', '--retries', '5', '--fragment-retries', '5', '--newline', '--progress', '--no-warnings', '--windows-filenames', '--ffmpeg-location', $script:Ffmpeg) + $script:YtDlpJsRuntimeArgs
    if ($singleTrimSection) { $common += @('--download-sections', $singleTrimSection) }
    if ([bool]$script:DownloadThumbnailCheck.IsChecked) {
        $thumbnailArguments = @('--skip-download', '--write-thumbnail', '--no-playlist', '--no-warnings', '--windows-filenames', '--ffmpeg-location', $script:Ffmpeg)
        $thumbnailFormat = [string]$script:ThumbnailFormatBox.SelectedItem
        if ($thumbnailFormat -and $thumbnailFormat -ne 'Original') { $thumbnailArguments += @('--convert-thumbnails', $thumbnailFormat.ToLowerInvariant()) }
        $thumbDir = Get-FeatureOutputFolder 'Thumbnails'
        $thumbStem = Get-UniqueOutputStem -Folder $thumbDir -BaseName ($outputTitleBase + ' thumbnail') -Extension $(if ($thumbnailFormat -and $thumbnailFormat -ne 'Original') { $thumbnailFormat.ToLowerInvariant() } else { '' })
        $thumbnailArguments += @('-o', (Join-Path $thumbDir ($thumbStem + '.%(ext)s')), $script:Url)
        $jobs.Add([pscustomobject]@{ Label = 'Video thumbnail'; Arguments = [string[]]$thumbnailArguments })
    }
    if ([bool]$script:DownloadProfileImageCheck.IsChecked -and -not [string]::IsNullOrWhiteSpace($script:ChannelUrl)) {
        $avatarDir = Get-FeatureOutputFolder 'Avatars'
        $profileOutput = 'pl_thumbnail:' + (Join-Path $avatarDir ('%(channel,uploader|YouTube)s profile.%(ext)s'))
        $profileArguments = @('--skip-download', '--write-thumbnail', '--flat-playlist', '--playlist-end', '1', '--no-warnings', '--windows-filenames', '--ffmpeg-location', $script:Ffmpeg)
        $profileFormat = [string]$script:ProfileImageFormatBox.SelectedItem
        if ($profileFormat -and $profileFormat -ne 'Original') { $profileArguments += @('--convert-thumbnails', $profileFormat.ToLowerInvariant()) }
        $profileArguments += @('-o', 'thumbnail:', '-o', $profileOutput, $script:ChannelUrl)
        $jobs.Add([pscustomobject]@{ Label = 'YouTube channel profile picture'; Arguments = [string[]]$profileArguments })
    }

    # MULTI-CLIP MERGE MODE
    if ($multiClipMerge) {
        Remove-MergeTempFiles
        $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-merge-' + [Guid]::NewGuid().ToString('N'))
        [void][System.IO.Directory]::CreateDirectory($tempDir)
        $script:MergeTempDirectory = $tempDir
        $safeTitle = if ($outputTitleBase -eq '%(title)s') { 'video' } else { $outputTitleBase }

        if ($Video -and -not $Video.IsNoVideo) {
            $container = ([string]$script:ContainerBox.SelectedItem).ToLowerInvariant()
            $formatIds = @([string]$Video.FormatId)
            foreach ($track in $AudioTracks) { if ($track.FormatId) { $formatIds += [string]$track.FormatId } }
            $clipPaths = New-Object System.Collections.Generic.List[string]
            for ($i = 0; $i -lt $script:TrimClips.Count; $i++) {
                $clip = $script:TrimClips[$i]
                $section = ('*{0}-{1}' -f (Format-TrimTime $clip.StartSeconds), (Format-TrimTime $clip.EndSeconds))
                $clipBase = Join-Path $tempDir ('clip_{0:D3}' -f ($i + 1))
                $clipPaths.Add($clipBase + '.' + $container)
                $arguments = @($common + @('--download-sections', $section, '--force-keyframes-at-cuts', '-f', ($formatIds -join '+')))
                if ($AudioTracks.Count -gt 1) { $arguments += '--audio-multistreams' }
                $arguments += @('--merge-output-format', $container, '--remux-video', $container)
                $arguments += @('-o', ($clipBase + '.%(ext)s'), $script:Url)
                $jobs.Add([pscustomobject]@{ Label = ('Clip {0}/{1} ({2})' -f ($i + 1), $script:TrimClips.Count, $clip.RangeText); Arguments = [string[]]$arguments })
            }
            $concatList = Join-Path $tempDir 'concat.txt'
            $finalOut = Join-Path $Folder ('{0} [merged {1}].{2}' -f $safeTitle, $Video.Tag, $container)
            $mergeArgs = @('-y', '-f', 'concat', '-safe', '0', '-i', $concatList, '-c', 'copy', $finalOut)
            $jobs.Add([pscustomobject]@{
                Label = ('Merging {0} clips -> {1}' -f $script:TrimClips.Count, $container.ToUpperInvariant())
                Kind = 'ffmpeg-merge'
                Executable = $script:Ffmpeg
                Arguments = [string[]]$mergeArgs
                PrepareConcatList = $true
                ConcatListPath = $concatList
                ClipPaths = $clipPaths.ToArray()
            })
            return $jobs.ToArray()
        }

        # Audio-only multi-clip merge
        $audioFormat = ([string]$script:AudioFormatBox.SelectedItem).ToLowerInvariant()
        $audioQuality = [string]$script:AudioQualityBox.SelectedItem
        $targetExt = if ($audioFormat -eq 'original') { 'm4a' } elseif ($audioFormat -eq 'vorbis') { 'ogg' } else { $audioFormat }
        $primaryTrack = $AudioTracks[0]
        $clipPaths = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $script:TrimClips.Count; $i++) {
            $clip = $script:TrimClips[$i]
            $section = ('*{0}-{1}' -f (Format-TrimTime $clip.StartSeconds), (Format-TrimTime $clip.EndSeconds))
            $clipBase = Join-Path $tempDir ('clip_{0:D3}' -f ($i + 1))
            $clipPaths.Add($clipBase + '.' + $targetExt)
            $arguments = @($common + @('--download-sections', $section, '-f', [string]$primaryTrack.FormatId, '-x', '--audio-format', $targetExt))
            if ($audioFormat -ne 'original') {
                if ($audioQuality -eq 'Best available') { $arguments += @('--audio-quality', '0') }
                else { $arguments += @('--audio-quality', (($audioQuality -replace '\s+kbps$', '') + 'K')) }
            }
            $arguments += @('-o', ($clipBase + '.%(ext)s'), $script:Url)
            $jobs.Add([pscustomobject]@{ Label = ('Audio Clip {0}/{1} ({2})' -f ($i + 1), $script:TrimClips.Count, $clip.RangeText); Arguments = [string[]]$arguments })
        }
        $concatList = Join-Path $tempDir 'concat.txt'
        $finalOut = Join-Path $Folder ('{0} [merged Audio].{1}' -f $safeTitle, $targetExt)
        $mergeArgs = @('-y', '-f', 'concat', '-safe', '0', '-i', $concatList, '-c', 'copy', $finalOut)
        $jobs.Add([pscustomobject]@{
            Label = ('Merging {0} audio clips -> {1}' -f $script:TrimClips.Count, $targetExt.ToUpperInvariant())
            Kind = 'ffmpeg-merge'
            Executable = $script:Ffmpeg
            Arguments = [string[]]$mergeArgs
            PrepareConcatList = $true
            ConcatListPath = $concatList
            ClipPaths = $clipPaths.ToArray()
        })
        return $jobs.ToArray()
    }

    if ($Video -and -not $Video.IsNoVideo) {
        $formatIds = @([string]$Video.FormatId)
        foreach ($track in $AudioTracks) { if ($track.FormatId) { $formatIds += [string]$track.FormatId } }
        $exactSel = ($formatIds -join '+')
        $h = if ($Video.Height -and [int]$Video.Height -gt 0) { [int]$Video.Height } else { 0 }
        $formatExpr = if ($h -gt 0) {
            if ($AudioTracks.Count -gt 0) {
                $exactSel + '/bestvideo[height<=' + $h + ']+bestaudio/best[height<=' + $h + ']/best'
            } else {
                $exactSel + '/bestvideo[height<=' + $h + ']/best[height<=' + $h + ']/best'
            }
        } else {
            $exactSel + '/best'
        }
        $arguments = @($common)
        $arguments += @('-f', $formatExpr)
        if ($AudioTracks.Count -gt 1) { $arguments += '--audio-multistreams' }
        $container = ([string]$script:ContainerBox.SelectedItem).ToLowerInvariant()
        $arguments += @('--merge-output-format', $container, '--remux-video', $container)
        if ([bool]$script:EmbedThumbnailCheck.IsChecked) { $arguments += '--embed-thumbnail' }
        if ($Subtitles.Count -gt 0) {
            $manual = @($Subtitles | Where-Object { $_.Manual }).Count -gt 0
            $automatic = @($Subtitles | Where-Object { $_.Automatic }).Count -gt 0
            if ($manual) { $arguments += '--write-subs' }
            if ($automatic) { $arguments += '--write-auto-subs' }
            $arguments += @('--ignore-errors', '--sub-langs', (($Subtitles | ForEach-Object { [string]$_.Code } | Select-Object -Unique) -join ','), '--sub-format', 'best')
            if ([bool]$script:EmbedSubsCheck.IsChecked) {
                $arguments += @('--convert-subs', 'srt', '--embed-subs', '--compat-options', 'no-keep-subs')
            }
        }
        $videoDir = Get-FeatureOutputFolder 'Videos'
        $videoStem = Get-UniqueOutputStem -Folder $videoDir -BaseName ($outputTitleBase + ' [' + $Video.Tag + ']') -Extension $container
        $arguments += @('-o', (Join-Path $videoDir ($videoStem + '.%(ext)s')), $script:Url)
        $jobs.Add([pscustomobject]@{ Label = ('Video ' + $Video.Tag + ' / ' + $container.ToUpperInvariant()); Arguments = [string[]]$arguments })
        return $jobs.ToArray()
    }
    $audioFormat = ([string]$script:AudioFormatBox.SelectedItem).ToLowerInvariant()
    $audioQuality = [string]$script:AudioQualityBox.SelectedItem
    foreach ($track in $AudioTracks) {
        $audioSel = [string]$track.FormatId + '/bestaudio/best'
        $arguments = @($common + @('-f', $audioSel))
        $arguments += '--embed-metadata'
        if ($audioFormat -ne 'original') {
            $arguments += @('-x', '--audio-format', $audioFormat)
            if ($audioQuality -eq 'Best available') { $arguments += @('--audio-quality', '0') }
            else { $arguments += @('--audio-quality', (($audioQuality -replace '\s+kbps$', '') + 'K')) }
        }
        if ([bool]$script:EmbedThumbnailCheck.IsChecked) { $arguments += '--embed-thumbnail' }
        $extTag = if ($audioFormat -eq 'original') { ([string]$track.Codec).ToUpperInvariant() } else { $audioFormat.ToUpperInvariant() }
        $suffix = if ($AudioTracks.Count -gt 1 -and -not [string]::IsNullOrWhiteSpace([string]$track.Language) -and $track.Language -ne 'und') { [string]$track.Language + ' ' + $extTag } else { $extTag }
        $audioDir = Get-FeatureOutputFolder 'Audio'
        $audioStem = Get-UniqueOutputStem -Folder $audioDir -BaseName ($outputTitleBase + ' [' + $suffix + ']') -Extension $(if ($audioFormat -ne 'original') { $audioFormat } else { '' })
        $arguments += @('-o', (Join-Path $audioDir ($audioStem + '.%(ext)s')), $script:Url)
        $jobs.Add([pscustomobject]@{ Label = $suffix; Arguments = $arguments })
    }
    return $jobs.ToArray()
}

function Get-LyricsTrackInfo {
    $title = ''
    $artist = ''
    $duration = 0.0
    if ($script:SourceTrack) {
        $title = [string]$script:SourceTrack.Title
        $artist = [string]$script:SourceTrack.Artist
        if ($script:SourceTrack.Duration) { $duration = [double]$script:SourceTrack.Duration }
    }
    if ([string]::IsNullOrWhiteSpace($title) -and $script:Metadata) {
        if ($script:Metadata.track) { $title = [string]$script:Metadata.track }
        if ($script:Metadata.artist) { $artist = [string]$script:Metadata.artist }
        if ($script:Metadata.duration) { $duration = [double]$script:Metadata.duration }
        if ([string]::IsNullOrWhiteSpace($title) -and $script:Metadata.title) {
            $raw = [string]$script:Metadata.title
            $clean = [regex]::Replace($raw, '(?i)\s*[\(\[](official|lyric|audio|video|music video|visualizer|mv|hd|4k|remaster(ed)?).*?[\)\]]', '').Trim()
            if ($clean -match '^(?<a>.+?)\s+[-\u2013\u2014]\s+(?<t>.+)$') {
                $artist = $Matches.a.Trim()
                $title = $Matches.t.Trim()
            } else {
                $title = $clean
                if ([string]::IsNullOrWhiteSpace($artist)) {
                    $artist = if ($script:Metadata.uploader) { [string]$script:Metadata.uploader } else { [string]$script:Metadata.channel }
                }
            }
        }
    }
    $artist = [regex]::Replace($artist, '(?i)\s*-\s*Topic$', '').Trim()
    return [pscustomobject]@{ Title = $title.Trim(); Artist = $artist.Trim(); Duration = $duration }
}

function Format-LrcTimestamp {
    param([double]$Ms)
    if ($Ms -lt 0) { $Ms = 0 }
    $ts = [TimeSpan]::FromMilliseconds($Ms)
    return ('{0:D2}:{1:D2}.{2:D2}' -f [int][math]::Floor($ts.TotalMinutes), $ts.Seconds, [int][math]::Floor($ts.Milliseconds / 10))
}

function Save-TrackLyricsFile {
    param([string]$Folder)
    $wantSaveFile = ($script:DownloadLyricsCheck -and [bool]$script:DownloadLyricsCheck.IsChecked)
    $wantEmbed = ($script:EmbedLyricsCheck -and [bool]$script:EmbedLyricsCheck.IsChecked)
    if (-not $wantSaveFile -and -not $wantEmbed) { return }
    $info = Get-LyricsTrackInfo
    if ([string]::IsNullOrWhiteSpace($info.Title)) {
        Write-Log 'Lyrics skipped: no track title available.'
        if ($script:LyricsStatusText) { $script:LyricsStatusText.Text = 'No track title found.' }
        return
    }
    $baseName = Get-CustomOutputTitleBase
    if ($baseName -eq '%(title)s') { $baseName = Get-SafeOutputFileName $info.Title }
    $wantWord = [bool]$script:LyricsWordSyncCheck.IsChecked
    $wantPlain = [bool]$script:LyricsPlainCheck.IsChecked
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = New-Object System.Text.UTF8Encoding($false)
    $wc.Headers[[System.Net.HttpRequestHeader]::UserAgent] = 'TubeMon/2.0 (Windows)'
    $saved = $false
    $winningSource = ''
    $winningExt = ''
    $lyricsContent = ''

    try {
        # 1. LyricsPlus (word-by-word / syllable sync on public mirrors)
        if (-not $saved -and [bool]$script:SrcLyricsPlusCheck.IsChecked -and $wantWord) {
            $lpMirrors = @(
                'https://lyricsplus.prjktla.workers.dev/v2/lyrics/get',
                'https://lyricsplus-seven.vercel.app/v2/lyrics/get'
            )
            foreach ($mirror in $lpMirrors) {
                try {
                    $q = '?title=' + [Uri]::EscapeDataString($info.Title) + '&artist=' + [Uri]::EscapeDataString($info.Artist)
                    if ($info.Duration -gt 0) { $q += '&duration=' + [int][math]::Round($info.Duration) }
                    $json = $wc.DownloadString($mirror + $q)
                    $obj = ConvertFrom-Json -InputObject $json
                    if ($obj -and $obj.lyrics -and @($obj.lyrics).Count -gt 0) {
                        $sb = New-Object System.Text.StringBuilder
                        foreach ($line in @($obj.lyrics)) {
                            $lt = Format-LrcTimestamp ([double]$line.time)
                            if ($line.syllabus -and @($line.syllabus).Count -gt 0) {
                                $parts = New-Object System.Collections.Generic.List[string]
                                foreach ($syl in @($line.syllabus)) {
                                    $st = Format-LrcTimestamp ([double]$syl.time)
                                    $parts.Add('<' + $st + '>' + [string]$syl.text)
                                }
                                [void]$sb.AppendLine('[' + $lt + ']' + ($parts -join ''))
                            } else {
                                [void]$sb.AppendLine('[' + $lt + ']' + [string]$line.text)
                            }
                        }
                        $lyricsContent = $sb.ToString().Trim()
                        if (-not [string]::IsNullOrWhiteSpace($lyricsContent)) {
                            $saved = $true; $winningSource = 'LyricsPlus (word-sync)'; $winningExt = '.lrc'; break
                        }
                    }
                } catch { Write-Diagnostic ('LyricsPlus mirror failed: ' + $_.Exception.Message) }
            }
        }

        # 2. LRCLIB (line-synced LRC + plain fallback)
        if (-not $saved -and [bool]$script:SrcLrclibCheck.IsChecked) {
            try {
                $q = 'track_name=' + [Uri]::EscapeDataString($info.Title)
                if (-not [string]::IsNullOrWhiteSpace($info.Artist)) { $q += '&artist_name=' + [Uri]::EscapeDataString($info.Artist) }
                if ($info.Duration -gt 0) { $q += '&duration=' + [int][math]::Round($info.Duration) }
                $json = $wc.DownloadString('https://lrclib.net/api/get?' + $q)
                $obj = ConvertFrom-Json -InputObject $json
                if ($obj.syncedLyrics) {
                    $lyricsContent = [string]$obj.syncedLyrics; $saved = $true; $winningSource = 'LRCLIB (synced)'; $winningExt = '.lrc'
                } elseif ($wantPlain -and $obj.plainLyrics) {
                    $lyricsContent = [string]$obj.plainLyrics; $saved = $true; $winningSource = 'LRCLIB (plain)'; $winningExt = '.txt'
                }
            } catch {
                try {
                    $sq = [Uri]::EscapeDataString(($info.Artist + ' ' + $info.Title).Trim())
                    $arr = @(ConvertFrom-Json -InputObject ($wc.DownloadString('https://lrclib.net/api/search?q=' + $sq)))
                    if ($arr.Count -gt 0) {
                        $hit = $arr[0]
                        if ($hit.syncedLyrics) {
                            $lyricsContent = [string]$hit.syncedLyrics; $saved = $true; $winningSource = 'LRCLIB search (synced)'; $winningExt = '.lrc'
                        } elseif ($wantPlain -and $hit.plainLyrics) {
                            $lyricsContent = [string]$hit.plainLyrics; $saved = $true; $winningSource = 'LRCLIB search (plain)'; $winningExt = '.txt'
                        }
                    }
                } catch { Write-Diagnostic ('LRCLIB failed: ' + $_.Exception.Message) }
            }
        }

        # 3. KuGou (synced LRC, strong for Asian & global tracks)
        if (-not $saved -and [bool]$script:SrcKugouCheck.IsChecked) {
            try {
                $kw = [Uri]::EscapeDataString(($info.Artist + ' ' + $info.Title).Trim())
                $searchJson = ConvertFrom-Json -InputObject ($wc.DownloadString('https://lyrics.kugou.com/search?ver=1&man=yes&client=pc&keyword=' + $kw))
                if ($searchJson.candidates -and @($searchJson.candidates).Count -gt 0) {
                    $c = $searchJson.candidates[0]
                    $dlJson = ConvertFrom-Json -InputObject ($wc.DownloadString('https://lyrics.kugou.com/download?ver=1&client=pc&id=' + $c.id + '&accesskey=' + $c.accesskey + '&fmt=lrc&charset=utf8'))
                    if ($dlJson.content) {
                        $rawBytes = [Convert]::FromBase64String([string]$dlJson.content)
                        $lyricsContent = [System.Text.Encoding]::UTF8.GetString($rawBytes).Trim()
                        if (-not [string]::IsNullOrWhiteSpace($lyricsContent)) {
                            $saved = $true; $winningSource = 'KuGou (synced)'; $winningExt = '.lrc'
                        }
                    }
                }
            } catch { Write-Diagnostic ('KuGou lyrics failed: ' + $_.Exception.Message) }
        }

        # 4. lyrics.ovh (plain text fallback)
        if (-not $saved -and [bool]$script:SrcLyricsOvhCheck.IsChecked -and $wantPlain -and -not [string]::IsNullOrWhiteSpace($info.Artist)) {
            try {
                $ovhUrl = 'https://api.lyrics.ovh/v1/' + [Uri]::EscapeDataString($info.Artist) + '/' + [Uri]::EscapeDataString($info.Title)
                $ovhObj = ConvertFrom-Json -InputObject ($wc.DownloadString($ovhUrl))
                if ($ovhObj.lyrics) {
                    $lyricsContent = ([string]$ovhObj.lyrics).Trim()
                    if (-not [string]::IsNullOrWhiteSpace($lyricsContent)) {
                        $saved = $true; $winningSource = 'lyrics.ovh (plain)'; $winningExt = '.txt'
                    }
                }
            } catch { Write-Diagnostic ('lyrics.ovh failed: ' + $_.Exception.Message) }
        }

        if ($saved -and -not [string]::IsNullOrWhiteSpace($lyricsContent)) {
            $script:LastLyricsText = $lyricsContent
            $script:LastLyricsFolder = $Folder
            $script:LastLyricsBaseName = $baseName
            if ($wantSaveFile) {
                $outPath = Join-Path $Folder ($baseName + $winningExt)
                [System.IO.File]::WriteAllText($outPath, $lyricsContent, (New-Object System.Text.UTF8Encoding($false)))
                Write-Log ('Lyrics saved from ' + $winningSource + ': ' + $outPath)
            } else {
                Write-Log ('Lyrics fetched for embedding from ' + $winningSource + '.')
            }
            if ($script:LyricsStatusText) {
                $script:LyricsStatusText.Text = $(if ($wantSaveFile) { 'Saved (' + $winningSource + ') ' + $winningExt } else { 'Ready to embed (' + $winningSource + ')' })
                $script:LyricsStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
            }
        } else {
            $script:LastLyricsText = ''
            Write-Log ('No lyrics found for: ' + $info.Title + $(if ($info.Artist) { ' - ' + $info.Artist } else { '' }))
            if ($script:LyricsStatusText) {
                $script:LyricsStatusText.Text = 'No lyrics found from enabled sources.'
                $script:LyricsStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
            }
        }
    } finally {
        $wc.Dispose()
    }
}

function ConvertTo-FfMetadataValue {
    param([string]$Value)
    if ($null -eq $Value) { return '' }
    $v = $Value -replace "`r`n", "`n"
    $v = $v -replace "`r", "`n"
    $v = $v.Replace('\', '\\')
    $v = $v.Replace('=', '\=')
    $v = $v.Replace(';', '\;')
    $v = $v.Replace('#', '\#')
    $v = $v.Replace("`n", "\`n")
    return $v
}

function Format-SrtTimestamp {
    param([double]$Seconds)
    if ($Seconds -lt 0) { $Seconds = 0 }
    $ts = [TimeSpan]::FromSeconds($Seconds)
    return ('{0:D2}:{1:D2}:{2:D2},{3:D3}' -f [int][math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds, $ts.Milliseconds)
}

function Convert-LyricsToSrt {
    param([string]$LyricsText, [double]$DurationSeconds = 0)
    $lines = New-Object System.Collections.Generic.List[object]
    foreach ($rawLine in ($LyricsText -split "`r?`n")) {
        $m = [regex]::Match($rawLine, '^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)$')
        if ($m.Success) {
            $min = [int]$m.Groups[1].Value
            $sec = [int]$m.Groups[2].Value
            $fracStr = $m.Groups[3].Value
            $ms = 0
            if ($fracStr.Length -eq 1) { $ms = [int]$fracStr * 100 }
            elseif ($fracStr.Length -eq 2) { $ms = [int]$fracStr * 10 }
            elseif ($fracStr.Length -ge 3) { $ms = [int]$fracStr.Substring(0, 3) }
            $startSec = ($min * 60) + $sec + ($ms / 1000.0)
            # Strip word-by-word <mm:ss.xx> tags cleanly for subtitle display
            $txt = [regex]::Replace($m.Groups[4].Value, '<\d{1,2}:\d{2}(?:\.\d{1,3})?>', '').Trim()
            if (-not [string]::IsNullOrWhiteSpace($txt)) {
                $lines.Add([pscustomobject]@{ Start = $startSec; Text = $txt })
            }
        }
    }

    # If plain text (no timestamps), spread evenly across duration
    if ($lines.Count -eq 0) {
        $plainLines = @($LyricsText -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($plainLines.Count -eq 0) { return '' }
        $totalDur = if ($DurationSeconds -gt 5) { $DurationSeconds } else { $plainLines.Count * 4.0 }
        $step = $totalDur / [double]$plainLines.Count
        for ($i = 0; $i -lt $plainLines.Count; $i++) {
            $lines.Add([pscustomobject]@{ Start = ($i * $step); Text = $plainLines[$i] })
        }
    }

    $sorted = @($lines | Sort-Object Start)
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $sorted.Count; $i++) {
        $st = [double]$sorted[$i].Start
        $en = if ($i + 1 -lt $sorted.Count) { [math]::Max($st + 0.5, [double]$sorted[$i + 1].Start) } elseif ($DurationSeconds -gt $st) { $DurationSeconds } else { $st + 4.0 }
        [void]$sb.AppendLine([string]($i + 1))
        [void]$sb.AppendLine((Format-SrtTimestamp $st) + ' --> ' + (Format-SrtTimestamp $en))
        [void]$sb.AppendLine([string]$sorted[$i].Text)
        [void]$sb.AppendLine()
    }
    return $sb.ToString()
}

function Embed-SavedLyricsIntoAudio {
    if (-not $script:EmbedLyricsCheck -or -not [bool]$script:EmbedLyricsCheck.IsChecked) { return }
    if ([string]::IsNullOrWhiteSpace($script:LastLyricsText) -or [string]::IsNullOrWhiteSpace($script:LastLyricsFolder)) { return }
    if (-not (Test-Path -LiteralPath $script:Ffmpeg -PathType Leaf)) { return }
    if (-not (Test-Path -LiteralPath $script:LastLyricsFolder -PathType Container)) { return }

    $audioExts = @('.mp3', '.m4a', '.aac', '.flac', '.ogg', '.opus', '.alac')
    $videoExts = @('.mkv', '.mp4', '.mov', '.webm')
    $allExts = $audioExts + $videoExts

    $candidates = @(Get-ChildItem -LiteralPath $script:LastLyricsFolder -File -ErrorAction SilentlyContinue | Where-Object {
        $_.Extension.ToLowerInvariant() -in $allExts -and $_.LastWriteTime -ge $script:DownloadStartTime.AddSeconds(-3)
    })
    if ($candidates.Count -eq 0) {
        Write-Diagnostic 'No newly downloaded audio/video files found for lyrics embedding.'
        return
    }

    $metaPath = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-lyrics-' + [Guid]::NewGuid().ToString('N') + '.ffmeta')
    $srtPath = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-lyrics-' + [Guid]::NewGuid().ToString('N') + '.srt')
    $durSec = if ($script:Metadata -and $script:Metadata.duration) { [double]$script:Metadata.duration } else { 0.0 }

    try {
        # Prepare FFMETADATA for audio lyrics tag (both lyrics & lyrics-eng for max player/USLT compatibility!)
        $escapedLyrics = ConvertTo-FfMetadataValue $script:LastLyricsText
        $metaText = ";FFMETADATA1`nlyrics=" + $escapedLyrics + "`nlyrics-eng=" + $escapedLyrics + "`n"
        [System.IO.File]::WriteAllText($metaPath, $metaText, (New-Object System.Text.UTF8Encoding($false)))

        # Prepare SRT for video subtitle track
        $srtText = Convert-LyricsToSrt -LyricsText $script:LastLyricsText -DurationSeconds $durSec
        if (-not [string]::IsNullOrWhiteSpace($srtText)) {
            [System.IO.File]::WriteAllText($srtPath, $srtText, (New-Object System.Text.UTF8Encoding($false)))
        }

        $embeddedAny = $false
        foreach ($file in $candidates) {
            $ext = $file.Extension.ToLowerInvariant()
            $tempOut = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-embed-' + [Guid]::NewGuid().ToString('N') + $ext)
            try {
                $ffArgs = @()
                $modeLabel = ''
                if ($ext -in $audioExts) {
                    $ffArgs = @('-y', '-i', $file.FullName, '-i', $metaPath, '-map', '0', '-map_metadata', '0', '-map_metadata', '1', '-c', 'copy')
                    if ($ext -eq '.mp3') { $ffArgs += @('-id3v2_version', '3') }
                    $ffArgs += $tempOut
                    $modeLabel = 'lyrics tag'
                } elseif ($ext -in $videoExts -and (Test-Path -LiteralPath $srtPath -PathType Leaf)) {
                    $subCodec = switch ($ext) {
                        '.mp4'  { 'mov_text' }
                        '.mov'  { 'mov_text' }
                        '.webm' { 'webvtt' }
                        default { 'srt' }
                    }
                    # Count existing subtitle streams via ffprobe so we set title=Lyrics on the NEW stream only
                    $subIndex = 0
                    $ffprobePath = Join-Path $script:RootPath 'ffprobe.exe'
                    if (Test-Path -LiteralPath $ffprobePath -PathType Leaf) {
                        try {
                            $prbPsi = New-Object System.Diagnostics.ProcessStartInfo
                            $prbPsi.FileName = $ffprobePath
                            $prbPsi.Arguments = '-v error -select_streams s -show_entries stream=index -of csv=p=0 ' + (Quote-ProcessArgument $file.FullName)
                            $prbPsi.UseShellExecute = $false; $prbPsi.CreateNoWindow = $true; $prbPsi.RedirectStandardOutput = $true
                            $prb = [System.Diagnostics.Process]::Start($prbPsi)
                            $prbOut = $prb.StandardOutput.ReadToEnd()
                            $prb.WaitForExit()
                            $prb.Dispose()
                            $subIndex = @($prbOut -split "`r?`n" | Where-Object { $_.Trim() -ne '' }).Count
                        } catch { $subIndex = 0 }
                    }
                    $ffArgs = @('-y', '-i', $file.FullName, '-i', $srtPath, '-map', '0', '-map', '1:0', '-c', 'copy', '-c:s', $subCodec, ('-metadata:s:s:' + $subIndex), 'title=Lyrics', ('-metadata:s:s:' + $subIndex), 'language=und', $tempOut)
                    $modeLabel = 'subtitle track (Lyrics)'
                } else {
                    continue
                }

                $argLine = ($ffArgs | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' '
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $script:Ffmpeg
                $psi.Arguments = $argLine
                $psi.UseShellExecute = $false
                $psi.CreateNoWindow = $true
                $psi.RedirectStandardError = $true
                $proc = [System.Diagnostics.Process]::Start($psi)
                $stderr = $proc.StandardError.ReadToEnd()
                $proc.WaitForExit()
                if ($proc.ExitCode -eq 0 -and (Test-Path -LiteralPath $tempOut -PathType Leaf) -and (Get-Item -LiteralPath $tempOut).Length -gt 0) {
                    Copy-Item -LiteralPath $tempOut -Destination $file.FullName -Force
                    $embeddedAny = $true
                    Write-Log ('Embedded ' + $modeLabel + ' into: ' + $file.Name)
                    Write-Diagnostic ('Embedded ' + $modeLabel + ' into: ' + $file.FullName)
                } else {
                    Write-Diagnostic ('Lyrics embed failed for ' + $file.Name + ' (exit ' + $proc.ExitCode + '): ' + $stderr)
                }
                $proc.Dispose()
            } catch {
                Write-Diagnostic ('Lyrics embed error: ' + $_.Exception.Message)
            } finally {
                if (Test-Path -LiteralPath $tempOut) { Remove-Item -LiteralPath $tempOut -Force -ErrorAction SilentlyContinue }
            }
        }

        if ($embeddedAny -and $script:LyricsStatusText) {
            $script:LyricsStatusText.Text = 'Embedded into media file!'
            $script:LyricsStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SuccessBrush')
        }
    } finally {
        if (Test-Path -LiteralPath $metaPath) { Remove-Item -LiteralPath $metaPath -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $srtPath) { Remove-Item -LiteralPath $srtPath -Force -ErrorAction SilentlyContinue }
        $script:LastLyricsText = ''
    }
}

function Remove-PartialDownloadFiles {
    param([switch]$IncludeLeftovers)
    $folder = $script:ActiveDownloadFolder
    if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $folder -PathType Container)) { return }
    $cutoff = if ($script:DownloadStartTime -gt [DateTime]::MinValue) { $script:DownloadStartTime.AddSeconds(-3) } else { (Get-Date).AddMinutes(-10) }
    try {
        Start-Sleep -Milliseconds 120
        $scanDirs = @($folder, (Join-Path $folder 'Videos'), (Join-Path $folder 'Audio'), (Join-Path $folder 'Thumbnails'), (Join-Path $folder 'Avatars'), (Join-Path $folder 'Subtitles')) | Where-Object { Test-Path -LiteralPath $_ -PathType Container }
        $files = @(foreach ($sd in $scanDirs) {
            Get-ChildItem -LiteralPath $sd -File -ErrorAction SilentlyContinue | Where-Object {
                $_.LastWriteTime -ge $cutoff -and (
                    $_.Name -match '\.part$' -or
                    $_.Name -match '\.part-Frag\d+' -or
                    $_.Name -match '\.ytdl$' -or
                    $_.Name -match '\.temp\.' -or
                    $_.Name -match '\.f\d+\.[a-z0-9]+$' -or
                    ($IncludeLeftovers -and $_.Name -match '\.(vtt|srt|ass|ttml|lrc|webp|jpg|jpeg|png)$')
                )
            }
        })
        foreach ($f in $files) {
            try {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
                Write-Log ('Removed leftover file: ' + $f.Name)
                Write-Diagnostic ('Removed leftover file: ' + $f.FullName)
            } catch { }
        }
    } catch {
        Write-Diagnostic ('Partial file cleanup error: ' + $_.Exception.Message)
    }
}

function Apply-TargetVideoBitrate {
    if ($script:PendingVideoBitrateMbps -le 0) { return }
    $targetMbps = [double]$script:PendingVideoBitrateMbps
    $script:PendingVideoBitrateMbps = 0.0
    $folder = $script:ActiveDownloadFolder
    if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $folder -PathType Container)) { return }
    if (-not (Test-Path -LiteralPath $script:Ffmpeg -PathType Leaf)) { return }

    $videoExts = @('.mp4', '.mkv', '.mov', '.webm', '.avi', '.flv')
    $scanDirs = @((Join-Path $folder 'Videos'), $folder) | Where-Object { Test-Path -LiteralPath $_ -PathType Container }
    $candidates = @(foreach ($sd in $scanDirs) {
        Get-ChildItem -LiteralPath $sd -File -ErrorAction SilentlyContinue | Where-Object {
            $_.Extension.ToLowerInvariant() -in $videoExts -and $_.LastWriteTime -ge $script:DownloadStartTime.AddSeconds(-3)
        }
    })
    if ($candidates.Count -eq 0) { return }

    $rateK = [int][math]::Round($targetMbps * 1000)
    $bufK = $rateK * 2
    $rateStr = ('{0}k' -f $rateK)
    $bufStr = ('{0}k' -f $bufK)

    foreach ($file in $candidates) {
        $ext = $file.Extension.ToLowerInvariant()
        $origMb = $file.Length / 1MB
        $tempOut = Join-Path ([System.IO.Path]::GetTempPath()) ('media-desk-vbr-' + [Guid]::NewGuid().ToString('N') + $ext)
        try {
            $vCodecArgs = if ($ext -eq '.webm') {
                @('-c:v', 'libvpx-vp9', '-b:v', $rateStr, '-maxrate', $rateStr, '-bufsize', $bufStr, '-row-mt', '1')
            } else {
                @('-c:v', 'libx264', '-preset', 'veryfast', '-b:v', $rateStr, '-maxrate', $rateStr, '-bufsize', $bufStr, '-pix_fmt', 'yuv420p')
            }
            $ffArgs = @('-y', '-i', $file.FullName, '-map', '0') + $vCodecArgs + @('-c:a', 'copy', '-c:s', 'copy', $tempOut)
            $argLine = ($ffArgs | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' '
            Set-Status ('Encoding video to ' + $targetMbps + ' Mbps (same resolution)...')
            Write-Log ('Re-encoding ' + $file.Name + ' to ' + $targetMbps + ' Mbps...')
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $script:Ffmpeg
            $psi.Arguments = $argLine
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardError = $true
            $proc = [System.Diagnostics.Process]::Start($psi)
            $stderr = $proc.StandardError.ReadToEnd()
            $proc.WaitForExit()
            if ($proc.ExitCode -eq 0 -and (Test-Path -LiteralPath $tempOut -PathType Leaf) -and (Get-Item -LiteralPath $tempOut).Length -gt 0) {
                $newBytes = (Get-Item -LiteralPath $tempOut).Length
                $newMb = $newBytes / 1MB
                if ($newBytes -lt $file.Length) {
                    Copy-Item -LiteralPath $tempOut -Destination $file.FullName -Force
                    Write-Log ('Bitrate applied ({0} Mbps): {1:N1} MB -> {2:N1} MB' -f $targetMbps, $origMb, $newMb)
                    Write-Diagnostic ('Video bitrate applied: ' + $file.FullName + (' ({0} Mbps, {1:N1} -> {2:N1} MB)' -f $targetMbps, $origMb, $newMb))
                } else {
                    Write-Log ('Source is already smaller ({0:N1} MB) than {1} Mbps target — original kept.' -f $origMb, $targetMbps)
                    Write-Diagnostic ('Skipped bitrate bloat: ' + $file.FullName + (' (orig {0:N1} MB <= new {1:N1} MB)' -f $origMb, $newMb))
                }
            } else {
                Write-Log ('Bitrate encode failed (exit ' + $proc.ExitCode + '). Original kept.')
                Write-Diagnostic ('Video bitrate encode failed: ' + $stderr)
            }
            $proc.Dispose()
        } catch {
            Write-Diagnostic ('Video bitrate encode error: ' + $_.Exception.Message)
        } finally {
            if (Test-Path -LiteralPath $tempOut) { Remove-Item -LiteralPath $tempOut -Force -ErrorAction SilentlyContinue }
        }
    }
}

function Start-QuickAssetDownload {
    param([ValidateSet('thumb', 'avatar', 'subs')][string]$AssetKind)
    if ($script:CurrentProcess) { Set-Status 'Wait for the current operation to finish first.'; return }
    $folder = $script:OutputFolderBox.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($folder)) {
        Set-Status 'Choose an output folder first.'
        return
    }
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
        try { [void][System.IO.Directory]::CreateDirectory($folder) }
        catch { Set-Status ('Could not create output folder: ' + $_.Exception.Message); return }
    }
    $outputTitleBase = Get-CustomOutputTitleBase
    $argsList = @()
    if ($AssetKind -eq 'thumb') {
        if ([string]::IsNullOrWhiteSpace($script:Url) -or [string]::IsNullOrWhiteSpace($script:ThumbnailUrl)) {
            Set-Status 'Load a link first to download its thumbnail.'
            return
        }
        $argsList = @('--skip-download', '--write-thumbnail', '--no-playlist', '--force-ipv4', '--no-warnings', '--windows-filenames', '--ffmpeg-location', $script:Ffmpeg) + $script:YtDlpJsRuntimeArgs
        $fmt = [string]$script:ThumbnailFormatBox.SelectedItem
        if ($fmt -and $fmt -ne 'Original') { $argsList += @('--convert-thumbnails', $fmt.ToLowerInvariant()) }
        $thumbDir = Get-FeatureOutputFolder 'Thumbnails'
        $thumbStem = Get-UniqueOutputStem -Folder $thumbDir -BaseName ($outputTitleBase + ' thumbnail') -Extension $(if ($fmt -and $fmt -ne 'Original') { $fmt.ToLowerInvariant() } else { '' })
        $argsList += @('-o', (Join-Path $thumbDir ($thumbStem + '.%(ext)s')), $script:Url)
        $script:QuickAssetLabel = 'thumbnail'
    } elseif ($AssetKind -eq 'avatar') {
        if ([string]::IsNullOrWhiteSpace($script:ChannelUrl)) {
            Set-Status 'Channel avatar is not available for this link.'
            return
        }
        $avatarDir = Get-FeatureOutputFolder 'Avatars'
        $profileOutput = 'pl_thumbnail:' + (Join-Path $avatarDir ('%(channel,uploader|YouTube)s profile.%(ext)s'))
        $argsList = @('--skip-download', '--write-thumbnail', '--flat-playlist', '--playlist-end', '1', '--force-ipv4', '--no-warnings', '--windows-filenames', '--ffmpeg-location', $script:Ffmpeg) + $script:YtDlpJsRuntimeArgs
        $fmt = [string]$script:ProfileImageFormatBox.SelectedItem
        if ($fmt -and $fmt -ne 'Original') { $argsList += @('--convert-thumbnails', $fmt.ToLowerInvariant()) }
        $argsList += @('-o', 'thumbnail:', '-o', $profileOutput, $script:ChannelUrl)
        $script:QuickAssetLabel = 'channel avatar'
    } elseif ($AssetKind -eq 'subs') {
        if ([string]::IsNullOrWhiteSpace($script:Url)) {
            Set-Status 'Load a link first to download subtitles.'
            return
        }
        $selectedSubs = @($script:SubtitleItems | Where-Object { $_.IsChecked })
        if ($selectedSubs.Count -eq 0) {
            Set-Status 'Check at least one subtitle in the Subtitles tab first.'
            return
        }
        $manual = @($selectedSubs | Where-Object { $_.Manual }).Count -gt 0
        $automatic = @($selectedSubs | Where-Object { $_.Automatic }).Count -gt 0
        $subDir = Get-FeatureOutputFolder 'Subtitles'
        $argsList = @('--skip-download', '--no-playlist', '--force-ipv4', '--socket-timeout', '25', '--retries', '5', '--no-warnings', '--windows-filenames', '--ignore-errors', '--ffmpeg-location', $script:Ffmpeg) + $script:YtDlpJsRuntimeArgs
        if ($manual) { $argsList += '--write-subs' }
        if ($automatic) { $argsList += '--write-auto-subs' }
        $argsList += @('--sub-langs', (($selectedSubs | ForEach-Object { [string]$_.Code } | Select-Object -Unique) -join ','), '--sub-format', 'best', '--convert-subs', 'srt', '-o', (Join-Path $subDir ($outputTitleBase + '.%(ext)s')), $script:Url)
        $script:QuickAssetLabel = 'subtitle(s)'
    }
    Set-UiBusy $true
    Set-ProgressIndeterminate $true
    Set-Status ('Downloading ' + $script:QuickAssetLabel + '...')
    Write-Log ('Quick download started: ' + $script:QuickAssetLabel + ' -> ' + $folder)
    Start-BackgroundProcess -Kind 'quickasset' -Arguments ([string[]]$argsList)
}

function Start-SelectedDownload {
    if ($script:CurrentProcess) { return }
    $video = $script:VideoQualityBox.SelectedItem
    $audioTracks = @()
    if (-not [bool]$script:AudioNoAudioCheck.IsChecked) {
        $audioTracks = @($script:AudioItems | Where-Object { $_.IsChecked })
    }
    $subtitles = @(Get-SelectedSubtitles)
    $hasVideo = ($null -ne $video -and -not $video.IsNoVideo)
    $hasImageDownload = [bool]$script:DownloadThumbnailCheck.IsChecked -or ([bool]$script:DownloadProfileImageCheck.IsChecked -and -not [string]::IsNullOrWhiteSpace($script:ChannelUrl))
    if (-not $hasVideo -and $audioTracks.Count -eq 0 -and -not $hasImageDownload) {
        Set-Status 'Choose a video quality or at least one audio track.'
        return
    }
    if ($hasVideo -and $subtitles.Count -gt 0 -and [bool]$script:EmbedSubsCheck.IsChecked -and [string]$script:ContainerBox.SelectedItem -notin @('MKV', 'MP4', 'WebM')) {
        Set-Status 'Subtitle embedding needs MKV, MP4, or WebM. Choose one or turn off subtitle embedding.'
        return
    }
    if ($hasVideo -and $audioTracks.Count -gt 1 -and [string]$script:ContainerBox.SelectedItem -in @('MP4', 'WebM', 'AVI', 'FLV')) {
        Set-Status 'This container may not support every selected audio codec. MKV supports the widest mix.'
    }
    $folder = $script:OutputFolderBox.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $folder -PathType Container)) {
        Set-Status 'Choose an existing output folder using Browse.'
        return
    }
    try {
        $script:DownloadStartTime = Get-Date
        $script:ActiveDownloadFolder = $folder
        $script:LastLyricsText = ''
        $script:PausedState = $null
        $script:RetryState = $null
        $script:PendingVideoBitrateMbps = 0.0
        if ($hasVideo -and $script:VideoBitrateBox) {
            $vbText = [string]$script:VideoBitrateBox.SelectedItem
            if ($vbText -match '^(?<num>\d+(?:\.\d+)?)\s*Mbps$') { $script:PendingVideoBitrateMbps = [double]$Matches.num }
            elseif ($vbText -match '^(?<num>\d+(?:\.\d+)?)\s*kbps$') { $script:PendingVideoBitrateMbps = [double]$Matches.num / 1000.0 }
        }
        Save-TrackLyricsFile -Folder $folder
        $script:Jobs = @(Build-DownloadJobs -Video $video -AudioTracks $audioTracks -Subtitles $subtitles -Folder $folder)
        if ($script:Jobs.Count -eq 0) { Set-Status 'No download jobs were created. Select at least one track.'; return }

        # Create History entry
        $hi = New-Object MpvYoutubeDownloader.HistoryItem
        $hi.Id = [Guid]::NewGuid().ToString('N')
        $hi.Title = $(if (-not [string]::IsNullOrWhiteSpace($script:TitleBox.Text)) { $script:TitleBox.Text.Trim() } else { 'Untitled media' })
        $hi.Url = $script:Url
        $hi.FormatLabel = $script:Jobs[0].Label
        $hi.Folder = $folder
        $hi.Timestamp = (Get-Date -Format 'dd MMM, hh:mm tt')
        $hi.Status = 'Downloading'
        $hi.ProgressText = '0%'
        $hi.CanRetry = $false
        $hi.ActionLabel = 'Retry'
        $hi.JobArguments = [string[]]$script:Jobs[0].Arguments
        $script:HistoryItems.Insert(0, $hi)
        $script:ActiveHistoryItem = $hi
        Save-DownloadHistory
        Refresh-HistoryView

        $script:JobIndex = 1
        $script:Cancelled = $false
        $script:ProgressBar.Value = 0
        Set-UiBusy $true
        Write-Log ('Queued ' + $script:Jobs.Count + ' file(s) in: ' + $folder)
        Start-CurrentDownloadJob
        Update-DockActionButtons
    } catch {
        Set-UiBusy $false
        Update-DockActionButtons
        Show-UiError $_ 'Could not prepare download'
    }
}

function Browse-OutputFolder {
    $folderDialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderDialog.Description = 'Choose the folder for downloaded files.'
    $folderDialog.ShowNewFolderButton = $true
    if (Test-Path -LiteralPath $script:OutputFolderBox.Text -PathType Container) { $folderDialog.SelectedPath = $script:OutputFolderBox.Text }
    try {
        if ($folderDialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and -not [string]::IsNullOrWhiteSpace($folderDialog.SelectedPath)) {
            $script:OutputFolderBox.Text = $folderDialog.SelectedPath
            Set-Status ('Downloads will be saved in: ' + $folderDialog.SelectedPath)
        }
    } finally {
        $folderDialog.Dispose()
    }
}

function Invoke-PauseOrResume {
    # PAUSE active download (keeps .part file AND preserves exact progress %!)
    if ($script:CurrentProcess -and $script:CurrentKind -eq 'download') {
        $proc = $script:CurrentProcess
        $pausedPct = [double]$script:ProgressBar.Value
        $pausedPctText = ('{0:N0}%' -f $pausedPct)
        $pausedLabel = if ($script:CurrentJob -and $script:CurrentJob.Label) { [string]$script:CurrentJob.Label } else { 'download' }
        $script:PausedState = [pscustomobject]@{
            Jobs = $script:Jobs
            JobIndex = $script:JobIndex
            Folder = $script:ActiveDownloadFolder
            Url = $script:Url
            HistoryItem = $script:ActiveHistoryItem
            Percent = $pausedPct
        }
        $script:CurrentProcess = $null
        $script:CurrentKind = ''
        try { $proc.Kill() } catch { }
        try { $proc.Dispose() } catch { }
        if ($script:ActiveHistoryItem) {
            $script:ActiveHistoryItem.Status = 'Paused'
            $script:ActiveHistoryItem.ProgressText = $pausedPctText
            $script:ActiveHistoryItem.CanRetry = $true
            $script:ActiveHistoryItem.ActionLabel = 'Resume'
            Save-DownloadHistory
            Refresh-HistoryView
        }
        # Keep progress bar at the EXACT paused % (do NOT reset to 0!)
        $script:ProgressBar.IsIndeterminate = $false
        $script:ProgressBar.Value = $pausedPct
        Set-UiBusy $false
        Update-DockActionButtons
        Set-Status ('Paused at {0}  •  {1}  •  Click Resume to continue.' -f $pausedPctText, $pausedLabel)
        Write-Log ('Download paused at ' + $pausedPctText + ' (partial file kept for resume).')
        return
    }
    # RESUME paused download using yt-dlp --continue --force-ipv4
    if ($script:PausedState) {
        $st = $script:PausedState
        $script:PausedState = $null
        $script:RetryState = $null
        $resumeJobs = New-Object System.Collections.Generic.List[object]
        foreach ($job in @($st.Jobs)) {
            $jArgs = @($job.Arguments)
            if ($jArgs -notcontains '--continue') { $jArgs = @('--continue') + $jArgs }
            if ($jArgs -notcontains '--force-ipv4') { $jArgs = @('--force-ipv4') + $jArgs }
            if ($jArgs -notcontains '--socket-timeout') { $jArgs = @('--socket-timeout', '10') + $jArgs }
            $resumeJobs.Add([pscustomobject]@{ Label = $job.Label; Kind = $job.Kind; Executable = $job.Executable; Arguments = [string[]]$jArgs; PrepareConcatList = $job.PrepareConcatList; ConcatListPath = $job.ConcatListPath; ClipPaths = $job.ClipPaths })
        }
        $script:Jobs = $resumeJobs.ToArray()
        $script:JobIndex = [int]$st.JobIndex
        $script:ActiveDownloadFolder = [string]$st.Folder
        $script:Url = [string]$st.Url
        $script:ActiveHistoryItem = $st.HistoryItem
        if ($script:ActiveHistoryItem) {
            $script:ActiveHistoryItem.Status = 'Downloading'
            $script:ActiveHistoryItem.CanRetry = $false
            Save-DownloadHistory
            Refresh-HistoryView
        }
        Set-UiBusy $true
        Start-CurrentDownloadJob
        Update-DockActionButtons
        Set-Status 'Resuming download...'
        Write-Log 'Resuming paused download (--continue --force-ipv4)...'
    }
}

function Invoke-RetryLast {
    if ($script:CurrentProcess -or -not $script:RetryState) { return }
    $st = $script:RetryState
    $script:RetryState = $null
    $script:PausedState = $null
    $script:Jobs = @($st.Jobs)
    $script:JobIndex = [int]$st.JobIndex
    $script:ActiveDownloadFolder = [string]$st.Folder
    $script:Url = [string]$st.Url
    $script:ActiveHistoryItem = $st.HistoryItem
    if ($script:ActiveHistoryItem) {
        $script:ActiveHistoryItem.Status = 'Downloading'
        $script:ActiveHistoryItem.ProgressText = '0%'
        $script:ActiveHistoryItem.CanRetry = $false
        Save-DownloadHistory
        Refresh-HistoryView
    }
    $script:ProgressBar.Value = 0
    Set-UiBusy $true
    Start-CurrentDownloadJob
    Update-DockActionButtons
    Set-Status 'Retrying download...'
    Write-Log 'Retrying download...'
}

function Cancel-Or-Close {
    if ($script:CurrentProcess) {
        $kind = $script:CurrentKind
        $proc = $script:CurrentProcess
        $script:Cancelled = $true
        $script:CurrentProcess = $null
        $script:CurrentKind = ''
        if ($kind -eq 'download' -and $script:ActiveHistoryItem) {
            # Cancelled downloads are removed from History (no Cancelled tab)
            [void]$script:HistoryItems.Remove($script:ActiveHistoryItem)
            $script:ActiveHistoryItem = $null
            Save-DownloadHistory
            Refresh-HistoryView
        }
        $script:PendingVideoBitrateMbps = 0.0
        $script:PausedState = $null
        $script:Jobs = @()
        $script:JobIndex = 0
        $script:CurrentJob = $null
        try { $proc.Kill() } catch { Write-Log ('Could not stop the process: ' + $_.Exception.Message) }
        try { $proc.Dispose() } catch { }
        if ($kind -eq 'preview') { Remove-ThumbnailPreviewFiles }
        if ($kind -eq 'trim-stream') { Remove-TrimPreviewFile }
        Remove-MergeTempFiles
        Remove-PartialDownloadFiles -IncludeLeftovers
        $script:Cancelled = $false
        $script:LastLyricsText = ''
        Set-ProgressIndeterminate $false
        $script:ProgressBar.Value = 0
        Set-UiBusy $false
        Update-DockActionButtons
        Set-Status 'Cancelled — partial files removed.'
        Write-Log 'Operation cancelled immediately by user.'
        return
    }
    if ($script:MusicLinkTask) {
        $script:Cancelled = $true
        try { if ($script:MusicLinkClient) { $script:MusicLinkClient.CancelAsync() } } catch { Write-Log ('Could not stop the music link request: ' + $_.Exception.Message) }
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
        Set-Status 'Music link lookup cancelled.'
        return
    }
    $script:Window.Close()
}

function Handle-UiTimerTick {
    try {
        if ($script:MusicLinkTask -and $script:MusicLinkTask.IsCompleted) { Complete-MusicLinkLookup }
        if ($script:ThumbTask -and $script:ThumbTask.IsCompleted) { Complete-FastThumbnailPreview }
        if ($script:OEmbedTask -and $script:OEmbedTask.IsCompleted) { Complete-InstantYouTubeOEmbed }
        Drain-ProcessOutput
        if ($script:CurrentProcess -and $script:CurrentProcess.HasExited) { Complete-CurrentProcess }
        if ($script:TrimIsPlaying -and -not $script:TrimIsDraggingSeek -and $script:TrimPlayer -and $script:TrimPlayer.Source -and $script:TrimStudioView.Visibility -eq 'Visible') {
            $pos = $script:TrimPlayer.Position.TotalSeconds
            $script:TrimSuppressSliderSync = $true
            if ($pos -le $script:TrimSeekSlider.Maximum) { $script:TrimSeekSlider.Value = $pos }
            $script:TrimCurrentTimeText.Text = Format-ShortTime $pos
            $script:TrimSuppressSliderSync = $false
        }
        if ($script:AsIsPlaying -and -not $script:AsIsDraggingSeek -and $script:AsPlayer -and $script:AsPlayer.Source -and $script:AudioStudioView.Visibility -eq 'Visible') {
            $apos = $script:AsPlayer.Position.TotalSeconds
            $script:AsSuppressSliderSync = $true
            if ($apos -le $script:AsSeekSlider.Maximum) { $script:AsSeekSlider.Value = $apos }
            $script:AsCurrentTimeText.Text = Format-ShortTime $apos
            $script:AsSuppressSliderSync = $false
        }
    } catch {
        Show-UiError $_ 'Background operation error'
        if ($script:CurrentProcess) {
            try { $script:CurrentProcess.Kill() } catch { }
            try { $script:CurrentProcess.Dispose() } catch { }
            $script:CurrentProcess = $null
            $script:CurrentKind = ''
        }
        if ($script:MusicLinkClient) { try { $script:MusicLinkClient.CancelAsync(); $script:MusicLinkClient.Dispose() } catch { }; $script:MusicLinkClient = $null }
        $script:MusicLinkTask = $null
        $script:MusicLookupStage = ''
        $script:Jobs = @()
        $script:JobIndex = 0
        Set-ProgressIndeterminate $false
        Set-UiBusy $false
    }
}

# ---------------------------------------------------------------------------
# Bootstrap Window
# ---------------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $script:YtDlp -PathType Leaf)) {
    Write-Diagnostic ('yt-dlp.exe missing at startup: ' + $script:YtDlp)
}
if (-not (Test-Path -LiteralPath $script:Ffmpeg -PathType Leaf)) {
    Write-Diagnostic ('ffmpeg.exe missing at startup: ' + $script:Ffmpeg)
}
Write-Diagnostic 'Downloader WPF script started.'

$nodeReader = New-Object System.Xml.XmlNodeReader $xaml
$script:Window = [Windows.Markup.XamlReader]::Load($nodeReader)

# Wire named controls
$script:NavStudio               = $script:Window.FindName('NavStudio')
$script:NavVideo                = $script:Window.FindName('NavVideo')
$script:NavHistory              = $script:Window.FindName('NavHistory')
$script:NavSettings             = $script:Window.FindName('NavSettings')
$script:SettingsView            = $script:Window.FindName('SettingsView')
$script:SettingsOutputFolderText = $script:Window.FindName('SettingsOutputFolderText')
$script:SettingsBrowseFolderBtn = $script:Window.FindName('SettingsBrowseFolderBtn')
$script:SettingsOpenFolderBtn   = $script:Window.FindName('SettingsOpenFolderBtn')
$script:NavAudioStudio          = $script:Window.FindName('NavAudioStudio')
$script:AudioStudioView         = $script:Window.FindName('AudioStudioView')
$script:AsFileSubtitle          = $script:Window.FindName('AsFileSubtitle')
$script:AsFileMetaText          = $script:Window.FindName('AsFileMetaText')
$script:AsBrowseFileBtn         = $script:Window.FindName('AsBrowseFileBtn')
$script:AsTabTagsBtn            = $script:Window.FindName('AsTabTagsBtn')
$script:AsTabTrimBtn            = $script:Window.FindName('AsTabTrimBtn')
$script:AsTagsPanel             = $script:Window.FindName('AsTagsPanel')
$script:AsTrimPanel             = $script:Window.FindName('AsTrimPanel')
$script:AsCoverPlaceholder      = $script:Window.FindName('AsCoverPlaceholder')
$script:AsCoverImage            = $script:Window.FindName('AsCoverImage')
$script:AsPickCoverBtn          = $script:Window.FindName('AsPickCoverBtn')
$script:AsAutoCoverBtn          = $script:Window.FindName('AsAutoCoverBtn')
$script:VsTabTrimBtn            = $script:Window.FindName('VsTabTrimBtn')
$script:VsTabConvertBtn         = $script:Window.FindName('VsTabConvertBtn')
$script:VsTabAudioBtn           = $script:Window.FindName('VsTabAudioBtn')
$script:VsTabAddAudioBtn        = $script:Window.FindName('VsTabAddAudioBtn')
$script:VsTabSubBtn             = $script:Window.FindName('VsTabSubBtn')
$script:VsAddAudioPanel         = $script:Window.FindName('VsAddAudioPanel')
$script:VsAddAudioFileBtn       = $script:Window.FindName('VsAddAudioFileBtn')
$script:VsAddAudioClearBtn      = $script:Window.FindName('VsAddAudioClearBtn')
$script:VsAddAudioList          = $script:Window.FindName('VsAddAudioList')
$script:VsAddAudioEmptyHint     = $script:Window.FindName('VsAddAudioEmptyHint')
$script:VsAddAudioStatusText    = $script:Window.FindName('VsAddAudioStatusText')
$script:VsAddAudioOpenFolderBtn = $script:Window.FindName('VsAddAudioOpenFolderBtn')
$script:VsAddAudioRunBtn        = $script:Window.FindName('VsAddAudioRunBtn')
$script:VsAddSubFileBtn         = $script:Window.FindName('VsAddSubFileBtn')
$script:VsAddSubClearBtn        = $script:Window.FindName('VsAddSubClearBtn')
$script:VsAddSubList            = $script:Window.FindName('VsAddSubList')
$script:VsAddSubEmptyHint       = $script:Window.FindName('VsAddSubEmptyHint')
$script:VsAddSubStatusText      = $script:Window.FindName('VsAddSubStatusText')
$script:VsAddSubOpenFolderBtn   = $script:Window.FindName('VsAddSubOpenFolderBtn')
$script:VsAddSubRunBtn          = $script:Window.FindName('VsAddSubRunBtn')
$script:VsTrimPanel             = $script:Window.FindName('VsTrimPanel')
$script:VsConvertPanel          = $script:Window.FindName('VsConvertPanel')
$script:VsAudioPanel            = $script:Window.FindName('VsAudioPanel')
$script:VsSubPanel              = $script:Window.FindName('VsSubPanel')
$script:VsSubAllBtn             = $script:Window.FindName('VsSubAllBtn')
$script:VsSubClearBtn           = $script:Window.FindName('VsSubClearBtn')
$script:VsSubTracksList         = $script:Window.FindName('VsSubTracksList')
$script:VsSubEmptyHint          = $script:Window.FindName('VsSubEmptyHint')
$script:VsSubFormatBox          = $script:Window.FindName('VsSubFormatBox')
$script:VsSubStatusText         = $script:Window.FindName('VsSubStatusText')
$script:VsSubOpenFolderBtn      = $script:Window.FindName('VsSubOpenFolderBtn')
$script:VsSubRunBtn             = $script:Window.FindName('VsSubRunBtn')
$script:VsAudioFormatBox        = $script:Window.FindName('VsAudioFormatBox')
$script:VsAudioQualityBox       = $script:Window.FindName('VsAudioQualityBox')
$script:VsAudioStatusText       = $script:Window.FindName('VsAudioStatusText')
$script:VsAudioRunBtn           = $script:Window.FindName('VsAudioRunBtn')
$script:VsFormatBox             = $script:Window.FindName('VsFormatBox')
$script:VsCompressBox           = $script:Window.FindName('VsCompressBox')
$script:VsCustomBitrateSlider   = $script:Window.FindName('VsCustomBitrateSlider')
$script:VsCustomBitrateBox      = $script:Window.FindName('VsCustomBitrateBox')
$script:VsCustomBitrateHint     = $script:Window.FindName('VsCustomBitrateHint')
$script:VsResolutionBox         = $script:Window.FindName('VsResolutionBox')
$script:VsStatusText            = $script:Window.FindName('VsStatusText')
$script:VsConvertRunBtn         = $script:Window.FindName('VsConvertRunBtn')
$script:AsCoverInfoText         = $script:Window.FindName('AsCoverInfoText')
$script:AsSearchBox             = $script:Window.FindName('AsSearchBox')
$script:AsAutoFetchBtn          = $script:Window.FindName('AsAutoFetchBtn')
$script:AsMatchCombo            = $script:Window.FindName('AsMatchCombo')
$script:AsTagTitleBox           = $script:Window.FindName('AsTagTitleBox')
$script:AsTagArtistBox          = $script:Window.FindName('AsTagArtistBox')
$script:AsTagAlbumBox           = $script:Window.FindName('AsTagAlbumBox')
$script:AsTagYearBox            = $script:Window.FindName('AsTagYearBox')
$script:AsTagGenreBox           = $script:Window.FindName('AsTagGenreBox')
$script:AsFetchLyricsCheck      = $script:Window.FindName('AsFetchLyricsCheck')
$script:AsSaveLyricsFileCheck   = $script:Window.FindName('AsSaveLyricsFileCheck')
$script:AsTagStatusText         = $script:Window.FindName('AsTagStatusText')
$script:AsSaveTagsBtn           = $script:Window.FindName('AsSaveTagsBtn')
$script:AsPlayer                = $script:Window.FindName('AsPlayer')
$script:AsPlayPauseBtn          = $script:Window.FindName('AsPlayPauseBtn')
$script:AsPlayPauseIcon         = $script:Window.FindName('AsPlayPauseIcon')
$script:AsMuteBtn               = $script:Window.FindName('AsMuteBtn')
$script:AsMuteIcon              = $script:Window.FindName('AsMuteIcon')
$script:AsCurrentTimeText       = $script:Window.FindName('AsCurrentTimeText')
$script:AsSeekSlider            = $script:Window.FindName('AsSeekSlider')
$script:AsTotalTimeText         = $script:Window.FindName('AsTotalTimeText')
$script:AsPlusTrimBtn           = $script:Window.FindName('AsPlusTrimBtn')
$script:AsTrimEditorCard        = $script:Window.FindName('AsTrimEditorCard')
$script:AsTrimDurBadge          = $script:Window.FindName('AsTrimDurBadge')
$script:AsRangeStartSlider      = $script:Window.FindName('AsRangeStartSlider')
$script:AsRangeStartBox         = $script:Window.FindName('AsRangeStartBox')
$script:AsSetInBtn              = $script:Window.FindName('AsSetInBtn')
$script:AsRangeEndSlider        = $script:Window.FindName('AsRangeEndSlider')
$script:AsRangeEndBox           = $script:Window.FindName('AsRangeEndBox')
$script:AsSetOutBtn             = $script:Window.FindName('AsSetOutBtn')
$script:AsTrimCancelBtn         = $script:Window.FindName('AsTrimCancelBtn')
$script:AsTrimPreviewBtn        = $script:Window.FindName('AsTrimPreviewBtn')
$script:AsTrimConfirmBtn        = $script:Window.FindName('AsTrimConfirmBtn')
$script:AsTrimSummaryText       = $script:Window.FindName('AsTrimSummaryText')
$script:AsClearClipsBtn         = $script:Window.FindName('AsClearClipsBtn')
$script:AsTrimClipsList         = $script:Window.FindName('AsTrimClipsList')
$script:AsTrimEmptyHint         = $script:Window.FindName('AsTrimEmptyHint')
$script:AsExportFormatBox       = $script:Window.FindName('AsExportFormatBox')
$script:AsExportMergeBtn        = $script:Window.FindName('AsExportMergeBtn')
$script:HistoryView             = $script:Window.FindName('HistoryView')
$script:HistorySubtitle         = $script:Window.FindName('HistorySubtitle')
$script:ClearHistoryButton      = $script:Window.FindName('ClearHistoryButton')
$script:HistFilterAll           = $script:Window.FindName('HistFilterAll')
$script:HistFilterCompleted     = $script:Window.FindName('HistFilterCompleted')
$script:HistFilterPaused        = $script:Window.FindName('HistFilterPaused')
$script:HistFilterFailed        = $script:Window.FindName('HistFilterFailed')
$script:HistoryList             = $script:Window.FindName('HistoryList')
$script:HistoryEmptyHint        = $script:Window.FindName('HistoryEmptyHint')
$script:PauseResumeButton       = $script:Window.FindName('PauseResumeButton')
$script:PauseResumeIcon         = $script:Window.FindName('PauseResumeIcon')
$script:PauseResumeText         = $script:Window.FindName('PauseResumeText')
$script:RetryButton             = $script:Window.FindName('RetryButton')
$script:TitleBarDrag            = $script:Window.FindName('TitleBarDrag')
$script:WinMinBtn               = $script:Window.FindName('WinMinBtn')
$script:WinMaxBtn               = $script:Window.FindName('WinMaxBtn')
$script:WinCloseBtn             = $script:Window.FindName('WinCloseBtn')
$script:HeroOnlinePreviewBtn    = $script:Window.FindName('HeroOnlinePreviewBtn')
$script:ModeVideoBtn            = $script:Window.FindName('ModeVideoBtn')
$script:ModeAudioBtn            = $script:Window.FindName('ModeAudioBtn')
$script:TabAudioBtn             = $script:Window.FindName('TabAudioBtn')
$script:TabSubsBtn              = $script:Window.FindName('TabSubsBtn')
$script:TabLyricsBtn            = $script:Window.FindName('TabLyricsBtn')
$script:AudioTabPanel           = $script:Window.FindName('AudioTabPanel')
$script:SubsTabPanel            = $script:Window.FindName('SubsTabPanel')
$script:LyricsTabPanel          = $script:Window.FindName('LyricsTabPanel')
$script:LyricsOptionsPanel      = $script:Window.FindName('LyricsOptionsPanel')
$script:DownloadLyricsCheck     = $script:Window.FindName('DownloadLyricsCheck')
$script:EmbedLyricsCheck        = $script:Window.FindName('EmbedLyricsCheck')
$script:LyricsWordSyncCheck     = $script:Window.FindName('LyricsWordSyncCheck')
$script:LyricsPlainCheck        = $script:Window.FindName('LyricsPlainCheck')
$script:SrcLyricsPlusCheck      = $script:Window.FindName('SrcLyricsPlusCheck')
$script:SrcLrclibCheck          = $script:Window.FindName('SrcLrclibCheck')
$script:SrcKugouCheck           = $script:Window.FindName('SrcKugouCheck')
$script:SrcLyricsOvhCheck       = $script:Window.FindName('SrcLyricsOvhCheck')
$script:LyricsStatusText        = $script:Window.FindName('LyricsStatusText')
$script:ThemeBox                = $script:Window.FindName('ThemeBox')
$script:YtDlpVersionText        = $script:Window.FindName('YtDlpVersionText')
$script:YtDlpUpdateStatus       = $script:Window.FindName('YtDlpUpdateStatus')
$script:CheckUpdateButton       = $script:Window.FindName('CheckUpdateButton')
$script:AppVersionText          = $script:Window.FindName('AppVersionText')
$script:AppUpdateStatus         = $script:Window.FindName('AppUpdateStatus')
$script:CheckAppUpdateButton    = $script:Window.FindName('CheckAppUpdateButton')
$script:OpenAppReleaseButton    = $script:Window.FindName('OpenAppReleaseButton')
$script:FfmpegVersionText       = $script:Window.FindName('FfmpegVersionText')
$script:FfmpegUpdateStatus      = $script:Window.FindName('FfmpegUpdateStatus')
$script:CheckFfmpegUpdateButton = $script:Window.FindName('CheckFfmpegUpdateButton')
$script:MainScroll              = $script:Window.FindName('MainScroll')
$script:SourceCard              = $script:Window.FindName('SourceCard')
$script:VideoCard               = $script:Window.FindName('VideoCard')
$script:AudioCard               = $script:Window.FindName('AudioCard')
$script:OutputCard              = $script:Window.FindName('OutputCard')
$script:SaveCard                = $script:Window.FindName('SaveCard')
$script:UrlBox                  = $script:Window.FindName('UrlBox')
$script:ClearUrlButton          = $script:Window.FindName('ClearUrlButton')
$script:PasteButton             = $script:Window.FindName('PasteButton')
$script:RefreshButton           = $script:Window.FindName('RefreshButton')
$script:TitleBox                = $script:Window.FindName('TitleBox')
$script:ChannelProfileButton    = $script:Window.FindName('ChannelProfileButton')
$script:ChannelProfileText      = $script:Window.FindName('ChannelProfileText')
$script:VideoQualityBox         = $script:Window.FindName('VideoQualityBox')
$script:TrimStartBox            = $script:Window.FindName('TrimStartBox')
$script:TrimEndBox              = $script:Window.FindName('TrimEndBox')
$script:AudioSelectAllButton    = $script:Window.FindName('AudioSelectAllButton')
$script:AudioClearButton        = $script:Window.FindName('AudioClearButton')
$script:AudioNoAudioCheck       = $script:Window.FindName('AudioNoAudioCheck')
$script:AudioTracksList         = $script:Window.FindName('AudioTracksList')
$script:AudioEmptyHint          = $script:Window.FindName('AudioEmptyHint')
$script:SubtitleSelectAllButton = $script:Window.FindName('SubtitleSelectAllButton')
$script:SubtitleClearButton     = $script:Window.FindName('SubtitleClearButton')
$script:SubtitlesList           = $script:Window.FindName('SubtitlesList')
$script:SubtitlesEmptyHint      = $script:Window.FindName('SubtitlesEmptyHint')
$script:ThumbnailPlaceholder    = $script:Window.FindName('ThumbnailPlaceholder')
$script:ThumbnailPreviewImage   = $script:Window.FindName('ThumbnailPreviewImage')
$script:ContainerBox            = $script:Window.FindName('ContainerBox')
$script:VideoBitrateBox         = $script:Window.FindName('VideoBitrateBox')
$script:AudioFormatBox          = $script:Window.FindName('AudioFormatBox')
$script:AudioQualityBox         = $script:Window.FindName('AudioQualityBox')
$script:EmbedSubsCheck          = $script:Window.FindName('EmbedSubsCheck')
$script:EmbedThumbnailCheck     = $script:Window.FindName('EmbedThumbnailCheck')
$script:DownloadThumbnailCheck  = $script:Window.FindName('DownloadThumbnailCheck')
$script:ThumbnailFormatBox      = $script:Window.FindName('ThumbnailFormatBox')
$script:DownloadProfileImageCheck = $script:Window.FindName('DownloadProfileImageCheck')
$script:ProfileImageFormatBox   = $script:Window.FindName('ProfileImageFormatBox')
$script:QuickThumbDownloadBtn   = $script:Window.FindName('QuickThumbDownloadBtn')
$script:QuickAvatarDownloadBtn  = $script:Window.FindName('QuickAvatarDownloadBtn')
$script:QuickSubDownloadBtn     = $script:Window.FindName('QuickSubDownloadBtn')
$script:OutputFolderBox         = $script:Window.FindName('OutputFolderBox')
$script:BrowseOutputButton      = $script:Window.FindName('BrowseOutputButton')
$script:OpenFolderButton        = $script:Window.FindName('OpenFolderButton')
$script:LogDrawer               = $script:Window.FindName('LogDrawer')
$script:LogBox                  = $script:Window.FindName('LogBox')
$script:ClearLogButton          = $script:Window.FindName('ClearLogButton')
$script:ClearStudioButton       = $script:Window.FindName('ClearStudioButton')
$script:ToggleLogButton         = $script:Window.FindName('ToggleLogButton')
$script:ProgressBar             = $script:Window.FindName('ProgressBar')
$script:StatusLabel             = $script:Window.FindName('StatusLabel')
$script:CancelCloseButton       = $script:Window.FindName('CancelCloseButton')
$script:DownloadButton          = $script:Window.FindName('DownloadButton')
$script:MainTrimQueueBar        = $script:Window.FindName('MainTrimQueueBar')
$script:MainTrimQueueText       = $script:Window.FindName('MainTrimQueueText')
$script:MainOpenTrimBtn         = $script:Window.FindName('MainOpenTrimBtn')
$script:MainClearTrimBtn        = $script:Window.FindName('MainClearTrimBtn')
$script:TrimStudioView          = $script:Window.FindName('TrimStudioView')
$script:TrimVideoTitle          = $script:Window.FindName('TrimVideoTitle')
$script:VsTrimOpenLocalBtn      = $script:Window.FindName('VsTrimOpenLocalBtn')
$script:VsTrimFileInfoText      = $script:Window.FindName('VsTrimFileInfoText')
$script:VsTrimFileMetaText      = $script:Window.FindName('VsTrimFileMetaText')
$script:VsTrimLocalExportBar    = $script:Window.FindName('VsTrimLocalExportBar')
$script:VsTrimLocalFmtBox       = $script:Window.FindName('VsTrimLocalFmtBox')
$script:VsTrimExportLocalBtn    = $script:Window.FindName('VsTrimExportLocalBtn')
$script:BackToStudioButton      = $script:Window.FindName('BackToStudioButton')
$script:TrimPlayer              = $script:Window.FindName('TrimPlayer')
$script:TrimBackdropThumb       = $script:Window.FindName('TrimBackdropThumb')
$script:TrimPlayerOverlay       = $script:Window.FindName('TrimPlayerOverlay')
$script:TrimPlayerStatus        = $script:Window.FindName('TrimPlayerStatus')
$script:TrimOnlinePreviewButton = $script:Window.FindName('TrimOnlinePreviewButton')
$script:TrimLocalPreviewButton  = $script:Window.FindName('TrimLocalPreviewButton')
$script:TrimPlayPauseButton     = $script:Window.FindName('TrimPlayPauseButton')
$script:TrimPlayPauseIcon       = $script:Window.FindName('TrimPlayPauseIcon')
$script:TrimMuteButton          = $script:Window.FindName('TrimMuteButton')
$script:TrimMuteIcon            = $script:Window.FindName('TrimMuteIcon')
$script:TrimCurrentTimeText     = $script:Window.FindName('TrimCurrentTimeText')
$script:TrimSeekSlider          = $script:Window.FindName('TrimSeekSlider')
$script:TrimTotalTimeText       = $script:Window.FindName('TrimTotalTimeText')
$script:TrimPlusButton          = $script:Window.FindName('TrimPlusButton')
$script:TrimEditorCard          = $script:Window.FindName('TrimEditorCard')
$script:TrimEditorDurationBadge = $script:Window.FindName('TrimEditorDurationBadge')
$script:TrimRangeStartSlider    = $script:Window.FindName('TrimRangeStartSlider')
$script:TrimRangeStartBox       = $script:Window.FindName('TrimRangeStartBox')
$script:TrimSetInButton         = $script:Window.FindName('TrimSetInButton')
$script:TrimRangeEndSlider      = $script:Window.FindName('TrimRangeEndSlider')
$script:TrimRangeEndBox         = $script:Window.FindName('TrimRangeEndBox')
$script:TrimSetOutButton        = $script:Window.FindName('TrimSetOutButton')
$script:TrimEditorCancelButton  = $script:Window.FindName('TrimEditorCancelButton')
$script:TrimEditorPreviewButton = $script:Window.FindName('TrimEditorPreviewButton')
$script:TrimConfirmButton       = $script:Window.FindName('TrimConfirmButton')
$script:TrimSummaryText         = $script:Window.FindName('TrimSummaryText')
$script:TrimClearAllClipsButton = $script:Window.FindName('TrimClearAllClipsButton')
$script:TrimClipsList           = $script:Window.FindName('TrimClipsList')
$script:TrimEmptyHint           = $script:Window.FindName('TrimEmptyHint')

# Populate dropdowns & bindings
foreach ($tName in $script:Themes.Keys) { [void]$script:ThemeBox.Items.Add($tName) }
$script:ThemeBox.SelectedIndex = 0
Apply-UiTheme ([string]$script:ThemeBox.SelectedItem)

foreach ($item in @('MKV', 'MP4', 'WebM', 'MOV', 'AVI', 'FLV', 'OGG')) { [void]$script:ContainerBox.Items.Add($item) }
$script:ContainerBox.SelectedIndex = 0

foreach ($item in @('Original', '8 Mbps', '5 Mbps', '3 Mbps', '1.5 Mbps', '800 kbps', '500 kbps', '300 kbps', '200 kbps')) { [void]$script:VideoBitrateBox.Items.Add($item) }
$script:VideoBitrateBox.SelectedIndex = 0

foreach ($item in @('Original', 'MP3', 'M4A', 'AAC', 'FLAC', 'WAV', 'OPUS', 'VORBIS', 'ALAC')) { [void]$script:AudioFormatBox.Items.Add($item) }
$script:AudioFormatBox.SelectedIndex = 1

foreach ($item in @('Best available', '320 kbps', '256 kbps', '192 kbps', '128 kbps')) { [void]$script:AudioQualityBox.Items.Add($item) }
$script:AudioQualityBox.SelectedIndex = 0

foreach ($item in @('Original', 'JPG', 'PNG', 'WebP')) {
    [void]$script:ThumbnailFormatBox.Items.Add($item)
    [void]$script:ProfileImageFormatBox.Items.Add($item)
}
$script:ThumbnailFormatBox.SelectedIndex = 0
$script:ProfileImageFormatBox.SelectedIndex = 0

[void]$script:VideoQualityBox.Items.Add([pscustomobject]@{ Label = 'Load a link to see qualities'; IsNoVideo = $false; IsPlaceholder = $true; FormatId = ''; Height = 0; Tag = 'Load link'; Width = 0; HasAudio = $false })
$script:VideoQualityBox.SelectedIndex = 0

$script:AudioTracksList.ItemsSource = $script:AudioItems
$script:SubtitlesList.ItemsSource = $script:SubtitleItems
$script:TrimClipsList.ItemsSource = $script:TrimClips
$script:AsTrimClipsList.ItemsSource = $script:AsTrimClips
foreach ($fmt in @('MP3', 'M4A', 'FLAC', 'WAV', 'OGG', 'OPUS')) { [void]$script:AsExportFormatBox.Items.Add($fmt) }
$script:AsExportFormatBox.SelectedIndex = 0
foreach ($fmt in @('MP4', 'MKV', 'WebM', 'MOV', 'AVI')) { [void]$script:VsFormatBox.Items.Add($fmt) }
$script:VsFormatBox.SelectedIndex = 0
foreach ($af in @('MP3', 'M4A', 'FLAC', 'WAV', 'OPUS', 'AAC', 'OGG')) { [void]$script:VsAudioFormatBox.Items.Add($af) }
$script:VsAudioFormatBox.SelectedIndex = 0
foreach ($aq in @('320 kbps', '256 kbps', '192 kbps', '128 kbps', '96 kbps', '64 kbps')) { [void]$script:VsAudioQualityBox.Items.Add($aq) }
$script:VsAudioQualityBox.SelectedIndex = 2
Update-VsAudioControls
foreach ($sf in @('Original', 'SRT', 'ASS', 'VTT', 'SSA')) { [void]$script:VsSubFormatBox.Items.Add($sf) }
$script:VsSubFormatBox.SelectedIndex = 0
$script:VsSubTracksList.ItemsSource = $script:VsSubItems
$script:VsAddSubList.ItemsSource = $script:VsAddSubItems
$script:VsAddAudioList.ItemsSource = $script:VsAddAudioItems
Update-VsMuxEmptyHints
foreach ($fmt in @('MP4', 'MKV', 'MOV', 'WebM')) { [void]$script:VsTrimLocalFmtBox.Items.Add($fmt) }
$script:VsTrimLocalFmtBox.SelectedIndex = 0
foreach ($cp in @('No compression (Remux only)', 'Balanced (CRF 24)', 'Small size (CRF 28)', 'Tiny / Shareable (CRF 32)', 'Custom bitrate (slider)', 'Target 5 Mbps', 'Target 3 Mbps', 'Target 1.5 Mbps', 'Target 800 kbps', 'Target 500 kbps')) { [void]$script:VsCompressBox.Items.Add($cp) }
$script:VsCompressBox.SelectedIndex = 1
foreach ($rs in @('Original', '1080p', '720p', '480p', '360p')) { [void]$script:VsResolutionBox.Items.Add($rs) }
$script:VsResolutionBox.SelectedIndex = 0
$script:HistoryList.ItemsSource = $script:HistoryFilteredItems
Load-DownloadHistory
Update-EmptyHints
Update-TrimSummary

$defaultOutputFolder = [Environment]::GetFolderPath([Environment+SpecialFolder]::MyVideos)
if ([string]::IsNullOrWhiteSpace($defaultOutputFolder) -or -not (Test-Path -LiteralPath $defaultOutputFolder -PathType Container)) { $defaultOutputFolder = $script:RootPath }
$script:OutputFolderBox.Text = $defaultOutputFolder
$script:UrlBox.Text = $Url

# ---------------------------------------------------------------------------
# Event Handlers
# ---------------------------------------------------------------------------
$script:ThemeBox.Add_SelectionChanged({
    try { Apply-UiTheme ([string]$script:ThemeBox.SelectedItem) } catch { Show-UiError $_ 'Could not change theme' }
})

$script:NavStudio.Add_Click({ try { Show-MainStudioView; $script:SourceCard.BringIntoView(); $script:UrlBox.Focus() } catch { Show-UiError $_ 'Navigation error' } })
$script:NavVideo.Add_Click({ try { Show-TrimStudioView } catch { Show-UiError $_ 'Could not open Video Studio' } })
$script:NavHistory.Add_Click({ try { Show-HistoryView } catch { Show-UiError $_ 'Could not open History' } })
$script:NavSettings.Add_Click({ try { Show-SettingsView } catch { Show-UiError $_ 'Could not open Settings' } })
$script:SettingsBrowseFolderBtn.Add_Click({
    try {
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = 'Select default download folder'
        if (-not [string]::IsNullOrWhiteSpace($script:OutputFolderBox.Text) -and (Test-Path -LiteralPath $script:OutputFolderBox.Text)) {
            $dialog.SelectedPath = $script:OutputFolderBox.Text
        }
        if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $script:OutputFolderBox.Text = $dialog.SelectedPath
            $script:SettingsOutputFolderText.Text = $dialog.SelectedPath
            Set-Status ('Output folder updated: ' + $dialog.SelectedPath)
        }
        $dialog.Dispose()
    } catch { Show-UiError $_ 'Could not choose folder' }
})
$script:SettingsOpenFolderBtn.Add_Click({
    try {
        $folder = $script:OutputFolderBox.Text.Trim()
        if ($folder -and (Test-Path -LiteralPath $folder -PathType Container)) {
            Start-Process -FilePath $folder
        } else { Set-Status 'Output folder does not exist yet.' }
    } catch { Show-UiError $_ 'Could not open folder' }
})
$script:NavAudioStudio.Add_Click({ try { Show-AudioStudioView } catch { Show-UiError $_ 'Could not open Audio Studio' } })

$script:AsTabTagsBtn.Add_Checked({
    if ($script:AsTagsPanel) { $script:AsTagsPanel.Visibility = 'Visible' }
    if ($script:AsTrimPanel) { $script:AsTrimPanel.Visibility = 'Collapsed' }
})
$script:AsTabTrimBtn.Add_Checked({
    if ($script:AsTagsPanel) { $script:AsTagsPanel.Visibility = 'Collapsed' }
    if ($script:AsTrimPanel) { $script:AsTrimPanel.Visibility = 'Visible' }
})
$script:AsBrowseFileBtn.Add_Click({ try { Open-AudioStudioFile } catch { Show-UiError $_ 'Could not open audio file' } })
$script:AsAutoFetchBtn.Add_Click({ try { Invoke-AsAutoFetch } catch { Show-UiError $_ 'Auto fetch error' } })
$script:AsAutoCoverBtn.Add_Click({ try { Invoke-AsAutoCoverFetch } catch { Show-UiError $_ 'Auto cover error' } })
$script:VsTabTrimBtn.Add_Checked({
    if ($script:VsTrimPanel) { $script:VsTrimPanel.Visibility = 'Visible' }
    if ($script:VsConvertPanel) { $script:VsConvertPanel.Visibility = 'Collapsed' }
    if ($script:VsAudioPanel) { $script:VsAudioPanel.Visibility = 'Collapsed' }
    if ($script:VsAddAudioPanel) { $script:VsAddAudioPanel.Visibility = 'Collapsed' }
    if ($script:VsSubPanel) { $script:VsSubPanel.Visibility = 'Collapsed' }
})
$script:VsTabConvertBtn.Add_Checked({
    if ($script:VsTrimPanel) { $script:VsTrimPanel.Visibility = 'Collapsed' }
    if ($script:VsConvertPanel) { $script:VsConvertPanel.Visibility = 'Visible' }
    if ($script:VsAudioPanel) { $script:VsAudioPanel.Visibility = 'Collapsed' }
    if ($script:VsAddAudioPanel) { $script:VsAddAudioPanel.Visibility = 'Collapsed' }
    if ($script:VsSubPanel) { $script:VsSubPanel.Visibility = 'Collapsed' }
})
$script:VsTabAudioBtn.Add_Checked({
    if ($script:VsTrimPanel) { $script:VsTrimPanel.Visibility = 'Collapsed' }
    if ($script:VsConvertPanel) { $script:VsConvertPanel.Visibility = 'Collapsed' }
    if ($script:VsAudioPanel) { $script:VsAudioPanel.Visibility = 'Visible' }
    if ($script:VsAddAudioPanel) { $script:VsAddAudioPanel.Visibility = 'Collapsed' }
    if ($script:VsSubPanel) { $script:VsSubPanel.Visibility = 'Collapsed' }
})
$script:VsTabAddAudioBtn.Add_Checked({
    if ($script:VsTrimPanel) { $script:VsTrimPanel.Visibility = 'Collapsed' }
    if ($script:VsConvertPanel) { $script:VsConvertPanel.Visibility = 'Collapsed' }
    if ($script:VsAudioPanel) { $script:VsAudioPanel.Visibility = 'Collapsed' }
    if ($script:VsAddAudioPanel) { $script:VsAddAudioPanel.Visibility = 'Visible' }
    if ($script:VsSubPanel) { $script:VsSubPanel.Visibility = 'Collapsed' }
})
$script:VsTabSubBtn.Add_Checked({
    if ($script:VsTrimPanel) { $script:VsTrimPanel.Visibility = 'Collapsed' }
    if ($script:VsConvertPanel) { $script:VsConvertPanel.Visibility = 'Collapsed' }
    if ($script:VsAudioPanel) { $script:VsAudioPanel.Visibility = 'Collapsed' }
    if ($script:VsAddAudioPanel) { $script:VsAddAudioPanel.Visibility = 'Collapsed' }
    if ($script:VsSubPanel) { $script:VsSubPanel.Visibility = 'Visible' }
})
$script:VsAddSubFileBtn.Add_Click({ try { Add-VsSubtitleFiles } catch { Show-UiError $_ 'Could not add subtitle' } })
$script:VsAddSubClearBtn.Add_Click({ $script:VsAddSubItems.Clear(); Update-VsMuxEmptyHints })
$script:VsAddSubRunBtn.Add_Click({ try { Start-VsMuxOperation -Mode 'subs' } catch { Show-UiError $_ 'Could not add subtitles' } })
$script:VsAddSubOpenFolderBtn.Add_Click({
    try { Start-Process -FilePath (Get-FeatureOutputFolder 'Muxed\Videos') } catch { Show-UiError $_ 'Could not open folder' }
})
$script:VsAddSubList.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($s, $e)
    $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
    if ($btn -and $btn.Tag) {
        $tagStr = [string]$btn.Tag
        if ($tagStr -match '^(?<op>dec|inc|del)\|(?<id>.+)$') {
            $op = $Matches.op; $id = $Matches.id
            $item = $script:VsAddSubItems | Where-Object { $_.Id -eq $id } | Select-Object -First 1
            if ($item) {
                if ($op -eq 'del') { [void]$script:VsAddSubItems.Remove($item); Update-VsMuxEmptyHints }
                else {
                    $cur = 0; [void][int]::TryParse(([string]$item.OffsetMs).Trim(), [ref]$cur)
                    $cur += if ($op -eq 'inc') { 100 } else { -100 }
                    $item.OffsetMs = [string]$cur
                    $script:VsAddSubList.Items.Refresh()
                }
            }
        }
    }
})
$script:VsAddAudioFileBtn.Add_Click({ try { Add-VsAudioFiles } catch { Show-UiError $_ 'Could not add audio' } })
$script:VsAddAudioClearBtn.Add_Click({ $script:VsAddAudioItems.Clear(); Update-VsMuxEmptyHints })
$script:VsAddAudioRunBtn.Add_Click({ try { Start-VsMuxOperation -Mode 'audio' } catch { Show-UiError $_ 'Could not add audio' } })
$script:VsAddAudioOpenFolderBtn.Add_Click({
    try { Start-Process -FilePath (Get-FeatureOutputFolder 'Muxed\Videos') } catch { Show-UiError $_ 'Could not open folder' }
})
$script:VsAddAudioList.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($s, $e)
    $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
    if ($btn -and $btn.Tag) {
        $tagStr = [string]$btn.Tag
        if ($tagStr -match '^(?<op>dec|inc|del)\|(?<id>.+)$') {
            $op = $Matches.op; $id = $Matches.id
            $item = $script:VsAddAudioItems | Where-Object { $_.Id -eq $id } | Select-Object -First 1
            if ($item) {
                if ($op -eq 'del') { [void]$script:VsAddAudioItems.Remove($item); Update-VsMuxEmptyHints }
                else {
                    $cur = 0; [void][int]::TryParse(([string]$item.OffsetMs).Trim(), [ref]$cur)
                    $cur += if ($op -eq 'inc') { 100 } else { -100 }
                    $item.OffsetMs = [string]$cur
                    $script:VsAddAudioList.Items.Refresh()
                }
            }
        }
    }
})
$script:VsSubAllBtn.Add_Click({
    foreach ($it in $script:VsSubItems) { $it.IsChecked = $true }
    $script:VsSubTracksList.Items.Refresh()
})
$script:VsSubClearBtn.Add_Click({
    foreach ($it in $script:VsSubItems) { $it.IsChecked = $false }
    $script:VsSubTracksList.Items.Refresh()
})
$script:VsSubOpenFolderBtn.Add_Click({
    try {
        $dir = Get-FeatureOutputFolder 'Subtitles'
        if ($dir -and (Test-Path -LiteralPath $dir -PathType Container)) { Start-Process -FilePath $dir }
        else { Set-Status 'Folder does not exist yet.' }
    } catch { Show-UiError $_ 'Could not open folder' }
})
$script:VsSubRunBtn.Add_Click({ try { Start-VideoSubtitleExtract } catch { Show-UiError $_ 'Could not extract subtitles' } })
$script:VsConvertRunBtn.Add_Click({ try { Start-VideoConvertCompress } catch { Show-UiError $_ 'Could not convert video' } })
$script:VsAudioFormatBox.Add_SelectionChanged({ try { Update-VsAudioControls } catch { } })
$script:VsAudioRunBtn.Add_Click({ try { Start-VideoToAudioConvert } catch { Show-UiError $_ 'Could not convert to audio' } })
$script:VsCompressBox.Add_SelectionChanged({
    $preset = [string]$script:VsCompressBox.SelectedItem
    $isBitrateMode = ($preset -like 'Custom bitrate*') -or ($preset -like 'Target *')
    if ($script:VsCustomBitrateHint) {
        $script:VsCustomBitrateHint.Text = if ($isBitrateMode) {
            'Active bitrate target (used during conversion).'
        } else {
            'Inactive in CRF / Remux mode — drag slider to switch to Custom bitrate.'
        }
    }
    if ($script:VsSuppressBitrateSync) { return }
    if ($preset -like 'Custom bitrate*') { return }
    $baseK = if ($script:VsSourceBitrateKbps -gt 0) { [int]$script:VsSourceBitrateKbps } else { 2500 }
    $targetK = $baseK
    if ($preset -match '^(?:Target\s+)?(?<num>\d+(?:\.\d+)?)\s*Mbps$') { $targetK = [int][math]::Round([double]$Matches.num * 1000) }
    elseif ($preset -match '^(?:Target\s+)?(?<num>\d+)\s*kbps$') { $targetK = [int]$Matches.num }
    elseif ($preset -like 'Balanced*') { $targetK = [int][math]::Round($baseK * 0.65) }
    elseif ($preset -like 'Small size*') { $targetK = [int][math]::Round($baseK * 0.42) }
    elseif ($preset -like 'Tiny*') { $targetK = [int][math]::Round($baseK * 0.25) }
    elseif ($preset -like 'No compression*') { $targetK = $baseK }
    $targetK = [math]::Max([int]$script:VsCustomBitrateSlider.Minimum, [math]::Min([int]$script:VsCustomBitrateSlider.Maximum, $targetK))
    $script:VsSuppressBitrateSync = $true
    $script:VsCustomBitrateSlider.Value = $targetK
    $script:VsCustomBitrateBox.Text = [string]$targetK
    $script:VsSuppressBitrateSync = $false
})
$script:VsCustomBitrateSlider.Add_ValueChanged({
    if ($script:VsSuppressBitrateSync) { return }
    if ($script:VsCustomBitrateBox) {
        $val = [int][math]::Round([double]$script:VsCustomBitrateSlider.Value)
        $script:VsSuppressBitrateSync = $true
        if ($script:VsCustomBitrateBox.Text -ne [string]$val) {
            $script:VsCustomBitrateBox.Text = [string]$val
        }
        if ($script:VsCompressBox -and [string]$script:VsCompressBox.SelectedItem -ne 'Custom bitrate (slider)') {
            $script:VsCompressBox.SelectedItem = 'Custom bitrate (slider)'
        }
        $script:VsSuppressBitrateSync = $false
    }
})
$script:VsCustomBitrateBox.Add_TextChanged({
    if ($script:VsSuppressBitrateSync) { return }
    $num = 0
    if ([int]::TryParse($script:VsCustomBitrateBox.Text.Trim(), [ref]$num) -and $num -ge 200) {
        $script:VsSuppressBitrateSync = $true
        if ($num -gt $script:VsCustomBitrateSlider.Maximum) { $script:VsCustomBitrateSlider.Maximum = [math]::Ceiling($num / 1000.0) * 1000 }
        $script:VsCustomBitrateSlider.Value = $num
        if ($script:VsCompressBox -and [string]$script:VsCompressBox.SelectedItem -ne 'Custom bitrate (slider)') {
            $script:VsCompressBox.SelectedItem = 'Custom bitrate (slider)'
        }
        $script:VsSuppressBitrateSync = $false
    }
})
$script:AsMatchCombo.Add_SelectionChanged({ try { Apply-AsSelectedMatch } catch { } })
$script:AsPickCoverBtn.Add_Click({
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Filter = 'Image files|*.jpg;*.jpeg;*.png;*.webp|All files|*.*'
    if ($d.ShowDialog() -eq $true) { Set-AsCoverPreview $d.FileName; $script:AsCoverInfoText.Text = 'Custom cover selected.' }
})
$script:AsSaveTagsBtn.Add_Click({ try { Save-AudioTagsAndCover } catch { Show-UiError $_ 'Could not save tags' } })
$script:AsPlayer.Add_MediaOpened({
    try {
        if ($script:AsPlayer.NaturalDuration.HasTimeSpan) {
            $d = $script:AsPlayer.NaturalDuration.TimeSpan.TotalSeconds
            if ($d -gt 0) {
                $script:AsDuration = $d
                $script:AsSeekSlider.Maximum = $d
                $script:AsRangeStartSlider.Maximum = $d
                $script:AsRangeEndSlider.Maximum = $d
                $script:AsTotalTimeText.Text = Format-ShortTime $d
            }
        }
    } catch { }
})
$script:AsPlayer.Add_MediaEnded({ $script:AsIsPlaying = $false; $script:AsPlayPauseIcon.Text = [char]0xE768 })
$script:AsPlayPauseBtn.Add_Click({
    if (-not $script:AsPlayer.Source) { Set-Status 'Open an audio file first.'; return }
    if ($script:AsIsPlaying) {
        $script:AsPlayer.Pause(); $script:AsIsPlaying = $false; $script:AsPlayPauseIcon.Text = [char]0xE768
    } else {
        $script:AsPlayer.Play(); $script:AsIsPlaying = $true; $script:AsPlayPauseIcon.Text = [char]0xE769
    }
})
$script:AsMuteBtn.Add_Click({
    $script:AsPlayer.IsMuted = -not $script:AsPlayer.IsMuted
    $script:AsMuteIcon.Text = if ($script:AsPlayer.IsMuted) { [char]0xE74F } else { [char]0xE767 }
})
$script:AsSeekSlider.Add_PreviewMouseLeftButtonDown({ $script:AsIsDraggingSeek = $true })
$script:AsSeekSlider.Add_PreviewMouseLeftButtonUp({
    $script:AsIsDraggingSeek = $false
    $sec = [double]$script:AsSeekSlider.Value
    $script:AsCurrentTimeText.Text = Format-ShortTime $sec
    if ($script:AsPlayer.Source) { try { $script:AsPlayer.Position = [TimeSpan]::FromSeconds($sec) } catch { } }
})
$script:AsSeekSlider.Add_ValueChanged({
    if ($script:AsSuppressSliderSync) { return }
    $script:AsCurrentTimeText.Text = Format-ShortTime ([double]$script:AsSeekSlider.Value)
})
$script:AsPlusTrimBtn.Add_Click({
    $maxD = if ($script:AsDuration -gt 0) { $script:AsDuration } else { 300.0 }
    if ($script:AsSeekSlider.Maximum -lt 1) {
        $script:AsSeekSlider.Maximum = $maxD; $script:AsRangeStartSlider.Maximum = $maxD; $script:AsRangeEndSlider.Maximum = $maxD
    }
    $s = [double]$script:AsSeekSlider.Value
    $e = [math]::Min($maxD, $s + [math]::Min(30.0, [math]::Max(5.0, $maxD * 0.2)))
    if ($e -le $s) { $s = [math]::Max(0.0, $maxD - 10.0); $e = $maxD }
    $script:AsSuppressSliderSync = $true
    $script:AsRangeStartSlider.Value = $s; $script:AsRangeEndSlider.Value = $e
    $script:AsRangeStartBox.Text = Format-ShortTime $s; $script:AsRangeEndBox.Text = Format-ShortTime $e
    $script:AsSuppressSliderSync = $false
    $script:AsTrimDurBadge.Text = 'Clip length: ' + (Format-ShortTime ($e - $s))
    $script:AsTrimEditorCard.Visibility = 'Visible'
})
$script:AsRangeStartSlider.Add_ValueChanged({
    if ($script:AsSuppressSliderSync) { return }
    $v = [double]$script:AsRangeStartSlider.Value
    $script:AsSuppressSliderSync = $true
    $script:AsRangeStartBox.Text = Format-ShortTime $v
    if ($v -ge $script:AsRangeEndSlider.Value) {
        $ne = [math]::Min($script:AsRangeEndSlider.Maximum, $v + 1)
        $script:AsRangeEndSlider.Value = $ne; $script:AsRangeEndBox.Text = Format-ShortTime $ne
    }
    $script:AsSuppressSliderSync = $false
    $ev = [double]$script:AsRangeEndSlider.Value
    $script:AsTrimDurBadge.Text = if ($ev -gt $v) { 'Clip length: ' + (Format-ShortTime ($ev - $v)) } else { 'End must be after Start' }
})
$script:AsRangeEndSlider.Add_ValueChanged({
    if ($script:AsSuppressSliderSync) { return }
    $v = [double]$script:AsRangeEndSlider.Value
    $script:AsSuppressSliderSync = $true
    $script:AsRangeEndBox.Text = Format-ShortTime $v
    if ($v -le $script:AsRangeStartSlider.Value) {
        $ns = [math]::Max(0, $v - 1)
        $script:AsRangeStartSlider.Value = $ns; $script:AsRangeStartBox.Text = Format-ShortTime $ns
    }
    $script:AsSuppressSliderSync = $false
    $sv = [double]$script:AsRangeStartSlider.Value
    $script:AsTrimDurBadge.Text = if ($v -gt $sv) { 'Clip length: ' + (Format-ShortTime ($v - $sv)) } else { 'End must be after Start' }
})
$script:AsSetInBtn.Add_Click({
    $sec = [double]$script:AsSeekSlider.Value
    $script:AsSuppressSliderSync = $true
    $script:AsRangeStartSlider.Value = $sec; $script:AsRangeStartBox.Text = Format-ShortTime $sec
    $script:AsSuppressSliderSync = $false
})
$script:AsSetOutBtn.Add_Click({
    $sec = [double]$script:AsSeekSlider.Value
    $script:AsSuppressSliderSync = $true
    $script:AsRangeEndSlider.Value = $sec; $script:AsRangeEndBox.Text = Format-ShortTime $sec
    $script:AsSuppressSliderSync = $false
})
$script:AsTrimCancelBtn.Add_Click({ $script:AsTrimEditorCard.Visibility = 'Collapsed' })
$script:AsTrimPreviewBtn.Add_Click({
    try {
        $s = Convert-TrimTimeToSeconds ([string]$script:AsRangeStartBox.Text) 'Start'
        if ($null -ne $s -and $script:AsPlayer.Source) {
            $script:AsPlayer.Position = [TimeSpan]::FromSeconds([double]$s)
            $script:AsPlayer.Play(); $script:AsIsPlaying = $true; $script:AsPlayPauseIcon.Text = [char]0xE769
        }
    } catch { }
})
$script:AsTrimConfirmBtn.Add_Click({
    try {
        $s = Convert-TrimTimeToSeconds ([string]$script:AsRangeStartBox.Text) 'Start'
        $e = Convert-TrimTimeToSeconds ([string]$script:AsRangeEndBox.Text) 'End'
        if ($null -eq $s) { $s = 0.0 }
        if ($null -eq $e -or $e -le $s) { Set-Status 'End time must be later than Start time.'; return }
        $clip = New-Object MpvYoutubeDownloader.TrimClip
        $clip.StartSeconds = [double]$s; $clip.EndSeconds = [double]$e
        $clip.StartFormatted = Format-ShortTime ([double]$s); $clip.EndFormatted = Format-ShortTime ([double]$e)
        $clip.RangeText = ('{0} - {1}' -f $clip.StartFormatted, $clip.EndFormatted)
        $clip.DurationText = Format-ShortTime ([double]($e - $s))
        $script:AsTrimClips.Add($clip)
        Update-AsTrimSummary
        $script:AsTrimEditorCard.Visibility = 'Collapsed'
        Set-Status ('Added audio Clip {0} ({1})!' -f $script:AsTrimClips.Count, $clip.RangeText)
    } catch { Set-Status ('Invalid trim range: ' + $_.Exception.Message) }
})
$script:AsClearClipsBtn.Add_Click({ $script:AsTrimClips.Clear(); Update-AsTrimSummary })
$script:AsTrimClipsList.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($sender, $e)
    $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
    if (-not $btn) { return }
    $clip = $btn.Tag
    if (-not ($clip -is [MpvYoutubeDownloader.TrimClip])) { return }
    if ($btn.Uid -eq 'Play') {
        if ($script:AsPlayer.Source) {
            $script:AsPlayer.Position = [TimeSpan]::FromSeconds($clip.StartSeconds)
            $script:AsPlayer.Play(); $script:AsIsPlaying = $true; $script:AsPlayPauseIcon.Text = [char]0xE769
        }
    } elseif ($btn.Uid -eq 'Remove') {
        [void]$script:AsTrimClips.Remove($clip); Update-AsTrimSummary
    }
})
$script:AsExportMergeBtn.Add_Click({ try { Export-MergedAudioClips } catch { Show-UiError $_ 'Export merge failed' } })

$script:PauseResumeButton.Add_Click({ try { Invoke-PauseOrResume } catch { Show-UiError $_ 'Pause/Resume error' } })
$script:RetryButton.Add_Click({ try { Invoke-RetryLast } catch { Show-UiError $_ 'Retry error' } })

$script:HistFilterAll.Add_Checked({ $script:HistoryFilter = 'All'; Refresh-HistoryView })
$script:HistFilterCompleted.Add_Checked({ $script:HistoryFilter = 'Completed'; Refresh-HistoryView })
$script:HistFilterPaused.Add_Checked({ $script:HistoryFilter = 'Paused'; Refresh-HistoryView })
$script:HistFilterFailed.Add_Checked({ $script:HistoryFilter = 'Failed'; Refresh-HistoryView })
$script:ClearHistoryButton.Add_Click({
    $script:HistoryItems.Clear()
    Save-DownloadHistory
    Refresh-HistoryView
    Set-Status 'History cleared.'
})

$script:HistoryList.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($sender, $e)
    $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
    if (-not $btn) { return }
    $item = $btn.Tag
    if (-not ($item -is [MpvYoutubeDownloader.HistoryItem])) { return }
    if ($btn.Uid -eq 'DeleteItem') {
        [void]$script:HistoryItems.Remove($item)
        Save-DownloadHistory
        Refresh-HistoryView
    } elseif ($btn.Uid -eq 'OpenItem') {
        if (-not [string]::IsNullOrWhiteSpace($item.Folder) -and (Test-Path -LiteralPath $item.Folder -PathType Container)) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList $item.Folder
        } else { Set-Status 'Folder no longer exists.' }
    } elseif ($btn.Uid -eq 'RetryItem') {
        if ($script:CurrentProcess) { Set-Status 'Wait for the current operation to finish first.'; return }
        if ($item.JobArguments -and $item.JobArguments.Count -gt 0) {
            $script:Jobs = @([pscustomobject]@{ Label = $item.FormatLabel; Arguments = [string[]]$item.JobArguments })
            $script:JobIndex = 1
            $script:ActiveDownloadFolder = $item.Folder
            $script:Url = $item.Url
            $script:ActiveHistoryItem = $item
            $item.Status = 'Downloading'
            $item.CanRetry = $false
            Save-DownloadHistory
            Refresh-HistoryView
            Set-UiBusy $true
            Start-CurrentDownloadJob
            Update-DockActionButtons
            Set-Status ($(if ($item.ActionLabel -eq 'Resume') { 'Resuming: ' } else { 'Retrying: ' }) + $item.Title)
        } elseif (-not [string]::IsNullOrWhiteSpace($item.Url)) {
            $script:UrlBox.Text = $item.Url
            $script:NavStudio.IsChecked = $true
            Show-MainStudioView
            Start-MetadataRequest
        }
    }
})

# Frameless window chrome controls
$script:TitleBarDrag.Add_MouseLeftButtonDown({
    param($s, $e)
    try {
        if ($e.ClickCount -eq 2) {
            $script:Window.WindowState = if ($script:Window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }
        } else {
            $script:Window.DragMove()
        }
    } catch { }
})
$script:WinMinBtn.Add_Click({ $script:Window.WindowState = 'Minimized' })
$script:WinMaxBtn.Add_Click({
    $script:Window.WindowState = if ($script:Window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }
})
$script:WinCloseBtn.Add_Click({ try { Cancel-Or-Close } catch { } })

# Hero Watch button & Quick Mode segmented pills
$script:HeroOnlinePreviewBtn.Add_Click({ Open-OnlinePreviewPlayer })
$script:ModeVideoBtn.Add_Checked({
    try {
        if ($script:VideoQualityBox -and $script:VideoQualityBox.Items.Count -gt 1 -and $script:VideoQualityBox.SelectedIndex -eq 0) {
            $script:VideoQualityBox.SelectedIndex = 1
        }
    } catch { }
})
$script:ModeAudioBtn.Add_Checked({
    try {
        if ($script:VideoQualityBox -and $script:VideoQualityBox.Items.Count -gt 0) {
            $script:VideoQualityBox.SelectedIndex = 0
        }
    } catch { }
})

# Tabbed Audio / Subtitles / Lyrics switcher
$script:TabAudioBtn.Add_Checked({
    if ($script:AudioTabPanel) { $script:AudioTabPanel.Visibility = 'Visible' }
    if ($script:SubsTabPanel) { $script:SubsTabPanel.Visibility = 'Collapsed' }
    if ($script:LyricsTabPanel) { $script:LyricsTabPanel.Visibility = 'Collapsed' }
})
$script:TabSubsBtn.Add_Checked({
    if ($script:AudioTabPanel) { $script:AudioTabPanel.Visibility = 'Collapsed' }
    if ($script:SubsTabPanel) { $script:SubsTabPanel.Visibility = 'Visible' }
    if ($script:LyricsTabPanel) { $script:LyricsTabPanel.Visibility = 'Collapsed' }
})
$script:TabLyricsBtn.Add_Checked({
    if ($script:AudioTabPanel) { $script:AudioTabPanel.Visibility = 'Collapsed' }
    if ($script:SubsTabPanel) { $script:SubsTabPanel.Visibility = 'Collapsed' }
    if ($script:LyricsTabPanel) { $script:LyricsTabPanel.Visibility = 'Visible' }
})

$script:BackToStudioButton.Add_Click({ $script:NavStudio.IsChecked = $true; Show-MainStudioView })
$script:VsTrimOpenLocalBtn.Add_Click({ try { Open-LocalVideoForTrim } catch { Show-UiError $_ 'Could not open local video' } })
$script:VsTrimExportLocalBtn.Add_Click({ try { Export-MergedLocalVideoClips } catch { Show-UiError $_ 'Could not export local video' } })
$script:MainOpenTrimBtn.Add_Click({ $script:NavVideo.IsChecked = $true; Show-TrimStudioView })
$script:MainClearTrimBtn.Add_Click({ $script:TrimClips.Clear(); Update-TrimSummary })

# Trim Studio Player & Timeline handlers
$script:TrimPlayer.Add_MediaOpened({
    try {
        if ($script:TrimPlayer.NaturalDuration.HasTimeSpan) {
            $dur = $script:TrimPlayer.NaturalDuration.TimeSpan.TotalSeconds
            if ($dur -gt 0) {
                $script:TrimDuration = $dur
                $script:TrimSeekSlider.Maximum = $dur
                $script:TrimRangeStartSlider.Maximum = $dur
                $script:TrimRangeEndSlider.Maximum = $dur
                $script:TrimTotalTimeText.Text = Format-ShortTime $dur
            }
        }
        $script:TrimPlayerOverlay.Visibility = 'Collapsed'
    } catch { }
})
$script:TrimPlayer.Add_MediaFailed({
    param($s, $e)
    try {
        $script:TrimIsPlaying = $false
        if ($script:TrimPlayPauseIcon) { $script:TrimPlayPauseIcon.Text = [char]0xE768 }
        if ($script:TrimPlayerOverlay) { $script:TrimPlayerOverlay.Visibility = 'Visible' }
        if ($script:TrimPlayerStatus) { $script:TrimPlayerStatus.Text = 'Preview codec unavailable — you can still trim using the timeline sliders.' }
        if ($e -and $e.ErrorException) { Write-Diagnostic ('MediaElement failed: ' + $e.ErrorException.Message) }
    } catch { }
})
$script:TrimPlayer.Add_MediaEnded({
    $script:TrimIsPlaying = $false
    $script:TrimPlayPauseIcon.Text = [char]0xE768
})

$script:TrimOnlinePreviewButton.Add_Click({ Open-OnlinePreviewPlayer })
$script:TrimLocalPreviewButton.Add_Click({
    if ($script:TrimLocalVideoPath -and (Test-Path -LiteralPath $script:TrimLocalVideoPath -PathType Leaf)) {
        $script:TrimPlayerNeedsLoad = $false
        Open-LocalTrimPlayback $script:TrimLocalVideoPath
        return
    }
    $script:TrimStreamFailedForUrl = ''
    Start-TrimStreamFetch
})

$script:TrimPlayPauseButton.Add_Click({
    try {
        if (-not $script:TrimPlayer.Source) {
            if ($script:TrimLocalVideoPath -and (Test-Path -LiteralPath $script:TrimLocalVideoPath -PathType Leaf)) {
                $script:TrimPlayerNeedsLoad = $false
                Open-LocalTrimPlayback $script:TrimLocalVideoPath
                return
            }
            Open-OnlinePreviewPlayer
            return
        }
        if ($script:TrimIsPlaying) {
            $script:TrimPlayer.Pause()
            $script:TrimIsPlaying = $false
            $script:TrimPlayPauseIcon.Text = [char]0xE768
        } else {
            $script:TrimPlayer.Play()
            $script:TrimIsPlaying = $true
            $script:TrimPlayPauseIcon.Text = [char]0xE769
        }
    } catch { Show-UiError $_ 'Playback error' }
})

$script:TrimMuteButton.Add_Click({
    $script:TrimPlayer.IsMuted = -not $script:TrimPlayer.IsMuted
    $script:TrimMuteIcon.Text = if ($script:TrimPlayer.IsMuted) { [char]0xE74F } else { [char]0xE767 }
})

$script:TrimSeekSlider.Add_PreviewMouseLeftButtonDown({
    $script:TrimIsDraggingSeek = $true
})
$script:TrimSeekSlider.Add_PreviewMouseLeftButtonUp({
    $script:TrimIsDraggingSeek = $false
    $sec = [double]$script:TrimSeekSlider.Value
    $script:TrimCurrentTimeText.Text = Format-ShortTime $sec
    if ($script:TrimPlayer.Source) {
        try { $script:TrimPlayer.Position = [TimeSpan]::FromSeconds($sec) } catch { }
    }
})
$script:TrimSeekSlider.Add_ValueChanged({
    if ($script:TrimSuppressSliderSync) { return }
    $sec = [double]$script:TrimSeekSlider.Value
    $script:TrimCurrentTimeText.Text = Format-ShortTime $sec
    if (-not $script:TrimIsDraggingSeek -and $script:TrimPlayer.Source) {
        try { $script:TrimPlayer.Position = [TimeSpan]::FromSeconds($sec) } catch { }
    }
})

$script:TrimPlusButton.Add_Click({
    $maxDur = if ($script:TrimDuration -gt 0) { $script:TrimDuration } else { 600.0 }
    if ($script:TrimSeekSlider.Maximum -lt 1) {
        $script:TrimSeekSlider.Maximum = $maxDur
        $script:TrimRangeStartSlider.Maximum = $maxDur
        $script:TrimRangeEndSlider.Maximum = $maxDur
    }
    $start = [double]$script:TrimSeekSlider.Value
    $end = [math]::Min($maxDur, $start + [math]::Min(30.0, [math]::Max(5.0, $maxDur * 0.15)))
    if ($end -le $start) { $start = [math]::Max(0.0, $maxDur - 10.0); $end = $maxDur }
    $script:TrimSuppressSliderSync = $true
    $script:TrimRangeStartSlider.Value = $start
    $script:TrimRangeEndSlider.Value = $end
    $script:TrimRangeStartBox.Text = Format-ShortTime $start
    $script:TrimRangeEndBox.Text = Format-ShortTime $end
    $script:TrimSuppressSliderSync = $false
    Update-TrimEditorDurationBadge
    $script:TrimEditorCard.Visibility = 'Visible'
})

$script:TrimRangeStartSlider.Add_ValueChanged({
    if ($script:TrimSuppressSliderSync) { return }
    $val = [double]$script:TrimRangeStartSlider.Value
    $script:TrimSuppressSliderSync = $true
    $script:TrimRangeStartBox.Text = Format-ShortTime $val
    if ($val -ge $script:TrimRangeEndSlider.Value) {
        $newEnd = [math]::Min($script:TrimRangeEndSlider.Maximum, $val + 1)
        $script:TrimRangeEndSlider.Value = $newEnd
        $script:TrimRangeEndBox.Text = Format-ShortTime $newEnd
    }
    $script:TrimSuppressSliderSync = $false
    $endVal = [double]$script:TrimRangeEndSlider.Value
    $script:TrimEditorDurationBadge.Text = if ($endVal -gt $val) { 'Clip length: ' + (Format-ShortTime ($endVal - $val)) } else { 'End must be after Start' }
})
$script:TrimRangeStartSlider.Add_PreviewMouseLeftButtonUp({
    if ($script:TrimPlayer.Source) {
        try { $script:TrimPlayer.Position = [TimeSpan]::FromSeconds([double]$script:TrimRangeStartSlider.Value) } catch { }
    }
})

$script:TrimRangeEndSlider.Add_ValueChanged({
    if ($script:TrimSuppressSliderSync) { return }
    $val = [double]$script:TrimRangeEndSlider.Value
    $script:TrimSuppressSliderSync = $true
    $script:TrimRangeEndBox.Text = Format-ShortTime $val
    if ($val -le $script:TrimRangeStartSlider.Value) {
        $newStart = [math]::Max(0, $val - 1)
        $script:TrimRangeStartSlider.Value = $newStart
        $script:TrimRangeStartBox.Text = Format-ShortTime $newStart
    }
    $script:TrimSuppressSliderSync = $false
    $startVal = [double]$script:TrimRangeStartSlider.Value
    $script:TrimEditorDurationBadge.Text = if ($val -gt $startVal) { 'Clip length: ' + (Format-ShortTime ($val - $startVal)) } else { 'End must be after Start' }
})

$script:TrimRangeStartBox.Add_TextChanged({ if (-not $script:TrimSuppressSliderSync) { Update-TrimEditorDurationBadge } })
$script:TrimRangeEndBox.Add_TextChanged({ if (-not $script:TrimSuppressSliderSync) { Update-TrimEditorDurationBadge } })

$script:TrimSetInButton.Add_Click({
    $sec = [double]$script:TrimSeekSlider.Value
    $script:TrimSuppressSliderSync = $true
    $script:TrimRangeStartSlider.Value = $sec
    $script:TrimRangeStartBox.Text = Format-ShortTime $sec
    $script:TrimSuppressSliderSync = $false
    Update-TrimEditorDurationBadge
})
$script:TrimSetOutButton.Add_Click({
    $sec = [double]$script:TrimSeekSlider.Value
    $script:TrimSuppressSliderSync = $true
    $script:TrimRangeEndSlider.Value = $sec
    $script:TrimRangeEndBox.Text = Format-ShortTime $sec
    $script:TrimSuppressSliderSync = $false
    Update-TrimEditorDurationBadge
})

$script:TrimEditorPreviewButton.Add_Click({
    try {
        $s = Convert-TrimTimeToSeconds ([string]$script:TrimRangeStartBox.Text) 'Start'
        if ($null -ne $s -and $script:TrimPlayer.Source) {
            $script:TrimPlayer.Position = [TimeSpan]::FromSeconds([double]$s)
            $script:TrimPlayer.Play()
            $script:TrimIsPlaying = $true
            $script:TrimPlayPauseIcon.Text = [char]0xE769
        }
    } catch { Set-Status 'Enter a valid Start time to preview.' }
})

$script:TrimEditorCancelButton.Add_Click({
    $script:TrimEditorCard.Visibility = 'Collapsed'
})

$script:TrimConfirmButton.Add_Click({
    try {
        $s = Convert-TrimTimeToSeconds ([string]$script:TrimRangeStartBox.Text) 'Start'
        $e = Convert-TrimTimeToSeconds ([string]$script:TrimRangeEndBox.Text) 'End'
        if ($null -eq $s) { $s = 0.0 }
        if ($null -eq $e -or $e -le $s) {
            Set-Status 'End time must be later than Start time.'
            return
        }
        $clip = New-Object MpvYoutubeDownloader.TrimClip
        $clip.StartSeconds = [double]$s
        $clip.EndSeconds = [double]$e
        $clip.StartFormatted = Format-ShortTime ([double]$s)
        $clip.EndFormatted = Format-ShortTime ([double]$e)
        $clip.RangeText = ('{0} - {1}' -f $clip.StartFormatted, $clip.EndFormatted)
        $clip.DurationText = Format-ShortTime ([double]($e - $s))
        $script:TrimClips.Add($clip)
        Update-TrimSummary
        $script:TrimEditorCard.Visibility = 'Collapsed'
        Set-Status ('Added Clip {0} ({1}) to merged timeline.' -f $script:TrimClips.Count, $clip.RangeText)
    } catch {
        Set-Status ('Invalid trim range: ' + $_.Exception.Message)
    }
})

$script:TrimClearAllClipsButton.Add_Click({
    $script:TrimClips.Clear()
    Update-TrimSummary
    Set-Status 'Cleared all trim clips.'
})

$script:TrimClipsList.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($sender, $e)
    $btn = $e.OriginalSource -as [System.Windows.Controls.Button]
    if (-not $btn) { return }
    $clip = $btn.Tag
    if (-not ($clip -is [MpvYoutubeDownloader.TrimClip])) { return }
    if ($btn.Uid -eq 'Play') {
        $script:TrimSuppressSliderSync = $true
        $script:TrimSeekSlider.Value = [math]::Min($script:TrimSeekSlider.Maximum, $clip.StartSeconds)
        $script:TrimCurrentTimeText.Text = Format-ShortTime $clip.StartSeconds
        $script:TrimSuppressSliderSync = $false
        if ($script:TrimPlayer.Source) {
            try {
                $script:TrimPlayer.Position = [TimeSpan]::FromSeconds($clip.StartSeconds)
                $script:TrimPlayer.Play()
                $script:TrimIsPlaying = $true
                $script:TrimPlayPauseIcon.Text = [char]0xE769
            } catch { }
        }
    } elseif ($btn.Uid -eq 'Remove') {
        [void]$script:TrimClips.Remove($clip)
        Update-TrimSummary
    }
})

$script:ClearUrlButton.Add_Click({
    $script:UrlBox.Text = ''
    $script:UrlBox.Focus()
})

$script:ClearStudioButton.Add_Click({
    if ($script:CurrentProcess) {
        Set-Status 'Stop or cancel the active download before clearing.'
        return
    }
    $script:UrlBox.Text = ''
    $script:Url = ''
    $script:SourceMusicUrl = ''
    $script:SourceTrack = $null
    $script:MatchedYouTubeTitle = ''
    $script:PausedState = $null
    $script:RetryState = $null
    $script:LastLyricsText = ''
    $script:ThumbnailLoadedForUrl = ''
    Reset-MetadataView
    $script:ProgressBar.Value = 0
    Set-ProgressIndeterminate $false
    if ($script:LyricsStatusText) {
        $script:LyricsStatusText.Text = 'Saved next to your downloaded file.'
        $script:LyricsStatusText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'MutedBrush')
    }
    Update-DockActionButtons
    Set-Status 'Studio cleared — ready for a new link!'
    $script:UrlBox.Focus()
})

$script:PasteButton.Add_Click({
    try {
        if ([System.Windows.Clipboard]::ContainsText()) {
            $script:UrlBox.Text = [System.Windows.Clipboard]::GetText().Trim()
            $script:UrlBox.Focus()
            $script:UrlBox.CaretIndex = $script:UrlBox.Text.Length
        }
    } catch { Show-UiError $_ 'Could not read clipboard' }
})

$script:UrlBox.Add_KeyDown({
    if ($_.Key -eq [System.Windows.Input.Key]::Enter) {
        $_.Handled = $true
        try { Start-MetadataRequest } catch { Show-UiError $_ 'Refresh failed' }
    }
})

$script:RefreshButton.Add_Click({ try { Start-MetadataRequest } catch { Show-UiError $_ 'Refresh failed' } })
$script:CheckUpdateButton.Add_Click({ try { Start-YtDlpUpdate } catch { Set-ProgressIndeterminate $false; Set-UiBusy $false; Show-UiError $_ 'Update failed' } })
$script:CheckAppUpdateButton.Add_Click({ try { Start-AppUpdateCheck } catch { Set-ProgressIndeterminate $false; Set-UiBusy $false; Show-UiError $_ 'App update check failed' } })
$script:OpenAppReleaseButton.Add_Click({
    try {
        $u = if ($script:LatestAppReleaseUrl) { $script:LatestAppReleaseUrl } else { $script:AppRepoReleasesPage }
        Start-Process -FilePath $u
    } catch { Show-UiError $_ 'Could not open release page' }
})
$script:CheckFfmpegUpdateButton.Add_Click({ try { Start-FfmpegUpdate } catch { Set-ProgressIndeterminate $false; Set-UiBusy $false; Show-UiError $_ 'FFmpeg update failed' } })
$script:ChannelProfileButton.Add_Click({
    try {
        if (-not [string]::IsNullOrWhiteSpace($script:ChannelUrl) -and $script:ChannelUrl -match '^https?://') {
            Start-Process -FilePath $script:ChannelUrl
        }
    } catch { Show-UiError $_ 'Could not open channel/uploader profile' }
})
$script:DownloadButton.Add_Click({
    try {
        if ($script:TrimStudioView -and $script:TrimStudioView.Visibility -eq 'Visible' -and $script:VsFilePath -and (Test-Path -LiteralPath $script:VsFilePath -PathType Leaf)) {
            Start-VsSaveAllInOne
            return
        }
        if ($script:AudioStudioView -and $script:AudioStudioView.Visibility -eq 'Visible' -and $script:AsFilePath -and (Test-Path -LiteralPath $script:AsFilePath -PathType Leaf)) {
            if ($script:AsTrimPanel -and $script:AsTrimPanel.Visibility -eq 'Visible' -and $script:AsTrimClips.Count -gt 0) {
                Export-MergedLocalAudioClips
            } else {
                Save-AudioTagsAndCover
            }
            return
        }
        Start-SelectedDownload
    } catch { Set-UiBusy $false; Show-UiError $_ 'Download & Save error' }
})
$script:DownloadThumbnailCheck.Add_Checked({ try { Update-OutputControls } catch { } })
$script:DownloadThumbnailCheck.Add_Unchecked({ try { Update-OutputControls } catch { } })
$script:DownloadProfileImageCheck.Add_Checked({ try { Update-OutputControls } catch { } })
$script:DownloadProfileImageCheck.Add_Unchecked({ try { Update-OutputControls } catch { } })
$script:DownloadLyricsCheck.Add_Checked({ try { Update-LyricsControls } catch { } })
$script:DownloadLyricsCheck.Add_Unchecked({ try { Update-LyricsControls } catch { } })
$script:EmbedLyricsCheck.Add_Checked({ try { Update-LyricsControls } catch { } })
$script:EmbedLyricsCheck.Add_Unchecked({ try { Update-LyricsControls } catch { } })
$script:QuickThumbDownloadBtn.Add_Click({ try { Start-QuickAssetDownload -AssetKind 'thumb' } catch { Show-UiError $_ 'Could not download thumbnail' } })
$script:QuickAvatarDownloadBtn.Add_Click({ try { Start-QuickAssetDownload -AssetKind 'avatar' } catch { Show-UiError $_ 'Could not download avatar' } })
$script:QuickSubDownloadBtn.Add_Click({ try { Start-QuickAssetDownload -AssetKind 'subs' } catch { Show-UiError $_ 'Could not download subtitles' } })
$script:BrowseOutputButton.Add_Click({ try { Browse-OutputFolder } catch { Show-UiError $_ 'Could not choose output folder' } })
$script:OpenFolderButton.Add_Click({
    try {
        $folder = $script:OutputFolderBox.Text.Trim()
        if (Test-Path -LiteralPath $folder -PathType Container) { Start-Process -FilePath 'explorer.exe' -ArgumentList $folder }
        else { Set-Status 'Output folder does not exist yet.' }
    } catch { Show-UiError $_ 'Could not open folder' }
})
$script:CancelCloseButton.Add_Click({ try { Cancel-Or-Close } catch { Show-UiError $_ 'Could not close or cancel' } })
$script:ToggleLogButton.Add_Click({
    if ($script:LogDrawer.Visibility -eq 'Collapsed') { $script:LogDrawer.Visibility = 'Visible' }
    else { $script:LogDrawer.Visibility = 'Collapsed' }
})
$script:ClearLogButton.Add_Click({ $script:LogBox.Clear() })

$script:AudioSelectAllButton.Add_Click({
    try {
        $script:SuppressAudioCheckSync = $true
        $script:AudioNoAudioCheck.IsChecked = $false
        foreach ($item in $script:AudioItems) { $item.IsChecked = $true }
    } catch { Show-UiError $_ 'Could not select audio tracks' }
    finally { $script:SuppressAudioCheckSync = $false }
})
$script:AudioClearButton.Add_Click({
    try {
        $script:SuppressAudioCheckSync = $true
        foreach ($item in $script:AudioItems) { $item.IsChecked = $false }
        $script:AudioNoAudioCheck.IsChecked = $true
    } catch { Show-UiError $_ 'Could not clear audio selection' }
    finally { $script:SuppressAudioCheckSync = $false }
})
$script:AudioNoAudioCheck.Add_Checked({
    try {
        $script:SuppressAudioCheckSync = $true
        foreach ($item in $script:AudioItems) { $item.IsChecked = $false }
    } catch { Show-UiError $_ 'Could not change audio selection' }
    finally { $script:SuppressAudioCheckSync = $false }
})

$script:SubtitleSelectAllButton.Add_Click({
    try { foreach ($item in $script:SubtitleItems) { $item.IsChecked = $true } }
    catch { Show-UiError $_ 'Could not select subtitles' }
})
$script:SubtitleClearButton.Add_Click({
    try { foreach ($item in $script:SubtitleItems) { $item.IsChecked = $false } }
    catch { Show-UiError $_ 'Could not clear subtitles' }
})

$script:VideoQualityBox.Add_SelectionChanged({
    try {
        Update-OutputControls
        $sel = $script:VideoQualityBox.SelectedItem
        if ($sel -and $script:ModeAudioBtn -and $script:ModeVideoBtn) {
            if ([bool]$sel.IsNoVideo) { $script:ModeAudioBtn.IsChecked = $true }
            else { $script:ModeVideoBtn.IsChecked = $true }
        }
    } catch { Show-UiError $_ 'Could not update output settings' }
})
$script:AudioFormatBox.Add_SelectionChanged({
    try { Update-OutputControls } catch { Show-UiError $_ 'Could not update audio quality' }
})

$script:UiTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:UiTimer.Interval = [TimeSpan]::FromMilliseconds(100)
$script:UiTimer.Add_Tick({ Handle-UiTimerTick })
$script:UiTimer.Start()

$script:Window.Add_ContentRendered({
    try {
        Remove-YtDlpOldFiles
        if (-not [string]::IsNullOrWhiteSpace($script:UrlBox.Text)) { Start-MetadataRequest }
        else {
            Set-Status $script:ReadyStatus
            Start-YtDlpVersionCheck
Start-FfmpegVersionCheck
Update-OutputControls
Update-LyricsControls
try {
    $appIconPng = Join-Path $PSScriptRoot 'tubemon-icon.png'
    if (Test-Path -LiteralPath $appIconPng -PathType Leaf) {
        $iconBytes = [System.IO.File]::ReadAllBytes($appIconPng)
        $iconMs = New-Object System.IO.MemoryStream(,$iconBytes)
        $iconBmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $iconBmp.BeginInit()
        $iconBmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $iconBmp.StreamSource = $iconMs
        $iconBmp.EndInit()
        $iconBmp.Freeze()
        $iconMs.Dispose()
        $script:Window.Icon = $iconBmp
        $imgEl = $script:Window.FindName('AppLogoImage')
        $fbEl = $script:Window.FindName('AppLogoFallback')
        if ($imgEl) { $imgEl.Source = $iconBmp }
        if ($fbEl) { $fbEl.Visibility = 'Collapsed' }
    }
} catch { Write-Diagnostic ('Could not load custom TubeMon logo: ' + $_.Exception.Message) }
if (-not (Test-Path -LiteralPath $script:YtDlp -PathType Leaf) -or -not (Test-Path -LiteralPath $script:Ffmpeg -PathType Leaf)) {
    Set-Status 'Missing yt-dlp.exe or ffmpeg.exe — open Settings -> Check & Update to download.'
}
        }
    } catch { Show-UiError $_ 'Could not initialize downloader' }
})
$script:Window.Add_Closing({
    if ($script:CurrentProcess) {
        $_.Cancel = $true
        Set-Status 'An operation is running. Click Cancel before closing.'
    }
})
$script:Window.Add_Closed({
    Write-Diagnostic 'Downloader WPF window closed.'
    try { $script:UiTimer.Stop() } catch { }
})

$script:Window.Dispatcher.Add_UnhandledException({
    param($sender, $eventArgs)
    try {
        $ex = $eventArgs.Exception
        Write-Diagnostic ('Unhandled WPF dispatcher error: ' + $ex.ToString())
        Set-Status ('Error: ' + $ex.Message)
        Write-Log ('Error: ' + $ex.Message)
        $eventArgs.Handled = $true
    } catch { }
})

try {
    Update-OutputControls
    # Set unique AppUserModelID + Win32 & WPF multi-res icon BEFORE ShowDialog so taskbar shows TubeMon TM logo (not PowerShell!)
    try {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class TubeMonTaskbar {
    [DllImport("shell32.dll", SetLastError = true)]
    public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string AppID);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern IntPtr SendMessage(IntPtr hWnd, int Msg, IntPtr wParam, IntPtr lParam);
}
"@ -ErrorAction SilentlyContinue
        [void][TubeMonTaskbar]::SetCurrentProcessExplicitAppUserModelID('TubeMon.Studio.App')
    } catch { }
    $appIcoPath = Join-Path $PSScriptRoot 'tubemon.ico'
    if (Test-Path -LiteralPath $appIcoPath -PathType Leaf) {
        try {
            $script:Window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri($appIcoPath, [System.UriKind]::Absolute)))
        } catch { }
        $script:Window.Add_SourceInitialized({
            try {
                Add-Type -AssemblyName System.Drawing
                $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($script:Window)).Handle
                $icoObj = New-Object System.Drawing.Icon($appIcoPath)
                [void][TubeMonTaskbar]::SendMessage($hwnd, 0x0080, [IntPtr]0, $icoObj.Handle) # ICON_SMALL
                [void][TubeMonTaskbar]::SendMessage($hwnd, 0x0080, [IntPtr]1, $icoObj.Handle) # ICON_BIG
            } catch { }
        })
    }
    [void]$script:Window.ShowDialog()
} catch {
    Write-Diagnostic ('ShowDialog exception detail: ' + $_.ToString() + ' | ' + [string]$_.ScriptStackTrace)
    Show-UiError $_ 'Downloader window error'
    [System.Windows.MessageBox]::Show([string]$_.Exception.Message, 'TubeMon', 'OK', 'Error') | Out-Null
} finally {
    if ($script:CurrentProcess) { try { $script:CurrentProcess.Kill(); $script:CurrentProcess.Dispose() } catch { } }
    Stop-TrimPlayer
    Stop-AudioStudioPlayer
    Remove-TrimPreviewFile
    Clear-ThumbnailPreviewImage
    Remove-MergeTempFiles
    if ($script:UiTimer) { try { $script:UiTimer.Stop() } catch { } }
}
