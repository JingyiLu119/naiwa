# A local, standalone WPF viewer. Run with Windows PowerShell 5.1 in STA mode.
param([string] $ImagePath = (Join-Path $PSScriptRoot 'pet.png'))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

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
        $bitmap = [Windows.Media.Imaging.BitmapImage]::new()
        $bitmap.BeginInit()
        $bitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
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
    }
}

$mutex = $null
$ownsMutex = $false
try {
    if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
        throw 'Start this viewer with powershell.exe -STA.'
    }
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
    $mutex = [Threading.Mutex]::new($false, "Local\NaiwaWardrobe-$digest")
    try { $ownsMutex = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
    if (-not $ownsMutex) { return }

    $initial = $null
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        try { $initial = Read-PetSnapshot } catch { if ($attempt -eq 4) { throw } }
        if ($null -ne $initial) { break }
        Start-Sleep -Milliseconds 50
    }
    if ($null -eq $initial) { throw 'The outfit changed before it could be opened. Please start the viewer again.' }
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
    $window = [Windows.Markup.XamlReader]::Parse($markup)
    $pet = $window.FindName('PetImage')
    $pet.RenderTransform = $pet.RenderTransform.Clone()
    $scale = $pet.RenderTransform.Children[0]
    $lift = $pet.RenderTransform.Children[1]

    # WPF positions and WorkArea both use device-independent coordinates.
    # A fixed window preserves the foot position when an outfit changes size.
    $work = [Windows.SystemParameters]::WorkArea
    $maxWidth = [Math]::Min(190.0, [Math]::Max(1.0, $work.Width - 20.0))
    $maxHeight = [Math]::Min(205.0, [Math]::Max(1.0, $work.Height - 34.0))
    $window.Width = $maxWidth + 6
    $window.Height = $maxHeight + 20
    $state = @{ Visible = $false; Token = ''; Acknowledged = '' }
    Set-PetSnapshot $initial
    $window.Left = [Math]::Max($work.Left, $work.Right - $window.Width - 14.0)
    $window.Top = [Math]::Max($work.Top, $work.Bottom - $window.Height - 8.0)

    $breath = [Windows.Media.Animation.DoubleAnimation]::new()
    $breath.From = 1.0
    $breath.To = 1.015
    $breath.Duration = [Windows.Duration]::new([TimeSpan]::FromSeconds(1.65))
    $breath.AccelerationRatio = 0.5
    $breath.DecelerationRatio = 0.5
    $breath.AutoReverse = $true
    $breath.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever

    $hop = [Windows.Media.Animation.DoubleAnimation]::new()
    $hop.From = 0.0
    $hop.To = -10.0
    $hop.Duration = [Windows.Duration]::new([TimeSpan]::FromSeconds(0.18))
    $hop.DecelerationRatio = 0.75
    $hop.AutoReverse = $true
    $hop.FillBehavior = [Windows.Media.Animation.FillBehavior]::Stop

    if ([Windows.SystemParameters]::ClientAreaAnimation) {
        $scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $breath)
    }
    $window.Add_MouseLeftButtonDown({
        param($sender, $eventArgs)
        $eventArgs.Handled = $true
        $oldX = $window.Left
        $oldY = $window.Top
        # DragMove runs the system move loop until the left button is released.
        if ($eventArgs.LeftButton -eq [Windows.Input.MouseButtonState]::Pressed) {
            $window.DragMove()
        }
        $movedX = [Math]::Abs($window.Left - $oldX)
        $movedY = [Math]::Abs($window.Top - $oldY)
        if ([Windows.SystemParameters]::ClientAreaAnimation -and
            $movedX -lt [Windows.SystemParameters]::MinimumHorizontalDragDistance -and
            $movedY -lt [Windows.SystemParameters]::MinimumVerticalDragDistance) {
            $lift.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $hop)
        }
    })
    $window.ContextMenu.Items[0].Add_Click({ $window.Close() })
    $timer = [Windows.Threading.DispatcherTimer]::new([Windows.Threading.DispatcherPriority]::Background)
    $timer.Interval = [TimeSpan]::FromMilliseconds(600)
    $timer.Add_Tick({
        try {
            if ((Read-PetRevision) -ne $state.Token) {
                $next = Read-PetSnapshot
                if ($null -ne $next) { Set-PetSnapshot $next }
            } else {
                # Render has a higher dispatcher priority than this timer.
                Confirm-PetShown
            }
        } catch {
            # Keep the current outfit during a file replacement; retry next tick.
        }
    })
    $window.Add_ContentRendered({
        $state.Visible = $true
        try { Confirm-PetShown } catch { }
        $timer.Start()
    })
    $window.Add_Closed({
        $state.Visible = $false
        $timer.Stop()
        $scale.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $null)
        $lift.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $null)
    })
    [void] $window.ShowDialog()
} catch {
    [void] [Windows.MessageBox]::Show($_.Exception.Message, 'Naiwa',
        [Windows.MessageBoxButton]::OK, [Windows.MessageBoxImage]::Error)
    exit 1
} finally {
    if ($ownsMutex) { $mutex.ReleaseMutex() }
    if ($null -ne $mutex) { $mutex.Dispose() }
}
