$ErrorActionPreference = 'SilentlyContinue'
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal $me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$($MyInvocation.MyCommand.Path)`""; exit
}
Stop-ScheduledTask -TaskName PhoneBoxMonitor
Unregister-ScheduledTask -TaskName PhoneBoxMonitor -Confirm:$false
Unregister-ScheduledTask -TaskName PhoneBox-LibreHardwareMonitor -Confirm:$false
Get-Process PresentMon* | Stop-Process -Force
Invoke-RestMethod -Uri 'http://127.0.0.1:8765/api/push/pcmon' -Method Delete -TimeoutSec 2 | Out-Null
Remove-Item (Join-Path $env:LOCALAPPDATA 'PhoneBoxMonitor') -Recurse -Force
Write-Host 'Desinstalado. Borra las paginas "Rendimiento" y "Hardware" desde PhoneBox si quieres.'
Read-Host 'Enter para cerrar'
