# Motor de Guardian 2: listas, clasificacion, detalles, escudo y eliminacion
$CarpetaListas = Join-Path $Carpeta 'listas'
$CarpetaCuarentena = Join-Path $Carpeta 'Cuarentena'
$ArchivoHosts = Join-Path $env:windir 'System32\drivers\etc\hosts'
$MarcaInicio = '# >>> GUARDIAN ESCUDO >>>'
$MarcaFin = '# <<< GUARDIAN ESCUDO <<<'
. (Join-Path $Carpeta 'Cuarentena.ps1')

$Fuentes = @{
    'rastreadores.txt' = 'https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts'
    'mineros.txt'      = 'https://raw.githubusercontent.com/hoshsadiq/adblock-nocoin-list/master/hosts.txt'
    'virus.txt'        = 'https://urlhaus.abuse.ch/downloads/hostfile/'
    'botnet.txt'       = 'https://feodotracker.abuse.ch/downloads/ipblocklist.txt'
}

$PoolsMineria = 'minexmr.com','supportxmr.com','nanopool.org','2miners.com','f2pool.com','nicehash.com','hashvault.pro','moneroocean.stream','c3pool.com','herominers.com','ethermine.org','unmineable.com','coinhive.com','crypto-loot.com','antpool.com','viabtc.com'
$RastreadoresBase = 'doubleclick.net','google-analytics.com','googletagmanager.com','googlesyndication.com','connect.facebook.net','scorecardresearch.com','hotjar.com','criteo.com','taboola.com','outbrain.com','adnxs.com','app-measurement.com','appsflyer.com','adjust.com','mixpanel.com'
$EmpresasConocidas = 'google.com','googleapis.com','gstatic.com','youtube.com','googlevideo.com','1e100.net','microsoft.com','windows.com','windowsupdate.com','live.com','office.com','apple.com','icloud.com','mozilla.org','steampowered.com','steamcontent.com','spotify.com','netflix.com','whatsapp.net','instagram.com','facebook.com'
$NombresMineros = 'xmrig','xmr-stak','nbminer','t-rex','lolminer','phoenixminer','gminer','ethminer','nanominer','cpuminer','minerd'
$PuertosMineria = 3333, 14433, 14444, 45560, 45700
$PatronMinero = 'stratum\d?\+(tcp|ssl|tls)://|--donate-level|--coin[ =]monero|xmrig|--randomx'

$script:listaRastreo = New-Object 'System.Collections.Generic.HashSet[string]'
$script:listaMineros = New-Object 'System.Collections.Generic.HashSet[string]'
$script:listaVirus = New-Object 'System.Collections.Generic.HashSet[string]'
$script:listaBotnet = New-Object 'System.Collections.Generic.HashSet[string]'
$script:dns = @{}
$script:dnsHora = [datetime]::MinValue
$script:comandos = @{}
$script:cpuAntes = @{}
$script:cpuUso = @{}
$script:trabajoListas = $null
$script:trabajoEscaneo = $null

# ---------- Listas ----------
function Read-Lista($archivo, $destino) {
    $ruta = Join-Path $CarpetaListas $archivo
    if (-not (Test-Path $ruta)) { return }
    foreach ($linea in [System.IO.File]::ReadLines($ruta)) {
        if (-not $linea -or $linea[0] -eq '#') { continue }
        $partes = $linea.Trim().Split([char[]]" `t", [StringSplitOptions]::RemoveEmptyEntries)
        if ($partes.Count -eq 0) { continue }
        $valor = if ($partes.Count -gt 1 -and ($partes[0] -eq '0.0.0.0' -or $partes[0] -eq '127.0.0.1')) { $partes[1] } else { $partes[0] }
        $valor = $valor.ToLower()
        if ($valor -match '^[a-z0-9._-]+$' -and $valor -ne '0.0.0.0' -and $valor -ne 'localhost') { [void]$destino.Add($valor) }
    }
}

function Import-Listas {
    foreach ($l in $script:listaRastreo, $script:listaMineros, $script:listaVirus, $script:listaBotnet) { $l.Clear() }
    Read-Lista 'rastreadores.txt' $script:listaRastreo
    Read-Lista 'mineros.txt' $script:listaMineros
    Read-Lista 'virus.txt' $script:listaVirus
    Read-Lista 'botnet.txt' $script:listaBotnet
    foreach ($d in $RastreadoresBase) { [void]$script:listaRastreo.Add($d) }
    foreach ($d in $PoolsMineria) { [void]$script:listaMineros.Add($d) }
}

