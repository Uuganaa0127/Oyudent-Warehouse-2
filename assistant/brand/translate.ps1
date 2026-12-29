# Windows PowerShell 5.1. Text translation only. This worker never fetches pages or downloads models.
param([switch]$CheckOnly)
if ($env:OYUDENT_BRAND_PROBE -eq '1') { $CheckOnly = $true }
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
function Complete-Request($result) {
    $json = ConvertTo-Json -InputObject $result -Compress -Depth 5
    [Console]::Out.Write($json)
}

function Test-LocalFile([string]$path) {
    return ($path -match '^[A-Za-z]:[\\/]' -and (Test-Path -LiteralPath $path -PathType Leaf))
}

function Test-TextModel([string]$path, [switch]$Projector) {
    if (!(Test-LocalFile $path) -or $path -notmatch '\.gguf$' -or
        (!$Projector -and [IO.Path]::GetFileName($path) -match 'mmproj|of-\d+')) { return $false }
    $minimum = if ($Projector) { 10000000 } else { 1000000000 }
    try {
        $file = [IO.File]::OpenRead($path)
        try {
            $header = [byte[]]::new(4)
            return ($file.Length -gt $minimum -and $file.Read($header,0,4) -eq 4 -and
                [Text.Encoding]::ASCII.GetString($header) -eq 'GGUF')
        } finally { $file.Dispose() }
    } catch { return $false }
}

# Search existing weights only. Code and runtime binaries from the older
# application are never loaded. Portable Qwen files are verified before use.
function Get-TextModels([string]$choice) {
    $homeDir = $env:USERPROFILE
    $neutral = Join-Path $homeDir 'Oyudent-AI\Models'
    $roots = @($neutral, "$neutral\Qwen3-4B", "$neutral\Qwen3-8B", "$neutral\Qwen3-VL-4B",
        "$homeDir\AppData\Local\Oyudent\Warehouse\data\runtime\translator",
        "$homeDir\Documents\Oyudent-warehouse-ai\app\runtime\translator")
    if ($env:OYUDENT_WAREHOUSE_AI -match '^[A-Za-z]:[\\/]') {
        $roots += Join-Path $env:OYUDENT_WAREHOUSE_AI 'runtime\translator'
    }
    foreach ($name in @('Oyudent-Warehouse-Assistant','Oyudent-Warehouse-Agent-v2')) {
        $roots += "$homeDir\Downloads\$name\$name\runtime\translator"
        $roots += "$homeDir\Downloads\$name\runtime\translator"
    }
    $desktop = Join-Path $homeDir 'AppData\Local\Oyudent\WarehouseDesktop'
    if (Test-Path -LiteralPath $desktop -PathType Container) {
        $roots += @(Get-ChildItem -LiteralPath $desktop -Filter 'App-*' -Directory -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | ForEach-Object { Join-Path $_.FullName 'runtime\translator' })
    }
    $roots = @($roots | Where-Object { Test-Path -LiteralPath $_ -PathType Container })
    $profiles = @(
        @{id='qwen4b'; name='Qwen3 4B Instruct'; repo='unsloth--Qwen3-4B-Instruct-2507-GGUF'; pattern='Qwen3-4B-Instruct-2507-Q4_K_M.gguf'; hash='3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597'},
        @{id='qwen8b'; name='Qwen3 8B'; repo='unsloth--Qwen3-8B-GGUF'; pattern='Qwen3-8B-Q4_K_M.gguf'; hash='120307ba529eb2439d6c430d94104dabd578497bc7bfe7e322b5d9933b449bd4'},
        @{id='qwen'; name='Qwen3-VL 4B'; repo=@('Qwen--Qwen3-VL-4B-Instruct-GGUF','unsloth--Qwen3-VL-4B-Instruct-GGUF'); pattern='*Qwen3*VL*4B*Q4*.gguf'},
        @{id='gemma'; name='Gemma 4 E2B'; repo='unsloth--gemma-4-E2B-it-GGUF'; pattern='gemma-4-E2B-it-*Q4*.gguf'}
    )
    $custom = if ($choice -match '^[A-Za-z]:[\\/]') { $choice } else { $env:OYUDENT_BRAND_GGUF }
    if ($custom -and (Test-TextModel $custom)) {
        @{id=$custom; name=[IO.Path]::GetFileNameWithoutExtension($custom); path=$custom}
    }
    foreach ($profile in $profiles) {
        if (!$CheckOnly -and $choice -ne 'auto' -and $choice -ne $profile.id) { continue }
        if ($env:OYUDENT_MANAGED_SERVER -and $profile.id -eq 'qwen') {
            # Never let another matching GGUF shadow the verified download.
            $path = Join-Path $neutral 'Qwen3-VL-4B\Qwen3VL-4B-Instruct-Q4_K_M.gguf'
            if (Test-TextModel $path) { @{id=$profile.id; name=$profile.name; path=$path} }
            continue
        }
        # Setup and invoice reading pick a complete vision pair first. Avoid
        # using another copy from an older translator when that pair exists.
        $vision = $profile.id -in @('qwen','gemma')
        $folders = @()
        if (!$vision) { $folders = $roots }
        if ($profile.id -eq 'qwen') { $folders += "$neutral\Qwen3-VL-4B" }
        foreach ($repo in $profile.repo) {
            $cache = Join-Path $homeDir ('.cache\huggingface\hub\models--' + $repo + '\snapshots')
            if (Test-Path -LiteralPath $cache -PathType Container) {
                $folders += @(Get-ChildItem -LiteralPath $cache -Directory -ErrorAction SilentlyContinue |
                    Sort-Object LastWriteTime -Descending | ForEach-Object FullName)
            }
        }
        if ($vision) { $folders += $roots }
        $fallback = $null
        foreach ($folder in $folders) {
            $model = Get-ChildItem -LiteralPath $folder -Filter $profile.pattern -File -ErrorAction SilentlyContinue |
                Sort-Object { $_.Name -ne 'Qwen3VL-4B-Instruct-Q4_K_M.gguf' }, Name |
                Where-Object { Test-TextModel $_.FullName } | Select-Object -First 1
            if (!$model) { continue }
            if ($vision) {
                $adapter = Get-ChildItem -LiteralPath $folder -Filter '*mmproj*.gguf' -File -ErrorAction SilentlyContinue |
                    Where-Object { Test-TextModel $_.FullName -Projector } | Select-Object -First 1
                if (!$adapter) {
                    if (!$fallback) { $fallback = $model }
                    continue
                }
            }
            $fallback = $model
            break
        }
        if ($fallback) { @{id=$profile.id; name=$profile.name; path=$fallback.FullName; hash=$profile.hash} }
    }
}

