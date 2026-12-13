# Analizador de Guardian: solo LEE. Nunca ejecuta, extrae ni borra lo que analiza.
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Rutas)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
. (Join-Path $PSScriptRoot 'Cuarentena.ps1')

# ---------- Trabajo de analisis (proceso aparte, para no congelar la ventana) ----------
$Analisis = {
    param([string[]]$entradas, [string]$carpetaListas)
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $latin = [System.Text.Encoding]::GetEncoding(28591)
    $opciones = [System.Text.RegularExpressions.RegexOptions]'IgnoreCase, Compiled, CultureInvariant'

    # Nivel 2 = sospechoso, 1 = revisar, 0 = solo informativo
    $indicios = @(
        @(2, 'Código de minería de criptomonedas', 'stratum\d?\+(tcp|ssl|tls)://|xmrig|--donate-level|cryptonight|randomx'),
        @(2, 'Envía datos a un webhook de Discord', 'discord(app)?\.com/api/webhooks/'),
        @(2, 'Envía datos a un bot de Telegram', 'api\.telegram\.org/bot'),
        @(2, 'Intenta desactivar o esquivar Microsoft Defender', 'DisableRealtimeMonitoring|Add-MpPreference\s+-Exclusion|DisableAntiSpyware'),
        @(2, 'Intenta borrar las copias de seguridad de Windows', 'vssadmin(\.exe)?\s+delete\s+shadows|shadowcopy\s+delete'),
        @(1, 'Menciona contraseñas o cookies de navegadores', 'Login Data|\\Network\\Cookies|logins\.json|key4\.db'),
        @(1, 'Menciona carteras de criptomonedas', 'wallet\.dat|\\Exodus\\|\\Electrum\\|nkbihfbeogaeaoehlefnkodbefgpgknn'),
        @(1, 'Descarga o ejecuta código oculto', 'DownloadString\(|DownloadFile\(|-EncodedCommand|FromBase64String\(|Invoke-Expression'),
        @(0, 'Puede arrancar con Windows', 'CurrentVersion\\Run|schtasks(\.exe)?\s+/create'),
        @(0, 'Puede leer el teclado (normal en juegos)', 'GetAsyncKeyState|SetWindowsHookEx')
    ) | ForEach-Object { [pscustomobject]@{ Nivel = $_[0]; Texto = $_[1]; Regex = New-Object System.Text.RegularExpressions.Regex($_[2], $opciones) } }
    $urls = New-Object System.Text.RegularExpressions.Regex('https?://([a-z0-9.-]+\.[a-z]{2,})', $opciones)

    $malos = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($nombre in 'mineros.txt', 'virus.txt') {
        $lista = Join-Path $carpetaListas $nombre
        if (Test-Path -LiteralPath $lista) {
            foreach ($l in [System.IO.File]::ReadLines($lista)) {
                if ($l -and $l[0] -ne '#') { [void]$malos.Add(($l.Trim() -split '\s+')[-1].ToLower()) }
            }
        }
    }

    $permisos = @{
        'READ_SMS' = @(2, 'Lee tus SMS'); 'RECEIVE_SMS' = @(2, 'Intercepta SMS (códigos del banco)'); 'SEND_SMS' = @(2, 'Envía SMS (puede costar dinero)')
        'BIND_ACCESSIBILITY_SERVICE' = @(2, 'Control total por accesibilidad'); 'BIND_DEVICE_ADMIN' = @(2, 'Administrador del móvil')
        'SYSTEM_ALERT_WINDOW' = @(1, 'Dibuja encima de otras apps'); 'REQUEST_INSTALL_PACKAGES' = @(1, 'Instala otras apps')
        'RECORD_AUDIO' = @(1, 'Usa el micrófono'); 'CAMERA' = @(1, 'Usa la cámara'); 'READ_CONTACTS' = @(1, 'Lee tus contactos')
        'ACCESS_FINE_LOCATION' = @(1, 'Ubicación exacta'); 'READ_CALL_LOG' = @(1, 'Lee el registro de llamadas'); 'RECEIVE_BOOT_COMPLETED' = @(0, 'Arranca al encender el móvil')
    }

    function Read-Contenido($flujo, $motivos) {
        $tam = 4MB; $solape = 256
        $buf = New-Object byte[] ($tam + $solape)
        $guardado = 0
        $pendientes = New-Object System.Collections.ArrayList
        foreach ($i in $indicios) { [void]$pendientes.Add($i) }
        while ($true) {
            $leido = $flujo.Read($buf, $guardado, $tam)
            if ($leido -le 0) { break }
            $total = $guardado + $leido
            $texto = $latin.GetString($buf, 0, $total).Replace("`0", '')
            foreach ($i in @($pendientes)) {
                if ($i.Regex.IsMatch($texto)) { $motivos[$i.Texto] = $i.Nivel; $pendientes.Remove($i) }
            }
            if ($malos.Count) {
                foreach ($m in $urls.Matches($texto)) {
                    $d = $m.Groups[1].Value.ToLower()
                    if ($malos.Contains($d)) { $motivos["Contiene una dirección de lista negra: $d"] = 2 }
                }
            }
            $guardado = [Math]::Min($solape, $total)
            [Array]::Copy($buf, $total - $guardado, $buf, 0, $guardado)
        }
    }

    function Get-Entropia([string]$ruta) {
        $f = [System.IO.File]::Open($ruta, 'Open', 'Read', 'ReadWrite')
        try {
            if ($f.Length -gt 128KB) { $f.Position = [long]($f.Length / 2) }
            $b = New-Object byte[] 65536
            $n = $f.Read($b, 0, $b.Length)
        } finally { $f.Dispose() }
        if ($n -lt 4096) { return 0 }
        $cuenta = New-Object int[] 256
        for ($i = 0; $i -lt $n; $i++) { $cuenta[$b[$i]]++ }
        $e = 0.0
        foreach ($c in $cuenta) { if ($c) { $p = $c / $n; $e -= $p * [Math]::Log($p, 2) } }
        return $e
    }

    function Test-Nombre([string]$nombre, $motivos) {
        if ($nombre -match '\.(pdf|jpe?g|png|gif|txt|mp3|mp4|avi|mkv|docx?|xlsx?|zip|rar)\s*\.(exe|scr|bat|cmd|com|pif|vbs|js|lnk|ps1|hta)$') { $motivos['Doble extensión: se hace pasar por otro tipo de archivo'] = 2 }
        if ($nombre.IndexOf([char]0x202E) -ge 0) { $motivos['Nombre con carácter que invierte el texto para engañar'] = 2 }
        if ($nombre -match '\.(scr|pif|hta|vbs|vbe|jse|wsf)$') { $motivos['Tipo de archivo muy usado por virus'] = 1 }
    }

    function Read-Comprimido([string]$ruta, $motivos) {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($ruta)
        try {
            $total = 0; $ilegibles = 0; $anidados = 0
            $esApk = [bool]($zip.Entries | Where-Object { $_.FullName -eq 'AndroidManifest.xml' })
            foreach ($e in $zip.Entries) {
                if (-not $e.Name) { continue }
                $total++
                if ($e.Name -match '\.(zip|rar|7z|iso|apk)$') { $anidados++ }
                $dentro = @{}
                Test-Nombre $e.Name $dentro
                if ($e.Name -match '\.(exe|dll|scr|bat|cmd|ps1|vbs|js|hta|jar|msi|dex|so|lnk)$') {
                    if ($e.Length -le 500MB) {
                        try { $s = $e.Open(); try { Read-Contenido $s $dentro } finally { $s.Dispose() } } catch { $ilegibles++ }
                    } else { $dentro['Demasiado grande para leerlo dentro del comprimido'] = 1 }
                }
                foreach ($k in $dentro.Keys) {
                    $clave = "Dentro, en $($e.FullName): $k"
                    if ($dentro[$k] -gt 0 -and $motivos.Count -lt 60) { $motivos[$clave] = $dentro[$k] }
                }
            }
            $motivos["Contiene $total archivos (se leen sin extraerlos)"] = 0
            if ($ilegibles) { $motivos["$ilegibles archivos internos no se pudieron leer (¿con contraseña?)"] = 1 }
            if ($anidados) { $motivos["$anidados comprimidos dentro de este: su interior no se ha revisado"] = 0 }

            if ($esApk) {
                $m = $zip.GetEntry('AndroidManifest.xml')
                $ms = New-Object System.IO.MemoryStream
                $s = $m.Open(); try { $s.CopyTo($ms) } finally { $s.Dispose() }
                $texto = $latin.GetString($ms.ToArray()).Replace("`0", '')
                foreach ($p in $permisos.Keys) {
                    if ($texto.Contains("permission.$p")) { $motivos["Permiso Android: $($permisos[$p][1])"] = $permisos[$p][0] }
                }
                if (-not ($zip.Entries | Where-Object { $_.FullName -match '^META-INF/.+\.(RSA|DSA|EC)$' })) { $motivos['APK sin firma clásica (puede usar firma v2; no la compruebo)'] = 0 }
            }
        } finally { $zip.Dispose() }
    }

    # --- 1. Defender, sin que actue ---
    $defender = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
    $detectados = @{}
    $estadoDefender = 'Defender no disponible'
    if (Test-Path $defender) {
        $estadoDefender = 'Defender: sin detecciones'
        foreach ($entrada in $entradas) {
            [pscustomobject]@{ T = 'progreso'; Texto = "Microsoft Defender está revisando: $entrada" }
            $salida = & $defender -Scan -ScanType 3 -File "$entrada" -DisableRemediation
            $codigo = $LASTEXITCODE
            $amenaza = ''; $encontradas = 0
            foreach ($l in $salida) {
                if ($l -match '^\s*Threat\s+:\s*(.+)$') { $amenaza = $Matches[1].Trim() }
                elseif ($amenaza -and $l -match '^\s*(file|containerfile)\s*:\s*(.+)$') {
                    $detectados[($Matches[2] -split '->')[0].Trim().ToLower()] = $amenaza; $encontradas++
                }
            }
            if ($encontradas) { $estadoDefender = 'Defender: HAY AMENAZAS' }
            elseif ($codigo -ne 0) {
                $estadoDefender = 'Defender no pudo completar la revisión'
                if ($amenaza) { $detectados[$entrada.ToLower()] = $amenaza; $estadoDefender = 'Defender: HAY AMENAZAS' }
            }
        }
    }

    # --- 2. Archivo por archivo ---
    $archivos = foreach ($entrada in $entradas) {
        if (Test-Path -LiteralPath $entrada -PathType Container) { Get-ChildItem -LiteralPath $entrada -Recurse -File -Force -ErrorAction SilentlyContinue }
        elseif (Test-Path -LiteralPath $entrada) { Get-Item -LiteralPath $entrada -Force }
    }
    $archivos = @($archivos)
    $n = 0; $otros = 0
    foreach ($a in $archivos) {
        $n++
        if ($n -eq 1 -or $n % 5 -eq 0 -or $a.Length -gt 50MB) { [pscustomobject]@{ T = 'progreso'; Texto = "Revisando $n de $($archivos.Count): $($a.Name)" } }
        $motivos = @{}
        $ruta = $a.FullName
        $ext = $a.Extension.ToLower()
        $tipo = 'Otro'; $firma = '-'; $huella = ''; $origen = ''
        try {
            $cab = New-Object byte[] 8
            $f = [System.IO.File]::Open($ruta, 'Open', 'Read', 'ReadWrite')
            try { $leidos = $f.Read($cab, 0, 8) } finally { $f.Dispose() }
            $magia = $latin.GetString($cab, 0, $leidos)

            $esPrograma = $magia.StartsWith('MZ')
            $esGuion = $ext -match '^\.(bat|cmd|ps1|vbs|vbe|js|jse|wsf|hta|reg|lnk|py|sh)$'
            $esZip = $magia.StartsWith('PK') -and $ext -notmatch '^\.(docx|xlsx|pptx|odt|ods)$'
            $esOtroComprimido = $magia.StartsWith('Rar!') -or $magia.StartsWith('7z') -or $ext -match '^\.(iso|img|cab)$'

            Test-Nombre $a.Name $motivos
            if ($esPrograma) { $tipo = 'Programa' }
            elseif ($esGuion) { $tipo = 'Script' }
            elseif ($esZip) { $tipo = if ($ext -match '^\.(apk|xapk|apks|aab)$') { 'APK' } else { 'Comprimido' } }
            elseif ($esOtroComprimido) { $tipo = 'Comprimido' }
            elseif ($magia.StartsWith('dex') -or $magia.Substring([Math]::Min(1, $magia.Length)).StartsWith('ELF')) { $tipo = 'Código' }
            if ($ext -eq '.msi') { $tipo = 'Instalador' }

            if ($esPrograma -and $ext -match '^\.(jpe?g|png|gif|txt|pdf|mp3|mp4|avi|mkv|docx?|xlsx?)$') { $motivos["Es un programa disfrazado de $ext"] = 2 }

            $amenaza = $detectados[$ruta.ToLower()]
            if ($amenaza) { $motivos["Microsoft Defender detecta: $amenaza"] = 3 }

            if ($tipo -eq 'Otro' -and $motivos.Count -eq 0) { $otros++; continue }

            $huella = (Get-FileHash -LiteralPath $ruta -Algorithm SHA256 -ErrorAction Stop).Hash
            $zona = Get-Content -LiteralPath $ruta -Stream Zone.Identifier -ErrorAction SilentlyContinue
            if ($zona) {
                $url = @($zona | Where-Object { $_ -like 'HostUrl=*' }) -replace '^HostUrl=', ''
                $origen = if ($url) { "Descargado de $url" } else { 'Descargado de Internet' }
            }

            if ($esPrograma -or $ext -eq '.msi' -or $ext -eq '.ps1') {
                $s = Get-AuthenticodeSignature -LiteralPath $ruta
                if ($s.Status -eq 'Valid') { $firma = $s.SignerCertificate.GetNameInfo('SimpleName', $false) }
                else {
                    $firma = 'Sin firma válida'
                    if ($s.Status -eq 'HashMismatch') { $motivos['El archivo fue modificado después de firmarse'] = 2 }
                    else { $motivos['Sin firma digital válida: no se sabe quién lo hizo'] = 1 }
                    if ($a.Name -match '^(steam_api(64)?|steamclient(64)?|uplay_r1.*|orbit_api.*)\.dll$') { $motivos['DLL de tienda sin firma válida: típico de cracks y puede llevar cualquier cosa'] = 1 }
                    if ($esPrograma -and (Get-Entropia $ruta) -gt 7.2) { $motivos['Comprimido u ofuscado (oculta su contenido)'] = 1 }
                }
            }

            if ($esPrograma -or $esGuion -or $tipo -eq 'Código' -or $ext -eq '.msi') {
                $flujo = [System.IO.File]::Open($ruta, 'Open', 'Read', 'ReadWrite')
                try { Read-Contenido $flujo $motivos } finally { $flujo.Dispose() }
            }
            if ($esZip) {
                if ($leidos -ge 8 -and ($cab[6] -band 1)) { $motivos['Protegido con contraseña: el antivirus no puede mirar dentro (truco habitual)'] = 2 }
                Read-Comprimido $ruta $motivos
            }
            if ($esOtroComprimido) { $motivos['No puedo abrir este formato. Para revisarlo, extráelo en una carpeta nueva SIN ejecutar nada y analiza la carpeta'] = 1 }
        } catch {
            $motivos["No se pudo leer completo: $($_.Exception.Message)"] = 1
        }

        $nivel = 0
        foreach ($v in $motivos.Values) { if ($v -gt $nivel) { $nivel = $v } }
        [pscustomobject]@{
            T = 'fila'; Nivel = $nivel
            Veredicto = @('Sin indicios', 'Revisar', 'Sospechoso', 'PELIGRO')[$nivel]
            Color = @('#22A06B', '#E2A200', '#E5484D', '#B42318')[$nivel]
            Fondo = @('#FFFFFF', '#FFFAEB', '#FFEDEE', '#FFD9DB')[$nivel]
            Nombre = $a.Name; Ruta = $ruta; Tipo = $tipo
            Tamano = if ($a.Length -ge 1MB) { '{0:N1} MB' -f ($a.Length / 1MB) } else { '{0:N0} KB' -f ($a.Length / 1KB) }
            Firma = $firma; Huella = $huella; Origen = $origen
            Motivos = (@($motivos.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { "- $($_.Key)" }) -join "`r`n")
        }
    }
    # Detecciones de Defender que no coinciden con ningun archivo revisado: nunca callarlas
    $vistos = @{}; foreach ($a in $archivos) { $vistos[$a.FullName.ToLower()] = $true }
    foreach ($d in @($detectados.Keys | Where-Object { -not $vistos[$_] })) {
        [pscustomobject]@{ T = 'fila'; Nivel = 3; Veredicto = 'PELIGRO'; Color = '#B42318'; Fondo = '#FFD9DB'; Nombre = (Split-Path $d -Leaf); Ruta = $d; Tipo = 'Detección'; Tamano = '-'; Firma = '-'; Huella = ''; Origen = ''; Motivos = "- Microsoft Defender detecta: $($detectados[$d])" }
    }
    [pscustomobject]@{ T = 'fin'; Incompleto = ($estadoDefender -ne 'Defender: sin detecciones'); Texto = "$($archivos.Count) archivos vistos ($otros son datos, imágenes u otros sin código). $estadoDefender." }
}

