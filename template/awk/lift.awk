# lift.awk -- a dump of an older format becomes a replay in this format. Format 2 carried
# secrets as arguments: 'stage baseline add' with a macro *_SECRET, *_DURESS, *_SALT, 'stage
# kenv add' with a leaf of the mask, and 'expectation add' of the expectation a measure_answer
# claim names. Each such value is taken out of the line and kept as <dir>/v2-<line> (the
# caller sets umask 077); the line names the kept secret instead ('expectation add' becomes
# 'expectation secret add'). The value goes from file to file: it is in no argument and is
# not printed. A dump of this format passes through as it is.
# The dump is read twice: first the claims, then the lines.
#   awk -v format=<n> -v mask=<leaves> -v dir=<.tmp/secret> -f lift.awk <dump> <dump> > <replay.in>
function keep(value,    name) {
        name = "v2-" FNR
        print value > (dir "/" name)
        close(dir "/" name)
        return name
}
function masked(key,    i, n, L) {
        if (index(key, "loader.trust.") != 1) return 0
        n = split(mask, L, " ")
        for (i = 1; i <= n; i++)
                if (L[i] != "" && length(key) > length(L[i]) && substr(key, length(key) - length(L[i])) == "." L[i]) return 1
        return 0
}
FNR == NR {
        if (format == 2 && $0 ~ /^"\$[A-Z_]*CONTEXT_SCRIPT" claim add '[^']*' 'measure_answer' /) { split($0, P, "'"); answer[P[10]] = 1 }
        next
}
format != 2 || /^#/ || /^$/ { print; next }
/^"\$[A-Z_]*CONTEXT_SCRIPT" stage baseline add '/ {
        split($0, P, "'")
        if (P[4] ~ /(_SECRET|_DURESS|_SALT)$/) {
                print substr($0, 1, index($0, " stage baseline add ") - 1) " stage baseline add '" P[2] "' '" P[4] "' '" P[6] "' '" keep(P[8]) "'"
                next
        }
}
/^"\$[A-Z_]*CONTEXT_SCRIPT" stage kenv add '/ {
        split($0, P, "'")
        if (masked(P[4])) {
                print substr($0, 1, index($0, " stage kenv add ") - 1) " stage kenv add '" P[2] "' '" P[4] "' '" keep(P[6]) "'"
                next
        }
}
/^"\$[A-Z_]*CONTEXT_SCRIPT" expectation add '/ {
        split($0, P, "'")
        if (P[2] in answer) {
                print substr($0, 1, index($0, " expectation add ") - 1) " expectation secret add '" P[2] "' '" P[6] "' '" keep(P[8]) "'"
                next
        }
}
{ print }
