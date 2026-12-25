param([switch]$service, [switch]$dryRun, [string]$dryRunStrategy)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$DataDir = Join-Path $Root 'config'
$ConfigPath = Join-Path $DataDir 'config.json'
$LogPath = Join-Path $DataDir 'service.log'
$Port = 17845
$Listener = [System.Net.HttpListener]::new()
$Listener.Prefixes.Add("http://127.0.0.1:$Port/")
$Worker = $null

function Write-Log([string]$Message) {
  $line = "$(Get-Date -Format s) $Message"
  Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
}

function Ensure-Config {
  if (!(Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir | Out-Null }
  if (!(Test-Path $ConfigPath)) {
    $default = [ordered]@{
      enabled = $false
      strategy = ''
      game_filter = 'disabled'
      ipset_mode = 'none'
      youtube_ws = $false
      updated_at = (Get-Date).ToUniversalTime().ToString('o')
    }
    $default | ConvertTo-Json | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
  }
}

function Read-Config { Ensure-Config; return (Get-Content -Raw -LiteralPath $ConfigPath | ConvertFrom-Json) }

function Save-Config($Config) {
  $timestamp = (Get-Date).ToUniversalTime().ToString('o')
  if ($null -eq $Config.PSObject.Properties['updated_at']) {
    $Config | Add-Member -NotePropertyName 'updated_at' -NotePropertyValue $timestamp
  } else {
    $Config.updated_at = $timestamp
  }
  $Config | ConvertTo-Json | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
}

function Stop-Bypass {
  if ($script:Worker -and !$script:Worker.HasExited) {
    Stop-Process -Id $script:Worker.Id -Force -ErrorAction SilentlyContinue
    Write-Log "Stopped winws process"
  }
  $script:Worker = $null
}

function Get-StrategyFile([string]$Name) {
  if ([string]::IsNullOrWhiteSpace($Name)) { return $null }
  $path = [IO.Path]::GetFullPath((Join-Path $Root $Name))
  $rootPath = [IO.Path]::GetFullPath($Root)
  if (!$path.StartsWith($rootPath, [StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid strategy path' }
  if ([IO.Path]::GetExtension($path) -ne '.bat' -or !(Test-Path -LiteralPath $path)) { throw 'Strategy file not found' }
  return $path
}

function Get-ConfigValue($Config, [string]$Name, $Fallback) {
  $value = $Config.PSObject.Properties[$Name].Value
  if ($null -eq $value) { return $Fallback }
  return $value
}

function Get-StrategyArguments($Config, [string]$StrategyPath) {
  $lines = [IO.File]::ReadAllLines($StrategyPath, [Text.Encoding]::UTF8)
  $start = -1
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '(?i)\bwinws2?\.exe\b') { $start = $i; break }
  }
  if ($start -lt 0) { throw 'The strategy does not contain a winws executable command' }

  $command = ''
  $continued = $true
  while ($continued -and $start -lt $lines.Count) {
    $line = $lines[$start].Trim()
    $start++
    if ($line.Length -eq 0) { continue }
    $continued = $line.EndsWith('^')
    if ($continued) { $line = $line.Substring(0, $line.Length - 1).TrimEnd() }
    $command += $line + ' '
  }
  $command = $command -replace '(?i)^.*?\bwinws2?\.exe\b\s*"?', ''

  $gameMode = [string](Get-ConfigValue $Config 'game_filter' 'disabled')
  if ($gameMode -eq 'True') { $gameMode = 'tcp+udp' }
  if ($gameMode -eq 'False') { $gameMode = 'disabled' }
  $gameTcp = if ($gameMode -in @('tcp','tcp+udp')) { '1024-65535' } else { '12' }
  $gameUdp = if ($gameMode -in @('udp','tcp+udp')) { '1024-65535' } else { '12' }
  $youtubeOptions = ''
  $youtubeProfile = ''
  if ([bool](Get-ConfigValue $Config 'youtube_ws' $false)) {
    $youtubeOptions = '--wf-tcp-empty=1 --ipcache-hostname=1 --lua-init=@"' + (Join-Path $Root 'lua\wssize-retry.lua') + '"'
    $youtubeProfile = '--name="GooglevideoWS" --filter-tcp=443 --hostlist-domains=googlevideo.com --payload=all --lua-desync=wssize_first_retry --lua-desync=wssize_fixer:wsize=1:scale=1 --payload=tls_client_hello --new'
  }
  $bin = (Join-Path $Root 'bin\')
  $lists = (Join-Path $Root 'lists\')
  $lua = (Join-Path $Root 'lua\')
  $command = $command.Replace('%~dp0', "$Root\")
  $command = $command.Replace('%BIN%', $bin).Replace('%LISTS%', $lists).Replace('%LUA%', $lua)
  $command = $command.Replace('%GameFilterTCP%', $gameTcp).Replace('%GameFilterUDP%', $gameUdp)
  $command = $command.Replace('%GameFilter%', $gameTcp).Replace('%YoutubeWSOptions%', $youtubeOptions).Replace('%YoutubeWSProfile%', $youtubeProfile)
  $command = $command -replace '\s+', ' '
  return $command.Trim()
}

function Start-Bypass($Config) {
  Stop-Bypass
  if (!$Config.enabled -or [string]::IsNullOrWhiteSpace($Config.strategy)) {
    Write-Log 'Bypass remains disabled: no active strategy'
    return
  }
  $winws = Join-Path $Root 'bin\winws2.exe'
  if (!(Test-Path $winws)) {
    Write-Log 'Bypass requested, but bin\winws2.exe is missing'
    return
  }
  try {
    $strategyPath = Get-StrategyFile $Config.strategy
    $arguments = Get-StrategyArguments $Config $strategyPath
    Write-Log "Starting winws2 with strategy '$($Config.strategy)': $arguments"
    $stdout = Join-Path $DataDir 'winws2.stdout.log'
    $stderr = Join-Path $DataDir 'winws2.stderr.log'
    $script:Worker = Start-Process -FilePath $winws -ArgumentList $arguments -WorkingDirectory (Join-Path $Root 'bin') -WindowStyle Hidden -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
    Start-Sleep -Milliseconds 300
    if ($script:Worker.HasExited) { Write-Log "winws2 exited immediately with code $($script:Worker.ExitCode)" }
  } catch {
    Write-Log "Failed to start winws2: $($_.Exception.Message)"
  }
}

function Send-Json($Context, $Object, [int]$Status = 200) {
  $bytes = [Text.Encoding]::UTF8.GetBytes(($Object | ConvertTo-Json -Depth 8))
  $Context.Response.StatusCode = $Status
  $Context.Response.ContentType = 'application/json; charset=utf-8'
  $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
  $Context.Response.Close()
}

function Send-Text($Context, [string]$Text, [string]$Type) {
  $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
  $Context.Response.ContentType = $Type
  $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
  $Context.Response.Close()
}

function Send-File($Context, [string]$Path, [string]$Type) {
  # Read the file as bytes. This avoids Windows PowerShell 5.1 converting
  # UTF-8 source files through the system code page before they reach the browser.
  $bytes = [IO.File]::ReadAllBytes($Path)
  $Context.Response.ContentType = $Type
  $Context.Response.ContentLength64 = $bytes.Length
  $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
  $Context.Response.Close()
}

function Get-Strategies {
  @(Get-ChildItem -LiteralPath $Root -Filter '*.bat' -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike 'service*' } |
    Sort-Object Name |
    ForEach-Object { [ordered]@{ name = $_.Name; path = $_.FullName } })
}

function Resolve-ListPath([string]$Name) {
  $allowed = @('list-general.txt','list-google.txt','list-exclude.txt','list-general-user.txt','list-exclude-user.txt','ipset-all.txt','ipset-exclude.txt','ipset-exclude-user.txt')
  if ($allowed -notcontains $Name) { throw 'Unknown list file' }
  $path = [IO.Path]::GetFullPath((Join-Path $Root (Join-Path 'lists' $Name)))
  $listsRoot = [IO.Path]::GetFullPath((Join-Path $Root 'lists'))
  if (!$path.StartsWith($listsRoot, [StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid list path' }
  return $path
}

function Save-List([string]$Name, [string]$Content) {
  $path = Resolve-ListPath $Name
  $utf8NoBom = [Text.UTF8Encoding]::new($false)
  [IO.File]::WriteAllText($path, $Content, $utf8NoBom)
  Write-Log "Updated list $Name"
}

Ensure-Config
$config = Read-Config
if ($dryRun) {
  if ($dryRunStrategy) { $config.strategy = $dryRunStrategy; $config.enabled = $true }
  if (!$config.strategy) { Write-Output 'No strategy selected'; exit 0 }
  try { Write-Output (Get-StrategyArguments $config (Get-StrategyFile $config.strategy)) } catch { Write-Error $_.Exception.Message; exit 1 }
  exit 0
}
Start-Bypass $config
$Listener.Start()
Write-Log "Service listening on http://127.0.0.1:$Port/"

try {
  while ($Listener.IsListening) {
    $context = $Listener.GetContext()
    try {
      $path = $context.Request.Url.AbsolutePath
      if ($path -eq '/') {
        Send-File $context (Join-Path $Root 'web\index.html') 'text/html; charset=utf-8'
      } elseif ($path -eq '/app.js') {
        Send-File $context (Join-Path $Root 'web\app.js') 'application/javascript; charset=utf-8'
      } elseif ($path -eq '/api/status' -and $context.Request.HttpMethod -eq 'GET') {
        $current = Read-Config
        $running = $false
        if ($script:Worker -and !$script:Worker.HasExited) { $running = $true }
        Send-Json $context ([ordered]@{ config = $current; strategies = @(Get-Strategies); bypass_process = $running })
      } elseif ($path -eq '/api/lists' -and $context.Request.HttpMethod -eq 'GET') {
        $names = @('list-general.txt','list-google.txt','list-exclude.txt','list-general-user.txt','list-exclude-user.txt','ipset-all.txt','ipset-exclude.txt','ipset-exclude-user.txt')
        $items = @($names | ForEach-Object {
          $file = Resolve-ListPath $_
          [ordered]@{ name = $_; content = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8) }
        })
        Send-Json $context $items
      } elseif ($path -eq '/api/lists' -and $context.Request.HttpMethod -eq 'POST') {
        $reader = [IO.StreamReader]::new($context.Request.InputStream, [Text.Encoding]::UTF8)
        $incoming = $reader.ReadToEnd() | ConvertFrom-Json
        if (!$incoming.name -or $null -eq $incoming.content) { throw 'List name and content are required' }
        Save-List $incoming.name ([string]$incoming.content)
        Start-Bypass (Read-Config)
        Send-Json $context ([ordered]@{ ok = $true; message = 'List saved and configuration reapplied' })
      } elseif ($path -eq '/api/config' -and $context.Request.HttpMethod -eq 'POST') {
        $reader = [IO.StreamReader]::new($context.Request.InputStream)
        $incoming = $reader.ReadToEnd() | ConvertFrom-Json
        $allowedModes = @('none','loaded','any')
        if ($allowedModes -notcontains $incoming.ipset_mode) { throw 'Invalid ipset_mode' }
        $allowedGameModes = @('disabled','tcp','udp','tcp+udp')
        if ($allowedGameModes -notcontains $incoming.game_filter) { throw 'Invalid game_filter' }
        $config = $incoming
        Save-Config $config
        Start-Bypass $config
        Send-Json $context ([ordered]@{ ok = $true; config = $config })
      } else {
        Send-Json $context @{ error = 'Not found' } 404
      }
    } catch {
      Write-Log "Request error: $($_.Exception.Message)"
      try { Send-Json $context @{ error = $_.Exception.Message } 500 } catch {}
    }
  }
} finally {
  Stop-Bypass
  $Listener.Stop()
  $Listener.Close()
}