# ---------- Ventana ----------
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Guardian - Analizador" Width="1040" Height="700" Background="#F7F8FA" FontFamily="Segoe UI" FontSize="13"
        WindowStartupLocation="CenterScreen" AllowDrop="True">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Background" Value="White"/><Setter Property="Margin" Value="0,0,8,8"/><Setter Property="Padding" Value="14,7"/>
      <Setter Property="BorderBrush" Value="#E3E5E8"/><Setter Property="Cursor" Value="Hand"/>
    </Style>
    <Style TargetType="DataGridRow"><Setter Property="Background" Value="{Binding Fondo}"/>
      <Style.Triggers><Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#E8F0FE"/><Setter Property="Foreground" Value="Black"/></Trigger></Style.Triggers>
    </Style>
    <Style TargetType="DataGridCell"><Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="DataGridCell"><Border Padding="8,0"><ContentPresenter VerticalAlignment="Center"/></Border></ControlTemplate>
      </Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <Grid Margin="22">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="170"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Border x:Name="Banda" Background="#EAF1FF" CornerRadius="12" Padding="20,16">
      <StackPanel>
        <TextBlock x:Name="Titulo" FontSize="21" FontWeight="SemiBold" Text="Arrastra aquí un juego, programa, APK o carpeta"/>
        <TextBlock x:Name="Estado" Foreground="#5C636E" TextWrapping="Wrap" Text="Solo leo. No ejecuto, no extraigo y no borro nada."/>
        <ProgressBar x:Name="Barra" Height="4" Margin="0,10,0,0" IsIndeterminate="True" Visibility="Collapsed"/>
      </StackPanel>
    </Border>
    <DockPanel Grid.Row="1" Margin="0,14,0,4">
      <CheckBox x:Name="Filtro" DockPanel.Dock="Right" Content="Solo lo sospechoso" VerticalAlignment="Center"/>
      <WrapPanel>
        <Button x:Name="BtnArchivos" Content="Elegir archivos" Background="#EAF1FF"/>
        <Button x:Name="BtnCarpeta" Content="Elegir carpeta" Background="#EAF1FF"/>
        <Button x:Name="BtnCancelar" Content="Cancelar" IsEnabled="False"/>
      </WrapPanel>
    </DockPanel>
    <DataGrid x:Name="Tabla" Grid.Row="2" AutoGenerateColumns="False" IsReadOnly="True" HeadersVisibility="Column" GridLinesVisibility="None"
              Background="White" BorderBrush="#E3E5E8" RowHeight="30" SelectionMode="Single">
      <DataGrid.Columns>
        <DataGridTextColumn Header="Resultado" Binding="{Binding Veredicto}" Width="100"/>
        <DataGridTextColumn Header="Archivo" Binding="{Binding Nombre}" Width="*"/>
        <DataGridTextColumn Header="Tipo" Binding="{Binding Tipo}" Width="100"/>
        <DataGridTextColumn Header="Tamaño" Binding="{Binding Tamano}" Width="90"/>
        <DataGridTextColumn Header="Firmado por" Binding="{Binding Firma}" Width="200"/>
      </DataGrid.Columns>
    </DataGrid>
    <TextBox x:Name="Detalle" Grid.Row="3" Margin="0,10,0,10" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="White" BorderBrush="#E3E5E8" Padding="12"/>
    <WrapPanel Grid.Row="4">
      <Button x:Name="BtnVT" Content="VirusTotal"/>
      <Button x:Name="BtnAbrir" Content="Abrir su carpeta"/>
      <Button x:Name="BtnCuarentena" Content="Enviar a cuarentena" Background="#FFEDEE"/>
      <Button x:Name="BtnVerCuarentena" Content="Ver cuarentena / restaurar"/>
      <Button x:Name="BtnInforme" Content="Guardar informe"/>
    </WrapPanel>
  </Grid>
