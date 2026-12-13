# The arsenal

*What elvboot can measure, expect, do and report, ordered by purpose.*

[TUTORIAL.md](TUTORIAL.md) tells how a stage was built, in the order it
happened. This document is the other cut: the whole breadth in one
place, to look things up and to learn what exists. Every entry says
what it is, where it is measured or done, the command, and where the
longer explanation lives (tutorial chapter, article, or
`elebake workflow show <name>`).

Three rules for reading it:

- **The catalogs are in the FreeBSD fork, not here.** Measurements,
  actions and firing predicates are functions of the checkout a stage
  points to. `elebake stage measure|action|when <stage> [<container>]`
  prints them live from that checkout; this document names the ones of
  the fork's branch as of November 2026. The checkout wins.
- **Claims, gates, triggers and policies are records, not code.** The
  names used below (`bootlock`, `pcr`, `guard-kernellock` ...) are the
  ones of the tutorial database ([example-dump.sh](example-dump.sh)) and
  of the workflows. A database may name them differently:
  `elebake gate show`, `elebake claim show`, `elebake policy show`.
- **Commands print their shell.** Pipeline commands show what they
  would do; bookkeeping acts directly (`elebake help`, section
  *Inspect-by-default*). The stage in the examples is written `<stage>`, the
  card in the slot is `b`.

