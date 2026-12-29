#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [switch]$CheckWindow
)

$ErrorActionPreference = 'Stop'
$exe = Get-Item -LiteralPath $Path
$version = ([version]$exe.VersionInfo.FileVersion).ToString(3)

# Inspect the launcher's resources without invoking its entry point.
$assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe.FullName))
$manifest = $assembly.GetManifestResourceStream('files.txt')
if (!$manifest) { throw 'Launcher is missing files.txt' }
$hashes = @{}
$reader = [IO.StreamReader]::new($manifest)
try {
    $build = (Get-FileHash -Algorithm SHA256 -InputStream $manifest).Hash.Substring(0, 16)
    $manifest.Position = 0
    while ($null -ne ($line = $reader.ReadLine())) {
        if ($line -notmatch '^([0-9a-f]{64}) (.+)$') { throw 'Invalid files.txt entry' }
        $name = $Matches[2]
        $hash = $Matches[1]
        if ($name -match '[:\\]|(^|/)(\.{0,2})(/|$)') { throw "Invalid payload path $name" }
        $hashes.Add($name, $hash)
    }
} finally {
    $reader.Dispose()
}

foreach ($name in @(
    'OyudentWarehouse.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat',
    'data/flutter_assets/AssetManifest.bin', 'assistant/brand/node.exe',
    'assistant/brand/worker.mjs', 'assistant/brand/translate.ps1',
    'assistant/invoice.ps1', 'assistant/install-runtime.ps1', 'assistant/learn.py',
    'assistant/brand/Node-LICENSE.txt'
)) {
    if (!$hashes.ContainsKey($name)) { throw "Missing required file $name" }
}

$payload = $assembly.GetManifestResourceStream('app.zip')
if (!$payload) { throw 'Launcher is missing app.zip' }
$zip = [IO.Compression.ZipArchive]::new($payload, [IO.Compression.ZipArchiveMode]::Read)
$remaining = $hashes.Clone()
try {
    foreach ($entry in $zip.Entries) {
        if (!$entry.Name) { continue }
        $name = $entry.FullName.Replace('\', '/')
        if (!$remaining.ContainsKey($name)) { throw "Unexpected or duplicate file $name" }
        $stream = $entry.Open()
        try {
            $hash = (Get-FileHash -Algorithm SHA256 -InputStream $stream).Hash
            if ($hash -ne $remaining[$name]) { throw "SHA256 mismatch for $name" }
        } finally {
            $stream.Dispose()
        }
        $remaining.Remove($name)
    }
    if ($remaining.Count) { throw "Missing payload files $($remaining.Keys -join ', ')" }
} finally {
    $zip.Dispose()
}
Write-Host "Verified $($hashes.Count) files in Warehouse $version ($build)"
if (!$CheckWindow) { return }
if (!$IsWindows) { throw '-CheckWindow requires a Windows desktop' }

# Restrict the smoke test to processes and data in a unique temporary profile.
# Keep .NET Framework's temporary extraction paths under MAX_PATH.
$tempRoot = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).Path
if ($tempRoot.Length -gt 80) {
    $tempRoot = (Resolve-Path -LiteralPath (Join-Path $env:USERPROFILE 'AppData\Local\Temp')).Path
}
$profileDir = Join-Path $tempRoot "warehouse-$([IO.Path]::GetRandomFileName())"
$local = Join-Path $profileDir 'Local'
$roaming = Join-Path $profileDir 'Roaming'
$install = Join-Path $local "Oyudent\WarehouseFlutter\$version-$build"
$appPath = Join-Path $install 'OyudentWarehouse.exe'
function Get-TestWarehouseProcess {
    Get-Process -Name OyudentWarehouse -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $appPath }
}
$start = [Diagnostics.ProcessStartInfo]::new($exe.FullName)
$start.WorkingDirectory = $profileDir
$start.UseShellExecute = $false
$start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
$start.Environment['LOCALAPPDATA'] = $local
$start.Environment['APPDATA'] = $roaming
$start.Environment['USERPROFILE'] = $profileDir
$timestamps = @{}
$launcher = $null
$null = New-Item -ItemType Directory -Path $profileDir
try {
    $null = New-Item -ItemType Directory -Path $local, $roaming
    foreach ($mode in 'fresh', 'cached') {
        $launcher = [Diagnostics.Process]::Start($start)
        if (!$launcher.WaitForExit(60000)) { throw "$mode launcher timed out" }
        if ($launcher.ExitCode) { throw "$mode launcher exited with $($launcher.ExitCode)" }
        foreach ($name in $hashes.Keys) {
            $file = Get-Item -LiteralPath (Join-Path $install $name)
            if ((Get-FileHash -LiteralPath $file.FullName).Hash -ne $hashes[$name]) {
                throw "Extracted file hash mismatch for $name"
            }
            if ($mode -eq 'cached' -and $timestamps[$name] -ne $file.LastWriteTimeUtc) {
                throw "Launcher unexpectedly replaced $name"
            }
            $timestamps[$name] = $file.LastWriteTimeUtc
        }
        $app = Get-TestWarehouseProcess | Select-Object -First 1
        if (!$app) { throw "$mode application exited before opening a window" }
        $deadline = [DateTime]::UtcNow.AddSeconds(20)
        $null = $app.Handle # Keep the process handle open to retrieve its exit code.
        while ($app.MainWindowHandle -eq [IntPtr]::Zero -or !$app.Responding) {
            if ($app.HasExited) { throw "$mode application exited unexpectedly" }
            if ([DateTime]::UtcNow -gt $deadline) { throw "$mode window did not respond" }
            Start-Sleep -Milliseconds 250
            $app.Refresh()
        }
        Write-Host "Verified $mode window $($app.MainWindowTitle)"
        if (!$app.CloseMainWindow()) { throw "Could not close $mode window" }
        if (!$app.WaitForExit(10000)) { throw "$mode application did not exit" }
        if ($app.ExitCode -ne 0) { throw "$mode application exited with $($app.ExitCode)" }
    }
} finally {
    if ($launcher -and !$launcher.HasExited) { $launcher.Kill(); $launcher.WaitForExit() }
    foreach ($app in Get-TestWarehouseProcess) { $app.Kill(); $app.WaitForExit() }
    $resolved = (Resolve-Path -LiteralPath $profileDir).Path
    if ($resolved -eq $profileDir -and (Split-Path $resolved -Parent) -eq $tempRoot.TrimEnd('\')) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
