# Threat model

What elvboot is for, whom it reckons with, what it relies on, and where
it stops. Nothing here is new: every statement is taken from the
articles, the tutorials, the arsenal or the loader's own comments, and
names the place. Where the documentation says more than the code does,
the code is what this page states, and the difference is a numbered
limit below until it is closed.

The loader series is `stand/efi/loader/local/` on the branch
`elvboot-15.1` of the fork; "the fork" below means that directory.

## Goals

1. **See a manipulated boot path, at every boot.** The loader measures
   the platform it finds itself on, compares the measurements with what
   the owner declared or learned, and says so before the disk key goes
   to the kernel (README, opening; ARSENAL).
2. **Leave a record only a loader that really ran can write.** The
   record lives in a boot-service-only EFI variable, is keyed, and is
   chained to the removable medium and to TPM and NVMe counters. A boot
   that did not run the owner's loader leaves no valid record, and the
   gap shows (README; `record.h` in the fork).
3. **Keep the loader out of the passphrase.** The passphrase is the
   auth value of a sealed TPM object; the loader compares nothing
   (article how-the-disk-opens).
4. **Limit the damage of coercion.** A second word opens a decoy root
   and ends the owner's seal: damage limitation, evidence, alarm
   (article the-decoy-root).
5. **Give a third party something to read.** A signed report per boot:
   what fell, what passed, expectation against measurement, the
   witnesses' receipts (article the-signed-report).
6. **Be rebuildable.** The same records and sources give the same
   loader bytes and the same PCR 4 (README; QUICKSTART).

elvboot detects. It does not enforce: "Nothing is enforced behind your
back", and the owner's policy decides what a fallen claim does (README,
"Detection, not enforcement"; README of the fork).

## Attackers

- **A1, the visitor.** Physical access while the owner is away and the
  machine is off: a loader swapped, a firmware setting changed, a boot
  card cloned or exchanged (article the-question; article
  the-rescue-boot). Answered by goals 1 and 2.
- **A2, the thief of the medium.** Has the card for an afternoon, and
  with it the binary, every hash compiled into it and the public code.
  The record's key is not on the card alone; a stolen medium forges
  nothing, and no other loader runs on this machine without the
  owner's db key (`measurement.h` and `record.h` in the fork;
  TUTORIAL 21).
- **A3, pre-boot code.** An option ROM, a UEFI shell, a loader from a
  stick, an injected DXE or runtime driver, a device that enumerates
  (TUTORIAL_HW_EFI; `measurement.h`). Answered by the image, ACPI,
  variable and PCI inventories as far as limits 1, 4, 5 and 14 allow.
- **A4, the rollback of state.** NVRAM snapshotted before a foreign
  boot and restored after it; a firmware dump written back; an RTC set
  back; a machine stored and cloned (`measurement.h`; TUTORIAL 22).
  Answered by the anchors the attacker cannot turn back: the TPM's
  reset count and clock, an NV counter, the NVMe's power cycles, the
  chain link on the medium. Not answered for code: limit 8.
- **A5, the coercer.** Prepared to insist, including on a second boot
  (article the-question). Answered by goal 4, within limit 11.
- **A6, root in the running system,** or whoever reaches it through
  the owner's session (article the-planted-file; TUTORIAL_HW_EFI).
  Cannot set or unset `loader.trust.*`, cannot read, rewrite or delete
  the record, cannot lower a counter, cannot rewind what was witnessed
  before the compromise (ARSENAL; TUTORIAL 24 and 26; `record.c`). Can do
  what limit 10 lists.
- **A7, someone at the TPM objects** or with a prepared GELI provider
  (ARSENAL; `geli_keys.c`). The storage key is pinned by its digest; a
  delivered key whose name differs is refused (`tpm_keyfile.h`).

## What it relies on

- **The firmware and the hardware below the measurements.** The
  assumption is the case seal and the flash's write protection.
  Against a hostile firmware only what the TPM holds stands, and only
  as far as the first measuring code is immutable
  (TUTORIAL_HW_PLATFORM, closing chapter; README of the fork).
- **The TPM.** A TPM clear destroys objects, indices and counters; the
  way back is the recovery slot on paper (TUTORIAL_HW_PLATFORM;
  article the-decoy-root).