</Window>
"@
$ventana = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in 'Banda','Titulo','Estado','Barra','Filtro','BtnArchivos','BtnCarpeta','BtnCancelar','Tabla','Detalle','BtnVT','BtnAbrir','BtnCuarentena','BtnVerCuarentena','BtnInforme') { $ui[$n] = $ventana.FindName($n) }
$script:filas = New-Object System.Collections.ArrayList
$script:trabajo = $null
$script:porPintar = $false
$script:pintado = [datetime]::MinValue

function Set-Banda($titulo, $color) {
    $ui.Titulo.Text = $titulo
    $ui.Banda.Background = [Windows.Media.BrushConverter]::new().ConvertFromString($color)
}

function Update-Tabla {
    $sel = $ui.Tabla.SelectedItem
    $ver = @($script:filas | Where-Object { -not $ui.Filtro.IsChecked -or $_.Nivel -ge 1 } | Sort-Object @{e='Nivel';Descending=$true}, Nombre)
    $ui.Tabla.ItemsSource = $ver
    if ($sel) { $ui.Tabla.SelectedItem = $sel }
}

function Start-Analisis([string[]]$lista) {
    if ($script:trabajo) { return }
    $lista = @($lista | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { (Get-Item -LiteralPath $_ -Force).FullName })
    if (-not $lista) { return }
    $script:filas.Clear(); $ui.Detalle.Text = ''; Update-Tabla
    Set-Banda 'Analizando...' '#EAF1FF'
    $ui.Barra.Visibility = 'Visible'; $ui.BtnCancelar.IsEnabled = $true
    $script:trabajo = Start-Job -ScriptBlock $Analisis -ArgumentList $lista, (Join-Path $PSScriptRoot 'listas')
}

