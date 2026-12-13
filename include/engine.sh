#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# elebake engine - the combinator engine every module runs on. Nothing in
# here knows a stage, a key or a dump; it knows anchors, interpreters and
# exit codes.
#
#   dispatch        to_function_call (the command words bind the longest
#                   anchor name, the argument count picks the arity),
#                   dispatch (runs the anchor, its output is the command
#                   text), lookup_interpreter (the pin of the anchor:
#                   ELEBAKE_INTERPRETER_<name><arity>, <name>, then the
#                   class default), apply_command_alias
#   environment     the three-layer cascade .env/local, .env/default,
#                   template/environment (build_env_args*, env_resolve_file,
#                   environment_value, template_value), every variable of
#                   it set (environment_complete), the re-exec of the first
#                   process into it (environment_enter), run_env (the
#                   isolated environment an interpreter runs in), the
#                   no-database world of bootstrap (build_env_args_template,
#                   bootstrap_env_args)
#   execution       process_arguments (resolve, dispatch, interpret) as the
#                   pipeline produce_with_exit | to_trace_file |
#                   consume_with_exit | to_trace_file, traces and logs
#                   (trace_log, LOG_FILE, retention)
#   exit arithmetic the batch ring: 64 slots, .tmp/batch-exits/<slot> the
#                   exits of a run and .tmp/batch.<slot> the lines a batch
#                   combinator handed over (kept when the run failed), both
#                   overwritten when the slot comes round and both the
#                   owner's whoever ran (get_batch_id, owner_keep,
#                   store_batch_exits), combine_exit_codes and
#                   check_batch_success: a code above 128 is a batch pointer
#                   only when the child is the runner or a batch combinator,
#                   everywhere else a code other than 0 is the failure bit
#   fallbacks       _unknown_command1, __wrong_arity1, _error*, _note1,
#                   _comment1, _log*, _fail2 -- the terminals every module
#                   rewrites to
#   helpers         sq (single-quote an argument), emit_note (a runtime
#                   stderr line), install_layout, rebase_db_path,
#                   backend_dump_extra_lines, line_pos_ok, line_insert_emit,
#                   display*, safety_first_message
#   main            the entry: bootstrap's special path, the commands that
#                   run without a database, the database checks, then
#                   process_arguments

trace_log() {
  if [ -z "$ELEBAKE_TRACE_FILE" ]; then
    return 0
  fi

  local marker="$1"
  local caller="$2"
  shift 2
  local message="$*"

  local depth="$ELEBAKE_TRACE_DEPTH"

  # Build depth prefix ("> " repeated depth times)
  local depth_prefix=""
  local i=0
  while [ "$i" -lt "$depth" ]; do
    depth_prefix="${depth_prefix}>  "
    i=$((i + 1))
  done

  # Format and write log entry
  # Format: <depth_prefix><marker> <caller>: <message>
  echo "${depth_prefix}${marker} ${caller}: ${message}" >> "$ELEBAKE_TRACE_FILE"
  return 0
}

safety_first_message() {
  cat <<'EOF'
# First time seeing commands instead of execution?
# This is safety-first mode (ELEBAKE_TERMINAL_INTERPRETER=cat).
# For auto-execution setup: elebake help environment
EOF
}

# should_skip_env_value - Should this env-file value be ignored?
#
# Args: $1 - value (first line of an .env file)
# Returns: 0 = skip (empty / whitespace-only / comment), 1 = use it.
#
# Lets a variable be disabled by commenting/blanking its file without deleting
# it, while keeping resolution simple: a comment does NOT block the default.
should_skip_env_value() {
  # empty, only whitespace, or a comment: skip. Trimming by expansion --
  # the echo | sed of before was two processes per variable.
  local value="$1" trimmed
  case "$value" in '') return 0 ;; esac
  case "$value" in *[![:space:]]*) ;; *) return 0 ;; esac
  trimmed=${value#"${value%%[![:space:]]*}"}
  case "$trimmed" in \#*) return 0 ;; esac
  return 1
}

build_env_args_full() {
  # The layered store as one line of NAME='value' pairs: local first, then
  # default (a name seen in local wins); ELEBAKE_CACHE_ENV_ARGS and
  # ELEBAKE_BASE never. Every file is a set variable: a comment or blank
  # first line in local hands on to default, and is the empty value where
  # default has none or says the same. Without a database (no .env/default)
  # the environment is the template's. Per variable: the name by expansion,
  # the first line by read, the quoting by q -- no process.
  if [ -n "$ELEBAKE_CACHE_ENV_ARGS" ]; then
    printf '%s\n' "$ELEBAKE_CACHE_ENV_ARGS"
    return 0
  fi
  if [ ! -d "$ELEBAKE_ENV_DIR/default" ]; then
    build_env_args_template
    return 0
  fi
  local env_base="$ELEBAKE_ENV_DIR" env_args="" seen_vars="" varfile varname V Q
  if [ -d "$env_base/local" ]; then
    for varfile in "$env_base/local"/*; do
      [ -f "$varfile" ] || continue
      varname=${varfile##*/}
      case "$varname" in *[!A-Za-z0-9_]*|ELEBAKE_CACHE_ENV_ARGS*) continue ;; esac
      # the context is the call's, never the store's
      case " $ELEBAKE_CONTEXT_VARIABLES " in *" $varname "*) continue ;; esac
      [ ! -f "$env_base/default/$varname" ] || { IFS= read -r V < "$varfile" || true; ! should_skip_env_value "$V" || continue; }
      environment_value "$varname"
      seen_vars="$seen_vars $varname "
      q "$V"; env_args="$env_args $varname=$Q"
    done
  fi
  for varfile in "$env_base/default"/*; do
    [ -f "$varfile" ] || continue
    varname=${varfile##*/}
    case "$varname" in *[!A-Za-z0-9_]*|ELEBAKE_CACHE_ENV_ARGS*) continue ;; esac
    if [ "$varname" = "ELEBAKE_BASE" ]; then
      # plain: the first process of a call reads this before any setting
      printf '%s\n' "Warning: ELEBAKE_BASE found in .env files but will be ignored (must be set via environment)" >&2
      continue
    fi
    case " $ELEBAKE_CONTEXT_VARIABLES " in *" $varname "*) continue ;; esac
    case "$seen_vars" in *" $varname "*) continue ;; esac
    environment_value "$varname"
    q "$V"; env_args="$env_args $varname=$Q"
  done
  printf '%s\n' "$env_args"
}

# environment_value <NAME> -- the value the database carries for NAME: the
# first line of .env/local/<NAME>, a comment or blank line there handing on
# to .env/default/<NAME>; a comment or blank line there is the empty value.
# Every variable the database carries is set; empty is a value. The value is
# left in V (as q leaves Q): no process per variable.
environment_value() {
  local file
  for file in "$ELEBAKE_ENV_DIR/local/$1" "$ELEBAKE_ENV_DIR/default/$1"; do
    [ -f "$file" ] || continue
    V=""
    IFS= read -r V < "$file" || true
    should_skip_env_value "$V" || return 0
  done
  V=""
}

# template_value <NAME> -- the value the template declares for NAME: the
# first line of template/environment/<NAME>; a comment or blank line is the
# empty value. A name the template does not declare stops the program. The
# value is left in V.
template_value() {
  local file="$ELEBAKE_TEMPLATE_DIR/environment/$1"
  [ -f "$file" ] || variable_alarm "$1" "The template declares no such variable: $file"
  V=""
  IFS= read -r V < "$file" || true
  ! should_skip_env_value "$V" || V=""
}

# build_env_args_template -- the SHIPPED baseline as env args: every variable
# template/environment/ELEBAKE_* provides (first line; profiles and the
# cache excluded), each one set -- a comment or blank first line is the
# empty value. Before a database exists this IS the environment: the third
# layer of the cascade (local, default, template) read directly, so
# bootstrap and its children see the same pins a bootstrapped database
# installs, and no line needs an environment prefix.
build_env_args_template() {
  local varfile varname env_args="" V Q
  for varfile in "$ELEBAKE_TEMPLATE_DIR/environment"/ELEBAKE_* "$ELEBAKE_TEMPLATE_DIR/environment/PATH"; do
    [ -f "$varfile" ] || continue
    varname=${varfile##*/}
    case "$varname" in *[!A-Za-z0-9_]*|ELEBAKE_CACHE_ENV_ARGS*) continue ;; esac
    case "$varname" in ELEBAKE_PROFILE_*) continue ;; esac
    case " $ELEBAKE_CONTEXT_VARIABLES " in *" $varname "*) continue ;; esac
    template_value "$varname"
    q "$V"; env_args="$env_args $varname=$Q"
  done
  printf '%s\n' "$env_args"
}

# bootstrap_env_args -- the environment a bootstrap runs in, itself and every
# call below it: the shipped baseline, a PATH for file operations (the
# template's own PATH, later in the line, holds against it) and sh -e as
# the interpreter of the bootstrap batch.
bootstrap_env_args() {
  printf '%s\n' "PATH='/bin:/usr/bin:/usr/local/bin' $(build_env_args_template) ELEBAKE_INTERPRETER_bootstrap='sh -e'"
}

# environment_complete <command words> -- a database carries every variable
# its profile names (the marker .env/default/ELEBAKE_PROFILE_<NAME>), and so
# does its environment cache, where it has one. A database that does not
# stops the call here, by name, before any code reads the variable. An
# interpreter pin (ELEBAKE_INTERPRETER_<fn>) is not held to this: a pin is
# asked for, never read -- a function without one runs under the
# interpreter of its type. The commands that work without a database and the ones that bring a database
# to the template ('environment init <profile>', which also builds the
# cache anew) are not held up.
environment_complete() {
  local default="$ELEBAKE_ENV_DIR/default" cache="$ELEBAKE_ENV_DIR/local/ELEBAKE_CACHE_ENV_ARGS" marker names name command="" line=""
  [ -d "$default" ] || return 0
  [ $# -eq 0 ] || command=$1
  case " $COMMANDS_WITHOUT_DATABASE env " in *" $command "*) return 0 ;; esac
  [ ! -f "$cache" ] || IFS= read -r line < "$cache" || true
  for marker in "$default"/ELEBAKE_PROFILE_*; do
    [ -f "$marker" ] || continue
    IFS= read -r names < "$marker" || true
    for name in $names; do
      case "$name" in ELEBAKE_INTERPRETER_*) continue ;; esac
      [ -f "$default/$name" ] || [ -f "$ELEBAKE_ENV_DIR/local/$name" ] ||
        variable_alarm "$name" "The database $ELEBAKE_BASE does not carry it, and its profile ${marker##*/} names it. '$ELEBAKE_CONTEXT_TOOL environment init <profile>' brings the database to the template."
      [ ! -f "$cache" ] || case " $line" in *" $name="*) ;; *)
        variable_alarm "$name" "The environment cache of the database $ELEBAKE_BASE does not carry it (a cache written before empty values counted as set). '$ELEBAKE_CONTEXT_TOOL environment init <profile>' builds it anew." ;;
      esac
    done
  done
}

