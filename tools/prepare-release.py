# SPDX-FileCopyrightText: 2026 Justin Lin and contributors
# SPDX-License-Identifier: GPL-3.0-or-later

"""Verify and name CI release assets without changing the image bytes."""
import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import re

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('artifacts', type=Path)
parser.add_argument('--version', required=True)
args = parser.parse_args()
env = {key: os.environ[key] for key in (
    'GITHUB_REPOSITORY', 'GITHUB_SHA', 'GITHUB_RUN_ID',
    'GITHUB_RUN_NUMBER', 'GITHUB_RUN_ATTEMPT')}
if not re.fullmatch(r'[0-9A-Za-z._-]+', args.version):
    raise SystemExit('Invalid version')
if not re.fullmatch(r'[0-9a-f]{40}', env['GITHUB_SHA']):
    raise SystemExit('Expected full source commit SHA')
for key in ('GITHUB_RUN_ID', 'GITHUB_RUN_NUMBER', 'GITHUB_RUN_ATTEMPT'):
    if not env[key].isdigit():
        raise SystemExit(f'Invalid {key}')

root = args.artifacts
image = root / 'recovery.img'
report_path = root / 'recovery.json'
report = json.loads(report_path.read_text(encoding='utf-8'))
digest = hashlib.sha256(image.read_bytes()).hexdigest()
if image.stat().st_size != 104857600 or digest != report['sha256']:
    raise SystemExit('Image size or SHA-256 does not match the verified build')
if not report.get('policy_cil_equivalent'):
    raise SystemExit('Policy verification did not pass')

build = f"{env['GITHUB_RUN_NUMBER']}.{env['GITHUB_RUN_ATTEMPT']}"
date = datetime.now(timezone(timedelta(hours=8))).strftime('%Y%m%d')
name = f'twrp-{args.version}-pdx256-{date}'
tag = name
targets = [root / f'{name}{suffix}' for suffix in ('.img', '.img.sha256', '.json')]
if any(path.exists() for path in targets):
    raise SystemExit('Release assets already exist; refusing to overwrite')
