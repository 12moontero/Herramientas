# Cuarentena reversible: mueve y apunta, nunca borra
$CarpetaCuarentena = Join-Path $PSScriptRoot 'Cuarentena'
$IndiceCuarentena = Join-Path $CarpetaCuarentena 'indice.jsonl'

function Test-RutaProtegida([string]$ruta) {
    $completa = [System.IO.Path]::GetFullPath($ruta)
    $zonas = @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:ProgramData 'Microsoft'), $PSScriptRoot)
    foreach ($z in $zonas) {
        if ($z -and $completa.StartsWith($z.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    $firma = Get-AuthenticodeSignature -LiteralPath $ruta -ErrorAction SilentlyContinue
    return ($firma.Status -eq 'Valid' -and $firma.SignerCertificate.Subject -match 'O=Microsoft')
}

function Move-Cuarentena([string]$ruta, $arranques) {
    if (-not (Test-Path -LiteralPath $ruta -PathType Leaf)) { return 'No encuentro el archivo (quizá ya lo retiró el antivirus).' }
    if (Test-RutaProtegida $ruta) { return 'Protegido: es de Windows, de Microsoft, está en Archivos de programa o es de Guardian. No lo toco.' }
    New-Item -ItemType Directory -Force -Path $CarpetaCuarentena | Out-Null
    $id = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    $copia = Join-Path $CarpetaCuarentena "$id.bloqueado"

    foreach ($p in @(Get-Process | Where-Object { $_.Path -eq $ruta })) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 400
    try { Move-Item -LiteralPath $ruta -Destination $copia -ErrorAction Stop }
    catch { return "No se pudo mover: $($_.Exception.Message)" }

    $hechos = @(); $fallos = @()
    foreach ($a in @($arranques)) {
        if (-not $a) { continue }
        try {
            if ($a.Tipo -eq 'Registro') { Remove-ItemProperty -Path $a.Donde -Name $a.Nombre -ErrorAction Stop }
            elseif ($a.Tipo -eq 'Inicio') {
                $guardado = Join-Path $CarpetaCuarentena "$id-$($a.Nombre).guardado"
                Move-Item -LiteralPath $a.Donde -Destination $guardado -ErrorAction Stop
                $a.Valor = $guardado
            }
            else { Disable-ScheduledTask -TaskPath $a.Donde -TaskName $a.Nombre -ErrorAction Stop | Out-Null }
            $hechos += $a
        } catch { $fallos += $a.Nombre }
    }
    $entrada = [pscustomobject]@{ Fecha = (Get-Date -Format 'dd/MM/yyyy HH:mm'); Original = $ruta; Copia = $copia; Arranques = $hechos }
    Add-Content -LiteralPath $IndiceCuarentena -Value ($entrada | ConvertTo-Json -Compress -Depth 4) -Encoding UTF8
    $texto = "Movido a cuarentena. Puedes restaurarlo cuando quieras. Arranques desactivados: $($hechos.Count)."
    if ($fallos) { $texto += "`nNo pude desactivar: $($fallos -join ', ')" }
    return $texto
}

function Restore-Cuarentena($entrada) {
    if (-not (Test-Path -LiteralPath $entrada.Copia)) { return 'La copia ya no está en la carpeta Cuarentena.' }
    if (Test-Path -LiteralPath $entrada.Original) { return 'Ya existe un archivo en la ruta original. No sobrescribo nada.' }
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $entrada.Original) | Out-Null
        Move-Item -LiteralPath $entrada.Copia -Destination $entrada.Original -ErrorAction Stop
    } catch { return "No se pudo restaurar: $($_.Exception.Message)" }
    $fallos = @()
    foreach ($a in @($entrada.Arranques)) {
        if (-not $a) { continue }
        try {
            if ($a.Tipo -eq 'Registro') {
                $clase = if ($a.Clase) { $a.Clase } else { 'String' }
                New-ItemProperty -Path $a.Donde -Name $a.Nombre -Value $a.Valor -PropertyType $clase -Force -ErrorAction Stop | Out-Null
            }
            elseif ($a.Tipo -eq 'Inicio') { Move-Item -LiteralPath $a.Valor -Destination $a.Donde -ErrorAction Stop }
            else { Enable-ScheduledTask -TaskPath $a.Donde -TaskName $a.Nombre -ErrorAction Stop | Out-Null }
        } catch { $fallos += $a.Nombre }
    }
    if ($fallos) { return "Archivo restaurado. No pude reactivar: $($fallos -join ', ') (prueba desde Guardian como administrador)." }
    return 'Restaurado.'
}

function Show-Cuarentena {
    $entradas = @()
    if (Test-Path -LiteralPath $IndiceCuarentena) {
        $entradas = @(Get-Content -LiteralPath $IndiceCuarentena -Encoding UTF8 | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { Test-Path -LiteralPath $_.Copia })
    }
    [xml]$x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Cuarentena" Width="680" Height="400" Background="#F7F8FA" FontFamily="Segoe UI" FontSize="13" WindowStartupLocation="CenterScreen">
  <DockPanel Margin="18">
    <Button x:Name="Restaurar" DockPanel.Dock="Bottom" Content="Restaurar el seleccionado" HorizontalAlignment="Left" Padding="14,7" Margin="0,12,0,0" Background="#E9F7F0" BorderBrush="#E3E5E8"/>
    <ListBox x:Name="Lista" BorderBrush="#E3E5E8" DisplayMemberPath="Texto"/>
  </DockPanel>
</Window>
"@
    $v = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
    $script:listaCuarentena = $v.FindName('Lista')
    $script:ventanaCuarentena = $v
    $script:listaCuarentena.ItemsSource = @($entradas | ForEach-Object { [pscustomobject]@{ Texto = "$($_.Fecha)   $($_.Original)"; Entrada = $_ } })
    $v.FindName('Restaurar').Add_Click({
        $s = $script:listaCuarentena.SelectedItem
        if (-not $s) { return }
        $r = [System.Windows.MessageBox]::Show("Restaurar este archivo?`n$($s.Entrada.Original)", 'Cuarentena', 'YesNo', 'Warning')
        if ($r -eq 'Yes') {
            [System.Windows.MessageBox]::Show((Restore-Cuarentena $s.Entrada), 'Cuarentena') | Out-Null
            $script:ventanaCuarentena.Close()
        }
    })
    $v.ShowDialog() | Out-Null
}