# environment_enter <command words> -- the first process of a call: the
# settings (the database's, complete for its profile, or the template's
# where there is no database), then the re-exec into them with the whole
# context. Never returns.
environment_enter() {
  local env_args
  # A trace file named by the caller without a directory lies under BASE/.trace/
  case "$ELEBAKE_TRACE_FILE" in
    ''|/*) ;;
    *) ELEBAKE_TRACE_FILE="$ELEBAKE_BASE/.trace/$ELEBAKE_TRACE_FILE" ;;
  esac

  environment_complete "$@"
  env_args=$(build_env_args)

  # Cache env args for performance (avoid rebuilding in subprocesses)
  if [ -z "$ELEBAKE_CACHE_ENV_ARGS" ]; then
    ELEBAKE_CACHE_ENV_ARGS="$env_args"
  fi

  # The context comes AFTER $env_args: ELEBAKE_BASE of the caller holds
  # against a file of that name in .env. The process that runs main is
  # told its base, as every child is (run_env).
  ELEBAKE_CONTEXT_BOOTSTRAPPED=1
  eval "exec env - $env_args $(context_arguments) \"\$ELEBAKE_CONTEXT_SCRIPT\" \"\$@\""
}

build_env_args() {
  # Smart router: Check disk cache first, fall back to full scan
  # Cache optimization: Reads 1 file instead of 41+ files
  # Enable with: elebake environment cache on

  local cache_file="$ELEBAKE_BASE/.env/local/ELEBAKE_CACHE_ENV_ARGS"

  # If disk cache exists, use it (fast path)
  if [ -f "$cache_file" ]; then
    cat "$cache_file"
    return 0
  fi

  # No cache - do full scan
  build_env_args_full
}

run_env() {
  # Execute external command (interpreter) in isolated environment
  # Usage: run_env -- <interpreter> [args...]
  # Example: run_env -- sh -c "wg-quick up wg0"
  #
  # This function is used ONLY for executing interpreters with proper environment isolation.
  # Internal commands no longer need run_env since environment is loaded at top level.

  # Validate usage
  if [ "$1" != "--" ]; then
    display error "run_env requires '--' marker for external commands"
    display plain "Usage: run_env -- <command> [args...]"
    return 1
  fi
  shift

  # Build or reuse cached environment variable arguments (performance optimization)
  local env_args
  if [ -n "$ELEBAKE_CACHE_ENV_ARGS" ]; then
    env_args="$ELEBAKE_CACHE_ENV_ARGS"
  else
    env_args=$(build_env_args)
    # Cache for child processes by passing through env - boundary
    ELEBAKE_CACHE_ENV_ARGS="$env_args"
  fi

  local next_depth=$((ELEBAKE_TRACE_DEPTH + 1))

  # Execute external command in isolated environment
  trace_log ">" "run_env" "External command: $*"

  # The isolated environment: the settings, then the whole context (the
  # caller's ELEBAKE_BASE holds against a file of that name in .env), the
  # mark that it is built, the base named for the child, the depth of the
  # child, and the display mode of this process. PATH is a setting: the
  # database's, or the template's.
  eval "env - $env_args $(context_arguments) ELEBAKE_CONTEXT_BOOTSTRAPPED=1 ELEBAKE_TRACE_DEPTH=$next_depth ELEBAKE_DISPLAY_ANSI=\"\$ELEBAKE_DISPLAY_ANSI\" \"\$@\""
  local exit_code=$?
  trace_log "<" "run_env" "External command completed (exit: $exit_code)"

  # CRITICAL: Ensure set +e before returning (subprocess may have returned batch code >= 128)
  set +e
  return $exit_code
}

# _unknown_command1 - terminal for an unresolved command line (engine-generic).
# to_function_call() routes here when no anchor function matches the command.
# Emits an error to stderr plus a hint and exits non-zero. The argument is the
# accumulated command (underscore-joined by the resolver); shown space-joined.
# Pinned to sh via ELEBAKE_INTERPRETER_unknown_command=sh so it takes effect.
#@help _unknown_command1
# @internal dispatch fallback for an unresolved command line (pinned to sh)
#@end
_unknown_command1() {
  local cmd
  cmd=$(printf '%s' "$1" | tr '_' ' ')
  if [ "$ELEBAKE_DISPLAY_ANSI" = "1" ]; then
    echo "printf \"# \\033[1;31mError:\\033[0m unknown command: %s\\n\" \"$cmd\" >&2"
  else
    echo "printf \"# Error: unknown command: %s\\n\" \"$cmd\" >&2"
  fi
  echo "printf \"# (no such command, or a known command with the wrong number of arguments)\\n\" >&2"
  echo "printf \"# Run 'help' for usage.\\n\" >&2"
  # exit 1 matches generate_error()'s convention; the exit-propagation layer
  # normalizes error terminals to 1 regardless.
  echo "exit 1"
}

# __wrong_arity1 - combinator for a KNOWN command path called with the wrong
# number of arguments (to_function_call() found the stem, no arity matched):
# one error line carrying the usage lines of the command's help.
#@help __wrong_arity1
# @internal dispatch fallback: known command path, wrong number of arguments -- an error line with the usage
#@end
__wrong_arity1() {
        local cmd="" usage=""
        cmd=$(printf '%s' "$1" | tr '_' ' ')
        usage=$( ( ELEBAKE_DISPLAY_ANSI=0; help_render query "$cmd" ) 2>/dev/null | grep "^elebake $cmd" | paste -sd '|' - | sed 's/|/ | /g')
        printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" error $(sq "wrong number of arguments for '$cmd' -- usage:") $(sq "$usage")"
}

# q <value> -- Q is the single-quoted value: every ' as '\''. Pure shell;
# the first case is the fast path (a value without an apostrophe is
# wrapped directly -- the loop's ${s#*\'} is quadratic on long values
# without one, the ELEBAKE_PROFILE_* lists). sq prints Q.
q() {
  local s="$1" rest
  case "$s" in *\'*) ;; *) Q="'$s'"; return 0 ;; esac
  Q=""
  while :; do
    rest=${s#*\'}
    if [ "$rest" = "$s" ]; then Q="$Q$s"; break; fi
    Q="$Q${s%%\'*}'\\''"
    s=$rest
  done
  Q="'$Q'"
}

# resolve_call <functions> <word>... -- CALL is "<function> 'arg' ...":
# the dispatch rule. The longest prefix of words that names a function
# wins, the remaining words are its arguments; at a level the name with
# the arity suffix (the count of remaining words) before the plain name,
# ___ before __ before _. A level is asked once, in the stem table:
# ANCHOR_STEM_<stem> lists the anchors of that stem (every prefix, every
# arity; make metadata writes the table, elebake.sh binds it) -- one
# variable lookup, no command -v walking PATH per candidate, no process
# for a hyphen. A stem that exists without this arity is a wrong arity
# at this level: the deeper path decides first (outside-in, as the scan:
# 'stage build kernel' names stage build kernel <stage>, not stage build
# with the stage 'kernel'). No level with a stem: the scan over
# <functions> decides (to_function_call_scan, the rule as before) -- the
# unknown command, a function whose module the lazy loader has not
# sourced yet. Words that no function name can carry (a quote, a slash,
# a dot) end a level before the table is asked.
resolve_call() {
  local functions="$1" n k name arity cand pfx w i fns
  shift
  n=$#
  if [ -z "$functions" ] || [ $# -eq 0 ] || [ -z "$1" ]; then
    CALL="_help0"
    return 0
  fi
  k=$n
  while [ "$k" -ge 1 ]; do
    name=""; i=0
    for w in "$@"; do
      i=$((i + 1)); [ "$i" -le "$k" ] || break
      while case "$w" in *-*) ;; *) false ;; esac; do w="${w%%-*}_${w#*-}"; done
      name="${name:+${name}_}$w"
    done
    case "$name" in
      *[!A-Za-z0-9_]*) fns="" ;;
      *) fns=""; ! variable_is_set "ANCHOR_STEM_${name}" || eval "fns=\$ANCHOR_STEM_${name}" ;;
    esac
    if [ -n "$fns" ]; then
      arity=$((n - k))
      for cand in "${name}${arity}" "$name"; do
        for pfx in ___ __ _; do
          case " $fns " in *" ${pfx}${cand} "*)
            CALL="${pfx}${cand}"
            i=0
            for w in "$@"; do
              i=$((i + 1)); [ "$i" -gt "$k" ] || continue
              q "$w"; CALL="$CALL $Q"
            done
            return 0 ;;
          esac
        done
      done
      q "$name"; CALL="__wrong_arity1 $Q"
      return 0
    fi
    k=$((k - 1))
  done
  CALL=$(to_function_call_scan "$functions" "$@")
}

# to_function_call <functions> <word>... -- resolve_call, printed
to_function_call() {
  local CALL
  resolve_call "$@"
  printf '%s\n' "$CALL"
}

to_function_call_scan() {
  # First argument is the function list (mandatory)
  local functions="$1"
  shift

  local curr="" next=""
  [ $# -lt 1 ] || curr=$1
  [ $# -lt 2 ] || next=$2

  # Command words may use hyphens (e.g. `stage sign key`), but shell function and
  # variable names cannot. Normalize the command token to underscores for
  # matching only; args ($next-as-arg and "$@") keep their form, so hyphenated
  # key names still work.
  curr=$(printf '%s' "$curr" | tr '-' '_')

  # Bare invocation (no command word): route to the help terminal.
  if [ -z "$functions" ] || [ -z "$curr" ]; then
    echo "_help0"
    return 0
  fi

  # Shift past curr to get remaining args
  shift

  # Save argument count for accurate arity (after shifting curr)
  # This is the total count of arguments that will be passed to the function
  # Includes $next (if present) plus all remaining args in "$@"
  local arity=$#

  # Now shift $next so "$@" contains only the remaining args
  if [ -n "$next" ]; then
    shift
  fi

  # === STEP 1: Filter FIRST to narrow search space (performance optimization) ===
  # Only keep functions that match current prefix
  # This dramatically reduces search space for subsequent operations
  local deep_unknown=""
  local filtered=""
  for line in $functions; do
    case "$line" in
      ${curr}|_${curr}|__${curr}|___${curr}|_${curr}_*|__${curr}_*|___${curr}_*|_${curr}[0-9]*|__${curr}[0-9]*|___${curr}[0-9]*)
        filtered="$filtered $line"
        ;;
    esac
  done

  # === STEP 1b: OUTSIDE-IN (JB's design): try the LONGER name FIRST ===
  # The longest word chain wins; the arity grows only while shrinking back.
  # Without this, a short function with a matching arity would swallow
  # multi-word commands (e.g. _help1 eating 'help env' as an argument).
  if [ -n "$next" ]; then
    local filtered_deep=""
    for line in $filtered; do
      case "$line" in
        _${curr}_*|__${curr}_*|___${curr}_*)
          filtered_deep="$filtered_deep $line"
          ;;
      esac
    done
    if [ -n "$filtered_deep" ]; then
      local deep_result
      deep_result=$(to_function_call_scan "$filtered_deep" "${curr}_${next}" "$@")
      case "$deep_result" in
        _unknown_command1*) deep_unknown="$deep_result" ;;    # nothing deeper -- fall through to local match
        *) printf '%s\n' "$deep_result"; return 0 ;;
      esac
    fi
  fi

  # === STEP 2: Search in filtered set for exact matches ===
  # Arity was calculated above (total argument count after shifting curr)

  # Try: exact match, with underscore prefix(es), with underscore + arity
  # Support terminal (_), combinator (__), and set-combinator (___) functions
  # Search ONLY in filtered set (much faster than full list)
  for line in $filtered; do
    if [ "$curr" = "$line" ] || \
       [ "_${curr}" = "$line" ] || \
       [ "__${curr}" = "$line" ] || \
       [ "___${curr}" = "$line" ] || \
       [ "_${curr}${arity}" = "$line" ] || \
       [ "__${curr}${arity}" = "$line" ] || \
       [ "___${curr}${arity}" = "$line" ]; then
      # Found exact match - output function call with quoted arguments
      # Use printf with %q to properly quote each argument for eval safety
      printf "%s" "$line"
      if [ -n "$next" ]; then
        printf " %s" "$(sq "$next")"
      fi
      for arg in "$@"; do
        printf " %s" "$(sq "$arg")"
      done
      printf '\n'
      return 0
    fi
  done

  # === STEP 2b: the words ARE a command path, only the argument count is
  # wrong (e.g. 'stage build kernel' without the stage, 'stage filter
  # uncurated <stage>' without the source dir). Say so instead of letting a
  # shorter command swallow the last word as an argument or reporting the
  # first word as unknown.
  for line in $filtered; do
    case "$line" in
      _${curr}[0-9]*|__${curr}[0-9]*|___${curr}[0-9]*)
        printf '%s %s\n' "__wrong_arity1" "$(sq "$curr")"
        return 0 ;;
    esac
  done

  # === STEP 3: nothing here and nothing deeper: unknown command ===
  # (the deep branch already ran FIRST -- outside-in). Report the LONGEST
  # path tried, so 'stage nosuch' is named as such, not as 'stage'.
  if [ -n "$deep_unknown" ]; then
    printf '%s\n' "$deep_unknown"
    return 0
  fi
  printf '%s %s\n' "_unknown_command1" "$(sq "$curr")"
  return 0
}

env_resolve_file() {
  local var_name="$1"
  local location=""
  [ $# -lt 2 ] || location=$2
  local base="$ELEBAKE_BASE"
  local local_file="$base/.env/local/$var_name"
  local default_file="$base/.env/default/$var_name"
  local template_file="$ELEBAKE_TEMPLATE_DIR/environment/$var_name"

  case "$location" in
    local)    [ -f "$local_file" ]    && { printf 'local\n%s\n' "$local_file"; return 0; }; return 1 ;;
    default)  [ -f "$default_file" ]  && { printf 'default\n%s\n' "$default_file"; return 0; }; return 1 ;;
    template) [ -f "$template_file" ] && { printf 'template\n%s\n' "$template_file"; return 0; }; return 1 ;;
    "")
      if   [ -f "$local_file" ];    then printf 'local\n%s\n' "$local_file"
      elif [ -f "$default_file" ];  then printf 'default\n%s\n' "$default_file"
      elif [ -f "$template_file" ]; then printf 'template\n%s\n' "$template_file"
      else return 1
      fi
      ;;
    *) return 1 ;;
  esac
}

# resolve_item <dir> [<name>] [<strict>]
# The uniform "name / default / random" resolution automatism used across DB
# directories of symlinks (keys/, stage/, .staging/*/keys/). $dir is
# relative to $ELEBAKE_BASE.
#   1. <name> given and <dir>/<name> is a symlink -> basename of its target
#   2. else <dir>/default is a symlink            -> basename of its target
#   3. else <strict> non-empty                    -> return 1 (FAIL-CLOSED)
#   4. else                                        -> a random entry's basename
# Prints the resolved id on stdout; returns 0 when resolved, 1 otherwise.
# Callers that must never guess (signing keys) pass strict=non-empty.
# install_layout <basedir> <layout> — emit the mkdir/chmod commands for a
# directory layout (generic: the same pattern serves the DB structure, a stage,
# /boot, ...). <layout> is newline-separated "relpath:mode" entries; any extra
# colon-fields are ignored (so ELEBAKE_INIT_DIR_CONFIG can be fed in unchanged).
# The base directory itself is created at 0700. Dumb: it just walks the list.
install_layout() {
  local base="$1" layout="$2" rel mode rest
  printf '%s\n' "$MODIFY_DIR_CREATE '$base'"
  printf '%s\n' "$MODIFY_FILE_PERMS 0700 '$base'"
  printf '%s\n' "$layout" | while IFS=: read -r rel mode rest; do
    [ -n "$rel" ] || continue
    printf '%s\n' "$MODIFY_DIR_CREATE '$base/$rel'"
    printf '%s\n' "$MODIFY_FILE_PERMS $(optional_get_or_else mode 0700) '$base/$rel'"
  done
}

