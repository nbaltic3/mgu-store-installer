**English** | [Deutsch](README.de.md)

# MGU Installer

A guided **PowerShell wizard for Windows** that walks you through enabling
root SSH and installing the **MGU Store** on BMW MGU head units (iDrive 7 / 8).

It is a thin **orchestrator**: it does **not** contain any BMW software, keys,
certificates or firmware, and it does **not** bundle the tools it uses. It
downloads the two official upstream projects at runtime and runs them, adding
prerequisite checks, safe key handling, a durable key backup and clear safety
prompts around them.

---

## ⚠️ Read this first

**This flashes a car's head unit. A flash can erase the head unit's coding /
CAFD definitions, remove BMW Digital Key pairings and, in the worst case,
damage (brick) the module.**

- **For your own vehicle only. Use entirely at your own risk. No warranty.**
- **Back up your head-unit coding first** (BimmerCode, E-Sys or ISTA).
- **Use stable vehicle power** (a power-supply / "supply mode" charger is
  strongly recommended) — never let the voltage drop during a write or flash.
- **Flash only once per head unit.** If SSH later stops answering, use the
  tool's **Enable** (repair) function — do **not** re-flash.

> **Project status:** on **one real vehicle** (BMW G20, iDrive 7), root SSH was
> enabled, the coding restored and the MGU Store installed. SSH bugs found in the
> script along the way are fixed; the corrected version has **not yet been run
> end-to-end on a vehicle**. Treat it as experimental and review what it does
> before you run it.

> **Not affiliated with BMW.** "BMW", "iDrive" and "MGU" are trademarks of
> their respective owner and are used here only descriptively, to say which
> hardware this tool interoperates with. This project is independent and is not
> endorsed by or associated with BMW AG.

---

## What it does