image.rename(targets[0])
report_path.rename(targets[2])
targets[1].write_text(f'{digest}  {name}.img\n', encoding='utf-8')
(root / 'recovery.img.sha256').unlink(missing_ok=True)
run_url = f"https://github.com/{env['GITHUB_REPOSITORY']}/actions/runs/{env['GITHUB_RUN_ID']}"
(root / 'release-notes.md').write_text(
    f'TWRP {args.version} for Xperia 1 VII (pdx256 / XQ-FS72).\n\n'
    'Firmware base: 71.2.A.2.35. yoannjap build: single backup sent straight to kDrive when no microSD card is in the phone (index and block sums read from kDrive, only the new packs and the partition images whose block sums changed are sent, prepared a few at a time in a hidden folder of the internal memory that is removed at the end; a cut network or a cancel leaves the previous kDrive backup usable); Wi-Fi address used after checking that no other device answers for it when the router offers it but never confirms it; vibrator nodes of the device tree and USB key support of the kernel written to the journal; symbol at the left of every button, tab, checkbox and slider label, with one grid per pattern size; detailed help for every setting and the main screens (what it is, why, pros and cons, advice); file manager laid out as a tree with full names on several lines, size and date on the right and a symbol per file type; ring chart of the single backup parts now and before their last update; terminal with the colours, font (0xProto) and prompt of the owner Termux, ANSI colours; keyboard with the row height and colours of the owner LeanType Xperia keyboard, number row, rounded keys; light or dark switch applied at once even during a backup or restore; leaf of the temperature button drawn along its stem; copy brought back from kDrive in three steps (copy on the card, optional check with the backup code, restore only after the usual choice, code and swipe), warning when the TWRP folder is already kept in step with kDrive, button to delete the copy; vibrator diagnosis in the journal; brightness buttons at the top right beside the theme and temperature buttons (pages back to their former layout); Wi-Fi search page with a Choose a network button shown only when networks were found, signal bars beside each network, Wi-Fi state in the status bar (grey with a cross when on but not connected, blue when connected); battery symbol and estimated time left (or time to full) in the status bar; navigation buttons raised a little; home screen on four columns with more room under each label; normal restart first and larger on the Reboot page; keyboard shown again after it was hidden in the terminal; vibrator modules of vendor_dlkm loaded at startup for the touch feedback; TWRP put back on any recovery slot that an installed zip replaced, and an installer guard that puts it back after an Android or ROM update; kDrive folder chosen in Termux (the folder another app already keeps in step with the card, no second copy); single backup and restore each choose everything, the system only (partitions, apps and their data) or the personal files only (internal storage), the part left out staying as it is; a restore of the personal files either keeps the files changed since or makes an exact copy that erases what was created since, with an estimate of those files first; a restore refuses a part the backup lacks; two light bulb buttons at the bottom left above the navigation bar set the screen brightness one step up or down (no automatic brightness: the light sensor sits behind the sensor processor of the chip), the bottom row of buttons, sliders and lists of every page moved clear of them; Wi-Fi networks listed for choosing after a scan (the list page still pointed at the folder it had before the list existed); KernelSU detected from the kernel log read at startup (the kernel symbol table is closed to recovery), so a rooted phone is no longer shown as not rooted; Xposed modules counted active and inactive; Wi-Fi driver settings and MAC address copied from persist into a firmware folder of the TWRP memory that the kernel may read (SELinux closes persist to the kernel in TWRP, and the driver gave up without its settings), small labels left of the two round buttons telling what a tap does, header titles kept clear of them, Sony and Xperia names at the bottom left when the owner keeps their picture on the card (TWRP/marques.png, not published here) and by Yoannjap at the bottom right, /system/lib/modules in the ramdisk leads to system_dlkm (the Wi-Fi driver needs rfkill from there, modprobe gave up without it; missing driver dependencies written to the journal), unlock pattern in the lower right quarter of the screen with its buttons on the left, Wi-Fi driver variants tried in turn as Android does (the folders Android keeps on persist for the driver in use count first; a variant the kernel refuses is skipped), driver settings file reachable from the vendor original when persist lacks it, interfaces and driver state written to the journal, Wi-Fi chip board files (bdwlan, regdb) looked for in the vendor folders and given to the kernel as its extra firmware folder (it only looked in the modem firmware folder), Wi-Fi driver variant chosen from the vendor start scripts, light or dark choice kept on every page and sub-page (also after the data is decrypted, noted on the card), symbols beside each line and button of the Kernel and modules page, root state shown in green with a check mark or in red with a cross on that page, Wi-Fi start fixed (file system ready flag written by TWRP, which SELinux refuses to init; driver module name read from the vendor module list; module loads logged; interface found over netlink instead of /sys/class/net; modem firmware folder for ueventd), networks joined in TWRP remembered with their password (root-only file in the device-encrypted part of Data, forgotten when the password stops working), Xposed modules list and switches through a copy of the LSPosed/Vector database (one SELinux rule lets recovery rewrite it in place), complete KernelSU removal (boot image without KernelSU of the same module interface found on the card or in Download, three confirmations including the single backup code, current kernel kept on the card, /data/adb emptied), summary at the end of a single backup (total size and change, files added, modified and deleted with their size), time left counted down and smoothed from the speed of the previous run, no amount shown before the measurement, two round buttons under the status bar on the right edge (light/dark switch, battery temperature guard at 41 degrees or 46 in boost mode with the processor top speed lowered step by step and charging paused), return to an older system without a computer (the single backup also keeps the whole super partition and every partition of the slot except recovery; the return checks the whole backup and the code first, saves the personal files added since the backup to the card, copies the TWRP in use to the slot of the backup, writes and reads back each partition, formats Data and switches the slot; refused while an Android update is in progress, or when the anti-rollback version read in the signed firmware of the phone is higher than in the backup, or when a Sony version listed in tools/phone/anti-retour.txt was installed since), an information page on what such a return loses and how to keep it, factory reset that formats Data without unmapping the system partitions, Wi-Fi in TWRP from a dedicated page, never on its own (driver modules of vendor_dlkm, CNSS daemon and supplicant started by init in their stock domains, networks saved in Android used without typing, DHCP, the password stays in memory only; network rules for recovery added to the SELinux policy), copy of the TWRP folder to kDrive with the rclone and the encrypted remote prepared in Termux (send, test, bring back), restore of the single backup from the copy brought back, every restore refused below 20 percent battery, single backup restore on either slot when the phone runs the same system (AVB fingerprints of vbmeta), refused onto another system; app data restore after a reset or onto a newer system, keeping the keys and lock screen secrets of the phone; vibration through the qcom-hv-haptics force feedback device (constant effects; one SELinux rule lets recovery write to input devices), a processor frequency floor while the screen is touched (frames took 120 ms at 384 MHz), a check of the single backup that reads every block and piece back without writing, smooth scrolling (the screen was redrawn only twice a second while a finger moved), volume keys scroll lists, single backup with an optional update of the internal storage (asked each time, also for a restore that never deletes newer personal files), percentage, amount, current step and time left beside the progress bar, cancel button, kernel update from an AnyKernel3 zip or boot image with a module interface (KMI) check and a copy of the current kernel on the microSD card, root status and root install, full factory reset like Android with two confirmations and the lock screen code, Android safe mode restart, vibration through force feedback or the LED vibrator, Android version handed to KeyMint as on the phone (decryption), exact clock from an offset noted on the microSD card by a KernelSU boot script, partition symbols and descriptions, password fields fixed, the code is asked at once by the features that need Data (modules, single backup, mount, storage choice), startup journal on the microSD card with a watchdog and an automatic safe mode, decryption fixed for phones on an older vendor patch level, KernelSU and Xposed modules management with bootloop rescue, battery temperature, single incremental backup on the microSD card (only changed blocks and files are written, app data encrypted with a dedicated password), buttons and short menus filled from the lower right for one-handed use, Xperia-style day and OLED night theme, French labels with the English originals, long-press help on every element, French date and charging icon, the phone security patch levels for decryption, active-slot fix, vbmeta backups, Paris time, lower idle CPU.\n\n'
    f'- Build: [{build}]({run_url})\n'
    f"- Source commit: `{env['GITHUB_SHA']}`\n"
    f'- Image: `{name}.img` (100 MiB)\n'
    f'- SHA-256: `{digest}`\n\n'
    'Download the `.img` asset to flash recovery. The matching `.img.sha256` '
    'and `.json` files contain its checksum and packaging verification report.\n',
    encoding='utf-8')
if os.environ.get('GITHUB_OUTPUT'):
    with open(os.environ['GITHUB_OUTPUT'], 'a', encoding='utf-8') as output:
        print(f'name={name}', file=output)
        print(f'tag={tag}', file=output)
print(name)
