<#
.SYNOPSIS
    Gefuehrter Installer fuer BMW MGU Store inkl. SSH-Root-Aktivierung (iDrive 7 / 8).

.DESCRIPTION
    Dieser Assistent automatisiert alle UNGEFAEHRLICHEN Schritte der Anleitung
    "BMW MGU Store":

      Phase 0  Voraussetzungen pruefen (OpenSSH, Admin, Internet)
      Phase 1  SSH-Root vorbereiten  -> laedt das offizielle Tool
               cauliflowermossgrape/idrive7-8-ssh-root und fuehrt durch den Flash
      Phase 2  SSH-Verbindung testen (root@HeadUnit)
      Phase 3  MGU Store installieren -> offizieller robertnisipeanu/mgu-store Installer

    WICHTIG - was dieser Installer bewusst NICHT vollautomatisch tut:
    Der eigentliche Flash-Vorgang (SSH-Root) wird NICHT still im Hintergrund
    ausgefuehrt. Ein Flash loescht die Codierung / CAFD-Definitionen der Head Unit,
    entfernt BMW-Digital-Key-Kopplungen und kann das Modul im schlimmsten Fall
    unbrauchbar machen. Deshalb:
      * Der Flash laeuft ueber das offizielle Tool (GUI = One-Click, VIN-Erkennung).
      * Vorher ist eine ausdrueckliche Bestaetigung des Codierungs-Backups Pflicht.
      * Wenn SSH bereits funktioniert, wird NICHT erneut geflasht.

    Nur fuer das EIGENE Fahrzeug. Nutzung auf eigenes Risiko.

.PARAMETER IdentityKey
    Pfad, unter dem der private Root-SSH-Schluessel abgelegt / erwartet wird.
    Standard: $HOME\.ssh\mgu_root_key

.PARAMETER HostIp
    IP-Adresse der Head Unit (ueberspringt die automatische Suche).
    Bei ENET meist eine 169.254.x.x-Adresse, beim Fahrzeug-Hotspot 172.16.222.97.

.PARAMETER WorkDir
    Arbeitsordner fuer heruntergeladene Tools. Standard: <Skriptordner>\work

.PARAMETER KeyBackupDir
    Dauerhafter Ablageort fuer das komplette Schluessel-Bundle (alle Formate,
    connect.txt, metadata.json), getrennt vom Arbeitsordner.
    Standard: <Skriptordner>\keys\<VIN>

.PARAMETER SkipSshRoot
    Phase 1 (SSH-Root) ueberspringen - nutzen, wenn SSH-Root bereits aktiv ist.

.PARAMETER NoRenderer
    Komponente "Renderer" bei der Store-Installation weglassen.

.PARAMETER NoUplink
    Komponente "Internet Uplink" bei der Store-Installation weglassen.

.PARAMETER AddToken
    Nach der Installation einen GitHub-Token fuer den Updater hinterlegen
    (interaktive, verdeckte Eingabe durch das offizielle Tool).

.EXAMPLE
    .\Install-MGU.ps1
    Kompletter gefuehrter Ablauf mit Standardpfad fuer den Schluessel.

.EXAMPLE
    .\Install-MGU.ps1 -SkipSshRoot -IdentityKey "$HOME\.ssh\mgu_root_key"
    SSH-Root ist schon aktiv -> nur Verbindung testen und Store installieren.

.NOTES
    Projekte:
      MGU Store : https://github.com/robertnisipeanu/mgu-store   (GPL-3.0)
      SSH Root  : https://github.com/cauliflowermossgrape/idrive7-8-ssh-root (Unlicense)
#>