| Phase | Action |
|---|---|
| **0 – Prerequisites** | Checks OpenSSH, admin rights and connectivity |
| **1 – SSH root** | Downloads the official `idrive7-8-ssh-root` tool and guides you through the flash (the flash itself is a manual, confirmed step in that tool's GUI) |
| *(interlude)* | Pause to restore the head-unit coding from your backup + restart the head unit, then re-checks the connection |
| **2 – SSH test** | Read-only `id` check (`uid=0`) |
| **3 – MGU Store** | Runs the official `mgu-store` installer (`first-install`) |

The actual flash is **not** performed silently — it runs through the official
GUI tool where **you** click **Detect VIN → Flash + Enable**, and only after
you confirm (by typing `BACKUP-OK`) that your coding backup exists.

## Requirements

- Windows 10/11, PowerShell 5.1 or 7
- **OpenSSH client** on `PATH` (`ssh -V`); add it via *Settings → Apps →
  Optional features → "OpenSSH Client"* if missing
- An **ENET cable** for the first SSH setup (flash)
- **Administrator rights** for the ENET flash (link-local `169.254.x.x`)
- Stable vehicle power (supply-mode charger recommended)
- A head-unit **coding backup** made before the flash

## Usage

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-MGU.ps1
```

SSH root already active — only test and install the Store:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-MGU.ps1 -SkipSshRoot
```

Pin the head-unit IP (skip auto-detection):

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-MGU.ps1 -HostIp 172.16.222.97
```

## Parameters

| Parameter | Meaning | Default |
|---|---|---|
| `-IdentityKey <path>` | Where the private root SSH key is stored/expected | `$HOME\.ssh\mgu_root_key` |
| `-HostIp <ip>` | Head-unit IP (ENET usually `169.254.x.x`, hotspot `172.16.222.97`) | auto-detect |
| `-WorkDir <path>` | Download folder for tools | `<script folder>\work` |
| `-KeyBackupDir <path>` | Durable backup of the full key bundle | `<script folder>\keys\<VIN>` |
| `-SkipSshRoot` | Skip phase 1 (SSH root already active) | off |
| `-NoRenderer` | Leave out the "Renderer" component | off |
| `-NoUplink` | Leave out the "Internet Uplink" component | off |
| `-AddToken` | Store a GitHub token for the updater afterwards | off |

## Key handling

After the flash the script copies the generated key to `-IdentityKey`, sets
strict Windows file permissions (owner-only, via the user's SID) and saves the
**complete key bundle** (all formats incl. `id_rsa.ppk` for PuTTY/WinSCP,
`connect.txt`, `metadata.json`, `fingerprints.txt`) to `keys\<VIN>\`.

Connect later with:

```powershell
ssh -i "$HOME\.ssh\mgu_root_key" root@<head-unit-ip>
```

Private keys never leave your machine. **Keep them out of version control**
(see `.gitignore`) and back up the `keys\<VIN>\` folder separately.

## Restoring the coding with E-Sys after the flash

The flash can wipe the HU_MGU CAFD; E-Sys then shows
`CAFD_FFFFFFFF_255_255_255`. In this state "FDL codieren" (FDL code) may be
greyed out and "Codieren" (Code) may fail with `[C012]`. "CAF zu SWE ermitteln"
(Detect CAF for SWE) can fail with `[1283]` if the car's software is newer than
the PSdZData in E-Sys.

You need the **SVT** (`.xml`) and the HU_MGU **NCD file** saved **before** the
flash. The backup files must come from the same car.

> **Do not press "Codierdaten lesen" (Read coding data) before restoring.** It
> can overwrite the good NCD in `C:\Data\CAF`. Keep a copy outside that folder.

1. Make sure the vehicle power is stable and connect E-Sys to the car.
2. **Read the FA**, then right-click it → **FA aktivieren** (Activate FA).
3. **Calculate SVT_Soll** (SVT target). This can take over 20 minutes.
4. Under **SVT_Ist** (SVT actual) choose **Laden** (Load) and open the **SVT from
   your backup**. HU_MGU then shows its original CAFD number again.
5. Check that the backup NCD is in `C:\Data\CAF` and that the number and version
   in its file name match the CAFD shown.
6. Select the **HU_MGU** CAFD node → **Codieren** (Code), not "FDL codieren".
7. The report should show **0 errors**. If the head unit does not restart by
   itself, restart it manually, then continue in the script.

This worked on a BMW G20 with iDrive 7 and E-Sys 3.30.1. Other cars and versions
may behave differently.

SVT, FA and NCD files can contain your VIN: do not publish them.

## Step-by-step PDFs (German)

Printable one-page guides are included (currently German only):

- **[MGU-Checkliste.pdf](MGU-Checkliste.pdf)** — workflow checklist for working at the car
- **[E-Sys-Backup-HU_MGU.pdf](E-Sys-Backup-HU_MGU.pdf)** — back up the coding with E-Sys (fallback before the flash). It covers restoring only briefly; see the [E-Sys steps above](#restoring-the-coding-with-e-sys-after-the-flash) for details.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `ssh` not found | Install the OpenSSH client, restart PowerShell |
| `Permission denied (publickey)` | Use the key generated by the SSH-root tool |
| `UNPROTECTED PRIVATE KEY FILE` | The script tightens permissions automatically; otherwise check `icacls` |
| Installer exit code **2** | Head-unit coding missing/default → restore it from backup ([E-Sys steps](#restoring-the-coding-with-e-sys-after-the-flash)), restart the head unit, run again |
| SSH stopped answering | Use **Enable** (repair) in the SSH-root tool — do **not** re-flash |

Check Store status (changes nothing):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/robertnisipeanu/mgu-store/main/deploy/install.ps1))) status --identity "$HOME\.ssh\mgu_root_key"
```

## Credits / upstream projects

This wrapper only downloads and invokes these projects — all the real work is
theirs. Please read their documentation and warnings:

- **MGU Store** — https://github.com/robertnisipeanu/mgu-store (GPL-3.0-or-later)
- **iDrive 7/8 SSH root** — https://github.com/cauliflowermossgrape/idrive7-8-ssh-root (Unlicense)

See [`NOTICE`](NOTICE) for attribution details.

## License

Released under the **MIT License** — see [`LICENSE`](LICENSE). This license
covers **only this wrapper script**; the downloaded upstream tools keep their
own licenses.

> Prefer a different license? Replace `LICENSE` (e.g. with GPL-3.0 or Apache-2.0)
> and update this section.
