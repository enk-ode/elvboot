#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
#
# render.sh -- the act of 'elvboot report render <stage> <mode> <value>':
# the Markdown report over the selected snapshots of the hooks' state
# directory (root's), run by the pinned interpreter. Arguments: state
# directory, stage, mode (all|last|since|boot), value, template directory,
# database. The program over the snapshots is awk/report.awk; the chain,
# the witnesses' receipts and the sources are rendered here. Snapshots in
# the old counter-only naming (<counter>.kenv, no header) come first,
# ordered by modification time, which stands in for their header's time;
# the stamped ones follow in the order of their header's at= (the boot),
# not of the stamp (the chain's start): chains that began at different
# times interleave, and 'last' means the newest boot.
state=$1; stage=$2; mode=$3; arg=$4; tdir=$5; base=$6
d="$state/boots"
test -d "$d" || { printf '# no snapshots under %s (workflow boot-snapshots)\n' "$d" >&2; exit 1; }
old=$(find "$d" -type f -name '*.kenv' ! -name '[0-9]*T[0-9]*Z-*.kenv' -exec stat -f '%m %N' {} + | sort -n | sed 's/^[0-9]* //')
new=$(for f in $(find "$d" -type f -name '[0-9]*T[0-9]*Z-*.kenv'); do at=$(head -n 1 "$f" | sed -n 's/^# counter=.* at=\([^ ]*\).*/\1/p'); [ -n "$at" ] || at=$(date -u -r "$(stat -f %m "$f")" +%Y-%m-%dT%H:%M:%SZ); printf '%s %s\n' "$at" "$f"; done | sort | sed 's/^[^ ]* //')
all=$(printf '%s\n%s\n' "$old" "$new" | sed '/^$/d')
stamps=$(for f in $old; do printf '%s=%s ' "${f##*/}" "$(date -u -r "$(stat -f %m "$f")" +%Y-%m-%dT%H:%M:%SZ)"; done)
case "$mode" in
all) files=$all ;;
last) files=$(printf '%s\n' "$all" | tail -n "$arg") ;;
since) files=$(for f in $all; do at=$(head -n 1 "$f" | sed -n 's/^# counter=.* at=\([^ ]*\).*/\1/p'); [ -n "$at" ] || at=$(printf '%s\n' $stamps | sed -n "s/^${f##*/}=//p"); [ "$at" \< "$arg" ] || printf '%s\n' "$f"; done) ;;
boot) case "$arg" in
      *[!0-9]*) files=$(printf '%s\n' "$all" | grep -- "/$arg") ;;
      *) files=$(printf '%s\n' "$all" | grep -- "[-/]$arg\.kenv$") ;;
      esac ;;
*) printf '# report render: unknown mode %s\n' "$mode" >&2; exit 1 ;;
esac
[ -n "$all" ] || { printf '# no snapshot under %s yet: the first shutdown run of elvbootd writes one (workflow boot-snapshots)\n' "$d" >&2; exit 1; }
[ -n "$files" ] || { printf '# no snapshot matches %s %s under %s (%s kept; report all lists them)\n' "$mode" "$arg" "$d" "$(printf '%s\n' "$all" | wc -l | tr -d ' ')" >&2; exit 1; }
awk -v stage="$stage" -v now="$(date -u +%Y-%m-%dT%H:%M:%SZ)" -v host="$(hostname)" -v mode="$mode" -v arg="$arg" -v dir="$d" -v stamps="$stamps" -f "$tdir/awk/report.awk" $files
printf '\n## Chain\n\n'
p=""; breaks=0
for f in $files; do
	h=$(head -n 1 "$f" | sed -n 's/^# counter=.* prev=//p')
	hs=$h; [ -n "$hs" ] || hs=none
	if ! head -n 1 "$f" | grep -q '^# counter='; then printf -- '- `%s`: before the chain (counter-only naming, no header)\n' "${f##*/}"; continue
	elif [ -z "$p" ]; then printf -- '- `%s`: first of the selection (header prev=`%s`)\n' "${f##*/}" "$hs"
	elif [ "$h" = "$(sha256 -q "$p")" ]; then printf -- '- `%s`: [chained]{.pass} to `%s`\n' "${f##*/}" "${p##*/}"
	else printf -- '- `%s`: [NOT chained]{.fail} to `%s` (header prev=`%s`)\n' "${f##*/}" "${p##*/}" "$hs"; breaks=$((breaks + 1)); fi
	p=$f
done
printf -- '- breaks: **%s**\n' "$breaks"
printf '\n## Witnesses\n\n'
rdir="$base/stage/$stage/witness-receipts"
n=0
for r in "$rdir"/*; do
	[ -f "$r" ] || continue
	case "$r" in *.full|*.gpt) continue ;; esac
	n=$((n + 1))
	printf -- '- %s: `%s`\n' "${r##*/}" "$(tail -n 1 "$r")"
	[ -f "$r.gpt" ] && printf -- '    - table: `%s`\n' "$(tail -n 1 "$r.gpt")"
	[ -f "$r.full" ] && printf -- '    - whole: `%s`\n' "$(tail -n 1 "$r.full")"
done
[ "$n" -gt 0 ] || printf -- '- no witness receipts under %s (stage witness measure)\n' "$rdir"
printf '\n## Explanations on file\n\n'
printf 'What the owner did about the findings, as the system recorded it: the acknowledged findings (elvboot freeze ack moves the narrow gates'"'"' mark into %s/acknowledged with the time of the acknowledgement), the mark standing now, and the expectations the owner learned anew with the time of the record (a rebuild moves PcrBank, a halt the owner caused moves the halt counter: pcr-learn and halt-relearn write these).\n\n' "$state"
printf '### Acknowledged findings\n\n'
if [ -s "$state/acknowledged" ]; then sed 's/^/- `/; s/$/`/' "$state/acknowledged"; printf '\n'; else printf 'none on file\n\n'; fi
printf '### Freeze mark now\n\n'
if [ -s "$state/freeze" ]; then printf '[STANDING]{.fail} (stage push and stage tpm seal refuse until acknowledged):\n\n'; sed 's/^/- `/; s/$/`/' "$state/freeze"; printf '\n'; else printf 'none\n\n'; fi
printf '### Learned expectations\n\n'
any=0
for k in "$base/stage/$stage"/kenv/*.expected "$base/stage/$stage"/kenv/*.pcrs; do
	[ -f "$k" ] || continue
	any=1
	printf -- '- `%s` = `%s` (recorded %s)\n' "${k##*/}" "$(sed -n 1p "$k")" "$(date -u -r "$(stat -f %m "$k")" +%Y-%m-%dT%H:%M:%SZ)"
done
[ "$any" = 1 ] || printf 'none\n'
printf '\n## Sources\n\nEvery file this part was read from, with its sha256.\n\n'
for f in $files; do printf -- '- `%s`: `%s`\n' "${f##*/}" "$(sha256 -q "$f")"; done
for r in "$rdir"/*; do [ -f "$r" ] && printf -- '- `witness-receipts/%s`: `%s`\n' "${r##*/}" "$(sha256 -q "$r")"; done
for j in "$state/acknowledged" "$state/freeze"; do [ -f "$j" ] && printf -- '- `%s`: `%s`\n' "${j#"$state/"}" "$(sha256 -q "$j")"; done
exit 0