[CmdletBinding()]
param(
    [string]$IdentityKey = (Join-Path $HOME ".ssh\mgu_root_key"),
    [string]$HostIp,
    [string]$WorkDir,
    [string]$KeyBackupDir,
    [switch]$SkipSshRoot,
    [switch]$NoRenderer,
    [switch]$NoUplink,
    [switch]$AddToken
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = `
    [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# ---------------------------------------------------------------------------
# Konstanten
# ---------------------------------------------------------------------------
$SshRootRepo    = 'cauliflowermossgrape/idrive7-8-ssh-root'
$SshRootApi     = "https://api.github.com/repos/$SshRootRepo/releases/latest"
$StoreInstallPs = 'https://raw.githubusercontent.com/robertnisipeanu/mgu-store/main/deploy/install.ps1'
$HotspotIp      = '172.16.222.97'

if (-not $WorkDir)      { $WorkDir = Join-Path $PSScriptRoot 'work' }
if (-not $KeyBackupDir) { $KeyBackupDir = Join-Path $PSScriptRoot 'keys' }

# ---------------------------------------------------------------------------
# Ausgabe-Helfer
# ---------------------------------------------------------------------------
function Write-Section($t) {
    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor DarkCyan
    Write-Host "  $t" -ForegroundColor Cyan
    Write-Host ('=' * 70) -ForegroundColor DarkCyan
}
function Write-Step($t) { Write-Host "  -> $t" -ForegroundColor White }
function Write-Ok($t)   { Write-Host "  [OK]   $t" -ForegroundColor Green }
function Write-Warn2($t){ Write-Host "  [WARN] $t" -ForegroundColor Yellow }
function Write-Err2($t) { Write-Host "  [FEHL] $t" -ForegroundColor Red }
function Read-YesNo($prompt) {
    $a = Read-Host "$prompt [j/N]"
    return ($a -match '^(j|ja|y|yes)$')
}

# ---------------------------------------------------------------------------
# Voraussetzungen
# ---------------------------------------------------------------------------
function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-OpenSsh {
    if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
        Write-Err2 'OpenSSH-Client (ssh) nicht gefunden.'
        Write-Host '         Installieren: Einstellungen > Apps > Optionale Features >' -ForegroundColor Gray
        Write-Host '         "OpenSSH-Client" hinzufuegen. Danach PowerShell neu starten.' -ForegroundColor Gray
        return $false
    }
    # Hinweis: ssh -V schreibt die Version nach stderr. Unter $ErrorActionPreference='Stop'
    # wuerde (& ssh -V) 2>&1 das faelschlich als Fehler werfen -> cmd /c umgeht das sauber.
    $v = (cmd /c "ssh -V 2>&1")
    Write-Ok "OpenSSH gefunden: $v"
    return $true
}

# ---------------------------------------------------------------------------
# SSH-Schluessel: Windows-OpenSSH verlangt enge Dateirechte
# ---------------------------------------------------------------------------
function Set-KeyPermissions($path) {
    try {
        # Ueber die Benutzer-SID statt DOMAIN\Name -> klappt auch bei
        # Microsoft-/AzureAD-Konten, wo die Namensaufloesung scheitern kann.
        # :F (Vollzugriff nur fuer den Besitzer) - OpenSSH verlangt lediglich,
        # dass KEIN anderer Nutzer Zugriff hat; der Besitzer darf schreiben/loeschen,
        # damit ein erneuter Lauf die Datei ersetzen kann.
        $me  = [Security.Principal.WindowsIdentity]::GetCurrent()
        $sid = $me.User.Value
        & icacls $path /inheritance:r             | Out-Null
        & icacls $path /grant:r "*${sid}:F"       | Out-Null
        Write-Ok "Dateirechte des Schluessels auf '$($me.Name)' beschraenkt."
    } catch {
        Write-Warn2 "Konnte Dateirechte nicht setzen: $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------------------------
# Komplettes Schluessel-Bundle dauerhaft sichern (alle Formate + connect.txt)
# ---------------------------------------------------------------------------
function Backup-KeyBundle($sourceDir, $vin) {
    if (-not $sourceDir -or -not (Test-Path $sourceDir)) { return $null }
    if (-not $vin) { $vin = 'VIN-unbekannt' }
    $dest = Join-Path $KeyBackupDir $vin
    if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
    Copy-Item -Path (Join-Path $sourceDir '*') -Destination $dest -Recurse -Force
    # Gesamten Backup-Ordner nur fuer den aktuellen Benutzer lesbar machen
    try {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        & icacls $dest /inheritance:r /grant:r "*${sid}:(OI)(CI)F" /T | Out-Null
    } catch {
        Write-Warn2 "Konnte Dateirechte des Backups nicht setzen: $($_.Exception.Message)"
    }
    return $dest
}

# ---------------------------------------------------------------------------
# SSH-Root-Tool herunterladen (offizielles Release)
# ---------------------------------------------------------------------------
function Get-SshRootTool {
    Write-Step 'Suche neuestes Release von idrive7-8-ssh-root ...'
    $headers = @{ 'User-Agent' = 'mgu-installer' }
    $rel = Invoke-RestMethod -Uri $SshRootApi -Headers $headers -UseBasicParsing

    $asset = $rel.assets | Where-Object { $_.name -match '(?i)windows.*\.zip$' } | Select-Object -First 1
    if (-not $asset) {
        $asset = $rel.assets | Where-Object { $_.name -match '(?i)\.zip$' } | Select-Object -First 1
    }
    if (-not $asset) { throw "Kein passendes Windows-ZIP im Release '$($rel.tag_name)' gefunden." }

    $toolRoot = Join-Path $WorkDir 'ssh-root'
    if (-not (Test-Path $toolRoot)) { New-Item -ItemType Directory -Path $toolRoot | Out-Null }
    $zip = Join-Path $toolRoot $asset.name

    Write-Step "Lade $($asset.name) ($([math]::Round($asset.size/1MB,1)) MB, Release $($rel.tag_name)) ..."
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -Headers $headers -UseBasicParsing

    $extract = Join-Path $toolRoot 'app'
    if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
    Expand-Archive -Path $zip -DestinationPath $extract -Force

    $exe = Get-ChildItem -Path $extract -Recurse -Filter 'MGU-SSH.exe' | Select-Object -First 1
    if (-not $exe) {
        $exe = Get-ChildItem -Path $extract -Recurse -Filter '*.exe' | Select-Object -First 1
    }
    if (-not $exe) { throw "Keine ausfuehrbare Datei im Archiv gefunden ($extract)." }

    Write-Ok "SSH-Root-Tool entpackt: $($exe.FullName)"
    return $exe.FullName
}

# ---------------------------------------------------------------------------
# Erzeugten Schluessel + Head-Unit-IP aus data\enrollments ermitteln
# ---------------------------------------------------------------------------
function Find-EnrollmentResult($toolExePath) {
    $base = Join-Path (Split-Path $toolExePath -Parent) 'data\enrollments'
    if (-not (Test-Path $base)) { return $null }

    $key = Get-ChildItem -Path $base -Recurse -Filter 'id_rsa' -ErrorAction SilentlyContinue |
           Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $key) { return $null }

    $ip = $null
    $meta = Join-Path $key.DirectoryName 'metadata.json'
    if (Test-Path $meta) {
        try {
            $j = Get-Content $meta -Raw | ConvertFrom-Json
            if ($j.mgu_ip) { $ip = $j.mgu_ip }
        } catch { }
    }
    if (-not $ip) {
        $connect = Join-Path $key.DirectoryName 'connect.txt'
        if (Test-Path $connect) {
            $m = Select-String -Path $connect -Pattern '(\d{1,3}\.){3}\d{1,3}' |
                 Select-Object -First 1
            if ($m) { $ip = $m.Matches[0].Value }
        }
    }
    return [pscustomobject]@{
        KeyPath   = $key.FullName
        SourceDir = $key.DirectoryName
        Vin       = (Split-Path $key.DirectoryName -Leaf)
        Ip        = $ip
    }
}

# ---------------------------------------------------------------------------
# SSH-Verbindung zur Head Unit testen (read-only, aendert nichts)
# ---------------------------------------------------------------------------
function Test-MguSsh($key, $ip) {
    if (-not (Test-Path $key)) { return $false }
    if (-not $ip) { return $false }
    Write-Step "Teste SSH: root@$ip ..."
    # ssh schreibt Hinweise (z.B. 'Warning: Permanently added ...') nach stderr;
    # unter $ErrorActionPreference='Stop' wuerde 2>&1 das als Fehler werfen -> hier lokal entschaerfen.
    $ErrorActionPreference = 'Continue'
    $out = & ssh -i $key `
                 -o StrictHostKeyChecking=no `
                 -o UserKnownHostsFile=NUL `
                 -o ConnectTimeout=10 `
                 -o BatchMode=yes `
                 "root@$ip" "id" 2>&1
    if ($LASTEXITCODE -eq 0 -and ($out -match 'uid=0')) {
        Write-Ok "Root-SSH funktioniert: $out"
        return $true
    }
    Write-Warn2 "SSH-Test fehlgeschlagen: $out"
    return $false
}

