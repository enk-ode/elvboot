# The platform as the firmware describes it

*SMBIOS, ACPI, the UEFI tables, the TPM and time: from the first look on
a running host to a loader that measures them.*

[TUTORIAL.md](TUTORIAL.md) tells how a stage was built, in the order it
happened; [ARSENAL.md](ARSENAL.md) lists what exists. This chapter is a
third cut: one layer of the machine, from the ground up. It starts where
an owner starts -- at a shell on a running FreeBSD host, asking "what
does this board say about itself?" -- and ends at a loader that asks
the same question on every boot and compares the answer with what the
owner declared.

Two sibling chapters cover the neighbours and are not repeated here:
TUTORIAL_HW_EFI.md (UEFI variables, Secure Boot, the boot entries) and
TUTORIAL_HW_DISK.md (disks, GPT, GELI headers).

Contents: [1 Scope](#1-what-this-chapter-covers-and-what-you-need) ·
[2 SMBIOS](#2-smbios-who-the-board-says-it-is) ·
[3 ACPI](#3-acpi-how-the-board-says-it-works) ·
[4 UEFI tables](#4-the-uefi-system-table-and-its-configuration-tables) ·
[5 TPM](#5-the-tpm-what-the-firmware-measured-before-us) ·
[6 Time](#6-time-three-clocks-and-one-liar) ·
[7 The list](#7-everything-a-loader-could-measure-by-value) ·
[8 Pitfalls](#8-pitfalls-consolidated) ·
[9 Checklist](#9-checklist-from-zero-to-armed-gates)

## 1 What this chapter covers and what you need

### 1.1 The subject

Before the loader runs its first instruction the firmware has written a
description of the machine into memory and into a chip:

- **SMBIOS**: who the board is (maker, product, serial, UUID, firmware
  version).
- **ACPI**: how the board works (interrupts, power, devices, and
  several kilobytes of byte code the kernel will execute).
- **UEFI system table and configuration tables**: where all of the above
  is found, the firmware's own vendor and revision, the memory map.
- **TPM**: a digest chain over what the firmware executed and
  configured, in registers nobody can set, plus a clock and counters
  nobody can turn back.
- **Time**: a battery-backed clock anyone with the setup can set.

All five are *the firmware's word*. A measurement of them proves that
the firmware says the same thing as last time; it proves that the
hardware is the same only as far as the firmware is honest. The TPM is
the one part that is not just a word: its registers are extended by
each stage before the next one runs. Section 5 leans on that.

### 1.2 The shape of every part

Each part below has the same six steps:

- (a) the ground: what the thing is,
- (b) investigating on the host,
- (c) what the loader can see and how the code reads it,
- (d) what elvboot measures today: function, file, label, claim,
- (e) what is not measured, and how one would add it -- always marked
  **Proposal**; nothing under that heading exists,
- (f) pitfalls.

### 1.3 Where the code is

The measuring code lives in the FreeBSD fork, not in this repository
(ARSENAL, rule one). Paths below are relative to the fork's
`stand/efi/loader/local/` unless they start with `stand/` or `sys/`:

- `measurement.h` -- the catalog: every `measure_*` and `diagnose_*`
  is declared there, with its assumption in the comment.
- `measurement.c` -- firmware state, key store, board, marker.
- `measure_platform.c` -- loaded images, ACPI tables, EFI variables,
  PCI devices.
- `measure_record.c` -- the record's anchors, TPM, PCR bank, the time
  anchors, the hour window.
- `measure_time.c`, `clock.c` -- boot duration, prompt dwell, RTC
  against cycle counter.
- `tpm.c`, `tpm_keyfile.c` -- the TPM client and the sealed key file.
- `record.c` -- the NVRAM record, the anchor index, the cap.
- `catalog.tbl` -- how elebake finds a name in these files.
- `earlboot/measure.sh`, `elvbootd/measure.sh` -- the userland twins.

`elebake stage measure <stage> loader` prints the catalog of the
checkout your stage points to. The checkout wins over this text.

### 1.4 What you need

- A FreeBSD host booted through UEFI (`sysctl machdep.bootmethod`
  says `UEFI`).
- Root for most of the reading: `/dev/efi`, `/dev/mem`, `/dev/tpm0`
  and every `loader.trust.*` kenv leaf are root's.
- `acpidump(8)` and `acpiconf(8)`: part of the base system, but a
  separate package on a host installed from base packages. On the
  machine this chapter was written on they are not installed; their
  options below are quoted from the manual pages in the fork's source
  tree (`usr.sbin/acpi/acpidump/acpidump.8`, `acpiconf.8`).
- `tpm2-tools` (a port; `tpm2_pcrread`, `tpm2_getcap`,
  `tpm2_nvreadpublic`, `tpm2_readclock`, `tpm2_eventlog`) and the
  kernel's TPM driver loaded.
- `dmidecode` (a port, `sysutils/dmidecode`) if you want the SMBIOS
  structures decoded; not installed here, and not needed for anything
  elvboot does.

### 1.5 About the output blocks

Every block of output below is one of three things and says which:

- **from a bhyve guest**: a command run for this chapter, in a bhyve
  virtual machine, unprivileged. A guest shows the mechanism, not a
  real board: its SMBIOS says `BHYVE`, it has no TPM.
- **from TUTORIAL.md section n**: copied from the recorded walk on the
  reference machine.
- **illustrative**: shape only, values invented.

Digests and serials of real machines are redacted, as everywhere in
these documents.

## 2 SMBIOS: who the board says it is

### 2.1 The ground

SMBIOS (the older name is DMI) is a table of typed structures the
firmware builds at every boot. It is data, not code, and it is not
signed.

**Entry points.** Two generations exist side by side:

- SMBIOS 2.x: a 31-byte entry point with the anchor `_SM_` and an
  intermediate anchor `_DMI_`; 32-bit table address, 16-bit total
  length.
- SMBIOS 3.x: a 24-byte entry point with the anchor `_SM3_`; 64-bit
  table address, a *maximum* size instead of an exact one and no
  structure count.

On a legacy BIOS the entry point is found by scanning the segment at
0xF0000. On UEFI it is found in the EFI configuration table under one
of two GUIDs (both quoted in the comment at the top of
`stand/libsa/smbios.c`):

- `eb9d2d31-2d88-11d3-9a16-0090273fc14d` -- SMBIOS 2.x
- `f2fd1544-9794-4a2c-992e-e5bbcf20e394` -- SMBIOS 3.x

A firmware may publish both; they then describe the same structure
table.

**Structures.** Each structure has a 4-byte header (type, length,
handle), a formatted area, and a string set: NUL-terminated strings,
the set closed by a second NUL. A field in the formatted area that
means "a string" holds the 1-based *number* of the string. The types
that identify a machine:

- **0, BIOS**: vendor, version, release date, the BIOS and the
  embedded controller revision.
- **1, System**: manufacturer, product, version, serial number, the
  UUID, SKU, family.
- **2, Baseboard**: manufacturer, product, version, serial, asset tag,
  location in chassis.
- **3, Chassis**: manufacturer, type, version, serial, asset tag.
- **4, Processor**: socket, family, the CPUID signature, version
  string, core and thread counts.
- **17, Memory device**: one per slot: size, speed, manufacturer,
  serial and part number of the module.
- **43, TPM device**: vendor ID, specification version, firmware
  version, the characteristics bits.
- **127**: end of table.

### 2.2 Investigating on the host

The FreeBSD loader decodes the table once and hands the result to the
kernel as kenv variables. No tool is needed and no root:

```
$ kenv | grep smbios
```

From a bhyve guest (the UUID redacted):

```
hint.smbios.0.mem="0xbfbd0000"
smbios.bios.reldate="10/17/2021"
smbios.bios.revision="0.0"
smbios.bios.vendor="BHYVE"
smbios.bios.version="14.0"
smbios.chassis.maker="FreeBSD"
smbios.chassis.serial="None"
smbios.chassis.tag="None"
smbios.chassis.type="Unknown"
smbios.chassis.version="1.0"
smbios.entry_point_type="v2.1 (32-bit)"
smbios.memory.enabled="16777216"
smbios.planar.location="None"
smbios.planar.maker="FreeBSD"
smbios.planar.product="BHYVE"
smbios.planar.serial="None"
smbios.planar.tag="None"
smbios.planar.version="1.0"
smbios.processor.version=" "
smbios.socket.enabled="1"
smbios.socket.populated="1"
smbios.system.family="Virtual Machine"
smbios.system.maker="FreeBSD"
smbios.system.product="BHYVE"
smbios.system.serial="None"
smbios.system.sku="None"
smbios.system.uuid="[redacted]"
smbios.system.version="1.0"
smbios.version="2.8"
```

That list is also the complete set of names `stand/libsa/smbios.c`
sets (28 `smbios.*` names in the fork's source; `planar` is the
baseboard, `socket` and `processor` come from type 4, `memory.enabled`
is the sum over type 17 in kilobytes).

Read three things off it before going further:

- **Which fields are real.** Here both serials say `None`; only the
  UUID identifies this machine. On a consumer board expect
  `Default string` or `To Be Filled By O.E.M.` in the same places.
- **`smbios.entry_point_type` and `smbios.version`.** They decide the
  UUID byte order (2.6).
- **`hint.smbios.0.mem`.** The address of the entry point, set by
  `efi_smbios_detect()`: the kernel's smbios driver takes it from
  there.

Around it:

- `sysctl kern.hostuuid` -- the host UUID. `rc.d/hostid` takes it from
  `kenv -q smbios.system.uuid` when that is a valid UUID and stores it
  in `/etc/hostid`; from then on the file wins. The sysctl is
  therefore *not* evidence of what SMBIOS says today.
- `sysctl hw.model hw.ncpu hw.physmem hw.machine` -- what the kernel
  found, independent of SMBIOS. A CPU string that disagrees with
  `smbios.processor.version` is a finding.
- `sysctl kern.vm_guest hw.hv_vendor` -- says whether you are looking
  at a virtual board at all.
- `dmidecode` (port) decodes every structure, including the ones the
  loader ignores (17, 43). `dmidecode -t 1` prints the system
  structure; it reads `/dev/mem`, so it needs root.

### 2.3 What the loader sees, and how the code reads it

The path, all stock FreeBSD:

- `efi_smbios_detect()` in `stand/efi/loader/main.c` walks
  `ST->ConfigurationTable`. A 3.x entry is parsed at once and ends the
  search; a 2.x entry is remembered and parsed only if no 3.x one
  succeeded.
- `smbios_detect()` in `stand/libsa/smbios.c` checks anchor and
  checksum, then walks the structures and calls `setenv()` for each
  field it knows.
- `smbios_setuuid()` in the same file formats the UUID. It sets
  nothing when the sixteen bytes are all zero or all 0xFF ("not
  present", "not set").

After that the SMBIOS data is *loader environment*: ordinary
variables, readable with `getenv()`, shown by `show` at the loader
prompt, changeable by `set`.

### 2.4 What elvboot measures today

One measurement:

- **Function** `measure_board()`, file `measurement.c`.
- **Label** `BoardIdentity`, type sha256.
- **Value**: the sha256 over one string, chosen by `board_serial()` in
  the same file: the first of `smbios.system.uuid`,
  `smbios.planar.serial`, `smbios.system.serial` that is set, not
  empty and not a vendor placeholder. No usable field: the measurement
  is absent.
- **Placeholders** (exact, case-sensitive comparison): `Not
  Applicable`, `Not Specified`, `None`, `N/A`, `Default string`, `To
  Be Filled By O.E.M.`, `System Serial Number`, `Unknown`, `0`.
- **Expectation**: compiled in. The macro record `BOARD_DIGEST`
  (`elebake macro add BOARD_DIGEST sha256 BoardIdentity`) gives the
  guard `LOADER_TRUST_BOARD_DIGEST` and the defined name
  `BOARD_EXPECTED` (TUTORIAL 9).
- **Claim** `board` in gate `bootlock`, `PHASE_BOOT`; its publish leaf
  is `board.sha256`, so the measured digest shows as
  `loader.trust.bootlock.board.sha256`.
- **Where the expectation comes from**: `elebake stage site mk
  <stage>`. Its act (help block in `include/stage.sh`) reads the same
  three kenv variables in the same order on the running host, skips
  the placeholders listed in `template/tbl/board-placeholders.tbl`,
  hashes, compares with what the loader published and prints the
  `-DLOADER_TRUST_BOARD_DIGEST=...` line. No identity, or a
  disagreement with the loader's published value, fails.

From TUTORIAL.md section 9, the gate as it is rendered:

```
# GATE_DEFINE(bootlock,
#     CLAIM(measure_secureboot, NULL, NULL, MEASUREMENT_BYTE("SecureBoot", 1)),
#     CLAIM(measure_setupmode, NULL, NULL, MEASUREMENT_BYTE("SetupMode", 0)),
#     CLAIM(measure_marker, diagnose_marker, NULL, MARKER_EXPECTED),
#     CLAIM(measure_board, NULL, "board.sha256", BOARD_EXPECTED),
#     CLAIM(measure_keys, diagnose_keys, "keys.sha256", KEYS_EXPECTED));
```

A fall of `board` means: another board, or the identity was rewritten.
After a deliberate replacement: `stage site mk`, then the workflow
`rebuild` (ARSENAL 7.2).

The comment in `measurement.h` says "sha256 of the board serial". The
code is more precise, as ARSENAL 3.1 states it, and the order matters:
on every board with a real UUID the *system UUID* is what is hashed;
the serials are fallbacks.

### 2.5 What is not measured, and how to add it

Not measured today: everything else in the table. In particular the
firmware version (type 0), maker and product (types 1 and 2), the
chassis, the processor, the memory modules, the TPM structure.

How any new loader measurement is born (the same five steps for every
proposal in this chapter):

1. Write `struct measurement measure_<x>(int argc, CHAR16 *argv[])`
   in one of the `measure_*.c` files. It fills `.name` (the label),
   `.type` (`MEAS_BYTE` or `MEAS_SHA256`) and sets `.present` only
   when it really measured. Absent is a statement: an armed claim
   without a measurement fails (`claim.h`).
2. Declare it in `measurement.h` with a comment that says what it
   assumes. `catalog.tbl` finds a loader measurement by the pattern
   `struct measurement <name>(` in that header; nothing else registers
   it. A new source file also goes into `SRCS` of
   `stand/efi/loader/Makefile`.
3. Optionally a `void diagnose_<x>(int, CHAR16 *[], struct diagnosis
   *)` that sets `d->leaf` and `d->text` for the readable evidence.
4. Records in the database: `elebake macro add` (for a compiled
   digest), `expectation add`, `claim add`, `gate claim add`; then
   `elebake stage foundation check <stage>`.
5. A value: `stage site mk` for what userland can compute, `stage
   baseline learn` or `stage kenv learn` for what only a boot can
   show.

**Proposal: FirmwareVersion.** A measurement `measure_firmware_version`
in `measurement.c`: sha256 over `smbios.bios.vendor`,
`smbios.bios.version`, `smbios.bios.reldate` and
`smbios.bios.revision`, each followed by a NUL, plus the system
table's vendor and revision (section 4). Label `FirmwareVersion`. The
value is computable in userland from the same kenv variables, so it
fits the `site mk` pattern of `measure_board` exactly. What it would
say that `PcrBank` does not: *which* thing changed. PCR 0 moves on a
firmware update and tells nothing more; a `FirmwareVersion` fall
beside it says "the firmware says it is another version", and a PCR 0
fall *without* it says "the code changed and the version string did
not" -- the more interesting finding.

**Proposal: PlatformModel.** sha256 over `smbios.system.maker`,
`smbios.system.product`, `smbios.planar.maker`,
`smbios.planar.product`. Low value by itself (it is the same for
every unit of the model), useful as a second, independent field for
boards whose only identity is a UUID.

**Proposal: an SMBIOS inventory.** Hash every structure separately and
publish the list the way `measure_acpi` does (3.4): identity
`<type>/<handle>`, length, 8-hex digest, under
`loader.trust.list.smbios.<n>`, and claim a *set*. This would bring in
types 4, 17 and 43 -- a swapped memory module, a changed CPU, another
TPM. It needs more than a function: `stage inventory` accepts exactly
three kinds today (`acpi`, `efivars`, `images`; help block of `stage
inventory kind valid` in `include/inventory.sh`), and
`inventory_record_act` would have to file a fourth list. Expect moving
members: some firmware keeps live values (wake-up type in type 1, the
boot status in type 32) in the table.

### 2.6 Pitfalls

- **The UUID's byte order.** The first three fields of the UUID are
  stored little-endian by every firmware since SMBIOS 2.6, and
  big-endian by convention before. `smbios_setuuid()` decides by the
  SMBIOS version: below 2.6 network order, from 2.6 on little-endian,
  unless the loader was built with `SMBIOS_LITTLE_ENDIAN_UUID` or
  `SMBIOS_NETWORK_ENDIAN_UUID`. A tool that reads the raw bytes, or a
  sticker on the case, can show the first three groups byte-swapped.
  elvboot is consistent with itself because both sides read the
  *loader's* text; do not paste a UUID from another source into a
  baseline.
- **Placeholders are matched exactly.** `To Be Filled By O.E.M.` is
  on the list; `To be filled by O.E.M.` in another capitalisation is
  not, and neither is a serial of spaces or `123456789`. Such a board
  gets a `BoardIdentity` that every unit of the model shares. Look at
  the three fields yourself before trusting the claim.
- **The list exists twice.** Once in C (`board_serial()`), once in
  `template/tbl/board-placeholders.tbl` for `site mk`. They agree
  today, nine entries each. A placeholder added to one only makes the
  loader and `site mk` pick different fields, and `site mk` then
  fails on the disagreement -- loudly, which is the design, but know
  where to look.
- **A UUID is not a secret and not hardware.** It is bytes in the
  firmware's flash. `measurement.h` states the assumption: rewriting
  it means opening the case. Vendors ship DMI editing tools for
  service; on a board where such a tool runs from a booted system the
  assumption does not hold, and `BoardIdentity` proves "the firmware
  still says the same", no more.
- **The measurement reads the environment, not the table.** After the
  interactive window a `set smbios.system.uuid=...` at the loader
  prompt would change what `getenv()` returns. The reference machine
  binds `board` in `PHASE_BOOT`, before any prompt; keep it there. A
  `board` claim bound into `PHASE_KERNEL` measures what the person at
  the prompt left.
- **A cloned virtual machine keeps or changes its UUID** as the
  hypervisor decides. For a guest, `BoardIdentity` is the
  hypervisor's configuration.
- **`kern.hostuuid` lags.** See 2.2: it is `/etc/hostid`.

## 3 ACPI: how the board says it works

### 3.1 The ground

ACPI is a set of tables in memory, each with a 36-byte header:
signature (4 characters), length, revision, checksum, OEM ID (6), OEM
table ID (8), OEM revision, creator ID, creator revision.

**The way in.** The RSDP ("RSD PTR ") is found in the EFI
configuration table (GUIDs in section 4). Revision 2 and later carry
the 64-bit address of the XSDT; the older RSDT has 32-bit entries.
XSDT and RSDT are arrays of pointers to the other tables. Two tables
are *not* in that array: the FADT points to the **DSDT** and to the
**FACS**.

**The table set**, by what a change in each would mean:

- `FACP` (the FADT): fixed hardware -- the ACPI registers, the SCI
  interrupt, the SMI command port, the reset register, the boot
  architecture flags, pointers to DSDT and FACS.
- `DSDT`: the main AML byte code. The kernel's interpreter executes
  it with full access to memory, I/O ports and PCI configuration
  space. Whoever writes the DSDT writes kernel-privileged code.
- `SSDT`: more AML, usually many (thirty on the reference machine),
  told apart by their OEM table ID: CPU power states, the graphics
  switch, USB ports, Thunderbolt, the TPM's physical-presence methods.
- `FACS`: firmware control structure, no standard header checksum:
  waking vector, global lock, a hardware signature the firmware
  computes so that a resume from disk notices a changed configuration.
- `APIC` (the MADT): processors and interrupt controllers.
- `MCFG`: where PCI Express configuration space is mapped.
- `HPET`: the high precision event timer.
- `DMAR` (Intel) or `IVRS` (AMD): the DMA remapping units. The table
  disappears when VT-d or AMD-Vi is switched off in the setup -- a
  missing `DMAR` is a DMA protection that is gone.
- `TPM2` (and the older `TCPA`): how to reach the TPM (start method,
  control area) and, in later revisions, where the firmware's event
  log lies.
- `BGRT`: the boot logo: an address, an offset on screen, a status
  bit that says whether it was drawn.
- `FPDT`: firmware performance data: pointers to records with this
  boot's timestamps.
- `WSMT`: flags by which the firmware asserts properties of its SMM
  code.
- `UEFI`: a vendor table, often the SMM communication buffer.
- `SLIC`, `MSDM`: Windows licensing; `MSDM` holds a product key and is
  unique per machine.
- `DBG2`, `SPCR`: the debug port and the serial console the firmware
  used.
- `PHAT`: the platform health assessment: moves on every boot on the
  reference machine (TUTORIAL 18).

### 3.2 Investigating on the host

The loader hands the kernel the root pointer:

```
$ kenv | grep '^acpi\.'
```

From a bhyve guest:

```
acpi.oem="BHYVE "
acpi.revision="2"
acpi.rsdp="0x00000000bfbfa014"
acpi.rsdt="0x00000000bfbf9074"
acpi.xsdt="0x00000000bfbf90e8"
acpi.xsdt_length="36"
```

These six are set by `acpi_detect()` in `stand/efi/loader/main.c`.
Note `acpi.xsdt_length`: the code fills it from the RSDP's own
`Length` field, so the 36 is the size of the RSDP, not of the XSDT.

The tables themselves, with `acpidump(8)` as root (it reads
`/dev/mem`; options from the manual page in the source tree, the tool
is not installed here):

- `acpidump -t` -- "Dump the contents of the various fixed tables":
  every table except DSDT and SSDT; a handful decoded in detail
  (among them FACP, MADT, MCFG, HPET, DMAR, IVRS, TCPA, TPM2, SPCR),
  the rest by header only. This is the inventory: one header per
  table, with signature, length and OEM table ID.
- `acpidump -d` -- concatenates DSDT and SSDTs into one image and
  disassembles it to ASL with `iasl(8)`, on stdout.
- `acpidump -s` -- disassembles each of DSDT and SSDTs separately,
  which avoids iasl's errors on the concatenated image.
- `acpidump -dt` -- both: fixed tables and the disassembly.
- `acpidump -T <name>` -- one table by its 4-character signature.
- `acpidump -o <file>` -- stores the DSDT data block in a file;
  `-f <file>` reads it back instead of physical memory (then without
  `-t`).

A first investigation, to keep (as root, to a place only you read):

```
# acpidump -t  > acpi-tables.txt
# acpidump -s  > acpi-aml.asl
# acpidump -o acpi-dsdt.aml
```

`acpiconf(8)` is not an inventory tool. Its manual page lists `-h`,
`-i batt`, `-k ack` and `-s type`: battery state and sleep. Useful
here only as `acpiconf -i 0`, to see that the AML the kernel runs
answers.

`sysctl hw.acpi` shows what the kernel made of the tables;
`sysctl machdep.acpi_root` is the RSDP's address as the kernel took
it.

Do the exercise twice: once now, once after changing one harmless
setup option. `diff` on the two `acpi-tables.txt` shows which tables
your firmware regenerates from settings -- knowledge you need before
arming a claim.

### 3.3 What the loader sees, and how the code reads it

Before `ExitBootServices` all table memory is readable by plain
pointer. `efi_get_table()` (`stand/efi/libefi/libefi.c`) returns the
vendor table for a GUID; `measure_acpi()` uses it:

- RSDP from the ACPI 2.0 GUID, else from the ACPI 1.0 GUID; the
  signature `RSD PTR ` is checked.
- Revision 2 or later with a non-zero XSDT address: the XSDT's
  entries, 8 bytes each. Otherwise the RSDT's, 4 bytes each.
- Per entry `acpi_table_note()`: length from header bytes 4 to 7
  (refused below 36 or above 16 MiB), the identity from
  `acpi_item_id()`, the digest over exactly `Length` bytes.
- Behind an entry with the signature `FACP`, the DSDT
  (`fadt_dsdt()`): the 64-bit `X_DSDT` at offset 140 when the table
  reaches that far and the field is non-zero, else the 32-bit `DSDT`
  at offset 40. The kernel chooses the same way (ACPICA,
  `AcpiTbSelectAddress`).
- A second table of one identity gets an ordinal in the order of the
  walk: `SSDT/CpuPm`, `SSDT/CpuPm~2` (`item_unique()`, shared with
  the image inventory).
- More than 96 tables (`ACPI_MAX`): the measurement is absent.

The identity is `<signature>/<OEM table id>`: header bytes 0 to 3 and
16 to 23, trailing blanks dropped, anything outside `[A-Za-z0-9_.-]`
as `_`, an empty ID as `-`. Examples as they appear in the existing
texts and tests: `FACP/ARL`, `SSDT/SaSsdt`, `PHAT/-`.

### 3.4 What elvboot measures today

- **Function** `measure_acpi()`, file `measure_platform.c`.
- **Label** `AcpiTables`, type sha256.
- **Value**: a digest over a *set*, not over everything. The stage
  names the members in the macro `LOADER_TRUST_ACPI_SET`
  (comma-separated identities, sorted). `set_digest()` hashes, in the
  set's order, each member's table digest; a member the firmware no
  longer shows is hashed as the text `missing:<id>`. A table outside
  the set cannot move the value. An empty set: the measurement is
  absent and the claim skips.
- **The lists**: every table the walk finds, member or not, is
  published as `<id>:<length>:<8 hex of its digest>`, comma-joined in
  chunks of at most 200 characters, as `loader.trust.list.acpi.0`,
  `.1`, ...; and `loader.trust.list.acpi.set` says
  `members=<n>,missing=<m>`.
- **Claim** `acpi` in the gate `inventory` (ARSENAL 6.1; the gate and
  its policy `watch-inventory` are named in the article
  the-signed-report, which shows the claim with the expectation
  `macro - ACPI_EXPECTED`).
- **Commands**: `elebake stage inventory import <stage>` (root's
  per-boot lists into the stage; elvbootd's `inventory_record_act`
  files them), `stage inventory show <stage> acpi` (side by side:
  which entries are the same across boots), `add`, `adopt` (everything
  that held across all imported boots; needs at least two records),
  `drop`, `list`, and `stage inventory make`, which renders
  `LOADER_TRUST_ACPI_SET` into `site.mk` as part of `stage site mk`.

**The two macros, exactly.** The request for this chapter asked what
`LOADER_TRUST_ACPI_DIGEST` is. A search finds:

- `LOADER_TRUST_ACPI_SET` in the fork (`measure_platform.c`) and in
  `include/inventory.sh`: which tables are measured.
- `LOADER_TRUST_ACPI_DIGEST` in TUTORIAL 18 (the `stage baseline
  drop|learn` pair) and as an example line in `include/engine.sh`. It
  appears in no C file of the fork and not in ARSENAL. It is not a
  built-in: it is the guard name the macro convention derives
  (`LOADER_TRUST_<NAME>`, TUTORIAL 9) from a macro record
  `ACPI_DIGEST`, whose defined name is the `ACPI_EXPECTED` the claim
  references. It holds the *expected value* of the set's digest,
  learned from a trusted boot's `loader.trust.inventory.acpi.sha256`.

So a working `acpi` claim needs both: the set (what) and the digest
(which value). The tutorial database's dump says of its stage "the
acpi set is empty" (`example-dump.sh`): there the claim skips.

From TUTORIAL.md section 18, what two boots of the reference machine
showed: of 43 tables exactly `PHAT` moved. And at the end of the walk
(section 19) the set held 40 identities.

### 3.5 What is not measured, and how to add it

Outside `AcpiTables`:

- **A table that was added**, until the claim `acpi-foreign` is
  bound. The set's digest runs over the members of the set; a table
  beside them moves it by nothing. `measure_acpi_foreign()`
  (`AcpiForeign`) counts the tables that are neither in the set nor
  in `LOADER_TRUST_ACPI_KNOWN`, the identities of every imported
  record; the workflow `inventory-foreign` binds it in the gate
  `inventory`. `measure_images_foreign()` does the same for the
  loaded images.
- **The FACS.** The FADT points to it (`X_FIRMWARE_CTRL` at offset
  132, `FIRMWARE_CTRL` at 36); the loader does not read it. It is not
  code: waking vector and global lock are working memory between
  firmware and kernel, written after the loader has gone, and it has
  no standard header an identity could be taken from.
- **The DSDT, until it is in the set.** The loader lists it as
  `DSDT/<oem table id>`; a set learned before the loader followed the
  FADT does not hold it. `stage inventory add <stage> acpi DSDT/...`
  once its digest held across boots, then the baseline (workflow
  `baseline-relearn`).

Also not measured: the RSDP and the XSDT themselves (order and count
of entries), and the tables' checksums are not verified.

Three gaps this section named are closed in the code. The DSDT was in
no list and in no digest, because no root table names it: a firmware
that patched only its DSDT passed. Tables after the 96th were dropped
without a mark. And of two tables with one identity `set_digest()`
took the first for both, so the second was never hashed into a set.

### 3.6 Pitfalls

- **AML is generated.** DSDT and SSDTs are not static files in the
  firmware. The firmware patches them at boot from the setup options
  and from what it enumerated: a disabled device, a changed
  Thunderbolt security level, a different memory size, a docking
  station. Expect an `acpi` fall after any setup change, and after
  hardware was added. It is the claim working; the answer is the
  workflow `baseline-relearn` -- after you understood which table
  moved and why.
- **Some tables move by design.** `PHAT` on the reference machine;
  candidates elsewhere are `FPDT`, `BGRT` (the "displayed" bit) and
  anything carrying a timestamp or a boot counter. They stay out of
  the set (workflow `inventory-drop`). Adopt from at least three
  boots, one of them cold.
- **A set digest is not a table digest.** A fall of `AcpiTables`
  names no table. The lists do: `stage inventory import`, then `stage
  inventory show <stage> acpi`.
- **Set and digest are two records, and the order matters.** The set
  without the digest baseline: the expectation is unprovisioned, the
  claim skips. The digest baseline with an empty set: the claim is
  armed and the measurement is absent, and an armed claim without a
  measurement fails (`claim.h`). Order of work: set first, build,
  boot, then learn the digest.
- **Changing the set changes the digest.** After every `add`, `drop`
  or `adopt`: `stage site mk`, build, boot, then relearn. Two boots,
  and a PCR round, because the loader changed.
- **The override, as an attack.** `stand/defaults/loader.conf` carries
  `acpi_dsdt_load="NO"`, `acpi_dsdt_type="acpi_dsdt"`,
  `acpi_dsdt_name="/boot/acpi_dsdt.aml"`. Set to `YES`, the loader
  preloads that file and the kernel's `AcpiOsTableOverride()`
  (`sys/dev/acpica/Osd/OsdTable.c`) replaces the firmware's DSDT with
  it. One line in `loader.conf` and one file under `/boot` put
  arbitrary AML into the kernel -- and `AcpiTables` would not move,
  because it measures the firmware's tables in memory, before the
  kernel swaps. What stands against it today: `loader.conf` is a
  verified prerequisite (`prereqs-verify`), every preloaded file is
  checked against the manifest (`measure_preload`, claim `preload`),
  and `SoftPcr` runs over every verified file in load order. A `load
  -t acpi_dsdt ...` typed at the prompt is the remaining way; it
  shows in `preload` and `softpcr`. Putting `acpi_dsdt_load` on the
  guarded kenv list (`LOADER_TRUST_KENV_GUARD`, `measure_kenv_guard`)
  makes the intent itself visible.
- **The override, as a tool.** The same mechanism repairs a broken
  DSDT: `acpidump -o`, disassemble, fix, compile with `iasl`, deploy.
  On a measured boot the file belongs into the manifest like any
  other boot file, and the decision into the owner's notes.
- **`acpidump` needs `/dev/mem`**, hence root, and on a host
  installed from base packages its package. Take the first inventory
  early and keep it off the machine.
- **`acpi.xsdt_length` is misnamed.** See 3.2.

## 4 The UEFI system table and its configuration tables

### 4.1 The ground

The firmware passes the loader one pointer: the EFI system table. In
it:

- `FirmwareVendor` (a UCS-2 string) and `FirmwareRevision` (a 32-bit
  number the vendor defines).
- The table header's revision: the UEFI specification version the
  firmware claims.
- Pointers to boot services and runtime services.
- `NumberOfTableEntries` and `ConfigurationTable`: an array of (GUID,
  pointer) pairs. Everything in sections 2 and 3 is found through it.

Configuration table GUIDs worth knowing:

- `8868e871-e4f1-11d3-bc22-0080c73c8881` -- ACPI 2.0 and later (the
  RSDP).
- `eb9d2d30-2d88-11d3-9a16-0090273fc14d` -- ACPI 1.0.
- `eb9d2d31-2d88-11d3-9a16-0090273fc14d` -- SMBIOS 2.x.
- `f2fd1544-9794-4a2c-992e-e5bbcf20e394` -- SMBIOS 3.x.
- `b122a263-3661-4f68-9929-78f8b0d62180` -- ESRT, the system resource
  table: one entry per updatable firmware component.
- `dcfa911d-26eb-469f-a220-38b7dc461220` -- the memory attributes
  table: which runtime regions are code (read, execute) and which are
  data (no execute).
- `1e2ed096-30e2-4254-bd89-863bbef82325` -- the TCG2 final events
  table (section 5).
- `eb66918a-7eef-402a-842e-931d21c38ae9` -- the RT properties table:
  which runtime services still work after `ExitBootServices`.
- Further ones a PC firmware usually shows: the DXE services table,
  the HOB list, the debug image info table, vendor GUIDs.

**The ESRT** deserves its own paragraph. Each entry names a firmware
class GUID (system firmware, embedded controller, a device), its
type, the current `FwVersion`, the `LowestSupportedFwVersion` (the
rollback floor), and the status of the last update attempt. It is
the firmware's own machine-readable statement of "these versions are
installed".

**The memory map** (boot service `GetMemoryMap`) lists every range of
physical memory with a type -- conventional, loader code and data,
boot services code and data, runtime services code and data, ACPI
reclaim, ACPI NVS, reserved, memory-mapped I/O -- and attributes.

### 4.2 Investigating on the host

- **The loader's banner.** The stock loader prints `EFI Firmware:
  <vendor> (rev <major>.<minor>)` at start (`main.c`); it is on the
  console, not in kenv.
- **`kenv efi-version`** -- the UEFI specification revision. From a
  bhyve guest: `2.70`.
- **At the loader prompt**: the commands `configuration` (print the
  configuration tables), `memmap` (print the memory map) and `lsefi`
  (list handles) are registered in `stand/efi/loader/main.c`. On a
  machine with a locked prompt they are a workbench tool, not a daily
  one.
- **`efitable(8)`** -- the manual page on this machine: `efitable [-u
  uuid | -t name] [--libxo]`, with `-t esrt`, `-t memory` and `-t
  prop` as the supported names, and `-u` for a table by its GUID. It
  opens `/dev/efi`. Run unprivileged in a bhyve guest:

  ```
  $ efitable -t esrt
  efitable: /dev/efi: Permission denied
  ```

  As root on a real board, `efitable -t esrt` is the first thing to
  save before and after a firmware update.
- **The memory map the kernel got**:

  ```
  $ sysctl machdep.efi_map
  ```

  From a bhyve guest, the first lines of 35:

  ```
  machdep.efi_map:
                     Type     Physical      Virtual   #Pages Attr
       ConventionalMemory 000000000000 000000000000 000000a0 UC WC WT WB
       ConventionalMemory 000000100000 000000000000 00000706 UC WC WT WB
         BootServicesData 000000806000 000000000000 00000001 UC WC WT WB
       ConventionalMemory 000000807000 000000000000 00000019 UC WC WT WB
         BootServicesData 000000820000 000000000000 00000be0 UC WC WT WB
       ConventionalMemory 000001400000 000000000000 000b2bbe UC WC WT WB
               LoaderCode 0000b3fbe000 000000000000 00004000 UC WC WT WB
               LoaderData 0000b7fbe000 000000000000 00004000 UC WC WT WB
  ```

  Save it from three boots and `diff`: the addresses of the loader's
  own ranges and of boot services data move.

### 4.3 What the loader sees

Everything, directly: `ST->FirmwareVendor`, `ST->FirmwareRevision`,
`ST->Hdr.Revision`, the configuration table array,
`BS->GetMemoryMap()`. `efi_get_table()` is the one accessor the local
layer uses.

### 4.4 What elvboot measures today

Of the system table and the configuration tables themselves: nothing.
A search of `stand/efi/loader/local/` for `FirmwareVendor`,
`FirmwareRevision`, `ConfigurationTable`, `GetMemoryMap` and `ESRT`
finds no line. The configuration table is used only as the way to the
RSDP (`measure_acpi`), and the stock loader uses it for SMBIOS.

What covers the same ground from another side:

- `measure_images` (`LoadedImages`, claim `images`): the contents of
  every EFI image the firmware holds -- the firmware's *code as
  loaded*, by set, with the lists under `loader.trust.list.images.*`.
  A firmware update moves most members.
- `measure_pcr` (`PcrBank`): PCR 0 is the firmware's measurement of
  itself (section 5).
- `measure_pci` (`PciDevices`): the PCI device list (segment, bus,
  device, function, vendor and device ID, class) -- one digest, no
  set, no list; ARSENAL names no claim of the reference database for
  it.
- `measure_firmware_boot_step` and `measure_firmware_moved`: a boot
  counter and a moving value inside one vendor variable (TUTORIAL 22;
  the variable belongs to TUTORIAL_HW_EFI.md).

### 4.5 What is not measured, and how to add it

**Proposal: fold vendor and revision into FirmwareVersion** (2.5).
The loader has both in the system table; userland has neither in
kenv, so either the loader exports them (two `setenv()` in the
measurement's diagnose, e.g. a leaf `firmware.version` with
`<vendor>,<revision>`) and the value is *learned*, or the measurement
stays on the SMBIOS fields alone and is computed by `site mk`.

**Proposal: EsrtVersions.** A measurement `measure_esrt` in
`measure_platform.c`: `efi_get_table()` with the ESRT GUID; the
header gives the entry count; per entry hash the class GUID, the
type, `FwVersion` and `LowestSupportedFwVersion`, and leave out
`LastAttemptVersion` and `LastAttemptStatus` (they change after a
failed capsule without any firmware having changed). Label
`EsrtVersions`, sha256. The expectation can be computed in userland
from `efitable -t esrt` -- once the exact byte layout is fixed in
both places -- or learned. This is the cleanest "which firmware
versions are installed" a loader can claim, and the one whose fall an
owner can check against the vendor's release notes.

**Proposal: ConfigTables.** sha256 over the *sorted GUIDs* of the
configuration table -- the set of tables the firmware installs, not
their addresses or contents. A firmware module that installs a new
configuration table, or a missing memory attributes table, moves it.
Cheap, stable across boots on a firmware that behaves; learn it.

**The memory map: do not measure it raw.** A digest over
`GetMemoryMap()` differs from boot to boot: the loader's own
allocations are in it, boot services data moves with what the
firmware did this boot (a USB stick present, a network boot attempt,
the setup visited), and the heap is not laid out deterministically.
What *is* stable is its shape. **Proposal: RuntimeRegions.** Hash
only the entries of the types that survive into the running system
and should never change without a firmware change -- runtime services
code, runtime services data, ACPI NVS, reserved, memory-mapped I/O --
as (type, page count), sorted, without addresses. Publish the list
first, claim nothing, and look at twenty boots before deciding
whether it is a claim or noise. Expect noise from runtime services
data.

### 4.6 Pitfalls

- **`FirmwareRevision` is the vendor's number**, not a version an
  owner recognises, and some vendors never change it. The SMBIOS
  BIOS version string is the one that matches the download page.
- **The ESRT is the firmware's claim about itself.** A modified
  firmware reports the version it likes. It complements PCR 0; it
  does not replace it.
- **ESRT may be absent or minimal.** Many consumer boards list only
  the system firmware, or nothing.
- **`efitable` and `/dev/efi` need root** and the kernel's EFI
  runtime support; on a machine where runtime services are unusable
  the device is missing.
- **Configuration tables are pointers into firmware memory.** Hash
  what they point to only when the format tells you the length; a
  vendor GUID's table has no length you can know.
- **Boot services memory is gone after `ExitBootServices`.** Whatever
  the loader wants from it -- the TCG event log is the important case
  -- it must copy before.

## 5 The TPM: what the firmware measured before us

### 5.1 The ground

A TPM 2.0 holds 24 platform configuration registers per hash
algorithm (a "bank": SHA-1, SHA-256, sometimes SHA-384). A PCR cannot
be written. It can only be *extended*: new = hash(old || digest).
PCRs 0 to 15 return to zero only at a TPM reset, which is a platform
reset. The value of a PCR is therefore a commitment to the whole
sequence of extends since power-on.

The firmware extends as it goes: each stage measures the next before
it runs it. What goes where is laid down in the TCG PC Client
Platform Firmware Profile:

- **PCR 0** -- the firmware's code: the core root of trust, the
  platform firmware volumes, embedded option ROMs. Moves on: a
  firmware update.
- **PCR 1** -- the firmware's configuration: setup settings that
  affect behaviour, the handoff tables (SMBIOS among them), CPU
  microcode on some firmware, and the boot variables (`BootOrder`,
  the `Boot####` entries). Moves on: a setup change, a changed boot
  order or boot entry, on some boards added memory.
- **PCR 2** -- code from devices: option ROMs and UEFI drivers loaded
  from cards and adapters. Moves on: a card added, removed or
  re-flashed; a Thunderbolt device with a ROM present at boot.
- **PCR 3** -- configuration of that device code.
- **PCR 4** -- the boot manager's code and the boot attempts: every
  UEFI application the firmware starts on the way, hence the digest
  of `loader.efi` itself. Moves on: every rebuilt loader; a boot that
  first tried another entry.
- **PCR 5** -- the boot manager's configuration and data: the GPT of
  the boot disk, and the firmware's action events ("exit boot
  services"). Moves on: repartitioning, another boot medium.
- **PCR 6** -- reserved for the platform manufacturer; some firmware
  logs wake events here.
- **PCR 7** -- the Secure Boot policy: `SecureBoot`, `PK`, `KEK`,
  `db`, `dbx`, and the certificate from `db` that verified each
  image. Moves on: Secure Boot switched, any key enrolled or removed,
  a `dbx` update, a loader signed by another key.
- **PCR 8 to 15** -- for the operating system and its loaders.
- **PCR 16** debug, **PCR 23** application support: resettable.

Which event a given firmware puts into PCR 0 or PCR 1 at the edges
(microcode, ACPI tables, the setup's many switches) differs between
vendors. The profile is the rule; the event log of *your* board is
the fact.

**The event log.** The PCR values are digests; the log is the list
of what was extended: per event the PCR index, an event type, one
digest per active bank, and event data (a description, a variable's
name and content, a device path). The firmware keeps it in boot
services memory and hands it out through the TCG2 protocol's
`GetEventLog`. Events measured after the first `GetEventLog` call go
into the *final events table*, a configuration table (GUID in 4.1),
so that an operating system which fetched the log early still gets
the tail. Replaying the log -- extending in software, event by event
-- must reproduce the PCR values the TPM reports; then the log is a
true account, and it says which change moved which register.

**Besides the PCRs** the TPM offers what the rest of elvboot's design
uses: sealed objects (data released only under a policy, for example
"these PCRs have these values"), non-volatile indices (small
storage, among them counters that can only be incremented), and a
clock (section 6).

### 5.2 Investigating on the host

The kernel driver first. The module is `tpm` (TUTORIAL 17: it was
not loaded on the reference machine and went into `kld_list`); a TPM
2.0 appears as `/dev/tpm0` (`TPM_CDEV_NAME` in
`sys/dev/tpm/tpm20.h`). The driver's source has a CRB front end
(`tpm_crb.c`, the interface of firmware TPMs such as Intel PTT) and
TIS front ends (`tpm_tis_*.c`, discrete chips). The `tpm(4)` manual
page in the tree still describes TPM 1.2 chips and ISA hints only; do
not judge the driver by it.

Then tpm2-tools, as root:

- `tpm2_pcrread` -- without arguments all PCRs of all banks; with a
  selection, e.g. `tpm2_pcrread sha256:0,1,2,3,4,5,6,7`. `-o <file>`
  writes the values as a binary blob. First question answered: is
  there a SHA-256 bank, and is it allocated (not all zero, not all
  0xFF)?
- `tpm2_getcap pcrs` -- the allocated banks.
  `tpm2_getcap properties-fixed` -- manufacturer, vendor string,
  firmware version of the TPM. `tpm2_getcap properties-variable` --
  among others the lockout counter, the limit and the recovery
  interval. `tpm2_getcap handles-persistent` and `handles-nv-index`
  -- what is stored in the chip.
- `tpm2_nvreadpublic` -- every defined NV index with size, attributes
  and policy digest. On a factory TPM you will see the vendor's
  endorsement certificate indices; note them before adding your own.
- `tpm2_readclock` -- `time`, `clock`, `reset_count`, `restart_count`
  and `safe` (section 6).
- `tpm2_eventlog <file>` -- parses a binary event log given as a
  file. On FreeBSD there is no such file: a search of `sys/dev/tpm/`
  finds no event log export. The log is reachable from boot services
  only, and FreeBSD's loader does not save it. Ways to get one for
  the first investigation: a live system that exports it (the
  firmware's part of the log, PCR 0 to 3 and 7, is the same as long
  as the same firmware runs with the same settings; PCR 4 and 5 are
  that live system's), or the proposal in 5.5.

Illustrative, the shape of `tpm2_pcrread sha256:0,4,7` (values
invented):

```
sha256 :
  0  : 0x3A1F...[64 hex]
  4  : 0x9C02...[64 hex]
  7  : 0x77E4...[64 hex]
```

The experiment that teaches more than any table: save
`tpm2_pcrread sha256` to a file, change *one* thing, boot, save
again, `diff`. One at a time: a setup option; the boot order;
booting once through the firmware's boot menu; Secure Boot off and
on; another card in the slot; a cold boot against a warm one. Write
down which registers moved for which change on this board. The list
is the basis for `pcr.require` and `keyfile.pcrs` below.

### 5.3 What the loader sees, and how the code reads it

`tpm.c` is a TPM client without a driver stack. It locates
`EFI_TCG2_PROTOCOL` (GUID `607f766c-7455-42be-930b-e4d76db2720f`)
with `LocateProtocol` and uses one member, `SubmitCommand`: raw TPM
2.0 commands, big-endian, built and parsed in the file. The
structure declares `GetCapability`, `GetEventLog` and
`HashLogExtendEvent` to keep the layout; the code calls none of the
three. The firmware owns the transport.

What it sends:

- `ReadClock` -- `tpm_read_clock()`: clock, reset count, restart
  count, the safe flag. `tpm_present()` is "ReadClock answered".
- `PCR_Read` -- `tpm_pcr_bank()`: one read of the SHA-256 bank for a
  selection mask, then sha256 over the returned digests in PCR
  order. Fewer digests than selected: "PCR bank incomplete", no
  value.
- `GetCapability` -- `tpm_read_lockout()`: the three dictionary
  attack properties.
- `NV_Read`, `NV_ReadPublic`, `NV_Increment`, `NV_Write` -- the
  counters and anchors.
- `StartAuthSession`, `PolicyPCR`, `PolicyAuthValue`, `PolicySecret`,
  `PolicyNV`, `PolicyCommandCode`, `Unseal`, `ReadPublic`,
  `FlushContext` -- the sealed key file.
- `PCR_Extend` -- `tpm_pcr_extend()`, used for exactly one purpose,
  the cap (below).

Every session that carries a secret is salted to the TPM's storage
key and encrypts its parameters; the salt comes from RDRAND, never
from the TPM (`tpm.c`, header comment). A TPM that is not the one
whose storage key digest is compiled in (`LOADER_TRUST_TPM_KEY_DIGEST`,
`tpm_keyfile.c`) cannot answer.

### 5.4 What elvboot does with the TPM today

**It reads the firmware's registers.**

- `measure_tpm()`, `measure_record.c`, label `TpmPresent`, claim
  `tpm` (gate `kernellock`), diagnose `diagnose_tpm`.
- `measure_pcr()`, `measure_record.c`, label `PcrBank`, sha256, claim
  `pcr` (gate `kernellock`), publish leaf `pcr.sha256`. The selection
  is the kenv leaf `loader.trust.pcr.require` (a list such as
  `0,1,2,3,4,6,7`); without the leaf, PCR 0 to 7. A leaf that does
  not parse makes the measurement absent.
- The expectation cannot be compiled in: PCR 4 contains the loader's
  own digest. It is a `key` expectation read from the signed
  `loader.trust.conf` (`loader.trust.kernellock.pcr.expected`),
  learned with `stage kenv learn` (workflow `pcr-learn`, TUTORIAL
  18).
- The second witness: earlboot's `measure_pcr_agree`
  (`earlboot/measure.sh`) reads the same selection with
  `tpm2_pcrread` from the running system and compares with what the
  loader published.
- `measure_lockout_quiet()`, label `LockoutQuiet`, claim
  `lockout-quiet`, diagnose `tpm.lockout`
  (`failed=<n>,max=<n>,interval.s=<n>`): 1 iff the TPM counted no
  failed authorization.

**It unseals.** `tpm_keyfile.c` releases the third factor of the
disk: 32 bytes in a persistent object under a policy over
`loader.trust.tpm.keyfile.pcrs` (`0,2,7` in the tutorial database),
the owner's auth value and a counter's value. Label `TpmKeyfile`,
claim `tpm-keyfile` (gate `recordlock`), diagnose `tpm.keyfile`. The
loader never compares a PCR for this; the TPM decides. TUTORIAL 21,
ARSENAL 9.

**It keeps counters and anchors in NV indices.** The handles are
leafs of the stage (`template/tbl/boot-leafs.tbl`, ARSENAL 9.3):

- `loader.trust.tpm.record.nv` -- incremented once per boot at the
  record's commit; `CounterStep` expects exactly one step.
- `loader.trust.tpm.counter.nv` -- raised by the loader when the
  duress object opened.
- `loader.trust.halt.nv` -- raised by earlboot before a halt it was
  bound to, and by the report's `x`; `measure_halt()` (`HaltQuiet`)
  hashes it against a learned value.
- `loader.trust.tpm.duress.nv`, `tpm.duress.count.nv` -- the PIN
  index and the second counter of the duress design (TUTORIAL 24).
- `loader.trust.tpm.anchor.nv`, `tpm.shutdown.nv` -- the time anchor
  and the shutdown index (section 6).
- `loader.trust.tpm.witness.nv` -- the digest of the witness table.

`elebake stage tpm status <stage>` prints what the TPM holds beside
what the stage expects.

**It extends one PCR, once.** `record_cap()` in `record.c` extends
the PCR named by `loader.trust.tpm.cap.pcr` (14 in the walk) with
sha256("elvboot cap") at the end of the KERNEL phase. The anchor
index is writable only while that PCR is in its boot state; after
the cap nothing can rewrite it until the next reset.

**What it does not do**: it does not read the event log, and it does
not measure the kernel, the modules or its own decisions into a PCR.
There is no `HashLogExtendEvent` call in the fork's `stand/` tree
outside the declaration in `tpm.c`. The chain from the loader upward
is libsecureboot's manifest verification and the soft PCR
(`measure_softpcr`), reported through gates -- detection published in
kenv, not a TPM-bound state.

### 5.5 What is not measured, and how to add it

**Proposal: a per-register diagnose.** `PcrBank` is one digest over
up to eight registers; when it falls, nothing says *which* register
moved, and that is the first question (5.1: each register is a
different class of change). A `diagnose_pcr` in `measure_record.c`
with the leaf `pcr.list`: `0:<8 hex>,1:<8 hex>,...` for the selected
registers, from the same `PCR_Read`. Named in the claim (`claim add
pcr measure_pcr diagnose_pcr pcr.sha256 pcr-expected`), it turns a
`PcrBank` fall into "PCR 1 moved": a setup change, not a firmware
update. No new expectation; evidence only.

**Proposal: keep the event log.** A provider that calls
`GetEventLog` for the crypto-agile format before `ExitBootServices`
and (a) replays it against `PCR_Read`, publishing 1 iff every
selected register is reproduced -- label `EventLogTrue` --, and (b)
writes the raw log to the ESP beside the record, so that
`tpm2_eventlog` can read it on the host. Part (b) alone closes the
gap of 5.2 for good: every fall of `PcrBank` would come with the
list of events of that boot, to `diff` against the last good one.
Mind the final events table for anything logged after the call.

**Proposal: TpmIdentity.** `GetCapability` over the fixed properties
(manufacturer, vendor strings, firmware version): sha256, label
`TpmIdentity`, learned. The storage key digest already binds the
*individual* TPM for the sealed path; this would name a TPM firmware
update, which today shows only indirectly.

**Proposal: PcrBanks.** One `GetCapability` for the PCR allocation:
which banks are active. A firmware setting can switch the SHA-256
bank off; `PcrBank` then goes absent ("incomplete") and fails, but
without saying why.

**Not proposed: sealing to more.** Extending the loader's verdicts
into PCR 8 and up, and sealing the disk key to them, would turn
detection into enforcement. The design decided against that on
purpose (the article why-compiled, the README of the fork:
"Detection, not enforcement"). It is listed here so that nobody
proposes it as an oversight.

### 5.6 Pitfalls

- **PCR 4 contains the loader.** Every rebuild is a new `PcrBank`;
  the workflow after every `stage make` is `pcr-learn`. An
  expectation for `PcrBank` compiled *into* the loader can never
  match.
- **PCR 5 contains the GPT of the boot disk.** Two cards of unequal
  size never agree; the reference machine selects `0,1,2,3,4,6,7`
  (TUTORIAL 21).
- **PCR 1 contains the boot variables on most firmware.** A changed
  `BootOrder`, a boot entry added by another operating system's
  installer, the firmware "repairing" its entries: `PcrBank` falls
  with nothing else changed. If your board does this on every other
  boot, PCR 1 leaves the selection and the EFI variable set
  (TUTORIAL_HW_EFI.md) carries that ground instead.
- **Seal to fewer registers than you watch.** `keyfile.pcrs` is
  `0,2,7` in the walk; `pcr.require` is wider. A register in the
  seal that moves locks the disk's third factor until a reseal
  through the recovery slot; a register in the watch that moves
  costs a `pcr-learn`. Put a register into the seal only when its
  every movement is worth that price.
- **A firmware update closes the sealed objects.** PCR 0 moves, the
  TPM refuses: boot with the recovery slot, then workflow `tpm-seal`.
  Do not update firmware without the recovery passphrase at hand.
- **"Clear TPM" in the setup** destroys every object, index and
  counter, and resets clock and reset count. The next boot reports
  missing anchors; the provisioning is redone (`tpm-seal`,
  `time-anchor`).
- **A firmware TPM lives in the firmware.** With Intel PTT or AMD
  fTPM a firmware update or a "reset to factory keys" can clear the
  TPM as a side effect, and on some AMD boards a CPU swap does.
- **The cap PCR must be in neither list.** PCR 14 is extended by the
  loader and again by elvbootd at shutdown. In `pcr.require` the
  loader would read it before the cap and earlboot's
  `measure_pcr_agree` after it, and the two would never agree; in
  `keyfile.pcrs` it would close the sealed objects for every probe
  from the running system. The workflow `time-anchor` says "not in
  pcr.require, not in keyfile.pcrs"; keep it so.
- **The SHA-1 bank is not the SHA-256 bank.** A board delivered with
  only SHA-1 allocated gives `PcrBank` nothing to read. Check
  `tpm2_getcap pcrs` first.
- **`tpm2_pcrread` after boot is not the loader's view of PCR 14.**
  Everything else in 0 to 7 is identical before and after
  `ExitBootServices` on a well-behaved firmware -- except PCR 5,
  where the firmware logs the exit itself. One more reason PCR 5 is
  out of the selection, and why `measure_pcr_agree` works at all for
  the others.
- **The lockout counter is not the dialog's.** The owner's objects
  carry `noDA`; a mistyped passphrase does not count. A non-zero
  `failed=` is somebody working at other objects.
- **Without the driver, no orderly shutdown of the TPM.** Then the
  clock is not saved orderly and `safe` reads 0 (TUTORIAL 17).

## 6 Time: three clocks and one liar

### 6.1 The ground

- **The RTC.** A battery-backed calendar clock, read through the
  runtime service `GetTime`. It says *when*. It is a setup menu:
  whoever reaches the setup sets it, and on many boards whoever
  pulls the battery resets it.
- **The cycle counter (TSC).** Counts CPU cycles since reset. It
  says *how long* within one boot, and nothing across boots.
- **The TPM clock.** A millisecond counter that runs only while the
  TPM is powered and is saved to non-volatile memory. It never goes
  back. Beside it `resetCount` (TPM resets, i.e. platform power
  cycles and reboots) and `restartCount` (resumes), and the flag
  `safe`: yes iff the TPM is sure it never reported a larger clock
  value before -- no after a shutdown the TPM was not told about.
- **The NVMe's counters.** Power-on hours, power cycles, unsafe
  shutdowns, data units read and written: kept by the drive's
  controller (TUTORIAL_HW_DISK.md has the drive; the counters matter
  here as a clock).

The RTC is the liar: it is the only one of the four that tells
calendar time and the only one an attacker sets. The design answer
(TUTORIAL 22) is not to find a trustworthy calendar clock -- there is
none on the board -- but to make the RTC *agree* with two clocks that
cannot be turned back.

### 6.2 Investigating on the host

- `date -u` against a known good clock; `ntpq -c 'rv 0 stratum'`
  says whether ntpd is synchronised (the form earlboot's twin uses).
- Is the RTC kept in UTC? On FreeBSD it is, unless
  `/etc/wall_cmos_clock` exists. Decide now; see 6.6.
- `tpm2_readclock` (root). Run it twice some minutes apart: `clock`
  advances by the elapsed milliseconds. Reboot: `reset_count` is one
  higher. Note `safe` after a clean shutdown and after a pulled
  plug.
- `nvmecontrol logpage -p 2 nvme0` -- log page 2, the SMART page,
  with power-on hours, power cycles and unsafe shutdowns (the
  `logpage -p <page>` form is from the manual page in the source
  tree; the tool is not installed here).
- After a boot of an armed loader, as root (from TUTORIAL.md section
  17):

  ```
  $ sudo kenv loader.trust.kernellock.anchors
  tpm.reset=230/229,tpm.nv=2056/2056,tpm.clock=24985188/24594102,safe=0,nvme.cycles=187/186,unsafe=8
  ```

  Current against recorded, per anchor.

### 6.3 What the loader sees, and how the code reads it

`clock.c`:

- `clock_start()` runs first thing in `efi_main`: one `GetTime`, one
  `rdtsc`, then the TSC rate calibrated across a 10 ms `BS->Stall`.
- `rtc_read()` turns `EFI_TIME` into seconds since 1970. It refuses
  a year before 1970 and impossible months and days. It reads year
  to second and the nanosecond field; it does not read `TimeZone` or
  `Daylight`.
- `clock_now()` takes a fresh pair; `clock_ms_between()` is TSC
  difference over rate; `clock_rtc_ok()` says whether `GetTime`
  answered at entry.

`tpm_read_clock()` (5.3) gives the TPM's side; `nvme.c` reads the
SMART page through the firmware's pass-through protocol.

### 6.4 What elvboot measures today

Within one boot (`measure_time.c`):

- `measure_time_rtc_tsc()`, label `ClockAgree`, claim `clock-agree`:
  1 iff the RTC advance since entry and the TSC advance agree within
  `LOADER_TRUST_TIME_SKEW_MS` (2000 when the macro is not set) plus
  one second of rounding. An RTC set *during* the boot does not move
  the TSC. Diagnose `time.now`.
- `measure_time_boot()`, label `BootWindow`, claim `boot-window`:
  entry to now at most `LOADER_TRUST_TIME_BOOT_MAX_MS`. Without the
  macro: absent.
- `measure_time_prompt()`, label `PromptWindow`, claim
  `prompt-window`: dwell at the prompts within the compiled window.
- `measure_attempts()`, label `Attempts`: lines typed that the boot
  did not ask for.

Across boots, against the record (`measure_record.c`):

- `measure_lastboot_gap()`, label `LastBootGap`, claim
  `lastboot-gap`: the RTC is not behind the recorded last boot and
  at least `LOADER_TRUST_TIME_GAP_MIN_S` ahead.
- `measure_time_of_day()`, label `HourWindow`: the RTC hour within
  `[LOADER_TRUST_TIME_HOUR_MIN, LOADER_TRUST_TIME_HOUR_MAX]`; absent
  without the macros. ARSENAL names no claim of the reference
  database for it.
- `measure_counter_step()`, label `CounterStep`, claim
  `counter-step`: TPM reset count, the NV counter and NVMe power
  cycles each advanced by exactly one. Diagnose `anchors` (the
  block in 6.2).

The time anchor proper (`measure_record.c`; TUTORIAL 22, workflow
`time-anchor`):

- `measure_storage_gap()`, label `StorageGap`, claim `storage-gap`.
  The code is the definition: `rtc_diff` = RTC now minus the
  recorded boot time; `tpm_diff` = TPM clock now minus the recorded
  TPM clock, in seconds; the gap is `rtc_diff - tpm_diff`, the time
  the machine spent *without power*. 1 iff at most
  `loader.trust.storage.gap.max.days`. Diagnose `storage.gap`:
  `gap.s=,rtc.diff.s=,tpm.diff.s=`.
- `measure_clock_order()`, label `ClockOrder`, claim `clock-order`:
  1 iff `rtc_diff + skew >= tpm_diff` and `rtc_diff + skew >=`
  the lower bound the NVMe hours prove, with skew
  `loader.trust.clock.skew.s`. A step of h power-on hours proves
  only (h - 1) * 3600 seconds, and the code takes exactly that.
- `measure_smart_step()`, label `SmartStep`, claim `disk-step`.
- `measure_anchor_valid()`, label `AnchorValid`, claim
  `anchor-valid`: the triple in the TPM's anchor index (boot time,
  TPM clock, record counter, MAC'd with the record's key) verifies
  and equals the previous record's. Diagnose `anchor`.

**What "two clocks the setup cannot turn back" means in the code.**
Take the attack: the machine is away for ten days and comes back
with the RTC set to the day it left.

- `rtc_diff` is then small. `tpm_diff` is whatever the TPM was
  powered while away -- every boot of the attacker advanced it, and
  it cannot be set back. If he booted it for an hour, `tpm_diff` is
  3600 s more than `rtc_diff` allows: `ClockOrder` falls. The NVMe
  hours say the same from a second chip.
- If he never powered it and set the RTC back: no clock on the board
  noticed the ten days. `StorageGap` passes, `ClockOrder` passes.
  This is the stated limit (ARSENAL 13: "a long storage is not
  guaranteed to be noticed"). What remains are the counters --
  setting the RTC needs a boot into the setup, which costs a TPM
  reset and an NVMe power cycle that `CounterStep` sees -- and, after
  login, `measure_ntp_gap` in elvbootd's PERIODIC, which compares
  the RTC the boot ran on with network time.
- If the RTC is left alone, `rtc_diff` is ten days, `tpm_diff`
  minutes: `StorageGap` falls at seven days.
- If the RTC is set *forward*, it is consistent with every
  monotonic clock; only `StorageGap` catches it (the walk's own
  experiment in TUTORIAL 22: `gap.s=864068`).

And the anchor makes the previous boot answer for this one: the
record in NVRAM can be deleted or restored by whoever writes NVRAM;
the anchor index in the TPM is written by the loader under
`PolicyPCR` over the cap PCR's boot state and then capped, so
nothing that runs after the loader can rewrite it, root included.

### 6.5 What is not measured, and how to add it

**Proposal: publish `TimeZone` and `Daylight`.** `rtc_read()` drops
them. A diagnose leaf `time.zone` with the two fields costs nothing
and turns the one-hour mysteries of 6.6 into a readable line.

**Proposal: ClockSafe as a tell.** `diagnose_tpm` already prints
`safe`; a measurement `measure_tpm_clock_safe` (1 iff the flag is
yes) bound into `tellwatch` would say "the TPM was not shut down
orderly" on the boot after -- a second witness beside `UnsafeStep`,
from another chip.

**Proposal: RestartStep.** `restart_count` is read and printed, not
weighed. It should be 0 at a cold boot's `ReadClock`; a non-zero
value at loader time is a platform that resumed through the
loader's path.

**Proposal: a time window on the firmware's own duration.** The
`FPDT` table (3.1) points to the firmware's boot performance record:
the time from reset to the boot loader's start. A boot into the
setup, a firmware update, an option ROM asking for a key all stretch
it. Reading the record is a pointer chase through a table whose
layout the ACPI specification fixes; whether the value is stable
enough to claim is a question for a list of twenty boots.

### 6.6 Pitfalls

- **The epoch is whatever the RTC says, read as if UTC.**
  `TimeZone` is ignored. All loader comparisons are differences of
  RTC readings, so a constant offset cancels. A *change* of offset
  does not: an RTC kept in local time jumps an hour twice a year,
  and a dual-boot system that rewrites the RTC in local time does
  it on every visit. With `clock.skew.s` at 300, the autumn hour
  makes `rtc_diff` 3600 s short: `ClockOrder` can fall, and after a
  short pause `LastBootGap` sees an RTC behind the record. Keep the
  RTC in UTC.
- **`HourWindow` is in RTC hours**, hence UTC hours on such a
  machine, and it moves against the owner's day with daylight
  saving.
- **A negative difference is no measurement.** RTC behind the
  record, or a TPM clock below the recorded one (after a TPM clear):
  `storage_gap()` returns nothing, `storage.gap="unknown"`, and
  `StorageGap` and `ClockOrder` are absent -- which an armed claim
  reports as a fall. One cause, three fallen claims (TUTORIAL 22,
  the boot after ntpd corrected a clock set forward).
- **ntpd corrects the RTC behind the loader's back.** A drifted RTC
  that ntpd pulls back by more than the skew between two boots
  looks like a clock set back. Size `clock.skew.s` for your board's
  drift over your longest pause, not for an ideal crystal.
- **The TPM clock stops with the power, and is saved in steps.**
  It is not wall time and never was. After an unorderly shutdown it
  may have lost up to its update interval; `safe=0` says so. Load
  the `tpm` module so the kernel shuts the TPM down.
- **Suspend.** Whether the TPM stays powered across S3 is the
  board's decision; resume does not pass the loader, so the loader's
  claims do not see it. The runtime twin is `measure_rtc_gap` in
  elvbootd's RESUME phase.
- **Power-on hours are whole hours at an unknown phase.** The first
  version of `ClockOrder` multiplied the step by 3600 and fell on
  an eighteen-minute pause (TUTORIAL 22). Any new rule on a counter
  must ask what one step *proves*.
- **The TSC calibration is a firmware timer.** A few percent, by a
  10 ms stall. Fine for windows of seconds; do not derive a
  millisecond claim from it. In a virtual machine the TSC may be
  scaled or trapped: `ClockAgree` is a claim for real boards.
- **Time windows learned during a walkthrough are an attacker's
  times** (TUTORIAL 19): with questions between the prompts. Set
  `BootWindow` and `PromptWindow` after a series of settled boots.
- **A dead RTC battery** resets the calendar at every power loss;
  the firmware then shows its build date. `rtc_read()` accepts any
  year from 1970 on, so the claims that fall are `LastBootGap` and
  its dependants, not a refusal to read.

## 7 Everything a loader could measure, by value

Ordered by what a fall would tell the owner about integrity, most
telling first. Status: **measured** (a function exists; the claim
named is the reference database's), **indirect** (covered by another
measurement, not by one of its own), **proposal** (nothing exists).

1. **The firmware's measured boot, PCR 0 to 7** -- measured.
   `measure_pcr`, `PcrBank`, claim `pcr`; second witness
   `measure_pcr_agree`. The only item on this list the firmware
   cannot simply restate: it would have to have executed
   differently.
2. **The sealed third factor** -- measured. `measure_tpm_keyfile`,
   `TpmKeyfile`, claim `tpm-keyfile`. The TPM itself judges PCR 0, 2
   and 7.
3. **The code the firmware loaded** -- measured. `measure_images`,
   `LoadedImages`, claim `images`, by set.
4. **Which register moved** -- proposal (`diagnose_pcr`, 5.5).
   Evidence, not a claim; it makes item 1 readable.
5. **The event log, kept and replayed** -- proposal (5.5).
6. **The DSDT** -- measured, through the FADT (3.3). In the claim
   once the owner has added it to the set (3.5).
7. **The ACPI tables in the XSDT** -- measured. `measure_acpi`,
   `AcpiTables`, claim `acpi`, by set; needs the set *and* the
   learned digest.
8. **ACPI tables added** -- measured. `measure_acpi_foreign`,
   `AcpiForeign`, claim `acpi-foreign` (workflow `inventory-foreign`).
9. **The anchors: TPM reset count, NV counter, NVMe power cycles**
   -- measured. `measure_counter_step`, `CounterStep`.
10. **The time anchor** -- measured. `StorageGap`, `ClockOrder`,
    `AnchorValid`, `SmartStep`; `ClockAgree` within the boot.
11. **TPM present, lockout quiet, halt counter** -- measured.
    `TpmPresent`, `LockoutQuiet`, `HaltQuiet`.
12. **Installed firmware versions (ESRT)** -- proposal
    (`EsrtVersions`, 4.5).
13. **The firmware's version strings** -- proposal
    (`FirmwareVersion`, 2.5 and 4.5). Indirect today through PCR 0
    and `LoadedImages`.
14. **The board's identity** -- measured. `measure_board`,
    `BoardIdentity`, claim `board`. High value against a swapped
    machine, low against a firmware that lies.
15. **The PCI device list** -- measured, unclaimed. `measure_pci`,
    `PciDevices`; one digest, no set, no list.
16. **TPM identity and active banks** -- proposal (`TpmIdentity`,
    `PcrBanks`, 5.5). Indirect through the storage key digest.
17. **The set of configuration tables** -- proposal (`ConfigTables`,
    4.5).
18. **SMBIOS structures: CPU, memory modules, TPM device** --
    proposal (the SMBIOS inventory, 2.5). Indirect: memory size
    reaches PCR 1 on some firmware.
19. **Model and maker** -- proposal (`PlatformModel`, 2.5).
20. **TPM clock safe flag, restart count** -- proposal (6.5).
21. **RTC time zone fields** -- proposal, evidence only (6.5).
22. **The shape of the memory map** -- proposal with a warning
    (`RuntimeRegions`, 4.5). The raw map: never.
23. **The firmware's own boot duration (FPDT)** -- proposal with a
    warning (6.5).

Belonging to the sibling chapters, named for completeness: Secure
Boot state and keys, the EFI variable set and its foreign count, the
boot marker (TUTORIAL_HW_EFI.md); GPT, GELI headers, the witnesses
(TUTORIAL_HW_DISK.md).

## 8 Pitfalls, consolidated

The per-topic lists say what bites in one area. These cut across.

**About what a measurement proves**

- Everything in sections 2 to 4 is read from memory the firmware
  filled. Against a hostile firmware only the TPM items (7.1, 7.2)
  hold, and they hold only as far as the first measuring code is
  immutable. The owner's assumption -- stated in `measurement.h` per
  provider -- is the case seal and the flash's write protection.
- A digest says "different", never "what". For every digest claim
  ask before arming it: where is the readable evidence? The lists
  (`loader.trust.list.*`), the diagnose leafs, and the off-machine
  baseline the workflow `pcr-learn` asks for are the answers that
  exist.
- An unprovisioned claim skips; an armed claim without a measurement
  fails. A gate that is green because everything skipped proves
  nothing: bind `report_act` on `when_skipped` (the reference
  machine does) and read `elebake stage require <stage>`.

**About learning**

- Never learn from the boot you do not understand. `stage baseline
  learn` and `stage kenv learn` take whatever the running boot
  published; they are the owner's signature under a state. The
  workflows say it in their first lines; it is the rule of this
  whole chapter.
- Learn in the right order. Compiled baselines first (set, build,
  boot, `baseline learn`, build), `PcrBank` last, because every
  build moves PCR 4. Learning `PcrBank` and then rebuilding is a
  wasted boot.
- Learn from cold boots as well as warm ones. PCR values, the
  loaded image set and the TPM's counters differ between a reboot
  and a power-on on some boards.
- Learn with the hardware you will boot with. The dock, an external
  display, a USB stick in the port: option ROMs (PCR 2), PCI devices,
  firmware driver data sections (`LoadedImages`, TUTORIAL 18) and
  ACPI tables can all depend on it.
- One change at a time. A firmware update, a setup change and a
  rebuilt loader in one session leave a `PcrBank` fall nobody can
  attribute.

**About cost**

- A compiled expectation costs a rebuild and a PCR round (ARSENAL
  4); a kenv expectation costs `loaderconf mk`, `include`, `push`.
  Put what moves often into kenv.
- A fallen identity claim leaves a freeze mark; `stage push` and
  `stage tpm seal` refuse until `elvboot freeze ack <stage>`
  (ARSENAL 7.1).
- A firmware update is the most expensive event on this list: PCR
  0, the image set, usually ACPI, possibly the EFI variable set, and
  the sealed objects. Plan it: recovery passphrase at hand, the
  inventory imported before, `efitable -t esrt` and `acpidump -t`
  saved before and after.

**About the tools**

- Only root reads `loader.trust.*` (mac_bootlock) and the devices.
  The acts that need it carry a `sudo sh` pin; elebake itself runs
  as the owner.
- `kenv` values longer than the kernel accepts are dropped; that is
  why the lists come in chunks of 200 characters and why a new
  diagnose must stay short (`struct diagnosis` holds 256 bytes).
- The tools of the first investigation read `/dev/mem` (acpidump,
  dmidecode), `/dev/efi` (efitable) and `/dev/tpm0` (tpm2-tools):
  all root's, and some of them packages a hardened host no longer
  carries. Take the inventory first and keep it off the machine.
- A virtual machine is for learning the mechanism. Its SMBIOS, its
  ACPI tables and its clock are the hypervisor's configuration, and
  it has no TPM unless one is given to it.

**About the limits, restated**

- Nothing here notices a machine stored unpowered with the RTC set
  back, until network time is reached (6.4).
- Nothing here measures what a passive device on a bus does;
  `measure_pci` assumes an implant enumerates.
- The DSDT is unclaimed until it is in the set (3.5), and an ACPI
  table added beside the set is uncounted until `acpi-foreign` is
  bound.
- The event log is not kept; a `PcrBank` fall is investigated with
  a second boot and a `diff`, not with the log of the boot that
  fell.

## 9 Checklist: from zero to armed gates

Commands are elebake's own (`elebake help`); record names are the
tutorial database's and may be yours. Pipeline commands print their
shell (ARSENAL, rule three). `<stage>` is your stage, `b` the card.

**A. Investigate, and keep what you find**

- [ ] `sysctl machdep.bootmethod` says `UEFI`.
- [ ] `kenv | grep smbios` -- which of `smbios.system.uuid`,
      `smbios.planar.serial`, `smbios.system.serial` is real (2.2,
      2.6).
- [ ] `acpidump -t` and `acpidump -s`, as root, saved off the
      machine; once more after one setup change (3.2).
- [ ] `efitable -t esrt`, as root, saved (4.2).
- [ ] `sysctl machdep.efi_map`, three boots, to see what moves
      (4.2).
- [ ] The `tpm` module loaded; `tpm2_getcap pcrs`: a SHA-256 bank
      (5.2).
- [ ] `tpm2_pcrread sha256`, `tpm2_nvreadpublic`, `tpm2_getcap
      handles-persistent`, saved.
- [ ] The one-change-at-a-time experiment: which PCR moves for what
      on this board (5.2).
- [ ] `tpm2_readclock` after a clean shutdown and after a pulled
      plug; the RTC in UTC (6.2).

**B. See what the checkout can measure**

- [ ] `elebake stage measure <stage> loader` -- the catalog; the
      names of sections 2 to 6 must be in it.
- [ ] `elebake stage phase show <stage>` -- the phases this checkout
      has.

**C. The board (gate bootlock, TUTORIAL 9 and 12)**

- [ ] `elebake macro add BOARD_DIGEST sha256 BoardIdentity`
- [ ] the expectation on `BOARD_EXPECTED`, the claim `board` with
      `measure_board` and the publish leaf `board.sha256`, into the
      gate `bootlock`; the policy bound into `PHASE_BOOT`.
- [ ] `elebake stage foundation check <stage>`
- [ ] `elebake stage site mk <stage>` -- measures this machine and
      writes `LOADER_TRUST_BOARD_DIGEST` (with the other site
      fingerprints).
- [ ] `elebake stage make <stage>`, `elebake stage push <stage> b`,
      boot: `loader.trust.bootlock.failed` is empty.

**D. The ACPI tables (gate inventory, TUTORIAL 18)**

- [ ] The macro record for the digest (`ACPI_DIGEST`, label
      `AcpiTables`), the expectation on `ACPI_EXPECTED`, the claim
      `acpi` with `measure_acpi`, into the gate `inventory`; its
      policy bound into a loader phase. Until set and digest exist
      the claim skips.
- [ ] The runtime hooks installed (`elebake stage elvbootd mk
      <stage>`, `... install`) with `inventory_record_act` bound, so
      the lists are filed per boot.
- [ ] Three boots, one cold. Then `elebake stage inventory import
      <stage>` and `elebake stage inventory show <stage> acpi`.
- [ ] `elebake stage inventory adopt <stage> acpi` -- or `add` one
      by one; `elebake stage inventory list <stage> acpi`.
- [ ] `elebake stage site mk <stage>` (renders
      `LOADER_TRUST_ACPI_SET`), `stage make`, `stage push`, boot.
- [ ] `elebake stage baseline learn <stage> LOADER_TRUST_ACPI_DIGEST
      loader.trust.inventory.acpi.sha256`, then `stage site mk`,
      `stage make`, `stage push`, boot: `acpi` passes.
- [ ] The same round for `images` if not done; workflows
      `inventory-drop` and `baseline-relearn` for what moves.

**E. The TPM (workflows tpm-seal, pcr-learn)**

- [ ] `elebake workflow show tpm-seal` and follow it: `elebake ram
      open`, `stage tpm hierarchy` (once), `stage tpm key <stage>`,
      the `LOADER_TRUST_TPM_KEY_DIGEST` baseline, `stage tpm duress`,
      `stage tpm duress count`, `stage tpm policy`, the two `stage
      tpm seal`, `stage tpm counter`, the two `stage tpm probe`,
      `stage tpm clean`, `elebake ram close`.
- [ ] `elebake stage kenv add <stage> loader.trust.pcr.require
      <list>` -- from your experiment in A; without PCR 5 if you
      boot from more than one medium.
- [ ] The claims `tpm` (`measure_tpm`) and `pcr` (`measure_pcr`,
      publish leaf `pcr.sha256`, a `key` expectation `pcr.expected`)
      in `kernellock`; `tpm-keyfile` and `lockout-quiet` in
      `recordlock`.
- [ ] `elebake stage tpm status <stage>` -- handles and indices as
      the TPM has them.
- [ ] Build, push, boot; then `elebake workflow show pcr-learn`:
      `stage kenv learn <stage>
      loader.trust.kernellock.pcr.expected
      loader.trust.kernellock.pcr.sha256`, `stage loaderconf mk`,
      `stage include`, `stage push`. No rebuild.

**F. Time (workflow time-anchor)**

- [ ] `elebake workflow show time-anchor` and follow it: the leafs
      (`tpm.anchor.nv`, `tpm.shutdown.nv`, `tpm.cap.pcr`,
      `storage.gap.max.days`, `clock.skew.s`,
      `smart.step.units.max`), `stage tpm anchor <stage>`, the four
      claims into `recordlock`, the tells into `tellwatch`, the
      earlboot and elvbootd side.
- [ ] `ClockAgree` in `kernellock`; `BootWindow` and `PromptWindow`
      only after a series of settled boots (`stage baseline add`).
- [ ] Expect the first boot to fall as the workflow says (a new
      chain), then `pcr-learn`.

**G. Read it**

- [ ] `elebake stage require <stage>` -- nothing `MISSING`.
- [ ] `elebake stage report <stage>` -- what is bound, per phase.
- [ ] `sudo kenv | grep loader.trust` -- every `.failed` and
      `.skipped` empty.
- [ ] `elvboot report <stage>` over the kept boots, once the
      snapshots are bound (workflow `boot-snapshots`).
- [ ] The off-machine baseline: the saved files of part A beside
      the PCR bank of the first silent boot, in a place root of this
      machine cannot rewrite.

A loader with these gates armed does not make the firmware honest.
It makes the firmware say the same thing every day, in a form the
owner can read, and it makes the one chip that does not take the
firmware's word -- the TPM -- say it too.
