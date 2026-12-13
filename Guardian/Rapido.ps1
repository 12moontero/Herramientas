# Trabajo en segundo plano: la ventana solo dibuja, lo lento ocurre aparte
$script:compartido = [hashtable]::Synchronized(@{ Seq = 0; Resultado = $null; Parar = $false; Recargar = $true; Listas = $null; Error = $null; FirewallApagado = $false; Movil = $null })
$script:firmas = [hashtable]::Synchronized(@{})
$script:comandos = [hashtable]::Synchronized(@{})
$script:cpuUso = [hashtable]::Synchronized(@{})
$script:tareas = New-Object System.Collections.ArrayList

$FuncionesFondo = 'Test-IpPublica','Test-Firmado','Get-Evaluacion','New-Fila','Get-Escaneo','Read-Lista','Import-Listas','Test-Lista','Update-Datos','Get-Comando','Set-Amenaza','Add-Clasificacion','Set-Escudo','Test-Escudo','Get-Persistencia','Get-TextoDetalles','Block-Amenaza'
$VariablesFondo = 'Carpeta','PuertosSensibles','PuertosTroyano','ControlRemoto','NombresSistema','PoolsMineria','RastreadoresBase','EmpresasConocidas','NombresMineros','PuertosMineria','PatronMinero','CarpetaListas','ArchivoHosts','MarcaInicio','MarcaFin'

function New-Fondo {
    $inicial = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($nombre in $FuncionesFondo) {
        $definicion = (Get-Item "function:$nombre").Definition
        $inicial.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($nombre, $definicion)))
    }
    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($inicial)
    $rs.ApartmentState = 'STA'
    $rs.Open()
    foreach ($nombre in $VariablesFondo) { $rs.SessionStateProxy.SetVariable($nombre, (Get-Variable $nombre -ValueOnly)) }
    foreach ($nombre in 'firmas','comandos','cpuUso') { $rs.SessionStateProxy.SetVariable($nombre, (Get-Variable $nombre -Scope Script -ValueOnly)) }
    return $rs
}

# Vigilante: escanea en bucle y deja el resultado listo para la ventana
function Start-Vigia {
    $ps = [PowerShell]::Create()
    $ps.Runspace = New-Fondo
    [void]$ps.AddScript({
        param($compartido)
        $script:dns = @{}; $script:dnsHora = [datetime]::MinValue; $script:cpuAntes = @{}; $pbEspera = [datetime]::MinValue
        $compartido.FirewallApagado = [bool]@(Get-NetFirewallProfile -ErrorAction SilentlyContinue | Where-Object { "$($_.Enabled)" -eq 'False' }).Count
        while (-not $compartido.Parar) {
            try {
                if ($compartido.Recargar) {
                    $compartido.Recargar = $false
                    foreach ($n in 'listaRastreo','listaMineros','listaVirus','listaBotnet') { Set-Variable -Scope Script -Name $n -Value (New-Object 'System.Collections.Generic.HashSet[string]') }
                    Import-Listas
                    $compartido.Listas = @($script:listaRastreo, $script:listaMineros, $script:listaVirus, $script:listaBotnet)
                }
                $compartido.Resultado = Get-Escaneo
                $compartido.Seq++
                # resumen para la pagina de PhoneBox; si no esta abierto, se reintenta al minuto
                if ($compartido.Movil -and (Get-Date) -ge $pbEspera) {
                    try { Invoke-RestMethod 'http://127.0.0.1:8765/api/push/guardian?ttl=15' -Method Post -ContentType 'application/json' -Body ([Text.Encoding]::UTF8.GetBytes($compartido.Movil)) -TimeoutSec 1 | Out-Null }
                    catch { $pbEspera = (Get-Date).AddMinutes(1) }
                }
            } catch { $compartido.Error = "$($_.Exception.Message)" }
            for ($i = 0; $i -lt 20 -and -not $compartido.Parar -and -not $compartido.Recargar; $i++) { Start-Sleep -Milliseconds 100 }
        }
    }).AddArgument($script:compartido)
    [void]$ps.BeginInvoke()
    $script:vigia = $ps
}

# Tarea suelta: ejecuta $codigo aparte y al terminar llama a $alTerminar en la ventana
function Start-Tarea([scriptblock]$codigo, $argumentos, [scriptblock]$alTerminar, $dato, $variables) {
    $ps = [PowerShell]::Create()
    $ps.Runspace = New-Fondo
    if ($variables) { foreach ($k in $variables.Keys) { $ps.Runspace.SessionStateProxy.SetVariable($k, $variables[$k]) } }
    [void]$ps.AddScript($codigo.ToString())
    foreach ($a in $argumentos) { [void]$ps.AddArgument($a) }
    [void]$script:tareas.Add(@{ PS = $ps; Espera = $ps.BeginInvoke(); Al = $alTerminar; Dato = $dato })
}

function Receive-Tareas {
    foreach ($t in @($script:tareas)) {
        if (-not $t.Espera.IsCompleted) { continue }
        $script:tareas.Remove($t)
        $salida = $null; $fallo = $null
        try { $salida = @($t.PS.EndInvoke($t.Espera)) -join "`n" } catch { $fallo = $_.Exception.Message }
        $t.PS.Runspace.Dispose(); $t.PS.Dispose()
        & $t.Al $salida $t.Dato $fallo
    }
}

function Invoke-Corte($f, [bool]$cerrar) {
    $script:hechos[$f.Clave] = 'Bloqueando...'
    Start-Tarea { param($fila, $cerrar) Block-Amenaza $fila $cerrar } @($f, $cerrar) {
        param($texto, $fila, $fallo)
        if ($fallo) { $texto = "FALLO al bloquear: $fallo" }
        $script:hechos[$fila.Clave] = $texto
        Add-Historial $texto $fila
        [System.Media.SystemSounds]::Hand.Play()
    } $f
}

function Start-CambioEscudo([bool]$activar) {
    $ui.BtnEscudo.IsEnabled = $false
    $variables = @{ listaRastreo = $script:listaRastreo; listaMineros = $script:listaMineros; listaVirus = $script:listaVirus; permitidos = @($script:permitidos) }
    Start-Tarea { param($activar) $ErrorActionPreference = 'Stop'; Set-Escudo $activar } @($activar) {
        param($salida, $dato, $fallo)
        $ui.BtnEscudo.IsEnabled = $true
        Update-BotonEscudo
        if ($fallo) { [System.Windows.MessageBox]::Show("Windows o tu antivirus no dejaron cambiar el archivo hosts.`n$fallo", 'Guardian') | Out-Null }
    } $null $variables
}
