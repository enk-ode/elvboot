# elebake Architecture

elebake is a *compiler for a boot trust chain*: every command GENERATES
shell text that describes an action; whether that text is displayed,
piped, or executed is decided by an *interpreter* the user controls.
Nothing acts unless an executing interpreter is pinned — inspect first
is the default, not a mode.

## 1. Function classes

Three classes, encoded in the leading underscores of the function name;
the trailing digit is the arity:

| class            | prefix | emits                              |
|------------------|--------|------------------------------------|
| Terminal         | `_`    | shell text (the bloody details)    |
| Combinator       | `__`   | exactly ONE elebake re-invocation  |
| Batch combinator | `___`  | SEVERAL elebake re-invocations     |

Rules (sharp):
- Terminals never emit an elebake re-invocation; errors use
  `generate_error` (error shell), never an `elebake error` command.
- Combinators/batches never emit raw shell; errors are an
  `"$ELEBAKE_CONTEXT_SCRIPT" error '...'` command line.
- A batch combinator is an UNCONDITIONAL sequence of commands — what it
  emits is visible at a glance. Checking is itself a command in the
  sequence (`check stage`, `check dir`, `check file`, ...); the batch
  machinery owns stop-at-first-failure, so a failed check stops the run
  before the acting terminal fires.
- No helpers. A yes/no question about a name or a value is asked inside
  the combinator that rewrites on its answer: a silent `case` or `test`
  sets a flag, the `if` decides between the comment line and the error
  line. A value the generator needs (a serial, a signer, a partition
  type) is read by a line in the anchor that needs it, and a value
  several anchors need is read ONCE, at the entry of the command, and
  handed down as an argument (`restore <dump>` reads the serial, the
  pinned key, the signer and the signer's floor stage by stage; the
  batch at the end compares and acts on its arguments). The architecture
  suite refuses a module function outside the three classes.

## 2. Generation time vs. runtime

The generator reads the World as-is (kenv, efivar, files, records) in
the invoking context and BAKES values into the emission. Runtime
constructs appear only for state that a previously emitted effect
creates (a mountpoint after an import, a medium after a cp). If a fact
is missing at generation time, the generator fails early
(`generate_error`) — no implicit defaults.

**Effects that need closing.** A pool import is an effect, and the
mountpoint exists only after it — so `stage tree sync` and `stage adopt`
are batches of small terminals, each reading the World at ITS generation
time (the batch generates line by line, when reached): `pool import`,
then the fail-fast core (`tree work` = snapshot, copy, verify), then
`tree close` (rollback when the tree on the medium is not the manifest,
decided at generation time) and `pool export`. Close and export must run
even when the core failed, so the enclosing batch is pinned to a
`ELEBAKE_BATCH_KEEP_GOING=1` wrapper and the core's pin forces it back to
`0` (children inherit the environment). The batch still reports the
failure; a pool never stays imported. Device guards (`test -c`) are
generation-time checks: the medium must be inserted when the command is
generated.

## 3. Interpreters

The arrangement is that of man(1), and as old: `man` produces a text and
hands it to a pager, and the environment names the pager (`MANPAGER`,
`PAGER`). One page, three pagers:

    man ls                             # less shows it, screen by screen
    MANPAGER=cat man ls                # the text as man produced it, nothing interprets it
    MANPAGER='col -b | lpr' man ls     # the same text goes to the printer

`man` is the same program in all three lines and knows nothing of
screens or printers; what becomes of its text is the pager's business.
(`col -b` takes out the overstriking a terminal shows as bold; the print
system makes the page from the plain text.)

A function of elebake produces a text and hands it to an interpreter, and
the environment names the interpreter (`ELEBAKE_INTERPRETER_<name>`).
One function, three interpreters:

    elebake setintp <name> sh           # the text is run
    elebake setintp <name> cat          # the text as the function produced it, nothing runs it
    elebake setintp <name> 'sudo sh'    # the same text is run as root

The function is the same in all three lines and knows nothing of
privileges or of where its text is run; that is the interpreter's
business.

Every dispatched function resolves an interpreter:

1. arity-specific: `ELEBAKE_INTERPRETER_<name><arity>` (e.g.
   `..._stage_import4`)
2. arity-agnostic: `ELEBAKE_INTERPRETER_<name>` (e.g. `..._pem_add`)
3. class default: `ELEBAKE_TERMINAL_INTERPRETER` (default `cat`),
   `ELEBAKE_COMBINATOR_INTERPRETER` (executing re-invoke),
   `ELEBAKE_BATCH_COMBINATOR_INTERPRETER` (spool + `batch`).

**Arity rule:** an arity-agnostic pin covers the WHOLE family. It is
only legal when the family is homogeneous (all one class). A
heterogeneous family (combinator cascade + terminal, display terminal +
combinator sibling) takes arity-specific pins only — a stray agnostic
pin under `sudo`'s env_reset is how `sh: : Permission denied` happens.

