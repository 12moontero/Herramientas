# Guardian - vigilante de conexiones para Windows 10/11
# Se abre con "Iniciar Guardian.bat"

# ---------- Permisos de administrador ----------
$identidad = [Security.Principal.WindowsIdentity]::GetCurrent()
$esAdmin = (New-Object Security.Principal.WindowsPrincipal($identidad)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $esAdmin) {
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

Add-Type -TypeDefinition @"
using System;
using System.Net;
using System.Runtime.InteropServices;
public static class Cortador {
    [StructLayout(LayoutKind.Sequential)]
    struct Fila { public uint estado, ipLocal, puertoLocal, ipRemota, puertoRemoto; }
    [DllImport("iphlpapi.dll")] static extern int SetTcpEntry(ref Fila f);
    static uint Puerto(int p) { return (uint)(((p & 0xFF) << 8) | ((p >> 8) & 0xFF)); }
    static uint Ip(string s) { return BitConverter.ToUInt32(IPAddress.Parse(s).GetAddressBytes(), 0); }
    public static int Cortar(string ipL, int pL, string ipR, int pR) {
        Fila f = new Fila();
        f.estado = 12;
        f.ipLocal = Ip(ipL); f.puertoLocal = Puerto(pL);
        f.ipRemota = Ip(ipR); f.puertoRemoto = Puerto(pR);
        return SetTcpEntry(ref f);
    }
}
"@

# ---------- Configuracion ----------
$Segundos = 3
$Carpeta = Split-Path -Parent $PSCommandPath
$ArchivoPermitidos = Join-Path $Carpeta 'permitidos.txt'
$ArchivoRegistro = Join-Path $Carpeta 'registro.csv'

# Puertos que dan control o acceso al PC
$PuertosSensibles = @{ 21='FTP'; 22='SSH'; 23='Telnet'; 135='RPC'; 139='NetBIOS'; 445='Archivos compartidos'; 3389='Escritorio remoto'; 5900='VNC (pantalla)'; 5901='VNC (pantalla)'; 5985='Administración remota'; 5986='Administración remota' }
# Puertos tipicos de troyanos (indicio, no prueba)
$PuertosTroyano = @(1337, 4444, 4445, 5555, 6666, 6667, 9001, 12345, 31337, 54321)
# Programas que permiten ver o controlar la pantalla
$ControlRemoto = @('anydesk','teamviewer','teamviewer_desktop','tv_w32','tv_x64','rustdesk','parsecd','quickassist','msra','winvnc','tvnserver','vncserver','srserver','strwinclt','remoting_host','screenconnect.windowsclient','screenconnect.clientservice','rutserv','rfusclient','client32','supremo','aa_v3','logmein','ateraagent','meshagent','aeroadmin','dwagent')
$NombresSistema = @('svchost','lsass','csrss','winlogon','services','smss','wininit','explorer','taskhostw','dwm')

$script:permitidos = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
if (Test-Path $ArchivoPermitidos) { Get-Content $ArchivoPermitidos | ForEach-Object { [void]$script:permitidos.Add($_) } }
$script:pendientes = @{}
$script:hechos = @{}
$script:firmas = @{}
$script:historial = New-Object System.Collections.ArrayList
$script:escaneo = $null
$script:ticks = 0

# ---------- Funciones de analisis ----------
function Test-IpPublica([string]$ip) {
    $a = $null
    if (-not [System.Net.IPAddress]::TryParse($ip, [ref]$a)) { return $false }
    if ($a.IsIPv4MappedToIPv6) { $a = $a.MapToIPv4() }
    if ([System.Net.IPAddress]::IsLoopback($a)) { return $false }
    $b = $a.GetAddressBytes()
    if ($b.Length -eq 4) {
        if ($b[0] -eq 0 -or $b[0] -eq 10 -or $b[0] -ge 224) { return $false }
        if ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) { return $false }
        if ($b[0] -eq 192 -and $b[1] -eq 168) { return $false }
        if ($b[0] -eq 169 -and $b[1] -eq 254) { return $false }
        if ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127) { return $false }
        return $true
    }
    # IPv6 publica: 2000::/3
    return (($b[0] -band 0xE0) -eq 0x20)
}

function Test-Firmado([string]$ruta) {
    if (-not $ruta) { return $true }
    if (-not $script:firmas.ContainsKey($ruta)) {
        $script:firmas[$ruta] = ((Get-AuthenticodeSignature -LiteralPath $ruta -ErrorAction SilentlyContinue).Status -eq 'Valid')
    }
    return $script:firmas[$ruta]
}