- **Secure Boot with the owner's own keys,** assumed throughout.
  Secure Boot verifies the loader binary and nothing else (article
  why-compiled). Whoever holds the db key can sign a loader this
  machine boots.
- **The OpenPGP key** that attests manifests, baselines, exports and
  reports; custody is the keyring's or the token's (ARSENAL). The
  signature is not a qualified electronic signature (article
  the-signed-report).
- **The removable medium is not trusted.** The design assumes it can
  be tampered with (README).
- **The kernel keeps `loader.trust.*` immutable** after boot; earlboot
  reads an empty namespace as "loader bypassed" (`earlboot/measure.sh`
  in the fork).

## Outside the model

- Firmware and hardware below the measurements (article
  the-planted-file, "What this does not solve").
- A machine taken apart while it runs; the keys are in memory from the
  dialog until the kernel has taken them (article how-the-disk-opens).
- A TPM whose storage key was extracted (same place).
- A kernel exploit from the shell of the decoy root (article
  the-decoy-root).
- The network. elvboot stops no download and filters nothing (article
  the-planted-file).
- Deniability against an expert, and wiping (article the-decoy-root).
- What a session writes into the running production root: there is no
  receipt to compare it with (article the-planted-file).

## Known limits

Numbered so that an issue or a report can name one. A limit leaves this
list when the code or the text has changed, not before.