# is_pseudo_backend <name> — true if <name> is NOT a real signing backend:
# a hidden (.*) directory, or one listed in ELEBAKE_PSEUDO_BACKEND (e.g. stage).
# Lets `___prerequisites_verify0` enumerate the real backends (pkcs11, openpgp)
# from `ls $ELEBAKE_BASE` without hardcoding their names.
is_pseudo_backend() {
  case "$1" in .*) return 0 ;; esac
  local p
  for p in $ELEBAKE_PSEUDO_BACKEND; do
    [ "$1" = "$p" ] && return 0
  done
  return 1
}

resolve_item() {
  local dir="$1"
  local name="" strict=""
  [ $# -lt 2 ] || name=$2
  [ $# -lt 3 ] || strict=$3
  local abs="$ELEBAKE_BASE/$dir"

  # Explicit name: it must exist, and never falls through to default/random.
  # A SYMLINK entry (named->hidden, e.g. stage/<name> -> ../.staging/<id>)
  # resolves to the hidden id via readlink; a DIR entry (a named record, e.g.
  # pkcs11/<name>/) resolves to the name itself.
  if [ -n "$name" ]; then
    if [ -L "$abs/$name" ]; then
      basename -- "$(readlink "$abs/$name")"
      return 0
    elif [ -e "$abs/$name" ]; then
      printf '%s\n' "$name"
      return 0
    fi
    return 1
  fi

  # No name: a 'default' symlink names the fallback entry.
  if [ -L "$abs/default" ]; then
    basename -- "$(readlink "$abs/default")"
    return 0
  fi

  # No name, no default: fail-closed in strict mode (never a random signing key).
  if [ -n "$strict" ]; then
    return 1
  fi

  # Non-strict: pick a random entry (excluding 'default').
  local entries count idx pick
  entries=$(ls -1 "$abs" 2>>"$LOG_FILE" | grep -v '^default$')
  count=$(printf '%s\n' "$entries" | grep -c .)
  if [ "$count" -eq 0 ]; then
    return 1
  fi
  idx=$(( $(od -An -tu4 -N4 /dev/urandom) % count + 1 ))
  pick=$(printf '%s\n' "$entries" | sed -n "${idx}p")
  if [ -L "$abs/$pick" ]; then
    basename -- "$(readlink "$abs/$pick")"
  else
    printf '%s\n' "$pick"
  fi
  return 0
}

dispatch() {
  # Read resolved function call from environment (set by main)
  # This avoids stdin consumption, allowing batch-combinators to capture stdin
  local function_call="$ELEBAKE_CONTEXT_CALL"

  # Defensive: Check for empty function call
  if [ -z "$function_call" ]; then
    trace_log "!" "dispatch" "Called with empty ELEBAKE_CONTEXT_CALL"
    return 1
  fi

  # Parse function name (first word) and remaining arguments
  local function_name="${function_call%% *}"
  local args="${function_call#* }"

  # If no space found, args would equal function_call (no arguments case)
  if [ "$args" = "$function_call" ]; then
    args=""
  fi

  # Defensive: Check for empty function name
  if [ -z "$function_name" ]; then
    trace_log "!" "dispatch" "Empty function name (function_call='$function_call')"
    return 1
  fi

  # CRITICAL: Disable set -e before calling function
  # This prevents shell exit if the function returns non-zero (including batch codes >= 128)
  set +e

  # Execute the function with its arguments (using eval to preserve quoting)
  if [ -z "$args" ]; then
    $function_name
  else
    eval "$function_name $args"
  fi
  local func_exit=$?

  # CRITICAL: Ensure set +e before returning (nested functions may have re-enabled set -e)
  # This allows returning non-zero exit codes (including batch codes >= 128) without shell exit
  set +e
  return $func_exit
}

# pin_of <function> -- PIN is the interpreter of the function: the
# arity-specific pin ELEBAKE_INTERPRETER_<name><arity>, then the family pin
# ELEBAKE_INTERPRETER_<name>, then the class default -- by expansion
pin_of() {
  local m=${1#___} env_args pin
  m=${m#__}; m=${m#_}
  case "$1" in _*) ;; *) error "Function name without underscore prefix: $1 (check function naming convention)" ;; esac
  env_args=$( [ ! -d "$ELEBAKE_BASE/.env" ] || ELEBAKE_CACHE_ENV_ARGS=""; build_env_args )
  PIN=$(
    eval "$env_args"
    PIN=""
    for pin in "ELEBAKE_INTERPRETER_${m}" "ELEBAKE_INTERPRETER_${m%[0-9]}"; do
      ! variable_is_set "$pin" || eval "PIN=\$$pin"
      [ -z "$PIN" ] || break
    done
    [ -n "$PIN" ] || case "$1" in
      ___*) PIN=$ELEBAKE_BATCH_COMBINATOR_INTERPRETER ;;
      __*)  PIN=$ELEBAKE_COMBINATOR_INTERPRETER ;;
      *)    PIN=$ELEBAKE_TERMINAL_INTERPRETER ;;
    esac
    printf '%s\n' "$PIN"
  )
}

