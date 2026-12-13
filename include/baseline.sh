#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# elebake baseline - the per-stage VALUES the signed loader is built with.
#
# Three record families, all per stage, all dumb stores, all replayed by
# the dump:
#
#   baselines/<MACRO>   "<type> <value>": one -D macro the loader sources
#                       consume -- windows (int), lists and passphrase
#                       hashes (string), learned digests (digest). The
#                       gate SLOTS name these macros (gate add); this is
#                       where the values come from. site mk renders them.
#   disks               the internal GELI partitions (nda0p1 ...) whose
#                       metadata sectors and partition tables the loader
#                       measures; site mk hashes them from userland into
#                       LOADER_TRUST_GELI_PARTS / _GELI_DIGEST / _GPT_DIGEST.
#   witness/<name>      "<partition>": a GELI container the loader reads but
#                       never opens (the rescue card, the quarantine); its
#                       four ZFS vdev labels and its GELI metadata sector,
#                       hashed in the ciphertext, witness that nothing was
#                       written into it since the rollout. stage witness
#                       measure takes the hash as root and keeps a receipt
#                       (witness-receipts/<name>: UTC, GPT uuid, medium --
#                       the sha256 of the GELI metadata sector, what tells
#                       two dd-cloned cards apart -- and digest; an
#                       observation, not in the dump); stage witness conf
#                       writes the last receipts as kenv records
#                       (loader.trust.inventory.witnesses, .witness.<name>.
#                       guid/medium/digest), loaderconf mk puts them into
#                       loader.trust.conf: a rollout is no rebuild.
#   kenv/<key>          loader.trust.* kenv values the bound actions read
#                       at boot (question, salt, rescue root, deadline ...);
#                       loaderconf mk writes them into boot/loader.trust.conf,
#                       the require chain says which are mandatory.
#
# Top down like the arsenal: add is a batch (the stage exists, then the write
# chain: there already? unchanged or refused : valid? record : error), drop is
# exists + erase, show is exists + a text terminal. Measuring (site mk disks,
# baseline learn) happens when the batch RUNS: the terminals print the
# commands, the generator never reads a device or the kenv. Every yes/no
# question is asked in the combinator that rewrites on its answer; the leaf
# parser is template/awk/action-leafs.awk.

BASELINE_TYPES="digest string int"

#@help __stage_baseline_fields_valid3
# @command stage baseline fields valid <MACRO> <type> <value>
# @summary The fields of a 'stage baseline add' carry no single quote: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage baseline add
#@end
__stage_baseline_fields_valid3() {
        local all="$1 $2 $3"
        if test "${all%%*\'*}" = "$all"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'baseline fields without single quotes'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage baseline add: a field carries a single quote: $1'"
        fi
}

#@help __stage_baseline_add4
# @command stage baseline add <stage> <MACRO> <digest|string|int> <value>
# @summary Store one build-provided value of the stage: a LOADER_TRUST_* macro the loader sources consume, rendered into site.mk by 'stage site mk' (digest: 64 hex -> byte list; string: C string; int: bare). Immutable: an identical re-add is a no-op, a differing one is refused (drop first). This is where gate slots (gate add) and provider windows get their values; the dump replays every record. A secret (*_SECRET, *_DURESS, *_SALT) is named, not given: the last argument is then the <basename> under which 'secret add' kept it
# @group   provisioning
# @secret  the value of a secret macro: .tmp/secret/<basename> (secret add) -> stage/<stage>/baselines/<MACRO> (0600), moved by the running script; the kept file goes
# @example elebake stage baseline add daily-v1 LOADER_TRUST_TIME_BOOT_MAX_MS int 90000
# @see     stage baseline learn
# @see     stage site mk
# @see     gate add
# @see     secret add
#@end
__stage_baseline_add4() {
        if secret_baseline "$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline secret add $(sq "$1") $(sq "$2") $(sq "$3") $(sq "$4")"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline value add $(sq "$1") $(sq "$2") $(sq "$3") $(sq "$4")"
        fi
}

#@help ___stage_baseline_value_add4
# @command stage baseline value add <stage> <MACRO> <digest|string|int> <value>
# @summary The way of 'stage baseline add' for a public macro: it names no secret, the fields fit, the stage exists; then the record is written, or found unchanged
# @group   provisioning
# @internal
# @see     stage baseline add
#@end
___stage_baseline_value_add4() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline public $(sq "$2")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline fields valid '$2' '$3' $(sq "$4")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline write '$1' '$2' '$3' $(sq "$4")"
}

#@help __stage_baseline_public1
# @command stage baseline public <MACRO>
# @summary The macro names no secret (not *_SECRET, *_DURESS, *_SALT): a comment line, else an error line -- a secret never travels as an argument; it is named (secret add), typed hidden, or made where it is stored
# @group   provisioning
# @internal
# @see     stage baseline add
# @see     stage baseline secret add
#@end
__stage_baseline_public1() {
        if secret_baseline "$1"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage baseline add: $1 is a secret and never travels as an argument (trace, ps, history) -- secret add <basename>, then stage baseline add <stage> $1 <type> <basename> | stage baseline random <stage> $1 <bytes> | stage baseline prompt <stage> $1'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'baseline $1 names no secret'"
        fi
}

#@help __stage_baseline_name_valid1
# @command stage baseline name valid <MACRO>
# @summary The macro is LOADER_TRUST_<NAME> (A-Z, 0-9, _): a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage baseline secret add
# @see     stage baseline random
# @see     stage baseline prompt
#@end
__stage_baseline_name_valid1() {
        if printf '%s\n' "$1" | grep -qx 'LOADER_TRUST_[A-Z0-9_]*'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'baseline macro $1 named'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage baseline: macro must be LOADER_TRUST_<NAME>: $1'"
        fi
}

#@help __secret_file_private1
# @command secret file private <file>
# @summary The file that carries a secret is an absolute path, readable, and readable by its owner only (mode ?00): a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage baseline secret add
# @see     answer file add
#@end
__secret_file_private1() {
        if test "${1#/}" != "$1" && test "${1%%*\'*}" = "$1" && test -f "$1" && test -r "$1" && stat -f %Lp "$1" | grep -qx ".00"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'file $1 readable by its owner only'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'a file that carries a secret is named by its absolute path and readable by its owner only (chmod 0600): $(printf '%s' "$1" | tr -d "'")'"
        fi
}

#@help ___secret_add1
# @command secret add <basename>
# @summary The one way a secret enters by hand: ONE line read from stdin -- typed on the terminal with echo off, or redirected from a file of yours ('< file') -- is kept as .tmp/secret/<basename> of the database (directory 0700, file 0600). The commands that store a secret take this <basename> in the place of the value (stage baseline add, stage kenv add, answer hash add, expectation secret add): a running script moves the line into the record and the kept file goes; one that no command takes is removed after ELEBAKE_SECRET_LIFETIME minutes (secret prune, the first step here). The value is in no argument, no trace and no output. Do not write the value into the command line that feeds stdin (printf '...' | elebake secret add: the history of your shell keeps it)
# @group   provisioning
# @secret  the value: stdin (terminal with echo off, or a file) -> .tmp/secret/<basename> (0600), read by the generator -- the one function that reads a secret; the command that takes the name moves it on and removes the file
# @example elebake secret add word < /home/me/.elebake/db/.ram/word
# @see     secret drop
# @see     secret list
# @see     secret prune
# @see     stage baseline add
# @see     stage kenv add
# @see     answer hash add
# @see     expectation secret add
#@end
___secret_add1() {
        secret_read "$1"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret prune"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret name valid $(sq "$1")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret place $(sq "$1")"
}

#@help ___secret_list0
# @command secret list
# @summary The kept secrets that wait for a command: first 'secret prune', then one line per secret, its name and its age in minutes -- never the value
# @group   provisioning
# @example elebake secret list
# @see     secret add
# @see     secret prune
#@end
___secret_list0() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret prune"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret show"
}

#@help _secret_show0
# @command secret show
# @summary Print one line per kept secret of .tmp/secret: '<basename> <minutes>m', the age from the file's modification time; the files are not opened. No secret kept is a comment line
# @group   provisioning
# @internal
# @see     secret list
#@end
_secret_show0() {
        local f="" now="" n=0
        now=$(date +%s)
        for f in "$ELEBAKE_BASE"/.tmp/secret/*; do
                test -f "$f" || continue
                printf '%s %sm\n' "${f##*/}" "$(( (now - $(stat -f %m "$f")) / 60 ))"
                n=$((n + 1))
        done
        test "$n" -gt 0 || printf '%s\n' '# no secret kept'
}

#@help ___secret_prune0
# @command secret prune
# @summary Remove every kept secret older than ELEBAKE_SECRET_LIFETIME minutes: a secret that no command took does not lie in the database for good. 'secret add' and 'secret list' begin with it
# @group   provisioning
# @env     ELEBAKE_SECRET_LIFETIME  the minutes a kept secret may wait
# @example elebake secret prune
# @see     secret add
# @see     secret list
#@end
___secret_prune0() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret lifetime valid"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret expire"
}

#@help __secret_lifetime_valid0
# @command secret lifetime valid
# @summary ELEBAKE_SECRET_LIFETIME is a number of minutes (1..99999): a comment line, else an error line
# @group   provisioning
# @internal
# @env     ELEBAKE_SECRET_LIFETIME  the minutes a kept secret may wait
# @see     secret prune
#@end
__secret_lifetime_valid0() {
        if printf '%s\n' "$ELEBAKE_SECRET_LIFETIME" | grep -qx '[1-9][0-9]\{0,4\}'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'a kept secret waits $ELEBAKE_SECRET_LIFETIME minutes at most'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'secret prune: ELEBAKE_SECRET_LIFETIME is a number of minutes (1..99999)'"
        fi
}

#@help _secret_expire0
# @command secret expire
# @summary Act terminal: find under .tmp/secret every file older than ELEBAKE_SECRET_LIFETIME minutes, remove it and name it in a note (the name, never the content)
# @group   provisioning
# @internal
# @env     ELEBAKE_SECRET_LIFETIME  the minutes a kept secret may wait
# @secret  the kept values past their time: removed by the running script, not read
# @see     secret prune
#@end
_secret_expire0() {
        cat <<EOF
if [ -d '$ELEBAKE_BASE/.tmp/secret' ]; then find '$ELEBAKE_BASE/.tmp/secret' -type f -mmin +'$ELEBAKE_SECRET_LIFETIME' -print -exec rm -f {} + | sed 's|.*/|# secret past its time ($ELEBAKE_SECRET_LIFETIME minutes), removed: |' >&2; fi
EOF
}

#@help __secret_name_valid1
# @command secret name valid <basename>
# @summary The name of a kept secret is letters, digits, _ . - and does not begin with a dot: a comment line, else an error line
# @group   provisioning
# @internal
# @see     secret add
#@end
__secret_name_valid1() {
        if secret_name "$1"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'secret $1 named'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'secret: the name is letters, digits, _ . - and does not begin with a dot'"
        fi
}

#@help _secret_place1
# @command secret place <basename>
# @summary Act terminal: the line 'secret add' read (.tmp/secret/.incoming) becomes .tmp/secret/<basename>, replacing an older one of that name; nothing read is an error and exit 1
# @group   provisioning
# @internal
# @secret  the value: .tmp/secret/.incoming -> .tmp/secret/<basename> (0600), a rename inside the running script
# @see     secret add
#@end
_secret_place1() {
        cat <<EOF
if [ -s '$ELEBAKE_BASE/.tmp/secret/.incoming' ]; then mv -f '$ELEBAKE_BASE/.tmp/secret/.incoming' '$ELEBAKE_BASE/.tmp/secret/$1' || exit 1; printf '%s\\n' '# secret $1 kept (.tmp/secret/$1, 0600) until a command takes it or secret drop removes it' >&2
else rm -f '$ELEBAKE_BASE/.tmp/secret/.incoming'; printf '# Error: %s\\n' 'secret add: nothing read from stdin -- nothing kept' >&2; exit 1; fi
EOF
}

#@help ___secret_drop1
# @command secret drop <basename>
# @summary Remove a kept secret that no command took (and what an interrupted 'secret add' left): the name is valid, then the file goes
# @group   provisioning
# @example elebake secret drop word
# @see     secret add
#@end
___secret_drop1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret name valid $(sq "$1")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret erase $(sq "$1")"
}

#@help _secret_erase1
# @command secret erase <basename>
# @summary Act terminal: rm -f of .tmp/secret/<basename> and of .tmp/secret/.incoming
# @group   provisioning
# @internal
# @secret  the value: the kept file is removed
# @see     secret drop
#@end
_secret_erase1() {
        printf '%s\n' "rm -f '$ELEBAKE_BASE/.tmp/secret/$1' '$ELEBAKE_BASE/.tmp/secret/.incoming'"
}

#@help __secret_exists1
# @command secret exists <basename>
# @summary The secret is at hand: the name is valid and .tmp/secret/<basename> holds a line: a comment line, else an error line (secret add first)
# @group   provisioning
# @internal
# @see     secret add
#@end
__secret_exists1() {
        if secret_name "$1" && test -s "$ELEBAKE_BASE/.tmp/secret/$1"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'secret $1 at hand'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'no such secret at hand -- secret add <basename> first (one line from stdin: typed hidden, or < file)'"
        fi
}

#@help ___stage_baseline_secret_add4
# @command stage baseline secret add <stage> <MACRO> <digest|string|int> <basename>
# @summary The way of 'stage baseline add' for a secret macro: the macro is named, the stage exists, the secret <basename> is at hand (secret add); then the running script moves its line into the record as '<type> <value>' -- or finds the record unchanged -- and the kept file goes
# @group   provisioning
# @internal
# @secret  the value: .tmp/secret/<basename> -> stage/<stage>/baselines/<MACRO> (0600), moved by the running script; the kept file is removed
# @see     stage baseline add
# @see     secret add
#@end
___stage_baseline_secret_add4() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline name valid '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret exists $(sq "$4")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline secret write '$1' '$2' $(sq "$3") '$4'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret drop '$4'"
}

#@help __stage_baseline_secret_write4
# @command stage baseline secret write <stage> <MACRO> <digest|string|int> <basename>
# @summary The record is there already: rewrite to 'stage baseline secret same', else to 'stage baseline secret record'
# @group   provisioning
# @internal
# @see     stage baseline secret add
#@end
__stage_baseline_secret_write4() {
        if test -f "$ELEBAKE_BASE/stage/$1/baselines/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline secret same '$1' '$2' $(sq "$3") '$4'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline secret record '$1' '$2' $(sq "$3") '$4'"
        fi
}

#@help _stage_baseline_secret_same4
# @command stage baseline secret same <stage> <MACRO> <digest|string|int> <basename>
# @summary Act terminal: the script that compares '<type> <line of the kept secret>' with the record -- identical is a note (unchanged), different an error and exit 1 (baselines are immutable, drop first). The lines stay in the script
# @group   provisioning
# @internal
# @secret  the value: read by the running script from .tmp/secret/<basename> and from the record, compared there, printed nowhere
# @see     stage baseline secret add
#@end
_stage_baseline_secret_same4() {
        cat <<EOF
a=""; b=""; IFS= read -r a < '$ELEBAKE_BASE/.tmp/secret/$4' || :; IFS= read -r b < '$ELEBAKE_BASE/stage/$1/baselines/$2' || :
if [ -n "\$a" ] && [ "$3 \$a" = "\$b" ]; then unset a b; printf '%s\\n' '# baseline $2 of $1 already recorded (unchanged)' >&2
else unset a b; printf '# Error: %s\\n' 'stage baseline add: $2 of $1 exists with a different value (immutable; stage baseline drop first)' >&2; exit 1; fi
EOF
}

#@help _stage_baseline_secret_record4
# @command stage baseline secret record <stage> <MACRO> <digest|string|int> <basename>
# @summary Act terminal: the script that reads the line of the kept secret, checks it against the type (digest: 64 hex; int: digits; string: no quotes, spaces or backslashes) and writes '<type> <value>' as baselines/<MACRO> of the stage, directory 0700, file 0600 (umask 077 before the write); a line that does not fit is an error and exit 1, nothing written
# @group   provisioning
# @internal
# @secret  the value: .tmp/secret/<basename> -> stage/<stage>/baselines/<MACRO>, by the running script (shell builtins only: no process sees it as an argument)
# @see     stage baseline secret add
#@end
_stage_baseline_secret_record4() {
        cat <<EOF
umask 077
v=""; IFS= read -r v < '$ELEBAKE_BASE/.tmp/secret/$4' || :
t='$3'; ok=yes
case "\$v" in ''|*[\\"\\'\\\\\\ ]*) ok=no ;; esac
case "\$t" in
digest) case "\$v" in *[!0-9a-f]*) ok=no ;; esac; [ "\${#v}" -eq 64 ] || ok=no ;;
int) case "\$v" in *[!0-9]*) ok=no ;; esac ;;
string) ;;
*) ok=no ;;
esac
if [ "\$ok" != yes ]; then unset t v; printf '# Error: %s\\n' 'stage baseline add: the secret $4 does not fit the type $3 (digest 64 hex, int digits, no quotes/spaces/backslashes)' >&2; exit 1; fi
$MODIFY_DIR_CREATE '$ELEBAKE_BASE/stage/$1/baselines' && $MODIFY_FILE_PERMS 0700 '$ELEBAKE_BASE/stage/$1/baselines' && printf '%s %s\\n' "\$t" "\$v" > '$ELEBAKE_BASE/stage/$1/baselines/$2' && $MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/stage/$1/baselines/$2' || { unset t v; printf '# Error: %s\\n' 'stage baseline add: cannot write $2 of $1' >&2; exit 1; }
printf '%s\\n' "# baseline $2 of $1: \$t (site mk renders it; rebuild + sign + deploy to arm it)" >&2; unset t v
EOF
}

