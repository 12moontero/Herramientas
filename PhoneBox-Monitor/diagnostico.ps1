<# Comprueba toda la cadena y guarda el resultado en diagnostico.txt (junto a este archivo). Usa DIAGNOSTICO.bat #>
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$inst = Join-Path $env:LOCALAPPDATA 'PhoneBoxMonitor'
$dir = if (Test-Path (Join-Path $inst 'PmAgg.cs')) { $inst } else { $here }
$report = Join-Path $here 'diagnostico.txt'
function Say([string]$m) { Write-Host $m; Add-Content -Path $report -Value $m }
Set-Content -Path $report -Value "Diagnostico $(Get-Date -Format 's')"
trap { Say "ERROR: $($_.Exception.Message)"; Start-ScheduledTask -TaskName PhoneBoxMonitor -ErrorAction SilentlyContinue; Read-Host 'Enter para salir'; exit 1 }

Say "PowerShell $($PSVersionTable.PSVersion)   carpeta: $dir"
$task = Get-ScheduledTask -TaskName PhoneBoxMonitor -ErrorAction SilentlyContinue
Say "Tarea PhoneBoxMonitor: $(if ($task) { $task.State } else { 'NO INSTALADA' })"
Say "PhoneBox abierto: $([bool](Get-Process PhoneBoxAgent -ErrorAction SilentlyContinue))"
$log = Join-Path $dir 'collector.log'
if (Test-Path $log) { Say '--- collector.log ---'; Get-Content $log -Tail 15 | ForEach-Object { Say $_ } }

Stop-ScheduledTask -TaskName PhoneBoxMonitor -ErrorAction SilentlyContinue
Get-Process PresentMon* -ErrorAction SilentlyContinue | Stop-Process -Force
Add-Type -Path (Join-Path $dir 'PmAgg.cs') -IgnoreWarnings -WarningAction SilentlyContinue
$pm = Get-ChildItem $dir -Filter 'PresentMon*.exe' | Sort-Object Name -Descending | Select-Object -First 1
if (-not $pm) { throw 'No esta PresentMon*.exe. Ejecuta antes INSTALAR.bat' }
Say "PresentMon: $($pm.Name)"
$a = New-Object PmAgg
if (-not $a.Start($pm.FullName)) { throw "No arranca PresentMon: $($a.LastError)" }
Write-Host 'Midiendo 20 s: mueve ventanas o abre un juego...' -ForegroundColor Cyan
1..20 | ForEach-Object { Start-Sleep 1; Write-Host "  $_/20  lineas: $($a.Lines)" }
Say "Lineas recibidas: $($a.Lines)   PresentMon vivo: $($a.Running)"
Say "Ultimo aviso: $($a.LastError)"
Say '--- FPS por programa ---'
Say $a.Debug()
Say '--- Lo que se envia a PhoneBox ---'
Say $a.Snapshot($null)
$a.Stop()
try { Invoke-RestMethod 'http://127.0.0.1:8765/api/push' -TimeoutSec 3 | Out-Null; Say 'PhoneBox responde en 127.0.0.1:8765' }
catch { Say "PhoneBox NO responde en 127.0.0.1:8765: $($_.Exception.Message)" }
Start-ScheduledTask -TaskName PhoneBoxMonitor -ErrorAction SilentlyContinue
Write-Host "Guardado en: $report" -ForegroundColor Green
Read-Host 'Enter para salir'