function Get-Evaluacion($nombre, $ruta, $ipRemota, $puertoRemoto, $puertoLocal, $entrante) {
    $puertoLocal = [int]$puertoLocal
    $puertoRemoto = [int]$puertoRemoto
    $n = "$nombre".ToLower()
    $publica = Test-IpPublica $ipRemota
    $remota = $ipRemota -and ($ipRemota -notmatch '^(127\.|::1$|0\.0\.0\.0$|::$)')

    if ($ruta -and ($NombresSistema -contains $n) -and -not $ruta.StartsWith($env:windir, [StringComparison]::OrdinalIgnoreCase)) {
        return @(2, 'Se hace pasar por un programa de Windows')
    }
    if ($entrante -and $remota -and (@(3389,5900,5901) -contains $puertoLocal)) {
        return @(2, "Alguien conectado a tu pantalla ($($PuertosSensibles[$puertoLocal]))")
    }
    if ($entrante -and $publica -and $PuertosSensibles.ContainsKey($puertoLocal)) {
        return @(2, "Entrada desde Internet a $($PuertosSensibles[$puertoLocal])")
    }
    if (($ControlRemoto -contains $n) -and $publica) {
        return @(2, 'Programa de control remoto conectado')
    }
    $zonaRiesgo = $ruta -match '\\(Downloads|Descargas|AppData\\Local\\Temp|AppData\\Roaming|Users\\Public|ProgramData)\\'
    if ($zonaRiesgo -and -not (Test-Firmado $ruta)) {
        return @(2, 'Programa sin firma en carpeta de riesgo usando la red')
    }
    if ($publica -and -not $entrante -and ($PuertosTroyano -contains $puertoRemoto)) {
        return @(2, "Conexión a puerto típico de troyano ($puertoRemoto)")
    }
    if ($ruta -and -not (Test-Firmado $ruta)) { return @(1, 'Programa sin firma digital') }
    if ($entrante -and $publica) { return @(1, 'Conexión entrante desde Internet') }
    return @(0, 'Normal')
}

function New-Fila($nivel, $motivo, $proc, $sentido, $ipR, $pR, $pL, $ipL, $idProc, $ruta) {
    $color = @('#22A06B', '#E2A200', '#E5484D')[$nivel]
    $fondo = @('#FFFFFF', '#FFFAEB', '#FFEDEE')[$nivel]
    [pscustomobject]@{
        Nivel = $nivel; Color = $color; Fondo = $fondo; Motivo = $motivo; Proceso = $proc
        Sentido = $sentido; IpRemota = $ipR; PuertoRemoto = $pR; PuertoLocal = $pL; IpLocal = $ipL
        IdProc = $idProc; Ruta = $ruta; Categoria = ''; Dominio = ''; Clave = "$idProc|$ipR|$motivo"; Estado = ''
    }
}

function Get-Escaneo {
    $procs = @{}
    foreach ($p in Get-Process) { $procs[[int]$p.Id] = $p }
    Update-Datos $procs
    $tcp = @(Get-NetTCPConnection -ErrorAction SilentlyContinue)
    $escucha = @{}
    foreach ($c in $tcp) { if ($c.State -eq 'Listen') { $escucha["$($c.OwningProcess)|$($c.LocalPort)"] = $true } }

    $conexiones = @(); $puertos = @(); $vistos = @{}
    foreach ($c in $tcp) {
        $idProc = [int]$c.OwningProcess
        $p = $procs[$idProc]
        $nombre = if ($p) { $p.ProcessName } else { "PID $idProc" }
        $ruta = if ($p) { $p.Path } else { $null }

        if ($c.State -eq 'Established' -or $c.State -eq 'SynSent') {
            if ($c.RemoteAddress -match '^(127\.|::1$)') { continue }
            $entrante = $escucha.ContainsKey("$idProc|$($c.LocalPort)")
            $ev = Get-Evaluacion $nombre $ruta $c.RemoteAddress $c.RemotePort $c.LocalPort $entrante
            $sentido = if ($entrante) { 'Entra' } else { 'Sale' }
            $conexiones += New-Fila $ev[0] $ev[1] $nombre $sentido $c.RemoteAddress $c.RemotePort $c.LocalPort $c.LocalAddress $idProc $ruta
        }
        elseif ($c.State -eq 'Listen') {
            if ($c.LocalAddress -match '^(127\.|::1$)') { continue }
            $k = "TCP|$($c.LocalPort)|$idProc"
            if ($vistos[$k]) { continue }
            $vistos[$k] = $true
            $nivel = 0; $motivo = 'Abierto'
            $zonaRiesgo = $ruta -match '\\(Downloads|Descargas|AppData\\Local\\Temp|AppData\\Roaming|Users\\Public|ProgramData)\\'
            if ($zonaRiesgo -and -not (Test-Firmado $ruta)) { $nivel = 2; $motivo = 'Programa sin firma esperando conexiones' }
            elseif ($PuertosSensibles.ContainsKey([int]$c.LocalPort)) { $nivel = 1; $motivo = "Puerto sensible: $($PuertosSensibles[[int]$c.LocalPort])" }
            elseif ($PuertosTroyano -contains $c.LocalPort) { $nivel = 1; $motivo = 'Puerto usado a veces por troyanos' }
            $puertos += New-Fila $nivel $motivo $nombre 'TCP' '' '' $c.LocalPort $c.LocalAddress $idProc $ruta
        }
    }
    foreach ($u in @(Get-NetUDPEndpoint -ErrorAction SilentlyContinue)) {
        if ($u.LocalAddress -match '^(127\.|::1$)') { continue }
        $idProc = [int]$u.OwningProcess
        $k = "UDP|$($u.LocalPort)|$idProc"
        if ($vistos[$k]) { continue }
        $vistos[$k] = $true
        $p = $procs[$idProc]
        $nombre = if ($p) { $p.ProcessName } else { "PID $idProc" }
        $puertos += New-Fila 0 'Abierto' $nombre 'UDP' '' '' $u.LocalPort $u.LocalAddress $idProc $(if ($p) { $p.Path })
    }
    foreach ($f in @($conexiones) + @($puertos)) { Add-Clasificacion $f }
    $pantalla = @($procs.Values | Where-Object { $ControlRemoto -contains $_.ProcessName.ToLower() } | ForEach-Object { $_.ProcessName } | Sort-Object -Unique)
    [pscustomobject]@{
        Conexiones = @($conexiones | Sort-Object @{e='Nivel';Descending=$true}, Proceso)
        Puertos    = @($puertos | Sort-Object @{e='Nivel';Descending=$true}, PuertoLocal)
        Pantalla   = $pantalla
    }
}

