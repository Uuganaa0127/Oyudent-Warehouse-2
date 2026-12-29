# Windows PowerShell 5.1. The caller has verified both release archive hashes
# and will publish the new directory only after all files have been extracted.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$stage = $env:OYUDENT_RUNTIME_STAGE
$folder = Join-Path $stage 'files'
if (Test-Path -LiteralPath $folder) { throw 'existing' }
$null = [IO.Directory]::CreateDirectory($folder)
$total = 0L
foreach ($name in @('runtime', 'cuda')) {
    $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $stage ($name + '.zip')))
    try {
        foreach ($entry in $zip.Entries) {
            if (!$entry.Name) { continue }
            if ($entry.FullName -match '(^[\\/]|:|(^|[\\/])\.\.([\\/]|$))') { throw 'path' }
            $file = [IO.Path]::GetFileName($entry.FullName)
            if ($file -notmatch '^(llama-server\.exe|[\w.+-]+\.dll|(?:license|notice|copying)[\w. -]*)$') { continue }
            $total += $entry.Length
            if ($total -gt 2200MB) { throw 'size' }
            if ($file -match '^(license|notice|copying)') { $file = "$name-$file" }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $folder $file), $false)
        }
    } finally { $zip.Dispose() }
}
foreach ($file in @('llama-server.exe', 'ggml-cuda.dll', 'cudart64_*.dll', 'cublas64_*.dll')) {
    if (!(Get-ChildItem -LiteralPath $folder -Filter $file -File | Where-Object { $_.Length -gt 0 })) {
        throw 'incomplete'
    }
}
[Console]::Out.Write('{"ok":true}')
