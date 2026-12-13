# Vatio: registra cada encendido del PC y lo que consume. Panel en http://localhost:8770
param([int]$Port = 8770)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$inv = [Globalization.CultureInfo]::InvariantCulture
$dataFile = Join-Path $here 'sesiones.json'
$cfgFile = Join-Path $here 'config.json'
$utf8 = New-Object Text.UTF8Encoding $false

$listener = New-Object Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$log = Join-Path $here 'vatio.log'
trap { Add-Content $log "$(Get-Date -Format s) $($_.Exception.Message)"; exit 1 }
try { $listener.Start() } catch { Add-Content $log "$(Get-Date -Format s) puerto: $($_.Exception.Message)"; exit 0 }

$cfg = @{ precio = 0.18; base = 45; monitor = 25; meta = 0.25 }
if (Test-Path $cfgFile) { $c = Get-Content $cfgFile -Raw | ConvertFrom-Json; foreach ($k in @($cfg.Keys)) { if ($null -ne $c.$k) { $cfg[$k] = [double]$c.$k } } }
$list = New-Object Collections.ArrayList
if (Test-Path $dataFile) {
  Copy-Item $dataFile (Join-Path $here 'sesiones.copia.json') -Force -ErrorAction SilentlyContinue
  try { $old = Get-Content $dataFile -Raw | ConvertFrom-Json; foreach ($s in $old) { [void]$list.Add($s) } }
  catch { Copy-Item $dataFile "$dataFile.roto" -Force }
}
function Now { [long]([DateTime]::UtcNow - [DateTime]'1970-01-01').TotalMilliseconds }
function Day([long]$ms) { ([DateTime]'1970-01-01').AddMilliseconds($ms).ToLocalTime().ToString('yyyy-MM-dd') }
function Save {
  [IO.File]::WriteAllText("$dataFile.tmp", (ConvertTo-Json -InputObject @($list.ToArray()) -Compress), $utf8)
  Move-Item "$dataFile.tmp" $dataFile -Force
}

# ---- sensores ----
function Walk($n) { $n; foreach ($c in $n.Children) { Walk $c } }
$nvidia = [bool](Get-Command nvidia-smi -ErrorAction SilentlyContinue)
$lhmRetry = [DateTime]::MinValue
$html = [IO.File]::ReadAllText((Join-Path $here 'panel.html'), $utf8)
function Read-Power {
  $cpu = $null; $gpu = $null
  if ((Get-Date) -ge $script:lhmRetry) { try {   # LibreHardwareMonitor (servidor web en el puerto 8085)
    $tree = Invoke-RestMethod 'http://127.0.0.1:8085/data.json' -TimeoutSec 1
    foreach ($n in (Walk $tree)) {
      if ("$($n.Value)" -notmatch '^([\d.,]+) W$') { continue }
      $w = [double]::Parse($Matches[1].Replace(',', '.'), $inv)
      if ($n.Text -match '^(CPU )?Package$') { $cpu = $w }
      if ($n.Text -eq 'GPU Package') { $gpu += $w }
    }
  } catch { $script:lhmRetry = (Get-Date).AddMinutes(1) } }
  if ($null -eq $gpu -and $nvidia) {
    try { $r = & nvidia-smi --query-gpu=power.draw --format=csv,noheader,nounits 2>$null
      foreach ($line in @($r)) { $v = 0.0; if ([double]::TryParse("$line".Trim(), 'Float', $inv, [ref]$v)) { $gpu += $v } } } catch {}
  }
  $real = ($null -ne $cpu) -and ($null -ne $gpu)
  if ($null -eq $cpu) {
    $load = 20
    try { $load = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime } catch {}
    $cpu = 15 + 0.7 * $load
  }
  if ($null -eq $gpu) { $gpu = 30 }
  # enchufe = (CPU + grafica + resto) / rendimiento de la fuente + monitor
  @{ cpu = [math]::Round($cpu); gpu = [math]::Round($gpu); total = [math]::Round(($cpu + $gpu + $cfg.base) / 0.87 + $cfg.monitor); real = $real }
}

