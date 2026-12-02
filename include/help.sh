#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# help.sh - the generated help system: the source of truth for
# mechanically assembled help.
#
# Help text is assembled from #@help doc-blocks declared above each anchor
# function. This module owns:
#   - the @defgroup taxonomy, @topic entries and the @defcompletion table (below),
#   - the runtime parser + renderer (help_render),
#   - the user-facing entry points (_help0 overview, _help1/_help2 detail),
#   - the completion back-end (_completeN: candidates for the shell from the
#     same corpus - see completion/elebake.bash).
# A doc-block that lies is a bug; hand-maintained overviews are not accepted.

# --- Help taxonomy: overview sections, ordered by @order ---------------------

#@help
# @defgroup setup  Without a database
# @order   10
#   The commands that run before a database exists: bootstrap creates one,
#   help and the manual read the shipped corpus, complete serves the shell.
#   Start here.
#@end

#@help
# @defgroup configuration  Configuration
# @order   20
#   The database's environment: the profile installed and re-synced
#   (environment init), the cache, the freeze; variables and interpreter
#   pins read and changed (setenv, getenv, unsetenv, setintp, getintp).
#@end

#@help
# @defgroup database  Database lifecycle
# @order   30
#   Back up, restore and batch-drive the database itself.
#@end

#@help
# @defgroup keys  Keys
# @order   40
#   Key registries. Records hold REFERENCES (paths, URIs, key ids) -- never
#   private material; custody stays with the token, keyring, or root file.
#@end

#@help
# @defgroup stage  Stage pipeline
# @order   50
#   A stage is one named workspace for one boot tree: bind keys, check out a
#   worktree, embed trust, build isolated, curate, sign, attest.
#@end

#@help
# @defgroup provisioning  Provisioning
# @order   60
#   The machine-bound trust expectations: the NVRAM boot marker and the
#   compiled-in baselines (local/site.mk). What turns a generic loader into
#   THIS machine's tamper detector.
#@end

#@help
# @defgroup workflow  Workflows
# @order   65
#   The recurring sequences of commands, as text to read and to type after:
#   rebuild, pcr-learn, kenv-change, baseline-relearn, inventory-drop,
#   policy-change, tpm-seal, halt-relearn, duress-reseal, restore
#   (template/workflow/*.md).
#@end

#@help
# @defgroup workflow  Workflows
# @order   65
#   The recurring sequences of commands, as text to read and to type after:
#   rebuild, pcr-learn, kenv-change, baseline-relearn, inventory-drop,
#   policy-change, tpm-seal, halt-relearn, duress-reseal, restore
#   (template/workflow/*.md).
#@end

#@help
# @defgroup workflow  Workflows
# @order   65
#   The recurring sequences of commands, as text to read and to type after:
#   rebuild, pcr-learn, kenv-change, baseline-relearn, inventory-drop,
#   policy-change, tpm-seal, halt-relearn, duress-reseal, restore
#   (template/workflow/*.md).
#@end

#@help
# @defgroup deploy  Medium
# @order   70
#   The physical boot medium: bind it, back up its loader, swap, roll back.
#@end

#@help
# @defgroup diagnostics  Diagnostics
# @defgroup foundation  Trust foundation (catalogs and, soon, claims/gates/policies)
# @order   80
#   Toolchain readiness checks; each backend answers for itself.
#@end

#@help
# @topic Inspect-by-default
# @group setup
#   Pipeline commands PRINT their shell: review, then append '| sh' to run
#   ('| sudo sh' where the ESP or root-only keys are involved). Bookkeeping
#   (add/bind/setenv/filter) is pinned to sh and acts directly.
#   Experienced users may flip the safety default so EVERY terminal acts:
#   elebake setenv ELEBAKE_TERMINAL_INTERPRETER sh
#   (inspect any single command via setintp <family> cat, or per run
#   under an explicit interpreter).
#@end

# --- Completion sources: where a usage placeholder takes its candidates ------
# One line per placeholder name as it appears in @command usages. 'elebake
# complete' (the bash-completion back-end) resolves a placeholder through this
# table; a command block overrides one name with '@completion <name> <source>'
# (bootstrap/destroy: <name> is a database). A name listed here is a
# placeholder wherever it appears in <...>; a word in <...> that is NOT listed
# is a literal alternative (<exist|verify>, <path|->, <stage>|all). Sources are
# the vocabulary of complete_values() below; 'none' offers nothing (free
# text). Architecture test C checks that every <placeholder> resolves.

