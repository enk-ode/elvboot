# Hardware tutorial: disks and the boot medium

*GPT, the EFI system partition, device paths, NVMe identity, GELI, and
the cards the loader is started from: from the first look on a running
host to a loader that measures what it can and compares it with what
the owner declared.*

[TUTORIAL.md](TUTORIAL.md) tells how a stage was built, in the order it
happened; [ARSENAL.md](ARSENAL.md) lists what exists. This chapter is a
third cut: one subject, from the ground up. Its siblings are
[TUTORIAL_HW_EFI.md](TUTORIAL_HW_EFI.md) (UEFI variables, Secure Boot,
the boot entries as variables) and
[TUTORIAL_HW_PLATFORM.md](TUTORIAL_HW_PLATFORM.md) (SMBIOS, ACPI, TPM
and its PCRs). Where a subject belongs to them it is named here and
left there.

Contents: [1 Scope](#1-what-this-chapter-covers-and-what-you-need) ·
[2 GPT](#2-gpt-the-partition-table) ·
[3 ESP](#3-the-efi-system-partition) ·
[4 Device paths](#4-device-paths-and-the-load-origin) ·
[5 NVMe](#5-nvme-and-other-disk-identity) ·
[6 GELI](#6-geli-and-the-encrypted-root) ·
[7 Cards](#7-removable-boot-media-the-cards) ·
[8 The list](#8-everything-a-loader-could-measure-about-disks-and-media) ·
[9 Pitfalls](#9-pitfalls-consolidated) ·
[10 Checklist](#10-checklist-from-zero-to-armed-gates)

## 1 What this chapter covers and what you need

Every part below has the same inner shape:

- **(a) The ground**: what the thing is, on the disk, byte by byte
  where it matters.
- **(b) On the host**: the FreeBSD commands that show it, with the
  options checked against the manual pages of FreeBSD 15.1.
- **(c) In the loader**: what `loader.efi` can see through the
  firmware's protocols, and which code reads it.
- **(d) Measured today**: function, file, label, claim.
- **(e) Not measured**: the gap, and how one would close it. Everything
  under (e) is a **proposal**. A name printed there does not exist in
  the checkout unless the text says so.
- **(f) Pitfalls** of that part. Section 9 collects the ones that cross
  parts.

What you need:

- A FreeBSD host booted through UEFI, and root on it. Nearly every
  command of the (b) sections reads a raw device or an EFI variable and
  needs root. The examples write `sudo`; elebake's own acts that need
  root carry a `sudo sh` pin ([QUICKSTART.md](QUICKSTART.md) section 2).
- The fork checked out and connected (QUICKSTART 0b). File names such
  as `measure_disk.c` are relative to `stand/efi/loader/local/` of that
  checkout; `stand/efi/libefi` and `stand/libsa/geli` are the stock
  loader's.
- A stage ([TUTORIAL.md](TUTORIAL.md) chapters 5 to 11). The stage is
  written `<stage>`, the card in the slot is `b`, as in the arsenal.

Three rules of this chapter:

- **No real fingerprints.** Digests, unique GUIDs and serial numbers of
  a real machine are redacted, as in the other documents.
- **Every output block says where it comes from**: an existing document,
  a command run for this chapter in a bhyve guest (FreeBSD 15.1, one
  virtio disk, no root), or *illustrative*. Nothing else is printed.
- **The checkout wins.** `elebake stage measure <stage> loader` prints
  the catalog of your checkout; this chapter describes the branch as of
  December 2026.

The terms measurement, expectation, claim, gate, trigger, policy and
binding are those of ARSENAL section 2 and are not explained again.

## 2 GPT: the partition table

### 2.1 The ground

A GPT disk carries five structures. All integers are little endian;
LBA means a logical block of the disk's own sector size.

- **LBA 0, the protective MBR.** A classic MBR with one partition of
  type `0xEE` spanning the disk (or as much of it as 32 bits can say).
  It exists so that tools which know only MBR see a full disk. Its
  first 440 bytes are boot code for BIOS machines (`/boot/pmbr` on
  FreeBSD) and mean nothing to UEFI. Nothing in the GPT covers this
  sector with a checksum.
- **LBA 1, the primary header**, 92 bytes used, the rest of the sector
  zero:
  - offset 0, 8 bytes: the signature `EFI PART`
  - offset 8: revision; offset 12: header size (92)
  - offset 16: CRC32 of the header, computed with this field as zero
  - offset 24: this header's own LBA (1); offset 32: the LBA of the
    other header (the last LBA of the disk)
  - offset 40 and 48: first and last usable LBA for partitions
  - offset 56, 16 bytes: the disk GUID
  - offset 72: the LBA where the entry array starts (2 for the primary)
  - offset 80: number of entries (128 by default); offset 84: size of
    one entry (128)
  - offset 88: CRC32 over the whole entry array
- **The primary entry array**, normally LBA 2 to 33 on a 512-byte
  disk. One entry:
  - offset 0, 16 bytes: the partition **type** GUID (what it is: ESP,
    freebsd-zfs, freebsd-swap ...)
  - offset 16, 16 bytes: the partition **unique** GUID (which one it
    is)
  - offset 32 and 40: first and last LBA, both inclusive
  - offset 48, 8 bytes: attributes
  - offset 56, 72 bytes: the name, 36 UTF-16LE code units
- **The backup entry array**, directly before the last LBA.
- **The last LBA, the backup header**: the same 92 bytes with the two
  header LBAs swapped, the array LBA pointing at the backup array, and
  therefore another header CRC.

The attributes: bit 0 marks a partition the platform requires, bit 1
tells the firmware not to produce Block I/O for it, bit 2 is the legacy
BIOS bootable flag. Bits 48 to 63 belong to the owner of the type GUID.
FreeBSD uses three of them (`sys/sys/disk/gpt.h`): `bootme` is bit 59,
`bootonce` bit 58, `bootfailed` bit 57. They steer `gptboot`, the BIOS
stage for UFS: it boots a `bootonce` partition once and the rc script
`/etc/rc.d/gptboot` settles the outcome (gpart(8), ATTRIBUTES). A UEFI
boot never reads them, but they are bytes of the entry array like any
other.

**The text form of a GUID is mixed endian.** The 16 bytes on disk are
three little-endian fields (4, 2, 2 bytes) followed by 8 bytes as they
stand. The text `c12a7328-f81f-11d2-ba4b-00a0c93ec93b` (the ESP type)
is on disk `28 73 2a c1 1f f8 d2 11 ba 4b 00 a0 c9 3e c9 3b`. Every
piece of code that turns a GUID from a device path into text has to
swap the first three fields, and elvboot does it in three places that
must agree: `handle_part_guid()` in `measure_disk.c`,
`origin_partition_guid()` in `measurement.c`, and
`template/awk/loadoption-origin.awk` in elebake. All three print
lowercase, the form of gpart's `rawuuid`.

### 2.2 On the host

```
gpart show nda0          # start, size, index, type, human size
gpart show -p nda0       # provider names (nda0p1) instead of indexes
gpart show -l nda0       # the GPT names (labels) instead of types
gpart show -r nda0       # the raw type GUIDs instead of symbolic names
gpart list nda0          # everything GEOM knows, per provider
gpart backup nda0        # the table as text, the input of gpart restore
diskinfo -v nda0         # sector size, media size, stripe, ident
glabel status            # which label points at which provider
ls /dev/gpt /dev/gptid   # the label nodes themselves
```

`gpart show`, `gpart list`, `gpart backup` and `glabel status` answer
without root; `diskinfo` opens the device and does not.

From a bhyve guest (run for this chapter; the unique GUIDs and the
labels are redacted, the type GUIDs are the public constants):

```
$ gpart show -p
=>       40  268435376    vtbd0  GPT  (128G)
         40       2008           - free -  (1004K)
       2048     532480  vtbd0p1  efi  (260M)
     534528    4194304  vtbd0p2  freebsd-swap  (2.0G)
    4728832  263704576  vtbd0p3  freebsd-ufs  (126G)
  268433408       2008           - free -  (1004K)

$ gpart show -r
=>       40  268435376  vtbd0  GPT  (128G)
         40       2008         - free -  (1004K)
       2048     532480      1  c12a7328-f81f-11d2-ba4b-00a0c93ec93b  (260M)
     534528    4194304      2  516e7cb5-6ecf-11d6-8ff8-00022d09712b  (2.0G)
    4728832  263704576      3  516e7cb6-6ecf-11d6-8ff8-00022d09712b  (126G)
  268433408       2008         - free -  (1004K)

$ gpart list | sed -n '/1. Name/,/start/p'
1. Name: vtbd0p1
   Mediasize: 272629760 (260M)
   Sectorsize: 512
   Stripesize: 131072
   Stripeoffset: 0
   Mode: r0w0e0
   efimedia: HD(1,GPT,xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx,0x800,0x82000)
   rawuuid: xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
   rawtype: c12a7328-f81f-11d2-ba4b-00a0c93ec93b
   label: <label-of-p1>
   length: 272629760
   offset: 1048576
   type: efi
   index: 1
   end: 534527
   start: 2048

$ gpart backup vtbd0
GPT 128
1            efi      2048    532480 <label-of-p1>
2   freebsd-swap    534528   4194304 <label-of-p2>
3    freebsd-ufs   4728832 263704576 <label-of-p3>

$ diskinfo -v vtbd0
diskinfo: vtbd0: Permission denied
```

How to read it:

- The first line of `gpart show` is the usable area: `40` is the first
  usable LBA, and start plus size minus one (268435415 here, `last:` in
  `gpart list`) the last usable. The 34 sectors before and the 33
  after are the table itself.
- `rawuuid` is the partition's unique GUID, `rawtype` its type GUID.
  `efimedia` is the same partition as the firmware names it: the text
  of the device path node `HD(number,GPT,unique GUID,start,size)`.
  Section 4 lives on this line.
- `gpart backup` prints scheme, number of entries, and per partition
  index, type, start, size and label. It prints **neither the unique
  GUIDs nor the disk GUID**. Remember this when a digest of its output
  is called a twin of the loader's (2.4).
- `gpart list` does not print the disk GUID either. To see it, read
  the header: `sudo dd if=/dev/nda0 bs=512 skip=1 count=1 | hexdump -C`
  and look at offset 56 (with a 4Kn disk `bs=4096`; `diskinfo` names
  the sector size).

The label nodes. GEOM's label class offers every partition under
additional names (glabel(8)): `/dev/gpt/<name>` from the entry's name,
`/dev/gptid/<unique GUID>` from its unique GUID, and more from file
system contents (`/dev/msdosfs/<volume label>`, `/dev/ufsid/...`).
Each family has a tunable `kern.geom.label.<family>.enable`, default 1;
the families of this machine are listed by `sysctl kern.geom.label`.
From the same guest:

```
$ glabel status
                                      Name  Status  Components
                         gpt/<label-of-p1>     N/A  vtbd0p1
gptid/xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx     N/A  vtbd0p1
                         gpt/<label-of-p2>     N/A  vtbd0p2
                         gpt/<label-of-p3>     N/A  vtbd0p3
```

Three partitions, three `gpt/` names, but only one `gptid/`: the nodes
of p2 and p3 are gone because those partitions are open through
another name (swap and the root, mounted by `gpt/` label). A label node
disappears while a sibling name of the same provider is open. Scripts
that expect `/dev/gptid/<uuid>` for a mounted partition find nothing.

elebake addresses the card's pool partition by its GPT label:
`stage boot tree <stage> <medium> <gpt-label> <pool/dataset>` takes the
label without the `gpt/` prefix (`include/stage.sh`).

Repair. The kernel checks both headers and both CRCs when it tastes
the disk. With one copy bad it uses the other and says so (gpart(8),
RECOVERING):

```
GEOM: provider: the primary GPT table is corrupt or invalid.
GEOM: provider: using the secondary instead -- recovery strongly advised.
```

(Copied from gpart(8).) `gpart recover <geom>` rewrites the bad copy
from the good one, and it also moves the backup to the real end of a
disk that grew. `kern.geom.part.check_integrity` (default 1) makes the
kernel refuse a table whose entries are inconsistent.

### 2.3 In the loader

The loader sees disks as firmware handles carrying the Block I/O
protocol. For a GPT disk the firmware's partition driver produces one
handle for the whole disk and one per partition; the partition's
device path is the disk's path plus an `HD()` node.

Two readers exist in the fork, and they are deliberately separate:

- The stock one. `stand/efi/libefi/efipart.c` enumerates the Block I/O
  handles into `disk<N>` units (dropping handles with a block size
  below 512, above 64 KiB or not a power of two, and USB nodes without
  media, `efipart_ignore_device()`); `ptable_open()` of libsa parses
  the table for `lsdev` and for opening `disk0p2:`. `geli_keys.c` uses
  this reader to walk the partitions of `disk0` to `disk7`.
- elvboot's own, in `measure_disk.c`, which never parses entries. It
  asks the firmware for all Block I/O handles, finds the one whose
  device path carries an `HD()` node with the wanted GUID
  (`find_partition()`), derives the whole-disk handle by cutting the
  last node off the path (`find_parent()`: `efi_devpath_trim()`, then
  `efi_devpath_handle()`), and reads raw blocks with
  `EFI_BLOCK_IO->ReadBlocks` (`read_blocks()`).

`find_partition()` takes a flag `fixed`. With it, a handle whose
medium the firmware calls removable (`Media->RemovableMedia`) is
skipped. The comment gives the reason: the GUIDs of the internal
partitions are compiled into the loader on the card, so anyone holding
the card knows them; a stick carrying a partition with one of those
GUIDs, enumerated before the internal disk, must not stand in for the
disk.

### 2.4 Measured today

**`measure_gpt`** (`measure_disk.c`), label `PartitionTables`, type
sha256, claim `partition-tables` in gate `inventory`.

- Which disks: for every GUID in `LOADER_TRUST_GELI_PARTS`, the parent
  disk of that partition, each disk once, in list order. Only fixed
  disks (`find_partition(..., true)`).
- What is hashed per disk (`gpt_update()`): the first 92 bytes of
  LBA 1, then `entries * entry size` bytes of the entry array starting
  at the LBA the header names. All of it in one running sha256 over
  all disks.
- Refusals: no `EFI PART` at LBA 1, entry size outside 128 to 4096,
  zero or more than 1024 entries, a read error, a listed partition not
  found. Each makes the measurement absent, which an armed claim
  reports as a failure.
- The expectation: `LOADER_TRUST_GPT_DIGEST` in `site.mk`, produced by
  `stage site mk` through the internal act `stage disk gpt measure`
  (`include/baseline.sh`), which reads the same bytes with `dd` and
  `od`. The record behind it: `stage disks add <stage> <partition>`,
  `stage disks show`, `stage disks drop`.
- Bound by workflow `disks-bind` (`elebake workflow show disks-bind`).

What the 92 bytes contain decides what the digest reacts to: the disk
GUID, the first and last usable LBA, the LBA of the backup header (so
the size of the disk), the number and size of entries, and both CRCs.
The array adds every type GUID, unique GUID, start, end, attribute bit
and name, the unused entries (zeros) included.

**`measure_witness_tables`** (`measure_disk.c`), label `WitnessTables`,
a byte, claim `witness-tables`. The same `gpt_update()` over the disk
of each present witness, compared with the receipt leaf
`loader.trust.inventory.witness.<name>.gpt` from `loader.trust.conf`.
This is how the cards' tables are covered: the cards differ in size,
so each has a receipt of its own instead of being a term in
`PartitionTables`. Its partner `diagnose_witness_tables` publishes
`witness.tables` with `match`, `differ`, `unreadable`, `none` or
`absent` per witness. Section 7.

**At run time.** `measure_geom <disk>` (`elvbootd/measure.sh`) is the
sha256 of `gpart backup <disk>`, meant for `PERIODIC`;
`measure_media_partitions <daN>` is the same for a medium that devd
just announced (`MEDIA`). The source calls `measure_geom` the runtime
twin of the loader's digest. It is a twin in purpose only: the loader
hashes header and array bytes, `gpart backup` prints neither unique
GUIDs, nor the disk GUID, nor CRCs. A re-created partition with the
same start, size, type and label moves the loader's digest and not the
twin's.

**By the firmware.** PCR 5 receives the GPT of the boot disk (the
card). That is why `PcrBank` excludes PCR 5 on a machine with two cards
of unequal size. The selecting leaf is `loader.trust.pcr.require`, as
`measure_record.c` reads it and ARSENAL 3.1 names it; TUTORIAL chapter
21 tells the story. See TUTORIAL_HW_PLATFORM.md.

### 2.5 Not measured, and how one would add it (proposal)

What `measure_gpt` leaves out:

- **The protective MBR**, LBA 0, boot code included.
- **The backup header and the backup array.** A table that differs
  only in the backup is one `gpart recover` (or one firmware repair)
  away from becoming the primary. That step does not pass unseen: the
  backup takes effect only through a primary that is damaged or
  rewritten, and a damaged primary makes the measurement absent, a
  rewritten one moves its digest.
- **The header beyond byte 92** and the sectors between the array and
  the first partition. Reserved space, normally zero, not covered by
  any CRC: room for a planted payload.
- **Disks without a listed GELI partition.** The disk set is derived
  from `LOADER_TRUST_GELI_PARTS`; a second internal disk that carries
  only plain partitions is never visited.
- **The CRCs are hashed, not checked.** A table with a wrong CRC and
  the expected bytes passes; that is harmless for the comparison (the
  baseline was taken from the same bytes) but the loader does not tell
  "corrupt" from "changed".
- **The set of disks.** Nothing counts the Block I/O handles; a disk
  added to the machine is invisible to these claims (the PCI list and
  the NVMe controller count see some of it, sections 5 and 8).

How an addition is written, following `measure_gpt`:

1. The function goes into `measure_disk.c` (already in `SRCS` of
   `stand/efi/loader/Makefile`), with the signature every provider has:
   `struct measurement measure_x(int argc, CHAR16 *argv[])`. It fills
   `.name` (the label a report shows) and `.type`, and sets `.present`
   only when everything was read.
2. Its prototype goes into `measurement.h`. That is the registration:
   `catalog.tbl` tells elebake to look for
   `struct measurement <name>(` in `measurement.h`, and
   `elebake stage measure <stage> loader` then lists it.
3. A `diagnose_x()` beside it, declared the same way, if a human
   should read more than pass or fail.
4. The expectation. Compiled in: a line in `site.mk`, written by a new
   act next to `stage disk gpt measure` in `include/baseline.sh`, plus
   a row in `template/tbl/baseline-demands.tbl` when the function
   reads a macro that has no meaning when empty. Or read at boot: an
   expectation of type `key` and a leaf in the signed
   `loader.trust.conf`, as `WitnessTables` does.
5. The records, as in `disks-bind`: `macro add`, `expectation add`,
   `claim add`, `gate claim add`, then `stage foundation check`.
6. If the new label is an identity of the machine, add it to the
   label list of `measure_class_identity` in `earlboot/measure.sh`
   (the list that today names `GeliHeaders` and `PartitionTables`), or
   `class-identity` will not see it fall.

A sketch for the backup table, *illustrative*, the name
`measure_gpt_backup` is proposed and does not exist:

```
/* PROPOSAL: the backup header (last LBA) and the array it points to */
static bool
gpt_backup_update(SHA256_CTX *ctx, EFI_HANDLE disk)
{
	/* block_geometry() gives the last LBA; read it, require
	 * "EFI PART", hash 92 bytes, then the array at le64(buf + 72),
	 * exactly as gpt_update() does for LBA 1 */
}
```

The cheaper variant: extend `gpt_update()` to hash LBA 0 and the
backup pair as well. It changes the meaning of an existing label, so
every provisioned `LOADER_TRUST_GPT_DIGEST` and every `.gpt` receipt
moves once, and the userland side (`stage disk gpt measure`, `stage
witness tables`) must change in the same commit. A separate label
keeps old receipts valid and says in the report which half fell.

### 2.6 Pitfalls

- **The digest contains the disk size.** The header names the backup
  LBA and the last usable LBA. A `dd` image written to a larger medium
  has a valid primary whose backup pointer is wrong; `gpart recover`
  fixes the pointer and thereby changes the digest.
- **Attribute bits move the digest.** `gpart set -a bootonce` on a
  BIOS-booted disk is a change the claim reports, and `bootfailed` is
  set by the system by itself.
- **A relabel is a change.** `gpart modify -l` rewrites 72 bytes of an
  entry and both CRCs.
- **Order is part of the value.** The disks are hashed in the order of
  the `disks` record. Dropping and re-adding a partition in another
  order gives another digest for an unchanged machine.
- **Userland reads through the kernel's view.** `stage disk gpt
  measure` reads `/dev/<disk>` with the sector size `diskinfo`
  reports; the loader reads with the firmware's `BlockSize`. They are
  the same on every sane disk; on a bridge that translates sector
  sizes they are not (section 9).

## 3 The EFI system partition

### 3.1 The ground

The ESP is a partition with type GUID
`c12a7328-f81f-11d2-ba4b-00a0c93ec93b` that holds a FAT file system
(uefi(8)). The specification wants FAT32 for fixed disks and allows
FAT12 and FAT16 on removable media; firmware in the field reads all
three, and some refuse a FAT32 below the size the format formally
requires. FreeBSD's installer creates 260 MB, as in the guest of
section 2.

The layout that matters:

- `\EFI\BOOT\BOOTX64.EFI`, the **fallback path** for amd64. Firmware
  that has no boot entry for a disk, or boots a removable medium,
  starts this file. uefi(8) lists the names of the other architectures.
- `\EFI\<vendor>\...`, a directory per operating system, reached only
  through a boot entry that names the file. FreeBSD's is
  `efi/freebsd/loader.efi` (loader.efi(8)).
- FreeBSD mounts the ESP of a fixed installation at `/boot/efi`;
  `/boot/loader.efi` on the root file system is the copy the installer
  takes from, not the one the firmware starts.
- elvboot's directory on the card's ESP is `\EFI\elvboot\`: `medium`
  (one byte, the card's letter), `chain` and `chain-rescue` (the chain
  links the loader appends at every boot), written and read by
  `record.c` through `medium_open()`.

How the firmware finds what to start is the subject of
TUTORIAL_HW_EFI.md (BootOrder, Boot####, BootNext, BootCurrent). The
disk half of it is here: a Boot#### entry holds a device path whose
`HD()` node names the partition by **number, start LBA, size and
signature**, the signature being the partition's unique GUID. The
firmware matches that node against the partitions it enumerated, so an
entry survives a move of the disk to another port, and it stops
matching when the partition is re-created, moved or resized. The
entry is often stored in the short form that begins at the `HD()`
node, without the hardware part.

For a removable medium there is no entry to match: the firmware
generates one per device and starts the fallback path.

What FAT gives no protection for:

- **No ownership, no permissions, no journal, no checksums.** Whoever
  can write the partition can replace any file, and a power cut during
  a write can leave a cross-linked directory.
- **Secure Boot verifies the one image it starts**, the signature
  embedded in `BOOTX64.EFI`. It verifies no other file on the ESP: not
  `medium`, not `chain`, not a second `.EFI` that another entry could
  name.
- **Timestamps** are local time without a zone, two-second resolution
  for the modification time. They are evidence of nothing.
- **Names are case-insensitive**; the on-disk short name is upper
  case, the long name keeps its case. `efi/boot/bootx64.efi` and
  `EFI/BOOT/BOOTX64.EFI` are one file to the firmware and to msdosfs,
  but two strings to a script that compares paths.

### 3.2 On the host

```
gpart show -p | grep efi                    # where an ESP is
mount -t msdosfs -o ro /dev/da1p1 /mnt      # look, without writing
ls -lR /mnt/EFI
sha256 /mnt/EFI/BOOT/BOOTX64.EFI
efibootmgr -v                               # root; the entries with paths
efibootmgr -E                               # root; the ESP this boot used
```

`efibootmgr -E` prints the FreeBSD device of the ESP the current boot
came from, derived from BootCurrent and its Boot#### entry; with `-d`
the UEFI device path, with `-p` the mount point (efibootmgr(8)). In
the bhyve guest both tools refuse without root (`efibootmgr: must be
run as root`), so no output is shown here.

Mount read-only for every look. A read-write mount of FAT updates
access dates and the dirty flag in the boot sector.

elebake's own acts on the ESP, all generated shell you can read first:

- `stage medium stamp <stage> <medium>` writes the letter into
  `EFI/elvboot/medium`.
- `stage medium identify <stage> <medium>` mounts read-only and says
  the letter.
- `stage push <stage> <medium>` mounts the ESP on the stage's own
  directory, checks the stamp, writes the tree and the loader,
  unmounts (TUTORIAL chapter 23). The loader's path on the medium is
  recorded as `EFI/BOOT/BOOTX64.EFI` (`include/stage.sh`, the medium
  record's `loaderpath`).

### 3.3 In the loader

The loader reaches its own ESP through the firmware, not through a
file system driver of its own: `LOADED_IMAGE_PROTOCOL` of its image
handle gives `DeviceHandle`; that handle carries
`SIMPLE_FILE_SYSTEM_PROTOCOL`; `OpenVolume()` gives the root
directory. `medium_open()` in `record.c` and `sha256_origin_file()` in
`measurement.c` both walk exactly this way. The consequence: the loader
reads the FAT with the firmware's FAT driver, and a file name is
resolved by the firmware's rules.

The boot tree (kernel, modules, `loader.conf`, the manifest) is not on
the ESP. On the cards it lives in a ZFS dataset on the second
partition (`stage boot tree`), which the loader opens with its own ZFS
reader after choosing `currdev`.

### 3.4 Measured today

- **`measure_origin_verified`** (`measurement.c`), label
  `OriginVerified`: the file the firmware says it loaded, read back
  from the ESP, against `/boot/loader.efi.signed` of the boot tree.
  Section 4.4 states it exactly.
- **`measure_chain`** (`measure_record.c`), label `ChainOnMedium`,
  claim `chain`: 1 iff the last link in `\EFI\elvboot\chain` equals the
  record's (TUTORIAL chapter 17).
- **`measure_medium_switch`** (`measure_record.c`), label
  `MediumSwitch`, claim `medium-switch`: the byte in
  `\EFI\elvboot\medium` against the letter the anchor recorded
  (section 7).
- **In earlboot**: `measure_esp_digest <file>` (`earlboot/measure.sh`)
  mounts the ESP (`$ELV_ESP`) read-only and returns the sha256 of one
  file, for example `EFI/BOOT/BOOTX64.EFI`.
- **In elvbootd**, `MEDIA` phase: `measure_media_bootcode <daN>` is the
  sha256 of `EFI/BOOT/BOOTX64.EFI` on the first partition of a medium
  that just appeared; `measure_media_chain <daN>` compares the last 32
  bytes of `EFI/elvboot/chain` with the link earlboot persisted.
- **By libsecureboot**: every file of the boot tree against the signed
  manifest. That is the ZFS side, not the ESP.

### 3.5 Not measured, and how one would add it (proposal)

- **The inventory of the ESP.** Nothing lists the directory tree. A
  second `.EFI` file, or a `\EFI\<vendor>\` directory that a foreign
  boot entry could name, is unseen. Proposal: a loader measurement
  that walks the volume through `EFI_FILE_PROTOCOL` (`Read()` on a
  directory returns `EFI_FILE_INFO` records), sorts the paths, and
  hashes `path` plus size for every file, with `chain`, `chain-rescue`
  and any other file the loader itself appends to excluded by name.
  The expectation would be a receipt in `loader.trust.conf`, taken by
  elebake after `stage push`, because the ESP changes at every rollout
  and never between rollouts.
- **The FAT boot sector** (BPB, volume serial, FAT type, cluster size)
  and the FAT's reserved sectors. Proposal: hash the reserved region
  of the partition through Block I/O, as `measure_geli` hashes a
  sector; the BPB names its length.
- **Free clusters.** Data in unallocated clusters is invisible to a
  directory walk. Only a whole-partition hash covers it, and that
  conflicts with a file the loader appends to at every boot. The
  design answer is the one `card-grow` gives for the card's tail: leave
  no room, or move the appended state off the FAT.
- **The entry itself** (which partition the firmware was told to
  start): the next section.

### 3.6 Pitfalls

- **Two ESPs, one machine.** With an internal disk that also carries
  an ESP, the firmware may start the internal fallback loader when the
  card is absent or slow. `BootMarker` and `LoadOrigin` exist to make
  that boot visible; neither prevents it.
- **Firmware that edits the ESP.** Some firmware writes its own files
  or "repairs" boot entries after a failed boot. An inventory digest
  of the ESP will report it, which is the point, but expect it after
  firmware updates.
- **The loader writes to the ESP at every boot** (`chain`). The card
  therefore cannot be write-protected while booting, and a power cut
  in that moment hits a file system without a journal (section 9).
- **msdosfs mounts dirty volumes.** After an unclean boot the volume's
  dirty flag is set; `fsck_msdosfs` changes the volume, so run it on
  purpose, not from a script that then takes a receipt.

## 4 Device paths and the load origin

### 4.1 The ground

A device path is a packed list of nodes, each with a type, a subtype
and a length, ending with an end node (type `0x7f`, subtype `0xff`).
It describes how the firmware reaches a device: from a root bridge
down through buses to a medium and, optionally, a file. The nodes
that matter for disks:

- `PciRoot(0x0)` (an ACPI node): the PCI root bridge.
- `Pci(device,function)`: one hop on the bus. A disk behind a bridge
  has several.
- `NVMe(namespace id,EUI-64)`: an NVMe namespace. The node carries the
  namespace's 8-byte EUI-64, an identity the drive reports itself.
- `Sata(port,multiplier port,lun)` and `USB(port,interface)`: where
  the device is plugged, not what it is. USB paths chain one node per
  hub.
- `HD(number,GPT,signature,start,size)`: a partition. 42 bytes:
  partition number, start LBA, size in LBAs, 16 signature bytes, the
  table format (2 for GPT), the signature type (2 for a GUID). With a
  GPT the signature is the partition's unique GUID in its on-disk byte
  order.
- `File(\EFI\BOOT\BOOTX64.EFI)`: a path inside the file system of the
  preceding node, UTF-16.

`gpart list` prints the `HD()` node of every partition as `efimedia`
(section 2.2).

### 4.2 On the host

```
efibootmgr -v                      # root: entries with their device paths
efibootmgr -u /boot/efi/EFI/BOOT/BOOTX64.EFI   # a Unix path as a device path
efivar -l                          # root: the variable names
efivar --device-path --name <guid>-<name>      # decode one as a device path
efivar --load-option --name 8be4df61-93ca-11d2-aa0d-00e098032b8c-Boot0001
efidp -p                           # text to binary (stdin)
efidp -f                           # binary to text (stdin)
```

All of these are in efibootmgr(8), efivar(8) and efidp(8). efidp(8)
also documents the translators `-u` (`--to-unix`) and `-e`
(`--to-efi`) between device path text and Unix paths. `efivar
--load-option` decodes a variable as a boot option with its paths,
which is the quickest way to see whether an entry is stored in full
or in the short form starting at `HD()`.

An entry as text looks like this (*illustrative*, composed from the
node forms above, not captured):

```
PciRoot(0x0)/Pci(0x14,0x0)/USB(0x5,0x0)/HD(1,GPT,xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx,0x800,0x82000)/File(\EFI\BOOT\BOOTX64.EFI)
```

elebake reads the origin without any of these decoders: the act
`stage site mk origin` reads BootCurrent and the Boot#### variable it
names with `efivar --no-name --name ... --binary`, and
`template/awk/loadoption-origin.awk` walks the load option by hand:
attributes (4 bytes), file path list length (2), the description up to
its double zero, then node by node to the first `HD()` node of 42
bytes whose signature type is 2.

### 4.3 In the loader

The loader asks for its own origin:

- `BS->HandleProtocol(IH, &LOADED_IMAGE_PROTOCOL, &img)` on its image
  handle.
- `img->DeviceHandle` is the handle of the partition it was loaded
  from; `efi_lookup_devpath()` gives that handle's device path.
- `img->FilePath` is the path of the file, one or more `File()` nodes.

`stand/efi/libefi/devpath.c` holds the helpers the fork uses:
`efi_devpath_name()` (path to text, through the firmware's
to-text protocol), `efi_devpath_trim()` (cut the last node),
`efi_devpath_handle()` (path to handle), `efi_devpath_last_node()`,
`efi_devpath_match()`. The stock loader uses the same information to
choose `currdev` (`find_currdev()` in `stand/efi/loader/main.c`:
`rootdev`, then `uefi_rootdev`, then the boot entry, then the device
it was loaded from).

### 4.4 Measured today

**`measure_origin`** (`measurement.c`), label `LoadOrigin`, sha256.

- What is read: the device path of `img->DeviceHandle`, the first
  node of type media, subtype hard drive, signature type GUID
  (`origin_partition_guid()`).
- What is hashed: the 36 characters of that GUID as canonical
  lowercase text, without a newline. Nothing else: not the partition
  number, not start or size, not the hardware nodes before it, not the
  file path.
- Absent when no such node exists (a loader started from the network
  or from an MBR medium).
- The expectation: `LOADER_TRUST_ORIGIN_DIGEST`, which `stage site mk`
  writes through the act `stage site mk origin`: the sha256 of the
  same text form, taken from the `HD()` node of the Boot#### entry that
  **BootCurrent** names. When that cannot be read, the act prints a
  note, no line, and `LoadOrigin` stays asleep (the claim skips).
- `diagnose_origin` publishes the leaf `origin` in clear:
  `<partition-guid>:<file-path>`.

Note the asymmetry. The loader hashes where the firmware **did** load
it from; site mk hashes where the entry of the generating boot **says**
to load from. They are the same partition when site mk runs in a boot
that came from the card through its entry.

**`measure_origin_verified`** (`measurement.c`), label
`OriginVerified`, a byte.

- What is read first: the file named by the `File()` nodes of
  `img->FilePath`, concatenated, opened through the Simple File System
  of `img->DeviceHandle`, read in 4 KiB chunks, sha256
  (`sha256_origin_file()`).
- What it is compared with: the sha256 of `/boot/loader.efi.signed`
  read through the loader's own file layer from the boot tree
  (`sha256_bootfs_file()`).
- Value 1 iff the two digests are equal. Absent when the origin file
  cannot be read; 0 when the reserve cannot be read or differs.
- Why this chains anywhere: `/boot/loader.efi.signed` is a `verify`
  prerequisite (TUTORIAL chapter 13), so it is checked against the
  signed manifest by `PrereqsVerify`. Equal digests tie the file on
  the unprotected FAT to the manifest without parsing the manifest
  here.

The reference database binds neither as a claim (the claim column of
ARSENAL 3.1 is empty for both). `LoadOrigin` is in the identity list
of earlboot's `measure_class_identity`, so it is ready to be bound.
By analogy with `disks-bind`, *illustrative* (the record names
`load-origin` and `origin-verified` are proposals; the macro stem
follows the rule "stem minus `_DIGEST` plus `_EXPECTED`" stated in
that workflow):

```
elebake macro add ORIGIN_DIGEST sha256 LoadOrigin
elebake expectation add load-origin macro - ORIGIN_EXPECTED
elebake claim add load-origin measure_origin diagnose_origin origin load-origin
elebake expectation add origin-verified byte OriginVerified 1
elebake claim add origin-verified measure_origin_verified - - origin-verified
elebake gate claim add loaderlock load-origin
elebake gate claim add loaderlock origin-verified
elebake stage foundation check <stage>
```

`OriginVerified` needs the boot tree, so it belongs in `PHASE_LOADER`
or later, not in `PHASE_BOOT`.

### 4.5 Not measured, and how one would add it (proposal)

- **The rest of the `HD()` node**: partition number, start and size.
  Two partitions cannot share a GUID on one disk, but a clone on a
  second medium has the same GUID at the same or another offset.
  Proposal: hash the 42 bytes of the node instead of the GUID text; the
  awk program already has them in hand.
- **The hardware part of the path** as a tell, not as an identity:
  whether the origin is `USB(...)` or `NVMe(...)` answers "did this
  boot come from the card slot or from an internal disk". Proposal: a
  byte measurement "origin is removable", from
  `EFI_BLOCK_IO->Media->RemovableMedia` of the parent handle, the
  helper `handle_removable()` in `measure_disk.c` already exists.
- **The file path.** `LoadOrigin` passes for any file on the right
  partition. Proposal: include the `File()` text, upper-cased, in the
  hashed string; today only the diagnosis shows it.
- **The NVMe node's EUI-64** of the internal disks: a drive identity
  that costs no pass-through command (section 5.5).
- **The running image against the file.** `OriginVerified` hashes the
  file at rest now. The image in memory is `measure_image`
  (`RunningImage`), compared by earlboot; TUTORIAL_HW_PLATFORM.md.

### 4.6 Pitfalls

- **A device path is a route, not an identity.** `USB(0x5,0x0)` is a
  port; the same card in the other port has another path, and another
  card in this port has the same one. `Pci(...)` numbers change when
  a firmware update re-enumerates bridges or a card is added. Only the
  `HD()` signature and the NVMe EUI-64 come from the device.
- **The loader's word about itself.** `measurement.c` says it in the
  comment above the origin code: a hostile loader lies or stays
  silent. The value is that the honest loader publishes something the
  later links can check, and that a forger has to keep more stories
  consistent.
- **BootCurrent after a fallback boot.** When the firmware started the
  card through a generated entry, BootCurrent may name an entry without
  an `HD()` node, or one that is gone at the next boot. Then `stage
  site mk` writes no origin line. Run it in a boot that came through
  the provisioned entry, the one that also carries the marker.
- **The cards share one origin.** They are clones with one partition
  GUID, so one `LOADER_TRUST_ORIGIN_DIGEST` fits both. It also fits
  every other copy of the card.
- **Short-form entries** have no hardware part at all. A script that
  expects `PciRoot` at the start of every entry breaks on them;
  `loadoption-origin.awk` does not, it walks to the first `HD()` node.

## 5 NVMe and other disk identity

### 5.1 The ground

What a disk says about itself, and what of it an attacker can set:

- **NVMe Identify Controller** (admin command 06h, 4096 bytes): serial
  number (20 characters), model number (40), firmware revision (8),
  and capability fields, among them the number of firmware slots and
  whether the controller supports security commands. In FreeBSD's
  `struct nvme_controller_data` (`sys/dev/nvme/nvme.h`) the first
  three are `sn`, `mn` and `fr`.
- **NVMe Identify Namespace**: size, LBA formats, and two identifiers,
  `eui64` (8 bytes) and `nguid` (16 bytes). The EUI-64 is the one the
  firmware puts into the `NVMe()` device path node.
- **The SMART / Health log page** (log page 02h): power cycles, power
  on hours, unsafe shutdowns, data units read and written. Counters
  the controller keeps and no host command resets.
- **The firmware slot log page** (03h): which slot is active and the
  revision string in every slot.
- **SATA**: ATA IDENTIFY DEVICE with model, serial, firmware revision,
  the world wide name, and the security feature set (enabled, locked,
  frozen).
- **USB mass storage and card readers**: a SCSI INQUIRY with vendor,
  product and revision, and the unit serial number page. With a card
  reader this is the **reader's** identity; whether the card's own
  serial comes through depends on the reader.

All of it is self-reported. A serial number is an identity against
confusion and against the casual swap, and a tell when it changes; it
proves nothing against a device built to lie. The counters are
different in kind: the claim on them is not "this value" but "moved by
exactly one boot's worth", which a replaced or cloned disk has to
track continuously.

### 5.2 On the host

```
nvmecontrol devlist                 # controllers and namespaces
nvmecontrol identify nvme0          # the controller: serial, model, firmware
nvmecontrol identify -n 1 nvme0     # one namespace (or: identify nvme0ns1)
nvmecontrol ns identify -n 1 nvme0  # the same data through the ns family
nvmecontrol logpage -p 2 nvme0      # SMART / health
nvmecontrol logpage -p 3 nvme0      # firmware slots
camcontrol devlist                  # everything CAM sees
camcontrol identify ada0            # ATA IDENTIFY
camcontrol inquiry da1              # SCSI INQUIRY: vendor, product, revision
camcontrol inquiry da1 -S           # the serial number alone, for scripts
camcontrol security ada0            # the ATA security state
diskinfo -s nda0                    # the disk ident, usually the serial
diskinfo -p nda0                    # the physical path, when known
```

Where the options were checked: `camcontrol` and `diskinfo` against
the manual pages of the machine this was written on. `nvmecontrol` is
not installed in the bhyve guest used for this chapter, so its
subcommands and flags (`devlist`, `identify [-v] [-x] [-n nsid]`,
`ns identify`, `logpage -p`) were checked against
`sbin/nvmecontrol/nvmecontrol.8` of the fork's source tree instead.
All of them need root (`camcontrol: couldn't open /dev/xpt0:
Permission denied` in the guest), and their output is a real machine's
fingerprint, so none is printed here.

`nvmecontrol identify -v` prints more fields, `-x` the raw hex. The
serial, model and firmware revision lines of the controller and the
EUI-64 and NGUID lines of the namespace are the ones to copy into the
owner's notes.

### 5.3 In the loader

`nvme.c` talks to the drive through the firmware's
`EFI_NVM_EXPRESS_PASS_THRU_PROTOCOL`. The protocol is declared in the
file itself, in the shape the UEFI specification gives it, because the
stock EFI headers of the loader do not carry it. What the code does,
exactly:

- `nvme_smart()` locates every handle with the protocol
  (`LocateHandleBuffer`), and for each sends one admin command through
  `PassThru`: Get Log Page (opcode 02h), log page 02h, namespace
  `0xffffffff`, into a buffer aligned to the controller's `IoAlign`,
  with a timeout of one second (`smart_of()`).
- It keeps five counters of the **first controller that answers**:
  power cycles, power on hours, unsafe shutdowns, data units read and
  written (the low 64 bits of each 128-bit field).
- Every answering controller is counted in `controllers`.
- The result is cached for the boot.

It sends **no Identify command**. Serial, model, firmware revision,
EUI-64 and NGUID are not read anywhere in the loader. `nvme.h` says
what the file assumes: the boot disks are NVMe and the firmware
exposes the pass-through protocol for them.

For non-NVMe disks the firmware offers `EFI_ATA_PASS_THRU_PROTOCOL`
and `EFI_EXT_SCSI_PASS_THRU_PROTOCOL`; the fork uses neither.

### 5.4 Measured today

All of these live in `measure_record.c` and use `nvme_smart()`:

- **`measure_nvme`**, label `NvmePresent`, claim `nvme` in
  `kernellock`: 1 iff a controller answered the SMART page.
  `diagnose_nvme` publishes the leaf `nvme` as
  `controllers=N,cycles=...,hours=...,unsafe=...,written=...`, or
  `none`.
- **`measure_counter_step`**, label `CounterStep`, claim
  `counter-step`: among the anchors that must advance by exactly one
  since the record is the NVMe power-cycle count.
- **`measure_smart_step`**, label `SmartStep`, claim `disk-step`:
  hours and data units moved by a boot's worth only, against the
  shutdown index and the window `loader.trust.smart.step.units.max`.
  `diagnose_smart_step` publishes `smart.step`.
- **`measure_unsafe_step`**, label `UnsafeStep`, claim `unsafe-step`:
  the unsafe-shutdown count did not move.
- **`measure_storage_gap`** and **`measure_clock_order`** use the
  power-on hours as one of the clocks (TUTORIAL chapter 22).

At run time: `measure_smart <nvmeN>` in `earlboot/measure.sh` reads
the power-cycle count with `nvmecontrol logpage -p 2`,
`measure_smart_step` and `measure_smart_quiet` compare it with the
book; `measure_smart_clone` turns a disk read whole into a class
(`tells-narrow`). In elvbootd, `measure_media_serial <daN>` is
`camcontrol inquiry <daN> -S` for a medium that just appeared.

`measure_disk.c` itself measures nothing of the drive's identity: it
finds partitions by GUID and hashes sectors (sections 2 and 6).

### 5.5 Not measured, and how one would add it (proposal)

- **Drive identity in the loader.** Proposal `measure_nvme_identity`
  (a proposed name): one more admin command in `nvme.c`, Identify
  Controller (opcode 06h, CNS 1 in CDW10), and a sha256 over serial,
  model and firmware revision of every answering controller, sorted by
  serial so that enumeration order does not matter. The expectation is
  compiled in or learned from a trusted boot with `stage baseline learn`.
  The firmware revision should be a label of its own: it moves at
  every drive firmware update, the serial never.
- **The cheap version of the same**: the EUI-64 from the `NVMe()` node
  of the internal partitions' device paths. No pass-through, a few
  lines beside `handle_part_guid()`. Weaker, because the firmware
  copies it into the path.
- **Firmware slots** (log page 03h): the active slot and every slot's
  revision. A drive firmware flashed into a spare slot and activated
  at the next reset shows here before it runs.
- **SED and Opal state**: whether locking is enabled, whether a range
  is locked, whether the shadow MBR is active. A drive that presents a
  shadow MBR shows the firmware a different disk than the one the
  kernel later sees. This needs the Security Receive command (TCG
  Level 0 Discovery) through the same pass-through; it is the largest
  of these additions. For SATA the equivalent tell is the "frozen" bit
  of the security feature set, which `camcontrol security` shows on
  the host.
- **Which controller the counters come from.** With two NVMe drives
  the loader takes the first handle the firmware returns, and
  `earlboot`'s `measure_smart` takes the device it is given. Nothing
  ties the two to the same drive. Proposal: publish the serial (or its
  digest) beside the counters in `diagnose_nvme`, and select by it.
- **SATA and USB identity in the loader**: the ATA and SCSI
  pass-through protocols. Only worth it on a machine whose internal
  disks are not NVMe.

### 5.6 Pitfalls

- **"The first controller that answers"** is an enumeration order. A
  second NVMe drive added to the machine, or a firmware update that
  reorders handles, makes the record's counters come from another
  drive: `CounterStep`, `SmartStep` and `UnsafeStep` fall together.
  `controllers=` in the `nvme` leaf is where it shows.
- **Power-on hours tick in hours.** Windows built on them are coarse
  by construction.
- **No pass-through, no counters.** Firmware that does not install the
  protocol, a drive behind a RAID or VMD mode, and every virtual disk
  that is not an emulated NVMe leave `NvmePresent` at 0 and every
  SMART-based claim absent.
- **Serial strings are padded with spaces** and some bridges swap or
  truncate them. Hash the field as read, not as printed, and take the
  expectation with the same code path.
- **A card reader hides the card.** The serial `camcontrol inquiry -S`
  returns for `da1` may be the reader's. Two cards in one reader are
  then one serial; the card's identity in elvboot is its GELI metadata
  instead (section 7).

## 6 GELI and the encrypted root

### 6.1 The ground

GELI keeps its metadata in the **last sector of the provider** it
encrypts (geli(8), `init`). The structure is `struct g_eli_metadata`
(`sys/geom/eli/g_eli.h`):

- `md_magic` and `md_version`
- `md_flags`: among them `BOOT` (set by `-b`), `GELIBOOT` (`-g`),
  `AUTH` (data authentication, `-a`), `ONETIME`, `NODELETE` (`-T`),
  `AUTORESIZE`
- `md_ealgo`, `md_keylen`, `md_aalgo`: the algorithms
- `md_provsize`: the size of the provider, so that the metadata of a
  partition is not accepted on a disk of another size
- `md_sectorsize`: the sector size of the decrypted provider
- `md_keys`: a bit mask of the used key slots (two slots exist)
- `md_iterations`: the PKCS#5v2 iteration count, or -1 when a slot
  uses key files only
- `md_salt`
- `md_mkeys`: the master key, encrypted once per slot with that slot's
  user key
- `md_hash`: an MD5 over the structure, a checksum against corruption

Two flags are easy to confuse (geli(8)):

- `-b`: "try to decrypt this partition during boot, before the root
  partition is mounted". The **kernel** attaches it, asking or taking
  keys handed over by the loader. `/boot` lives elsewhere, unencrypted.
- `-g`: "enable booting from this encrypted root filesystem. The boot
  loader prompts for the passphrase and loads loader(8) from the
  encrypted partition". The **loader** attaches it.

`geli configure` sets and clears both later (`-b`/`-B`, `-g`/`-G`).

What in this sector matters for integrity:

- **Nothing in it is authenticated before a key is tried.** The MD5 is
  not keyed. Whoever can write the sector can set the flags, the
  iteration count, the salt and the slots.
- **The slots are the access list.** A second slot added by an
  attacker who once had the master key is a permanent door. A slot
  restored from an old backup is a door the owner believed closed.
- **The iteration count is a cost the reader pays.** A planted
  provider that asks for 2^31 iterations holds a boot for hours.
- **The flags decide who prompts.** A cleared `BOOT` flag makes the
  kernel skip the provider; a set `GELIDISPLAYPASS` echoes stars.

Behind GELI is ZFS, and its identity is measurable state too: the
pool GUID, the `bootfs` property (which dataset the pool boots), and
the boot environments below it.

### 6.2 On the host

```
geli dump nda0p1                 # the metadata sector, decoded
geli list                        # attached providers: flags, algorithms
geli status                      # one line per attached provider
geli backup nda0p1 /path/file    # the sector into a file
geli version nda0p1              # the metadata version of a provider
zpool get guid,bootfs zroot      # the pool's identity and its boot dataset
bectl list                       # the boot environments
```

All in geli(8), zpool-get(8), zpoolprops(7) and bectl(8). In the bhyve
guest the GELI class is not loaded and ZFS cannot be (`geli: Command
'status' not available; try 'load' first.`), so no output is shown.

`geli dump` reads the provider without attaching it and prints every
field of 6.1, the encrypted master keys included. Its output is
sensitive in the way a password hash is: it is what an offline attack
on the passphrase needs. Keep it out of logs and tickets.

`geli init` writes a backup of the metadata to `/var/backups/<prov>.eli`
unless told otherwise (`-B`); `geli restore` writes a backup onto a
provider and refuses another size without `-f`.

elebake's own readers, all pinned to `sudo sh`:

- `stage disk geli measure` (internal, part of `stage site mk`): the
  last 512 bytes of the provider with `dd`, the size from `diskinfo`.
- `stage witness measure <stage>`: `geli dump` for the geometry, then
  the label regions and the metadata sector.

### 6.3 In the loader

Three pieces, in the order a boot meets them.

**The stock reader, `stand/libsa/geli`.** `geli_taste()` in
`geliboot.c` reads the last sector of a partition, decodes it with
`eli_metadata_decode()`, and keeps the provider only when `GELIBOOT`
is set. The fork's interventions here are small: GELI in the loader
learns key files, and the loader derives the root's user key (ARSENAL
section 12).

**The TPM's key file, `tpm_keyfile.c`.** `tpm_keyfile_prepare()` runs
once per typed line. It reads the stage's leaves
(`loader.trust.tpm.key.handle`, `.keyfile.handles`, `.keyfile.pcrs`,
`.keyfile.providers` and the duress leaves), opens a session to the
TPM, and when the TPM releases the sealed bytes it places them as a
preloaded file of type `<prov>:geli_keyfile<n>`, at the next free
index after the files `loader.conf` preloaded. The TPM side is
TUTORIAL_HW_PLATFORM.md and
[how-the-disk-opens](articles/how-the-disk-opens.md).

**The dialog and the derivation, `geli_open.c` and `geli_keys.c`.**

- `geli_open_ensure()` asks `GELI passphrase:` up to
  `loader.trust.geli.tries` times (default 3). Each line goes to
  `tpm_keyfile_prepare()` first (not on the rescue way), then to
  `geli_keys_prepare()`, then is wiped. When the tries are spent it
  raises the halt counter and halts.
- `geli_keys_prepare()` opens `disk0:` to `disk7:` as whole disks,
  skips every disk the firmware calls removable (except on the rescue
  way, where the card itself must open), and walks the partition table
  with `ptable_iterate()`.
- `keys_taste()` reads each partition's last sector itself. Unlike
  the stock taste it keeps providers with `BOOT` **or** `GELIBOOT` and
  drops `ONETIME`: the root the kernel attaches (`-b`, here with
  `AUTH`, which the loader cannot read) is exactly the provider whose
  key is wanted.
- `keys_derive()` builds the user key the kernel's way: HMAC over the
  provider's key files in the kernel's naming order, then the
  passphrase part (PBKDF2 with `md_iterations`, computed once), and
  tests it with `g_eli_mkey_decrypt_any()`. A slot of key files alone
  is tried first when the TPM released its file. A provider asking
  more than `GELI_ITERATIONS_MAX` (2^24) iterations is skipped with a
  console line.
- The derived keys go into geliboot's key buffer (`geli_add_key()`)
  and reach the kernel in the keybuf, so the kernel asks nothing.
- `geli_keys_reason()` keeps a line about what was seen, per disk and
  per provider (`it=`, `v=`, `prov=ok|off`, the key file sets tried,
  `keyfiles`, `key` or `nokey`), for the record's diagnosis.
  `prov=off` means the metadata's provider size is not the partition's
  size.

The loader attaches nothing and decrypts no data sector.

### 6.4 Measured today

- **`measure_geli`** (`measure_disk.c`), label `GeliHeaders`, sha256,
  claim `geli-headers` in gate `inventory`. For every GUID of
  `LOADER_TRUST_GELI_PARTS`, in order: the partition on a fixed disk,
  its last block, and of that block the **last 512 bytes**; one sha256
  over all of them. Absent on an empty list, a missing partition or a
  read error. The expectation is `LOADER_TRUST_GELI_DIGEST` from
  `stage site mk`. Bound by workflow `disks-bind`.
- **`measure_geli_slot`** (`measure_record.c`), label `GeliSlot`,
  claim `geli-slot`: 1 iff the provider opened through slot 0
  (`geli_keys_files_slot()`), 0 through the recovery slot.
  `diagnose_geli_slot` publishes `geli.slot` as `slot0`, `slot1` or
  `closed`.
- **`measure_tpm_keyfile`**, label `TpmKeyfile`, claim `tpm-keyfile`:
  the TPM released the file and every named provider got it.
- **The record** is keyed from the GELI user key: `diagnose_record`
  shows a short fingerprint of it (`geli=`), and a changed slot starts
  a new chain once (TUTORIAL chapter 21).
- **The witnesses** (`measure_disk.c`): containers nobody opens at
  boot, the rescue partition of the card and the quarantine. For each
  name in `loader.trust.inventory.witnesses` the conf carries `.guid`,
  `.medium`, `.digest` and optionally `.gpt`.
  - The **medium** is the sha256 of the container's GELI metadata
    (`witness_medium()`).
  - The **digest** (`witness_digest()`) covers ZFS vdev labels 0 and 1
    (the first 512 KiB of the provider), labels 2 and 3 (the last
    512 KiB of the provider size aligned down to 256 KiB), and the
    partition's last sector. With `AUTH` the regions are scaled by
    GELI's own geometry, computed from the metadata as the kernel
    does.
  - `measure_witness_labels` (`WitnessLabels`), `measure_witness_present`
    (`WitnessPresent`), `measure_witness_tables` (`WitnessTables`),
    `measure_witness_slot` (`WitnessSlot`), `measure_witness_anchor`
    (`WitnessAnchor`); the diagnoses `diagnose_witness`
    (`witness.state`), `diagnose_witness_tables`,
    `diagnose_witness_anchor`.
  - The reasoning, six witnesses from different roots of trust, is
    TUTORIAL chapter 26; the procedure is workflow `witness-learn`.

Why a container nobody opens still has a state: every ZFS transaction
group writes a new uberblock into the labels, so the ciphertext of the
labels moves with every write to the pool, and the hash needs no key.

At run time, earlboot's `measure_rootdev` returns
`vfs.root.mountfrom`: which root the kernel actually mounted.

### 6.5 Not measured, and how one would add it (proposal)

- **GELI providers that are not listed.** `measure_geli` visits the
  listed GUIDs. A new GELI partition on an internal disk moves
  `PartitionTables` (when that disk is in the set), but its metadata is
  never hashed, and `geli_keys_prepare()` will taste it. Proposal: a
  count of GELI-looking last sectors over all fixed partitions,
  expected to equal the number of listed ones; `geli_keys.c` already
  counts `gelis` per disk for its diagnosis.
- **The decoded fields.** The digest says "changed", not what.
  Proposal: a `diagnose_geli` that decodes each listed sector with
  `eli_metadata_decode()` and publishes version, flags, `md_keys` and
  iterations per provider, never salt or master keys. A fallen
  `GeliHeaders` then reads "slot mask 3 instead of 1".
- **The iteration count as a claim of its own**: a lowered count is a
  weakened passphrase slot with an otherwise valid header.
- **The pool behind the container.** The pool GUID and the `bootfs`
  of the production pool are unmeasured in the loader; the root is
  guarded as a string by `KenvGuard` (`vfs.root.mountfrom` among the
  guarded variables), and earlboot can compare `measure_rootdev`.
  Proposal: for the pool the loader boots from, hash the pool GUID and
  the boot dataset's GUID as the loader's ZFS reader knows them, with
  an expectation in `loader.trust.conf`. For the encrypted production
  pool the loader cannot read anything past the labels' ciphertext;
  its identity belongs in earlboot (`zpool get guid,bootfs`), as a new
  measurement in `earlboot/measure.sh` beside `measure_rootdev`.
- **The boot environment.** Which boot environment is active is a
  property of the pool. A proposal for earlboot: the sha256 of
  `bectl list -H` reduced to names and active flags, learned and
  compared like any other value.
- **The first sectors of a GELI provider on the card's boot pool
  partition.** The card's boot tree is in a plain ZFS dataset whose
  files libsecureboot verifies; the pool's own labels and unallocated
  space are not witnessed. The whole-card receipt of
  `stage witness measure full` does not cover them either (see the
  note in 7.4).

### 6.6 Pitfalls

- **Slots after a rotation.** `geli setkey` moves `GeliHeaders`; the
  workflows `tpm-seal` and `tpm-rotate` end with `stage site mk` and a
  rebuild for that reason. The arsenal says so in one line: after
  `tpm-rotate` the fall is expected.
- **Backup and restore is a replay channel.** `/var/backups/<prov>.eli`
  and every `geli backup` file hold an old access list. Restored, it
  re-opens a slot the owner changed. `GeliHeaders` reports the restore
  at the next boot; nothing prevents it. Keep the backups where the
  recovery passphrase is kept, not on the machine.
- **Resize.** The metadata must move with the end of the provider:
  `geli resize -s <old size>` **before** the attach, as workflow
  `card-grow` spells out. The metadata then differs (`md_provsize`),
  so the card's medium identity changes and the witness has to be
  dropped and added again.
- **Authentication needs written sectors.** With `-a`, a sector never
  written since `geli init` fails its HMAC on read. `stage rescue card
  init` and `stage quarantine container init` write zeros over the
  whole provider, and `stage rescue card zero` does it after a grow.
- **512 against 4096.** The loader hashes the last 512 bytes of the
  last firmware block; site mk reads the last 512 bytes by size. On a
  4Kn disk both land on the same bytes only because GELI stores its
  metadata at the end of that block. `keys_taste()` and
  `witness_digest()` both try the block's start and its last 512
  bytes for that reason.
- **`geli dump` in a ticket** is a published password hash.

## 7 Removable boot media: the cards

### 7.1 The ground

The reference machine does not boot from its internal disks. The
loader, its kernel and the first key file are on a card the owner
carries; the internal disks hold only ciphertext. Two cards exist, `a`
and `b`, with the same tree: one in the slot, one in reserve, the way
back from a bad build (ARSENAL 10.1).

A card, as the commands of `include/stage.sh` and `include/rescue.sh`
address it:

- partition 1: the ESP, FAT, with `EFI/BOOT/BOOTX64.EFI` and
  `EFI/elvboot/` (`stage device <stage> <medium> </dev/node>` names
  this node, for example `/dev/da1p1`)
- a `freebsd-zfs` partition with the boot tree, addressed by GPT label
  (`stage boot tree <stage> <medium> <gpt-label> <pool/dataset>`)
- a GELI partition with the rescue system (`stage rescue card add
  <stage> <medium> <partition>`, for example `da1p3`)

The cards are clones (TUTORIAL chapter 14 for the tree being one to
one, chapter 23 for the cards): the same device node when inserted,
the same GPT labels, the same pool name, and, as `measure_disk.c`
notes, one GPT partition GUID. What tells them apart:

- **The stamp**: one byte in `EFI/elvboot/medium`. An identity, not a
  secret; a copied card copies it.
- **The medium**: the sha256 of the rescue partition's GELI metadata.
  Every `stage rescue card init` wrote its own salt and master key, so
  two cloned tables still carry two different metadata sectors.
- **The size**, and with it the GPT header.

### 7.2 On the host

```
gpart show -l da1                               # the card's table and labels
elebake stage medium identify <stage> b         # which card is in: the stamp
elebake stage witness check <stage>             # labels and table against receipts
elebake stage witness check full <stage>        # the long read, minutes per card
elebake stage rescue verify <stage> b           # the rescue root against its baseline
elebake stage rescue status <stage>
elebake stage backup list <stage> b
```

The card proving itself. `stage push` begins with `stage medium
ensure` (an internal step: the stage exists, the medium is registered,
its boot tree is bound) and mounts through `stage medium mount`, which
reads the stamp before the first write. From TUTORIAL chapter 23:

```
$ ./elebake.sh stage medium mount illyria-boot a
mkdir -p '/home/brj/.elebake/tutorial/stage/illyria-boot/mnt/a'
mount -t msdosfs '/dev/da1p1' '/home/brj/.elebake/tutorial/stage/illyria-boot/mnt/a' || { ... exit 1; }
s=$(cat '/home/brj/.elebake/tutorial/stage/illyria-boot/mnt/a/EFI/elvboot/medium' 2>/dev/null)
[ -n "$s" ] || { umount '...'; printf '# Error: medium a: no stamp on %s -- a fresh card: stage medium stamp illyria-boot a first, then push\n' '/dev/da1p1' >&2; exit 1; }
[ "$s" = 'a' ] || { umount '...'; printf '# Error: medium a: the card in %s carries stamp %s -- wrong card, nothing written\n' '/dev/da1p1' "$s" >&2; exit 1; }
printf '# medium a mounted read-write on %s (stamp verified)\n' '...' >&2
```

A fresh card has no stamp and is refused with the pointer to `stage
medium stamp`, the one act in which a human names a card. The wrong
card is refused before anything is written.

The other card commands, by purpose:

- Put the tree on it: `stage push <stage> <medium>`; in steps `stage
  pool import`, `stage tree sync`, `stage tree verify`, `stage tree
  close`.
- Take a card you trust as the description: `stage adopt <stage>
  <medium>`.
- Keep and return to a state: `stage backup`, `stage backup list`,
  `stage rollback <stage> <medium> [<label>]`.
- The rescue partition: `stage rescue card init`, `stage rescue
  passphrase`, `stage rescue push`, `stage rescue verify`, `stage
  rescue card open|close|zero|rekey`.
- The quarantine is not a card but an internal container: `stage
  quarantine partition add`, `stage quarantine container init`, `stage
  quarantine push`, `stage quarantine verify` (TUTORIAL chapter 27).
  It is witnessed like a card.

### 7.3 In the loader

- The stamp: `record_medium_letter()` in `record.c` opens
  `\EFI\elvboot\medium` on the load origin and accepts one ASCII
  letter.
- The chain: `record_medium_append()` appends this boot's link to
  `chain` (or `chain-rescue` on the rescue way).
- The witnesses: `witness_state()` in `measure_disk.c`. It finds the
  partition by the receipt's GUID, **without** the fixed-disk
  restriction, hashes its GELI metadata, and decides: metadata not
  equal to the receipt's medium means "the other card is in the slot",
  state absent, not a failure; equal medium and equal digest is
  `match`; equal medium and another digest is `differ`.
- On the rescue way (`offer_act`), `geli_keys_prepare()` tastes
  removable disks too, so the card's rescue partition can open; the
  TPM is not asked ([the-rescue-boot](articles/the-rescue-boot.md)).

### 7.4 Measured today

- `MediumSwitch` (`measure_medium_switch`, claim `medium-switch`, gate
  `tellwatch`): the stamp equals the letter the anchor recorded. A
  tell, never a prompt: the owner rotates cards.
- `ChainOnMedium` (`measure_chain`, claim `chain`): the card carries
  the link of the last boot. A boot from the other card in between
  shows here.
- `WitnessLabels`, `WitnessTables`, `WitnessSlot`, `WitnessAnchor`,
  `WitnessPresent` (section 6.4), in gate `inventory`. `WitnessSlot`
  reads `loader.trust.inventory.witness.slot` and says the one thing
  "absent" cannot: that at least one card the conf knows is in the
  slot. `WitnessPresent` stays unbound while one slot serves two
  cards.
- `OriginVerified` and `LoadOrigin` (section 4.4), unbound in the
  reference database.
- The boot tree on the card: libsecureboot against the manifest,
  `PrereqsExist`, `PrereqsVerify`, `PreloadVerified`, `SoftPcr`.
- PCR 5 by the firmware, excluded from `PcrBank` here.
- At run time, `MEDIA` phase: `measure_media_serial`,
  `measure_media_partitions`, `measure_media_bootcode`,
  `measure_media_chain`; the actions `verified_act`,
  `compare_media_act`, `quarantine_act`, `courier_act`.
- Outside the boot: the whole-card receipt, `stage witness measure
  full` and `stage witness check full`.

A note on that last one, because its name says more than it reads.
The act that runs (`stage witness whole` in `include/baseline.sh`)
hashes the **witness's partition** followed by the **free tail** after
the last partition; TUTORIAL chapter 26 and workflow `witness-learn`
say the same. The ESP, the boot pool partition, the free space at the
start of the disk and both GPT copies are not in that digest; the
table is covered by the `.gpt` receipt, the ESP and the boot pool
partition by nothing at rest.

### 7.5 Not measured, and how one would add it (proposal)

- **The whole card, from its first sector to its last.** Proposal: let
  `stage witness whole` read `/dev/<disk>` from the first to the last
  sector, with the files the loader appends to moved or excluded,
  since `chain` changes at every boot and would make every receipt
  stale.
- **The card's hardware identity**, in the loader: a card's own serial
  is not reachable through Block I/O. Through the USB or SD
  pass-through protocols it might be, per reader. Until then the
  medium (GELI metadata) is the identity, and it is clonable by `dd`
  like everything else on the card.
- **Write protection.** Nothing measures whether the firmware reports
  the medium read-only (`EFI_BLOCK_IO->Media->ReadOnly`). It could be
  a tell, but a card that boots elvboot must be writable: the loader
  appends the chain link and `record_act` appends appraisals to the
  ESP. The lock switch of an SD card is advice to the reader, not a
  property of the card.
- **The ESP inventory** (section 3.5) and the **boot pool's labels**
  (section 6.5).
- **A card that was never the owner's.** `WitnessSlot` says a known
  card is present. It does not say that the loader was started from
  it. Proposal: tie the two, by requiring that the witness partition
  in the slot and the load origin share a parent disk
  (`find_parent()` on both handles and a handle comparison).

### 7.6 Pitfalls

- **Both cards inserted at once** collide on every name: the GPT
  labels, the pool name and GUID, the partition GUIDs. `/dev/gpt/<label>`
  points at whichever tasted first. Never have both in the machine
  while a `push` runs.
- **The stamp is the operator's claim.** `stage medium stamp` writes
  whatever letter it is told. Stamp once per card, with one card
  present.
- **A push moves the labels.** After `stage rescue push` the card's
  witness digest is stale until `stage witness measure`, `stage
  witness conf`, `stage loaderconf mk`, `stage include`, `stage push`
  ran (workflow `witness-learn`), and the anchor in the TPM after
  that (`stage witness anchor`).
- **A rescue boot must not write the pool.** The witness of a card is
  worth something only while the rescue imports its pool read-only
  (`vfs.zfs.rootpool_readonly`); `witness-learn` has the probe.
- **Free space is a hiding place.** `card-grow` exists so that no
  unallocated tail remains after the rescue partition.
- **The quarantine medium is internal** and therefore found with the
  witnesses' unrestricted search, by GUID. A removable medium carrying
  a partition with that GUID is told apart only by the medium digest.

## 8 Everything a loader could measure about disks and media

Ordered by what it buys for integrity. Status is one of **measured**
(a function exists and the reference database binds it), **exists,
unbound** (a function or an expectation exists, no claim in the
reference database), **proposal** (nothing exists).

1. **The boot tree's files against the signed manifest.** Measured:
   libsecureboot, `PrereqsExist`, `PrereqsVerify`, `PreloadVerified`,
   `SoftPcr`.
2. **The loader file on the ESP equals the manifest-covered reserve.**
   Exists, unbound: `measure_origin_verified`.
3. **GELI metadata of the internal containers.** Measured:
   `measure_geli`, `GeliHeaders`, claim `geli-headers`.
4. **Which slot opened the disk.** Measured: `measure_geli_slot`.
5. **State of the containers nobody opens** (rescue, quarantine).
   Measured: `measure_witness_labels`, with receipts, the TPM anchor
   (`measure_witness_anchor`) and the slot (`measure_witness_slot`).
6. **The primary GPT of the disks that carry a listed container.**
   Measured: `measure_gpt`, `PartitionTables`.
7. **The GPT of each card.** Measured: `measure_witness_tables`. Also
   by the firmware in PCR 5, excluded from `PcrBank` on this machine.
8. **The drive's counters step by one boot.** Measured:
   `measure_counter_step`, `measure_smart_step`, `measure_unsafe_step`,
   `measure_nvme`.
9. **The chain link on the medium and the card's letter.** Measured:
   `measure_chain`, `measure_medium_switch`.
10. **The partition the loader was loaded from.** Exists, unbound:
    `measure_origin` with `LOADER_TRUST_ORIGIN_DIGEST` from `stage
    site mk`.
11. **Unlisted GELI providers on fixed disks.** Proposal (6.5).
12. **The inventory of the ESP: every file, its size, its digest.**
    Proposal (3.5). In earlboot, one file at a time exists:
    `measure_esp_digest`.
13. **The backup GPT and the protective MBR.** Proposal (2.5).
14. **Drive identity: serial, model, firmware revision.** Proposal
    (5.5). At run time for removable media: `measure_media_serial`.
15. **The set of block devices** (how many disks, which are
    removable). Proposal; today only `controllers=` in the `nvme`
    diagnosis and the PCI list (`measure_pci`, TUTORIAL_HW_PLATFORM.md)
    see part of it.
16. **The whole `HD()` node and the file path of the origin.**
    Proposal (4.5).
17. **Origin and witness on the same disk.** Proposal (7.5).
18. **Decoded GELI fields as a diagnosis; the iteration count as a
    claim.** Proposal (6.5).
19. **Firmware slots of the drive.** Proposal (5.5).
20. **SED / Opal locking state, ATA security state.** Proposal (5.5).
21. **Pool GUID, bootfs and boot environment.** Proposal (6.5); the
    root string is guarded today by `KenvGuard` and readable in
    earlboot through `measure_rootdev`.
22. **Reserved sectors: beyond byte 92 of the header, between array
    and first partition, the FAT's reserved region, unallocated
    space.** Proposal (2.5, 3.5). On the cards the tail is closed by
    `card-grow` and read by the whole-card receipt.
23. **The medium's write-protect state.** Proposal, a tell at most
    (7.5).
24. **The partition table at run time.** Exists, unbound:
    `measure_geom` and `measure_media_partitions`, with the narrower
    coverage described in 2.4.

## 9 Pitfalls, consolidated

Those that cross the parts, or that cost a boot when met unprepared.

**The backup GPT after a resize or a `dd` to a larger medium.** The
image's backup header sits where the smaller disk ended. The kernel
reports the secondary table as corrupt and uses the primary; `gpart
recover` writes a new backup at the real end and corrects the primary
header's pointers and CRC. `PartitionTables` or the card's `.gpt`
receipt falls from that moment. Do the recover first, then take the
receipt. Growing a partition afterwards (`gpart resize`) is a second,
separate change.

**Device names, labels and gptid churn.** `da1` is "the second CAM
disk right now". A second stick shifts it. `stage device` records a
node, and the stamp check is what catches the wrong card behind it.
`/dev/gpt/<label>` is stable across ports but not unique across
clones. `/dev/gptid/<uuid>` vanishes while the partition is open under
another name (2.2). Whoever disables a family with
`kern.geom.label.<family>.enable=0` removes the nodes a tool expects.

**Firmware picking the wrong ESP.** Two ESPs with a fallback loader
are two candidates. Firmware differs in whether removable or fixed
goes first, and some rewrite BootOrder after a failed attempt. The
boot that results is a boot of something, and it is silent unless
`BootMarker` and the origin claims are armed. An internal ESP that is
not needed should not exist.

**Duplicate partition GUIDs after a `dd` clone.** GUIDs are unique by
convention only. The firmware resolves an `HD()` node to the first
match in its enumeration order; GEOM creates one `gptid` node and the
second taste loses. In elvboot the cards are clones on purpose, which
is why a witness is found by GUID and then identified by its medium,
and why `find_partition()` excludes removable media when it looks for
an internal partition.

**512e, 4Kn and bridges.** A GPT is written in the disk's logical
block size: the header is at LBA 1, which is byte 512 or byte 4096. A
4Kn disk moved behind a USB bridge that presents 512-byte blocks shows
no table at all. `gpt_update()` reads one firmware block at LBA 1 and
the userland act reads one `diskinfo` sector; they agree as long as
firmware and kernel see the same block size, and a 512e disk (4096
physical, 512 logical) is 512 to both. Check with `diskinfo -v` before
believing a digest that differs between loader and host.

**FAT, power loss, no journal.** The loader appends to `chain` at
every boot and `record_act` appends appraisals. A power cut in that
window can leave the ESP's FAT inconsistent, and the firmware's FAT
driver decides what it then sees. `ChainOnMedium` falls, which is
correct and uninformative. Keep the reserve card current; `stage
rollback` and the second card are the way back, not `fsck_msdosfs` on
the only copy.

**USB enumeration order.** `disk0` in the loader is the first Block
I/O handle the firmware returned, and a stick plugged in at power-on
may come before the internal disks. `geli_keys.c` therefore skips
removable units instead of assuming unit numbers, and
`measure_disk.c` never uses unit numbers at all. Anything written in
`loader.conf` as `disk1p2` is a bet on enumeration.

**bhyve is not the hardware.** In a guest a disk is `vtbd0`
(virtio-blk) or an emulated NVMe or AHCI device. Consequences for a
loader tested there:

- With virtio-blk there is no NVMe pass-through: `NvmePresent` is 0
  and every SMART-based claim is absent.
- An emulated NVMe answers from the emulation; do not expect its
  health counters to behave like a drive's. Whether they move by one
  per guest boot is something to observe, not to assume.
- The firmware's device paths, the removable flag and the enumeration
  order are those of the virtual machine's firmware. `find_partition(...,
  true)` depends on the removable flag being honest.
- There is no card and no reader: `MEDIA` phase measurements have no
  subject.
- PCR and Secure Boot behaviour: TUTORIAL_HW_PLATFORM.md and
  TUTORIAL_HW_EFI.md.

A guest is good for the table and GELI code paths (sections 2 and 6)
and for the userland acts; the identity and time claims need the
machine.

**`HD()` mismatch after repartitioning.** A Boot#### entry carries
number, start, size and GUID. Re-create the ESP and the entry no
longer matches; the firmware skips it, falls back, and may delete or
shorten the entry. The marker token in the entry's optional data goes
with it (`BootMarker` falls, `stage marker write <stage> restore`),
and `LOADER_TRUST_ORIGIN_DIGEST` is stale until `stage site mk` ran in
a boot through the new entry.

**GELI metadata backup and restore as replay.** See 6.6. The general
form: every byte range a claim covers has an old copy somewhere (a
`geli backup` file, a `gpart backup` text, a `dd` image of a card).
Restoring one makes the claim fall once and then, after a careless
relearn, pass forever. A fall the owner does not understand is not
relearned (ARSENAL 7.2).

**Hashing through two stacks.** Every compiled-in disk expectation is
computed in userland through GEOM and compared in the loader through
the firmware. The two must read the same bytes in the same order:
record order of `stage disks`, the text form of GUIDs, the last 512
bytes rule. A change on one side without the other produces a claim
that fails on every boot of an untouched machine. The userland act and
the C function belong in one commit, with a boot in between.

**The measurement goes absent, not zero.** A listed partition that the
firmware does not show (a disk in a mode without Block I/O, a
`fixed` search that meets a removable flag) makes `GeliHeaders` and
`PartitionTables` absent. An armed claim reports that as a failure
with nothing to compare. `loader.trust.inventory.failed` and
`.skipped` say which case it is.

**A rebuild is a PCR round.** Every expectation of this chapter that
is compiled in (`LOADER_TRUST_GELI_PARTS`, `_GELI_DIGEST`,
`_GPT_DIGEST`, `_ORIGIN_DIGEST`) changes the loader binary, so
`PcrBank` falls once and the TPM's seal has to follow (workflows
`rebuild`, `pcr-learn`, `tpm-seal`). The witnesses' receipts do not:
they ride in the signed `loader.trust.conf`.

## 10 Checklist: from zero to armed gates

Every command name is from the tool's help; `elebake help <command>`
prints its block, `elebake workflow show <name>` the procedure with
its reasons. Pipeline commands print their shell first.

**Look.**

1. `gpart show -p`, `gpart show -l`, `gpart list` for every disk and
   the card. Note which partitions are ESPs, which are GELI containers
   (`sudo geli dump <partition>` answers or does not), which disk is
   removable.
2. `sudo efibootmgr -v`, `sudo efibootmgr -E`: which entry and which
   ESP this boot came from. Remove an internal ESP that has no purpose.
3. `sudo nvmecontrol devlist`, `sudo nvmecontrol identify nvme0`,
   `sudo nvmecontrol logpage -p 2 nvme0`: serial, model, firmware
   revision and the counters, into the owner's notes, not into a
   repository.
4. `sudo zpool get guid,bootfs`, `bectl list`.

**Prepare the cards.**

5. `elebake stage device <stage> b /dev/da1p1`
6. `elebake stage boot tree <stage> b <gpt-label> <pool/dataset>`
7. `elebake stage medium stamp <stage> b`, one card in the machine.
8. `elebake stage push <stage> b`, then
   `elebake stage medium identify <stage> b`.
9. The rescue partition: workflow `rescue-build` (`stage rescue card
   add`, `stage rescue card init`, `stage rescue passphrase`, `stage
   rescue push`, `stage rescue verify`), then `card-grow` if a free
   tail remains.
10. The same for card `a`.

**Bind the internal disks.**

11. `elebake stage disks add <stage> <partition>` for every internal
    GELI container, in the order you will keep; `elebake stage disks
    show <stage>`.
12. `elebake stage site mk <stage>`, booted from the card through the
    provisioned entry; `elebake stage site mk report <stage>` shows
    the lines `LOADER_TRUST_GELI_PARTS`, `_GELI_DIGEST`, `_GPT_DIGEST`
    and, when the origin was readable, `_ORIGIN_DIGEST`.
13. Workflow `disks-bind`: the macros, expectations and claims
    `geli-headers` and `partition-tables` into gate `inventory`.

**Bind the witnesses.**

14. Workflow `witness-learn`: `stage witness add` per card and for the
    quarantine, `stage witness measure`, `stage witness show` (the
    lines for paper), the claims `witness-labels`, `witness-tables`,
    `witness-slot`, the slot leaf with `stage kenv add`.
15. `elebake stage witness conf <stage>`, `elebake stage loaderconf mk
    <stage>`, `elebake stage include <stage>`.
16. The anchor: `elebake ram open`, `elebake stage witness anchor
    <stage>`, `elebake ram close`; the claim `witness-anchor`.
17. `elebake stage witness measure full <stage>` for the long receipt.

**Bind the drive's counters and the medium tells.**

18. Workflow `time-anchor`: `disk-step`, `unsafe-step`,
    `medium-switch` among its claims. `nvme`, `counter-step`, `chain`
    and `geli-slot` come with the record gates of the reference
    database (ARSENAL section 6.1).

**Check, build, boot.**

19. `elebake stage measure <stage> loader`: every measurement named
    above is in the catalog of your checkout.
20. `elebake stage foundation check <stage>`, `elebake stage require
    <stage>`: every name resolves, no baseline is `MISSING`.
21. `elebake stage make <stage>`; `elebake stage earlboot mk <stage>`
    and `elebake stage earlboot install <stage>`; `elebake stage
    elvbootd mk <stage>` and `elebake stage elvbootd install <stage>`.
22. `elebake stage push <stage> b`, reboot from the card.
23. `sudo kenv | grep loader.trust.inventory`: an empty `.failed`,
    `witness.state` with `match` for the card in the slot and `absent`
    for the other. `sudo kenv | grep loader.trust.recordlock` for
    `geli.slot`.
24. `PcrBank` falls once after the new loader: workflow `pcr-learn`,
    then `tpm-seal` if the seal covers the moved PCRs.
25. `elvboot report <stage>` after a few boots; `elvboot witness
    <stage>` for the receipt lines.

**Afterwards, on every deliberate change.**

- A key rotation or `geli setkey`: `stage site mk`, workflow
  `rebuild`.
- A repartitioning of an internal disk: the same.
- A rescue or quarantine rollout: `stage witness measure`, `stage
  witness conf`, `stage loaderconf mk`, `stage include`, `stage push`,
  `stage witness anchor`. No rebuild.
- A card grown or re-initialized: `stage witness drop`, `stage witness
  add`, then the line above.
- A fall nobody caused: the workbench, not a relearn.
