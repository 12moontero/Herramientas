<#
  PhoneBox Monitor - recopilador de FPS (cualquier programa, juego o no)
  PresentMon -> PmAgg.cs (calcula) -> POST /api/push/pcmon cada segundo (hilo propio, independiente de PowerShell).
  Windows PowerShell 5.1 o superior; necesita administrador (la tarea programada ya lo tiene).
#>
param(
  [string]$Url = 'http://127.0.0.1:8765',
  [string]$PresentMon = ''
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$logFile = Join-Path $here 'collector.log'
function Log([string]$m) {
  try {
    if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt 500KB) { Remove-Item $logFile -Force }
    Add-Content -Path $logFile -Value ('{0} {1}' -f (Get-Date -Format 's'), $m)
  } catch {}
}
Log "collector start (PS $($PSVersionTable.PSVersion))"
# cualquier error fatal queda escrito en el log (antes el proceso moria sin decir nada)
trap { Log "ERROR FATAL: $($_.Exception.Message)"; exit 1 }
# una sola copia a la vez: dos recopiladores se quitarian la sesion de PresentMon uno a otro
$mutex = New-Object System.Threading.Mutex($false, 'Global\PhoneBoxMonitorCollector')
try { $mine = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $mine = $true }
if (-not $mine) { Log 'Ya hay otro recopilador en marcha: salgo'; exit 0 }
# -IgnoreWarnings: en PowerShell 5.1 un simple aviso del compilador impedia arrancar
Add-Type -Path (Join-Path $here 'PmAgg.cs') -IgnoreWarnings -WarningAction SilentlyContinue
$agg = New-Object PmAgg

$exe = $null
if ($PresentMon -and (Test-Path $PresentMon)) { $exe = (Resolve-Path $PresentMon).Path }
else { $f = Get-ChildItem $here -Filter 'PresentMon*.exe' -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1; if ($f) { $exe = $f.FullName } }
if (-not $exe) { Log 'No se encontro PresentMon*.exe'; exit 2 }
Log "PresentMon: $exe"

$agg.StartPush(("{0}/api/push/pcmon?ttl=6" -f $Url))
$lastStart = [DateTime]::MinValue; $lastOk = $null; $lastLines = -1; $lastLinesAt = Get-Date
$startedAt = Get-Date; $reported = $false
while ($true) {
  if (-not $agg.Running -and ((Get-Date) - $lastStart).TotalSeconds -ge 5) {
    $lastStart = Get-Date
    if ($agg.LastError) { Log "PresentMon error: $($agg.LastError)" }
    if ($agg.Start($exe)) { Log 'PresentMon iniciado' } else { Log "No se pudo iniciar PresentMon: $($agg.LastError)" }
  }
  if ($agg.LastPushOk -ne $lastOk) {
    $lastOk = $agg.LastPushOk
    Log ('push ' + $(if ($lastOk) { 'OK' } else { "FALLA ($($agg.PushError)) - esta PhoneBox abierto?" }))
  }
  if (-not $reported -and ((Get-Date) - $startedAt).TotalSeconds -ge 20) {
    $reported = $true
    Log "estado a los 20 s: lineas de PresentMon=$($agg.Lines) envio=$($agg.LastPushOk) aviso=$($agg.LastError)"
  }
  # PresentMon vivo pero mudo (sesion ETW perdida, otra herramienta, suspension del PC): reiniciarlo
  if ($agg.Lines -ne $lastLines) { $lastLines = $agg.Lines; $lastLinesAt = Get-Date }
  elseif ($agg.Running -and ((Get-Date) - $lastLinesAt).TotalSeconds -ge 60) {
    Log "PresentMon lleva 60 s sin enviar datos: reiniciando ($($agg.LastError))"; $agg.Stop(); $lastLinesAt = Get-Date
    $agg = New-Object PmAgg; $agg.StartPush(("{0}/api/push/pcmon?ttl=6" -f $Url)); $lastStart = [DateTime]::MinValue; $lastLines = -1
  }
  Start-Sleep -Seconds 2
}