function Get-TextoListas {
    "Listas: $($script:listaRastreo.Count) rastreadores, $($script:listaMineros.Count) mineros, $($script:listaVirus.Count) webs de virus, $($script:listaBotnet.Count) IP de botnet"
}

function Start-DescargaListas {
    if ($script:trabajoListas) { return }
    New-Item -ItemType Directory -Force -Path $CarpetaListas | Out-Null
    $script:trabajoListas = Start-Job -ArgumentList $Fuentes, $CarpetaListas -ScriptBlock {
        param($fuentes, $destino)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        foreach ($nombre in $fuentes.Keys) {
            $temporal = Join-Path $destino "$nombre.tmp"
            try {
                Invoke-WebRequest -Uri $fuentes[$nombre] -OutFile $temporal -UseBasicParsing -TimeoutSec 60
                Move-Item $temporal (Join-Path $destino $nombre) -Force
            } catch { "No se pudo descargar $nombre" }
        }
    }
}

function Test-Lista($lista, [string]$dominio) {
    if (-not $dominio) { return $false }
    $partes = $dominio.ToLower().TrimEnd('.').Split('.')
    for ($i = 0; $i -lt $partes.Count - 1; $i++) {
        if ($lista.Contains(($partes[$i..($partes.Count - 1)] -join '.'))) { return $true }
    }
    return $false
}

# ---------- Datos del sistema ----------
function Update-Datos($procs) {
    $ahora = Get-Date
    if (($ahora - $script:dnsHora).TotalSeconds -ge 6) {
        $script:dnsHora = $ahora
        foreach ($r in @(Get-DnsClientCache -ErrorAction SilentlyContinue)) {
            if ($r.Data -and $r.Entry -and ($r.Data -match '^[0-9a-fA-F:.]+$')) { $script:dns[$r.Data] = $r.Entry }
        }
    }
    $nuevos = @($procs.Keys | Where-Object { -not $script:comandos.ContainsKey("$_|$($procs[$_].ProcessName)") })
    if ($nuevos.Count -gt 0) {
        foreach ($p in @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
            $nombre = [System.IO.Path]::GetFileNameWithoutExtension($p.Name)
            $script:comandos["$($p.ProcessId)|$nombre"] = @{ Linea = $p.CommandLine; Padre = $p.ParentProcessId }
        }
        foreach ($id in $nuevos) {
            $k = "$id|$($procs[$id].ProcessName)"
            if (-not $script:comandos.ContainsKey($k)) { $script:comandos[$k] = @{ Linea = ''; Padre = 0 } }
        }
    }
    foreach ($id in $procs.Keys) {
        $total = $procs[$id].TotalProcessorTime
        if ($null -eq $total) { continue }
        if ($script:cpuAntes.ContainsKey($id)) {
            $antes = $script:cpuAntes[$id]
            $seg = ($ahora - $antes.Hora).TotalSeconds
            if ($seg -gt 0) { $script:cpuUso[$id] = [Math]::Max(0, [Math]::Round(100 * ($total - $antes.Total).TotalSeconds / $seg / [Environment]::ProcessorCount)) }
        }
        $script:cpuAntes[$id] = @{ Total = $total; Hora = $ahora }
    }
}

function Get-Comando($f) {
    $dato = $script:comandos["$($f.IdProc)|$($f.Proceso)"]
    if ($dato) { return $dato.Linea }
    return ''
}

# ---------- Clasificacion ----------
function Set-Amenaza($f, $categoria, $motivo) {
    $f.Categoria = $categoria; $f.Motivo = $motivo
    $f.Nivel = 2; $f.Color = '#E5484D'; $f.Fondo = '#FFEDEE'
    $f.Clave = "$($f.IdProc)|$($f.IpRemota)|$motivo"
}

