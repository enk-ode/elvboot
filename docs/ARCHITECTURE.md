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

### Variables are never implicit

A variable the code reads is set. An unset variable is not a chance to invent
a value: it is a critical error, and the run stops and names the variable.
The correctness of everything above rests on this -- a stage that quietly ran
with an invented value would no longer be the stage the database describes.

So no line reads a variable with a fallback. The forms `${NAME:-value}`,
`${NAME-value}`, `${NAME:=value}` and `${NAME=value}` appear nowhere: not in
the program, not in a template, a service script or a suite
(`test_no_implicit_variable` holds every tracked file against it). Code reads
`$NAME`.

Empty is not unset. A variable may be set and carry nothing; where the code
has an answer for that case, it says so through the one access with a
default:

```sh
optional_get_or_else <NAME> <default>
```

It prints the value of NAME, or the default when NAME is set and empty. For an
unset NAME it stops the run like every other read.

What makes every variable present is that each kind is built in one place:

| Kind | What | Built by |
|------|------|----------|
| context | what a call hands to its children: `ELEBAKE_CONTEXT_*`, the base with its root, library and template directories, the trace and log files, the batch mode (`ELEBAKE_CONTEXT_VARIABLES`) | `context_enter` in the first process of a call, from the caller's shell -- the one place that is not isolated; `context_arguments` hands all of it to every child, and a child checks that it received all of it |
| settings | what `template/environment` declares | the database: every file of `.env/default` and `.env/local` is a set variable (a comment or blank first line is the empty value). `environment_complete` stops a call on a database, or on an environment cache, that lacks a variable its profile names; `environment init <profile>` brings a database to the template. Without a database (help, bootstrap, init, complete, import) the values are the template's |

The platform commands are constants of `elebake.sh`; there is no platform
file and so no third kind. A script that cannot source the engine (a
rendered hook, an rc.d script, a report helper, the wrapper `make install`
writes) tests presence itself, with `${NAME+set}` or `$#`, before it reads.

A default value therefore has exactly one home: the first line of the
variable's file in `template/environment`. An interpreter pin
(`ELEBAKE_INTERPRETER_<fn>`) is the one name that is asked for rather than
read: a function without a pin runs under the interpreter of its type.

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
`# Version: 3` in the header names the dump format (format 2 carried secrets as arguments of its lines; `restore` still takes such a dump and lifts them out, file to file, before the replay); `# Serial:` the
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

## 6. Secrets travel by path

Everything a function prints is kept: the trace of a call holds the
command line with every argument, the text the function wrote ("input
to interpreter") and what the interpreter answered. `ps(1)` shows the
arguments of every running process. So a secret has exactly one way
through the tool: **as the path of a file.** It is never a word of a
command line and never part of the text a function prints; a running
script moves the bytes from file to file with shell builtins and
redirections, and the generated script names paths only.

What counts as a secret: a clear text (word, passphrase, private key,
key file), whatever a clear text can be guessed from offline (its hash,
its salt), and every output that contains one of them. The tool knows
its secrets by name, in one place each (`include/engine.sh`):

- baselines whose macro ends in `_SECRET`, `_DURESS` or `_SALT`
  (`secret_baseline`);
- kenv records whose leaf is one of `ELEBAKE_KENV_MASK` -- salts,
  answers (`secret_kenv`);
- expectation records a claim measures `measure_answer` against -- the
  hash of a sentinel answer, sha256(salt+word) (`secret_expectation`).

A secret enters by hand through one door, `secret add <basename>`: ONE
line of stdin -- typed on the terminal with the echo off, or redirected
from a file of yours -- is kept as `.tmp/secret/<basename>` of the database
(0600 in 0700). It is the one place where the generator reads a secret,
and it writes inside `.tmp` only. The commands that store a secret take
the `<basename>` where a public value would stand; a running script moves
the line into the record and the kept file goes:

| record | command |
|---|---|
| baseline `*_SECRET`, `*_DURESS`, `*_SALT` | `stage baseline add <stage> <MACRO> <digest\|string\|int> <basename>` |
| kenv leaf of `ELEBAKE_KENV_MASK` | `stage kenv add <stage> <key> <basename>` |
| hash of a sentinel answer, with its class | `answer hash add <stage> <phase> <loader-gate> <name> <basename> <policy-template>` |
| hash of a sentinel answer, the record alone | `expectation secret add <name> <label> <basename>` |

`secret list` shows names and ages, never a value; `secret drop <basename>`
removes one that no command took. A kept secret does not lie in the
database for good: `secret prune` removes every one older than
`ELEBAKE_SECRET_LIFETIME` minutes, and `secret add` and `secret list` begin
with it.

Two more ways need no typing of the value at all: `stage baseline random
<stage> <MACRO> <bytes>` and `stage kenv random <stage> <key> <bytes>` make
it inside the running script (`openssl rand`), straight into the record;
`stage baseline prompt <stage> <MACRO>`, `answer add` and `answer file add`
read a WORD (hidden on `/dev/tty`, or from a table of yours) and keep only
what is derived from it, as a kept secret that the same batch takes.
`expectation add` refuses the name of a secret expectation.

On the way out the same holds. `show` prints `<redacted>` without
reading the record. `stage site mk` and the hook renderers append a
secret to the file they build from a running script, after the public
parts went through the output. A dump names the record of a secret as a
file of the bundle (`stage import <stage> baselines <path>`), so the
dump text carries the path and the bundle the bytes; a fork takes the
parent's records the same way. `stage loaderconf check` reports drift
of a secret line without its value.

A secret expectation goes the same ways. `expectation show`, `claim
show` and `gate show` print `<redacted>`; the checks of a binding hand
on `<redacted>` in place of the value. The renderers of the hooks and
of foundation.c print a mark, `@elebake-expectation:<name>@`, where the
value belongs, and the last step of the render, `stage secrets fill
<file>`, replaces the marks from the records inside a running script
(awk reads each record with getline; the rendered file is 0600). The
dump names the record as a file of the bundle (`foundation import
expectations <path>`). The redacted filter drops the records of secret
baselines and kenv leaves and every expectation record from the bundle;
the forensic report prints the length of a secret, never its value.

The help of every command that touches a secret says how it travels
(`Secrets:` in `elebake help <command>`, the `@secret` lines of the
help block). A value typed as an argument by mistake is refused, but it
has been typed: the trace of that call and the shell history hold it --
change the secret.

## 7. Testing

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