# ---------- Acciones ----------
function Add-Historial($texto, $f) {
    $linea = [pscustomobject]@{ Hora = (Get-Date -Format 'dd/MM HH:mm:ss'); Accion = $texto; Proceso = $f.Proceso; IpRemota = $f.IpRemota; Motivo = $f.Motivo; Ruta = $f.Ruta }
    $script:historial.Insert(0, $linea)
    $linea | Export-Csv -Path $ArchivoRegistro -Append -NoTypeInformation -Encoding UTF8
}

function Get-ClavePermiso($f) {
    # Permitir una web solo afecta a esa IP, no a todo el navegador
    if ($f.IpRemota -and ((@('Virus','Botnet','Rastreador') -contains $f.Categoria) -or ($f.Categoria -eq 'Minero' -and (Test-Firmado $f.Ruta)))) { return $f.IpRemota }
    if ($f.Ruta -and -not $f.Ruta.StartsWith($env:windir, [StringComparison]::OrdinalIgnoreCase)) { return $f.Ruta }
    if ($f.IpRemota) { return $f.IpRemota }
    return "$($f.Proceso):$($f.PuertoLocal)"
}

function Block-Amenaza($f, [bool]$cerrar) {
    $hecho = @()
    $ip = $f.IpRemota -replace '^::ffff:', ''
    $esWindows = $f.Ruta -and $f.Ruta.StartsWith($env:windir, [StringComparison]::OrdinalIgnoreCase) -and ($f.Motivo -notlike 'Se hace pasar*')

    # Nunca bloquear el router ni el DNS
    $protegidas = @()
    $protegidas += (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue).NextHop
    $protegidas += (Get-DnsClientServerAddress -ErrorAction SilentlyContinue).ServerAddresses

    if ($ip -and ($protegidas -notcontains $ip)) {
        try {
            foreach ($dir in 'Inbound', 'Outbound') {
                New-NetFirewallRule -DisplayName "Guardian IP $ip $dir" -Group 'Guardian' -Direction $dir -RemoteAddress $ip -Action Block -ErrorAction Stop | Out-Null
            }
            $hecho += 'IP bloqueada'
        } catch { $hecho += 'FALLO al bloquear IP' }
        $v4 = $ip -replace '^::ffff:', ''
        $loc = $f.IpLocal -replace '^::ffff:', ''
        if ($v4 -notmatch ':') {
            if ([Cortador]::Cortar($loc, [int]$f.PuertoLocal, $v4, [int]$f.PuertoRemoto) -eq 0) { $hecho += 'conexión cortada' }
        }
    }

    $cerrarPrograma = $cerrar -and $f.Ruta -and -not $esWindows -and (($f.Motivo -match 'sin firma|control remoto|hace pasar|pantalla') -or ((@('Minero','Botnet') -contains $f.Categoria) -and -not (Test-Firmado $f.Ruta)) -or ($f.Motivo -like 'Programa minero*'))
    if ($cerrarPrograma) {
        try {
            foreach ($dir in 'Inbound', 'Outbound') {
                New-NetFirewallRule -DisplayName "Guardian APP $($f.Proceso) $dir" -Group 'Guardian' -Direction $dir -Program $f.Ruta -Action Block -ErrorAction Stop | Out-Null
            }
            $hecho += 'programa sin red'
        } catch { $hecho += 'FALLO al bloquear programa' }
        try { Stop-Process -Id $f.IdProc -Force -ErrorAction Stop; $hecho += 'programa cerrado' }
        catch { $hecho += 'no se pudo cerrar el programa' }
    }
    if (-not $hecho) { $hecho = @('sin acción posible, revísalo') }
    return ($hecho -join ', ')
}

