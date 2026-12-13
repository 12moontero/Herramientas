$ErrorActionPreference = 'Stop'
trap { Write-Host "ERROR en la linea $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)" -ForegroundColor Red; Read-Host 'Haz una foto. Enter para cerrar'; exit 1 }
$src = Split-Path -Parent $MyInvocation.MyCommand.Path
$dest = Join-Path $env:LOCALAPPDATA 'Vatio'
if (-not (Test-Path (Join-Path $src 'panel.html'))) { throw 'Descomprime TODO el ZIP antes de instalar' }
New-Item -ItemType Directory -Force $dest | Out-Null
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*\Vatio\vatio.ps1*' -or $_.CommandLine -like '*\Vatio\tray.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Copy-Item (Join-Path $src 'vatio.ps1'), (Join-Path $src 'panel.html'), (Join-Path $src 'tray.ps1') $dest -Force
Get-ChildItem $dest -File | Unblock-File   # quita la marca de "descargado de internet"
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$run = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dest\tray.ps1`""
$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe" | Where-Object { Test-Path $_ } | Select-Object -First 1
$url = 'http://localhost:8770'

# accesos directos: si Windows o el antivirus bloquean uno, se avisa y se sigue
function Shortcut($folder, $target, $arguments) {
  try {
    $s = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath($folder)) 'Vatio.lnk'))
    $s.TargetPath = $target; $s.Arguments = $arguments; $s.WindowStyle = 7; $s.Save()
  } catch { Write-Host "Aviso: no se pudo crear el acceso en $folder ($($_.Exception.Message))" -ForegroundColor Yellow }
}
Shortcut 'Startup' $ps $run
if ($edge) { Shortcut 'Desktop' $edge "--app=$url" }

# arranque directo (sin ShellExecute, que es lo que puede quedar "cancelado por el usuario")
function Launch($file, $arguments) {
  $i = New-Object Diagnostics.ProcessStartInfo $file, $arguments
  $i.UseShellExecute = $false; $i.CreateNoWindow = $true
  [void][Diagnostics.Process]::Start($i)
}
Launch $ps $run
$ok = $false
foreach ($n in 1..20) {
  Start-Sleep -Milliseconds 500
  try { [void](Invoke-RestMethod "$url/api" -TimeoutSec 2); $ok = $true; break } catch {}
}
if (-not $ok) {
  Get-Content (Join-Path $dest 'vatio.log') -Tail 5 -ErrorAction SilentlyContinue
  throw 'Vatio no responde. Puede que el antivirus lo haya bloqueado'
}
Write-Host "CORRECTO: Vatio en marcha en $url" -ForegroundColor Green
try { if ($edge) { Launch $edge "--app=$url" } } catch { Write-Host "Abre tu navegador en $url" }
Read-Host 'Enter para cerrar'
