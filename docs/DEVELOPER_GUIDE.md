# elebake developer guide

For whoever changes elebake or elvboot: a person or an agent. Every rule
is a sentence you can check, followed by the test of the architecture
suite (`elebake-architecture-test.sh`) that checks it; where no test
checks a rule yet, the text says *by review*. Every code example is a
function of `include/*.sh` as it stands, named with its file. Every
command example was run in a sandbox database; the output is what the
tool printed.

A sandbox for your own reading, which touches nothing real:

    export ELEBAKE_ROOT=~/elv ELEBAKE_BASE=~/elv/sand
    ./elebake.sh bootstrap sand minimal

`ELEBAKE_BASE` names the database of every later call. The examples
write `elebake` for `./elebake.sh` with that variable set; their paths
show the sandbox they ran in, `/home/user/elv-guide/sand`.

Contents: [1 Ten minutes](#1-ten-minutes-one-command-from-the-keyboard-to-the-effect) ·
[2 Names](#2-words-become-a-function-name) ·
[3 Classes](#3-the-three-classes) ·
[4 Choosing](#4-choosing-the-class) ·
[5 The run](#5-the-run) ·
[6 Pins](#6-interpreters-and-pins) ·
[7 Runners](#7-the-compiler-and-the-one-process-runner) ·
[8 Environment](#8-the-environment) ·
[9 Generation time](#9-generation-time-and-run-time) ·
[10 Top-down](#10-top-down-a-new-command) ·
[11 Techniques](#11-the-techniques) ·
[12 Help](#12-help-is-code) ·
[13 Faults](#13-finding-a-fault) ·
[14 Tests](#14-testing) ·
[15 Commit](#15-before-the-commit) ·
[16 Particular](#16-what-is-particular-to-elvboot)

## 1 Ten minutes: one command from the keyboard to the effect

    $ elebake openpgp add manifest 0123456789ABCDEF
    # Registered openpgp key manifest (gnupghome default)

Nothing in elebake did that directly. The command generated text, an
interpreter ran the text, and the text was another elebake command. The
words `openpgp add` with two arguments name the function
`__openpgp_add2` (`include/openpgp.sh`):

    __openpgp_add2() {
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" openpgp add '$1' '$2' ''"
    }

It prints one line: the same command with a third argument, the empty
keyring home. That line names `___openpgp_add3`. To see what a function
prints instead of having it run, pin the function to `cat` (chapter 6)
and type the command again:

    $ elebake setintp openpgp_add3 cat
    $ elebake openpgp add manifest 0123456789ABCDEF
    "$ELEBAKE_CONTEXT_SCRIPT" key name valid 'manifest'
    "$ELEBAKE_CONTEXT_SCRIPT" openpgp keyid valid '0123456789ABCDEF'
    "$ELEBAKE_CONTEXT_SCRIPT" openpgp record 'manifest' '0123456789ABCDEF' ''
    $ elebake unsetintp openpgp_add3

Two checks, then the step that acts. The source is all there is to it:

    ___openpgp_add3() {
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" key name valid '$1'"
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" openpgp keyid valid '$2'"
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" openpgp record '$1' '$2' '$3'"
    }

Each of the three lines is resolved the same way, down to a function
that emits plain shell. Pin that last one to `cat` and the whole chain
runs, but its end is shown instead of executed:

    $ elebake setintp openpgp_record cat
    $ elebake openpgp add m2 0123456789ABCDEF
    mkdir -p '/home/user/elv-guide/sand/openpgp/m2'
    chmod 0700 '/home/user/elv-guide/sand/openpgp/m2'
    echo '0123456789ABCDEF' > '/home/user/elv-guide/sand/openpgp/m2/keyid'
    echo '' > '/home/user/elv-guide/sand/openpgp/m2/gnupghome'
    chmod 0600 '/home/user/elv-guide/sand/openpgp/m2/keyid' '/home/user/elv-guide/sand/openpgp/m2/gnupghome'
    printf '# Registered openpgp key %s (gnupghome %s)\n' 'm2' 'default' >&2
    $ elebake unsetintp openpgp_record

No record `m2` exists afterwards. The same chain is in the trace of the
call, `<db>/.log/<date>/<time>.<pid>___openpgp_add2.trace` (chapter 13):

    | process_arguments: provided arguments 'openpgp add manifest 0123456789ABCDEF' resolve to function call: '__openpgp_add2 'manifest' '0123456789ABCDEF''
    | process_arguments: Interpreter resolved: head -n1 | xargs sh -c '[ "$0" = "--" ] || set -- "$0" "$@"; eval "p=$1"; shift; exec "$p" "$@"' --
    = process_arguments: --- input to interpreter ---
    "$ELEBAKE_CONTEXT_SCRIPT" openpgp add 'manifest' '0123456789ABCDEF' ''
    | process_arguments: provided arguments 'openpgp add manifest 0123456789ABCDEF ' resolve to function call: '___openpgp_add3 'manifest' '0123456789ABCDEF' '''

So: words become a function name (2), the function belongs to one of
three classes (3, 4), its output goes to an interpreter (5) chosen by a
pin (6).

## 2 Words become a function name

The rule, in `to_function_call` (`include/engine.sh`):

- The words are joined with `_`; a hyphen inside a word becomes `_`.
- The longest run of leading words that names a function wins; the
  remaining words are its arguments. Only the first word has aliases.
- The number of remaining words is the arity and stands as a digit at
  the end of the name.
- A stem that exists, but not with this arity, is the wrong number of
  arguments; no stem at any level is an unknown command.

| typed | function | arguments |
|---|---|---|
| `openpgp add manifest 0123456789ABCDEF` | `__openpgp_add2` | `manifest` `0123456789ABCDEF` |
| `openpgp add manifest 0123456789ABCDEF ''` | `___openpgp_add3` | the three |
| `openpgp add` | `__wrong_arity1` | usage line of the family |
| `openpgp keyid valid 0123456789ABCDEF` | `__openpgp_keyid_valid1` | the key id |
| `openpgp dump` | `___openpgp_dump0` | none |
| `gate claim add strictwatch strict` | `___gate_claim_add2` | `strictwatch` `strict` |
| `gate claim insert strictwatch ve 1` | `___gate_claim_insert3` | `strictwatch` `ve` `1` |
| `stage measure list loader demo` | `__stage_measure_list_loader1` | `demo` |
| `stage measure list tpm demo` | `__stage_measure_list2` | `tpm` `demo` |
| `comment 'key name manifest valid'` | `_comment1` | the text |
| `frobnicate x` | `_unknown_command1` | the words |

    $ elebake openpgp add
    # Error: wrong number of arguments for 'openpgp add' -- usage:
    #   elebake openpgp add <name> <keyid> [<gnupghome>]
    $ elebake frobnicate x
    # Error: unknown command: frobnicate
    # (no such command, or a known command with the wrong number of arguments)
    # Run 'help' for usage.

**The stem table.** A level is not searched; it is looked up. `make
metadata` strips the underscores and the digit from every function of
`include/*.sh` and writes one entry per stem into `elebake.sh`
(`ANCHOR_STEM_openpgp_add='__openpgp_add2 ___openpgp_add3'`), together
with the function lists by class and the map from function to module
(`FUNCTION_MODULES`, by which a call loads only the module it needs).
The same run rewrites these tables in `elvboot.sh` and in the suites.
Run it after every function you add, rename or remove, and commit the
result with the change: the suites iterate over these lists, so a
function missing there is tested by nothing.
(`test_function_modules_wellformed` checks the form of the module map.)

The fallbacks of the table above are ordinary functions of the engine,
for example the neutral element every check answers with:

    _comment1() {
      printf '# %s\n' "$1"
    }

## 3 The three classes

A function of a module is one of three things, told by its prefix. There
is nothing else: no helper functions in the modules.
(`test_function_types_only`)

| class | prefix | prints | checked by |
|---|---|---|---|
| terminal | `_` | shell for the interpreter; never an elebake line | `test_all_terminal_output` |
| combinator | `__` | exactly ONE line: `"$ELEBAKE_CONTEXT_SCRIPT" <command> ...` | `test_all_combinator_syntax` |
| batch | `___` | any number of such lines, comments, empty lines | `test_all_batch_combinator_syntax` |

- `"$ELEBAKE_CONTEXT_SCRIPT"` is written literally, never expanded.
- A combinator's interpreter is `head -n1 | ...`: it takes the first
  line and drops the rest. A combinator that has several things to say
  is a batch.
- A batch is an unconditional sequence. Checking is itself a command in
  the sequence; the batch runner owns stop-at-first-failure, so a failed
  check stops the run before the acting terminal fires.
- A terminal reports a missing fact with `generate_error` (shell that
  prints the error and fails), a combinator or batch with an
  `"$ELEBAKE_CONTEXT_SCRIPT" error '...'` line.
- A combinator writes no command line inside a loop: its interpreter
  runs the first line only, so one line per element is a batch. A loop
  that searches leaves with `return` right after the line.
  (`test_combinator_emits_once`)
- A function has one responsibility: no `case` on an argument whose
  branches each print, at most 40 code lines.
  (`test_anchor_single_responsibility`; the exceptions are listed there
  by name with their reason.)
- In the modules written top-down (`ensure.sh`, `render.sh`,
  `baseline.sh`, `foundation.sh`, `container.sh`) a body holds at most
  one level of control structure, no early `return 0` behind a guard and
  no `|| { ...; return 0; }`: a second decision is a second function.
  (`test_anchor_nesting_depth`)
- No function of a module calls another one as a shell function; it
  writes its command line. (*by review*)

The three classes side by side, all of `include/openpgp.sh`: the batch
`___openpgp_add3` of chapter 1, the combinator it calls second,

    __openpgp_keyid_valid1() {
            if printf '%s\n' "$1" | grep -qxE '[0-9A-Fa-f]{8}|[0-9A-Fa-f]{16}|[0-9A-Fa-f]{40}'; then
                    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'keyid $1 valid'"
            else
                    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'openpgp add: keyid must be hex (16 digits, or the 40-digit fingerprint): $1'"
            fi
    }

and the terminal at the end:

    _openpgp_record3() {
            local home="$3"
            test -n "$home" || home=default
            printf '%s\n' "$MODIFY_DIR_CREATE '$ELEBAKE_BASE/openpgp/$1'"
            printf '%s\n' "$MODIFY_FILE_PERMS 0700 '$ELEBAKE_BASE/openpgp/$1'"
            printf '%s\n' "echo '$2' > '$ELEBAKE_BASE/openpgp/$1/keyid'"
            printf '%s\n' "echo '$3' > '$ELEBAKE_BASE/openpgp/$1/gnupghome'"
            printf '%s\n' "$MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/openpgp/$1/keyid' '$ELEBAKE_BASE/openpgp/$1/gnupghome'"
            printf '%s\n' "printf '# Registered openpgp key %s (gnupghome %s)\\n' '$1' '$home' >&2"
    }

Terminals come in kinds, named by the first words of their `@summary`:
a **Display terminal** prints text and is pinned to `cat`; an **Act
terminal** emits shell that changes something and is pinned to `sh` or
`sudo sh`, or left to the class default `cat` where the owner shall read
before running (chapter 6).

The helpers that do exist (`sq` for quoting, `emit_note`,
`line_pos_ok`, `line_insert_emit`, `rebase_db_path`) live in
`engine.sh`, carry no underscore and emit nothing on their own.

## 4 Choosing the class

The class is not chosen; it follows from what the step has to print.
Write down the output first, then read the class off this table:

| the step's output | class | example |
|---|---|---|
| shell that the interpreter runs or shows | terminal `_` | `_openpgp_record3` |
| one next command, always the same | combinator `__` | `__openpgp_add2` |
| one next command or an error, depending on a question about the world | combinator `__` | `__openpgp_keyid_valid1` |
| "all right" or an error, nothing else | combinator `__` answering `comment` or `error` | `__key_name_valid1` |
| several commands in a fixed order | batch `___` | `___openpgp_add3` |
| one command per element of a list read now | batch `___` | `___openpgp_dump0` |
| nothing to do | a batch or combinator writing one `comment` line | `comment 'no openpgp keys to dump'` |

**When no class fits, the task is not split yet.** The signs, and what
to do:

| sign | what it means | what to do |
|---|---|---|
| the function wants to print shell *and* a command line | two steps in one | a batch above, a terminal below; the batch names the terminal by its command |
| a combinator wants to print two lines | a sequence | make it a batch |
| a batch wants an `if` around some of its lines | a decision inside a sequence | move the decision into a combinator that the batch calls as one line; it answers the next command, `comment` or `error` |
| two decisions in one combinator | two questions | two combinators in a chain, each rewriting to the next (`gate claim insert check` -> `gate claim place` -> `gate claim splice`, chapter 10) |
| a "helper" that prints is called from several functions | a reader | it becomes a command of its own, one line in the batch that needs it |
| a value several steps need | a detail to hand down | read it once and append it as an argument (chapter 11, the argument stack) |
| the arguments arrive in the wrong order for the next step | a reordering | a combinator in between that only reorders (`__stage_measure2`, chapter 11) |
| the same arity means two different operations | two commands | a word of its own in the path |

Two real cases from the history of this repository.

**An arity that selected another operation** (commit `ddb1ef7`). `gate
claim add <gate> <claim>` appended; the same words with a third argument
inserted at a position. Before:

    ___gate_claim_add3() {
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" gate exists '$1'"
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" claim exists '$2'"
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" gate claim insert '$1' '$2' '$3'"
    }

After, the operation has its word and `add` has one form
(`include/foundation.sh`):

    ___gate_claim_insert3() {
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" gate exists '$1'"
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" claim exists '$2'"
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" gate claim insert check '$1' '$2' '$3'"
    }

    $ elebake gate claim add strictwatch
    # Error: wrong number of arguments for 'gate claim add' -- usage:
    #   elebake gate claim add <gate> <claim>

**A copied body** (commit `3c8f6f8`). `openpgp add` had two batches with
the same three lines, and below them two terminals, `_openpgp_record2`
and `_openpgp_record3`, that differed in one line. Before:

    ___openpgp_add2() {
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" key name valid '$1'"
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" openpgp keyid valid '$2'"
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" openpgp record '$1' '$2'"
    }

After, the short form is the combinator of chapter 1 that names the
default and rewrites; `_openpgp_record2` is gone, and the dump no longer
needs an `if` to choose between two replay lines. The missing class was
never the problem: the optional argument had been modelled as a second
implementation instead of a default.

## 5 The run

One call is: produce (the function prints), interpret (the pin's program
reads that text), combine the two exit codes.

- **The environment is discarded.** The tool re-executes itself under
  `env -` with the variables of its database. A variable in front of the
  command has no effect:

      $ ELEBAKE_TERMINAL_INTERPRETER=sh elebake getenv ELEBAKE_TERMINAL_INTERPRETER
      # Source: /home/user/elv-guide/sand/.env/default/ELEBAKE_TERMINAL_INTERPRETER (default)
      cat

  From the process the tool takes the database (`ELEBAKE_BASE`) and what
  its own nested calls hand down: the trace file and depth,
  `ELEBAKE_BATCH_KEEP_GOING`, `TERM`. Everything else is set with
  `setenv`.
- **A combinator's line is re-invoked.** Its interpreter takes the first
  line and executes it as a new call of the tool.
- **A batch runs line by line.** Its interpreter stores the lines in
  `.tmp/` and hands the file to the runner (`batch <file>`); the runner
  resolves each line anew, so each line runs under its own pin, and each
  line's generator reads the world as the lines before it left it.
- **Fail-fast.** The first failing line ends the batch:

      $ cat plan.txt
      # three lines, the second fails
      "$ELEBAKE_CONTEXT_SCRIPT" gate add g1
      "$ELEBAKE_CONTEXT_SCRIPT" gate claim add g1 nope
      "$ELEBAKE_CONTEXT_SCRIPT" gate add g2
      $ elebake batch /home/user/elv-guide/plan.txt
      # gate 'g1' created
      # Error: no such claim nope (claim add first)
      # failed: "$ELEBAKE_CONTEXT_SCRIPT" claim exists 'nope'

      # Batch execution stopped due to error (fail-fast mode)
      # Summary: 1 succeeded, 1 failed
      # Error: Command failed with exit 176
      # failed: "$ELEBAKE_CONTEXT_SCRIPT" gate claim add g1 nope

      # Batch execution stopped due to error (fail-fast mode)
      # Summary: 1 succeeded, 1 failed
      # Error: Command failed with exit 173

  The failure is reported twice because two batches stopped: the inner
  one, `gate claim add`, at its check, and the file around it. No gate
  `g2` exists afterwards.
- **Keep-going is for closing, not for working.** With
  `ELEBAKE_BATCH_KEEP_GOING=1` every line runs and the batch still
  fails. The value reaches the batches below as well, so a check no
  longer guards the act behind it. The same file after `setenv
  ELEBAKE_BATCH_KEEP_GOING 1`:

      # gate 'g1' created
      # Error: no such claim nope (claim add first)
      # failed: "$ELEBAKE_CONTEXT_SCRIPT" claim exists 'nope'
      # gate 'g1': claim 'nope' appended
      # Error: Command failed with exit 183
      # failed: "$ELEBAKE_CONTEXT_SCRIPT" gate claim add g1 nope
      # gate 'g2' created
      # Error: Command failed with exit 180

  The gate now references a claim that does not exist. Never set the
  variable for ordinary work. Its place is the pin of a batch whose last
  lines must run whatever happened (close a tree, export a pool), with
  the working core pinned back to `0`:

      $ elebake getintp stage_tree_sync
      # Source: /home/user/elv-guide/sand/.env/default/ELEBAKE_INTERPRETER_stage_tree_sync (default)
      env ELEBAKE_BATCH_KEEP_GOING=1 sh -c 'tmp=$(mktemp "$ELEBAKE_BASE/.tmp/batch.XXXXXX"); chmod 0600 "$tmp"; cat > "$tmp"; exec "$ELEBAKE_CONTEXT_SCRIPT" batch "$tmp" true'

  (`test_batch_error_propagation`,
  `test_recursive_batch_error_propagation`,
  `test_batch_keep_going_with_realistic_dump`,
  `test_all_batch_error_propagation_hull`,
  `test_all_batch_keep_going_precise`)
- **Exit codes.** The tool ends with 0 or 1. Inside, a batch returns
  `128 + slot`, a pointer to its record `.tmp/batch-exits/<slot>` in a
  ring of 64 slots; 176 above is slot 48. A code above 128 is a pointer
  only when the child was the runner or a batch, everywhere else any
  code other than 0 is the failure. Do not change the dispatch or this
  arithmetic without announcing it: every command depends on it.

## 6 Interpreters and pins

The interpreter of a call is found in this order (`lookup_interpreter`,
`include/engine.sh`):

1. `ELEBAKE_INTERPRETER_<name><arity>`, the pin of one arity;
2. `ELEBAKE_INTERPRETER_<name>`, the pin of the family;
3. the default of the class: `ELEBAKE_TERMINAL_INTERPRETER` (`cat`),
   `ELEBAKE_COMBINATOR_INTERPRETER` (re-invokes the one line),
   `ELEBAKE_BATCH_COMBINATOR_INTERPRETER` (stores the lines, runs the
   runner).

`<name>` is the command's words joined by underscores: `openpgp record`
is `openpgp_record`.

    $ elebake getintp openpgp_record
    # Source: /home/user/elv-guide/sand/.env/default/ELEBAKE_INTERPRETER_openpgp_record (default)
    sh
    $ elebake getintp openpgp_dump
    # Source: /home/user/elv-guide/sand/.env/default/ELEBAKE_INTERPRETER_openpgp_dump (default)
    cat
    $ elebake getintp openpgp_add
    # Error: getenv: variable ELEBAKE_INTERPRETER_openpgp_add not found in any layer

The last one has no pin: a batch and a combinator, they run under the
class defaults. `openpgp dump` is a batch pinned to `cat`: its lines are
the dump text, replayed later by `restore`, not now.

The three pin commands are sugar and nothing more (`include/intp.sh`):

    __setintp2() {
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" setenv ELEBAKE_INTERPRETER_$1 $(sq "$2")"
    }

- **elebake shows by default.** The class default of terminals is `cat`:
  a pipeline command (build, sign, deploy) prints its shell; the owner
  reads it and appends `| sh` or `| sudo sh`. Bookkeeping (add, bind,
  setenv, filter) is pinned to `sh` in the profile and acts when typed.
  Of the 411 pins shipped, 147 are `cat`, 138 `sh`, 118 `sudo sh`.
- **A family pin covers the whole family** and is legal only when the
  family is homogeneous, all of one class. A family that mixes classes
  (a combinator in front of a terminal, as `openpgp add` does) takes
  pins by arity: `setintp openpgp_add3 cat` in chapter 1 named the
  batch, not the family.
- **Never set a class default to `cat` to read a plan.** A batch class
  under `cat` prints its lines and runs none of them, `setenv` and
  `unsetenv` included: the way back is then closed. Pin the one batch by
  its name.
- The pin of a call is read from the store at that moment; a pin set by
  one line of a batch governs the lines after it.
  (`test_pin_resolved_from_store`)
- **Profiles.** `template/environment/ELEBAKE_PROFILE_MINIMAL` and
  `_ALL` list, on line 1, the variables that `bootstrap` and
  `environment init <profile>` copy into the database; `_PROLOGUE` and
  `_EPILOGUE` list what a dump carries before and after its replay.
  Every shipped variable file is listed and every entry has its file.
  (`test_profile_template_bijection`) A new pin therefore needs three
  things: the file (line 1 the interpreter, then why), and its name in
  both profile lists.

## 7 The compiler and the one-process runner

`elebake.sh` starts a process per call: every combinator line and every
batch line is a new process that sources the engine again. That is the
reference behaviour, and it is slow for a long replay. Three more entry
points run the same functions in ONE process. All three are
`elebake-binary.sh`; the other two names are files that set its mode.

| entry | mode | what it does | use it for |
|---|---|---|---|
| `elebake-binary.sh <db> <command...>` | interpret | runs the command; a terminal pinned to `sh` runs at once in a subshell | long replays, a dump into a fresh database, installed as the everyday `elebake` |
| `elebake-compile.sh <db> <command...>` | compile | writes ONE shell script to stdout; nothing acts | a script to read, to carry to another machine, to run later |
| `elebake-walkthrough.sh <db> <command...>` | walk | prints the whole tree down to the terminals' shell; nothing acts, the database is only read | seeing what a command would do, in seconds |

Each takes `batch <file>` in place of a command, so a whole dump can be
run, compiled or walked.

How it works: the binary sources `elebake.sh`, so every function and the
engine's `main` are functions of the one process. `"$ELEBAKE_CONTEXT_SCRIPT"`
is the word `main`; an emitted line is `eval`'d and calls the engine
again in place. `env NAME=value ...` in front of a line becomes a prefix
assignment. The pipeline of `process_arguments` is replaced by: resolve,
dispatch into a file, hand the emission on by its pin. The exit
arithmetic, fail-fast and keep-going are the engine's own
(`combine_exit_codes`), unchanged. The database must carry an
environment cache (`environment cache on`; `bootstrap` and `environment
init` write it).

The same command under each. The terminal at the end of the chain is

    _gate_claim_splice3() {
            line_insert_emit "$ELEBAKE_BASE/foundation/gates/$1/claims" "$3" "$2"
            emit_note "gate '$1': claim '$2' inserted at $3"
    }

**Walk.** Checks are answered now, against the database as it is; every
terminal prints its shell under a `# -- <function> <words>` line,
whatever its pin:

    $ sh elebake-walkthrough.sh /home/user/elv-guide/sand gate claim insert strictwatch ve 1
    # gate strictwatch exists
    # claim ve exists
    # -- _gate_claim_splice3 gate claim splice strictwatch ve 1
    { test 0 -gt 0 && head -n 0 '/home/user/elv-guide/sand/foundation/gates/strictwatch/claims'; printf '%s\n' 've'; tail -n +1 '/home/user/elv-guide/sand/foundation/gates/strictwatch/claims'; } > '/home/user/elv-guide/sand/foundation/gates/strictwatch/claims.new' && mv -f '/home/user/elv-guide/sand/foundation/gates/strictwatch/claims.new' '/home/user/elv-guide/sand/foundation/gates/strictwatch/claims'
    printf '%s\n' '# gate '\''strictwatch'\'': claim '\''ve'\'' inserted at 1' >&2

**Compile.** A terminal pinned to `sh` is written as a fragment in a
subshell. A check, a combinator whose one line is a `comment` or an
`error`, is not answered at compile time: it is written as a call, so
the script asks it when it runs, after the fragments before it acted.
The rest is expanded for the state the database has now:

    $ sh elebake-compile.sh /home/user/elv-guide/sand gate claim insert strictwatch ve 1
    #!/bin/sh
    # compiled by elebake-compile.sh from: gate claim insert strictwatch ve 1
    # database /home/user/elv-guide/sand, 2026-11-26T05:33:28Z
    ELEBAKE_BASE='/home/user/elv-guide/sand'; export ELEBAKE_BASE
    ELV_SOURCED=1; ELV_LIBDIR='<checkout>'; . '<checkout>/elebake-binary.sh'          # main: the checks below ask the database when they run
    ELEBAKE_BATCH_KEEP_GOING=0
    main 'gate' 'exists' 'strictwatch' || exit 1
    main 'claim' 'exists' 've' || exit 1
    # -- _gate_claim_splice3 gate claim splice strictwatch ve 1
    (
    { test 0 -gt 0 && head -n 0 '/home/user/elv-guide/sand/foundation/gates/strictwatch/claims'; ... ; } > '...claims.new' && mv -f '...claims.new' '...claims'
    printf '%s\n' '# gate '\''strictwatch'\'': claim '\''ve'\'' inserted at 1' >&2
    ) || exit 1

  The two decisions in between (`gate claim insert check`, `gate claim
  place`) do not appear: their one line was a rewrite, and the compiler
  followed it. The file `claims` was unchanged afterwards. Compiled and
  run on the same database, the script does what the interpreter does;
  a script is valid for the state it was compiled from.

**Interpret.** The same result as `elebake.sh`, in one process:

    $ sh elebake-binary.sh /home/user/elv-guide/sand gate claim insert strictwatch ve 1
    # gate 'strictwatch': claim 've' inserted at 1

  Measured in the sandbox: this call took 0.14 s, the same call through
  `elebake.sh` 0.69 s. A dump of 45 lines replayed into a fresh database
  took 5.1 s with `elebake.sh batch` and 1.1 s with `elebake-binary.sh
  <db> batch`; the two databases dumped identically afterwards.

`make install RUNNER=binary` installs the binary as `elebake`; the
default is `RUNNER=process`. What must hold for the binary is tested
where the engine is: `test_binary_runs_in_one_process` (a command,
fail-fast, keep-going, a nested batch, `env` as a function),
`test_compile_writes_the_script`, `test_walkthrough_shows_the_tree`
(unit suite). The architecture suite uses the walk itself: for every
batch it walks the tree and injects a failure at each node.
(`test_all_batch_error_propagation_hull`)

What follows for the one who writes functions:

- A check must be recognisable as one: its only lines are `comment` and
  `error`. That is how the compiler tells what to ask when the script
  runs from what to expand now.
- A batch line that redirects (`... > file`) is written into the script
  as it is and shown, not run, by the walk.

## 8 The environment

A variable is a file; line 1 is the value, the rest is its
documentation. Three layers, the first that has the file answers:

| layer | path | written by |
|---|---|---|
| local | `<db>/.env/local/<VAR>` | `setenv`, `setintp` |
| default | `<db>/.env/default/<VAR>` | `bootstrap`, `environment init <profile>` |
| template | `template/environment/<VAR>` | the checkout or package |

    $ elebake help env TERMINAL_INTERPRETER
    # Source: /home/user/elv-guide/sand/.env/default/ELEBAKE_TERMINAL_INTERPRETER (default)
    ELEBAKE_TERMINAL_INTERPRETER = cat

    Default interpreter for terminal functions (single underscore prefix: _).

    Terminal functions EMIT shell commands. The default interpreter 'cat'
    DISPLAYS those commands without executing them (safe by default): you see
    exactly what would run, then opt in by piping to a shell yourself.
    ...

- `getenv <VAR>` names the layer that answered; `printenv` lists the
  resolved environment; `unsetenv` removes the local file, so the
  default applies again.
- The resolved environment is cached (`# Cached 1260 variables`);
  `setenv` and `unsetenv` rebuild the cache, `environment refresh` does
  it inside a replay.
- **After a new version** run `elebake environment init minimal`: it
  refreshes `.env/default` from the profile and leaves `.env/local`
  alone.

      $ elebake environment init minimal
      # Installed minimal profile (environment cache invalidated)
      # Environment cache ENABLED
      # Cached 1260 variables

- A function reads a variable as a shell variable, at generation time,
  and documents it with an `@env` line in its help block
  (`test_help_env_documented`; `scripts/audit-env-docs.sh` lists what
  each function uses). `include/container.sh`:

      # @env     ELEBAKE_CONTAINERS  the containers and their order
      ...
      ___stage_measure1() {
              local c=""
              for c in $ELEBAKE_CONTAINERS; do
                      printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage measure list '$c' '$1'"
              done
      }

      $ elebake getenv ELEBAKE_CONTAINERS
      # Source: /home/user/elv-guide/sand/.env/default/ELEBAKE_CONTAINERS (default)
      loader earlboot elvbootd

- A variable no function reads is removed, with its file and its
  entries in the profile lists.

## 9 Generation time and run time

The function that generates reads the world: records, files, variables,
kenv, the checkout. It burns what it found into the text it prints. The
printed text reads the world only for what an earlier line of the same
text creates (a mountpoint after an import, a medium after a copy).

- Generating changes nothing. Every function is run against a read-only
  database and must neither fail nor write. (`test_readonly_database`)
- A fact that is missing at generation time is an error then, not a
  default discovered at run time; a device guard (`test -c`) is a
  generation-time check, the medium must be in when the command is
  generated.
- A check before an act returns the act or an error, as one combinator.
  The position of an insert is validated when generating, and the
  terminal receives a number that is known to fit
  (`include/foundation.sh`):

      __gate_claim_place3() {
              local n; n=$(grep -c "" "$ELEBAKE_BASE/foundation/gates/$1/claims" 2>/dev/null)
              if line_pos_ok "$3" "$(optional_get_or_else n '0')"; then
                      printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" gate claim splice '$1' '$2' '$3'"
              else
                      printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'gate claim insert: position $3 out of range (1..$((n + 1)))'"
              fi
      }

      $ elebake gate claim insert strictwatch ve 9
      # Error: gate claim insert: position 9 out of range (1..2)
      # failed: "$ELEBAKE_CONTEXT_SCRIPT" gate claim insert check 'strictwatch' 've' '9'

  The shell that `_gate_claim_splice3` emits (chapter 7) contains `head
  -n 0` and `tail -n +1`: the arithmetic was done by the generator, the
  emission carries constants.
- **A list is unrolled when generating**, one line per element; the
  emission carries no `for`, `while` or `until` over a list. Waiting for
  the world (a loop with a `sleep`) is the exception. (*by review*)
- **Effects that need closing** are batches of small terminals, each
  generated when its line is reached: `pool import`, the fail-fast core,
  then `tree close` and `pool export`, which must run even when the core
  failed (the keep-going pin of chapter 5).

## 10 Top-down: a new command

The method, shown on `gate claim insert <gate> <claim> <position>`.

1. **Write the task as a list, without conditions.** Three or four
   words per item, one verb: *check the gate*, *check the claim*,
   *refuse a listed claim*, *validate the position*, *splice the line*.
2. **Define the forms as a table before any code**, and strike what is
   redundant:

   | form | meaning |
   |---|---|
   | `gate claim add <gate> <claim>` | append; a claim already listed is a no-op |
   | `gate claim insert <gate> <claim> <position>` | place at a position; a claim already listed is refused |
   | `gate claim drop <gate> <claim>` | remove the reference |

   A copied body, a sentinel value on an argument's place, a `case` in
   the generator, or an arity that means another operation are signs
   that this table is missing (chapter 4).
3. **The class follows the output.** Five items in a fixed order: a
   batch. Each item that is a question: a combinator. The last: a
   terminal.
4. **Bundle the checks.** A check many commands share is one combinator
   that answers `comment` or `error` (`gate exists`, `claim exists`,
   `key name valid`); it stands at the head of every batch that needs
   it.
5. **Name from the vocabulary**: `check`, `ensure`, `exists`, `valid`,
   `write`, `record`, `append`, `splice`, `unlink`; no new words for
   old things.
6. **Write the bodies.** The batch is three lines (chapter 4). The two
   decisions that concern only this command are a chain; each rewrites
   to the next:

       __gate_claim_insert_check3() {
               if grep -qxF "$2" "$ELEBAKE_BASE/foundation/gates/$1/claims" 2>/dev/null; then
                       printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'gate claim insert: $2 already referenced by $1 (position is placement, not a move; drop first)'"
               else
                       printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" gate claim place '$1' '$2' '$3'"
               fi
       }

   then `__gate_claim_place3` (chapter 9), then the terminal
   `_gate_claim_splice3` (chapter 7).
7. **The help block** above each function (chapter 12): `@command` with
   `@summary` and `@group` for what the user types, `@internal` for the
   steps.
8. **The pin.** The new Act terminal gets its file
   `template/environment/ELEBAKE_INTERPRETER_gate_claim_splice`,

       sh
       # Act terminal: the claim line is inserted at a position. sh so it runs; the batch stops at a miss.

   and its name in `ELEBAKE_PROFILE_MINIMAL` and `ELEBAKE_PROFILE_ALL`.
9. **A record a command can create is a line the dump can write.** Add
   the replay line to the family's dump function, and the command to the
   integration fixture.
10. `make metadata`, then the test (chapter 14).

        $ elebake setintp gate_claim_insert cat
        $ elebake gate claim insert strictwatch ve 1
        "$ELEBAKE_CONTEXT_SCRIPT" gate exists 'strictwatch'
        "$ELEBAKE_CONTEXT_SCRIPT" claim exists 've'
        "$ELEBAKE_CONTEXT_SCRIPT" gate claim insert check 'strictwatch' 've' '1'
        $ elebake unsetintp gate_claim_insert
        $ elebake gate claim insert strictwatch ve 1
        # gate 'strictwatch': claim 've' inserted at 1
        $ elebake gate claim insert strictwatch ve 1
        # Error: gate claim insert: ve already referenced by strictwatch (position is placement, not a move; drop first)
        # failed: "$ELEBAKE_CONTEXT_SCRIPT" gate claim insert check 'strictwatch' 've' '1'

        # Batch execution stopped due to error (fail-fast mode)
        # Summary: 2 succeeded, 1 failed
        # Error: Command failed with exit 156

## 11 The techniques

**An enum is a word in the path.** Each variant is a word of the command
and has its own function; there is no `if` and no `case` on it. The
containers of a stage are such an enum (`include/container.sh`):
`stage measure list loader`, `stage measure list earlboot`, `stage
measure list elvbootd` are three functions. An unknown word names none
of them, so the call falls to the shorter stem with one argument more,
a combinator that writes the error line:

    __stage_measure_list2() {
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage measure list: no anchor for container $1 (ELEBAKE_CONTAINERS names it, elebake has no stage measure list $1)'"
    }

    $ elebake stage measure list tpm demo
    # Error: stage measure list: no anchor for container tpm (ELEBAKE_CONTAINERS names it, elebake has no stage measure list tpm)

The word stands before the arguments, because the resolver tells words
apart only there. That is why the user's order `stage measure <stage>
<container>` is turned round by a combinator that does nothing else:

    __stage_measure2() {
            printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage measure list '$2' '$1'"
    }

**The argument stack grows to the right.** Each step finds out one
detail and appends it; the next step receives it as its last argument
and needs no lookup of its own:

    __stage_measure_list_loader1() {
            local loc="$ELEBAKE_BASE/stage/$1/work/stand/efi/loader/local"
            if test -d "$loc"; then
                    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage measure list loader '$1' '$loc'"
            else
                    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage measure list loader: stage $1 has no worktree (stage checkout $1 <ref> first)'"
            fi
    }

    $ elebake stage measure demo loader
    # Error: stage measure list loader: stage demo has no worktree (stage checkout demo <ref> first)

`restore <dump>` is built the same way: the serial, the pinned key, the
signer and the signer's floor are read stage by stage, and the batch at
the end compares and acts on its arguments.

**An arity family: only the longest form works.** Every shorter form
writes only calls that carry its own words and arguments and more. It
never copies the body and never emits shell. The more is

- a definite value: `openpgp add <name> <keyid>` is `openpgp add <name>
  <keyid> ''` (`__openpgp_add2`, chapter 1);
- a detail found out now, as in `__stage_measure_list_loader1` above;
- each element, unrolled (below);
- or a word of an enum in the path.

The arity never selects another operation; a different operation gets
its own word (chapter 4, `insert`). The family has one `@command` block,
with the optional argument in brackets; the other forms are `@internal
arity-N sibling`. The exceptions are the variadic commands of the
machine: `error`, `log`, `help`, `complete`, `batch`. (*by review*; the
forms still to be brought under the rule are `stage ... show`, `stage
require`, `stage import`, `stage report` and `last`.)

**Optional means delegate, and the default is a useful value.** The form
without the argument determines the default and rewrites; it does not
answer with an error line where a sensible value exists. The empty
keyring home is GnuPG's own default, the keyring of whoever runs the
step. What belongs to one call is an argument, not a line in a record.

**Unrolling.** `stage measure <stage>` writes one line per container,
read from `ELEBAKE_CONTAINERS` when generating (`___stage_measure1`,
chapter 8):

    $ elebake setintp stage_measure1 cat
    $ elebake stage measure demo
    "$ELEBAKE_CONTEXT_SCRIPT" stage measure list 'loader' 'demo'
    "$ELEBAKE_CONTEXT_SCRIPT" stage measure list 'earlboot' 'demo'
    "$ELEBAKE_CONTEXT_SCRIPT" stage measure list 'elvbootd' 'demo'
    $ elebake unsetintp stage_measure1

A batch that finds nothing to unroll writes one `comment` line saying
so. `comment` is the neutral element: a no-op under `sh`, a reason under
`cat`, and a line in the trace.

**Inheriting and overriding.** One idea in two places, the nearer wins:
the pin of an arity over the family over the class (6); local over
default over template (8).

**Notes from acts.** A bare `# text` line in an Act terminal's emission
is a comment for `sh` and vanishes. An Act terminal reports with
`emit_note "..."`, which emits a `printf ... >&2` (`_gate_claim_splice3`,
`_gate_claim_append2`). Display terminals print their `#` lines plainly.
(`test_terminal_notes_reach_stderr`)

**Quoting.** A value that travels inside an emitted line and may contain
a quote or a parenthesis goes through `sq` (`__setintp2`, chapter 6).

## 12 Help is code

Every function has a block directly above it; the body carries no
comments, because the block is the place for them.
(`test_help_blocks_present`) `include/openpgp.sh`:

    #@help ___openpgp_add3
    # @command openpgp add <name> <keyid> [<gnupghome>]
    # @summary Register a GnuPG attest key: the name is a record name, the keyid is hex; then 'openpgp record'. The gnupghome names a keyring living elsewhere; without it the record carries the empty gnupghome, GnuPG's default -- the keyring of whoever runs the step (root signs a report, you verify a dump)
    # @group   keys
    # @param   name       record name (referenced by stage attest key)
    # @param   keyid      long key id (16 hex digits) or fingerprint
    # @param   gnupghome  GnuPG home holding the key (e.g. /root/secureboot/manifest/.gnupg); empty or left out: GnuPG's default
    # @example elebake openpgp add attest-v1 0123456789ABCDEF /root/secureboot/manifest/.gnupg
    # @see     stage attest key
    # @see     openpgp prerequisites
    #@end
    ___openpgp_add3() {
            ...
    }

and its sibling:

    #@help __openpgp_add2
    # @internal arity-2 sibling of 'openpgp add' (openpgp add <name> <keyid>): the keyring is GnuPG's default -- 'openpgp add <name> <keyid> ""', the empty gnupghome
    #@end

- A block is `@command` (with `@summary` and `@group`) or `@internal`
  with a sentence. Known tags only: `command summary group param option
  returns example see since defgroup order parent topic internal env
  completion defcompletion`. (`test_help_blocks_conform`)
- Every `@group` is defined, every `@see` names a command or group, no
  command path occurs twice. (`test_help_graph_resolves`) A variable is
  referenced with `@env`, not `@see`.
- A command marked `@internal` is absent from the overview; `help
  <command>` still shows it. It is a step of the engine, not a way to
  operate the tool: never give one to a user.
  (`test_help_internal_hidden`)
- The summary says what the function does in the terms of the chain:
  the checks, then the step it rewrites to. `help <command>`, `help
  <group>`, the manual and the shell completion are all rendered from
  these blocks:

      $ elebake help openpgp add
      elebake openpgp add <name> <keyid> [<gnupghome>]
        Register a GnuPG attest key: the name is a record name, the keyid is hex; then 'openpgp record'. ...

      Arguments:
        name       record name (referenced by stage attest key)
        ...

- `make man` writes `docs/elebake.8` and `docs/elvboot.8` from `help
  manual` of each harness (prose parts under `template/manual/<tool>/`),
  `make man-html` the HTML beside them; run them when a public block or a
  part changed.

## 13 Finding a fault

In this order; each step is cheaper than the next.

1. **The environment.** `getenv <VAR>` and `getintp <name>` name the
   layer that answers. Most surprises are a local override or a default
   that `environment init` has not refreshed.
2. **The command.** `setintp <name> cat`, type the command, read the
   emission, `unsetintp <name>`. Walk down the chain one function at a
   time, or let `elebake-walkthrough.sh` show the whole tree at once
   (chapter 7).
3. **The trace.** Every call writes
   `<db>/.log/<date>/<time>.<pid>_<function>.trace`, and every nested
   call appends to it, indented by `>  ` per level. A few kinds of lines
   answer nearly everything:

       >  | _batch2: Executing: "$ELEBAKE_CONTEXT_SCRIPT" key name valid 'manifest'
       >  | process_arguments: provided arguments 'key name valid manifest' resolve to function call: '__key_name_valid1 'manifest''
       >  | process_arguments: Interpreter resolved: head -n1 | xargs sh -c '[ "$0" = "--" ] || set -- "$0" "$@"; eval "p=$1"; shift; exec "$p" "$@"' --
       >  = process_arguments: --- input to interpreter ---
       "$ELEBAKE_CONTEXT_SCRIPT" comment 'key name manifest valid'
       ...
       > process_arguments: --- output from interpreter ---
       | process_arguments: producer exit code: 0
       | process_arguments: consumer exit code: 0
       | process_arguments: combined exit code: 0
       | process_arguments: final EXIT_BITS: 0.0

   Which function, which interpreter, what the function printed, what
   the interpreter answered (the output of `gpg`, `zpool`, `make` is
   here), and which side failed: the producer is the function, the
   consumer the interpreter. The function whose answer is traced above:

       __key_name_valid1() {
               local ok=yes
               case "$1" in ""|.|..|*[!A-Za-z0-9_.-]*) ok=no ;; esac
               if test "$ok" = yes; then
                       printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'key name $1 valid'"
               else
                       printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'invalid key name $1 ([A-Za-z0-9_.-])'"
               fi
       }

4. **The remains of a batch.** A failed batch keeps its lines and its
   record. `# Error: Command failed with exit 146` is slot 18:

       $ cat <db>/.tmp/batch.18
       "$ELEBAKE_CONTEXT_SCRIPT" gate exists 'strictwatch'
       "$ELEBAKE_CONTEXT_SCRIPT" claim exists 'strict'
       "$ELEBAKE_CONTEXT_SCRIPT" gate claim write 'strictwatch' 'strict'
       $ cat <db>/.tmp/batch-exits/18
       0|__gate_exists1 ''\''strictwatch'\'''|
       1|__claim_exists1 ''\''strict'\'''|

   One line per executed command: exit code, function, arguments. The
   third line never ran. A slot is overwritten when the ring of 64 comes
   round.

| symptom | cause | where it shows |
|---|---|---|
| a variable before the command has no effect | the environment is discarded | `getenv` names the layer |
| a command prints shell instead of acting | no executing pin: by design for pipeline commands; for bookkeeping a pin missing from the profile | trace: `Interpreter resolved: cat` |
| `setenv` reports nothing and changes nothing | a batch class default set to `cat` | trace of `setenv`: its lines under `cat` |
| a command stops on an unset variable after an update | defaults not refreshed | `environment init <profile>` |
| a new function is not found or not tested | `make metadata` not run | no `ANCHOR_STEM_` entry in `elebake.sh` |
| a batch stops and names an exit above 128 | a line failed | `.tmp/batch-exits/<code - 128>` |
| a pin set inside a batch file seems ignored on its own line | it is effective from the next command | `# Set ... (effective next command)` |
| a check failed and the act ran all the same | `ELEBAKE_BATCH_KEEP_GOING=1` reached the batch | `getenv ELEBAKE_BATCH_KEEP_GOING`; the pin of the batch above |
| the binary refuses a database | no environment cache | `environment cache on` |
| `sh: : Permission denied` under `sudo` | a family pin on a family of mixed classes | pin by arity (chapter 6) |

## 14 Testing

**Which suite for what.**

- `elebake-architecture-test.sh`: the rules of chapters 3, 5, 6, 9 and
  12 for every function, on a deliberately untidy database, with several
  argument variations each.
- `elebake-unit-test.sh`: one area per test: its emissions, its
  messages and its records in a sandbox database.
- `elebake-integration-test.sh`: stories over many commands. `restore`
  after `dump` is the identity (story 1), a second replay changes
  nothing (2), a bad line stops the replay (3), the foundation is
  accepted (4), dump and bundle travel apart (5), the rescue pair (6).

Doctrine: a test never touches a real interface, device or NVRAM.
`test_setup` pins every Act terminal the profile pins to `sudo` to
`cat`; its emission is analysed, never run.

**The shape of a unit test.**

    test_openpgp_add_variants() {
      test_header "openpgp add: without gnupghome is the empty gnupghome"
      test_setup
      run_elebake openpgp add plain 0123456789ABCDEF > /dev/null
      run_elebake openpgp add homed FEDCBA9876543210 /nonexistent/gnupg > /dev/null
      ...
      local out; out=$(run_elebake openpgp dump)
      if printf '%s\n' "$out" | grep -q "openpgp add 'plain' '0123456789ABCDEF' ''\$" \
         && printf '%s\n' "$out" | grep -q "openpgp add 'homed' 'FEDCBA9876543210' '/nonexistent/gnupg'"; then
        pass "openpgp dump replays the record with its gnupghome, empty or named"
      else
        fail "openpgp dump replay lines wrong: $out"
      fi
    }

`test_setup` bootstraps a fresh database, `run_elebake` calls the tool
in it (`run_elvboot` the report harness), `pass` and `fail` count. A new
test is registered with `should_run_test test_<name>` at the end of the
file. The function this test reads, `include/openpgp.sh`:

    ___openpgp_dump0() {
            local rec="" n=0
            for rec in "$ELEBAKE_BASE"/openpgp/*/; do
                    test -d "$rec" || continue
                    n=$((n + 1))
                    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" openpgp add '$(basename "$rec")' '$(head -n1 "$rec/keyid" 2>/dev/null)' $(rebase_db_path "$(head -n1 "$rec/gnupghome" 2>/dev/null)")"
                    backend_dump_extra_lines openpgp "$(basename "$rec")" keyid gnupghome
            done
            test "$n" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'no openpgp keys to dump'"
    }

**The rules.**

- Change the sandbox only through the API: a pin with `setintp`, a
  variable with `setenv`, a record with the command that owns it. By
  hand only what no API can produce: a database broken on purpose, a
  build artefact, a throwaway key.
- Before calling an Act terminal that would touch the machine, pin it
  to `cat` through the API and check with `getintp` that it is.
- Read a plan by pinning the batch concerned to `cat` by its name,
  never the class.
- Assert on the emission and on the records, not on a count of lines
  alone; a count is a number every new step changes.
- The sandbox of a red test stays and its path is printed.
- No working notes in the repository. (`test_repo_no_working_notes`,
  unit suite)

**Calling.**

    sh elebake-unit-test.sh --maxprocs 1 minimal false test_openpgp_add_variants
    sh elebake-architecture-test.sh --maxprocs 1 minimal false test_help_graph_resolves
    sh elebake-architecture-test.sh --maxprocs 1 minimal false test_terminal_function:gate_claim_splice3
    sh elebake-architecture-test.sh --maxprocs 1 minimal false test_combinator_function:gate_claim_place3
    sh elebake-architecture-test.sh --maxprocs 1 minimal false test_batch_combinator_function:gate_claim_insert3
    sh elebake-integration-test.sh --maxprocs 1 1

Profile and keep (`false`, or `true` to keep the databases) come first,
then the names; the per-function jobs take the function's name without
its underscores. The integration suite takes story numbers. Without
names the whole suite runs. Read the summary at the end, not the exit
code alone; send the output to a file. `make archtest`, `make unittest`,
`make inttest` and `make test` run the full suites in parallel.

**Which change needs which test.**

| change | test |
|---|---|
| new or renamed function | `make metadata`; the per-function job of its class, `test_readonly_one:<name>:<class>` |
| new command for the user | a unit test of its emission and of its error lines |
| new word of an enum | unit: the word, and an unknown word reaching the fallback |
| new arity of a family | unit: the short form's rewrite and the record it leaves |
| new Act terminal | unit: its emission under `cat`; `test_profile_template_bijection`, `test_terminal_notes_reach_stderr` |
| new step in a batch | the unit tests that read that plan; `test_batch_combinator_transitive_hull:<name>`, `test_batch_combinator_keep_going_precise:<name>` |
| new or removed variable | `test_help_env_documented`, `test_profile_template_bijection` |
| changed help block | `test_help_blocks_conform`, `test_help_graph_resolves`; `make man` |
| new record or dump line | unit: the dump line; integration stories 1 and 2 (add the command to the fixture) |
| change in the engine or the runners | `test_binary_runs_in_one_process`, `test_compile_writes_the_script`, `test_walkthrough_shows_the_tree`, `test_batch_error_propagation`, `test_pin_resolved_from_store` |

**Duration.** A single test takes seconds to a few minutes. In the last
full run (`--maxprocs 4`) the architecture suite took 3 h 58 min for
4638 assertions and the unit suite 33 min for 565: single tests while
working, the full suites overnight.

## 15 Before the commit

1. `make metadata` if a function was added, renamed or removed.
2. `make check` (syntax of the scripts, the modules, the suites).
3. The unit tests of the area you touched.
4. The architecture jobs for your functions and the named rules of
   chapter 14's table.
5. `git diff`: no comments in bodies, no copied body, no new helper, no
   bare `#` line in an Act terminal. What an Act terminal says, it says
   like this (`include/openpgp.sh`):

       _openpgp_prerequisites0() {
               emit_note "openpgp prerequisites (detached GPG signature)"
               printf '%s\n' "command -v gpg >/dev/null 2>&1 || { printf '# Error: gpg not installed (pkg install gnupg)\\n' >&2; exit 1; }"
               printf '%s\n' "printf '# prerequisites ok: openpgp\\n' >&2"
       }

6. `make man` and `make man-html` if a public help block or a variable
   changed.
7. A new `.sh` file carries the SPDX line and the copyright.
   (`test_license_headers_present`)
8. Commit the generated tables and documents with the change.
9. The full suites overnight before a package goes onto a machine.

## 16 What is particular to elvboot

- **Shown by default.** The tool compiles a boot trust chain; what
  signs, writes an ESP or touches NVRAM is printed and run by the owner.
  A missing pin on a pipeline command is therefore the intended state,
  not a defect; a missing pin on bookkeeping is.
- **Two harnesses, one engine.** `elvboot.sh` sources `elebake.sh` and
  replaces the tables with its own vocabulary (`include/report.sh`):
  the report over the kept boots of a stage. The same database, pins
  and templates; the stage vocabulary is not reachable from there.
  `make metadata` writes both tables. A report command is a batch like
  any other:

      ___report1() {
              printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" report stage exists '$1'"
              printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" report render '$1' all -"
      }

- **Three runners.** The process runner is the reference; the binary,
  the compiler and the walk (chapter 7) must behave like it, and the
  unit suite holds them to it.
- **Generated containers.** The loader is a C container; earlboot and
  elvbootd are sh containers whose catalogs (measurements, actions,
  firing predicates) live in the FreeBSD checkout a stage points to.
  elebake reads the catalogs at generation time and composes the
  referenced functions with the stage's bindings into one script per
  artifact (`stage earlboot mk`, `stage elvbootd mk`); nothing is looked
  up at run time that elebake already knew. A catalog listing is
  unrolled from the source file itself (`include/container.sh`):

      ___stage_measure_list_earlboot2() {
              local nm=""
              printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" catalog title '$1' earlboot measure 'earlboot/measure.sh'"
              for nm in $(sed -n 's/^\([a-z_0-9]*\)().*/\1/p' "$2/earlboot/measure.sh" 2>/dev/null); do
                      printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" catalog doc '$2/earlboot/measure.sh' '$nm'"
              done
      }

  A new container is a word in `ELEBAKE_CONTAINERS` and its three
  listing families; without them the fallback of chapter 11 says so.
- **The dump is the database.** `dump` prints the commands that rebuild
  every record, in an order that replays, framed by an environment
  prologue and epilogue:

      $ elebake dump
      # elebake database dump
      # Version: 2
      # Serial: 1
      # Strategy: complete
      # Profile: minimal
      ...
      "$ELEBAKE_CONTEXT_SCRIPT" openpgp add 'manifest' '0123456789ABCDEF' ''
      "$ELEBAKE_CONTEXT_SCRIPT" expectation add 'strict-on' 'byte' 'StrictActive' '1'
      "$ELEBAKE_CONTEXT_SCRIPT" claim add 'strict' 'measure_strict' '-' 'strict.active' 'strict-on'
      "$ELEBAKE_CONTEXT_SCRIPT" gate add 'strictwatch'
      "$ELEBAKE_CONTEXT_SCRIPT" gate claim add 'strictwatch' 've'
      "$ELEBAKE_CONTEXT_SCRIPT" gate claim add 'strictwatch' 'strict'
      "$ELEBAKE_CONTEXT_SCRIPT" stage add 'demo'
      ...

  The logic lives in the dump, which knows the source; the import
  commands reproduce base elements without logic. The dump writes the
  longest form of every family, so a replay asks no defaults, and it
  writes order as order: the two `gate claim add` lines above rebuild a
  gate whose first claim was placed with `insert`. `restore` refuses at
  generation time what is not admissible (unsigned, signed by another
  key than the pinned one, a serial below the signer's floor) and
  replays fail-fast; a replay is idempotent.
- **Keys stay where they are.** A key record holds paths, URIs and
  public material only; the signing happens in the emitted shell, by
  whoever runs it. A function never reads private material at
  generation time.
- **Further reading.** [ARCHITECTURE.md](ARCHITECTURE.md) for the
  database layout and the dump contract, [TUTORIAL.md](TUTORIAL.md) for
  the tool in use, [ARSENAL.md](ARSENAL.md) for what the generated
  containers can measure and do.
