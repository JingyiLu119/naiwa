# Run one bundled Python tool. First use may populate a private per-user cache.
$ErrorActionPreference = 'Stop'
if ($args.Count -lt 1 -or $args[0] -notmatch '^[^.\\/:][^\\/:]*\.py$') {
    throw 'Expected a bundled Python filename.'
}
$scriptPath = Join-Path $PSScriptRoot $args[0]
if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
    throw "Missing bundled script: $($args[0])"
}
$toolArgs = @($args | Select-Object -Skip 1)

$probe = @'
import sys
try:
    from PIL import Image, features
    ready = sys.version_info >= (3, 10) and hasattr(Image, 'Resampling') and features.check('webp')
except ImportError:
    ready = False
sys.exit(0 if ready else 1)
'@
$pythonPaths = @($env:CODEX_PRIMARY_RUNTIME_PYTHON)
foreach ($name in @('python.exe', 'python3.exe', 'py.exe')) {
    $pythonPaths += @(Get-Command -Name $name -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
}
foreach ($candidate in $pythonPaths) {
    # Windows' Store placeholder can open an interactive installation prompt.
    if (-not $candidate -or -not (Test-Path -LiteralPath $candidate -PathType Leaf) -or
        $candidate -like '*\Microsoft\WindowsApps\*') { continue }
    $prefix = @()
    if ([IO.Path]::GetFileName($candidate) -ieq 'py.exe') { $prefix = @('-3') }
    & $candidate @prefix -c $probe
    if ($LASTEXITCODE -eq 0) {
        & $candidate @prefix $scriptPath @toolArgs
        exit $LASTEXITCODE
    }
}

$runtime = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'naiwa-wardrobe\runtime'
$installed = Get-Command uv.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($installed) {
    $uvBin = $installed.Source
} else {
    # Official hashes: https://pypi.org/project/uv/0.13.4/#files
    $arch = $env:PROCESSOR_ARCHITEW6432
    if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    switch ($arch) {
        'AMD64' {
            $wheel = '2f/b9/b526eab6c72eacc705a58378f6850fde046b28c86fed01bd42da61367c6b/uv-0.13.4-py3-none-win_amd64.whl'
            $sha = 'b2ff80397273fff0e02c20eacae6882834c811827d6fc08f658db156fe754386'
        }
        'ARM64' {
            $wheel = '7c/f7/4d5fa89d3d10ff6a84e547ef6e02c45b2f2d50e66682da778acf60db63f1/uv-0.13.4-py3-none-win_arm64.whl'
            $sha = 'deffa5a4afdb48f3e44fb26e80377d256b330ddcad0373daff4b54f6162b43a4'
        }
        default { throw "Unsupported Windows architecture: $arch" }
    }
    $uvBin = Join-Path $runtime "uv-0.13.4-$arch.exe"
    if (-not (Test-Path -LiteralPath $uvBin -PathType Leaf)) {
        $stage = Join-Path $runtime ([Guid]::NewGuid().ToString())
        [IO.Directory]::CreateDirectory($stage) | Out-Null
        $archive = Join-Path $stage 'uv.whl'
        $binary = Join-Path $stage 'uv.exe'
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -TimeoutSec 180 -Uri "https://files.pythonhosted.org/packages/$wheel" -OutFile $archive
            if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ine $sha) {
                throw 'The uv download failed its SHA-256 check.'
            }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zip = [IO.Compression.ZipFile]::OpenRead($archive)
            try {
                $members = @($zip.Entries | Where-Object { $_.Name -ieq 'uv.exe' })
                if ($members.Count -ne 1) { throw 'Unexpected uv wheel layout.' }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($members[0], $binary)
            } finally { $zip.Dispose() }
            try { [IO.File]::Move($binary, $uvBin) }
            catch { if (-not (Test-Path -LiteralPath $uvBin -PathType Leaf)) { throw } }
        } finally { Remove-Item -LiteralPath $stage -Recurse -Force }
    }
}
$env:UV_CACHE_DIR = Join-Path $runtime 'uv-cache'
$env:UV_PYTHON_INSTALL_DIR = Join-Path $runtime 'python'
& $uvBin run --no-config --no-project --python 3.12 --with 'pillow==13.0.0' -- python $scriptPath @toolArgs
exit $LASTEXITCODE
