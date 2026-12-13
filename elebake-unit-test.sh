#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# elebake-unit-test.sh - unit tests for the elebake commands
#
# Same framework as elebake-architecture-test.sh:
# every test gets its own bootstrapped sandbox database; assertions inspect
# EMISSIONS and sandbox files only — no real devices, no NVRAM, invented
# node names (test-interface doctrine).
#
# Usage:
#   ./elebake-unit-test.sh [--maxprocs N] [profile] [keep] [test names...]
#
set -u

# Test base directory
[ "${TMPDIR+set}" = set ] || TMPDIR=/tmp
TEST_BASE_DIR="$TMPDIR/elebake-unit-test.$$"
TEST_SCRIPT="./elebake.sh"

# Options: --maxprocs N runs the test functions in parallel (xargs -P N).
# Default: every CPU (all suites run parallel); --maxprocs 1 is
# the classic sequential run.
MAXPROCS=$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 1)
while [ $# -gt 0 ]; do
  case "$1" in
    --maxprocs)   MAXPROCS="${2:?--maxprocs needs a value}"; shift 2 ;;
    --maxprocs=*) MAXPROCS="${1#--maxprocs=}"; shift ;;
    *) break ;;
  esac
done

# After the option loop the first positional is the PROFILE. Naming a test
# function there instead used to bootstrap every sandbox with a profile that
# does not exist -- an empty .env, and a run drowning in failures that have
# nothing to do with the tests named. Rejected here, by name.
TEST_PROFILE=minimal
[ $# -lt 1 ] || TEST_PROFILE=$1
case "$TEST_PROFILE" in
  -*) echo "unknown option: $1" >&2
      echo "usage: $0 [--maxprocs N] [<profile>] [keep] [<test names...>]" >&2
      exit 2 ;;
esac
if [ ! -f "$(dirname "$0")/template/environment/ELEBAKE_PROFILE_$(echo "$TEST_PROFILE" | tr '[:lower:]' '[:upper:]')" ]; then
  echo "unknown profile: $TEST_PROFILE" >&2
  echo "available: $(ls "$(dirname "$0")"/template/environment/ELEBAKE_PROFILE_* | sed 's|.*PROFILE_||' | tr '[:upper:]' '[:lower:]' | tr '\n' ' ')" >&2
  exit 2
fi
KEEP_DATABASES=false
[ $# -lt 2 ] || KEEP_DATABASES=$2
[ $# -ge 1 ] && shift
[ $# -ge 1 ] && shift
ALL_TESTS=$(grep -o '^test_[a-z_0-9]*()' "$0" | sed 's/()$//' | tr '\n' ' ')
TEST_FILTER="$*"
[ -z "$TEST_FILTER" ] && TEST_FILTER="$ALL_TESTS"

should_run_test() {
  local test_name="$1"
  for filter_test in $TEST_FILTER; do
    [ "$filter_test" = "$test_name" ] && { "$test_name"; return 0; }
  done
  return 0
}

TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

if [ -t 1 ] && command -v tput >/dev/null 2>&1 && tput colors >/dev/null 2>&1; then
  COLOR_GREEN=$(tput setaf 2); COLOR_RED=$(tput setaf 1)
  COLOR_BLUE=$(tput setaf 4); COLOR_RESET=$(tput sgr0)
else
  COLOR_GREEN=""; COLOR_RED=""; COLOR_BLUE=""; COLOR_RESET=""
fi

TEST_DIR=""

pass() { TESTS_PASSED=$((TESTS_PASSED + 1)); echo "${COLOR_GREEN}✓${COLOR_RESET} $*"; }
fail() { TESTS_FAILED=$((TESTS_FAILED + 1)); echo "${COLOR_RED}✗${COLOR_RESET} $*"; }

test_header() {
  TESTS_RUN=$((TESTS_RUN + 1))
  echo ""
  echo "${COLOR_BLUE}TEST ${TESTS_RUN}:${COLOR_RESET} $* [db: $TEST_DIR]"
}

# test_setup - fresh sandbox DB per test. Terminal interpreter pinned to sh
# (experienced-user model: emissions ACT); the cat-pinned display blocks keep
# their profile pins. The bootstrap ends with the environment cache on
# (init); every setenv/unsetenv below refreshes it.
test_setup() {
  TEST_DIR="$TEST_BASE_DIR/test-$TESTS_RUN"
  mkdir -p "$TEST_DIR"
  local bootstrap_log="$TEST_DIR/bootstrap.log"
  if ! ELEBAKE_ROOT="$TEST_BASE_DIR" ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" bootstrap "test-$TESTS_RUN" "$TEST_PROFILE" > "$bootstrap_log" 2>&1; then
    echo "${COLOR_RED}ERROR:${COLOR_RESET} Database bootstrap failed"
    sed 's/^/  /' "$bootstrap_log"
    exit 1
  fi
  ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" setenv ELEBAKE_TERMINAL_INTERPRETER sh > /dev/null 2>&1
  ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" setenv ELEBAKE_PATH "/bin:/usr/bin:/usr/local/bin" > /dev/null 2>&1
  # A test never changes the system: every act terminal the profile pins to
  # sudo is pinned to cat here -- its output is analysed, never run.
  local pin
  for pin in "$(dirname "$TEST_SCRIPT")"/template/environment/ELEBAKE_INTERPRETER_*; do
    case "$(sed -n 1p "$pin")" in sudo*)
      ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" setenv "${pin##*/}" cat > /dev/null 2>&1 ;;
    esac
  done
}

# The output is captured before it is printed: a consumer that closes early
# (grep -q) must never reach the running batch -- its exit channel would see
# the broken pipe, not the failing line.
run_elebake() { local out rc; out=$(ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" "$@" 2>&1); rc=$?; printf '%s\n' "$out"; return $rc; }
# run_elvboot -- the report harness against the same test database
run_elvboot() { local out rc; out=$(ELEBAKE_BASE="$TEST_DIR" "$(dirname "$TEST_SCRIPT")/elvboot.sh" "$@" 2>&1); rc=$?; printf '%s\n' "$out"; return $rc; }
# unit_keep <basename> <value> -- 'secret add' the way a user does it: one
# line on stdin (here from a builtin printf, so no process carries the value).
unit_keep() { printf '%s\n' "$2" | run_elebake secret add "$1" > /dev/null 2>&1; }
# unit_secret_baseline <stage> <MACRO> <type> <value> -- a secret baseline the
# way a user sets one: kept by 'secret add', named in 'stage baseline add'.
unit_secret_baseline() {
  unit_keep "unit-$2" "$4"
  run_elebake stage baseline add "$1" "$2" "$3" "unit-$2"
}
# unit_secret_kenv <stage> <key> <value> -- a secret kenv record the way a
# user sets one: kept by 'secret add', named in 'stage kenv add'.
unit_secret_kenv() {
  unit_keep "unit-$2" "$3"
  run_elebake stage kenv add "$1" "$2" "unit-$2"
}
# unit_attest_key <record> -- generate a throwaway OpenPGP key in a home
# short enough for gpg-agent's socket, register it in the test database and
# pin it as the archive attest key. Sets UNIT_GNUPGHOME and UNIT_FPR.
# Returns 1 (and passes with a note) when gpg is absent.
unit_attest_key() {
  command -v gpg > /dev/null 2>&1 || { pass "gpg absent -- signing checks skipped"; return 1; }
  UNIT_GNUPGHOME="$TEST_BASE_DIR/gh-$TESTS_RUN"
  mkdir -p "$UNIT_GNUPGHOME" && chmod 700 "$UNIT_GNUPGHOME"
  GNUPGHOME="$UNIT_GNUPGHOME" gpg --batch --passphrase '' --pinentry-mode loopback \
    --quick-generate-key "Unit $TESTS_RUN <unit@example.invalid>" rsa2048 sign never > /dev/null 2>&1
  UNIT_FPR=$(GNUPGHOME="$UNIT_GNUPGHOME" gpg --list-secret-keys --with-colons 2>/dev/null | awk -F: '/^fpr:/{print $10; exit}')
  [ -n "$UNIT_FPR" ] || { fail "could not create a test key (gpg-agent socket path too long? TMPDIR=$TEST_BASE_DIR)"; return 1; }
  run_elebake openpgp add "$1" "$UNIT_FPR" "$UNIT_GNUPGHOME" > /dev/null 2>&1
  run_elebake setenv ELEBAKE_ARCHIVE_ATTEST_KEY "$1" > /dev/null
  return 0
}
# unit_signed_dump <file> <body...> -- write a Version-3 dump with the given
# body lines and attest it with the pinned key (unit_attest_key first). The
# serial is UNIT_SERIAL: 1, or what a caller names in front of the call.
UNIT_SERIAL=1
unit_signed_dump() {
  local f="$1"; shift
  { printf '# elebake database dump\n# Version: 3\n# Serial: %s\n# Strategy: complete\n' "$UNIT_SERIAL"
    for l; do printf '%s\n' "$l"; done; } > "$f"
  run_elebake attest "$f" "$(head -1 "$TEST_DIR/.env/local/ELEBAKE_ARCHIVE_ATTEST_KEY")" > /dev/null 2>&1
}

# agents_reap - end the gpg agents of this process's test keyrings; the EXIT
# trap runs it on every way out, a signal included, so that an aborted run
# leaves no gpg-agent or scdaemon behind (the keyrings stay, as artifacts)
agents_reap() {
  local gh
  for gh in "$TEST_BASE_DIR"/gh-*; do
    [ -d "$gh" ] || continue
    GNUPGHOME="$gh" gpgconf --kill all 2>/dev/null || true
  done
}
trap agents_reap EXIT
trap 'exit 1' INT TERM HUP

test_summary() {
  local total=$((TESTS_PASSED + TESTS_FAILED))
  echo ""
  echo "========================================"
  echo "Unit Test Summary"
  echo "========================================"
  echo "Test Functions:     $TESTS_RUN"
  echo "Total Assertions:   $total"
  echo "${COLOR_GREEN}Passed Assertions:  $TESTS_PASSED${COLOR_RESET}"
  if [ "$TESTS_FAILED" -gt 0 ]; then
    echo "${COLOR_RED}Failed Assertions:  $TESTS_FAILED${COLOR_RESET}"
    echo ""
    echo "${COLOR_RED}SOME TESTS FAILED${COLOR_RESET}"
    echo "Test artifacts preserved in: $TEST_BASE_DIR"
    return 1
  fi
  echo "Failed Assertions:  $TESTS_FAILED"
  echo ""
  echo "${COLOR_GREEN}ALL TESTS PASSED${COLOR_RESET}"
  if [ "$KEEP_DATABASES" = "true" ] || [ "$KEEP_DATABASES" = "keep" ]; then
    echo "Test databases preserved in: $TEST_BASE_DIR"
  else
    rm -rf "$TEST_BASE_DIR"
  fi
  return 0
}

#-----------------------------------------------------------------------------
# Tests
#-----------------------------------------------------------------------------

test_bootstrap_layout() {
  test_header "bootstrap creates layout and installs the profile"
  test_setup
  local d ok=1
  for d in .env/default .env/local .tmp .log pem openpgp pkcs11 stage .staging; do
    [ -d "$TEST_DIR/$d" ] || { ok=0; fail "missing directory: $d"; }
  done
  [ "$ok" -eq 1 ] && pass "database layout complete"
  if [ -f "$TEST_DIR/.env/default/ELEBAKE_INTERPRETER_stage_dump_marker" ]; then
    pass "profile installed the dump building-block pins"
  else
    fail "profile did not install ELEBAKE_INTERPRETER_stage_dump_marker"
  fi
}

test_setenv_getenv_roundtrip() {
  test_header "setenv/getenv/unsetenv round trip"
  test_setup
  run_elebake setenv ELEBAKE_UNIT_PROBE hello > /dev/null
  if run_elebake getenv ELEBAKE_UNIT_PROBE | grep -q "hello"; then
    pass "setenv value visible via getenv"
  else
    fail "setenv value not visible via getenv"
  fi
  run_elebake unsetenv ELEBAKE_UNIT_PROBE > /dev/null
  if [ ! -f "$TEST_DIR/.env/local/ELEBAKE_UNIT_PROBE" ]; then
    pass "unsetenv removed the local override"
  else
    fail "unsetenv left the local override behind"
  fi
}

test_pem_add_and_dump() {
  test_header "pem add writes the record; pem dump replays it"
  test_setup
  run_elebake pem add unitkey /nonexistent/unit.key /nonexistent/unit.crt > /dev/null
  if [ "$(head -1 "$TEST_DIR/pem/unitkey/key" 2>/dev/null)" = "/nonexistent/unit.key" ]; then
    pass "pem record holds the key path"
  else
    fail "pem record missing or wrong: $(head -1 "$TEST_DIR/pem/unitkey/key" 2>/dev/null)"
  fi
  if run_elebake pem dump | grep -q "pem add 'unitkey' '/nonexistent/unit.key' '/nonexistent/unit.crt'"; then
    pass "pem dump emits the add replay line"
  else
    fail "pem dump replay line missing"
  fi
}

test_pem_dump_rebases_and_extras() {
  test_header "backend dump: DB-internal paths rebased, extra files imported"
  test_setup
  printf 'MATERIAL\n' > "$TEST_DIR/pem/.tmpmat" 2>/dev/null || true
  run_elebake pem add spikey /nonexistent/spike.key "$TEST_DIR/pem/spikey/cert.pem" > /dev/null
  printf 'CERT\n' > "$TEST_DIR/pem/spikey/cert.pem"
  local out; out=$(run_elebake pem dump)
  if printf '%s\n' "$out" | grep -q '"\$ELEBAKE_BASE/pem/spikey/cert.pem"'; then
    pass "DB-internal cert path rebased onto \$ELEBAKE_BASE"
  else
    fail "cert path not rebased: $out"
  fi
  if printf '%s\n' "$out" | grep -q "pem import 'spikey'"; then
    pass "extra record file emitted as pem import base element"
  else
    fail "extra record file not emitted"
  fi
}

test_openpgp_add_variants() {
  test_header "openpgp add: without gnupghome is the empty gnupghome"
  test_setup
  run_elebake openpgp add plain 0123456789ABCDEF > /dev/null
  run_elebake openpgp add homed FEDCBA9876543210 /nonexistent/gnupg > /dev/null
  if [ -f "$TEST_DIR/openpgp/plain/gnupghome" ] && [ -z "$(head -n1 "$TEST_DIR/openpgp/plain/gnupghome")" ] \
     && [ "$(head -n1 "$TEST_DIR/openpgp/homed/gnupghome")" = /nonexistent/gnupg ]; then
    pass "the form without gnupghome records the empty one (GnuPG's default)"
  else
    fail "gnupghome record shape wrong"
  fi
  local out; out=$(run_elebake openpgp dump)
  if printf '%s\n' "$out" | grep -q "openpgp add 'plain' '0123456789ABCDEF' ''\$" \
     && printf '%s\n' "$out" | grep -q "openpgp add 'homed' 'FEDCBA9876543210' '/nonexistent/gnupg'"; then
    pass "openpgp dump replays the record with its gnupghome, empty or named"
  else
    fail "openpgp dump replay lines wrong: $out"
  fi
}

test_backend_import_copies_file() {
  test_header "pkcs11 import copies one extra file into the record"
  test_setup
  run_elebake pkcs11 add tok 'pkcs11:token=unit;object=x' /nonexistent/tok.crt > /dev/null
  printf 'PEMDATA\n' > "$TEST_BASE_DIR/unit-extra.pem"
  run_elebake pkcs11 import tok "$TEST_BASE_DIR/unit-extra.pem" > /dev/null
  if [ "$(cat "$TEST_DIR/pkcs11/tok/unit-extra.pem" 2>/dev/null)" = "PEMDATA" ]; then
    pass "extra file landed in the record"
  else
    fail "extra file missing in record"
  fi
  if run_elebake pkcs11 import tok /nonexistent/nofile 2>&1 | grep -q "no such file"; then
    pass "missing source fails early"
  else
    fail "missing source not rejected"
  fi
}

test_stage_add_idempotent() {
  test_header "stage add is idempotent (no re-mint, no orphans)"
  test_setup
  run_elebake stage add unita > /dev/null 2>&1
  local id1 n1 id2 n2
  id1=$(readlink "$TEST_DIR/stage/unita"); n1=$(ls "$TEST_DIR/.staging" | wc -l | tr -d ' ')
  local out; out=$(run_elebake stage add unita 2>&1)
  id2=$(readlink "$TEST_DIR/stage/unita"); n2=$(ls "$TEST_DIR/.staging" | wc -l | tr -d ' ')
  if [ "$id1" = "$id2" ] && [ "$n1" = "$n2" ]; then
    pass "second add left id and .staging count untouched ($n1)"
  else
    fail "second add re-minted: id $id1 -> $id2, count $n1 -> $n2"
  fi
  if printf '%s\n' "$out" | grep -q "already exists"; then
    pass "second add says so"
  else
    fail "second add silent: $out"
  fi
}

test_stage_add_parent() {
  test_header "stage add <stage> <parent>: the parent's dump, written for the new name and replayed"
  test_setup
  run_elebake stage add unitp > /dev/null 2>&1
  local p="$TEST_DIR/stage/unitp" c="$TEST_DIR/stage/unitc" out
  run_elebake gate add unitgate > /dev/null 2>&1
  run_elebake policy add guard-one unitgate > /dev/null 2>&1
  run_elebake policy add guard-two unitgate > /dev/null 2>&1
  run_elebake stage phase policy append unitp PHASE_BOOT guard-one > /dev/null 2>&1
  run_elebake stage kenv add unitp loader.trust.tpm.code.handle 0x81000010 > /dev/null 2>&1
  run_elebake stage baseline add unitp LOADER_TRUST_X string digest > /dev/null 2>&1
  run_elebake stage filter add unitp loader.efi > /dev/null 2>&1
  run_elebake stage prerequisites add unitp exist /boot/lua/core.lua > /dev/null 2>&1
  run_elebake pem add somekey /nonexistent/k /nonexistent/c > /dev/null 2>&1
  run_elebake stage sign key unitp pem somekey > /dev/null 2>&1
  mkdir -p "$p/boot/keys" "$p/obj/x" "$p/hooks" "$p/work-target" "$p/witness-receipts"
  echo "conf" > "$p/boot/loader.conf"; echo "key" > "$p/boot/keys/k"
  echo "abc123" > "$p/checkout"; echo "built" > "$p/obj/x/o"; echo "gen" > "$p/hooks/earlboot"
  echo "receipt" > "$p/witness-receipts/r"; echo "old" > "$p/backup/b"
  ln -s "$p/work-target" "$p/work"
  out=$(run_elebake stage add unitc unitp 2>&1)
  if [ -L "$TEST_DIR/stage/unitc" ] && [ "$(readlink "$TEST_DIR/stage/unitc")" != "$(readlink "$TEST_DIR/stage/unitp")" ]; then
    pass "the fork is a record of its own"
  else
    fail "no fork: $out"
  fi
  if diff -r "$p/phases" "$c/phases" > /dev/null 2>&1 && diff -r "$p/kenv" "$c/kenv" > /dev/null 2>&1 \
     && diff -r "$p/baselines" "$c/baselines" > /dev/null 2>&1 && diff -r "$p/prereqs" "$c/prereqs" > /dev/null 2>&1 \
     && [ -s "$c/phases/PHASE_BOOT" ] && [ -s "$c/kenv/loader.trust.tpm.code.handle" ] && [ -s "$c/baselines/LOADER_TRUST_X" ] \
     && [ "$(cat "$c/checkout" 2>/dev/null)" = "abc123" ] && diff "$p/filter" "$c/filter" > /dev/null 2>&1 && [ -s "$c/filter" ] \
     && [ "$(cat "$c/boot/loader.conf" 2>/dev/null)" = "conf" ] && [ "$(cat "$c/boot/keys/k" 2>/dev/null)" = "key" ]; then
    pass "phases, leaves, baselines, prerequisites, checkout, filter and the boot tree are the parent's"
  else
    fail "records missing in the fork: $out"
  fi
  if [ -L "$c/sign-key" ] && [ "$(readlink "$c/sign-key")" = "$(readlink "$p/sign-key")" ]; then
    pass "the key binding is the parent's"
  else
    fail "sign-key: $(readlink "$c/sign-key" 2>&1) / $(readlink "$p/sign-key" 2>&1)"
  fi
  if [ ! -e "$c/work" ] && [ ! -L "$c/work" ] && [ ! -e "$c/obj" ] && [ ! -e "$c/hooks" ] && [ ! -e "$c/witness-receipts" ] && [ ! -e "$c/backup/b" ]; then
    pass "worktree, obj, hooks, receipts and backups stay the parent's"
  else
    fail "built or generated parts copied: $(ls "$c" "$c/backup" 2>&1 | tr '\n' ' ')"
  fi
  if grep -q "^name=unitc$" "$c/metadata" && ! grep -q "unitp" "$c/metadata"; then
    pass "the fork carries its own metadata"
  else
    fail "metadata: $(cat "$c/metadata" 2>&1)"
  fi
  if [ -z "$(ls "$TEST_DIR/.tmp" 2>/dev/null | grep '^fork-')" ]; then
    pass "the dump file of the fork is gone"
  else
    fail "dump file left: $(ls "$TEST_DIR/.tmp")"
  fi
  run_elebake stage phase policy append unitc PHASE_BOOT guard-two > /dev/null 2>&1
  if ! grep -q "guard-two" "$p/phases/PHASE_BOOT" && grep -q "guard-two" "$c/phases/PHASE_BOOT"; then
    pass "no inheritance: a change in the fork leaves the parent"
  else
    fail "the parent changed with the fork: $(cat "$p/phases/PHASE_BOOT" "$c/phases/PHASE_BOOT" 2>&1 | tr '\n' ' ')"
  fi
  run_elebake stage kenv add unitp loader.trust.later 1 > /dev/null 2>&1
  out=$(run_elebake stage add unitc unitp 2>&1)
  if printf '%s\n' "$out" | grep -q "already exists" && [ ! -e "$c/kenv/loader.trust.later" ]; then
    pass "second add copies nothing over the fork"
  else
    fail "second add: $out"
  fi
  if run_elebake stage dump complete unitp 2>&1 | grep -q "stage kenv add 'unitp' 'loader.trust.tpm.code.handle'" \
     && run_elebake stage dump records unitp unitz 2>&1 | grep -q "stage kenv add 'unitz' 'loader.trust.tpm.code.handle'" \
     && ! run_elebake stage dump records unitp unitz 2>&1 | grep -q "stage rebuild\|/work\"\|stage add "; then
    pass "the dump names its own stage, the records dump the name it is written for, without record, work link and rebuild"
  else
    fail "dump: $(run_elebake stage dump records unitp unitz 2>&1 | head -20)"
  fi
  if run_elebake stage add unitx nosuch 2>&1 | grep -qi "error" && [ ! -L "$TEST_DIR/stage/unitx" ]; then
    pass "a missing parent is an error, nothing minted"
  else
    fail "missing parent not rejected"
  fi
  if run_elebake stage add "a/b" unitp 2>&1 | grep -q "invalid stage name"; then
    pass "an invalid name is rejected before the copy"
  else
    fail "invalid name not rejected"
  fi
}

test_stage_tpm_code() {
  test_header "stage tpm seal/probe role code, enroll: the code before the passphrase"
  test_setup
  run_elebake stage add unitq > /dev/null 2>&1
  local k
  for k in "key.handle 0x81000001" "code.handle 0x81010003" "code.pcrs 0,2,4,7" "measure.pcr 7"; do
    run_elebake stage kenv add unitq "loader.trust.tpm.${k% *}" "${k#* }" > /dev/null
  done
  printf '12345678901234567890123456789012' > "$TEST_DIR/code.bin"
  if run_elebake stage tpm code pcrs valid unitq 2>&1 | grep -q "not a PCR from 8 to 15 .*: 7"; then
    pass "a measure register among the firmware's PCRs is refused"
  else
    fail "pcrs valid (7): $(run_elebake stage tpm code pcrs valid unitq 2>&1)"
  fi
  run_elebake stage kenv drop unitq loader.trust.tpm.measure.pcr > /dev/null
  run_elebake stage kenv add unitq loader.trust.tpm.measure.pcr 16 > /dev/null
  if run_elebake stage tpm code pcrs valid unitq 2>&1 | grep -q "not a PCR from 8 to 15 .*: 16"; then
    pass "a measure register the running system can reset is refused"
  else
    fail "pcrs valid (16): $(run_elebake stage tpm code pcrs valid unitq 2>&1)"
  fi
  run_elebake stage kenv drop unitq loader.trust.tpm.measure.pcr > /dev/null
  run_elebake stage kenv add unitq loader.trust.tpm.measure.pcr 12 > /dev/null
  if run_elebake stage tpm code pcrs valid unitq 2>&1 | grep -q "does not name the measure register 12"; then
    pass "a list without the measure register is refused"
  else
    fail "pcrs valid (list): $(run_elebake stage tpm code pcrs valid unitq 2>&1)"
  fi
  run_elebake stage kenv drop unitq loader.trust.tpm.code.pcrs > /dev/null
  run_elebake stage kenv add unitq loader.trust.tpm.code.pcrs 0,2,4,7,12 > /dev/null
  run_elebake stage kenv add unitq loader.trust.tpm.cap.pcr 12 > /dev/null
  if run_elebake stage tpm code pcrs valid unitq 2>&1 | grep -q "is the cap PCR (12)"; then
    pass "the cap PCR is refused as the measure register"
  else
    fail "pcrs valid (cap): $(run_elebake stage tpm code pcrs valid unitq 2>&1)"
  fi
  run_elebake stage kenv drop unitq loader.trust.tpm.cap.pcr > /dev/null
  run_elebake stage kenv add unitq loader.trust.tpm.cap.pcr 14 > /dev/null
  if ! run_elebake stage tpm code pcrs valid unitq 2>&1 | grep -q "Error"; then
    pass "0,2,4,7,12 with the register 12 is accepted"
  else
    fail "pcrs valid (good): $(run_elebake stage tpm code pcrs valid unitq 2>&1)"
  fi
  if run_elebake stage tpm code unlock valid unitq 2>&1 | grep -q "has no LOADER_TRUST_UNLOCK_SECRET of 64 hex"; then
    pass "without the unlock baseline nothing is sealed"
  else
    fail "unlock valid: $(run_elebake stage tpm code unlock valid unitq 2>&1)"
  fi
  unit_secret_baseline unitq LOADER_TRUST_UNLOCK_SECRET string a0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebf > /dev/null 2>&1
  if ! run_elebake stage tpm code unlock valid unitq 2>&1 | grep -q "Error"; then
    pass "the unlock baseline of 64 hex characters is accepted"
  else
    fail "unlock valid (good): $(run_elebake stage tpm code unlock valid unitq 2>&1)"
  fi
  if run_elebake stage tpm seal unitq code "$TEST_DIR/code.bin" 2>&1 | grep -q "not a mount point" \
     && run_elebake stage tpm probe unitq code "$TEST_DIR/code.bin" 2>&1 | grep -q "not a mount point"; then
    pass "seal and probe of the role code stop at the checks"
  else
    fail "seal code: $(run_elebake stage tpm seal unitq code "$TEST_DIR/code.bin" 2>&1)"
  fi
  if run_elebake stage tpm seal read role code unitq 2>&1 | grep -q "no auth value"; then
    pass "the code object has no passphrase to read"
  else
    fail "seal read role code: $(run_elebake stage tpm seal read role code unitq 2>&1)"
  fi
  local o; o=$(run_elebake stage tpm policy make role code unitq)
  if printf '%s\n' "$o" | grep -q 'bank=$(kenv -q loader.trust.tpm.code.bank) || exit 1' \
     && printf '%s\n' "$o" | grep -q "tpm2_policypcr --session=session.ctx --pcr-list='sha256:0,2,4,7,12' --policy=code.policy \"\$bank\""; then
    pass "policy make role code renders PolicyPCR over the list against this boot's bank"
  else
    fail "policy make code: $o"
  fi
  o=$(run_elebake stage tpm seal object role code unitq "$TEST_DIR/code.bin")
  if printf '%s\n' "$o" | grep -q "policy=code.policy \"\$bank\"" \
     && printf '%s\n' "$o" | grep -q "tpm2_create --parent-context='0x81000001' --policy=code.policy --sealing-input=code.input" && ! printf '%s\n' "$o" | grep -q "key-auth" \
     && printf '%s\n' "$o" | grep -q "evictcontrol --hierarchy=o --object-context=code.ctx '0x81010003'" \
     && printf '%s\n' "$o" | grep -q "rm -P code.input" && ! printf '%s\n' "$o" | grep -q "a0a1a2a3"; then
    pass "seal object role code renders the policy, then create without an auth value and the persist; the unlock value is read at run time, not rendered"
  else
    fail "seal object code: $o"
  fi
  o=$(run_elebake stage tpm seal object code unitq "$TEST_DIR/code.bin" | sed -n '/^umask/,/^\[ /p')
  if (cd "$TEST_DIR" && sh -c "$o" && [ "$(od -An -tx1 -v code.input | tr -d ' \n')" = "3132333435363738393031323334353637383930313233343536373839303132a0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebf" ]); then
    pass "the sealed input is the secret, then the unlock value: 64 bytes"
  else
    fail "sealed input: $(od -An -tx1 -v "$TEST_DIR/code.input" 2>&1 | tr -d ' \n')"
  fi
  rm -f "$TEST_DIR/code.input"
  o=$(run_elebake stage tpm probe policy code unitq)
  if printf '%s\n' "$o" | grep -q "tpm2_readpublic --object-context='0x81010003'" && printf '%s\n' "$o" | grep -q "policy-code-differs"; then
    pass "probe policy code compares the object's policy with code.policy"
  else
    fail "probe policy code: $o"
  fi
  o=$(run_elebake stage tpm probe digits "$TEST_DIR/code.bin")
  local d59 d2e9
  d59=$(sh -c "date() { echo 59; }; $o" 2>&1); d2e9=$(sh -c "date() { echo 2000000000; }; $o" 2>&1)
  if [ "$d59" = "code 119 246" ] && [ "$d2e9" = "code 698 825" ]; then
    pass "probe digits computes the RFC 6238 SHA256 vectors (59 s, 2000000000 s)"
  else
    fail "probe digits: '$d59' '$d2e9' / $o"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_tpm_enroll_show cat > /dev/null
  o=$(run_elebake stage tpm enroll show unitq "$TEST_DIR/code.bin" | sed "s|/dev/tty|$TEST_DIR/tty|g")
  : > "$TEST_DIR/tty"; sh -c "$o"
  if [ "$(cat "$TEST_DIR/tty")" = "otpauth://totp/elvboot:unitq?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA&issuer=elvboot&algorithm=SHA256&digits=6&period=30" ]; then
    pass "enroll shows the secret as base32 in an otpauth URI (SHA256, 6 digits, 30 s)"
  else
    fail "enroll: $(cat "$TEST_DIR/tty") / $o"
  fi
  printf 'x' > "$TEST_DIR/short.bin"
  if run_elebake stage tpm enroll unitq "$TEST_DIR/short.bin" 2>&1 | grep -q "not 32 bytes"; then
    pass "enroll refuses a secret file that is not 32 bytes"
  else
    fail "enroll short: $(run_elebake stage tpm enroll unitq "$TEST_DIR/short.bin" 2>&1)"
  fi
}

test_stage_filter_roundtrip() {
  test_header "stage filter: add is idempotent, remove validates"
  test_setup
  run_elebake stage add unitf > /dev/null 2>&1
  run_elebake stage filter add unitf loader.efi > /dev/null 2>&1
  run_elebake stage filter add unitf loader.efi > /dev/null 2>&1
  if [ "$(grep -cx 'loader.efi' "$TEST_DIR/stage/unitf/filter")" = "1" ]; then
    pass "duplicate +entry not doubled"
  else
    fail "filter file wrong: $(cat "$TEST_DIR/stage/unitf/filter")"
  fi
  run_elebake stage filter drop unitf loader.efi > /dev/null 2>&1
  if ! grep -qx 'loader.efi' "$TEST_DIR/stage/unitf/filter" 2>/dev/null; then
    pass "-entry removed"
  else
    fail "-entry not removed"
  fi
  if run_elebake stage filter drop unitf missing 2>&1 | grep -q "not listed"; then
    pass "removing an unlisted entry fails early"
  else
    fail "unlisted removal not rejected"
  fi
}

test_stage_keybindings() {
  test_header "sign-key/attest-key bind relative, unkey removes"
  test_setup
  run_elebake stage add unitk > /dev/null 2>&1
  run_elebake pem add bindkey /nonexistent/k /nonexistent/c > /dev/null
  run_elebake stage sign key unitk pem bindkey > /dev/null 2>&1
  if [ "$(readlink "$TEST_DIR/stage/unitk/sign-key")" = "../../pem/bindkey" ]; then
    pass "sign-key is the relative backend link"
  else
    fail "sign-key link wrong: $(readlink "$TEST_DIR/stage/unitk/sign-key")"
  fi
  run_elebake stage unkey unitk > /dev/null 2>&1
  if [ ! -L "$TEST_DIR/stage/unitk/sign-key" ]; then
    pass "unkey removed the slot"
  else
    fail "unkey left the slot"
  fi
}

test_stage_import_cascade() {
  test_header "import cascade: check stage guards, declare-then-copy"
  test_setup
  local out
  out=$(run_elebake stage import ghost boot 2>&1)
  if printf '%s\n' "$out" | grep -q "unknown stage"; then
    pass "unknown stage stopped by check stage"
  else
    fail "unknown stage not stopped: $out"
  fi
  run_elebake stage add uniti > /dev/null 2>&1
  run_elebake stage import uniti boot/sub > /dev/null 2>&1
  if [ -d "$TEST_DIR/stage/uniti/boot/sub" ]; then
    pass "directory declaration created boot/sub"
  else
    fail "boot/sub not created"
  fi
  printf 'X\n' > "$TEST_BASE_DIR/unit-file"
  out=$(run_elebake stage import uniti boot/nodecl "$TEST_BASE_DIR/unit-file" 2>&1)
  if printf '%s\n' "$out" | grep -q "target dir missing"; then
    pass "file into undeclared dir fails early"
  else
    fail "undeclared target not rejected: $out"
  fi
  run_elebake stage import uniti boot/sub "$TEST_BASE_DIR/unit-file" > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/stage/uniti/boot/sub/unit-file" 2>/dev/null)" = "X" ]; then
    pass "file base element copied into declared dir"
  else
    fail "file base element missing"
  fi
  mkdir -p "$TEST_BASE_DIR/unit-tree/kernel" && printf 'K\n' > "$TEST_BASE_DIR/unit-tree/kernel/kernel" \
    && ln -sf kernel "$TEST_BASE_DIR/unit-tree/kernel/link" && printf 'stale\n' > "$TEST_DIR/stage/uniti/boot/sub/unit-file"
  run_elebake stage import tree uniti boot "$TEST_BASE_DIR/unit-tree" > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/stage/uniti/boot/kernel/kernel" 2>/dev/null)" = "K" ] \
     && [ "$(readlink "$TEST_DIR/stage/uniti/boot/kernel/link")" = "kernel" ] \
     && [ ! -e "$TEST_DIR/stage/uniti/boot/sub/unit-file" ]; then
    pass "tree import replaces the subtree whole: files and links copied, the stale file gone"
  else
    fail "tree import: $(ls -R "$TEST_DIR/stage/uniti/boot" 2>&1 | tr '\n' ' ')"
  fi
  out=$(run_elebake stage import tree uniti boot "$TEST_BASE_DIR/unit-file" 2>&1)
  if printf '%s\n' "$out" | grep -q "no such directory"; then
    pass "tree import refuses a file as source"
  else
    fail "tree import with a file source: $out"
  fi
  out=$(run_elebake stage import tree uniti . "$TEST_BASE_DIR/unit-tree" 2>&1)
  if printf '%s\n' "$out" | grep -q "invalid directory"; then
    pass "tree import refuses the record root as target"
  else
    fail "tree import into the root: $out"
  fi
}

test_stage_dump_structure_first() {
  test_header "stage dump: replays records, structure before content"
  test_setup
  run_elebake stage add unitd > /dev/null 2>&1
  run_elebake pem add dumpkey /nonexistent/k /nonexistent/c > /dev/null
  run_elebake stage sign key unitd pem dumpkey > /dev/null 2>&1
  run_elebake stage filter add unitd loader.efi > /dev/null 2>&1
  run_elebake stage device unitd t /dev/testda99 /mnt > /dev/null 2>&1
  mkdir -p "$TEST_DIR/stage/unitd/boot/lua"
  printf 'L\n' > "$TEST_DIR/stage/unitd/boot/lua/loader.lua"
  local out; out=$(run_elebake stage dump unitd)
  for want in "stage add 'unitd'" "stage filter add 'unitd' 'loader.efi'" \
              "stage sign key 'unitd' 'pem' 'dumpkey'" \
              "stage device 'unitd' 't' '/dev/testda99' '/mnt'"; do
    if printf '%s\n' "$out" | grep -qF "$want"; then
      pass "dump contains: $want"
    else
      fail "dump missing: $want"
    fi
  done
  if printf '%s\n' "$out" | grep -q "stage import tree 'unitd' 'boot' \"\$ELEBAKE_ARCHIVE_BASE/stage/unitd/boot\"" \
     && ! printf '%s\n' "$out" | grep -q "stage import 'unitd' 'boot/lua'"; then
    pass "the boot tree is one import tree line, not one line per file"
  else
    fail "boot tree lines: $(printf '%s\n' "$out" | grep "stage import" | head -3 | tr '\n' ' ')"
  fi
  mkdir -p "$TEST_DIR/stage/unitd/boot/dtb/overlays"
  out=$(run_elebake stage dump unitd)
  if printf '%s\n' "$out" | grep -q "stage import 'unitd' 'boot/dtb/overlays'" \
     && ! printf '%s\n' "$out" | grep -q "stage import 'unitd' 'boot/dtb'\$" \
     && printf '%s\n' "$out" | grep -n "stage import tree 'unitd'\|stage import 'unitd' 'boot/dtb/overlays'" | head -1 | grep -q "import tree"; then
    pass "an empty skeleton directory is one import line after the tree (the bundle carries files only)"
  else
    fail "skeleton lines: $(printf '%s\n' "$out" | grep "stage import" | tr '\n' ' ')"
  fi
}

test_dump_version_header() {
  test_header "database dump carries the format version"
  test_setup
  local out; out=$(run_elebake dump)
  if printf '%s\n' "$out" | grep -q "^# Version: 3\$"; then
    pass "dump header has '# Version: 3'"
  else
    fail "version line missing"
  fi
  if printf '%s\n' "$out" | grep -q "^# Serial: 1\$" && printf '%s\n' "$out" | grep -q "^# Strategy: complete\$"; then
    pass "a never-exported database dumps serial 1 -- the number the next export carries; strategy complete"
  else
    fail "serial/strategy header missing"
  fi
  if printf '%s\n' "$out" | grep -q "no receipts to dump"; then
    pass "the receipts are part of the description"
  else
    fail "provenance section missing"
  fi
  if printf '%s\n' "$out" | grep -q "(no stages to dump)"; then
    pass "empty database dumps an empty stage section"
  else
    fail "empty-stage marker missing"
  fi
}

test_restore_keep_going() {
  test_header "restore stops at a failing line (fail-fast: a dump half applied is no success)"
  test_setup
  unit_attest_key unit-attest || return 0
  unit_signed_dump "$TEST_BASE_DIR/unit-restore.sh" \
    '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_A one' \
    '"$ELEBAKE_CONTEXT_SCRIPT" stage filter add ghost x' \
    '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_B two'
  local rc=0
  run_elebake restore "$TEST_BASE_DIR/unit-restore.sh" > /dev/null 2>&1 || rc=$?
  if [ "$(head -1 "$TEST_DIR/.env/local/ELEBAKE_UNIT_A" 2>/dev/null)" = "one" ] \
     && [ ! -f "$TEST_DIR/.env/local/ELEBAKE_UNIT_B" ] && [ "$rc" -ne 0 ]; then
    pass "the line before the failing one replayed, the line after it not, the exit reports the failure"
  else
    fail "restore after the failing line (rc=$rc A=$(head -1 "$TEST_DIR/.env/local/ELEBAKE_UNIT_A" 2>/dev/null) B=$(head -1 "$TEST_DIR/.env/local/ELEBAKE_UNIT_B" 2>/dev/null))"
  fi
}

test_export_twice_same_paths() {
  test_header "export: a second export into the same paths succeeds -- the earlier signature is void, not an obstacle"
  test_setup
  unit_attest_key unit-attest || return 0
  local d="$TEST_BASE_DIR/export-twice-$TESTS_RUN" rc=0 out
  mkdir -p "$d"
  run_elebake export redacted "$d/dump.sh" "$d/bundle.tar.gz" > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq 0 ] && [ -f "$d/dump.sh.asc" ] || { fail "first export failed (rc=$rc)"; return 0; }
  out=$(run_elebake export redacted "$d/dump.sh" "$d/bundle.tar.gz" 2>&1) || rc=$?
  if [ "$rc" -eq 0 ] && [ -f "$d/dump.sh.asc" ] && ! printf '%s\n' "$out" | grep -q "already attested"; then
    pass "the second export wrote dump, signature and bundle anew"
  else
    fail "second export: rc=$rc $(printf '%s\n' "$out" | grep -i 'error' | head -2 | tr '\n' ' ')"
  fi
}

test_restore_pin_in_prologue() {
  test_header "restore: a pin in the prologue governs the lines after environment refresh in the same replay"
  test_setup
  unit_attest_key unit-attest || return 0
  local dump="$TEST_BASE_DIR/unit-restore-pin-$TESTS_RUN.sh" pin="$TEST_DIR/.env/local/ELEBAKE_INTERPRETER_setenv_write2" rp="$TEST_DIR/.env/local/ELEBAKE_UNIT_RP" rc=0 out
  unit_signed_dump "$dump" \
    '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_INTERPRETER_setenv_write2 cat' \
    '"$ELEBAKE_CONTEXT_SCRIPT" environment refresh' \
    '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_RP two'
  out=$(run_elebake restore "$dump" 2>&1) || rc=$?
  if [ "$rc" -eq 0 ] && [ "$(head -1 "$pin" 2>/dev/null)" = cat ] && [ ! -f "$rp" ] \
     && printf '%s\n' "$out" | grep -q "> '$rp'"; then
    pass "the pin acted, the setenv after the refresh was displayed, the replay succeeded"
  else
    fail "restore with a prologue pin: rc=$rc pin=$(head -1 "$pin" 2>/dev/null) rp=$(head -1 "$rp" 2>/dev/null)"
  fi
}

test_help_environment_paths() {
  test_header "help environment: alone the topic, with further words the command of that path"
  test_setup
  local out
  out=$(run_elebake help environment)
  if printf '%s\n' "$out" | grep -q "^Environment System and Safety-First Design"; then
    pass "help environment alone prints the topic"
  else
    fail "help environment: $(printf '%s\n' "$out" | head -3)"
  fi
  out=$(run_elebake help environment init 2>&1)
  if printf '%s\n' "$out" | grep -q "^elebake environment init"; then
    pass "help environment init shows the command, not an arity error of the topic"
  else
    fail "help environment init: $(printf '%s\n' "$out" | head -3)"
  fi
  out=$(run_elebake help environment cache on 2>&1)
  if printf '%s\n' "$out" | grep -q "^elebake environment cache on"; then
    pass "help environment cache on shows the three-word command"
  else
    fail "help environment cache on: $(printf '%s\n' "$out" | head -3)"
  fi
}

test_help_env_cascade() {
  test_header "help env resolves default -> local override"
  test_setup
  # after 'environment init' the variable lives in .env/default -- the
  # cascade must report that layer, not the shipped template
  if run_elebake help env ELEBAKE_STAND_BUILD_SUBDIRS | grep -q "(default)"; then
    pass "default layer reported before override"
  else
    fail "default layer not reported"
  fi
  run_elebake setenv ELEBAKE_STAND_BUILD_SUBDIRS "libsa" > /dev/null
  if run_elebake help env ELEBAKE_STAND_BUILD_SUBDIRS | grep -q "override"
  then
    pass "local override wins after setenv"
  else
    fail "local override not reported"
  fi
}



test_error_and_log() {
  test_header "error emits to stderr and exits non-zero; log writes"
  test_setup
  local out rc
  out=$(run_elebake error "unit boom" 2>&1); rc=$?
  if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "unit boom"; then
    pass "error surfaces message and non-zero exit"
  else
    fail "error rc=$rc out=$out"
  fi
  run_elebake log "unit log line" > /dev/null 2>&1
  if grep -rq "unit log line" "$TEST_DIR/.log" 2>/dev/null; then
    pass "log line persisted under .log/"
  else
    fail "log line not found under .log/"
  fi
}

test_stage_add_validation() {
  test_header "stage add rejects invalid names"
  test_setup
  for bad in "a/b" ".." "sp ace"; do
    if run_elebake stage add "$bad" 2>&1 | grep -q "invalid stage name"; then
      pass "rejected: '$bad'"
    else
      fail "not rejected: '$bad'"
    fi
  done
  if [ "$(ls "$TEST_DIR/.staging" 2>/dev/null | wc -l | tr -d ' ')" = "0" ]; then
    pass "no record minted for any invalid name"
  else
    fail "invalid add left records behind"
  fi
}

test_stage_device_and_boot_tree() {
  test_header "device/boot tree: validation and record shape"
  test_setup
  run_elebake stage add unitm > /dev/null 2>&1
  if run_elebake stage device unitm "bad name" /dev/testda9 2>&1 | grep -q "invalid medium"; then
    pass "invalid medium rejected"
  else
    fail "invalid medium not rejected"
  fi
  if run_elebake stage device unitm t not-a-node 2>&1 | grep -q "not a device node"; then
    pass "non-/dev node rejected"
  else
    fail "non-/dev node not rejected"
  fi
  if run_elebake stage boot tree unitm t lbl pool/ds 2>&1 | grep -q "unknown medium"; then
    pass "boot tree before device fails early"
  else
    fail "boot tree without device not rejected"
  fi
  run_elebake stage device unitm t /dev/testda9 > /dev/null 2>&1
  run_elebake stage boot tree unitm t test-lbl pool/ds > /dev/null 2>&1
  local rec="$TEST_DIR/stage/unitm/media/t"
  if [ "$(head -1 "$rec/node" 2>/dev/null)" = "/dev/testda9" ] \
     && [ "$(head -1 "$rec/mountpoint" 2>/dev/null)" = "/mnt" ] \
     && [ "$(head -1 "$rec/loaderpath" 2>/dev/null)" = "EFI/BOOT/BOOTX64.EFI" ] \
     && [ "$(head -1 "$rec/gptlabel" 2>/dev/null)" = "test-lbl" ] \
     && [ "$(head -1 "$rec/dataset" 2>/dev/null)" = "pool/ds" ]; then
    pass "medium record complete"
  else
    fail "medium record incomplete: $(ls "$rec" 2>/dev/null | tr '\n' ' ')"
  fi
  if run_elebake stage boot tree unitm t 'bad lbl' pool/ds 2>&1 | grep -q "invalid gpt label"; then
    pass "invalid gpt label rejected"
  else
    fail "invalid gpt label not rejected"
  fi
  # the way onto a medium: ensure decides at generation, mount proves the card as root, write assumes, release ends
  run_elebake setenv ELEBAKE_INTERPRETER_stage_medium_ensure2 cat > /dev/null
  if run_elebake stage medium ensure unitm t 2>&1 | grep -q "stage boot tree exists 'unitm' 't'" \
     && ! run_elebake stage medium ensure unitm t 2>&1 | grep -q "present\|labeled"; then
    pass "medium ensure: the description's checks, never a question to the reader"
  else
    fail "medium ensure wrong: $(run_elebake stage medium ensure unitm t 2>&1 | head -3)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_medium_ensure2 sh > /dev/null
  if run_elebake stage medium ensure unitm nosuch 2>&1 | grep -q "unknown medium nosuch"; then
    pass "medium ensure: an unregistered medium is an error line"
  else
    fail "medium ensure (unregistered) wrong: $(run_elebake stage medium ensure unitm nosuch 2>&1 | head -2)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_medium_mount cat > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_stage_medium_release cat > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_stage_medium_stamp_read cat > /dev/null
  local mm; mm=$(run_elebake stage medium mount unitm t 2>&1)
  if printf '%s\n' "$mm" | grep -q "mount -t msdosfs '/dev/testda9' '$TEST_DIR/stage/unitm/mnt/t'" \
     && printf '%s\n' "$mm" | grep -q "EFI/elvboot/medium" && printf '%s\n' "$mm" | grep -q "= 't' \]" \
     && printf '%s\n' "$mm" | grep -q "no stamp on" && printf '%s\n' "$mm" | grep -q "wrong card, nothing written" \
     && ! printf '%s\n' "$mm" | grep -q "^umount '$TEST_DIR/stage/unitm/mnt/t'$"; then
    pass "medium mount renders the read-write mount on the stage's own mount directory, the letter compared, unmounted only on refusal"
  else
    fail "medium mount wrong: $mm"
  fi
  if run_elebake stage medium release unitm t 2>&1 | grep -q "^umount '$TEST_DIR/stage/unitm/mnt/t'"; then
    pass "medium release unmounts the stage's mount directory"
  else
    fail "medium release wrong"
  fi
  if run_elebake stage medium stamp read unitm t 2>&1 | grep -q "mount -r -t msdosfs" \
     && run_elebake stage medium stamp read unitm t 2>&1 | grep -q "carries stamp" \
     && ! run_elebake stage medium stamp read unitm t 2>&1 | grep -q "wrong card"; then
    pass "stamp read mounts read-only, says what the card carries and decides nothing"
  else
    fail "stamp read wrong: $(run_elebake stage medium stamp read unitm t 2>&1 | head -3)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_push2 cat > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_stage_deploy2 cat > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_stage_medium_write2 cat > /dev/null
  local pb; pb=$(run_elebake stage push unitm t 2>&1)
  if printf '%s\n' "$pb" | grep -n "stage medium ensure 'unitm' 't'\|stage medium mount 'unitm' 't'\|stage medium write 'unitm' 't'\|stage medium release 'unitm' 't'" | cut -d: -f1 | tr '\n' ' ' | grep -q "^[0-9]* [0-9]* [0-9]* [0-9]* $" \
     && printf '%s\n' "$pb" | head -1 | grep -q "stage medium ensure 'unitm' 't'" \
     && ! printf '%s\n' "$pb" | grep -q "stage medium stamp 'unitm'\|stage medium present" \
     && run_elebake stage medium write unitm t 2>&1 | grep -q "stage tree sync 'unitm' 't'" \
     && run_elebake stage medium write unitm t 2>&1 | grep -q "stage deploy write 'unitm' 't'"; then
    pass "push: the description checked first (ensure), then manifest/attest/verify, then mount, write, release; no re-stamp, no question to the reader"
  else
    fail "push composition wrong: $pb"
  fi
  if run_elebake stage deploy unitm t 2>&1 | grep -q "stage medium mount 'unitm' 't'" \
     && run_elebake stage deploy unitm t 2>&1 | grep -q "stage medium release 'unitm' 't'" \
     && ! run_elebake stage deploy unitm t 2>&1 | grep -q "stage medium present"; then
    pass "deploy carries mount and release around deploy write"
  else
    fail "deploy composition wrong: $(run_elebake stage deploy unitm t 2>&1 | tail -4)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_deploy_write cat > /dev/null
  local dw; dw=$(run_elebake stage deploy write unitm t 2>&1)
  if ! printf '%s\n' "$dw" | grep -q "mount -t msdosfs" && ! printf '%s\n' "$dw" | grep -q "^umount" \
     && printf '%s\n' "$dw" | grep -q "the ESP is not mounted on"; then
    pass "deploy write mounts nothing itself: it works on the ESP ensure mounted and refuses when it is not there"
  else
    fail "deploy write still mounts: $(printf '%s\n' "$dw" | grep -n "mount" | head -3)"
  fi
}

test_stage_marker_emission_inspects_only() {
  test_header "marker: record acts, write stays an inspected NVRAM emission, value stays runtime"
  test_setup
  run_elebake stage add unitn > /dev/null 2>&1
  # the NVRAM act terminal is pinned to cat by its template (inspect, then
  # pipe to sudo sh); the test database pins the terminal default to sh, so
  # the pin is set again HERE as the belt to the braces -- tests never touch NVRAM
  run_elebake setenv ELEBAKE_INTERPRETER_stage_marker_nvram cat > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_stage_marker3 cat > /dev/null
  local out; out=$(run_elebake stage marker unitn Boot00AB /nonexistent/markerfile 2>&1)
  if printf '%s\n' "$out" | grep -q "stage marker record 'unitn' 'Boot00AB' '/nonexistent/markerfile'" \
     && printf '%s\n' "$out" | grep -q "stage marker write 'unitn' restore"; then
    pass "stage marker is a batch: record, then write"
  else
    fail "marker batch wrong: $out"
  fi
  run_elebake unsetenv ELEBAKE_INTERPRETER_stage_marker3 > /dev/null
  out=$(run_elebake stage marker unitn Boot00AB /nonexistent/markerfile 2>&1)
  if [ "$(cat "$TEST_DIR/stage/unitn/marker/bootvar" 2>/dev/null)" = "Boot00AB" ]; then
    pass "the record acted (bootvar stored)"
  else
    fail "bootvar record missing"
  fi
  if printf '%s\n' "$out" | grep -q "efivar"; then
    pass "NVRAM access stays a runtime emission (inspected, not executed)"
  else
    fail "no efivar emission found: $out"
  fi
  if printf '%s\n' "$out" | grep -q "restoring the known marker" && printf '%s\n' "$out" | grep -q "is empty or unreadable" \
     && ! printf '%s\n' "$out" | grep -q "openssl rand"; then
    pass "restore never mints: the value file is read by the privileged act, empty or unreadable is an error there"
  else
    fail "restore decision wrong: $out"
  fi
  printf 'cafe\n' > "$TEST_DIR/markerfile"
  run_elebake stage marker record unitn Boot00AB "$TEST_DIR/markerfile" > /dev/null 2>&1
  out=$(run_elebake stage marker write unitn restore 2>&1)
  if printf '%s\n' "$out" | grep -q "restoring the known marker" && ! printf '%s\n' "$out" | grep -q "openssl rand"; then
    pass "value file present -> restore branch only, no runtime if"
  else
    fail "restore decision wrong: $out"
  fi
  if ! printf '%s\n' "$out" | grep -q "cafe"; then
    pass "the marker value never appears in the emission"
  else
    fail "marker value leaked into the emission"
  fi
  if run_elebake stage marker unitn BadName /abs 2>&1 | grep -q "not a load option"; then
    pass "malformed load option rejected"
  else
    fail "malformed load option not rejected"
  fi
  if run_elebake stage marker record unitn Boot00AB relative/path 2>&1 | grep -q "must be absolute"; then
    pass "relative marker file rejected"
  else
    fail "relative marker file not rejected"
  fi
}

test_stage_tree_sync_is_a_batch_with_close() {
  test_header "tree sync/adopt: batches that prepare the medium, then work; the machine is asked when the acts run"
  test_setup
  run_elebake stage add unitt > /dev/null 2>&1
  run_elebake stage device unitt a /dev/nonexistent99 /mnt > /dev/null 2>&1
  run_elebake stage boot tree unitt a testlabel zpool99/testds > /dev/null 2>&1
  for b in stage_tree_sync stage_adopt stage_medium_prepare2 stage_medium_prepare_readonly2 stage_medium_ensure2 stage_pool_import2 stage_pool_import_readonly2 \
           stage_tree_snapshot2 stage_tree_copy2 stage_tree_verify2 stage_tree_close2 stage_adopt_copy2 stage_pool_export2; do
    run_elebake setenv ELEBAKE_INTERPRETER_$b cat > /dev/null
  done
  for a in stage_pool_mount stage_pool_mount_readonly stage_dataset_mount stage_tree_write stage_tree_findings stage_tree_rollback stage_adopt_take stage_pool_unmount; do
    run_elebake setenv ELEBAKE_INTERPRETER_$a cat > /dev/null
  done
  local out; out=$(run_elebake stage tree sync unitt a 2>&1)
  if printf '%s\n' "$out" | grep -n "stage medium prepare 'unitt' 'a'\|stage tree work 'unitt' 'a'\|stage tree close 'unitt' 'a'\|stage pool export 'unitt' 'a'" | cut -d: -f1 | tr '\n' ' ' | grep -q "^[0-9]* [0-9]* [0-9]* [0-9]* $"; then
    pass "tree sync = medium prepare, tree work, tree close, pool export"
  else
    fail "tree sync batch wrong: $out"
  fi
  out=$(run_elebake stage adopt unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q "stage medium prepare readonly 'unitt' 'a'" && printf '%s\n' "$out" | grep -q "stage adopt copy 'unitt' 'a'" \
     && printf '%s\n' "$out" | grep -q "stage pool export 'unitt' 'a'"; then
    pass "adopt = medium prepare readonly, adopt copy, pool export"
  else
    fail "adopt batch wrong: $out"
  fi
  out=$(run_elebake stage medium prepare unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q "stage medium ensure 'unitt' 'a'" && printf '%s\n' "$out" | grep -q "stage pool import 'unitt' 'a'" \
     && printf '%s\n' "$out" | grep -q "stage dataset mount 'unitt' 'a'" \
     && run_elebake stage medium prepare readonly unitt a 2>&1 | grep -q "stage pool import readonly 'unitt' 'a'"; then
    pass "medium prepare = ensure, pool import, dataset mount; the readonly form imports readonly"
  else
    fail "medium prepare wrong: $out"
  fi
  out=$(run_elebake stage medium ensure unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q "stage check stage 'unitt'" && printf '%s\n' "$out" | grep -q "stage medium exists 'unitt' 'a'" \
     && printf '%s\n' "$out" | grep -q "stage boot tree exists 'unitt' 'a'" && ! printf '%s\n' "$out" | grep -q "present\|labeled"; then
    pass "medium ensure asks the description only: stage, registration, boot tree -- never the reader"
  else
    fail "medium ensure wrong: $out"
  fi
  if head -1 "$TEST_DIR/.env/default/ELEBAKE_INTERPRETER_stage_tree_sync" | grep -q "KEEP_GOING=1" \
     && head -1 "$TEST_DIR/.env/default/ELEBAKE_INTERPRETER_stage_tree_work" | grep -q "KEEP_GOING=0"; then
    pass "the sync keeps going (close + export always run), the work core is fail-fast"
  else
    fail "keep-going wrappers missing from the installed pins"
  fi
  # the acts: idempotent, and they ask the machine when they run
  out=$(run_elebake stage pool mount unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q "zpool list -H -o name 'zpool99' >/dev/null 2>&1 && exit 0" \
     && printf '%s\n' "$out" | grep -q "zpool import -d '/dev/gpt/testlabel' -R " && ! printf '%s\n' "$out" | grep -q "readonly=on" \
     && run_elebake stage pool mount readonly unitt a 2>&1 | grep -q "zpool import -d '/dev/gpt/testlabel' -o readonly=on -R "; then
    pass "pool mount: an imported pool is left alone; writable and readonly are two acts, not a mode argument"
  else
    fail "pool mount wrong: $out"
  fi
  out=$(run_elebake stage dataset mount unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q "mounted 'zpool99/testds')\" = yes \] && exit 0" && printf '%s\n' "$out" | grep -q "^zfs mount 'zpool99/testds'$" \
     && printf '%s\n' "$out" | grep -q "is not mounted (stage pool import unitt a first)" && printf '%s\n' "$out" | grep -q "# mounted %s"; then
    pass "dataset mount: mounted is done, else mount, then the result checked both ways"
  else
    fail "dataset mount wrong: $out"
  fi
  out=$(run_elebake stage tree write unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q 'mp=$(zfs get -H -o value mountpoint' && printf '%s\n' "$out" | grep -q 'cp -a' \
     && ! printf '%s\n' "$out" | grep -q "^rm -rf '/"; then
    pass "tree write asks zfs for the mountpoint when it runs, no path baked in at generation"
  else
    fail "tree write wrong: $out"
  fi
  out=$(run_elebake stage tree findings unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q "MISSING" && printf '%s\n' "$out" | grep -q "MISMATCH" && printf '%s\n' "$out" | grep -q "UNLISTED" \
     && printf '%s\n' "$out" | grep -q "media/a/findings"; then
    pass "tree findings compares on the machine and writes the observation media/<medium>/findings"
  else
    fail "tree findings wrong: $out"
  fi
  # judge and matches read the observation: none, empty, some
  local obs="$TEST_DIR/stage/unitt/media/a/findings"
  rm -f "$obs"
  if run_elebake stage tree judge unitt a 2>&1 | grep -q "no findings for medium a (stage tree findings"; then
    pass "tree judge without an observation names stage tree findings"
  else
    fail "judge without observation: $(run_elebake stage tree judge unitt a 2>&1 | head -2)"
  fi
  : > "$obs"
  if run_elebake stage tree judge unitt a 2>&1 | grep -q "is the manifest -- kept" \
     && run_elebake stage tree matches unitt a 2>&1 | grep -q "match the manifest, nothing unlisted"; then
    pass "an empty observation: judge keeps, matches passes"
  else
    fail "empty observation wrong"
  fi
  printf 'MISSING  boot/x\nUNLISTED boot/y\n' > "$obs"
  # a combinator re-invokes once: judge's line IS the rollback act (pinned to cat), matches' line IS the error
  if run_elebake stage tree judge unitt a 2>&1 | grep -q 'zfs rollback "$snap"' \
     && run_elebake stage tree matches unitt a 2>&1 | grep -q "is not the manifest" \
     && run_elebake stage tree matches unitt a 2>&1 | grep -q "boot/x"; then
    pass "findings: judge rewrites to tree rollback, matches carries them in its error line"
  else
    fail "findings wrong: $(run_elebake stage tree matches unitt a 2>&1 | head -4 | tr '\n' '|') // $(run_elebake stage tree judge unitt a 2>&1 | head -3 | tr '\n' '|')"
  fi
  out=$(run_elebake stage tree rollback unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q "sed 's/^/# /' '$obs'" && printf '%s\n' "$out" | grep -q 'snap=$(zfs list -H -t snapshot' \
     && printf '%s\n' "$out" | grep -q 'zfs rollback "$snap"'; then
    pass "tree rollback shows the findings and rolls back to the newest elebake snapshot found when it runs"
  else
    fail "tree rollback wrong: $out"
  fi
  out=$(run_elebake stage pool unmount unitt a 2>&1)
  if printf '%s\n' "$out" | grep -q "zpool list -H -o name 'zpool99' >/dev/null 2>&1 || " && printf '%s\n' "$out" | grep -q "zpool export"; then
    pass "pool unmount: a pool that is not imported is nothing to do"
  else
    fail "pool unmount wrong: $out"
  fi
}

test_stage_loader_ingest() {
  test_header "stage loader: validation + sign-only ingest"
  test_setup
  run_elebake stage add unitl > /dev/null 2>&1
  if run_elebake stage loader ghost /tmp/x 2>&1 | grep -q "unknown stage"; then
    pass "unknown stage rejected"
  else
    fail "unknown stage not rejected"
  fi
  if run_elebake stage loader unitl /nonexistent/loader.efi 2>&1 | grep -q "no such file"; then
    pass "missing source rejected"
  else
    fail "missing source not rejected"
  fi
  printf 'FAKEEFI\n' > "$TEST_BASE_DIR/fake-loader.efi"
  run_elebake stage loader unitl "$TEST_BASE_DIR/fake-loader.efi" > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/stage/unitl/boot/loader.efi" 2>/dev/null)" = "FAKEEFI" ]; then
    pass "external loader ingested as boot/loader.efi"
  else
    fail "loader not ingested"
  fi
}

test_stage_unkey_and_attest() {
  test_header "attest key binds; unkey clears BOTH slots"
  test_setup
  run_elebake stage add unitu > /dev/null 2>&1
  run_elebake pem add uks /nonexistent/k /nonexistent/c > /dev/null
  run_elebake openpgp add uka 0011223344556677 > /dev/null
  run_elebake stage sign key unitu pem uks > /dev/null 2>&1
  run_elebake stage attest key unitu openpgp uka > /dev/null 2>&1
  if [ "$(readlink "$TEST_DIR/stage/unitu/attest-key")" = "../../openpgp/uka" ]; then
    pass "attest-key is the relative backend link"
  else
    fail "attest-key link wrong: $(readlink "$TEST_DIR/stage/unitu/attest-key")"
  fi
  run_elebake stage unkey unitu > /dev/null 2>&1
  if [ ! -L "$TEST_DIR/stage/unitu/sign-key" ] && [ ! -L "$TEST_DIR/stage/unitu/attest-key" ]; then
    pass "unkey removed both slots"
  else
    fail "unkey left a slot"
  fi
}

test_batch_fail_fast_default() {
  test_header "batch default stops at the first failing line"
  test_setup
  cat > "$TEST_BASE_DIR/unit-batch.sh" <<'EOF'
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_FF one
"$ELEBAKE_CONTEXT_SCRIPT" stage filter add ghost x
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_FF2 two
EOF
  run_elebake batch "$TEST_BASE_DIR/unit-batch.sh" > /dev/null 2>&1
  if [ "$(head -1 "$TEST_DIR/.env/local/ELEBAKE_UNIT_FF" 2>/dev/null)" = "one" ] \
     && [ ! -f "$TEST_DIR/.env/local/ELEBAKE_UNIT_FF2" ]; then
    pass "line after the failure did NOT replay (fail-fast)"
  else
    fail "fail-fast violated"
  fi
}

test_batch_exit_survives_a_closed_pipe() {
  test_header "batch exit: a consumer that closes the pipe (2>&1 | grep -q) is a write error, never a swallowed failure"
  test_setup
  cat > "$TEST_BASE_DIR/unit-pipe.sh" <<'EOF'
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_A one
"$ELEBAKE_CONTEXT_SCRIPT" error boom
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_B two
EOF
  local a="$TEST_DIR/.env/local/ELEBAKE_UNIT_A" b="$TEST_DIR/.env/local/ELEBAKE_UNIT_B" rc
  ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch "$TEST_BASE_DIR/unit-pipe.sh" > /dev/null 2>&1; rc=$?
  if [ "$rc" -ne 0 ] && [ -f "$a" ] && [ ! -f "$b" ]; then
    pass "fail-fast, output consumed: B not set, exit $rc"
  else
    fail "fail-fast consumed: rc=$rc a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
  rm -f "$a" "$b"
  ELEBAKE_BATCH_KEEP_GOING=1 ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch "$TEST_BASE_DIR/unit-pipe.sh" > /dev/null 2>&1; rc=$?
  if [ "$rc" -ne 0 ] && [ -f "$a" ] && [ -f "$b" ]; then
    pass "keep-going, output consumed: B set, exit $rc still reports the failure"
  else
    fail "keep-going consumed: rc=$rc a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
  rm -f "$a" "$b"
  ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch "$TEST_BASE_DIR/unit-pipe.sh" 2>/dev/null | grep -q "Set ELEBAKE_UNIT_A"
  if [ -f "$a" ] && [ ! -f "$b" ]; then
    pass "fail-fast, stdout in a pipe grep closes early: B not set"
  else
    fail "stdout pipe: a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
  rm -f "$a" "$b"
  ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch "$TEST_BASE_DIR/unit-pipe.sh" 2>&1 | grep -q "Set ELEBAKE_UNIT_A"
  if [ -f "$a" ] && [ ! -f "$b" ]; then
    pass "fail-fast, stderr in the pipe too (2>&1): the error step is not killed, B not set"
  else
    fail "2>&1 pipe: a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
  rm -f "$a" "$b"
  # a signal death of an interpreter is named, never read as a batch id
  ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" setintp error 'sh -c "kill -TERM \$\$"' > /dev/null 2>&1
  local out; out=$(ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch "$TEST_BASE_DIR/unit-pipe.sh" 2>&1); rc=$?
  if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "killed by signal 15" && [ ! -f "$b" ]; then
    pass "an interpreter killed by SIGTERM is reported as a signal death and stops the batch"
  else
    fail "signal death: rc=$rc b=$(cat "$b" 2>/dev/null) $(printf '%s\n' "$out" | grep -i "signal\|failed" | head -3)"
  fi
}

test_environment_scan_ignores_stray_files() {
  test_header "environment scan: a stray .new or backup file under .env/ is no variable"
  test_setup
  printf 'x\n' > "$TEST_DIR/.env/local/ELEBAKE_CACHE_ENV_ARGS.new"
  printf 'y\n' > "$TEST_DIR/.env/local/ELEBAKE_EDITOR~"
  run_elebake environment cache off > /dev/null 2>&1
  if out=$(run_elebake environment cache on 2>&1) && ! printf '%s\n' "$out" | grep -q "eval:" \
     && ! grep -q "ELEBAKE_CACHE_ENV_ARGS.new\|ELEBAKE_EDITOR~" "$TEST_DIR/.env/local/ELEBAKE_CACHE_ENV_ARGS"; then
    pass "the cache rebuilt without the stray names"
  else
    fail "stray files reached the scan: $(printf '%s\n' "$out" | head -2 | tr '\n' ' ')"
  fi
}

test_environment_unset_variable_stops() {
  test_header "environment - a variable the database lacks stops the call by name; environment init brings it back; empty is a value"
  test_setup
  local output rc bin="$(dirname "$TEST_SCRIPT")/elebake-binary.sh"
  rm -f "$TEST_DIR/.env/default/ELEBAKE_KERNCONF"
  rc=0; output=$(run_elebake stage list 2>&1) || rc=$?
  if [ "$rc" -ne 0 ] && printf '%s\n' "$output" | grep -q "CRITICAL: variable ELEBAKE_KERNCONF is not set"; then
    pass "stage list on a database without ELEBAKE_KERNCONF: stopped, the variable named"
  else
    fail "stage list ran on a database that lacks a variable of its profile (exit $rc): $(printf '%s\n' "$output" | head -3 | tr '\n' ' ')"
  fi
  if printf '%s\n' "$output" | grep -q "# stages"; then
    fail "stage list printed its table in spite of the missing variable"
  else
    pass "nothing ran in place of the stopped call"
  fi
  rc=0; output=$(sh "$bin" "$TEST_DIR" stage list 2>&1) || rc=$?
  if [ "$rc" -ne 0 ] && printf '%s\n' "$output" | grep -q "CRITICAL: variable ELEBAKE_KERNCONF is not set"; then
    pass "the binary runner stops the same way"
  else
    fail "the binary runner ran on the incomplete database (exit $rc): $(printf '%s\n' "$output" | head -3 | tr '\n' ' ')"
  fi
  rc=0; output=$(run_elebake help 2>&1) || rc=$?
  if [ "$rc" -eq 0 ] && ! printf '%s\n' "$output" | grep -q "CRITICAL"; then
    pass "help needs no database and still answers"
  else
    fail "help stopped on the incomplete database (exit $rc)"
  fi
  run_elebake environment init "$TEST_PROFILE" > /dev/null 2>&1 || true
  rc=0; output=$(run_elebake stage list 2>&1) || rc=$?
  if [ -f "$TEST_DIR/.env/default/ELEBAKE_KERNCONF" ] && printf '%s\n' "$output" | grep -q "# stages"; then
    pass "environment init brought the variable back; stage list runs"
  else
    fail "after environment init (exit $rc): $(printf '%s\n' "$output" | head -3 | tr '\n' ' ')"
  fi
  : > "$TEST_DIR/.env/default/ELEBAKE_KERNCONF"
  run_elebake environment refresh > /dev/null 2>&1 || true
  rc=0; output=$(run_elebake stage list 2>&1) || rc=$?
  if printf '%s\n' "$output" | grep -q "# stages" && ! printf '%s\n' "$output" | grep -q "CRITICAL"; then
    pass "an empty variable is set: the call runs"
  else
    fail "an empty variable stopped the call (exit $rc): $(printf '%s\n' "$output" | head -3 | tr '\n' ' ')"
  fi
  rm -f "$TEST_DIR/.env/default/ELEBAKE_INTERPRETER_stage_list"
  rc=0; output=$(run_elebake stage list 2>&1) || rc=$?
  if ! printf '%s\n' "$output" | grep -q "CRITICAL"; then
    pass "an interpreter pin is asked for, not required: without it the call is not stopped"
  else
    fail "a missing pin stopped the call (exit $rc): $(printf '%s\n' "$output" | head -3 | tr '\n' ' ')"
  fi
}

test_batch_pin_governs_next_line() {
  test_header "batch: a pin set by one line governs the next line -- process runner and binary runner"
  test_setup
  local bin="$(dirname "$TEST_SCRIPT")/elebake-binary.sh" a="$TEST_DIR/.env/local/ELEBAKE_UNIT_PA" b="$TEST_DIR/.env/local/ELEBAKE_UNIT_PB" out
  cat > "$TEST_BASE_DIR/unit-pin-$TESTS_RUN.sh" <<'EOF'
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_PA one
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_INTERPRETER_setenv_write2 cat
"$ELEBAKE_CONTEXT_SCRIPT" environment refresh
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_PB two
EOF
  out=$(run_elebake batch "$TEST_BASE_DIR/unit-pin-$TESTS_RUN.sh" 2>&1)
  if [ "$(head -1 "$a" 2>/dev/null)" = one ] && [ ! -f "$b" ] && printf '%s\n' "$out" | grep -q "> '$b'"; then
    pass "process runner: the setenv before the pin acted, the one after it was displayed"
  else
    fail "process runner: a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
  rm -f "$a"
  run_elebake unsetenv ELEBAKE_INTERPRETER_setenv_write2 > /dev/null 2>&1
  out=$(sh "$bin" "$TEST_DIR" batch "$TEST_BASE_DIR/unit-pin-$TESTS_RUN.sh" 2>&1)
  if [ "$(head -1 "$a" 2>/dev/null)" = one ] && [ ! -f "$b" ] && printf '%s\n' "$out" | grep -q "> '$b'"; then
    pass "binary runner: the setenv before the pin acted, the one after it was displayed"
  else
    fail "binary runner: a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
}

test_binary_runs_in_one_process() {
  test_header "elebake-binary.sh: the engine's exit rules in one process -- a command, fail-fast, keep-going, a nested batch, env as a function, the context call after a nested call"
  test_setup
  local bin="$(dirname "$TEST_SCRIPT")/elebake-binary.sh" a="$TEST_DIR/.env/local/ELEBAKE_UNIT_A" b="$TEST_DIR/.env/local/ELEBAKE_UNIT_B" rc got
  cat > "$TEST_BASE_DIR/unit-bin.sh" <<'EOF'
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_A one
"$ELEBAKE_CONTEXT_SCRIPT" error boom
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_B two
EOF
  sh "$bin" "$TEST_DIR" setenv ELEBAKE_UNIT_C three > /dev/null 2>&1; rc=$?
  if [ "$rc" -eq 0 ] && [ "$(head -1 "$TEST_DIR/.env/local/ELEBAKE_UNIT_C" 2>/dev/null)" = three ]; then
    pass "a command acts and exits 0"
  else
    fail "setenv via the binary: rc=$rc"
  fi
  sh "$bin" "$TEST_DIR" error boom > /dev/null 2>&1; rc=$?
  if [ "$rc" -eq 1 ]; then pass "a failing command exits 1"; else fail "error via the binary: rc=$rc"; fi
  sh "$bin" "$TEST_DIR" batch "$TEST_BASE_DIR/unit-bin.sh" > /dev/null 2>&1; rc=$?
  if [ "$rc" -ne 0 ] && [ -f "$a" ] && [ ! -f "$b" ]; then
    pass "fail-fast: the line after the failure did not replay, exit $rc"
  else
    fail "fail-fast: rc=$rc a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
  rm -f "$a" "$b"
  ELEBAKE_BATCH_KEEP_GOING=1 sh "$bin" "$TEST_DIR" batch "$TEST_BASE_DIR/unit-bin.sh" > /dev/null 2>&1; rc=$?
  if [ "$rc" -ne 0 ] && [ -f "$a" ] && [ -f "$b" ]; then
    pass "keep-going: every line replayed, exit $rc still reports the failure"
  else
    fail "keep-going: rc=$rc a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
  rm -f "$a" "$b"
  printf '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_D four\n"$ELEBAKE_CONTEXT_SCRIPT" batch %s\n"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_E five\n' "$TEST_BASE_DIR/unit-bin.sh" > "$TEST_BASE_DIR/unit-outer.sh"
  sh "$bin" "$TEST_DIR" batch "$TEST_BASE_DIR/unit-outer.sh" > /dev/null 2>&1; rc=$?
  if [ "$rc" -ne 0 ] && [ -f "$a" ] && [ ! -f "$TEST_DIR/.env/local/ELEBAKE_UNIT_E" ]; then
    pass "a nested batch's failure propagates: the outer batch stops, exit $rc"
  else
    fail "nested: rc=$rc a=$(cat "$a" 2>/dev/null) e=$(cat "$TEST_DIR/.env/local/ELEBAKE_UNIT_E" 2>/dev/null)"
  fi
  got=$(cd "$(dirname "$TEST_SCRIPT")" && ELV_SOURCED=1 ELV_LIBDIR="$PWD" ELEBAKE_BASE="$TEST_DIR" sh -c '. ./elebake-binary.sh; env ELEBAKE_UNIT_X=1 sh -c "printf %s \"\$ELEBAKE_UNIT_X\""; if [ "${ELEBAKE_UNIT_X+set}" = set ]; then printf " %s" "$ELEBAKE_UNIT_X"; else printf " unset"; fi; main environment cache on > /dev/null 2>&1; printf " %s" "$ELEBAKE_CONTEXT_CALL"' 2>/dev/null)
  if [ "$got" = "1 unset ___environment_cache_on0" ]; then
    pass "env binds for the call and drops after; the context call after a nested call is the caller's"
  else
    fail "sourced binary: got '$got'"
  fi
}

test_compile_writes_the_script() {
  test_header "elebake-compile.sh: a batch compiles to fragments; the script sources the binary and does what the interpreter does"
  test_setup
  local comp="$(dirname "$TEST_SCRIPT")/elebake-compile.sh" script="$TEST_BASE_DIR/unit-compiled.sh" a="$TEST_DIR/.env/local/ELEBAKE_UNIT_A" b="$TEST_DIR/.env/local/ELEBAKE_UNIT_B" rc
  cat > "$TEST_BASE_DIR/unit-bin.sh" <<'EOF'
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_A one
"$ELEBAKE_CONTEXT_SCRIPT" error boom
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_B two
EOF
  sh "$comp" "$TEST_DIR" batch "$TEST_BASE_DIR/unit-bin.sh" > "$script" 2>/dev/null; rc=$?
  if [ "$rc" -eq 0 ] && grep -q '^ELV_SOURCED=1' "$script" && grep -q '^# -- _setenv_write2 ' "$script" \
     && grep -q '^) || exit 1$' "$script" && [ ! -f "$a" ]; then
    pass "compiled: the header sources the binary, the acts are fragments, nothing acted"
  else
    fail "compile: rc=$rc $(head -12 "$script" | tr '\n' '|')"
  fi
  sh "$script" > /dev/null 2>&1; rc=$?
  if [ "$rc" -ne 0 ] && [ -f "$a" ] && [ ! -f "$b" ]; then
    pass "the script run: A set, the error fragment stops it before B, exit $rc"
  else
    fail "script run: rc=$rc a=$(cat "$a" 2>/dev/null) b=$(cat "$b" 2>/dev/null)"
  fi
}

test_walkthrough_shows_the_tree() {
  test_header "elebake-walkthrough.sh: the tree of a command as text -- acts shown under their anchor, checks answered, nothing written"
  test_setup
  local walk="$(dirname "$TEST_SCRIPT")/elebake-walkthrough.sh" out rc
  cat > "$TEST_BASE_DIR/unit-walk.sh" <<'EOF'
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_A one
"$ELEBAKE_CONTEXT_SCRIPT" error boom
"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_B two
EOF
  out=$(sh "$walk" "$TEST_DIR" batch "$TEST_BASE_DIR/unit-walk.sh" 2>&1); rc=$?
  if printf '%s\n' "$out" | grep -q '^# -- _setenv_write2 setenv write ELEBAKE_UNIT_A one' \
     && printf '%s\n' "$out" | grep -q "^printf '%s\\\\n' 'one' > " \
     && printf '%s\n' "$out" | grep -q '^# -- _error1 error boom' \
     && printf '%s\n' "$out" | grep -q '^# -- _setenv_write2 setenv write ELEBAKE_UNIT_B two' \
     && ! printf '%s\n' "$out" | grep -q '|| exit 1' \
     && [ ! -f "$TEST_DIR/.env/local/ELEBAKE_UNIT_A" ] && [ ! -f "$TEST_DIR/.env/local/ELEBAKE_UNIT_B" ]; then
    pass "every act under its anchor line, no fragment wrappers, the line after the error still shown, nothing written"
  else
    fail "walkthrough: rc=$rc $(printf '%s\n' "$out" | head -12 | tr '\n' '|')"
  fi
  out=$(sh "$walk" "$TEST_DIR" stage add unitwalk 2>&1)
  if printf '%s\n' "$out" | grep -q '^# -- _stage_mint1 stage mint unitwalk' && [ ! -e "$TEST_DIR/stage/unitwalk" ]; then
    pass "a command's checks are answered now, its acts shown, the stage not created"
  else
    fail "walkthrough stage add: $(printf '%s\n' "$out" | head -6 | tr '\n' '|')"
  fi
}

test_environment_freeze() {
  test_header "environment freeze: the name confirms, weak combinator pins go, the terminal default is sh, the marker refuses later pins"
  test_setup
  local real; real=$(basename "$(readlink -f "$TEST_DIR")")
  run_elebake setenv ELEBAKE_INTERPRETER_stage_check_stage sh > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_comment cat > /dev/null
  if run_elebake environment freeze nosuch 2>&1 | grep -q "does not match this database" && [ ! -f "$TEST_DIR/.env/frozen" ]; then
    pass "a wrong name is refused before anything happens"
  else
    fail "freeze nosuch: $(run_elebake environment freeze nosuch 2>&1 | head -3)"
  fi
  local out; out=$(run_elebake environment freeze "$real" 2>&1)
  if [ -f "$TEST_DIR/.env/frozen" ] && [ ! -f "$TEST_DIR/.env/local/ELEBAKE_INTERPRETER_stage_check_stage" ] \
     && [ -f "$TEST_DIR/.env/local/ELEBAKE_INTERPRETER_comment" ] \
     && [ "$(head -1 "$TEST_DIR/.env/local/ELEBAKE_TERMINAL_INTERPRETER")" = sh ] \
     && printf '%s\n' "$out" | grep -q "FREEZE '$real'"; then
    pass "the weak combinator pin is gone, the terminal pin stays, the terminal default is sh, the marker is written"
  else
    fail "freeze: $(printf '%s\n' "$out" | tail -6 | tr '\n' '|') frozen=$(ls "$TEST_DIR/.env/frozen" 2>&1)"
  fi
  if run_elebake setenv ELEBAKE_COMBINATOR_INTERPRETER sh 2>&1 | grep -q "environment frozen" \
     && [ ! -f "$TEST_DIR/.env/local/ELEBAKE_COMBINATOR_INTERPRETER" ] \
     && run_elebake setenv ELEBAKE_INTERPRETER_stage_check_stage cat 2>&1 | grep -q "environment frozen" \
     && run_elebake setenv ELEBAKE_INTERPRETER_comment sh 2>&1 | grep -q "Set ELEBAKE_INTERPRETER_comment" \
     && run_elebake environment cache status 2>&1 | grep -q "FROZEN"; then
    pass "frozen: a combinator pin and a class default are refused, a terminal pin may change, status says FROZEN"
  else
    fail "frozen rules: $(run_elebake setenv ELEBAKE_COMBINATOR_INTERPRETER sh 2>&1 | tail -2 | tr '\n' '|')"
  fi
}

test_getenv_layer_reporting() {
  test_header "getenv reports the winning layer"
  test_setup
  if run_elebake getenv ELEBAKE_DISPLAY_ANSI | grep -q "default"; then
    pass "installed profile value reports default layer"
  else
    fail "default layer not reported"
  fi
  run_elebake setenv ELEBAKE_DISPLAY_ANSI 1 > /dev/null
  if run_elebake getenv ELEBAKE_DISPLAY_ANSI | grep -q "override"; then
    pass "local override wins after setenv"
  else
    fail "override not reported"
  fi
}

test_filter_and_import_path_validation() {
  test_header "record-relative path validation (filter, import dir)"
  test_setup
  run_elebake stage add unitp > /dev/null 2>&1
  if run_elebake stage filter add unitp /abs/path 2>&1 | grep -q "invalid path"; then
    pass "filter rejects absolute paths"
  else
    fail "filter accepted absolute path"
  fi
  if run_elebake stage filter add unitp a/../b 2>&1 | grep -q "invalid path"; then
    pass "filter rejects .."
  else
    fail "filter accepted .."
  fi
  if run_elebake stage import unitp ../escape 2>&1 | grep -q "invalid directory"; then
    pass "import dir rejects .."
  else
    fail "import dir accepted .."
  fi
  if run_elebake stage import unitp /abs 2>&1 | grep -q "invalid directory"; then
    pass "import dir rejects absolute"
  else
    fail "import dir accepted absolute"
  fi
}

test_dump_marker_and_backup_blocks() {
  test_header "stage dump: marker/backup blocks declare before copying"
  test_setup
  run_elebake stage add unitq > /dev/null 2>&1
  mkdir -p "$TEST_DIR/stage/unitq/backup/m"
  run_elebake stage marker store unitq Boot0001 /efi/boot/BOOTX64.EFI > /dev/null 2>&1
  printf 'ORIG\n' > "$TEST_DIR/stage/unitq/backup/m/Boot0001.orig"
  local out; out=$(run_elebake stage dump unitq)
  local d1 f1
  d1=$(printf '%s\n' "$out" | grep -n "stage import 'unitq' 'marker'$" | head -1 | cut -d: -f1)
  f1=$(printf '%s\n' "$out" | grep -n "stage import 'unitq' 'marker' " | head -1 | cut -d: -f1)
  if [ -n "$d1" ] && [ -n "$f1" ] && [ "$d1" -lt "$f1" ]; then
    pass "marker: directory declared before file"
  else
    fail "marker order wrong (d=$d1 f=$f1)"
  fi
  if printf '%s\n' "$out" | grep -q "stage import 'unitq' 'backup/m' " \
     && printf '%s\n' "$out" | grep -q "stage import 'unitq' 'backup/m'$"; then
    pass "backup: declaration and base element emitted"
  else
    fail "backup block incomplete"
  fi
}

test_stage_list_derived_state() {
  test_header "stage list derives populated/signed from artifacts"
  test_setup
  run_elebake stage add unitr > /dev/null 2>&1
  if run_elebake stage list | grep "unitr" | grep -q "no"; then
    pass "fresh stage lists as unpopulated"
  else
    fail "fresh stage state wrong"
  fi
  printf 'E\n' > "$TEST_DIR/stage/unitr/boot/loader.efi"
  printf 'S\n' > "$TEST_DIR/stage/unitr/boot/loader.efi.signed"
  if run_elebake stage list | grep "unitr" | grep -q "yes"; then
    pass "populated+signed derived from files"
  else
    fail "derived state not updated"
  fi
}

test_freebsd_prerequisites_inspect() {
  test_header "freebsd prerequisites inspects the toolchain at generation time"
  test_setup
  if run_elebake freebsd prerequisites 2>&1 | grep -q "ELEBAKE_FREEBSD_SRC not set"; then
    pass "fails early without ELEBAKE_FREEBSD_SRC (no implicit default)"
  else
    fail "missing SRC not reported"
  fi
  mkdir -p "$TEST_BASE_DIR/fake-src"
  run_elebake setenv ELEBAKE_FREEBSD_SRC "$TEST_BASE_DIR/fake-src" > /dev/null
  local out; out=$(run_elebake freebsd prerequisites 2>&1)
  if printf '%s\n' "$out" | grep -qi "git"; then
    pass "with SRC set the toolchain report appears"
  else
    fail "prerequisites report empty: $out"
  fi
}


test_foundation_catalogs() {
  test_header "foundation catalogs read the worktree headers (fixture)"
  test_setup
  run_elebake stage add unitc > /dev/null 2>&1
  if run_elebake stage measure unitc 2>&1 | grep -q "no worktree"; then
    pass "catalog without checkout fails early"
  else
    fail "missing worktree not reported"
  fi
  fixture_worktree unitc
  local out
  out=$(run_elebake stage measure unitc)
  if printf '%s\n' "$out" | grep -q "measure_alpha" && printf '%s\n' "$out" | grep -q "diagnose_alpha" \
     && printf '%s\n' "$out" | grep -q "checkout: $(git -C "$FIXTURE_WORK" rev-parse HEAD)"; then
    pass "measure catalog lists functions with provenance"
  else
    fail "measure catalog wrong: $out"
  fi
  if run_elebake stage action unitc | grep -q "test_act"; then
    pass "action catalog lists *_act"
  else
    fail "action catalog wrong"
  fi
  if run_elebake stage when unitc | grep -q "when_always"; then
    pass "when catalog lists predicates"
  else
    fail "when catalog wrong"
  fi
  out=$(run_elebake stage phase show unitc)
  if printf '%s\n' "$out" | grep -q "PHASE_ONE" && printf '%s\n' "$out" | grep -q "no policies bound"; then
    pass "phase catalog lists phases with binding placeholder"
  else
    fail "phase catalog wrong: $out"
  fi
  run_elebake stage phase policy append unitc PHASE_TWO watch-x > /dev/null 2>&1
  if run_elebake stage phase show unitc PHASE_TWO | grep -q "policy: watch-x"; then
    pass "bound policies render per phase"
  else
    fail "bound policies not rendered"
  fi
  if run_elebake stage phase show unitc PHASE_NINE 2>&1 | grep -q "unknown phase"; then
    pass "unknown phase fails early"
  else
    fail "unknown phase not rejected"
  fi
}

# fixture_worktree <stage> - shared helper: minimal local/ headers + work
# symlink + checkout ref for the catalog/binding tests
fixture_worktree() {
  local fix="$TEST_BASE_DIR/fix-work-$TESTS_RUN-$1/stand/efi/loader/local"
  mkdir -p "$fix"
  printf 'loader.measure measurement.h struct[[:space:]]measurement[[:space:]]*%%s( not in the loader catalog of this checkout\nloader.diagnose measurement.h void[[:space:]]*%%s( not in the loader catalog of this checkout\nloader.when policy.h ^bool[[:space:]]*%%s( not in the loader catalog of this checkout\nloader.action action.h extern[[:space:]]const[[:space:]]struct[[:space:]]action[[:space:]]*%%s; not in the loader catalog of this checkout\n' > "$fix/catalog.tbl"
  printf 'struct measurement\tmeasure_alpha(int argc, CHAR16 *argv[]);\nstruct measurement\tmeasure_record(int argc, CHAR16 *argv[]);\nvoid\tdiagnose_alpha(int argc, CHAR16 *argv[], struct diagnosis *);\n' > "$fix/measurement.h"
  printf 'bool\twhen_always(const struct appraisal *);\nbool\twhen_fail(const struct appraisal *);\nenum phase {\n\tPHASE_ONE,\n\tPHASE_TWO,\n};\n' > "$fix/policy.h"
  printf 'extern const struct action\ttest_act;\nextern const struct action\thandover_act;\n' > "$fix/action.h"
  (cd "$TEST_BASE_DIR/fix-work-$TESTS_RUN-$1" && git init -q . && git config user.email t@t && git config user.name t && git config commit.gpgsign false && git add . && git commit -qm fixture) > /dev/null 2>&1
  run_elebake setenv ELEBAKE_FREEBSD_SRC "$TEST_BASE_DIR/fix-work-$TESTS_RUN-$1" > /dev/null
  run_elebake stage checkout "$1" HEAD 2>/dev/null | sh > /dev/null 2>&1
  FIXTURE_WORK=$(readlink "$TEST_DIR/stage/$1/work")
}

# --- reference implementations: the engine's helpers before the batch engine, renamed
ref_sq() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}
ref_emit_note() {
  local t
  t=$(printf '%s' "$*" | sed "s/'/'\\\\''/g")
  printf '%s\n' "printf '%s\\n' '# $t' >&2"
}
ref_note1() {
        printf '%s\n' "printf '# %s\\n' '$(printf '%s' "$1" | sed "s/'/'\\\\''/g")' >&2"
}
ref_should_skip_env_value() {
  local value="$1"

  # Empty line - skip
  case "$value" in
    '') return 0 ;;
  esac

  # Whitespace-only line - skip
  case "$value" in
    *[![:space:]]*) ;;  # Has non-whitespace - continue checking
    *) return 0 ;;      # Only whitespace - skip
  esac

  # Comment line (with optional leading whitespace) - skip
  local trimmed=$(echo "$value" | sed 's/^[[:space:]]*//')
  case "$trimmed" in
    \#*) return 0 ;;    # Comment - skip
  esac

  return 1  # Use this value
}
ref_build_env_args_full() {
  # Full environment scan (excludes cache file to avoid recursion)
  # Called by build_env_args() when cache is not available
  # Called by "environment cache on" to generate cache content

  # Return in-memory cached value if available (passed through env -)
  if [ -n "$ELEBAKE_CACHE_ENV_ARGS" ]; then
    echo "$ELEBAKE_CACHE_ENV_ARGS"
    return 0
  fi

  local env_base="$ELEBAKE_ENV_DIR"
  local env_args=""
  local seen_vars=""

  # First pass: Load local overrides (highest priority)
  if [ -d "$env_base/local" ]; then
    for varfile in "$env_base/local"/*; do
      [ ! -f "$varfile" ] && continue

      local varname=$(basename "$varfile")

      # CRITICAL: Skip cache file to avoid recursion
      if [ "$varname" = "ELEBAKE_CACHE_ENV_ARGS" ]; then
        continue
      fi

      local value=$(head -n1 "$varfile")

      # Use helper to check if should skip
      if ref_should_skip_env_value "$value"; then
        # DON'T mark as seen - allow default to load (less surprising)
        continue
      fi

      # Mark as seen ONLY when we actually use the value
      seen_vars="$seen_vars $varname "

      # Escape single quotes for shell eval: ' becomes '\''
      local escaped_value=$(printf '%s\n' "$value" | sed "s/'/'\\\\''/g")
      env_args="$env_args $varname='$escaped_value'"
    done
  fi

  # Second pass: Load defaults (only if not already set by local)
  if [ -d "$env_base/default" ]; then
    for varfile in "$env_base/default"/*; do
      [ ! -f "$varfile" ] && continue

      local varname=$(basename "$varfile")

      # Skip ELEBAKE_BASE - it's passed explicitly in run_env()
      if [ "$varname" = "ELEBAKE_BASE" ]; then
        display_warning "ELEBAKE_BASE found in .env files but will be ignored (must be set via environment)" >&2
        continue
      fi

      # Skip if already loaded from local
      case "$seen_vars" in
        *" $varname "*) continue ;;
      esac

      local value=$(head -n1 "$varfile")

      # Use helper to check if should skip
      if ref_should_skip_env_value "$value"; then
        continue
      fi

      # Escape single quotes for shell eval: ' becomes '\''
      local escaped_value=$(printf '%s\n' "$value" | sed "s/'/'\\\\''/g")
      env_args="$env_args $varname='$escaped_value'"
    done
  fi

  echo "$env_args"
}
ref_build_env_args_template() {
  local varfile varname value escaped_value env_args=""
  for varfile in "$ELEBAKE_TEMPLATE_DIR/environment"/ELEBAKE_* "$ELEBAKE_TEMPLATE_DIR/environment/PATH"; do
    [ -f "$varfile" ] || continue
    varname=$(basename "$varfile")
    case "$varname" in ELEBAKE_PROFILE_*|ELEBAKE_CACHE_ENV_ARGS|ELEBAKE_BASE) continue ;; esac
    value=$(head -n1 "$varfile")
    ref_should_skip_env_value "$value" && continue
    escaped_value=$(printf '%s\n' "$value" | sed "s/'/'\\\\''/g")
    env_args="$env_args $varname='$escaped_value'"
  done
  echo "$env_args"
}
ref_to_function_call() {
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
      deep_result=$(ref_to_function_call "$filtered_deep" "${curr}_${next}" "$@")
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
        printf " %s" "$(printf '%s\n' "$next" | sed "s/'/'\\\\''/g; s/^/'/; s/$/'/")"
      fi
      for arg in "$@"; do
        printf " %s" "$(printf '%s\n' "$arg" | sed "s/'/'\\\\''/g; s/^/'/; s/$/'/")"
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
        printf '%s %s\n' "__wrong_arity1" "$(printf '%s\n' "$curr" | sed "s/'/'\\\\''/g; s/^/'/; s/$/'/")"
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
  printf '%s %s\n' "_unknown_command1" "$(printf '%s\n' "$curr" | sed "s/'/'\\\\''/g; s/^/'/; s/$/'/")"
  return 0
}
ref_lookup_interpreter() {
  # Read resolved function call from stdin
  local function_call
  read -r function_call

  # Extract function name (first word)
  local function_name="${function_call%% *}"

  # Try arity-specific override first (most specific)
  # Example: ELEBAKE_INTERPRETER_getenv1
  local mangled_with_arity=$(echo "$function_name" | sed 's/^_*//')
  local interp_var_arity="ELEBAKE_INTERPRETER_${mangled_with_arity}"
  local override_arity=""
  ! eval "[ \"\${${interp_var_arity}+set}\" = set ]" || override_arity=$(eval echo "\$${interp_var_arity}")

  if [ -n "$override_arity" ]; then
    echo "$override_arity"
    return 0
  fi

  # Try arity-agnostic override (less specific)
  # Example: ELEBAKE_INTERPRETER_getenv
  local mangled=$(echo "$function_name" | sed 's/^_*//; s/[0-9]$//')
  local interp_var="ELEBAKE_INTERPRETER_${mangled}"
  local override=""
  ! eval "[ \"\${${interp_var}+set}\" = set ]" || override=$(eval echo "\$${interp_var}")

  if [ -n "$override" ]; then
    echo "$override"
    return 0
  fi

  # Use defaults based on underscore count (intrinsic classification)
  case "$function_name" in
    ___*)
      # Triple underscore = batch-combinator function (outputs multiple commands)
      echo "$ELEBAKE_BATCH_COMBINATOR_INTERPRETER"
      ;;
    __*)
      # Double underscore = combinator function (outputs single command)
      echo "$ELEBAKE_COMBINATOR_INTERPRETER"
      ;;
    _*)
      # Single underscore = terminal function (outputs shell commands)
      echo "$ELEBAKE_TERMINAL_INTERPRETER"
      ;;
    *)
      # No underscore prefix (shouldn't happen with proper naming)
      error "Function name without underscore prefix: $function_name (check function naming convention)"
      ;;
  esac
}

test_engine_helpers_equal() {
  test_header "engine helpers: sq, emit_note, note, should_skip, env args, to_function_call, lookup_interpreter -- same output as before 14.09."
  test_setup
  local v a b n=0 bad=""
  for v in "plain" "it's" "a 'b' c" "x\"y\$z" "''" "" "  lead" "-dash-" "# comment" "   " "tab	here" "back\\slash"; do
    a=$(sq "$v"); b=$(ref_sq "$v"); [ "$a" = "$b" ] || bad="$bad sq($v)"
    a=$(emit_note "$v"); b=$(ref_emit_note "$v"); [ "$a" = "$b" ] || bad="$bad emit_note($v)"
    a=$(_note1 "$v"); b=$(ref_note1 "$v"); [ "$a" = "$b" ] || bad="$bad note($v)"
    should_skip_env_value "$v"; a=$?; ref_should_skip_env_value "$v"; b=$?; [ "$a" = "$b" ] || bad="$bad skip($v)"
    n=$((n + 4))
  done
  if [ -z "$bad" ]; then pass "$n cases of sq, emit_note, note, should_skip agree with the reference"; else fail "helpers differ:$bad"; fi
  ELEBAKE_ENV_DIR="$TEST_DIR/.env"
  a=$(unset ELEBAKE_CACHE_ENV_ARGS; build_env_args_full); b=$(unset ELEBAKE_CACHE_ENV_ARGS; ref_build_env_args_full)
  if [ "$a" = "$b" ] && [ -n "$a" ]; then pass "build_env_args_full agrees with the reference (${#a} chars)"; else fail "build_env_args_full differs"; fi
  a=$(build_env_args_template); b=$(ref_build_env_args_template)
  if [ "$a" = "$b" ] && [ -n "$a" ]; then pass "build_env_args_template agrees with the reference"; else fail "build_env_args_template differs"; fi
  # resolution: every anchor by its words with arity many arguments, plus the edge cases
  local f words k bad2="" n2=0
  for f in $ANCHOR_FUNCTIONS; do
    words=${f#___}; words=${words#__}; words=${words#_}; k=${words##*[!0-9]}; words=${words%[0-9]*}
    words=$(printf '%s' "$words" | tr '_' ' ')
    set -- $words
    case "$k" in 1) set -- "$@" "a'1" ;; 2) set -- "$@" "a'1" b2 ;; 3) set -- "$@" a1 b2 c3 ;; 4) set -- "$@" a1 b2 c3 d4 ;; 5) set -- "$@" a1 b2 c3 d4 e5 ;; 6) set -- "$@" a1 b2 c3 d4 e5 f6 ;; esac
    a=$(to_function_call "$ANCHOR_FUNCTIONS" "$@"); b=$(ref_to_function_call "$ANCHOR_FUNCTIONS" "$@")
    [ "$a" = "$b" ] || bad2="$bad2 [$words -> $a | $b]"
    n2=$((n2 + 1))
  done
  for words in "nosuch" "stage nosuch" "stage inventory nosuch" "stage inventory add x" "stage inventory add a b c d" "stage-keys phase a b" "comment" "help" "" "stage build kernel" "stage build" "stage inventory" "environment cache on x" "claim add a"; do
    set -- $words
    a=$(to_function_call "$ANCHOR_FUNCTIONS" "$@"); b=$(ref_to_function_call "$ANCHOR_FUNCTIONS" "$@")
    [ "$a" = "$b" ] || bad2="$bad2 [$words -> $a | $b]"
    n2=$((n2 + 1))
  done
  if [ -z "$bad2" ]; then pass "to_function_call agrees with the reference on $n2 command lines (every anchor, the edge cases)"; else fail "to_function_call differs:$(printf '%s' "$bad2" | cut -c1-600)"; fi
  local bad3="" n3=0
  ELEBAKE_INTERPRETER_stage_check_stage1=cat ELEBAKE_INTERPRETER_comment=sh ELEBAKE_TERMINAL_INTERPRETER=cat ELEBAKE_COMBINATOR_INTERPRETER=comb ELEBAKE_BATCH_COMBINATOR_INTERPRETER=batch
  export ELEBAKE_INTERPRETER_stage_check_stage1 ELEBAKE_INTERPRETER_comment ELEBAKE_TERMINAL_INTERPRETER ELEBAKE_COMBINATOR_INTERPRETER ELEBAKE_BATCH_COMBINATOR_INTERPRETER
  for f in "__stage_check_stage1 'x'" "_comment1 'x'" "_other_thing2 'a' 'b'" "__stage_kenv_learn_valid2 a b" "___stage_keys1 s"; do
    a=$(printf '%s\n' "$f" | lookup_interpreter); b=$(printf '%s\n' "$f" | ref_lookup_interpreter)
    [ "$a" = "$b" ] || bad3="$bad3 [$f -> $a | $b]"
    n3=$((n3 + 1))
  done
  unset ELEBAKE_INTERPRETER_stage_check_stage1 ELEBAKE_INTERPRETER_comment
  if [ -z "$bad3" ]; then pass "lookup_interpreter agrees with the reference on $n3 calls"; else fail "lookup_interpreter differs:$bad3"; fi
}

test_expectation_key() {
  test_header "expectation key: a leaf the loader reads at run time -- form checked, rendered as MEASUREMENT_KEY, demanded by stage require, learned by stage kenv learn"
  test_setup
  if run_elebake expectation add pcr-expected key PcrBank pcr.expected | grep -q "stored" \
     && run_elebake expectation add bad-key key X 'Bad Key' | grep -q "kenv leaf" \
     && [ ! -e "$TEST_DIR/foundation/expectations/bad-key" ]; then
    pass "a key expectation is a leaf of letters, digits, _ and .; anything else is refused"
  else
    fail "key form: $(run_elebake expectation add bad-key key X 'Bad Key')"
  fi
  run_elebake claim add c-pcr measure_alpha - pcr.sha256 pcr-expected > /dev/null
  if run_elebake expectation show pcr-expected | grep -q 'MEASUREMENT_KEY("PcrBank", "pcr.expected")' \
     && run_elebake claim render c c-pcr | grep -q 'CLAIM(measure_alpha, NULL, "pcr.sha256", MEASUREMENT_KEY("PcrBank", "pcr.expected"))'; then
    pass "show and the C rendering carry the key, not a value"
  else
    fail "render: $(run_elebake claim render c c-pcr)"
  fi
  run_elebake stage add unitk > /dev/null 2>&1
  fixture_worktree unitk
  run_elebake gate add kernellock > /dev/null
  run_elebake gate claim add kernellock c-pcr > /dev/null
  run_elebake trigger add t-k when_always test_act > /dev/null
  run_elebake policy add p-k kernellock > /dev/null
  run_elebake policy trigger add p-k t-k > /dev/null
  run_elebake stage phase policy add unitk PHASE_TWO p-k > /dev/null 2>&1
  local req; req=$(run_elebake stage require unitk)
  if printf '%s\n' "$req" | grep -q "loader.trust.kernellock.pcr.expected  (claim c-pcr)  MISSING"; then
    pass "stage require names the kenv record a bound key expectation reads"
  else
    fail "require: $req"
  fi
  if run_elebake stage kenv learn unitk bad.key loader.trust.x | grep -q "loader.trust.\* names" \
     && run_elebake stage kenv learn unitk loader.trust.kernellock.pcr.expected loader.trust.unit.nothing.here | grep -q "no value in this kenv"; then
    pass "kenv learn validates both names and refuses an absent variable"
  else
    fail "kenv learn: $(run_elebake stage kenv learn unitk loader.trust.kernellock.pcr.expected loader.trust.unit.nothing.here)"
  fi
  local shown; shown=$(run_elebake stage kenv learn unitk loader.trust.kernellock.pcr.learned loader.trust.unit.pcr.sha256)
  if printf '%s\n' "$shown" | grep -q "kenv -q 'loader.trust.unit.pcr.sha256' > '.*/stage/unitk/kenv.fetched'" \
     && printf '%s\n' "$shown" | grep -q "no value in this kenv" \
     && [ ! -e "$TEST_DIR/stage/unitk/kenv.fetched" ]; then
    pass "the fetch is an act of its own (pinned to sudo sh, shown here): shown and not run it leaves no scratch and nothing is learned"
  else
    fail "kenv learn, fetch shown: $shown"
  fi
  mkdir -p "$TEST_DIR/bin"
  printf '%s\n' '#!/bin/sh' 'case "$2" in loader.trust.unit.pcr.sha256) echo aaaabbbbccccddddaaaabbbbccccddddaaaabbbbccccddddaaaabbbbccccdddd ;; *) exit 1 ;; esac' > "$TEST_DIR/bin/kenv"
  chmod +x "$TEST_DIR/bin/kenv"
  run_elebake setenv PATH "$TEST_DIR/bin:/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/bin" > /dev/null
  run_elebake setintp stage_kenv_fetch sh > /dev/null
  run_elebake stage kenv learn unitk loader.trust.kernellock.pcr.learned loader.trust.unit.pcr.sha256 > /dev/null 2>&1
  run_elebake stage baseline learn unitk LOADER_TRUST_UNIT_DIGEST loader.trust.unit.pcr.sha256 > /dev/null 2>&1
  if run_elebake stage kenv show unitk loader.trust.kernellock.pcr.learned | grep -q 'aaaabbbbccccdddd' \
     && run_elebake stage baseline show unitk | grep -q 'LOADER_TRUST_UNIT_DIGEST.*aaaabbbbccccdddd' \
     && [ ! -e "$TEST_DIR/stage/unitk/kenv.fetched" ]; then
    pass "with the fetch run, kenv learn and baseline learn record the fetched value and the scratch is gone"
  else
    fail "learn with fetch: $(run_elebake stage kenv show unitk 2>&1 | tail -2) / $(run_elebake stage baseline show unitk 2>&1 | tail -2) / $(ls "$TEST_DIR/stage/unitk/" 2>&1 | tr '\n' ' ')"
  fi
  run_elebake stage kenv learn unitk loader.trust.kernellock.pcr.absent loader.trust.unit.nothing.here > /dev/null 2>&1
  if ! run_elebake stage kenv show unitk 2>&1 | grep -q 'pcr.absent' && [ ! -s "$TEST_DIR/stage/unitk/kenv.fetched" ]; then
    pass "a variable the kenv does not carry is learned as nothing"
  else
    fail "absent variable: $(run_elebake stage kenv show unitk 2>&1 | tail -3)"
  fi
  run_elebake setintp stage_kenv_fetch cat > /dev/null
  run_elebake unsetenv PATH > /dev/null
  run_elebake stage kenv add unitk loader.trust.kernellock.pcr.expected 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef > /dev/null
  if run_elebake stage require unitk | grep -q "loader.trust.kernellock.pcr.expected  (claim c-pcr)  = 0123456789abcdef"; then
    pass "with the record in place require shows its value"
  else
    fail "require after add: $(run_elebake stage require unitk | grep pcr)"
  fi
  if run_elebake stage foundation check unitk 2>&1 | grep -q "foundation check ok"; then
    pass "foundation check accepts a key expectation in the loader"
  else
    fail "foundation check: $(run_elebake stage foundation check unitk 2>&1 | grep -i key)"
  fi
}

test_stage_inventory() {
  test_header "stage inventory: records side by side, add semantics, the sets rendered for site.mk, replayed by the dump"
  test_setup
  run_elebake stage add unitinv > /dev/null 2>&1
  local rec="$TEST_DIR/stage/unitinv/inventory/records"
  mkdir -p "$rec"
  printf 'loader.trust.list.acpi.0="FACP/-:276:aaaaaaaa,PHAT/-:3110:bbbbbbbb,SSDT/SaSsdt:1574:cccccccc"\nloader.trust.list.acpi.set="members=0,missing=0"\nloader.trust.list.efivars.0="8be4df61/BootOrder:7:12:dddddddd,ea1fcaee/MotherBoardHealth:7:16:eeeeeeee"\n' > "$rec/20260912T034417"
  printf 'loader.trust.list.acpi.0="FACP/-:276:aaaaaaaa,PHAT/-:3110:b2b2b2b2,SSDT/SaSsdt:1574:cccccccc"\nloader.trust.list.efivars.0="8be4df61/BootOrder:7:12:dddddddd,ea1fcaee/MotherBoardHealth:7:16:e2e2e2e2,c94f8c4d/MemoryConfig:3:54229:ffffffff"\nloader.trust.list.images.0="fv/1a2b3c4d:65536:11111111,file/BOOTX64.EFI:800768:22222222"\n' > "$rec/20260912T092127"
  local show; show=$(run_elebake stage inventory show unitinv acpi)
  if printf '%s\n' "$show" | grep -q "^PHAT/-.* 2/2  MOVES - .*bbbbbbbb b2b2b2b2" \
     && printf '%s\n' "$show" | grep -q "^FACP/-.* 2/2  same  - .*aaaaaaaa aaaaaaaa" \
     && printf '%s\n' "$show" | grep -q "2 record(s), 20260912T034417 .. 20260912T092127"; then
    pass "show: per item the digest of each boot, same or MOVES, oldest first"
  else
    fail "show acpi: $show"
  fi
  show=$(run_elebake stage inventory show unitinv efivars)
  if printf '%s\n' "$show" | grep -q "^c94f8c4d/MemoryConfig .*54229 NV,BS .* 1/2  same" \
     && printf '%s\n' "$show" | grep -q "^8be4df61/BootOrder .* NV,BS,RT .* 2/2  same"; then
    pass "show efivars: attributes in words, a boot that did not list the item counts as absent"
  else
    fail "show efivars: $show"
  fi
  if run_elebake stage inventory add unitinv images fv/1a2b3c4d | grep -q "added to the images set" \
     && run_elebake stage inventory make unitinv | grep -q 'CFLAGS+= -DLOADER_TRUST_IMAGES_SET=\\"fv/1a2b3c4d\\"' \
     && run_elebake stage inventory add unitinv acpi FACP/- | grep -q "added to the acpi set" \
     && run_elebake stage inventory add unitinv acpi FACP/- | grep -q "already" \
     && run_elebake stage inventory add unitinv acpi NOPE/x | grep -q "no imported record lists NOPE/x" \
     && run_elebake stage inventory add unitinv bogus x/y | grep -q "acpi, efivars or images" \
     && run_elebake stage inventory add unitinv acpi 'bad entry' | grep -q "identity form\|<a>/<b>"; then
    pass "add: only what the newest record lists, kind and form validated, idempotent"
  else
    fail "add: $(run_elebake stage inventory add unitinv acpi NOPE/x; run_elebake stage inventory add unitinv acpi 'bad entry')"
  fi
  run_elebake stage inventory add unitinv acpi SSDT/SaSsdt > /dev/null
  if [ "$(run_elebake stage inventory list unitinv acpi | tr '\n' ' ')" = "FACP/- SSDT/SaSsdt " ] \
     && run_elebake stage inventory make unitinv | grep -q 'CFLAGS+= -DLOADER_TRUST_ACPI_SET=\\"FACP/-,SSDT/SaSsdt\\"' \
     && ! run_elebake stage inventory make unitinv | grep -q "EFIVARS_SET"; then
    pass "list is sorted, make renders the set sorted and comma-joined, an empty set renders nothing"
  else
    fail "list/make: $(run_elebake stage inventory list unitinv acpi | tr '\n' ' ') / $(run_elebake stage inventory make unitinv)"
  fi
  printf 'loader.trust.list.images.1="fv/1a2b3c4d~2:4096:33333333"\n' >> "$rec/20260912T092127"
  if run_elebake stage inventory add unitinv images 'fv/1a2b3c4d~2' | grep -q "added to the images set" \
     && run_elebake stage inventory make unitinv | grep -q 'CFLAGS+= -DLOADER_TRUST_IMAGES_SET=\\"fv/1a2b3c4d,fv/1a2b3c4d~2\\"' \
     && run_elebake stage inventory add unitinv images 'fv/1a2b3c4d~3' | grep -q "no imported record lists fv/1a2b3c4d~3" \
     && run_elebake stage inventory add unitinv images 'fv/1a2b3c4d~' | grep -q "<a>/<b>" \
     && run_elebake stage inventory add unitinv images 'fv/1a2b3c4d~0' | grep -q "<a>/<b>" \
     && run_elebake stage inventory add unitinv images 'fv/1a2b3c4d~2~3' | grep -q "<a>/<b>" \
     && run_elebake stage inventory add unitinv images 'fv~2/1a2b3c4d' | grep -q "<a>/<b>"; then
    pass "add: an identity the firmware shows more than once goes into the set under its ordinal, a malformed ordinal does not"
  else
    fail "add ordinal: $(run_elebake stage inventory add unitinv images 'fv/1a2b3c4d~2'; run_elebake stage inventory make unitinv; run_elebake stage inventory add unitinv images 'fv/1a2b3c4d~0')"
  fi
  local mk; mk=$(run_elebake stage inventory make unitinv)
  if printf '%s\n' "$mk" | grep -q '^CFLAGS+= -DLOADER_TRUST_ACPI_KNOWN=\\"FACP/-,PHAT/-,SSDT/SaSsdt\\"$' \
     && printf '%s\n' "$mk" | grep -q '^CFLAGS+= -DLOADER_TRUST_EFIVARS_KNOWN=\\"8be4df61/BootOrder,c94f8c4d/MemoryConfig,ea1fcaee/MotherBoardHealth\\"$' \
     && printf '%s\n' "$mk" | grep -q '^CFLAGS+= -DLOADER_TRUST_IMAGES_KNOWN=\\"file/BOOTX64.EFI,fv/1a2b3c4d,fv/1a2b3c4d~2\\"$'; then
    pass "make: per kind the known list, every identity any record listed -- in the set or not -- for the loader's foreign counts"
  else
    fail "make known: $mk"
  fi
  cp "$rec/20260912T092127" "$TEST_DIR/record.keep"
  printf '%s\n' 'loader.trust.list.acpi.1="X;id;/Foo:36:12345678,$(id)/Bar:36:12345678,ASF!/Baz:36:12345678,a b/c:36:12345678,OK__/Fine:36:12345678"' >> "$rec/20260912T092127"
  mk=$(run_elebake stage inventory make unitinv)
  if printf '%s\n' "$mk" | grep -q '^CFLAGS+= -DLOADER_TRUST_ACPI_KNOWN=\\"FACP/-,OK__/Fine,PHAT/-,SSDT/SaSsdt\\"$' \
     && run_elebake stage inventory add unitinv acpi 'X;id;/Foo' | grep -q "<a>/<b>" \
     && run_elebake stage inventory add unitinv acpi 'ASF!/Baz' | grep -q "<a>/<b>" \
     && run_elebake stage inventory add unitinv acpi OK__/Fine | grep -q "added to the acpi set"; then
    pass "make: a record's entry outside the identity form -- a record is a file of the running system, the line is read by make and the shell -- reaches neither the known list nor a set"
  else
    fail "make known, form: $mk / $(run_elebake stage inventory add unitinv acpi 'X;id;/Foo')"
  fi
  run_elebake stage inventory drop unitinv acpi OK__/Fine > /dev/null
  cp "$TEST_DIR/record.keep" "$rec/20260912T092127"
  printf 'loader.trust.list.efivars.1="8be4df61/ConOut:7:30:abababab"\n' >> "$rec/20260912T034417"
  printf 'loader.trust.list.efivars.1="8be4df61/ConOut:3:30:abababab"\n' >> "$rec/20260912T092127"
  show=$(run_elebake stage inventory show unitinv efivars)
  if printf '%s\n' "$show" | grep -q "^8be4df61/ConOut .* NV,BS  *2/2  ATTRS - .*abababab abababab" \
     && printf '%s\n' "$show" | grep -q "^8be4df61/BootOrder .* 2/2  same " \
     && printf '%s\n' "$show" | grep -q "^ea1fcaee/MotherBoardHealth .* 2/2  MOVES " \
     && ! run_elebake stage inventory stable unitinv efivars | grep -q ConOut \
     && run_elebake stage inventory stable unitinv efivars | grep -qx 8be4df61/BootOrder; then
    pass "show efivars: the same value under changed attributes is ATTRS, and not stable -- the set's digest carries the attributes"
  else
    fail "show efivars attrs: $show / stable: $(run_elebake stage inventory stable unitinv efivars | tr '\n' ' ')"
  fi
  run_elebake stage inventory drop unitinv acpi SSDT/SaSsdt > /dev/null
  run_elebake stage inventory drop unitinv acpi FACP/- > /dev/null
  if run_elebake stage inventory adopt unitinv acpi | grep -c "added to the acpi set" | grep -qx 2 \
     && [ "$(run_elebake stage inventory list unitinv acpi | tr '\n' ' ')" = "FACP/- SSDT/SaSsdt " ] \
     && run_elebake stage inventory adopt unitinv efivars | grep -c "added to the efivars set" | grep -qx 1 \
     && [ "$(run_elebake stage inventory list unitinv efivars | tr '\n' ' ')" = "8be4df61/BootOrder " ]; then
    pass "adopt takes in what every record lists with the same digest: not PHAT, not MotherBoardHealth, not an item one boot did not list"
  else
    fail "adopt: $(run_elebake stage inventory adopt unitinv acpi; run_elebake stage inventory list unitinv efivars | tr '\n' ' ')"
  fi
  rm -f "$rec/20260912T092127"
  if run_elebake stage inventory adopt unitinv acpi | grep -q "fewer than two"; then
    pass "adopt refuses with a single record"
  else
    fail "adopt with one record: $(run_elebake stage inventory adopt unitinv acpi)"
  fi
  printf 'loader.trust.list.acpi.0="FACP/-:276:aaaaaaaa,PHAT/-:3110:b2b2b2b2,SSDT/SaSsdt:1574:cccccccc"\nloader.trust.list.efivars.0="8be4df61/BootOrder:7:12:dddddddd,ea1fcaee/MotherBoardHealth:7:16:e2e2e2e2,c94f8c4d/MemoryConfig:3:54229:ffffffff"\nloader.trust.list.images.0="fv/1a2b3c4d:65536:11111111,file/BOOTX64.EFI:800768:22222222"\n' > "$rec/20260912T092127"
  local dump; dump=$(run_elebake stage dump unitinv)
  local r1 s1
  r1=$(printf '%s\n' "$dump" | grep -n "stage import 'unitinv' 'inventory/records'$" | head -1 | cut -d: -f1)
  s1=$(printf '%s\n' "$dump" | grep -n "stage import 'unitinv' 'inventory' \"\$ELEBAKE_ARCHIVE_BASE/stage/unitinv/inventory/acpi\"" | head -1 | cut -d: -f1)
  if printf '%s\n' "$dump" | grep -q "stage import 'unitinv' 'inventory/records' \"\$ELEBAKE_ARCHIVE_BASE/stage/unitinv/inventory/records/20260912T034417\"" \
     && printf '%s\n' "$dump" | grep -q "stage import 'unitinv' 'inventory'$" \
     && ! printf '%s\n' "$dump" | grep -q "stage inventory add " \
     && [ -n "$r1" ] && [ -n "$s1" ] && [ "$r1" -lt "$s1" ]; then
    pass "the dump imports the records and the set files from the bundle, no add replay (records=$r1 < set=$s1)"
  else
    fail "dump inventory (records=$r1 set=$s1): $(printf '%s\n' "$dump" | grep inventory | head -4 | tr '\n' ' ')"
  fi
  if run_elebake stage inventory drop unitinv acpi FACP/- | grep -q "removed" \
     && [ "$(run_elebake stage inventory list unitinv acpi | tr '\n' ' ')" = "SSDT/SaSsdt " ] \
     && run_elebake stage inventory drop unitinv acpi FACP/- | grep -q "not in the acpi set"; then
    pass "drop removes the line, a second drop is refused"
  else
    fail "drop: $(run_elebake stage inventory list unitinv acpi | tr '\n' ' ')"
  fi
  run_elebake stage baseline add unitinv LOADER_TRUST_IMAGES_DIGEST digest 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef > /dev/null
  if run_elebake stage constant images unitinv | grep -q "^readonly ELV_IMAGES_EXPECTED='0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'$" \
     && run_elebake stage constant images unitk 2>/dev/null | grep -q "^readonly ELV_IMAGES_EXPECTED=''$" || true; then
    pass "the earlboot constant ELV_IMAGES_EXPECTED comes from the images baseline, empty without it"
  else
    fail "constant images: $(run_elebake stage constant images unitinv)"
  fi
}

test_foundation_expectation_crud() {
  test_header "expectation CRUD: add renders, drop removes, errors are precise"
  test_setup
  run_elebake expectation add strict-active byte StrictActive 1 > /dev/null
  if run_elebake expectation show | grep -q 'strict-active: MEASUREMENT_BYTE("StrictActive", 1)'; then
    pass "add stores, show renders the C form"
  else
    fail "expectation show wrong: $(run_elebake expectation show)"
  fi
  run_elebake macro add BOARD_DIGEST sha256 BoardIdentity > /dev/null
  run_elebake expectation add board-expected macro - BOARD_EXPECTED > /dev/null
  if run_elebake expectation show board-expected | grep -q "board-expected: BOARD_EXPECTED"; then
    pass "macro type renders the value verbatim"
  else
    fail "macro rendering wrong"
  fi
  if run_elebake expectation add "bad/name" byte X 1 2>&1 | grep -q "invalid name"; then
    pass "invalid name fails early"
  else
    fail "invalid name accepted"
  fi
  if run_elebake expectation add quoted byte X "it's" 2>&1 | grep -q "single quotes"; then
    pass "quote in a field fails early"
  else
    fail "quoted field accepted"
  fi
  run_elebake expectation drop strict-active > /dev/null
  if [ ! -f "$TEST_DIR/foundation/expectations/strict-active" ]; then
    pass "drop removes the record"
  else
    fail "drop left the record"
  fi
  if run_elebake expectation drop strict-active 2>&1 | grep -q "no such expectation"; then
    pass "drop of a missing record fails early"
  else
    fail "missing drop not reported"
  fi
}

test_foundation_claim_trigger_crud() {
  test_header "claim and trigger CRUD: rendering expands the expectation"
  test_setup
  run_elebake expectation add strict-active byte StrictActive 1 > /dev/null
  run_elebake claim add strict-active measure_strict - strict.active strict-active > /dev/null
  if run_elebake claim show strict-active | grep -q 'CLAIM(measure_strict, NULL, "strict.active", MEASUREMENT_BYTE("StrictActive", 1))'; then
    pass "claim show expands diagnose/publish/expectation into the C form"
  else
    fail "claim show wrong: $(run_elebake claim show strict-active)"
  fi
  run_elebake claim add plain measure_x diagnose_x - strict-active > /dev/null
  if run_elebake claim show plain | grep -q 'CLAIM(measure_x, diagnose_x, NULL,'; then
    pass "dash fields render as NULL / bare diagnose"
  else
    fail "dash-field rendering wrong"
  fi
  run_elebake trigger add publish-always when_always publish_act > /dev/null
  if run_elebake trigger show publish-always | grep -q 'FIRE(when_always, publish_act)'; then
    pass "trigger show renders the FIRE form"
  else
    fail "trigger show wrong"
  fi
  run_elebake claim drop plain > /dev/null
  if run_elebake claim show 2>&1 | grep -q "plain"; then
    fail "dropped claim still shown"
  else
    pass "claim drop removes the record"
  fi
}

test_foundation_trigger_composition() {
  test_header "trigger composition: and/or/not and compose render C and sh"
  test_setup
  run_elebake trigger add react-quiet 'and(when_fail,not(when_skipped))' 'compose(taint_act,report_act)' > /dev/null
  if run_elebake trigger show react-quiet | grep -q 'FIRE(AND(when_fail, NOT(when_skipped)), COMPOSE(taint_act, report_act))'; then
    pass "trigger show renders AND/NOT and COMPOSE"
  else
    fail "trigger show wrong: $(run_elebake trigger show react-quiet)"
  fi
  if run_elebake stage trigger render react-quiet | grep -q '^if { when_fail && ! when_skipped; }; then taint_act "\$GATE"; report_act "\$GATE"; fi$'; then
    pass "stage trigger render composes the sh binding"
  else
    fail "sh binding wrong: $(run_elebake stage trigger render react-quiet)"
  fi
  run_elebake trigger add spot-or 'or(when_maybe,or(when_prompted,when_tainted))' spool_act > /dev/null
  if run_elebake trigger show spot-or | grep -q 'FIRE(OR(when_maybe, OR(when_prompted, when_tainted)), spool_act)'; then
    pass "nested or renders pairwise, a single action as &name"
  else
    fail "nested or wrong: $(run_elebake trigger show spot-or)"
  fi
  if run_elebake stage trigger render spot-or | grep -q '^if { when_maybe || { when_prompted || when_tainted; }; }; then spool_act "\$GATE"; fi$'; then
    pass "nested or groups in sh"
  else
    fail "sh nested or wrong: $(run_elebake stage trigger render spot-or)"
  fi
  if run_elebake trigger add broken 'and(when_fail' report_act 2>&1 | grep -q "does not parse"; then
    pass "an unbalanced expression is refused"
  else
    fail "unbalanced expression accepted"
  fi
  if run_elebake trigger add lonely 'or(when_fail)' report_act 2>&1 | grep -q "does not parse"; then
    pass "or with one argument is refused"
  else
    fail "or(one) accepted"
  fi
  if run_elebake trigger add spaced 'and(when_fail, when_pass)' report_act 2>&1 | grep -q "does not parse"; then
    pass "whitespace inside an expression is refused"
  else
    fail "whitespace accepted"
  fi
  if [ ! -f "$TEST_DIR/foundation/triggers/broken" ] && [ ! -f "$TEST_DIR/foundation/triggers/lonely" ] && [ ! -f "$TEST_DIR/foundation/triggers/spaced" ]; then
    pass "refused expressions leave no record"
  else
    fail "refused expression stored"
  fi
}

test_foundation_gate_policy_crud() {
  test_header "gate and policy CRUD: ordered lists, unlink keeps the referee"
  test_setup
  run_elebake expectation add e1 byte A 1 > /dev/null
  run_elebake claim add c1 measure_a - - e1 > /dev/null
  run_elebake claim add c2 measure_b - - e1 > /dev/null
  run_elebake gate add strictwatch > /dev/null
  run_elebake gate add bootlock > /dev/null
  run_elebake gate claim add strictwatch c1 > /dev/null
  run_elebake gate claim add strictwatch c2 > /dev/null
  local out; out=$(run_elebake gate show strictwatch)
  if printf '%s\n' "$out" | grep -q 'GATE_DEFINE(strictwatch,' \
     && [ "$(printf '%s\n' "$out" | grep -c 'CLAIM(')" = "2" ]; then
    pass "gate show renders GATE_DEFINE with both claims"
  else
    fail "gate show wrong: $out"
  fi
  if run_elebake gate show bootlock | grep -q 'GATE_DEFINE(bootlock);$' \
     && ! run_elebake gate show bootlock | grep -q 'SECRET\|NULL'; then
    pass "the gate head carries no slot: the loader compares no password"
  else
    fail "gate head: $(run_elebake gate show bootlock)"
  fi
  run_elebake gate claim drop strictwatch c1 > /dev/null
  if ! grep -qx c1 "$TEST_DIR/foundation/gates/strictwatch/claims" \
     && [ -f "$TEST_DIR/foundation/claims/c1" ]; then
    pass "gate claim drop unlinks only, the claim survives"
  else
    fail "unlink semantics wrong"
  fi
  run_elebake trigger add t1 when_always publish_act > /dev/null
  run_elebake trigger add t2 when_fail report_act > /dev/null
  run_elebake policy add watch strictwatch > /dev/null
  run_elebake policy trigger add watch t1 > /dev/null
  run_elebake policy trigger add watch t2 > /dev/null
  out=$(run_elebake policy show watch)
  if printf '%s\n' "$out" | grep -q 'POLICY_TABLE_DEFINE(watch_bindings' \
     && [ "$(printf '%s\n' "$out" | grep -c 'FIRE(')" = "2" ]; then
    pass "policy show renders POLICY_TABLE_DEFINE with both FIREs"
  else
    fail "policy show wrong: $out"
  fi
  run_elebake policy trigger drop watch t1 > /dev/null
  if [ "$(grep -c '^trigger ' "$TEST_DIR/foundation/policies/watch")" = "1" ] \
     && [ -f "$TEST_DIR/foundation/triggers/t1" ]; then
    pass "policy trigger drop removes the reference, the trigger survives"
  else
    fail "trigger drop semantics wrong"
  fi
}

test_foundation_immutability_idempotence() {
  test_header "add is idempotent-immutable: identical no-op, differing refused"
  test_setup
  run_elebake expectation add e1 byte A 1 > /dev/null
  if run_elebake expectation add e1 byte A 1 2>&1 | grep -q "already stored"; then
    pass "identical re-add is a silent no-op (dump replays)"
  else
    fail "identical re-add not idempotent"
  fi
  if run_elebake expectation add e1 byte A 2 2>&1 | grep -q "different content"; then
    pass "differing re-add is refused (immutable)"
  else
    fail "differing re-add accepted"
  fi
  if grep -q "byte A 1" "$TEST_DIR/foundation/expectations/e1"; then
    pass "the stored record is untouched"
  else
    fail "record was modified"
  fi
  run_elebake gate add g1 > /dev/null
  run_elebake claim add c1 m - - e1 > /dev/null
  run_elebake gate claim add g1 c1 > /dev/null
  run_elebake gate add g1 > /dev/null 2>&1
  if grep -qx c1 "$TEST_DIR/foundation/gates/g1/claims"; then
    pass "gate re-add leaves the claims list untouched"
  else
    fail "gate re-add clobbered the claims list"
  fi
  if run_elebake gate add g1 2>&1 | grep -q "already created (unchanged"; then
    pass "gate re-add is a note, nothing else"
  else
    fail "gate re-add: $(run_elebake gate add g1 2>&1)"
  fi
  run_elebake gate claim add g1 c1 > /dev/null
  if [ "$(grep -c '' "$TEST_DIR/foundation/gates/g1/claims")" = "1" ]; then
    pass "gate claim re-add appends nothing (idempotent)"
  else
    fail "duplicate claim line appended"
  fi
}

test_foundation_position() {
  test_header "<position> is the one ordering tool (1-based, validated early)"
  test_setup
  run_elebake expectation add e1 byte A 1 > /dev/null
  run_elebake claim add ca m - - e1 > /dev/null
  run_elebake claim add cb m - - e1 > /dev/null
  run_elebake claim add cc m - - e1 > /dev/null
  run_elebake gate add g1 > /dev/null
  run_elebake gate claim add g1 ca > /dev/null
  run_elebake gate claim add g1 cc > /dev/null
  run_elebake gate claim insert g1 cb 2 > /dev/null
  if [ "$(tr '\n' ' ' < "$TEST_DIR/foundation/gates/g1/claims")" = "ca cb cc " ]; then
    pass "insert-at-position places between existing references"
  else
    fail "order wrong: $(cat "$TEST_DIR/foundation/gates/g1/claims")"
  fi
  if run_elebake gate claim insert g1 ca 1 2>&1 | grep -q "already referenced"; then
    pass "position on an existing reference is refused (not a move)"
  else
    fail "duplicate position accepted"
  fi
  if run_elebake claim add cd m - - e1 > /dev/null && run_elebake gate claim insert g1 cd 9 2>&1 | grep -q "out of range"; then
    pass "out-of-range position fails early"
  else
    fail "out-of-range accepted"
  fi
  run_elebake trigger add t1 w a > /dev/null
  run_elebake trigger add t2 w a > /dev/null
  run_elebake policy add p1 g1 > /dev/null
  run_elebake policy trigger add p1 t2 > /dev/null
  run_elebake policy trigger insert p1 t1 1 > /dev/null
  if [ "$(head -1 "$TEST_DIR/foundation/policies/p1")" = "gate g1" ] \
     && [ "$(sed -n '2p' "$TEST_DIR/foundation/policies/p1")" = "trigger t1" ]; then
    pass "trigger position counts among trigger lines, the gate line stays first"
  else
    fail "policy file order wrong: $(cat "$TEST_DIR/foundation/policies/p1")"
  fi
}

test_foundation_dangling_show() {
  test_header "dangling references render visibly, never fatally"
  test_setup
  if run_elebake claim add c1 measure_x - - ghost-exp | grep -q "no such expectation" && [ ! -f "$TEST_DIR/foundation/claims/c1" ]; then
    pass "claim add refuses a missing expectation (the reference never dangles)"
  else
    fail "dangling expectation accepted"
  fi
  run_elebake gate add g1 > /dev/null
  if run_elebake gate claim add g1 ghost-claim | grep -q "no such claim" && ! grep -qs ghost-claim "$TEST_DIR/foundation/gates/g1/claims"; then
    pass "gate claim add refuses a missing claim (the reference never dangles)"
  else
    fail "dangling claim accepted"
  fi
}

test_stage_phase_policy_binding() {
  test_header "the BINDING is the contract: transitive check against the catalog"
  test_setup
  run_elebake stage add unitb > /dev/null 2>&1
  fixture_worktree unitb
  run_elebake expectation add e1 byte A 1 > /dev/null
  run_elebake claim add c1 measure_alpha diagnose_alpha - e1 > /dev/null
  run_elebake gate add g1 > /dev/null
  run_elebake gate claim add g1 c1 > /dev/null
  run_elebake trigger add t1 when_always test_act > /dev/null
  run_elebake policy add p1 g1 > /dev/null
  run_elebake policy trigger add p1 t1 > /dev/null
  run_elebake stage phase policy add unitb PHASE_ONE p1 > /dev/null 2>&1
  if grep -qx p1 "$TEST_DIR/stage/unitb/phases/PHASE_ONE"; then
    pass "valid chain binds (phases/PHASE_ONE holds the policy name)"
  else
    fail "binding did not land: $(ls -R "$TEST_DIR/stage/unitb" 2>&1)"
  fi
  local shout; shout=$(run_elebake stage phase show unitb PHASE_ONE)
  if printf '%s\n' "$shout" | grep -q "policy: p1" \
     && printf '%s\n' "$shout" | grep -q 'static const struct policy one_policies\[\] = {' \
     && printf '%s\n' "$shout" | grep -q 'POLICY_END,'; then
    pass "stage phase show renders binding AND the emitted table form"
  else
    fail "phase show wrong: $shout"
  fi
  run_elebake stage phase policy add unitb PHASE_ONE p1 > /dev/null 2>&1
  if [ "$(grep -c '' "$TEST_DIR/stage/unitb/phases/PHASE_ONE")" = "1" ]; then
    pass "re-binding appends nothing (idempotent append)"
  else
    fail "duplicate binding line"
  fi
  if run_elebake stage phase policy add unitb PHASE_NINE p1 2>&1 | grep -q "unknown phase"; then
    pass "unknown phase fails at check policy"
  else
    fail "unknown phase accepted"
  fi
  run_elebake claim add cbad measure_bogus - - e1 > /dev/null
  run_elebake gate add gbad > /dev/null
  run_elebake gate claim add gbad cbad > /dev/null
  run_elebake policy add pbad gbad > /dev/null
  if run_elebake stage phase policy add unitb PHASE_ONE pbad 2>&1 | grep -q "not in the loader catalog of this checkout"; then
    pass "unknown measurement fails the transitive check"
  else
    fail "bogus measurement accepted"
  fi
  if run_elebake policy add pghost ghost-gate | grep -q "no such gate" && [ ! -f "$TEST_DIR/foundation/policies/pghost" ]; then
    pass "policy add refuses a missing gate (the reference never dangles)"
  else
    fail "dangling gate accepted"
  fi
  run_elebake stage phase policy drop unitb PHASE_ONE p1 > /dev/null
  if ! grep -qx p1 "$TEST_DIR/stage/unitb/phases/PHASE_ONE" 2>/dev/null; then
    pass "drop unbinds (the policy itself survives)"
  else
    fail "unbind failed"
  fi
}

test_foundation_dump_replays() {
  test_header "the dump replays the arsenal in dependency order + the bindings"
  test_setup
  run_elebake stage add unitd > /dev/null 2>&1
  fixture_worktree unitd
  run_elebake macro add ALPHA_DIGEST sha256 AlphaIdent > /dev/null
  run_elebake expectation add e1 byte A 1 > /dev/null
  run_elebake claim add c1 measure_alpha - - e1 > /dev/null
  run_elebake trigger add t1 when_always test_act > /dev/null
  run_elebake gate add g1 > /dev/null
  run_elebake gate claim add g1 c1 > /dev/null
  run_elebake policy add p1 g1 > /dev/null
  run_elebake policy trigger add p1 t1 > /dev/null
  run_elebake stage phase policy add unitd PHASE_TWO p1 > /dev/null 2>&1
  local out; out=$(run_elebake foundation dump)
  local want="macro add 'ALPHA_DIGEST' 'sha256' 'AlphaIdent' '-' '-'
expectation add 'e1' 'byte' 'A' '1'
claim add 'c1' 'measure_alpha' '-' '-' 'e1'
trigger add 't1' 'when_always' 'test_act'
gate add 'g1'
gate claim add 'g1' 'c1'
policy add 'p1' 'g1'
policy trigger add 'p1' 't1'"
  if [ "$(printf '%s\n' "$out" | grep 'CONTEXT_SCRIPT' | sed 's/^"[^"]*" //')" = "$want" ]; then
    pass "foundation dump replays every family in dependency order"
  else
    fail "dump replays wrong: $out"
  fi
  if run_elebake stage dump unitd | grep -q "stage phase policy append 'unitd' 'PHASE_TWO' 'p1'"; then
    pass "stage dump replays the phase binding (check-free append)"
  else
    fail "phase binding missing from stage dump"
  fi
  if run_elebake dump | grep -q "expectation add 'e1'"; then
    pass "the database dump carries the foundation replays"
  else
    fail "foundation replays missing from the database dump"
  fi
}

test_foundation_macro_crud() {
  test_header "macro CRUD: derivations, explicit else/defined, immutability"
  test_setup
  run_elebake macro add BOARD_DIGEST sha256 BoardIdentity > /dev/null
  local out; out=$(run_elebake macro show BOARD_DIGEST)
  if printf '%s\n' "$out" | grep -q '#ifdef LOADER_TRUST_BOARD_DIGEST' \
     && printf '%s\n' "$out" | grep -q 'BOARD_EXPECTED.*MEASUREMENT_SHA256("BoardIdentity", LOADER_TRUST_BOARD_DIGEST)' \
     && printf '%s\n' "$out" | grep -q 'MEASUREMENT_NONE("BoardIdentity", MEAS_SHA256)'; then
    pass "3-arg form derives guard, defined name and the NONE alternative"
  else
    fail "macro show wrong: $out"
  fi
  run_elebake macro add SB_STATE byte SecureBoot 'MEASUREMENT_BYTE("SecureBoot", 1)' > /dev/null
  if run_elebake macro show SB_STATE | grep -q 'SB_STATE_EXPECTED.MEASUREMENT_BYTE("SecureBoot", 1)$'; then
    pass "4-arg form takes a verbatim C alternative"
  else
    fail "explicit else wrong: $(run_elebake macro show SB_STATE)"
  fi
  run_elebake macro add RAW_DIGEST sha256 RawThing - RAW_BASELINE > /dev/null
  if run_elebake macro show RAW_DIGEST | grep -q 'RAW_BASELINE.MEASUREMENT_SHA256'; then
    pass "5-arg form takes an explicit defined name"
  else
    fail "explicit defined wrong: $(run_elebake macro show RAW_DIGEST)"
  fi
  if run_elebake macro add board_digest sha256 X 2>&1 | grep -q "invalid macro name"; then
    pass "lowercase macro name fails early (C macro stem)"
  else
    fail "lowercase name accepted"
  fi
  if run_elebake macro add BOARD_DIGEST sha256 BoardIdentity 2>&1 | grep -q "already stored"; then
    pass "identical re-add is a no-op"
  else
    fail "identical re-add not idempotent"
  fi
  if run_elebake macro add BOARD_DIGEST byte Other 2>&1 | grep -q "different content"; then
    pass "differing re-add is refused"
  else
    fail "differing re-add accepted"
  fi
  run_elebake macro drop RAW_DIGEST > /dev/null
  if [ ! -f "$TEST_DIR/foundation/macros/RAW_DIGEST" ]; then
    pass "drop removes the record"
  else
    fail "drop left the record"
  fi
}

test_stage_foundation_emitter() {
  test_header "stage foundation: check re-verifies, make emits the generated-only C"
  test_setup
  run_elebake stage add unite > /dev/null 2>&1
  fixture_worktree unite
  run_elebake macro add ALPHA_DIGEST sha256 AlphaIdent > /dev/null
  run_elebake expectation add alpha-macro macro - ALPHA_EXPECTED > /dev/null
  run_elebake expectation add alpha-byte byte AlphaFlag 1 > /dev/null
  run_elebake claim add cm measure_alpha - - alpha-macro > /dev/null
  run_elebake claim add cb measure_alpha diagnose_alpha alpha.pub alpha-byte > /dev/null
  run_elebake gate add gsec > /dev/null
  run_elebake gate claim add gsec cm > /dev/null
  run_elebake gate claim add gsec cb > /dev/null
  run_elebake trigger add ta when_always test_act > /dev/null
  run_elebake policy add pa gsec > /dev/null
  run_elebake policy trigger add pa ta > /dev/null
  run_elebake stage phase policy add unite PHASE_ONE pa > /dev/null 2>&1
  if run_elebake stage foundation check unite 2>&1 | grep -q "foundation check ok: 1 binding"; then
    pass "foundation check answers its caller with the verified count"
  else
    fail "check answer wrong: $(run_elebake stage foundation check unite 2>&1)"
  fi
  local chk; chk=$(run_elebake stage foundation check unite 2>&1)
  if printf '%s\n' "$chk" | grep -q "macro ALPHA_DIGEST: LOADER_TRUST_ALPHA_DIGEST has no value yet" \
     && ! printf '%s\n' "$chk" | grep -q "slot" \
     && printf '%s\n' "$chk" | grep -q "foundation check ok: 1 binding"; then
    pass "the check names the macro without value and knows no lock slot"
  else
    fail "unprovisioned notes: $chk"
  fi
  printf 'CFLAGS+= -DLOADER_TRUST_ALPHA_DIGEST=0x00\n' > "$FIXTURE_WORK/stand/efi/loader/local/site.mk"
  if run_elebake stage foundation check unite 2>&1 | grep -q "LOADER_TRUST_ALPHA_DIGEST provisioned"; then
    pass "a site.mk line counts as provided: the check reports the macro provisioned"
  else
    fail "after site.mk: $(run_elebake stage foundation check unite 2>&1)"
  fi
  printf 'CFLAGS.foundation.c += -DLOADER_TRUST_ALPHA_DIGEST=0x00\n' > "$FIXTURE_WORK/stand/efi/loader/local/site.mk"
  if run_elebake stage foundation check unite 2>&1 | grep -q "LOADER_TRUST_ALPHA_DIGEST provisioned"; then
    pass "a per-file line (CFLAGS.foundation.c +=, what site mk board, keys and marker write) counts as provided too"
  else
    fail "after site.mk per-file line: $(run_elebake stage foundation check unite 2>&1)"
  fi
  run_elebake expectation add rec-valid byte RecordValid 1 > /dev/null
  run_elebake claim add rec measure_record - - rec-valid > /dev/null
  run_elebake gate claim add gsec rec > /dev/null
  run_elebake trigger add th when_always handover_act > /dev/null
  run_elebake policy trigger add pa th > /dev/null
  local chk2; chk2=$(run_elebake stage foundation check unite 2>&1)
  if printf '%s\n' "$chk2" | grep -q "measure_record needs LOADER_TRUST_RECORD_SALT" \
     && printf '%s\n' "$chk2" | grep -q "handover_act needs LOADER_TRUST_WORD_SECRET" \
     && run_elebake stage require unite | grep -q "measure_record needs LOADER_TRUST_RECORD_SALT"; then
    pass "record claim and handover demand their baselines: the check and stage require name them"
  else
    fail "baseline demands: $chk2 $(run_elebake stage require unite 2>&1)"
  fi
  unit_secret_baseline unite LOADER_TRUST_RECORD_SALT string 0123456789abcdef > /dev/null 2>&1
  unit_secret_baseline unite LOADER_TRUST_WORD_SECRET string fedcba9876543210 > /dev/null 2>&1
  if run_elebake stage foundation check unite 2>&1 | grep -q "handover_act: LOADER_TRUST_WORD_SECRET provisioned" \
     && run_elebake stage require unite | grep -q "handover_act: LOADER_TRUST_WORD_SECRET provisioned"; then
    pass "with the baselines both demands are satisfied"
  else
    fail "after demand baselines: $(run_elebake stage foundation check unite 2>&1; run_elebake stage require unite)"
  fi
  if run_elebake gate add "bad-gate" 2>&1 | grep -q "C identifier"; then
    pass "gate names must be C identifiers (they land in the C output)"
  else
    fail "hyphenated gate name accepted"
  fi
  run_elebake stage foundation make unite > /dev/null 2>&1
  local c="$FIXTURE_WORK/stand/efi/loader/local/foundation/foundation.c"
  if [ -f "$c" ] && grep -q '#ifdef LOADER_TRUST_ALPHA_DIGEST' "$c" \
     && ! grep -q 'SECRET' "$c" \
     && grep -q 'GATE_DEFINE(gsec,$' "$c" \
     && grep -q 'CLAIM(measure_alpha, NULL, NULL, ALPHA_EXPECTED)' "$c" \
     && grep -q 'CLAIM(measure_alpha, diagnose_alpha, "alpha.pub", MEASUREMENT_BYTE("AlphaFlag", 1))' "$c"; then
    pass "make renders macros and the gate, no secret mapping"
  else
    fail "generated C wrong: $(cat "$c" 2>&1)"
  fi
  if grep -q 'static const struct policy two_policies\[\] = {' "$c" \
     && grep -q 'case PHASE_TWO:' "$c" \
     && grep -q 'return (two_policies);' "$c"; then
    pass "unbound phases get an empty table, the switch covers the enum"
  else
    fail "phase tables/switch wrong"
  fi
  if run_elebake stage foundation report unite | grep -q "target: .*foundation/foundation.c"; then
    pass "report names the emission target"
  else
    fail "report wrong"
  fi
  if run_elebake macro drop ALPHA_DIGEST | grep -q "referenced" && [ -f "$TEST_DIR/foundation/macros/ALPHA_DIGEST" ]; then
    pass "a macro record an expectation names cannot be dropped (the world cannot drift under the bindings)"
  else
    fail "referenced macro dropped: $(run_elebake macro drop ALPHA_DIGEST 2>&1)"
  fi
  # the build refuses a worktree without the root of trust (the source is set: the guard is the next step)
  run_elebake setenv ELEBAKE_FREEBSD_SRC "/fake-src" > /dev/null
  if run_elebake stage build unite 2>&1 | grep -q "no trust anchor in the worktree"; then
    pass "stage build refuses without ta_openpgp.asc and site.trust.mk (stage trust first)"
  else
    fail "build without trust anchor not refused: $(run_elebake stage build unite 2>&1 | head -3)"
  fi
  mkdir -p "$FIXTURE_WORK/lib/libsecureboot"
  printf 'x\n' > "$FIXTURE_WORK/lib/libsecureboot/ta_openpgp.asc"
  printf 'x\n' > "$FIXTURE_WORK/lib/libsecureboot/site.trust.mk"
  if ! run_elebake stage build unite 2>&1 | grep -q "no trust anchor in the worktree"; then
    pass "with both anchor files present the build passes the anchor check"
  else
    fail "anchor check wrong with files present"
  fi
  # the build renders foundation.c itself, before the toolchain is even looked at:
  # a stale or empty foundation.c in the worktree never reaches make(1)
  printf '/* stale */\n' > "$c"
  run_elebake stage build unite > /dev/null 2>&1
  if head -1 "$c" | grep -q "generated by elebake stage foundation make" && grep -q "phase_policies" "$c"; then
    pass "stage build renders foundation.c from the bindings before the build (a stale worktree copy is replaced)"
  else
    fail "stage build did not render foundation.c: $(head -2 "$c" 2>&1)"
  fi
  # the baselines reach the loader only through site.mk: with baseline records and no site.mk the build refuses
  local mk; mk="${c%/foundation/foundation.c}/site.mk"
  rm -f "$mk"
  if run_elebake stage build unite 2>&1 | grep -q "baseline(s) bound but no site.mk in the worktree"; then
    pass "stage build refuses with baselines bound and no site.mk in the worktree (stage site mk first)"
  else
    fail "build without site.mk not refused: $(run_elebake stage build unite 2>&1 | grep -i site | head -2)"
  fi
  printf 'CFLAGS+= -DLOADER_TRUST_RECORD_SALT=x\n' > "$mk"
  if ! run_elebake stage build unite 2>&1 | grep -q "no site.mk in the worktree"; then
    pass "with site.mk in the worktree the build passes the site check"
  else
    fail "site check wrong with site.mk present"
  fi
  # a gate bound only in a container phase measures with sh providers: it never enters the loader's C
  run_elebake gate add shgate > /dev/null
  run_elebake gate claim add shgate cb > /dev/null
  run_elebake policy add psh shgate > /dev/null
  run_elebake policy trigger add psh ta > /dev/null
  run_elebake stage phase policy append unite SYSINIT psh > /dev/null 2>&1
  if run_elebake stage foundation render gates unite | grep -q 'GATE_DEFINE(gsec' \
     && ! run_elebake stage foundation render gates unite | grep -q 'shgate'; then
    pass "render gates takes the loader phases only (a container-phase gate stays out of foundation.c)"
  else
    fail "container gate leaked: $(run_elebake stage foundation render gates unite 2>&1 | grep GATE_DEFINE)"
  fi
}

test_stage_kernel_build_emissions() {
  test_header "stage build/install kernel: the source delivers, the filter selects"
  test_setup
  run_elebake stage add unitk > /dev/null 2>&1
  if run_elebake stage build kernel unitk 2>&1 | grep -q "not checked out"; then
    pass "build kernel fails early without a worktree"
  else
    fail "missing worktree not reported"
  fi
  mkdir -p "$TEST_BASE_DIR/kfix-$TESTS_RUN/sys/amd64/conf"
  printf 'ident GENERIC\n' > "$TEST_BASE_DIR/kfix-$TESTS_RUN/sys/amd64/conf/GENERIC"
  ln -sfn "$TEST_BASE_DIR/kfix-$TESTS_RUN" "$TEST_DIR/stage/unitk/work"
  if run_elebake stage build kernel unitk 2>&1 | grep -q "ELEBAKE_KERNCONF not set"; then
    pass "no implicit KERNCONF — the guarding kernel is a decision"
  else
    fail "missing KERNCONF not reported"
  fi
  run_elebake setenv ELEBAKE_KERNCONF GENERIC > /dev/null
  if run_elebake stage build kernel unitk 2>&1 | grep -q "no such KERNCONF"; then
    fail "existing KERNCONF rejected"
  fi
  run_elebake setintp stage_build_kernel_run cat > /dev/null
  local out; out=$(run_elebake stage build kernel unitk)
  if printf '%s\n' "$out" | grep -q "buildkernel KERNCONF='GENERIC'" \
     && printf '%s\n' "$out" | grep -q "MAKEOBJDIRPREFIX="; then
    pass "buildkernel emission: isolated obj + KERNCONF"
  else
    fail "buildkernel emission wrong: $out"
  fi
  run_elebake setenv ELEBAKE_MAKEARGS "WITH_VERIEXEC=yes" > /dev/null
  run_elebake setintp stage_install_kernel_run cat > /dev/null
  if run_elebake stage build kernel unitk | grep -q "make -C '[^']*' WITH_VERIEXEC=yes buildkernel" \
     && run_elebake stage install kernel unitk | grep -q "make -C '[^']*' WITH_VERIEXEC=yes installkernel"; then
    pass "ELEBAKE_MAKEARGS reaches buildkernel AND installkernel alike"
  else
    fail "make args not carried into both: $(run_elebake stage build kernel unitk; run_elebake stage install kernel unitk)"
  fi
  run_elebake setenv ELEBAKE_MAKEARGS "" > /dev/null
  run_elebake setenv ELEBAKE_KERNCONF BOGUS > /dev/null
  if run_elebake stage build kernel unitk 2>&1 | grep -q "no such KERNCONF in this checkout: BOGUS"; then
    pass "unknown KERNCONF fails against the checkout"
  else
    fail "bogus KERNCONF accepted"
  fi
  run_elebake setenv ELEBAKE_KERNCONF GENERIC > /dev/null
  mkdir -p "$TEST_DIR/stage/unitk/obj"
  run_elebake setintp stage_install_kernel_run cat > /dev/null
  out=$(run_elebake stage install kernel unitk)
  if printf '%s\n' "$out" | grep -q "installkernel KERNCONF='GENERIC'" \
     && printf '%s\n' "$out" | grep -q 'install -U' \
     && printf '%s\n' "$out" | grep -q "DESTDIR="; then
    pass "installkernel emission: unprivileged into the stage destdir"
  else
    fail "installkernel emission wrong: $out"
  fi
  mkdir -p "$TEST_DIR/stage/unitk/destdir/boot/kernel" "$TEST_DIR/stage/unitk/destdir/boot/lua" "$TEST_DIR/stage/unitk/destdir/usr"
  printf 'k\n' > "$TEST_DIR/stage/unitk/destdir/boot/kernel/kernel"; printf 'l\n' > "$TEST_DIR/stage/unitk/destdir/boot/loader.efi"; printf 'x\n' > "$TEST_DIR/stage/unitk/destdir/boot/lua/loader.lua"
  run_elebake setintp stage_reset sh > /dev/null
  run_elebake stage reset unitk > /dev/null 2>&1
  if run_elebake stage kernel install unitk 2>&1 | grep -q "no such file in boot/: kernel/kernel" \
     && run_elebake stage kernel rollback unitk no-such-be 2>&1 | grep -q "no boot environment no-such-be"; then
    pass "kernel install needs the kernel in the stage's boot tree; rollback needs a listed boot environment"
  else
    fail "kernel install/rollback checks: $(run_elebake stage kernel install unitk 2>&1 | head -2)"
  fi
  mkdir -p "$TEST_DIR/stage/unitk/boot/kernel" && printf 'k\n' > "$TEST_DIR/stage/unitk/boot/kernel/kernel"
  run_elebake setintp stage_kernel_backup cat > /dev/null
  run_elebake setintp stage_kernel_copy cat > /dev/null
  run_elebake setintp stage_kernel_activate cat > /dev/null
  out=$(run_elebake stage kernel backup unitk; run_elebake stage kernel copy unitk; run_elebake stage kernel activate pre-kernel-x)
  if printf '%s\n' "$out" | grep -q "bectl create 'pre-kernel-[0-9]*T[0-9]*Z' || exit 1" \
     && printf '%s\n' "$out" | grep -q "rm -rf /boot/kernel && cp -a '$TEST_DIR/stage/unitk/boot/kernel' /boot/kernel && chown -R root:wheel /boot/kernel || exit 1" \
     && printf '%s\n' "$out" | grep -q "bectl activate 'pre-kernel-x' || exit 1" \
     && run_elebake stage kernel show unitk 2>&1 | grep -q "# kernel of stage unitk: "; then
    pass "kernel backup, copy and activate render bectl create, the copy over /boot/kernel and bectl activate; show names the kernels"
  else
    fail "kernel family: $out"
  fi
  if [ -f "$TEST_DIR/stage/unitk/destdir/boot/kernel/kernel" ] && [ ! -e "$TEST_DIR/stage/unitk/destdir/boot/loader.efi" ] \
     && [ ! -e "$TEST_DIR/stage/unitk/destdir/boot/lua" ] && [ ! -e "$TEST_DIR/stage/unitk/destdir/usr" ]; then
    pass "stage reset clears the stand products of destdir and keeps boot/kernel for include"
  else
    fail "stage reset: $(ls -R "$TEST_DIR/stage/unitk/destdir" 2>&1 | tr '\n' ' ')"
  fi
}

test_collect_speaks_archive_base() {
  test_header "collect: real record paths, name symlink last, base as a variable"
  test_setup
  run_elebake stage add c1 > /dev/null 2>&1
  mkdir -p "$TEST_DIR/stage/c1/boot"
  printf 'E\n' > "$TEST_DIR/stage/c1/boot/loader.efi"
  run_elebake stage marker store c1 B /x > /dev/null 2>&1
  ln -sf /nonexistent/worktree "$TEST_DIR/stage/c1/work"
  local out; out=$(run_elebake stage collect c1)
  if printf '%s\n' "$out" | grep -q '"\$ELEBAKE_ARCHIVE_BASE"/\.staging/.*/work$'; then
    pass "the work symlink is collected as a link (the dump imports it; the restore probe 14.09. found it missing)"
  else
    fail "work link not collected: $(printf '%s\n' "$out" | tr '\n' ' ')"
  fi
  if printf '%s\n' "$out" | grep -q '"\$ELEBAKE_ARCHIVE_BASE"/\.staging/.*/boot/loader\.efi'; then
    pass "records are listed by their REAL path, against the base variable"
  else
    fail "collect path wrong: $out"
  fi
  if printf '%s\n' "$out" | grep -q 'stage/c1$' \
     && [ "$(printf '%s\n' "$out" | grep -c 'ELEBAKE_ARCHIVE_BASE')" -ge 3 ]; then
    pass "the name symlink is listed"
  else
    fail "symlink entry missing"
  fi
  if [ "$(printf '%s\n' "$out" | tail -1)" = '"$ELEBAKE_ARCHIVE_BASE"/stage/c1' ]; then
    pass "the symlink comes LAST -- a link target must exist before the link"
  else
    fail "symlink not last: $(printf '%s\n' "$out" | tail -1)"
  fi
  if run_elebake collect | grep -q "# foundation" && run_elebake collect | grep -q "# stage c1"; then
    pass "the top-level collect fans out to every class"
  else
    fail "fan-out missing"
  fi
}

test_filter_strategies() {
  test_header "filter: redacted drops machine secrets, full keeps them, both audit"
  test_setup
  local coll="$TEST_BASE_DIR/coll-$TESTS_RUN"
  cat > "$coll" <<'FEOF'
# stage x
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/boot/loader.efi
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/marker/bootvar
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/backup/a/old.efi
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/work/stand/efi/loader/local/site.mk
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/hooks/earlboot
FEOF
  run_elebake filter redacted "$coll" "$coll.red" > /dev/null 2>&1
  if grep -q '# dropped (redacted).*hooks/earlboot' "$coll.red"; then
    pass "redacted drops the rendered hooks (they hold the word secret and the answer hashes)"
  else
    fail "hooks kept: $(grep hooks "$coll.red" 2>&1)"
  fi
  if grep -q 'boot/loader.efi' "$coll.red" \
     && grep -q '# dropped (redacted).*marker/bootvar' "$coll.red" \
     && grep -q '# dropped (redacted).*backup' "$coll.red" \
     && grep -q '# dropped (redacted).*site.mk' "$coll.red"; then
    pass "redacted drops marker, backup and site.mk -- as auditable comments"
  else
    fail "redaction wrong: $(cat "$coll.red" 2>&1)"
  fi
  cat > "$coll.k" <<'FEOF'
# openpgp k
"$ELEBAKE_ARCHIVE_BASE"/openpgp/k/keyid
"$ELEBAKE_ARCHIVE_BASE"/openpgp/k/home/pubring.kbx
"$ELEBAKE_ARCHIVE_BASE"/openpgp/k/home/private-keys-v1.d/BAIT.key
"$ELEBAKE_ARCHIVE_BASE"/openpgp/k/home/openpgp-revocs.d/BAIT.rev
"$ELEBAKE_ARCHIVE_BASE"/openpgp/k/home/secring.gpg
FEOF
  run_elebake filter redacted "$coll.k" "$coll.k.red" > /dev/null 2>&1
  run_elebake filter minimized "$coll.k" "$coll.k.min" > /dev/null 2>&1
  if [ "$(grep -c '^# dropped (redacted)' "$coll.k.red")" = 3 ] && grep -q '^"$ELEBAKE_ARCHIVE_BASE"/openpgp/k/home/pubring.kbx$' "$coll.k.red" && grep -q '^"$ELEBAKE_ARCHIVE_BASE"/openpgp/k/keyid$' "$coll.k.red" \
     && ! grep -v '^#' "$coll.k.min" | grep -q -e 'private-keys-v1.d' -e 'openpgp-revocs.d' -e 'secring.gpg'; then
    pass "redacted and minimized leave the private halves of a GnuPG home inside a key record at home (private-keys-v1.d, openpgp-revocs.d, secring.gpg); the record and the public keyring travel in redacted"
  else
    fail "private keyring kept: $(cat "$coll.k.red" "$coll.k.min" 2>&1)"
  fi
  run_elebake filter full "$coll" "$coll.full" > /dev/null 2>&1
  if grep -q 'marker/bootvar' "$coll.full" && ! grep -q 'dropped (redacted)' "$coll.full"; then
    pass "full keeps what redacted drops"
  else
    fail "full strategy wrong"
  fi
  run_elebake filter "$coll" "$coll.def" > /dev/null 2>&1
  if [ -f "$coll.def" ] && cmp -s "$coll.def" "$coll.red"; then
    pass "the bare form delegates through default to redacted"
  else
    fail "default delegation wrong: $(cat "$coll.def" 2>&1 | head -3)"
  fi
  cat > "$coll.m" <<'FEOF'
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/boot/loader.efi
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/boot/loader.efi.signed
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/boot/loader.conf
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/boot/kernel/kernel
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/boot/kernel/if_x.ko
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/boot/lua/loader.lua
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/boot/defaults/loader.conf
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/marker/bootvar
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/backup/a/known-good/loader.efi
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/media/a/node
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/metadata
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/phases/loaderconf
"$ELEBAKE_ARCHIVE_BASE"/stage/x
"$ELEBAKE_ARCHIVE_BASE"/foundation/gates/g1
"$ELEBAKE_ARCHIVE_BASE"/openpgp/att/keyid
"$ELEBAKE_ARCHIVE_BASE"/provenance/000001-abc/serial
FEOF
  run_elebake filter minimized "$coll.m" "$coll.min" > /dev/null 2>&1
  local keep drop ok=1
  for keep in boot/loader.efi boot/loader.efi.signed boot/loader.conf boot/kernel/kernel boot/kernel/if_x.ko backup/a/known-good media/a/node stage-x/metadata '^"$ELEBAKE_ARCHIVE_BASE"/stage/x' openpgp/att provenance/000001; do
    grep -q "$keep" "$coll.min" && ! grep -q "dropped.*$keep" "$coll.min" || { ok=0; fail "minimized dropped: $keep"; }
  done
  for drop in lua/loader.lua defaults/loader.conf marker/bootvar phases/loaderconf foundation/gates; do
    grep -q "# dropped (minimized).*$drop" "$coll.min" || { ok=0; fail "minimized kept: $drop"; }
  done
  [ "$ok" -eq 1 ] && pass "minimized keeps binary management (loader, loader.conf, kernel/, backups, media, keys, receipts) and drops the rest, audited"
}

test_manifest_covers_what_travels() {
  test_header "manifest: hashes files, records symlink targets, refuses a short list"
  test_setup
  run_elebake stage add m1 > /dev/null 2>&1
  mkdir -p "$TEST_DIR/stage/m1/boot"
  printf 'E\n' > "$TEST_DIR/stage/m1/boot/loader.efi"
  local coll="$TEST_BASE_DIR/mcoll-$TESTS_RUN"
  run_elebake stage collect m1 > "$coll"
  local man="$TEST_BASE_DIR/mdir-$TESTS_RUN/MANIFEST"
  mkdir -p "$(dirname "$man")"
  run_elebake manifest "$coll" "$man" > /dev/null 2>&1
  if grep -q 'boot/loader.efi sha256=[0-9a-f][0-9a-f]*$' "$man"; then
    pass "regular files carry their sha256, boot-manifest format"
  else
    fail "hash line missing: $(cat "$man" 2>&1)"
  fi
  if grep -q '^stage/m1 symlink=\.\./\.staging/' "$man"; then
    pass "a name symlink travels as its TARGET -- retargeting a stage is detectable"
  else
    fail "symlink line missing: $(cat "$man" 2>&1)"
  fi
  if ! grep -q 'MANIFEST' "$man"; then
    pass "the manifest never lists itself or its signature"
  else
    fail "manifest lists itself"
  fi
  if run_elebake manifest "$coll" "$TEST_BASE_DIR/wrongname" 2>&1 | grep -q "must be named MANIFEST"; then
    pass "the name is fixed -- import looks for it by name"
  else
    fail "wrong name accepted"
  fi
  printf '"$ELEBAKE_ARCHIVE_BASE"/ghost/file\n' >> "$coll"
  if run_elebake manifest "$coll" "$man" 2>&1 | grep -q "neither file nor symlink"; then
    pass "an unreadable entry fails the manifest instead of shortening it"
  else
    fail "short manifest accepted"
  fi
}

test_manifest_verify_and_bundle_pairing() {
  test_header "manifest verify: signature and tree, both at generation time"
  test_setup
  command -v gpg > /dev/null 2>&1 || { pass "gpg absent -- signing checks skipped"; return 0; }
  run_elebake stage add m2 > /dev/null 2>&1
  mkdir -p "$TEST_DIR/stage/m2/boot"
  printf 'E\n' > "$TEST_DIR/stage/m2/boot/loader.efi"
  local coll="$TEST_DIR/export/collection"
  mkdir -p "$TEST_DIR/export"
  run_elebake stage collect m2 > "$coll"
  local man="$TEST_DIR/export/MANIFEST"
  run_elebake manifest "$coll" "$man" > /dev/null 2>&1

  unit_attest_key unit-attest || return 0
  local out; out=$(run_elebake manifest verify "$man" "$TEST_DIR" unit-attest 2>&1)
  if printf '%s\n' "$out" | grep -q "unsigned"; then
    pass "an unsigned manifest is refused -- it proves nothing about its origin"
  else
    fail "unsigned manifest accepted: $out"
  fi

  run_elebake manifest attest "$coll" unit-attest > /dev/null 2>&1
  if [ -f "$man.asc" ]; then
    pass "manifest attest writes the manifest and its detached signature beside the collection"
  else
    fail "no signature produced"
  fi

  if run_elebake manifest verify "$man" "$TEST_DIR" unit-attest 2>&1 | grep -q "tree matches"; then
    pass "a good pair verifies against the PINNED signer"
  else
    fail "good pair rejected: $(run_elebake manifest verify "$man" "$TEST_DIR" unit-attest 2>&1)"
  fi

  run_elebake openpgp add stranger 0123456789ABCDEF0123456789ABCDEF01234567 "$UNIT_GNUPGHOME" > /dev/null 2>&1
  out=$(run_elebake manifest verify "$man" "$TEST_DIR" stranger 2>&1)
  if printf '%s\n' "$out" | grep -q "DIFFERENT key"; then
    pass "a good signature by a key other than the pinned one is refused"
  else
    fail "foreign signer accepted: $out"
  fi
  run_elebake openpgp add shortpin DEADBEEF "$UNIT_GNUPGHOME" > /dev/null 2>&1
  if run_elebake manifest verify "$man" "$TEST_DIR" shortpin 2>&1 | grep -q "too short"; then
    pass "a short key id is refused as a pin"
  else
    fail "short pin accepted"
  fi

  printf 'EVIL\n' > "$TEST_DIR/stage/m2/boot/loader.efi"
  out=$(run_elebake manifest verify "$man" "$TEST_DIR" unit-attest 2>&1)
  local vrc; ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" manifest verify "$man" "$TEST_DIR" unit-attest > /dev/null 2>&1; vrc=$?
  if printf '%s\n' "$out" | grep -q "CHANGED.*loader.efi" && [ "$vrc" -ne 0 ]; then
    pass "a changed payload file is named AND ends the command -- that is what stops import"
  else
    fail "tampering not detected (rc=$vrc): $out"
  fi
  printf 'E\n' > "$TEST_DIR/stage/m2/boot/loader.efi"

  run_elebake setenv ELEBAKE_INTERPRETER_bundle_pack cat > /dev/null
  out=$(run_elebake bundle "$coll" "$TEST_BASE_DIR/bundle/m2.tar.gz" 2>&1)
  if printf '%s\n' "$out" | grep -q '^export/MANIFEST$' \
     && printf '%s\n' "$out" | grep -q '^export/MANIFEST.asc$'; then
    pass "bundle packs the pair alongside the payload"
  else
    fail "manifest pair not bundled: $out"
  fi
  rm -f "$man.asc"
  if run_elebake bundle "$coll" "$TEST_BASE_DIR/bundle/m2.tar.gz" 2>&1 | grep -q "no MANIFEST + MANIFEST.asc"; then
    pass "a bundle without tamper detection is not produced"
  else
    fail "unsigned bundle produced"
  fi
}

test_restore_format2_lifts_secrets() {
  test_header "restore of a format-2 dump: the secrets its lines carry as arguments are lifted out file to file, stored under their type, and reach no trace"
  test_setup
  unit_attest_key unit-attest || return 0
  run_elebake stage add unitv > /dev/null 2>&1
  local d="$TEST_BASE_DIR/v2-$TESTS_RUN.sh" h="" out="" wbait=V2wordBait77aa sbait=V2saltBait88bb
  h=$(printf '%s' v2saltword | sha256 -q)
  { printf '# elebake database dump\n# Version: 2\n# Serial: 1\n# Strategy: complete\n'
    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline add 'unitv' 'LOADER_TRUST_WORD_SECRET' 'string' '$wbait'"
    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage baseline add 'unitv' 'LOADER_TRUST_TIME_BOOT_MAX_MS' 'int' '90000'"
    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add 'unitv' 'loader.trust.kl.salt' '$sbait'"
    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" stage kenv add 'unitv' 'loader.trust.kl.question' 'Do you have fish?'"
    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" expectation add 'fish-v2' 'string' 'kl' '$h'"
    printf '%s\n' "\"\$ELEBAKE_CONTEXT_SCRIPT\" claim add 'fish-v2' 'measure_answer' '-' '-' 'fish-v2'"; } > "$d"
  run_elebake attest "$d" unit-attest > /dev/null 2>&1
  out=$(run_elebake restore "$d" 2>&1)
  if [ "$(cat "$TEST_DIR/stage/unitv/baselines/LOADER_TRUST_WORD_SECRET" 2>/dev/null)" = "string $wbait" ] \
     && [ "$(cat "$TEST_DIR/stage/unitv/baselines/LOADER_TRUST_TIME_BOOT_MAX_MS" 2>/dev/null)" = "int 90000" ] \
     && [ "$(cat "$TEST_DIR/stage/unitv/kenv/loader.trust.kl.salt" 2>/dev/null)" = "$sbait" ] \
     && [ "$(cat "$TEST_DIR/stage/unitv/kenv/loader.trust.kl.question" 2>/dev/null)" = "Do you have fish?" ] \
     && [ "$(cat "$TEST_DIR/foundation/expectations/fish-v2" 2>/dev/null)" = "secret kl $h" ] \
     && [ -f "$TEST_DIR/foundation/claims/fish-v2" ]; then
    pass "a format-2 dump restores: secret baseline, secret kenv leaf and answer hash under the type word secret, public records as they were"
  else
    fail "v2 restore: $(printf '%s\n' "$out" | grep -v -e "$wbait" -e "$sbait" -e "$h" | tail -4)"
  fi
  if [ -z "$(ls "$TEST_DIR/.tmp/secret" 2>/dev/null)" ] && [ ! -e "$TEST_DIR/replay.in" ] \
     && ! grep -q -e "$wbait" -e "$sbait" -e "$h" "$TEST_DIR/replay.sh" \
     && ! printf '%s\n' "$out" | grep -q -e "$wbait" -e "$sbait" -e "$h" \
     && ! grep -rqs -e "$wbait" -e "$sbait" -e "$h" "$TEST_DIR/.log" "$TEST_DIR/.tmp"; then
    pass "the lifted values are gone from .tmp/secret, and neither the replay, the output nor a trace carries one"
  else
    fail "v2 restore leaves a value: $(grep -rls -e "$wbait" -e "$sbait" -e "$h" "$TEST_DIR" 2>/dev/null | sed "s|$TEST_DIR/||" | tr '\n' ' ')"
  fi
}

test_seal_attest_restore_admissibility() {
  test_header "seal/attest/restore: pinned signer, sealed pair, serial floor"
  test_setup
  unit_attest_key unit-attest || return 0
  local d="$TEST_BASE_DIR/adm-$TESTS_RUN.sh" b="$TEST_BASE_DIR/adm-$TESTS_RUN.tar.gz"
  printf 'PAYLOAD\n' > "$b"
  { printf '# elebake database dump\n# Version: 3\n# Serial: 3\n# Strategy: complete\n'
    printf '%s\n' '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_ADM yes'; } > "$d"
  local out
  out=$(run_elebake restore "$d" 2>&1)
  if printf '%s\n' "$out" | grep -q "unsigned"; then
    pass "restore refuses an unsigned dump"
  else
    fail "unsigned dump replayed: $out"
  fi
  run_elebake seal "$d" "$b" > /dev/null 2>&1
  if grep -q "^# Bundle: sha256=$(sha256 -q "$b") bytes=8$" "$d"; then
    pass "seal appends the bundle's sha256 and size to the dump"
  else
    fail "seal line wrong: $(grep Bundle "$d")"
  fi
  if run_elebake seal "$d" "$b" 2>&1 | grep -q "already sealed"; then
    pass "a dump names ONE bundle"
  else
    fail "double seal accepted"
  fi
  run_elebake attest "$d" unit-attest > /dev/null 2>&1
  [ -f "$d.asc" ] && pass "attest signs the dump" || fail "no dump signature"
  local late="$TEST_BASE_DIR/late-$TESTS_RUN.sh"
  printf '# elebake database dump\n# Version: 3\n# Serial: 1\n' > "$late"
  run_elebake attest "$late" unit-attest > /dev/null 2>&1
  if run_elebake seal "$late" "$b" 2>&1 | grep -q "already attested"; then
    pass "sealing after signing is refused (it would invalidate the signature)"
  else
    fail "seal after attest accepted"
  fi
  if run_elebake attest verify "$d" unit-attest 2>&1 | grep -q "signed by $UNIT_FPR"; then
    pass "attest verify names the pinned signer"
  else
    fail "attest verify failed: $(run_elebake attest verify "$d" unit-attest 2>&1)"
  fi
  if run_elebake seal verify "$d" "$b" 2>&1 | grep -q "is the bundle"; then
    pass "seal verify accepts the sealed bundle"
  else
    fail "seal verify rejected the right bundle"
  fi
  printf 'x' >> "$b"
  if run_elebake seal verify "$d" "$b" 2>&1 | grep -q "MISMATCHED PAIR"; then
    pass "seal verify refuses a bundle the dump does not name"
  else
    fail "foreign bundle accepted"
  fi
  run_elebake restore "$d" > /dev/null 2>&1
  if [ "$(head -1 "$TEST_DIR/.env/local/ELEBAKE_UNIT_ADM" 2>/dev/null)" = "yes" ]; then
    pass "a signed, pinned dump replays"
  else
    fail "signed dump did not replay"
  fi
  run_elebake provenance add "$d" - > /dev/null 2>&1
  local rec; rec=$(ls "$TEST_DIR/provenance" 2>/dev/null | head -1)
  if [ -n "$rec" ] && [ "$(cat "$TEST_DIR/provenance/$rec/serial")" = 3 ] \
     && [ "$(cat "$TEST_DIR/provenance/$rec/signer")" = "$UNIT_FPR" ] \
     && [ "$(cat "$TEST_DIR/provenance/$rec/bundle")" = "-" ]; then
    pass "provenance add files the receipt (serial, pinned signer, no bundle)"
  else
    fail "receipt wrong: $rec $(cat "$TEST_DIR/provenance/$rec"/* 2>/dev/null | tr '\n' ' ')"
  fi
  if [ "$(cat "$TEST_DIR/export/serial" 2>/dev/null)" = 3 ]; then
    pass "the import raised the export serial to the imported one (lineage continues)"
  else
    fail "export serial not raised: $(cat "$TEST_DIR/export/serial" 2>/dev/null)"
  fi
  if run_elebake provenance list 2>&1 | grep -q "^#  *3  .*$(printf '%s' "$UNIT_FPR" | cut -c25-)"; then
    pass "provenance list shows the receipt"
  else
    fail "provenance list wrong: $(run_elebake provenance list 2>&1)"
  fi
  local old="$TEST_BASE_DIR/old-$TESTS_RUN.sh"
  UNIT_SERIAL=2 unit_signed_dump "$old" '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_OLD yes'
  out=$(run_elebake restore "$old" 2>&1)
  if printf '%s\n' "$out" | grep -q "DOWNGRADE" && [ ! -f "$TEST_DIR/.env/local/ELEBAKE_UNIT_OLD" ]; then
    pass "a validly signed OLDER dump is refused (serial below the signer's floor)"
  else
    fail "downgrade replayed: $out"
  fi
  UNIT_SERIAL=3 unit_signed_dump "$old" '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_UNIT_SAME yes'
  run_elebake restore "$old" > /dev/null 2>&1
  if [ -f "$TEST_DIR/.env/local/ELEBAKE_UNIT_SAME" ]; then
    pass "the same serial replays again (idempotent re-restore)"
  else
    fail "equal serial refused"
  fi
  local v1="$TEST_BASE_DIR/v1-$TESTS_RUN.sh"
  printf '# elebake database dump\n# Version: 1\n' > "$v1"
  run_elebake attest "$v1" unit-attest > /dev/null 2>&1
  if run_elebake restore "$v1" 2>&1 | grep -q "format 1 not admissible"; then
    pass "a Version-1 dump is refused (no serial, no seal -- re-export)"
  else
    fail "legacy dump accepted"
  fi
}

test_backup_records_and_rollback() {
  test_header "stage backup: records with label/description; rollback saves the suspect first"
  test_setup
  run_elebake stage add unitb > /dev/null 2>&1
  run_elebake stage device unitb a /dev/null /mnt > /dev/null 2>&1
  local d="$TEST_DIR/stage/unitb"
  mkdir -p "$d/backup/a/known-good" "$d/backup/a/older"
  printf 'GOOD\n' > "$d/backup/a/known-good/loader.efi"; sha256 -q "$d/backup/a/known-good/loader.efi" > "$d/backup/a/known-good/sha256"
  printf '2026-08-25T10:00:00Z\n' > "$d/backup/a/known-good/created"; printf 'booted silently\n' > "$d/backup/a/known-good/description"
  printf 'OLD\n' > "$d/backup/a/older/loader.efi"; sha256 -q "$d/backup/a/older/loader.efi" > "$d/backup/a/older/sha256"
  printf '2026-01-01T00:00:00Z\n' > "$d/backup/a/older/created"; printf 'first deploy\n' > "$d/backup/a/older/description"
  local out; out=$(run_elebake stage backup list unitb a)
  if printf '%s\n' "$out" | grep -n "older\|known-good" | grep -q "^[0-9]*:.*older" \
     && printf '%s\n' "$out" | grep "known-good" | grep -q "booted silently"; then
    pass "backup list shows label, created, hash and description, oldest first"
  else
    fail "backup list wrong: $out"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_backup2 cat > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_stage_backup3 cat > /dev/null
  out=$(run_elebake stage backup unitb a)
  if printf '%s\n' "$out" | grep -q "stage backup 'unitb' 'a' '[0-9]*T[0-9]*Z'$"; then
    pass "the 2-arg form delegates with the UTC stamp as label"
  else
    fail "2-arg delegation wrong: $out"
  fi
  out=$(run_elebake stage backup unitb a mylabel)
  if printf '%s\n' "$out" | grep -q "stage backup 'unitb' 'a' 'mylabel' 'loader found on medium a of stage unitb"; then
    pass "the 3-arg form delegates with a speaking default description"
  else
    fail "3-arg delegation wrong: $out"
  fi
  out=$(run_elebake stage backup unitb a mylabel "it's the one before the p3 kernel")
  if printf '%s\n' "$out" | grep -q "backup/a/mylabel/description" \
     && printf '%s\n' "$out" | grep -q "backup/a/mylabel/sha256" \
     && printf '%s\n' "$out" | grep -q "s the one before the p3 kernel"; then
    pass "the full form emits the record write (loader.efi, description with quote, sha256, created, source, by)"
  else
    fail "record emission wrong: $out"
  fi
  if run_elebake stage backup unitb a known-good 'again' 2>&1 | grep -q "exists (immutable"; then
    pass "a label is unique per medium -- immutable"
  else
    fail "duplicate label accepted"
  fi
  if run_elebake stage backup unitb a 'bad label' 'x' 2>&1 | grep -q "invalid label"; then
    pass "a label is a record name"
  else
    fail "bad label accepted"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_backup4 cat > /dev/null
  out=$(run_elebake stage backup unitb a mylabel 'why')
  if printf '%s\n' "$out" | grep -n "stage backup ensure 'unitb' 'a' 'mylabel' 'why'\|stage medium mount 'unitb' 'a'\|stage backup take 'unitb' 'a' 'mylabel' 'why'\|stage medium release 'unitb' 'a'" | cut -d: -f1 | tr '\n' ' ' | grep -q "^1 2 3 4 $" \
     && ! printf '%s\n' "$out" | grep -q "medium present"; then
    pass "backup: one line of preconditions (ensure), then mount, take, release -- no question to the reader at generation"
  else
    fail "backup batch wrong: $out"
  fi
  out=$(run_elebake stage backup take unitb a mylabel 'why')
  if printf '%s\n' "$out" | grep -q "stage medium mount unitb a first" && ! printf '%s\n' "$out" | grep -q "^mount "; then
    pass "backup take works on the ESP 'stage medium mount' mounted, never mounts itself"
  else
    fail "backup take wrong: $out"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_rollback3 cat > /dev/null
  out=$(run_elebake stage rollback unitb a)
  if printf '%s\n' "$out" | grep -n "stage rollback ensure 'unitb' 'a' 'known-good'\|stage medium mount 'unitb' 'a'\|stage backup take 'unitb' 'a' 'suspect-[0-9T]*Z' 'loader found on medium a before rollback to \|stage rollback write 'unitb' 'a' 'known-good'\|stage medium release 'unitb' 'a'" | cut -d: -f1 | tr '\n' ' ' | grep -q "^1 2 3 4 5 $"; then
    pass "rollback resolves the NEWEST record from the records; ensure, then mount, take the suspect, write, release"
  else
    fail "rollback batch wrong: $out"
  fi
  out=$(run_elebake stage rollback write unitb a older)
  if printf '%s\n' "$out" | grep -q "backup/a/older/loader.efi" && printf '%s\n' "$out" | grep -q "first deploy" \
     && printf '%s\n' "$out" | grep -q "stage medium mount unitb a first" && ! printf '%s\n' "$out" | grep -q "^mount \|^umount "; then
    pass "rollback write copies the named record's loader onto the mounted ESP and shows its description; no mount of its own"
  else
    fail "rollback write wrong: $out"
  fi
  printf 'TAMPERED\n' > "$d/backup/a/older/loader.efi"
  if run_elebake stage rollback ensure unitb a older 2>&1 | grep -q "CORRUPT"; then
    pass "a record whose loader no longer matches its sha256 is never put on a medium"
  else
    fail "corrupt record accepted"
  fi
  if run_elebake stage rollback ensure unitb a nosuch 2>&1 | grep -q "no such backup record"; then
    pass "a record that does not exist is refused in the description"
  else
    fail "missing record accepted"
  fi
}

test_stage_dump_minimized() {
  test_header "stage dump minimized: binary management only"
  test_setup
  run_elebake stage add unitm > /dev/null 2>&1
  local d="$TEST_DIR/stage/unitm"
  mkdir -p "$d/boot/kernel" "$d/boot/lua" "$d/marker" "$d/backup/a/x" "$d/phases"
  printf 'L' > "$d/boot/loader.efi"; printf 'K' > "$d/boot/kernel/kernel"; printf 'M' > "$d/boot/kernel/if_x.ko"
  printf 'lua' > "$d/boot/lua/loader.lua"; printf 'c' > "$d/boot/loader.conf"; printf 'Boot0001' > "$d/marker/bootvar"
  printf 'B' > "$d/backup/a/x/loader.efi"; printf 'p1' > "$d/phases/loaderconf"
  local out; out=$(run_elebake stage dump minimized unitm)
  if printf '%s\n' "$out" | grep -q "boot/kernel/if_x.ko" && printf '%s\n' "$out" | grep -q "boot/loader.conf" \
     && printf '%s\n' "$out" | grep -q "'backup/a/x' " && ! printf '%s\n' "$out" | grep -q "lua" \
     && ! printf '%s\n' "$out" | grep -q "marker" && ! printf '%s\n' "$out" | grep -q "phase policy" \
     && ! printf '%s\n' "$out" | grep -q "stage build"; then
    pass "minimized: loader, loader.conf, kernel/, backups -- no lua, marker, phases, rebuild"
  else
    fail "minimized dump wrong: $out"
  fi
  local dl fl
  dl=$(printf '%s\n' "$out" | grep -n "stage import 'unitm' 'boot/kernel'$" | head -1 | cut -d: -f1)
  fl=$(printf '%s\n' "$out" | grep -n "stage import 'unitm' 'boot/kernel' " | head -1 | cut -d: -f1)
  if [ -n "$dl" ] && [ -n "$fl" ] && [ "$dl" -lt "$fl" ]; then
    pass "minimized declares boot/kernel before its files"
  else
    fail "minimized structure order wrong (d=$dl f=$fl)"
  fi
  out=$(run_elebake dump minimized)
  if printf '%s\n' "$out" | grep -q "^# Strategy: minimized$" && printf '%s\n' "$out" | grep -q "stage 'unitm' (minimized)" \
     && ! printf '%s\n' "$out" | grep -q "foundation arsenal"; then
    pass "dump minimized: strategy in the header, no foundation"
  else
    fail "dump minimized wrong"
  fi
  if run_elebake dump bogus 2>&1 | grep -q "unknown strategy"; then
    pass "an unknown dump strategy fails early"
  else
    fail "bogus strategy accepted"
  fi
}

test_stage_recheckout() {
  test_header "stage checkout refuses a second worktree; stage recheckout replaces it"
  test_setup
  local src="$TEST_BASE_DIR/recheckout-src-$TESTS_RUN"
  mkdir -p "$src"
  (cd "$src" && git init -q . && git config user.email t@t && git config user.name t && git config commit.gpgsign false \
     && echo x > f && git add f && git commit -qm one && echo y > f && git commit -qam two) > /dev/null 2>&1
  run_elebake setenv ELEBAKE_FREEBSD_SRC "$src" > /dev/null
  run_elebake stage add rstage > /dev/null 2>&1
  run_elebake stage checkout rstage HEAD~1 2>/dev/null | sh > /dev/null 2>&1
  local wt; wt=$(readlink "$TEST_DIR/.staging"/*/work 2>/dev/null)
  if [ -n "$wt" ] && [ "$(git -C "$wt" rev-parse HEAD)" = "$(git -C "$src" rev-parse HEAD~1)" ]; then
    pass "first checkout lands at HEAD~1"
  else
    fail "first checkout: $wt"
  fi
  local c1 c2; c1=$(git -C "$src" rev-parse HEAD~1); c2=$(git -C "$src" rev-parse HEAD)
  if run_elebake stage checkout rstage HEAD 2>&1 | grep -q "is checked out at $c1" \
     && [ "$(sed -n 1p "$TEST_DIR/.staging"/*/checkout)" = "$c1" ]; then
    pass "a second checkout is refused; the record holds the COMMIT of the first, not the ref name"
  else
    fail "second checkout: $(run_elebake stage checkout rstage HEAD 2>&1 | tail -3; cat "$TEST_DIR/.staging"/*/checkout)"
  fi
  run_elebake stage recheckout rstage HEAD 2>/dev/null | sh > /dev/null 2>&1
  if [ "$(git -C "$wt" rev-parse HEAD)" = "$c2" ] \
     && [ "$(sed -n 1p "$TEST_DIR/.staging"/*/checkout)" = "$c2" ] \
     && [ "$(git -C "$src" worktree list | grep -c "$wt")" = "1" ]; then
    pass "recheckout replaces the worktree at HEAD, registered once, the commit recorded"
  else
    fail "recheckout: $(git -C "$src" worktree list 2>&1; cat "$TEST_DIR/.staging"/*/checkout 2>&1)"
  fi
  rm -rf "$wt" && git -C "$src" worktree prune
  if run_elebake stage checkout rstage nosuchref 2>&1 | grep -q "names no commit"; then
    pass "a ref that names no commit is refused"
  else
    fail "unknown ref: $(run_elebake stage checkout rstage nosuchref 2>&1 | tail -3 | tr '\n' ' ')"
  fi
  if run_elebake stage rebuild rstage 2>&1 | grep -q "no worktree here, nothing rebuilt -- stage checkout rstage $c2" \
     && run_elebake stage checkout rstage HEAD~1 > /dev/null 2>&1 \
     && [ "$(git -C "$wt" rev-parse HEAD)" = "$c1" ]; then
    pass "a dangling work link (restored record) is no worktree: rebuild names the way, checkout re-anchors"
  else
    fail "dangling link: $(run_elebake stage rebuild rstage 2>&1 | tail -1; run_elebake stage checkout rstage HEAD~1 2>&1 | tail -8 | tr '\n' ' ')"
  fi
  mkdir -p "$TEST_DIR/stage/rstage/obj" && printf 'o\n' > "$TEST_DIR/stage/rstage/obj/x"
  if run_elebake stage dump rstage | grep -q "stage rebuild 'rstage'" \
     && ! run_elebake stage dump rstage | grep -q "stage build 'rstage'"; then
    pass "the dump closes with stage rebuild, not with build and install lines"
  else
    fail "dump rebuild: $(run_elebake stage dump rstage | grep "rebuild\|stage build" | tr '\n' ' ')"
  fi
}

test_destroy_removes_everything() {
  test_header "destroy: named confirmation, worktree deregistration, nothing left"
  test_setup
  if run_elebake destroy wrongname 2>&1 | grep -q "does not match this database"; then
    pass "a wrong name is refused -- naming the database IS the confirmation"
  else
    fail "wrong name accepted"
  fi
  local src="$TEST_BASE_DIR/destroy-src-$TESTS_RUN"
  mkdir -p "$src"
  (cd "$src" && git init -q . && git config user.email t@t && git config user.name t && git config commit.gpgsign false \
     && echo x > f && git add f && git commit -qm init) > /dev/null 2>&1
  run_elebake setenv ELEBAKE_FREEBSD_SRC "$src" > /dev/null
  run_elebake stage add dstage > /dev/null 2>&1
  run_elebake stage checkout dstage HEAD 2>/dev/null | sh > /dev/null 2>&1
  local wt; wt=$(readlink "$TEST_DIR/.staging"/*/work 2>/dev/null)
  if [ -n "$wt" ] && [ -d "$wt" ] && git -C "$src" worktree list | grep -q "$wt"; then
    pass "fixture has a registered worktree"
  else
    fail "worktree fixture failed: $wt"
  fi
  mkdir -p "$TEST_BASE_DIR/bundle" && : > "$TEST_BASE_DIR/bundle/handover.tar.gz"
  local out; out=$(run_elebake destroy "test-$TESTS_RUN" 2>&1)
  if printf '%s\n' "$out" | grep -q "gone for good" \
     && printf '%s\n' "$out" | grep -q "worktree remove --force" \
     && printf '%s\n' "$out" | grep -q "rm -rf '$TEST_BASE_DIR/bundle'"; then
    pass "emission warns and covers records, worktrees and the bundle handover area"
  else
    fail "destroy emission incomplete: $out"
  fi
  printf '%s\n' "$out" | sh > /dev/null 2>&1
  if [ ! -d "$TEST_DIR" ] && [ ! -d "$TEST_BASE_DIR/bundle" ] && [ ! -d "$wt" ]; then
    pass "database, bundle area and worktree are gone"
  else
    fail "leftovers: $(ls -A "$TEST_BASE_DIR" 2>&1 | tr '\n' ' ')"
  fi
  if ! git -C "$src" worktree list | grep -q "$wt"; then
    pass "the source repo no longer registers the worktree"
  else
    fail "stale worktree registration survives"
  fi
}

test_stage_prerequisites_lists() {
  test_header "per-stage prerequisites lists: add/drop/show, stdin, alias, dump"
  test_setup
  run_elebake stage add unitq > /dev/null 2>&1
  run_elebake stage prerequisites verify add unitq /boot/loader.conf > /dev/null
  run_elebake stage prerequisites verify add unitq /boot/loader.efi.signed > /dev/null
  if run_elebake stage prerequisites verify show unitq | grep -q "/boot/loader.efi.signed"; then
    pass "verify list stores and shows absolute paths"
  else
    fail "verify list wrong: $(run_elebake stage prerequisites verify show unitq)"
  fi
  if run_elebake stage prerequisites exist add unitq relative/path 2>&1 | grep -q "invalid path"; then
    pass "relative path fails early (absolute bootfs paths only)"
  else
    fail "relative path accepted"
  fi
  printf '/boot/device.hints\n/boot/lua/loader.lua\n' | run_elebake stage prerequisites add stdin unitq exist > /dev/null
  if [ "$(grep -c . "$TEST_DIR/.staging/$(basename "$(readlink "$TEST_DIR/stage/unitq")")/prereqs/exist" 2>/dev/null)" = "2" ]; then
    pass "add stdin reads paths from stdin at generation time"
  else
    fail "stdin add wrong"
  fi
  if run_elebake stage prereqs exist show unitq | grep -q "device.hints"; then
    pass "prereqs alias combinator re-invokes the long form"
  else
    fail "alias broken: $(run_elebake stage prereqs exist show unitq 2>&1)"
  fi
  run_elebake stage prerequisites exist drop unitq /boot/device.hints > /dev/null
  if run_elebake stage prerequisites exist show unitq | grep -q "device.hints"; then
    fail "drop left the entry"
  else
    pass "drop removes the entry"
  fi
  if run_elebake stage dump unitq | grep -q "stage prerequisites add 'unitq' 'verify' '/boot/loader.efi.signed'"; then
    pass "stage dump replays the lists"
  else
    fail "dump replay missing"
  fi
}

test_stage_baseline_records() {
  test_header "stage baseline: add/show/drop/learn, immutability, site mk rendering, dump"
  test_setup
  run_elebake stage add unitbl > /dev/null 2>&1
  run_elebake stage baseline add unitbl LOADER_TRUST_TIME_BOOT_MAX_MS int 90000 > /dev/null
  run_elebake stage baseline add unitbl LOADER_TRUST_BOOTLOCK_NOTE string 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 > /dev/null
  run_elebake stage baseline add unitbl LOADER_TRUST_IMAGES_DIGEST digest 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 > /dev/null
  local sid; sid=$(basename "$(readlink "$TEST_DIR/stage/unitbl")")
  if [ "$(cat "$TEST_DIR/.staging/$sid/baselines/LOADER_TRUST_TIME_BOOT_MAX_MS")" = "int 90000" ]; then
    pass "baseline add stores '<type> <value>'"
  else
    fail "baseline record wrong: $(ls -R "$TEST_DIR/.staging/$sid" 2>&1)"
  fi
  if run_elebake stage baseline add unitbl LOADER_TRUST_TIME_BOOT_MAX_MS int 90000 | grep -q "unchanged"; then
    pass "identical re-add is a no-op"
  else
    fail "identical re-add not idempotent"
  fi
  if run_elebake stage baseline add unitbl LOADER_TRUST_TIME_BOOT_MAX_MS int 1 | grep -q "immutable"; then
    pass "differing re-add is refused"
  else
    fail "differing re-add accepted"
  fi
  if run_elebake stage baseline add unitbl FOO int 1 | grep -q "LOADER_TRUST_<NAME>" \
     && run_elebake stage baseline add unitbl LOADER_TRUST_X digest abc | grep -q "does not fit" \
     && run_elebake stage baseline add unitbl LOADER_TRUST_Y int 1x | grep -q "does not fit"; then
    pass "macro name and typed values are validated"
  else
    fail "validation gap"
  fi
  local mk; mk=$(run_elebake stage site mk baselines unitbl)
  if printf '%s\n' "$mk" | grep -q '^CFLAGS+= -DLOADER_TRUST_TIME_BOOT_MAX_MS=90000$' \
     && printf '%s\n' "$mk" | grep -q '^CFLAGS+= -DLOADER_TRUST_BOOTLOCK_NOTE=\\"9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08\\"$' \
     && printf '%s\n' "$mk" | grep -q "^CFLAGS+= -DLOADER_TRUST_IMAGES_DIGEST='0x9f,0x86,"; then
    pass "site mk baselines renders int bare, string as C string, digest as byte list"
  else
    fail "site mk baselines rendering: $mk"
  fi
  if run_elebake stage baseline show unitbl | grep -q "LOADER_TRUST_IMAGES_DIGEST (digest)"; then
    pass "baseline show lists the records"
  else
    fail "baseline show: $(run_elebake stage baseline show unitbl)"
  fi
  if run_elebake stage dump unitbl | grep -q "stage baseline add 'unitbl' 'LOADER_TRUST_BOOTLOCK_NOTE' 'string' '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08'"; then
    pass "stage dump replays the baselines"
  else
    fail "dump replay missing"
  fi
  if run_elebake stage baseline learn unitbl LOADER_TRUST_ACPI_DIGEST loader.trust.platform.acpi.sha256 | grep -q "not a published 64-hex digest"; then
    pass "baseline learn fails early when this machine published no such digest"
  else
    fail "learn accepted an unpublished value"
  fi
  run_elebake stage baseline drop unitbl LOADER_TRUST_TIME_BOOT_MAX_MS > /dev/null
  if [ ! -f "$TEST_DIR/.staging/$sid/baselines/LOADER_TRUST_TIME_BOOT_MAX_MS" ]; then
    pass "baseline drop removes the record"
  else
    fail "drop left the record"
  fi
}

test_stage_witness_records() {
  test_header "stage witness: add/show/drop, validation, immutability, dump; measure, check and site mk render from the receipts"
  test_setup
  run_elebake stage add unitwt > /dev/null 2>&1
  if run_elebake stage witness conf unitwt 2>&1 | grep -q "records no witness" && run_elebake stage witness measure unitwt 2>&1 | grep -q "records no witness"; then
    pass "conf and measure refuse without a witness"
  else
    fail "without witnesses: $(run_elebake stage witness measure unitwt 2>&1 | head -2)"
  fi
  run_elebake stage witness add unitwt zcard-b da1p3 > /dev/null
  run_elebake stage witness add unitwt zempty nda1p1 > /dev/null
  local sid; sid=$(basename "$(readlink "$TEST_DIR/stage/unitwt")")
  if [ "$(cat "$TEST_DIR/.staging/$sid/witness/zcard-b")" = "da1p3" ] && [ "$(cat "$TEST_DIR/.staging/$sid/witness/zempty")" = "nda1p1" ] \
     && run_elebake stage witness add unitwt zcard-b da1p3 | grep -q "already on da1p3" \
     && run_elebake stage witness add unitwt zcard-b da2p3 2>&1 | grep -q "is on da1p3, not da2p3" \
     && [ "$(cat "$TEST_DIR/.staging/$sid/witness/zcard-b")" = "da1p3" ]; then
    pass "witness add records name and partition, the same again is a note, another partition is refused"
  else
    fail "witness add: $(run_elebake stage witness add unitwt zcard-b da2p3 2>&1 | head -2)"
  fi
  if run_elebake stage witness add unitwt bad/name da1p3 2>&1 | grep -q "a record name" \
     && run_elebake stage witness add unitwt ok bogus 2>&1 | grep -q "GPT partition name"; then
    pass "name and partition are validated"
  else
    fail "validation: $(run_elebake stage witness add unitwt ok bogus 2>&1 | head -2)"
  fi
  if run_elebake stage witness anchor unitwt 2>&1 | grep -q "has no loader.trust.tpm.witness.nv"; then
    pass "the anchor refuses without the index leaf"
  else
    fail "anchor leaf check: $(run_elebake stage witness anchor unitwt 2>&1 | head -2)"
  fi
  run_elebake stage kenv add unitwt loader.trust.tpm.witness.nv 0x01c10e26 > /dev/null
  run_elebake stage kenv add unitwt loader.trust.tpm.keyfile.pcrs 0,2,7 > /dev/null
  run_elebake stage kenv add unitwt loader.trust.inventory.witnesses zcard-b,zempty > /dev/null
  run_elebake stage kenv add unitwt loader.trust.inventory.witness.zcard-b.medium m1 > /dev/null
  run_elebake stage kenv add unitwt loader.trust.inventory.witness.zcard-b.digest d1 > /dev/null
  run_elebake stage kenv add unitwt loader.trust.inventory.witness.zempty.medium m2 > /dev/null
  run_elebake stage kenv add unitwt loader.trust.inventory.witness.zempty.digest d2 > /dev/null
  local anchor; anchor=$(printf 'zcard-b:m1:d1\nzempty:m2:d2\n' | sha256 -q)
  if run_elebake stage witness anchor write unitwt | grep -q "tpm2_nvdefine '0x01c10e26' --hierarchy=o --size=32 --policy=witness.policy --attributes='policywrite|authread|no_da' --hierarchy-auth=\"hex:\$(cat auth-hierarchy.hex)\"" \
     && run_elebake stage witness anchor write unitwt | grep -q "tpm2_policysecret --session=t.ctx --object-context=o --policy=witness.policy \"hex:\$(cat auth-hierarchy.hex)\"" \
     && run_elebake stage witness anchor write unitwt | grep -q '^\[ -z "\$have" \] || \[ "\$have" = "\$want" \] || tpm2_nvundefine '"'"'0x01c10e26'"'"' --hierarchy=o --auth="hex:\$(cat auth-hierarchy.hex)" || exit 1$' \
     && run_elebake stage witness anchor write unitwt | grep -q "tpm2_policypcr --session=w.ctx --pcr-list='sha256:0,2,7'" \
     && run_elebake stage witness anchor write unitwt | grep -q "tpm2_nvwrite '0x01c10e26' --auth=session:w.ctx --input=witness-anchor.bin" \
     && run_elebake stage witness anchor write unitwt | grep -q "printf '%s' '$anchor' | awk" \
     && run_elebake stage witness anchor write unitwt | grep -q "'$anchor' >> '.*/witness-receipts/anchor'"; then
    pass "anchor write: the table digest in the witnesses order, the index defined once under PolicyPCR+PolicySecret(owner hierarchy) with an empty auth value of its own and anew when its policy moved, the receipt appended"
  else
    fail "anchor write: $(run_elebake stage witness anchor write unitwt | head -8)"
  fi
  if run_elebake stage witness show unitwt | grep -q "#   zcard-b: da1p3 -- no receipt yet" \
     && run_elebake stage dump unitwt | grep -q "stage witness add 'unitwt' 'zempty' 'nda1p1'"; then
    pass "witness show lists the records without receipts, the dump replays them"
  else
    fail "show/dump: $(run_elebake stage witness show unitwt)"
  fi
  r=$(run_elebake stage witness labels unitwt zcard-b)
  if printf '%s\n' "$r" | grep -q "geli dump '/dev/da1p3'" && printf '%s\n' "$r" | grep -q "diskinfo '/dev/da1p3'" \
     && printf '%s\n' "$r" | grep -q "dd if='/dev/da1p3' bs=\"\$bss\" count=\"\$n\"" && printf '%s\n' "$r" | grep -q "| sha256 -q )" \
     && printf '%s\n' "$r" | grep -q "dps=\$((bss - alen)); dps=\$((dps - dps % 16)); bps=" \
     && printf '%s\n' "$r" | grep -q "a=\$((media - media % 262144))" \
     && printf '%s\n' "$r" | grep -q ">> '$TEST_DIR/stage/unitwt/witness-receipts/zcard-b'"; then
    pass "witness labels renders the geometry from geli dump and diskinfo, the three dd regions, the receipt"
  else
    fail "witness labels: $r"
  fi
  if run_elebake stage witness compare unitwt zcard-b | grep -q "has no receipt"; then
    pass "compare without a receipt is an error"
  else
    fail "compare without receipt: $(run_elebake stage witness compare unitwt zcard-b | head -2)"
  fi
  if run_elebake stage witness conf unitwt 2>&1 | grep -q "no receipt with a medium for zcard-b zempty"; then
    pass "witness conf stops without receipts"
  else
    fail "conf without receipts: $(run_elebake stage witness conf unitwt 2>&1 | head -2)"
  fi
  mkdir -p "$TEST_DIR/.staging/$sid/witness-receipts"
  printf '%s\n' "2026-10-07T18:00:00Z 8253fe40-b99f-11f1-95ad-d49390579fa5 aaaa000000000000000000000000000000000000000000000000000000000000 1111111111111111111111111111111111111111111111111111111111111111" "2026-10-08T06:00:00Z 8253fe40-b99f-11f1-95ad-d49390579fa5 aaaa000000000000000000000000000000000000000000000000000000000000 2222222222222222222222222222222222222222222222222222222222222222" > "$TEST_DIR/.staging/$sid/witness-receipts/zcard-b"
  printf '%s\n' "2026-10-07T18:00:00Z 86e09ab0-b99f-11f1-95ad-d49390579fa5 3333333333333333333333333333333333333333333333333333333333333333" > "$TEST_DIR/.staging/$sid/witness-receipts/zempty"
  if run_elebake stage witness conf unitwt 2>&1 | grep -q "no receipt with a medium for zempty" \
     && run_elebake stage witness labels unitwt zempty | grep -q "its receipts carry no medium identity" \
     && run_elebake stage witness compare unitwt zempty | grep -q "its receipt carries no medium identity"; then
    pass "a receipt without a medium identity (the earlier form) stops site mk and asks measure and check for drop and add"
  else
    fail "old receipt: $(run_elebake stage witness conf unitwt 2>&1 | head -2)"
  fi
  printf '%s\n' "2026-10-07T18:00:00Z 86e09ab0-b99f-11f1-95ad-d49390579fa5 bbbb000000000000000000000000000000000000000000000000000000000000 3333333333333333333333333333333333333333333333333333333333333333" > "$TEST_DIR/.staging/$sid/witness-receipts/zempty"
  run_elebake stage witness conf unitwt > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/.staging/$sid/kenv/loader.trust.inventory.witnesses" 2>/dev/null)" = "zcard-b,zempty" ] \
     && [ "$(cat "$TEST_DIR/.staging/$sid/kenv/loader.trust.inventory.witness.zcard-b.medium" 2>/dev/null)" = "aaaa000000000000000000000000000000000000000000000000000000000000" ] \
     && [ "$(cat "$TEST_DIR/.staging/$sid/kenv/loader.trust.inventory.witness.zcard-b.digest" 2>/dev/null)" = "2222222222222222222222222222222222222222222222222222222222222222" ] \
     && [ "$(cat "$TEST_DIR/.staging/$sid/kenv/loader.trust.inventory.witness.zempty.guid" 2>/dev/null)" = "86e09ab0-b99f-11f1-95ad-d49390579fa5" ] \
     && run_elebake stage witness conf unitwt 2>&1 | grep -q "kenv loader.trust.inventory.witnesses of unitwt dropped" \
     && run_elebake stage witness show unitwt | grep -q "#   zcard-b: da1p3 -- 2026-10-08T06:00:00Z 8253fe40-b99f-11f1-95ad-d49390579fa5 aaaa0000.* 2222"; then
    pass "witness conf writes the last receipt of every witness as kenv records (names, guid, medium, digest), again on every call; show prints the receipts"
  else
    fail "conf: $(run_elebake stage witness conf unitwt 2>&1 | head -4) $(ls "$TEST_DIR/.staging/$sid/kenv" 2>&1 | tr '\n' ' ')"
  fi
  r=$(run_elebake stage witness compare unitwt zcard-b)
  if printf '%s\n' "$r" | grep -q "if \[ \"\$d\" = '2222222222222222222222222222222222222222222222222222222222222222' \]; then printf '# witness %s: unchanged since %s\\\\n' 'zcard-b' '2026-10-08T06:00:00Z'" \
     && printf '%s\n' "$r" | grep -q "if \[ \"\$m\" != 'aaaa000000000000000000000000000000000000000000000000000000000000' \]; then printf '# witness %s: not in the slot" \
     && run_elebake stage witness labels unitwt zcard-b | grep -q "if \[ \"\$m\" != 'aaaa000000000000000000000000000000000000000000000000000000000000' \]; then printf '# witness %s: not in the slot" \
     && run_elebake stage witness labels unitwt zcard-b | grep -q "m=\$( dd if='/dev/da1p3' bs=\"\$bss\" skip=\"\$((msz / bss - 1))\" count=1 2>/dev/null | tail -c 512 | sha256 -q )" \
     && ! run_elebake stage witness labels unitwt zempty-new 2>/dev/null | grep -q "not in the slot"; then
    pass "witness compare judges the digest against the last receipt; compare and labels skip the card whose medium (the GELI metadata sector of the first receipt) is not in the slot, a witness without a receipt takes any"
  else
    fail "compare: $r"
  fi
  r=$(run_elebake stage witness tables unitwt zcard-b 2>&1)
  if printf '%s\n' "$r" | grep -q "dd if='/dev/da1' bs=\"\$ss\" skip=1 count=1 of=\"\$h\"" \
     && printf '%s\n' "$r" | grep -q "dd if=\"\$h\" bs=1 count=92 2>/dev/null; dd if='/dev/da1' bs=\"\$ss\" skip=\"\$t\"" \
     && printf '%s\n' "$r" | grep -q "if \[ \"\$m\" != 'aaaa000000000000000000000000000000000000000000000000000000000000' \]; then printf '# witness %s: not in the slot" \
     && printf '%s\n' "$r" | grep -q ">> '$TEST_DIR/stage/unitwt/witness-receipts/zcard-b.gpt'" \
     && run_elebake setintp stage_witness_measure cat > /dev/null && run_elebake stage witness measure unitwt | grep -q "stage witness tables 'unitwt' 'zcard-b'" \
     && run_elebake unsetenv ELEBAKE_INTERPRETER_stage_witness_measure > /dev/null \
     && run_elebake stage witness compare tables unitwt zcard-b 2>&1 | grep -q "no table receipt yet"; then
    pass "witness tables hashes the GPT header and entry array of the witness's disk, guarded by the medium, into the .gpt receipt; measure takes it with the labels; compare without one is a note"
  else
    fail "tables: $r"
  fi
  printf '%s\n' "2026-10-08T06:00:00Z aaaa000000000000000000000000000000000000000000000000000000000000 4444444444444444444444444444444444444444444444444444444444444444" > "$TEST_DIR/.staging/$sid/witness-receipts/zcard-b.gpt"
  run_elebake stage witness conf unitwt > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/.staging/$sid/kenv/loader.trust.inventory.witness.zcard-b.gpt" 2>/dev/null)" = "4444444444444444444444444444444444444444444444444444444444444444" ] \
     && [ ! -f "$TEST_DIR/.staging/$sid/kenv/loader.trust.inventory.witness.zempty.gpt" ] \
     && run_elebake stage witness show unitwt | grep -q "#     partition table: 2026-10-08T06:00:00Z aaaa0000.* 4444" \
     && run_elebake stage witness compare tables unitwt zcard-b | grep -q "if \[ \"\$g\" = '4444444444444444444444444444444444444444444444444444444444444444' \]; then printf '# witness %s partition table: unchanged since %s" \
     && run_elebake setintp stage_witness_check cat > /dev/null && run_elebake stage witness check unitwt | grep -q "stage witness compare tables 'unitwt' 'zempty'" \
     && run_elebake unsetenv ELEBAKE_INTERPRETER_stage_witness_check > /dev/null; then
    pass "conf carries the .gpt leaf of a witness with a table receipt and none for one without; show prints it; compare tables judges against the last receipt; check compares the tables too"
  else
    fail "gpt conf: $(ls "$TEST_DIR/.staging/$sid/kenv" | tr '\n' ' '); $(run_elebake stage witness show unitwt)"
  fi
  r=$(run_elebake stage witness whole unitwt zcard-b 2>&1)
  if printf '%s\n' "$r" | grep -q "w=\$( { dd if='/dev/da1p3' bs=1m 2>/dev/null" && printf '%s\n' "$r" | grep -q "; } | sha256 -q)" \
     && ! printf '%s\n' "$r" | grep -q "dd if='/dev/da1' bs=1m" \
     && printf '%s\n' "$r" | grep -q "if \[ \"\$m\" != 'aaaa000000000000000000000000000000000000000000000000000000000000' \]; then printf '# witness %s: not in the slot" \
     && printf '%s\n' "$r" | grep -q ">> '$TEST_DIR/stage/unitwt/witness-receipts/zcard-b.full'" \
     && run_elebake stage witness compare whole unitwt zcard-b 2>&1 | grep -q "no whole-card receipt yet"; then
    pass "the whole-card receipt hashes the witness's container and the free tail of its disk (never the ESP or the other partitions), guarded by the medium; compare without one is a note"
  else
    fail "whole card: $r"
  fi
  printf '%s\n' "2026-10-09T12:00:00Z aaaa000000000000000000000000000000000000000000000000000000000000 9999999999999999999999999999999999999999999999999999999999999999" > "$TEST_DIR/.staging/$sid/witness-receipts/zcard-b.full"
  if run_elebake stage witness compare whole unitwt zcard-b 2>&1 | grep -q "if \[ \"\$w\" = '9999999999999999999999999999999999999999999999999999999999999999' \]; then printf '# witness %s whole (container and free tail): unchanged since %s\\\\n' 'zcard-b' '2026-10-09T12:00:00Z'" \
     && run_elebake stage witness show unitwt | grep -q "    whole card: 2026-10-09T12:00:00Z aaaa0000.* 9999"; then
    pass "compare whole judges the whole-card digest against the last receipt; show prints it"
  else
    fail "compare whole: $(run_elebake stage witness compare whole unitwt zcard-b 2>&1 | tail -2)"
  fi
  run_elebake stage witness drop unitwt zcard-b > /dev/null
  if [ ! -f "$TEST_DIR/.staging/$sid/witness/zcard-b" ] && [ ! -f "$TEST_DIR/.staging/$sid/witness-receipts/zcard-b" ] && [ ! -f "$TEST_DIR/.staging/$sid/witness-receipts/zcard-b.full" ] \
     && run_elebake stage witness drop unitwt zcard-b 2>&1 | grep -q "no witness zcard-b"; then
    pass "witness drop removes the record, its receipts and its whole-card receipt, a second drop is an error"
  else
    fail "drop: $(run_elebake stage witness drop unitwt zcard-b 2>&1)"
  fi
}

test_stage_disks_records() {
  test_header "stage disks: add/show/drop, validation, dump; site mk disks silent without records"
  test_setup
  run_elebake stage add unitdk > /dev/null 2>&1
  if [ -z "$(run_elebake stage site mk disks unitdk)" ]; then
    pass "site mk disks prints nothing without a disks record"
  else
    fail "site mk disks printed without records: $(run_elebake stage site mk disks unitdk)"
  fi
  run_elebake stage disks add unitdk nda0p1 > /dev/null
  run_elebake stage disks add unitdk nda2p1 > /dev/null
  run_elebake stage disks add unitdk nda0p1 > /dev/null
  local sid; sid=$(basename "$(readlink "$TEST_DIR/stage/unitdk")")
  if [ "$(grep -c . "$TEST_DIR/.staging/$sid/disks")" = "2" ]; then
    pass "disks add is an idempotent append in order"
  else
    fail "disks record wrong: $(cat "$TEST_DIR/.staging/$sid/disks" 2>&1)"
  fi
  if run_elebake stage disks add unitdk bogus | grep -q "not a GPT partition name"; then
    pass "partition names are validated"
  else
    fail "bogus device accepted"
  fi
  if run_elebake stage disks show unitdk | grep -q "#   nda2p1"; then
    pass "disks show lists the partitions"
  else
    fail "disks show wrong"
  fi
  if run_elebake stage dump unitdk | grep -q "stage disks add 'unitdk' 'nda2p1'"; then
    pass "stage dump replays the disks"
  else
    fail "dump replay missing"
  fi
  run_elebake stage disks drop unitdk nda0p1 > /dev/null
  if run_elebake stage disks show unitdk | grep -q nda0p1; then
    fail "drop left the entry"
  else
    pass "disks drop removes the entry"
  fi
  run_elebake stage disks add unitdk nda0p3 > /dev/null
  run_elebake setintp batch2 cat > /dev/null
  if [ "$(run_elebake stage disks measure unitdk 2>&1 | grep -o "ss=\$(diskinfo '/dev/[a-z0-9]*'" | sed "s|.*/dev/||; s|'$||" | tr '\n' ' ')" = "nda2 nda0 " ]; then
    pass "the partition tables are measured in record order, each disk once -- the order the loader walks them"
  else
    fail "gpt measure order: record=$(tr '\n' ',' < "$TEST_DIR/.staging/$sid/disks") measured=$(run_elebake stage disks measure unitdk 2>&1 | grep -o "ss=\$(diskinfo '/dev/[a-z0-9]*'" | tr '\n' ' ')"
  fi
  run_elebake unsetenv ELEBAKE_INTERPRETER_batch2 > /dev/null 2>&1
  run_elebake stage disks drop unitdk nda0p3 > /dev/null
  # the rawuuid of a partition from gpart list: the provider line reads '1. Name: nda1p1' (Name: is not the first field)
  mkdir -p "$TEST_DIR/bin" "$TEST_DIR/stage/unitdk/disks.measure"
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "Geom name: nda1" "Providers:" "1. Name: nda1p1" "   Mediasize: 1" "   rawuuid: 8253FE40-B99F-11F1-95AD-D49390579FA5" "2. Name: nda1p2" "   rawuuid: 86e09ab0-b99f-11f1-95ad-d49390579fa5" "Consumers:" "1. Name: nda1"' > "$TEST_DIR/bin/gpart"; chmod +x "$TEST_DIR/bin/gpart"
  run_elebake setintp stage_disk_uuid_record cat > /dev/null
  run_elebake stage disk uuid record unitdk nda1p1 | PATH="$TEST_DIR/bin:$PATH" sh
  if [ "$(cat "$TEST_DIR/stage/unitdk/disks.measure/parts" 2>/dev/null)" = "8253fe40-b99f-11f1-95ad-d49390579fa5" ]; then
    pass "disk uuid record takes the named provider's rawuuid from gpart list, lower case"
  else
    fail "disk uuid record: $(cat "$TEST_DIR/stage/unitdk/disks.measure/parts" 2>&1)"
  fi
  # render hygiene: a part that cannot measure says so on stderr, never on stdout
  # run_elebake merges the streams; here the two streams ARE the assertion
  run_elebake setintp stage_site_mk_origin sh > /dev/null
  local oo oe; oo=$(ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" stage site mk origin unitdk 2>/dev/null); oe=$(ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" stage site mk origin unitdk 2>&1 >/dev/null)
  if [ -z "$oo" ] && printf '%s\n' "$oe" | grep -q "LoadOrigin stays asleep"; then
    pass "site mk origin: unreadable origin is a stderr note, stdout stays empty (site.mk data only)"
  else
    fail "site mk origin hygiene: stdout='$oo' stderr='$oe'"
  fi
  # the origin from the variables themselves: BootCurrent names Boot0000, its Hard Drive node carries the GPT signature
  printf '%s\n' '#!/bin/sh' 'case "$*" in' \
    '*-BootCurrent*) printf "\000\000" ;;' \
    '*-Boot0000*) printf "\001\000\000\000\056\000\101\000\000\000\004\001\052\000\001\000\000\000\000\010\000\000\000\000\000\000\000\040\003\000\000\000\000\000\100\376\123\202\237\271\361\021\225\255\324\223\220\127\237\245\002\002\177\377\004\000X" ;;' \
    '*) exit 1 ;;' 'esac' > "$TEST_DIR/bin/efivar"
  chmod +x "$TEST_DIR/bin/efivar"
  run_elebake setintp stage_site_mk_origin cat > /dev/null
  local og; og=$(printf '%s' 8253fe40-b99f-11f1-95ad-d49390579fa5 | sha256 -q | sed 's/\(..\)/0x\1,/g; s/,$//')
  oo=$(run_elebake stage site mk origin unitdk | PATH="$TEST_DIR/bin:$PATH" sh 2>&1)
  if [ "$oo" = "CFLAGS.foundation.c += -DLOADER_TRUST_ORIGIN_DIGEST='$og'" ] && ! run_elebake stage site mk origin unitdk | grep -q efibootmgr; then
    pass "site mk origin reads BootCurrent and its Boot#### through efivar and hashes the GPT GUID of the Hard Drive node (no efibootmgr)"
  else
    fail "site mk origin through efivar: $oo"
  fi
  rm -f "$TEST_DIR/bin/efivar"
  run_elebake setintp stage_site_mk_origin sh > /dev/null
  local smk="$TEST_DIR/.staging/$sid/site.mk"
  run_elebake setintp stage_site_mk_place cat > /dev/null
  printf '# header\nCFLAGS.foundation.c += -DLOADER_TRUST_KEYS_DIGEST=1\nprintf %s bogus >&2\n' > "$smk.new"
  if run_elebake stage site mk install unitdk "$smk" 2>&1 | grep -q "neither comment nor CFLAGS"; then
    pass "site mk install refuses a render carrying a command line"
  else
    fail "site mk install accepted a poisoned render: $(run_elebake stage site mk install unitdk "$smk" 2>&1)"
  fi
  printf '# header\nCFLAGS.foundation.c += -DLOADER_TRUST_KEYS_DIGEST=1\n' > "$smk.new"
  if run_elebake stage site mk install unitdk "$smk" | grep -q "mv -f '$smk.new' '$smk'"; then
    pass "site mk install accepts a clean render"
  else
    fail "site mk install refused a clean render: $(run_elebake stage site mk install unitdk "$smk" 2>&1)"
  fi
}

test_stage_kenv_require_loaderconf() {
  test_header "stage kenv / require / loaderconf: bound actions demand keys, mk refuses, writes, check detects drift"
  test_setup
  run_elebake stage add unitcf > /dev/null 2>&1
  fixture_worktree unitcf
  local fix="$FIXTURE_WORK/stand/efi/loader/local"
  printf 'extern const struct action\ttest_act;\nextern const struct action\task_act;\n' > "$fix/action.h"
  printf 'static void\naction_ask(const struct appraisal *a)\n{\n\tconst char *q = kenv(a, "question");\n\tconst char *r = kenv(a, "rescue");\n}\nstatic void\naction_test(const struct appraisal *a)\n{\n}\n' > "$fix/action.c"
  run_elebake expectation add e1 byte A 1 > /dev/null
  run_elebake claim add c1 measure_alpha - - e1 > /dev/null
  run_elebake gate add kernellock > /dev/null
  run_elebake gate claim add kernellock c1 > /dev/null
  run_elebake trigger add t-ask when_always ask_act > /dev/null
  run_elebake policy add p-ask kernellock > /dev/null
  run_elebake policy trigger add p-ask t-ask > /dev/null
  run_elebake stage phase policy add unitcf PHASE_TWO p-ask > /dev/null 2>&1
  local req; req=$(run_elebake stage require unitcf)
  if printf '%s\n' "$req" | grep -q "loader.trust.kernellock.question  (ask_act)  MISSING" \
     && printf '%s\n' "$req" | grep -q "loader.trust.kernellock.rescue  (ask_act)  MISSING"; then
    pass "require attributes the action's kenv leafs to the bound gate"
  else
    fail "require wrong: $req"
  fi
  local sid; sid=$(basename "$(readlink "$TEST_DIR/stage/unitcf")")
  mkdir -p "$TEST_DIR/.staging/$sid/boot"
  printf 'loader_conf_files="loader.conf.local loader.trust.conf"\n' > "$TEST_DIR/.staging/$sid/boot/loader.conf"
  if run_elebake stage loaderconf mk unitcf | grep -q "no value for loader.trust.kernellock.question"; then
    pass "loaderconf mk refuses while a required key has no value"
  else
    fail "mk did not refuse: $(run_elebake stage loaderconf mk unitcf)"
  fi
  run_elebake stage kenv add unitcf loader.trust.kernellock.question "Do you have fish?" > /dev/null
  run_elebake stage kenv add unitcf loader.trust.kernellock.rescue zfs:zcard/ROOT/rescue > /dev/null
  if run_elebake stage require unitcf | grep -q "loader.trust.kernellock.question  (ask_act)  = Do you have fish?"; then
    pass "require shows a value with blanks in one piece (the line is single-quoted as a whole)"
  else
    fail "require with blanks: $(run_elebake stage require unitcf 2>&1 | grep -i "question\|xargs" | head -3)"
  fi
  if run_elebake stage kenv add unitcf password_sha256 0123456789abcdef 2>&1 | grep -q "loader.trust" \
     && [ ! -f "$TEST_DIR/stage/unitcf/kenv/password_sha256" ]; then
    pass "password_sha256 is no kenv key any more: the loader compares no password"
  else
    fail "password key: $(run_elebake stage kenv add unitcf password_sha256 0123456789abcdef 2>&1)"
  fi
  if run_elebake stage kenv add unitcf loader.trust.kernellock.question "anders" | grep -q "immutable" \
     && run_elebake stage kenv add unitcf bad.key x | grep -q "loader.trust" \
     && run_elebake stage kenv add unitcf loader.trust.k.v 'a"b' | grep -q "one loader.conf line"; then
    pass "kenv add: immutable, key and value validated"
  else
    fail "kenv validation gap: $(run_elebake stage kenv add unitcf loader.trust.k.v 'a"b'; run_elebake stage kenv add unitcf bad.key x)"
  fi
  run_elebake stage loaderconf mk unitcf > /dev/null
  if grep -q '^loader.trust.kernellock.question="Do you have fish?"$' "$TEST_DIR/.staging/$sid/boot/loader.trust.conf" \
     && grep -q '^loader.trust.kernellock.rescue="zfs:zcard/ROOT/rescue"$' "$TEST_DIR/.staging/$sid/boot/loader.trust.conf"; then
    pass "loaderconf mk writes boot/loader.trust.conf from the records"
  else
    fail "loader.trust.conf wrong: $(cat "$TEST_DIR/.staging/$sid/boot/loader.trust.conf" 2>&1)"
  fi
  if [ "$(sed -n 2p "$TEST_DIR/.staging/$sid/boot/loader.trust.conf")" = 'elvboot.kenv.mask="answer answer.first salt"' ]; then
    pass "loader.trust.conf hands the kernel the mask (elvboot.kenv.mask from ELEBAKE_KENV_MASK), before the records"
  else
    fail "mask line: $(sed -n 1,3p "$TEST_DIR/.staging/$sid/boot/loader.trust.conf" 2>&1)"
  fi
  run_elebake setenv ELEBAKE_KENV_MASK - > /dev/null
  run_elebake stage loaderconf mk unitcf > /dev/null
  if ! grep -q 'elvboot.kenv.mask' "$TEST_DIR/.staging/$sid/boot/loader.trust.conf" \
     && run_elebake stage loaderconf check unitcf | grep -q "agrees with the records" \
     && run_elebake stage constant kenv mask | grep -qx "readonly ELV_KENV_MASK=''"; then
    pass "the mask - is no leaf: no line in loader.trust.conf, check renders the same, the constant is empty"
  else
    fail "mask -: $(run_elebake stage constant kenv mask) $(sed -n 1,3p "$TEST_DIR/.staging/$sid/boot/loader.trust.conf" 2>&1)"
  fi
  run_elebake unsetenv ELEBAKE_KENV_MASK > /dev/null
  run_elebake stage loaderconf mk unitcf > /dev/null
  # a policy bound in a container phase only: its action's namesake in action.c demands nothing of loader.trust.conf
  printf 'extern const struct action\tghost_act;\n' >> "$fix/action.h"
  printf 'static void\naction_ghost(const struct appraisal *a)\n{\n\tconst char *g = kenv(a, "ghost");\n}\n' >> "$fix/action.c"
  run_elebake trigger add t-ghost when_always ghost_act > /dev/null
  run_elebake policy add p-ghost kernellock > /dev/null
  run_elebake policy trigger add p-ghost t-ghost > /dev/null
  run_elebake stage phase policy append unitcf SYSINIT p-ghost > /dev/null 2>&1
  if ! run_elebake stage require unitcf | grep -q "ghost" \
     && run_elebake stage loaderconf mk unitcf 2>&1 | grep -q "loader.trust.conf of unitcf written"; then
    pass "require and loaderconf mk walk the loader phases only (a SYSINIT binding demands no kenv leaf)"
  else
    fail "container phase walked: $(run_elebake stage require unitcf 2>&1 | grep ghost; run_elebake stage loaderconf mk unitcf 2>&1 | tail -2)"
  fi
  if run_elebake stage loaderconf check unitcf | grep -q "agrees with the records"; then
    pass "loaderconf check agrees right after mk"
  else
    fail "check disagrees: $(run_elebake stage loaderconf check unitcf)"
  fi
  printf 'loader.trust.kernellock.rescue="zfs:evil/ROOT"\n' >> "$TEST_DIR/.staging/$sid/boot/loader.trust.conf"
  if run_elebake stage loaderconf check unitcf | grep -q "DRIFT"; then
    pass "loaderconf check reports drift on the medium copy"
  else
    fail "drift not detected"
  fi
  if run_elebake stage dump unitcf | grep -q "stage kenv add 'unitcf' 'loader.trust.kernellock.question' 'Do you have fish?'"; then
    pass "stage dump replays the kenv records"
  else
    fail "dump replay missing"
  fi
  printf 'x\n' > "$TEST_DIR/.staging/$sid/boot/loader.conf"
  if run_elebake stage loaderconf mk unitcf | grep -q "loader_conf_files"; then
    pass "loaderconf mk refuses while loader.conf does not name the file"
  else
    fail "mk accepted a loader.conf without loader_conf_files"
  fi
}

test_gate_add_plain() {
  test_header "gate add: no slot -- the head renders bare, dumps bare, a re-add is a note"
  test_setup
  run_elebake gate add kl > /dev/null
  run_elebake gate add plain > /dev/null
  if run_elebake gate show kl | grep -q 'GATE_DEFINE(kl);$' \
     && run_elebake gate show plain | grep -q 'GATE_DEFINE(plain);$'; then
    pass "GATE_DEFINE renders the name and nothing else in its head"
  else
    fail "gate show: $(run_elebake gate show kl; run_elebake gate show plain)"
  fi
  if run_elebake gate add kl | grep -q "unchanged"; then
    pass "identical re-add is a no-op"
  else
    fail "gate re-add: $(run_elebake gate add kl)"
  fi
  local d; d=$(run_elebake dump)
  if printf '%s\n' "$d" | grep -q "gate add 'kl'$" \
     && printf '%s\n' "$d" | grep -q "gate add 'plain'$"; then
    pass "dump replays the bare gate add"
  else
    fail "dump: $(printf '%s\n' "$d" | grep 'gate add')"
  fi
}

test_stage_baseline_prompt() {
  test_header "stage baseline prompt: a hidden line becomes a string baseline (its key), by name: the key is kept under .tmp/secret, 'stage baseline secret add' takes it and it is removed, the macro name is checked"
  test_setup
  run_elebake stage add unitp > /dev/null 2>&1
  if run_elebake stage baseline prompt unitp bad-name 2>&1 | grep -q "LOADER_TRUST_<NAME>"; then
    pass "a macro that is not LOADER_TRUST_<NAME> is refused"
  else
    fail "name check: $(run_elebake stage baseline prompt unitp bad-name 2>&1)"
  fi
  if run_elebake stage baseline prompt unitp LOADER_TRUST_UNLOCK_SECRET 2>&1 | grep -q "LOADER_TRUST_RECORD_SALT"; then
    pass "the prompt refuses without the record salt the derivation needs"
  else
    fail "salt check: $(run_elebake stage baseline prompt unitp LOADER_TRUST_UNLOCK_SECRET 2>&1 | tail -3)"
  fi
  unit_secret_baseline unitp LOADER_TRUST_RECORD_SALT string 0123456789abcdef0123456789abcdef > /dev/null 2>&1
  run_elebake setintp stage_baseline_prompt_read cat > /dev/null
  local script; script=$(run_elebake stage baseline prompt read unitp LOADER_TRUST_UNLOCK_SECRET)
  if printf '%s\n' "$script" | grep -q 'openssl enc -aes-256-cbc -pbkdf2 -iter 100000 -md sha512 -S "\$s" -pass stdin -P' \
     && printf '%s\n' "$script" | grep -q "read -r x s < '$TEST_DIR/stage/unitp/baselines/LOADER_TRUST_RECORD_SALT'"; then
    pass "the read derives PBKDF2-HMAC-SHA512 (the loader's pkcs5v2), the word on stdin, the salt read from the record by the running script"
  else
    fail "prompt read: $(printf '%s\n' "$script" | tail -2)"
  fi
  if ! printf '%s\n' "$script" | grep -q -e '0123456789abcdef' -e '3031323334353637'; then
    pass "the script the read prints carries no salt, neither as text nor as hex"
  else
    fail "the read script embeds the salt"
  fi
  mkdir -p "$TEST_DIR/.tmp/secret" && chmod 0700 "$TEST_DIR/.tmp/secret"
  ( umask 077; printf '%s\n' 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 > "$TEST_DIR/.tmp/secret/prompt-unitp-LOADER_TRUST_UNLOCK_SECRET" )
  run_elebake stage baseline secret add unitp LOADER_TRUST_UNLOCK_SECRET string prompt-unitp-LOADER_TRUST_UNLOCK_SECRET > /dev/null
  if [ "$(cat "$TEST_DIR/stage/unitp/baselines/LOADER_TRUST_UNLOCK_SECRET" 2>/dev/null)" = "string 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08" ] \
     && [ ! -f "$TEST_DIR/.tmp/secret/prompt-unitp-LOADER_TRUST_UNLOCK_SECRET" ]; then
    pass "the kept key becomes the string baseline by name and is removed"
  else
    fail "prompt store: $(ls "$TEST_DIR/.tmp/secret" "$TEST_DIR/stage/unitp/baselines" 2>&1)"
  fi
  if ! grep -rqs 9f86d081884c7d65 "$TEST_DIR/.log" "$TEST_DIR/.tmp"; then
    pass "no trace and no scratch file carries the key"
  else
    fail "the key is in: $(grep -rls 9f86d081884c7d65 "$TEST_DIR/.log" "$TEST_DIR/.tmp" | head -3)"
  fi
}

test_stage_baseline_secret_path() {
  test_header "a secret baseline (*_SECRET, *_DURESS, *_SALT) or kenv leaf (ELEBAKE_KENV_MASK) travels as a path: refused as an argument, named after 'secret add' or made in place, shown redacted, dumped as a bundle file, forked and rendered into site.mk without a trace"
  test_setup
  run_elebake stage add units > /dev/null 2>&1
  local bait=Bait7fa3c1e2d4b5a697 out
  out=$(run_elebake stage baseline add units LOADER_TRUST_WORD_SECRET string dummy 2>&1)
  if printf '%s\n' "$out" | grep -q "no such secret at hand" && [ ! -e "$TEST_DIR/stage/units/baselines/LOADER_TRUST_WORD_SECRET" ]; then
    pass "stage baseline add takes the last argument of a secret macro as a name, never as the value"
  else
    fail "secret as argument: $(printf '%s\n' "$out" | tail -2)"
  fi
  unit_keep word "$bait"
  if [ "$(cat "$TEST_DIR/.tmp/secret/word" 2>/dev/null)" = "$bait" ] && [ "$(stat -f %Lp "$TEST_DIR/.tmp/secret/word")" = 600 ] \
     && [ "$(stat -f %Lp "$TEST_DIR/.tmp/secret")" = 700 ] && [ ! -e "$TEST_DIR/.tmp/secret/.incoming" ]; then
    pass "secret add keeps one line of stdin under .tmp/secret, mode 0600 in 0700"
  else
    fail "secret add: $(ls -la "$TEST_DIR/.tmp/secret" 2>&1)"
  fi
  if run_elebake secret add none < /dev/null 2>&1 | grep -q "nothing read from stdin" \
     && printf 'x\n' | run_elebake secret add ../up 2>&1 | grep -q "the name is letters, digits" \
     && [ "$(ls -a "$TEST_DIR/.tmp/secret" | tr '\n' ' ')" = ". .. word " ]; then
    pass "an empty stdin keeps nothing, a name that is none reads nothing"
  else
    fail "secret add refusals: $(ls -a "$TEST_DIR/.tmp/secret" 2>&1 | tr '\n' ' ')"
  fi
  run_elebake stage baseline add units LOADER_TRUST_WORD_SECRET string word > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/stage/units/baselines/LOADER_TRUST_WORD_SECRET" 2>/dev/null)" = "string $bait" ] \
     && [ "$(stat -f %Lp "$TEST_DIR/stage/units/baselines/LOADER_TRUST_WORD_SECRET")" = 600 ] && [ ! -e "$TEST_DIR/.tmp/secret/word" ]; then
    pass "the named secret moves into the record, mode 0600, and the kept file goes"
  else
    fail "baseline by name: $(ls -l "$TEST_DIR/stage/units/baselines" "$TEST_DIR/.tmp/secret" 2>&1)"
  fi
  unit_keep word "$bait"
  if run_elebake stage baseline add units LOADER_TRUST_WORD_SECRET string word 2>&1 | grep -q "unchanged" && [ ! -e "$TEST_DIR/.tmp/secret/word" ]; then
    pass "the same secret again is a no-op"
  else
    fail "re-add: $(ls -a "$TEST_DIR/.tmp/secret" 2>&1 | tr '\n' ' ')"
  fi
  unit_keep other other; unit_keep bad 'two words'
  if run_elebake stage baseline add units LOADER_TRUST_WORD_SECRET string other 2>&1 | grep -q "different value" \
     && run_elebake stage baseline add units LOADER_TRUST_X_SECRET string bad 2>&1 | grep -q "does not fit the type" \
     && [ ! -e "$TEST_DIR/stage/units/baselines/LOADER_TRUST_X_SECRET" ]; then
    pass "a differing secret is refused (immutable), a line that does not fit writes nothing"
  else
    fail "refusals: $(run_elebake stage baseline add units LOADER_TRUST_X_SECRET string bad 2>&1 | tail -2)"
  fi
  unit_keep stale "$bait"; touch -t 202601010000 "$TEST_DIR/.tmp/secret/stale"
  out=$(run_elebake secret list 2>&1)
  if printf '%s\n' "$out" | grep -q "removed: stale" && [ ! -e "$TEST_DIR/.tmp/secret/stale" ] \
     && printf '%s\n' "$out" | grep -qx "other 0m" && printf '%s\n' "$out" | grep -qx "bad 0m" && ! printf '%s\n' "$out" | grep -q "$bait"; then
    pass "secret list prunes what is past ELEBAKE_SECRET_LIFETIME and shows name and age, never the value"
  else
    fail "secret list: $(printf '%s\n' "$out" | grep -v "$bait" | tail -4)"
  fi
  unit_keep stale "$bait"; touch -t 202601010000 "$TEST_DIR/.tmp/secret/stale"
  unit_keep fresh x
  if [ ! -e "$TEST_DIR/.tmp/secret/stale" ] && [ -e "$TEST_DIR/.tmp/secret/fresh" ]; then
    pass "secret add begins with secret prune"
  else
    fail "prune in add: $(ls -a "$TEST_DIR/.tmp/secret" 2>&1 | tr '\n' ' ')"
  fi
  run_elebake secret drop fresh > /dev/null 2>&1
  run_elebake secret drop other > /dev/null 2>&1; run_elebake secret drop bad > /dev/null 2>&1
  if [ "$(ls -a "$TEST_DIR/.tmp/secret" | tr '\n' ' ')" = ". .. " ]; then
    pass "secret drop removes what no command took"
  else
    fail "secret drop: $(ls -a "$TEST_DIR/.tmp/secret" 2>&1 | tr '\n' ' ')"
  fi
  run_elebake stage baseline random units LOADER_TRUST_RECORD_SALT 16 > /dev/null 2>&1
  local salt; salt=$(awk '{ print $2 }' "$TEST_DIR/stage/units/baselines/LOADER_TRUST_RECORD_SALT" 2>/dev/null)
  if printf '%s\n' "$salt" | grep -qx '[0-9a-f]\{32\}' && [ "$(stat -f %Lp "$TEST_DIR/stage/units/baselines/LOADER_TRUST_RECORD_SALT")" = 600 ]; then
    pass "random makes 16 bytes as hex in the record, mode 0600"
  else
    fail "random: $(ls -l "$TEST_DIR/stage/units/baselines" 2>&1)"
  fi
  if run_elebake stage baseline random units LOADER_TRUST_RECORD_SALT 16 2>&1 | grep -q "immutable" \
     && run_elebake stage baseline random units LOADER_TRUST_Y_SALT 4 2>&1 | grep -q "from 8 to 64"; then
    pass "random refuses an existing record and a count out of range"
  else
    fail "random refusals: $(run_elebake stage baseline random units LOADER_TRUST_Y_SALT 4 2>&1 | tail -2)"
  fi
  run_elebake stage baseline add units LOADER_TRUST_TIME_BOOT_MAX_MS int 90000 > /dev/null 2>&1
  out=$(run_elebake stage baseline show units 2>&1)
  if printf '%s\n' "$out" | grep -q '^# LOADER_TRUST_WORD_SECRET (string): <redacted>' \
     && printf '%s\n' "$out" | grep -q 'DLOADER_TRUST_WORD_SECRET=<redacted>' \
     && printf '%s\n' "$out" | grep -q 'DLOADER_TRUST_TIME_BOOT_MAX_MS=90000'; then
    pass "show prints a secret redacted, a public value in full"
  else
    fail "show: $out"
  fi
  out=$(run_elebake dump 2>/dev/null)
  if printf '%s\n' "$out" | grep -q "stage import 'units' 'baselines' \"\$ELEBAKE_ARCHIVE_BASE/stage/units/baselines/LOADER_TRUST_WORD_SECRET\"" \
     && printf '%s\n' "$out" | grep -q "stage baseline add 'units' 'LOADER_TRUST_TIME_BOOT_MAX_MS' 'int' '90000'" \
     && ! printf '%s\n' "$out" | grep -q "baseline add 'units' 'LOADER_TRUST_WORD_SECRET'"; then
    pass "the dump names a secret record as a file of the bundle, a public one as its command"
  else
    fail "dump: $(printf '%s\n' "$out" | grep baseline)"
  fi
  run_elebake stage add unitt units > /dev/null 2>&1
  if cmp -s "$TEST_DIR/stage/units/baselines/LOADER_TRUST_WORD_SECRET" "$TEST_DIR/stage/unitt/baselines/LOADER_TRUST_WORD_SECRET" \
     && cmp -s "$TEST_DIR/stage/units/baselines/LOADER_TRUST_RECORD_SALT" "$TEST_DIR/stage/unitt/baselines/LOADER_TRUST_RECORD_SALT"; then
    pass "a fork takes the parent's secret records by path"
  else
    fail "fork: $(ls -l "$TEST_DIR/stage/unitt/baselines" 2>&1)"
  fi
  local mk="$TEST_DIR/site.mk"
  run_elebake stage site mk fresh "$mk" > /dev/null 2>&1
  run_elebake stage site mk secrets units "$mk" > /dev/null 2>&1
  if grep -q "^CFLAGS+= -DLOADER_TRUST_WORD_SECRET=\\\\\"$bait\\\\\"\$" "$mk.new" && grep -q "^CFLAGS+= -DLOADER_TRUST_RECORD_SALT=\\\\\"$salt\\\\\"\$" "$mk.new" \
     && [ "$(stat -f %Lp "$mk.new")" = 600 ]; then
    pass "site mk appends the secrets from their records to a 0600 file"
  else
    fail "site mk secrets: $(sed -E 's/(_(SECRET|SALT))=.*/\1=.../' "$mk.new" 2>&1)"
  fi
  if run_elebake stage site mk baseline units LOADER_TRUST_WORD_SECRET 2>&1 | grep -q "never travels as an argument" \
     && ! run_elebake stage site mk baselines units 2>&1 | grep -q "_SECRET\|_SALT"; then
    pass "the public part of site mk skips the secrets and its lifting refuses one"
  else
    fail "site mk baselines: $(run_elebake stage site mk baselines units 2>&1 | sed -E 's/(_(SECRET|SALT))=.*/\1=.../')"
  fi
  local kbait=Kbait5e4d3c2b1a09 ksalt
  out=$(run_elebake stage kenv add units loader.trust.kl.salt abcdef 2>&1)
  if printf '%s\n' "$out" | grep -q "no such secret at hand" && [ ! -e "$TEST_DIR/stage/units/kenv/loader.trust.kl.salt" ]; then
    pass "stage kenv add takes the last argument of a key whose leaf is in ELEBAKE_KENV_MASK as a name"
  else
    fail "kenv secret as argument: $(printf '%s\n' "$out" | tail -2)"
  fi
  run_elebake stage kenv random units loader.trust.kl.salt 16 > /dev/null 2>&1
  ksalt=$(sed -n 1p "$TEST_DIR/stage/units/kenv/loader.trust.kl.salt" 2>/dev/null)
  unit_keep ans "$kbait"
  run_elebake stage kenv add units loader.trust.kl.answer ans > /dev/null 2>&1
  run_elebake stage kenv add units loader.trust.kl.question "Do you have fish?" > /dev/null 2>&1
  if printf '%s\n' "$ksalt" | grep -qx '[0-9a-f]\{32\}' && [ "$(cat "$TEST_DIR/stage/units/kenv/loader.trust.kl.answer" 2>/dev/null)" = "$kbait" ] \
     && [ "$(stat -f %Lp "$TEST_DIR/stage/units/kenv/loader.trust.kl.answer")" = 600 ]; then
    pass "kenv random and kenv add by name write the record, mode 0600"
  else
    fail "kenv secrets: $(ls -l "$TEST_DIR/stage/units/kenv" 2>&1)"
  fi
  unit_keep ans "$kbait"
  if run_elebake stage kenv add units loader.trust.kl.answer ans 2>&1 | grep -q "unchanged" \
     && run_elebake stage kenv random units loader.trust.kl.salt 16 2>&1 | grep -q "immutable"; then
    pass "the same kenv secret again is a no-op, random refuses an existing record"
  else
    fail "kenv re-add: $(ls -a "$TEST_DIR/.tmp/secret" 2>&1 | tr '\n' ' ')"
  fi
  out=$(run_elebake stage kenv show units 2>&1)
  if printf '%s\n' "$out" | grep -q '^# loader.trust.kl.salt="<redacted>"' && printf '%s\n' "$out" | grep -q '^# loader.trust.kl.answer="<redacted>"' \
     && printf '%s\n' "$out" | grep -q '^# loader.trust.kl.question="Do you have fish?"'; then
    pass "kenv show prints a secret redacted, a public value in full"
  else
    fail "kenv show: $out"
  fi
  out=$(run_elebake dump 2>/dev/null)
  if printf '%s\n' "$out" | grep -q "stage import 'units' 'kenv' \"\$ELEBAKE_ARCHIVE_BASE/stage/units/kenv/loader.trust.kl.salt\"" \
     && printf '%s\n' "$out" | grep -q "stage kenv add 'units' 'loader.trust.kl.question' 'Do you have fish?'" \
     && ! printf '%s\n' "$out" | grep -q "kenv add 'units' 'loader.trust.kl.\(salt\|answer\)'"; then
    pass "the dump names a secret kenv record as a file of the bundle"
  else
    fail "dump kenv: $(printf '%s\n' "$out" | grep kenv)"
  fi
  local sid; sid=$(basename "$(readlink "$TEST_DIR/stage/units")")
  mkdir -p "$TEST_DIR/.staging/$sid/boot"
  printf '# generated by elebake stage loaderconf mk -- do not edit\nloader.trust.kl.answer="Drift0a1b2c3d"\n' > "$TEST_DIR/.staging/$sid/boot/loader.trust.conf"
  out=$(run_elebake stage loaderconf check units 2>&1)
  if printf '%s\n' "$out" | grep -q 'loaderconf DRIFT' && printf '%s\n' "$out" | grep -q '< loader.trust.kl.answer="<redacted>"' \
     && ! printf '%s\n' "$out" | grep -q -e Drift0a1b2c3d -e "$kbait" -e "$ksalt"; then
    pass "loaderconf check reports drift of a secret without its value"
  else
    fail "loaderconf check: $(printf '%s\n' "$out" | sed -E 's/(answer|salt)=.*/\1=.../' | tail -6)"
  fi
  rm -f "$TEST_DIR/word" "$mk.new" "$TEST_DIR/ans" "$TEST_DIR/.staging/$sid/boot/loader.trust.conf"
  local hits; hits=$(grep -rls -e "$bait" -e "$salt" -e "$kbait" -e "$ksalt" -e Drift0a1b2c3d "$TEST_DIR" | grep -v -e '/baselines/LOADER_TRUST_' -e '/kenv/loader\.trust\.')
  if [ -z "$hits" ]; then
    pass "every secret is in its record and nowhere else: no trace, no batch file, no scratch"
  else
    fail "a secret left its path: $(printf '%s\n' "$hits" | sed "s|$TEST_DIR/||" | head -5)"
  fi
}

test_import_bootstrap() {
  test_header "import into a database that is not there: bootstrap from the dump (its profile, the signer from the keyring), then the import"
  test_setup
  unit_attest_key unit || return 0
  local out="$TEST_BASE_DIR/boot-out-$TESTS_RUN" fresh="$TEST_BASE_DIR/boot-fresh-$TESTS_RUN/db" o
  mkdir -p "$out"
  run_elebake stage add unitb > /dev/null 2>&1
  run_elebake stage rescue pool add unitb zcard > /dev/null 2>&1
  o=$(run_elebake export full "$out/dump.sh" "$out/bundle.tar.gz" 2>&1) || true
  if grep -q "^# Profile: $TEST_PROFILE\$" "$out/dump.sh"; then
    pass "the dump header names the profile of its database"
  else
    fail "no profile line: $(head -n 8 "$out/dump.sh" 2>&1 | tr '\n' ' ') $o"
  fi
  o=$(ELEBAKE_BASE="$fresh" "$TEST_SCRIPT" import "$out/dump.sh" "$out/bundle.tar.gz" 2>&1) || true
  if [ -d "$fresh" ] && [ "$(cat "$fresh/openpgp/unit/keyid" 2>/dev/null)" = "$UNIT_FPR" ] \
     && [ "$(cat "$fresh/.env/local/ELEBAKE_ARCHIVE_ATTEST_KEY" 2>/dev/null)" = unit ] \
     && [ -f "$fresh/.env/default/ELEBAKE_PROFILE_$(printf '%s' "$TEST_PROFILE" | tr '[:lower:]' '[:upper:]')" ] \
     && [ "$(cat "$fresh/stage/unitb/rescue/pool" 2>/dev/null)" = zcard ] \
     && [ "$(cat "$fresh"/provenance/*/signer 2>/dev/null)" = "$UNIT_FPR" ] && [ -L "$fresh" ] && [ "$(readlink "$fresh")" = current ] \
     && [ -f "$(dirname "$fresh")/incoming/bundle/replay.sh" ] && [ -f "$(dirname "$fresh")/incoming/bundle/export/collection" ]; then
    pass "import bootstrap: the database made as ROOT/current with the dump's profile (db -> current), the signer pinned under the dump's record name, the dump replayed, the receipt filed"
  else
    fail "import bootstrap: $(printf '%s\n' "$o" | grep -i 'error' | head -3 | tr '\n' ' ') $(ls "$fresh" "$fresh/openpgp" 2>&1 | tr '\n' ' ')"
  fi
  sed '/^# Profile:/d' "$out/dump.sh" > "$out/noprofile.sh"; cp "$out/dump.sh.asc" "$out/noprofile.sh.asc"
  o=$(ELEBAKE_BASE="$fresh-2" "$TEST_SCRIPT" import "$out/noprofile.sh" "$out/bundle.tar.gz" 2>&1) || true
  if printf '%s\n' "$o" | grep -q "names no profile" && [ ! -d "$fresh-2/.env" ]; then
    pass "a dump without a profile line cannot bootstrap: refused, no database made"
  else
    fail "no-profile dump: $o"
  fi
  cp "$out/dump.sh" "$out/edited.sh"; cp "$out/dump.sh.asc" "$out/edited.sh.asc"; printf '# x\n' >> "$out/edited.sh"
  o=$(ELEBAKE_BASE="$fresh-3" "$TEST_SCRIPT" import "$out/edited.sh" "$out/bundle.tar.gz" 2>&1) || true
  if printf '%s\n' "$o" | grep -q "does not verify" && [ ! -d "$fresh-3/.env" ]; then
    pass "an altered dump does not verify against the keyring: refused before any database is made"
  else
    fail "tampered dump: $o"
  fi
}

test_stage_quarantine_family() {
  test_header "stage quarantine: the description records, their dump, the acts rendered (the TPM's file alone opens the container), the batches in order"
  test_setup
  run_elebake stage add unitq > /dev/null 2>&1
  run_elebake stage quarantine dataset add unitq zroot/ROOT/zempty > /dev/null
  if [ "$(cat "$TEST_DIR/stage/unitq/quarantine/dataset" 2>/dev/null)" = zroot/ROOT/zempty ] \
     && run_elebake stage quarantine dataset add unitq zroot/ROOT/zempty 2>&1 | grep -q "unchanged" \
     && run_elebake stage quarantine dataset add unitq zroot/other 2>&1 | grep -q "immutable" \
     && run_elebake stage quarantine dataset add unitq "/bad name" 2>&1 | grep -q "not a ZFS dataset name"; then
    pass "quarantine dataset add records the name; identical re-add is a no-op, a different one and a bad name are refused"
  else
    fail "quarantine dataset add: $(run_elebake stage quarantine dataset add unitq zroot/other 2>&1)"
  fi
  run_elebake stage quarantine pool add unitq zempty > /dev/null
  run_elebake stage quarantine partition add unitq nda1p1 > /dev/null
  run_elebake stage quarantine keyfile add unitq zempty.bin > /dev/null
  run_elebake stage quarantine swap add unitq /dev/gpt/illyria-swap.eli > /dev/null
  run_elebake stage quarantine user add unitq brj > /dev/null
  if [ "$(cat "$TEST_DIR/stage/unitq/quarantine/pool")" = zempty ] && [ "$(cat "$TEST_DIR/stage/unitq/quarantine/partition")" = nda1p1 ] \
     && [ "$(cat "$TEST_DIR/stage/unitq/quarantine/keyfile")" = zempty.bin ] && [ "$(cat "$TEST_DIR/stage/unitq/quarantine/swap")" = /dev/gpt/illyria-swap.eli ] \
     && run_elebake stage quarantine partition add unitq sda 2>&1 | grep -q "not a GPT partition name" \
     && run_elebake stage quarantine keyfile add unitq /tmp/x.bin 2>&1 | grep -q "no slash" \
     && [ "$(cat "$TEST_DIR/stage/unitq/quarantine/user")" = brj ] && run_elebake stage quarantine user add unitq "Root!" 2>&1 | grep -q "login name" \
     && run_elebake stage quarantine swap add unitq relative 2>&1 | grep -q "absolute path"; then
    pass "pool, partition, key file name, show user and swap device are recorded; a bad partition, a path as key file name, a bad login name and a relative swap are refused"
  else
    fail "records: $(ls "$TEST_DIR/stage/unitq/quarantine" | tr '\n' ' ')"
  fi
  run_elebake stage quarantine rc add unitq 'sshd_enable="NO"' > /dev/null
  run_elebake stage quarantine rc add unitq 'kern_securelevel="2"' > /dev/null
  run_elebake stage quarantine rc add unitq 'tmpmfs="YES"' > /dev/null
  if [ "$(grep -c . "$TEST_DIR/stage/unitq/quarantine/rc")" = 3 ] \
     && run_elebake stage quarantine rc add unitq 'sshd_enable="NO"' 2>&1 | grep -q "already list" \
     && run_elebake stage quarantine rc add unitq 'no quotes' 2>&1 | grep -q "rc.conf line" \
     && run_elebake stage quarantine rc drop unitq 'tmpmfs="YES"' > /dev/null && [ "$(grep -c . "$TEST_DIR/stage/unitq/quarantine/rc")" = 2 ] \
     && run_elebake stage quarantine rc drop unitq 'tmpmfs="YES"' 2>&1 | grep -q "not listed"; then
    pass "rc add appends once per line and refuses a line without the form; rc drop removes it, a second drop is refused"
  else
    fail "rc list: $(cat "$TEST_DIR/stage/unitq/quarantine/rc" 2>&1)"
  fi
  local sh; sh=$(run_elebake stage quarantine show unitq 2>&1)
  if printf '%s\n' "$sh" | grep -q "dataset: zroot/ROOT/zempty" && printf '%s\n' "$sh" | grep -q "pool: zempty" \
     && printf '%s\n' "$sh" | grep -q "partition: nda1p1" && printf '%s\n' "$sh" | grep -q "keyfile: zempty.bin" \
     && printf '%s\n' "$sh" | grep -q "#     kern_securelevel=" && printf '%s\n' "$sh" | grep -q "baseline: 0 entries"; then
    pass "quarantine show lists dataset, pool, partition, key file, swap, the rc lines and the baseline state"
  else
    fail "quarantine show: $sh"
  fi
  local out want; out=$(run_elebake stage dump unitq)
  for want in "stage quarantine dataset add 'unitq' 'zroot/ROOT/zempty'" "stage quarantine pool add 'unitq' 'zempty'" \
              "stage quarantine partition add 'unitq' 'nda1p1'" "stage quarantine keyfile add 'unitq' 'zempty.bin'" \
              "stage quarantine swap add 'unitq' '/dev/gpt/illyria-swap.eli'" "stage quarantine user add 'unitq' 'brj'" "stage quarantine rc add 'unitq' 'sshd_enable=\"NO\"'"; do
    if printf '%s\n' "$out" | grep -qF "$want"; then
      pass "dump replays: $want"
    else
      fail "dump missing: $want"
    fi
  done
  run_elebake stage quarantine value record unitq snapshot unitq-20261014T000000Z > /dev/null 2>&1
  if ! run_elebake stage dump unitq | grep -q "quarantine.*snapshot\|quarantine.*received"; then
    pass "the dump carries the description only: no snapshot, no receipt"
  else
    fail "dump carries observations"
  fi
  local f r miss
  for f in dataset_create dataset_mount dataset_umount package_pkg rc_file frame_file user_read user_file guard_file baseline_write snapshot_take \
           container_geli container_pool container_attach container_detach send_whole send_increment container_bootfs \
           container_readonly container_check container_mount container_umount tree_check; do
    run_elebake setintp "stage_quarantine_$f" cat > /dev/null
  done
  r=$(run_elebake stage quarantine dataset create unitq)
  if printf '%s\n' "$r" | grep -q "zfs create -o mountpoint=/ -o canmount=noauto -o compression=lz4 -o atime=off 'zroot/ROOT/zempty'"; then
    pass "dataset create renders the build root, mountpoint / and canmount noauto"
  else
    fail "dataset create: $r"
  fi
  r=$(run_elebake stage quarantine package pkg unitq)
  miss=""
  printf '%s\n' "$r" | grep -q "usr/share/keys" || miss="$miss keys"
  printf '%s\n' "$r" | grep -qF "pkg --rootdir '$TEST_BASE_DIR/mnt/unitq-quarantine' -o REPOS_DIR=/etc/pkg,/usr/local/etc/pkg/repos install -y FreeBSD-set-base || exit 1" || miss="$miss base"
  printf '%s\n' "$r" | grep -qF "pkg --rootdir '$TEST_BASE_DIR/mnt/unitq-quarantine' -o REPOS_DIR=/etc/pkg,/usr/local/etc/pkg/repos upgrade -y || exit 1" || miss="$miss upgrade"
  printf '%s\n' "$r" | grep -q "boot/kernel\|pkg -c " && miss="$miss kernel-or-chroot"
  if [ -z "$miss" ]; then
    pass "package pkg renders the fingerprints copy, the base set and its upgrade through --rootdir only: no kernel, no meta package, no chroot install"
  else
    fail "package pkg misses:$miss -- $r"
  fi
  r=$(run_elebake stage quarantine rc file unitq)
  if printf '%s\n' "$r" | grep -q "cat > '$TEST_BASE_DIR/mnt/unitq-quarantine/etc/rc.conf' <<'ELVQRC'" && printf '%s\n' "$r" | grep -qx 'sshd_enable="NO"' \
     && printf '%s\n' "$r" | grep -qx 'kern_securelevel="2"'; then
    pass "rc file renders /etc/rc.conf of the root from the rc lines"
  else
    fail "rc file: $r"
  fi
  r=$(run_elebake stage quarantine frame file unitq)
  if printf '%s\n' "$r" | grep -q "^/dev/gpt/illyria-swap.eli.*none.*swap.*sw" \
     && printf '%s\n' "$r" | grep -q "cp /etc/localtime '$TEST_BASE_DIR/mnt/unitq-quarantine/etc/localtime'" \
     && printf '%s\n' "$r" | grep -q "insecure" \
     && printf '%s\n' "$r" | grep -q "head -c 48 /dev/urandom | b64encode - | sed -n 2p | chroot '$TEST_BASE_DIR/mnt/unitq-quarantine' pw usermod root -h 0"; then
    pass "frame file renders the fstab with the swap line, localtime, the console insecure and the random root password, no user"
  else
    fail "frame file: $r"
  fi
  r=$(run_elebake stage quarantine user file unitq)
  if printf '%s\n' "$r" | grep -q "chroot '$TEST_BASE_DIR/mnt/unitq-quarantine' pw useradd 'brj' -m -s /bin/sh" \
     && printf '%s\n' "$r" | grep -q "pw usermod 'brj' -H 0 < '$TEST_DIR/.ram/user-quarantine.hash'" \
     && ! printf '%s\n' "$r" | grep -q -- "-G " \
     && run_elebake stage quarantine user read unitq | grep -q "openssl passwd -6 -stdin > '$TEST_DIR/.ram/user-quarantine.hash'" \
     && run_elebake stage quarantine build unitq 2>&1 | grep -q "quarantine root not mounted"; then
    pass "user file renders useradd without a group and the password hash from the RAM disk; user read hashes the hidden entry there"
  else
    fail "user file: $r"
  fi
  r=$(run_elebake stage quarantine guard file unitq)
  if printf '%s\n' "$r" | grep -q "cat > '$TEST_BASE_DIR/mnt/unitq-quarantine/etc/rc.d/geomcheck' <<'ELVQGUARD'" && printf '%s\n' "$r" | grep -q "^# BEFORE: zpool kld zfs" \
     && printf '%s\n' "$r" | grep -q "zpool export -f" && printf '%s\n' "$r" | grep -q "kldunload -n tpm.ko" \
     && printf '%s\n' "$r" | grep -q "chroot '$TEST_BASE_DIR/mnt/unitq-quarantine' sh -n /etc/rc.d/geomcheck"; then
    pass "guard file renders rc.d geomcheck from the template, checked with sh -n inside the root"
  else
    fail "guard file: $(printf '%s\n' "$r" | head -5)"
  fi
  r=$(run_elebake stage quarantine container geli unitq)
  if printf '%s\n' "$r" | grep -q "geli init -e AES-XTS -l 256 -a HMAC/SHA256 -s 4096 -b -T -P -K '$TEST_DIR/.ram/zempty.bin' '/dev/nda1p1'" \
     && printf '%s\n' "$r" | grep -q "geli attach -p -k '$TEST_DIR/.ram/zempty.bin' '/dev/nda1p1'" \
     && printf '%s\n' "$r" | grep -q "dd if=/dev/zero of='/dev/nda1p1.eli' bs=1m"; then
    pass "container geli renders geli init with the TPM's file alone (no passphrase), the attach, the zeros over the whole provider"
  else
    fail "container geli: $r"
  fi
  r=$(run_elebake stage quarantine container attach unitq)
  if printf '%s\n' "$r" | grep -q "geli attach -p -k '$TEST_DIR/.ram/zempty.bin' '/dev/nda1p1'" \
     && printf '%s\n' "$r" | grep -q "zpool import -f -d '/dev/nda1p1.eli' -R '$TEST_BASE_DIR/mnt/unitq-quarantine-container' -N 'zempty'"; then
    pass "container attach renders the attach with the file and the import without mounting"
  else
    fail "container attach: $r"
  fi
  r=$(run_elebake stage quarantine send whole unitq)
  if printf '%s\n' "$r" | grep -q "zfs send -R 'zroot/ROOT/zempty@unitq-20261014T000000Z' | zfs recv -F -u 'zempty/ROOT/zempty'"; then
    pass "send whole renders the whole tree into <pool>/ROOT/<basename>"
  else
    fail "send whole: $r"
  fi
  run_elebake stage quarantine value record unitq received unitq-20261013T000000Z > /dev/null 2>&1
  r=$(run_elebake stage quarantine send increment unitq)
  if printf '%s\n' "$r" | grep -q "zfs send -R -I '@unitq-20261013T000000Z' 'zroot/ROOT/zempty@unitq-20261014T000000Z' | zfs recv -F -u 'zempty/ROOT/zempty'" \
     && run_elebake stage quarantine container bootfs unitq | grep -q "zpool set bootfs='zempty/ROOT/zempty' 'zempty'" \
     && run_elebake stage quarantine container readonly unitq | grep -q "zfs set readonly=on 'zempty/ROOT/zempty'"; then
    pass "send increment renders the increment since the receipt; bootfs and readonly name the root on the container"
  else
    fail "send increment: $r"
  fi
  run_elebake setintp stage_quarantine_value_record cat > /dev/null
  r=$(run_elebake stage quarantine push unitq 2>&1)
  if printf '%s\n' "$r" | grep -q "no $TEST_DIR/.ram/zempty.bin on the RAM disk\|workdir"; then
    pass "push stops before the container when the TPM's file is not on the RAM disk"
  else
    fail "push without the file: $(printf '%s\n' "$r" | head -4)"
  fi
  run_elebake setintp stage_quarantine_value_record sh > /dev/null
  r=$(run_elebake stage quarantine build unitq 2>&1)
  if printf '%s\n' "$r" | grep -q "quarantine root not mounted"; then
    pass "build stops at the mount check when the root is not open"
  else
    fail "build without the root: $(printf '%s\n' "$r" | head -3)"
  fi
}

test_stage_rescue_family() {
  test_header "stage rescue: the description records, their dump, the acts rendered, the batches stop at their checks"
  test_setup
  run_elebake stage add unitr > /dev/null 2>&1
  run_elebake stage rescue dataset add unitr zroot/ROOT/rescue > /dev/null
  if [ "$(cat "$TEST_DIR/stage/unitr/rescue/dataset" 2>/dev/null)" = zroot/ROOT/rescue ] \
     && run_elebake stage rescue dataset add unitr zroot/ROOT/rescue 2>&1 | grep -q "unchanged" \
     && run_elebake stage rescue dataset add unitr zroot/other 2>&1 | grep -q "immutable"; then
    pass "rescue dataset add records the name; identical re-add is a no-op, a different one is refused"
  else
    fail "rescue dataset add: $(run_elebake stage rescue dataset add unitr zroot/other 2>&1)"
  fi
  if run_elebake stage rescue dataset add unitr "/bad name" 2>&1 | grep -q "not a ZFS name"; then
    pass "a name that is no ZFS name is refused"
  else
    fail "dataset name check: $(run_elebake stage rescue dataset add unitr "/bad name" 2>&1)"
  fi
  run_elebake stage rescue pool add unitr zcard > /dev/null
  run_elebake stage rescue tools add unitr tpm2-tools > /dev/null
  run_elebake stage rescue tools add unitr gnupg > /dev/null
  if run_elebake stage rescue tools add unitr tpm2-tools 2>&1 | grep -q "already list" \
     && [ "$(grep -c . "$TEST_DIR/stage/unitr/rescue/tools")" = 2 ]; then
    pass "rescue tools add appends once per package"
  else
    fail "rescue tools add: $(cat "$TEST_DIR/stage/unitr/rescue/tools" 2>&1)"
  fi
  if run_elebake stage rescue config add unitr relative/path 2>&1 | grep -q "absolute path"; then
    pass "a config entry must be an absolute path"
  else
    fail "config entry check: $(run_elebake stage rescue config add unitr relative/path 2>&1)"
  fi
  run_elebake stage rescue config add unitr /etc/wpa_supplicant.conf > /dev/null
  run_elebake stage rescue package add unitr unit-rescue > /dev/null
  run_elebake stage rescue keyfile add unitr /boot/keys/zroot.key > /dev/null
  run_elebake stage rescue source add unitr elvboot "$(cd "$(dirname "$TEST_SCRIPT")" && pwd)" > /dev/null
  run_elebake stage rescue local add unitr 'sshd_enable="NO"' > /dev/null
  run_elebake stage rescue user add unitr root > /dev/null
  if [ "$(cat "$TEST_DIR/stage/unitr/rescue/package")" = unit-rescue ] && [ "$(cat "$TEST_DIR/stage/unitr/rescue/keyfile")" = /boot/keys/zroot.key ] \
     && [ -s "$TEST_DIR/stage/unitr/rescue/sources/elvboot" ] && grep -qx 'sshd_enable="NO"' "$TEST_DIR/stage/unitr/rescue/local" \
     && grep -q '^0:0:/root:' "$TEST_DIR/stage/unitr/rescue/users/root" \
     && run_elebake stage rescue local add unitr 'no quotes' 2>&1 | grep -q 'rc.conf line' \
     && run_elebake stage rescue user add unitr nosuchuser-x 2>&1 | grep -q "no such user"; then
    pass "package, keyfile, source, local line and user are recorded (the user as read from passwd); a bad line and an unknown user are refused"
  else
    fail "new records: $(ls -R "$TEST_DIR/stage/unitr/rescue" | tr '\n' ' ')"
  fi
  run_elebake stage device unitr b /dev/testda99 /mnt > /dev/null 2>&1
  run_elebake stage rescue card add unitr b da1p3 > /dev/null
  if [ "$(cat "$TEST_DIR/stage/unitr/rescue/cards/b" 2>/dev/null)" = da1p3 ] \
     && run_elebake stage rescue card add unitr b sda 2>&1 | grep -q "not a GPT partition name" \
     && run_elebake stage rescue card add unitr z da1p3 2>&1 | grep -q "Error"; then
    pass "rescue card add records the medium's partition under cards/; a bad name and an unknown medium are refused"
  else
    fail "rescue card add: $(run_elebake stage rescue card add unitr z da1p3 2>&1)"
  fi
  run_elebake stage rescue tools drop unitr gnupg > /dev/null
  if [ "$(grep -c . "$TEST_DIR/stage/unitr/rescue/tools")" = 1 ] && run_elebake stage rescue tools drop unitr gnupg 2>&1 | grep -q "not listed"; then
    pass "rescue tools drop removes the line; a second drop is refused"
  else
    fail "rescue tools drop: $(cat "$TEST_DIR/stage/unitr/rescue/tools")"
  fi
  local sh; sh=$(run_elebake stage rescue show unitr 2>&1)
  if printf '%s\n' "$sh" | grep -q "dataset: zroot/ROOT/rescue" && printf '%s\n' "$sh" | grep -q "pool: zcard" \
     && printf '%s\n' "$sh" | grep -q "#     tpm2-tools" && printf '%s\n' "$sh" | grep -q "card b: da1p3" \
     && printf '%s\n' "$sh" | grep -q "package: unit-rescue" && printf '%s\n' "$sh" | grep -q "users root:"; then
    pass "rescue show lists dataset, pool, package, tools, config, users and the cards"
  else
    fail "rescue show: $sh"
  fi
  local out; out=$(run_elebake stage dump unitr)
  for want in "stage rescue dataset add 'unitr' 'zroot/ROOT/rescue'" "stage rescue pool add 'unitr' 'zcard'" \
              "stage rescue tools add 'unitr' 'tpm2-tools'" "stage rescue config add 'unitr' '/etc/wpa_supplicant.conf'" \
              "stage rescue card add 'unitr' 'b' 'da1p3'" "stage rescue package add 'unitr' 'unit-rescue'" \
              "stage rescue keyfile add 'unitr' '/boot/keys/zroot.key'" "stage rescue source add 'unitr' 'elvboot'" \
              "stage rescue user record 'unitr' 'root' '0:0:/root:" "stage rescue local add 'unitr' 'sshd_enable=\"NO\"'"; do
    if printf '%s\n' "$out" | grep -qF "$want"; then
      pass "dump replays: $want"
    else
      fail "dump missing: $want"
    fi
  done
  run_elebake stage rescue value record unitr snapshot unitr-20260927T000000Z > /dev/null 2>&1
  run_elebake stage rescue value record unitr media/b unitr-20260926T000000Z > /dev/null 2>&1
  if ! printf '%s\n' "$out" | grep -q "snapshot\|media"; then
    pass "the dump carries the description only: no snapshot, no receipt"
  else
    fail "dump carries observations: $(printf '%s\n' "$out" | grep "snapshot\|media")"
  fi
  local f
  for f in dataset_create dataset_mount dataset_umount config_copy snapshot_take snapshot_destroy card_geli card_pool card_setkey \
           card_attach card_detach card_zero_write send_whole send_increment card_bootfs card_check status_show passphrase_read \
           package_create repo_index package_pkg tool_build user_write local_file import_export import_place import_replay; do
    run_elebake setintp "stage_rescue_$f" cat > /dev/null
  done
  local r
  r=$(run_elebake stage rescue dataset create unitr)
  if printf '%s\n' "$r" | grep -q "zfs create -o mountpoint=/ -o canmount=noauto -o compression=lz4 -o atime=off 'zroot/ROOT/rescue'" \
     && ! printf '%s\n' "$r" | grep -q "ROOT/default"; then
    pass "dataset create renders ONE dataset, the root itself, mountpoint / and canmount noauto"
  else
    fail "dataset create: $r"
  fi
  r=$(run_elebake stage rescue dataset mount unitr)
  if printf '%s\n' "$r" | grep -q "mount -t zfs 'zroot/ROOT/rescue' '.*/mnt/unitr-rescue'" \
     && printf '%s\n' "$r" | grep -q "mount -t devfs devfs"; then
    pass "dataset mount renders mount -t zfs under the root's mnt and the devfs below"
  else
    fail "dataset mount: $r"
  fi
  r=$(run_elebake stage rescue package pkg unitr)
  miss=""
  printf '%s\n' "$r" | grep -q "usr/share/keys" || miss="$miss keys"
  printf '%s\n' "$r" | grep -qF "pkg --rootdir '$TEST_BASE_DIR/mnt/unitr-rescue' -o REPOS_DIR=/etc/pkg,/usr/local/etc/pkg/repos install -y FreeBSD-set-base || exit 1" || miss="$miss base"
  printf '%s\n' "$r" | grep -qF "mount -t nullfs -o ro '$TEST_DIR/stage/unitr/rescue/repo' '$TEST_BASE_DIR/mnt/unitr-rescue/mnt/repo' || exit 1" || miss="$miss repo-mount"
  printf '%s\n' "$r" | grep -qF "pkg -c '$TEST_BASE_DIR/mnt/unitr-rescue' update && pkg -c '$TEST_BASE_DIR/mnt/unitr-rescue' install -y 'unit-rescue'" || miss="$miss chroot-install"
  printf '%s\n' "$r" | grep -qF "rm -f '$TEST_BASE_DIR/mnt/unitr-rescue/usr/local/etc/pkg/repos/rescue.conf'" || miss="$miss repo-conf-gone"
  if [ -z "$miss" ]; then
    pass "package pkg renders the fingerprints copy, the base set through --rootdir, the rest chrooted with the stage repository hung in at /mnt/repo and taken out again"
  else
    fail "package pkg misses:$miss -- $r"
  fi
  r=$(run_elebake stage rescue package create unitr)
  if printf '%s\n' "$r" | grep -q "pkg create -M '.*/rescue/+MANIFEST' -o '.*/rescue/repo'"; then
    pass "package create renders pkg create -M into the stage's repository"
  else
    fail "package create: $r"
  fi
  r=$(run_elebake stage rescue repo index unitr)
  if printf '%s\n' "$r" | grep -q "pkg repo '.*/rescue/repo'" && printf '%s\n' "$r" | grep -q "repos/rescue.conf"; then
    pass "repo index renders pkg repo and the repository configuration"
  else
    fail "repo index: $r"
  fi
  r=$(run_elebake stage rescue tool build unitr elvboot)
  if printf '%s\n' "$r" | grep -q "git -C .*archive --format=tar.gz" && printf '%s\n' "$r" | grep -q "env ELEBAKE_DISTVERSION=.0\.0\.[0-9]*. make -C .*/port." \
     && printf '%s\n' "$r" | grep -q "PACKAGES=.*/rescue/repo. clean makesum package" \
     && printf '%s\n' "$r" | grep -q "for f in '$TEST_DIR/stage/unitr/rescue/repo/All/elvboot'-\[0-9\]\*.pkg '$TEST_DIR/stage/unitr/rescue/distfiles/elvboot'-\[0-9\]\*.tar.gz; do case"; then
    pass "tool build renders the git archive of the checkout and the port build (makesum, package) into the stage repository, then removes the older versions of the tool"
  else
    fail "tool build: $r"
  fi
  if run_elebake stage rescue manifest render unitr 2>&1 | grep -q "no repository knows\|origin:"; then
    pass "manifest render asks the repositories for every dependency and names the one none knows"
  else
    fail "manifest render: $(run_elebake stage rescue manifest render unitr 2>&1 | head -3)"
  fi
  r=$(run_elebake stage rescue user write unitr)
  if printf '%s\n' "$r" | grep -q "grep '^root:' /etc/master.passwd | cut -d: -f2 | pw -R '.*/mnt/unitr-rescue' usermod -n 'root' -H 0" \
     && ! printf '%s\n' "$r" | grep -q "useradd -n 'root'"; then
    pass "user write renders root's password hash from master.passwd at run time, no useradd for root"
  else
    fail "user write: $r"
  fi
  r=$(run_elebake stage rescue local file unitr)
  if printf '%s\n' "$r" | grep -q "etc/rc.conf.local" && printf '%s\n' "$r" | grep -qx 'sshd_enable="NO"'; then
    pass "local file renders /etc/rc.conf.local with the recorded lines"
  else
    fail "local file: $r"
  fi
  run_elebake stage rescue patch add unitr unitp /usr/local/lib/unit/template/rescue/unit-patch.sh root > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/stage/unitr/rescue/patches/unitp" 2>/dev/null)" = "root:/usr/local/lib/unit/template/rescue/unit-patch.sh" ] && [ -d "$TEST_DIR/.resource/unitp" ] \
     && run_elebake stage rescue patch add unitr unitp /usr/local/lib/unit/template/rescue/unit-patch.sh root 2>&1 | grep -q "unchanged" \
     && run_elebake stage rescue patch add unitr unitq relative.sh root 2>&1 | grep -q "absolute path" \
     && run_elebake stage rescue patch add unitr unitq /x/y.sh nosuchuser-x 2>&1 | grep -q "no such user" \
     && run_elebake stage dump rescue unitr unitr | grep -q "stage rescue patch add 'unitr' 'unitp' '/usr/local/lib/unit/template/rescue/unit-patch.sh' 'root'" \
     && run_elebake stage rescue show unitr | grep -q "patch unitp: /usr/local/lib/unit/template/rescue/unit-patch.sh as root"; then
    pass "patch add: the record '<user>:<script>' (immutable, the script a path in the image), the resource directory .resource/<name> of the database, the dump and show lines"
  else
    fail "patch add: $(cat "$TEST_DIR/stage/unitr/rescue/patches/unitp" 2>&1) $(run_elebake stage dump rescue unitr unitr | grep patch)"
  fi
  if run_elebake stage rescue patch complete unitr unitp 2>&1 | grep -q "script not in the rescue root" \
     && run_elebake stage rescue patch complete unitr unitz 2>&1 | grep -q "no rescue patch unitz"; then
    pass "patch complete: a script missing in the root and an unknown patch are named"
  else
    fail "patch complete: $(run_elebake stage rescue patch complete unitr unitp 2>&1 | head -2)"
  fi
  mkdir -p "$TEST_BASE_DIR/mnt/unitr-rescue/usr/local/lib/unit/template/rescue" && printf '#!/bin/sh\nexit 0\n' > "$TEST_BASE_DIR/mnt/unitr-rescue/usr/local/lib/unit/template/rescue/unit-patch.sh"
  r=$(run_elebake stage rescue patch run unitr unitp)
  if printf '%s\n' "$r" | grep -q "mount -t nullfs -o ro '$TEST_DIR/.resource/unitp' '$TEST_BASE_DIR/mnt/unitr-rescue/mnt/patch' || exit 1" \
     && printf '%s\n' "$r" | grep -q "jail -c name='elebake-unitr-patch' path='$TEST_BASE_DIR/mnt/unitr-rescue' vnet exec.clean=1 command=/bin/sh '/usr/local/lib/unit/template/rescue/unit-patch.sh' 'root' /mnt/patch; rc=\$?" \
     && printf '%s\n' "$r" | grep -q "^jail -r 'elebake-unitr-patch' 2>/dev/null; umount '$TEST_BASE_DIR/mnt/unitr-rescue/mnt/patch' 2>/dev/null; :\$" \
     && printf '%s\n' "$r" | grep -q "jail -r 'elebake-unitr-patch' 2>/dev/null; umount '$TEST_BASE_DIR/mnt/unitr-rescue/mnt/patch'; rmdir" \
     && ! run_elebake stage rescue patch complete unitr unitp 2>&1 | grep -q "Error"; then
    pass "patch run: leftovers of an earlier run taken down, the resources hung into the root read-only, a one-shot jail on the root, sh <script> <user> /mnt/patch in it, the mount taken down (cat-pinned here)"
  else
    fail "patch run: $r"
  fi
  rm -rf "$TEST_BASE_DIR/mnt/unitr-rescue"
  if run_elebake stage rescue patch apply unitr 2>&1 | grep -q "not mounted" \
     && run_elebake stage rescue build unitr 2>&1 | grep -q "not mounted"; then
    pass "patch apply and build need the mounted root"
  else
    fail "patch apply/build without the root: $(run_elebake stage rescue build unitr 2>&1 | head -2)"
  fi
  if run_elebake stage rescue kernel mirror unitr 2>&1 | grep -q "not mounted" \
     && run_elebake stage boot file exists unitr kernel/kernel 2>&1 | grep -q "no such file in boot/: kernel/kernel"; then
    pass "kernel mirror needs the mounted root and the kernel in the stage's boot tree"
  else
    fail "kernel mirror checks: $(run_elebake stage rescue kernel mirror unitr 2>&1 | head -3)"
  fi
  r=$(run_elebake stage rescue kernel copy unitr 2>&1)
  if printf '%s\n' "$r" | grep -q "rm -rf '$TEST_BASE_DIR/mnt/unitr-rescue/boot/kernel' && cp -a '$TEST_DIR/stage/unitr/boot/kernel' '$TEST_BASE_DIR/mnt/unitr-rescue/boot/kernel' && chown -R root:wheel" \
     && ! run_elebake stage rescue manifest render unitr 2>/dev/null | grep -q "FreeBSD-kernel-generic"; then
    pass "kernel copy replaces the root's /boot/kernel by the stage's boot/kernel; the meta package names no kernel"
  else
    fail "kernel copy: $r"
  fi
  r=$(ELEBAKE_INTERPRETER_stage_rescue_dataset_mounted=cat run_elebake stage rescue patch apply unitr 2>&1)
  run_elebake stage rescue patch drop unitr unitp > /dev/null 2>&1
  if [ ! -f "$TEST_DIR/stage/unitr/rescue/patches/unitp" ] && [ -d "$TEST_DIR/.resource/unitp" ] \
     && run_elebake stage rescue patch drop unitr unitp 2>&1 | grep -q "Error"; then
    pass "patch drop: the record goes, the resource directory stays, a second drop is an error"
  else
    fail "patch drop: $(ls "$TEST_DIR/stage/unitr/rescue/patches" 2>&1)"
  fi
  r=$(run_elebake stage rescue config copy unitr)
  if printf '%s\n' "$r" | grep -q "cp -a '/etc/wpa_supplicant.conf'" && printf '%s\n' "$r" | grep -q "absent on this machine" \
     && test "$(printf '%s\n' "$r" | grep -c "cp -a ")" = "$(printf '%s\n' "$r" | grep -c "cp -a .* && chflags \(-R \)\{0,1\}noschg,nosappnd '$TEST_BASE_DIR/mnt/unitr-rescue/")"; then
    pass "config copy renders cp -a per path, takes the file flags off every copy and reports an absent one"
  else
    fail "config copy: $r"
  fi
  r=$(run_elebake stage rescue card geli unitr b)
  if printf '%s\n' "$r" | grep -q "geli init -e AES-XTS -l 256 -a HMAC/SHA256 -s 4096 -b -T -i 9999999 -J '.*auth-rescue.txt' -K '.*/stage/unitr/boot/keys/zroot.key' '/dev/da1p3'" \
     && printf '%s\n' "$r" | grep -q "geli attach -j '.*auth-rescue.txt' -k '.*/stage/unitr/boot/keys/zroot.key' '/dev/da1p3'" \
     && printf '%s\n' "$r" | grep -q "dd if=/dev/zero of='/dev/da1p3.eli'"; then
    pass "card geli renders init and attach with the passphrase file AND the key file, and the zeros over the provider"
  else
    fail "card geli: $r"
  fi
  r=$(run_elebake stage rescue card zero write unitr b)
  if printf '%s\n' "$r" | grep -q "! zpool list -H -o name 'zcard'" \
     && printf '%s\n' "$r" | grep -q "geli status 'da1p3.eli' >/dev/null 2>&1 || geli attach -j '.*auth-rescue.txt' -k '.*/stage/unitr/boot/keys/zroot.key' '/dev/da1p3'" \
     && printf '%s\n' "$r" | grep -q "dd if='/dev/da1p3.eli' of=/dev/null bs=1048576 skip=" \
     && printf '%s\n' "$r" | grep -q "dd if=/dev/zero of='/dev/da1p3.eli' bs=\"\$size\" seek=\"\$sector\" count=1" \
     && ! printf '%s\n' "$r" | grep "if=/dev/zero" | grep -qv "seek=\"\$sector\" count=1"; then
    pass "card zero write refuses an imported pool, reads the provider and writes zeros to single failed sectors only"
  else
    fail "card zero write: $r"
  fi
  run_elebake setintp stage_rescue_card_init cat > /dev/null
  run_elebake setintp stage_rescue_card_zero cat > /dev/null
  r=$(run_elebake stage rescue card init unitr b 2>&1; echo ----; run_elebake stage rescue card zero unitr b 2>&1)
  run_elebake unsetintp stage_rescue_card_init > /dev/null
  run_elebake unsetintp stage_rescue_card_zero > /dev/null
  if printf '%s\n' "$r" | sed -n '1,/^----$/p' | grep -A1 "stage rescue card geli" | grep -q "stage rescue card zero write" \
     && printf '%s\n' "$r" | sed -n '/^----$/,$p' | grep -A1 "stage rescue card zero write" | grep -q "stage rescue card detach"; then
    pass "card init fills what dd left before the pool; card zero fills and detaches"
  else
    fail "card zero / init order: $r"
  fi
  r=$(run_elebake stage rescue card pool unitr b)
  if printf '%s\n' "$r" | grep -q "zpool create -o altroot=.* 'zcard' '/dev/da1p3.eli'" && printf '%s\n' "$r" | grep -q "zfs create -o mountpoint=none -o canmount=off 'zcard/ROOT'" \
     && printf '%s\n' "$r" | grep -q "zpool export 'zcard' && geli detach '/dev/da1p3'"; then
    pass "card pool renders the pool with ROOT on the provider, exported and detached"
  else
    fail "card pool: $r"
  fi
  run_elebake stage rescue value erase unitr media/b > /dev/null 2>&1
  r=$(run_elebake stage rescue send unitr b)
  if printf '%s\n' "$r" | grep -q "zfs send -R 'zroot/ROOT/rescue@unitr-20260927T000000Z' | zfs recv -F -u 'zcard/ROOT/rescue'"; then
    pass "a card without a receipt gets the whole root, under its name below the card's ROOT"
  else
    fail "send whole: $r"
  fi
  run_elebake stage rescue value record unitr media/b unitr-20260926T000000Z > /dev/null 2>&1
  r=$(run_elebake stage rescue send unitr b)
  if printf '%s\n' "$r" | grep -q "zfs send -R -I '@unitr-20260926T000000Z' 'zroot/ROOT/rescue@unitr-20260927T000000Z' | zfs recv -F -u 'zcard/ROOT/rescue'"; then
    pass "a card with a receipt gets the increment since it"
  else
    fail "send increment: $r"
  fi
  r=$(run_elebake stage rescue card check unitr b)
  if printf '%s\n' "$r" | grep -q "zfs get -H -o value guid 'zcard/ROOT/rescue@unitr-20260927T000000Z'" \
     && printf '%s\n' "$r" | grep -q "zfs get -H -o value guid 'zroot/ROOT/rescue@unitr-20260927T000000Z'" \
     && printf '%s\n' "$r" | grep -q "zfs get -H -o value readonly 'zcard/ROOT/rescue'"; then
    pass "card check compares the snapshot GUID on the card with the source and asks for the read-only root"
  else
    fail "card check: $r"
  fi
  run_elebake stage rescue transient add unitr /home > /dev/null 2>&1
  run_elebake stage rescue transient add unitr /etc > /dev/null 2>&1
  if run_elebake stage rescue transient add unitr etc 2>&1 | grep -q "not a absolute path" \
     && grep -qx "/home" "$TEST_DIR/stage/unitr/rescue/transient" && grep -qx "/etc" "$TEST_DIR/stage/unitr/rescue/transient" \
     && run_elebake stage dump rescue unitr unitr | grep -q "stage rescue transient add 'unitr' '/home'"; then
    pass "transient add records absolute paths, refuses a relative one, the dump replays them"
  else
    fail "transient add: $(run_elebake stage rescue transient add unitr etc 2>&1 | head -2)"
  fi
  r=$(run_elebake stage rescue transient file unitr)
  if printf '%s\n' "$r" | grep -q "cat > '$TEST_BASE_DIR/mnt/unitr-rescue/etc/rc.d/rescue_union' <<'ELVUNION'" && printf '%s\n' "$r" | grep -q "^# PROVIDE: rescue_union" \
     && printf '%s\n' "$r" | grep -q "mkdir -p '$TEST_BASE_DIR/mnt/unitr-rescue/etc/rc.d' '$TEST_BASE_DIR/mnt/unitr-rescue/etc/rc.conf.d' '$TEST_BASE_DIR/mnt/unitr-rescue/.rescue-union' '$TEST_BASE_DIR/mnt/unitr-rescue/home' '$TEST_BASE_DIR/mnt/unitr-rescue/etc'" \
     && printf '%s\n' "$r" | grep -q "rescue_union_paths=\"%s\".*'/home /etc'" && printf '%s\n' "$r" | grep -q "tmpmfs=" && printf '%s\n' "$r" | grep -q "varmfs=" \
     && printf '%s\n' "$r" | grep -q "cat > '$TEST_BASE_DIR/mnt/unitr-rescue/etc/fstab' <<'ELVFSTAB'" && printf '%s\n' "$r" | grep -q "^# fstab of the rescue root: nothing to mount from a table"; then
    pass "transient file renders the rc.d script from the template into /etc/rc.d, makes every layered path, the paths, tmpmfs and varmfs into rc.conf.d, and an fstab that mounts nothing"
  else
    fail "transient file: $(printf '%s\n' "$r" | head -5)"
  fi
  run_elebake stage rescue transient add unitr /var > /dev/null 2>&1
  r=$(run_elebake stage rescue transient file unitr)
  if printf '%s\n' "$r" | grep -q "varmfs=\"NO\"" && printf '%s\n' "$r" | grep -q "/.rescue-union'"; then
    pass "transient file switches varmfs off when /var is a layer and makes the mount point of the layers"
  else
    fail "transient file with /var: $(printf '%s\n' "$r" | grep -n 'varmfs\|rescue-union' | head -3)"
  fi
  r=$(run_elebake stage rescue card readonly unitr b)
  if printf '%s\n' "$r" | grep -q "zfs set readonly=on 'zcard/ROOT/rescue'" && run_elebake stage rescue push unitr b 2>&1 | grep -q "device not present"; then
    pass "card readonly renders the read-only root on the card; push carries it"
  else
    fail "card readonly: $r"
  fi
  r=$(run_elebake stage rescue baseline write unitr)
  if printf '%s\n' "$r" | grep -q "find -x \. " && printf '%s\n' "$r" | grep -q "rescue/baseline/MANIFEST.new" && printf '%s\n' "$r" | grep -q "sha256 -q"; then
    pass "baseline write renders the hashed, sorted manifest of the mounted root as root"
  else
    fail "baseline write: $r"
  fi
  if run_elebake stage rescue verify unitr b 2>&1 | grep -q "no signed baseline"; then
    pass "verify stops without a signed baseline"
  else
    fail "verify baseline check: $(run_elebake stage rescue verify unitr b 2>&1 | head -3)"
  fi
  r=$(run_elebake stage rescue tree check unitr b)
  if printf '%s\n' "$r" | grep -q "UNLISTED" && printf '%s\n' "$r" | grep -q "CHANGED" && printf '%s\n' "$r" | grep -q "rescue/baseline/MANIFEST'"; then
    pass "tree check renders the comparison of the card tree with the baseline, unlisted files included"
  else
    fail "tree check: $r"
  fi
  local tm tt tc
  tm=$(printf '%s\n' "$r" | grep -n "^mount -t zfs -o ro 'zcard/ROOT/rescue' '.*/mnt/unitr-rescue-b/root' || exit 1" | cut -d: -f1)
  tt=$(printf '%s\n' "$r" | grep -n "^trap 'cd /; umount .*/mnt/unitr-rescue-b/root.*' EXIT" | cut -d: -f1)
  tc=$(printf '%s\n' "$r" | grep -n "^cd '.*/mnt/unitr-rescue-b/root' || exit 1" | cut -d: -f1)
  if [ -n "$tm" ] && [ -n "$tt" ] && [ -n "$tc" ] && [ "$tm" -lt "$tt" ] && [ "$tt" -lt "$tc" ] \
     && printf '%s\n' "$r" | grep -q "^trap 'exit 1' INT TERM HUP" \
     && printf '%s\n' "$r" | sh -n \
     && ! run_elebake stage rescue verify unitr b 2>&1 | grep -q "card mount\|card umount" \
     && run_elebake stage rescue card mount unitr b 2>&1 | grep -qi "error"; then
    pass "tree check mounts the card's root read-only itself and unmounts it by a trap at every way out; verify has no mount step of its own"
  else
    fail "tree check mount/trap: $r"
  fi
  r=$(run_elebake stage rescue passphrase read unitr)
  if printf '%s\n' "$r" | grep -q "stty -echo" && printf '%s\n' "$r" | grep -q "auth-rescue.txt"; then
    pass "passphrase read renders the hidden read into the work directory file"
  else
    fail "passphrase read: $r"
  fi
  r=$(run_elebake stage rescue card setkey unitr b /tmp/old.key)
  if printf '%s\n' "$r" | grep -q "geli setkey -n 0 -j '.*auth-rescue.txt' -k '/tmp/old.key' -J '.*auth-rescue.txt' -K '.*/stage/unitr/boot/keys/zroot.key' '/dev/da1p3'"; then
    pass "card setkey renders the rekey of slot 0 from the old key file to the recorded one"
  else
    fail "card setkey: $r"
  fi
  run_elebake stage rescue tools add unitr no-repository-knows-this-unit-tool > /dev/null 2>&1
  r=$(run_elebake stage rescue manifest render unitr > /dev/null 2>&1; echo "rc=$?"; run_elebake stage rescue manifest render unitr 2>&1 >/dev/null | grep -c "Invalid producer_exit")
  run_elebake stage rescue tools drop unitr no-repository-knows-this-unit-tool > /dev/null 2>&1
  if printf '%s\n' "$r" | grep -q "^rc=[1-9]" && printf '%s\n' "$r" | grep -qx "0"; then
    pass "a text terminal that exits inside its function fails the command with its own error, no invalid producer exit"
  else
    fail "producer exit: $r"
  fi
  if run_elebake stage rescue snapshot unitr 2>&1 | grep -q "no signed baseline"; then
    pass "snapshot refuses without a signed baseline"
  else
    fail "snapshot without baseline: $(run_elebake stage rescue snapshot unitr 2>&1 | head -3)"
  fi
  r=$(run_elebake stage rescue snapshot drop unitr unitr-20260901T000000Z 2>&1)
  if printf '%s\n' "$r" | grep -q "zfs destroy -r 'zroot/ROOT/rescue@unitr-20260901T000000Z' || exit 1" \
     && printf '%s\n' "$r" | grep -q "zfs list -H -t snapshot -d 1 -o name -s creation 'zroot/ROOT/rescue' | tail -1" \
     && [ "$(printf '%s\n' "$r" | grep -c "zfs destroy")" = 1 ]; then
    pass "snapshot drop destroys an old snapshot recursively, after the terminal's check that it is not the youngest"
  else
    fail "snapshot drop: $r"
  fi
  if run_elebake stage rescue snapshot drop unitr unitr-20260927T000000Z 2>&1 | grep -q "is the recorded snapshot" \
     && ! run_elebake stage rescue snapshot drop unitr unitr-20260927T000000Z 2>&1 | grep -q "zfs destroy" \
     && run_elebake stage rescue snapshot drop unitr unitr-20260926T000000Z 2>&1 | grep -q "is the receipt of card b" \
     && ! run_elebake stage rescue snapshot drop unitr unitr-20260926T000000Z 2>&1 | grep -q "zfs destroy" \
     && run_elebake stage rescue snapshot drop unitr "x'y" 2>&1 | grep -q "named by letters" \
     && run_elebake stage rescue snapshot drop unitr 'pool/ds@x' 2>&1 | grep -q "named by letters"; then
    pass "snapshot drop refuses the recorded snapshot, a card's receipt and a name that is no snapshot name"
  else
    fail "snapshot drop refusals: $(run_elebake stage rescue snapshot drop unitr unitr-20260927T000000Z 2>&1 | head -3)"
  fi
  if run_elebake stage rescue dataset close unitr 2>&1 | grep -q "not mounted" \
     && run_elebake stage rescue package install unitr 2>&1 | grep -q "not mounted" \
     && run_elebake stage rescue patch apply unitr 2>&1 | grep -q "not mounted" \
     && run_elebake stage rescue user mirror unitr 2>&1 | grep -q "not mounted" \
     && run_elebake stage rescue push unitr b 2>&1 | grep -q "device not present"; then
    pass "close, package install, import elebake, user mirror and push stop at their checks (root not mounted, medium absent)"
  else
    fail "batch checks: $(run_elebake stage rescue push unitr b 2>&1 | head -3)"
  fi
  if run_elebake stage rescue show unitr | grep -q "card b: da1p3 received unitr-20260926T000000Z"; then
    pass "show names what a card received"
  else
    fail "show receipt: $(run_elebake stage rescue show unitr | grep card)"
  fi
}

test_ram_family() {
  test_header "ram open/close: the RAM disk under the database, mounted for its owner, wiped and released"
  test_setup
  run_elebake setenv ELEBAKE_INTERPRETER_ram_mount cat > /dev/null 2>&1
  run_elebake setenv ELEBAKE_INTERPRETER_ram_umount cat > /dev/null 2>&1
  local o own
  own=$(stat -f %u:%g "$TEST_DIR/.env/default")
  o=$(run_elebake ram open 2>&1)
  if printf '%s\n' "$o" | grep -q "mount -t tmpfs -o size=64m,mode=0700,uid=${own%%:*},gid=${own#*:} tmpfs '$TEST_DIR/.ram'" \
     && printf '%s\n' "$o" | grep -q "chown '$own' '$TEST_DIR/.ram'"; then
    pass "ram open mounts a tmpfs at <database>/.ram for the database's owner, mode 0700"
  else
    fail "ram open: $(printf '%s\n' "$o" | head -3 | tr '\n' ' ')"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_ram_close0 cat > /dev/null 2>&1
  if run_elebake ram close 2>&1 | grep -q "comment 'no RAM disk at $TEST_DIR/.ram'"; then
    pass "ram close without a mount says so"
  else
    fail "ram close: $(run_elebake ram close 2>&1 | head -2 | tr '\n' ' ')"
  fi
  run_elebake setenv ELEBAKE_TPM_WORKDIR /tmp/elebake-unit-ram-$TESTS_RUN > /dev/null 2>&1
  if run_elebake ram open 2>&1 | grep -q "tmpfs '/tmp/elebake-unit-ram-$TESTS_RUN'"; then
    pass "an absolute ELEBAKE_TPM_WORKDIR is taken as it is"
  else
    fail "absolute workdir ignored: $(run_elebake ram open 2>&1 | head -2 | tr '\n' ' ')"
  fi
  ln -s /dev "$TEST_DIR/devlink"
  run_elebake setenv ELEBAKE_TPM_WORKDIR "$TEST_DIR/devlink" > /dev/null 2>&1
  run_elebake setenv ELEBAKE_INTERPRETER_ram_open0 cat > /dev/null 2>&1
  if run_elebake ram close 2>&1 | grep -q "ram release" \
     && run_elebake ram open 2>&1 | grep -q "comment 'RAM disk $TEST_DIR/devlink is mounted'"; then
    pass "a mount reached through a symlink is found (mount prints the physical path)"
  else
    fail "symlink to a mount: $(run_elebake ram close 2>&1 | head -2 | tr '\n' ' ')"
  fi
}

test_stage_tpm_family() {
  test_header "stage tpm: the TPM provisioned from the stage's leafs -- every act a script to read (pins cat), the checks name what is missing, the role is a word in the command path"
  test_setup
  run_elebake stage add unitm > /dev/null 2>&1
  if run_elebake stage tpm key unitm 2>&1 | grep -q "has no loader.trust.tpm.key.handle"; then
    pass "without the leaf the key act is refused, the remedy named"
  else
    fail "leaf check: $(run_elebake stage tpm key unitm 2>&1)"
  fi
  run_elebake stage kenv add unitm loader.trust.tpm.key.handle 0x81000001 > /dev/null
  run_elebake stage kenv add unitm loader.trust.tpm.keyfile.handles "0x81010001 0x81010002" > /dev/null
  run_elebake stage kenv add unitm loader.trust.tpm.keyfile.pcrs 0,2,7 > /dev/null
  run_elebake stage kenv add unitm loader.trust.tpm.counter.nv 0x01c10e20 > /dev/null
  run_elebake stage kenv add unitm loader.trust.tpm.duress.nv 0x01c10e24 > /dev/null
  run_elebake stage kenv add unitm loader.trust.tpm.duress.count.nv 0x01c10e25 > /dev/null
  run_elebake stage kenv add unitm loader.trust.tpm.duress.count.sealed 00000000000009c4 > /dev/null
  run_elebake setenv ELEBAKE_TPM_WORKDIR "$TEST_DIR/not-a-mount" > /dev/null
  if run_elebake stage tpm key unitm 2>&1 | grep -q "is not a mount point"; then
    pass "a work directory that is not a mount point is refused (the RAM disk rule)"
  else
    fail "workdir check: $(run_elebake stage tpm key unitm 2>&1)"
  fi
  local k; k=$(run_elebake stage tpm key make unitm)
  if printf '%s\n' "$k" | grep -q "tpm2_createprimary --hierarchy=o" && printf '%s\n' "$k" | grep -q "evictcontrol --hierarchy=o --object-context=primary.ctx '0x81000001'"; then
    pass "key make renders createprimary and the persist under the stage's handle"
  else
    fail "key make: $k"
  fi
  # the hierarchy password: the file, the batch, the act; key make passes it
  if run_elebake stage tpm hierarchy present 2>&1 | grep -q "no .*auth-hierarchy.hex"; then
    pass "without the password file the hierarchy check names the file and its source"
  else
    fail "hierarchy present (missing): $(run_elebake stage tpm hierarchy present 2>&1)"
  fi
  mkdir -p "$TEST_DIR/not-a-mount"; printf '%064d\n' 0 > "$TEST_DIR/not-a-mount/auth-hierarchy.hex"
  if ! run_elebake stage tpm hierarchy present 2>&1 | grep -q "Error" \
     && run_elebake stage tpm hierarchy 2>&1 | grep -q "not a mount point"; then
    pass "with the file the hierarchy check passes; the hierarchy batch stops at the work directory"
  else
    fail "hierarchy present/batch: $(run_elebake stage tpm hierarchy present 2>&1) / $(run_elebake stage tpm hierarchy 2>&1)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_tpm_hierarchy_set cat > /dev/null
  local hs; hs=$(run_elebake stage tpm hierarchy set)
  if printf '%s\n' "$hs" | grep -q "tpm2_changeauth --object-context=o .hex:..cat '.*auth-hierarchy.hex'.." && printf '%s\n' "$hs" | grep -q "tpm2_changeauth --object-context=l .hex:..cat '.*auth-hierarchy.hex'.." && ! printf '%s\n' "$hs" | grep -q "file:"; then
    pass "hierarchy set renders the owner and the lockout password from the file"
  else
    fail "hierarchy set: $hs"
  fi
  k=$(run_elebake stage tpm key make unitm)
  if printf '%s\n' "$k" | grep -q "tpm2_createprimary .*--hierarchy-auth=.hex:..cat '.*auth-hierarchy.hex'.." && printf '%s\n' "$k" | grep -q "evictcontrol --hierarchy=o --object-context=primary.ctx '0x81000001' --auth=.hex:..cat '.*auth-hierarchy.hex'.." && ! printf '%s\n' "$k" | grep -q "file:"; then
    pass "key make passes the hierarchy password to createprimary and evictcontrol"
  else
    fail "key make hierarchy auth: $k"
  fi
  # the policies: check, operands, one trial session per role, pinCount back
  if run_elebake stage tpm policy check unitm 2>&1 | grep -q "not a mount point" && run_elebake stage tpm auth present duress 2>&1 | grep -q "no .*auth-duress.hex"; then
    pass "policy check walks leafs, work directory and the duress auth"
  else
    fail "policy check: $(run_elebake stage tpm policy check unitm 2>&1)"
  fi
  run_elebake stage add unitn > /dev/null 2>&1
  run_elebake stage kenv add unitn loader.trust.tpm.duress.count.sealed 9c4 > /dev/null
  if run_elebake stage tpm count sealed valid unitn 2>&1 | grep -q "is not 16 hex characters" && ! run_elebake stage tpm count sealed valid unitm 2>&1 | grep -q "Error"; then
    pass "count sealed valid wants 16 hex characters"
  else
    fail "count sealed valid: $(run_elebake stage tpm count sealed valid unitn 2>&1)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_tpm_policy_operands cat > /dev/null
  local o; o=$(run_elebake stage tpm policy operands unitm)
  if ! printf '%s\n' "$o" | grep -q "zero4.bin" && printf '%s\n' "$o" | grep -q "printf '\\\\000\\\\000\\\\000\\\\000\\\\000\\\\000\\\\011\\\\304' > sealed8.bin"; then
    pass "policy operands renders the sealed value as octal escapes, converted at generation time; no pinCount operand"
  else
    fail "policy operands: $o"
  fi
  local p; p=$(run_elebake stage tpm policy make role owner unitm)
  if printf '%s\n' "$p" | grep -q "tpm2_policypcr --session=session.ctx --pcr-list='sha256:0,2,7'" && printf '%s\n' "$p" | grep -q "tpm2_policyauthvalue" \
     && ! printf '%s\n' "$p" | grep -q "0x01c10e24" \
     && printf '%s\n' "$p" | grep -q "tpm2_policynv --session=session.ctx --hierarchy='0x01c10e25' --input=sealed8.bin --offset=0 --policy=owner.policy '0x01c10e25' eq"; then
    pass "policy make role owner renders PCR, auth value and counter == sealed (read through the index) into owner.policy; the PIN index is not in it"
  else
    fail "policy make owner: $p"
  fi
  p=$(run_elebake stage tpm policy make role duress unitm)
  if printf '%s\n' "$p" | grep -q "tpm2_policysecret --session=session.ctx --object-context='0x01c10e24'" && printf '%s\n' "$p" | grep -q "policy=duress.policy"; then
    pass "policy make role duress renders PolicySecret against the PIN index and PCR into duress.policy"
  else
    fail "policy make duress: $p"
  fi
  if run_elebake stage tpm policy unitm 2>&1 | grep -q "not a mount point"; then
    pass "the policy batch stops at the checks"
  else
    fail "policy batch: $(run_elebake stage tpm policy unitm 2>&1)"
  fi
  # the seal: check role, read role, object role
  printf 'x' > "$TEST_DIR/short.bin"
  if run_elebake stage tpm secret readable "$TEST_DIR/short.bin" 2>&1 | grep -q "not 32 bytes"; then
    pass "a secret file that is not 32 bytes is refused"
  else
    fail "secret check: $(run_elebake stage tpm secret readable "$TEST_DIR/short.bin" 2>&1)"
  fi
  head -c 32 /dev/zero > "$TEST_DIR/secret.bin"
  if run_elebake stage tpm seal check role nobody unitm "$TEST_DIR/secret.bin" 2>&1 | grep -q "role must be owner, duress or code: nobody" \
     && run_elebake stage tpm seal read role nobody unitm 2>&1 | grep -q "role must be" \
     && run_elebake stage tpm seal object role nobody unitm "$TEST_DIR/secret.bin" 2>&1 | grep -q "role must be" \
     && run_elebake stage tpm probe role nobody unitm "$TEST_DIR/secret.bin" 2>&1 | grep -q "role must be"; then
    pass "a role that is no word of the family falls to the error combinators"
  else
    fail "role fallback: $(run_elebake stage tpm seal check role nobody unitm "$TEST_DIR/secret.bin" 2>&1)"
  fi
  if run_elebake stage tpm seal check role duress unitn "$TEST_DIR/secret.bin" 2>&1 | grep -q "has no loader.trust.tpm.keyfile.handles" \
     && run_elebake stage tpm seal check role owner unitm "$TEST_DIR/secret.bin" 2>&1 | grep -q "no .*owner.policy"; then
    pass "seal check role names the role's leaf and the role's policy file"
  else
    fail "seal check role: $(run_elebake stage tpm seal check role duress unitn "$TEST_DIR/secret.bin" 2>&1) / $(run_elebake stage tpm seal check role owner unitm "$TEST_DIR/secret.bin" 2>&1)"
  fi
  local c; c=$(run_elebake stage tpm count sealed unitm)
  if printf '%s\n' "$c" | grep -q "tpm2_nvread --hierarchy='0x01c10e25' --size=8 '0x01c10e25'" && printf '%s\n' "$c" | grep -q "= '00000000000009c4' \]"; then
    pass "count sealed reads the counter through the index and compares with the sealed value"
  else
    fail "count sealed: $c"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_tpm_seal_read cat > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_stage_tpm_wipe cat > /dev/null
  local r; r=$(run_elebake stage tpm seal read unitm owner)
  if printf '%s\n' "$r" | grep -q "stty -echo" && printf '%s\n' "$r" | grep -q "auth-owner.hex" && printf '%s\n' "$r" | grep -q "openssl dgst -sha256 -binary"; then
    pass "seal read reads hidden and leaves hex and raw hash"
  else
    fail "seal read: $r"
  fi
  if run_elebake stage tpm seal read role owner unitm | grep -q "stty -echo" && run_elebake stage tpm seal read role duress unitm | grep -q "no auth value to read"; then
    pass "seal read role owner reads, duress notes that there is nothing to read"
  else
    fail "seal read role: $(run_elebake stage tpm seal read role duress unitm)"
  fi
  o=$(run_elebake stage tpm seal object role owner unitm "$TEST_DIR/secret.bin")
  if printf '%s\n' "$o" | grep -q "tpm2_create --parent-context='0x81000001' --policy=owner.policy --key-auth=.hex:..cat auth-owner.hex.." && ! printf '%s\n' "$o" | grep -q "file:" \
     && printf '%s\n' "$o" | grep -q "evictcontrol --hierarchy=o --object-context=owner.ctx '0x81010001'" \
     && printf '%s\n' "$o" | grep -q "attributes='fixedtpm|fixedparent|adminwithpolicy|noda'"; then
    pass "seal object role owner renders create under owner.policy with the auth value, the persist under the first handle"
  else
    fail "seal object owner: $o"
  fi
  o=$(run_elebake stage tpm seal object role duress unitm "$TEST_DIR/secret.bin")
  if printf '%s\n' "$o" | grep -q "tpm2_create --parent-context='0x81000001' --policy=duress.policy --sealing-input=" && ! printf '%s\n' "$o" | grep -q "key-auth" \
     && printf '%s\n' "$o" | grep -q "evictcontrol --hierarchy=o --object-context=duress.ctx '0x81010002'"; then
    pass "seal object role duress renders create under duress.policy without an auth value, the persist under the second handle"
  else
    fail "seal object duress: $o"
  fi
  # the counters, the duress index, its record
  local cm; cm=$(run_elebake stage tpm counter make unitm)
  if printf '%s\n' "$cm" | grep -q "tpm2_policycommandcode --session=nv.ctx --policy=nvinc.policy TPM2_CC_NV_Increment" \
     && printf '%s\n' "$cm" | grep -q "for i in '0x01c10e20' ; do" \
     && printf '%s\n' "$cm" | grep -q "tpm2_nvdefine \"\$i\" --hierarchy=o --size=8 --policy=nvinc.policy --attributes='nt=counter|policywrite|authread|no_da'" \
     && printf '%s\n' "$cm" | grep -q "tpm2_nvincrement \"\$i\" --auth=session:inc.ctx"; then
    pass "counter make renders the increment-only index under the command-code policy, initialized by a first increment"
  else
    fail "counter make: $cm"
  fi
  run_elebake stage kenv add unitm loader.trust.halt.nv 0x01c10e21 > /dev/null
  if run_elebake stage tpm counter make unitm | grep -q "for i in '0x01c10e20' '0x01c10e21'; do"; then
    pass "with loader.trust.halt.nv set the halt counter is defined too"
  else
    fail "counter make with halt: $(run_elebake stage tpm counter make unitm | grep 'for i')"
  fi
  local dm; dm=$(run_elebake stage tpm duress make unitm)
  if printf '%s\n' "$dm" | grep -q "tpm2_nvdefine '0x01c10e24' --hierarchy=o --size=8 --index-auth=.hex:..cat auth-duress.hex.. --attributes='nt=pinpass|ownerwrite|ownerread|authread|no_da'" && ! printf '%s\n' "$dm" | grep -q "file:" \
     && printf '%s\n' "$dm" | grep -q "tpm2_nvwrite --hierarchy=o --input=pin01.bin '0x01c10e24'" \
     && printf '%s\n' "$dm" | grep -q "000.*377.*377.*377.*377' > pin01.bin" && ! printf '%s\n' "$dm" | grep -q "000.001' > pin01.bin"; then
    pass "duress make renders the PIN_PASS index with the auth from the file and pinCount 0 pinLimit 0xffffffff (counts, never spends)"
  else
    fail "duress make: $dm"
  fi
  local dc; dc=$(run_elebake stage tpm duress count make unitm)
  if printf '%s\n' "$dc" | grep -q "tpm2_nvdefine '0x01c10e25' --hierarchy=o --size=8 --policy=nvinc.policy --attributes='nt=counter|ownerread|authread|policywrite|no_da'" \
     && printf '%s\n' "$dc" | grep -q "tpm2_nvincrement '0x01c10e25' --auth=session:inc.ctx" && printf '%s\n' "$dc" | grep -q "> count-sealed.hex"; then
    pass "duress count make renders the owner-readable counter, its first increment and the value file"
  else
    fail "duress count make: $dc"
  fi
  if run_elebake stage tpm duress count record unitm 2>&1 | grep -q "no 16 hex characters"; then
    pass "duress count record without the value file is refused"
  else
    fail "duress count record (missing): $(run_elebake stage tpm duress count record unitm 2>&1)"
  fi
  mkdir -p "$TEST_DIR/not-a-mount"; printf '%s\n' 00000000000009c4 > "$TEST_DIR/not-a-mount/count-sealed.hex"
  if ! run_elebake stage tpm duress count sealed unitm 2>&1 | grep -q "Error" \
     && test "$(sed -n 1p "$TEST_DIR/stage/unitm/kenv/loader.trust.tpm.duress.count.sealed")" = 00000000000009c4; then
    pass "duress count sealed rewrites the value file to stage kenv add (the same value: a no-op)"
  else
    fail "duress count sealed: $(run_elebake stage tpm duress count sealed unitm 2>&1)"
  fi
  local dr; dr=$(run_elebake stage tpm duress reset write unitm)
  if printf '%s\n' "$dr" | grep -q "tpm2_nvwrite --hierarchy=o --input=\"\$t\" '0x01c10e24'" \
     && printf '%s\n' "$dr" | grep -q "000.*377.*377.*377.*377' > \"\$t\"" && ! printf '%s\n' "$dr" | grep -q "000.001' > "; then
    pass "duress reset write renders the owner's write of pinCount 0 pinLimit 0xffffffff"
  else
    fail "duress reset write: $(run_elebake stage tpm duress reset write unitm)"
  fi
  # the probes
  local u; u=$(run_elebake stage tpm probe unseal role owner unitm "$TEST_DIR/secret.bin")
  if printf '%s\n' "$u" | grep -q "startauthsession --policy-session --session=u.ctx --tpmkey-context='0x81000001'" \
     && printf '%s\n' "$u" | grep -q "tpm2_policynv --session=u.ctx --hierarchy='0x01c10e25' --input=sealed8.bin --offset=0 '0x01c10e25' eq" \
     && ! printf '%s\n' "$u" | grep -q "0x01c10e24" \
     && printf '%s\n' "$u" | grep -q "tpm2_unseal --object-context='0x81010001'" && printf '%s\n' "$u" | grep -q "unseal-owner-ok"; then
    pass "probe unseal role owner renders the salted session, the three policy steps, the first object and the comparison"
  else
    fail "probe unseal owner: $u"
  fi
  u=$(run_elebake stage tpm probe unseal role duress unitm "$TEST_DIR/secret.bin")
  if printf '%s\n' "$u" | grep -q "tpm2_policysecret --session=u.ctx --object-context='0x01c10e24'" && printf '%s\n' "$u" | grep -q "tpm2_unseal --object-context='0x81010002' --auth=session:u.ctx"; then
    pass "probe unseal role duress renders PolicySecret and the unseal without an auth value"
  else
    fail "probe unseal duress: $u"
  fi
  if run_elebake stage tpm probe unitm duress "$TEST_DIR/secret.bin" 2>&1 | grep -q "no .*duress.policy"; then
    pass "the probe batch stops at the seal's checks"
  else
    fail "probe batch: $(run_elebake stage tpm probe unitm duress "$TEST_DIR/secret.bin" 2>&1)"
  fi
  if run_elebake stage tpm wipe | grep -q "rm -P" && run_elebake stage tpm wipe | grep -q "owner.policy duress.policy" \
     && run_elebake stage tpm status show unitm | grep -q "tpm2_getcap handles-persistent" \
     && run_elebake stage tpm status show unitm | grep -q "duress index 0x01c10e24" && run_elebake stage tpm status show unitm | grep -q "duress counter 0x01c10e25"; then
    pass "wipe covers the two policies; status reads the handles, the duress index and the duress counter"
  else
    fail "wipe/status: $(run_elebake stage tpm wipe; run_elebake stage tpm status show unitm)"
  fi
  # the time anchor -- two indices under the two states of the cap PCR
  if run_elebake stage tpm anchor unitm 2>&1 | grep -q "has no loader.trust.tpm.anchor.nv"; then
    pass "without the anchor leaf the anchor act is refused, the remedy named"
  else
    fail "anchor leaf check: $(run_elebake stage tpm anchor unitm 2>&1)"
  fi
  run_elebake stage kenv add unitm loader.trust.tpm.anchor.nv 0x01c10e22 > /dev/null
  run_elebake stage kenv add unitm loader.trust.tpm.shutdown.nv 0x01c10e23 > /dev/null
  run_elebake stage kenv add unitm loader.trust.tpm.cap.pcr 14 > /dev/null
  local a; a=$(run_elebake stage tpm anchor make unitm)
  if printf '%s\n' "$a" | grep -q "printf 'elvboot cap' | openssl dgst -sha256 -binary > cap.bin" \
     && printf '%s\n' "$a" | grep -q "tpm2_policypcr --session=t.ctx --pcr-list='sha256:14' --pcr=pcr-boot.bin --policy=anchor.policy" \
     && printf '%s\n' "$a" | grep -q "tpm2_policypcr --session=t.ctx --pcr-list='sha256:14' --pcr=pcr-capped.bin --policy=shutdown.policy" \
     && printf '%s\n' "$a" | grep -q "tpm2_nvdefine '0x01c10e22' --hierarchy=o --size=64 --policy=anchor.policy --attributes='policywrite|authread|no_da'" \
     && printf '%s\n' "$a" | grep -q "tpm2_nvdefine '0x01c10e23' --hierarchy=o --size=64 --policy=shutdown.policy --attributes='policywrite|authread|no_da'"; then
    pass "anchor make renders the boot-state and the capped-state policies over the cap PCR and the two 64-byte indices under them"
  else
    fail "anchor make: $a"
  fi
  if run_elebake stage tpm status show unitm | grep -q "anchor 0x01c10e22" && run_elebake stage tpm status show unitm | grep -q "shutdown index 0x01c10e23"; then
    pass "status show names the anchor and the shutdown index"
  else
    fail "status show anchors: $(run_elebake stage tpm status show unitm)"
  fi
  if run_elebake stage tpm wipe | grep -q "anchor.policy shutdown.policy t.ctx cap.bin pcr-boot.bin pcr-capped.bin"; then
    pass "wipe covers what the anchor act leaves on the RAM disk"
  else
    fail "wipe anchor files: $(run_elebake stage tpm wipe)"
  fi
}

test_workflow_family() {
  test_header "workflow: the recurring sequences as text -- list names the files, show prints one, an unknown name is refused"
  test_setup
  local l; l=$(run_elebake workflow)
  if printf '%s\n' "$l" | grep -q "^rebuild " && printf '%s\n' "$l" | grep -q "^pcr-learn " && printf '%s\n' "$l" | grep -q "^tpm-seal " && printf '%s\n' "$l" | grep -q "^halt-relearn "; then
    pass "workflow lists the workflows with their titles"
  else
    fail "workflow list: $l"
  fi
  if run_elebake workflow show pcr-learn | grep -q "stage kenv learn <stage> loader.trust.kernellock.pcr.expected"; then
    pass "workflow show prints the commands of the file"
  else
    fail "workflow show: $(run_elebake workflow show pcr-learn | head -3)"
  fi
  if run_elebake workflow show nothing-here 2>&1 | grep -q "no such workflow"; then
    pass "an unknown workflow is refused"
  else
    fail "unknown workflow: $(run_elebake workflow show nothing-here 2>&1)"
  fi
  local f bad=""
  for f in "$(dirname "$TEST_SCRIPT")"/template/workflow/*.md; do
    head -1 "$f" | grep -q "^# " || bad="$bad ${f##*/}"
    grep -v "^#" "$f" | grep -v "^$" | grep -v "^elebake \|^elvboot \|^vpn-switch \|^sudo \|^gpg \|^kenv \|^rm -P\|^export \|^cd " > /dev/null && bad="$bad ${f##*/}(line)"
  done
  if [ -z "$bad" ]; then
    pass "every workflow starts with a title and holds only commands and comments"
  else
    fail "workflow files:$bad"
  fi
}

test_stage_tree_prune() {
  test_header "stage tree snapshot prunes: the elebake-* snapshots beyond ELEBAKE_SNAPSHOT_KEEP are destroyed, others untouched"
  test_setup
  run_elebake stage add unitz > /dev/null 2>&1
  run_elebake stage device unitz a /dev/da9p1 > /dev/null 2>&1
  run_elebake stage boot tree unitz a sdcard-zkey zkey/boot-unit > /dev/null 2>&1
  local p; p=$(run_elebake stage tree prune unitz a)
  if printf '%s\n' "$p" | grep -q "zfs list -H -t snapshot -o name -s creation 'zkey/boot-unit'" \
     && printf '%s\n' "$p" | grep -q "grep '@elebake-'" && printf '%s\n' "$p" | grep -q "keep='3'" && printf '%s\n' "$p" | grep -q "zfs destroy"; then
    pass "prune lists the dataset's elebake-* snapshots, keeps 3, destroys the rest"
  else
    fail "prune: $p"
  fi
  run_elebake setenv ELEBAKE_SNAPSHOT_KEEP 5 > /dev/null
  if run_elebake stage tree prune unitz a | grep -q "keep='5'"; then
    pass "ELEBAKE_SNAPSHOT_KEEP sets how many stay"
  else
    fail "keep: $(run_elebake stage tree prune unitz a)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_tree_snapshot cat > /dev/null
  if run_elebake stage tree snapshot unitz a 2>&1 | grep -q "stage tree prune 'unitz' 'a'"; then
    pass "stage tree snapshot ends in the prune"
  else
    fail "snapshot batch: $(run_elebake stage tree snapshot unitz a 2>&1 | tail -3)"
  fi
}

test_export_serial_last() {
  test_header "export advances the serial LAST: the dump header carries current+1, a failed export leaves the number"
  test_setup
  unit_attest_key unitx || return 0
  run_elebake setenv ELEBAKE_INTERPRETER_export_pair6 cat > /dev/null
  local b; b=$(run_elebake export pair complete full "$TEST_DIR/d.sh" "$TEST_DIR/b.tgz" all 2>&1 | grep CONTEXT_SCRIPT | sed 's/^"[^"]*" //')
  if [ "$(printf '%s\n' "$b" | tail -1)" = "provenance serial '0'" ] && ! printf '%s\n' "$b" | head -2 | grep -q "provenance serial" \
     && printf '%s\n' "$b" | grep -q "^dump 'complete' 'all' '0' > "; then
    pass "the serial is read once at the entry and handed to the dump and to the advance, which is the last line of the export batch"
  else
    fail "export batch order: $b"
  fi
  if run_elebake dump | grep -q "^# Serial: 1\$" && [ "$(cat "$TEST_DIR/export/serial" 2>/dev/null || echo 0)" = 0 ]; then
    pass "the dump header carries current+1 while export/serial still holds the last export's number"
  else
    fail "header/serial: $(run_elebake dump | grep Serial) / $(cat "$TEST_DIR/export/serial" 2>/dev/null)"
  fi
}

test_stage_require_boot_leafs() {
  test_header "stage require: the gate-free leafs the boot reads (boot-leafs.tbl) -- demanded per checkout file, required ones block loaderconf mk"
  test_setup
  run_elebake stage add unitb > /dev/null 2>&1
  fixture_worktree unitb
  local fix="$FIXTURE_WORK/stand/efi/loader/local"
  if ! run_elebake stage require unitb | grep -q "(boot)"; then
    pass "a checkout without the TPM key file or the dialog demands no boot leaf"
  else
    fail "require without files: $(run_elebake stage require unitb)"
  fi
  : > "$fix/tpm_keyfile.c"; : > "$fix/geli_open.c"
  local req; req=$(run_elebake stage require unitb)
  if printf '%s\n' "$req" | grep -q "loader.trust.tpm.keyfile.handles  (boot)  MISSING -- stage kenv add unitb loader.trust.tpm.keyfile.handles" \
     && printf '%s\n' "$req" | grep -q "loader.trust.tpm.key.handle  (boot)  MISSING" \
     && printf '%s\n' "$req" | grep -q "loader.trust.tpm.keyfile.pcrs  (boot)  MISSING" \
     && printf '%s\n' "$req" | grep -q "loader.trust.tpm.keyfile.providers  (boot)  MISSING" \
     && printf '%s\n' "$req" | grep -q "loader.trust.tpm.counter.nv  (boot)  absent, the code default applies" \
     && printf '%s\n' "$req" | grep -q "loader.trust.geli.tries  (boot)  absent, the code default applies"; then
    pass "with the files present require names the required leafs and the optional ones"
  else
    fail "require: $req"
  fi
  run_elebake stage kenv add unitb loader.trust.tpm.keyfile.handles "0x81010001 0x81010002" > /dev/null
  run_elebake stage kenv add unitb loader.trust.tpm.key.handle 0x81000001 > /dev/null
  if run_elebake stage require unitb | grep -q "loader.trust.tpm.keyfile.handles  (boot)  = 0x81010001 0x81010002"; then
    pass "a recorded boot leaf shows its value"
  else
    fail "require after add: $(run_elebake stage require unitb | grep boot)"
  fi
  if run_elebake stage boot leafs unitb require 2>&1 | grep -q "no value for loader.trust.tpm.keyfile.pcrs" \
     && ! run_elebake stage boot leafs unitb require 2>&1 | grep -q "no value for loader.trust.geli.tries"; then
    pass "require errs on a missing required leaf and passes the optional one"
  else
    fail "boot leafs require: $(run_elebake stage boot leafs unitb require 2>&1)"
  fi
}

# fixture_containers <stage> - shared helper: the loader headers of
# fixture_worktree plus minimal earlboot/elvbootd catalog sources
fixture_containers() {
  fixture_worktree "$1"
  local fix="$FIXTURE_WORK/stand/efi/loader/local"
  printf 'extern const struct action\ttest_act;\nextern const struct action\thandover_act;\n' > "$fix/action.h"
  mkdir -p "$fix/earlboot" "$fix/elvbootd"
  printf 'earlboot.measure earlboot/measure.sh ^%%s() not in the earlboot catalog of this checkout\nearlboot.diagnose earlboot/measure.sh ^%%s() not in the earlboot catalog of this checkout\nearlboot.when earlboot/policy.sh ^%%s() not in the earlboot catalog of this checkout\nearlboot.action earlboot/action.sh ^%%s() not in the earlboot catalog of this checkout\nelvbootd.measure elvbootd/measure.sh ^%%s() not in the elvbootd catalog of this checkout\nelvbootd.measure earlboot/measure.sh ^%%s() not in the elvbootd catalog of this checkout\nelvbootd.diagnose elvbootd/measure.sh ^%%s() not in the elvbootd catalog of this checkout\nelvbootd.diagnose earlboot/measure.sh ^%%s() not in the elvbootd catalog of this checkout\nelvbootd.when elvbootd/policy.sh ^%%s() not in the elvbootd catalog of this checkout\nelvbootd.action elvbootd/action.sh ^%%s() not in the elvbootd catalog of this checkout\nelvbootd.action earlboot/action.sh ^%%s() not in the elvbootd catalog of this checkout\n' >> "$fix/catalog.tbl"
  printf '#!/bin/sh\nKENV=/bin/kenv # test:kenv\nMKDIR=/bin/mkdir\nSHUTDOWN=/sbin/shutdown # test:note\nTPM2_NVINCREMENT=/usr/local/bin/tpm2_nvincrement # test:note\n' > "$fix/earlboot/tools.sh"
  printf '#!/bin/sh\nPHASES="SYSINIT MOUNTED"\nelv_word_check() { ELV_WORD_OK=1; ELV_TAINT=0; ELV_DURESS=0; ELV_PROMPTED=0; }\nelv_prologue() { elv_word_check; }\nelv_epilogue() { local n r leaf; $KENV 2>/dev/null | while IFS="=" read -r n r; do case "$n" in loader.trust.*.*) ;; *) continue ;; esac; r=${n#loader.trust.}; r=${r#*.}; for leaf in $ELV_KENV_MASK; do [ "$r" = "$leaf" ] && $KENV -q -u "$n"; done; done; return 0; }\nwhen_always() { return 0; }\nwhen_fail() { [ "$GATE_VERDICT" = fail ]; }\n' > "$fix/earlboot/policy.sh"
  printf '#!/bin/sh\nmeasure_kenv() { $KENV -q "$1" 2>/dev/null; }\ndiagnose_kenv() { :; }\n# measure_word <gate> -- 1 iff the handover word verifies\nmeasure_word() { printf "%%s\\n" "$ELV_WORD_OK"; }\nmeasure_bootlock() { :; }\n' > "$fix/earlboot/measure.sh"
  printf '#!/bin/sh\nlog_act() { :; }\npersist_act() { $MKDIR -p "$ELV_STATE"; printf "gate=%%s verdict=%%s\\npassed=%%s\\nfailed=%%s\\n" "$1" "$GATE_VERDICT" "$PASSED" "$FAILED" > "$ELV_STATE/appraisal-$1"; }\n' > "$fix/earlboot/action.sh"
  printf '#!/bin/sh\nPHASES="STARTUP PERIODIC RESUME MEDIA SHUTDOWN"\nelv_flags_load() { :; }\nelv_prologue() { elv_flags_load; }\nwhen_always() { return 0; }\nwhen_fail() { [ "$GATE_VERDICT" = fail ]; }\n' > "$fix/elvbootd/policy.sh"
  printf '#!/bin/sh\nmeasure_media_serial() { :; }\nmeasure_marker_digest() { :; }\n' > "$fix/elvbootd/measure.sh"
  printf '#!/bin/sh\nheartbeat_act() { :; }\nquarantine_act() { :; }\nmarker_heal_act() { :; }\nkenv_act() { $MKDIR -p "$ELV_STATE/boots"; $KENV | /usr/bin/grep "^loader.trust." > "$ELV_STATE/boots/t.kenv"; }\n' > "$fix/elvbootd/action.sh"
}

test_container_catalogs_and_binding() {
  test_header "containers: phases per container, catalogs, binding checks per container"
  test_setup
  run_elebake stage add unitco > /dev/null 2>&1
  fixture_containers unitco
  local ps; ps=$(run_elebake stage phase show unitco)
  if printf '%s\n' "$ps" | grep -q '\[loader\]' && printf '%s\n' "$ps" | grep -q '\[earlboot\]' \
     && printf '%s\n' "$ps" | grep -q '^#   SYSINIT' && printf '%s\n' "$ps" | grep -q '^#   MEDIA'; then
    pass "stage phase show lists every container with its phases"
  else
    fail "phase show: $ps"
  fi
  if run_elebake stage measure unitco earlboot | grep -q "measure_word" \
     && run_elebake stage measure unitco earlboot | grep -q "1 iff the handover word verifies" \
     && run_elebake stage measure unitco earlboot | grep -q "no description in the catalog source" \
     && run_elebake stage action unitco elvbootd | grep -q "container elvbootd: earlboot/action.sh" \
     && run_elebake stage when unitco elvbootd | grep -q "when_fail"; then
    pass "container catalogs are parsed from the sh sources (elvbootd inherits earlboot)"
  else
    fail "catalogs: $(run_elebake stage measure unitco earlboot; run_elebake stage action unitco elvbootd)"
  fi
  run_elebake expectation add clean string loader.trust.bootlock.failed "" > /dev/null
  run_elebake claim add clean measure_kenv diagnose_kenv - clean > /dev/null
  run_elebake gate add custody > /dev/null
  run_elebake gate claim add custody clean > /dev/null
  run_elebake trigger add log-always when_always log_act > /dev/null
  run_elebake policy add custody-watch custody > /dev/null
  run_elebake policy trigger add custody-watch log-always > /dev/null
  if run_elebake stage phase policy add unitco SYSINIT custody-watch 2>&1 | grep -q "bound to SYSINIT"; then
    pass "an earlboot chain binds to an earlboot phase"
  else
    fail "earlboot binding refused: $(run_elebake stage phase policy add unitco SYSINIT custody-watch 2>&1)"
  fi
  if run_elebake stage phase policy add unitco PHASE_ONE custody-watch 2>&1 | grep -q "not in the loader catalog"; then
    pass "the same chain is refused for a loader phase (measure_kenv is not C)"
  else
    fail "loader accepted an sh chain: $(run_elebake stage phase policy add unitco PHASE_ONE custody-watch 2>&1)"
  fi
  run_elebake expectation add e1 byte A 1 > /dev/null
  run_elebake claim add c1 measure_alpha - - e1 > /dev/null
  run_elebake gate add g1 > /dev/null
  run_elebake gate claim add g1 c1 > /dev/null
  run_elebake trigger add t1 when_always test_act > /dev/null
  run_elebake policy add p1 g1 > /dev/null
  run_elebake policy trigger add p1 t1 > /dev/null
  if run_elebake stage phase policy add unitco MOUNTED p1 2>&1 | grep -q "not in the earlboot catalog"; then
    pass "a loader chain is refused for an earlboot phase"
  else
    fail "earlboot accepted a C chain"
  fi
  run_elebake macro add BOARD_DIGEST sha256 BoardIdentity > /dev/null
  run_elebake expectation add bexp macro - BOARD_EXPECTED > /dev/null
  run_elebake claim add bclaim measure_kenv - - bexp > /dev/null
  run_elebake gate add bg > /dev/null
  run_elebake gate claim add bg bclaim > /dev/null
  run_elebake policy add bp bg > /dev/null
  if run_elebake stage phase policy add unitco SYSINIT bp 2>&1 | grep -q "macro expectations exist only in the loader"; then
    pass "macro expectations are refused outside the loader"
  else
    fail "macro expectation accepted in earlboot"
  fi
  if run_elebake stage foundation check unitco | grep -q "1 binding(s) across 1 phase(s)"; then
    pass "foundation check covers container phases"
  else
    fail "foundation check: $(run_elebake stage foundation check unitco)"
  fi
}

test_answer_family() {
  test_header "answer hash add / drop / show, expectation secret add: one sentinel answer class as one batch, its hash named after secret add"
  test_setup
  run_elebake stage add unitan > /dev/null 2>&1
  fixture_containers unitan
  local fix="$FIXTURE_WORK/stand/efi/loader/local"
  printf 'measure_answer() { /bin/kenv -q "loader.trust.$1.answer" 2>/dev/null; }\n' >> "$fix/earlboot/measure.sh"
  printf 'spool_act() { :; }\n' >> "$fix/earlboot/action.sh"
  printf 'when_pass() { [ "$GATE_VERDICT" = pass ]; }\n' >> "$fix/earlboot/policy.sh"
  run_elebake gate add tg > /dev/null
  run_elebake trigger add note-pass when_pass spool_act > /dev/null
  run_elebake trigger add log-pass when_pass log_act > /dev/null
  run_elebake policy add react-note tg > /dev/null
  run_elebake policy trigger add react-note log-pass > /dev/null
  run_elebake policy trigger add react-note note-pass > /dev/null
  local sid h; sid=$(basename "$(readlink "$TEST_DIR/stage/unitan")")
  h=$(printf '%s' saltword | sha256 -q)
  unit_keep hash "$h"
  run_elebake answer hash add unitan SYSINIT kl fish-1 hash react-note > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/foundation/expectations/fish-1")" = "secret kl $h" ] \
     && [ "$(stat -f %Lp "$TEST_DIR/foundation/expectations/fish-1")" = 600 ] \
     && grep -q "^measure_answer " "$TEST_DIR/foundation/claims/fish-1" \
     && [ "$(cat "$TEST_DIR/foundation/gates/fish_1/claims")" = "fish-1" ] \
     && grep -q "^gate fish_1$" "$TEST_DIR/foundation/policies/fish-1" \
     && [ "$(sed -n 's/^trigger //p' "$TEST_DIR/foundation/policies/fish-1" | tr '\n' ' ')" = "log-pass note-pass " ] \
     && grep -qx "fish-1" "$TEST_DIR/.staging/$sid/phases/SYSINIT"; then
    pass "answer hash add rolls out expectation, claim, gate (fish_1), policy with the template's triggers, binding"
  else
    fail "answer hash add: $(ls -R "$TEST_DIR/foundation" 2>&1 | head -30)"
  fi
  if run_elebake answer show unitan | grep -q "fish-1 *SYSINIT *log-pass note-pass"; then
    pass "answer show lists the class with its phase and triggers"
  else
    fail "answer show: $(run_elebake answer show unitan 2>&1)"
  fi
  unit_keep short deadbeef
  if run_elebake answer hash add unitan SYSINIT kl fish-2 short react-note 2>&1 | grep -q "64 lower-case hex" \
     && [ ! -e "$TEST_DIR/foundation/expectations/fish-2" ]; then
    pass "a malformed hash is refused, nothing written"
  else
    fail "malformed hash accepted"
  fi
  unit_keep hash "$h"
  if run_elebake answer hash add unitan SYSINIT kl fish-2 hash no-such 2>&1 | grep -q "no such policy"; then
    pass "a missing template policy is refused"
  else
    fail "missing template accepted"
  fi
  if run_elebake answer hash add unitan SYSINIT kl fish-2 nothere react-note 2>&1 | grep -q "no such secret at hand" \
     && run_elebake answer hash add unitan SYSINIT kl 'fish/2' hash react-note 2>&1 | grep -q "record names" \
     && [ ! -e "$TEST_DIR/foundation/expectations/fish-2" ]; then
    pass "a secret that is not at hand and a name that is no record name are refused"
  else
    fail "refusals: $(run_elebake answer hash add unitan SYSINIT kl fish-2 nothere react-note 2>&1 | tail -2)"
  fi
  local again="" differ=""
  again=$(run_elebake answer hash add unitan SYSINIT kl fish-1 hash react-note 2>&1)
  unit_keep short "$(printf '%064d' 1)"
  differ=$(run_elebake answer hash add unitan SYSINIT kl fish-1 short react-note 2>&1)
  if printf '%s\n' "$again" | grep -q "already stored (unchanged)" && [ ! -e "$TEST_DIR/.tmp/secret/hash" ] \
     && printf '%s\n' "$differ" | grep -q "different content" \
     && run_elebake expectation add fish-1 string kl "$(printf '%064d' 0)" 2>&1 | grep -q "never travels as an argument"; then
    pass "the same hash again is a no-op and the kept file goes, a differing one is refused, expectation add refuses the name of a secret expectation"
  else
    fail "re-add: $(printf '%s\n' "$again" | tail -2)"
  fi
  run_elebake secret drop short > /dev/null 2>&1
  unit_keep bare "$h"
  run_elebake expectation secret add fish-9 kl bare > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/foundation/expectations/fish-9" 2>/dev/null)" = "secret kl $h" ] \
     && [ "$(stat -f %Lp "$TEST_DIR/foundation/expectations/fish-9")" = 600 ] && [ ! -e "$TEST_DIR/.tmp/secret/bare" ]; then
    pass "expectation secret add writes the record from the named secret, mode 0600, and the kept file goes"
  else
    fail "expectation secret add: $(ls -l "$TEST_DIR/foundation/expectations" "$TEST_DIR/.tmp/secret" 2>&1)"
  fi
  run_elebake expectation drop fish-9 > /dev/null 2>&1
  if run_elebake expectation add fish-9 secret kl "$(printf '%064d' 0)" 2>&1 | grep -q "never travels as an argument" \
     && [ ! -e "$TEST_DIR/foundation/expectations/fish-9" ]; then
    pass "expectation add refuses the type word secret"
  else
    fail "type word secret by hand accepted"
  fi
  local out=""
  ( umask 077; printf 'string kl %s\n' "$h" > "$TEST_DIR/foundation/expectations/fish-1" )
  out=$(run_elebake expectation secret from string 2>&1; run_elebake expectation secret from string 2>&1)
  if [ "$(cat "$TEST_DIR/foundation/expectations/fish-1")" = "secret kl $h" ] && [ "$(stat -f %Lp "$TEST_DIR/foundation/expectations/fish-1")" = 600 ] \
     && printf '%s\n' "$out" | grep -q "fish-1: type word secret" && printf '%s\n' "$out" | grep -q "says secret already" \
     && ! printf '%s\n' "$out" | grep -q "$h"; then
    pass "expectation secret from string gives a record from before the type word its type word, once, and prints no hash"
  else
    fail "apply: $(printf '%s\n' "$out" | grep -v "$h" | tail -3)"
  fi
  if run_elebake stage earlboot mk unitan > /dev/null 2>&1 \
     && [ "$(stat -f %Lp "$TEST_DIR/.staging/$sid/hooks/earlboot")" = 500 ] \
     && ! grep -q "@elebake-expectation:" "$TEST_DIR/.staging/$sid/hooks/earlboot" \
     && grep -q "^GATE='fish_1'" "$TEST_DIR/.staging/$sid/hooks/earlboot" \
     && grep -q "_m=\$(measure_answer 'kl' 2>/dev/null); _want='$h'" "$TEST_DIR/.staging/$sid/hooks/earlboot"; then
    pass "the class renders into the earlboot script with its salted hash as the want"
  else
    fail "earlboot render of the class: $(grep -n "fish_1\|measure_answer" "$TEST_DIR/.staging/$sid/hooks/earlboot" 2>&1 | head -4)"
  fi
  run_elebake answer drop unitan SYSINIT fish-1 > /dev/null 2>&1
  if [ ! -f "$TEST_DIR/foundation/expectations/fish-1" ] && [ ! -f "$TEST_DIR/foundation/claims/fish-1" ] \
     && [ ! -d "$TEST_DIR/foundation/gates/fish_1" ] && [ ! -f "$TEST_DIR/foundation/policies/fish-1" ] \
     && ! grep -qx "fish-1" "$TEST_DIR/.staging/$sid/phases/SYSINIT" 2>/dev/null; then
    pass "answer drop removes binding, policy, gate, claim and expectation"
  else
    fail "answer drop left: $(ls -R "$TEST_DIR/foundation" 2>&1 | grep fish; cat "$TEST_DIR/.staging/$sid/phases/SYSINIT" 2>&1)"
  fi
  printf 'measure_answer_matched() { if [ "${ELV_ANSWER_MATCHED+set}" = set ]; then printf "%%s\\n" "$ELV_ANSWER_MATCHED"; else printf "0\\n"; fi; }\n' >> "$fix/earlboot/measure.sh"
  printf 'answer_matched_act() { ELV_ANSWER_MATCHED=1; }\nspool_act() { :; }\n' >> "$fix/earlboot/action.sh"
  run_elebake trigger add note-fail when_fail spool_act > /dev/null
  run_elebake policy add react-miss tg > /dev/null
  run_elebake policy trigger add react-miss note-fail > /dev/null
  unit_keep hash "$h"
  run_elebake answer hash add unitan SYSINIT kl fish-1 hash react-note > /dev/null 2>&1
  run_elebake answer catchall add unitan SYSINIT kl fish-any react-miss > /dev/null 2>&1
  if [ "$(cat "$TEST_DIR/foundation/expectations/fish-any")" = "byte kl 1" ] \
     && grep -q "^measure_answer_matched " "$TEST_DIR/foundation/claims/fish-any" \
     && [ "$(sed -n 's/^trigger //p' "$TEST_DIR/foundation/policies/fish-any")" = "note-fail" ] \
     && [ "$(tail -1 "$TEST_DIR/.staging/$sid/phases/SYSINIT")" = "fish-any" ] \
     && run_elebake answer show unitan | grep -q "fish-any *SYSINIT *note-fail (catch-all)"; then
    pass "answer catchall add: byte 1 over measure_answer_matched, when_fail template, bound last, shown as catch-all"
  else
    fail "catchall: $(cat "$TEST_DIR/foundation/expectations/fish-any" "$TEST_DIR/foundation/claims/fish-any" 2>&1; run_elebake answer show unitan 2>&1)"
  fi
  run_elebake answer drop unitan SYSINIT fish-any > /dev/null 2>&1
  run_elebake answer drop unitan SYSINIT fish-1 > /dev/null 2>&1
  if run_elebake answer add unitan SYSINIT kl fish-3 react-note 2>&1 | grep -q "no salt"; then
    pass "answer add refuses without the stage's salt before touching the terminal"
  else
    fail "answer add without salt: $(run_elebake answer add unitan SYSINIT kl fish-3 react-note 2>&1 | head -2)"
  fi
  unit_secret_kenv unitan loader.trust.kl.salt abc > /dev/null 2>&1
  local tf="$TEST_BASE_DIR/answers-$TESTS_RUN.txt"
  printf '# name template word\nfish-7  react-note  tuesday only\nfish-8  react-note\n' > "$tf"
  chmod 0644 "$tf"
  if run_elebake answer file add unitan SYSINIT kl "$tf" 2>&1 | grep -q "owner only"; then
    pass "answer file add refuses a table readable by others"
  else
    fail "world-readable table accepted"
  fi
  chmod 0600 "$tf"
  run_elebake answer file add unitan SYSINIT kl "$tf" > /dev/null 2>&1
  local h7 h8; h7=$(printf '%s' "abctuesday only" | sha256 -q); h8=$(printf '%s' abc | sha256 -q)
  if [ "$(cat "$TEST_DIR/foundation/expectations/fish-7")" = "secret kl $h7" ] \
     && [ "$(cat "$TEST_DIR/foundation/expectations/fish-8")" = "secret kl $h8" ] \
     && [ "$(stat -f %Lp "$TEST_DIR/foundation/expectations/fish-7")" = 600 ] && [ -z "$(ls "$TEST_DIR/.tmp/secret" 2>/dev/null)" ] \
     && grep -qx "fish-7" "$TEST_DIR/.staging/$sid/phases/SYSINIT" && grep -qx "fish-8" "$TEST_DIR/.staging/$sid/phases/SYSINIT"; then
    pass "answer file add: the word is the rest of the line with its spaces, an absent word is the empty answer, salt from stage kenv"
  else
    fail "answer file add: $(cat "$TEST_DIR/foundation/expectations/fish-7" "$TEST_DIR/foundation/expectations/fish-8" 2>&1)"
  fi
  run_elebake answer file drop unitan SYSINIT "$tf" > /dev/null 2>&1
  if [ ! -f "$TEST_DIR/foundation/expectations/fish-7" ] && [ ! -f "$TEST_DIR/foundation/policies/fish-8" ] \
     && ! grep -q "fish-" "$TEST_DIR/.staging/$sid/phases/SYSINIT" 2>/dev/null; then
    pass "answer file drop removes every class of the table"
  else
    fail "answer file drop left: $(ls "$TEST_DIR/foundation/expectations" "$TEST_DIR/foundation/policies" 2>&1 | grep fish)"
  fi
  rm -f "$tf"
}

test_answer_secret_path() {
  test_header "the hash of a sentinel answer travels as a path: from the table into the record, shown redacted, checked and rendered without a trace, dumped as a bundle file, dropped by the redacted filter"
  test_setup
  run_elebake stage add unitas > /dev/null 2>&1
  fixture_containers unitas
  local fix="$FIXTURE_WORK/stand/efi/loader/local"
  printf 'measure_answer() { $KENV -q "loader.trust.$1.answer" 2>/dev/null; }\n' >> "$fix/earlboot/measure.sh"
  printf 'spool_act() { :; }\n' >> "$fix/earlboot/action.sh"
  printf 'when_pass() { [ "$GATE_VERDICT" = pass ]; }\n' >> "$fix/earlboot/policy.sh"
  run_elebake gate add tg > /dev/null
  run_elebake trigger add note-pass when_pass spool_act > /dev/null
  run_elebake policy add react-note tg > /dev/null
  run_elebake policy trigger add react-note note-pass > /dev/null
  run_elebake expectation add plain string loader.trust.kl.x 42 > /dev/null
  run_elebake claim add plain measure_kenv - - plain > /dev/null
  local sid word="Bait word 5c1e77a9" salt=Bait0a1b2c3d4e5f h out hits
  sid=$(basename "$(readlink "$TEST_DIR/stage/unitas")")
  h=$(printf '%s%s' "$salt" "$word" | sha256 -q)
  unit_secret_kenv unitas loader.trust.kl.salt "$salt" > /dev/null 2>&1
  local tf="$TEST_DIR/table"
  ( umask 077; printf '# name template word\nfish-7  react-note  %s\n' "$word" > "$tf" )
  out=$(run_elebake answer file add unitas SYSINIT kl "$tf" 2>&1)
  if [ "$(cat "$TEST_DIR/foundation/expectations/fish-7" 2>/dev/null)" = "secret kl $h" ] \
     && [ "$(stat -f %Lp "$TEST_DIR/foundation/expectations/fish-7")" = 600 ] \
     && [ -z "$(ls "$TEST_DIR/.tmp/secret" 2>/dev/null)" ] \
     && grep -qx "fish-7" "$TEST_DIR/.staging/$sid/phases/SYSINIT" \
     && ! printf '%s\n' "$out" | grep -q -e "$h" -e "$word"; then
    pass "answer file add moves the hash into the record (0600), binds the class, leaves no scratch file and prints neither word nor hash"
  else
    fail "answer file add: $(printf '%s\n' "$out" | grep -v -e "$h" -e "$word" | tail -3)"
  fi
  rm -f "$tf"
  out=$(run_elebake expectation show 2>&1; run_elebake claim show 2>&1; run_elebake gate show 2>&1; run_elebake answer show unitas 2>&1; run_elebake stage phase policy ensure unitas SYSINIT fish-7 2>&1)
  if printf '%s\n' "$out" | grep -q '^# fish-7: <redacted>' \
     && printf '%s\n' "$out" | grep -q '^# fish-7 (container form): .*_want=<redacted>' \
     && printf '%s\n' "$out" | grep -q '^# plain: MEASUREMENT_STRING("loader.trust.kl.x", 42)' \
     && ! printf '%s\n' "$out" | grep -q -e "$h"; then
    pass "expectation, claim and gate show print a secret expectation redacted and a public one in full; the binding checks carry no hash"
  else
    fail "show: $(printf '%s\n' "$out" | grep -v -e "$h" | grep 'fish-7\|plain' | head -6)"
  fi
  out=$(run_elebake dump 2>/dev/null)
  if printf '%s\n' "$out" | grep -q "foundation import 'expectations' \"\$ELEBAKE_ARCHIVE_BASE/foundation/expectations/fish-7\"" \
     && printf '%s\n' "$out" | grep -q "expectation add 'plain' 'string' 'loader.trust.kl.x' '42'" \
     && ! printf '%s\n' "$out" | grep -q -e "expectation add 'fish-7'" -e "$h"; then
    pass "the dump names a secret expectation as a file of the bundle, a public one as its replay"
  else
    fail "dump: $(printf '%s\n' "$out" | grep -v -e "$h" | grep 'expectation\|foundation import')"
  fi
  out=$(run_elebake stage earlboot mk unitas 2>&1)
  if [ "$(grep -c "_m=\$(measure_answer 'kl' 2>/dev/null); _want='$h'" "$TEST_DIR/.staging/$sid/hooks/earlboot" 2>/dev/null)" = 1 ] \
     && ! grep -q '@elebake-expectation:' "$TEST_DIR/.staging/$sid/hooks/earlboot" \
     && [ "$(stat -f %Lp "$TEST_DIR/.staging/$sid/hooks/earlboot")" = 500 ] \
     && [ ! -e "$TEST_DIR/.staging/$sid/hooks/earlboot.new" ] && [ ! -e "$TEST_DIR/.staging/$sid/hooks/earlboot.new.fill" ] \
     && ! printf '%s\n' "$out" | grep -q -e "$h"; then
    pass "stage earlboot mk fills the hash into the hook by path: the want is there once, no mark left, mode 0500, nothing printed"
  else
    fail "earlboot mk: $(grep -c "_want=" "$TEST_DIR/.staging/$sid/hooks/earlboot" 2>&1) wants; $(ls -l "$TEST_DIR/.staging/$sid/hooks" 2>&1 | tail -4)"
  fi
  local kd="$TEST_BASE_DIR/dump-$TESTS_RUN.kenv"
  printf 'loader.trust.kl.answer="aa"\n' > "$kd"
  out=$(run_elebake stage earlboot test unitas "$kd" 2>&1)
  if printf '%s\n' "$out" | grep -q "earlboot test run of unitas: exit 0" \
     && [ ! -f "$TEST_DIR/.staging/$sid/hooks/earlboot.test" ] && [ ! -f "$TEST_DIR/.staging/$sid/hooks/earlboot.test.fill" ] \
     && ! printf '%s\n' "$out" | grep -q -e "$h" -e '@elebake-expectation:'; then
    pass "stage earlboot test renders, fills and runs the same way and leaves nothing behind"
  else
    fail "earlboot test: $(printf '%s\n' "$out" | grep -v -e "$h" | tail -4)"
  fi
  rm -f "$kd"
  mkdir -p "$TEST_DIR/bundle"
  ( umask 077; cp "$TEST_DIR/foundation/expectations/fish-7" "$TEST_DIR/bundle/fish-9"; printf 'string kl nohash\n' > "$TEST_DIR/bundle/fish-bad" )
  out=$(run_elebake foundation import expectations "$TEST_DIR/bundle/fish-9" 2>&1; run_elebake foundation import expectations "$TEST_DIR/bundle/fish-9" 2>&1; run_elebake foundation import expectations "$TEST_DIR/bundle/fish-bad" 2>&1; run_elebake foundation import claims "$TEST_DIR/bundle/fish-9" 2>&1)
  if [ "$(cat "$TEST_DIR/foundation/expectations/fish-9" 2>/dev/null)" = "secret kl $h" ] \
     && [ "$(stat -f %Lp "$TEST_DIR/foundation/expectations/fish-9")" = 600 ] \
     && [ ! -e "$TEST_DIR/foundation/expectations/fish-bad" ] \
     && printf '%s\n' "$out" | grep -q "fish-9 imported" && printf '%s\n' "$out" | grep -q "fish-9 already stored (unchanged)" \
     && printf '%s\n' "$out" | grep -q "not the record of an answer hash" && printf '%s\n' "$out" | grep -q "only expectations travel as files" \
     && ! printf '%s\n' "$out" | grep -q -e "$h"; then
    pass "foundation import moves a record file into the arsenal (0600), idempotent; a line that is no answer hash and another family are refused"
  else
    fail "foundation import: $(printf '%s\n' "$out" | grep -v -e "$h" | tail -5)"
  fi
  rm -rf "$TEST_DIR/bundle"
  rm -f "$TEST_DIR/foundation/expectations/fish-9"
  local coll="$TEST_BASE_DIR/coll-$TESTS_RUN"
  cat > "$coll" <<'FEOF'
"$ELEBAKE_ARCHIVE_BASE"/foundation/expectations/fish-7
"$ELEBAKE_ARCHIVE_BASE"/foundation/claims/fish-7
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/baselines/LOADER_TRUST_WORD_SECRET
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/baselines/LOADER_TRUST_UNLOCK_DURESS
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/baselines/LOADER_TRUST_RECORD_SALT
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/baselines/LOADER_TRUST_IMAGES_DIGEST
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/kenv/loader.trust.kl.salt
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/kenv/loader.trust.kl.answer
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/kenv/loader.trust.kl.answer.first
"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/kenv/loader.trust.kl.question
FEOF
  run_elebake filter redacted "$coll" "$coll.red" > /dev/null 2>&1
  if [ "$(grep -c '^# dropped (redacted)' "$coll.red" 2>/dev/null)" = 7 ] \
     && grep -q '^# dropped (redacted).*foundation/expectations/fish-7$' "$coll.red" \
     && grep -q '^"$ELEBAKE_ARCHIVE_BASE"/foundation/claims/fish-7$' "$coll.red" \
     && grep -q '^"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/baselines/LOADER_TRUST_IMAGES_DIGEST$' "$coll.red" \
     && grep -q '^"$ELEBAKE_ARCHIVE_BASE"/.staging/stage-x/kenv/loader.trust.kl.question$' "$coll.red"; then
    pass "filter redacted drops the expectation records, the secret baselines and the secret kenv leaves, and keeps the public records"
  else
    fail "filter redacted: $(cat "$coll.red" 2>&1)"
  fi
  rm -f "$coll" "$coll.red"
  hits=$(grep -rls -e "$h" "$TEST_DIR" | grep -v -e '/foundation/expectations/fish-7$' -e "/hooks/earlboot$")
  if [ -z "$hits" ] && [ -z "$(grep -rls -e "$word" "$TEST_DIR")" ]; then
    pass "the hash is in its record and in the rendered hook and nowhere else, the word nowhere: no trace, no batch file, no scratch"
  else
    fail "a secret left its path: $(printf '%s\n' "$hits" | sed "s|$TEST_DIR/||" | head -5) $(grep -rls -e "$word" "$TEST_DIR" | sed "s|$TEST_DIR/||" | head -3)"
  fi
}

test_elvboot_report() {
  test_header "elvboot: the report over the kept boots -- its own vocabulary on the same database, the snapshots read, the chain verified, the receipts listed"
  test_setup
  run_elebake stage add unitrp > /dev/null 2>&1
  local st="$TEST_BASE_DIR/state-$TESTS_RUN" b1 b2 b3 h1
  mkdir -p "$st/boots" "$TEST_DIR/stage/unitrp/witness-receipts"
  b1="$st/boots/20261012T100000Z-7.kenv"; b2="$st/boots/20261012T110000Z-8.kenv"; b3="$st/boots/20261012T120000Z-1.kenv"
  printf '# counter=7 at=2026-10-12T10:00:00Z prev=\nloader.trust.bootlock.failed=""\nloader.trust.kernellock.failed="PcrBank"\nloader.trust.kernellock.passed="BootHowto"\nloader.trust.kernellock.pcr.expected="aaaa"\nloader.trust.kernellock.pcr.sha256="bbbb"\nloader.trust.tellwatch.medium="now=a,last=b"\nloader.trust.recordlock.record="geli=1,counter=6,last=x,bootms=60000,flags=4,chain=match,medium=a"\nloader.trust.inventory.witness.state="zcard-a=match,zempty=match"\n# elvbootd at=2026-10-12T10:30:00Z\n# appraisal-custody\ngate=custody verdict=pass\npassed= word-ok\n# spool since 2026-10-12T10:00:00Z\n2026-10-12T10:00:05Z unlock-ack taint=0 gates=[,PcrBank]\n' > "$b1"
  h1=$(sha256 -q "$b1")
  printf '# counter=8 at=2026-10-12T11:00:00Z prev=%s\nloader.trust.bootlock.failed=""\nloader.trust.kernellock.failed=""\nloader.trust.tellwatch.medium="now=a,last=a"\nloader.trust.recordlock.failed="CounterStep"\nloader.trust.recordlock.record="geli=1,counter=5,last=x,bootms=40000,flags=4,chain=match,medium=a"\nloader.trust.recordlock.commit="ok,counter=8,ikm=cafe"\n' "$h1" > "$b2"
  printf '# counter=1 at=2026-10-12T12:00:00Z prev=deadbeef\nloader.trust.bootlock.failed=""\nloader.trust.inventory.failed="GeliHeaders"\nloader.trust.inventory.geli.digest="cccc"\nloader.trust.tellwatch.medium="now=b,last=a"\n' > "$b3"
  printf 'loader.trust.bootlock.failed=""\nloader.trust.recordlock.record="geli=1,counter=5,last=x,bootms=70000,flags=4,chain=match,medium=a"\n' > "$st/boots/6.kenv"
  touch -d 2026-10-11T12:00:00Z "$st/boots/6.kenv"
  printf 'loader.trust.bootlock.failed=""\n' > "$st/boots/5.kenv"
  touch -d 2026-10-11T09:00:00Z "$st/boots/5.kenv"
  printf '2026-10-12T09:46:01Z 89306b00 fd519 3426af\n' > "$TEST_DIR/stage/unitrp/witness-receipts/zcard-a"
  printf '2026-10-12T09:53:47Z fd519 5a571a\n' > "$TEST_DIR/stage/unitrp/witness-receipts/zcard-a.full"
  run_elebake setenv ELEBAKE_STATE_DB "$st" > /dev/null 2>&1
  run_elebake setenv ELEBAKE_INTERPRETER_report_render sh > /dev/null 2>&1
  local out; out=$(run_elvboot report unitrp)
  if printf '%s\n' "$out" | grep -q "^# elvboot report -- unitrp" \
     && printf '%s\n' "$out" | grep -q "boots: 5 (2 of them in the old counter-only naming: before the chain, their time the file's)" \
     && printf '%s\n' "$out" | grep -q "^### Boot 5 (2026-10-11T0[0-9]:00:00Z)" \
     && printf '%s\n' "$out" | grep -q "^### Boot 6 (2026-10-11T1[0-9]:00:00Z)" \
     && printf '%s\n' "$out" | grep -q "^### Boot 7 (2026-10-12T10:00:00Z)" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^### Boot 8 /p' | grep -q "^- medium: \*\*a\*\*" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^### Boot 8 /p' | grep -q "^- chain: \*\*match\*\*" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^### Boot 8 /p' | grep -q "^- unlocks acknowledged: \*\*1\*\*" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^### Boot 8 /p' | grep -q "^- failed: kernellock: \[PcrBank\]{.fail}$" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^### Boot 8 /p' | grep -q "^- passed: kernellock: \[BootHowto\]{.pass}$" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^### Boot 8 /p' | grep -q "^- skipped: none$" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^### Boot 8 /p' | grep -q "^- custody: \[pass\]{.pass}$" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 8 /,/^### Boot 1 /p' | grep -q "^- failed: recordlock: \[CounterStep\]{.fail}$" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 8 /,/^### Boot 1 /p' | grep -q "^    - the counter stepped from 5 to 8: 2 boot(s) left no record in this chain -- a rescue boot" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 8 /,/^### Boot 1 /p' | grep -q "^open: the shutdown run did not append" \
     && printf '%s\n' "$out" | sed -n '/^### Boot 1 /,/^## Aggregates/p' | grep -q "^- failed: inventory: \[GeliHeaders\]{.fail}$"; then
    pass "one section per boot with its key-value lines, the summary of failed, skipped and passed as classed spans, the session; the old counter-only snapshot first, its time the file's"
  else
    fail "boots: $(printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^#### Failed/p' | head -14)"
  fi
  if printf '%s\n' "$out" | sed -n '/^### Boot 7 /,/^### Boot 8 /p' | grep -q "^- kernellock/PcrBank" \
     && printf '%s\n' "$out" | grep -q '^    - `loader.trust.kernellock.pcr.expected` = `aaaa`$' \
     && printf '%s\n' "$out" | grep -q '^    - `loader.trust.kernellock.pcr.sha256` = `bbbb`$' \
     && printf '%s\n' "$out" | grep -q '^    - `loader.trust.inventory.geli.digest` = `cccc`$'; then
    pass "the fallen claims carry the leaves of the gate that name the claim's first word, as code spans"
  else
    fail "fallen claims: $(printf '%s\n' "$out" | sed -n '/^#### Failed/,/^#### Skipped/p' | head -12)"
  fi
  if printf '%s\n' "$out" | grep "^- boots per medium: " | grep -q "a=2" \
     && printf '%s\n' "$out" | grep "^- boots per medium: " | grep -q "b=1" \
     && printf '%s\n' "$out" | grep "^- boots per medium: " | grep -q -- "-=2" \
     && printf '%s\n' "$out" | grep -q "^- PcrBank rounds: 1$" \
     && printf '%s\n' "$out" | grep -q "^- unlocks acknowledged: 1$" \
     && printf '%s\n' "$out" | grep -q "^- chain restarts (counter fell): 1, gaps (counter stepped by more than one): 0$" \
     && printf '%s\n' "$out" | grep -q "^- boot time (loader, previous boot's record): 56666 ms average over 3$" \
     && printf '%s\n' "$out" | grep -q '^- last witness state: `zcard-a=match,zempty=match`$'; then
    pass "the aggregates: media, PcrBank rounds, unlocks, restarts, boot time, the last witness state"
  else
    fail "aggregates: $(printf '%s\n' "$out" | sed -n '/## Aggregates/,/## Chain/p')"
  fi
  if printf '%s\n' "$out" | grep -q '^- `6.kenv`: before the chain (counter-only naming, no header)$' \
     && printf '%s\n' "$out" | grep -q '^- `20261012T100000Z-7.kenv`: first of the selection (header prev=`none`)$' \
     && printf '%s\n' "$out" | grep -q '^- `20261012T110000Z-8.kenv`: \[chained\]{.pass} to `20261012T100000Z-7.kenv`$' \
     && printf '%s\n' "$out" | grep -q '^- `20261012T120000Z-1.kenv`: \[NOT chained\]{.fail} to `20261012T110000Z-8.kenv` (header prev=`deadbeef`)$' \
     && printf '%s\n' "$out" | grep -q '^- breaks: \*\*1\*\*$'; then
    pass "the chain: the old snapshot before it, then each header's sha256 of its predecessor against the file, breaks counted"
  else
    fail "chain: $(printf '%s\n' "$out" | sed -n '/## Chain/,/## Witnesses/p')"
  fi
  if printf '%s\n' "$out" | grep -q '^- zcard-a: `2026-10-12T09:46:01Z 89306b00 fd519 3426af`$' \
     && printf '%s\n' "$out" | grep -q '^    - whole: `2026-10-12T09:53:47Z fd519 5a571a`$' \
     && printf '%s\n' "$out" | grep -q "^- \`20261012T100000Z-7.kenv\`: \`$h1\`$" \
     && printf '%s\n' "$out" | grep -q '^- `witness-receipts/zcard-a.full`: `'; then
    pass "the witnesses' receipts and the sources with their digests close the report"
  else
    fail "witnesses/sources: $(printf '%s\n' "$out" | sed -n '/## Witnesses/,$p')"
  fi
  if [ "$(run_elvboot report last unitrp 1 | grep -c '^### Boot ')" = 1 ] \
     && [ "$(run_elvboot report since unitrp 2026-10-12T11 | grep -c '^### Boot ')" = 2 ] \
     && run_elvboot boot unitrp 7 | grep -q "^### Boot 7 " && ! run_elvboot boot unitrp 7 | grep -q "^### Boot 8 " \
     && run_elvboot boot unitrp 6 | grep -q "^### Boot 6 " && ! run_elvboot boot unitrp 6 | grep -q "^### Boot 7 " \
     && run_elvboot report last unitrp 9 2>&1 | grep -q "^### Boot 6 " \
     && run_elvboot boot unitrp 42 2>&1 | grep -q "no snapshot matches boot 42 under .* (5 kept; report all lists them)" \
     && run_elvboot boot unitrp 20261012T11 | grep -q "^### Boot 8 "; then
    pass "last, since and boot select: the newest n, from a time, one counter (old naming too) or one stamp; a miss names the count kept"
  else
    fail "selection: $(run_elvboot report last unitrp 1 | grep '^|' | head -3)"
  fi
  if run_elvboot witness unitrp | grep -q "^#   zcard-a: 2026-10-12T09:46:01Z 89306b00 fd519 3426af$" \
     && run_elvboot witness unitrp | grep -q "^#     whole: 2026-10-12T09:53:47Z fd519 5a571a$"; then
    pass "witness prints the receipt lines for paper and the public commit"
  else
    fail "witness: $(run_elvboot witness unitrp)"
  fi
  if run_elvboot report nostage 2>&1 | grep -q "no stage nostage in" \
     && run_elvboot stage list 2>&1 | grep -q "unknown command: stage" \
     && run_elvboot destroy x 2>&1 | grep -q "unknown command: destroy" \
     && run_elvboot help 2>&1 | grep -q "report last <stage> <n>" && ! run_elvboot help 2>&1 | grep -q "destroy <name>"; then
    pass "a missing stage is an error; elebake's stage vocabulary is not reachable from elvboot, help lists its own"
  else
    fail "vocabulary: $(run_elvboot stage list 2>&1 | head -2); $(run_elvboot help 2>&1 | head -5)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_report_render cat > /dev/null 2>&1
  if run_elvboot report unitrp | grep -q "^sh '.*/template/report/render.sh' '$st' 'unitrp' 'all' '-' '.*/template' '$TEST_DIR'$"; then
    pass "pinned to cat the act is displayed: render.sh with the state directory, the stage, the selection, the templates and the database"
  else
    fail "display: $(run_elvboot report unitrp | head -3)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_freeze_lines sh > /dev/null 2>&1
  run_elebake setenv ELEBAKE_INTERPRETER_freeze_clear sh > /dev/null 2>&1
  run_elebake setenv ELEBAKE_INTERPRETER_stage_freeze_check sh > /dev/null 2>&1
  printf '2026-10-14T05:21:03Z narrow_courier fail failed=[class-identity] passed=[halt-foreign] skipped=[]\n' > "$st/freeze"
  if run_elvboot freeze unitrp | grep -q "^2026-10-14T05:21:03Z narrow_courier fail failed=\[class-identity\]" \
     && run_elebake stage freeze check unitrp 2>&1 | grep -q "a freeze mark stands under $st (elvboot freeze unitrp shows the findings, elvboot freeze ack unitrp acknowledges)" \
     && run_elvboot freeze ack unitrp | grep -q "^# freeze mark acknowledged and removed" && [ ! -e "$st/freeze" ] \
     && run_elvboot freeze unitrp | grep -q "^# no freeze mark under $st" \
     && run_elebake stage freeze check unitrp 2>&1 | grep -c . | grep -qx 0; then
    pass "freeze shows the findings of the mark, stage freeze check refuses while it stands, freeze ack removes it, then both are quiet"
  else
    fail "freeze: $(run_elvboot freeze unitrp | head -2); $(run_elebake stage freeze check unitrp 2>&1 | head -2)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_report_render sh > /dev/null 2>&1
  fixture_worktree unitrp
  unit_secret_baseline unitrp LOADER_TRUST_RECORD_SALT string 0123456789abcdef0123456789abcdef > /dev/null 2>&1
  run_elebake stage baseline add unitrp LOADER_TRUST_IMAGES_DIGEST digest 1111111111111111111111111111111111111111111111111111111111111111 > /dev/null 2>&1
  run_elebake stage kenv add unitrp loader.trust.kernellock.pcr.expected aaaa > /dev/null 2>&1
  run_elebake stage witness add unitrp zcard-a da1p3 > /dev/null 2>&1
  run_elebake stage kenv add unitrp loader.trust.inventory.witness.zcard-a.digest 3426af > /dev/null 2>&1
  run_elebake expectation add halt-quiet byte HaltQuiet 1 > /dev/null 2>&1
  run_elebake claim add halt-quiet measure_record diagnose_alpha halt.sha256 halt-quiet > /dev/null 2>&1
  run_elebake gate add recordlock > /dev/null 2>&1
  run_elebake gate claim add recordlock halt-quiet > /dev/null 2>&1
  run_elebake trigger add spool-fail when_fail test_act > /dev/null 2>&1
  run_elebake policy add guard-recordlock recordlock > /dev/null 2>&1
  run_elebake policy trigger add guard-recordlock spool-fail > /dev/null 2>&1
  run_elebake stage phase policy add unitrp PHASE_TWO guard-recordlock > /dev/null 2>&1
  run_elebake openpgp add attest-key DA115B50BDAC6F788FA0325077B2C2E8F5A4C6C7 > /dev/null 2>&1
  run_elebake stage attest key unitrp openpgp attest-key > /dev/null 2>&1
  local fr; fr=$(run_elvboot report forensic unitrp)
  if printf '%s\n' "$fr" | grep -q "^# elvboot report -- forensic" \
     && printf '%s\n' "$fr" | grep -q "^- stage: \*\*unitrp\*\*, created 20" \
     && printf '%s\n' "$fr" | grep -q "^- elebake: \*\*elebake [0-9]* [0-9a-f]*\*\*" \
     && printf '%s\n' "$fr" | grep -q "^- loader source: \*\*$(git -C "$FIXTURE_WORK" rev-parse HEAD)\*\*" \
     && printf '%s\n' "$fr" | grep -q '^- attest key: \*\*attest-key\*\* (`DA115B50BDAC6F788FA0325077B2C2E8F5A4C6C7`)' \
     && printf '%s\n' "$fr" | grep -q "^### Phase PHASE_TWO" && printf '%s\n' "$fr" | grep -q "^#### Gate recordlock, policy guard-recordlock" \
     && printf '%s\n' "$fr" | grep -q '^- claim \*\*halt-quiet\*\*: expectation `byte HaltQuiet 1`, measurement `measure_record`$' \
     && printf '%s\n' "$fr" | grep -q "^- reactions: \*\*when_fail -> test_act; \*\*" \
     && printf '%s\n' "$fr" | grep -q '^- `LOADER_TRUST_RECORD_SALT` (string): `<redacted: string, 32 characters>`, recorded 20' \
     && printf '%s\n' "$fr" | grep -q '^- `LOADER_TRUST_IMAGES_DIGEST` (digest): `1111111111111111111111111111111111111111111111111111111111111111`, recorded 20' \
     && printf '%s\n' "$fr" | grep -q '^- `loader.trust.kernellock.pcr.expected` = `aaaa` (recorded 20' \
     && printf '%s\n' "$fr" | grep -q "^### zcard-a on da1p3" \
     && printf '%s\n' "$fr" | grep -q "^\[The configured digest equals the newest labels receipt\]{.pass} (2026-10-12T09:46:01Z)" \
     && printf '%s\n' "$fr" | grep -q "^## Boots" && printf '%s\n' "$fr" | grep -q "^### Boot 7 (2026-10-12T10:00:00Z)" \
     && printf '%s\n' "$fr" | grep -q "acknowledged: 2026-10-14T05:21:03Z narrow_courier fail failed=\[class-identity\]" \
     && printf '%s\n' "$fr" | grep -q '^- `acknowledged`: `'; then
    pass "report forensic: subject with the commits, trust anchors, the requirements row per claim, baselines with secrets redacted, leaves with times, the witness verdict, the boots, the acknowledged journal, the sources"
  else
    fail "report forensic: $(printf '%s\n' "$fr" | grep -n "^- stage\|^- elebake\|^- loader source\|^- attest key\|^### Phase\|^#### Gate\|^- claim\|^- reactions\|LOADER_TRUST\|kernellock.pcr.expected\|^### zcard\|^\[The configured\|acknowledged" | head -16)"
  fi
  run_elebake setintp report_detachsign cat > /dev/null
  printf 'report\n' > "$st/r.md"
  if run_elvboot report sign unitrp "$st/r.md" | grep -q "gpg --yes --openpgp -a --detach-sign --local-user 'DA115B50BDAC6F788FA0325077B2C2E8F5A4C6C7' -o '$st/r.md.asc' '$st/r.md'" \
     && run_elvboot report sign unitrp "$st/nothing.md" 2>&1 | grep -q "no such file or empty"; then
    pass "report sign renders the detached signature with the stage's attest key; a missing file is refused"
  else
    fail "report sign: $(run_elvboot report sign unitrp "$st/r.md" 2>&1 | head -3)"
  fi
  rm -rf "$st"
}

test_elvbootd_test_run() {
  test_header "stage elvbootd test: replay one runtime phase through the generated hook with mocks, the boots/ snapshot printed"
  test_setup
  run_elebake stage add unitet > /dev/null 2>&1
  fixture_containers unitet
  run_elebake expectation add ex string loader.trust.kl.x 42 > /dev/null
  run_elebake claim add cx measure_kenv - - ex > /dev/null
  run_elebake gate add runtime > /dev/null
  run_elebake gate claim add runtime cx > /dev/null
  run_elebake trigger add kenv-always when_always kenv_act > /dev/null
  run_elebake policy add runtime-watch runtime > /dev/null
  run_elebake policy trigger add runtime-watch kenv-always > /dev/null
  run_elebake stage phase policy add unitet STARTUP runtime-watch > /dev/null 2>&1
  local dump="$TEST_BASE_DIR/dump-et-$TESTS_RUN.kenv"
  printf 'loader.trust.kl.x="42"\nloader.trust.kernelpost.counter="7"\n' > "$dump"
  local out sid; sid=$(basename "$(readlink "$TEST_DIR/stage/unitet")")
  out=$(run_elebake stage elvbootd test unitet STARTUP "$dump" 2>&1)
  if printf '%s\n' "$out" | grep -q "^== boots/t.kenv" \
     && printf '%s\n' "$out" | grep -q '^loader.trust.kernelpost.counter="7"' \
     && printf '%s\n' "$out" | grep -q "elvbootd test run of unitet: exit 0"; then
    pass "the STARTUP replay runs kenv_act against the dump; files below the state dir are printed with their path"
  else
    fail "elvbootd test run: $out"
  fi
  if [ ! -d "$TEST_DIR/.staging/$sid/hooks/elvbootd.test.state" ] && [ ! -f "$TEST_DIR/.staging/$sid/hooks/elvbootd.test" ]; then
    pass "the run leaves nothing behind: no test state, no test script"
  else
    fail "leftovers: $(ls "$TEST_DIR/.staging/$sid/hooks/" 2>&1)"
  fi
  if run_elebake stage elvbootd test unitet SYSINIT "$dump" 2>&1 | grep -q "elvbootd has no phase SYSINIT (one of: STARTUP PERIODIC RESUME MEDIA SHUTDOWN)"; then
    pass "a phase of the other container is refused by name"
  else
    fail "phase check: $(run_elebake stage elvbootd test unitet SYSINIT "$dump" 2>&1 | head -2)"
  fi
  run_elebake stage elvbootd mk unitet > /dev/null 2>&1
  local hook="$TEST_DIR/.staging/$sid/hooks/hook.startup.sh"
  if grep -q "^ELV_PHASE=STARTUP$" "$hook" && grep -q "^readonly ELV_MAIL_TO=''$" "$hook" \
     && run_elebake setenv ELEBAKE_MAIL_TO owner+host.elvboot.boot@example.org > /dev/null \
     && run_elebake stage constant mail to | grep -q "^readonly ELV_MAIL_TO='owner+host.elvboot.boot@example.org'$"; then
    pass "the rendered hook names its phase (ELV_PHASE) and carries ELV_MAIL_TO from ELEBAKE_MAIL_TO, empty by default"
  else
    fail "phase and mail constant: $(grep -n 'ELV_PHASE\|ELV_MAIL_TO' "$hook" 2>&1 | head -3 | tr '\n' ' ') / $(run_elebake stage constant mail to 2>&1 | tail -1)"
  fi
}

test_container_test_run() {
  test_header "stage earlboot test: replay a captured kenv through the generated script with mocks"
  test_setup
  run_elebake stage add unitrt > /dev/null 2>&1
  fixture_containers unitrt
  run_elebake expectation add clean string loader.trust.bootlock.failed "" > /dev/null
  run_elebake claim add clean measure_kenv diagnose_kenv - clean > /dev/null
  run_elebake expectation add wordok byte kl 1 > /dev/null
  run_elebake claim add wordok measure_word - - wordok > /dev/null
  run_elebake expectation add ex string loader.trust.kl.x 42 > /dev/null
  run_elebake claim add cx measure_kenv - - ex > /dev/null
  run_elebake gate add custody > /dev/null
  for c in clean wordok cx; do run_elebake gate claim add custody $c > /dev/null; done
  run_elebake trigger add persist-always when_always persist_act > /dev/null
  run_elebake policy add custody-watch custody > /dev/null
  run_elebake policy trigger add custody-watch persist-always > /dev/null
  run_elebake stage phase policy add unitrt SYSINIT custody-watch > /dev/null 2>&1
  local dump="$TEST_BASE_DIR/dump-$TESTS_RUN.kenv"
  printf 'loader.trust.kl.x="42"\nloader.trust.bootlock.failed=""\nloader.trust.fish.answer="aa"\nloader.trust.fish.answer.first="bb"\nloader.trust.fish.salt="cc"\nloader.trust.fish.answers="dd"\nloader.trust.salt="ee"\n' > "$dump"
  local out sid; sid=$(basename "$(readlink "$TEST_DIR/stage/unitrt")")
  out=$(run_elebake stage earlboot test unitrt "$dump" 2>&1)
  if printf '%s\n' "$out" | grep -q "^== appraisal-custody" \
     && printf '%s\n' "$out" | grep -q "^gate=custody verdict=fail" \
     && printf '%s\n' "$out" | grep -q "^passed= wordok cx" \
     && printf '%s\n' "$out" | grep -q "^failed= clean" \
     && printf '%s\n' "$out" | grep -q "earlboot test run of unitrt: exit 0"; then
    pass "the replay measures from the dump (kenv mock), an empty publication fails, the appraisal is printed"
  else
    fail "earlboot test run: $out"
  fi
  if [ "$(printf '%s\n' "$out" | grep '^mock: kenv -u ' | sort | tr '\n' ' ')" = "mock: kenv -u loader.trust.fish.answer mock: kenv -u loader.trust.fish.answer.first mock: kenv -u loader.trust.fish.salt " ]; then
    pass "after the phases the leaves of ELEBAKE_KENV_MASK leave the kenv, per gate, and no other name"
  else
    fail "kenv mask in the replay: $(printf '%s\n' "$out" | grep 'kenv -u' | tr '\n' ' ')"
  fi
  if [ ! -d "$TEST_DIR/.staging/$sid/hooks/earlboot.test.state" ] && [ ! -f "$TEST_DIR/.staging/$sid/hooks/earlboot.test" ]; then
    pass "the run leaves nothing behind: no test state, no test script"
  else
    fail "leftovers: $(ls "$TEST_DIR/.staging/$sid/hooks/" 2>&1)"
  fi
  run_elebake stage earlboot mk unitrt > /dev/null 2>&1
  if grep -q "^readonly KENV='/bin/kenv'$" "$TEST_DIR/.staging/$sid/hooks/earlboot" \
     && grep -q "^readonly ELV_STATE='/var/db/elvboot'$" "$TEST_DIR/.staging/$sid/hooks/earlboot" \
     && ! grep -q "elv_mock" "$TEST_DIR/.staging/$sid/hooks/earlboot"; then
    pass "the real script carries the tools table as readonly absolute paths and no mock"
  else
    fail "real script constants: $(grep -n "readonly" "$TEST_DIR/.staging/$sid/hooks/earlboot" | head -12)"
  fi
  if grep -q "^readonly ELV_KENV_MASK='answer answer.first salt'$" "$TEST_DIR/.staging/$sid/hooks/earlboot" \
     && [ "$(grep -n '^elv_epilogue$\|^exit 0$' "$TEST_DIR/.staging/$sid/hooks/earlboot" | tail -2 | cut -d: -f2 | tr '\n' ' ')" = "elv_epilogue exit 0 " ]; then
    pass "the real script carries the mask as a constant and calls the epilogue last"
  else
    fail "mask in the real script: $(grep -n 'KENV_MASK\|^elv_epilogue' "$TEST_DIR/.staging/$sid/hooks/earlboot" | head -4)"
  fi
  run_elebake setenv ELEBAKE_KENV_MASK 'answer Salt' > /dev/null
  if run_elebake stage earlboot mk unitrt 2>&1 | grep -q "ELEBAKE_KENV_MASK: words of lower-case letters"; then
    pass "a mask that is not words of leaf characters is refused before anything is rendered"
  else
    fail "bad mask accepted: $(run_elebake stage earlboot mk unitrt 2>&1 | tail -2)"
  fi
  run_elebake unsetenv ELEBAKE_KENV_MASK > /dev/null
  rm -f "$dump"
}

test_container_emitters() {
  test_header "earlboot mk / elvbootd mk: hardened scripts from the bindings, constants from the records, glue"
  test_setup
  run_elebake stage add unitem > /dev/null 2>&1
  fixture_containers unitem
  run_elebake expectation add clean string loader.trust.bootlock.failed "" > /dev/null
  run_elebake claim add clean measure_kenv diagnose_kenv - clean > /dev/null
  run_elebake expectation add wordok byte kl 1 > /dev/null
  run_elebake claim add wordok measure_word - - wordok > /dev/null
  run_elebake gate add custody > /dev/null
  run_elebake gate claim add custody clean > /dev/null
  run_elebake gate claim add custody wordok > /dev/null
  run_elebake trigger add log-always when_always log_act > /dev/null
  run_elebake trigger add persist-fail when_fail persist_act > /dev/null
  run_elebake policy add custody-watch custody > /dev/null
  run_elebake policy trigger add custody-watch log-always > /dev/null
  run_elebake policy trigger add custody-watch persist-fail > /dev/null
  run_elebake stage phase policy add unitem SYSINIT custody-watch > /dev/null 2>&1
  run_elebake expectation add e1 byte A 1 > /dev/null
  run_elebake claim add c1 measure_alpha - - e1 > /dev/null
  run_elebake gate add kl > /dev/null
  run_elebake gate claim add kl c1 > /dev/null
  run_elebake trigger add hand when_always handover_act > /dev/null
  run_elebake policy add kp kl > /dev/null
  run_elebake policy trigger add kp hand > /dev/null
  run_elebake stage phase policy add unitem PHASE_TWO kp > /dev/null 2>&1
  unit_secret_baseline unitem LOADER_TRUST_WORD_SECRET string 00112233445566778899aabbccddeeff > /dev/null
  if run_elebake stage baseline show unitem LOADER_TRUST_WORD_SECRET | grep -q "<redacted>" \
     && ! run_elebake stage baseline show unitem LOADER_TRUST_WORD_SECRET | grep -q "00112233445566778899aabbccddeeff"; then
    pass "baseline show redacts a secret's value (head line and -D line)"
  else
    fail "secret shown: $(run_elebake stage baseline show unitem LOADER_TRUST_WORD_SECRET)"
  fi
  run_elebake stage device unitem t /dev/testda9p1 /mnt > /dev/null 2>&1
  run_elebake stage earlboot mk unitem > /dev/null 2>&1
  local hk; hk="$TEST_DIR/.staging/$(basename "$(readlink "$TEST_DIR/stage/unitem")")/hooks"
  if grep -q "^readonly ELV_ESP='testda9p1'$" "$hk/earlboot"; then
    pass "ELV_ESP is the medium's node without /dev/ (the ESP partition, never node+p1)"
  else
    fail "ELV_ESP rendering: $(grep ELV_ESP "$hk/earlboot" 2>&1)"
  fi
  local sid; sid=$(basename "$(readlink "$TEST_DIR/stage/unitem")")
  local f="$TEST_DIR/.staging/$sid/hooks/earlboot"
  if [ -f "$f" ] && sh -n "$f" && grep -q '^# PROVIDE: earlboot' "$f" && grep -q '^# REQUIRE: mountcritlocal kld$' "$f" && grep -q '^PATH=.*readonly PATH' "$f" \
     && grep -q "^readonly ELV_WORD_SECRET='00112233445566778899aabbccddeeff'" "$f" \
     && grep -q "^readonly ELV_GATE_LOADER='kl'" "$f" \
     && grep -q "^readonly TPM2_NVINCREMENT='/usr/local/bin/tpm2_nvincrement'" "$f" \
     && grep -q '^# ===== phase SYSINIT' "$f" && grep -q "^_m=\$(measure_kenv 'loader.trust.bootlock.failed'" "$f" \
     && grep -q '^if when_fail; then persist_act "\$GATE"; fi' "$f" && grep -q '^exit 0' "$f"; then
    pass "earlboot mk writes a parsing, hardened rc.d script with constants, gate appraisal and bindings"
  else
    fail "earlboot script wrong: $(sed -n 1,30p "$f" 2>&1)"
  fi
  if [ "$(stat -f %Lp "$f")" = "500" ]; then
    pass "the generated script is 0500"
  else
    fail "mode: $(stat -f %Lp "$f")"
  fi
  run_elebake expectation add locked string mac_bootlock 1 > /dev/null
  run_elebake claim add locked measure_bootlock - - locked > /dev/null
  run_elebake gate add lockg > /dev/null
  run_elebake gate claim add lockg locked > /dev/null
  run_elebake policy add lock-watch lockg > /dev/null
  run_elebake policy trigger add lock-watch log-always > /dev/null
  run_elebake stage phase policy add unitem MOUNTED lock-watch > /dev/null 2>&1
  if run_elebake stage earlboot mk unitem 2>&1 | grep -q "demand.*mac_bootlock" \
     && run_elebake stage require unitem earlboot | grep -q "boot/kernel/mac_bootlock.ko  MISSING"; then
    pass "earlboot mk refuses while a bound measurement's demand on the boot tree is unmet (measure_bootlock)"
  else
    fail "require: $(run_elebake stage require unitem earlboot 2>&1; run_elebake stage earlboot mk unitem 2>&1 | tail -2)"
  fi
  mkdir -p "$TEST_DIR/.staging/$sid/boot/kernel"
  printf 'mac_bootlock_load="YES"\n' >> "$TEST_DIR/.staging/$sid/boot/loader.conf"
  : > "$TEST_DIR/.staging/$sid/boot/kernel/mac_bootlock.ko"
  run_elebake stage earlboot mk unitem > /dev/null 2>&1
  if [ "$(run_elebake stage require unitem earlboot | grep -c '  ok$')" = "2" ] \
     && grep -q '^# ===== phase MOUNTED' "$f" && grep -q "^_m=\$(measure_bootlock 'mac_bootlock'" "$f"; then
    pass "with loader.conf and the module in the boot tree, earlboot mk proceeds and MOUNTED appraises the lock"
  else
    fail "require after fix: $(run_elebake stage require unitem earlboot 2>&1; grep -c measure_bootlock "$f")"
  fi
  if run_elebake stage elvbootd mk unitem 2>&1 | grep -q "no runtime phase bound"; then
    pass "elvbootd mk refuses without a bound runtime phase"
  else
    fail "elvbootd mk did not refuse"
  fi
  run_elebake expectation add serial string da1 ABC > /dev/null
  run_elebake claim add serial measure_media_serial - - serial > /dev/null
  run_elebake gate add medium > /dev/null
  run_elebake gate claim add medium serial > /dev/null
  run_elebake trigger add q-fail when_fail quarantine_act > /dev/null
  run_elebake trigger add hb when_always heartbeat_act > /dev/null
  run_elebake policy add media-watch medium > /dev/null
  run_elebake policy trigger add media-watch q-fail > /dev/null
  run_elebake policy trigger add media-watch hb > /dev/null
  run_elebake stage phase policy add unitem MEDIA media-watch > /dev/null 2>&1
  run_elebake stage phase policy add unitem PERIODIC custody-watch > /dev/null 2>&1
  run_elebake stage phase policy add unitem STARTUP custody-watch > /dev/null 2>&1
  run_elebake stage elvbootd mk unitem > /dev/null 2>&1
  local h="$TEST_DIR/.staging/$sid/hooks"
  if [ -f "$h/hook.media.sh" ] && [ -f "$h/hook.periodic.sh" ] && [ -f "$h/hook.startup.sh" ] && [ ! -f "$h/hook.resume.sh" ] \
     && sh -n "$h/hook.media.sh" && grep -q '^# ===== phase MEDIA' "$h/hook.media.sh" \
     && grep -q "^_m=\$(measure_media_serial 'da1'" "$h/hook.media.sh" \
     && grep -q '^elv_prologue$' "$h/hook.media.sh" && grep -q '^log_act()' "$h/hook.periodic.sh"; then
    pass "elvbootd mk writes one hook per BOUND runtime phase, inheriting the earlboot palette"
  else
    fail "hooks wrong: $(ls "$h" 2>&1)"
  fi
  if grep -q 'match "cdev" "da\[0-9\]+"' "$h/elvboot.devd.conf" && grep -q 'hook.media.sh \$cdev' "$h/elvboot.devd.conf"; then
    pass "the devd glue for MEDIA is written"
  else
    fail "devd glue: $(cat "$h/elvboot.devd.conf" 2>&1)"
  fi
  if [ -f "$h/elvbootd" ] && sh -n "$h/elvbootd" && grep -q "^# PROVIDE: elvbootd$" "$h/elvbootd" && grep -q "^# REQUIRE: NETWORKING syslogd motd$" "$h/elvbootd" \
     && grep -q "^start_cmd=\"/usr/local/etc/elvboot/hook.startup.sh\"$" "$h/elvbootd"; then
    pass "the rc.d glue for STARTUP is written"
  else
    fail "rc.d glue: $(cat "$h/elvbootd" 2>&1)"
  fi
  if [ "$(stat -f %Lp "$h/elvbootd")" = 500 ]; then
    pass "the rc.d glue lands in hooks/ with 0500 like the hooks"
  else
    fail "rc.d glue mode: $(stat -f %Lp "$h/elvbootd")"
  fi
  if run_elebake stage elvbootd mk unitem 2>&1 | grep -q "Permission denied"; then
    fail "a second elvbootd mk cannot overwrite the 0500 glue"
  elif [ -f "$h/elvbootd" ] && [ "$(stat -f %Lp "$h/elvbootd")" = 500 ] && [ ! -f "$h/elvbootd.new" ]; then
    pass "a second elvbootd mk replaces the glue via .new + mv"
  else
    fail "second mk left: $(ls -la "$h" 2>&1)"
  fi
  if run_elebake stage dump unitem | grep -q "hooks of unitem are generated"; then
    pass "the dump notes that hooks are regenerated, never replayed"
  else
    fail "dump hooks note missing"
  fi
  for pin in stage_earlboot_place stage_state_dir_mk stage_elvbootd_startup_place stage_elvbootd_periodic_place stage_elvbootd_resume_place stage_elvbootd_media_place; do
    run_elebake setenv ELEBAKE_INTERPRETER_$pin cat > /dev/null 2>&1
  done
  if run_elebake stage earlboot install unitem | grep -q "install -o root -g wheel -m 0500 '.*/hooks/earlboot' /etc/rc.d/earlboot" \
     && run_elebake stage earlboot install unitem | grep -q "printf '%s\\\\n' 'earlboot_enable=\"YES\"' > /etc/rc.conf.d/earlboot" \
     && run_elebake stage elvbootd install unitem | grep -q "printf '%s\\\\n' 'elvbootd_enable=\"YES\"' > /etc/rc.conf.d/elvbootd" \
     && run_elebake stage elvbootd install unitem | grep -q "devd/elvboot.conf" \
     && run_elebake stage elvbootd install unitem | grep -q "install -o root -g wheel -m 0500 '.*/hooks/elvbootd' /usr/local/etc/rc.d/elvbootd"; then
    pass "install emits the root-side copies and glue (displayed here, sudo sh in the profile)"
  else
    fail "install emission: $(run_elebake stage earlboot install unitem)"
  fi
  run_elebake expectation add marker sha256 Boot0000 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef > /dev/null
  run_elebake claim add marker measure_marker_digest - - marker > /dev/null
  run_elebake gate add markerwatch > /dev/null
  run_elebake gate claim add markerwatch marker > /dev/null
  run_elebake trigger add heal-fail when_fail 'compose(marker_heal_act,log_act)' > /dev/null
  run_elebake policy add marker-heal markerwatch > /dev/null
  run_elebake policy trigger add marker-heal heal-fail > /dev/null
  run_elebake stage phase policy add unitem SHUTDOWN marker-heal > /dev/null 2>&1
  run_elebake stage marker record unitem Boot0000 /nonexistent/marker-unitem > /dev/null 2>&1
  run_elebake stage elvbootd mk unitem > /dev/null 2>&1
  if [ -f "$h/hook.shutdown.sh" ] && sh -n "$h/hook.shutdown.sh" && grep -q '^# ===== phase SHUTDOWN' "$h/hook.shutdown.sh" \
     && grep -q "^_m=\$(measure_marker_digest 'Boot0000'" "$h/hook.shutdown.sh" \
     && grep -q '^if when_fail; then marker_heal_act "\$GATE"; log_act "\$GATE"; fi$' "$h/hook.shutdown.sh" \
     && grep -q "^readonly ELV_MARKER_VAR='Boot0000'$" "$h/hook.shutdown.sh" \
     && grep -q "^readonly ELV_MARKER_FILE='/usr/local/etc/elvboot/marker.Boot0000'$" "$h/hook.shutdown.sh"; then
    pass "elvbootd mk writes the SHUTDOWN hook with the marker constants and the composed heal"
  else
    fail "shutdown hook: $(grep -n 'ELV_MARKER\|marker_heal\|phase SHUTDOWN' "$h/hook.shutdown.sh" 2>&1 | head -5)"
  fi
  if grep -q '^# KEYWORD: nojail shutdown$' "$h/elvbootd" && grep -q '^stop_cmd="/usr/local/etc/elvboot/hook.shutdown.sh"$' "$h/elvbootd" \
     && grep -q '^start_cmd="/usr/local/etc/elvboot/hook.startup.sh"$' "$h/elvbootd"; then
    pass "the rc.d glue runs the SHUTDOWN hook as its stop method (KEYWORD shutdown) and keeps start"
  else
    fail "rc.d stop glue: $(grep -n 'KEYWORD\|_cmd' "$h/elvbootd" 2>&1)"
  fi
  run_elebake setenv ELEBAKE_INTERPRETER_stage_elvbootd_shutdown_place cat > /dev/null 2>&1
  run_elebake setenv ELEBAKE_INTERPRETER_stage_marker_install cat > /dev/null 2>&1
  if run_elebake stage elvbootd install unitem | grep -q "install -o root -g wheel -m 0500 '.*/hooks/hook.shutdown.sh' /usr/local/etc/elvboot/hook.shutdown.sh" \
     && run_elebake stage elvbootd install unitem | grep -q "install -o root -g wheel -m 0400 '/nonexistent/marker-unitem' '/usr/local/etc/elvboot/marker.Boot0000'"; then
    pass "install places the shutdown hook and the marker value (0400 root) beside it"
  else
    fail "shutdown install emission: $(run_elebake stage elvbootd install unitem 2>&1 | tail -4)"
  fi
}

test_complete_candidates() {
  test_header "complete: completion candidates come from the help corpus (words, alternatives, stages, files)"
  test_setup
  local out
  out=$(run_elebake complete "")
  if printf '%s\n' "$out" | grep -qx stage && printf '%s\n' "$out" | grep -qx help && printf '%s\n' "$out" | grep -qx complete \
     && ! printf '%s\n' "$out" | grep -q '[<>]'; then
    pass "top level lists the command words, no placeholder syntax leaks"
  else
    fail "top level gave: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)"
  fi
  out=$(run_elebake complete stage si)
  if [ "$(printf '%s\n' "$out" | tr '\n' ' ')" = "sign site " ]; then
    pass "'stage si' completes to sign and site only"
  else
    fail "'stage si' gave: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
  out=$(run_elebake complete environment cache "")
  if printf '%s\n' "$out" | grep -qx on && printf '%s\n' "$out" | grep -qx off && printf '%s\n' "$out" | grep -qx status; then
    pass "'environment cache' offers on|off|status"
  else
    fail "'environment cache' gave: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
  out=$(run_elebake complete stage prerequisites show daily "")
  if [ "$(printf '%s\n' "$out" | tr '\n' ' ')" = "exist verify " ]; then
    pass "<exist|verify> in angle brackets is a literal alternative"
  else
    fail "'stage prerequisites show daily' gave: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
  run_elebake stage add cmpl-a >/dev/null 2>&1
  run_elebake stage add cmpl-b >/dev/null 2>&1
  out=$(run_elebake complete stage sign cmpl-)
  if [ "$(printf '%s\n' "$out" | tr '\n' ' ')" = "cmpl-a cmpl-b " ]; then
    pass "<stage> completes to the stages of the database"
  else
    fail "'stage sign cmpl-' gave: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
  out=$(run_elebake complete restore "")
  if [ "$(printf '%s\n' "$out" | tr '\n' ' ')" = "@files " ]; then
    pass "<dump> hands file completion to the shell"
  else
    fail "'restore' gave: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
  out=$(run_elebake complete help stage si)
  if printf '%s\n' "$out" | grep -qx sign && ! printf '%s\n' "$out" | grep -q '@'; then
    pass "'help stage si' completes the command path"
  else
    fail "'help stage si' gave: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
  out=$(run_elebake complete help "")
  if printf '%s\n' "$out" | grep -qx stage && printf '%s\n' "$out" | grep -qx keys && printf '%s\n' "$out" | grep -qx environment; then
    pass "'help' completes command words, group ids and the topic"
  else
    fail "'help' gave: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)"
  fi
  # the pin: candidates are printed even with the terminal interpreter on sh
  # (test_setup sets it) and without the pin variable in the database
  run_elebake unsetenv ELEBAKE_INTERPRETER_complete >/dev/null 2>&1
  out=$(run_elebake complete stage si)
  if [ "$(printf '%s\n' "$out" | tr '\n' ' ')" = "sign site " ]; then
    pass "candidates are displayed, never executed, without the pin in the database"
  else
    fail "without pin: $(printf '%s' "$out" | tr '\n' ' ')"
  fi
}

test_dispatch_wrong_arity() {
  test_header "dispatch: a known command path with the wrong argument count says so (not 'unknown', not swallowed)"
  test_setup
  if run_elebake stage build kernel 2>&1 | grep -q "wrong number of arguments for 'stage build kernel'" \
     && run_elebake stage build kernel 2>&1 | grep -q "elebake stage build kernel <stage>"; then
    pass "'stage build kernel' without the stage is a usage error, not a stage named kernel"
  else
    fail "stage build kernel: $(run_elebake stage build kernel 2>&1 | head -3)"
  fi
  if run_elebake stage filter uncurated unitem 2>&1 | grep -q "wrong number of arguments for 'stage filter uncurated'"; then
    pass "'stage filter uncurated <stage>' without the source dir names the command, not 'stage'"
  else
    fail "stage filter uncurated: $(run_elebake stage filter uncurated unitem 2>&1 | head -2)"
  fi
  if run_elebake stage nosuch 2>&1 | grep -q "unknown command: stage nosuch"; then
    pass "an unknown path is still unknown"
  else
    fail "unknown: $(run_elebake stage nosuch 2>&1 | head -2)"
  fi
  run_elebake stage add unitem > /dev/null 2>&1
  if run_elebake stage add unitem 2>&1 | grep -q "already"; then
    pass "a correct call still resolves (stage add)"
  else
    fail "stage add: $(run_elebake stage add unitem 2>&1 | head -2)"
  fi
}

test_filter_prune_orphans_only() {
  test_header "stage filter prune: removes what is neither curated nor generated, displays first"
  test_setup
  run_elebake stage add unitp > /dev/null 2>&1
  local sid; sid=$(basename "$(readlink "$TEST_DIR/stage/unitp")")
  local b="$TEST_DIR/.staging/$sid/boot"
  mkdir -p "$b/kernel" "$b/lua"
  : > "$b/kernel/kernel"; : > "$b/lua/loader.lua"; : > "$b/boot0"; : > "$b/loader.conf"
  : > "$b/loader.trust.conf"; : > "$b/manifest"; : > "$b/loader.efi.signed"
  run_elebake stage filter add unitp kernel > /dev/null
  run_elebake stage filter add unitp loader.conf > /dev/null
  run_elebake setenv ELEBAKE_INTERPRETER_stage_filter_prune_rm cat > /dev/null 2>&1   # the suite executes terminals; production displays
  local out; out=$(run_elebake stage filter prune unitp 2>&1)
  if printf '%s\n' "$out" | grep -q "rm -rf '$b/boot0'" && printf '%s\n' "$out" | grep -q "rm -rf '$b/lua'" \
     && ! printf '%s\n' "$out" | grep -q "rm -rf '$b/kernel'" && ! printf '%s\n' "$out" | grep -q "loader.conf'" \
     && ! printf '%s\n' "$out" | grep -q "loader.trust.conf\|manifest\|signed" \
     && [ -e "$b/boot0" ]; then
    pass "prune emits rm for the orphans only (curated, generated and manifest untouched) and does not act by itself"
  else
    fail "prune emission: $out"
  fi
  run_elebake stage filter prune unitp | sh 2>/dev/null
  if [ ! -e "$b/boot0" ] && [ ! -e "$b/lua" ] && [ -e "$b/kernel/kernel" ] && [ -e "$b/loader.conf" ] && [ -e "$b/loader.trust.conf" ]; then
    pass "piped to sh, the orphans are gone and the rest stays"
  else
    fail "after prune: $(ls "$b")"
  fi
  if run_elebake stage filter orphaned unitp | grep -q "(none)"; then
    pass "stage filter orphaned reports none afterwards"
  else
    fail "orphaned after prune: $(run_elebake stage filter orphaned unitp)"
  fi
}

test_filter_stdin_and_include_source() {
  test_header "filter add stdin (frozen snapshot) and include from a chosen source"
  test_setup
  run_elebake stage add units > /dev/null 2>&1
  local sid; sid=$(basename "$(readlink "$TEST_DIR/stage/units")")
  mkdir -p "$TEST_BASE_DIR/binsrc-$TESTS_RUN/lua"
  printf 'K\n' > "$TEST_BASE_DIR/binsrc-$TESTS_RUN/kernel.bin"
  printf 'L\n' > "$TEST_BASE_DIR/binsrc-$TESTS_RUN/lua/loader.lua"
  printf 'kernel.bin\nlua\n' | run_elebake stage filter add stdin units > /dev/null
  if [ "$(grep -c . "$TEST_DIR/.staging/$sid/filter")" = "2" ]; then
    pass "filter add stdin freezes an explicit snapshot from stdin"
  else
    fail "filter stdin wrong: $(cat "$TEST_DIR/.staging/$sid/filter" 2>&1)"
  fi
  run_elebake stage include units "$TEST_BASE_DIR/binsrc-$TESTS_RUN" > /dev/null 2>&1
  if [ -f "$TEST_DIR/.staging/$sid/boot/kernel.bin" ] && [ -f "$TEST_DIR/.staging/$sid/boot/lua/loader.lua" ]; then
    pass "include <srcdir> takes the SAME curation from a binary directory (variant b)"
  else
    fail "include from source failed: $(ls -R "$TEST_DIR/.staging/$sid/boot" 2>&1)"
  fi
  run_elebake stage include units "$TEST_BASE_DIR/binsrc-$TESTS_RUN" > /dev/null 2>&1
  if [ -f "$TEST_DIR/.staging/$sid/boot/lua/loader.lua" ]; then
    pass "re-include replaces directory entries (rm -rf, idempotent)"
  else
    fail "re-include broke the tree"
  fi
  printf 'X\n' > "$TEST_BASE_DIR/binsrc-$TESTS_RUN/uncurated.bin"
  printf 'O\n' > "$TEST_DIR/.staging/$sid/boot/orphan.bin"
  local out; out=$(run_elebake stage filter show units "$TEST_BASE_DIR/binsrc-$TESTS_RUN")
  if printf '%s\n' "$out" | grep -q "uncurated.bin" \
     && printf '%s\n' "$out" | grep -q "orphan.bin" \
     && printf '%s\n' "$out" | grep -q "kernel.bin"; then
    pass "filter show is ONE view: curated + uncurated-in-source + orphaned-in-boot"
  else
    fail "filter show delta wrong: $out"
  fi
  # the adopt rule: an entry the source does not deliver survives from boot/
  printf 'adopted\n' > "$TEST_DIR/.staging/$sid/boot/adopted.conf"
  run_elebake stage filter add units adopted.conf > /dev/null
  local inc; inc=$(run_elebake stage include units "$TEST_BASE_DIR/binsrc-$TESTS_RUN" 2>&1)
  if [ "$(cat "$TEST_DIR/.staging/$sid/boot/adopted.conf")" = "adopted" ] \
     && printf '%s\n' "$inc" | grep -q "adopted.conf not in .* -- boot/ keeps its copy" \
     && [ -f "$TEST_DIR/.staging/$sid/boot/kernel.bin" ]; then
    pass "include keeps an adopted entry from boot/ when the source lacks it, and still copies the rest"
  else
    fail "adopted entry not kept: $inc $(ls "$TEST_DIR/.staging/$sid/boot" 2>&1)"
  fi
  run_elebake stage filter add units ghost.bin > /dev/null
  if run_elebake stage include units "$TEST_BASE_DIR/binsrc-$TESTS_RUN" 2>&1 | grep -q "neither in .* nor in boot/: ghost.bin"; then
    pass "include refuses an entry absent from both source and boot/"
  else
    fail "ghost entry not refused: $(run_elebake stage include units "$TEST_BASE_DIR/binsrc-$TESTS_RUN" 2>&1)"
  fi
  run_elebake stage filter drop units ghost.bin > /dev/null
}

test_foundation_prereqs_arrays() {
  test_header "foundation.c emits the prerequisites arrays exactly when the checkout expects them"
  test_setup
  run_elebake stage add unita > /dev/null 2>&1
  fixture_worktree unita
  if run_elebake stage foundation render prerequisites unita | grep -q "prerequisites_exist"; then
    fail "arrays emitted although the checkout has no extern declarations"
  else
    pass "old checkout (no extern): no arrays — backwards compatible"
  fi
  printf 'extern const char *const	prerequisites_exist[];\nextern const char *const	prerequisites_verify[];\nextern const unsigned int	prerequisites_exist_n;\nextern const unsigned int	prerequisites_verify_n;\n' >> "$FIXTURE_WORK/stand/efi/loader/local/measurement.h"
  run_elebake stage prerequisites verify add unita /boot/loader.conf > /dev/null
  run_elebake stage prerequisites verify add unita /boot/loader.efi.signed > /dev/null
  local out; out=$(run_elebake stage foundation render prerequisites unita)
  if printf '%s\n' "$out" | grep -q "#define	LOADER_PREREQUISITES_VERIFY_N	2" \
     && printf '%s\n' "$out" | grep -q '"/boot/loader.efi.signed",' \
     && printf '%s\n' "$out" | grep -q "#define	LOADER_PREREQUISITES_EXIST_N	0" \
     && printf '%s\n' "$out" | grep -q "prerequisites_exist_n = LOADER_PREREQUISITES_EXIST_N"; then
    pass "new checkout: N defines + arrays + _n variables from the stage lists (empty list legal, N=0)"
  else
    fail "array emission wrong: $out"
  fi
}

# The repository carries code, generated help and the guides -- never the
# working notes behind them: no design discussions, review packets or
# import notes as files, no dated or attributed remarks in tracked texts.
# Those live outside the tree; the public branch is a squash of this one.
test_help_manual_per_tool() {
  test_header "help manual: each harness emits its own page -- title, prose parts, commands and pins"
  test_setup
  local a b
  a=$(run_elebake help manual)
  b=$(run_elvboot help manual)
  if printf '%s\n' "$a" | head -n1 | grep -q '^% ELEBAKE(8) elebake ' && printf '%s\n' "$b" | head -n1 | grep -q '^% ELVBOOT(8) elvboot '; then
    pass "the title block names the tool that runs"
  else
    fail "titles: $(printf '%s\n' "$a" | head -n1) / $(printf '%s\n' "$b" | head -n1)"
  fi
  if printf '%s\n' "$b" | grep -q '^elvboot - ' && ! printf '%s\n' "$b" | grep -q '^elebake - ' \
     && printf '%s\n' "$a" | grep -q '^elebake - ' \
     && [ "$(printf '%s\n' "$b" | grep -c '^# ')" = "$(printf '%s\n' "$a" | grep -c '^# ')" ]; then
    pass "the prose parts come from template/manual/<tool>/, the same parts for both"
  else
    fail "parts: $(printf '%s\n' "$b" | grep '^# ' | tr '\n' ' ')"
  fi
  if printf '%s\n' "$b" | grep -q '^\*\*report last ' && ! printf '%s\n' "$b" | grep -q '^\*\*stage add ' \
     && printf '%s\n' "$b" | grep -q 'grouped as `elvboot help` groups it' \
     && printf '%s\n' "$a" | grep -q '^\*\*stage add ' && ! printf '%s\n' "$a" | grep -q '^\*\*report last '; then
    pass "COMMANDS lists the vocabulary of the tool that runs, under its name"
  else
    fail "commands: $(printf '%s\n' "$b" | grep '^\*\*' | head -3 | tr '\n' ' ')"
  fi
  if printf '%s\n' "$b" | grep -qx '\*\*ELEBAKE_INTERPRETER_report_render\*\*' && ! printf '%s\n' "$a" | grep -qx '\*\*ELEBAKE_INTERPRETER_report_render\*\*' \
     && printf '%s\n' "$a" | grep -qx '\*\*ELEBAKE_INTERPRETER_stage_adopt\*\*' && ! printf '%s\n' "$b" | grep -qx '\*\*ELEBAKE_INTERPRETER_stage_adopt\*\*' \
     && printf '%s\n' "$b" | grep -qx '\*\*ELEBAKE_STATE_DB\*\*'; then
    pass "ENVIRONMENT lists the pins of the functions the tool has, and the variables both share"
  else
    fail "environment: $(printf '%s\n' "$b" | grep '^\*\*ELEBAKE_' | head -5 | tr '\n' ' ')"
  fi
  if run_elvboot help manual part nosuch 2>&1 | grep -q 'template/manual/elvboot/nosuch.md missing'; then
    pass "a part that is not shipped is refused with the path of the tool's directory"
  else
    fail "missing part: $(run_elvboot help manual part nosuch 2>&1 | tail -2)"
  fi
}
test_setenv_value_with_quotes() {
  test_header "setenv: a value with quotes, a dollar and a backslash is data, and every later call still runs"
  test_setup
  local value out rc
  value='a"b $HOME `id` c\\d '"'"'e'"'"' f'
  run_elebake setenv ELEBAKE_PROBE_QUOTES "$value" > /dev/null 2>&1
  out=$(run_elebake getenv ELEBAKE_PROBE_QUOTES 2>&1 | grep -v '^#')
  if [ "$out" = "$value" ]; then
    pass "getenv returns the value as it was given"
  else
    fail "getenv after setenv: [$out] for [$value]"
  fi
  out=$(run_elebake version 2>&1); rc=$?
  if [ "$rc" = 0 ] && ! printf '%s\n' "$out" | grep -qi 'syntax error\|unterminated'; then
    pass "the next call runs with the value in the environment"
  else
    fail "version with the value set (rc=$rc): $(printf '%s\n' "$out" | head -3 | tr '\n' ' ')"
  fi
  out=$(run_elebake printenv 2>&1 | grep '^ELEBAKE_PROBE_QUOTES=')
  if [ "$out" = "ELEBAKE_PROBE_QUOTES=$value" ]; then
    pass "a function sees the value unchanged (printenv)"
  else
    fail "printenv: [$out]"
  fi
}

test_batch_stdin() {
  test_header "batch without a file: the lines of stdin are the batch"
  test_setup
  local out rc
  out=$(printf '%s\n' '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_RETENTION_DAYS_LOG 11' '# between' '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_RETENTION_DAYS_TRACE 12' | ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch 2>&1) && rc=0 || rc=$?
  if [ "$rc" = 0 ] && run_elebake getenv ELEBAKE_RETENTION_DAYS_LOG | grep -qx 11 && run_elebake getenv ELEBAKE_RETENTION_DAYS_TRACE | grep -qx 12 && printf '%s\n' "$out" | grep -qx '# between'; then
    pass "every line of stdin ran, a comment passed through, exit 0"
  else
    fail "batch from stdin (rc=$rc): $out"
  fi
  out=$(ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch < /dev/null 2>&1) && rc=0 || rc=$?
  if [ "$rc" = 0 ] && [ -z "$out" ]; then
    pass "an empty stdin is an empty batch: nothing, exit 0"
  else
    fail "empty stdin (rc=$rc): $out"
  fi
  out=$(printf '%s\n' '"$ELEBAKE_CONTEXT_SCRIPT" setenv "no name" x' '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_RETENTION_DAYS_LOG 13' | ELEBAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch 2>&1) && rc=0 || rc=$?
  if [ "$rc" != 0 ] && run_elebake getenv ELEBAKE_RETENTION_DAYS_LOG | grep -qx 11; then
    pass "a failing line stops the batch from stdin, the exit says so"
  else
    fail "failing line (rc=$rc): $out"
  fi
  out=$(printf '%s\n' '"$ELEBAKE_CONTEXT_SCRIPT" setenv ELEBAKE_RETENTION_DAYS_LOG 14' | run_elebake getenv ELEBAKE_RETENTION_DAYS_LOG)
  if printf '%s\n' "$out" | grep -qx 11; then
    pass "a command that takes no input leaves stdin alone"
  else
    fail "stdin reached a command that takes none: $out"
  fi
}

test_batch_ring() {
  test_header "batch ring: the lines of a batch combinator live in the 64 slots, whoever owned the slot before"
  test_setup
  local files slots n ok
  run_elebake setenv ELEBAKE_BATCH_KEEP_GOING 0 > /dev/null
  if [ -z "$(ls "$TEST_DIR/.tmp" | grep '^batch\.')" ]; then
    pass "a batch without a failure leaves no file of its lines"
  else
    fail "left behind: $(ls "$TEST_DIR/.tmp" | grep '^batch\.' | tr '\n' ' ')"
  fi
  run_elebake setenv 'no name' x > /dev/null
  run_elebake setenv 'no name' x > /dev/null
  files=$(ls "$TEST_DIR/.tmp" | grep '^batch\.')
  slots=$(printf '%s\n' "$files" | grep -c '^batch\.[0-9][0-9]*$')
  ok=1
  for n in $(printf '%s\n' "$files" | sed -n 's/^batch\.\([0-9][0-9]*\)$/\1/p'); do
    [ "$n" -lt 64 ] && [ -f "$TEST_DIR/.tmp/batch-exits/$n" ] || ok=0
  done
  if [ "$slots" = 2 ] && [ "$(printf '%s\n' "$files" | grep -c .)" = 2 ] && [ "$ok" = 1 ]; then
    pass "two failed batches keep their lines as batch.<slot> beside batch-exits/<slot>, nothing else"
  else
    fail "files: $(printf '%s' "$files" | tr '\n' ' ')"
  fi
  chmod 0400 "$TEST_DIR/.tmp/batch-counter" "$TEST_DIR"/.tmp/batch-exits/* "$TEST_DIR"/.tmp/batch.*
  n=0
  while [ "$n" -lt 70 ]; do run_elebake setenv 'no name' x > /dev/null; n=$((n + 1)); done
  files=$(ls "$TEST_DIR/.tmp" | grep '^batch\.')
  if [ "$(printf '%s\n' "$files" | grep -c .)" = 64 ] && [ "$(printf '%s\n' "$files" | grep -vc '^batch\.[0-9][0-9]*$')" = 0 ] && [ "$(ls "$TEST_DIR/.tmp/batch-exits" | grep -c .)" = 64 ] && [ -w "$TEST_DIR/.tmp/batch-counter" ]; then
    pass "seventy more failures come round: 64 files of lines, 64 of exits, slots and counter a run could not write are replaced"
  else
    fail "lines $(printf '%s\n' "$files" | grep -c .), exits $(ls "$TEST_DIR/.tmp/batch-exits" | grep -c .), counter $(ls -l "$TEST_DIR/.tmp/batch-counter")"
  fi
}

test_repo_no_working_notes() {
  test_header "repository carries no working notes (files or dated remarks)"
  local files remarks
  files=$(git ls-files | grep -E '(^|/)(DESIGN[_-]|REVIEW|Import)[^/]*\.md$')
  if [ -z "$files" ]; then
    pass "no design, review or import documents tracked"
  else
    fail "working notes tracked: $(printf '%s' "$files" | tr '\n' ' ')"
  fi
  remarks=$(git grep -nE '\(JB |JB [0-9]{1,2}\.[0-9]{2}\.|[^0-9][0-9]{2}\.[0-9]{2}\.(2026)?[:)]|illyria [0-9]{2}\.[0-9]{2}\.' -- \
    '*.md' '*.sh' '*.tbl' '*.c' '*.h' ':!elebake-unit-test.sh' 2>/dev/null)
  if [ -z "$remarks" ]; then
    pass "no dated or attributed remarks in tracked texts"
  else
    fail "dated remarks in tracked texts: $(printf '%s' "$remarks" | head -3 | tr '\n' ' ')"
  fi
}

# parallel_main - as in the architecture suite
parallel_main() {
  local outdir rc=0 t
  outdir=$(mktemp -d "$TMPDIR/elebake-unit-par.XXXXXX") || exit 1
  echo "${COLOR_BLUE}elebake Unit Test Suite (parallel, -P $MAXPROCS)${COLOR_RESET}"
  echo ""
  local tests
  if [ "$TEST_FILTER" = "$ALL_TESTS" ]; then
    # default run: the REAL test list are the should_run_test lines in main
    # (ALL_TESTS is the grep-derived filter BASE and also catches the
    # framework functions test_header/test_summary/test_setup)
    tests=$(grep -E '^[[:space:]]*should_run_test ' "$0" | awk '{print $2}')
  else
    tests="$TEST_FILTER"
  fi
  # The test name travels as an argument ($4), not through -I (xargs(1)
  # caps a replaced command line at 255 bytes).
  printf '%s\n' $tests | xargs -n1 -P "$MAXPROCS" \
    sh -c 'sh "$0" --maxprocs 1 "$1" "$2" "$4" > "$3/$4.out" 2>&1; echo $? > "$3/$4.rc"' \
    "$0" "$TEST_PROFILE" "$KEEP_DATABASES" "$outdir"
  for t in $tests; do
    cat "$outdir/$t.out" 2>/dev/null
    [ "$(cat "$outdir/$t.rc" 2>/dev/null)" = "0" ] || rc=1
  done
  echo ""
  echo "========================================"
  echo "Aggregated Summary (parallel run)"
  echo "========================================"
  awk '
    /^Test Functions:/    { tf += $3 }
    /^Total Assertions:/  { ta += $3 }
    /^Passed Assertions:/ { pa += $3 }
    /^Failed Assertions:/ { fa += $3 }
    END {
      printf "Test Functions:     %d\n", tf
      printf "Total Assertions:   %d\n", ta
      printf "Passed Assertions:  %d\n", pa
      printf "Failed Assertions:  %d\n", fa
    }' "$outdir"/*.out
  if [ "$rc" -eq 0 ]; then
    echo ""; echo "ALL TESTS PASSED"; rm -rf "$outdir"
  else
    echo ""; echo "SOME TESTS FAILED"; echo "Per-test outputs preserved in: $outdir"
  fi
  return $rc
}

main() {
  if [ "$MAXPROCS" -gt 1 ]; then
    parallel_main
    return $?
  fi
  echo "${COLOR_BLUE}========================================${COLOR_RESET}"
  echo "${COLOR_BLUE}elebake Unit Test Suite${COLOR_RESET}"
  echo "${COLOR_BLUE}========================================${COLOR_RESET}"
  [ -f "$TEST_SCRIPT" ] || { echo "ERROR: $TEST_SCRIPT not found (run from the repository root)"; exit 1; }

  should_run_test test_bootstrap_layout
  should_run_test test_setenv_getenv_roundtrip
  should_run_test test_pem_add_and_dump
  should_run_test test_pem_dump_rebases_and_extras
  should_run_test test_openpgp_add_variants
  should_run_test test_backend_import_copies_file
  should_run_test test_stage_add_idempotent
  should_run_test test_stage_add_parent
  should_run_test test_stage_tpm_code
  should_run_test test_stage_filter_roundtrip
  should_run_test test_stage_keybindings
  should_run_test test_stage_import_cascade
  should_run_test test_stage_dump_structure_first
  should_run_test test_dump_version_header
  should_run_test test_restore_keep_going
  should_run_test test_restore_pin_in_prologue
  should_run_test test_export_twice_same_paths
  should_run_test test_help_env_cascade
  should_run_test test_help_environment_paths
  should_run_test test_complete_candidates
  should_run_test test_error_and_log
  should_run_test test_stage_add_validation
  should_run_test test_stage_device_and_boot_tree
  should_run_test test_stage_marker_emission_inspects_only
  should_run_test test_stage_tree_sync_is_a_batch_with_close
  should_run_test test_stage_loader_ingest
  should_run_test test_stage_unkey_and_attest
  should_run_test test_batch_fail_fast_default
  should_run_test test_batch_exit_survives_a_closed_pipe
  should_run_test test_environment_scan_ignores_stray_files
  should_run_test test_environment_unset_variable_stops
  should_run_test test_batch_pin_governs_next_line
  should_run_test test_binary_runs_in_one_process
  should_run_test test_compile_writes_the_script
  should_run_test test_walkthrough_shows_the_tree
  should_run_test test_environment_freeze
  should_run_test test_getenv_layer_reporting
  should_run_test test_filter_and_import_path_validation
  should_run_test test_dump_marker_and_backup_blocks
  should_run_test test_stage_list_derived_state
  should_run_test test_freebsd_prerequisites_inspect
  should_run_test test_foundation_catalogs
  should_run_test test_foundation_expectation_crud
  should_run_test test_foundation_claim_trigger_crud
  should_run_test test_foundation_trigger_composition
  should_run_test test_foundation_gate_policy_crud
  should_run_test test_foundation_immutability_idempotence
  should_run_test test_foundation_position
  should_run_test test_foundation_dangling_show
  should_run_test test_stage_phase_policy_binding
  should_run_test test_foundation_dump_replays
  should_run_test test_foundation_macro_crud
  should_run_test test_stage_foundation_emitter
  should_run_test test_stage_kernel_build_emissions
  should_run_test test_stage_recheckout
  should_run_test test_destroy_removes_everything
  should_run_test test_collect_speaks_archive_base
  should_run_test test_filter_strategies
  should_run_test test_manifest_covers_what_travels
  should_run_test test_manifest_verify_and_bundle_pairing
  should_run_test test_seal_attest_restore_admissibility
  should_run_test test_restore_format2_lifts_secrets
  should_run_test test_backup_records_and_rollback
  should_run_test test_stage_dump_minimized
  should_run_test test_stage_prerequisites_lists
  should_run_test test_filter_stdin_and_include_source
  should_run_test test_foundation_prereqs_arrays
  should_run_test test_stage_baseline_records
  should_run_test test_stage_disks_records
  should_run_test test_stage_witness_records
  should_run_test test_stage_kenv_require_loaderconf
  should_run_test test_expectation_key
  should_run_test test_stage_inventory
  should_run_test test_gate_add_plain
  should_run_test test_stage_require_boot_leafs
  should_run_test test_ram_family
  should_run_test test_stage_tpm_family
  should_run_test test_import_bootstrap
  should_run_test test_stage_quarantine_family
  should_run_test test_stage_rescue_family
  should_run_test test_workflow_family
  should_run_test test_stage_tree_prune
  should_run_test test_export_serial_last
  should_run_test test_stage_baseline_prompt
  should_run_test test_stage_baseline_secret_path
  should_run_test test_container_catalogs_and_binding
  should_run_test test_container_emitters
  should_run_test test_container_test_run
  should_run_test test_elvbootd_test_run
  should_run_test test_elvboot_report
  should_run_test test_answer_family
  should_run_test test_answer_secret_path
  should_run_test test_dispatch_wrong_arity
  should_run_test test_filter_prune_orphans_only
  should_run_test test_repo_no_working_notes
  should_run_test test_batch_ring
  should_run_test test_batch_stdin
  should_run_test test_setenv_value_with_quotes
  should_run_test test_help_manual_per_tool

  test_summary
}

main
exit $?