. (Join-Path $Carpeta 'Motor.ps1')
. (Join-Path $Carpeta 'Rapido.ps1')

# ---------- Interfaz ----------
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Guardian" Width="1100" Height="680" Background="#F7F8FA"
        FontFamily="Segoe UI" FontSize="13" WindowStartupLocation="CenterScreen">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Background" Value="White"/><Setter Property="Foreground" Value="#1F2328"/>
      <Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="#E3E5E8" BorderThickness="1" CornerRadius="8" Padding="14,8">
            <ContentPresenter HorizontalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger></ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="DataGrid">
      <Setter Property="AutoGenerateColumns" Value="False"/><Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="HeadersVisibility" Value="Column"/><Setter Property="GridLinesVisibility" Value="None"/>
      <Setter Property="Background" Value="White"/><Setter Property="BorderThickness" Value="0"/>
      <Setter Property="RowHeight" Value="32"/><Setter Property="SelectionMode" Value="Single"/>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="White"/><Setter Property="Foreground" Value="#8A9099"/><Setter Property="Padding" Value="8,8"/>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="DataGridCell"><Border Padding="8,0" Background="Transparent"><ContentPresenter VerticalAlignment="Center"/></Border></ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="DataGridRow">
      <Setter Property="Background" Value="{Binding Fondo}"/>
      <Style.Triggers><Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#E8F0FE"/></Trigger></Style.Triggers>
    </Style>
  </Window.Resources>
  <Grid>
    <Grid x:Name="Principal" Margin="24">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <Border x:Name="Banda" CornerRadius="12" Padding="20,16" Background="#E9F7F0">
        <DockPanel>
          <StackPanel DockPanel.Dock="Right" VerticalAlignment="Center">
            <CheckBox x:Name="Auto" IsChecked="False" Content="Cortar conexión a los 3 s"/>
            <CheckBox x:Name="Filtro" IsChecked="True" Content="Solo lo importante" Margin="0,6,0,0"/>
          </StackPanel>
          <StackPanel>
            <TextBlock x:Name="Titulo" FontSize="22" FontWeight="SemiBold" Text="Analizando..."/>
            <TextBlock x:Name="Subtitulo" Foreground="#5C636E" TextWrapping="Wrap"/>
          </StackPanel>
        </DockPanel>
      </Border>
      <TextBlock x:Name="Pantalla" Grid.Row="1" Margin="4,12,0,12" Foreground="#5C636E"/>
      <TabControl x:Name="Pestanas" Grid.Row="2" Background="White" BorderBrush="#E3E5E8">
        <TabItem Header="  Conexiones  ">
          <DataGrid x:Name="TablaCon">
            <DataGrid.Columns>
              <DataGridTemplateColumn Width="30"><DataGridTemplateColumn.CellTemplate><DataTemplate><Ellipse Width="9" Height="9" Fill="{Binding Color}"/></DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Tipo" Binding="{Binding Categoria}" Width="110"/>
              <DataGridTextColumn Header="Programa" Binding="{Binding Proceso}" Width="130"/>
              <DataGridTextColumn Header="Sentido" Binding="{Binding Sentido}" Width="70"/>
              <DataGridTextColumn Header="IP remota" Binding="{Binding IpRemota}" Width="130"/>
              <DataGridTextColumn Header="Dominio" Binding="{Binding Dominio}" Width="160"/>
              <DataGridTextColumn Header="Puerto" Binding="{Binding PuertoRemoto}" Width="65"/>
              <DataGridTextColumn Header="Qué pasa" Binding="{Binding Motivo}" Width="*"/>
              <DataGridTextColumn Header="Estado" Binding="{Binding Estado}" Width="160"/>
            </DataGrid.Columns>
          </DataGrid>
        </TabItem>
        <TabItem Header="  Puertos abiertos  ">
          <DataGrid x:Name="TablaPuertos">
            <DataGrid.Columns>
              <DataGridTemplateColumn Width="30"><DataGridTemplateColumn.CellTemplate><DataTemplate><Ellipse Width="9" Height="9" Fill="{Binding Color}"/></DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
              <DataGridTextColumn Header="Puerto" Binding="{Binding PuertoLocal}" Width="80"/>
              <DataGridTextColumn Header="Tipo" Binding="{Binding Sentido}" Width="60"/>
              <DataGridTextColumn Header="Programa" Binding="{Binding Proceso}" Width="180"/>
              <DataGridTextColumn Header="Qué pasa" Binding="{Binding Motivo}" Width="*"/>
              <DataGridTextColumn Header="Estado" Binding="{Binding Estado}" Width="160"/>
            </DataGrid.Columns>
          </DataGrid>
        </TabItem>
        <TabItem Header="  Historial  ">
          <DataGrid x:Name="TablaHist" RowStyle="{x:Null}">
            <DataGrid.Columns>
              <DataGridTextColumn Header="Hora" Binding="{Binding Hora}" Width="110"/>
              <DataGridTextColumn Header="Programa" Binding="{Binding Proceso}" Width="130"/>
              <DataGridTextColumn Header="IP" Binding="{Binding IpRemota}" Width="150"/>
              <DataGridTextColumn Header="Motivo" Binding="{Binding Motivo}" Width="*"/>
              <DataGridTextColumn Header="Acción" Binding="{Binding Accion}" Width="240"/>
            </DataGrid.Columns>
          </DataGrid>
        </TabItem>
      </TabControl>
      <DockPanel Grid.Row="3" Margin="0,16,0,0">
        <Button x:Name="BtnWidget" DockPanel.Dock="Right" Content="Modo widget" Margin="0" VerticalAlignment="Top"/>
        <WrapPanel>
          <Button x:Name="BtnDetalles" Content="Ver detalles" Background="#EAF1FF"/>
          <Button x:Name="BtnBloquear" Content="Bloquear" Background="#FFEDEE"/>
          <Button x:Name="BtnPermitir" Content="Permitir" Background="#E9F7F0"/>
          <Button x:Name="BtnEscudo" Content="Activar escudo"/>
          <Button x:Name="BtnEscanear" Content="Escanear PC"/>
          <Button x:Name="BtnArchivo" Content="Analizar archivo"/>
          <Button x:Name="BtnCuarentena" Content="Cuarentena"/>
          <Button x:Name="BtnDesbloquear" Content="Deshacer bloqueos"/>
        </WrapPanel>
      </DockPanel>
    </Grid>
    <Border x:Name="Widget" Visibility="Collapsed" Padding="14" Background="#E9F7F0">
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="WidgetTitulo" FontSize="17" FontWeight="SemiBold" Text="Guardian"/>
        <TextBlock x:Name="WidgetSub" Foreground="#5C636E" TextTrimming="CharacterEllipsis"/>
        <Button x:Name="BtnVolver" Content="Volver" HorizontalAlignment="Left" Margin="0,10,0,0"/>
      </StackPanel>
    </Border>
  </Grid>