#@help
# @defcompletion stage         stage
# @defcompletion medium        medium
# @defcompletion key           key
# @defcompletion backend       backend
# @defcompletion VAR           env-var
# @defcompletion profile       profile
# @defcompletion function      interpreter-fn
# @defcompletion command       command-path
# @defcompletion location      layer
# @defcompletion layer         layer
# @defcompletion claim         foundation-claim
# @defcompletion gate          foundation-gate
# @defcompletion policy        foundation-policy
# @defcompletion trigger       foundation-trigger
# @defcompletion expectation   foundation-expectation
# @defcompletion macro         foundation-macro
# @defcompletion MACRO         foundation-macro
# @defcompletion file          files
# @defcompletion dump          files
# @defcompletion bundle        files
# @defcompletion collection    files
# @defcompletion filtered      files
# @defcompletion archive       files
# @defcompletion manifest      files
# @defcompletion certfile      files
# @defcompletion keyfile       files
# @defcompletion absfile       files
# @defcompletion filepath      files
# @defcompletion path          files
# @defcompletion relpath       files
# @defcompletion rel           files
# @defcompletion loader.efi    files
# @defcompletion secret-file   files
# @defcompletion /dev/node     files
# @defcompletion base          dirs
# @defcompletion srcdir        dirs
# @defcompletion dir           dirs
# @defcompletion absdir        dirs
# @defcompletion reldir        dirs
# @defcompletion subdir        dirs
# @defcompletion directory     dirs
# @defcompletion mountpoint    dirs
# @defcompletion gnupghome     dirs
# @defcompletion destination   dirs
# @defcompletion root          dirs
# @defcompletion name          none
# @defcompletion group         none
# @defcompletion topic         none
# @defcompletion value         none
# @defcompletion label         none
# @defcompletion description   none
# @defcompletion text          none
# @defcompletion n             none
# @defcompletion id            none
# @defcompletion type          none
# @defcompletion kind          none
# @defcompletion position      none
# @defcompletion local         none
# @defcompletion measurement   none
# @defcompletion action        none
# @defcompletion partition     none
# @defcompletion entry         none
# @defcompletion when          none
# @defcompletion strategy      none
# @defcompletion kenv-variable none
# @defcompletion diagnose      none
# @defcompletion a1            none
# @defcompletion a2            none
# @defcompletion a3            none
# @defcompletion a4            none
# @defcompletion a5            none
# @defcompletion secret-slot   none
# @defcompletion duress-slot   none
# @defcompletion policy-template none
# @defcompletion loader-gate   none
# @defcompletion mode          none
# @defcompletion else          none
# @defcompletion defined       none
# @defcompletion gpt-label     none
# @defcompletion component     none
# @defcompletion BootXXXX      none
# @defcompletion part          none
# @defcompletion keyid         none
# @defcompletion uri           none
# @defcompletion slot          none
# @defcompletion remedy        none
# @defcompletion leaf          none
# @defcompletion hash          none
# @defcompletion exec-flag     none
# @defcompletion who           none
# @defcompletion snapshot      none
# @defcompletion line          none
# @defcompletion interpreter   none
# @defcompletion filter-strategy none
# @defcompletion dump-strategy none
# @defcompletion disk          none
# @defcompletion catalog-name  none
# @defcompletion bootvar       none
# @defcompletion BASELINE      none
# @defcompletion ref           none
# @defcompletion pool/dataset  none
# @defcompletion phase         none
# @defcompletion container     none
# @defcompletion words         none
#@end

# --- Generated-help engine ---------------------------------------------------
# help_source_files: the files scanned for #@help doc-blocks at runtime.

