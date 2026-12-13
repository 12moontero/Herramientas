# Emergencia: quita los bloqueos del firewall y el escudo. No toca nada mas.
$admin = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""; exit }

Remove-NetFirewallRule -Group 'Guardian' -ErrorAction SilentlyContinue
$hosts = Join-Path $env:windir 'System32\drivers\etc\hosts'
$codificacion = [System.Text.Encoding]::Default
$texto = [System.IO.File]::ReadAllText($hosts, $codificacion)
$patron = '(?s)\r?\n?# >>> GUARDIAN ESCUDO >>>.*?# <<< GUARDIAN ESCUDO <<<\r?\n?'
if ($texto -match $patron) { [System.IO.File]::WriteAllText($hosts, [regex]::Replace($texto, $patron, "`r`n"), $codificacion) }
ipconfig /flushdns | Out-Null
Write-Host 'Listo: bloqueos y escudo quitados. Los archivos en cuarentena se restauran desde Guardian.'
Read-Host 'Pulsa Enter para cerrar'
