Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*\Vatio\vatio.ps1*' -or $_.CommandLine -like '*\Vatio\tray.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
foreach ($f in 'Startup', 'Desktop') { Remove-Item (Join-Path ([Environment]::GetFolderPath($f)) 'Vatio.lnk') -ErrorAction SilentlyContinue }
Write-Host "Vatio desinstalado. Tus datos siguen en $env:LOCALAPPDATA\Vatio"
Read-Host 'Enter para cerrar'