help_source_files() {
        echo "$ELEBAKE_CONTEXT_SCRIPT"
        local m
        for m in "$ELEBAKE_LIBDIR"/include/*.sh; do
                [ -f "$m" ] || continue
                [ "$m" = "$ELEBAKE_CONTEXT_SCRIPT" ] && continue
                echo "$m"
        done
}

# help_render MODE [TARGET] -- feed every source with doc-blocks to
# template/awk/help-render.awk (overview | query <target> | group <target> |
# manpage). Honours ELEBAKE_DISPLAY_ANSI. Pure read of the doc-blocks.

help_render() {
        local mode="$1" target="${2:-}"
        local ch="" cc="" cg="" cr=""
        if [ "$ELEBAKE_DISPLAY_ANSI" = "1" ]; then
                ch="$COLOR_BLUE"; cc="$COLOR_CYAN"; cg="$COLOR_GRAY"; cr="$COLOR_RESET"
        fi
        help_source_files | tr '\n' '\0' | xargs -0 cat 2>>"$LOG_FILE" | awk \
        -v tool="$ELEBAKE_CONTEXT_TOOL" -v only="$ANCHOR_FUNCTIONS" \
        -v mode="$mode" -v target="$target" -v ctxname="stage" \
        -v ch="$ch" -v cc="$cc" -v cg="$cg" -v cr="$cr" \
        -f "$ELEBAKE_TEMPLATE_DIR/awk/help-render.awk"
}

#@help _help0
# @command help [<command|group|topic>]
# @summary Show the grouped overview, or detail for a command, group or topic
# @group   setup
# @param   command  any command path, unquoted (stage sign key), a group (keys, stage,
# @param            provisioning, deploy, ...) or a topic (environment)
# @returns help text (no database required)
# @env     ELEBAKE_DISPLAY_ANSI  0 disables colored output
# @example elebake help stage
# @example elebake help stage sign
# @env     ELEBAKE_CONTEXT_TOOL     the harness's name in the overview and the usage lines (elebake, or elvboot when elvboot.sh runs); its tables (ANCHOR_FUNCTIONS) select the commands shown
# @env     ELEBAKE_CONTEXT_TAGLINE  the line after the name (the harness sets it)
#@end
_help0() {
        local c_reset="" c_heading="" c_gray="" tool="$ELEBAKE_CONTEXT_TOOL" example="stage sign"
        if [ "$ELEBAKE_DISPLAY_ANSI" = "1" ]; then
                c_reset="$COLOR_RESET"; c_heading="$COLOR_BLUE"; c_gray="$COLOR_GRAY"
        fi
        test "$tool" = elebake || example="help"
        printf '%b\n' "${c_heading}${tool}${c_reset} - $ELEBAKE_CONTEXT_TAGLINE"
        echo ""
        printf '%b\n' "${c_gray}Usage:${c_reset} $tool <command> [arguments]"
        printf '%b\n' "${c_gray}Detail for any command:${c_reset} $tool help <command>   ${c_gray}(e.g. $tool help $example)${c_reset}"
        echo ""
        help_render overview
        echo ""
        printf '%b\n' "${c_gray}Concept topic:${c_reset} $tool help environment"
}

#@help _help1
# @internal arity-1 sibling of 'help' (a group, a topic, a one-word command path): help_render query
#@end
_help1() {
        help_render query "$1"
}

#@help _help_environment0
# @command help environment
# @summary The concept topic: the environment system and the safety-first design (interpreters, pins, the three-layer cascade, profiles, logs) -- template/manual/topic-environment.md
# @group   setup
# @env     ELEBAKE_TEMPLATE_DIR  where the topic text lives
# @example elebake help environment
# @see     help env
# @see     setintp
#@end
_help_environment0() {
        cat "$ELEBAKE_TEMPLATE_DIR/manual/topic-environment.md"
}

#@help _help_environment1
# @internal arity-1 sibling of 'help environment': the word after it makes a command path (environment init), not the topic -- help_render query
#@end
_help_environment1() {
        help_render query "environment $1"
}

#@help _help_environment2
# @internal arity-2 sibling of 'help environment' (three-word command paths, e.g. environment cache on)
#@end
_help_environment2() {
        help_render query "environment $1 $2"
}

#@help _help2
# @internal arity-2 sibling of 'help' (detail for two-word command paths)
#@end
_help2() {
        help_render query "$1 $2"
}

#@help _help3
# @internal arity-3 sibling of 'help' (three-word command paths, e.g. stage sign key)
#@end
_help3() {
        help_render query "$1 $2 $3"
}

#@help _help4
# @internal arity-4 sibling of 'help' (four-word command paths, e.g. stage prerequisites exist add)
#@end
_help4() {
        help_render query "$1 $2 $3 $4"
}

#@help _help5
# @internal arity-5 sibling of 'help' (five-word command paths, e.g. stage action exists in loader)
#@end
_help5() {
        help_render query "$1 $2 $3 $4 $5"
}

#@help _help6
# @internal arity-6 sibling of 'help' (six-word command paths)
#@end
_help6() {
        help_render query "$1 $2 $3 $4 $5 $6"
}

#@help ___help_manual0
# @command help manual
# @summary Emit the complete manual as Pandoc Markdown, part by part: the title block, the prose building blocks of the tool that runs (template/manual/<tool>/), COMMANDS from the help corpus, ENVIRONMENT from the variable templates -- one truth per content kind (make man renders elebake.8 and elvboot.8 from it)
# @group   setup
# @returns Pandoc Markdown on stdout (no database required)
# @example elebake help manual | pandoc -s -f markdown -t man -o docs/elebake.8
# @example elebake help manual | lowdown -sTterm | less -R
# @see     help
# @see     help manual part
#@end
___help_manual0() {
        local part
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" help manual title"
        for part in name synopsis description sources; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" help manual part $part"
        done
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" help manual commands"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" help manual environment"
        for part in files examples see-also authors; do
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" help manual part $part"
        done
}

#@help _help_manual_title0
# @command help manual title
# @summary The Pandoc title block of the manual: the name of the tool that runs, section, author, today's date
# @group   setup
# @env     ELEBAKE_CONTEXT_TOOL  the harness's name (elebake, or elvboot when elvboot.sh runs)
# @see     help manual
#@end
_help_manual_title0() {
        local tool="$ELEBAKE_CONTEXT_TOOL"
        printf '%s\n' "% $(printf '%s' "$tool" | tr '[:lower:]' '[:upper:]')(8) $tool | System Manager's Manual" "% Dr. Johannes Brügmann" "% $(date '+%B') $(date '+%e' | tr -d ' '), $(date '+%Y')" ""
}

#@help ___help_manual_part1
# @command help manual part <part>
# @summary One part of the manual page (template/manual/<tool>/<part>.md): the part exists; then 'help manual part print'
# @group   setup
# @internal
# @see     help manual
#@end
___help_manual_part1() {
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" help manual part exists '$1'"
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" help manual part print '$1'"
}

#@help __help_manual_part_exists1
# @command help manual part exists <part>
# @summary The part is a name and template/manual/<tool>/<part>.md exists: a comment line, else an error line
# @group   setup
# @internal
# @see     help manual
# @env     ELEBAKE_TEMPLATE_DIR  where template/manual lives
# @env     ELEBAKE_CONTEXT_TOOL  the harness's name: the directory of its parts
#@end
__help_manual_part_exists1() {
        local ok=yes
        case "$1" in ""|.|..|*[!A-Za-z0-9_.-]*) ok=no ;; esac
        if test "$ok" = yes && test -f "$ELEBAKE_TEMPLATE_DIR/manual/$ELEBAKE_CONTEXT_TOOL/$1.md"; then
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" comment 'manual part $1 shipped'"
        else
                printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error 'help manual part: template/manual/$ELEBAKE_CONTEXT_TOOL/$1.md missing (or not a part name)'"
        fi
}

#@help _help_manual_part_print1
# @command help manual part print <part>
# @summary Text terminal: the part's markdown and a blank line
# @group   setup
# @internal
# @see     help manual
# @env     ELEBAKE_TEMPLATE_DIR  where template/manual lives
# @env     ELEBAKE_CONTEXT_TOOL  the harness's name: the directory of its parts
#@end
_help_manual_part_print1() {
        cat "$ELEBAKE_TEMPLATE_DIR/manual/$ELEBAKE_CONTEXT_TOOL/$1.md"; printf '\n'
}

#@help _help_manual_commands0
# @command help manual commands
# @summary The COMMANDS section of the manual, generated from the help corpus of the tool that runs and grouped as its 'help' groups it
# @group   setup
# @env     ELEBAKE_CONTEXT_TOOL  the harness's name in the prose; its tables select the commands
# @see     help manual
#@end
_help_manual_commands0() {
        local tool="$ELEBAKE_CONTEXT_TOOL"
        printf '%s\n' "# COMMANDS" "" "Every command, grouped as \`$tool help\` groups it. \`$tool help <command>\` shows parameters, environment and examples." ""
        help_render manpage
}

#@help _help_manual_environment0
# @command help manual environment
# @summary The ENVIRONMENT section of the manual: one entry per shipped variable template, its @summary as the body -- the templates ARE the corpus (help env reads the same files); of the pins, those of the functions the tool that runs has
# @group   setup
# @env     ELEBAKE_TEMPLATE_DIR  the shipped templates: variables under environment/
# @env     ELEBAKE_TERMINAL_INTERPRETER  named in the prose as the class default
# @env     ELEBAKE_INTERPRETER_<function>  named in the prose as the per-function pin
# @env     ELEBAKE_PROFILE_*  skipped: profiles are install lists, not settings
# @env     ELEBAKE_CONTEXT_TOOL  the harness whose tables select the pins
# @see     help manual
#@end
_help_manual_environment0() {
        local f v sm stem own
        printf '%s\n' "# ENVIRONMENT" ""
        printf '%s\n' "All configuration lives in \`ELEBAKE_*\` variables, layered as \`.env/local\` (override, written by \`setenv\`), \`.env/default\` (the installed profile) and the shipped templates. Interpreter pins \`ELEBAKE_INTERPRETER_<function>\` decide per function whether emitted shell is displayed or executed: arity-specific before arity-agnostic before the class default (\`ELEBAKE_TERMINAL_INTERPRETER\`, default \`cat\`). Every variable answers \`elebake help env <VAR>\`." ""
        for f in "$ELEBAKE_TEMPLATE_DIR"/environment/ELEBAKE_*; do
                [ -f "$f" ] || continue
                v=$(basename "$f")
                case "$v" in
                        ELEBAKE_PROFILE_*) continue ;;
                        ELEBAKE_INTERPRETER_*)
                                stem=${v#ELEBAKE_INTERPRETER_}
                                case "$stem" in *[!A-Za-z0-9_]*) continue ;; esac
                                eval "own=\${ANCHOR_STEM_${stem}:-}\${ANCHOR_STEM_${stem%[0-9]}:-}"
                                [ -n "$own" ] || continue ;;
                esac
                sm=$(sed -n 's/^#[ \t]*@summary[ \t]*//p' "$f" | head -n1)
                [ -n "$sm" ] || continue
                printf '%s\n' "**$v**" ":   $(printf '%s' "$sm" | sed 's/[<>|]/\\&/g')" ""
        done
}