</Window>
"@

$ventana = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in 'Principal','Banda','Auto','Titulo','Subtitulo','Pantalla','Pestanas','TablaCon','TablaPuertos','TablaHist','BtnWidget','BtnBloquear','BtnPermitir','BtnDesbloquear','BtnArchivo','BtnCuarentena','BtnVolver','BtnDetalles','BtnEscudo','BtnEscanear','Filtro','Widget','WidgetTitulo','WidgetSub') {
    $ui[$n] = $ventana.FindName($n)
}

function Get-Seleccion {
    if ($ui.Pestanas.SelectedIndex -eq 0) { return $ui.TablaCon.SelectedItem }
    if ($ui.Pestanas.SelectedIndex -eq 1) { return $ui.TablaPuertos.SelectedItem }
    return $null
}

function Set-Filas($tabla, $filas) {
    if ($ui.Filtro.IsChecked) { $filas = @($filas | Where-Object { $_.Nivel -ge 1 -or $_.Categoria -eq 'Rastreador' -or $_.Estado }) }
    $huella = New-Object System.Text.StringBuilder
    foreach ($f in $filas) { [void]$huella.Append("$($f.Clave)|$($f.PuertoLocal)|$($f.PuertoRemoto)|$($f.Dominio)|$($f.Nivel)|$($f.Estado);") }
    $huella = $huella.ToString()
    if ($tabla.Tag -ceq $huella) { return }
    $tabla.Tag = $huella
    $sel = $tabla.SelectedItem
    $tabla.ItemsSource = @($filas)
    if ($sel) {
        foreach ($f in $filas) {
            if ($f.Clave -eq $sel.Clave -and $f.PuertoLocal -eq $sel.PuertoLocal) { $tabla.SelectedItem = $f; break }
        }
    }
}