#@help ___stage_baseline_random3
# @command stage baseline random <stage> <MACRO> <bytes>
# @summary Make a secret where it is stored: <bytes> random bytes (8..64) from openssl rand, as hex, become the string baseline <MACRO> of the stage -- written by the running script straight into the record. Nobody types the value and no command line, trace or history carries it. For the secrets that are random by nature: LOADER_TRUST_RECORD_SALT (16 bytes), LOADER_TRUST_WORD_SECRET (32 bytes). Immutable: an existing record is refused (drop first)
# @group   provisioning
# @secret  the value: made by the running script (openssl rand) -> stage/<stage>/baselines/<MACRO> (0600); it exists nowhere else
# @example elebake stage baseline random daily-v1 LOADER_TRUST_RECORD_SALT 16
# @see     stage baseline secret add
# @see     stage baseline prompt
#@end
___stage_baseline_random3() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline name valid '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret random bytes valid $(sq "$3")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline absent '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline random record '$1' '$2' '$3'"
}

#@help __secret_random_bytes_valid1
# @command secret random bytes valid <bytes>
# @summary The count is a number from 8 to 64: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage baseline random
# @see     stage kenv random
#@end
__secret_random_bytes_valid1() {
        if printf '%s\n' "$1" | grep -qx '[0-9]\{1,2\}' && test "$1" -ge 8 && test "$1" -le 64; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment '$1 random bytes'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'random: bytes must be a number from 8 to 64'"
        fi
}

#@help __stage_baseline_absent2
# @command stage baseline absent <stage> <MACRO>
# @summary The stage has no such baseline record yet: a comment line, else an error line (immutable; drop first)
# @group   provisioning
# @internal
# @see     stage baseline random
#@end
__stage_baseline_absent2() {
        if test -e "$ELEBAKE_BASE/stage/$1/baselines/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage baseline: $2 of $1 exists (immutable; stage baseline drop first)'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'no baseline $2 of $1 yet'"
        fi
}

#@help _stage_baseline_random_record3
# @command stage baseline random record <stage> <MACRO> <bytes>
# @summary Act terminal: the script that writes 'string <hex of the random bytes>' as baselines/<MACRO> of the stage, directory 0700, file 0600 (umask 077 before the write); a failed openssl is an error and exit 1, the record removed
# @group   provisioning
# @internal
# @secret  the value: openssl rand -> shell builtin printf -> the record; no argument, no output
# @see     stage baseline random
#@end
_stage_baseline_random_record3() {
        cat <<EOF
umask 077
$MODIFY_DIR_CREATE '$ELEBAKE_BASE/stage/$1/baselines' && $MODIFY_FILE_PERMS 0700 '$ELEBAKE_BASE/stage/$1/baselines' || exit 1
v=\$(openssl rand -hex '$3') && [ "\${#v}" -eq "\$(($3 * 2))" ] && printf 'string %s\\n' "\$v" > '$ELEBAKE_BASE/stage/$1/baselines/$2' && $MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/stage/$1/baselines/$2' || { unset v; rm -f '$ELEBAKE_BASE/stage/$1/baselines/$2'; printf '# Error: %s\\n' 'stage baseline random: no random bytes for $2 of $1 -- nothing recorded' >&2; exit 1; }
unset v; printf '%s\\n' '# baseline $2 of $1: string, $3 random bytes (site mk renders it; rebuild + sign + deploy to arm it)' >&2
EOF
}

#@help __stage_baseline_write4
# @command stage baseline write <stage> <MACRO> <type> <value>
# @summary The record is there already: rewrite to 'stage baseline rewrite', else to 'stage baseline store'
# @group   provisioning
# @internal
# @see     stage baseline add
#@end
__stage_baseline_write4() {
        if test -f "$ELEBAKE_BASE/stage/$1/baselines/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline rewrite '$1' '$2' '$3' '$4'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline store '$1' '$2' '$3' '$4'"
        fi
}

#@help __stage_baseline_rewrite4
# @command stage baseline rewrite <stage> <MACRO> <type> <value>
# @summary An existing record with the identical 'type value' is a no-op (a comment line); a different one is refused -- baselines are immutable, drop first
# @group   provisioning
# @internal
# @see     stage baseline add
#@end
__stage_baseline_rewrite4() {
        if test "$(cat "$ELEBAKE_BASE/stage/$1/baselines/$2" 2>/dev/null)" = "$3 $4"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" note 'baseline $2 of $1 already recorded (unchanged)'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage baseline add: $2 of $1 exists with a different value (immutable; stage baseline drop first)'"
        fi
}

#@help __stage_baseline_store4
# @command stage baseline store <stage> <MACRO> <type> <value>
# @summary The macro is LOADER_TRUST_<NAME>, the type one of digest, string, int, and the value fits the type (digest: 64 hex; int: digits; no quotes, spaces or backslashes): rewrite to 'stage baseline record', else an error line
# @group   provisioning
# @internal
# @see     stage baseline add
#@end
__stage_baseline_store4() {
        if test "${2#LOADER_TRUST_}" != "$2" && test "${2%%*[!A-Z0-9_]*}" = "$2" && test -n "$4" && ! printf '%s\n' "$4" | grep -q "[\"'\\\\ ]" && printf '%s\n' "$3 $4" | grep -qxE 'digest [0-9a-f]{64}|int [0-9]+|string .+'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline record '$1' '$2' '$3' '$4'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage baseline add: macro must be LOADER_TRUST_<NAME>, the type digest|string|int, and the value does not fit otherwise (digest 64 hex, int digits, no quotes/spaces/backslashes): $2 $3 $4'"
        fi
}

#@help _stage_baseline_record4
# @command stage baseline record <stage> <MACRO> <type> <value>
# @summary Act terminal: write baselines/<MACRO> ('type value') of the stage, directory 0700, file 0600
# @group   provisioning
# @internal
# @see     stage baseline add
#@end
_stage_baseline_record4() {
        printf '%s\n' "$MODIFY_DIR_CREATE '$ELEBAKE_BASE/stage/$1/baselines'"
        printf '%s\n' "$MODIFY_FILE_PERMS 0700 '$ELEBAKE_BASE/stage/$1/baselines'"
        printf '%s\n' "printf '%s\\n' '$3 $4' > '$ELEBAKE_BASE/stage/$1/baselines/$2'"
        printf '%s\n' "$MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/stage/$1/baselines/$2'"
        emit_note "baseline $2 of $1: $3 (site mk renders it; rebuild + sign + deploy to arm it)"
}

#@help ___stage_baseline_drop2
# @command stage baseline drop <stage> <MACRO>
# @summary Remove one build-provided value of the stage: the stage and the record exist, then it is erased
# @group   provisioning
# @example elebake stage baseline drop daily-v1 LOADER_TRUST_TIME_BOOT_MAX_MS
# @see     stage baseline add
#@end
___stage_baseline_drop2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline exists '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline erase '$1' '$2'"
}

#@help __stage_baseline_exists2
# @command stage baseline exists <stage> <MACRO>
# @summary The baseline record of the stage is there: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage baseline drop
#@end
__stage_baseline_exists2() {
        if test -f "$ELEBAKE_BASE/stage/$1/baselines/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'baseline $2 of $1 recorded'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'no baseline $2 of $1'"
        fi
}

#@help _stage_baseline_erase2
# @command stage baseline erase <stage> <MACRO>
# @summary Act terminal: remove baselines/<MACRO> of the stage
# @group   provisioning
# @internal
# @see     stage baseline drop
#@end
_stage_baseline_erase2() {
        printf '%s\n' "$MODIFY_FILE_REMOVE '$ELEBAKE_BASE/stage/$1/baselines/$2'"
        emit_note "baseline $2 of $1 dropped"
}

#@help ___stage_baseline_show1
# @command stage baseline show <stage> [<MACRO>]
# @summary Show the stage's build-provided values (or one) as the -D lines site mk would render: one 'stage baseline show <stage> <MACRO>' per record; none is a note
# @group   provisioning
# @example elebake stage baseline show daily-v1
# @see     stage baseline add
#@end
___stage_baseline_show1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        local f="" lines=0
        for f in "$ELEBAKE_BASE/stage/$1"/baselines/*; do
                [ -f "$f" ] || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline show '$1' '${f##*/}'"
                lines=$((lines + 1))
        done
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'no baselines of $1 -- stage baseline add $1 <MACRO> <type> <value>'"
}

#@help ___stage_baseline_show2
# @internal 2-arg sibling of 'stage baseline show': one baseline in detail -- the record exists, then its head (type, value) and the rendered -D line
#@end
___stage_baseline_show2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline exists '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline render head '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline render show '$1' '$2'"
}

#@help _stage_baseline_render_head2
# @command stage baseline render head <stage> <MACRO>
# @summary Print the head line of one baseline: the macro, its type and value
# @group   provisioning
# @internal
# @see     stage baseline show
#@end
_stage_baseline_render_head2() {
        local type="" value=""
        read -r type value 2>/dev/null < "$ELEBAKE_BASE/stage/$1/baselines/$2"
        secret_baseline "$2" && value='<redacted>'
        printf '# %s (%s): %s\n' "$2" "$type" "$value"
}

#@help __stage_baseline_render_show2
# @command stage baseline render show <stage> <MACRO>
# @summary The record's type word dispatches the rendering (lifting): 'stage baseline show <type> <MACRO> <value>'; a secret (*_SECRET, *_DURESS, *_SALT) is not lifted -- 'stage baseline show secret <MACRO>'
# @group   provisioning
# @internal
# @see     stage baseline show
#@end
__stage_baseline_render_show2() {
        local type="" value=""
        read -r type value 2>/dev/null < "$ELEBAKE_BASE/stage/$1/baselines/$2"
        if secret_baseline "$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline show secret '$2'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline show $type '$2' '$value'"
        fi
}

#@help _stage_baseline_show_digest2
# @command stage baseline show digest <MACRO> <value>
# @summary Print the -D line site mk renders for a digest baseline: the digest as a byte list 0x..,0x..
# @group   provisioning
# @internal
# @see     stage baseline show
#@end
_stage_baseline_show_digest2() {
        printf "#   CFLAGS+= -D%s='%s'\n" "$1" "$(printf '%s' "$2" | sed 's/\(..\)/0x\1,/g; s/,$//')"
}

#@help _stage_baseline_line_digest2
# @command stage baseline line digest <MACRO> <value>
# @summary Print the site.mk line of a digest baseline: the digest as a byte list 0x..,0x..
# @group   provisioning
# @internal
# @see     stage site mk baselines
#@end
_stage_baseline_line_digest2() {
        printf "CFLAGS+= -D%s='%s'\n" "$1" "$(printf '%s' "$2" | sed 's/\(..\)/0x\1,/g; s/,$//')"
}

#@help _stage_baseline_show_secret1
# @command stage baseline show secret <MACRO>
# @summary Print the -D line of a secret baseline with <redacted> in place of the value: a terminal is recorded and pasted, a trace is kept -- the record holds the value, 'stage site mk' moves it from file to file
# @group   provisioning
# @internal
# @secret  the value: not read here
# @see     stage baseline show
#@end
_stage_baseline_show_secret1() {
        printf '#   CFLAGS+= -D%s=<redacted>\n' "$1"
}

#@help _stage_baseline_show_string2
# @command stage baseline show string <MACRO> <value>
# @summary Print the -D line site mk renders for a string baseline: the string as a C string literal
# @group   provisioning
# @internal
# @see     stage baseline show
#@end
_stage_baseline_show_string2() {
        printf '#   CFLAGS+= -D%s=\\"%s\\"\n' "$1" "$2"
}

#@help _stage_baseline_line_string2
# @command stage baseline line string <MACRO> <value>
# @summary Print the site.mk line of a string baseline: the string as a C string literal
# @group   provisioning
# @internal
# @see     stage site mk baselines
#@end
_stage_baseline_line_string2() {
        printf 'CFLAGS+= -D%s=\\"%s\\"\n' "$1" "$2"
}

#@help _stage_baseline_show_int2
# @command stage baseline show int <MACRO> <value>
# @summary Print the -D line site mk renders for a int baseline: the int bare
# @group   provisioning
# @internal
# @see     stage baseline show
#@end
_stage_baseline_show_int2() {
        printf '#   CFLAGS+= -D%s=%s\n' "$1" "$2"
}

#@help _stage_baseline_line_int2
# @command stage baseline line int <MACRO> <value>
# @summary Print the site.mk line of a int baseline: the int bare
# @group   provisioning
# @internal
# @see     stage site mk baselines
#@end
_stage_baseline_line_int2() {
        printf 'CFLAGS+= -D%s=%s\n' "$1" "$2"
}

#@help ___stage_baseline_learn3
# @command stage baseline learn <stage> <MACRO> <kenv-variable>
# @summary Take a digest baseline from THIS machine's kenv when the batch runs -- the value a trusted boot's loader published (loader.trust.<gate>.<leaf>, 64 hex) -- and record it as 'stage baseline add <stage> <MACRO> digest <value>'. For the witnesses userland cannot compute (loaded EFI images, ACPI tables, EFI variables, PCI devices, PCR bank, soft PCR, guarded kenv). Assumes: the boot that published the value was the owner's own, on the intended firmware -- learning on a tampered platform bakes the tampering in
# @group   provisioning
# @example elebake stage baseline learn daily-v1 LOADER_TRUST_IMAGES_DIGEST loader.trust.platform.images.sha256
# @see     stage baseline add
#@end
___stage_baseline_learn3() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline learn valid '$2' '$3'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv fetched drop '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv fetch '$1' '$3'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline learn read '$1' '$2' '$3'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv fetched drop '$1'"
}

#@help __stage_baseline_learn_valid2
# @command stage baseline learn valid <MACRO> <kenv-variable>
# @summary The macro is LOADER_TRUST_<NAME> and the variable loader.trust.*: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage baseline learn
#@end
__stage_baseline_learn_valid2() {
        if printf '%s\n' "$1" | grep -qx 'LOADER_TRUST_[A-Z0-9_]*' && printf '%s\n' "$2" | grep -qx 'loader\.trust\..*'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'learn $1 from $2'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage baseline learn: macro must be LOADER_TRUST_<NAME> and the variable loader.trust.*: $1 $2'"
        fi
}

#@help __stage_baseline_learn_read3
# @command stage baseline learn read <stage> <MACRO> <kenv-variable>
# @summary The variable, as stage kenv fetch left it in the scratch, is a published 64-hex digest: rewrite to 'stage baseline add <stage> <MACRO> digest <value>', else an error line (boot the provisioned loader here first)
# @group   provisioning
# @internal
# @see     stage baseline learn
#@end
__stage_baseline_learn_read3() {
        local value=""
        value=$(cat "$ELEBAKE_BASE/stage/$1/kenv.fetched" 2>/dev/null)
        if printf '%s\n' "$value" | grep -qx '[0-9a-f]\{64\}'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline add '$1' '$2' digest '$value'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage baseline learn: $3 is not a published 64-hex digest on this machine (boot the provisioned loader here first; stage kenv fetch reads it as root)'"
        fi
}

#@help ___stage_dump_baselines2
# @internal dump block (cat-pinned): one 'stage baseline add' replay per record; a secret (*_SECRET, *_DURESS, *_SALT) is not read: its record travels as a file of the bundle, one 'stage import <as> baselines <path>' (the dump carries the path, a redacted bundle drops the file and restore comments the line out); read from <stage>, written for the stage name <as>
# @secret  the value of a secret baseline: not read; record file -> bundle -> record file, by path
# @env     ELEBAKE_ARCHIVE_BASE  the prefix the emitted paths are written against
#@end
___stage_dump_baselines2() {
        local f="" type="" value="" declared=no
        for f in "$ELEBAKE_BASE/stage/$1"/baselines/*; do
                [ -f "$f" ] || continue
                test "$declared" = yes || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage import '$2' 'baselines'"
                declared=yes
                secret_baseline "${f##*/}" && printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage import '$2' 'baselines' \"\$ELEBAKE_ARCHIVE_BASE/stage/$1/baselines/${f##*/}\""
                secret_baseline "${f##*/}" && continue
                read -r type value 2>/dev/null < "$f"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline add '$2' '${f##*/}' '$type' '$value'"
        done
}