function Get-ReaderDevices {
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (!(Test-Path -LiteralPath $smi -PathType Leaf)) {
        $smi = Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVSMI\nvidia-smi.exe'
    }
    if (!(Test-Path -LiteralPath $smi -PathType Leaf)) { return }
    try {
        $gpus = & $smi --query-gpu=name,memory.total,memory.free,uuid --format=csv,noheader,nounits 2>$null
        if ($LASTEXITCODE -eq 0) { return $gpus }
    } catch {}
}

function Get-ReaderProfile {
    $choice = [string]$env:OYUDENT_READER_MODEL
    $cpu = $choice.StartsWith('cpu:')
    if ($cpu) { $choice = $choice.Substring(4) }
    if (!$choice) { $choice = 'auto' }
    $models = @(Get-TextModels $choice)
    if ($choice -eq 'auto' -and $env:OYUDENT_BRAND_GGUF) { $choice = $env:OYUDENT_BRAND_GGUF }
    $selected = $models | Where-Object { $choice -eq 'auto' -or $_.id -eq $choice } | Select-Object -First 1
    $managed = $env:OYUDENT_MANAGED_SERVER -and ($selected.id -eq 'qwen' -or !$env:OYUDENT_BRAND_LLAMA_SERVER)
    $portable = Join-Path $env:USERPROFILE 'Oyudent-AI\Runtime\llama-b13747\llama-server.exe'
    $exe = if ($managed) { $env:OYUDENT_MANAGED_SERVER }
    elseif ($env:OYUDENT_BRAND_LLAMA_SERVER) { $env:OYUDENT_BRAND_LLAMA_SERVER }
    elseif (Test-LocalFile $portable) { $portable }
    else {
        Join-Path $env:USERPROFILE '.unsloth\llama.cpp\build\bin\Release\llama-server.exe'
    }
    $summary = @{
        ready=$false; eligible=$false; gpu='No NVIDIA GPU detected'; reason='Requires RTX 3060 or better'
        cpu=$cpu; managed=$managed; exe=$exe; models=$models; model=$selected.path; name=$selected.name; id=$selected.id
        required=5200; runtime=((Test-LocalFile $exe) -and [IO.Path]::GetFileName($exe) -eq 'llama-server.exe')
    }
    if ($selected.id -eq 'qwen8b') { $summary.required = 7200 }
    if ($cpu) {
        $env:CUDA_VISIBLE_DEVICES = '-1'
        $summary.gpu = 'CPU'
        $summary.eligible = $true
        $summary.required = 0
    } else {
        $index = -1
        $requestedGpu = $env:OYUDENT_BRAND_GPU
        if ($requestedGpu) { $summary.reason = 'Check OYUDENT_BRAND_GPU and the RTX 3060 minimum.' }
        foreach ($gpu in (Get-ReaderDevices)) {
            $index++
            $v = $gpu -split '\s*,\s*'
            if ($v.Count -ne 4 -or $v[1] -notmatch '^\d+$' -or $v[2] -notmatch '^\d+$') { continue }
            if ($requestedGpu -and $requestedGpu -ne [string]$index -and $requestedGpu -ne $v[3]) { continue }
            $eligible = $v[0] -match '\bRTX\s+(\d{2})(\d{2})\b' -and
                [int]$Matches[1] -ge 30 -and [int]$Matches[2] -ge 60 -and [int]$v[1] -ge 5800
            if ($summary.eligible -and (!$eligible -or [int]$v[2] -le $summary.free)) { continue }
            $summary.gpu = $v[0]
            $summary.total = [int]$v[1]
            $summary.free = [int]$v[2]
            $summary.eligible = $eligible
            if ($eligible) { $env:CUDA_VISIBLE_DEVICES = $v[3] }
        }
        if (!$summary.eligible) { return $summary }
    }
    if (!$summary.runtime) {
        $summary.reason = 'Run local AI setup to install llama-server.exe.'
        return $summary
    }
    if (!$selected) {
        $summary.reason = 'Choose an installed model or select a local GGUF file.'
        return $summary
    }
    if (!$managed -and !$cpu -and $exe -ne $portable) {
        $studio = Join-Path $env:USERPROFILE '.unsloth\studio\unsloth_studio\Lib\site-packages\torch\lib'
        if (Test-Path -LiteralPath $studio) { $env:PATH = "$studio;$env:PATH" }
    }
    if (!$cpu -or $CheckOnly) {
        $summary.reason = if ($cpu) { 'CPU runtime unavailable. Run local AI setup.' } else { 'CUDA runtime unavailable' }
        $before = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $probe = if ($cpu) { '--version' } else { '--list-devices' }
            $devices = & $summary.exe $probe 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { return $summary }
            $summary.cuda = !$cpu -and $devices -match 'CUDA0:.*RTX'
        } catch {
            return $summary
        } finally { $ErrorActionPreference = $before }
        if (!$cpu -and !$summary.cuda) { return $summary }
    }
    if (!$cpu -and $summary.free -lt $summary.required) {
        $summary.reason = 'GPU busy. Free ' + $summary.required + ' MiB or choose CPU.'
        return $summary
    }
    if (!$CheckOnly -and $selected.hash) {
        # The desktop runner may start without the optional PowerShell
        # Utility module. Hash the read-only stream directly instead.
        $algorithm = [Security.Cryptography.SHA256]::Create()
        try {
            $stream = [IO.File]::OpenRead($selected.path)
            try { $hash = [BitConverter]::ToString($algorithm.ComputeHash($stream)).Replace('-','') }
            finally { $stream.Dispose() }
        } finally { $algorithm.Dispose() }
        if ($hash -ne $selected.hash) {
            $summary.reason = 'The Warehouse AI model failed verification. Choose a different GGUF.'
            return $summary
        }
    }
    $summary.engine = if ($cpu) { 'CPU' } else { 'CUDA' }
    $summary.ready = $true
    $summary.reason = $summary.name + ' ready on ' + $summary.engine
    return $summary
}

