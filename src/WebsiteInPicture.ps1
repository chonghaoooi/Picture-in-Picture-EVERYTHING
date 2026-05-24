param(
    [string]$Url,
    [switch]$SelfTest
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class WebsiteInPictureNative
{
    private static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
    private const UInt32 SWP_NOSIZE = 0x0001;
    private const UInt32 SWP_NOMOVE = 0x0002;
    private const UInt32 SWP_SHOWWINDOW = 0x0040;

    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, UInt32 uFlags);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc enumProc, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool IsWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    private static extern int GetWindowTextLength(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    public sealed class WindowInfo
    {
        public IntPtr Handle;
        public int ProcessId;
        public string Title;
    }

    public static bool SetTopMost(IntPtr handle)
    {
        if (handle == IntPtr.Zero)
        {
            return false;
        }

        return SetWindowPos(handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    }

    public static bool UseImmersiveDarkMode(IntPtr handle, bool enabled)
    {
        if (handle == IntPtr.Zero)
        {
            return false;
        }

        int value = enabled ? 1 : 0;
        int size = Marshal.SizeOf(typeof(int));
        int result = DwmSetWindowAttribute(handle, 20, ref value, size);

        if (result != 0)
        {
            value = enabled ? 1 : 0;
            result = DwmSetWindowAttribute(handle, 19, ref value, size);
        }

        return result == 0;
    }

    public static WindowInfo[] GetVisibleWindows()
    {
        List<WindowInfo> windows = new List<WindowInfo>();

        EnumWindows(delegate (IntPtr hWnd, IntPtr lParam)
        {
            if (!IsWindowVisible(hWnd))
            {
                return true;
            }

            int titleLength = GetWindowTextLength(hWnd);
            if (titleLength <= 0)
            {
                return true;
            }

            StringBuilder title = new StringBuilder(titleLength + 1);
            GetWindowText(hWnd, title, title.Capacity);

            uint processId;
            GetWindowThreadProcessId(hWnd, out processId);

            windows.Add(new WindowInfo
            {
                Handle = hWnd,
                ProcessId = (int)processId,
                Title = title.ToString()
            });

            return true;
        }, IntPtr.Zero);

        return windows.ToArray();
    }
}
"@

[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

function Normalize-WebsiteUrl {
    param([string]$RawUrl)

    if ([string]::IsNullOrWhiteSpace($RawUrl)) {
        return $null
    }

    $trimmed = $RawUrl.Trim()

    if ($trimmed -match "^[a-zA-Z][a-zA-Z0-9+.-]*://$") {
        return $null
    }

    if ($trimmed -notmatch "^[a-zA-Z][a-zA-Z0-9+.-]*://") {
        return "https://$trimmed"
    }

    return $trimmed
}

function Find-Browser {
    $programFiles = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
    $programFilesX86 = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFilesX86)
    $localAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)

    $candidates = @(
        @{ Name = "Google Chrome"; Path = Join-Path $programFiles "Google\Chrome\Application\chrome.exe" },
        @{ Name = "Google Chrome"; Path = Join-Path $programFilesX86 "Google\Chrome\Application\chrome.exe" },
        @{ Name = "Google Chrome"; Path = Join-Path $localAppData "Google\Chrome\Application\chrome.exe" },
        @{ Name = "Microsoft Edge"; Path = Join-Path $programFiles "Microsoft\Edge\Application\msedge.exe" },
        @{ Name = "Microsoft Edge"; Path = Join-Path $programFilesX86 "Microsoft\Edge\Application\msedge.exe" },
        @{ Name = "Microsoft Edge"; Path = Join-Path $localAppData "Microsoft\Edge\Application\msedge.exe" }
    )

    foreach ($candidate in $candidates) {
        if (-not [string]::IsNullOrWhiteSpace($candidate.Path) -and [System.IO.File]::Exists($candidate.Path)) {
            return [PSCustomObject]$candidate
        }
    }

    return $null
}

function Enable-DarkTitleBar {
    param([IntPtr]$Handle)

    try {
        return [WebsiteInPictureNative]::UseImmersiveDarkMode($Handle, $true)
    }
    catch {
        return $false
    }
}

function Get-BrowserWindowHandles {
    $browserProcesses = @{}

    Get-Process -Name chrome, msedge -ErrorAction SilentlyContinue | ForEach-Object {
        $browserProcesses[[int]$_.Id] = $true
    }

    if ($browserProcesses.Count -eq 0) {
        return @()
    }

    return [WebsiteInPictureNative]::GetVisibleWindows() | Where-Object {
        $browserProcesses.ContainsKey([int]$_.ProcessId)
    }
}

function Set-WebsiteWindowStyle {
    param([IntPtr]$Handle)

    [WebsiteInPictureNative]::SetTopMost($Handle) | Out-Null
    Enable-DarkTitleBar -Handle $Handle | Out-Null
}

function Wait-ForWebsiteWindow {
    param(
        [hashtable]$ExistingHandles,
        [int]$TimeoutSeconds = 15
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)

    while ([DateTime]::UtcNow -lt $deadline) {
        $newWindow = Get-BrowserWindowHandles |
            Where-Object { -not $ExistingHandles.ContainsKey($_.Handle.ToInt64()) } |
            Select-Object -First 1

        if ($newWindow -ne $null) {
            return $newWindow.Handle
        }

        Start-Sleep -Milliseconds 250
    }

    $fallback = Get-BrowserWindowHandles | Select-Object -First 1
    if ($fallback -ne $null) {
        return $fallback.Handle
    }

    return [IntPtr]::Zero
}

function Show-UrlDialog {
    $selectedUrl = $null

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Website in Picture"
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.Size = New-Object System.Drawing.Size(460, 170)
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true
    $form.KeyPreview = $true
    $form.BackColor = [System.Drawing.Color]::FromArgb(18, 18, 22)
    $form.ForeColor = [System.Drawing.Color]::White
    $form.Font = New-Object System.Drawing.Font("Segoe UI", 10)

    $label = New-Object System.Windows.Forms.Label
    $label.Text = "Website URL"
    $label.AutoSize = $true
    $label.Location = New-Object System.Drawing.Point(18, 18)

    $textBox = New-Object System.Windows.Forms.TextBox
    $textBox.Text = "https://"
    $textBox.Location = New-Object System.Drawing.Point(20, 46)
    $textBox.Size = New-Object System.Drawing.Size(405, 26)
    $textBox.BackColor = [System.Drawing.Color]::FromArgb(34, 34, 40)
    $textBox.ForeColor = [System.Drawing.Color]::White
    $textBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

    $launchButton = New-Object System.Windows.Forms.Button
    $launchButton.Text = "Launch"
    $launchButton.Location = New-Object System.Drawing.Point(249, 88)
    $launchButton.Size = New-Object System.Drawing.Size(84, 30)
    $launchButton.BackColor = [System.Drawing.Color]::FromArgb(48, 48, 56)
    $launchButton.ForeColor = [System.Drawing.Color]::White
    $launchButton.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $launchButton.FlatAppearance.BorderSize = 0

    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = "Cancel"
    $cancelButton.Location = New-Object System.Drawing.Point(341, 88)
    $cancelButton.Size = New-Object System.Drawing.Size(84, 30)
    $cancelButton.BackColor = [System.Drawing.Color]::FromArgb(48, 48, 56)
    $cancelButton.ForeColor = [System.Drawing.Color]::White
    $cancelButton.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cancelButton.FlatAppearance.BorderSize = 0

    $launchAction = {
        $normalized = Normalize-WebsiteUrl -RawUrl $textBox.Text
        if ($normalized -eq $null) {
            [System.Windows.Forms.MessageBox]::Show(
                "Enter a website URL first.",
                "Website in Picture",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
            return
        }

        $script:selectedDialogUrl = $normalized
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    }

    $launchButton.Add_Click($launchAction)
    $cancelButton.Add_Click({
        $form.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $form.Close()
    })

    $form.Add_KeyDown({
        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            & $launchAction
            $_.SuppressKeyPress = $true
        }

        if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $form.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
            $form.Close()
            $_.SuppressKeyPress = $true
        }
    })

    $form.Add_Shown({
        Enable-DarkTitleBar -Handle $form.Handle | Out-Null
        $textBox.Focus()
        $textBox.SelectAll()
    })

    $form.Controls.AddRange(@($label, $textBox, $launchButton, $cancelButton))

    $script:selectedDialogUrl = $null
    if ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $selectedUrl = $script:selectedDialogUrl
    }

    $form.Dispose()
    return $selectedUrl
}