function Stop-Analisis([bool]$terminado) {
    if ($script:trabajo) { Stop-Job $script:trabajo -ErrorAction SilentlyContinue; Remove-Job $script:trabajo -Force; $script:trabajo = $null }
    $ui.Barra.Visibility = 'Collapsed'; $ui.BtnCancelar.IsEnabled = $false
    $mal = @($script:filas | Where-Object { $_.Nivel -ge 2 }).Count
    $duda = @($script:filas | Where-Object { $_.Nivel -eq 1 }).Count
    if (-not $terminado) { Set-Banda 'Análisis incompleto: no des nada por bueno' '#FFF4D6' }
    elseif ($mal) { Set-Banda "$mal archivo(s) sospechoso(s). No los abras todavía" '#FFD9DB' }
    elseif ($duda) { Set-Banda "$duda archivo(s) para revisar" '#FFF4D6' }
    elseif ($script:sinDefender) { Set-Banda 'Sin indicios propios, pero Defender no confirmó que esté limpio' '#FFF4D6' }
    else { Set-Banda 'No he encontrado indicios (no garantiza que sea seguro)' '#E9F7F0' }
}

$reloj = New-Object System.Windows.Threading.DispatcherTimer
$reloj.Interval = [TimeSpan]::FromMilliseconds(700)
$reloj.Add_Tick({
    if (-not $script:trabajo) { return }
    $estado = $script:trabajo.State
    $nuevas = 0; $fin = $false
    foreach ($o in @(Receive-Job $script:trabajo -ErrorAction SilentlyContinue)) {
        if ($o.T -eq 'fila') { [void]$script:filas.Add($o); $nuevas++ }
        elseif ($o.T -eq 'progreso') { $ui.Estado.Text = $o.Texto }
        elseif ($o.T -eq 'fin') { $ui.Estado.Text = $o.Texto; $script:sinDefender = $o.Incompleto; $fin = $true }
    }
    if ($nuevas) { $script:porPintar = $true }
    if ($script:porPintar -and ($fin -or ((Get-Date) - $script:pintado).TotalSeconds -ge 2)) {
        Update-Tabla; $script:porPintar = $false; $script:pintado = Get-Date
    }
    if ($fin) { Stop-Analisis $true }
    elseif ($estado -ne 'Running' -and $estado -ne 'NotStarted') { Update-Tabla; Stop-Analisis $false }
})