#@help ___stage_site_mk_baselines1
# @command stage site mk baselines <stage>
# @summary The stage's build-provided values as -D lines of site.mk: one 'stage site mk baseline <stage> <MACRO>' per record (none prints nothing)
# @group   provisioning
# @internal
# @see     stage site mk
# @see     stage baseline add
#@end
___stage_site_mk_baselines1() {
        local f="" lines=0
        for f in "$ELEBAKE_BASE/stage/$1"/baselines/*; do
                [ -f "$f" ] || continue
                secret_baseline "${f##*/}" && continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage site mk baseline '$1' '${f##*/}'"
                lines=$((lines + 1))
        done
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'stage $1 has no public baselines'"
}

#@help ___stage_site_mk_secrets2
# @command stage site mk secrets <stage> <file>
# @summary The stage's secret baselines (*_SECRET, *_DURESS, *_SALT) as -D lines of site.mk, appended by a running script each: one 'stage site mk secret <stage> <MACRO> <file>' per record (none is a comment line). They do not pass through this batch's output like the public parts -- what a function prints is kept in the trace
# @group   provisioning
# @internal
# @secret  the values: not read here
# @see     stage site mk
#@end
___stage_site_mk_secrets2() {
        local f="" lines=0
        for f in "$ELEBAKE_BASE/stage/$1"/baselines/*; do
                [ -f "$f" ] || continue
                secret_baseline "${f##*/}" || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage site mk secret '$1' '${f##*/}' '$2'"
                lines=$((lines + 1))
        done
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'stage $1 has no secret baselines'"
}

#@help _stage_site_mk_secret3
# @command stage site mk secret <stage> <MACRO> <file>
# @summary Act terminal: the script that reads the record of one secret baseline and appends its -D line to <file>.new (digest: byte list; string: C string; int: bare) -- from the record to the file, with shell builtins and a pipe; nothing on a command line, nothing printed
# @group   provisioning
# @internal
# @secret  the value: stage/<stage>/baselines/<MACRO> -> <file>.new (0600), by the running script
# @see     stage site mk secrets
#@end
_stage_site_mk_secret3() {
        cat <<EOF
t=""; v=""; read -r t v < '$ELEBAKE_BASE/stage/$1/baselines/$2' || :
case "\$t" in
digest) printf "CFLAGS+= -D%s='%s'\\n" '$2' "\$(printf '%s' "\$v" | sed 's/\\(..\\)/0x\\1,/g; s/,\$//')" >> '$3.new' ;;
string) printf 'CFLAGS+= -D%s=\\\\"%s\\\\"\\n' '$2' "\$v" >> '$3.new' ;;
int) printf 'CFLAGS+= -D%s=%s\\n' '$2' "\$v" >> '$3.new' ;;
*) unset t v; printf '# Error: %s\\n' 'stage site mk: baseline $2 of $1 has no known type' >&2; exit 1 ;;
esac
unset t v
EOF
}

#@help __stage_site_mk_baseline2
# @command stage site mk baseline <stage> <MACRO>
# @summary The record's type word dispatches the line (lifting): 'stage baseline line <type> <MACRO> <value>'; a secret (*_SECRET, *_DURESS, *_SALT) is not lifted: an error line ('stage site mk secrets' moves it by path)
# @group   provisioning
# @internal
# @see     stage site mk baselines
#@end
__stage_site_mk_baseline2() {
        local type="" value=""
        if secret_baseline "$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage site mk baseline: $2 is a secret and never travels as an argument (stage site mk secrets appends it by path)'"
        else
                read -r type value 2>/dev/null < "$ELEBAKE_BASE/stage/$1/baselines/$2"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline line $type '$2' '$value'"
        fi
}

#@help ___stage_disks_add2
# @command stage disks add <stage> <partition>
# @summary Record one internal GPT partition (nda0p1) whose GELI metadata sector and whose disk's partition table the loader measures (measure_geli, measure_gpt); 'stage site mk' hashes them when it runs. Order of the records = order of hashing. Assumes: the partitions are GELI providers on GPT disks the firmware exposes via Block I/O; a legitimate setkey/delkey or repartitioning moves the digest -- re-run site mk afterwards
# @group   provisioning
# @example elebake stage disks add daily-v1 nda0p1
# @see     stage disks drop
# @see     stage site mk disks
#@end
___stage_disks_add2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disks write '$1' '$2'"
}

#@help __stage_disks_write2
# @command stage disks write <stage> <partition>
# @summary The name is a GPT partition name (<disk><n>p<m>): recorded already is a comment line, else 'stage disks append'; an invalid name is an error line
# @group   provisioning
# @internal
# @see     stage disks add
#@end
__stage_disks_write2() {
        local ok=no
        printf '%s\n' "$2" | grep -qx '[a-z][a-z0-9]*[0-9]p[1-9][0-9]\{0,1\}' && ok=yes
        if test "$ok" = yes && grep -qxF "$2" "$ELEBAKE_BASE/stage/$1/disks" 2>/dev/null; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" note 'disks of $1: $2 already recorded'"
        elif test "$ok" = yes; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disks append '$1' '$2'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage disks add: not a GPT partition name (<disk><n>p<m>): $2'"
        fi
}

#@help _stage_disks_append2
# @command stage disks append <stage> <partition>
# @summary Act terminal: append the partition to the stage's disks record, mode 0600
# @group   provisioning
# @internal
# @see     stage disks add
#@end
_stage_disks_append2() {
        printf '%s\n' "printf '%s\\n' '$2' >> '$ELEBAKE_BASE/stage/$1/disks'"
        printf '%s\n' "$MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/stage/$1/disks'"
        emit_note "disks of $1: + $2 (stage site mk measures it)"
}

#@help ___stage_disks_drop2
# @command stage disks drop <stage> <partition>
# @summary Remove one partition from the stage's disks record: the stage exists and lists it, then the line is removed
# @group   provisioning
# @see     stage disks add
#@end
___stage_disks_drop2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disks listed '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disks unlink '$1' '$2'"
}

#@help __stage_disks_listed2
# @command stage disks listed <stage> <partition>
# @summary The stage's disks record lists the partition: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage disks drop
#@end
__stage_disks_listed2() {
        if grep -qxsF "$2" "$ELEBAKE_BASE/stage/$1/disks"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'disks of $1 list $2'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage disks drop: not recorded: $2'"
        fi
}

#@help _stage_disks_unlink2
# @command stage disks unlink <stage> <partition>
# @summary Act terminal: remove the partition's line from the disks record
# @group   provisioning
# @internal
# @see     stage disks drop
#@end
_stage_disks_unlink2() {
        printf '%s\n' "grep -vxF '$2' '$ELEBAKE_BASE/stage/$1/disks' > '$ELEBAKE_BASE/stage/$1/disks.new'; mv -f '$ELEBAKE_BASE/stage/$1/disks.new' '$ELEBAKE_BASE/stage/$1/disks'"
        emit_note "disks of $1: - $2"
}

#@help ___stage_disks_show1
# @command stage disks show <stage>
# @summary List the stage's recorded partitions as notes; none says so
# @group   provisioning
# @see     stage disks add
#@end
___stage_disks_show1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'disks of $1'"
        local dev="" lines=0
        grep . "$ELEBAKE_BASE/stage/$1/disks" 2>/dev/null | while read -r dev; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '  $dev'"
        done
        test -s "$ELEBAKE_BASE/stage/$1/disks" || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '  (empty -- stage disks add $1 <partition>)'"
}

#@help ___stage_dump_disks2
# @internal dump block (cat-pinned): one 'stage disks add' replay per record; read from <stage>, written for the stage name <as>
#@end
___stage_dump_disks2() {
        local dev=""
        grep . "$ELEBAKE_BASE/stage/$1/disks" 2>/dev/null | while read -r dev; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disks add '$2' '$dev'"
        done
}

#@help ___stage_witness_add3
# @command stage witness add <stage> <name> <partition>
# @completion name none
# @completion partition none
# @summary Record one integrity witness of the stage: a GELI container the loader reads but never opens -- the rescue card (da1p3 as zcard-b; a second card in the same slot is its own witness, zcard-a: the medium of the first receipt, the sha256 of the card's GELI metadata sector, tells them apart even when the cards are dd clones with one GPT uuid; measure and check skip the card that is not in the slot), the quarantine (nda1p1 as zempty). Its four ZFS vdev labels and its GELI metadata sector, hashed in the ciphertext, say whether anything was written into it since the rollout (every transaction group writes a new uberblock into the labels). The stage exists, the name is a record name and the partition a GPT partition name; then written under witness/<name> (immutable: the same partition again is a note, another one is refused -- drop first). 'stage witness measure' takes the hash when it runs (root) and leaves the receipt 'stage witness conf' puts into loader.trust.conf; 'stage witness check' compares a container with its last receipt
# @group   provisioning
# @example elebake stage witness add daily-v1 zcard-b da1p3
# @see     stage witness measure
# @see     stage witness check
# @see     stage witness show
# @see     stage witness drop
# @see     stage site mk
#@end
___stage_witness_add3() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness fields valid '$2' '$3'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness write '$1' '$2' '$3'"
}

#@help __stage_witness_fields_valid2
# @command stage witness fields valid <name> <partition>
# @summary The name is a record name ([A-Za-z0-9_.-], not . or ..) and the partition a GPT partition name (<disk><n>p<m>): a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage witness add
#@end
__stage_witness_fields_valid2() {
        if test -n "$1" && test "$1" != . && test "$1" != .. && test "${1%%*[!A-Za-z0-9_.-]*}" = "$1" && printf '%s\n' "$2" | grep -qx '[a-z][a-z0-9]*[0-9]p[1-9][0-9]\{0,1\}'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'witness $1 on $2: a record name and a GPT partition name'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage witness add: a record name ([A-Za-z0-9_.-]) and a GPT partition name (<disk><n>p<m>) are needed: $1 $2'"
        fi
}

#@help __stage_witness_write3
# @command stage witness write <stage> <name> <partition>
# @summary witness/<name> of the stage names this partition already: a note line; names another: an error line (immutable, drop first); else 'stage witness record'
# @group   provisioning
# @internal
# @see     stage witness add
#@end
__stage_witness_write3() {
        local have=""
        have=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/witness/$2" 2>/dev/null)
        if test "$have" = "$3"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" note 'witness $2 of $1 already on $3'"
        elif test -n "$have"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage witness add: witness $2 of $1 is on $have, not $3 (stage witness drop $1 $2 first)'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness record '$1' '$2' '$3'"
        fi
}

#@help _stage_witness_record3
# @command stage witness record <stage> <name> <partition>
# @summary Act terminal: witness/<name> of the stage written with the partition, mode 0600
# @group   provisioning
# @internal
# @see     stage witness add
#@end
_stage_witness_record3() {
        printf '%s\n' "$MODIFY_DIR_CREATE '$ELEBAKE_BASE/stage/$1/witness' && printf '%s\\n' '$3' > '$ELEBAKE_BASE/stage/$1/witness/$2' && $MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/stage/$1/witness/$2'"
        emit_note "witness $2 of $1: $3 (stage witness measure takes the hash)"
}

#@help ___stage_witness_drop2
# @command stage witness drop <stage> <name>
# @completion name none
# @summary Remove one witness of the stage and its receipts: the stage exists and records the witness; then 'stage witness unlink'
# @group   provisioning
# @example elebake stage witness drop daily-v1 zcard-b
# @see     stage witness add
#@end
___stage_witness_drop2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness listed '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness unlink '$1' '$2'"
}

#@help __stage_witness_listed2
# @command stage witness listed <stage> <name>
# @summary The stage records the witness: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage witness drop
#@end
__stage_witness_listed2() {
        if test -s "$ELEBAKE_BASE/stage/$1/witness/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'witness $2 of $1 recorded'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage witness: no witness $2 of $1 (stage witness show $1)'"
        fi
}

#@help _stage_witness_unlink2
# @command stage witness unlink <stage> <name>
# @summary Act terminal: the record witness/<name> and its receipts removed
# @group   provisioning
# @internal
# @see     stage witness drop
#@end
_stage_witness_unlink2() {
        printf '%s\n' "rm -f '$ELEBAKE_BASE/stage/$1/witness/$2' '$ELEBAKE_BASE/stage/$1/witness-receipts/$2' '$ELEBAKE_BASE/stage/$1/witness-receipts/$2.full' '$ELEBAKE_BASE/stage/$1/witness-receipts/$2.gpt'"
        emit_note "witness $2 of $1: dropped"
}

#@help ___stage_witness_show1
# @command stage witness show <stage>
# @summary The witnesses of the stage as notes -- name, partition, the last receipt (when, GPT uuid, medium, digest) and the last whole-card receipt when there is one: the stage exists; none says so. The digest line is what goes on paper and into the public commit at a rollout: the one witness outside the machine
# @group   provisioning
# @example elebake stage witness show daily-v1
# @see     stage witness add
# @see     stage witness measure
#@end
___stage_witness_show1() {
        local f="" name="" last=""
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'witnesses of $1'"
        for f in "$ELEBAKE_BASE/stage/$1"/witness/*; do
                test -f "$f" || continue
                name=${f##*/}
                last=$(tail -n 1 "$ELEBAKE_BASE/stage/$1/witness-receipts/$name" 2>/dev/null)
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '  $name: $(sed -n 1p "$f") -- $(optional_get_or_else last "no receipt yet (stage witness measure $1)")'"
                last=$(tail -n 1 "$ELEBAKE_BASE/stage/$1/witness-receipts/$name.full" 2>/dev/null)
                test -z "$last" || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '    whole card: $last'"
                last=$(tail -n 1 "$ELEBAKE_BASE/stage/$1/witness-receipts/$name.gpt" 2>/dev/null)
                test -z "$last" || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '    partition table: $last'"
        done
        test -n "$(ls "$ELEBAKE_BASE/stage/$1/witness" 2>/dev/null)" || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '  (none -- stage witness add $1 <name> <partition>)'"
        last=$(tail -n 1 "$ELEBAKE_BASE/stage/$1/witness-receipts/anchor" 2>/dev/null)
        test -z "$last" || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '  anchor (the table in the TPM): $last'"
}

#@help ___stage_witness_anchor1
# @command stage witness anchor <stage>
# @summary The anchor of the witness table in the TPM (the third witness): the stage exists and names the index (kenv loader.trust.tpm.witness.nv) and the PCR list (loader.trust.tpm.keyfile.pcrs), the RAM disk is mounted, the hierarchy password is on it (the write policy names the owner hierarchy, PolicySecret: the password from the seed, never on the running machine), every witness has its receipt and the conf records stand (loader.trust.inventory.witnesses); then 'stage witness anchor write' defines the index once and writes the digest. After every rollout of a witness: measure, conf, anchor. The loader's claim WitnessAnchor and elvbootd's witness_anchor_act compare against this index; a conf rewritten on a medium by whoever holds the signing key carries a table the index does not
# @group   provisioning
# @env     ELEBAKE_TPM_WORKDIR  the RAM disk the auth values live on (default .ram under the database)
# @example elebake stage witness anchor daily-v1
# @see     stage witness conf
# @see     stage tpm anchor
# @see     stage witness show
#@end
___stage_witness_anchor1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage tpm leaf set '$1' loader.trust.tpm.witness.nv"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage tpm leaf set '$1' loader.trust.tpm.keyfile.pcrs"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage tpm leaf set '$1' loader.trust.inventory.witnesses"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage tpm workdir ready"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage tpm hierarchy present"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness recorded '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness receipts complete '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness anchor write '$1'"
}

#@help _stage_witness_anchor_write1
# @command stage witness anchor write <stage>
# @summary Act terminal (root): the table digest -- sha256 over "<name>:<medium>:<digest>" lines, one per witness in the order of loader.trust.inventory.witnesses, from the stage's kenv records -- into the NV index loader.trust.tpm.witness.nv: a trial session computes the policy (PolicyPCR over loader.trust.tpm.keyfile.pcrs as they stand, then PolicySecret over the owner hierarchy, authorized with <workdir>/auth-hierarchy.hex), the index is defined once (32 bytes, policywrite|authread|no_da, its own auth value empty: the loader and elvbootd read it with the empty password) -- an index whose policy no longer matches these PCRs (a rebuild moved them) is undefined under the owner hierarchy and defined anew, the loader's claim sees absent only between the two --, a policy session satisfying PCR and secret writes the 32 bytes, the receipt line (UTC, digest) is appended to witness-receipts/anchor. The loader reads the index with its empty read auth
# @group   provisioning
# @internal
# @env     ELEBAKE_TPM_WORKDIR  the RAM disk (auth-hierarchy.hex, the session contexts)
# @see     stage witness anchor
#@end
_stage_witness_anchor_write1() {
        local d="$(ram_dir)" r="$ELEBAKE_BASE/stage/$1/witness-receipts" idx="" pcrs="" names="" n="" digest=""
        idx=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/loader.trust.tpm.witness.nv" 2>/dev/null)
        pcrs=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/loader.trust.tpm.keyfile.pcrs" 2>/dev/null)
        names=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/loader.trust.inventory.witnesses" 2>/dev/null)
        digest=$(for n in $(printf '%s' "$names" | tr ',' ' '); do
                printf '%s:%s:%s\n' "$n" "$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/loader.trust.inventory.witness.$n.medium" 2>/dev/null)" "$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/loader.trust.inventory.witness.$n.digest" 2>/dev/null)"
        done | sha256 -q)
        emit_note "stage witness anchor '$1': the table of $names as $digest into index $idx (PolicyPCR $pcrs and PolicySecret over the owner hierarchy); an index already defined is kept while its policy matches, defined anew when a rebuild moved the PCRs"
        cat <<EOF