# dump_signature_status <dump> [<gnupghome>] -- gpg's status lines for <dump>.asc
dump_signature_status() {
  if test $# -ge 2 && test -n "$2"; then
    GNUPGHOME="$2" gpg --batch --status-fd 1 --verify "$1.asc" "$1" 2>>"$LOG_FILE"
  else
    gpg --batch --status-fd 1 --verify "$1.asc" "$1" 2>>"$LOG_FILE"
  fi
}

# secret_baseline <MACRO> -- the macro names a secret: a clear text, a hash
# or a salt. The one place that says so; the name carries it (LOADER_TRUST_*
# _SECRET, _DURESS, _SALT). A secret never is a word of a command line and
# never part of the text a function prints: it travels as the path of a file.
secret_baseline() {
  case "$1" in *_SECRET|*_DURESS|*_SALT) return 0 ;; esac
  return 1
}

# secret_name <basename> -- the name of a kept secret: letters, digits,
# _ . -, no leading dot. The one place that says so.
secret_name() {
  test -n "$1" && test "${1#.}" = "$1" && test "${1%%*[!A-Za-z0-9_.-]*}" = "$1"
}

# secret_read <basename> -- ONE line of stdin becomes .tmp/secret/.incoming
# of the database (directory 0700, file 0600); nothing read leaves it empty.
# A name that is none reads nothing: stdin stays untouched and no line is
# left behind. On a terminal the echo is off while the line is typed. The
# one place where the generator reads a secret, and it writes inside .tmp
# only: 'secret add' calls it, 'secret place' gives the line its name.
secret_read() {
  local line="" dir="$ELEBAKE_BASE/.tmp/secret"
  mkdir -p "$dir" && chmod 0700 "$dir" || return 1
  rm -f "$dir/.incoming"
  secret_name "$1" || return 0
  if [ -t 0 ]; then
    printf 'Secret (hidden): ' >&2
    trap 'stty echo' INT TERM
    stty -echo
    IFS= read -r line || :
    stty echo
    trap - INT TERM
    printf '\n' >&2
  else
    IFS= read -r line || :
  fi
  ( umask 077; : > "$dir/.incoming"; test -z "$line" || printf '%s\n' "$line" > "$dir/.incoming" )
  unset line
}

# secret_kenv <key> -- the kenv key names a secret: its leaf is one of
# ELEBAKE_KENV_MASK (the leaves earlboot takes out of the kenv once read:
# salts, answers). Same rule as secret_baseline: by path only.
secret_kenv() {
  local leaf
  for leaf in ${ELEBAKE_KENV_MASK#-}; do
    case "$1" in loader.trust.*."$leaf") return 0 ;; esac
  done
  return 1
}

# secret_expectation <expectation> -- the expectation record holds a secret:
# the hash of a sentinel answer, sha256(salt+word). The one place that says
# so; the record carries it: its type word is 'secret' ('secret <label>
# <hash>', where a public one says string, byte, macro or key). Only the
# type word is read here. Same rule as secret_baseline: by path only.
secret_expectation() {
  test "$(sed -n '1s/ .*//p' "$ELEBAKE_BASE/foundation/expectations/$1" 2>/dev/null)" = secret
}

# expectation_mark <expectation> -- the placeholder a render function prints
# where the value of a secret expectation belongs; 'stage secrets fill'
# replaces it in the rendered file from the record, inside a running script.
expectation_mark() {
  printf '@elebake-expectation:%s@' "$1"
}