function Launch-WebsiteInPicture {
    param([string]$TargetUrl)

    $normalizedUrl = Normalize-WebsiteUrl -RawUrl $TargetUrl
    if ($normalizedUrl -eq $null) {
        return
    }

    $browser = Find-Browser
    if ($browser -eq $null) {
        [System.Windows.Forms.MessageBox]::Show(
            "Install Google Chrome or Microsoft Edge, then run Website in Picture again.",
            "No supported browser found",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
        return
    }

    $profileDir = Join-Path $env:LOCALAPPDATA "WebsiteInPicture\BrowserProfile"
    New-Item -ItemType Directory -Path $profileDir -Force | Out-Null

    $existingHandles = @{}
    Get-BrowserWindowHandles | ForEach-Object {
        $existingHandles[$_.Handle.ToInt64()] = $true
    }

    $arguments = @(
        "--app=$normalizedUrl",
        "--user-data-dir=""$profileDir""",
        "--window-size=900,560",
        "--force-dark-mode",
        "--no-first-run"
    )

    Start-Process -FilePath $browser.Path -ArgumentList $arguments | Out-Null

    $handle = Wait-ForWebsiteWindow -ExistingHandles $existingHandles
    if ($handle -eq [IntPtr]::Zero) {
        [System.Windows.Forms.MessageBox]::Show(
            "The website window opened, but I could not find it to pin it on top.",
            "Website in Picture",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return
    }

    while ([WebsiteInPictureNative]::IsWindow($handle)) {
        Set-WebsiteWindowStyle -Handle $handle
        Start-Sleep -Seconds 2
    }
}

if ($SelfTest) {
    if ((Normalize-WebsiteUrl -RawUrl "example.com") -ne "https://example.com") {
        throw "URL normalization should add https://."
    }

    if ((Normalize-WebsiteUrl -RawUrl "http://example.com") -ne "http://example.com") {
        throw "URL normalization should preserve explicit schemes."
    }

    if ((Normalize-WebsiteUrl -RawUrl "https://") -ne $null) {
        throw "A scheme without a host should not launch."
    }

    $browser = Find-Browser
    if ($browser -eq $null) {
        throw "No supported browser found."
    }

    $testForm = New-Object System.Windows.Forms.Form
    $testForm.ShowInTaskbar = $false
    $testForm.Opacity = 0
    $testForm.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $testForm.Location = New-Object System.Drawing.Point(-32000, -32000)
    $testForm.Show()

    try {
        if (-not [WebsiteInPictureNative]::SetTopMost($testForm.Handle)) {
            throw "Windows did not accept the topmost request."
        }

        Enable-DarkTitleBar -Handle $testForm.Handle | Out-Null
    }
    finally {
        $testForm.Close()
        $testForm.Dispose()
    }

    Write-Output "Self-test passed: found $($browser.Name), URL handling works, and Windows accepted topmost styling."
    return
}

$target = Normalize-WebsiteUrl -RawUrl $Url
if ($target -eq $null) {
    $target = Show-UrlDialog
}

if ($target -ne $null) {
    Launch-WebsiteInPicture -TargetUrl $target
}