function Add-Clasificacion($f) {
    $ip = "$($f.IpRemota)" -replace '^::ffff:', ''
    if ($ip -and $script:dns.ContainsKey($ip)) { $f.Dominio = $script:dns[$ip] }
    $nombre = "$($f.Proceso)".ToLower()
    $comando = Get-Comando $f

    if (($NombresMineros -contains $nombre) -or ($comando -match $PatronMinero)) {
        Set-Amenaza $f 'Minero' 'Programa minero de criptomonedas'
    }
    elseif (Test-Lista $script:listaMineros $f.Dominio) {
        Set-Amenaza $f 'Minero' "Conexión a servidor de minería ($($f.Dominio))"
    }
    elseif ($ip -and $script:listaBotnet.Contains($ip)) {
        Set-Amenaza $f 'Botnet' 'Servidor de control de virus (botnet)'
    }
    elseif (Test-Lista $script:listaVirus $f.Dominio) {
        Set-Amenaza $f 'Virus' "Web que reparte virus ($($f.Dominio))"
    }
    elseif ($ip -and ($PuertosMineria -contains [int]$f.PuertoRemoto) -and -not (Test-Firmado $f.Ruta)) {
        Set-Amenaza $f 'Minero' "Programa sin firma en puerto de minería ($($f.PuertoRemoto))"
    }
    elseif ($f.Motivo -like 'Programa de control*' -or $f.Motivo -like 'Alguien conectado*') { $f.Categoria = 'Control remoto' }
    elseif ($f.Nivel -eq 2) { $f.Categoria = 'Sospechoso' }
    elseif (Test-Lista $script:listaRastreo $f.Dominio) {
        $f.Categoria = 'Rastreador'; $f.Color = '#3B82F6'; $f.Fondo = '#EFF5FF'
        $f.Motivo = "Rastreador o publicidad ($($f.Dominio))"
    }
    elseif ($ip -and $script:cpuUso[$f.IdProc] -ge 50 -and -not (Test-Firmado $f.Ruta)) {
        $f.Categoria = 'Revisar'; $f.Nivel = 1; $f.Color = '#E2A200'; $f.Fondo = '#FFFAEB'
        $f.Motivo = "Sin firma y usando mucha CPU ($($script:cpuUso[$f.IdProc])%)"
    }
    elseif ($f.Nivel -eq 1) { $f.Categoria = 'Revisar' }
    elseif (Test-Lista $EmpresasConocidas $f.Dominio) { $f.Categoria = 'Web conocida' }
    else { $f.Categoria = 'Sin alertas' }
}

# ---------- Escudo anti-rastreo ----------
function Test-Escudo { [bool](Select-String -LiteralPath $ArchivoHosts -SimpleMatch $MarcaInicio -Quiet -ErrorAction SilentlyContinue) }

function Set-Escudo([bool]$activar) {
    $codificacion = [System.Text.Encoding]::Default
    $texto = [System.IO.File]::ReadAllText($ArchivoHosts, $codificacion)
    $copia = Join-Path $Carpeta 'hosts.original'
    $patron = '(?s)\r?\n?' + [regex]::Escape($MarcaInicio) + '.*?' + [regex]::Escape($MarcaFin) + '\r?\n?'
    $texto = [regex]::Replace($texto, $patron, "`r`n")
    # la copia de seguridad se guarda ya sin el bloque del escudo
    if (-not (Test-Path $copia)) { [System.IO.File]::WriteAllText($copia, $texto, $codificacion) }
    if ($activar) {
        $todos = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($l in $script:listaRastreo, $script:listaMineros, $script:listaVirus) { $todos.UnionWith($l) }
        $bloque = New-Object System.Text.StringBuilder
        [void]$bloque.AppendLine($MarcaInicio)
        $grupo = New-Object System.Collections.Generic.List[string]
        foreach ($d in $todos) {
            # No tocar dominios de Windows ni lo permitido
            if ($d -notmatch '\.' -or $d -match '^[0-9.]+$|^localhost|\.local$' -or $d -match '(microsoft|windows|live|office|azure|msftncsi|msedge)[a-z]*\.(com|net)$' -or $script:permitidos.Contains($d)) { continue }
            $grupo.Add($d)
            if ($grupo.Count -eq 9) { [void]$bloque.AppendLine("0.0.0.0 $($grupo -join ' ')"); $grupo.Clear() }
        }
        if ($grupo.Count) { [void]$bloque.AppendLine("0.0.0.0 $($grupo -join ' ')") }
        [void]$bloque.AppendLine($MarcaFin)
        $texto = $texto.TrimEnd() + "`r`n" + $bloque.ToString()
    }
    [System.IO.File]::WriteAllText($ArchivoHosts, $texto, $codificacion)
    Clear-DnsClientCache -ErrorAction SilentlyContinue
}