Contents: [1 Map](#1-the-map) ·
[2 Chain](#2-the-chain-in-one-sentence) ·
[3 Measurements](#3-the-measurements) ·
[4 Expectations](#4-expectations-where-they-come-from) ·
[5 Actions](#5-the-actions) ·
[6 Gates](#6-the-gates-of-the-reference-machine) ·
[7 Reading a boot](#7-how-a-boot-is-read) ·
[8 Workflows](#8-the-28-workflows) ·
[9 Keys and TPM](#9-keys-and-tpm) ·
[10 Cards, rescue, quarantine](#10-cards-rescue-quarantine) ·
[11 Dump, export, restore](#11-dump-export-restore) ·
[12 Sources](#12-the-sources) ·
[13 What is missing](#13-what-is-missing)

## 1 The map

Five programs, three of them generated. Each runs at its own time and
judges with the same model.

```
 build time            boot time                              run time
 ----------   ----------------------------------   -------------------------------
 elebake  ->  loader.efi        ->  earlboot    ->  elvbootd hooks      elvboot
 (records,    BOOT    LOADER   KERNEL   SYSINIT     STARTUP PERIODIC     (reads what
  builds,     _POST   _POST    _POST    MOUNTED     RESUME MEDIA         the hooks
  pushes)                                           SHUTDOWN             kept)
```

| Who | What it is | Phases | Made by | Reference |
|---|---|---|---|---|
| `elebake` | The compiler: database, keys, stages, arsenal records, build, sign, push, TPM, rescue, quarantine | none (build time) | this repository | `elebake help` |
| the loader | FreeBSD's `loader.efi` with the platform trust gates compiled in | `PHASE_BOOT`, `PHASE_LOADER`, `PHASE_KERNEL`, each followed by `_POST` | `elebake stage make <stage>` | [why-compiled](articles/why-compiled.md), tutorial 6 to 11 |
| earlboot | An rc.d script, first thing after the root is mounted | `SYSINIT`, `MOUNTED` | `elebake stage earlboot mk <stage>`, `... install` | tutorial 25, workflow `tells-narrow` |
| elvbootd | Not a daemon: one hook script per bound phase, plugged into rc.d, periodic, rc.resume and devd | `STARTUP`, `PERIODIC`, `RESUME`, `MEDIA`, `SHUTDOWN` | `elebake stage elvbootd mk <stage>`, `... install` | tutorial 25, workflow `boot-snapshots` |
| `elvboot` | The owner's reading: reports over the kept boots, witnesses, the freeze mark | none (reads) | this repository | section 7, [the-signed-report](articles/the-signed-report.md) |

What each phase can see:

| Phase | When | Hosts on the reference machine |
|---|---|---|
| `PHASE_BOOT` | Before the boot medium is engaged: only EFI variables, SMBIOS and the boot entry's LoadOptions exist | `bootlock` |
| `PHASE_LOADER` | Before the interactive loader | `loaderlock`, `strictwatch` |
| `PHASE_KERNEL` | After the interactive window, before `ExitBootServices`: the last place to refuse the kernel, divert, or hand evidence over | `recordlock`, `kernellock`, `tellwatch` |
| `PHASE_<x>_POST` | After the actions of `PHASE_<x>`: measures what those actions produced (attempts, dwell, the ledger) | `kernelpost` in `PHASE_KERNEL_POST` |
| `SYSINIT` | After `mountcritlocal`: kenv, read-only root, the handover word | the custody gate, the `narrow*` gates, `shutdownwatch`, the answer classes |
| `MOUNTED` | File systems are up: files, manifests, EFI variables, the medium | |
| `STARTUP` | Late in the boot, network up | the runtime watch (snapshot, summary, mail) |
| `PERIODIC` | Daily, `periodic/security` | `daily` |
| `RESUME` | After every wake | |
| `MEDIA` | devd, when a removable medium appears | |
| `SHUTDOWN` | rc.d stop: what the next boot must find in place | `shutdownanchor` |

Every appraisal a loader phase runs is noted in the **ledger** before
the next phase starts, so a later phase can weigh what an earlier one
saw. The loader hands the ledger to earlboot as the **handover word**
(an HMAC over ledger digest, record counter and the flags taint,
duress, prompted, unlocked, rescue); earlboot recomputes it and learns
the flags. `mac_bootlock` makes `loader.trust.*` immutable in the
kernel, root included.

Show the phases and what is bound: `elebake stage phase show <stage>`.

## 2 The chain in one sentence

A **measurement** produces a value, an **expectation** says what it
should be, a **claim** joins the two, a **gate** is an ordered list of
claims with one verdict, a **trigger** is a pair (when, action), a
**policy** binds triggers to a gate, and a **binding** puts a policy
into a phase of a stage.

The smallest chain, `strictwatch` (tutorial 8):

```
elebake expectation add strict-active byte StrictActive 1
elebake claim add strict-active measure_strict - strict.active strict-active
elebake gate add strictwatch
elebake gate claim add strictwatch strict-active
elebake trigger add publish-always when_always publish_act
elebake policy add watch-strict strictwatch
elebake policy trigger add watch-strict publish-always
elebake stage phase policy add <stage> PHASE_LOADER watch-strict
elebake stage foundation check <stage>
```

| Record | Command | Fields |
|---|---|---|
| macro | `macro add <MACRO> <type> <label> [<else>] [<defined>]` | a compiled-in baseline as a `-D` macro |
| expectation | `expectation add <expectation> <type> <label> <value>` | type `byte`, `macro` (compiled in) or `key` (read from `loader.trust.conf`) |
| claim | `claim add <claim> <measurement> <diagnose\|-> <publish\|-> <expectation>` | the diagnose function adds readable evidence, the publish leaf names the kenv leaf |
| trigger | `trigger add <trigger> <when> <action>` | |
| gate | `gate add <gate>`, `gate claim add\|insert\|drop` | the claim list keeps its order |
| policy | `policy add <policy> <gate>`, `policy trigger add\|insert\|drop` | the trigger list keeps its order |
| binding | `stage phase policy add\|insert\|ensure\|drop <stage> <phase> <policy>` | |

Verdicts: a claim is `PASS`, `FAIL` or `SKIP` (no expectation
provisioned, or disarmed); a gate is `PASS` or `FAIL`. An action never
looks at the verdict; whether it runs is the trigger's `when`. Records
are immutable: to change one, drop it and add it again (workflow
`policy-change`).

The harvest: `elebake stage foundation make <stage>` renders the
loader's `foundation.c`; `stage make` does it first thing in every
build. A build that binds nothing boots like the stock loader. One
reading view of everything bound: `elebake stage report <stage>`.

## 3 The measurements

`elebake stage measure <stage> [loader|earlboot|elvbootd]` lists the
catalog of the checkout. The label is the name a report shows; the
claim column is the claim of the reference database that uses it.

### 3.1 Loader

**Platform** (firmware state, key store, board, marker). A fall means:
this is not the machine, the firmware state or the boot path the owner
provisioned.

| Measurement | Label | Value | Claim |
|---|---|---|---|
| `measure_secureboot` | SecureBoot | the firmware's SecureBoot variable, 1 = enforcing | `secureboot` |
| `measure_setupmode` | SetupMode | 0 = the owner's keys are enrolled, 1 = anyone may enroll | `setupmode` |
| `measure_board` | BoardIdentity | sha256 of the first usable of system UUID, planar serial and system serial from SMBIOS, in that order (a vendor's placeholder string is not usable) | `board` |
| `measure_keys` | SecureBootKeys | sha256 over PK, KEK, db | `keys` |
| `measure_revocations` | Revocations | sha256 over dbx, the revocation list the key digest leaves out; the expectation is a learned kenv record | `revocations` |
| `measure_marker` | BootMarker | sha256 of the owner's marker token, present iff the boot entry's LoadOptions carry it | `marker` |
| `measure_prerequisites_exist` | PrereqsExist | number of listed interpreter files found on the medium | `prereqs-exist` |
| `measure_prerequisites_verify` | PrereqsVerify | number of listed files (`loader.conf`, `device.hints`) that verify against the manifest | `prereqs-verify` |
| `measure_strict` | StrictActive | 1 iff veriexec verifies with the strict threshold | `strict-active` |
| `measure_ve_strict` | VeStrictPresent | 1 iff `/boot/loader.ve.strict` exists | `strict-marker` |
| `measure_origin` | LoadOrigin | sha256 over the GUID of the partition the firmware loaded the loader from | |
| `measure_origin_verified` | OriginVerified | 1 iff the loaded file is byte-identical to the manifest-covered reserve | |

Tutorial 9, 12, 13.

**Inventory** (learned sets). A fall means: something else was loaded
or enumerated than in the boot the owner learned from; the bootkit and
implant class, and every firmware update.

| Measurement | Label | Value | Claim |
|---|---|---|---|
| `measure_images` | LoadedImages | sha256 over the loaded EFI images of the learned set; an image outside the set moves nothing (`measure_images_foreign` counts it) | `images` |
| `measure_acpi` | AcpiTables | sha256 over the ACPI tables of the learned set: those the XSDT (or RSDT) lists and the DSDT the FADT points to; a table outside the set moves nothing, the FACS is not read | `acpi` |
| `measure_acpi_foreign` | AcpiForeign | number of ACPI tables outside the learned set and never seen: a table that was added | `acpi-foreign` |
| `measure_images_foreign` | ImagesForeign | number of loaded EFI images outside the learned set and never seen: a driver or option ROM that was added | `images-foreign` |
| `measure_efivars` | EfiVariables | sha256 over the non-volatile EFI variables of the learned set, per member the whole GUID, the attributes, the name and the value; a variable outside the set moves nothing (`measure_efivars_foreign` counts a new one) | |
| `measure_pci` | PciDevices | sha256 over the PCI device list | |
| `measure_image` | RunningImage | sha256 of the running loader; publish only, earlboot compares | |

Tutorial 18, workflows `inventory-drop` and `inventory-foreign`.

**Disks.** A fall means: a GELI key slot or a partition changed.

| Measurement | Label | Value | Claim |
|---|---|---|---|
| `measure_geli` | GeliHeaders | sha256 over the GELI metadata sector of every listed partition | `geli-headers` |
| `measure_gpt` | PartitionTables | sha256 over the primary GPT header and its entry array of every fixed disk that carries a listed GELI partition; the backup GPT is not read | `partition-tables` |

Workflow `disks-bind`.

**Witnesses** (GELI containers the loader reads but never opens: the
rescue card, the quarantine). A fall means: something was written into
a container nobody should write to, or the card is another one.

| Measurement | Label | Value | Claim |
|---|---|---|---|
| `measure_witness_labels` | WitnessLabels | 1 iff every present witness hashes to its receipt | `witness-labels` |
| `measure_witness_present` | WitnessPresent | 1 iff every listed witness is present | `witness-present` |
| `measure_witness_tables` | WitnessTables | 1 iff the partition table of every present witness's disk matches its receipt | `witness-tables` |
| `measure_witness_slot` | WitnessSlot | 1 iff at least one of the witnesses sharing a slot is present | `witness-slot` |
| `measure_witness_anchor` | WitnessAnchor | 1 iff this boot's witness table equals the digest in the TPM | `witness-anchor` |

Tutorial 26, workflow `witness-learn`, [the-rescue-boot](articles/the-rescue-boot.md).

**Record and chain** (`PHASE_KERNEL`). The loader keeps a record in
NVRAM (`ElvRecord`): boot counter, last boot time, TPM and NVMe
counters, and a hash chain whose last link also lives on the medium.
A fall means: boots happened that the owner did not make, or the past
was restored.

| Measurement | Label | Value | Claim |
|---|---|---|---|
| `measure_record` | RecordValid | 1 iff the record exists and its MAC verifies | `record` |
| `measure_counter_step` | CounterStep | 1 iff the TPM reset count and the NVMe power cycles advanced by exactly one since the record and the record's NV counter still holds the value the last commit left | `counter-step` |
| `measure_chain` | ChainOnMedium | 1 iff the chain link on the medium equals the record's | `chain` |
| `measure_lastboot_gap` | LastBootGap | 1 iff a minimum time passed since the last boot | `lastboot-gap` |
| `measure_geli_slot` | GeliSlot | 1 iff the disk opened by slot 0, the key files | `geli-slot` |

Tutorial 17.

**TPM.** A fall means: the firmware measured something else, the TPM
is gone or was probed, or a halt left its trace.

| Measurement | Label | Value | Claim |
|---|---|---|---|
| `measure_tpm` | TpmPresent | 1 iff a TPM answered | `tpm` |
| `measure_pcr` | PcrBank | sha256 over the SHA256 bank of the PCRs `loader.trust.pcr.require` selects | `pcr` |
| `measure_tpm_keyfile` | TpmKeyfile | 1 iff the TPM released the sealed key file and every named provider got it | `tpm-keyfile` |
| `measure_halt` | HaltQuiet | sha256 over the increment-only counter earlboot raises before a halt | `halt-quiet` |
| `measure_lockout_quiet` | LockoutQuiet | 1 iff the TPM counted no failed authorization | `lockout-quiet` |
| `measure_nvme` | NvmePresent | 1 iff an NVMe answered the SMART page | `nvme` |

Tutorial 21, 24; workflows `pcr-learn`, `tpm-seal`, `halt-relearn`.

**Time.** Wall time is the RTC, which anyone with the setup can set.
These claims make a forged RTC agree with two clocks an attacker cannot
turn back. A fall means: the machine was stored, cloned, or its clock
was set.

| Measurement | Label | Value | Claim |
|---|---|---|---|
| `measure_storage_gap` | StorageGap | 1 iff the unpowered time since the last boot is within the window | `storage-gap` |
| `measure_clock_order` | ClockOrder | 1 iff the RTC advanced at least as far as TPM clock and NVMe hours | `clock-order` |
| `measure_smart_step` | SmartStep | 1 iff NVMe hours and data units moved by a boot's worth only | `disk-step` |
| `measure_anchor_valid` | AnchorValid | 1 iff the anchor in the TPM verifies and equals the record | `anchor-valid` |
| `measure_medium_switch` | MediumSwitch | 1 iff the card's letter equals the recorded one | `medium-switch` |
| `measure_unsafe_step` | UnsafeStep | 1 iff the NVMe's unsafe-shutdown count did not move | `unsafe-step` |
| `measure_efivars_foreign` | EfiVarsForeign | number of non-volatile variables outside the learned set and never seen | `efivars-foreign` |
| `measure_firmware_boot_step` | FirmwareBootStep | 1 iff the firmware's own boot counter advanced by exactly one | `firmware-boot-step` |
| `measure_firmware_moved` | FirmwareMoved | 1 iff the moving part of that variable equals none of the kept values | `firmware-moved` |
| `measure_time_boot` | BootWindow | 1 iff the boot took at most the compiled maximum | `boot-window` |
| `measure_time_prompt` | PromptWindow | 1 iff the dwell at the prompts lies within the compiled window | `prompt-window` |
| `measure_time_rtc_tsc` | ClockAgree | 1 iff RTC and cycle counter agree since entry | `clock-agree` |
| `measure_time_of_day` | HourWindow | 1 iff the RTC hour lies within the compiled window | |
| `measure_attempts` | Attempts | hidden lines typed that the boot did not ask for | `attempts` |

Tutorial 22, workflow `time-anchor`.

**Kernel handover** (`PHASE_KERNEL`). A fall means: the kernel would
receive something other than the provisioned boot.

| Measurement | Label | Value | Claim |
|---|---|---|---|
| `measure_howto` | BootHowto | the boot flags that change the kernel's behaviour, expected 0 | `howto` |
| `measure_kenv_guard` | KenvGuard | sha256 over the guarded kenv variables (root, init, module path, kernel ...) | `kenv-guard` |
| `measure_preload` | PreloadVerified | 1 iff every preloaded file verified against the manifest | `preload` |
| `measure_softpcr` | SoftPcr | sha256 of libsecureboot's aggregate over every verified file, in load order | `softpcr` |
| `measure_ledger_failed` | LedgerFailed | number of gates that failed in earlier phases | `ledger-failed` |
| `measure_ledger_prompted` | LedgerPrompted | number of interactive actions that ran so far | `ledger-prompted` |

`LedgerFailed` is a measurement, not a state: a claim expects 0, and
the cause is the gate that failed earlier.

Most measurements have a `diagnose_*` partner that publishes readable
evidence under `loader.trust.<gate>.<leaf>` when the claim names it,
for example `anchors` (recorded and current counters), `tpm.keyfile`
(unsealed, providers, why), `witness.state`, `storage.gap`.

### 3.2 earlboot

earlboot reads what the loader published and what the running kernel
reports. Its measurements return a value, or nothing: an armed claim
without a measurement fails, so a bypassed loader fails every one.

| Group | Measurements | A fall means |
|---|---|---|
| The loader's word | `measure_kenv`, `measure_word`, `measure_gate_clean`, `measure_flag_taint`, `measure_flag_duress`, `measure_flag_prompted`, `measure_flag_unlocked`, `measure_flag_taint_open` | the loader was bypassed, or the boot ran on a fallen gate nobody unlocked |
| Tell classes (narrowing) | `measure_class_identity`, `measure_setup_factory`, `measure_storage_long`, `measure_smart_clone`, `measure_halt_foreign`, `measure_attempts_nonzero`, `measure_moved_repeat` | what a loader finding means for the session, see section 6 |
| Kernel state | `measure_securelevel`, `measure_veriexec`, `measure_bootlock`, `measure_rootdev`, `measure_kernel_ident` | the kernel is not in the state the owner expects |
| Book and heartbeat | `measure_book`, `measure_heartbeat`, `measure_smart`, `measure_smart_step`, `measure_smart_quiet` | a boot or a power cycle happened that the book does not know, or the runtime watch did not run |
| Second witness | `measure_pcr_agree`, `measure_images_expected` | the loader published a digest the TPM or the stage's baseline does not confirm |
| Files and medium | `measure_efivar`, `measure_file_sha256`, `measure_manifest`, `measure_esp_digest` | a file, a variable or the loader on the ESP changed |
| Sentinel answer | `measure_answer`, `measure_answer_first`, `measure_answer_matched` | the answer belongs to a class; the class's policy reacts ([the-question](articles/the-question.md)) |
| Shutdown | `measure_unsafe_grew`, `measure_marker_kept` | the last shutdown was not a clean one |

### 3.3 elvbootd

The runtime hooks inherit earlboot's catalog and add:

| Measurement | Value | Phase it is meant for |
|---|---|---|
| `measure_marker_digest` | sha256 of the marker token in the load option | `SHUTDOWN` |
| `measure_geom` | sha256 of a disk's partition table as gpart reports it | `PERIODIC` |
| `measure_rtc_gap` | 1 iff the wall clock moved plausibly since the last heartbeat | `RESUME` |
| `measure_media_serial`, `measure_media_partitions`, `measure_media_bootcode`, `measure_media_chain` | the removable medium that just appeared: serial, table, boot code, chain link | `MEDIA` |
| `measure_degraded` | 1 iff this boot runs in quarantine | any |
| `measure_freeze` | 1 iff an unacknowledged finding freezes trust operations | any |
| `measure_efivar_unique` | 1 iff this boot's digest of a variable appears in no earlier inventory record | `PERIODIC` |
| `measure_ntp_gap` | 1 iff the RTC the boot ran on agrees with network time | `PERIODIC` |

## 4 Expectations: where they come from

| Source | Record | Command | Change costs | Reference |
|---|---|---|---|---|
| Compiled in | a baseline `LOADER_TRUST_*`, a `-D` macro in `site.mk` | `elebake stage site mk <stage>` measures this machine (board, keys, marker, origin, disks, inventory sets); `stage baseline add\|drop\|show`; `stage baseline prompt` for a secret | a rebuild and a PCR round | tutorial 12, workflow `baseline-relearn` |
| Read at boot | a kenv leaf `loader.trust.<gate>.<key>` in the signed `loader.trust.conf` | `elebake stage kenv add\|drop\|show`, then `stage loaderconf mk`, `stage include`, `stage push` | no rebuild | workflow `kenv-change` |
| Learned from a boot | either of the two, the value taken from the running boot's kenv | `stage baseline learn <stage> <MACRO> <kenv-variable>`, `stage kenv learn <stage> <key> <kenv-variable>` | as the record's kind | tutorial 18, workflows `pcr-learn`, `halt-relearn`; the value is read by the act `stage kenv fetch` (pinned to `sudo sh`: only root reads `loader.trust.*`) |
| Learned sets | inventory members (ACPI, EFI variables, images, PCI) | `stage inventory import`, `show`, `add`, `adopt`, `drop`, `list`, `make` | a rebuild | workflow `inventory-drop` |
| Measured by elebake | witness receipts, internal disks | `stage witness add\|measure\|conf\|anchor`, `stage disks add\|drop\|show` | receipts: no rebuild; disks: a rebuild | workflows `witness-learn`, `disks-bind` |
| Rescue path | `loader.trust.<gate>.rescue.<claim>`: a value, or `skip` | `stage kenv add` | no rebuild | workflow `rescue-expectations` |

Why two places exist is the subject of
[why-compiled](articles/why-compiled.md): what decides the structure of
the boot is code in the signed loader; what is a value rides in a
signed file beside it.

What a stage still lacks: `elebake stage require <stage>` lists every
leaf and baseline the bound actions and the boot read, each with its
record or `MISSING`. Drift between records and the conf on the medium:
`elebake stage loaderconf check <stage>`.

## 5 The actions

`elebake stage action <stage> [<container>]` and
`elebake stage when <stage> [<container>]` list the catalogs.

### 5.1 When

| Predicate | Fires |
|---|---|
| `when_always` | every time |
| `when_fail`, `when_pass` | on the gate's verdict |
| `when_skipped` | when at least one claim was skipped: an unprovisioned baseline stops being silent |
| `when_maybe` | about one boot in four: a spot check an observer cannot time; never the only guard |
| `when_tainted` | the ledger carries a taint |
| `when_prompted` | an interactive action ran in this or an earlier phase |
| `when_duress` | the TPM opened the duress object; bind only silent actions |
| `when_rescue` | the boot goes to the rescue root |
| `when_unlocked` | earlboot and elvbootd only: the owner took the unlock passphrase this boot |

A trigger's `when` may be composed, `and(a,b)`, `or(a,b)`, `not(a)`,
nested, without whitespace; its action may be `compose(a,b,...)` to run
several in order:

```
elebake trigger add unlock-measured 'and(when_fail,not(when_skipped))' unlock_act
elebake trigger add silence-duress when_duress 'compose(taint_act,silence_act)'
```

### 5.2 Loader actions, by effect

| Effect | Action | What it does |
|---|---|---|
| Report | `publish_act` | writes the appraisal to kenv, `loader.trust.<gate>.*` |
| | `report_act` | prints verdict and per-claim results on the console |
| | `message_act` | prints `loader.trust.<gate>.message` |
| | `display_act` | shows the context line the owner recognises (boot count, last boot, cycles, unclean, gates, attempts) |
| | `record_act` | appends the appraisal to the ESP and to NVRAM |
| | `taint_act` | marks the ledger; the handover word carries it |
| | `handover_act` | computes the handover word for earlboot |
| | `silence_act` | suppresses every later publish of this boot: the duress mode |
| | `proceed_act` | the no-op |
| Ask | `prompt_act` | asks a free-text question; the answer is evidence, never compared |
| | `sentinel_act` | asks the question and publishes only salted hashes of the answer; classification happens in earlboot |
| | `confirm_act` | asks y/N |
| | `unlock_act` | the informed decision: reports the failed claims, asks the unlock passphrase, three tries, then halts. Opens nothing. With the code configured the TPM's object answers first and nothing is asked: bound to `when_always`, the TPM decides between the quiet boot and the dialog |
| Let the TPM judge | `extend_act` | folds the gate's measurements (name and value, not the verdict) into the measure register |
| | `code_act` | extends the register into its PCR, lets the TPM release the code object, caps the register, shows six digits of a time code before the passphrase of the disk -- or "no code", the reason and the fallen claims |
| | `reveal_act` | shows four words so the human recognises the honest loader before typing |
| Slow down | `tarpit_act` | sleeps 2^attempts seconds before a prompt |
| Divert | `offer_act` | one question with a timeout: boot the rescue root? On `y` the unlock passphrase, then the divert |
| | `single_act` | the kernel stops in single user |
| Stop | `expire_act` | halts when the boot is later than a deadline: the dead man's switch against a forgotten baseline |
| | `halt_act`, `panic_act`, `reboot_act`, `poweroff_act` | as named |

The passphrase of the disk is never compared by an action: the dialog
hands it to the TPM, which decides
([how-the-disk-opens](articles/how-the-disk-opens.md)). The sentinel
question is [the-question](articles/the-question.md); the rescue offer
is [the-rescue-boot](articles/the-rescue-boot.md).

### 5.3 earlboot actions, by effect

| Effect | Action | What it does |
|---|---|---|
| Report | `log_act`, `console_act`, `spool_act` | syslog; console and wall; the append-only spool |
| | `mark_act` | a marker that survives reboot; the next run and the motd show it |
| | `persist_act` | the appraisal for the runtime hooks and the next boot |
| | `book_act` | keeps the counter book for "exactly one step" |
| | `attest_act` | signs the finding for off-host delivery |
| | `courier_act` | spools the finding onto the removable medium: the air-gap alert |
| | `beacon_act` | one UDP datagram, no visible change |
| | `clock_note_act`, `unlock_note_act`, `warn_shutdown_act`, `answer_matched_act` | notes for later phases and the owner's login |
| Ask | `reauth_act` | waits for the owner's token; a boot without it is marked |
| Narrow | `arm_act`, `disarm_act`, `degrade_act` | install, withhold, or withhold and mark the configuration set (network, VPN, key release) |
| | `lock_act` | the data pool stays closed |
| | `quarantine_act` | a suspect medium stays unmounted |
| | `freeze_act` | sets the mark elebake honours: `stage push` and `stage tpm seal` refuse until acknowledged |
| Count | `halt_count_act` | raises the halt counter in the TPM before a halt |
| | `duress_count_act` | raises the second counter: the owner's sealed object closes for good |
| Stop | `shutdown_act`, `poweroff_act` | the hard stop; the console does not name the class |

### 5.4 elvbootd actions

| Action | What it does |
|---|---|
| `heartbeat_act` | the watch ran; earlboot claims the heartbeat at the next boot |
| `kenv_act` | keeps every `loader.trust.*` leaf of the boot as a chained snapshot; the 200 newest stay |
| `summary_act` | one readable syslog line per boot |
| `mail_act` | mails the snapshot |
| `replay_act`, `notice_act` | earlboot's pending lines into syslog and the motd |
| `sentinel_act` | the runtime watchdog: no appraisal of this boot means earlboot never ran |
| `inventory_record_act` | the loader's inventory lists into the state directory, one file per boot |
| `witness_anchor_act` | reads the witness anchor from the TPM itself |
| `smart_anchor_act` | writes the shutdown index the loader's SmartStep compares |
| `marker_heal_act` | puts the boot marker back before the next boot, the finding spooled |
| `verified_act`, `compare_media_act` | books a tested medium; compares the loader on a medium with the deployed digest |
| `fascist_log_act` | the forensic full record, signed |
| `reprovision_act` | leaves the note that baselines are stale after a deliberate change |

## 6 The gates of the reference machine

Gates are records. These are the ones the tutorial database carries
and the workflows add; `elebake gate show` and
`elebake stage report <stage>` print yours.

### 6.1 Loader

| Gate | Phase | Policy | Claims | Reactions |
|---|---|---|---|---|
| `bootlock` | `PHASE_BOOT` | `guard-bootlock` | `secureboot`, `setupmode`, `marker`, `board`, `keys` | publish always; report when skipped |
| `loaderlock` | `PHASE_LOADER` | `backstop-loaderlock` | `prereqs-exist`, `prereqs-verify` | publish always; unlock on fail. Also carries the rescue offer |
| `strictwatch` | `PHASE_LOADER` | `watch-strict` | `strict-active`, `strict-marker` | publish always |
| `inventory` | a loader phase | `watch-inventory` | `images`, `acpi`, `images-foreign`, `acpi-foreign`, `witness-labels`, `witness-tables`, `witness-slot`, `witness-anchor`, `geli-headers`, `partition-tables` | publish always; report when skipped; taint on fail |
| `recordlock` | `PHASE_KERNEL` | `guard-recordlock` | `tpm-keyfile`, `record`, `counter-step`, `chain`, `lastboot-gap`, `halt-quiet`, `geli-slot`, `storage-gap`, `clock-order`, `disk-step`, `anchor-valid`, `lockout-quiet` | publish, record always; report when skipped; unlock on fail |
| `kernellock` | `PHASE_KERNEL` | `guard-kernellock` | `howto`, `kenv-guard`, `preload`, `softpcr`, `boot-window`, `clock-agree`, `tpm`, `pcr`, `revocations`, `nvme`, `ledger-failed`, `ledger-prompted` | publish; unlock on fail; the sentinel question; record; expire; taint on fail |
| `tellwatch` | `PHASE_KERNEL` | `watch-tells` | `medium-switch`, `unsafe-step`, `efivars-foreign`, `firmware-boot-step`, `firmware-moved` | publish always: tells, never a prompt |
| `kernelpost` | `PHASE_KERNEL_POST` | `guard-kernelpost` | `prompt-window`, `attempts` | publish; handover |

`inventory` and its policy are named in
[the-signed-report](articles/the-signed-report.md) and in the workflows
`witness-learn` and `disks-bind`; the other seven are in
[example-dump.sh](example-dump.sh).

### 6.2 earlboot and elvbootd

| Gate | Phase | Claims | Reaction on fail | Workflow |
|---|---|---|---|---|
| custody | `SYSINIT` | the loader's word and flags, the book (the tutorial shows `word-ok`, `taint-open`, `prompted-set`, `book-step`) | earlboot's verdict on the boot; its policy `custody-watch` persists | tutorial 22 |
| `narrow` | `SYSINIT` | `class-identity`, `setup-factory`, `storage-long`, `smart-clone`, `halt-foreign`, `attempts-nonzero`, `moved-repeat` | spool and mark: the next login shows it | `tells-narrow` |
| `narrow_lock` | `SYSINIT` | `setup-factory`, `storage-long` | the data pool stays closed; freeze | `tells-narrow` |
| `narrow_courier` | `SYSINIT` | `class-identity`, `halt-foreign`, `moved-repeat` | freeze; the finding travels on the card | `tells-narrow` |
| `narrow_stop` | `SYSINIT` | `smart-clone` | freeze; shutdown | `tells-narrow` |
| `shutdownwatch` | `SYSINIT` | `unsafe-grew`, `marker-kept` | the login warning after an unclean shutdown | `time-anchor` |
| `tells` | `SYSINIT` | `tells-tellwatch` | spools and marks a fallen `tellwatch` | `time-anchor` |
| answer classes | `SYSINIT` | one claim per class of sentinel answer, plus the catch-all | the class's policy: from a note to count-and-stop | `duress-bind`, [the-question](articles/the-question.md) |
| `daily` | `PERIODIC` | `ntp-gap`, `health-unique` | as bound | `time-anchor` |
| `shutdownanchor` | `SHUTDOWN` | | writes the shutdown index, appends the snapshot | `time-anchor`, `boot-snapshots` |

The answer classes are managed as a family of their own:
`elebake answer add <stage> <phase> <loader-gate> <name> <policy-template>`
(the word is read hidden, twice), `answer catchall add`, `answer file
add`, `answer drop`, `answer show <stage>`.

## 7 How a boot is read

### 7.1 Commands

| Question | Command | Reads |
|---|---|---|
| How did the kept boots go? | `elvboot report <stage>`, `elvboot report last <stage> <n>`, `elvboot report since <stage> <when>` | the snapshots `kenv_act` kept: one line per boot, the fallen claims with the leaves behind them, aggregates, chain, witnesses, sources |
| One boot in full | `elvboot boot <stage> <id>` | `<id>` is a counter or a snapshot's stamp |
| The witnesses' receipts | `elvboot witness <stage>` | the lines for paper and the public commit |
| A document for someone who was not there | `elvboot report forensic <stage>` | part one from the database (requirements, expected values, witnesses), then the boots |
| Sign it | `elvboot report sign <stage> <file>` | detached signature with the stage's attest key |
| Is something frozen? | `elvboot freeze <stage>` | the findings that set the freeze mark |
| Acknowledge | `elvboot freeze ack <stage>` | removes the mark; kept under acknowledged with the time |
| What is bound? | `elebake stage report <stage> [<container>]` | phases, policies, gates, claims, triggers |
| Is the stage complete? | `elebake stage status <stage>`, `elebake stage require <stage>` | derived state; leaves and baselines with record or `MISSING` |
| Do the bindings resolve? | `elebake stage foundation check <stage>` | every name against the checkout's catalog |
| Would the hooks do it? | `elebake stage earlboot test <stage> <dump>`, `elebake stage elvbootd test <stage> <phase> <dump>` | a captured kenv replayed through the generated hooks, without root |
| What does the TPM hold? | `elebake stage tpm status <stage>` | handles, indices, counters |
| Which card is this? | `elebake stage medium identify <stage> <medium>` | the card's letter |
| On the running machine | `kenv \| grep loader.trust.<gate>` | `.failed`, `.skipped` and every published leaf of this boot |

The snapshots exist once the workflow `boot-snapshots` has bound
`kenv_act`; `boot-mail` adds a copy by mail. Tutorial 25;
[the-signed-report](articles/the-signed-report.md) reads a report
section by section.

While the freeze mark stands, `stage push` and `stage tpm seal`
refuse. A rebuild moves PcrBank, an identity tell: the mark after the
first boot of a new loader is expected.

### 7.2 A fallen claim: meaning and workflow

Before anything is typed: a fall the owner does not understand is not
relearned. The machine goes to the workbench.

A dash in the last column means there is no workflow file; the cell
says what to look at.

**bootlock**

| Claim (label) | It fell: what that means | Workflow |
|---|---|---|
| `secureboot` (SecureBoot) | Secure Boot is not enforcing | restore the firmware setting. Together with `setupmode` it is the factory state: `setup-factory` keeps the data pool closed (`tells-narrow`) |
| `setupmode` (SetupMode) | The firmware is in Setup Mode: anyone may enroll keys | as above |
| `marker` (BootMarker) | The boot did not go through the provisioned boot entry, or the entry lost its token: an unclean shutdown, a boot from another medium, NVRAM cleared | `time-anchor` (login warning, the heal at shutdown); `elebake stage marker write <stage> restore` |
| `board` (BoardIdentity) | Another board, or its serial was rewritten | after a deliberate replacement: `stage site mk`, then `rebuild` |
| `keys` (SecureBootKeys) | PK, KEK or db changed | after a deliberate enrollment: `stage site mk`, then `rebuild` |
| `revocations` (Revocations) | dbx changed: a revocation update you or a firmware update wrote (`revocations.bytes` grew), or a dbx put back to an older one (it shrank, or reads `none`) | after an update you understand: `revocations-learn`; a smaller dbx goes to the workbench |

**loaderlock, strictwatch**

| Claim (label) | It fell: what that means | Workflow |
|---|---|---|
| `prereqs-exist` (PrereqsExist) | A listed interpreter file is missing on the medium | none; `stage prerequisites exist show`, `stage tree verify`, `stage push` |
| `prereqs-verify` (PrereqsVerify) | `loader.conf` or `device.hints` does not verify against the manifest | `loaderconf-change` |
| `strict-active` (StrictActive), `strict-marker` (VeStrictPresent) | veriexec is not verifying strictly, or the marker file is absent | none; published only |

**inventory**

| Claim (label) | It fell: what that means | Workflow |
|---|---|---|
| `images` (LoadedImages) | The firmware loaded another set of images: a firmware update, a change below the operating system, or an injected driver | `inventory-drop` for a member that moves by itself, then `baseline-relearn` |
| `acpi` (AcpiTables) | An ACPI table changed: a firmware update or a Setup change | `inventory-drop`, `baseline-relearn` |
| `acpi-foreign` (AcpiForeign) | An ACPI table appeared that is in no set and that no boot ever showed: a setup change, new hardware, or an injected table | `inventory-foreign` |
| `images-foreign` (ImagesForeign) | An EFI image was loaded that is in no set and that no boot ever showed: a device with an option ROM, a firmware update, or an injected driver | `inventory-foreign` |
| `witness-labels` (WitnessLabels) | Something was written into the rescue card or the quarantine since the rollout | `witness-learn` after a rollout you made (`rescue-refresh`, `quarantine`, `card-grow`); otherwise the workbench |
| `witness-tables` (WitnessTables) | The partition table of a witness's disk changed | `witness-learn`; `card-grow` causes it |
| `witness-slot` (WitnessSlot) | No card the configuration knows is in the slot | `witness-learn` |
| `witness-anchor` (WitnessAnchor) | The witness table of this boot differs from the digest in the TPM: the conf on the medium was replaced | `witness-learn` (the anchor is written again at every rollout) |
| `witness-present` (WitnessPresent) | A listed witness is absent | `witness-learn` |
| `geli-headers` (GeliHeaders) | A GELI key slot of an internal disk changed | `disks-bind`; after `tpm-rotate` it is expected |
| `partition-tables` (PartitionTables) | A partition was moved, resized, added or relabelled | `disks-bind` |

**recordlock**

| Claim (label) | It fell: what that means | Workflow |
|---|---|---|
| `tpm-keyfile` (TpmKeyfile) | The TPM did not release the key file: the PCRs it is sealed to moved (firmware update), or the owner's object is closed after a duress event | `tpm-seal`; after a duress boot `duress-reseal` |
| `record` (RecordValid) | No record, or its MAC fails: a new chain (once after the GELI user key changed), or the NVRAM was cleared or written | expected once after `tpm-seal` and `tpm-rotate`; otherwise the workbench |
| `counter-step` (CounterStep) | The anchors did not advance by exactly one: boots the owner did not make, or a restored record. A rescue boot in between steps them by two, once | `rescue-expectations` for the rescue path; otherwise the workbench |
| `chain` (ChainOnMedium) | The link on the medium is not the record's: another medium booted in between | none; `elvboot report` shows the chain |
| `lastboot-gap` (LastBootGap) | Less than the minimum time since the last boot | `baseline-relearn` (a window) |
| `halt-quiet` (HaltQuiet) | A halt raised the counter: a shutdown class of the sentinel, or a probe | `halt-relearn` |
| `geli-slot` (GeliSlot) | The disk opened by the recovery slot, not by the key files | `tpm-seal` |
| `storage-gap` (StorageGap) | The machine was unpowered longer than the window | `time-anchor`; the window is a leaf (`kenv-change`) |
| `clock-order` (ClockOrder) | The RTC is behind the TPM clock or the NVMe hours: the clock was set back | `time-anchor` |
| `disk-step` (SmartStep) | The disks ran more than a boot's worth since shutdown: read elsewhere, or cloned | `time-anchor`; `smart-clone` stops the session (`tells-narrow`) |
| `anchor-valid` (AnchorValid) | The anchor in the TPM does not verify or differs from the record | `time-anchor`; after a TPM clear the indices are gone |
| `lockout-quiet` (LockoutQuiet) | The TPM counted failed authorizations the dialog cannot cause: a hand at the TPM's objects | `tells-narrow` |

**kernellock**

| Claim (label) | It fell: what that means | Workflow |
|---|---|---|
| `howto` (BootHowto) | Single user, debugger, verbose, serial or mute was requested | none; a deliberate boot option |
| `kenv-guard` (KenvGuard) | A guarded kenv variable changed: a `set` at the prompt, or a `loader.conf` line | `loaderconf-change`, then `baseline-relearn` |
| `preload` (PreloadVerified) | A preloaded file did not verify against the manifest | `module-from-ports` |
| `softpcr` (SoftPcr) | Another set or order of verified files: a changed kernel, module or Lua file | `baseline-relearn`; `rebuild` and `module-from-ports` cause it |
| `boot-window` (BootWindow) | The boot took longer than the window | `baseline-relearn` (a window, after a series of settled boots) |
| `clock-agree` (ClockAgree) | RTC and cycle counter disagree since entry | `baseline-relearn` (a window) |
| `tpm` (TpmPresent) | No TPM answered | none; check the firmware setting |
| `pcr` (PcrBank) | The firmware's measured boot differs: a rebuilt loader, a changed setting, a firmware update | `pcr-learn` |
| `nvme` (NvmePresent) | No NVMe answered the SMART page | none |
| `ledger-failed` (LedgerFailed) | A gate failed in an earlier phase | the workflow of that gate's fallen claim |
| `ledger-prompted` (LedgerPrompted) | An interactive action ran earlier than expected | none; read with the gate that prompted |

**kernelpost, tellwatch**

| Claim (label) | It fell: what that means | Workflow |
|---|---|---|
| `prompt-window` (PromptWindow) | Typing took shorter or longer than the window: a tell | `baseline-relearn` (a window) |
| `attempts` (Attempts) | Hidden lines were typed that the boot did not ask for: a retyped passphrase | none; a tell (`attempts-nonzero` marks it) |
| `medium-switch` (MediumSwitch) | The other card booted this time | none; the owner rotates cards |
| `unsafe-step` (UnsafeStep) | The NVMe counted an unsafe shutdown | `time-anchor` (the login warning) |
| `efivars-foreign` (EfiVarsForeign) | A non-volatile variable appeared that no boot ever saw | `time-anchor`; `stage inventory show` |
| `firmware-boot-step` (FirmwareBootStep) | The firmware counted boots the record does not know | `time-anchor` |
| `firmware-moved` (FirmwareMoved) | A firmware state the chain already saw came back: a dump written back | `time-anchor`; `moved-repeat` freezes (`tells-narrow`) |

**earlboot and elvbootd**

| Claim | It fell: what that means | Workflow |
|---|---|---|
| `class-identity` | An identity claim fell in some loader gate (board, keys, images, PCR bank, TPM ...) | `tells-narrow`; then the loader claim's own row |
| `setup-factory` | Secure Boot off and Setup Mode on together: the firmware's factory state | `tells-narrow` |
| `storage-long` | Unpowered more than four times the storage window | `tells-narrow` |
| `smart-clone` | A disk was read whole since the last boot | `tells-narrow` |
| `halt-foreign` | Passphrase attempts at the loader the owner did not make | `tells-narrow`, `halt-relearn` |
| `attempts-nonzero` | A retyped passphrase or answer | `tells-narrow` |
| `moved-repeat` | A firmware state played back | `tells-narrow` |
| `unsafe-grew`, `marker-kept` | The last shutdown was not clean | `time-anchor` |
| `tells-tellwatch` | The loader's `tellwatch` published a fallen tell | `time-anchor` |
| `ntp-gap` | The RTC the boot ran on disagrees with network time | `time-anchor` |
| `health-unique` | This boot's digest of the firmware's health variable was seen before | `time-anchor` |
| an answer class | The sentinel answer belongs to that class | `duress-bind`; after a stop `halt-relearn`; after the second counter rose `duress-reseal` |

After every `tells-narrow` finding with a freeze:
`elvboot freeze <stage>`, then `elvboot freeze ack <stage>`.

## 8 The 28 workflows

`elebake workflow list`, `elebake workflow show <name>`. A workflow is
the procedure written out, with the reason in its header.

**Building up**

| Workflow | Does |
|---|---|
| `tpm-seal` | the TPM's key files: storage key, duress index, second counter, two policies, two objects, the probes |
| `code-seal` | the code before the passphrase: the measure register, the measured policies, the sealed object, the second device |
| `time-anchor` | the machine-local time anchor: two indices, the cap PCR, the leaves, seven loader claims, the runtime side |
| `disks-bind` | the internal GELI containers and their partition tables as claims |
| `tells-narrow` | the tell classes narrow later phases: lock, freeze, courier, shutdown in `SYSINIT` |
| `duress-bind` | the coercion classes raise the second counter before the stop |
| `boot-snapshots` | elvbootd keeps the loader's kenv of every boot: the raw material of a report |
| `boot-mail` | every boot's snapshot by mail |
| `rescue-build` | the rescue system: a boot environment, described by a meta package, sent to every card |
| `rescue-expectations` | the rescue path judges with its own expectations |
| `quarantine` | the decoy root: built like the rescue, sent into the container the TPM's file opens |
| `witness-learn` | the integrity witnesses of card and quarantine: record, measure, bind, keep the hash outside |
| `inventory-foreign` | an ACPI table or an EFI image added beside the learned sets: two claims count them |

**Something changed legitimately**

| Workflow | Does |
|---|---|
| `rebuild` | a new loader from a changed checkout or policy, then relearn the PCR bank |
| `policy-change` | a trigger, claim, expectation or gate changes: `foundation.c`, rebuild, PCR round |
| `kenv-change` | a `loader.trust.*` value changes: no rebuild, no PCR round |
| `loaderconf-change` | a `loader.conf` line changes: no rebuild |
| `module-from-ports` | a kernel module from a port: loaded at runtime nothing changes, preloaded it joins the tree |
| `baseline-relearn` | a compiled-in expectation moved: learn it from this boot, rebuild |
| `pcr-learn` | PcrBank fell after a legitimate change: take this boot's bank |
| `revocations-learn` | dbx, the revocation list: bind its digest once, relearn it after a revocation update |
| `inventory-drop` | a member of a learned set moves between boots: take it out |

**After an incident**

| Workflow | Does |
|---|---|
| `halt-relearn` | HaltQuiet fell: acknowledge the halt, or investigate |
| `duress-reseal` | after a duress boot: the recovery slot is the way back, then the seal anew |
| `restore` | the database on a second machine, or after a loss |

**Care**

| Workflow | Does |
|---|---|
| `rescue-refresh` | the rescue root changed: build again, snapshot, send the increment |
| `tpm-rotate` | every boot secret anew; the chain starts anew once |
| `card-grow` | the rescue partition to the end of the card: no unallocated space for a planted file |

## 9 Keys and TPM

### 9.1 Signing keys

| Key | Role | Command |
|---|---|---|
| Secure Boot key | signs `loader.efi` for the firmware's db | `elebake pem add <name> <keyfile> <certfile>` or `pkcs11 add <name> <uri> <certfile>`; `stage sign key <stage> <backend> <key>`; `stage sign <stage>` |
| Attest key | signs manifests, baselines, exports and reports | `elebake openpgp add <name> <keyid> [<gnupghome>]`; `stage attest key <stage> <backend> <key>`; `stage attest <stage>` |

The database holds key IDs and public material; custody stays with the
keyring or the token. libsecureboot verifies OpenPGP RSA only
(tutorial 15). Tutorial 4, 5.

### 9.2 The three factors of the disk

| Factor | Where it lives | Lost when |
|---|---|---|
| The owner's passphrase | the owner's head | |
| The medium's key file | the card's boot tree | the card is gone |
| 32 bytes sealed in the TPM | a TPM object under a PCR policy, an auth value and a counter | the firmware changes, or the second counter rises |

Slot 0 of every provider takes all three; a recovery slot with a
passphrase on paper is the way back. The loader compares no password:
the TPM judges the typed line over an encrypted session. Tutorial 21,
[how-the-disk-opens](articles/how-the-disk-opens.md).

### 9.3 What the TPM holds

The handles and indices are leaves of the stage
(`elebake stage kenv show <stage>`); `stage require` says which are
demanded.

| Leaf `loader.trust.` | What it names | Created by |
|---|---|---|
| `tpm.key.handle` | the persistent storage key the loader salts its sessions to | `stage tpm key <stage>` |
| `tpm.keyfile.handles` | the two sealed objects: the owner's (production key file) and the duress object (decoy key file) | `stage tpm seal <stage> <owner\|duress> <secret-file>` |
| `tpm.keyfile.pcrs`, `tpm.keyfile.providers` | the PCRs the objects are sealed to; the providers that get the file | `stage kenv add` |
| `tpm.duress.nv` | the index that judges the duress passphrase and counts | `stage tpm duress <stage>`, `stage tpm duress reset <stage>` |
| `tpm.duress.count.nv`, `tpm.duress.count.sealed` | the second counter and the value the owner's object is sealed to: one increment closes the object | `stage tpm duress count <stage>`, `stage tpm duress count record <stage>` |
| `tpm.decoy.providers`, `tpm.decoy.root` | where the duress way leads | `stage kenv add` (workflow `quarantine`) |
| `tpm.counter.nv` | raised by the loader when the duress object opened | `stage tpm counter <stage>` |
| `halt.nv` | raised by earlboot before a halt; HaltQuiet reads it | `stage tpm counter <stage>` |
| `tpm.record.nv` | the record's per-boot counter (CounterStep) | `stage tpm counter <stage>` |
| `tpm.anchor.nv`, `tpm.shutdown.nv`, `tpm.cap.pcr` | the time anchor and the shutdown index under the two states of the cap PCR | `stage tpm anchor <stage>` |
| `tpm.witness.nv` | the digest of the witness table | `stage witness anchor <stage>` |
| `tpm.measure.pcr`, `tpm.code.pcrs`, `tpm.code.handle` | the measure register, the PCRs the code object is sealed to (the register among them), the object: a time code's secret and the unlock value, no auth value | `stage tpm seal <stage> code <secret-file>` (workflow `code-seal`) |

Around them:

| Command | Does |
|---|---|
| `elebake ram open`, `ram close` | the RAM disk under the database: secrets never touch a disk |
| `stage tpm hierarchy` | once: the owner and lockout password |
| `stage tpm policy <stage>` | the two policies |
| `stage tpm probe <stage> <owner\|duress> <secret-file>` | unseal the way the loader does |
| `stage tpm probe <stage> code <secret-file>` | the code object's policy against this boot's bank, and the digits of this half minute |
| `stage tpm enroll <stage> <secret-file>` | the otpauth URI for the second device, on the terminal only |
| `stage tpm status <stage>` | handles, indices and counters as the TPM has them |
| `stage tpm clean` | wipes auth hashes, policies and contexts |

**The loader measures, the TPM judges.** The verdict of every gate is
the loader's own comparison; a loader that is not the owner's reports
what it likes. The code object is the one judgment the loader cannot
make for itself: sealed under PolicyPCR to PCR 0, 2, 4, 7 and the
measure register, it opens only for the loader the firmware measured
into PCR 4, on this machine, with the measurements of the boot it was
sealed after. The owner compares six digits with a second device before
typing the passphrase of the disk. The register is capped after the one
attempt, so nothing later in the boot opens the object again. The disk
is not sealed to the register (THREAT-MODEL, limit 9).

Workflows `tpm-seal`, `tpm-rotate`, `time-anchor`, `code-seal`; tutorial 21, 22, 24;
[the-decoy-root](articles/the-decoy-root.md).

## 10 Cards, rescue, quarantine

### 10.1 Cards a and b

Two boot media with the same tree; one is in the slot, the other is
the reserve and the way back from a bad build.

| What | Command | Reference |
|---|---|---|
| Name a card's device | `stage device <stage> <medium> </dev/node> [<mountpoint>]` | tutorial 5, 23 |
| Put the tree on it | `stage push <stage> <medium>`; in steps `stage pool import`, `stage tree sync`, `stage tree verify`, `stage tree close` | tutorial 16, 23 |
| Take over an existing card | `stage adopt <stage> <medium>` | tutorial 23 |
| Keep and return to a state on the card | `stage backup <stage> <medium>`, `stage backup list`, `stage rollback <stage> <medium> [<label>]` | tutorial 23 |
| The card's letter | `stage medium stamp <stage> <medium>`, `stage medium identify <stage> <medium>` | tutorial 23 |

The loader reads the letter; a switch is the tell MediumSwitch. Each
card is its own witness (`zcard-a`, `zcard-b`), told apart by its GELI
metadata; WitnessSlot says one of them is in the slot.

### 10.2 The rescue system

A complete system on a GELI partition of every card: the owner's tools
and databases, built from a description, read-only at boot with memory
layers on top. It is reached by `offer_act`: one question with a
timeout before the disk dialog, then the unlock passphrase, then the
divert to a fixed root. The TPM is not asked; the boot record carries
a rescue flag and the rescue keeps a record of its own.

| Step | Command |
|---|---|
| Describe | `stage rescue dataset add`, `pool add`, `package add`, `keyfile add`, `source add`, `tools add`, `config add`, `local add`, `user add`, `transient add`, `patch add`, `card add`; `stage rescue show <stage>` |
| Build | `stage rescue dataset make`, `dataset open`, `tool package`, `package build`, `stage rescue build <stage>`, `stage rescue baseline <stage>`, `dataset close`, `stage rescue snapshot <stage>` |
| Send | `stage rescue card init <stage> <medium>`, `stage rescue passphrase <stage>`, `stage rescue push <stage> <medium>` (the increment after the first time) |
| Check | `stage rescue verify <stage> <medium>`, `stage rescue status <stage>` |
| Change the card's key | `stage rescue card rekey <stage> <medium> <old-keyfile>` |

After every push the card is a new witness receipt: `witness-learn`.
Workflows `rescue-build`, `rescue-refresh`, `rescue-expectations`,
`card-grow`; [the-rescue-boot](articles/the-rescue-boot.md).

### 10.3 The quarantine (decoy root)

The root the loader diverts to on the duress way: a default
installation with one show user, no sensitive data, a read-only root,
and a guard that distrusts the chain it was booted by (it exports
every foreign pool, detaches idle GELI providers and unloads the TPM
driver before anything else runs). It opens with the TPM's second
object alone.

| Step | Command |
|---|---|
| Describe | `stage quarantine dataset add`, `pool add`, `partition add`, `keyfile add`, `swap add`, `user add`, `rc add`; `stage quarantine show <stage>` |
| Build | `stage quarantine container init`, `dataset make`, `dataset open`, `stage quarantine build <stage>`, `dataset close`, `stage quarantine snapshot <stage>` |
| Send and check | `stage quarantine push <stage>`, `stage quarantine verify <stage>` |

Workflow `quarantine`; tutorial 24, 27;
[the-decoy-root](articles/the-decoy-root.md). What happens at runtime
on the three ways (owner, duress, rescue) is
[how-the-disk-opens](articles/how-the-disk-opens.md).

## 11 Dump, export, restore

The database is a directory of records; a **dump** is the script of
commands that rebuilds it. The dump knows, the restore replays.

| What | Command | Notes |
|---|---|---|
| Dump | `elebake dump [<strategy> [<stage>\|all]]` | strategies `complete` and `minimized` |
| Restore | `elebake restore <dump> [<base>]` | only a dump signed by the pinned attest key, at or above the lineage's serial |
| Run a file of commands | `elebake batch <file>` | stops at the first failing line unless `ELEBAKE_BATCH_KEEP_GOING` is 1 |
| Export a pair | `elebake export <strategy> <dump> <bundle> [<stage>\|all]` | the dump and a bundle of the files it refers to; strategies `redacted`, `full`, `minimized` |
| Import a pair | `elebake import <dump> <bundle>` | into an empty database; refuses an unsigned pair, a foreign signer, an older serial |
| The steps of an export | `collect`, `filter`, `bundle`, `seal`, `seal verify`, `manifest`, `extract` | what `export` and `import` are made of |
| Receipts | `elebake provenance list` | serial, signer, when |
| Format and commit | `elebake version` | |

`restore` after `dump` is the identity, and replaying a dump twice
changes nothing; the integration tests hold both. A pin set inside a
replay takes effect from the next line on.

The runners:

| Runner | Entry | Does |
|---|---|---|
| Process | `elebake` | every rewrite step is its own process; every step leaves a trace |
| Binary | `elebake-binary.sh` | the same in one process; needs the environment cache |
| Compile | `elebake-compile.sh` | writes the resulting script instead of running it |
| Walk | `elebake-walkthrough.sh` | shows the tree of rewrites and acts on nothing |

`make install RUNNER=process|binary` chooses the installed one.
Tutorial 20, workflow `restore`, [ARCHITECTURE.md](ARCHITECTURE.md)
section 5, [example-dump.sh](example-dump.sh),
[tutorial-replay.sh](tutorial-replay.sh).

## 12 The sources

elebake compiles for a patched FreeBSD loader. Against a stock tree
the catalogs are empty and nothing measures anything.

| What | Where |
|---|---|
| The fork | `https://github.com/johannes-bruegmann/freebsd-src`, branch `elvboot-15.1`, based on releng/15.1; tag `elvboot-15.1-v2.0` |
| Connect it | `elebake setenv ELEBAKE_FREEBSD_SRC <path>`, `elebake stage checkout <stage> <ref>`, later `stage recheckout` |
| The engine | `stand/efi/loader/local/` |

Files under `stand/efi/loader/local/`:

| File | Holds |
|---|---|
| `measurement.[ch]`, `measure_platform.c`, `measure_disk.c`, `measure_record.c`, `measure_time.c`, `measure_kernel.c` | the measurement catalog |
| `claim.[ch]`, `gate.[ch]`, `policy.[ch]`, `action.[ch]` | the model: verdicts, gates, phases and predicates, the action catalog |
| `evidence.[ch]` | the ledger |
| `record.[ch]` | the NVRAM record, the chain, the handover word |
| `tpm.[ch]`, `tpm_keyfile.[ch]` | the TPM sessions and the sealed key file |
| `geli_keys.[ch]`, `geli_open.[ch]` | the disk dialog and the key derivation |
| `clock.[ch]`, `nvme.[ch]` | time stamps, the SMART page |
| `foundation/foundation.c` | generated by `stage foundation make`; the checkout carries the empty one |
| `catalog.tbl` | where each kind of catalog entry lives, per container; elebake reads it when a policy is bound |
| `earlboot/measure.sh`, `action.sh`, `policy.sh`, `tools.sh` | earlboot's catalogs, its phases and the tool paths |
| `elvbootd/measure.sh`, `action.sh`, `policy.sh` | the runtime catalogs and phases |

Interventions outside that directory, one sentence each:

| File | Why |
|---|---|
| `lib/libsecureboot/verify_file.c`, `h/verify_file.h` | the strictness of verification is readable and tunable by the loader before the interpreter starts |
| `stand/common/interp.c` | the trust configuration is applied before the interpreter; the prompt is an unlock site |
| `stand/common/module.c` | preloaded blobs are verified by provenance, not by name |
| `stand/lua/config.lua` | modules load in name order, so the soft PCR repeats |
| `stand/libsa/geli/geliboot.[ch]` | GELI in the loader learns key files; the loader derives the root's user key |
| `stand/efi/loader/main.c`, `efi_main.c`, `arch/amd64/elf64_freebsd.c` | the call sites of the phases; `PHASE_KERNEL` sits after the interactive window and before `ExitBootServices` |
| `lib/libbearssl/Makefile.libsa.inc` | RSA-OAEP for salted TPM sessions |
| `sys/security/mac_bootlock/`, `sys/modules/mac_bootlock` | a MAC module: every set and unset of a kenv name under `loader.trust.` or `elvboot.` is refused, root included; a get of such a name and every dump of the kenv are root's (outside a jail). The leaves in `elvboot.kenv.mask` (from `ELEBAKE_KENV_MASK`, written into `loader.trust.conf`; default `answer answer.first salt`) are the exception: root may unset `loader.trust.<gate>.<leaf>` for them, and earlboot does so after its phases (`elv_epilogue`) -- the hash of the typed answer and the salt do not outlive their one reader |
| `sys/geom/eli/g_eli.c` | `kern.geom.eli.boot_prompt`: a boot that never blocks on a passphrase prompt |
| `sys/contrib/openzfs/module/zfs/spa.c` | `vfs.zfs.rootpool_readonly`: the rescue divert imports the card's pool read-only |

What elebake reads live from the checkout: the measurement, diagnose,
action and when catalogs through `catalog.tbl`
(`stage measure|action|when`), the phases of each container (the
`PHASES=` line), the leaves an action reads
(`loader.trust.<gate>.<leaf>` in `action.c`), and the leaves the boot
reads outside any gate ([boot-leafs.tbl](../template/tbl/boot-leafs.tbl)).
A fourth container brings its own rows in `catalog.tbl`. Tutorial 6, 7.

## 13 What is missing

What the arsenal does not cover, with the place that says so.

| Gap | Where it is said |
|---|---|
| Whoever knows the design knows there is a second word and can demand it. A coercer who forces a second boot gets a second answer; that boot lands in the decoy root, which is an outcome, not a defence of the first boot's seconds | [the-question](articles/the-question.md), "What is not solved" |
| The decoy boot runs the measured kernel with a live network; a kernel exploit from its shell is outside the model. Between a sentinel answer and the power-off the production keys are in the kernel. The second counter's increment needs no authorization: root can close the owner's seal, an accepted denial of service | [the-decoy-root](articles/the-decoy-root.md), "What is not solved" |
| The card carries only what can be revoked: a redacted database, no seed. What is not on it is reachable from the rescue only through the recovery slot, with the paper | [the-rescue-boot](articles/the-rescue-boot.md), "What the card does not carry" |
| The running production root has no receipt to compare: a file a compromised session wrote is not witnessed. elvboot says what lay below the session | [the-planted-file](articles/the-planted-file.md), "What this does not solve" |
| What root did after a boot is invisible until the next boot's claims fall. A receipt proves that something changed and when it was noticed, not who changed it | [the-signed-report](articles/the-signed-report.md), "What the report does not say" |
| Keys are in memory from the dialog until the kernel has taken them; a machine taken apart while running, and a TPM whose storage key was extracted, are outside the model | [how-the-disk-opens](articles/how-the-disk-opens.md), "What the walk does not cover" |
| A decision compiled in costs a rebuild and a PCR round | [why-compiled](articles/why-compiled.md), "The price, stated" |
| Modules loaded at runtime are guarded by the root's protection, not by the boot chain | workflow `module-from-ports` |
| A long storage is not guaranteed to be noticed; a forged RTC only has to agree with two clocks it cannot turn back | workflow `time-anchor` |
| Features that have a manual entry and no prose: disks, kernel build and rollback, the hooks' mock test, `environment freeze` | [features-and-docs](articles/features-and-docs.md) |
