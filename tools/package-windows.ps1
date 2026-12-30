#requires -Version 7.2
[CmdletBinding()]
param(
    [string]$ReleaseDir = "$PSScriptRoot\..\build\windows\x64\runner\Release",
    [string]$FlutterRoot = $env:FLUTTER_ROOT,
    [string]$NodePath = (Get-Command node.exe -ErrorAction Stop).Source,
    [string]$NodeLicense
)

$ErrorActionPreference = 'Stop'
if (!$IsWindows) { throw 'Windows x64 is required' }
$project = (Resolve-Path -LiteralPath "$PSScriptRoot\..").Path
if (!$FlutterRoot) {
    $FlutterRoot = Split-Path (Split-Path (Get-Command flutter.bat).Source)
}
$pubspec = Get-Content -LiteralPath "$project\pubspec.yaml" -Raw
if ($pubspec -notmatch '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$') {
    throw 'Expected pubspec version X.Y.Z+build'
}
$version = $Matches[1]
$fileVersion = "$version.$($Matches[2])"
$runner = Get-Item -LiteralPath "$ReleaseDir\oyudent_warehouse.exe"
if ($runner.VersionInfo.FileVersionRaw.ToString() -ne $fileVersion) {
    throw "Expected runner version $fileVersion. Rebuild the Windows release."
}

# Pin the same official Windows x64 Node.js 24.24.0 runtime as lib/brand_reader.dart.
if ((Get-FileHash -LiteralPath $NodePath).Hash -ne '48D1892809AC34D21AED7B21B3FBF6D6A4273B34A6637215E02F2D8FCEFCB38E') {
    throw 'Expected the official Node.js v24.24.0 Windows x64 node.exe'
}
if (!$NodeLicense) { $NodeLicense = Join-Path (Split-Path $NodePath) 'LICENSE' }

# App-local C++ runtime for PCs that do not have Visual Studio installed.
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Install the Visual Studio C++ desktop build tools' }
$crt = Get-ChildItem -Path "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory |
    Sort-Object { [version]$_.Parent.Parent.Name } -Descending | Select-Object -First 1
if (!$crt) { throw 'Missing the x64 Visual C++ redistributable files' }