# --- Completion back-end -----------------------------------------------------
# 'elebake complete <words...>' answers the shell's completion request from the
# help corpus: literal command words come from the @command usages, placeholders
# resolve through @completion / @defcompletion to a source, and complete_values
# reads that source from the database. The shell side (completion/elebake.bash)
# is a thin loop over these lines. Output is candidates, one per line, pinned
# to cat (ELEBAKE_INTERPRETER_complete) - never executed. Helpers carry no
# leading underscore: they emit nothing on their own.

# complete_words WORD... - the words typed so far, the last one under the cursor.
complete_words() {
        local cur="" words="" a
        if [ $# -gt 0 ]; then
                eval "cur=\${$#}"
                words="$1"; shift
                for a in "$@"; do words="$words$(printf '\037')$a"; done
        fi
        help_render complete "$words" | complete_expand "$cur" | sort -u
}

# complete_expand CUR - "word ..." lines pass through, "src <source> [<ctx>]"
# lines expand to values filtered by the prefix under the cursor.
complete_expand() {
        local cur="$1" line v src ctx
        while IFS= read -r line; do
                case "$line" in
                "word "*) printf '%s\n' "${line#word }" ;;
                "src "*)
                        src=${line#src }; ctx=""
                        case "$src" in *" "*) ctx=${src#* }; src=${src%% *} ;; esac
                        complete_values "$src" "$ctx" | while IFS= read -r v; do
                                case "$v" in "$cur"*|@*) printf '%s\n' "$v" ;; esac
                        done ;;
                esac
        done
}

