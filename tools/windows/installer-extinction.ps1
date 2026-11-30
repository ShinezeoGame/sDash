# Installe sur un PC Windows le petit service qui permet à sDash de l'éteindre,
# et prépare le réveil par le réseau (Wake-on-LAN).
#
# À lancer une fois, dans PowerShell ouvert « en tant qu'administrateur » :
#   irm https://raw.githubusercontent.com/ShinezeoGame/sDash/claude/elegant-wozniak-6w98aq/tools/windows/installer-extinction.ps1 | iex
#
# Ce que fait le script :
#   - crée C:\ProgramData\sDash : une clé secrète aléatoire (config.json) et le service (extinction.ps1) ;
#   - lance ce service à chaque démarrage de Windows (tâche planifiée, compte SYSTEM) ;
#   - ouvre son port (8765) dans le pare-feu, pour le réseau local uniquement ;
#   - autorise le ping depuis le réseau local (Home Assistant voit ainsi si le PC est allumé) ;
#   - active le réveil par le réseau sur la carte réseau et coupe le « démarrage rapide » ;
#   - affiche les trois informations à recopier dans sDash.
# Le service n'éteint le PC que sur une demande POST contenant la clé secrète.
#
# Pour tout retirer (PowerShell administrateur) :
#   Unregister-ScheduledTask -TaskName 'sDash - extinction' -Confirm:$false
#   Remove-NetFirewallRule -DisplayName 'sDash - extinction'
#   Remove-NetFirewallRule -DisplayName 'sDash - ping'
#   Remove-Item -Recurse -Force "$env:ProgramData\sDash"

$ErrorActionPreference = 'Stop'

$identity = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $identity.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Ouvrez PowerShell en tant qu'administrateur, puis relancez la commande." -ForegroundColor Red
    return
}

$dir = Join-Path $env:ProgramData 'sDash'
$taskName = 'sDash - extinction'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

# Clé secrète : conservée si le service est déjà installé, pour que l'adresse ne change pas.
$configPath = Join-Path $dir 'config.json'
if (Test-Path $configPath) {
    $config = Get-Content -Path $configPath -Raw | ConvertFrom-Json
} else {
    $bytes = New-Object byte[] 18
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $token = [Convert]::ToBase64String($bytes).Replace('+', 'a').Replace('/', 'b').Replace('=', '')
    $config = [pscustomobject]@{ port = 8765; token = $token }
    $config | ConvertTo-Json | Set-Content -Path $configPath -Encoding UTF8
}

# Le service : attend la demande de sDash sur le réseau local, puis éteint le PC.
$service = @'
# Service d'extinction pour sDash (installé par installer-extinction.ps1).
$ErrorActionPreference = 'Stop'
$config = Get-Content -Path (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://+:$($config.port)/")
$listener.Start()
while ($listener.IsListening) {
    try {
        $context = $listener.GetContext()
        $request = $context.Request
        $path = $request.Url.AbsolutePath.Trim('/')
        $ok = ($request.HttpMethod -eq 'POST') -and ($path -ceq "$($config.token)/eteindre")
        $response = $context.Response
        if ($ok) { $response.StatusCode = 200; $text = 'Extinction en cours' } else { $response.StatusCode = 404; $text = 'Introuvable' }
        $body = [Text.Encoding]::UTF8.GetBytes($text)
        $response.OutputStream.Write($body, 0, $body.Length)
        $response.Close()
        if ($ok) { & shutdown.exe /s /t 5 /c "Extinction demandée depuis sDash" }
    } catch {
        Start-Sleep -Seconds 1
    }
}
'@
Set-Content -Path (Join-Path $dir 'extinction.ps1') -Value $service -Encoding UTF8

# Pare-feu : le port n'est ouvert qu'aux appareils du réseau local.
Get-NetFirewallRule -DisplayName $taskName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName $taskName -Direction Inbound -Action Allow -Protocol TCP `
    -LocalPort $config.port -RemoteAddress LocalSubnet -Profile Any | Out-Null
# Ping (ICMP) : Windows le bloque par défaut ; Home Assistant s'en sert pour savoir si le PC est allumé.
Get-NetFirewallRule -DisplayName 'sDash - ping' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName 'sDash - ping' -Direction Inbound -Action Allow -Protocol ICMPv4 -IcmpType 8 `
    -RemoteAddress LocalSubnet -Profile Any | Out-Null

# Démarrage automatique avec Windows, sans fenêtre, relancé en cas d'erreur.
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\extinction.ps1`""
$trigger = New-ScheduledTaskTrigger -AtStartup
$runAs = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $runAs `
    -Settings $settings -Force | Out-Null
Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
Start-ScheduledTask -TaskName $taskName

# Réveil par le réseau : la carte doit accepter le « paquet magique ».
$wake = @()
foreach ($adapter in (Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' })) {
    try {
        Set-NetAdapterPowerManagement -Name $adapter.Name -WakeOnMagicPacket Enabled -ErrorAction Stop
        $wake += "activé sur « $($adapter.Name) »"
    } catch {
        $wake += "à activer à la main sur « $($adapter.Name) »"
    }
}
# Le démarrage rapide de Windows empêche souvent le réveil par le réseau : on le coupe.
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' `
    -Name 'HiberbootEnabled' -Value 0 -Type DWord

# Informations à recopier dans sDash (carte réseau principale, celle qui a une passerelle).
$net = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
    Select-Object -First 1
$ip = @($net.IPv4Address)[0].IPAddress
$mac = $net.NetAdapter.MacAddress -replace '-', ':'

Write-Host ''
Write-Host 'Installation terminée.' -ForegroundColor Green
Write-Host "Réveil par le réseau : $($wake -join ', ')."
if ("$($net.NetAdapter.PhysicalMediaType)" -like '*802.11*') {
    Write-Host 'Attention : ce PC est en Wi-Fi. Le réveil par le réseau ne marche presque toujours qu''en câble Ethernet.' -ForegroundColor Yellow
}
Write-Host ''
Write-Host 'Dans sDash : Réglages, Ordinateurs, touchez ce PC, et recopiez :'
Write-Host "  Adresse MAC        : $mac"
Write-Host "  Adresse IP         : $ip"
Write-Host "  URL d'extinction   : http://${ip}:$($config.port)/$($config.token)/eteindre"
Write-Host ''
Write-Host 'Gardez cette adresse pour vous : elle permet d''éteindre ce PC.'