$out = New-Item -ItemType Directory -Force -Path "$project\build\artifacts"
$dest = Join-Path $out.FullName "Oyudent-Warehouse-$version-Windows-x64.exe"
$stagePath = Join-Path $out.FullName ([guid]::NewGuid().ToString('N'))
$stage = New-Item -ItemType Directory -Path $stagePath
try {
    $app = New-Item -ItemType Directory -Path "$stage\app"
    Copy-Item -LiteralPath $runner.FullName -Destination "$app\OyudentWarehouse.exe"
    Copy-Item -Path "$ReleaseDir\*.dll", "$crt\*.dll" -Destination $app.FullName
    Copy-Item -LiteralPath "$ReleaseDir\data" -Recurse -Destination $app.FullName
    Copy-Item -LiteralPath "$FlutterRoot\bin\cache\artifacts\engine\windows-x64-release\license.windows_flutter.md",
        "$project\assets\fonts\Roboto_LICENSE.txt", "$project\assets\Unicode_LICENSE.txt" -Destination $app.FullName

    # Include helper source files only. Local accounts, photos and models stay on the PC.
    $brand = New-Item -ItemType Directory -Path "$app\assistant\brand" -Force
    Copy-Item -LiteralPath "$ReleaseDir\assistant\invoice.ps1", "$ReleaseDir\assistant\install-runtime.ps1",
        "$ReleaseDir\assistant\learn.py" -Destination "$app\assistant"
    Copy-Item -Path "$ReleaseDir\assistant\brand\*.mjs", "$ReleaseDir\assistant\brand\translate.ps1",
        "$ReleaseDir\assistant\brand\LOCAL_MODEL.md" -Destination $brand.FullName
    Copy-Item -LiteralPath $NodePath -Destination "$brand\node.exe"
    if (Test-Path -LiteralPath $NodeLicense -PathType Leaf) {
        Copy-Item -LiteralPath $NodeLicense -Destination "$brand\Node-LICENSE.txt"
    } else {
        Invoke-WebRequest -Uri 'https://raw.githubusercontent.com/nodejs/node/v24.24.0/LICENSE' -OutFile "$brand\Node-LICENSE.txt"
    }

    $files = Get-ChildItem -LiteralPath $app.FullName -File -Force -Recurse | Sort-Object FullName
    $manifest = foreach ($file in $files) {
        $name = [IO.Path]::GetRelativePath($app.FullName, $file.FullName).Replace('\', '/')
        if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $name -match '(^|/)(\.git|\.env|runtime|product-data|photos|adapters|models|accounts|node_modules)(/|$)|\.(gguf|safetensors|sqlite3?|db|pdb|log|jsonl|pyc|pem|key|csv)$') {
            throw "Unexpected file $name"
        }
        (Get-FileHash -LiteralPath $file.FullName).Hash + ' ' + $name
    }
    [IO.File]::WriteAllLines("$stage\files.txt", [string[]]$manifest, [Text.UTF8Encoding]::new($false))
    [IO.Compression.ZipFile]::CreateFromDirectory($app.FullName, "$stage\app.zip", 'Optimal', $false)
    $source = Get-Content -LiteralPath "$PSScriptRoot\windows\Launcher.cs.in" -Raw
    $source.Replace('__FILE_VERSION__', $fileVersion).Replace('__VERSION__', $version) |
        Set-Content -LiteralPath "$stage\Launcher.cs" -Encoding utf8BOM
    Push-Location -LiteralPath $stage.FullName
    try {
        & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 /optimize+ /debug- `
            /reference:System.IO.Compression.dll /reference:System.Windows.Forms.dll `
            "/win32icon:$project\windows\runner\resources\app_icon.ico" /resource:files.txt,files.txt `
            /resource:app.zip,app.zip /out:Warehouse.exe Launcher.cs
        if ($LASTEXITCODE) { throw 'Windows launcher compilation failed' }
    } finally {
        Pop-Location
    }
    & "$PSScriptRoot\verify-windows.ps1" -Path "$stage\Warehouse.exe"
    # Build from the exact same payload. Keep the portable launcher as the
    # only pipeline result for existing callers of this script.
    $iscc = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'
    if (!(Test-Path -LiteralPath $iscc)) {
        $iscc = (Get-Command ISCC.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }
    & $iscc /Q "/DWarehouseVersion=$version" "/DWarehouseFileVersion=$fileVersion" `
        "/DWarehouseSource=$($app.FullName)" "/O$($stage.FullName)" "$PSScriptRoot\windows\Warehouse.iss" | Out-Host
    if ($LASTEXITCODE) { throw 'Windows installer compilation failed' }
    $setup = Get-Item -LiteralPath "$stage\Oyudent-Warehouse-$version-Setup-x64.exe"
    if ($setup.VersionInfo.FileVersionRaw.ToString() -ne $fileVersion) {
        throw "Expected installer version $fileVersion"
    }
    if ($env:GITHUB_ACTIONS -eq 'true' -and $env:WAREHOUSE_TEST_RUNNER -eq 'github-hosted') {
        & "$PSScriptRoot\test-installer.ps1" -Path $setup.FullName -Manifest "$stage\files.txt" -Version $version
    }
    Copy-Item -LiteralPath $setup.FullName -Destination $out.FullName -Force
    Copy-Item -LiteralPath "$stage\Warehouse.exe" -Destination $dest -Force
    Get-Item -LiteralPath $dest
} finally {
    $resolved = (Resolve-Path -LiteralPath $stage.FullName).Path
    if ($resolved -eq $stagePath -and (Split-Path $resolved -Parent) -eq $out.FullName) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