1. **ACPI.** The loader walks XSDT/RSDT, follows the FADT to the DSDT
   and digests the tables of the learned set. A table that was added
   beside the set -- an injected SSDT is kernel-privileged code --
   moves that digest by nothing; `AcpiForeign` counts it, once the
   owner has bound the claim (workflow `inventory-foreign`), and not
   when the table was there on a boot whose record the owner
   imported: everything a record lists is known. A set learned before
   the loader followed the FADT does not hold the DSDT until the owner
   adds it. The FACS is in no digest (TUTORIAL_HW_PLATFORM, "what is
   not measured").
2. **The whole-card receipt** covers the witness partition and the
   free rest. The ESP and the boot pool partition are covered by
   nothing at rest (TUTORIAL_HW_DISK).
3. **GPT.** Measured are the primary header and the entry array of the
   disks that carry the listed GELI partitions. The backup GPT is not
   measured; it takes effect only through a primary that is damaged or
   rewritten, and both move the measurement.
4. **EFI variables.** The digest runs over the members of the learned
   set, per member the whole GUID, the attributes, the name and the
   value. A variable outside the set is counted (`EfiVarsForeign`), not
   hashed, and the count is a tell, not a prompt: new variables appear
   in normal operation. dbx has a claim of its own (`Revocations`)
   once the owner has bound it (workflow `revocations-learn`); until
   then it moves the PCR bank where PCR 7 is claimed, and nothing
   else. BootNext is consumed before the loader runs
   (TUTORIAL_HW_EFI).
5. **Loaded images.** The digest runs over the members of the learned
   set; the loader itself is meant to stay outside it. An image that
   was added beside the set -- a driver or an option ROM that ran
   before the loader -- moves that digest by nothing; `ImagesForeign`
   counts it under the same two conditions as `AcpiForeign`.
6. *(closed: the comment block of `measurement.h` and the catalog,
   ARSENAL 3, say what the code measures. The number stays so that
   the others keep theirs.)*
7. **The load origin** is measured and bound by no claim in the
   reference database, and it is self-reporting: a hostile loader lies
   or stays silent (`measurement.c`).
8. **An older loader or kernel is not refused.** Nothing in the loader
   series compares a version or a monotonic counter of code. A loader
   once signed with the owner's db key boots again, and the seal of
   the key file is bound to PCR 0, 2 and 7 in the reference database,
   not to PCR 4; the article why-compiled says PCR 4. The judgment of
   the PCR bank is the booted loader's own, against an expectation
   read from the medium. The runtime witnesses that could notice an
   older loader (`compare_media_act`, the ESP digest, the kernel
   identity) are in the catalog and bound in no reference policy. What
   helps today is outside elvboot: dbx, or new keys. `stage rollback`
   restores an older loader on purpose. With the code before the
   passphrase (workflow `code-seal`) the owner sees it: the code object
   is sealed to PCR 4, an older or foreign loader gets no code out of
   the TPM and cannot show the digits the second device shows. The
   boot is not refused; the owner is told before the passphrase of the
   disk is typed. A stage without the code leaves has this limit in
   full.
9. **No TPM-bound state from the verdicts.** The loader extends one
   register once, as a cap; its findings are published in the kernel
   environment and in the record, not in a PCR, and the firmware's
   event log is not kept (TUTORIAL_HW_PLATFORM 5.4, 5.5). Sealing the
   disk key to the verdicts is deliberately not done: it would turn
   detection into enforcement. With the code configured the loader
   extends a second register with its measurements (not the verdicts)
   and a sealed object tells the owner whether they are the sealed
   boot's; the disk still does not depend on it. The time code relies
   on the RTC: the owner's loader started with the clock set ahead
   shows the digits of that minute, one boot per half minute, each
   counted by the anchors. The second device is part of the chain.
10. **Root in the running system** can write every EFI variable with
    runtime access (BootOrder, Boot####, OsIndications), read the boot
    marker token and move it to another entry, write the shutdown
    index, raise the duress counter without authorization and so end
    the owner's seal (an accepted denial of service), and forge its
    own logs. What root did after a boot is invisible until the next
    boot's claims fall, and a receipt proves that something changed,
    not who changed it (TUTORIAL_HW_EFI; `tpm_keyfile.h`; article
    the-signed-report).
11. **Coercion.** Whoever knows the design knows there is a second
    word and can demand it. Between a sentinel answer and the
    power-off the production keys are in the kernel. The duress boot
    raises its counter in five attempts with read-back; if it stays
    below, the owner's seal is alive and only the next owner boot says
    so (article the-question; `tpm_keyfile.h`).
12. **Time.** A machine stored unpowered with its RTC set back is not
    noticed before network time; a forged RTC only has to agree with
    two clocks it cannot turn back (workflow `time-anchor`).
13. **GELI.** Providers that are not listed are not hashed, the labels
    of the boot pool are not witnessed, and nothing prevents a restore
    of older GELI metadata (TUTORIAL_HW_DISK).
14. **Devices.** A passive device on a bus is not seen; the PCI
    inventory is taken and bound by no claim in the reference database
    (TUTORIAL_HW_PLATFORM).
15. **The card.** Its identity can be cloned with `dd`, and the
    witness slot does not say that the loader started from that card
    (TUTORIAL_HW_DISK).
16. **A build can disarm claims** (`LOADER_TRUST_SKIP`), and a build
    that binds no policy boots like the stock loader. That is the
    owner's decision, and the report names the build; a reader of a
    report has to look at which gates it lists.
17. **Evidence starts with the first external copy.** Everything
    before it rests on the owner's word (article the-signed-report).
18. **One reference machine, no review yet.** The gates in the
    documentation are those of that machine; a section "Hardware
    tested" is missing; the review of the loader series is open
    (README, "Status"; article features-and-docs).

## Checklist for an owner

Before relying on a stage:

- The db key that signs the loader is yours alone, and no older loader
  signed with it is still acceptable to you (limit 8).
- The firmware setup has a password, and the case shows an opening.
- `stage site mk` and the learn workflows ran on this machine, and the
  learned sets contain what you expect: look at the lists, not only at
  the digests (limits 1, 4, 5).
- Every claim you rely on is bound by a gate, and no claim is skipped
  in the build (limit 16); the report of a boot lists them.
- The recovery slot exists on paper and was tried once.
- The witnesses' receipts and the reports leave the machine: a copy
  the machine's root cannot rewrite is what makes them evidence
  (limit 17).
- After a duress boot or a TPM clear: the workflow `duress-reseal`,
  from the paper.

## Where to look

- The articles under [`articles/`](articles/), each with a section on
  what it does not solve.
- [`ARSENAL.md`](ARSENAL.md), chapter 13, "What is missing".
- The hardware tutorials, each closing with what is not measured:
  [`TUTORIAL_HW_EFI.md`](TUTORIAL_HW_EFI.md),
  [`TUTORIAL_HW_PLATFORM.md`](TUTORIAL_HW_PLATFORM.md),
  [`TUTORIAL_HW_DISK.md`](TUTORIAL_HW_DISK.md).