function Invoke-Translation($profile,$messages) {
    Add-Type -AssemblyName System.Net.Http
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.UseProxy = $false
    $handler.AllowAutoRedirect = $false
    $http = [Net.Http.HttpClient]::new($handler)
    $http.Timeout = if ($profile.cpu) { [TimeSpan]::FromSeconds(360) } else { [TimeSpan]::FromSeconds(90) }
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()
    $hostUrl = "http://127.0.0.1:$port"
    $key = [guid]::NewGuid().ToString('N')
    $http.DefaultRequestHeaders.Authorization = [Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',$key)
    $options = @('--offline','--host','127.0.0.1','--port',$port,'--api-key',$key,
        '--no-webui','--no-warmup','--log-disable','--parallel','1','--ctx-size','6144',
        '--reasoning','off',
        '--model',('"' + $profile.model + '"'))
    if ($profile.managed) { $options += '--no-mmproj' }
    if ($profile.cpu) {
        $options += @('--device','none','--n-gpu-layers','0','--threads','6','--timeout','360')
    } else {
        $options += @('--device','CUDA0','--n-gpu-layers','99')
    }
    $server = $null
    try {
        $server = Start-Process -FilePath $profile.exe -ArgumentList $options -WindowStyle Hidden -PassThru
        $watch = [Diagnostics.Stopwatch]::StartNew()
        while ($true) {
            if ($server.HasExited -or $watch.Elapsed.TotalSeconds -gt 120) { throw 'Model unavailable.' }
            $poll = [Threading.CancellationTokenSource]::new(2000)
            try {
                $response = $http.GetAsync("$hostUrl/health",$poll.Token).GetAwaiter().GetResult()
                $ok = $response.IsSuccessStatusCode
                $response.Dispose()
                if ($ok) { break }
            } catch {} finally { $poll.Dispose() }
            Start-Sleep -Milliseconds 250
        }

        $schema = @{
            type = "object"
            properties = @{ en = @{type="string"}; mn = @{type="string"}; mnName = @{type="string"} }
            required = @("en","mn","mnName")
            additionalProperties = $false
        }
        $maxTokens = [math]::Min(2200, [math]::Max(480, $messages[1].content.Length * 2))
        $body = @{
            messages=@($messages[0],$messages[1]); temperature=0.2; repeat_penalty=1.08; stream=$false; max_tokens=$maxTokens
            response_format=@{type="json_object";schema=$schema}
        }
        $payload = [Net.Http.StringContent]::new((ConvertTo-Json -InputObject $body -Depth 8 -Compress),[Text.Encoding]::UTF8,"application/json")
        try {
            $reply = $http.PostAsync("$hostUrl/v1/chat/completions",$payload).GetAwaiter().GetResult()
            $null = $reply.EnsureSuccessStatusCode()
            $json = $reply.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
            if ($json.choices[0].finish_reason -eq "length") { throw "Incomplete translation." }
            $answer = [string]$json.choices[0].message.content | ConvertFrom-Json
            if (!$answer.en -or !$answer.mn -or !$answer.mnName) { throw "Incomplete translation." }
            return @{ en=$answer.en; mn=$answer.mn; mnName=$answer.mnName; source=($profile.name + ' (' + $profile.engine + ')') }
        } finally {
            if ($reply) { $reply.Dispose() }
            $payload.Dispose()
        }
    } finally {
        if ($server -and !$server.HasExited) { $server.Kill(); $null = $server.WaitForExit(3000) }
        $http.Dispose()
        $handler.Dispose()
    }
}


try {
    if (!$CheckOnly) { $messages = $env:OYUDENT_TRANSLATE_JSON | ConvertFrom-Json }
    $env:OYUDENT_TRANSLATE_JSON = $null
    $profile = Get-ReaderProfile
    if ($CheckOnly) {
        Complete-Request @{
            gpu=$profile.gpu; freeMiB=$profile.free; totalMiB=$profile.total; requiredMiB=$profile.required
            eligible=$profile.eligible; cuda=[bool]$profile.cuda; cpu=$profile.cpu; runtime=$profile.runtime
            ready=$profile.ready; model=$profile.name; location=$profile.model; id=$profile.id
            models=$profile.models; status=$profile.reason
        }
    } elseif (!$profile.ready) { Complete-Request @{error=$profile.reason} }
    else {
        Complete-Request (Invoke-Translation $profile $messages)
    }
} catch {
    Complete-Request @{error="Local translation failed. Check the selected GGUF model and available memory, then retry with shorter source text."}
}