export TPM2TOOLS_TCTI=device:/dev/tpm0
cd '$d' || exit 1
printf '%s' '$digest' | awk 'BEGIN { h = "0123456789abcdef" } { s = tolower(\$0); for (i = 1; i <= length(s); i += 2) printf "\\\\%03o", (index(h, substr(s, i, 1)) - 1) * 16 + index(h, substr(s, i + 1, 1)) - 1 }' > witness-anchor.oct
# shellcheck disable=SC2059
printf "\$(cat witness-anchor.oct)" > witness-anchor.bin
test "\$(od -An -tx1 witness-anchor.bin | tr -d ' \\n')" = '$digest' || { rm -P witness-anchor.oct witness-anchor.bin; printf '# Error: %s\\n' 'stage witness anchor: the 32 bytes do not round-trip' >&2; exit 1; }
tpm2_flushcontext --loaded-session
tpm2_startauthsession --session=t.ctx || exit 1
tpm2_policypcr --session=t.ctx --pcr-list='sha256:$pcrs' || exit 1
tpm2_policysecret --session=t.ctx --object-context=o --policy=witness.policy "hex:\$(cat auth-hierarchy.hex)" || exit 1
tpm2_flushcontext t.ctx
have=\$(tpm2_nvreadpublic '$idx' 2>/dev/null | sed -n 's/^ *authorization policy: *//p' | tr 'A-F' 'a-f')
want=\$(od -An -tx1 witness.policy | tr -d ' \\n')
[ -z "\$have" ] || [ "\$have" = "\$want" ] || tpm2_nvundefine '$idx' --hierarchy=o --auth="hex:\$(cat auth-hierarchy.hex)" || exit 1
tpm2_nvreadpublic '$idx' >/dev/null 2>&1 || tpm2_nvdefine '$idx' --hierarchy=o --size=32 --policy=witness.policy --attributes='policywrite|authread|no_da' --hierarchy-auth="hex:\$(cat auth-hierarchy.hex)" || exit 1
tpm2_startauthsession --policy-session --session=w.ctx || exit 1
tpm2_policypcr --session=w.ctx --pcr-list='sha256:$pcrs' || { tpm2_flushcontext w.ctx; exit 1; }
tpm2_policysecret --session=w.ctx --object-context=o "hex:\$(cat auth-hierarchy.hex)" || { tpm2_flushcontext w.ctx; exit 1; }
tpm2_nvwrite '$idx' --auth=session:w.ctx --input=witness-anchor.bin || { tpm2_flushcontext w.ctx; exit 1; }
tpm2_flushcontext w.ctx
rm -P witness-anchor.oct witness-anchor.bin witness.policy
$MODIFY_DIR_CREATE '$r' && printf '%s %s\\n' "\$(date -u '+%Y-%m-%dT%H:%M:%SZ')" '$digest' >> '$r/anchor' && chown '$(id -un)' '$r' '$r/anchor' && $MODIFY_FILE_PERMS 0600 '$r/anchor'
printf '# witness anchor of %s: %s in index %s\\n' '$1' '$digest' '$idx' >&2
EOF
}

#@help ___stage_dump_witness2
# @internal dump block (cat-pinned): one 'stage witness add' replay per record; read from <stage>, written for the stage name <as>
#@end
___stage_dump_witness2() {
        local f=""
        for f in "$ELEBAKE_BASE/stage/$1"/witness/*; do
                test -f "$f" || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness add '$2' '${f##*/}' '$(sed -n 1p "$f")'"
        done
}

#@help ___stage_witness_measure1
# @command stage witness measure <stage>
# @summary Measure every witness of the stage when the batch runs (raw device reads: the act is root) -- the four vdev labels and the GELI metadata sector of each container in the ciphertext, one sha256 per witness -- and append a receipt (UTC time, GPT uuid, digest) under witness-receipts/<name>: the stage exists and records at least one witness; then one 'stage witness labels' per witness. Measure at the rollout, with the container closed; 'stage witness conf' puts the last receipts into the kenv records the loader reads, 'stage witness show' prints them for paper and commit
# @group   provisioning
# @example elebake stage witness measure daily-v1
# @see     stage witness add
# @see     stage witness check
# @see     stage site mk
#@end
___stage_witness_measure1() {
        local f=""
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness recorded '$1'"
        for f in "$ELEBAKE_BASE/stage/$1"/witness/*; do
                test -f "$f" || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness labels '$1' '${f##*/}'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness tables '$1' '${f##*/}'"
        done
}

#@help _stage_witness_tables2
# @command stage witness tables <stage> <name>
# @summary Act terminal (root): the partition table of the disk the witness lives on -- sha256 over the GPT header proper (92 bytes of LBA 1) and the entry array it points to, as the loader hashes PartitionTables -- guarded by the medium like the labels (the other card in the slot: no receipt); the receipt line (UTC, medium, digest) goes to witness-receipts/<name>.gpt. The cards differ in size and carry their own tables: each is a witness of its own (WitnessTables), not a term in PartitionTables
# @group   provisioning
# @internal
# @see     stage witness measure
# @see     stage witness labels
#@end
_stage_witness_tables2() {
        local r="$ELEBAKE_BASE/stage/$1/witness-receipts" first="" medium="" part="" disk=""
        part=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/witness/$2" 2>/dev/null); disk=${part%p[0-9]*}
        first=$(sed -n 1p "$r/$2" 2>/dev/null)
        test "$(printf '%s\n' "$first" | awk '{ print NF }')" != 4 || { medium=${first#* }; medium=${medium#* }; medium=${medium%% *}; }
        emit_note "stage witness tables '$1' '$2': the GPT header and entry array of /dev/$disk${medium:+ (the medium $medium)}"
        _stage_witness_digest2 "$1" "$2"
        test -z "$medium" || printf '%s\n' "if [ \"\$m\" != '$medium' ]; then printf '# witness %s: not in the slot (the slot carries the medium %s, the witness is %s) -- no table receipt\\n' '$2' \"\$m\" '$medium' >&2; exit 0; fi"
        printf '%s\n' "ss=\$(diskinfo '/dev/$disk' | awk '{ print \$2 }'); test -n \"\$ss\" && test \"\$ss\" -ge 512 || exit 1"
        printf '%s\n' "h=\$(mktemp '$ELEBAKE_BASE/.tmp/scratch.XXXXXX') || exit 1; dd if='/dev/$disk' bs=\"\$ss\" skip=1 count=1 of=\"\$h\" 2>/dev/null || exit 1"
        printf '%s\n' "test \"\$(dd if=\"\$h\" bs=1 count=8 2>/dev/null)\" = 'EFI PART' || { rm -f \"\$h\"; printf '# Error: witness %s: /dev/%s carries no GPT\\n' '$2' '$disk' >&2; exit 1; }"
        printf '%s\n' "t=\$(od -An -tu8 -j72 -N8 \"\$h\" | tr -d ' '); e=\$(od -An -tu4 -j80 -N4 \"\$h\" | tr -d ' '); z=\$(od -An -tu4 -j84 -N4 \"\$h\" | tr -d ' ')"
        printf '%s\n' "g=\$({ dd if=\"\$h\" bs=1 count=92 2>/dev/null; dd if='/dev/$disk' bs=\"\$ss\" skip=\"\$t\" count=\"\$(((e * z + ss - 1) / ss))\" 2>/dev/null | head -c \"\$((e * z))\"; } | sha256 -q); rm -f \"\$h\""
        printf '%s\n' "$MODIFY_DIR_CREATE '$r' && printf '%s %s %s\\n' \"\$(date -u '+%Y-%m-%dT%H:%M:%SZ')\" \"\$m\" \"\$g\" >> '$r/$2.gpt' && chown '$(id -un)' '$r' '$r/$2.gpt' && $MODIFY_FILE_PERMS 0600 '$r/$2.gpt' || exit 1"
        printf '%s\n' "printf '# witness %s partition table of /dev/%s: %s\\n' '$2' '$disk' \"\$g\" >&2"
}

#@help _stage_witness_compare_tables2
# @command stage witness compare tables <stage> <name>
# @summary Act terminal (root): the partition table of the witness's disk now against the last table receipt (witness-receipts/<name>.gpt): unchanged since <UTC>, else an error line with both digests; without a receipt a note; a card not in the slot (the medium) is not compared
# @group   provisioning
# @internal
# @see     stage witness check
# @see     stage witness tables
#@end
_stage_witness_compare_tables2() {
        local r="$ELEBAKE_BASE/stage/$1/witness-receipts" last="" medium="" part="" disk=""
        part=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/witness/$2" 2>/dev/null); disk=${part%p[0-9]*}
        last=$(tail -n 1 "$r/$2.gpt" 2>/dev/null)
        emit_note "stage witness check '$1' '$2': the partition table of /dev/$disk against the receipt of ${last%% *}"
        if test -z "$last"; then
                printf '%s\n' "printf '# witness %s: no table receipt yet (stage witness measure %s)\\n' '$2' '$1' >&2; exit 0"
                return
        fi
        medium=${last#* }; medium=${medium%% *}
        _stage_witness_digest2 "$1" "$2"
        printf '%s\n' "if [ \"\$m\" != '$medium' ]; then printf '# witness %s: not in the slot (the slot carries the medium %s, the witness is %s) -- table not compared\\n' '$2' \"\$m\" '$medium' >&2; exit 0; fi"
        printf '%s\n' "ss=\$(diskinfo '/dev/$disk' | awk '{ print \$2 }'); h=\$(mktemp '$ELEBAKE_BASE/.tmp/scratch.XXXXXX') || exit 1; dd if='/dev/$disk' bs=\"\$ss\" skip=1 count=1 of=\"\$h\" 2>/dev/null || exit 1"
        printf '%s\n' "t=\$(od -An -tu8 -j72 -N8 \"\$h\" | tr -d ' '); e=\$(od -An -tu4 -j80 -N4 \"\$h\" | tr -d ' '); z=\$(od -An -tu4 -j84 -N4 \"\$h\" | tr -d ' ')"
        printf '%s\n' "g=\$({ dd if=\"\$h\" bs=1 count=92 2>/dev/null; dd if='/dev/$disk' bs=\"\$ss\" skip=\"\$t\" count=\"\$(((e * z + ss - 1) / ss))\" 2>/dev/null | head -c \"\$((e * z))\"; } | sha256 -q); rm -f \"\$h\""
        printf '%s\n' "if [ \"\$g\" = '${last##* }' ]; then printf '# witness %s partition table: unchanged since %s\\n' '$2' '${last%% *}' >&2; else printf '# Error: witness %s partition table CHANGED: %s, receipt of %s was %s\\n' '$2' \"\$g\" '${last%% *}' '${last##* }' >&2; exit 1; fi"
}

#@help __stage_witness_recorded1
# @command stage witness recorded <stage>
# @summary The stage records at least one witness: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage witness measure
#@end
__stage_witness_recorded1() {
        if test -n "$(ls "$ELEBAKE_BASE/stage/$1/witness" 2>/dev/null)"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'stage $1 records witnesses'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage $1 records no witness (stage witness add $1 <name> <partition>)'"
        fi
}

#@help _stage_witness_digest2
# @command stage witness digest <stage> <name>
# @summary Text terminal: the sh lines that read the witness's partition and print its digest -- the GELI metadata sector (geli dump) decides the geometry: with authentication every logical sector of the provider occupies bytes_per_sector physical bytes (data per physical sector = sector size minus the HMAC length, rounded down to 16), without it the bytes are the bytes; the provider size follows the same rule as g_eli (the metadata sector off, aligned to the logical sector); ZFS keeps labels 0 and 1 in the first 512 KiB of the provider and labels 2 and 3 in the last 512 KiB of the provider size aligned down to 256 KiB; the three regions (first pair, last pair, the partition's last sector) hashed in that order, exactly what the loader hashes (measure_witness_labels). Sets u (GPT uuid, lower case), m (the medium: sha256 of the GELI metadata, the last 512 bytes of the last sector -- every card init writes its own, so two dd-cloned cards with one GPT uuid are told apart) and d (digest) for the lines after
# @group   provisioning
# @internal
# @see     stage witness labels
# @see     stage witness compare
#@end
_stage_witness_digest2() {
        local part=""
        part=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/witness/$2" 2>/dev/null)
        cat <<EOF
u=\$(gpart list '${part%p[0-9]*}' | awk -v want='$part' '{ for (i = 1; i < NF; i++) if (\$i == "Name:") cur = \$(i + 1) } \$1 == "rawuuid:" && cur == want { print tolower(\$2); exit }'); test -n "\$u" || { printf '# Error: witness $2: no GPT uuid for $part (gpart list)\\n' >&2; exit 1; }
set -- \$(diskinfo '/dev/$part' | awk '{ print \$2, \$3 }'); bss=0; msz=0; test \$# -lt 1 || bss=\$1; test \$# -lt 2 || msz=\$2; test "\$bss" -ge 512 || { printf '# Error: witness $2: diskinfo knows no /dev/$part\\n' >&2; exit 1; }
set -- \$(geli dump '/dev/$part' 2>/dev/null | awk '\$1 == "flags:" { f = \$2 } \$1 == "sectorsize:" { s = \$2 } \$1 == "aalgo:" { a = \$2 } END { print f, s, a }'); flags=''; ssz=''; aalgo=''; test \$# -lt 1 || flags=\$1; test \$# -lt 2 || ssz=\$2; test \$# -lt 3 || aalgo=\$3
test -n "\$ssz" || { printf '# Error: witness $2: /dev/$part carries no GELI metadata (geli dump)\\n' >&2; exit 1; }
if [ \$((flags & 16)) -ne 0 ]; then
        case "\$aalgo" in HMAC/MD5) alen=16 ;; HMAC/SHA1|HMAC/RIPEMD160) alen=20 ;; HMAC/SHA256) alen=32 ;; HMAC/SHA384) alen=48 ;; HMAC/SHA512) alen=64 ;; *) printf '# Error: witness $2: unknown authentication algorithm %s\\n' "\$aalgo" >&2; exit 1 ;; esac
        dps=\$((bss - alen)); dps=\$((dps - dps % 16)); bps=\$(( ((ssz - 1) / dps + 1) * bss )); media=\$(( (msz - bss) / bps * ssz ))
else
        bps=\$ssz; media=\$(( (msz - bss) - (msz - bss) % ssz ))
fi
a=\$((media - media % 262144)); test "\$a" -ge 524288 || { printf '# Error: witness $2: /dev/$part is too small for vdev labels\\n' >&2; exit 1; }
n=\$((524288 / ssz * bps / bss))
d=\$( { dd if='/dev/$part' bs="\$bss" count="\$n" 2>/dev/null; dd if='/dev/$part' bs="\$bss" skip="\$(( (a - 524288) / ssz * bps / bss ))" count="\$n" 2>/dev/null; dd if='/dev/$part' bs="\$bss" skip="\$((msz / bss - 1))" count=1 2>/dev/null; } | sha256 -q )
m=\$( dd if='/dev/$part' bs="\$bss" skip="\$((msz / bss - 1))" count=1 2>/dev/null | tail -c 512 | sha256 -q )
EOF
}

