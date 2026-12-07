# A local, standalone WPF viewer. Run with Windows PowerShell 5.1 in STA mode.
param([string] $ImagePath, [string] $WearPreview, [switch] $Portable)
$ErrorActionPreference = 'Stop'
$diagFolder = $PSScriptRoot
$phase = 'starting'
function Write-ViewerPhase([string] $Message) {
    $script:phase = $Message
    $line = "[$PID] $Message"
    try { [IO.File]::WriteAllText((Join-Path $diagFolder 'viewer-phase.txt'), $line) } catch { }
    try { [Console]::Error.WriteLine($line) } catch { }
}
function Write-ViewerFailure($Detail) {
    $line = "[$PID] $phase : $($Detail.Exception.ToString())
$($Detail.InvocationInfo.PositionMessage)
$($Detail.ScriptStackTrace)"
    try { [IO.File]::WriteAllText((Join-Path $diagFolder 'viewer-error.txt'), $line) } catch { }
    try { [Console]::Error.WriteLine($line) } catch { }
}

# Grant delete sharing so another process can atomically replace the files.
function Open-PetFile([string] $Path) {
    $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
    return [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
}

function Read-PetRevision {
    if (-not [IO.File]::Exists($revisionPath)) { return '' }
    $stream = Open-PetFile $revisionPath
    try {
        $reader = [IO.StreamReader]::new($stream)
        try { return $reader.ReadToEnd().Trim() } finally { $reader.Dispose() }
    } finally {
        $stream.Dispose()
    }
}

function Read-GalleryChoice {
    $base = Read-PetRevision
    $default = [PSCustomObject]@{ Token = $base; Path = $imageFile.FullName }
    if (-not [IO.File]::Exists($choicePath)) { return $default }
    try {
        $stream = Open-PetFile $choicePath
        try {
            if ($stream.Length -gt 16384) { return $default }
            $reader = [IO.StreamReader]::new($stream)
            try { $choice = ConvertFrom-Json -InputObject ($reader.ReadToEnd()) } finally { $reader.Dispose() }
        } finally { $stream.Dispose() }
        # A fresh CLI request always takes precedence over the previous menu choice.
        if ($choice.Base -cne $base -or $choice.Token -cnotmatch '^[a-f0-9]{32}$') { return $default }
        $fileName = [string]$choice.File
        if ([IO.Path]::GetFileName($fileName) -cne $fileName -or [IO.Path]::GetExtension($fileName) -ine '.png') { return $default }
        $path = [IO.Path]::Combine($galleryFolder, $fileName)
        if (-not [IO.File]::Exists($path)) { return $default }
        return [PSCustomObject]@{ Token = $choice.Token; Path = $path }
    } catch { return $default }
}

function Read-PetBitmap([string] $Path, [bool] $Trim = $false) {
    $stream = Open-PetFile $Path
    try {
        $decoder = [System.Windows.Media.Imaging.PngBitmapDecoder]::new($stream,
            [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
            [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        $bitmap = $decoder.Frames[0]
        if ($Trim) {
            # Stored portraits retain the full transparent canvas. Match the CLI's tight
            # framing so rewearing an item keeps its visible size and foot position.
            $w = $bitmap.PixelWidth
            $h = $bitmap.PixelHeight
            if ($w -gt 2048 -or $h -gt 2048) { throw 'This portrait exceeds the wardrobe image size limit.' }
            $pixels = [int[]]::new($w * $h)
            $format = [System.Windows.Media.PixelFormats]::Pbgra32
            $surface = [System.Windows.Media.Imaging.FormatConvertedBitmap]::new($bitmap, $format, $null, 0)
            $surface.CopyPixels($pixels, $w * 4, 0)
            $left = $w
            $right = -1
            $top = $h
            $bottom = -1
            for ($y = 0; $y -lt $h; $y++) {
                $row = $y * $w
                $x = 0
                while ($x -lt $w -and $pixels[$row + $x] -eq 0) { $x++ }
                if ($x -eq $w) { continue }
                $left = [Math]::Min($left, $x)
                $x = $w - 1
                while ($pixels[$row + $x] -eq 0) { $x-- }
                $right = [Math]::Max($right, $x)
                $top = [Math]::Min($top, $y)
                $bottom = $y
            }
            if ($right -lt 0) { throw 'The selected outfit is completely transparent.' }
            $rect = [System.Windows.Int32Rect]::new($left, $top, $right - $left + 1, $bottom - $top + 1)
            $bitmap = [System.Windows.Media.Imaging.CroppedBitmap]::new($bitmap, $rect)
        }
        $bitmap.Freeze()
        return $bitmap
    } finally { $stream.Dispose() }
}

function Read-PetSnapshot {
    $before = Read-GalleryChoice
    $bitmap = Read-PetBitmap $before.Path ($before.Path -ine $imageFile.FullName)
    if ($before.Token -cne (Read-GalleryChoice).Token) { return $null }
    return [PSCustomObject]@{ Token = $before.Token; Bitmap = $bitmap }
}

function Set-GalleryChoice([string] $Path) {
    $path = [IO.Path]::GetFullPath($Path)
    if ([IO.Path]::GetDirectoryName($path) -ine $galleryFolder -or [IO.Path]::GetExtension($path) -ine '.png') {
        throw 'Choose a PNG from the Naiwa outfit folder.'
    }
    # Decode before committing; canceling or selecting a damaged image keeps the previous pet.
    $null = Read-PetBitmap $path $true
    $choice = [ordered]@{ Base = (Read-PetRevision); Token = [Guid]::NewGuid().ToString('N'); File = [IO.Path]::GetFileName($path) }
    $temp = [IO.Path]::Combine($folder, ".gallery-$($choice.Token).tmp")
    try {
        [IO.File]::WriteAllText($temp, (ConvertTo-Json -Compress -InputObject $choice), [Text.UTF8Encoding]::new($false))
        # File.Move lacks the overwrite overload in the .NET version bundled with PowerShell 5.
        if (-not [IO.File]::Exists($choicePath)) {
            try { [IO.File]::Move($temp, $choicePath) } catch [IO.IOException] {
                if (-not [IO.File]::Exists($choicePath)) { throw }
            }
        }
        if ([IO.File]::Exists($temp)) {
            [IO.File]::Replace($temp, $choicePath, [System.Management.Automation.Language.NullString]::Value)
        }
    } finally { [IO.File]::Delete($temp) }
    return $choice.Token
}

function Set-PetSnapshot($snapshot) {
    $bitmap = $snapshot.Bitmap
    $fit = [Math]::Min($maxWidth / $bitmap.PixelWidth, $maxHeight / $bitmap.PixelHeight)
    $pet.Width = $bitmap.PixelWidth * $fit
    $pet.Height = $bitmap.PixelHeight * $fit
    $pet.Source = $bitmap
    $state.Token = $snapshot.Token
}

function Confirm-PetShown {
    if ($state.Visible -and $state.Token -and ($state.Token -ne $state.Acknowledged -or -not [IO.File]::Exists($shownPath))) {
        [IO.File]::WriteAllText($shownPath, $state.Token, [Text.UTF8Encoding]::new($false))
        $state.Acknowledged = $state.Token
        Write-ViewerPhase "displayed $($state.Token)"
    }
}

$mutex = $null
$ownsMutex = $false
try {
    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
        throw 'Start this viewer with powershell.exe -STA.'
    }
    Write-ViewerPhase 'opening image and acquiring package mutex'
    if ([string]::IsNullOrEmpty($ImagePath)) { $ImagePath = [IO.Path]::Combine($PSScriptRoot, 'pet.png') }
    $imageFile = Get-Item -LiteralPath $ImagePath -ErrorAction Stop
    $folder = $imageFile.Directory.FullName
    $revisionPath = [IO.Path]::Combine($folder, 'revision.txt')
    $shownPath = [IO.Path]::Combine($folder, 'shown.txt')
    $galleryRoot = if ($Portable) { $folder } else { [IO.Directory]::GetParent($folder).FullName }
    $galleryFolder = [IO.Path]::Combine($galleryRoot, 'Outfits')
    $choicePath = [IO.Path]::Combine($folder, 'gallery-choice.json')
    if ($WearPreview) {
        Add-Type -AssemblyName PresentationCore
        [Console]::WriteLine((Set-GalleryChoice $WearPreview))
        return
    }
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        $key = [Text.Encoding]::UTF8.GetBytes($folder.ToUpperInvariant())
        $digest = [BitConverter]::ToString($hash.ComputeHash($key)).Replace('-', '')
    } finally {
        $hash.Dispose()
    }
    $mutex = [System.Threading.Mutex]::new($false, "Local\NaiwaWardrobe-$digest")
    try { $ownsMutex = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $ownsMutex = $true }
    if (-not $ownsMutex) { return }

    $diagFolder = $folder
    Write-ViewerPhase 'loading WPF assemblies'
    Add-Type -AssemblyName WindowsBase
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName PresentationFramework
    # Use the standard WPF software compositor, including on machines without a GPU.
    [System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly
    Write-ViewerPhase 'decoding first bitmap'
    $initial = $null
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        try { $initial = Read-PetSnapshot } catch { if ($attempt -eq 4) { throw } }
        if ($null -ne $initial) { break }
        Start-Sleep -Milliseconds 50
    }
    if ($null -eq $initial) { throw 'The outfit changed before it could be opened. Please start the viewer again.' }
    Write-ViewerPhase 'constructing application and window'
    $application = [System.Windows.Application]::new()
    $application.ShutdownMode = [System.Windows.ShutdownMode]::OnMainWindowClose
    $markup = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="Naiwa" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" ResizeMode="NoResize" Topmost="True"
        ShowInTaskbar="False" ShowActivated="False" WindowStartupLocation="Manual">
    <Window.ContextMenu>
        <ContextMenu>
            <MenuItem Header="&#x6253;&#x5F00;&#x7A7F;&#x642D;&#x2026;"/>
            <Separator/>
            <MenuItem Header="&#x9000;&#x51FA; / Quit"/>
        </ContextMenu>
    </Window.ContextMenu>
    <Grid>
        <Image Name="PetImage" HorizontalAlignment="Center" VerticalAlignment="Bottom"
               Margin="0,0,0,3" Stretch="Uniform" RenderTransformOrigin="0.5,1"
               RenderOptions.BitmapScalingMode="HighQuality">
            <Image.RenderTransform>
                <TransformGroup><ScaleTransform/><TranslateTransform/></TransformGroup>
            </Image.RenderTransform>
        </Image>
    </Grid>
</Window>
'@
    $window = [System.Windows.Markup.XamlReader]::Parse($markup)
    $pet = $window.FindName('PetImage')
    if ($null -eq $pet) { throw 'The WPF image element could not be initialized.' }
    $pet.RenderTransform = $pet.RenderTransform.Clone()
    $scale = $pet.RenderTransform.Children[0]
    $lift = $pet.RenderTransform.Children[1]

    # WPF positions and WorkArea both use device-independent coordinates.
    # A fixed window preserves the foot position when an outfit changes size.
    Write-ViewerPhase 'initializing geometry and pet image'
    $work = [System.Windows.SystemParameters]::WorkArea
    $maxWidth = [Math]::Min(190.0, [Math]::Max(1.0, $work.Width - 20.0))
    $maxHeight = [Math]::Min(205.0, [Math]::Max(1.0, $work.Height - 34.0))
    $window.Width = $maxWidth + 6
    $window.Height = $maxHeight + 20
    $state = @{ Visible = $false; Token = ''; Acknowledged = '' }
    Set-PetSnapshot $initial
    $window.Left = [Math]::Max($work.Left, $work.Right - $window.Width - 14.0)
    $window.Top = [Math]::Max($work.Top, $work.Bottom - $window.Height - 8.0)

    Write-ViewerPhase 'preparing animations'
    $breath = [System.Windows.Media.Animation.DoubleAnimation]::new()
    $breath.From = 1.0
    $breath.To = 1.015
    $breath.Duration = [System.Windows.Duration]::new([TimeSpan]::FromSeconds(1.65))
    $breath.AccelerationRatio = 0.5
    $breath.DecelerationRatio = 0.5
    $breath.AutoReverse = $true
    $breath.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever

    $hop = [System.Windows.Media.Animation.DoubleAnimation]::new()
    $hop.From = 0.0
    $hop.To = -10.0
    $hop.Duration = [System.Windows.Duration]::new([TimeSpan]::FromSeconds(0.18))
    $hop.DecelerationRatio = 0.75
    $hop.AutoReverse = $true
    $hop.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop

    if ([System.Windows.SystemParameters]::ClientAreaAnimation) {
        $scale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $breath)
    }
    Write-ViewerPhase 'connecting window handlers'
    $window.Add_MouseLeftButtonDown({
        param($sender, $eventArgs)
        $eventArgs.Handled = $true
        $oldX = $window.Left
        $oldY = $window.Top
        # DragMove runs the system move loop until the left button is released.
        if ($eventArgs.LeftButton -eq [System.Windows.Input.MouseButtonState]::Pressed) {
            $window.DragMove()
        }
        $movedX = [Math]::Abs($window.Left - $oldX)
        $movedY = [Math]::Abs($window.Top - $oldY)
        if ([System.Windows.SystemParameters]::ClientAreaAnimation -and
            $movedX -lt [System.Windows.SystemParameters]::MinimumHorizontalDragDistance -and
            $movedY -lt [System.Windows.SystemParameters]::MinimumVerticalDragDistance) {
            $lift.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $hop)
        }
    })
    $window.ContextMenu.Items[0].Add_Click({
        try {
            [void][IO.Directory]::CreateDirectory($galleryFolder)
            $picker = [Microsoft.Win32.OpenFileDialog]::new()
            $picker.InitialDirectory = $galleryFolder
            $picker.Title = $window.ContextMenu.Items[0].Header
            $picker.Filter = 'PNG (*.png)|*.png'
            if ($picker.ShowDialog($window)) {
                [void](Set-GalleryChoice $picker.FileName)
            }
        } catch {
            [void][System.Windows.MessageBox]::Show($window, $_.Exception.Message, 'Naiwa')
        }
    })
    $window.ContextMenu.Items[2].Add_Click({ $window.Close() })
    $timer = [System.Windows.Threading.DispatcherTimer]::new([System.Windows.Threading.DispatcherPriority]::Background)
    $timer.Interval = [TimeSpan]::FromMilliseconds(600)
    $timer.Add_Tick({
        try {
            if ((Read-GalleryChoice).Token -cne $state.Token) {
                $next = Read-PetSnapshot
                if ($null -ne $next) {
                    Set-PetSnapshot $next
                    Write-ViewerPhase 'new outfit loaded; awaiting next display cycle'
                }
            } else {
                # Render has a higher dispatcher priority than this timer.
                Confirm-PetShown
            }
        } catch {
            Write-ViewerFailure $_
            # Keep the current outfit during a file replacement; retry next tick.
        }
    })
    $window.Add_SourceInitialized({ Write-ViewerPhase 'native window handle created' })
    $window.Add_Loaded({ Write-ViewerPhase 'window loaded; awaiting first WPF rendering event' })
    $window.Add_ContentRendered({
        Write-ViewerPhase 'first WPF frame rendered'
        $state.Visible = $true
        try { Confirm-PetShown } catch { Write-ViewerFailure $_ }
        $timer.Start()
    })
    $window.Add_Closed({
        $state.Visible = $false
        $timer.Stop()
        $scale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $null)
        $lift.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $null)
    })
    Write-ViewerPhase 'starting WPF dispatcher'
    [void] $application.Run($window)
} catch {
    Write-ViewerFailure $_
    exit 1
} finally {
    if ($ownsMutex) { $mutex.ReleaseMutex() }
    if ($null -ne $mutex) { $mutex.Dispose() }
}