function Update-Vista {
    $ahora = Get-Date
    $script:escaneo = $script:compartido.Resultado
    $todas = @($script:escaneo.Conexiones) + @($script:escaneo.Puertos)

    foreach ($f in $todas) {
        if ($script:permitidos.Contains((Get-ClavePermiso $f))) {
            $f.Nivel = 0; $f.Color = '#22A06B'; $f.Fondo = '#FFFFFF'; $f.Estado = 'Permitido'
        }
        elseif ($f.Nivel -eq 2) {
            if (-not $script:hechos.ContainsKey($f.Clave) -and -not $script:pendientes.ContainsKey($f.Clave)) {
                $script:pendientes[$f.Clave] = @{ Fila = $f; Limite = $ahora.AddSeconds($Segundos) }
                [System.Media.SystemSounds]::Exclamation.Play()
            }
        }
    }
    Update-Estado
}

function Update-Estado {
    $ahora = Get-Date
    foreach ($clave in @($script:pendientes.Keys)) {
        $p = $script:pendientes[$clave]
        if ($script:permitidos.Contains((Get-ClavePermiso $p.Fila))) { $script:pendientes.Remove($clave); continue }
        if ($ui.Auto.IsChecked -and $ahora -ge $p.Limite) {
            $script:pendientes.Remove($clave)
            Invoke-Corte $p.Fila $false   # automatico: solo corta la red, no cierra programas
        }
    }

    foreach ($f in @($script:escaneo.Conexiones) + @($script:escaneo.Puertos)) {
        if ($script:pendientes.ContainsKey($f.Clave)) {
            $resto = [Math]::Max(0, [Math]::Ceiling(($script:pendientes[$f.Clave].Limite - $ahora).TotalSeconds))
            if ($ui.Auto.IsChecked) { $f.Estado = "Se corta en $resto s" } else { $f.Estado = 'Pendiente de ti' }
        }
        elseif ($script:hechos.ContainsKey($f.Clave)) { $f.Estado = $script:hechos[$f.Clave] }
    }
    Set-Filas $ui.TablaCon $script:escaneo.Conexiones
    Set-Filas $ui.TablaPuertos $script:escaneo.Puertos
    if ($ui.TablaHist.Tag -ne $script:historial.Count) { $ui.TablaHist.Tag = $script:historial.Count; $ui.TablaHist.ItemsSource = @($script:historial) }

    $rojas = $script:pendientes.Count
    $ambar = @($script:escaneo.Conexiones | Where-Object { $_.Nivel -eq 1 }).Count
    if ($rojas -gt 0) {
        $primera = @($script:pendientes.Values)[0].Fila
        $titulo = "ALERTA: $rojas amenaza(s)"; $sub = "$($primera.Proceso): $($primera.Motivo)"; $color = '#FFD9DB'
    } elseif ($ambar -gt 0) {
        $titulo = 'Vigilando'; $sub = "$ambar conexiones para revisar"; $color = '#FFF4D6'
    } else {
        $titulo = 'Todo tranquilo'; $sub = "$(@($script:escaneo.Conexiones).Count) conexiones, $(@($script:escaneo.Puertos).Count) puertos abiertos"; $color = '#E9F7F0'
    }
    if (-not $ui.Auto.IsChecked) { $sub += '  |  Modo seguro: solo aviso' }
    if ($script:compartido.FirewallApagado) {
        $sub += '  |  AVISO: el Firewall de Windows está apagado, los bloqueos no funcionan'
    }
    $ui.Titulo.Text = $titulo; $ui.Subtitulo.Text = $sub
    $ui.WidgetTitulo.Text = $titulo; $ui.WidgetSub.Text = $sub
    $brocha = [Windows.Media.BrushConverter]::new().ConvertFromString($color)
    $ui.Banda.Background = $brocha; $ui.Widget.Background = $brocha
    if ($script:escaneo.Pantalla.Count -gt 0) {
        $ui.Pantalla.Text = "Pantalla: abierto(s) $($script:escaneo.Pantalla -join ', '). Si no los has abierto tú, revísalo."
    } else {
        $ui.Pantalla.Text = 'Pantalla: ningún programa de control remoto conocido.'
    }

    # lo que se ve en el movil (lo envia el vigilante en segundo plano)
    $todas = @($script:escaneo.Conexiones) + @($script:escaneo.Puertos)
    $avisos = @($todas | Where-Object { $_.Nivel -ge 1 } | Sort-Object Nivel -Descending | Select-Object -First 4 | ForEach-Object { @{ p = "$($_.Proceso)"; m = "$($_.Motivo)"; n = $_.Nivel } })
    $script:compartido.Movil = ConvertTo-Json -Compress -Depth 4 @{
        rojas = $rojas; ambar = $ambar
        conexiones = @($script:escaneo.Conexiones).Count; puertos = @($script:escaneo.Puertos).Count
        rastreadores = @($script:escaneo.Conexiones | Where-Object { $_.Categoria -eq 'Rastreador' }).Count
        pantalla = @($script:escaneo.Pantalla) -join ', '; avisos = $avisos
    }
}