#@help _stage_witness_labels2
# @command stage witness labels <stage> <name>
# @summary Act terminal (root): the digest lines ('stage witness digest'), then -- a witness is one medium: with a receipt, the medium of the first receipt (sha256 of the GELI metadata sector) names it, and a partition that carries another medium is another card in the slot, noted and left without a receipt; a receipt without a medium identity (an earlier form) asks for drop and add -- the receipt "<UTC> <uuid> <medium> <digest>" appended under witness-receipts/<name> (owned by the database's owner, mode 0600) and the digest on stderr
# @group   provisioning
# @internal
# @see     stage witness measure
#@end
_stage_witness_labels2() {
        local r="$ELEBAKE_BASE/stage/$1/witness-receipts" first="" medium=""
        first=$(sed -n 1p "$r/$2" 2>/dev/null)
        test "$(printf '%s\n' "$first" | awk '{ print NF }')" != 4 || { medium=${first#* }; medium=${medium#* }; medium=${medium%% *}; }
        emit_note "stage witness measure '$1' '$2': the vdev labels and the GELI metadata sector of /dev/$(sed -n 1p "$ELEBAKE_BASE/stage/$1/witness/$2" 2>/dev/null) in the ciphertext${medium:+ (the medium $medium)}"
        if test -n "$first" && test -z "$medium"; then
                printf '%s\n' "printf '# witness %s: its receipts carry no medium identity (an earlier form) -- stage witness drop %s %s, then add and measure it again with its card in the slot\\n' '$2' '$1' '$2' >&2; exit 0"
                return
        fi
        _stage_witness_digest2 "$1" "$2"
        test -z "$medium" || printf '%s\n' "if [ \"\$m\" != '$medium' ]; then printf '# witness %s: not in the slot (the slot carries the medium %s, the witness is %s) -- no receipt\\n' '$2' \"\$m\" '$medium' >&2; exit 0; fi"
        printf '%s\n' "$MODIFY_DIR_CREATE '$r' && printf '%s %s %s %s\\n' \"\$(date -u '+%Y-%m-%dT%H:%M:%SZ')\" \"\$u\" \"\$m\" \"\$d\" >> '$r/$2' && chown '$(id -un)' '$r' '$r/$2' && $MODIFY_FILE_PERMS 0600 '$r/$2' || exit 1"
        printf '%s\n' "printf '# witness %s: %s (medium %s)\\n' '$2' \"\$d\" \"\$m\" >&2"
}

#@help ___stage_witness_measure_full1
# @command stage witness measure full <stage>
# @summary The whole-card receipt of every witness of the stage, when the batch runs (root; minutes per card: the witness's partition is read whole): sha256 over the witness's partition and the free space after the last partition of its disk -- against which a later 'stage witness check full' tells any byte written into the container or behind the partitions. The ESP and the boot pool partition are not in this digest (the loader appends to the ESP at every boot), nor is the partition table, which has its own receipt (<name>.gpt). The stage exists and records witnesses; then one 'stage witness whole' per witness. A witness whose medium is not in the slot is skipped like 'stage witness measure'. The loader never reads this receipt; the report does, and so does the owner on suspicion
# @group   provisioning
# @example elebake stage witness measure full daily-v1
# @see     stage witness measure
# @see     stage witness check full
#@end
___stage_witness_measure_full1() {
        local f=""
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness recorded '$1'"
        for f in "$ELEBAKE_BASE/stage/$1"/witness/*; do
                test -f "$f" || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness whole '$1' '${f##*/}'"
        done
}

#@help _stage_witness_whole2
# @command stage witness whole <stage> <name>
# @summary Act terminal (root): the digest lines ('stage witness digest') for the medium identity, the guard on the medium, then sha256 over the witness's partition (dd bs=1m) followed by the free tail of its disk after the last partition (gpart show at generation: the sectors nobody allotted, where a byte written outside every container would land) appended as "<UTC> <medium> <digest>" under witness-receipts/<name>.full (owner, 0600), the digest on stderr
# @group   provisioning
# @internal
# @see     stage witness measure full
#@end
_stage_witness_whole2() {
        local r="$ELEBAKE_BASE/stage/$1/witness-receipts" first="" medium="" part="" disk="" tail=""
        part=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/witness/$2" 2>/dev/null); disk=${part%p[0-9]*}
        first=$(sed -n 1p "$r/$2" 2>/dev/null)
        test "$(printf '%s\n' "$first" | awk '{ print NF }')" != 4 || { medium=${first#* }; medium=${medium#* }; medium=${medium%% *}; }
        tail=$(gpart show -p "$disk" 2>/dev/null | awk 'NR == 1 { end = $2 + $3 } $3 == "-" && $4 == "free" && $1 + $2 == end { s = $1; n = $2 } END { if (n) printf "; dd if=%s bs=512 skip=%s count=%s 2>/dev/null", "/dev/'"$disk"'", s, n }')
        emit_note "stage witness measure full '$1' '$2': the container /dev/$part and the free tail of /dev/$disk${tail:+ (after the last partition)} -- minutes"
        _stage_witness_digest2 "$1" "$2"
        test -z "$medium" || printf '%s\n' "if [ \"\$m\" != '$medium' ]; then printf '# witness %s: not in the slot (the slot carries the medium %s, the witness is %s) -- no whole-card receipt\\n' '$2' \"\$m\" '$medium' >&2; exit 0; fi"
        printf '%s\n' "w=\$( { dd if='/dev/$part' bs=1m 2>/dev/null$tail; } | sha256 -q) && test -n \"\$w\" || { printf '# Error: witness %s: /dev/%s could not be read whole\\n' '$2' '$part' >&2; exit 1; }"
        printf '%s\n' "$MODIFY_DIR_CREATE '$r' && printf '%s %s %s\\n' \"\$(date -u '+%Y-%m-%dT%H:%M:%SZ')\" \"\$m\" \"\$w\" >> '$r/$2.full' && chown '$(id -un)' '$r' '$r/$2.full' && $MODIFY_FILE_PERMS 0600 '$r/$2.full' || exit 1"
        printf '%s\n' "printf '# witness %s whole (container and free tail of /dev/%s): %s\\n' '$2' '$disk' \"\$w\" >&2"
}

#@help ___stage_witness_check_full1
# @command stage witness check full <stage>
# @summary Compare the whole card of every witness with its last whole-card receipt when the batch runs (root; minutes per card): the stage exists and records witnesses; then one 'stage witness compare whole' per witness -- unchanged, or CHANGED with both digests (exit 1): a byte written anywhere on the card since the receipt, inside or outside the containers
# @group   provisioning
# @example elebake stage witness check full daily-v1
# @see     stage witness measure full
#@end
___stage_witness_check_full1() {
        local f=""
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness recorded '$1'"
        for f in "$ELEBAKE_BASE/stage/$1"/witness/*; do
                test -f "$f" || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness compare whole '$1' '${f##*/}'"
        done
}

#@help _stage_witness_compare_whole2
# @command stage witness compare whole <stage> <name>
# @summary Act terminal (root): the digest lines for the medium identity, the guard on the medium, then sha256 over the witness's partition and the free tail of its disk against the last whole-card receipt -- "unchanged" on stderr, or CHANGED with both digests and exit 1; no whole-card receipt yet is a note (stage witness measure full)
# @group   provisioning
# @internal
# @see     stage witness check full
#@end
_stage_witness_compare_whole2() {
        local r="$ELEBAKE_BASE/stage/$1/witness-receipts" last="" medium="" part="" disk="" tail=""
        part=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/witness/$2" 2>/dev/null); disk=${part%p[0-9]*}
        last=$(tail -n 1 "$r/$2.full" 2>/dev/null)
        tail=$(gpart show -p "$disk" 2>/dev/null | awk 'NR == 1 { end = $2 + $3 } $3 == "-" && $4 == "free" && $1 + $2 == end { s = $1; n = $2 } END { if (n) printf "; dd if=%s bs=512 skip=%s count=%s 2>/dev/null", "/dev/'"$disk"'", s, n }')
        emit_note "stage witness check full '$1' '$2': the container /dev/$part and the free tail of /dev/$disk against the receipt of ${last%% *}"
        if test -z "$last"; then
                printf '%s\n' "printf '# witness %s: no whole-card receipt yet (stage witness measure full %s)\\n' '$2' '$1' >&2; exit 0"
                return
        fi
        medium=${last#* }; medium=${medium%% *}
        _stage_witness_digest2 "$1" "$2"
        printf '%s\n' "if [ \"\$m\" != '$medium' ]; then printf '# witness %s: not in the slot (the slot carries the medium %s, the witness is %s) -- not compared\\n' '$2' \"\$m\" '$medium' >&2; exit 0; fi"
        printf '%s\n' "w=\$( { dd if='/dev/$part' bs=1m 2>/dev/null$tail; } | sha256 -q); if [ \"\$w\" = '${last##* }' ]; then printf '# witness %s whole (container and free tail): unchanged since %s\\n' '$2' '${last%% *}' >&2; else printf '# Error: witness %s whole card CHANGED: receipt %s %s, now %s\\n' '$2' '${last%% *}' '${last##* }' \"\$w\" >&2; exit 1; fi"
}

#@help ___stage_witness_check1
# @command stage witness check <stage>
# @summary Compare every witness of the stage with its last receipt when the batch runs (root): the stage exists and records at least one witness; then one 'stage witness compare' per witness -- unchanged, or CHANGED with both digests (exit 1). The probe after a rescue boot: a changed card means the boot imported the pool read-write; then the witness is worth nothing until the import is read-only
# @group   provisioning
# @example elebake stage witness check daily-v1
# @see     stage witness measure
#@end
___stage_witness_check1() {
        local f=""
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness recorded '$1'"
        for f in "$ELEBAKE_BASE/stage/$1"/witness/*; do
                test -f "$f" || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness compare '$1' '${f##*/}'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness compare tables '$1' '${f##*/}'"
        done
}

#@help _stage_witness_compare2
# @command stage witness compare <stage> <name>
# @summary Act terminal (root): the digest lines ('stage witness digest'), then the digest against the last receipt -- "unchanged" on stderr, or CHANGED with the receipt's and the current digest and exit 1; a partition that carries another medium than the receipt (the GELI metadata sector) is another card in the slot: noted, not compared; a receipt without a medium identity asks for drop and add; no receipt yet is an error
# @group   provisioning
# @internal
# @see     stage witness check
#@end
_stage_witness_compare2() {
        local last="" uuid=""
        last=$(tail -n 1 "$ELEBAKE_BASE/stage/$1/witness-receipts/$2" 2>/dev/null)
        emit_note "stage witness check '$1' '$2': against the receipt of ${last%% *}"
        if test -z "$last"; then
                printf '%s\n' "printf '# Error: witness %s of %s has no receipt (stage witness measure %s)\\n' '$2' '$1' '$1' >&2; exit 1"
                return
        fi
        if test "$(printf '%s\n' "$last" | awk '{ print NF }')" != 4; then
                printf '%s\n' "printf '# witness %s: its receipt carries no medium identity (an earlier form) -- stage witness drop %s %s, then add and measure it again with its card in the slot\\n' '$2' '$1' '$2' >&2; exit 0"
                return
        fi
        _stage_witness_digest2 "$1" "$2"
        uuid=${last#* }; uuid=${uuid#* }; uuid=${uuid%% *}
        printf '%s\n' "if [ \"\$m\" != '$uuid' ]; then printf '# witness %s: not in the slot (the slot carries the medium %s, the witness is %s) -- not compared\\n' '$2' \"\$m\" '$uuid' >&2; exit 0; fi"
        printf '%s\n' "if [ \"\$d\" = '${last##* }' ]; then printf '# witness %s: unchanged since %s\\n' '$2' '${last%% *}' >&2; else printf '# Error: witness %s CHANGED: receipt %s %s, now %s\\n' '$2' '${last%% *}' '${last##* }' \"\$d\" >&2; exit 1; fi"
}

#@help ___stage_witness_conf1
# @command stage witness conf <stage>
# @summary The witnesses into the stage's kenv records, from the last receipts: loader.trust.inventory.witnesses (the names) and loader.trust.inventory.witness.<name>.guid, .medium and .digest -- what the loader reads from loader.trust.conf (WitnessLabels): the stage exists, it records witnesses, every receipt carries a medium; then the records rewritten (erase, add). Arm them with 'stage loaderconf mk', 'stage include' and 'stage push': the conf travels in the signed manifest, no rebuild -- a rollout of a card is measure, conf, loaderconf mk, include, push
# @group   provisioning
# @example elebake stage witness conf daily-v1
# @see     stage witness measure
# @see     stage loaderconf mk
#@end
___stage_witness_conf1() {
        local f="" name="" last="" names=""
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness recorded '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage witness receipts complete '$1'"
        for f in "$ELEBAKE_BASE/stage/$1"/witness/*; do
                test -f "$f" || continue
                name=${f##*/}
                last=$(tail -n 1 "$ELEBAKE_BASE/stage/$1/witness-receipts/$name" 2>/dev/null)
                test "$(printf '%s\n' "$last" | awk '{ print NF }')" = 4 || continue
                names="$names${names:+,}$name"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv erase '$1' 'loader.trust.inventory.witness.$name.guid'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add '$1' 'loader.trust.inventory.witness.$name.guid' '$(printf '%s\n' "$last" | awk '{ print $2 }')'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv erase '$1' 'loader.trust.inventory.witness.$name.medium'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add '$1' 'loader.trust.inventory.witness.$name.medium' '$(printf '%s\n' "$last" | awk '{ print $3 }')'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv erase '$1' 'loader.trust.inventory.witness.$name.digest'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add '$1' 'loader.trust.inventory.witness.$name.digest' '${last##* }'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv erase '$1' 'loader.trust.inventory.witness.$name.gpt'"
                last=$(tail -n 1 "$ELEBAKE_BASE/stage/$1/witness-receipts/$name.gpt" 2>/dev/null)
                test -z "$last" || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add '$1' 'loader.trust.inventory.witness.$name.gpt' '${last##* }'"
        done
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv erase '$1' 'loader.trust.inventory.witnesses'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add '$1' 'loader.trust.inventory.witnesses' '$names'"
}

#@help __stage_witness_receipts_complete1
# @command stage witness receipts complete <stage>
# @summary Every witness of the stage has a receipt and the last one carries a medium identity: a comment line, else an error line naming the witnesses to measure (or drop, add and measure, for a receipt of the earlier form)
# @group   provisioning
# @internal
# @see     stage witness conf
#@end
__stage_witness_receipts_complete1() {
        local f="" name="" last="" missing=""
        for f in "$ELEBAKE_BASE/stage/$1"/witness/*; do
                test -f "$f" || continue
                name=${f##*/}
                last=$(tail -n 1 "$ELEBAKE_BASE/stage/$1/witness-receipts/$name" 2>/dev/null)
                test "$(printf '%s\n' "$last" | awk '{ print NF }')" = 4 || missing="$missing $name"
        done
        if test -z "$missing"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'every witness of $1 has a receipt with a medium'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage witness conf: no receipt with a medium for$missing (stage witness measure $1 with the card in the slot; a receipt of the earlier form: drop, add, measure)'"
        fi
}

#@help __stage_site_mk_disks1
# @command stage site mk disks <stage>
# @summary The stage has a disks record: rewrite to 'stage disks measure <stage>' (the measurements when the batch runs, then the three site.mk lines), else a comment line -- no disks record prints nothing
# @group   provisioning
# @internal
# @see     stage site mk
# @see     stage disks add
#@end
__stage_site_mk_disks1() {
        if test -s "$ELEBAKE_BASE/stage/$1/disks"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disks measure '$1'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'stage $1 has no disks record'"
        fi
}

#@help ___stage_disks_measure1
# @command stage disks measure <stage>
# @summary Measure the recorded partitions when the batch runs (raw device reads: run under sudo) -- their GPT UUIDs (gpart), the last 512 bytes of each provider (GELI metadata), the GPT header and entry array of each disk once, in record order (the order the loader walks the parents of LOADER_TRUST_GELI_PARTS) -- into a scratch directory of the stage, then print LOADER_TRUST_GELI_PARTS, _GELI_DIGEST and _GPT_DIGEST; an unreadable device fails the batch
# @group   provisioning
# @internal
# @see     stage site mk disks
#@end
___stage_disks_measure1() {
        local dev="" disk=""
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disks scratch mk '$1'"
        grep . "$ELEBAKE_BASE/stage/$1/disks" 2>/dev/null | while read -r dev; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disk uuid record '$1' '$dev'"
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disk geli measure '$1' '$dev'"
        done
        grep . "$ELEBAKE_BASE/stage/$1/disks" 2>/dev/null | sed "s/p[0-9]*$//" | awk '!seen[$0]++' | while read -r disk; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disk gpt measure '$1' '$disk'"
        done
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage disks lines '$1'"
}

#@help _stage_disks_scratch_mk1
# @command stage disks scratch mk <stage>
# @summary Act terminal: a fresh scratch directory disks.measure/ of the stage with empty parts, geli and gpt files
# @group   provisioning
# @internal
# @see     stage site mk disks
#@end
_stage_disks_scratch_mk1() {
        printf '%s\n' "rm -rf '$ELEBAKE_BASE/stage/$1/disks.measure' && mkdir -p '$ELEBAKE_BASE/stage/$1/disks.measure' && : > '$ELEBAKE_BASE/stage/$1/disks.measure/parts' && : > '$ELEBAKE_BASE/stage/$1/disks.measure/geli' && : > '$ELEBAKE_BASE/stage/$1/disks.measure/gpt' && chown '$(id -un)' -R '$ELEBAKE_BASE/stage/$1/disks.measure' 2>/dev/null || true"
}

#@help _stage_disk_uuid_record2
# @command stage disk uuid record <stage> <partition>
# @summary Act terminal: the partition's GPT rawuuid (gpart list, lower case: the provider line reads '1. Name: nda1p1', the Name: word is not the first field) appended to the scratch parts list; none fails
# @group   provisioning
# @internal
# @see     stage site mk disks
#@end
_stage_disk_uuid_record2() {
        printf '%s\n' "u=\$(gpart list '${2%p[0-9]*}' | awk -v want='$2' '{ for (i = 1; i < NF; i++) if (\$i == \"Name:\") cur = \$(i + 1) } \$1 == \"rawuuid:\" && cur == want { print tolower(\$2); exit }'); test -n \"\$u\" && printf '%s\\n' \"\$u\" >> '$ELEBAKE_BASE/stage/$1/disks.measure/parts'"
}

#@help _stage_disk_geli_measure2
# @command stage disk geli measure <stage> <partition>
# @summary Act terminal: the last 512 bytes of the provider (the GELI metadata sector) appended to the scratch geli file
# @group   provisioning
# @internal
# @see     stage site mk disks
#@end
_stage_disk_geli_measure2() {
        printf '%s\n' "s=\$(diskinfo '/dev/$2' | awk '{ print \$3 }'); test -n \"\$s\" && test \"\$s\" -ge 512 && dd if='/dev/$2' bs=512 skip=\$((s / 512 - 1)) count=1 2>/dev/null >> '$ELEBAKE_BASE/stage/$1/disks.measure/geli'"
}

#@help _stage_disk_gpt_measure2
# @command stage disk gpt measure <stage> <disk>
# @summary Act terminal: the GPT header (first 92 bytes of LBA 1) followed by the partition entry array of the disk, exactly what measure_gpt hashes, appended to the scratch gpt file
# @group   provisioning
# @internal
# @see     stage site mk disks
#@end
_stage_disk_gpt_measure2() {
        cat <<EOF
ss=\$(diskinfo '/dev/$2' | awk '{ print \$2 }'); test -n "\$ss" && test "\$ss" -ge 512 || exit 1
h=\$(mktemp '$ELEBAKE_BASE/.tmp/scratch.XXXXXX') || exit 1; dd if='/dev/$2' bs="\$ss" skip=1 count=1 of="\$h" 2>/dev/null || exit 1
test "\$(dd if="\$h" bs=1 count=8 2>/dev/null)" = "EFI PART" || exit 1
t=\$(od -An -tu8 -j72 -N8 "\$h" | tr -d ' '); e=\$(od -An -tu4 -j80 -N4 "\$h" | tr -d ' '); z=\$(od -An -tu4 -j84 -N4 "\$h" | tr -d ' ')
dd if="\$h" bs=1 count=92 2>/dev/null >> '$ELEBAKE_BASE/stage/$1/disks.measure/gpt'; rm -f "\$h"
dd if='/dev/$2' bs="\$ss" skip="\$t" count="\$(((e * z + ss - 1) / ss))" 2>/dev/null | head -c "\$((e * z))" >> '$ELEBAKE_BASE/stage/$1/disks.measure/gpt'
EOF
}

#@help _stage_disks_lines1
# @command stage disks lines <stage>
# @summary Act terminal: print the three site.mk lines from the scratch files (parts joined by ',', the geli and gpt digests as byte lists) and remove the scratch directory
# @group   provisioning
# @internal
# @see     stage site mk disks
#@end
_stage_disks_lines1() {
        cat <<EOF
printf 'CFLAGS+= -DLOADER_TRUST_GELI_PARTS=\\\\"%s\\\\"\\n' "\$(paste -sd, '$ELEBAKE_BASE/stage/$1/disks.measure/parts')"
printf "CFLAGS.foundation.c += -DLOADER_TRUST_GELI_DIGEST='%s'\\n" "\$(sha256 -q '$ELEBAKE_BASE/stage/$1/disks.measure/geli' | sed 's/\\(..\\)/0x\\1,/g; s/,\$//')"
printf "CFLAGS.foundation.c += -DLOADER_TRUST_GPT_DIGEST='%s'\\n" "\$(sha256 -q '$ELEBAKE_BASE/stage/$1/disks.measure/gpt' | sed 's/\\(..\\)/0x\\1,/g; s/,\$//')"
rm -rf '$ELEBAKE_BASE/stage/$1/disks.measure'
EOF
}

#@help __stage_kenv_add3
# @command stage kenv add <stage> <key> <value>
# @summary Store one loader.trust.* kenv value of the stage (dumb store, immutable: identical re-add is a no-op, a differing one is refused); 'stage loaderconf mk' writes every record into boot/loader.trust.conf, 'stage require' says which the bound actions demand. A key whose leaf is a secret (ELEBAKE_KENV_MASK: salts, answers) is named, not given: the last argument is then the <basename> under which 'secret add' kept it (or 'stage kenv random' makes it); the medium carries the conf in clear, covered by the manifest
# @group   provisioning
# @secret  the value of a secret key: .tmp/secret/<basename> (secret add) -> stage/<stage>/kenv/<key> (0600), moved by the running script; the kept file goes
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that are secrets
# @example elebake stage kenv add daily-v1 loader.trust.kernellock.rescue zfs:zcard/ROOT/rescue
# @see     stage kenv drop
# @see     stage require
# @see     stage loaderconf mk
# @see     secret add
#@end
__stage_kenv_add3() {
        if secret_kenv "$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv secret add $(sq "$1") $(sq "$2") $(sq "$3")"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv value add $(sq "$1") $(sq "$2") $(sq "$3")"
        fi
}

#@help ___stage_kenv_value_add3
# @command stage kenv value add <stage> <key> <value>
# @summary The way of 'stage kenv add' for a public key: it names no secret, the stage exists; then the record is written, or found unchanged
# @group   provisioning
# @internal
# @see     stage kenv add
#@end
___stage_kenv_value_add3() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv public $(sq "$2")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv write '$1' '$2' $(sq "$3")"
}

#@help __stage_kenv_public1
# @command stage kenv public <key>
# @summary The key names no secret (its leaf is none of ELEBAKE_KENV_MASK: salts, answers): a comment line, else an error line -- a secret never travels as an argument; it is named (secret add) or made where it is stored
# @group   provisioning
# @internal
# @see     stage kenv add
# @see     stage kenv secret add
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that are secrets
#@end
__stage_kenv_public1() {
        if secret_kenv "$1"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error $(sq "stage kenv add: $(printf '%s' "$1" | tr -d "'") is a secret and never travels as an argument (trace, ps, history) -- secret add <basename>, then stage kenv add <stage> <key> <basename> | stage kenv random <stage> <key> <bytes>")"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'the kenv key names no secret'"
        fi
}

#@help __stage_kenv_key_valid1
# @command stage kenv key valid <key>
# @summary The key is loader.trust.<gate>.<leaf> (a-z, 0-9, ., _, -): a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage kenv secret add
# @see     stage kenv random
#@end
__stage_kenv_key_valid1() {
        if printf '%s\n' "$1" | grep -qx 'loader\.trust\.[a-z][a-z0-9._-]*'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'kenv key $1 named'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage kenv: the key is loader.trust.<gate>.<leaf> (a-z, 0-9, ., _, -)'"
        fi
}

#@help ___stage_kenv_secret_add3
# @command stage kenv secret add <stage> <key> <basename>
# @summary The way of 'stage kenv add' for a secret key (a leaf of ELEBAKE_KENV_MASK: a salt, an answer hash): the key is named, the stage exists, the secret <basename> is at hand (secret add); then the running script moves its line into the record -- or finds the record unchanged -- and the kept file goes
# @group   provisioning
# @internal
# @secret  the value: .tmp/secret/<basename> -> stage/<stage>/kenv/<key> (0600), moved by the running script; the kept file is removed; 'stage loaderconf mk' writes it to boot/loader.trust.conf, which rides on the medium in clear
# @see     stage kenv add
# @see     secret add
#@end
___stage_kenv_secret_add3() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv key valid $(sq "$2")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret exists $(sq "$3")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv secret write '$1' '$2' '$3'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret drop '$3'"
}

#@help __stage_kenv_secret_write3
# @command stage kenv secret write <stage> <key> <basename>
# @summary The record is there already: rewrite to 'stage kenv secret same', else to 'stage kenv secret record'
# @group   provisioning
# @internal
# @see     stage kenv secret add
#@end
__stage_kenv_secret_write3() {
        if test -f "$ELEBAKE_BASE/stage/$1/kenv/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv secret same '$1' '$2' '$3'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv secret record '$1' '$2' '$3'"
        fi
}

#@help _stage_kenv_secret_same3
# @command stage kenv secret same <stage> <key> <basename>
# @summary Act terminal: the script that compares the line of the kept secret with the record -- identical is a note (unchanged), different an error and exit 1 (immutable, drop first). The lines stay in the script
# @group   provisioning
# @internal
# @secret  the value: read by the running script from .tmp/secret/<basename> and from the record, compared there, printed nowhere
# @see     stage kenv secret add
#@end
_stage_kenv_secret_same3() {
        cat <<EOF
a=""; b=""; IFS= read -r a < '$ELEBAKE_BASE/.tmp/secret/$3' || :; IFS= read -r b < '$ELEBAKE_BASE/stage/$1/kenv/$2' || :
if [ -n "\$a" ] && [ "\$a" = "\$b" ]; then unset a b; printf '%s\\n' '# kenv $2 of $1 already recorded (unchanged)' >&2
else unset a b; printf '# Error: %s\\n' 'stage kenv add: $2 of $1 exists with a different value (immutable; stage kenv drop first)' >&2; exit 1; fi
EOF
}

#@help _stage_kenv_secret_record3
# @command stage kenv secret record <stage> <key> <basename>
# @summary Act terminal: the script that reads the line of the kept secret, checks that it fits one loader.conf line (not empty, no double quotes, no backslashes) and writes it as kenv/<key> of the stage, directory 0700, file 0600 (umask 077 before the write); a line that does not fit is an error and exit 1, nothing written
# @group   provisioning
# @internal
# @secret  the value: .tmp/secret/<basename> -> stage/<stage>/kenv/<key>, by the running script (shell builtins only: no process sees it as an argument)
# @see     stage kenv secret add
#@end
_stage_kenv_secret_record3() {
        cat <<EOF
umask 077
l=""; IFS= read -r l < '$ELEBAKE_BASE/.tmp/secret/$3' || :
case "\$l" in ''|*[\\"\\\\]*) unset l; printf '# Error: %s\\n' 'stage kenv add: the secret $3 must be one loader.conf value (not empty, no double quotes, no backslashes)' >&2; exit 1 ;; esac
$MODIFY_DIR_CREATE '$ELEBAKE_BASE/stage/$1/kenv' && $MODIFY_FILE_PERMS 0700 '$ELEBAKE_BASE/stage/$1/kenv' && printf '%s\\n' "\$l" > '$ELEBAKE_BASE/stage/$1/kenv/$2' && $MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/stage/$1/kenv/$2' || { unset l; printf '# Error: %s\\n' 'stage kenv add: cannot write $2 of $1' >&2; exit 1; }
unset l; printf '%s\\n' '# kenv $2 of $1 recorded (stage loaderconf mk writes it)' >&2
EOF
}

#@help ___stage_kenv_random3
# @command stage kenv random <stage> <key> <bytes>
# @summary Make a secret where it is stored: <bytes> random bytes (8..64) from openssl rand, as hex, become the kenv record <key> of the stage -- written by the running script straight into the record. Nobody types the value and no command line, trace or history carries it. For the salt of the sentinel answers: loader.trust.<loader-gate>.salt. Immutable: an existing record is refused (drop first)
# @group   provisioning
# @secret  the value: made by the running script (openssl rand) -> stage/<stage>/kenv/<key> (0600); 'stage loaderconf mk' writes it to boot/loader.trust.conf, which rides on the medium in clear
# @example elebake stage kenv random daily-v1 loader.trust.kernellock.salt 16
# @see     stage kenv secret add
# @see     answer add
#@end
___stage_kenv_random3() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv key valid $(sq "$2")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" secret random bytes valid $(sq "$3")"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv absent '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv random record '$1' '$2' '$3'"
}

#@help __stage_kenv_absent2
# @command stage kenv absent <stage> <key>
# @summary The stage has no such kenv record yet: a comment line, else an error line (immutable; drop first)
# @group   provisioning
# @internal
# @see     stage kenv random
#@end
__stage_kenv_absent2() {
        if test -e "$ELEBAKE_BASE/stage/$1/kenv/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage kenv: $2 of $1 exists (immutable; stage kenv drop first)'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'no kenv $2 of $1 yet'"
        fi
}

#@help _stage_kenv_random_record3
# @command stage kenv random record <stage> <key> <bytes>
# @summary Act terminal: the script that writes the hex of the random bytes as kenv/<key> of the stage, directory 0700, file 0600 (umask 077 before the write); a failed openssl is an error and exit 1, the record removed
# @group   provisioning
# @internal
# @secret  the value: openssl rand -> shell builtin printf -> the record; no argument, no output
# @see     stage kenv random
#@end
_stage_kenv_random_record3() {
        cat <<EOF
umask 077
$MODIFY_DIR_CREATE '$ELEBAKE_BASE/stage/$1/kenv' && $MODIFY_FILE_PERMS 0700 '$ELEBAKE_BASE/stage/$1/kenv' || exit 1
v=\$(openssl rand -hex '$3') && [ "\${#v}" -eq "\$(($3 * 2))" ] && printf '%s\\n' "\$v" > '$ELEBAKE_BASE/stage/$1/kenv/$2' && $MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/stage/$1/kenv/$2' || { unset v; rm -f '$ELEBAKE_BASE/stage/$1/kenv/$2'; printf '# Error: %s\\n' 'stage kenv random: no random bytes for $2 of $1 -- nothing recorded' >&2; exit 1; }
unset v; printf '%s\\n' '# kenv $2 of $1: $3 random bytes recorded (stage loaderconf mk writes it)' >&2
EOF
}

#@help __stage_kenv_write3
# @command stage kenv write <stage> <key> <value>
# @summary The record is there already: rewrite to 'stage kenv rewrite', else to 'stage kenv store'
# @group   provisioning
# @internal
# @see     stage kenv add
#@end
__stage_kenv_write3() {
        if test -f "$ELEBAKE_BASE/stage/$1/kenv/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv rewrite '$1' '$2' $(sq "$3")"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv store '$1' '$2' $(sq "$3")"
        fi
}

#@help __stage_kenv_rewrite3
# @command stage kenv rewrite <stage> <key> <value>
# @summary An existing record with the identical value is a no-op (a comment line); a different one is refused -- drop first
# @group   provisioning
# @internal
# @see     stage kenv add
#@end
__stage_kenv_rewrite3() {
        if test "$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/$2" 2>/dev/null)" = "$3"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" note 'kenv $2 of $1 already recorded (unchanged)'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage kenv add: $2 of $1 exists with a different value (immutable; stage kenv drop first)'"
        fi
}

