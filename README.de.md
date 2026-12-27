[English](README.md) | **Deutsch**

# MGU Installer

Ein geführter **PowerShell-Assistent für Windows**, der dich durch die
Aktivierung von Root-SSH und die Installation des **MGU Store** auf BMW-MGU-
Head-Units (iDrive 7 / 8) führt.

Er ist nur ein dünner **Orchestrator**: Er enthält **keine** BMW-Software,
-Schlüssel, -Zertifikate oder -Firmware und bündelt die genutzten Tools **nicht**.
Er lädt die beiden offiziellen Upstream-Projekte zur Laufzeit herunter und ruft
sie auf — und ergänzt Voraussetzungs-Checks, sichere Schlüssel-Handhabung, ein
dauerhaftes Schlüssel-Backup und klare Sicherheitsabfragen.

---

## ⚠️ Zuerst lesen

**Dies flasht die Head Unit eines Autos. Ein Flash kann die Codierung / CAFD-
Definitionen löschen, BMW-Digital-Key-Kopplungen entfernen und das Modul im
schlimmsten Fall beschädigen (bricken).**

- **Nur für dein eigenes Fahrzeug. Nutzung komplett auf eigenes Risiko. Keine Gewähr.**
- **Codierung vorher sichern** (BimmerCode, E-Sys oder ISTA).
- **Stabile Stromversorgung** nutzen (Supply-Mode-/Netzteil-Ladegerät dringend
  empfohlen) — die Spannung darf während Schreib-/Flash-Vorgängen nie einbrechen.
- **Nur einmal pro Head Unit flashen.** Antwortet SSH später nicht mehr, im Tool
  **Enable** (Reparatur) nutzen — **nicht** neu flashen.

> **Projektstatus:** Das Skript ist auf Syntax und Logik geprüft, aber **noch
> nicht an einem echten Fahrzeug durchgelaufen**. Behandle es als experimentell
> und prüfe, was es tut, bevor du es ausführst.

> **Nicht mit BMW verbunden.** „BMW", „iDrive" und „MGU" sind Marken ihres
> jeweiligen Inhabers und werden hier nur beschreibend verwendet, um zu sagen,
> mit welcher Hardware das Tool zusammenarbeitet. Dieses Projekt ist unabhängig
> und wird nicht von BMW AG unterstützt oder beworben.

---

## Was es tut

| Phase | Aktion |
|---|---|
| **0 – Voraussetzungen** | Prüft OpenSSH, Admin-Rechte und Verbindung |
| **1 – SSH-Root** | Lädt das offizielle `idrive7-8-ssh-root`-Tool und führt durch den Flash (der Flash selbst ist ein manueller, bestätigter Schritt im GUI des Tools) |
| *(Zwischenschritt)* | Pause, um die Codierung aus dem Backup zurückzuspielen + Head Unit neu zu starten, danach erneuter Verbindungstest |
| **2 – SSH-Test** | Read-only `id`-Prüfung (`uid=0`) |
| **3 – MGU Store** | Führt den offiziellen `mgu-store`-Installer aus (`first-install`) |

Der eigentliche Flash wird **nicht** still ausgeführt — er läuft über das
offizielle GUI-Tool, wo **du** auf **Detect VIN → Flash + Enable** klickst, und
erst nachdem du mit `BACKUP-OK` bestätigt hast, dass dein Codierungs-Backup
existiert.

## Voraussetzungen

- Windows 10/11, PowerShell 5.1 oder 7
- **OpenSSH-Client** auf dem `PATH` (`ssh -V`); falls fehlend über
  *Einstellungen → Apps → Optionale Features → „OpenSSH-Client"*
- Ein **ENET-Kabel** für die erste SSH-Einrichtung (Flash)
- **Administratorrechte** für den ENET-Flash (link-local `169.254.x.x`)
- Stabile Stromversorgung (Supply-Mode-Ladegerät empfohlen)
- Ein **Codierungs-Backup** der Head Unit, vor dem Flash erstellt

## Nutzung

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-MGU.ps1
```

SSH-Root schon aktiv — nur testen und Store installieren:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-MGU.ps1 -SkipSshRoot
```

