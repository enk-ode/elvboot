# UEFI variables, Secure Boot keys and boot entries

*From the first look at a running host to a loader that measures what
the firmware says and compares it with what the owner declared.*

[TUTORIAL.md](TUTORIAL.md) tells how a stage was built, in the order it
happened; [ARSENAL.md](ARSENAL.md) lists what exists. This chapter is a
third cut: one hardware subject, top to bottom. It starts where nobody
has typed an `elebake` command yet, at a root shell on a FreeBSD host,
and ends with the gate `bootlock` armed and the non-volatile variables
taken into a learned set.

Conventions:

- The stage is written `<stage>`, the card in the slot is `b`, as in
  the arsenal.
- Code references name the file and line in the FreeBSD fork, branch
  `elvboot-dev-15.1`, as of December 2026. Paths are relative to
  `stand/efi/loader/` unless they start with `lib/` or `stand/`. Lines
  move; the function name is the stable part, `grep -n` finds it.
- An output block says where it comes from: *from a bhyve guest* (typed
  for this chapter in a guest, as an unprivileged user), *from
  TUTORIAL.md* (copied), or *illustrative* (the shape, not a capture).
  Digests of a real machine are redacted, as everywhere in these docs.
- Statements about the UEFI specification are marked *(spec)*: they are
  the specification as the author knows it (UEFI 2.x, chapters on
  variable services, the boot manager and Secure Boot), not something
  this repository verifies. Statements marked *(code)* were read in the
  sources named.