#@help __stage_kenv_store3
# @command stage kenv store <stage> <key> <value>
# @summary The key is loader.trust.<gate>.<leaf> (a-z, 0-9, ., _, -) and the value fits one loader.conf line (no double quotes, backslashes or newlines): rewrite to 'stage kenv record', else an error line
# @group   provisioning
# @internal
# @see     stage kenv add
#@end
__stage_kenv_store3() {
        if printf '%s\n' "$2" | grep -qx 'loader\.trust\.[a-z][a-z0-9._-]*' && ! printf '%s' "$3" | grep -q '["\\]' && test "$(printf '%s' "$3" | wc -l | tr -d ' ')" -eq 0; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv record '$1' '$2' $(sq "$3")"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage kenv add: invalid key or value (loader.trust.<gate>.<leaf>; one loader.conf line): $2'"
        fi
}

#@help _stage_kenv_record3
# @command stage kenv record <stage> <key> <value>
# @summary Act terminal: write kenv/<key> of the stage, directory 0700, file 0600
# @group   provisioning
# @internal
# @see     stage kenv add
#@end
_stage_kenv_record3() {
        printf '%s\n' "$MODIFY_DIR_CREATE '$ELEBAKE_BASE/stage/$1/kenv'"
        printf '%s\n' "$MODIFY_FILE_PERMS 0700 '$ELEBAKE_BASE/stage/$1/kenv'"
        printf '%s\n' "printf '%s\\n' $(sq "$3") > '$ELEBAKE_BASE/stage/$1/kenv/$2'"
        printf '%s\n' "$MODIFY_FILE_PERMS 0600 '$ELEBAKE_BASE/stage/$1/kenv/$2'"
        emit_note "kenv $2 of $1 recorded (stage loaderconf mk writes it)"
}

#@help ___stage_baseline_prompt2
# @command stage baseline prompt <stage> <MACRO>
# @summary Set a string baseline from a HIDDEN line: the word is read twice on the terminal when the batch runs, both must match, and PBKDF2-HMAC-SHA512 over it -- salted with the first eight bytes of the stage's LOADER_TRUST_RECORD_SALT, 100000 rounds, 32 bytes, hex: what the loader derives with GELI's pkcs5v2 and compares -- becomes the string baseline <MACRO> of the stage. The one use today: LOADER_TRUST_UNLOCK_SECRET, the passphrase unlock_act asks for the informed decision on a deviation; the hash opens nothing and tells no second role apart, so it may live in the signed loader (the three-factor design), and the rounds make a card thief's guessing slow. The word reaches neither argv, history nor the batch text. The record salt must stand first (stage baseline add LOADER_TRUST_RECORD_SALT). Baselines are immutable: stage baseline drop <stage> <MACRO> first to change it
# @group   provisioning
# @example elebake stage baseline prompt daily-v1 LOADER_TRUST_UNLOCK_SECRET
# @see     stage baseline add
# @see     stage baseline drop
#@end
___stage_baseline_prompt2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline name valid '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline exists '$1' LOADER_TRUST_RECORD_SALT"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline prompt read '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline secret add '$1' '$2' string 'prompt-$1-$2'"
}