# complete_values SOURCE [CTX] - the values behind a @defcompletion source,
# read straight from the database (the list commands format for humans).
# CTX is the stage typed earlier on the line (media live per stage). @files
# and @dirs are directives for the shell to complete paths itself.
complete_values() {
        local base="$ELEBAKE_BASE" d f
        case "$1" in
        files) echo "@files" ;;
        dirs)  echo "@dirs" ;;
        stage)  ls "$base/stage" 2>/dev/null ;;
        medium) [ -n "${2:-}" ] && ls "$base/stage/$2/media" 2>/dev/null ;;
        backend)
                for d in "$base"/*/; do
                        d=${d%/}; d=${d##*/}
                        case " $ELEBAKE_PSEUDO_BACKEND " in *" $d "*) continue ;; esac
                        printf '%s\n' "$d"
                done ;;
        key)
                for d in $(complete_values backend); do ls "$base/$d" 2>/dev/null; done ;;
        foundation-policy) ls "$base/foundation/policies" 2>/dev/null ;;
        foundation-*)
                ls "$base/foundation/${1#foundation-}s" 2>/dev/null ;;
        database)
                for d in "$ELEBAKE_ROOT"/*/; do
                        d=${d%/}; [ -d "$d/.env" ] || continue
                        d=${d##*/}; [ "$d" = db ] || printf '%s\n' "$d"
                done ;;
        env-var)
                {
                        ls "$ELEBAKE_TEMPLATE_DIR/environment" 2>/dev/null
                        ls "$base/.env/default" 2>/dev/null
                        ls "$base/.env/local" 2>/dev/null
                } | grep -v '^ELEBAKE_PROFILE_' ;;
        interpreter-fn)
                for f in $TERMINAL_FUNCTIONS $COMBINATOR_FUNCTIONS $BATCH_COMBINATOR_FUNCTIONS; do
                        f=${f#___}; f=${f#__}; f=${f#_}
                        printf '%s\n' "$f" "${f%[0-9]}"
                done ;;
        profile) ls "$ELEBAKE_TEMPLATE_DIR/environment" 2>/dev/null | sed -n 's/^ELEBAKE_PROFILE_//p' | tr 'A-Z' 'a-z' ;;
        layer)   printf '%s\n' local default template ;;
        none|*)  ;;
        esac
}