Display terminals (validate/report/help style) carry `cat`-style pins in
the profiles so their output survives an executing terminal default.
Interpreter pins live in `template/environment/` and are installed into
a database by `environment init <profile>` (the profile's line 1 is the
install list — a template that is not listed is not installed).

## 4. The database

```
$ELEBAKE_ROOT/                  (~/.elebake)
  db -> current                 active database symlink
  current/
    .env/{local,default}/       layered variable store (+ shipped templates)
    .tmp/ .log/                 spool, traces (the debugging ground truth)
    pem/ openpgp/ pkcs11/       key records: PATHS/URIs only, plus any
                                extra files a record accumulated
    provenance/<serial>-<hash>/ receipts of every import (lineage)
    export/                     collection, MANIFEST pair, serial
    stage/<name> -> ../.staging/<id>
    .staging/<id>/              the stage record (see below)
  worktree/<id>/                git worktree of FreeBSD src — build trees
                                live OUTSIDE the database
```

A stage record holds: `metadata`, `filter`, `checkout`, `work` (symlink
into the worktree), `sign-key`/`attest-key` (RELATIVE links into the
backends — the `stage/<name>` symlink IS the resolution, terminals build
paths through it), `media/<m>/` records, `marker/` records (files only;
the NVRAM effect lives exclusively in the `stage marker` command),
`boot/` (the built tree), `backup/<medium>/<label>/` records (loader.efi
plus description, sha256, created, source, by), and the build artifacts
`obj/`, `destdir/`.

## 5. dump & restore

Contract: **the dump emits a complete description of what is stored;
the restore takes such a description and decides what it needs.** The
logic lives in the DUMP (which knows the source, version-aware); the
import commands are logic-free base-element reproducers.

Per stage the dump unrolls: `check stage`, `dump record` (a `stage add`
replay — idempotent, an existing stage is never re-minted — plus CLI
replays for filter/key bindings/media, plus the work/checkout base
elements), `dump marker`, `dump backup`, `dump boot` (structure first:
every directory declared before the files inside it), and `dump rebuild`
(idempotent `stage build`/`stage install` lines — `obj/` and `destdir/`
are never moved, only regenerated). Key backends dump as `add` replays;
DB-internal path values are re-based onto the literal `"$ELEBAKE_BASE"`
so they expand in the TARGET; extra record files travel as
`<backend> import` base elements.

The dump text is framed by `dump env prologue` (the restore-safe minimal
variable set — deliberately WITHOUT function-specific interpreter pins,
which could deactivate replayed commands) and `dump env epilogue` (the
complete local override set, restored after the replay is done).
`# Version: 2` in the header names the dump format; `# Serial:` the
lineage counter, `# Strategy:` the vocabulary (complete | minimized),
`# Bundle:` the seal. `restore` refuses at generation time whatever is
not admissible — unsigned, signed by anyone but the pinned attest key,
a serial below the signer's floor — and otherwise replays the dump as
`batch` with `ELEBAKE_BATCH_KEEP_GOING=0` in front: the replay stops at
the first failing line, a dump half applied never ends as a success (a
re-run's `stage add` is idempotent: an existing stage is never
re-minted). Replays are fully idempotent (stable
stage ids, no `.staging` orphans, `rm -f` before every file copy). The
whole transfer — seal, signatures, receipts, the rescue pair — is
described under `elebake help dump` and `elebake help restore`.

A pin set inside a replay governs the lines after it in the SAME
replay: the runner resolves the pin of every call from the environment
store — the cache file, else the layered scan — never from the
environment it started with; `environment refresh`, placed by the dump
after the `setenv` lines of the prologue and of the epilogue, rebuilds
the cache (`environment cache off`, `environment cache on`) so the calls
after it find it fresh.

## 6. Testing

Three suites, one framework (`--maxprocs N` runs test functions/stories
as parallel worker processes; aggregated summary):
- `elebake-architecture-test.sh` — conformance of every anchor against
  the rules in §1–§3, help corpus, env documentation, and ONE
  responsibility per anchor: no `case` on an argument whose branches each
  produce output (that is the dispatcher's job: one anchor per aspect, a
  batch above them), no body above 40 code lines without a listed reason.
- `elebake-unit-test.sh` — per-command behaviour in sandbox databases.
- `elebake-integration-test.sh` — end-to-end stories (migration
  round-trip, replay idempotence, check stage negative).

Doctrine: tests never touch real interfaces, devices, or NVRAM —
invented node names, sandbox databases, inspect-first assertions on
emissions. The `.log/<date>/*.trace` files are the debugging ground
truth ("Interpreter resolved", input/output to interpreter, exit
combination).