#@help _stage_baseline_prompt_read2
# @command stage baseline prompt read <stage> <MACRO>
# @summary Act terminal: the script that reads the word twice on /dev/tty with echo off, refuses empty or differing entries, derives PBKDF2-HMAC-SHA512 (openssl enc -pbkdf2 -md sha512, 100000 rounds, the salt the first eight bytes of the stage's record salt, read by the script from the record; the loader's pkcs5v2 is GELI's, SHA512) and writes the 64 hex digits of the key to .tmp/secret/prompt-<stage>-<MACRO> of the database (0600) -- the word never leaves the script, the key never leaves the file
# @group   provisioning
# @internal
# @secret  the word: /dev/tty -> the running script -> openssl on stdin; gone with the script
# @secret  the key (a hash of the word): openssl -> .tmp/secret/prompt-<stage>-<MACRO> (0600) -> the record, by name (stage baseline secret add)
# @secret  the salt: read by the running script from the record; its first eight bytes are an argument of openssl (-S) while it runs -- visible in ps(1) to this user and root for that moment, in no trace
# @see     stage baseline prompt
#@end
_stage_baseline_prompt_read2() {
        cat <<EOF
{ : < /dev/tty; } 2>/dev/null || { printf '# Error: %s\\n' 'stage baseline prompt: needs a terminal to read the word hidden' >&2; exit 1; }
umask 077
s=""; x=""; read -r x s < '$ELEBAKE_BASE/stage/$1/baselines/LOADER_TRUST_RECORD_SALT' || :
s=\$(printf '%s' "\$s" | head -c 8 | od -An -tx1 | tr -d ' \\n')
[ -n "\$s" ] || { unset s x; printf '# Error: %s\\n' 'stage baseline prompt: no record salt in stage $1 (stage baseline random $1 LOADER_TRUST_RECORD_SALT 16)' >&2; exit 1; }
printf '%s for $1 (hidden): ' '$2' > /dev/tty; stty -echo < /dev/tty; IFS= read -r a < /dev/tty; stty echo < /dev/tty; printf '\\n' > /dev/tty
printf 'Again: ' > /dev/tty; stty -echo < /dev/tty; IFS= read -r b < /dev/tty; stty echo < /dev/tty; printf '\\n' > /dev/tty
[ -n "\$a" ] && [ "\$a" = "\$b" ] || { unset a b s x; printf '# Error: %s\\n' 'stage baseline prompt: the two entries differ or are empty -- nothing done' >&2; exit 1; }
mkdir -p '$ELEBAKE_BASE/.tmp/secret' && chmod 0700 '$ELEBAKE_BASE/.tmp/secret' && { printf '%s' "\$a" | openssl enc -aes-256-cbc -pbkdf2 -iter 100000 -md sha512 -S "\$s" -pass stdin -P | sed -n 's/^key=//p' | tr 'A-F' 'a-f'; } > '$ELEBAKE_BASE/.tmp/secret/prompt-$1-$2'; unset a b s x
EOF
}

#@help ___stage_kenv_drop2
# @command stage kenv drop <stage> <key>
# @summary Remove one loader.trust.* value of the stage: the stage and the record exist, then it is erased
# @group   provisioning
# @see     stage kenv add
#@end
___stage_kenv_drop2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv exists '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv erase '$1' '$2'"
}

#@help __stage_kenv_exists2
# @command stage kenv exists <stage> <key>
# @summary The kenv record of the stage is there: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage kenv drop
#@end
__stage_kenv_exists2() {
        if test -f "$ELEBAKE_BASE/stage/$1/kenv/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'kenv $2 of $1 recorded'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'no kenv $2 of $1'"
        fi
}

#@help _stage_kenv_erase2
# @command stage kenv erase <stage> <key>
# @summary Act terminal: remove kenv/<key> of the stage
# @group   provisioning
# @internal
# @see     stage kenv drop
#@end
_stage_kenv_erase2() {
        printf '%s\n' "$MODIFY_FILE_REMOVE '$ELEBAKE_BASE/stage/$1/kenv/$2'"
        emit_note "kenv $2 of $1 dropped"
}

#@help ___stage_kenv_show1
# @command stage kenv show <stage> [<key>]
# @summary Show the stage's loader.trust.* values (or one) as the lines loaderconf mk would write: one 'stage kenv show <stage> <key>' per record; none is a note
# @group   provisioning
# @example elebake stage kenv show daily-v1
# @see     stage kenv add
#@end
___stage_kenv_show1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        local f="" lines=0
        for f in "$ELEBAKE_BASE/stage/$1"/kenv/*; do
                [ -f "$f" ] || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv show '$1' '${f##*/}'"
                lines=$((lines + 1))
        done
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'no kenv of $1 -- stage kenv add $1 <key> <value>'"
}

#@help ___stage_kenv_show2
# @internal 2-arg sibling of 'stage kenv show': the record exists, then its loader.conf line
#@end
___stage_kenv_show2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv exists '$1' '$2'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv render show '$1' '$2'"
}

#@help _stage_kenv_render_show2
# @command stage kenv render show <stage> <key>
# @summary Print one conf value as its loader.conf line, prefixed; the value of a secret (a leaf of ELEBAKE_KENV_MASK) is not read and shows as <redacted>
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that are secrets
# @group   provisioning
# @internal
# @see     stage kenv show
#@end
_stage_kenv_render_show2() {
        if secret_kenv "$2"; then
                printf '# %s="<redacted>"\n' "$2"
        else
                printf '# %s="%s"\n' "$2" "$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/$2" 2>/dev/null)"
        fi
}

#@help ___stage_dump_kenv2
# @internal dump block (cat-pinned): one 'stage kenv add' replay per record; a secret (a leaf of ELEBAKE_KENV_MASK) is not read: its record travels as a file of the bundle, one 'stage import <as> kenv <path>'; read from <stage>, written for the stage name <as>
# @secret  the value of a secret kenv record: not read; record file -> bundle -> record file, by path
# @env     ELEBAKE_ARCHIVE_BASE  the prefix the emitted paths are written against
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that are secrets
#@end
___stage_dump_kenv2() {
        local f="" declared=no
        for f in "$ELEBAKE_BASE/stage/$1"/kenv/*; do
                [ -f "$f" ] || continue
                test "$declared" = yes || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage import '$2' 'kenv'"
                declared=yes
                secret_kenv "${f##*/}" && printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage import '$2' 'kenv' \"\$ELEBAKE_ARCHIVE_BASE/stage/$1/kenv/${f##*/}\""
                secret_kenv "${f##*/}" && continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add '$2' '${f##*/}' $(sq "$(sed -n 1p "$f" 2>/dev/null)")"
        done
}

#@help ___stage_kenv_learn3
# @command stage kenv learn <stage> <key> <kenv-variable>
# @summary Take a value from THIS machine's kenv when the batch runs -- what a trusted boot's loader published -- and record it as 'stage kenv add <stage> <key> <value>': the way a key expectation (expectation add ... key ...) gets its value, e.g. loader.trust.kernellock.pcr.expected from loader.trust.kernellock.pcr.sha256. The loader reads it from loader.trust.conf, so learning changes the conf (stage loaderconf mk, include, sign, push), never the binary. Assumes: the boot that published the value was the owner's own, on the intended firmware -- learning on a tampered platform bakes the tampering in
# @group   provisioning
# @example elebake stage kenv learn daily-v1 loader.trust.kernellock.pcr.expected loader.trust.kernellock.pcr.sha256
# @see     stage kenv add
# @see     expectation add
# @see     stage baseline learn
#@end
___stage_kenv_learn3() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv learn valid '$2' '$3'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv fetched drop '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv fetch '$1' '$3'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv learn read '$1' '$2' '$3'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv fetched drop '$1'"
}

#@help __stage_kenv_learn_valid2
# @command stage kenv learn valid <key> <kenv-variable>
# @summary The key is a loader.trust.* name a kenv record may carry and the variable a loader.trust.* name: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage kenv learn
#@end
__stage_kenv_learn_valid2() {
        if printf '%s\n' "$1" | grep -qx 'loader\.trust\.[a-z][a-z0-9._]*' && printf '%s\n' "$2" | grep -qx 'loader\.trust\..*'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'learn $1 from $2'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage kenv learn: the key and the variable are loader.trust.* names: $1 $2'"
        fi
}

#@help __stage_kenv_learn_read3
# @command stage kenv learn read <stage> <key> <kenv-variable>
# @summary The variable, as stage kenv fetch left it in the scratch, has a value that fits a loader.conf line (no quotes, backslashes, newlines): rewrite to 'stage kenv add <stage> <key> <value>', else an error line (boot the provisioned loader here first); a secret (key or variable with a leaf of ELEBAKE_KENV_MASK) is not read: rewrite to 'stage kenv learn secret', which takes the scratch on by name
# @group   provisioning
# @internal
# @secret  the value of a secret variable: kenv -> stage/<stage>/kenv.fetched (0600) -> .tmp/secret/kenv-fetched-<stage> -> the record
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that are secrets
# @see     stage kenv learn
#@end
__stage_kenv_learn_read3() {
        local value=""
        if secret_kenv "$2" || secret_kenv "$3"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv learn secret '$1' '$2'"
                return
        fi
        value=$(cat "$ELEBAKE_BASE/stage/$1/kenv.fetched" 2>/dev/null)
        if test -n "$value" && ! printf '%s' "$value" | grep -q '["\\]' && test "$(printf '%s' "$value" | wc -l | tr -d ' ')" -eq 0; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add '$1' '$2' $(sq "$value")"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage kenv learn: $3 has no value in this kenv (boot the provisioned loader here first; stage kenv fetch reads it as root)'"
        fi
}

#@help ___stage_kenv_learn_secret2
# @command stage kenv learn secret <stage> <key>
# @summary The way of 'stage kenv learn' for a secret: the fetched value becomes the kept secret kenv-fetched-<stage>, then 'stage kenv secret add' moves it into the record
# @group   provisioning
# @internal
# @secret  the value: stage/<stage>/kenv.fetched (0600) -> .tmp/secret/kenv-fetched-<stage> (0600) -> stage/<stage>/kenv/<key> (0600), by the running scripts
# @see     stage kenv learn
#@end
___stage_kenv_learn_secret2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv learn stash '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv secret add '$1' '$2' 'kenv-fetched-$1'"
}

#@help _stage_kenv_learn_stash1
# @command stage kenv learn stash <stage>
# @summary Act terminal: the script that makes the first line of the fetched value (stage/<stage>/kenv.fetched) the kept secret .tmp/secret/kenv-fetched-<stage> (directory 0700, file 0600: umask 077 before the write)
# @group   provisioning
# @internal
# @secret  the value: stage/<stage>/kenv.fetched -> .tmp/secret/kenv-fetched-<stage>, read and written by shell builtins of the running script
# @see     stage kenv learn secret
#@end
_stage_kenv_learn_stash1() {
        cat <<EOF
umask 077
l=""; IFS= read -r l < '$ELEBAKE_BASE/stage/$1/kenv.fetched' || :
mkdir -p '$ELEBAKE_BASE/.tmp/secret' && chmod 0700 '$ELEBAKE_BASE/.tmp/secret' && printf '%s\\n' "\$l" > '$ELEBAKE_BASE/.tmp/secret/kenv-fetched-$1' || { unset l; printf '# Error: %s\\n' 'stage kenv learn: cannot keep the fetched value' >&2; exit 1; }
unset l
EOF
}

#@help _stage_kenv_fetch2
# @command stage kenv fetch <stage> <kenv-variable>
# @summary Act terminal: the value of the variable from the running kenv into the stage's scratch kenv.fetched (0600, handed to the owner of the database); a variable without a value leaves the scratch empty. mac_bootlock lets only root read loader.trust.*, so the profile pins it to sudo sh
# @group   provisioning
# @internal
# @see     stage kenv learn
# @see     stage baseline learn
#@end
_stage_kenv_fetch2() {
        local file="$ELEBAKE_BASE/stage/$1/kenv.fetched"
        printf '%s\n' "umask 077; kenv -q $(sq "$2") > $(sq "$file") 2>/dev/null; chown $(sq "$(id -un)") $(sq "$file")"
}

#@help _stage_kenv_fetched_drop1
# @command stage kenv fetched drop <stage>
# @summary Act terminal: the scratch of stage kenv fetch removed -- before the fetch, so a fetch that is shown and not run leaves nothing an earlier one wrote, and after the value is recorded
# @group   provisioning
# @internal
# @see     stage kenv fetch
#@end
_stage_kenv_fetched_drop1() {
        printf '%s\n' "$MODIFY_FILE_REMOVE $(sq "$ELEBAKE_BASE/stage/$1/kenv.fetched")"
}

#@help ___stage_keys1
# @command stage keys <stage>
# @summary The kenv records the bound claims read at run time: per loader phase the stage binds (enum phase of the checkout's policy.h with a policy record) one 'stage keys phase <stage> <phase>' -- the stack grows to the right until the claim is known, then 'stage kenv demand' names the key (a note with the value, or MISSING with the remedy stage kenv learn; a missing key skips the claim, it never blocks loaderconf mk)
# @group   provisioning
# @internal
# @see     stage require
# @see     stage keys phase
# @see     stage kenv learn
#@end
___stage_keys1() {
        local ph="" lines=0 loc="$ELEBAKE_BASE/stage/$1/work/stand/efi/loader/local"
        for ph in $(sed -n '/enum phase {/,/};/p' "$loc/policy.h" 2>/dev/null | grep -o 'PHASE_[A-Z_]*'); do
                [ -f "$ELEBAKE_BASE/stage/$1/phases/$ph" ] || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage keys phase '$1' '$ph'"
                lines=$((lines + 1))
        done
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'stage $1 binds no loader phase: no kenv record demanded'"
}

#@help ___stage_keys_phase2
# @command stage keys phase <stage> <phase>
# @summary Every policy the phase record binds (stage/<stage>/phases/<phase>): one 'stage keys policy <stage> <policy>' each; a phase without a policy is a comment line
# @group   provisioning
# @internal
# @see     stage keys
# @see     stage keys policy
#@end
___stage_keys_phase2() {
        local p="" lines=0
        while read -r p; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage keys policy '$1' '$p'"
                lines=$((lines + 1))
        done 2>/dev/null < "$ELEBAKE_BASE/stage/$1/phases/$2"
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'phase $2 of stage $1 binds no policy'"
}

#@help ___stage_keys_policy2
# @command stage keys policy <stage> <policy>
# @summary The gate of the policy (foundation/policies/<policy>) and every claim of that gate (foundation/gates/<gate>/claims): one 'stage keys claim <stage> <gate> <claim>' each; a policy without a gate is a comment line
# @group   provisioning
# @internal
# @see     stage keys phase
# @see     stage keys claim
#@end
___stage_keys_policy2() {
        local gate="" c=""
        gate=$(sed -n "s/^gate //p" "$ELEBAKE_BASE/foundation/policies/$2" 2>/dev/null)
        test -n "$gate" || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'policy $2 names no gate: no kenv record demanded'"
        test -n "$gate" && while read -r c; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage keys claim '$1' '$gate' '$c'"
        done 2>/dev/null < "$ELEBAKE_BASE/foundation/gates/$gate/claims"
}

#@help ___stage_keys_claim3
# @command stage keys claim <stage> <gate> <claim>
# @summary The expectation of the claim (foundation/claims/<claim>, fourth word) read: type key demands its kenv record -- 'stage kenv demand <stage> <gate> claim <claim> <key>'; any other type is a comment line (the claim reads no kenv value)
# @group   provisioning
# @internal
# @see     stage keys policy
# @see     stage kenv demand
#@end
___stage_keys_claim3() {
        local m="" d="" pb="" exp="" type="" label="" value=""
        read -r m d pb exp 2>/dev/null < "$ELEBAKE_BASE/foundation/claims/$3"
        read -r type label value 2>/dev/null < "$ELEBAKE_BASE/foundation/expectations/$exp"
        if test "$type" = key; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv demand '$1' '$2' 'claim $3' '$value'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'claim $3 of gate $2 reads no kenv value (expectation $exp is $(optional_get_or_else type 'absent'), not key)'"
        fi
}

