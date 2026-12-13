<#
  PhoneBox Monitor - instalador (Windows). Doble clic en INSTALAR.bat o:  powershell -ExecutionPolicy Bypass -File install.ps1
  1) descarga PresentMon (Intel, oficial)  2) copia el recopilador  3) crea la tarea "PhoneBoxMonitor"
  que arranca al iniciar sesion con permisos de administrador  4) la arranca ya.
#>
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = (New-Object Security.Principal.WindowsPrincipal $me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  Write-Host 'Pidiendo permisos de administrador...' -ForegroundColor Yellow
  Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$($MyInvocation.MyCommand.Path)`""
  exit
}
trap { Write-Host "`nERROR: $($_.Exception.Message)" -ForegroundColor Red; Write-Host $_.InvocationInfo.PositionMessage; Read-Host 'Haz una foto de esto. Enter para cerrar'; exit 1 }
foreach ($f in 'collector.ps1', 'PmAgg.cs', 'diagnostico.ps1') {
  if (-not (Test-Path (Join-Path $here $f))) { throw "Falta $f. Descomprime TODO el ZIP antes de ejecutar INSTALAR.bat" }
}
$ProgressPreference = 'SilentlyContinue'   # descarga mucho mas rapida en PowerShell 5.1
$dest = Join-Path $env:LOCALAPPDATA 'PhoneBoxMonitor'
New-Item -ItemType Directory -Force -Path $dest | Out-Null
# parar una version anterior si esta corriendo
Stop-ScheduledTask -TaskName PhoneBoxMonitor -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*PhoneBoxMonitor*collector.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Get-Process PresentMon* -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1
foreach ($f in 'collector.ps1', 'PmAgg.cs', 'diagnostico.ps1') { Copy-Item (Join-Path $here $f) $dest -Force }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# --- PresentMon ---
$pm = Get-ChildItem $dest -Filter 'PresentMon*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $pm) { $pm = Get-ChildItem $here -Filter 'PresentMon*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1; if ($pm) { Copy-Item $pm.FullName $dest -Force } }
if (-not $pm) {
  Write-Host 'Descargando PresentMon...' -ForegroundColor Cyan
  try {
    $rel = Invoke-RestMethod 'https://api.github.com/repos/GameTechDev/PresentMon/releases/latest' -Headers @{ 'User-Agent' = 'PhoneBoxMonitor' }
    $asset = $rel.assets | Where-Object { $_.name -match '^PresentMon.*x64\.exe$' -and $_.name -notmatch 'Service|Capture' } | Select-Object -First 1
    if (-not $asset) { throw 'no hay asset PresentMon*-x64.exe en la ultima release' }
    Invoke-WebRequest $asset.browser_download_url -OutFile (Join-Path $dest $asset.name) -UseBasicParsing
    Write-Host "  OK: $($asset.name)" -ForegroundColor Green
  } catch {
    Write-Host "No pude descargar PresentMon automaticamente: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Bajalo a mano de https://github.com/GameTechDev/PresentMon/releases (el PresentMon-x.y.z-x64.exe),' -ForegroundColor Yellow
    Write-Host "copialo a:  $dest   y vuelve a ejecutar este instalador." -ForegroundColor Yellow
    Read-Host 'Enter para salir'; exit 1
  }
}

# --- tarea programada ---
$taskName = 'PhoneBoxMonitor'
Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
$taskArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $dest 'collector.ps1')`""
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $taskArgs -WorkingDirectory $dest
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $me.Name
$principal = New-ScheduledTaskPrincipal -UserId $me.Name -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
  -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 99 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings | Out-Null

# --- PhoneBox al iniciar Windows ---
$pbExe = Join-Path $env:LOCALAPPDATA 'PhoneBox\app\PhoneBoxAgent.exe'
$running = Get-Process PhoneBoxAgent -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not (Test-Path $pbExe) -and $running -and $running.Path) { $pbExe = $running.Path }
if (Test-Path $pbExe) {
  $shell = New-Object -ComObject WScript.Shell
  $startup = [Environment]::GetFolderPath('Startup')
  $lnk = Get-ChildItem $startup -Filter '*.lnk' | Where-Object { $shell.CreateShortcut($_.FullName).TargetPath -like '*PhoneBoxAgent.exe' } | Select-Object -First 1
  if ($lnk) { $lnkPath = $lnk.FullName }
  else {
    $lnkPath = Join-Path $startup 'PhoneBox.lnk'
    $s = $shell.CreateShortcut($lnkPath); $s.TargetPath = $pbExe; $s.WorkingDirectory = Split-Path -Parent $pbExe; $s.Save()
  }
  Write-Host 'PhoneBox arrancara solo al entrar en Windows.' -ForegroundColor Green
  # abrirlo a traves del Explorador para que NO herede los permisos de administrador
  if (-not $running) { Start-Process explorer.exe -ArgumentList "`"$lnkPath`"" }
} else {
  Write-Host 'AVISO: no encuentro PhoneBoxAgent.exe. Abre PhoneBox y vuelve a ejecutar INSTALAR.bat.' -ForegroundColor Yellow
}

# --- LibreHardwareMonitor (temperatura de CPU), solo si ya lo tienes abierto ---
$lhm = Get-Process LibreHardwareMonitor -ErrorAction SilentlyContinue | Select-Object -First 1
if ($lhm -and $lhm.Path -and -not (Get-ScheduledTask | Where-Object { $_.TaskName -like '*LibreHardwareMonitor*' })) {
  $a2 = New-ScheduledTaskAction -Execute $lhm.Path -WorkingDirectory (Split-Path -Parent $lhm.Path)
  Register-ScheduledTask -TaskName 'PhoneBox-LibreHardwareMonitor' -Action $a2 -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
  Write-Host 'LibreHardwareMonitor tambien arrancara solo.' -ForegroundColor Green
}

Start-ScheduledTask -TaskName $taskName
Write-Host ''
Write-Host 'Instalado y en marcha. Se inicia solo cada vez que entras en Windows.' -ForegroundColor Green
Write-Host "Carpeta: $dest   (log: collector.log)"

# --- comprobacion real: llegan los datos a PhoneBox? ---
Write-Host 'Comprobando los FPS (20 segundos)...' -ForegroundColor Cyan
$data = $null
foreach ($i in 1..20) {
  Start-Sleep -Seconds 1
  try { $data = (Invoke-RestMethod 'http://127.0.0.1:8765/api/push/pcmon' -TimeoutSec 2).data } catch { $data = $null }
  if ($data -and $data.on) { break }
}
if ($data -and $data.on) { Write-Host "CORRECTO: PhoneBox recibe FPS ($($data.app): $($data.fps) FPS)" -ForegroundColor Green }
else {
  Write-Host 'TODAVIA NO LLEGAN FPS. Ultimas lineas del log:' -ForegroundColor Red
  Get-Content (Join-Path $dest 'collector.log') -Tail 8 -ErrorAction SilentlyContinue
  Write-Host 'Ejecuta DIAGNOSTICO.bat y envia el archivo diagnostico.txt' -ForegroundColor Yellow
}
Write-Host ''
Write-Host 'SIGUIENTE PASO: en PhoneBox > Paginas > Importacion, elige  paginas\PhoneBox-Rendimiento.json  y pulsa Guardar.' -ForegroundColor Cyan
Read-Host 'Enter para cerrar'