# ram_dir -- the RAM disk of the database: ELEBAKE_TPM_WORKDIR, absolute or
# relative to the database (the shipped default .ram)
ram_dir() {
  local d="$ELEBAKE_TPM_WORKDIR"
  case "$d" in /*) ;; *) d="$ELEBAKE_BASE/$d" ;; esac
  printf '%s\n' "$d"
}

# lookup_interpreter -- the interpreter of the function call on stdin
lookup_interpreter() {
  local function_call PIN
  read -r function_call
  pin_of "${function_call%% *}"
  printf '%s\n' "$PIN"
}

# ANSI color codes (only applied when ELEBAKE_DISPLAY_ANSI=1; defined
# unconditionally so functions can reference them safely under set -u).
COLOR_RESET='\033[0m'
COLOR_RED='\033[1;31m'      # Errors
COLOR_YELLOW='\033[1;33m'   # Warnings
COLOR_GREEN='\033[1;32m'    # Success
COLOR_BLUE='\033[1;34m'     # Info/headings
COLOR_CYAN='\033[1;36m'     # Commands/examples
COLOR_GRAY='\033[2m'        # Debug/log

display() {
  local level="$1"
  shift
  local message="$*"
  local color=""
  local prefix=""

  # Determine color and prefix based on level
  case "$level" in
    error)
      color="$COLOR_RED"
      prefix="Error: "
      ;;
    warning)
      color="$COLOR_YELLOW"
      prefix="Warning: "
      ;;
    success)
      color="$COLOR_GREEN"
      prefix=""
      ;;
    info)
      color="$COLOR_BLUE"
      prefix=""
      ;;
    log)
      color="$COLOR_GRAY"
      prefix=""
      ;;
    plain|*)
      color=""
      prefix=""
      ;;
  esac

  # Output with or without color
  # Note: %b interprets backslash escapes in color codes (\033 -> ESC)
  if [ "$ELEBAKE_DISPLAY_ANSI" = "1" ] && [ -n "$color" ]; then
    printf '%b%s%s%b\n' "$color" "$prefix" "$message" "$COLOR_RESET" >&2
  else
    printf "%s%s\n" "$prefix" "$message" >&2
  fi
}

display_error()   { display error "$@"; }
display_warning() { display warning "$@"; }
display_success() { display success "$@"; }
display_info()    { display info "$@"; }
display_log()     { display log "$@"; }

# error - Print error message and exit
#
# Kept for backward compatibility, now uses display()
#
error() {
  display_error "$*"
  exit 1
}

generate_error() {
  local first=true

  if [ "$ELEBAKE_DISPLAY_ANSI" = "1" ]; then
    # Color version
    for line in "$@"; do
      if $first; then
        printf '%s\n' "printf \"# \\033[1;31mError:\\033[0m %s\\n\" \"$line\" >&2"
        first=false
      else
        printf '%s\n' "printf \"#   %s\\n\" \"$line\" >&2"
      fi
    done
  else
    # Plain version
    for line in "$@"; do
      if $first; then
        printf '%s\n' "printf \"# Error: %s\\n\" \"$line\" >&2"
        first=false
      else
        printf '%s\n' "printf \"#   %s\\n\" \"$line\" >&2"
      fi
    done
  fi

  printf '%s\n' "exit 1"
}

log() {
  display_log "$*"
}

follow_symlinks_safe() {
  local dir="$1"
  local name="$2"

  local symlink_depth=0
  local max_symlinks=40  # POSIX SYMLOOP_MAX

  while [ -L "$dir/$name" ]; do
    symlink_depth=$((symlink_depth + 1))
    if [ "$symlink_depth" -gt "$max_symlinks" ]; then
      return 1  # Symlink loop or too deep
    fi

    name=$(readlink "$dir/$name")
    # If relative path, resolve it
    case "$name" in
      /*) ;;  # absolute path
      *) name="$dir/$name" ;;  # relative path
    esac
  done

  # Return basename only
  basename -- "$name"
  return 0
}

has_newline_in_path() {
  local path="$1"
  # wc -l counts newlines - if > 0, the path contains embedded newlines
  [ "$(printf '%s' "$path" | wc -l)" -gt 0 ]
}

# Exit codes above 128 are batch pointers: 128 + (p << 6) + id names the ring position
# .tmp/batch-exits/<id> where the runner recorded its lines. Whether a code IS a pointer is
# decided by WHO the child is, never by the value: the producer's return is a pointer when
# the dispatched function is the runner _batch2, the consumer's exit is a pointer when the
# dispatched function is a batch combinator (its interpreter spawns the runner). Everywhere
# else a code other than 0 is the failure bit -- an interpreter killed by a signal (the
# shell renders that as 128 + signum) included. We only accumulate over the children.

# exit_signal_number <code> -- the signal behind a shell-rendered signal death (for a message)
exit_signal_number() {
	echo $(( $1 - 128 ))
}

# check_batch_success <code> [<is-batch>] -- did the child succeed? A child whose code is a
# batch pointer (is-batch = 1) succeeded when every recorded line succeeded; a line's own
# nested pointer is the third field the runner recorded, so the recursion never guesses
# context_call_is_batch -- 1 when the resolved top-level call returns a batch pointer
# (the runner itself, or a batch combinator whose interpreter spawns the runner)
# context_call_batch -- CONTEXT_IS_BATCH is 1 when the resolved call is the
# batch runner or a batch combinator (its exit code is a batch pointer),
# else 0. No process; context_call_is_batch prints it.
context_call_batch() {
	case "$ELEBAKE_CONTEXT_CALL" in
		_batch2*|___*) CONTEXT_IS_BATCH=1 ;;
		*) CONTEXT_IS_BATCH=0 ;;
	esac
}

context_call_is_batch() {
	local CONTEXT_IS_BATCH
	context_call_batch
	echo "$CONTEXT_IS_BATCH"
}

check_batch_success() {
	local exit_code="$1" is_batch=0
	[ $# -lt 2 ] || is_batch=$2

	# Exit 0: Success
	if [ "$exit_code" -eq 0 ]; then
		return 0
	fi

	# Not a batch pointer (a plain failure, or a signal death rendered as 128+N)
	if [ "$exit_code" -lt 128 ] || [ "$is_batch" != 1 ]; then
		return 1
	fi

	# Batch completion - recursively check children
	local batch_id=$(( (exit_code - 128) & 0x3F ))
	local batch_file="$ELEBAKE_BASE/.tmp/batch-exits/$batch_id"

	if [ ! -f "$batch_file" ]; then
		# Batch file missing
		return 1
	fi

	# Check each child recursively
	# Note: || [ -n "$child_exit" ] prevents set -e from triggering on EOF
	while IFS='|' read -r child_exit child_func child_ref || [ -n "$child_exit" ]; do
		[ -n "$child_exit" ] || continue
		if [ -n "$child_ref" ]; then
			check_batch_success "$child_exit" 1 || return 1
		else
			[ "$child_exit" -eq 0 ] || return 1
		fi
	done < "$batch_file"

	# All children succeeded
	return 0
}

produce_with_exit() {
	local exit_file="$1"
	local stdout_file="$2"
	# $3 (stderr_file) unused - stderr flows naturally

	trace_log "|" "produce_with_exit" "ENTRY: ELEBAKE_CONTEXT_CALL='$ELEBAKE_CONTEXT_CALL'"

	set +e  # Temporarily disable errexit to capture exit code
	# The generator inherits the caller's stdin: a form that takes its input
	# from stdin reads it here. The batch runner gives its lines none.
	# Stderr flows naturally (not captured) to allow LOG_FILE redirections to work
	# A subshell: an exit inside the dispatched function ends the subshell,
	# not this one, and the exit code reaches the file below
	( dispatch ) > "$stdout_file"
	local dispatch_exit=$?
	trace_log "|" "produce_with_exit" "dispatch returned: $dispatch_exit before set -e"
	set -e  # Re-enable errexit

	trace_log "|" "produce_with_exit" "dispatch returned: $dispatch_exit after set -e"

	# Store exit code in file
	echo "$dispatch_exit" > "$exit_file"

	trace_log "|" "produce_with_exit" "Wrote exit code to file: $exit_file"

	# Use recursive helper to check if execution succeeded (the dispatch's
	# return is a batch pointer only when the dispatched function is the runner)
	if ! check_batch_success "$dispatch_exit" "$producer_is_batch"; then
		# Failure path: show captured output, report on stderr.
		# The failure already propagates out-of-band via the producer exit
		# channel (combine_exit_codes), so no error script is injected into
		# the pipe — an injected script would be executed by sh interpreters
		# but rendered as garbage by data interpreters (cat, cut -b3-).
		cat "$stdout_file"
		printf "# Error: %s\n" "Command failed with exit $dispatch_exit" >&2
		return "$dispatch_exit"
	else
		# Success path: output dispatch results
		cat "$stdout_file"
		return $dispatch_exit
	fi
}

extract_line1() {
	IFS= read -r first_line
	echo "$first_line"
	cat
}

to_trace_file() {
	local prefix="$1"
	local context="$2"
	local message="$3"

	if [ -n "$ELEBAKE_TRACE_FILE" ]; then
		# Capture stdin to temp file first
		local temp_data=$(mktemp "$ELEBAKE_BASE/.tmp/trace-data.XXXXXX")
		cat > "$temp_data"

		# Write marker to trace file
		trace_log "$prefix" "$context" "$message"

		# Write captured data to trace file (appears after marker)
		cat "$temp_data" >> "$ELEBAKE_TRACE_FILE"

		# Output captured data to stdout (continue pipeline)
		cat "$temp_data"
		$MODIFY_FILE_REMOVE "$temp_data"
	else
		# No tracing - just pass through
		cat
	fi
}

consume_with_exit() {
	local exit_file="$1"
	local interpreter="$2"

	# Defensive: If exit_file not provided, just pass through
	if [ -z "$exit_file" ]; then
		cat
		return 1
	fi

	# Create temp file for interpreter stdout
	local stdout_file=$(mktemp "$ELEBAKE_BASE/.tmp/consumer-out.XXXXXX")

	# Run interpreter and capture exit code
	# CRITICAL: set +e prevents shell exit on non-zero, allowing exit code capture
	set +e
	eval "run_env -- $interpreter" > "$stdout_file"
	local exit_code=$?
	set -e
	# Store exit code for caller
	echo "$exit_code" > "$exit_file"

	# Output interpreter results to stdout
	cat "$stdout_file"
	$MODIFY_FILE_REMOVE "$stdout_file"

	return $exit_code
}

# owner_keep <path>... -- what a run as another user (root under sudo) has
# just created in the database belongs to the owner of the database's .tmp
# again; a run as that owner does nothing
owner_keep() {
	local o
	o=$($EXAMINE_FILE_OWNER "$ELEBAKE_BASE/.tmp" 2>/dev/null) || return 0
	test "${o%%:*}" = "$(id -u)" || $MODIFY_FILE_OWNER "$o" "$@" 2>>"$LOG_FILE" || true
}

# batch_id_take -- BATCH_ID is the next slot of the batch ring (64 slots,
# round-robin; the counter file holds the next). No process: the counter
# is read with read, the id is a variable. get_batch_id prints it.
batch_id_take() {
	local counter_file="$ELEBAKE_BASE/.tmp/batch-counter"
	local batch_dir="$ELEBAKE_BASE/.tmp/batch-exits"
	local batch_id=0

	if [ -f "$counter_file" ]; then
		read -r batch_id < "$counter_file" 2>>"$LOG_FILE" || batch_id=0
		[ -n "$batch_id" ] || batch_id=0
		batch_id=$(( batch_id % 64 ))
	fi

	# Calculate next position (circular)
	local next_id=$(( (batch_id + 1) % 64 ))
	$MODIFY_FILE_REMOVE "$counter_file" 2>>"$LOG_FILE"
	echo "$next_id" > "$counter_file" 2>>"$LOG_FILE"
	owner_keep "$counter_file"

	# Return current position (caller will overwrite this batch file)
	BATCH_ID=$batch_id
}

get_batch_id() {
	local BATCH_ID
	batch_id_take
	echo "$BATCH_ID"
}

store_batch_exits() {
	local batch_id="$1"
	shift
	local batch_file="$ELEBAKE_BASE/.tmp/batch-exits/$batch_id"

	# Create batch file with space-separated exit codes
	echo "$@" > "$batch_file" 2>>"$LOG_FILE"
}

free_batch_id() {
	local batch_id="$1"
	local batch_file="$ELEBAKE_BASE/.tmp/batch-exits/$batch_id"

	$MODIFY_FILE_REMOVE "$batch_file" 2>>"$LOG_FILE"
}

# combine_exit_codes <init-bits> <producer-exit> <consumer-exit> [<producer-is-batch> <consumer-is-batch>]
combine_exit_codes() {
	local init_bits="$1"
	local producer_exit="$2"
	local consumer_exit="$3"
	local producer_is_batch=0 consumer_is_batch=0
	[ $# -lt 4 ] || producer_is_batch=$4
	[ $# -lt 5 ] || consumer_is_batch=$5

	# Trace entry point with all parameters
	trace_log "|" "combine_exit_codes" "ENTRY: init_bits='$init_bits' producer_exit='$producer_exit' consumer_exit='$consumer_exit'"

	# Defensive: Check if exit codes are valid numbers
	if [ -z "$producer_exit" ] || ! [ "$producer_exit" -eq "$producer_exit" ] 2>/dev/null; then
		trace_log "!" "combine_exit_codes" "Invalid producer_exit='$producer_exit' - FAILING"
		echo "# ERROR: Invalid producer_exit='$producer_exit' in combine_exit_codes" >&2
		return 1
	fi
	if [ -z "$consumer_exit" ] || ! [ "$consumer_exit" -eq "$consumer_exit" ] 2>/dev/null; then
		trace_log "!" "combine_exit_codes" "Invalid consumer_exit='$consumer_exit' - FAILING"
		echo "# ERROR: Invalid consumer_exit='$consumer_exit' in combine_exit_codes" >&2
		return 1
	fi

	# Check if producer is batch completion code (the dispatched function is the runner)
	if [ "$producer_is_batch" = 1 ] && [ "$producer_exit" -ge 128 ]; then
		# Producer returned batch code - propagate it up
		# Extract batch_id and read batch file
		local batch_id=$(( (producer_exit - 128) & 0x3F ))
		local batch_file="$ELEBAKE_BASE/.tmp/batch-exits/$batch_id"

		if [ ! -f "$batch_file" ]; then
			echo "# ERROR: Batch file not found: $batch_file" >&2
			return 1
		fi

		# Build space-separated list of child results
		local children=""
		# Note: || [ -n "$exit_code" ] prevents set -e from triggering on EOF
		while IFS='|' read -r exit_code function_args batch_ref || [ -n "$exit_code" ]; do
			# Skip empty lines
			[ -z "$exit_code" ] && continue

			if [ -z "$children" ]; then
				children="$exit_code"
			else
				children="$children $exit_code"
			fi
		done < "$batch_file"

		# Construct hierarchical structure: "batch_children . consumer"
		# Consumer normalized to bit
		local c_bit=0
		if [ "$consumer_exit" -ne 0 ]; then
			c_bit=1
		fi
		ELEBAKE_CONTEXT_EXIT_BITS="$children . $c_bit"
		export ELEBAKE_CONTEXT_EXIT_BITS

		# Propagate batch completion code
		return "$producer_exit"
	fi

	# Check if consumer is batch completion code
	if [ "$consumer_is_batch" = 1 ] && [ "$consumer_exit" -ge 128 ]; then
		# Consumer returned batch code (the dispatched function is a batch combinator)
		# Extract batch_id from batch exit code
		local batch_id=$(( (consumer_exit - 128) & 0x3F ))

		# Read batch file and construct child results
		local batch_file="$ELEBAKE_BASE/.tmp/batch-exits/$batch_id"

		if [ ! -f "$batch_file" ]; then
			echo "# ERROR: Batch file not found: $batch_file" >&2
			return 1
		fi

		# Build space-separated list of child results
		local children=""
		# Note: || [ -n "$exit_code" ] prevents set -e from triggering on EOF
		while IFS='|' read -r exit_code function_args batch_ref || [ -n "$exit_code" ]; do
			# Skip empty lines
			[ -z "$exit_code" ] && continue

			# Each line is a child result (already encoded as single exit code)
			if [ -z "$children" ]; then
				children="$exit_code"
			else
				children="$children $exit_code"
			fi
		done < "$batch_file"

		# Normalize producer to bit
		local p_bit=0
		if [ "$producer_exit" -ne 0 ]; then
			p_bit=1
		fi

		# Construct hierarchical structure: "p . child1 child2 child3"
		# Store in EXIT_BITS for debugging/analysis
		ELEBAKE_CONTEXT_EXIT_BITS="$p_bit . $children"
		export ELEBAKE_CONTEXT_EXIT_BITS

		# Propagate batch completion code
		return "$consumer_exit"
	fi

	# Both producer and consumer are regular exit codes (0-127) or signal deaths
	# Normalize to bits and encode
	local p_bit=0
	if [ "$producer_exit" -ne 0 ]; then
		p_bit=1
	fi

	local c_bit=0
	if [ "$consumer_exit" -ne 0 ]; then
		c_bit=1
	fi

	# Build pair structure: "p.c"
	ELEBAKE_CONTEXT_EXIT_BITS="$p_bit.$c_bit"
	export ELEBAKE_CONTEXT_EXIT_BITS


	# Encode into bit pattern
	# Current level encoding: (p << 1) | c
	local encoded=$(( (p_bit << 1) | c_bit ))

	# Return encoded exit code
	return "$encoded"
}

#@help _note1
# @command note <text>
# @summary Print '# <text>' to stderr -- a line for the caller (a report, a finding) that a running batch shows; cat shows it too
# @group   setup
# @internal
# @example elebake note 'macro LOADER_TRUST_ACPI_DIGEST has no value yet'
#@end
_note1() {
        local t
        t=$(sq "$1"); t=${t#\'}; t=${t%\'}
        printf '%s\n' "printf '# %s\\n' '$t' >&2"
}

#@help _comment1
# @command comment <text>
# @summary Print one comment line '# <text>' -- the neutral element of a batch that has nothing left to do (sh runs it as a no-op, cat shows why)
# @group   setup
# @internal
# @example elebake comment 'loader does not host phase SYSINIT'
#@end
_comment1() {
  printf '# %s\n' "$1"
}

#@help _error1
# @internal emit an error line + exit 1 (arity family: 1-3 message parts)
#@end
_error1() {
  generate_error "$1"
}

#@help _error2
# @internal arity sibling of error (two message parts)
#@end
_error2() {
  generate_error "$1" "$2"
}

#@help _error3
# @internal arity sibling of error (three message parts)
#@end
_error3() {
  generate_error "$1" "$2" "$3"
}

#@help _fail2
# @internal emit a labeled failure with exit code (used by prerequisite chains)
#@end
_fail2() {
  local exit_code="$1"
  local message="$2"

  # Output error message to stderr
  if [ "$ELEBAKE_DISPLAY_ANSI" = "1" ]; then
    echo "printf \"# \\033[1;31mError:\\033[0m %s\\n\" \"$message\" >&2"
  else
    echo "printf \"# Error: %s\\n\" \"$message\" >&2"
  fi

  # Exit with preserved code
  echo "exit $exit_code"
}

#@help _log1
# @internal emit a log line (arity family: 1-3 message parts)
#@end
_log1() {
  echo "printf \"# %s\\n\" \"$1\""
}

#@help _log2
# @internal arity sibling of log (two message parts)
#@end
_log2() {
  echo "printf \"# %s\\n\" \"$1\""
  echo "printf \"# %s\\n\" \"$2\""
}

#@help _log3
# @internal arity sibling of log (three message parts)
#@end
_log3() {
  echo "printf \"# %s\\n\" \"$1\""
  echo "printf \"# %s\\n\" \"$2\""
  echo "printf \"# %s\\n\" \"$3\""
}

#-----------------------------------------------------------------------------
# process_arguments + main (generic orchestration, moved from the monolith)
#-----------------------------------------------------------------------------

COMMAND_ALIASES="env:environment"

#@help apply_command_alias
# @internal expand a short command word to its full form (first word only)
#@end
# alias_of <word> -- ALIAS is the command word behind an alias of
# COMMAND_ALIASES ("alias:word"), else the word itself. No process:
# process_arguments asks it once per call. apply_command_alias prints it.
alias_of() {
  local pair
  ALIAS=$1
  for pair in $COMMAND_ALIASES; do
    case "$pair" in
      "$1":*) ALIAS=${pair#*:}; return 0 ;;
    esac
  done
}

apply_command_alias() {
  local ALIAS
  alias_of "$1"
  printf '%s' "$ALIAS"
}

process_arguments() {
  if [ $# -gt 0 ]; then
    local first_word
    alias_of "$1"; first_word=$ALIAS
    shift
    set -- "$first_word" "$@"
  fi

  # Resolve function call first (needed for module loading and execution)
  local resolved_call=$(to_function_call "$ANCHOR_FUNCTIONS" "$@")
  export ELEBAKE_CONTEXT_CALL="$resolved_call"

  # Dynamic module loading: deterministic function-to-module lookup
  # Extract function name (first word before space or entire string if no space)
  local func_name="${resolved_call%% *}"

  # Who the child is decides how its exit code reads: the runner's return is a
  # batch pointer, a batch combinator's interpreter spawns the runner and returns
  # one; every other code other than 0 is the failure bit (see combine_exit_codes)
  local producer_is_batch=0 consumer_is_batch=0
  case "$func_name" in
    _batch2) producer_is_batch=1 ;;
    ___*) consumer_is_batch=1 ;;
  esac

  # Look up module in FUNCTION_MODULES mapping (format: "func:module.sh func:module.sh ...")
  # This is a build-time generated mapping - see scripts/generate-metadata.sh
  for mapping in $FUNCTION_MODULES; do
    case "$mapping" in
      "$func_name":*)
        # Extract module name after colon
        local module_name="${mapping#*:}"
        local module_file="$ELEBAKE_LIBDIR/include/$module_name"

        # Load module if it exists
        if [ -f "$module_file" ]; then
          . "$module_file"
        fi
        break
        ;;
    esac
  done

  # Setup automatic logging and tracing (if retention configured)
  # Note: func_name already extracted above for module loading

  # Retention settings, as the environment carries them
  local log_retention=$ELEBAKE_RETENTION_DAYS_LOG
  local trace_retention=$ELEBAKE_RETENTION_DAYS_TRACE

  # Generate timestamp components
  local log_date=$(date +%Y-%m-%d)
  local log_time=$(date +%H%M%S)
  local log_timestamp="${log_time}.$$"  # Include PID to prevent collisions

  # Determine log base directory (bootstrap uses target database, others use current)
  local log_base="$ELEBAKE_BASE"
  if [ "$func_name" = "__bootstrap2" ]; then
    # Bootstrap: extract basedir from first argument
    log_base="$1"
  fi

  # Create log directory for today (if logging/tracing enabled)
  if [ "$log_retention" -gt 0 ] || [ "$trace_retention" -gt 0 ]; then
    local log_dir="$log_base/.log/$log_date"
    $MODIFY_DIR_CREATE "$log_dir" 2>>"$LOG_FILE" || true
    # Set proper permissions on .log directory (extract from ELEBAKE_INIT_DIR_CONFIG)
    local log_mode=$(echo "$ELEBAKE_INIT_DIR_CONFIG" | grep '^\.log:' | cut -d: -f2)
    if [ -n "$log_mode" ]; then
      $MODIFY_FILE_PERMS "$log_mode" "$log_base/.log" 2>>"$LOG_FILE" || true
    fi
  fi

  # Ensure .tmp directory exists (required for exit code propagation)
  # This is needed before any mktemp calls in the pipeline execution below
  # Note: init also creates .tmp, but dispatch needs it first (chicken-and-egg problem)
  # Mode 0750: allows group access for sudo scenarios (operational directory)
  if [ ! -d "$ELEBAKE_BASE/.tmp/batch-exits" ]; then
    $MODIFY_DIR_CREATE "$ELEBAKE_BASE/.tmp" "$ELEBAKE_BASE/.tmp/batch-exits" 2>>"$LOG_FILE" || true
    $MODIFY_FILE_PERMS 0750 "$ELEBAKE_BASE/.tmp" 2>>"$LOG_FILE" || true
  fi

  # Setup LOG_FILE (if not already set and retention > 0)
  # Treat /dev/null as "not set" since it's the default value
  if { [ -z "$LOG_FILE" ] || [ "$LOG_FILE" = "/dev/null" ]; } && [ "$log_retention" -gt 0 ]; then
    # Only use real log file if directory exists and is writable (graceful degradation)
    if [ -d "$log_base/.log/$log_date" ] && [ -w "$log_base/.log/$log_date" ]; then
      export LOG_FILE="$log_base/.log/$log_date/${log_timestamp}_${func_name}.log"
    else
      export LOG_FILE="/dev/null"
    fi
  elif [ "$log_retention" -eq 0 ]; then
    # Retention disabled - redirect to /dev/null
    export LOG_FILE="/dev/null"
  fi

  # Setup TRACE_FILE automatically based on retention setting
  # If the caller named no ELEBAKE_TRACE_FILE, create it in database's .log/ directory
  if [ -z "$ELEBAKE_TRACE_FILE" ] && [ "$trace_retention" -gt 0 ]; then
    # Only use real trace file if directory exists and is writable (graceful degradation)
    if [ -d "$log_base/.log/$log_date" ] && [ -w "$log_base/.log/$log_date" ]; then
      export ELEBAKE_TRACE_FILE="$log_base/.log/$log_date/${log_timestamp}_${func_name}.trace"
    else
      ELEBAKE_TRACE_FILE=""
    fi
  elif [ "$trace_retention" -eq 0 ]; then
    # Trace disabled: the empty value says "no trace"
    ELEBAKE_TRACE_FILE=""
  fi

  # Execute pipeline with optional tracing
  # If ELEBAKE_TRACE_FILE names a file, capture intermediate output via tee
  if [ -n "$ELEBAKE_TRACE_FILE" ]; then
    # Validate trace file path to prevent creating files with bare PIDs
    # Path must contain a slash (absolute or relative) or start with a dot
    case "$ELEBAKE_TRACE_FILE" in
      */*|.*)
        # Valid path - contains directory component
        ;;
      *)
        # Invalid: bare filename without directory (could be corrupted to PID)
        echo "# ERROR: Invalid trace file path (must be absolute or relative with directory): $ELEBAKE_TRACE_FILE" >&2
        echo "#        Disabling tracing for safety." >&2
        ELEBAKE_TRACE_FILE=""
        ;;
    esac
  fi

  # Inherited EXIT_BITS (0 at the top level)
  local init_bits="$ELEBAKE_CONTEXT_EXIT_BITS"

  # If ELEBAKE_TRACE_FILE is still set after validation, capture intermediate output via tee
  if [ -n "$ELEBAKE_TRACE_FILE" ]; then
    trace_log "|" "process_arguments" "provided arguments '$*' resolve to function call: '$resolved_call'"
    trace_log "|" "process_arguments" "inherited EXIT_BITS: $init_bits"

    # Determine interpreter based on resolved function (intrinsic classification)
    local interpreter=$(echo "$resolved_call" | lookup_interpreter)
    trace_log "|" "process_arguments" "Interpreter resolved: $interpreter"


    # Store trace file locally and export for subshells in pipeline
    local trace_file="$ELEBAKE_TRACE_FILE"
    export ELEBAKE_TRACE_FILE

    # Create temp files for exit codes
    local temp_producer_exit=$(mktemp "$ELEBAKE_BASE/.tmp/producer-exit.XXXXXX")
    local temp_producer_out=$(mktemp "$ELEBAKE_BASE/.tmp/producer-out.XXXXXX")
    local temp_producer_err=$(mktemp "$ELEBAKE_BASE/.tmp/producer-err.XXXXXX")
    local temp_consumer_exit=$(mktemp "$ELEBAKE_BASE/.tmp/consumer-exit.XXXXXX")

    # Debug temp files to trace data flow
    local temp_after_produce=$(mktemp "$ELEBAKE_BASE/.tmp/debug-after-produce.XXXXXX")
    local temp_after_trace1=$(mktemp "$ELEBAKE_BASE/.tmp/debug-after-trace1.XXXXXX")
    local temp_after_consume=$(mktemp "$ELEBAKE_BASE/.tmp/debug-after-consume.XXXXXX")

    # Run pipeline: produce_with_exit | to_trace_file | consume_with_exit | to_trace_file
    produce_with_exit "$temp_producer_exit" "$temp_producer_out" "$temp_producer_err" \
      | tee "$temp_after_produce" \
      | to_trace_file '=' 'process_arguments' '--- input to interpreter ---' \
      | tee "$temp_after_trace1" \
      | consume_with_exit "$temp_consumer_exit" "$interpreter" \
      | tee "$temp_after_consume" \
      | to_trace_file '>' 'process_arguments' '--- output from interpreter ---'

    # Read exit codes from temp files; trace only the error paths and the
    # final values (logged below as "producer/consumer exit code: ...")
    if [ ! -f "$temp_producer_exit" ]; then
      trace_log "!" "process_arguments" "Producer exit file missing!"
    elif [ ! -s "$temp_producer_exit" ]; then
      trace_log "!" "process_arguments" "Producer exit file exists but is empty!"
    fi
    local producer_exit=$(cat "$temp_producer_exit" 2>/dev/null || echo "ERROR_PRODUCER")

    if [ ! -f "$temp_consumer_exit" ]; then
      trace_log "!" "process_arguments" "Consumer exit file missing!"
    elif [ ! -s "$temp_consumer_exit" ]; then
      trace_log "!" "process_arguments" "Consumer exit file exists but is empty!"
    fi
    local consumer_exit=$(cat "$temp_consumer_exit" 2>/dev/null || echo "ERROR_CONSUMER")

    # Clean up temp files
    $MODIFY_FILE_REMOVE "$temp_producer_exit" "$temp_producer_out" "$temp_producer_err" "$temp_consumer_exit" \
          "$temp_after_produce" "$temp_after_trace1" "$temp_after_consume"

    trace_log "|" "process_arguments" "producer exit code: $producer_exit"
    trace_log "|" "process_arguments" "consumer exit code: $consumer_exit"

    # Combine exit codes and construct hierarchical structure
    # Let combine_exit_codes understand what exit codes mean and handle them
    # CRITICAL: Disable set -e to allow capturing exit codes >127
    local combined_exit
    if [ "$consumer_is_batch" != 1 ] && [ "$consumer_exit" -ge 129 ] && [ "$consumer_exit" -le 160 ]; then
      printf "# Error: %s\n" "Interpreter killed by signal $(exit_signal_number "$consumer_exit") (exit $consumer_exit)" >&2
    fi
    set +e
    combine_exit_codes "$init_bits" "$producer_exit" "$consumer_exit" "$producer_is_batch" "$consumer_is_batch"
    combined_exit=$?
    set -e

    trace_log "|" "process_arguments" "combined exit code: $combined_exit"
    trace_log "|" "process_arguments" "final EXIT_BITS: ${ELEBAKE_CONTEXT_EXIT_BITS}"
    trace_log "=" "process_arguments" "=========================================="

    set +e
    return $combined_exit
  else
    # No tracing: direct execution (faster, cleaner output)
    local interpreter=$(echo "$resolved_call" | lookup_interpreter)

    # Create temp files for exit codes
    local temp_producer_exit=$(mktemp "$ELEBAKE_BASE/.tmp/producer-exit.XXXXXX")
    local temp_producer_out=$(mktemp "$ELEBAKE_BASE/.tmp/producer-out.XXXXXX")
    local temp_producer_err=$(mktemp "$ELEBAKE_BASE/.tmp/producer-err.XXXXXX")
    local temp_consumer_exit=$(mktemp "$ELEBAKE_BASE/.tmp/consumer-exit.XXXXXX")

    # Run pipeline: produce_with_exit | consume_with_exit (no tracing)
    produce_with_exit "$temp_producer_exit" "$temp_producer_out" "$temp_producer_err" \
      | consume_with_exit "$temp_consumer_exit" "$interpreter"

    local producer_exit=$(cat "$temp_producer_exit" 2>/dev/null || echo "ERROR_PRODUCER")
    local consumer_exit=$(cat "$temp_consumer_exit" 2>/dev/null || echo "ERROR_CONSUMER")

    $MODIFY_FILE_REMOVE "$temp_producer_exit" "$temp_producer_out" "$temp_producer_err" "$temp_consumer_exit"

    # Combine exit codes and construct hierarchical structure
    # Let combine_exit_codes understand what exit codes mean and handle them
    # CRITICAL: Disable set -e to allow capturing exit codes >127
    local combined_exit
    if [ "$consumer_is_batch" != 1 ] && [ "$consumer_exit" -ge 129 ] && [ "$consumer_exit" -le 160 ]; then
      printf "# Error: %s\n" "Interpreter killed by signal $(exit_signal_number "$consumer_exit") (exit $consumer_exit)" >&2
    fi
    set +e
    combine_exit_codes "$init_bits" "$producer_exit" "$consumer_exit" "$producer_is_batch" "$consumer_is_batch"
    combined_exit=$?
    set -e
    set +e
    return $combined_exit
  fi
}