# ---------- Arranque automatico y eliminacion ----------
function Get-Persistencia([string]$ruta) {
    $lista = @()
    if (-not $ruta) { return $lista }
    $contiene = { param($t) $t -and ([Environment]::ExpandEnvironmentVariables("$t").IndexOf($ruta, [StringComparison]::OrdinalIgnoreCase) -ge 0) }
    foreach ($clave in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
        $k = Get-Item $clave -ErrorAction SilentlyContinue
        if (-not $k) { continue }
        foreach ($n in $k.GetValueNames()) {
            $valor = $k.GetValue($n, $null, 'DoNotExpandEnvironmentNames')
            if (& $contiene $valor) { $lista += [pscustomobject]@{ Tipo = 'Registro'; Donde = $clave; Nombre = $n; Valor = $valor; Clase = "$($k.GetValueKind($n))" } }
        }
    }
    $wsh = New-Object -ComObject WScript.Shell
    foreach ($dir in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup')) {
        foreach ($a in @(Get-ChildItem $dir -Filter *.lnk -ErrorAction SilentlyContinue)) {
            if (& $contiene $wsh.CreateShortcut($a.FullName).TargetPath) { $lista += [pscustomobject]@{ Tipo = 'Inicio'; Donde = $a.FullName; Nombre = $a.Name; Valor = $ruta } }
        }
    }
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        foreach ($a in $t.Actions) {
            if ((& $contiene $a.Execute) -or (& $contiene $a.Arguments)) {
                $lista += [pscustomobject]@{ Tipo = 'Tarea'; Donde = $t.TaskPath; Nombre = $t.TaskName; Valor = "$($a.Execute) $($a.Arguments)" }
            }
        }
    }
    return $lista
}

function Remove-Amenaza($f) {
    if (-not $f.Ruta -or -not (Test-Path -LiteralPath $f.Ruta)) { return 'No encuentro el archivo. Usa "Escanear PC".' }
    $resultado = Move-Cuarentena $f.Ruta @(Get-Persistencia $f.Ruta)
    Add-Historial $resultado $f
    return $resultado
}

# ---------- Ficha de detalles ----------
function Get-Veredicto($f) {
    switch ($f.Categoria) {
        'Minero'         { return @('PELIGRO: minería de criptomonedas', 'Usa tu PC para ganar dinero para otro. Bloquea y, si quieres, envíalo a cuarentena.', '#FFD9DB') }
        'Botnet'         { return @('PELIGRO: servidor de control de virus', 'Bloquea, envíalo a cuarentena, escanea el PC y cambia tus contraseñas desde otro dispositivo.', '#FFD9DB') }
        'Virus'          { return @('PELIGRO: web que reparte virus', 'Bloquea y pulsa "Escanear PC".', '#FFD9DB') }
        'Control remoto' { return @('PELIGRO si no eres tú: control de tu pantalla', 'Si no lo has abierto tú, bloquea y desconecta Internet.', '#FFD9DB') }
        'Sospechoso'     { return @('SOSPECHOSO', 'Comprueba la firma y el resultado en VirusTotal antes de permitirlo.', '#FFD9DB') }
        'Rastreador'     { return @('Rastreador o publicidad', 'No es un virus. Recoge datos de navegación. El escudo anti-rastreo lo bloquea.', '#E3EEFF') }
        'Revisar'        { return @('Sin verificar', 'No hay pruebas de que sea malo ni de que sea seguro.', '#FFF4D6') }
        'Web conocida'   { return @('Web normal de una empresa conocida', 'No hace falta hacer nada.', '#E9F7F0') }
        default          { return @('Sin alertas', 'No aparece en ninguna lista. Eso no garantiza que sea seguro.', '#E9F7F0') }
    }
}