$ui.BtnArchivos.Add_Click({
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Multiselect = $true
    if ($d.ShowDialog()) { Start-Analisis $d.FileNames }
})
$ui.BtnCarpeta.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    if ($d.ShowDialog() -eq 'OK') { Start-Analisis @($d.SelectedPath) }
})
$ui.BtnCancelar.Add_Click({ Update-Tabla; Stop-Analisis $false })
$ui.Filtro.Add_Click({ Update-Tabla })
$ventana.Add_Drop({
    param($origen, $e)
    $soltados = $e.Data.GetData([System.Windows.DataFormats]::FileDrop)
    if ($soltados) { Start-Analisis $soltados }
})
$ui.Tabla.Add_SelectionChanged({
    $f = $ui.Tabla.SelectedItem
    if (-not $f) { return }
    $ui.Detalle.Text = "$($f.Veredicto.ToUpper())  -  $($f.Nombre)`r`n`r`n$(if ($f.Motivos) { $f.Motivos } else { '- Nada llamativo' })`r`n`r`nRuta: $($f.Ruta)`r`nFirma: $($f.Firma)`r`nOrigen: $(if ($f.Origen) { $f.Origen } else { 'sin datos' })`r`nSHA256: $($f.Huella)"
})
$ui.BtnVT.Add_Click({
    $f = $ui.Tabla.SelectedItem
    if ($f -and $f.Huella) { Start-Process explorer.exe "https://www.virustotal.com/gui/file/$($f.Huella)" }
})
$ui.BtnAbrir.Add_Click({
    $f = $ui.Tabla.SelectedItem
    if ($f) { Start-Process explorer.exe "/select,`"$($f.Ruta)`"" }
})
$ui.BtnCuarentena.Add_Click({
    $f = $ui.Tabla.SelectedItem
    if (-not $f) { return }
    $r = [System.Windows.MessageBox]::Show("Mover a cuarentena? Se puede restaurar.`n$($f.Ruta)", 'Guardian', 'YesNo', 'Warning')
    if ($r -ne 'Yes') { return }
    [System.Windows.MessageBox]::Show((Move-Cuarentena $f.Ruta $null), 'Guardian') | Out-Null
})
$ui.BtnVerCuarentena.Add_Click({ Show-Cuarentena })
$ui.BtnInforme.Add_Click({
    if (-not $script:filas.Count) { return }
    $d = New-Object Microsoft.Win32.SaveFileDialog
    $d.FileName = "Informe Guardian $(Get-Date -Format 'yyyy-MM-dd HHmm').txt"
    $d.Filter = 'Texto|*.txt'
    if (-not $d.ShowDialog()) { return }
    $texto = @($ui.Titulo.Text, $ui.Estado.Text, '') + @($script:filas | Sort-Object Nivel -Descending | ForEach-Object { "[$($_.Veredicto)] $($_.Ruta)`r`n$($_.Motivos)`r`nSHA256: $($_.Huella)`r`n" })
    Set-Content -LiteralPath $d.FileName -Value $texto -Encoding UTF8
})
$ventana.Add_ContentRendered({ if ($Rutas) { Start-Analisis $Rutas } })
$ventana.Add_Closed({ if ($script:trabajo) { Stop-Job $script:trabajo -ErrorAction SilentlyContinue; Remove-Job $script:trabajo -Force } })

$reloj.Start()
$ventana.ShowDialog() | Out-Null
$reloj.Stop()