Contents: [1 Scope](#1-what-this-chapter-covers-and-what-you-need) ·
[2 The ground](#2-the-ground-what-a-uefi-variable-is) ·
[3 Investigating](#3-investigating-on-the-host) ·
[4 Inventory](#4-the-inventory-every-variable-that-matters) ·
[5 What the loader sees](#5-what-the-loader-can-see-and-when) ·
[6 Observation to expectation](#6-from-observation-to-expectation) ·
[7 Not measured today](#7-what-is-not-measured-today-and-how-to-add-it) ·
[8 Pitfalls](#8-pitfalls) ·
[9 Checklist](#9-checklist-from-zero-to-armed-gates) ·
[10 Where code and documents differ](#10-where-code-and-documents-differ)

## 1 What this chapter covers and what you need

Covered:

- what a UEFI variable is, exactly enough to judge what a changed one
  means;
- how to read them on a running FreeBSD host;
- which ones matter for a measured boot, one by one, with what an
  attacker gains by changing each and whether elvboot measures it;
- when the loader can read them and when nobody can any more;
- how an observed value becomes an expectation, a claim, a gate and a
  policy;
- what is not measured, with worked designs for adding it;
- the pitfalls.

Not covered: enrolling your own PK, KEK and db (the keys are assumed
enrolled; `elebake pem add` and `stage sign key` in tutorial 4 and 5
only use them), the TPM and its PCRs (tutorial 21, workflow
`pcr-learn`), disks (workflow `disks-bind`).

What you need:

- **A UEFI boot.** `sysctl machdep.bootmethod` says `UEFI`.
- **Root, for every read of a variable.** `/dev/efi` is root's alone
  (section 3.1). There is no way around it; the tool's acts that read
  variables are pinned to `sudo sh` or run under sudo for that reason
  (QUICKSTART 2, tutorial 12).
- **The kernel's runtime services.** `options EFIRT` in the kernel
  (GENERIC has it) or the module `efirt`; efidev(4), efibootmgr(8).
- **Base system commands only:** efivar(8), efibootmgr(8), kenv(1),
  sysctl(8), od(1), sha256(1), gpart(8).
- **For sections 6 and 9:** a stage that is checked out (tutorial 5 and
  6), its sign and attest keys bound.

## 2 The ground: what a UEFI variable is

### 2.1 Name, namespace, value

A variable is a triple *(spec)*:

- a **vendor GUID**, the namespace. Whoever defines variables assigns
  the GUID to himself; nothing registers it;
- a **name**, a NUL-terminated UCS-2 string, case sensitive;
- a **value**, opaque bytes. The format is the definer's business.

plus a 32-bit **attribute** word. Two variables with the same name
under different GUIDs are different variables. FreeBSD's efivar(8)
writes the pair as `<guid>-<name>` and knows symbolic names for some
GUIDs.

The namespaces this chapter needs:

- `8be4df61-93ca-11d2-aa0d-00e098032b8c`: `EFI_GLOBAL_VARIABLE`, the
  specification's own. Boot entries, console, Secure Boot state, PK and
  KEK. efivar(8) calls it `global`.
- `d719b2cb-3d3a-4596-a3bc-dad00e67656f`: the image security database:
  db, dbx, dbt, dbr. efivar(8) calls it `security`.
- `cfee69ad-a0de-47a9-93a8-f63106f8ae99`: FreeBSD's boot variables
  (`FREEBSD_BOOT_VAR_GUID`, `stand/efi/include/efi.h:104`).
- `e1b00747-5e1f-4c0d-9a0e-000000e1b007`: elvboot's own record
  (`local/record.c:45`).
- anything else: the firmware vendor's or another operating system's.

The symbolic names come from the tool itself. From a bhyve guest,
unprivileged (`efivar --list-guids`, excerpt):

```
8be4df61-93ca-11d2-aa0d-00e098032b8c global
a5c059a1-94e4-4aa7-87b5-ab155c2bf072 x509_cert
c1c41626-504c-4092-aca9-41f936934328 sha256
d719b2cb-3d3a-4596-a3bc-dad00e67656f security
77fa9abd-0359-4d32-bd60-28f4e78f784b microsoft
```

### 2.2 Attributes

The attribute word decides who sees a variable, when, and who may
change it *(spec)*:

- `0x01` **NV**, non-volatile. Kept in flash across power loss. Without
  it the variable lives in memory and is rebuilt, or gone, at the next
  boot.
- `0x02` **BS**, boot service access. Readable and writable until
  `ExitBootServices`.
- `0x04` **RT**, runtime access. Visible after `ExitBootServices`, that
  is: to the operating system. RT requires BS.
- `0x08` **HR**, hardware error record.
- `0x10` authenticated write access, the counter-based form.
  Deprecated; do not expect it.
- `0x20` **AT**, time-based authenticated write access. A write must
  carry a signed descriptor with a timestamp newer than the stored one.
- `0x40` append write: a modifier of one write, never stored.
- `0x80` enhanced authenticated access (UEFI 2.7 and later).

The loader publishes the word in hexadecimal for every non-volatile
variable (section 5.3), so three values are worth knowing by heart:

- `3` = NV+BS: only code before `ExitBootServices` sees it. No operating
  system can read or write it.
- `7` = NV+BS+RT: the ordinary persistent variable. Root can rewrite it
  from the running system.
- `27` = NV+BS+RT+AT: the key stores. Root can read them; a write needs
  a signature.

### 2.3 Volatile and non-volatile

A **volatile** variable (no NV) is a message from the firmware to
whoever boots: the firmware creates it during this boot. `SecureBoot`,
`SetupMode` and `BootCurrent` are of this kind. Nobody can store a lie
in it across a reboot, but the firmware computes it, so it is exactly
as honest as the firmware.

A **non-volatile** variable is state. `BootOrder`, `Boot####`, `PK`,
`db` survive power loss, and so does whatever an attacker wrote there.

### 2.4 Who may write, and when

*(spec)*, in the order of the boot:

- **The firmware itself**, always. It may ignore every rule below for
  its own variables, and its setup screen is a writer with no
  authentication beyond its own password, if one is set.
- **Anything running before `ExitBootServices`:** option ROMs, a UEFI
  shell, another loader started from a stick, our loader. It may write
  every variable that is not authenticated, including the BS-only ones.
- **The operating system**, after `ExitBootServices`: only variables
  with RT, and on FreeBSD only root through `/dev/efi`.
- **Authenticated variables** (AT) take a write only when it is signed:
  PK by the current PK; KEK by PK; db, dbx, dbt by a key in KEK (or
  PK). The one exception is **Setup Mode**: while no PK is enrolled the
  signature on PK, KEK and the databases is not checked.
- **Read-only variables.** The firmware refuses writes to the variables
  it computes (`SecureBoot`, `SetupMode`, `BootCurrent`, the
  `*Default` copies).

The consequence for a measured boot: a variable with attributes `7` is
writable by root of the running system, so its content says what the
last root wanted. A variable with `27` says what a key holder wanted. A
variable with `3` says what the last pre-boot code wanted, and that is
the only kind an operating system compromise cannot touch.

## 3 Investigating on the host

Everything in this section reads. The two tools can write as well
(`efivar --write`, `--delete`, `--append`; `efibootmgr -a -A -B -c -n
-N -o -t -T -f -F`); none of those options appears below.

### 3.1 Is the door there?

From a bhyve guest, unprivileged:

```
$ sysctl machdep.bootmethod
machdep.bootmethod: UEFI
$ ls -l /dev/efi
crwx------  1 root wheel 0x29 Dec  3 12:50 /dev/efi
$ kenv efi-version
2.70
$ efivar --list
efivar: Error listing names: Permission denied
$ efibootmgr -v
efibootmgr: must be run as root
```

- `machdep.bootmethod` tells UEFI from BIOS.
- `/dev/efi` is efidev(4): the user-mode door to the runtime services.
  Mode 0700, root. If the file is missing, the kernel has no `EFIRT`
  or the tunable `efi.rt.disabled` is set (efidev(4)).
- `efi-version` is set by the loader from the system table's revision
  (`stand/efi/libefi/env.c:339`, `efi_init_environment`). It is the
  specification level the firmware claims: `AuditMode` and
  `DeployedMode` exist from 2.5 on.

Other sysctls that exist (names from `sysctl -N`, bhyve guest):
`machdep.efi_map` (the firmware's memory map), `machdep.efi_arch`,
`machdep.efi_rt_handle_faults`, `hw.efi.poweroff`,
`hw.efi.print_faults`, `hw.efi.total_faults`, `debug.efi_time`. None of
them shows a variable. `hw.efi.total_faults` above zero means a runtime
service call faulted: a firmware bug to know about before trusting a
read.

### 3.2 efivar(8)

All options below are from `man 8 efivar` on FreeBSD 15.1.

- `efivar --list` (`-l`): every variable the runtime services
  enumerate, one `<guid>-<name>` per line. With `--print` their values
  as well.
- `efivar --list-guids` (`-L`): the symbolic GUID names.
- `--guid` (`-g`) shows known GUIDs by name, `--raw-guid` (`-R`) keeps
  the numbers.
- `--name <guid>-<name>` (`-n`) selects one variable; the GUID may be
  numeric or symbolic.
- `--print` (`-p`) prints the value; the format options choose how:
  - `--hex` (`-H`): a hex dump;
  - `--ascii` (`-A`): printable characters, the rest as `%xx`;
  - `--binary` (`-b`): the raw bytes, for pipes;
  - `--utf8` (`-u`): the value taken as UCS-2, shown as UTF-8;
  - `--device-path` (`-d`): the value taken as a device path;
  - `--load-option`: the value decoded as a boot option, with the
    devices and paths its device paths resolve to.
- `--no-name` (`-N`): do not print the variable's name in front. For
  scripts, with `--binary`.
- `--quiet` (`-q`): no error text, only the exit status.

The form the tool uses everywhere (`include/stage.sh:3810`,
`earlboot/measure.sh:291`) is the one to remember:

```
efivar --no-name --name <guid>-<name> --binary
```

A first walk, as root. Illustrative; the values of your machine differ
and the long ones are not shown:

```
# efivar --list | wc -l
# efivar --name global-SecureBoot --print --hex
# efivar --name global-SetupMode --print --hex
# efivar --no-name --name global-PK --binary | wc -c
# efivar --no-name --name security-db --binary | sha256 -q
# efivar --name global-BootOrder --print --hex
# efivar --name global-Boot0003 --print --load-option
# efivar --no-name --name global-Boot0003 --binary | od -An -tx1 | tail -3
```

The last line shows the tail of a boot entry: its optional data, where
the marker lives (section 4.4).

What efivar cannot show you:

- **Attributes.** The man page has `--attributes` only as an input for
  writes. To learn NV, BS, RT, AT per variable, read the loader's list
  (section 5.3) or `elebake stage inventory show <stage> efivars`.
- **BS-only variables.** They do not exist for the running kernel.

### 3.3 efibootmgr(8)

`efibootmgr -v` is the one reading form (`man 8 efibootmgr`): BootNext
if present, BootCurrent, Timeout, BootOrder, then every `Boot####`,
active ones with `*`, with partition UUIDs and device paths, including
entries no BootOrder names.

Two more read-only forms help here:

- `efibootmgr -E`: the FreeBSD device of the ESP this boot came from,
  derived from BootCurrent and its `Boot####`; with `-d` the UEFI
  device path, with `-p` the mount point.
- `efibootmgr -u <unix-path>`: the UEFI device path of a file.

efibootmgr needs efirt(9) in the kernel, like efivar.

### 3.4 What to write down

Before any `elebake` command, on paper or in your notes repository:

- `efi-version`, firmware vendor and version (`kenv | grep smbios.bios`);
- SecureBoot and SetupMode, one byte each;
- the byte counts of PK, KEK, db, dbx (not their contents);
- BootCurrent, BootOrder, and for the entry you boot from: its number,
  description, the partition UUID of its Hard Drive node, the file path;
- every namespace in `efivar --list` you cannot attribute.

This is the state you will declare. If something in it surprises you
(a boot entry you did not create, SetupMode 1, a second operating
system's variables), stop here and resolve it. Section 6 turns what is
there into what is expected, and the help text of `stage baseline
learn` says it plainly: learning on a tampered platform bakes the
tampering in.

## 4 The inventory: every variable that matters

For each variable: namespace, attributes *(spec)*, who writes it, what
it tells, what an attacker gains, and whether elvboot measures it
today. "The set" is the learned set of non-volatile variables,
`measure_efivars` (`local/measure_platform.c:468`), explained in
section 5.3. A variable can be a member only if it is non-volatile; the
identity of a member is `<first 8 hex of the GUID>/<name>`.

### 4.1 Secure Boot state

All in `global`, all volatile (BS+RT), all computed by the firmware.

**SecureBoot**, one byte.
- Tells: 1 = the firmware verifies every image it loads against db and
  dbx; 0 = it does not.
- Attacker: with it at 0 any unsigned loader runs. It cannot be written;
  it is turned off in the setup screen or by removing PK.
- Measured: `measure_secureboot`, `local/measurement.c:521`, label
  `SecureBoot`. Absent when the variable does not exist or is not
  exactly one byte (`read_u8`, line 169).

**SetupMode**, one byte.
- Tells: 1 = no PK is enrolled, the key stores take unsigned writes;
  0 = User Mode.
- Attacker: in Setup Mode he enrolls his own PK, KEK and db from any
  pre-boot code or from a root shell, and Secure Boot then verifies
  his loader.
- Measured: `measure_setupmode`, `local/measurement.c:531`, label
  `SetupMode`.

**AuditMode**, **DeployedMode**, one byte each, UEFI 2.5 and later.
- Tell: Audit Mode is Setup Mode with logging: images are measured into
  a table, not refused. Deployed Mode is User Mode with the way back to
  Audit Mode closed.
- Attacker: a platform not in Deployed Mode can be moved to Audit Mode
  by a write that needs no signature, and from there the keys are open.
- Measured: no. Volatile, so not in the set either. Proposal in 7.2.

**VendorKeys**, one byte.
- Tells: 1 = the key stores are still exactly the vendor's defaults.
- Attacker: nothing; it is a witness. On an owner-keyed machine it is 0.
- Measured: no.

**PKDefault, KEKDefault, dbDefault, dbxDefault** (and `dbtDefault`):
read-only volatile copies of the factory keys. They tell what "restore
factory keys" would enroll. Not measured.

The loader's stock code reads two of these as well: libsecureboot's
`efi_secure_boot_enabled` (`lib/libsecureboot/efi/efi_variables.c:52`)
is true iff SecureBoot is 1 and SetupMode is 0, and a missing SetupMode
counts as 0 there.

### 4.2 The key stores

Non-volatile, authenticated: attributes `27`.

- **PK**, `global`: the platform key, one entry. Signs writes to KEK
  and to itself. Deleting it enters Setup Mode.
- **KEK**, `global`: the key exchange keys. Each may sign writes to db,
  dbx, dbt.
- **db**, `security`: what may run. X.509 certificates and image
  hashes.
- **dbx**, `security`: what may not run although db would allow it.
  Hashes and certificates. Grows with every revocation update.
- **dbt**, `security`: trusted timestamping authorities, for
  signatures that outlive their certificate. Often absent.
- **dbr**, `security`: keys for OS recovery images. Often absent.

The format of all six is the same *(spec)*: a concatenation of
`EFI_SIGNATURE_LIST` blocks, each:

- `SignatureType`, a GUID, 16 bytes: `a5c059a1-...` X.509 certificate
  (efivar's `x509_cert`), `c1c41626-...` SHA-256 hash (`sha256`);
- `SignatureListSize`, 4 bytes little endian: the whole block;
- `SignatureHeaderSize`, 4 bytes: usually 0;
- `SignatureSize`, 4 bytes: the size of one entry;
- the header, then entries of `SignatureSize` bytes each: a 16-byte
  `SignatureOwner` GUID followed by the certificate or hash.

One certificate per list for X.509 (certificates differ in size), many
hashes per list for SHA-256. The byte counts you wrote down in 3.4 are
therefore readable: a db of about 1.5 kB is one certificate, a dbx of
many kilobytes is hashes at 48 bytes each.

What an attacker gains:

- a certificate added to **db**: his loader verifies;
- a key added to **KEK**: he can do the above at any later time;
- **PK** replaced: the machine is his;
- an entry removed from **dbx**, or dbx replaced by an older one: a
  revoked, vulnerable but validly signed loader runs again. This is
  the rollback Secure Boot's revocation exists against.

Measured:

- PK, KEK and db together: `measure_keys`, `local/measurement.c:555`,
  label `SecureBootKeys`: one SHA-256 over the three values
  concatenated in that order (table `sbkeys`, line 45). Present iff at
  least one of the three was read. `diagnose_keys` (line 691) publishes
  the three byte counts as `keys.bytes`.
- dbx, dbt, dbr: **not in that digest.** dbx has a claim of its own,
  `revocations` (6.7). As a member of the set (`d719b2cb/dbx`) it
  would cost a rebuild at every revocation update.
- The stock loader, when built with `EFI_SECUREBOOT`
  (`stand/efi/loader/Makefile:109`), uses db as trusted and dbx as
  forbidden for its own manifest verification (`ve_efi_init`,
  `lib/libsecureboot/efi/efi_init.c`). That is use, not measurement.

### 4.3 The boot path

All in `global`.

**BootOrder**, NV+BS+RT (`7`): an array of 16-bit numbers, little
endian.
- Tells: which `Boot####` the firmware tries, in order.
- Attacker: root of the running system, or any pre-boot code, puts
  another entry first. No signature is involved.
- Measured: not by a provider of its own. Member of the set as
  `8be4df61/BootOrder` (the tutorial's example in section 18). earlboot
  can hash it with `measure_efivar` (`local/earlboot/measure.sh:290`).

**Boot####**, `7`: one `EFI_LOAD_OPTION` each (4.4).
- Tells: a device path to a file and bytes to hand to it.
- Attacker: redirects the entry to his file, or creates a new one. With
  Secure Boot enforcing his file must still verify; without, it runs.
- Measured: the entry the boot came through, in two ways: the marker in
  its optional data (`measure_marker`, 4.4) and the partition the
  firmware actually loaded from (`measure_origin`, 4.5). Any entry can
  be a set member (`8be4df61/Boot0003`).

**BootCurrent**, volatile (BS+RT), 16 bits.
- Tells: which entry the firmware started this time.
- Attacker: nothing to write; but it is the firmware's word.
- Measured: no. The stock loader reads it to find its boot entry
  (`main.c:1430`) and elebake reads it at provisioning time (`stage
  site mk origin`, `include/stage.sh:3852`). Proposal in 7.3.

**BootNext**, `7`, 16 bits.
- Tells: boot this entry once, then forget. The firmware deletes the
  variable before it starts the entry.
- Attacker: one boot through his entry with BootOrder untouched: the
  quietest redirection there is.
- Measured: no, and the loader cannot see it: it is gone by then. What
  remains is `BootCurrent` differing from `BootOrder[0]` (7.3). At
  shutdown elvbootd could hash it with `measure_efivar`.

**Timeout**, `7`, 16 bits: seconds the boot manager waits. Harmless by
itself; a changed value says somebody was in the setup or used
`efibootmgr -t`. Set member if you want it.

**BootOptionSupport**, **Key####**, **Driver####** and **DriverOrder**,
**SysPrep####** and **SysPrepOrder**, **OsRecovery####**,
**PlatformRecovery####**:
- `Driver####` and `SysPrep####` name images the firmware loads
  *before* the boot entry. An attacker's entry there runs his code
  ahead of the loader on every boot; under Secure Boot it must be
  signed.
- `Key####` binds a hot key to a boot entry.
- Measured: as images, yes: whatever such an entry loads appears in
  `measure_images` (`local/measure_platform.c:285`). As variables: set
  members if present; a new one that no boot ever saw counts in
  `measure_efivars_foreign` (line 593).

### 4.4 The load option, byte by byte

`EFI_LOAD_OPTION` *(spec)*, everything little endian:

- `Attributes`, 4 bytes: bit 0 active, bit 1 force reconnect, bit 3
  hidden, bits 8 to 12 the category (boot or application);
- `FilePathListLength`, 2 bytes;
- `Description`, UCS-2 up to and including a double zero;
- `FilePathList`, that many bytes: one or more device paths. Each node
  is type (1), subtype (1), length (2), data. The node that matters
  is the Hard Drive node (type 4, subtype 1, 42 bytes): partition
  number, start, size, a 16-byte signature and its type; type 2 means
  the signature is the GPT partition GUID. A File Path node (type 4,
  subtype 4) carries the path in UCS-2. The path ends with type 0x7f,
  subtype 0xff;
- `OptionalData`: the rest of the variable. The firmware hands it to
  the image as `LoadOptions`.

elebake parses exactly this, twice: `template/awk/optdata-offset.awk`
finds where the optional data starts, `template/awk/loadoption-origin
.awk` walks the path to the Hard Drive node.

**The marker.** `elebake stage marker <stage> <BootXXXX> <filepath>`
appends `RC <token>` and one NUL as plain bytes to the optional data of
the entry, the token being 32 hex digits from `openssl rand`
(`_stage_marker_nvram2`, `include/stage.sh:3668`). The loader sees the
optional data as its argv:

- `efi_main` (`efi_main.c:75`) takes `LoadOptions` as ASCII when its
  size equals `strlen` plus one, else as UCS-2, and splits it at
  blanks, tabs and newlines. No quoting.
- `measure_marker` (`local/measurement.c:594`) hashes every argv token
  and compares with the compiled digest `LOADER_TRUST_MARKER_DIGEST`.
  The loader knows the digest, never the token.
- `diagnose_marker` (line 715) publishes the command line as `argv`,
  the token replaced by `<marker>`, every other byte outside printable
  ASCII as `?`.

What it tells: the boot went through the entry the owner provisioned,
and nobody rewrote or recreated that entry. What an attacker gains by
changing the entry: nothing silent; a recreated entry has no token. But
the token is in a variable with attributes `7`: root of the running
system can read it and put it into another entry. The marker witnesses
the path against everything short of that.

In an elvboot loader the marker is also the *only* use of the options:
under `LOADER_VERIEXEC` the phase runs, then `howto = 0`
(`main.c:1309`). `-s`, `-v` or a console switch in a boot entry have
no effect.

### 4.5 Where the loader really came from

Not a variable, but the counterpart to `Boot####`: the firmware's
`LoadedImage` protocol on the loader's own handle names the device
handle and file path it loaded.

- `measure_origin`, `local/measurement.c:349`, label `LoadOrigin`:
  SHA-256 over the GPT partition GUID of that device, as lower-case
  text (`origin_partition_guid`, line 314).
- `measure_origin_verified`, line 469, label `OriginVerified`: 1 iff
  the file at that origin is byte-identical to
  `/boot/loader.efi.signed`, the reserve the manifest covers.
- `diagnose_origin`, line 665: `<partition-guid>:<file-path>` in clear.

The variable says where the firmware was told to load from; the origin
says where it did. A boot entry that points elsewhere, a stick in the
fallback path `\EFI\BOOT\BOOTX64.EFI`, a firmware boot menu choice:
all show here. The header comment is honest about the limit: this is
self-reporting, a hostile loader lies; the value is that the honest
loader becomes a precise witness.

### 4.6 Indications, language, console, memory

**OsIndications**, `global`, `7`, 64 bits.
- Tells: what the operating system asks of the firmware for the next
  boot. Bit 0: stop in the setup screen. Other bits: capsule update
  from disk, start OS or platform recovery.
- Attacker: root sets bit 0 and the next boot lands in the firmware
  setup, in front of whoever sits there. `efibootmgr -f` does exactly
  this, `-F` clears it.
- Measured: no. Proposal in 7.4.

**OsIndicationsSupported**, volatile: which of those bits the firmware
honours. A witness of capabilities; not measured.

**PlatformLang**, `7`, and **PlatformLangCodes**, volatile: the setup
language. No security meaning; a changed value says the setup was
used. Set member.

**ConIn, ConOut, ErrOut**, `7`: device paths of the consoles;
**ConInDev, ConOutDev, ErrOutDev**, volatile: what exists.
- Attacker: adds a serial or network console device to ConOut and ConIn
  and reads the prompts, or types into them, from elsewhere. Root can
  write them.
- Measured: not individually. The stock loader reads ConOut, ConOutDev
  and ConIn to decide whether a serial console is present
  (`main.c:977`). Set members: `8be4df61/ConOut`, `8be4df61/ConIn`.

**MemoryOverwriteRequestControl**, namespace
`e20939be-32d4-41be-a150-897f85d49829`, `7`, one byte; with its lock
variable `MemoryOverwriteRequestControlLock`
(`bb983ccf-151d-40e1-a07b-4a17be168292`). *(spec: TCG Platform Reset
Attack Mitigation)*
- Tells: bit 0 set = the firmware must wipe memory before the next
  boot, because secrets may still be in RAM.
- Attacker: clears it before a reset to keep keys readable in memory
  (the cold boot attack with a warm reset). The lock variable exists
  against that.
- Measured: no. Set member where the firmware has it.

### 4.7 Vendor namespaces

Everything else `efivar --list` shows. Three kinds:

- **Setup storage** (often one large variable named `Setup` or
  similar): every switch of the setup screen, Secure Boot and TPM
  switches included. A changed digest says a setting changed; which
  one, only the vendor knows. Worth having in the set.
- **Counters and health records** that move at every boot. They break
  a digest over everything and belong outside the set, but they are
  witnesses of their own. On the reference machine one such variable
  carries the firmware's boot counter; `measure_firmware_boot_step`
  and `measure_firmware_moved` (`local/measure_record.c:655`, `694`)
  read a byte range of it, named by the kenv leaves
  `loader.trust.firmware.counter.var` and
  `loader.trust.firmware.moving.var` in the form
  `<guid>-<name>:<offset>:<length>` (`record_efivar_slice`,
  `local/record.c:674`). Tutorial 22, workflow `time-anchor`.
- **Other operating systems' and tools' variables.** Each one is a
  question to answer in 3.4.

### 4.8 FreeBSD's own variables

Namespace `cfee69ad-...`, what `stand/efi/loader/main.c` and
`stand/efi/boot1` really use:

- **LoaderPath**, **LoaderDev**: written by the loader at every boot
  (`main.c:1408`, `1418`) with attributes BS+RT, volatile
  (`efi_setenv_freebsd_wcs`, `stand/efi/libefi/efienv.c:88`): the file
  path and device path it was loaded from, as UCS-2 text. Read them on
  the host with `efivar --name cfee69ad-a0de-47a9-93a8-f63106f8ae99
  -LoaderDev --print --utf8`. They are the stock loader's unhashed
  cousin of `LoadOrigin`.
- **Boot1Path**, **Boot1Dev**: the same, written by `boot1.efi`
  (`stand/efi/boot1/boot1.c:249`, `262`) where that is still used.
- **LoaderEnv**: names a file of loader environment settings, default
  `/efi/freebsd/loader.env`. **NextLoaderEnv**: the same for one boot;
  the loader deletes the variable after reading it
  (`read_loader_env`, `main.c:1095`).
  - Attacker, on a stock loader: root writes NextLoaderEnv, and the
    next boot sets any loader variable from a file he chose, before
    `loader.conf` is read.
  - On an elvboot loader both reads are compiled out: they sit in the
    `#else` branch of `LOADER_VERIEXEC` (`main.c:1311` to `1335`), with
    the comment that they are "the same class of unverified
    pre-interpreter input" as the load options.
  - Measured: not needed for that reason. A variable of that name that
    appears is foreign to the set and counts in `EfiVarsForeign`.

### 4.9 elvboot's own variables

Namespace `e1b00747-...`, attributes NV+BS, no RT (`NV_ATTRS`,
`local/record.c:56`):

- **ElvRecord**: the sealed boot record (tutorial 17);
  **ElvRescueRecord**: the rescue root's own (`record_var_name`,
  line 493).
- **ElvAppraisal**: the last gate appraisal line `record_act` wrote
  (`local/action.c:482`).

No operating system sees or writes them. They are excluded from
`measure_efivars` by GUID (`local/measure_platform.c:507`) because
they change at every boot by design; their integrity is the record's
MAC and chain, not a digest.

## 5 What the loader can see and when

### 5.1 Three call sites and one cliff

The loader's measurement runs at three places *(code)*:

- `PHASE_BOOT`: `local_run(PHASE_BOOT, argc, argv)`, `main.c:1309`.
  Devices are probed, no file has been read. Variables, SMBIOS and
  argv exist.
- `PHASE_LOADER`: `main.c:1514`, after the boot device is chosen and,
  with `EFI_SECUREBOOT`, after `ve_efi_init`. `loader.trust.conf` is
  read into the environment first (`trust_conf_preload`,
  `local/policy.c:235`), so expectations of type `key` exist from here
  on, not earlier.
- `PHASE_KERNEL`: `local_run_kernel`, called in
  `arch/amd64/elf64_freebsd.c:188`, after the interactive window, with
  the kernel loaded.

Then `bi_load` builds the kernel's metadata and calls
`efi_exit_boot_services` (`bootinfo.c:296`). That is the cliff:

- before it, `RS->GetVariable` returns every variable, BS-only ones
  included, and `GetNextVariableName` enumerates them all;
- after it, the same runtime service, now called by the kernel through
  efirt(9), returns only variables with RT. Boot services, and with
  them protocols like `LoadedImage`, are gone.

Every loader provider therefore runs before the cliff, and the record
is committed before it as well (`record_commit` at the end of
`local_run` for `PHASE_KERNEL`, `local/policy.c:356`). Nothing the
loader measures is re-readable by it later; what leaves the loader
leaves as kenv (`loader.trust.*`), as the handover word, or as the
NVRAM record.

### 5.2 How a provider reads

Two helpers in `stand/efi/libefi/efienv.c`:

- `efi_getenv(guid, name, data, &len)` (line 35): converts the name to
  UCS-2 and calls `RS->GetVariable`. With `data == NULL` and `len == 0`
  it returns `EFI_BUFFER_TOO_SMALL` and the needed size: the two-call
  pattern `measure_keys` uses.
- `efi_global_getenv(name, data, &len)` (line 55): the same under the
  global GUID.

Both drop the attributes. A provider that needs them calls
`RS->GetVariable` itself, as `measure_efivars` does.

At the loader prompt the stock commands `efi-show`, `efi-set` and
`efi-unset` exist (`stand/efi/libefi/env.c:342`, `927`, `966`);
`efi-show -g <guid> -v <name>` prints one variable. They see the
BS-only variables efivar(8) cannot.

### 5.3 The list and the set

`measure_efivars` (`local/measure_platform.c`) is the general
instrument for non-volatile variables:

- it enumerates every variable, skips elvboot's own namespace and
  every variable without NV, and hashes each value;
- it publishes all of them, members or not, as
  `loader.trust.list.efivars.<n>`, entries joined by commas, each
  `<guid8>/<name>:<attributes hex>:<size>:<first 8 hex of the value's
  digest>`;
- the identity `<guid8>/<name>` is written in the alphabet every
  inventory identity uses, letters, digits, `_`, `.` and `-`
  (`item_char`): any other character of a name is listed as `_`, the
  name is cut at 40 characters, and a second variable that comes out
  with the same identity carries an ordinal, `c94f8c4d/Setup~2`
  (`item_unique`);
- a member's digest (`efivar_member_digest`) is a SHA-256 over the
  whole GUID, the attributes, the whole name and the digest of the
  value: a variable recreated with other attributes, or another
  variable under the same identity, is not the member the owner took;
- its value, label `EfiVariables`, is a SHA-256 over the digests of the
  members of `LOADER_TRUST_EFIVARS_SET` in the set's order; a member
  the firmware no longer shows hashes as `missing:<id>`
  (`set_digest`). An empty set measures nothing and the claim is
  skipped; so does an enumeration that broke off or met more than 400
  variables: the measurement is absent.
- `measure_efivars_foreign`, label `EfiVarsForeign`, counts
  the variables that are neither in the set nor in
  `LOADER_TRUST_EFIVARS_KNOWN`, the list of everything any imported
  boot record ever showed.

The shape of a list leaf, illustrative, digests invented:

```
loader.trust.list.efivars.0="8be4df61/BootOrder:7:6:1a2b3c4d,8be4df61/Boot0003:7:142:5e6f7a8b,8be4df61/PK:27:1590:9c0d1e2f,e20939be/MemoryOverwriteRequestControl:7:1:0a1b2c3d"
```

This list is the only place where the attributes of this machine's
variables can be read, and the only view of the BS-only ones. elvbootd
files it per boot (`inventory_record_act`,
`local/elvbootd/action.sh:310`); `elebake stage inventory import
<stage>` brings the files into the stage.

### 5.4 After the cliff

earlboot and the elvbootd hooks run in the operating system and read
through efivar(8), so they see RT variables only:

- `measure_efivar <guid>-<name>`, `local/earlboot/measure.sh:290`:
  SHA-256 of one variable's value.
- `measure_marker_digest <BootXXXX>`, `local/elvbootd/measure.sh:19`:
  SHA-256 of the token found in the entry's optional data.
- `measure_efivar_unique <guid8/name>`, line 117: 1 iff this boot's
  digest of a variable appears in no earlier inventory record.
- `marker_heal_act`, `local/elvbootd/action.sh:328`: writes the marker
  back into the entry at shutdown.

They are the second witness: what the loader said about a variable
before the cliff against what root reads after it.

## 6 From observation to expectation

The chain is the arsenal's (ARSENAL 2): a measurement produces a
value, an expectation says what it should be, a claim joins them, a
gate lists claims, a policy binds triggers to a gate, a binding puts
the policy into a phase. What differs per variable is only where the
expectation's value comes from. Four sources, all real commands:

- **typed**: the value is a fact you decide. `elebake expectation add
  <name> byte <label> <value>`.
- **measured by elebake on the host**: `elebake stage site mk <stage>`
  reads the variable with efivar and writes a `-D` macro into
  `site.mk`. Needs root; costs a rebuild.
- **learned from a boot, compiled**: `elebake stage baseline learn
  <stage> <MACRO> <kenv-variable>` takes what the loader published.
  For what userland cannot compute. Costs a rebuild.
- **learned from a boot, read at boot**: `elebake stage kenv learn
  <stage> <key> <kenv-variable>` puts the value into the signed
  `loader.trust.conf`. No rebuild.

Records are immutable: to change one, drop it and add it again.

### 6.1 SecureBoot and SetupMode: typed

Observation (root): both variables, one byte each (3.2). The
expectation is not this machine's state but the owner's decision,
1 and 0. The records of the reference database
([example-dump.sh](example-dump.sh)):

```
elebake expectation add secureboot-on byte SecureBoot 1
elebake expectation add setupmode-off byte SetupMode 0
elebake claim add secureboot measure_secureboot - - secureboot-on
elebake claim add setupmode measure_setupmode - - setupmode-off
```

No diagnose function, no publish leaf: the verdict is the evidence.
The label in the expectation (`SecureBoot`) must be the provider's
`.name`; it is the name the `failed` list shows.

### 6.2 The key store digest: measured on the host

Observation: PK, KEK, db as bytes. The digest is computed twice, by
the same rule, and that is the point of the design:

- on the host, `stage site mk keys` (`include/stage.sh:3807`): `efivar
  --no-name --name <guid>-PK --binary`, the same for KEK and db,
  concatenated, `sha256 -q`;
- in the loader, `measure_keys`: `GetVariable` for the same three,
  `SHA256_Update` in the same order.

If a published value of an earlier boot is in the kenv
(`loader.trust.bootlock.keys.sha256`), site mk compares the two and
fails on a disagreement. The slot, the expectation and the claim:

```
elebake macro add KEYS_DIGEST sha256 SecureBootKeys
elebake expectation add keys-expected macro - KEYS_EXPECTED
elebake claim add keys measure_keys diagnose_keys keys.sha256 keys-expected
sudo ELEBAKE_BASE=$HOME/.elebake/db elebake stage site mk <stage>
```

From TUTORIAL.md, section 12, the line site mk writes (redacted
there):

```
# CFLAGS.foundation.c += -DLOADER_TRUST_KEYS_DIGEST='0x8b,0xc5,...'    [redacted: site fingerprint]
```

The macro record turns `LOADER_TRUST_KEYS_DIGEST` into `KEYS_EXPECTED`,
and without the `-D` into `MEASUREMENT_NONE`: the claim is skipped, it
does not lie (tutorial 9).

### 6.3 The boot marker: written, then measured

Observation: the entry you boot through, from `efibootmgr -v`, say
`Boot0003`. Then:

```
elebake stage marker <stage> Boot0003 /root/marker-<stage> | sudo sh
elebake macro add MARKER_DIGEST sha256 BootMarker
elebake expectation add marker-expected macro - MARKER_EXPECTED
elebake claim add marker measure_marker diagnose_marker - marker-expected
sudo ELEBAKE_BASE=$HOME/.elebake/db elebake stage site mk <stage>
```

- `stage marker` records the entry and the value file and prints the
  NVRAM surgery; nothing is written until the output goes to `sudo
  sh`. The original entry is kept once under the stage's `backup/`.
- `stage site mk marker` reads the entry back, takes the last word of
  its optional data and writes its SHA-256 as
  `LOADER_TRUST_MARKER_DIGEST`, for `foundation.c` and for
  `measurement.c` (the provider itself needs it to recognise the
  token).
- `elebake stage marker rotate <stage> | sudo sh` mints a new token;
  `elebake stage marker write <stage> restore | sudo sh` puts the
  known one back after the firmware rewrote the entry.
- For the runtime side: `stage marker install` places the value for
  `marker_heal_act`, and workflow `time-anchor` binds
  `measure_marker_kept`.

### 6.4 Load origin: measured on the host

Observation: `efibootmgr -v` shows the partition UUID in the Hard Drive
node of the current entry; `gpart list` shows the same as `rawuuid` of
the ESP. `stage site mk origin` (`include/stage.sh:3859`) reads
BootCurrent, then that `Boot####`, takes the GUID and hashes its text
into `LOADER_TRUST_ORIGIN_DIGEST`.

The reference database has no records for it; by the convention of
tutorial 9 they are:

```
elebake macro add ORIGIN_DIGEST sha256 LoadOrigin
elebake expectation add origin-expected macro - ORIGIN_EXPECTED
elebake claim add origin measure_origin diagnose_origin origin.sha256 origin-expected
```

One compiled digest is one partition GUID. Two cards whose ESPs have
different GUIDs cannot both pass with one loader build.

### 6.5 The gate, the policy, the binding

The reference gate and its policy:

```
elebake gate add bootlock
elebake gate claim add bootlock secureboot
elebake gate claim add bootlock setupmode
elebake gate claim add bootlock marker
elebake gate claim add bootlock board
elebake gate claim add bootlock keys
elebake trigger add publish-always when_always publish_act
elebake trigger add report-skipped when_skipped report_act
elebake policy add guard-bootlock bootlock
elebake policy trigger add guard-bootlock publish-always
elebake policy trigger add guard-bootlock report-skipped
elebake stage phase policy add <stage> PHASE_BOOT guard-bootlock
elebake stage foundation check <stage>
```

`PHASE_BOOT` is the right phase: all five claims need only variables,
SMBIOS and argv. `report-skipped` makes an unprovisioned baseline
loud. Nothing here halts; what a fallen `bootlock` means for the
session is decided later, in earlboot (`measure_setup_factory`,
`measure_class_identity`, workflow `tells-narrow`).

After build, push and a boot, on the running machine:

```
sudo kenv | grep loader.trust.bootlock
```

`passed`, `failed` and `skipped` list the claims by label
(`action_publish`, `local/action.c:236`); `keys.sha256`, `keys.bytes`
and `argv` are the leaves the claims named. An empty `failed` and an
empty `skipped` is the goal.

### 6.6 The other variables: the set

Everything non-volatile that has no provider of its own goes through
the inventory (tutorial 18):

```
elebake stage inventory import <stage>
elebake stage inventory show <stage> efivars
elebake stage inventory add <stage> efivars 8be4df61/BootOrder
elebake stage inventory adopt <stage> efivars
elebake stage inventory list <stage> efivars
```

`show` lays the imported boots side by side: size, attributes in
words, in how many boots the variable appeared, `same`, `MOVES`, or
`ATTRS` when the value held and the attributes did not. `add` takes
one, `adopt` everything that held still, attributes included. `stage site mk`
renders the set (`LOADER_TRUST_EFIVARS_SET`) and the known list.

The digest over the set is then a learned value: the loader publishes
it once a claim on `measure_efivars` with a publish leaf is bound, and
`stage baseline learn` or `stage kenv learn` records it. The reference
database binds `efivars-foreign` (workflow `time-anchor`) but has no
claim on `measure_efivars` itself; adding one follows 6.2 with a macro
of your naming, or tutorial 18's `key` expectation if a rebuild per
change is too dear.

### 6.7 The revocation list: learned, read at boot

`measure_keys` stops at db. A dbx put back to an older one admits
revoked loaders again and moves no key digest. `measure_revocations`
(`local/measurement.c`), label `Revocations`, is the SHA-256 over dbx,
absent without one; `diagnose_revocations` publishes
`revocations.bytes`, the size: a dbx only ever grows, so a smaller one
than at the last boot is the rollback in one number.

dbx is the one key store that is *meant* to change. Its expectation
is therefore of type `key`, read from `loader.trust.conf`, relearned
without a build:

```
elebake expectation add revocations-expected key Revocations revocations.expected
elebake claim add revocations measure_revocations diagnose_revocations revocations.sha256 revocations-expected
elebake gate claim add kernellock revocations
elebake stage kenv learn <stage> loader.trust.kernellock.revocations.expected loader.trust.kernellock.revocations.sha256
```

- A `key` expectation needs a gate of `PHASE_KERNEL` (help of
  `expectation add`); `bootlock` runs before `loader.trust.conf` is
  read. The leaf names carry the gate's name.
- Until `stage kenv learn` has run, the claim is skipped, not failed.
- Where the PCR bank is claimed, PCR 7 moves with dbx as well *(spec)*:
  both fall after a revocation update, `Revocations` says which
  variable it was, and it holds on a machine without a TPM.
- The whole sequence, first binding and relearn: workflow
  `revocations-learn`.
- If `d719b2cb/dbx` is a member of the variable set, take it out
  (workflow `inventory-drop`): the set's digest is compiled, and with
  dbx in it a revocation update still costs a build.
- Assumption: the firmware reports the dbx it enforces. A machine with
  owner keys and no revocations has no dbx; the provider is absent and
  the claim stays unbound.

## 7 What is not measured today, and how to add it

**Everything in this section is a proposal. None of the functions,
labels, macros or leaves named below exists in the fork.** They are
written the way the existing providers are written so that a patch
can follow them line by line.

### 7.0 How a provider is born

Read off `measure_secureboot` and `measure_keys`:

1. **The function**, in `local/measurement.c` (or the `measure_*.c`
   the subject belongs to):
   `struct measurement measure_x(int argc, CHAR16 *argv[])`. It
   initialises `.name` (the label) and `.type`, leaves `.present`
   false, reads, and sets `.present` only when it has a value. It
   never prints, never publishes, never decides.
2. **An optional partner**
   `void diagnose_x(int, CHAR16 *[], struct diagnosis *d)` that sets
   `d->leaf` and writes readable evidence into `d->text`.
3. **The catalog entry** is the prototype in `local/measurement.h`,
   with a line in the comment block above it saying what is measured,
   when it is absent and what it assumes of the threat model
   (`local/README.md`: "a feature without its assumption is a feature
   that misleads").
4. **`catalog.tbl` is not edited.** Its row `loader.measure` names the
   file and a pattern (`struct measurement %s(`); a new prototype in
   `measurement.h` is found by it. `elebake stage measure <stage>
   loader` then lists the function and `stage foundation check`
   accepts claims on it.
5. **A compiled value the provider itself needs** (as the marker
   digest) is a `-D` for its own file: `CFLAGS.measurement.c +=`.
6. **If the label is an identity** of the platform, add it to the list
   in earlboot's `measure_class_identity`
   (`local/earlboot/measure.sh:87`), or no tell class narrows on it.
7. **The records**: expectation, claim, `gate claim add`, as in 6.

### 7.1 The revocation list (dbx)

No longer a proposal: `measure_revocations` is in the fork, section
6.7. The number stays so that the others keep theirs.

### 7.2 Proposal: AuditMode and DeployedMode

Why: `SetupMode == 0` says a PK is enrolled now. It does not say the
platform cannot be walked back to open keys without a signature.

The providers are `measure_setupmode` with another name:

```
/* PROPOSAL -- not in the tree. */
struct measurement
measure_deployedmode(int argc __unused, CHAR16 *argv[] __unused)
{
	struct measurement m = { .name = "DeployedMode", .type = MEAS_BYTE };

	if (read_u8("DeployedMode", &m.value.byte))
		m.present = true;
	return (m);
}
```

and `measure_auditmode` likewise with `"AuditMode"`. Records:

```
elebake expectation add auditmode-off byte AuditMode 0
elebake expectation add deployedmode-on byte DeployedMode 1
elebake claim add auditmode measure_auditmode - - auditmode-off
elebake claim add deployedmode measure_deployedmode - - deployedmode-on
elebake gate claim add bootlock auditmode
```

Two decisions the patch must make and say:

- firmware before UEFI 2.5 has neither variable; the provider is then
  absent and an armed claim fails (`claim_verdict`,
  `local/claim.c:63`: armed, nothing measured). That is the existing
  convention ("an armed expectation reports that"); such a machine
  simply does not bind the claim.
- whether to expect `DeployedMode == 1` is the owner's: many machines
  ship in User Mode and never enter Deployed Mode. Check 3.2 first.

### 7.3 Proposal: boot path consistency

Why: BootNext is invisible to the loader, and BootOrder in the set
says only that the list is unchanged, not that this boot followed it.

One byte, 1 iff all of:

- `BootCurrent` is readable (two bytes);
- `BootOrder` is readable and its first element equals BootCurrent;
- `Boot<BootCurrent>` is readable and the GPT GUID in its Hard Drive
  node equals the loader's own origin (`origin_partition_guid`).

```
/* PROPOSAL -- not in the tree. */
struct measurement
measure_bootpath(int argc __unused, CHAR16 *argv[] __unused)
{
	struct measurement m = { .name = "BootPath", .type = MEAS_BYTE };
	uint16_t cur, order[64];
	size_t sz;

	sz = sizeof(cur);
	if (EFI_ERROR(efi_global_getenv("BootCurrent", &cur, &sz)) ||
	    sz != sizeof(cur))
		return (m);
	m.present = true;
	sz = sizeof(order);
	if (EFI_ERROR(efi_global_getenv("BootOrder", order, &sz)) ||
	    sz < sizeof(order[0]) || order[0] != cur)
		return (m);
	if (!bootpath_entry_matches_origin(cur))	/* to be written */
		return (m);
	m.value.byte = 1;
	return (m);
}
```

`bootpath_entry_matches_origin` is the C twin of
`template/awk/loadoption-origin.awk`: skip attributes, length and
description, walk the nodes to the first Hard Drive node with
signature type 2, format the GUID as `origin_partition_guid` does,
compare. A `diagnose_bootpath` publishes
`bootpath = current=0003,first=0003,entry=match|differ|unreadable`.

Records: `expectation add bootpath-ok byte BootPath 1`, a claim, and
`bootlock` or, better, a gate of tells: a boot through the firmware's
boot menu (F12) is legitimate and makes this fall. The owner who uses
the menu binds it where a fall publishes and nothing asks.

Assumptions to state: the firmware sets BootCurrent truthfully; a
firmware without a boot manager in the specification's sense (the
stock loader notes U-Boot sets no BootOrder, `main.c:1450`) leaves the
provider absent.

### 7.4 Proposal: OsIndications, the request to enter the setup

Why: a root-level attacker sets bit 0 and the machine's next boot
stops in the firmware setup. The firmware clears the bit when it
honours it, so the loader would see it only on firmware that does not
support the request; the place that sees the *request* is the
shutdown.

So this proposal needs no loader code. The existing earlboot provider
does it, in elvbootd's `SHUTDOWN` phase:

- `measure_efivar 8be4df61-93ca-11d2-aa0d-00e098032b8c-OsIndications`
  yields the SHA-256 of the eight bytes; the expectation is the digest
  of eight zero bytes, typed;
- or, as a patch to `local/elvbootd/measure.sh` in that file's style,
  a `measure_fwui_request` that prints 1 iff the variable is absent
  or its first byte has bit 0 clear, with the usual line saying what
  it assumes ("efivar(8) can read the variable (root)").

A fall at shutdown says: the next boot was told to stop in the setup.
What to bind behind it (spool, mark, courier) is `tells-narrow`
material. The same pattern covers `BootNext` at shutdown: present at
all is the finding.

### 7.5 What stays out, and why

- **Variables of the firmware's SMM-private store**: not enumerable,
  by nobody.
- **The contents of `Setup`**: measurable as a digest (the set), not
  interpretable.
- **Authenticated variables' timestamps**: `GetVariable` does not
  return them.
- **Whether db's certificate is the owner's**: the digest covers it;
  parsing X.509 in a provider would add code where a hash suffices.

## 8 Pitfalls

Each with its source: *(code)*, *(man)*, *(spec)*, or *(docs)* for
this repository's own documents.

### 8.1 Reading

- **Not root, no variables.** `efivar --list` as a user: "Permission
  denied"; `efibootmgr`: "must be run as root" (3.1, observed in a
  bhyve guest). `stage site mk` without sudo stops with "cannot read
  PK/KEK/db" (tutorial 12). Under sudo, name the database with
  `ELEBAKE_BASE`: root's home would find another one *(docs)*.
- **No efirt, no variables.** efibootmgr(8) requires efirt(9);
  efidev(4) names the tunable `efi.rt.disabled` *(man)*. A kernel
  without `EFIRT` boots fine and every runtime provider reads nothing.
- **The operating system sees fewer variables than the loader.** On
  the reference machine twenty of 117 non-volatile variables are
  NV+BS without RT (tutorial 18). A comparison of `efivar --list`
  with the loader's list must expect that difference.
- **Only root reads `loader.trust.*`** in the running kenv
  (mac_bootlock, tutorial 18). `kenv | grep loader.trust` as a user is
  empty and looks like a loader without gates.

### 8.2 The state bytes

- **SecureBoot is 0 in Setup Mode, whatever the setup screen shows.**
  The switch in the setup is a request; the variable is the result,
  and without a PK the result is 0 *(spec)*. Read the variable.
- **Volatile state cannot enter the set.** `measure_efivars` skips
  everything without NV (`local/measure_platform.c:513`). SecureBoot,
  SetupMode, AuditMode, DeployedMode, BootCurrent, VendorKeys need a
  provider each or stay unmeasured *(code)*.
- **A missing state variable is not a 0.** `read_u8` demands exactly
  one byte; otherwise the measurement is absent, and an armed claim
  with nothing measured fails *(code)*. libsecureboot, by contrast,
  takes a missing SetupMode as 0. Two readers, two conventions.
- **These bytes are the firmware's word.** A modified firmware reports
  what it likes. They are bound to something harder only through the
  PCR bank (PCR 7 carries the firmware's own measurement of the Secure
  Boot policy *(spec)*; workflow `pcr-learn`).

### 8.3 The key digest

- **dbx is not in it** *(code)*. A revocation update does not move
  `keys`; neither does a revocation rollback. That is the claim
  `revocations` (6.7).
- **A db update moves it.** Anything that appends a certificate to db
  (a vendor's CA rollover delivered by a firmware update or by another
  operating system holding a KEK-signed update) changes the digest.
  On a machine whose KEK holds only the owner's key nobody else can
  sign such a write *(spec)*.
- **The loader and site mk disagree on a partial store.** The provider
  is present when at least one of PK, KEK, db was read and hashes what
  it got; site mk refuses unless all three are non-empty *(code)*. In
  Setup Mode (no PK) the loader still produces a digest, over KEK and
  db: the claim fails, which is right, but the published value is not
  one site mk would ever compute.
- **The three values are hashed without separators** *(code)*. The
  byte counts in `keys.bytes` are what tells a shifted boundary apart;
  bind `diagnose_keys` with the claim, as the reference does.
- **site mk's cross-check is bound to the gate name `bootlock`**
  *(code: `kenv loader.trust.bootlock.keys.sha256`)*. With another
  gate name, or without root, the kenv read is empty and the
  comparison is silently skipped.
- **Firmware updates and "restore factory keys".** Either may replace
  PK, KEK and db by the vendor defaults or drop into Setup Mode
  *(spec; vendor behaviour varies)*. `keys`, `setupmode` and often
  `secureboot` fall together; earlboot's `measure_setup_factory`
  recognises the pair Secure Boot off and Setup Mode on as the factory
  state (ARSENAL 7.2).
- **Writing key stores is not efivar's job.** PK, KEK, db and dbx take
  a write only with a time-based authentication descriptor whose
  timestamp is newer than the stored one *(spec)*; efivar(8) documents
  no option that builds one *(man)*. A replayed older signed update is
  refused for the same reason.

### 8.4 Boot entries and the marker

- **The firmware rewrites entries.** After a boot from another medium
  the firmware of the reference machine shortens the entry and the
  token is gone (`local/elvbootd/measure.sh:16`, the note
  `_stage_marker_nvram2` prints). `BootMarker` falls at the next boot.
  That is the claim working; the repair is `stage marker write <stage>
  restore`, or `marker_heal_act` at shutdown.
- **Cleared NVRAM takes everything at once**: boot entries, marker,
  `ElvRecord`. `measure_marker_kept` names a CMOS battery pull as one
  cause *(code comment)*.
- **Other operating systems and installers** put their own entry first
  in BootOrder and may reorder at every update. A set containing
  `8be4df61/BootOrder` falls then; decide whether that is a tell you
  want.
- **Duplicate entries.** The firmware may recreate an entry for the
  same file (removable media, fallback path). It has the same path
  and no token. `efibootmgr -v` shows both; BootCurrent says which one
  ran.
- **site mk reads the current boot.** `stage site mk origin` follows
  BootCurrent *(code)*. Run from a rescue boot or another medium, it
  compiles that medium's partition into the loader.
- **ASCII or UCS-2.** `efi_main` decides by one test: size equals
  `strlen` plus one means ASCII, anything else UCS-2 *(code)*. elebake
  writes the marker as ASCII bytes with one NUL, which meets the test.
  A tool that appends its own text behind it, in UCS-2 or with a
  second NUL, breaks the test and the token becomes garbage.
- **The marker write replaces the optional data.** The surgery copies
  the entry up to the optional data's offset and appends `RC <token>`
  *(code)*: whatever the entry carried there before is gone from
  NVRAM. The original entry is in the stage's `backup/`, once.
- **Tokens are split at white space and capped.** No quoting; a token
  is converted into a 128-byte buffer before hashing
  (`measure_marker`) *(code)*. The generated token is 32 characters.
- **site mk takes the last word** of the optional data, the loader
  matches any word *(code)*. Text appended after the marker makes site
  mk hash the wrong word.
- **The token is readable by root** (`Boot####` has RT). The marker
  does not survive a root compromise of the running system as a
  secret; rotate it after one (`stage marker rotate`).
- **Options in the entry do nothing.** An elvboot loader discards the
  load options after `PHASE_BOOT` and never reads LoaderEnv or
  NextLoaderEnv *(code)*. `efibootmgr -e` and `-k` therefore do not
  reach this loader.
- **BootNext leaves no trace for the loader** *(spec)*. See 7.3, 7.4.

### 8.5 The set

- **A moving member breaks the digest at every boot.** Record first,
  decide after: import several boots, take what is `same`
  (tutorial 18, workflow `inventory-drop`).
- **A new variable does not move the set's digest**; the digest runs
  over members only. That is what `EfiVarsForeign` is for, and it
  measures nothing while the set is empty (`measure_efivars_foreign`
  returns absent) *(code)*.
- **Limits.** 400 variables (`EFIVARS_MAX`); beyond that, or when the
  enumeration breaks off, the inventory is incomplete and "claims
  nothing": the measurement is absent, an armed claim fails. In an
  identity a name is cut at 40 characters, every character outside
  letters, digits, `_`, `.`, `-` becomes `_`, and of the GUID only the
  first 32 bits appear. Two variables that come out alike are told
  apart by an ordinal in the order of enumeration (`~2`); the member's
  digest carries the whole GUID and the whole name *(code)*.
- **Attributes are part of a member.** A variable deleted and written
  again with other attributes moves the set although its value is the
  same; `stage inventory show` says `ATTRS` *(code)*.
- **A list leaf is at most 200 characters** because the kernel drops
  longer loader strings (`LIST_CHUNK`) *(code)*; the lists span many
  numbered leaves.
- **A member that vanished is hashed as missing**, not skipped
  *(code)*: deleting a variable moves the digest, as it should.

### 8.6 Writing, wear and space

- **The loader writes NVRAM at every boot**: `ElvRecord`, and
  `ElvAppraisal` where `record_act` is bound *(code)*. Variable stores
  are small flash regions with garbage collection *(spec)*; a store
  the firmware reports full refuses writes. `record_var_set` returns
  false then and the loader goes on; by the record's logic the next
  boot finds a record one boot old and `CounterStep` falls (an
  inference from the code, not an observed case).
- **Changed attributes need a delete.** A variable that exists with
  other attributes refuses the write with `EFI_INVALID_PARAMETER`;
  `record_var_set` deletes and writes again, once
  (`local/record.c:511`) *(code)*. A hand-written `efivar --write` to
  an existing variable can meet the same refusal.
- **Every compiled expectation costs a build and a PCR round**
  (ARSENAL 4). Keys, marker and origin are compiled; a marker rotation
  is therefore a rebuild.
- **`efivar --write` replaces the whole value** from standard input
  *(man)*. The tool's marker surgery reads, edits and writes in one
  privileged run and keeps the original; a hand edit should do the
  same.

### 8.7 bhyve guests

- A guest's firmware is the hypervisor's: here `smbios.bios.vendor`
  is `BHYVE`, `efi-version` 2.70 (observed). Its variable store is
  whatever the host attached; without a persistent one, non-volatile
  variables do not survive the guest's power-off, and boot entries,
  marker and `ElvRecord` with them (the author's knowledge of bhyve,
  not verified here).
- Secure Boot state in a guest is the host's choice. Expect SetupMode
  1 or the state variables to be absent; `secureboot` and `setupmode`
  then fail or are absent as 8.2 describes.
- `BoardIdentity` hashes an SMBIOS string the host configures; the
  loader's and site mk's placeholder lists (`board_serial`,
  `template/tbl/board-placeholders.tbl`) decide whether it counts.
- A guest is good for learning the commands of section 3 and for the
  mechanics of section 6. Its values say nothing about the hardware
  the stage is meant for; never run `stage site mk` for a hardware
  stage inside a guest.

### 8.8 Learning

- **Learning bakes in what is there** (help of `stage baseline learn`
  and `stage kenv learn`). Section 3.4 comes before section 6 for that
  reason.
- **A fall you do not understand is not relearned** (ARSENAL 7.2).
  For this chapter's claims the legitimate causes are few: you
  enrolled keys, you rotated the marker, you booted another medium,
  you updated the firmware, you changed a setup switch.

## 9 Checklist: from zero to armed gates

Investigate (root shell, nothing written):

1. `sysctl machdep.bootmethod` says UEFI; `/dev/efi` exists.
2. `efivar --list`: every namespace attributed.
3. SecureBoot is 1, SetupMode is 0; on firmware 2.5 or later note
   AuditMode and DeployedMode.
4. Byte counts of PK, KEK, db, dbx noted; the keys are yours.
5. `efibootmgr -v`: one entry for this loader, first in BootOrder,
   equal to BootCurrent; its partition UUID equals the ESP's `rawuuid`.
6. Nothing surprising left. Otherwise stop.

Declare (records, no privilege):

7. Expectations and claims for `secureboot` and `setupmode` (6.1).
8. Macros, expectations and claims for `keys`, `marker`, `board`, and
   `origin` if wanted (6.2 to 6.4).
9. Gate `bootlock`, policy `guard-bootlock`, the binding in
   `PHASE_BOOT`; `elebake stage foundation check <stage>` (6.5).

Provision (root):

10. `elebake stage marker <stage> <BootXXXX> <file> | sudo sh`.
11. `sudo ELEBAKE_BASE=... elebake stage site mk <stage>`; read the
    report: a keys line, a marker line, an origin line, no "stays
    asleep" note you did not expect.

Build and boot:

12. `elebake stage make <stage>`, `elebake stage push <stage> b`.
13. Boot. `sudo kenv | grep loader.trust.bootlock`: `failed` empty,
    `skipped` empty.
14. `elebake stage require <stage>`: nothing `MISSING`.

Widen (after three or more boots with elvbootd's `inventory_record_act`
bound, workflow `boot-snapshots`):

15. `elebake stage inventory import <stage>`, `show <stage> efivars`.
16. Take the members: at least BootOrder, your `Boot####`, ConIn,
    ConOut, the vendor's setup storage (not dbx: it gets its own
    claim, 17); `adopt` for the rest that
    holds still.
17. Bind `efivars-foreign` and the firmware counter claims (workflow
    `time-anchor`), and `revocations` (workflow `revocations-learn`).
18. `stage site mk`, `stage make`, `stage push`; then `pcr-learn`: the
    new loader moved the PCR bank.

Keep:

19. The marker's value file stays root's; `stage marker install` for
    the heal at shutdown.
20. After every deliberate change (keys, firmware, setup, entry): the
    claim falls once, you know why, then the matching workflow
    (`baseline-relearn`, `inventory-drop`, `pcr-learn`).

## 10 Where code and documents differ

Found while writing this chapter; the code is described above.

- **Where the platform providers live.** `measure_secureboot`,
  `measure_setupmode`, `measure_keys`, `measure_marker`,
  `measure_origin` are in `measurement.c`; `measure_platform.c` holds
  the inventory (images, ACPI, variables, PCI). The header comment of
  `measurement.h` says so; the arsenal's grouping under "Platform"
  can be read otherwise.
- **`LoadOrigin` has site mk support and no records.**
  `stage site mk origin` writes `LOADER_TRUST_ORIGIN_DIGEST`, but
  neither [example-dump.sh](example-dump.sh) nor a workflow adds the
  macro, expectation or claim (6.4).
