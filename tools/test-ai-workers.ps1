# Windows-only smoke tests. No network, existing models, or client data needed.
# The Node executable shipped by the Windows build stands in for --version.
# It rejects llama.cpp arguments, so a real inference must fail cleanly.
$ErrorActionPreference = 'Stop'
$workerRoot = Join-Path $PSScriptRoot '..\assistant'
$temp = Join-Path ([IO.Path]::GetTempPath()) ('Warehouse probe ' + [guid]::NewGuid().ToString('N'))
$server = Join-Path $temp 'llama-server.exe'
$folder = Join-Path $temp 'Oyudent-AI\Models\Qwen3-VL-4B'
$model = Join-Path $folder 'Qwen3VL-4B-Instruct-Q4_K_M.gguf'
$projector = Join-Path $folder 'mmproj-Qwen3VL-4B-Instruct-Q8_0.gguf'

function Write-ModelFixture($path, $size) {
    # Reserve the length but only write a header. These are not model weights.
    $stream = [IO.File]::Create($path)
    try {
        $stream.Write([Text.Encoding]::ASCII.GetBytes('GGUF'),0,4)
        $stream.SetLength($size)
    } finally { $stream.Dispose() }
}

function Read-Probe([string]$mode) {
    $product = $mode -eq 'product'
    $worker = if ($product) { 'brand\translate.ps1' } else { 'invoice.ps1' }
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $exe
    # Match the app's invocation on Windows. Only the bundled worker source
    # goes on the command line. Documents and settings stay in the environment.
    foreach ($arg in '-NoLogo','-NoProfile','-NonInteractive','-WindowStyle','Hidden','-STA','-Command') {
        $info.ArgumentList.Add($arg)
    }
    $info.ArgumentList.Add([IO.File]::ReadAllText((Join-Path $workerRoot $worker)))
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $vars = $info.EnvironmentVariables
    $vars['USERPROFILE'] = $temp
    $vars['OYUDENT_MANAGED_SERVER'] = $server
    $vars['OYUDENT_READER_MODE'] = $mode
    $vars['OYUDENT_INVOICE_CPU'] = '1'
    $vars['OYUDENT_READER_MODEL'] = if ($product) { 'cpu:qwen' } else { 'qwen' }
    $vars['OYUDENT_BRAND_PROBE'] = '1'
    $vars['OYUDENT_BRAND_LLAMA_SERVER'] = Join-Path $temp 'invalid\llama-server.exe'
    $vars['OYUDENT_READER_FILE'] = Join-Path $temp 'do-not-open.invalid'
    foreach ($key in 'OYUDENT_WAREHOUSE_AI','OYUDENT_BRAND_GGUF','OYUDENT_TRANSLATE_JSON','NODE_OPTIONS') {
        $vars.Remove($key)
    }
    $child = [Diagnostics.Process]::Start($info)
    try {
        $output = $child.StandardOutput.ReadToEndAsync()
        $errors = $child.StandardError.ReadToEndAsync()
        if (!$child.WaitForExit(30000)) { $child.Kill(); throw "$mode probe timed out" }
        if ($child.ExitCode -ne 0 -or !$output.Result) { throw "$mode probe failed. $($errors.Result)" }
        $response = ConvertFrom-Json -InputObject $output.Result
        if ($response.error -or $response.cpu -ne $true -or $response.ready -isnot [bool]) {
            throw "Invalid $mode response. $($output.Result)"
        }
        return $response
    } finally { $child.Dispose() }
}

try {
    $null = [IO.Directory]::CreateDirectory($folder)
    Copy-Item -LiteralPath (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source -Destination $server
    if ((Read-Probe product).ready -or (Read-Probe status).ready) { throw 'Missing model reported ready' }
    Write-ModelFixture $model 1GB
    $translation = Read-Probe product
    if (!$translation.ready -or !$translation.eligible -or $translation.location -ne $model) {
        throw 'CPU translation should find managed Qwen without NVIDIA or a projector'
    }
    if ((Read-Probe status).ready) { throw 'Missing projector reported ready' }
    Write-ModelFixture $projector 10MB
    $invoice = Read-Probe status
    if (!$invoice.ready -or $invoice.model -ne $model -or $invoice.projector -ne $projector) {
        throw 'CPU invoice reader did not find the pinned pair'
    }
    $result = Read-Probe selftest
    if ($result.ready -or $result.status -notmatch 'image test failed') {
        throw 'A successful version check must not count as successful inference'
    }
    Remove-Item -LiteralPath $server
    if ((Read-Probe product).ready -or (Read-Probe status).ready) { throw 'Missing runtime reported ready' }
    Write-Host 'CPU worker probes passed. Real model inference requires a separate test.'
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
