param(
    [string]$ImagePath,
    [switch]$SelfTest
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type @"
using System;
using System.Runtime.InteropServices;

public static class PictureInPictureNative
{
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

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
}
"@

[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$script:supportedExtensions = @(".jpg", ".jpeg", ".png", ".bmp", ".gif", ".tif", ".tiff")
$script:currentImage = $null
$script:isFullscreen = $false
$script:normalBounds = $null
$script:normalBorder = $null

function New-ToolbarButton {
    param(
        [string]$Text,
        [int]$Width = 92
    )

    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.Width = $Width
    $button.Height = 28
    $button.Margin = New-Object System.Windows.Forms.Padding(4, 4, 4, 4)
    $button.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $button.FlatAppearance.BorderSize = 0
    $button.BackColor = [System.Drawing.Color]::FromArgb(48, 48, 56)
    $button.ForeColor = [System.Drawing.Color]::White
    $button.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $button
}

function Test-SupportedImagePath {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $false
    }

    if (-not [System.IO.File]::Exists($Path)) {
        return $false
    }

    $extension = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    return $script:supportedExtensions -contains $extension
}

function Dispose-CurrentImage {
    if ($script:currentImage -ne $null) {
        $pictureBox.Image = $null
        $script:currentImage.Dispose()
        $script:currentImage = $null
    }
}

function Resize-ToImage {
    param(
        [int]$ImageWidth,
        [int]$ImageHeight
    )

    if ($ImageWidth -le 0 -or $ImageHeight -le 0) {
        return
    }

    $screen = [System.Windows.Forms.Screen]::FromControl($form).WorkingArea
    $maxClientWidth = [Math]::Max(280, [int]($screen.Width * 0.48))
    $maxClientHeight = [Math]::Max(220, [int]($screen.Height * 0.55))
    $scale = [Math]::Min($maxClientWidth / $ImageWidth, $maxClientHeight / $ImageHeight)

    if ($scale -gt 1) {
        $scale = 1
    }

    $clientWidth = [Math]::Max(280, [int]($ImageWidth * $scale))
    $clientHeight = [Math]::Max(220, [int]($ImageHeight * $scale) + $toolbar.Height)
    $chromeWidth = $form.Width - $form.ClientSize.Width
    $chromeHeight = $form.Height - $form.ClientSize.Height

    $newWidth = [Math]::Min($screen.Width, $clientWidth + $chromeWidth)
    $newHeight = [Math]::Min($screen.Height, $clientHeight + $chromeHeight)

    $form.Size = New-Object System.Drawing.Size($newWidth, $newHeight)
}

function Set-CurrentImage {
    param(
        [System.Drawing.Image]$Image,
        [string]$Title
    )

    Dispose-CurrentImage
    $script:currentImage = $Image
    $pictureBox.Image = $script:currentImage
    $emptyMessage.Visible = $false
    $form.Text = ""
    Resize-ToImage -ImageWidth $script:currentImage.Width -ImageHeight $script:currentImage.Height
    Show-Toolbar
}

function Load-ImageFile {
    param([string]$Path)

    if (-not (Test-SupportedImagePath -Path $Path)) {
        if ($SelfTest) {
            throw "Unsupported image path in self-test: $Path"
        }

        [System.Windows.Forms.MessageBox]::Show(
            "Choose a JPG, PNG, BMP, GIF, or TIFF image.",
            "Unsupported image",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
        return
    }

    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $stream = New-Object System.IO.MemoryStream(,$bytes)
        $loadedImage = [System.Drawing.Image]::FromStream($stream)
        $bitmap = New-Object System.Drawing.Bitmap($loadedImage)
        $loadedImage.Dispose()
        $stream.Dispose()

        Set-CurrentImage -Image $bitmap -Title ([System.IO.Path]::GetFileName($Path))
    }
    catch {
        if ($SelfTest) {
            throw
        }

        [System.Windows.Forms.MessageBox]::Show(
            "The image could not be opened.`r`n`r`n$($_.Exception.Message)",
            "Open image failed",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    }
}

function Open-ImageDialog {
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = "Choose an image"
    $dialog.Filter = "Images (*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff)|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff|All files (*.*)|*.*"
    $dialog.Multiselect = $false

    if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        Load-ImageFile -Path $dialog.FileName
    }
}

function Paste-ImageFromClipboard {
    if (-not [System.Windows.Forms.Clipboard]::ContainsImage()) {
        [System.Windows.Forms.MessageBox]::Show(
            "The clipboard does not currently contain an image.",
            "Nothing to paste",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
        return
    }

    $clipboardImage = [System.Windows.Forms.Clipboard]::GetImage()
    $bitmap = New-Object System.Drawing.Bitmap($clipboardImage)
    Set-CurrentImage -Image $bitmap -Title "Clipboard image"
}

function Apply-TopMost {
    $form.TopMost = $pinCheckBox.Checked
}

function Enable-DarkTitleBar {
    param([System.Windows.Forms.Form]$Window)

    try {
        return [PictureInPictureNative]::UseImmersiveDarkMode($Window.Handle, $true)
    }
    catch {
        # Older Windows builds may not expose the DWM dark title bar flag.
        return $false
    }
}

function Show-Toolbar {
    $toolbar.Visible = $true
    $toolbar.BringToFront()
    $hideToolbarTimer.Stop()

    if ($script:currentImage -ne $null) {
        $hideToolbarTimer.Start()
    }
}

function Toggle-Fullscreen {
    if (-not $script:isFullscreen) {
        $script:normalBounds = $form.Bounds
        $script:normalBorder = $form.FormBorderStyle
        $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
        $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
        $form.WindowState = [System.Windows.Forms.FormWindowState]::Maximized
        $script:isFullscreen = $true
        Show-Toolbar
        return
    }

    $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
    $form.FormBorderStyle = $script:normalBorder

    if ($script:normalBounds -ne $null) {
        $form.Bounds = $script:normalBounds
    }

    Enable-DarkTitleBar -Window $form | Out-Null
    $script:isFullscreen = $false
    Show-Toolbar
}

$form = New-Object System.Windows.Forms.Form
$form.Text = ""
$form.ShowIcon = $false
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
$form.Size = New-Object System.Drawing.Size(680, 430)
$form.MinimumSize = New-Object System.Drawing.Size(260, 180)
$form.BackColor = [System.Drawing.Color]::FromArgb(16, 16, 18)
$form.TopMost = $true
$form.AllowDrop = $true
$form.KeyPreview = $true
$form.Add_HandleCreated({ Enable-DarkTitleBar -Window $form | Out-Null })
$form.Add_Shown({ Enable-DarkTitleBar -Window $form | Out-Null })

$pictureBox = New-Object System.Windows.Forms.PictureBox
$pictureBox.Dock = [System.Windows.Forms.DockStyle]::Fill
$pictureBox.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$pictureBox.BackColor = [System.Drawing.Color]::FromArgb(16, 16, 18)
$pictureBox.AllowDrop = $true

$emptyMessage = New-Object System.Windows.Forms.Label
$emptyMessage.Dock = [System.Windows.Forms.DockStyle]::Fill
$emptyMessage.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
$emptyMessage.Text = "Open, paste, or drop an image here.`r`nIt will stay on top while you switch tabs or apps."
$emptyMessage.Font = New-Object System.Drawing.Font("Segoe UI", 13)
$emptyMessage.ForeColor = [System.Drawing.Color]::FromArgb(225, 225, 230)
$emptyMessage.BackColor = [System.Drawing.Color]::FromArgb(16, 16, 18)
$emptyMessage.AllowDrop = $true

$toolbar = New-Object System.Windows.Forms.FlowLayoutPanel
$toolbar.Dock = [System.Windows.Forms.DockStyle]::Top
$toolbar.Height = 40
$toolbar.Padding = New-Object System.Windows.Forms.Padding(6, 2, 6, 2)
$toolbar.WrapContents = $false
$toolbar.BackColor = [System.Drawing.Color]::FromArgb(235, 28, 28, 34)
$toolbar.ForeColor = [System.Drawing.Color]::White

$openButton = New-ToolbarButton -Text "Open"
$pasteButton = New-ToolbarButton -Text "Paste"
$fitButton = New-ToolbarButton -Text "Fit size"
$fullscreenButton = New-ToolbarButton -Text "Full screen" -Width 102

$pinCheckBox = New-Object System.Windows.Forms.CheckBox
$pinCheckBox.Text = "Always on top"
$pinCheckBox.Checked = $true
$pinCheckBox.AutoSize = $true
$pinCheckBox.Margin = New-Object System.Windows.Forms.Padding(10, 8, 4, 4)
$pinCheckBox.ForeColor = [System.Drawing.Color]::White

$hintLabel = New-Object System.Windows.Forms.Label
$hintLabel.Text = "Ctrl+O open, Ctrl+V paste, F11 fullscreen, Esc exit fullscreen"
$hintLabel.AutoSize = $true
$hintLabel.Margin = New-Object System.Windows.Forms.Padding(12, 10, 4, 4)
$hintLabel.ForeColor = [System.Drawing.Color]::FromArgb(210, 210, 218)

$toolbar.Controls.AddRange(@(
    $openButton,
    $pasteButton,
    $fitButton,
    $fullscreenButton,
    $pinCheckBox,
    $hintLabel
))

$form.Controls.Add($pictureBox)
$form.Controls.Add($emptyMessage)
$form.Controls.Add($toolbar)
$toolbar.BringToFront()

$hideToolbarTimer = New-Object System.Windows.Forms.Timer
$hideToolbarTimer.Interval = 2800
$hideToolbarTimer.Add_Tick({
    if ($script:currentImage -ne $null) {
        $toolbar.Visible = $false
    }

    $hideToolbarTimer.Stop()
})

$openButton.Add_Click({ Open-ImageDialog })
$pasteButton.Add_Click({ Paste-ImageFromClipboard })
$fitButton.Add_Click({
    if ($script:currentImage -ne $null) {
        Resize-ToImage -ImageWidth $script:currentImage.Width -ImageHeight $script:currentImage.Height
    }
})
$fullscreenButton.Add_Click({ Toggle-Fullscreen })
$pinCheckBox.Add_CheckedChanged({ Apply-TopMost })

$form.Add_MouseMove({ Show-Toolbar })
$pictureBox.Add_MouseMove({ Show-Toolbar })
$emptyMessage.Add_MouseMove({ Show-Toolbar })
$toolbar.Add_MouseMove({ Show-Toolbar })

$form.Add_Deactivate({
    if ($pinCheckBox.Checked) {
        $form.TopMost = $false
        $form.TopMost = $true
    }
})

$form.Add_KeyDown({
    if ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::O) {
        Open-ImageDialog
        $_.SuppressKeyPress = $true
        return
    }

    if ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::V) {
        Paste-ImageFromClipboard
        $_.SuppressKeyPress = $true
        return
    }

    if ($_.KeyCode -eq [System.Windows.Forms.Keys]::F11) {
        Toggle-Fullscreen
        $_.SuppressKeyPress = $true
        return
    }

    if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape -and $script:isFullscreen) {
        Toggle-Fullscreen
        $_.SuppressKeyPress = $true
    }
})