function Get-TextoDetalles($f) {
    $ip = "$($f.IpRemota)" -replace '^::ffff:', ''
    $inverso = ''
    if ($ip) {
        try {
            $consulta = [System.Net.Dns]::GetHostEntryAsync($ip)
            if ($consulta.Wait(1500)) { $inverso = $consulta.Result.HostName }
        } catch { }
    }
    $lineas = @("MOTIVO", "  $($f.Motivo)", "", "CONEXIÓN")
    if ($ip) {
        $lineas += "  IP: $ip", "  Dominio: $(if ($f.Dominio) { $f.Dominio } else { 'desconocido' })", "  Nombre del servidor: $(if ($inverso) { $inverso } else { 'desconocido' })", "  Puerto remoto: $($f.PuertoRemoto)   Puerto local: $($f.PuertoLocal)   Sentido: $($f.Sentido)"
    } else { $lineas += "  Puerto abierto: $($f.PuertoLocal) ($($f.Sentido))" }

    $lineas += "", "PROGRAMA", "  $($f.Proceso)  (PID $($f.IdProc))  CPU: $(if ($script:cpuUso.ContainsKey($f.IdProc)) { "$($script:cpuUso[$f.IdProc])%" } else { '?' })"
    if ($f.Ruta -and (Test-Path -LiteralPath $f.Ruta)) {
        $info = Get-Item -LiteralPath $f.Ruta -Force
        $firma = Get-AuthenticodeSignature -LiteralPath $f.Ruta
        $editor = if ($firma.Status -eq 'Valid') { $firma.SignerCertificate.GetNameInfo('SimpleName', $false) } else { 'SIN FIRMA VÁLIDA' }
        $huella = (Get-FileHash -LiteralPath $f.Ruta -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
        $lineas += "  Ruta: $($f.Ruta)", "  Firmado por: $editor", "  Producto: $($info.VersionInfo.ProductName)  /  $($info.VersionInfo.CompanyName)", "  Creado: $($info.CreationTime)", "  SHA256: $huella"
        $arranques = @(Get-Persistencia $f.Ruta)
        $lineas += "  Arranca solo con Windows: $(if ($arranques) { ($arranques | ForEach-Object { "$($_.Tipo) '$($_.Nombre)'" }) -join ', ' } else { 'no detectado' })"
    } else { $lineas += "  Ruta: no disponible (proceso del sistema o protegido)" }
    $dato = $script:comandos["$($f.IdProc)|$($f.Proceso)"]
    if ($dato) {
        $padre = Get-Process -Id $dato.Padre -ErrorAction SilentlyContinue
        $lineas += "  Iniciado por: $(if ($padre) { $padre.ProcessName } else { 'desconocido' })", "  Orden: $($dato.Linea)"
    }
    return ($lineas -join "`r`n")
}

function Show-Detalles($f) {
    [xml]$x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Detalles" Width="720" Height="560" Background="#F7F8FA" FontFamily="Segoe UI" FontSize="13" WindowStartupLocation="CenterOwner">
  <DockPanel Margin="20">
    <Border x:Name="Caja" DockPanel.Dock="Top" CornerRadius="12" Padding="18,14">
      <StackPanel>
        <TextBlock x:Name="Veredicto" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="Consejo" Foreground="#5C636E" TextWrapping="Wrap"/>
      </StackPanel>
    </Border>
    <WrapPanel x:Name="Botones" DockPanel.Dock="Bottom" Margin="0,12,0,0"/>
    <TextBox x:Name="Texto" Margin="0,12,0,0" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" BorderBrush="#E3E5E8" Padding="12" Background="White"/>
  </DockPanel>
</Window>
"@
    $v = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
    $v.Owner = $ventana
    $veredicto = Get-Veredicto $f
    $v.FindName('Caja').Background = [Windows.Media.BrushConverter]::new().ConvertFromString($veredicto[2])
    $v.FindName('Veredicto').Text = $veredicto[0]
    $v.FindName('Consejo').Text = $veredicto[1]
    $v.FindName('Texto').Text = 'Cargando detalles...'
    Start-Tarea { param($fila) Get-TextoDetalles $fila } @($f) {
        param($texto, $caja, $fallo)
        $caja.Text = if ($fallo) { "No se pudieron leer los detalles: $fallo" } else { $texto }
    } $v.FindName('Texto')
    $botones = $v.FindName('Botones')
    $nuevo = {
        param($texto, $accion)
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $texto; $b.Margin = '0,0,8,8'; $b.Padding = '14,7'; $b.Background = 'White'; $b.BorderBrush = '#E3E5E8'
        $b.Add_Click($accion)
        [void]$botones.Children.Add($b)
    }
    & $nuevo 'Bloquear' { Invoke-Bloqueo $script:detalle; $script:ventanaDetalle.Close() }
    & $nuevo 'Permitir' { Invoke-Permiso $script:detalle; $script:ventanaDetalle.Close() }
    & $nuevo 'Enviar a cuarentena' { if (Invoke-Eliminacion $script:detalle) { $script:ventanaDetalle.Close() } }
    if ($f.IpRemota) {
        & $nuevo 'VirusTotal (IP)' { Start-Process explorer.exe "https://www.virustotal.com/gui/ip-address/$("$($script:detalle.IpRemota)" -replace '^::ffff:', '')" }
    }
    if ($f.Ruta -and (Test-Path -LiteralPath $f.Ruta)) {
        & $nuevo 'VirusTotal (archivo)' { Start-Tarea { param($ruta) (Get-FileHash -LiteralPath $ruta).Hash } @($script:detalle.Ruta) { param($hash) if ($hash) { Start-Process explorer.exe "https://www.virustotal.com/gui/file/$hash" } } }
        & $nuevo 'Abrir carpeta' { Start-Process explorer.exe "/select,`"$($script:detalle.Ruta)`"" }
    }
    $script:detalle = $f; $script:ventanaDetalle = $v
    $v.ShowDialog() | Out-Null
}