#@help _complete0
# @command complete [<words>]
# @summary Print completion candidates for a partially typed command line (bash-completion back-end): the words typed so far, the last one being the word under the cursor
# @group   setup
# @param   words  the words typed so far; the last one is the (possibly empty) word under the cursor
# @returns one candidate per line, sorted; the lines @files and @dirs ask the shell to complete paths
# @env     ELEBAKE_TEMPLATE_DIR  profiles and documented variables come from the shipped templates
# @env     ELEBAKE_ROOT  where the databases live (bootstrap/destroy complete their names)
# @env     ELEBAKE_PSEUDO_BACKEND  directories of the base that are not key backends
# @example elebake complete stage si
# @example elebake complete stage sign ''
# @see help
#@end
_complete0() {
        complete_words
}

#@help _complete1
# @internal arity-1 sibling of 'complete'
#@end
_complete1() {
        complete_words "$@"
}

#@help _complete2
# @internal arity-2 sibling of 'complete'
#@end
_complete2() {
        complete_words "$@"
}

#@help _complete3
# @internal arity-3 sibling of 'complete'
#@end
_complete3() {
        complete_words "$@"
}

#@help _complete4
# @internal arity-4 sibling of 'complete'
#@end
_complete4() {
        complete_words "$@"
}

#@help _complete5
# @internal arity-5 sibling of 'complete'
#@end
_complete5() {
        complete_words "$@"
}

#@help _complete6
# @internal arity-6 sibling of 'complete'
#@end
_complete6() {
        complete_words "$@"
}

#@help _complete7
# @internal arity-7 sibling of 'complete'
#@end
_complete7() {
        complete_words "$@"
}

#@help _complete8
# @internal arity-8 sibling of 'complete'
#@end
_complete8() {
        complete_words "$@"
}

#@help _complete9
# @internal arity-9 sibling of 'complete' (the arity digit ends at 9: a tenth word gets no candidates)
#@end
_complete9() {
        complete_words "$@"
}