main() {
  # Normal user flow starts here
  # (Environment already bootstrapped at top level before main() was called)

  # Capture original command for interpreter context
  ELEBAKE_CONTEXT_COMMAND="$*"
  local first="" func_name=""
  [ $# -eq 0 ] || first=$1

  # Trace: Initial command invocation
  trace_log "=" "main" "=========================================="
  [ -z "$ELEBAKE_TRACE_FILE" ] || trace_log "|" "main" "Session started: $(date '+%Y-%m-%d %H:%M:%S')"
  trace_log "|" "main" "Command: elebake.sh $*"

  #---------------------------------------------------------------------------
  # Part 1: Special commands that run BEFORE environment checks
  #---------------------------------------------------------------------------
  #
  # Some commands need to run before ELEBAKE_BASE existence checks:
  # - bootstrap: Creates the database, so BASE doesn't need to exist yet
  #
  # These commands handle their own environment setup and exit early.
  #
  if [ "$first" = "bootstrap" ]; then
    # Bootstrap command: Configure environment before dispatch
    # Bootstrap runs BEFORE database exists, so we must provide complete
    # environment via CACHE_ENV_ARGS (no .env files available yet)

    # Resolve function call first (needed for module loading)
    local resolved_call=$(to_function_call "$ANCHOR_FUNCTIONS" "$@")
    export ELEBAKE_CONTEXT_CALL="$resolved_call"

    # Only the bootstrap batch itself takes this path (it runs under sh -e,
    # before any database exists). Its own lines -- bootstrap name valid,
    # bootstrap scaffold, bootstrap init, bootstrap link -- start with the
    # same word but are ordinary no-database commands: they go through
    # process_arguments like every other line (Part 2 admits them).
    func_name="${resolved_call%% *}"
    case "$func_name" in
      ___bootstrap2|__bootstrap1) ;;
      *) func_name="" ;;
    esac
  fi
  if [ -n "$func_name" ]; then
    # Dynamic module loading: deterministic function-to-module lookup
    # Bootstrap bypasses process_arguments(), so we must load module manually
    for mapping in $FUNCTION_MODULES; do
      case "$mapping" in
        "$func_name":*)
          local module_name="${mapping#*:}"
          local module_file="$ELEBAKE_LIBDIR/include/$module_name"
          if [ -f "$module_file" ]; then
            . "$module_file"
          fi
          break
          ;;
      esac
    done

    # No database exists: the environment is the shipped baseline
    # (template/environment), and the bootstrap batch itself runs under
    # sh -e. The scratch of every line (.tmp: exit propagation, the batch
    # ring) lives in the database the batch creates -- its name is the
    # first argument, checked here before a directory is born (the batch
    # line 'bootstrap name valid' records the same rule), the directory
    # made 0700 (what 'bootstrap scaffold' ensures again). Neither TMPDIR
    # nor /tmp: an implicit default, and a foreign directory.
    local name=""
    [ $# -lt 2 ] || name=$2
    { test -n "$name" && test "${name#*/}" = "$name" && test "$name" != db; } || error "bootstrap: <name> is a plain database name -- no slash, not db: $(optional_get_or_else name '(missing)') (e.g. production)"
    ELEBAKE_BASE="$ELEBAKE_ROOT/$name"
    ELEBAKE_ENV_DIR="$ELEBAKE_BASE/.env"
    if [ ! -d "$ELEBAKE_BASE" ]; then
      $MODIFY_DIR_CREATE "$ELEBAKE_BASE" && $MODIFY_FILE_PERMS 0700 "$ELEBAKE_BASE"
    fi
    export LOG_FILE
    export ELEBAKE_CACHE_ENV_ARGS="$(bootstrap_env_args)"

    # Evaluate CACHE_ENV_ARGS to make variables available for lookup_interpreter
    eval "export $ELEBAKE_CACHE_ENV_ARGS"

    # Dispatch function (generates commands, reads from CONTEXT_CALL)
    local function_output=$(dispatch)

    # Lookup interpreter (can now see CACHE_ENV_ARGS with interpreter override)
    local interpreter=$(echo "$resolved_call" | lookup_interpreter)

    # Execute the captured output
    echo "$function_output" | run_env -- $interpreter

    return 0  # Bootstrap complete, exit early
  fi

  #---------------------------------------------------------------------------
  # Part 2: Environment checks (required for all normal commands)
  #---------------------------------------------------------------------------

  # Allow certain commands without database (defined in COMMANDS_WITHOUT_DATABASE)
  # These commands can run before database initialization (e.g., help, bootstrap).
  # ONLY when no database exists: with a database present every command --
  # including the help family -- takes the full path (env loaded, user pins
  # honoured, and 'help env' resolves the REAL layer cascade; the root
  # fallback below would otherwise shadow the database).
  if [ ! -d "$ELEBAKE_BASE/.env" ]; then
  for cmd in $COMMANDS_WITHOUT_DATABASE; do
    for arg in "$@"; do
      if [ "$arg" = "$cmd" ]; then
        # help before any database: process_arguments() needs .tmp for
        # exit propagation, so the scratch is under the elebake root --
        # derived from ELEBAKE_BASE, never TMPDIR or /tmp;
        # make man binds a root of its own. Other commands (bootstrap,
        # init) bind their own ELEBAKE_BASE.
        if [ "$cmd" = "help" ]; then
          ELEBAKE_BASE="$ELEBAKE_ROOT"
          ELEBAKE_ENV_DIR="$ELEBAKE_BASE/.env"
        fi
        # complete before any database: the same scratch as help (keyed on
        # the first word -- the words being completed may be 'help' or
        # 'bootstrap' themselves); it then offers the command words only.
        if [ "$first" = "complete" ]; then
          ELEBAKE_BASE="$ELEBAKE_ROOT"
          ELEBAKE_ENV_DIR="$ELEBAKE_BASE/.env"
        fi

        # No .env layer yet: the environment is the one this process was
        # started in -- the shipped baseline (template/environment), with
        # what a parent handed down after it (its values win: the children
        # of bootstrap's init land here and see the same pins a
        # bootstrapped database installs).
        eval "export $ELEBAKE_CACHE_ENV_ARGS"

        local exit_code
        process_arguments "$@"
        exit_code=$?
        # Use check_batch_success to handle batch completion codes
        context_call_batch
        if check_batch_success "$exit_code" "$CONTEXT_IS_BATCH"; then
          return 0
        else
          return 1
        fi
      fi
    done
  done
  fi

  # Ensure ELEBAKE_BASE is a usable database (required for all other
  # commands). Fail early and say what is wrong: the active-DB symlink can
  # point nowhere (a database was removed or a bootstrap failed half way),
  # the directory can be missing, or it can exist without its .env layer.
  if [ -L "$ELEBAKE_BASE" ] && [ ! -e "$ELEBAKE_BASE" ]; then
    error "active database symlink $ELEBAKE_BASE -> $(readlink "$ELEBAKE_BASE") points nowhere (bootstrap <name> <profile>, or ln -sfn <name> $ELEBAKE_ROOT/db)"
  fi
  if [ ! -d "$ELEBAKE_BASE" ]; then
    error "no database at $ELEBAKE_BASE (bootstrap <name> <profile>)"
  fi
  if [ ! -d "$ELEBAKE_BASE/.env" ]; then
    error "database $ELEBAKE_BASE has no .env layer -- an incomplete bootstrap (bootstrap <name> <profile> again)"
  fi

  #---------------------------------------------------------------------------
  # Part 3: Normal command execution via process_arguments()
  #---------------------------------------------------------------------------
  #
  # Delegate to process_arguments() which handles:
  # 1. Command-line arg resolution via to_function_call()
  # 2. Interpreter lookup via lookup_interpreter() (intrinsic classification)
  # 3. Execution via dispatch | run_env -- $interpreter
  # 4. Optional tracing (if ELEBAKE_TRACE_FILE is set)
  #
  # This ensures consistent execution logic for both:
  # - Top-level commands (via main)
  # - Batch commands (via _batch2)
  #
  # Tracing flows continuously through nested calls, including batch execution.
  #
  # complete emits words for the shell, never commands: its cat pin holds on
  # a database that predates template/environment/ELEBAKE_INTERPRETER_complete
  # (no environment init yet) and when the terminal interpreter is sh.
  if [ "$first" = "complete" ] && ! { variable_is_set ELEBAKE_INTERPRETER_complete && [ -n "$ELEBAKE_INTERPRETER_complete" ]; }; then
    ELEBAKE_INTERPRETER_complete=cat; export ELEBAKE_INTERPRETER_complete
  fi
  local exit_code
  process_arguments "$@"
  exit_code=$?

  # Convert batch completion codes to simple success/failure for user
  # Use check_batch_success() to recursively determine if execution succeeded
  context_call_batch
  if check_batch_success "$exit_code" "$CONTEXT_IS_BATCH"; then
    return 0
  else
    return 1
  fi
}