#@help ___stage_require1
# @command stage require <stage>
# @summary Report what the stage's BOUND loader policies demand: the loader.trust.<gate>.<leaf> keys the actions read at boot (parsed from the kenv(a, ...) calls in the checkout's action.c, attributed per gate), each with its kenv record or MISSING; the gate-free leafs the boot itself reads (template/tbl/boot-leafs.tbl: the TPM key file, the GELI dialog); then the LOADER_TRUST_* baselines the measurements and actions consume without a code default, each ok or MISSING. With a container argument: the demands of that container's bound measurements on the boot tree
# @group   provisioning
# @example elebake stage require daily-v1
# @see     stage kenv add
# @see     stage loaderconf mk
# @see     stage requirements ensure earlboot
#@end
___stage_require1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage checkout exists '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'require of $1 (bound actions -> kenv leafs)'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage leafs '$1' demand"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'kenv leafs the boot reads before any gate (template/tbl/boot-leafs.tbl):'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage boot leafs '$1' demand"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'kenv records the bound claims read at run time (key expectations; stage kenv learn):'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage keys '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'baselines the bound measurements and actions demand (no default in the code):'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baselines report '$1'"
}

#@help ___stage_leafs2
# @command stage leafs <stage> <require|demand>
# @summary Every LOADER phase of the stage (enum phase of the checkout's policy.h) with a policy record: 'stage phase leafs <stage> <phase> <verb>' -- require ends in an error line at a missing conf value, demand in a note. The kenv leafs are the loader's (loader.trust.conf); the sh containers' actions of SYSINIT, STARTUP and the other runtime phases read no kenv and share names with loader actions (sentinel_act), so their phases are not walked
# @group   provisioning
# @internal
# @see     stage require
# @see     stage loaderconf mk
#@end
___stage_leafs2() {
        local ph="" lines=0 loc="$ELEBAKE_BASE/stage/$1/work/stand/efi/loader/local"
        for ph in $(sed -n '/enum phase {/,/};/p' "$loc/policy.h" 2>/dev/null | grep -o 'PHASE_[A-Z_]*'); do
                [ -f "$ELEBAKE_BASE/stage/$1/phases/$ph" ] || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage phase leafs '$1' '$ph' '$2'"
                lines=$((lines + 1))
        done
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'stage $1 binds no loader phase: no leaf demanded'"
}

#@help ___stage_phase_leafs3
# @command stage phase leafs <stage> <phase> <require|demand>
# @summary Every policy the phase binds: 'stage policy leafs <stage> <policy> <verb>'
# @group   provisioning
# @internal
# @see     stage leafs
#@end
___stage_phase_leafs3() {
        local p="" lines=0
        while read -r p; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage policy leafs '$1' '$p' '$3'"
                lines=$((lines + 1))
        done 2>/dev/null < "$ELEBAKE_BASE/stage/$1/phases/$2"
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'phase $2 of stage $1 binds no policy'"
}

#@help ___stage_policy_leafs3
# @command stage policy leafs <stage> <policy> <require|demand>
# @summary The policy's gate and every trigger it lists: 'stage trigger leafs <stage> <gate> <trigger> <verb>'
# @group   provisioning
# @internal
# @see     stage phase leafs
#@end
___stage_policy_leafs3() {
        local gate="" t="" lines=0
        gate=$(sed -n "s/^gate //p" "$ELEBAKE_BASE/foundation/policies/$2" 2>/dev/null)
        sed -n "s/^trigger //p" "$ELEBAKE_BASE/foundation/policies/$2" 2>/dev/null | while read -r t; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage trigger leafs '$1' '$gate' '$t' '$3'"
        done
        grep -qs "^trigger " "$ELEBAKE_BASE/foundation/policies/$2" || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'policy $2 fires no trigger: no leaf demanded'"
}

#@help ___stage_trigger_leafs4
# @command stage trigger leafs <stage> <gate> <trigger> <require|demand>
# @summary Every action the trigger names: one 'stage action leafs <stage> <gate> <action> <verb>' per leaf of its action expression
# @group   provisioning
# @internal
# @see     stage policy leafs
# @env     ELEBAKE_TEMPLATE_DIR  the shipped templates: awk/when-expr.awk compiles the expression
#@end
___stage_trigger_leafs4() {
        local when="" action="" a=""
        read -r when action 2>/dev/null < "$ELEBAKE_BASE/foundation/triggers/$3"
        for a in $(awk -v e="$action" -v kind=action -v mode=leaves -f "$ELEBAKE_TEMPLATE_DIR/awk/when-expr.awk" 2>/dev/null); do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage action leafs '$1' '$2' '$a' '$4'"
        done
}

#@help ___stage_action_leafs4
# @command stage action leafs <stage> <gate> <action> <require|demand>
# @summary Every kenv leaf the action reads (template/awk/action-leafs.awk over the checkout's action.c, the action_<name>() body): 'stage kenv <verb> <stage> <gate> <action> <leaf>'; an action reading none says so
# @env     ELEBAKE_TEMPLATE_DIR  the template directory (awk programs, tables)
# @group   provisioning
# @internal
# @see     stage kenv demand
# @see     stage kenv require
#@end
___stage_action_leafs4() {
        local leaf="" lines=0
        awk -v action="${3%_act}" -f "$ELEBAKE_TEMPLATE_DIR/awk/action-leafs.awk" "$ELEBAKE_BASE/stage/$1/work/stand/efi/loader/local/action.c" 2>/dev/null | while read -r leaf; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv '$4' '$1' '$2' '$3' '$leaf'"
        done
        awk -v action="${3%_act}" -f "$ELEBAKE_TEMPLATE_DIR/awk/action-leafs.awk" "$ELEBAKE_BASE/stage/$1/work/stand/efi/loader/local/action.c" 2>/dev/null | grep -q . || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'action $3 reads no kenv leaf'"
}

#@help __stage_kenv_demand4
# @command stage kenv demand <stage> <gate> <action> <leaf>
# @summary The stage has a kenv record for loader.trust.<gate>.<leaf>: a note with the value (a secret, a leaf of ELEBAKE_KENV_MASK, is not read: <redacted>), else a note MISSING with the remedy
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that are secrets
# @group   provisioning
# @internal
# @see     stage action leafs
#@end
__stage_kenv_demand4() {
        local value='<redacted>'
        secret_kenv "loader.trust.$2.$4" || value=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/loader.trust.$2.$4" 2>/dev/null)
        if test -f "$ELEBAKE_BASE/stage/$1/kenv/loader.trust.$2.$4"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log $(sq "  loader.trust.$2.$4  ($3)  = $value")"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '  loader.trust.$2.$4  ($3)  MISSING -- stage kenv add $1 loader.trust.$2.$4 <value>'"
        fi
}

#@help ___stage_boot_leafs2
# @command stage boot leafs <stage> <require|demand>
# @summary The kenv leafs the boot reads before any gate, from template/tbl/boot-leafs.tbl (key, the checkout file that reads it, required|optional; template/awk/boot-leafs.awk reads the rows): one 'stage kenv boot <verb> <stage> <key> <required|optional>' per row whose file the checkout has -- require ends in an error line at a missing required value, demand in a note; a checkout without any such file is a comment line
# @env     ELEBAKE_TEMPLATE_DIR  the template directory (tables, awk programs)
# @group   provisioning
# @internal
# @see     stage require
# @see     stage loaderconf mk
# @see     stage kenv boot demand
#@end
___stage_boot_leafs2() {
        local row="" key="" file="" need="" lines=0 loc="$ELEBAKE_BASE/stage/$1/work/stand/efi/loader/local"
        for row in $(awk -f "$ELEBAKE_TEMPLATE_DIR/awk/boot-leafs.awk" "$ELEBAKE_TEMPLATE_DIR/tbl/boot-leafs.tbl"); do
                key=${row%%|*}; need=${row##*|}; file=${row#*|}; file=${file%|*}
                test -f "$loc/$file" || continue
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv boot '$2' '$1' '$key' '$need'"
                lines=$((lines + 1))
        done
        test "$lines" -gt 0 || printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'the checkout of $1 reads no boot leaf'"
}

#@help __stage_kenv_boot_demand3
# @command stage kenv boot demand <stage> <key> <required|optional>
# @summary The stage has a kenv record for the boot leaf: a note with the value (a secret is not read: <redacted>); else MISSING with the remedy for a required one, 'absent, the code default applies' for an optional one
# @group   provisioning
# @internal
# @see     stage boot leafs
#@end
__stage_kenv_boot_demand3() {
        local value='<redacted>'
        secret_kenv "$2" || value=$(sed -n 1p "$ELEBAKE_BASE/stage/$1/kenv/$2" 2>/dev/null)
        if test -f "$ELEBAKE_BASE/stage/$1/kenv/$2"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log $(sq "  $2  (boot)  = $value")"
        elif test "$3" = optional; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '  $2  (boot)  absent, the code default applies (stage kenv add $1 $2 <value> to set it)'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log '  $2  (boot)  MISSING -- stage kenv add $1 $2 <value>'"
        fi
}

#@help __stage_kenv_boot_require3
# @command stage kenv boot require <stage> <key> <required|optional>
# @summary The stage has a kenv record for the boot leaf, or the leaf is optional: a comment; else an error line
# @group   provisioning
# @internal
# @see     stage boot leafs
#@end
__stage_kenv_boot_require3() {
        if test -f "$ELEBAKE_BASE/stage/$1/kenv/$2" || test "$3" = optional; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment '$2 has its value or its default'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage loaderconf mk $1: no value for $2 (stage kenv add first; stage require lists it)'"
        fi
}

#@help __stage_kenv_require4
# @command stage kenv require <stage> <gate> <action> <leaf>
# @summary The stage has a kenv record for loader.trust.<gate>.<leaf>: a comment, else an error line
# @group   provisioning
# @internal
# @see     stage action leafs
#@end
__stage_kenv_require4() {
        if test -f "$ELEBAKE_BASE/stage/$1/kenv/loader.trust.$2.$4"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'loader.trust.$2.$4 has its value'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage loaderconf mk $1: no value for loader.trust.$2.$4 (stage kenv add first; stage require lists them)'"
        fi
}

#@help ___stage_loaderconf_mk1
# @command stage loaderconf mk <stage>
# @summary Write boot/loader.trust.conf of the stage from its kenv records: the stage and its checkout exist, boot/loader.conf names the file in loader_conf_files (stage edit adds it), every leaf a bound action reads and every required boot leaf (boot-leafs.tbl) has its value (stage require), then the file is written. It rides on the medium in clear, the manifest covers it (stage manifest after this)
# @group   provisioning
# @example elebake stage loaderconf mk daily-v1
# @see     stage require
# @see     stage loaderconf check
#@end
___stage_loaderconf_mk1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage checkout exists '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage loaderconf named '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv mask valid"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage leafs '$1' require"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage boot leafs '$1' require"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage loaderconf write '$1'"
}

#@help __stage_loaderconf_named1
# @command stage loaderconf named <stage>
# @summary boot/loader.conf of the stage names loader.trust.conf in loader_conf_files: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage loaderconf mk
#@end
__stage_loaderconf_named1() {
        if grep -qs "loader_conf_files=.*loader\.trust\.conf" "$ELEBAKE_BASE/stage/$1/boot/loader.conf"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'loader.conf of $1 names loader.trust.conf'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage loaderconf mk $1: boot/loader.conf must name the file: loader_conf_files="/boot/loader.trust.conf" (stage edit $1 loader.conf)'"
        fi
}

#@help __stage_kenv_mask_valid0
# @command stage kenv mask valid
# @summary ELEBAKE_KENV_MASK is - (no leaf) or words of lower-case letters, digits, _ and . (leaves of loader.trust.<gate>): a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage loaderconf mk
# @see     stage earlboot mk
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that leave the kenv once earlboot has read them
#@end
__stage_kenv_mask_valid0() {
        if printf '%s\n' "$ELEBAKE_KENV_MASK" | grep -qx -e '-' -e '[a-z][a-z0-9_.]*\( [a-z][a-z0-9_.]*\)*'; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment $(sq "kenv mask: $ELEBAKE_KENV_MASK")"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error $(sq "ELEBAKE_KENV_MASK: words of lower-case letters, digits, _ and . with one space between, or - for none: $ELEBAKE_KENV_MASK")"
        fi
}

#@help _stage_loaderconf_write1
# @command stage loaderconf write <stage>
# @summary Act terminal: the script that writes boot/loader.trust.conf.new -- elvboot.kenv.mask from ELEBAKE_KENV_MASK unless it is - (what mac_bootlock lets root unset), then the kenv records (one key="value" per record, byte order, deterministic) -- and moves it into place, mode 0644
# @group   provisioning
# @internal
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that leave the kenv once earlboot has read them
# @see     stage loaderconf mk
#@end
_stage_loaderconf_write1() {
        cat <<EOF
{ printf '# generated by elebake stage loaderconf mk -- do not edit\\n'; $(case "$ELEBAKE_KENV_MASK" in -) ;; *) printf "printf 'elvboot.kenv.mask=\"%%s\"\\\\n' %s; " "$(sq "$ELEBAKE_KENV_MASK")" ;; esac)for f in '$ELEBAKE_BASE/stage/$1'/kenv/*; do test -f "\$f" && printf '%s="%s"\\n' "\${f##*/}" "\$(sed -n 1p "\$f")"; done; } > '$ELEBAKE_BASE/stage/$1/boot/loader.trust.conf.new'
mv -f '$ELEBAKE_BASE/stage/$1/boot/loader.trust.conf.new' '$ELEBAKE_BASE/stage/$1/boot/loader.trust.conf' && chmod 0644 '$ELEBAKE_BASE/stage/$1/boot/loader.trust.conf'
printf '# loader.trust.conf of %s written -- stage manifest, sign, push to arm it\\n' '$1' >&2
EOF
}

#@help ___stage_loaderconf_check1
# @command stage loaderconf check <stage>
# @summary Regenerate loader.trust.conf from the kenv records and compare with the stage's boot/loader.trust.conf: drift per key is reported, agreement is one line -- the conf under tamper detection
# @group   provisioning
# @example elebake stage loaderconf check daily-v1
# @see     stage loaderconf mk
#@end
___stage_loaderconf_check1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage loaderconf exists '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv mask valid"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage loaderconf compare '$1'"
}

#@help __stage_loaderconf_exists1
# @command stage loaderconf exists <stage>
# @summary boot/loader.trust.conf of the stage is there: a comment line, else an error line
# @group   provisioning
# @internal
# @see     stage loaderconf check
#@end
__stage_loaderconf_exists1() {
        if test -f "$ELEBAKE_BASE/stage/$1/boot/loader.trust.conf"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'loader.trust.conf of $1 written'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'stage loaderconf check $1: no boot/loader.trust.conf (stage loaderconf mk first)'"
        fi
}

#@help _stage_loaderconf_compare1
# @command stage loaderconf compare <stage>
# @summary Act terminal: the script that renders the records to a temporary file and compares it with boot/loader.trust.conf (agreement one line, drift as a diff: - medium, + database; the value of a secret, a leaf of ELEBAKE_KENV_MASK, shows as <redacted>); the mask line as stage loaderconf write renders it
# @secret  the values: records -> a mktemp file (0600, removed) -> cmp/diff; a differing secret line is printed without its value
# @group   provisioning
# @internal
# @env     ELEBAKE_KENV_MASK  the leaves of loader.trust.<gate> that leave the kenv once earlboot has read them
# @see     stage loaderconf check
#@end
_stage_loaderconf_compare1() {
        local leaf="" mask=""
        for leaf in ${ELEBAKE_KENV_MASK#-}; do
                mask="$mask -e 's/^\\([<>] loader\\.trust\\..*\\.$(printf '%s' "$leaf" | sed 's/\./\\./g')\\)=.*/\\1=\"<redacted>\"/'"
        done
        cat <<EOF
t=\$(mktemp '$ELEBAKE_BASE/.tmp/scratch.XXXXXX') || exit 1
{ printf '# generated by elebake stage loaderconf mk -- do not edit\\n'; $(case "$ELEBAKE_KENV_MASK" in -) ;; *) printf "printf 'elvboot.kenv.mask=\"%%s\"\\\\n' %s; " "$(sq "$ELEBAKE_KENV_MASK")" ;; esac)for f in '$ELEBAKE_BASE/stage/$1'/kenv/*; do test -f "\$f" && printf '%s="%s"\\n' "\${f##*/}" "\$(sed -n 1p "\$f")"; done; } > "\$t"
if cmp -s "\$t" '$ELEBAKE_BASE/stage/$1/boot/loader.trust.conf'; then printf '# loaderconf of %s: agrees with the records\\n' '$1'; else printf '# loaderconf DRIFT of %s (- medium, + database):\\n' '$1'; diff '$ELEBAKE_BASE/stage/$1/boot/loader.trust.conf' "\$t" | sed$mask -e 's/^/#   /'; fi
rm -f "\$t"
EOF
}

#@help ___stage_require2
# @internal arity-2 sibling of 'stage require' (stage require <stage> <container>): Report what the container's bound measurements demand of the stage's boot tree (measure_bootlock: loader.conf mac_bootlock_load="YES" and boot/kernel/mac_bootlock.ko, the module the loader preloads from the manifest-covered tree), each ok or MISSING with its remedy; 'stage earlboot|elvbootd mk' refuse while one is MISSING
#@end
___stage_require2() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage check stage '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage checkout exists '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" log 'require of $1 for $2 (bound measurements -> boot tree)'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage requirements report '$2' '$1'"
}