function Invoke-Bloqueo($f) {
    $r = [System.Windows.MessageBox]::Show("Bloquear $($f.Proceso) $($f.IpRemota)?`nSi es un programa sin firma o de control remoto, además se cerrará (guarda tu trabajo o partida).`nSe puede deshacer.", 'Guardian', 'YesNo')
    if ($r -ne 'Yes') { return }
    [void]$script:permitidos.Remove((Get-ClavePermiso $f))
    Set-Content -Path $ArchivoPermitidos -Value @($script:permitidos) -Encoding UTF8
    $script:pendientes.Remove($f.Clave)
    Invoke-Corte $f $true
}

function Invoke-Permiso($f) {
    $clave = Get-ClavePermiso $f
    [void]$script:permitidos.Add($clave)
    Set-Content -Path $ArchivoPermitidos -Value @($script:permitidos) -Encoding UTF8
    $script:pendientes.Remove($f.Clave)
    Add-Historial "Permitido: $clave" $f
}

function Invoke-Eliminacion($f) {
    $r = [System.Windows.MessageBox]::Show("Mover a cuarentena este archivo?`n$($f.Ruta)`n`nSi es un programa tuyo dejará de funcionar.", 'Guardian', 'YesNo', 'Warning')
    if ($r -ne 'Yes') { return $false }
    $script:pendientes.Remove($f.Clave)
    Start-Tarea {
        param($fila)
        . (Join-Path $Carpeta 'Cuarentena.ps1')
        Move-Cuarentena $fila.Ruta @(Get-Persistencia $fila.Ruta)
    } @($f) {
        param($texto, $fila, $fallo)
        if ($fallo) { $texto = "No se pudo: $fallo" }
        Add-Historial $texto $fila
        [System.Windows.MessageBox]::Show($texto, 'Guardian') | Out-Null
    } $f
    return $true
}

function Open-Detalles {
    $f = Get-Seleccion
    if (-not $f) { [System.Windows.MessageBox]::Show('Selecciona primero una fila.', 'Guardian') | Out-Null; return }
    Show-Detalles $f
}

$ui.BtnDetalles.Add_Click({ Open-Detalles })
$ui.TablaCon.Add_MouseDoubleClick({ if ($ui.TablaCon.SelectedItem) { Open-Detalles } })
$ui.TablaPuertos.Add_MouseDoubleClick({ if ($ui.TablaPuertos.SelectedItem) { Open-Detalles } })
$ui.BtnBloquear.Add_Click({
    $f = Get-Seleccion
    if ($f) { Invoke-Bloqueo $f } else { [System.Windows.MessageBox]::Show('Selecciona primero una fila.', 'Guardian') | Out-Null }
})
$ui.BtnPermitir.Add_Click({
    $f = Get-Seleccion
    if ($f) { Invoke-Permiso $f } else { [System.Windows.MessageBox]::Show('Selecciona primero una fila.', 'Guardian') | Out-Null }
})

function Update-BotonEscudo {
    if (Test-Escudo) { $ui.BtnEscudo.Content = 'Quitar escudo' } else { $ui.BtnEscudo.Content = 'Activar escudo' }
}

$ui.BtnEscudo.Add_Click({
    $activar = -not (Test-Escudo)
    if ($activar) {
        $r = [System.Windows.MessageBox]::Show("El escudo bloquea rastreadores, mineros y webs de virus en todo el PC (archivo hosts).`nAlguna web puede fallar; puedes quitarlo cuando quieras.`n`n$(Get-TextoListas)`n`nActivar?", 'Guardian', 'YesNo')
        if ($r -ne 'Yes') { return }
    }
    Start-CambioEscudo $activar
})