# ---- sesiones ----
$boot = ''
try { $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('s') } catch {}
$cur = $null
if ($list.Count) { $l = $list[$list.Count - 1]; if ($l.boot -eq $boot -and ((Now) - $l.fin) -lt 120000 -and (Day $l.fin) -eq (Day (Now))) { $cur = $l } }
function New-Session([bool]$cont) {
  $t = Now
  $s = [pscustomobject]@{ ini = $t; fin = $t; kwh = 0.0; boot = $boot; cont = $cont }
  [void]$list.Add($s); $s
}
if (-not $cur) { $cur = New-Session $false }
$power = Read-Power
$tick = [Diagnostics.Stopwatch]::StartNew(); $lastSave = Get-Date; Save

# resumen de hoy, semana, mes y anio (para el icono y para PhoneBox)
function Summary {
  $d = (Get-Date).Date
  $from = @{ hoy = $d; semana = $d.AddDays(-(([int]$d.DayOfWeek + 6) % 7)); mes = $d.AddDays(1 - $d.Day); anio = $d.AddDays(1 - $d.DayOfYear) }
  $r = @{ w = $power.total; meta = $cfg.meta }
  foreach ($k in $from.Keys) {
    $ms = [long]($from[$k].ToUniversalTime() - [DateTime]'1970-01-01').TotalMilliseconds
    $sum = 0.0; foreach ($s in $list) { if ($s.ini -ge $ms) { $sum += [double]$s.kwh } }
    $r[$k] = [math]::Round($sum * $cfg.precio, 4)
    if ($k -eq 'hoy') { $r.wh = [math]::Round($sum * 1000) }
  }
  $r
}
$pbRetry = [DateTime]::MinValue
function Push-PhoneBox {
  if ((Get-Date) -lt $script:pbRetry) { return }
  try { [void](Invoke-RestMethod 'http://127.0.0.1:8765/api/push/vatio?ttl=30' -Method Post -ContentType 'application/json' -Body (ConvertTo-Json -Compress (Summary)) -TimeoutSec 1) }
  catch { $script:pbRetry = (Get-Date).AddMinutes(1) }
}
function Send($res, [string]$type, [string]$body) {
  $b = $utf8.GetBytes($body); $res.ContentType = "$type; charset=utf-8"; $res.ContentLength64 = $b.Length
  $res.OutputStream.Write($b, 0, $b.Length); $res.Close()
}

$task = $listener.GetContextAsync()
while ($true) {
  if ($task.Wait(500)) {
    try {
      $ctx = $task.Result; $q = $ctx.Request; $res = $ctx.Response
      $res.Headers.Add('Cache-Control', 'no-store')
      if ($q.Url.AbsolutePath -eq '/api') {
        Send $res 'application/json' (ConvertTo-Json -Depth 4 -Compress @{ cfg = $cfg; power = $power; hoy = (Summary); sesiones = @($list.ToArray()) })
      } elseif ($q.Url.AbsolutePath -eq '/config' -and $q.HttpMethod -eq 'POST' -and $q.ContentType -like 'application/json*') {
        $c = (New-Object IO.StreamReader($q.InputStream)).ReadToEnd() | ConvertFrom-Json
        foreach ($k in @($cfg.Keys)) { if ($null -ne $c.$k -and [double]$c.$k -ge 0) { $cfg[$k] = [double]$c.$k } }
        [IO.File]::WriteAllText($cfgFile, (ConvertTo-Json $cfg), $utf8)
        Send $res 'application/json' '{}'
      } else {
        Send $res 'text/html' $html
      }
    } catch {}
    $task = $listener.GetContextAsync()
  }
  if ($tick.Elapsed.TotalSeconds -ge 5) {
    $sec = $tick.Elapsed.TotalSeconds; $tick.Restart()
    # un hueco largo = el PC estaba suspendido o apagado: empieza otra sesion
    if ($sec -gt 120 -or ((Now) - $cur.fin) -gt 120000) { $cur = New-Session $false }
    else {
      if ((Day $cur.ini) -ne (Day (Now))) { $cur = New-Session $true }   # medianoche: contador nuevo
      $power = Read-Power
      $cur.kwh = [double]$cur.kwh + $power.total * $sec / 3600000
      $cur.fin = Now
      Push-PhoneBox
    }
    if (((Get-Date) - $lastSave).TotalSeconds -ge 30) { try { Save; $lastSave = Get-Date } catch {} }
  }
}