$dropHandler = {
    if ($_.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
        $files = $_.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
        $imageFile = $files | Where-Object { Test-SupportedImagePath -Path $_ } | Select-Object -First 1

        if ($imageFile) {
            Load-ImageFile -Path $imageFile
        }
    }
}

$dragEnterHandler = {
    if ($_.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
        $_.Effect = [System.Windows.Forms.DragDropEffects]::Copy
    }
    else {
        $_.Effect = [System.Windows.Forms.DragDropEffects]::None
    }
}

$form.Add_DragEnter($dragEnterHandler)
$pictureBox.Add_DragEnter($dragEnterHandler)
$emptyMessage.Add_DragEnter($dragEnterHandler)
$form.Add_DragDrop($dropHandler)
$pictureBox.Add_DragDrop($dropHandler)
$emptyMessage.Add_DragDrop($dropHandler)

$form.Add_FormClosed({ Dispose-CurrentImage })

if ($SelfTest) {
    if (-not $form.TopMost) {
        throw "TopMost should be enabled by default."
    }

    if ($pictureBox.SizeMode -ne [System.Windows.Forms.PictureBoxSizeMode]::Zoom) {
        throw "PictureBox must use Zoom so the whole image stays visible."
    }

    if (-not $form.AllowDrop) {
        throw "Drag and drop should be enabled."
    }

    if ($form.Text -ne "" -or $form.ShowIcon) {
        throw "Title bar should not show title text or the default icon."
    }

    if (-not (Enable-DarkTitleBar -Window $form)) {
        throw "Windows did not accept the dark title bar request."
    }

    $testPath = Join-Path ([System.IO.Path]::GetTempPath()) ("picture-in-picture-selftest-{0}.png" -f [System.Guid]::NewGuid())
    $testBitmap = $null

    try {
        $testBitmap = New-Object System.Drawing.Bitmap(80, 50)
        $graphics = [System.Drawing.Graphics]::FromImage($testBitmap)
        $graphics.Clear([System.Drawing.Color]::CornflowerBlue)
        $graphics.Dispose()
        $testBitmap.Save($testPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $testBitmap.Dispose()
        $testBitmap = $null

        Load-ImageFile -Path $testPath

        if ($pictureBox.Image -eq $null -or $emptyMessage.Visible) {
            throw "Image display pipeline did not attach the loaded image."
        }

        if ($form.Text -ne "" -or $form.ShowIcon) {
            throw "Loading an image should keep the title bar clean."
        }
    }
    finally {
        if ($testBitmap -ne $null) {
            $testBitmap.Dispose()
        }

        Dispose-CurrentImage

        if ([System.IO.File]::Exists($testPath)) {
            Remove-Item -LiteralPath $testPath -Force
        }
    }

    Write-Output "Self-test passed: window is topmost, resizable, drag/drop-enabled, and image mode is Zoom."
    return
}

if (-not [string]::IsNullOrWhiteSpace($ImagePath)) {
    Load-ImageFile -Path $ImagePath
}

[System.Windows.Forms.Application]::Run($form)