Head-Unit-IP fest vorgeben (überspringt die Suche):

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-MGU.ps1 -HostIp 172.16.222.97
```

## Parameter

| Parameter | Bedeutung | Standard |
|---|---|---|
| `-IdentityKey <Pfad>` | Ablage-/Erwartungspfad des privaten Root-Schlüssels | `$HOME\.ssh\mgu_root_key` |
| `-HostIp <IP>` | Head-Unit-IP (ENET meist `169.254.x.x`, Hotspot `172.16.222.97`) | automatische Suche |
| `-WorkDir <Pfad>` | Download-Ordner für Tools | `<Skriptordner>\work` |
| `-KeyBackupDir <Pfad>` | Dauerhaftes Backup des Schlüssel-Bundles | `<Skriptordner>\keys\<VIN>` |
| `-SkipSshRoot` | Phase 1 überspringen (SSH-Root schon aktiv) | aus |
| `-NoRenderer` | Komponente „Renderer" weglassen | aus |
| `-NoUplink` | Komponente „Internet Uplink" weglassen | aus |
| `-AddToken` | GitHub-Token für den Updater hinterlegen | aus |

## Schlüssel-Handhabung

Nach dem Flash kopiert das Skript den erzeugten Schlüssel nach `-IdentityKey`,
setzt enge Windows-Dateirechte (nur Besitzer, über die Benutzer-SID) und sichert
das **komplette Schlüssel-Bundle** (alle Formate inkl. `id_rsa.ppk` für
PuTTY/WinSCP, `connect.txt`, `metadata.json`, `fingerprints.txt`) nach
`keys\<VIN>\`.

Später verbinden:

```powershell
ssh -i "$HOME\.ssh\mgu_root_key" root@<head-unit-ip>
```

Private Schlüssel verlassen deinen Rechner nie. **Niemals in die
Versionsverwaltung aufnehmen** (siehe `.gitignore`), und den `keys\<VIN>\`-Ordner
zusätzlich extern sichern.

## Schritt-für-Schritt-PDFs (Deutsch)

- **[MGU-Checkliste.pdf](MGU-Checkliste.pdf)** — 1-Seiten-Ablaufcheckliste zum Ausdrucken
- **[E-Sys-Backup-HU_MGU.pdf](E-Sys-Backup-HU_MGU.pdf)** — Codierung mit E-Sys sichern (Fallback vor dem Flash)

## Fehlerbehebung

| Symptom | Lösung |
|---|---|
| `ssh` nicht gefunden | OpenSSH-Client installieren, PowerShell neu starten |
| `Permission denied (publickey)` | Den vom SSH-Root-Tool erzeugten Schlüssel nutzen |
| `UNPROTECTED PRIVATE KEY FILE` | Das Skript setzt die Rechte automatisch; sonst `icacls` prüfen |
| Installer Exit-Code **2** | Codierung der Head Unit fehlt/Default → aus Backup wiederherstellen, Head Unit neu starten, erneut |
| SSH antwortet nicht mehr | Im SSH-Root-Tool **Enable** (Reparatur) — **nicht** neu flashen |

Status der Store-Installation prüfen (ändert nichts):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/robertnisipeanu/mgu-store/main/deploy/install.ps1))) status --identity "$HOME\.ssh\mgu_root_key"
```

## Credits / Upstream-Projekte

Dieser Wrapper lädt die folgenden Projekte nur herunter und ruft sie auf — die
eigentliche Arbeit stammt von ihnen. Bitte ihre Dokumentation und Warnungen lesen:

- **MGU Store** — https://github.com/robertnisipeanu/mgu-store (GPL-3.0-or-later)
- **iDrive 7/8 SSH root** — https://github.com/cauliflowermossgrape/idrive7-8-ssh-root (Unlicense)

Details zur Attribution siehe [`NOTICE`](NOTICE).

## Lizenz

Veröffentlicht unter der **MIT-Lizenz** — siehe [`LICENSE`](LICENSE). Diese Lizenz
gilt **nur für diesen Wrapper**; die heruntergeladenen Upstream-Tools behalten
ihre eigenen Lizenzen.
