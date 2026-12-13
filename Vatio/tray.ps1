# Icono de Vatio junto al reloj. Tambien arranca el registro y lo relanza si se cierra
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$mutex = New-Object Threading.Mutex($false, 'VatioTray')
try { if (-not $mutex.WaitOne(0)) { exit 0 } } catch [Threading.AbandonedMutexException] {}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$url = 'http://localhost:8770'
function Start-Vatio {
  $i = New-Object Diagnostics.ProcessStartInfo "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File `"$here\vatio.ps1`""
  $i.UseShellExecute = $false; $i.CreateNoWindow = $true
  [void][Diagnostics.Process]::Start($i)
}
function Open-Panel {
  $edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe" | Where-Object { Test-Path $_ } | Select-Object -First 1
  try { if ($edge) { Start-Process $edge "--app=$url" } else { Start-Process $url } } catch {}
}
$bmp = New-Object Drawing.Bitmap 32, 32
$g = [Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
$g.FillEllipse((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(10, 132, 255))), 0, 0, 31, 31)
$bolt = [Drawing.Point[]]@((New-Object Drawing.Point 18, 4), (New-Object Drawing.Point 8, 18), (New-Object Drawing.Point 15, 18), (New-Object Drawing.Point 13, 28), (New-Object Drawing.Point 24, 13), (New-Object Drawing.Point 17, 13))
$g.FillPolygon([Drawing.Brushes]::White, $bolt); $g.Dispose()
$icon = New-Object Windows.Forms.NotifyIcon
$icon.Icon = [Drawing.Icon]::FromHandle($bmp.GetHicon()); $icon.Text = 'Vatio'; $icon.Visible = $true
$menu = New-Object Windows.Forms.ContextMenuStrip
[void]$menu.Items.Add('Abrir Vatio', $null, { Open-Panel })
[void]$menu.Items.Add('Cerrar icono', $null, { $icon.Visible = $false; [Windows.Forms.Application]::Exit() })
$icon.ContextMenuStrip = $menu
$icon.add_MouseClick({ if ($_.Button -eq 'Left') { Open-Panel } })
$script:warned = ''
$check = {
  try {
    $d = Invoke-RestMethod "$url/api" -TimeoutSec 3
    $t = $d.hoy
    $icon.Text = 'Vatio: hoy {0:N1} cent., ahora {1} W' -f ($t.hoy * 100), $t.w
    $day = (Get-Date).ToString('yyyy-MM-dd')
    if ($t.meta -gt 0 -and $t.hoy -ge $t.meta -and $script:warned -ne $day) {
      $script:warned = $day
      $icon.ShowBalloonTip(5000, 'Vatio', ('Has superado tu meta de hoy: {0:N2} euros' -f $t.hoy), 'Info')
    }
  } catch { $icon.Text = 'Vatio: arrancando...'; Start-Vatio }
}
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 10000; $timer.add_Tick($check)
& $check; $timer.Start()
[Windows.Forms.Application]::Run()
$icon.Dispose()
