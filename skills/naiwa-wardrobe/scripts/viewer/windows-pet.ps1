# A local, standalone WPF viewer. Run with Windows PowerShell 5.1 in STA mode.
param([string] $ImagePath)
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

function Read-PetSnapshot {
    $before = Read-PetRevision
    $stream = Open-PetFile $imageFile.FullName
    try {
        $bitmap = [System.Windows.Media.Imaging.BitmapImage]::new()
        $bitmap.BeginInit()
        $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bitmap.StreamSource = $stream
        $bitmap.EndInit()
        $bitmap.Freeze()
    } finally {
        $stream.Dispose()
    }
    if ($before -ne (Read-PetRevision)) { return $null }
    return [PSCustomObject]@{ Token = $before; Bitmap = $bitmap }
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
    if ($state.Visible -and $state.Token -and $state.Token -ne $state.Acknowledged) {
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
        <ContextMenu><MenuItem Header="&#x9000;&#x51FA; / Quit"/></ContextMenu>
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
    $window.ContextMenu.Items[0].Add_Click({ $window.Close() })
    $timer = [System.Windows.Threading.DispatcherTimer]::new([System.Windows.Threading.DispatcherPriority]::Background)
    $timer.Interval = [TimeSpan]::FromMilliseconds(600)
    $timer.Add_Tick({
        try {
            if ((Read-PetRevision) -ne $state.Token) {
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