$ui.BtnEscanear.Add_Click({
    if ($script:trabajoEscaneo) { return }
    $r = [System.Windows.MessageBox]::Show("Análisis rápido con Microsoft Defender.`nSi encuentra algo, Defender puede aplicar sus propias acciones (su cuarentena se recupera en Historial de protección).`n`nContinuar?", 'Guardian', 'YesNo')
    if ($r -ne 'Yes') { return }
    $ui.BtnEscanear.Content = 'Escaneando...'
    $script:trabajoEscaneo = Start-Job -ScriptBlock {
        $inicio = Get-Date
        try {
            Update-MpSignature -ErrorAction SilentlyContinue
            Start-MpScan -ScanType QuickScan -ErrorAction Stop
            $halladas = @(Get-MpThreatDetection | Where-Object { $_.InitialDetectionTime -ge $inicio })
            if ($halladas) {
                "Defender detectó $($halladas.Count) amenaza(s):`n$(($halladas.Resources) -join "`n")`n`nRevisa Seguridad de Windows > Historial de protección."
            } else { 'Análisis rápido terminado: Defender no encontró amenazas nuevas.' }
        } catch { "Defender no pudo analizar (¿usas otro antivirus?). $($_.Exception.Message)" }
    }
})

$ui.BtnDesbloquear.Add_Click({
    $r = [System.Windows.MessageBox]::Show('Quitar los bloqueos del firewall y el escudo de Guardian?', 'Guardian', 'YesNo')
    if ($r -eq 'Yes') {
        $ui.Auto.IsChecked = $false
        Remove-NetFirewallRule -Group 'Guardian' -ErrorAction SilentlyContinue
        if (Test-Escudo) { Start-CambioEscudo $false }
        $script:hechos = @{}
    }
})

$ui.BtnArchivo.Add_Click({
    # explorer.exe abre el analizador SIN administrador, asi se puede arrastrar y soltar
    Start-Process explorer.exe "`"$(Join-Path $Carpeta 'Analizar.bat')`""
})
$ui.BtnCuarentena.Add_Click({ Show-Cuarentena })

function Show-Completo {
    $ui.Widget.Visibility = 'Collapsed'; $ui.Principal.Visibility = 'Visible'
    $area = [System.Windows.SystemParameters]::WorkArea
    $ventana.Topmost = $false
    $ventana.Width = [Math]::Min(1100, $area.Width); $ventana.Height = [Math]::Min(680, $area.Height)
    $ventana.Left = $area.Left + ($area.Width - $ventana.Width) / 2; $ventana.Top = $area.Top + ($area.Height - $ventana.Height) / 2
}

$ui.BtnWidget.Add_Click({
    $ventana.WindowState = 'Normal'
    $ui.Principal.Visibility = 'Collapsed'; $ui.Widget.Visibility = 'Visible'
    $ventana.Width = 340; $ventana.Height = 180; $ventana.Topmost = $true
    $area = [System.Windows.SystemParameters]::WorkArea
    $ventana.Left = $area.Right - 350; $ventana.Top = $area.Bottom - 190
})
$ui.BtnVolver.Add_Click({ Show-Completo })
$ui.Widget.Add_MouseLeftButtonDown({
    param($origen, $e)
    if ($e.ClickCount -eq 2) { Show-Completo }
})

$ui.Filtro.Add_Click({ if ($script:escaneo) { Update-Estado } })
$ui.BtnEscudo.IsEnabled = $false   # hasta que carguen las listas
Update-BotonEscudo
Start-DescargaListas
Start-Vigia
$script:visto = 0

$reloj = New-Object System.Windows.Threading.DispatcherTimer
$reloj.Interval = [TimeSpan]::FromMilliseconds(200)
$reloj.Add_Tick({
    try {
        Receive-Tareas
        if ($script:trabajoListas -and $script:trabajoListas.State -ne 'Running') {
            $script:avisosListas = @(Receive-Job $script:trabajoListas -ErrorAction SilentlyContinue)
            Remove-Job $script:trabajoListas -Force; $script:trabajoListas = $null
            $script:reaplicarEscudo = $true
            $script:compartido.Recargar = $true
        }
        if ($script:compartido.Listas -and -not $script:compartido.Recargar) {
            $script:listaRastreo, $script:listaMineros, $script:listaVirus, $script:listaBotnet = $script:compartido.Listas
            $script:compartido.Listas = $null
            $ui.BtnEscudo.IsEnabled = $true
            $ventana.Title = "Guardian  -  $(Get-TextoListas)$(if ($script:avisosListas) { '  (alguna lista falló)' })"
            if ($script:reaplicarEscudo -and (Test-Escudo)) { Start-CambioEscudo $true }
            $script:reaplicarEscudo = $false
        }
        if ($script:trabajoEscaneo -and $script:trabajoEscaneo.State -ne 'Running') {
            $resultado = (@(Receive-Job $script:trabajoEscaneo -ErrorAction SilentlyContinue) -join "`n")
            Remove-Job $script:trabajoEscaneo -Force; $script:trabajoEscaneo = $null
            $ui.BtnEscanear.Content = 'Escanear PC'
            [System.Windows.MessageBox]::Show($resultado, 'Escaneo') | Out-Null
        }
        if ($script:compartido.Error) { $e = $script:compartido.Error; $script:compartido.Error = $null; throw $e }
        if ($script:compartido.Seq -ne $script:visto) { $script:visto = $script:compartido.Seq; Update-Vista }
        elseif ($script:escaneo -and $script:pendientes.Count -gt 0) { Update-Estado }
    } catch {
        $ui.Subtitulo.Text = "Error: $($_.Exception.Message)"
        Add-Content -Path (Join-Path $Carpeta 'errores.txt') -Value "$(Get-Date)  $($_.Exception.Message)  $($_.InvocationInfo.PositionMessage)"
    }
})
$reloj.Start()
$ventana.ShowDialog() | Out-Null
$reloj.Stop()
$script:compartido.Parar = $true