# ===========================================================================
# START
# ===========================================================================
Write-Host ''
Write-Host '  BMW MGU Store - gefuehrter Installer' -ForegroundColor Magenta
Write-Host '  iDrive 7 / iDrive 8  (MGU)' -ForegroundColor Magenta
Write-Host ''
Write-Host '  Nur fuer DEIN eigenes Fahrzeug. Alles auf eigenes Risiko.' -ForegroundColor Yellow
Write-Host "  Arbeitsordner : $WorkDir" -ForegroundColor Gray
Write-Host "  SSH-Schluessel: $IdentityKey" -ForegroundColor Gray
Write-Host "  Key-Backup    : $KeyBackupDir\<VIN>" -ForegroundColor Gray

if (-not (Test-Path $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir | Out-Null }

# --- Phase 0 : Voraussetzungen --------------------------------------------
Write-Section 'Phase 0 - Voraussetzungen'

if (-not (Assert-OpenSsh)) {
    Write-Err2 'Abbruch: OpenSSH-Client fehlt.'
    exit 1
}

if (Test-Admin) {
    Write-Ok 'PowerShell laeuft als Administrator (fuer ENET link-local noetig).'
} else {
    Write-Warn2 'PowerShell laeuft NICHT als Administrator.'
    Write-Host  '         Fuer den Flash ueber ENET (169.254.x.x) sollte das SSH-Root-Tool' -ForegroundColor Gray
    Write-Host  '         als Administrator laufen. Fuer die reine Store-Installation ueber' -ForegroundColor Gray
    Write-Host  '         einen bereits aktiven SSH-Zugang ist das nicht zwingend.' -ForegroundColor Gray
}

$keyExists = Test-Path $IdentityKey
if ($keyExists) { Write-Ok "Vorhandener Schluessel gefunden: $IdentityKey" }
else            { Write-Step "Noch kein Schluessel unter: $IdentityKey" }

# Head-Unit-IP bestimmen (fuer den SSH-Vorabtest)
$mguIp = $HostIp

# --- Phase 1 : SSH-Root ----------------------------------------------------
$sshRootDone = $false
$didFlash    = $false   # true nur, wenn in diesem Lauf wirklich geflasht wurde

if ($SkipSshRoot) {
    Write-Section 'Phase 1 - SSH-Root (uebersprungen)'
    Write-Ok 'SSH-Root wird laut Parameter als bereits aktiv angenommen.'
    $sshRootDone = $true
}
else {
    # Zuerst pruefen, ob SSH schon laeuft -> dann NICHT flashen.
    $alreadyWorks = $false
    if ($keyExists -and $mguIp) {
        $alreadyWorks = Test-MguSsh $IdentityKey $mguIp
    }

    if ($alreadyWorks) {
        Write-Section 'Phase 1 - SSH-Root (bereits aktiv)'
        Write-Ok 'SSH-Root funktioniert bereits. Es wird NICHT erneut geflasht.'
        $sshRootDone = $true
    }
    else {
        Write-Section 'Phase 1 - SSH-Root aktivieren'
        Write-Host ''
        Write-Host '  !!! ACHTUNG - FLASH-RISIKO !!!' -ForegroundColor Red
        Write-Host '  Der Flash loescht die Codierung / CAFD-Definitionen der Head Unit,' -ForegroundColor Yellow
        Write-Host '  entfernt BMW-Digital-Key-Kopplungen und kann das Modul im schlimmsten' -ForegroundColor Yellow
        Write-Host '  Fall unbrauchbar machen.' -ForegroundColor Yellow
        Write-Host ''
        Write-Host '  PFLICHT vor dem Flash:' -ForegroundColor Yellow
        Write-Host '   1. HU_MGU-Codierung sichern (BimmerCode / E-Sys / ISTA).' -ForegroundColor Gray
        Write-Host '   2. ENET-Kabel verbunden, Zuendung an / Fahrzeug wach.' -ForegroundColor Gray
        Write-Host '   3. Stabile Stromversorgung (Batterie-Stuetzladegeraet empfohlen).' -ForegroundColor Gray
        Write-Host '   4. Flash NUR EINMAL pro Head Unit. Bei spaeteren Problemen reparieren,' -ForegroundColor Gray
        Write-Host '      nicht neu flashen (im Tool: "Enable" statt "Flash + Enable").' -ForegroundColor Gray
        Write-Host ''

        $conf = Read-Host '  Zum Fortfahren bitte exakt  BACKUP-OK  eingeben (sonst Abbruch)'
        if ($conf -ne 'BACKUP-OK') {
            Write-Warn2 'Keine Bestaetigung -> SSH-Root wird uebersprungen.'
            Write-Host  '         Starte spaeter erneut, sobald das Codierungs-Backup vorliegt.' -ForegroundColor Gray
        }
        else {
            try {
                $toolExe = Get-SshRootTool
                Write-Host ''
                Write-Step 'Starte das offizielle SSH-Root-Tool (GUI).'
                Write-Host  '         Im Fenster:' -ForegroundColor Gray
                Write-Host  '           1. "Detect VIN"  (liest die VIN ueber ENET aus)' -ForegroundColor Gray
                Write-Host  '           2. "Flash + Enable"  (einmalig, der One-Click-Weg)' -ForegroundColor Gray
                Write-Host  '           3. Warten bis der Log "SSH OK as root" o.ae. zeigt.' -ForegroundColor Gray
                Write-Host  '         Der Schluessel wird dabei unter data\enrollments\<VIN>\ abgelegt.' -ForegroundColor Gray

                if (Test-Admin) {
                    Start-Process -FilePath $toolExe -WorkingDirectory (Split-Path $toolExe -Parent)
                } else {
                    Write-Warn2 'Starte Tool mit Adminrechten (UAC-Abfrage bestaetigen) ...'
                    Start-Process -FilePath $toolExe -WorkingDirectory (Split-Path $toolExe -Parent) -Verb RunAs
                }

                Write-Host ''
                Read-Host '  >>> Wenn der Flash im Tool ABGESCHLOSSEN ist, hier ENTER druecken'

                $res = Find-EnrollmentResult $toolExe
                if ($res -and (Test-Path $res.KeyPath)) {
                    Write-Ok "Erzeugter Schluessel gefunden: $($res.KeyPath)"
                    if ($res.Ip) { Write-Ok "Head-Unit-IP laut Tool: $($res.Ip)" ; $mguIp = $res.Ip }

                    $keyDir = Split-Path $IdentityKey -Parent
                    if (-not (Test-Path $keyDir)) { New-Item -ItemType Directory -Path $keyDir | Out-Null }
                    Copy-Item -Path $res.KeyPath -Destination $IdentityKey -Force
                    Set-KeyPermissions $IdentityKey
                    Write-Ok "Aktiver Schluessel kopiert nach: $IdentityKey"

                    # Komplettes Bundle dauerhaft sichern (fuer spaetere Nutzung)
                    $bundle = Backup-KeyBundle $res.SourceDir $res.Vin
                    if ($bundle) {
                        Write-Ok 'Schluessel-Backup (alle Formate) dauerhaft gesichert in:'
                        Write-Host "         $bundle" -ForegroundColor Green
                        Write-Host '         Enthaelt u.a.: id_rsa (OpenSSH), id_rsa.ppk (PuTTY/WinSCP),' -ForegroundColor Gray
                        Write-Host '         connect.txt (IP + ssh-Befehl), metadata.json, fingerprints.txt.' -ForegroundColor Gray
                        Write-Host '         >> Diesen Ordner zusaetzlich extern sichern (USB-Stick / Passwort-Tresor).' -ForegroundColor Yellow
                    }

                    $keyExists = $true
                    $sshRootDone = $true
                    $didFlash = $true
                }
                else {
                    Write-Warn2 'Kein erzeugter Schluessel gefunden.'
                    Write-Host  '         Pruefe im Tool-Log, ob der Flash erfolgreich war, und' -ForegroundColor Gray
                    Write-Host  '         kopiere data\enrollments\<VIN>\id_rsa ggf. von Hand nach' -ForegroundColor Gray
                    Write-Host  "         $IdentityKey" -ForegroundColor Gray
                }
            }
            catch {
                Write-Err2 "SSH-Root-Phase fehlgeschlagen: $($_.Exception.Message)"
            }
        }
    }
}

# --- Phase 2 : SSH-Verbindung testen --------------------------------------
Write-Section 'Phase 2 - SSH-Verbindung testen'

if (-not $mguIp) {
    Write-Step 'Keine Head-Unit-IP bekannt.'
    $ans = Read-Host "  IP der Head Unit eingeben (ENTER = Fahrzeug-Hotspot $HotspotIp)"
    if ([string]::IsNullOrWhiteSpace($ans)) { $mguIp = $HotspotIp } else { $mguIp = $ans.Trim() }
}

$sshOk = $false
if ((Test-Path $IdentityKey) -and $mguIp) {
    $sshOk = Test-MguSsh $IdentityKey $mguIp
} else {
    Write-Warn2 'SSH-Test nicht moeglich (Schluessel oder IP fehlt).'
}

if (-not $sshOk) {
    Write-Warn2 'Root-SSH konnte nicht bestaetigt werden.'
    if (-not (Read-YesNo '  Trotzdem mit der Store-Installation fortfahren?')) {
        Write-Err2 'Abbruch vor der Store-Installation.'
        Write-Host '  Tipps: ENET/WLAN pruefen, IP pruefen, Schluesselpfad pruefen,' -ForegroundColor Gray
        Write-Host '         Permission denied -> richtigen (vom Tool erzeugten) Schluessel verwenden.' -ForegroundColor Gray
        exit 1
    }
}

# --- Zwischenschritt : Codierung wieder einspielen (nur nach einem Flash) ---
if ($didFlash) {
    Write-Section 'Zwischenschritt - Codierung der Head Unit'
    Write-Host '  Der Flash kann die HU_MGU-Codierung / CAFD geloescht haben.' -ForegroundColor Yellow
    Write-Host '  Ist die Codierung weg/Default UND es laeuft kein App-Manager,' -ForegroundColor Yellow
    Write-Host '  bricht der Store-Installer mit Exit 2 ab.' -ForegroundColor Yellow
    Write-Host ''
    Write-Host '  JETZT - falls noch nicht geschehen:' -ForegroundColor White
    Write-Host '   1. HU_MGU-Codierung aus deinem Backup wieder einspielen' -ForegroundColor Gray
    Write-Host '      (E-Sys: siehe unten  /  BimmerCode: Restore).' -ForegroundColor Gray
    Write-Host '      E-Sys, wenn die CAFD geloescht ist (CAFD_FFFFFFFF...):' -ForegroundColor Gray
    Write-Host '       a) FA lesen -> "FA aktivieren" -> SVT_Soll berechnen.' -ForegroundColor Gray
    Write-Host '       b) In SVT_Ist die SVT aus dem BACKUP laden.' -ForegroundColor Gray
    Write-Host '       c) Backup-NCD muss in C:\Data\CAF liegen.' -ForegroundColor Gray
    Write-Host '       d) CAFD der HU_MGU waehlen -> "Codieren" (NICHT "FDL codieren").' -ForegroundColor Gray
    Write-Host '      Vorher NICHT "Codierdaten lesen" - das kann die Backup-NCD in' -ForegroundColor Yellow
    Write-Host '      C:\Data\CAF ueberschreiben. Details: README.' -ForegroundColor Yellow
    Write-Host '   2. Head Unit danach NEU STARTEN (App-Manager muss laufen).' -ForegroundColor Gray
    Write-Host '   (Ist die Codierung noch intakt, einfach weiter.)' -ForegroundColor Gray
    Write-Host ''
    Read-Host '  >>> Erledigt (oder nicht noetig)? Dann ENTER zum Fortfahren' | Out-Null

    # Nach einem Neustart kann sich die ENET-IP geaendert und die SSH-Sitzung
    # geschlossen haben -> Verbindung erneut pruefen.
    Write-Step 'Pruefe die Verbindung nach dem moeglichen Neustart erneut ...'
    $recheck = $false
    if ((Test-Path $IdentityKey) -and $mguIp) {
        $recheck = Test-MguSsh $IdentityKey $mguIp
    }
    if (-not $recheck) {
        Write-Warn2 "Head Unit unter '$mguIp' nicht bestaetigt (nach Neustart oft neue IP)."
        $ans = Read-Host '  Neue IP eingeben (ENTER = Installer die Head Unit selbst suchen lassen)'
        if ([string]::IsNullOrWhiteSpace($ans)) {
            $mguIp = $null
            Write-Step 'Keine IP gesetzt - der Store-Installer sucht die Head Unit selbst.'
        } else {
            $mguIp = $ans.Trim()
            [void](Test-MguSsh $IdentityKey $mguIp)
        }
    }
}

# --- Phase 3 : MGU Store installieren -------------------------------------
Write-Section 'Phase 3 - MGU Store installieren'

$storeArgs = @('first-install', '--identity', $IdentityKey)
if ($mguIp)      { $storeArgs += @('--host', $mguIp) }
if ($NoRenderer) { $storeArgs += '--no-renderer' }
if ($NoUplink)   { $storeArgs += '--no-uplink' }
if ($AddToken)   { $storeArgs += '--token' }

Write-Step ("Offizieller Befehl: install.ps1 " + ($storeArgs -join ' '))
Write-Host  '         (Der offizielle Installer prueft mgu-install.exe per SHA256.)' -ForegroundColor Gray
Write-Host ''

if (-not (Read-YesNo '  MGU Store jetzt installieren?')) {
    Write-Warn2 'Store-Installation abgebrochen.'
    exit 0
}

try {
    $installer = Invoke-RestMethod -Uri $StoreInstallPs -UseBasicParsing
    $sb = [scriptblock]::Create($installer)
    $global:LASTEXITCODE = 0   # sauberer Startwert, damit wir wirklich den Installer-Code lesen
    & $sb @storeArgs
    $code = $LASTEXITCODE

    Write-Host ''
    if ($code -eq 0) {
        Write-Ok 'MGU Store wurde installiert.'
        Write-Host '  Falls gefragt: Head Unit neu starten (y). Danach sollte das' -ForegroundColor Gray
        Write-Host '  MGU-Store-Symbol im Anwendungsmenue erscheinen.' -ForegroundColor Gray
    }
    elseif ($code -eq 2) {
        Write-Err2 'Installer abgelehnt (Exit 2) - meist fehlende/Default-Codierung der Head Unit.'
        Write-Host '  Codierung aus Backup wiederherstellen (BimmerCode/E-Sys/ISTA), Head Unit' -ForegroundColor Gray
        Write-Host '  neu starten und erneut ausfuehren.' -ForegroundColor Gray
    }
    else {
        Write-Err2 "Installer endete mit Exit-Code $code."
        Write-Host '  Logs pruefen; Status abfragen mit:' -ForegroundColor Gray
        Write-Host "    & ([scriptblock]::Create((irm $StoreInstallPs))) status --identity `"$IdentityKey`"" -ForegroundColor Gray
    }
}
catch {
    Write-Err2 "Store-Installation fehlgeschlagen: $($_.Exception.Message)"
    exit 1
}

Write-Section 'Fertig'
Write-Host '  Naechste Schritte im Fahrzeug:' -ForegroundColor White
Write-Host '   - Head Unit neu starten (falls noch nicht geschehen).' -ForegroundColor Gray
Write-Host '   - MGU Store im Anwendungsmenue oeffnen.' -ForegroundColor Gray
Write-Host '   - Bei Problemen die Codierung aus dem Backup wiederherstellen.' -ForegroundColor Gray
Write-Host ''
Write-Host '  Deine SSH-Schluessel:' -ForegroundColor White
Write-Host "   - Aktiv (OpenSSH): $IdentityKey" -ForegroundColor Gray
Write-Host "   - Backup (alle Formate): $KeyBackupDir\<VIN>\" -ForegroundColor Gray
Write-Host '   - Spaetere Verbindung z.B.:' -ForegroundColor Gray
Write-Host "       ssh -i `"$IdentityKey`" root@<HeadUnit-IP>" -ForegroundColor Gray
Write-Host '   >> Backup-Ordner zusaetzlich extern sichern (USB / Passwort-Tresor).' -ForegroundColor Yellow
Write-Host ''
