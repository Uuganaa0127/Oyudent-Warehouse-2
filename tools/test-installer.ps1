#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][string]$Manifest,
    [Parameter(Mandatory)][string]$Version
)

$ErrorActionPreference = 'Stop'
if (!$IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or $env:WAREHOUSE_TEST_RUNNER -ne 'github-hosted') {
    throw 'Run this installer check only on a disposable GitHub-hosted Windows runner.'
}
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Oyudent Warehouse'
$exe = Join-Path $dir 'OyudentWarehouse.exe'
$uninstaller = Join-Path $dir 'unins000.exe'
$reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Oyudent.Warehouse_is1'
$links = foreach ($folder in 'Programs', 'DesktopDirectory') {
    Join-Path ([Environment]::GetFolderPath($folder)) 'Oyudent Warehouse.lnk'
}
foreach ($item in @($dir, $reg) + $links) {
    if (Test-Path -LiteralPath $item) { throw "Existing installation or shortcut found at $item" }
}
$flags = @('/SP-', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/NOCLOSEAPPLICATIONS', '/NORESTARTAPPLICATIONS')
$shell = New-Object -ComObject WScript.Shell

function Test-WarehouseInstallation {
    if ((Get-ItemProperty -LiteralPath $reg).DisplayVersion -ne $Version) {
        throw 'Windows Installed apps version mismatch'
    }
    if (!(Test-Path -LiteralPath $uninstaller -PathType Leaf)) { throw 'Missing uninstaller' }
    foreach ($link in $links) {
        if (!(Test-Path -LiteralPath $link) -or $shell.CreateShortcut($link).TargetPath -ne $exe) {
            throw "Missing or incorrect shortcut $link"
        }
    }
    foreach ($line in Get-Content -LiteralPath $Manifest) {
        $name = $line.Substring(65)
        if ((Get-FileHash -LiteralPath (Join-Path $dir $name)).Hash -ne $line.Substring(0,64)) {
            throw "Installed file hash mismatch for $name"
        }
    }
}

$marker = [guid]::NewGuid().ToString('N')
$saved = foreach ($folder in @(
    "$env:APPDATA\Oyudent\WarehouseDemo",
    "$env:LOCALAPPDATA\Oyudent\Warehouse\ai"
)) {
    $null = New-Item -ItemType Directory -Path $folder -Force
    $file = Join-Path $folder "$marker.test"
    Set-Content -LiteralPath $file -Value $marker -NoNewline
    $file
}
try {
    foreach ($pass in 'install', 'reinstall') {
        if ($pass -eq 'reinstall') {
            # Verify that an in-place repair restores a missing helper file.
            Remove-Item -LiteralPath (Join-Path $dir 'assistant\brand\LOCAL_MODEL.md')
        }
        $proc = Start-Process -FilePath $Path -ArgumentList $flags -Wait -PassThru
        if ($proc.ExitCode) { throw "Warehouse $pass failed with exit code $($proc.ExitCode)" }
        Test-WarehouseInstallation
        Write-Host "Verified Warehouse $pass, shortcuts, uninstall registration and all installed files"
    }
} finally {
    if (Test-Path -LiteralPath $uninstaller -PathType Leaf) {
        $proc = Start-Process -FilePath $uninstaller -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait -PassThru
        if ($proc.ExitCode) { throw "Warehouse uninstall failed with exit code $($proc.ExitCode)" }
    }
    foreach ($file in $saved) {
        if ((Get-Content -LiteralPath $file -Raw) -ne $marker) { throw "User data changed at $file" }
        Remove-Item -LiteralPath $file
    }
}
foreach ($item in @($exe, $reg, $uninstaller) + $links) {
    if (Test-Path -LiteralPath $item) { throw "Uninstall left $item behind" }
}
Write-Host 'Verified Windows uninstall and preservation of account and AI folders'