# --- dump/restore helpers shared by the key backends (pem/openpgp/pkcs11) ---

# rebase_db_path <value> — generation-time: emit <value> as a dump argument.
# A value pointing INSIDE this database is re-based onto the literal
# "$ELEBAKE_BASE" (expanded at replay time in the TARGET database — without
# this, a restored record would keep pointing into the source); anything
# else is emitted single-quoted as-is.
rebase_db_path() {
  local v="$1" rv rb
  rv=$(readlink -f "$v" 2>/dev/null) || rv="$v"
  rb=$(readlink -f "$ELEBAKE_BASE" 2>/dev/null) || rb="$ELEBAKE_BASE"
  case "$rv" in
    "$rb"/*) printf '"%s"\n' "\$ELEBAKE_BASE/${rv#"$rb"/}" ;;
    *)       printf "'%s'\n" "$v" ;;
  esac
}

# backend_dump_extra_lines <backend> <name> <schema-file...> — generation-time:
# one '<backend> import' line per file in the key record that the 'add'
# replay does NOT reproduce (the schema files travel as add arguments; a
# record may hold more — the dump describes ALL of it).
backend_dump_extra_lines() {
  local backend="$1" name="$2" base="$ELEBAKE_BASE" f b
  shift 2
  for f in "$base/$backend/$name"/*; do
    { [ -f "$f" ] || [ -L "$f" ]; } || continue
    b=$(basename "$f")
    case " $* " in *" $b "*) continue ;; esac
    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" $backend import '$name' '$f'"
  done
  return 0
}

# line_pos_ok <pos> <count> — generation-time: is <pos> a valid 1-based
# insert position for a list of <count> lines (append = count+1)?
line_pos_ok() {
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  [ "$1" -ge 1 ] && [ "$1" -le "$(($2 + 1))" ]
}

# line_insert_emit <file> <pos> <line> — emit the shell that inserts <line>
# at 1-based <pos> of <file> (position validated at generation time)
line_insert_emit() {
  printf '%s\n' "{ test $(($2 - 1)) -gt 0 && head -n $(($2 - 1)) '$1'; printf '%s\\n' '$3'; tail -n +$2 '$1'; } > '$1.new' && mv -f '$1.new' '$1'"
}


# sq <text> — <text> as ONE single-quoted shell word (a quote inside becomes
# '\''), for values that travel inside an emitted line: labels, descriptions,
# error reasons that may contain quotes or parentheses
sq() {
  local Q
  q "$1"
  printf '%s' "$Q"
}

# emit_note <text> — emit a runtime stderr note from a terminal: visible
# under an executing interpreter (sh) AND under cat. A bare "# ..." line in
# an ACT terminal's emission would be a no-op comment under sh — swallowed.
# Display-pinned terminals (cat/cut) emit text and keep writing plain
# "# ..." lines; file content inside emitted heredocs is data, not a note.
emit_note() {
  local t
  t=$(sq "$*"); t=${t#\'}; t=${t%\'}
  printf '%s\n' "printf '%s\\n' '# $t' >&2"
}
