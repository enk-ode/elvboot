# elebake Makefile (BSD make).
#
#   make metadata   regenerate TERMINAL_FUNCTIONS / FUNCTION_MODULES in
#                   elebake.sh from the anchor functions in include/*.sh.
#                   Helpers carry no leading underscore by convention, so
#                   they never enter the metadata.
#   make check      syntax-check every shell source (sh -n).
#
# Extend here later: install, test, ...

SCRIPT=		elebake.sh
HARNESS=	elvboot.sh
TESTS=		elebake-architecture-test.sh
INCLUDE_DIR=	include
# elebake's vocabulary: every module but report.sh (that is elvboot's, on the
# same engine); the tests know both
ALL_INCLUDES!=	echo ${INCLUDE_DIR}/*.sh
INCLUDES!=	echo ${INCLUDE_DIR}/*.sh | tr ' ' '\n' | grep -v report.sh | tr '\n' ' '
HARNESS_INCLUDES=	${INCLUDE_DIR}/engine.sh ${INCLUDE_DIR}/database.sh ${INCLUDE_DIR}/help.sh ${INCLUDE_DIR}/report.sh
HARNESS_MODULE_SRCS=	${INCLUDE_DIR}/database.sh ${INCLUDE_DIR}/help.sh ${INCLUDE_DIR}/report.sh
# ... of which elvboot's tables keep its own vocabulary (report.sh), help, and
# what the engine runs beneath every command (the batch runner, the directory
# checks, the message terminals) -- nothing of the database's management
HARNESS_KEEP=	^_{1,3}(unknown_command1|wrong_arity1|note1|comment1|error[0-9]|fail2|log[0-9]|batch[0-9]|database_dir_[a-z_]*[0-9]|printenv0|version0|help[0-9a-z_]*|complete[0-9]|report[0-9a-z_]*|witness[0-9a-z_]*|freeze[0-9a-z_]*|boot2)$$
# engine.sh is the always-loaded core: its anchors join TERMINAL_FUNCTIONS,
# but never FUNCTION_MODULES (module mapping is for lazily sourced modules).
MODULE_SRCS!=	echo ${INCLUDE_DIR}/*.sh | tr ' ' '\n' | grep -v engine.sh | grep -v report.sh | tr '\n' ' '
ALL_MODULE_SRCS!=	echo ${INCLUDE_DIR}/*.sh | tr ' ' '\n' | grep -v engine.sh | tr '\n' ' '

.PHONY: metadata metadata-elebake metadata-elvboot metadata-tests _metadata check
metadata: metadata-elebake metadata-elvboot metadata-tests
metadata-elebake:
	@${MAKE} _metadata SCRIPT=${SCRIPT} TESTS= INCLUDES="${INCLUDES}" MODULE_SRCS="${MODULE_SRCS}"
metadata-elvboot:
	@${MAKE} _metadata SCRIPT=${HARNESS} TESTS= INCLUDES="${HARNESS_INCLUDES}" MODULE_SRCS="${HARNESS_MODULE_SRCS}" KEEP='${HARNESS_KEEP}'
metadata-tests:
	@${MAKE} _metadata SCRIPT= TESTS="${TESTS}" INCLUDES="${ALL_INCLUDES}" MODULE_SRCS="${ALL_MODULE_SRCS}"

# Terminals: exactly ONE leading underscore. Modules: every anchor (_, __,
# ___) mapped to its basename. Both lists replace the maintained lines in
# ${SCRIPT} in place; run `make metadata` after adding or renaming anchors.
_metadata:
	@terms=$$(grep -hE '^_[a-z][a-z0-9_]*\(\)' ${INCLUDES} \
	    | sed 's/().*//' | tr '\n' ' ' | sed 's/ $$//'); \
	mods=$$(awk 'FNR == 1 { f = FILENAME; sub(".*/", "", f) } \
	    /^_+[a-z][a-z0-9_]*\(\)/ { n = $$0; sub(/\(\).*/, "", n); printf "%s:%s ", n, f }' \
	    ${MODULE_SRCS} | sed 's/ $$//'); \
	combs=$$(grep -hE '^__[a-z][a-z0-9_]*\(\)' ${INCLUDES} \
	    | sed 's/().*//' | tr '\n' ' ' | sed 's/ $$//'); \
	batches=$$(grep -hE '^___[a-z][a-z0-9_]*\(\)' ${INCLUDES} \
	    | sed 's/().*//' | tr '\n' ' ' | sed 's/ $$//'); \
	if [ -n '${KEEP}' ]; then \
	    terms=$$(printf '%s\n' $$terms | grep -E '${KEEP}' | tr '\n' ' ' | sed 's/ $$//'); \
	    combs=$$(printf '%s\n' $$combs | grep -E '${KEEP}' | tr '\n' ' ' | sed 's/ $$//'); \
	    batches=$$(printf '%s\n' $$batches | grep -E '${KEEP}' | tr '\n' ' ' | sed 's/ $$//'); \
	    mods=$$(printf '%s\n' $$mods | sed 's/:.*//' | grep -nE '${KEEP}' | sed 's/:.*//' | while read -r i; do printf '%s\n' $$mods | sed -n "$${i}p"; done | tr '\n' ' ' | sed 's/ $$//'); \
	fi; \
	stems=$$(printf '%s\n' $$terms $$combs $$batches | awk '{ s = $$0; sub(/^_+/, "", s); sub(/[0-9]$$/, "", s); \
	    if (!(s in t)) { order[++n] = s; t[s] = $$0 } else t[s] = t[s] " " $$0 } \
	    END { for (i = 1; i <= n; i++) printf "ANCHOR_STEM_%s=\047%s\047 ", order[i], t[order[i]] }' | sed 's/ $$//'); \
	[ -z "${SCRIPT}" ] || sed -i.mkbak \
	    -e "s|^TERMINAL_FUNCTIONS=.*|TERMINAL_FUNCTIONS=\"$$terms\"|" \
	    -e "s|^COMBINATOR_FUNCTIONS=.*|COMBINATOR_FUNCTIONS=\"$$combs\"|" \
	    -e "s|^BATCH_COMBINATOR_FUNCTIONS=.*|BATCH_COMBINATOR_FUNCTIONS=\"$$batches\"|" \
	    -e "s|^ANCHOR_STEM_TABLE=.*|ANCHOR_STEM_TABLE=\"$$stems\"|" \
	    -e "s|^FUNCTION_MODULES=.*|FUNCTION_MODULES=\"$$mods\"|" ${SCRIPT}; \
	rm -f ${SCRIPT}.mkbak; \
	for t in ${TESTS}; do \
	    sed -i.mkbak \
	        -e "s|^TERMINAL_FUNCTIONS=.*|TERMINAL_FUNCTIONS=\"$$terms\"|" \
	        -e "s|^COMBINATOR_FUNCTIONS=.*|COMBINATOR_FUNCTIONS=\"$$combs\"|" \
	        -e "s|^BATCH_COMBINATOR_FUNCTIONS=.*|BATCH_COMBINATOR_FUNCTIONS=\"$$batches\"|" \
	        -e "s|^ANCHOR_FUNCTIONS=.*|ANCHOR_FUNCTIONS=\"$$terms $$combs $$batches\"|" \
	        -e "s|^FUNCTION_MODULES=.*|FUNCTION_MODULES=\"$$mods\"|" "$$t"; \
	    rm -f "$$t.mkbak"; \
	done; \
	echo "metadata: $$(echo $$terms | wc -w | tr -d ' ') terminals," \
	    "$$(echo $$mods | wc -w | tr -d ' ') anchors -> ${SCRIPT} ${TESTS}"

check:
	@for f in ${SCRIPT} ${HARNESS} ${ALL_INCLUDES}; do sh -n "$$f" || exit 1; done; \
	echo "check: sh -n ok"

# --- tests -------------------------------------------------------------------
# make test          run all three suites (parallel, JOBS workers)
# make archtest / unittest / inttest   one suite
JOBS!=		sysctl -n hw.ncpu

.PHONY: test archtest unittest inttest

archtest:
	sh elebake-architecture-test.sh --maxprocs ${JOBS}

unittest:
	sh elebake-unit-test.sh --maxprocs ${JOBS}

inttest:
	sh elebake-integration-test.sh --maxprocs 3

test: archtest unittest inttest

# The manuals: docs/elebake.8 and docs/elvboot.8 are GENERATED from `help
# manual` of each harness against an EMPTY base (no database's pins colour
# them; prose from template/manual/<tool>/, commands from the help corpus,
# environment from the variable templates) -- pandoc is a contributor-only
# dependency, the generated pages are committed. GitHub Pages serves the
# HTML renderings (docs/ is the Pages source on the public repo; the index
# is the page of elebake). Regenerate after changing help blocks, templates
# or prose; commit the result.
MANTOOLS = elebake elvboot
MANMIN_elebake = 100
MANMIN_elvboot = 10
.PHONY: man man-html
man:
.for t in ${MANTOOLS}
	@env ELEBAKE_BASE="$$PWD/.man-root/db" ./${t}.sh help manual > docs/${t}.md.tmp
	@test $$(grep -c ^\*\* docs/${t}.md.tmp) -gt ${MANMIN_${t}} || { echo "man: ${t} help manual produced no command sections -- not overwriting docs/${t}.8" >&2; rm -f docs/${t}.md.tmp; exit 1; }
	@! grep -q 'CONTEXT_SCRIPT\|^# manual part' docs/${t}.md.tmp || { echo "man: ${t} help manual leaked batch or comment lines (a pin of the base coloured it) -- not overwriting docs/${t}.8" >&2; rm -f docs/${t}.md.tmp; exit 1; }
	pandoc -s -f markdown -t man -o docs/${t}.8 docs/${t}.md.tmp && rm -f docs/${t}.md.tmp
	@echo "man: docs/${t}.8 ($$(grep -c '^\.SS\|^\.SH' docs/${t}.8) sections)"
.endfor

man-html: man
.for t in ${MANTOOLS}
	mandoc -T html -O style=man.css docs/${t}.8 > docs/${t}.html
.endfor
	cp docs/elebake.html docs/index.html

# --- install ------------------------------------------------------------------
# FreeBSD conventions (bsd.own.mk): PREFIX is the install prefix (default
# /usr/local, needs root), DESTDIR a staging root prepended to every path,
# BINDIR and MANDIR the targets. A per-user install:
#
#   make PREFIX=${HOME} install        -> ~/bin/elebake, ~/bin/elvboot, ~/share/man/man8/elebake.8 and elvboot.8
#   make PREFIX=${HOME} RUNNER=binary install   -> the same, elebake runs in one process
#
# Both land on FreeBSD's defaults: ~/bin is on the login PATH and man(1)
# derives ~/share/man from it. The wrapper execs THIS checkout's
# elebake.sh -- a development install: include/ and template/ are read
# from here, `git pull` is the update. make uninstall removes both files.
PREFIX?=	/usr/local
DESTDIR?=
BINDIR?=	${PREFIX}/bin
MANDIR?=	${PREFIX}/share/man/man
WRAPPER=	${DESTDIR}${BINDIR}/elebake
HARNESS_WRAPPER=	${DESTDIR}${BINDIR}/elvboot
MANPAGE=	${DESTDIR}${MANDIR}8/elebake.8
HARNESS_MANPAGE=	${DESTDIR}${MANDIR}8/elvboot.8
# bash-completion loads <command> from here on the first Tab. A user
# install (PREFIX under $HOME) is not ${PREFIX}/share: bash-completion reads
# the user's completions from ~/.local/share/bash-completion/completions --
# and there the file is a symlink into this checkout, like the wrapper.
.if ${PREFIX:M${HOME}*} != ""
COMPLETIONDIR?=	${HOME}/.local/share/bash-completion/completions
.else
COMPLETIONDIR?=	${PREFIX}/share/bash-completion/completions
.endif
COMPLETION=	${DESTDIR}${COMPLETIONDIR}/elebake
HARNESS_COMPLETION=	${DESTDIR}${COMPLETIONDIR}/elvboot

.PHONY: install uninstall

# RUNNER selects what the installed 'elebake' runs:
#   process (default)  elebake.sh -- a process per emitted line, the batch
#                      ring, trace and log: the runner the test suites inspect
#   binary             elebake-binary.sh -- one process, the anchors as
#                      functions; it needs the database's environment cache,
#                      so before one exists (bootstrap, help without a
#                      database) the wrapper runs elebake.sh
RUNNER?=	process

install: docs/elebake.8 docs/elvboot.8
	@mkdir -p ${DESTDIR}${BINDIR} ${DESTDIR}${MANDIR}8
.if ${RUNNER} == binary
	@printf '#!/bin/sh\n# elebake wrapper (make install RUNNER=binary from %s)\n# one process for every command; before the database has its\n# environment cache (bootstrap, help without a database) the process runner\nif [ "$${ELEBAKE_BASE+set}" = set ] && [ -n "$$ELEBAKE_BASE" ]; then base=$$ELEBAKE_BASE; else base=$$HOME/.elebake/db; fi\nif [ -s "$$base/.env/local/ELEBAKE_CACHE_ENV_ARGS" ]; then\n\texec /bin/sh %s/elebake-binary.sh "$$base" "$$@"\nfi\nexec /bin/sh %s/elebake.sh "$$@"\n' \
	    '${.CURDIR}' '${.CURDIR}' '${.CURDIR}' > ${WRAPPER}.tmp
.else
	@printf '#!/bin/sh\n# elebake wrapper (make install from %s)\nexec /bin/sh %s/elebake.sh "$$@"\n' \
	    '${.CURDIR}' '${.CURDIR}' > ${WRAPPER}.tmp
.endif
	@install -m 0755 ${WRAPPER}.tmp ${WRAPPER} && rm -f ${WRAPPER}.tmp
	@printf '#!/bin/sh\n# elvboot wrapper (make install from %s)\nexec /bin/sh %s/elvboot.sh "$$@"\n' \
	    '${.CURDIR}' '${.CURDIR}' > ${HARNESS_WRAPPER}.tmp
	@install -m 0755 ${HARNESS_WRAPPER}.tmp ${HARNESS_WRAPPER} && rm -f ${HARNESS_WRAPPER}.tmp
	@install -m 0444 docs/elebake.8 ${MANPAGE}
	@install -m 0444 docs/elvboot.8 ${HARNESS_MANPAGE}
	@mkdir -p ${DESTDIR}${COMPLETIONDIR}
	@rm -f ${COMPLETION} && ln -s ${.CURDIR}/completion/elebake.bash ${COMPLETION}
	@rm -f ${HARNESS_COMPLETION} && ln -s ${.CURDIR}/completion/elvboot.bash ${HARNESS_COMPLETION}
	@echo "install: ${WRAPPER} -> ${.CURDIR} (RUNNER=${RUNNER})"
	@echo "install: ${HARNESS_WRAPPER} -> ${.CURDIR}/elvboot.sh"
	@echo "install: ${MANPAGE}, ${HARNESS_MANPAGE}"
	@echo "install: ${COMPLETION}, ${HARNESS_COMPLETION} (bash completion)"

uninstall:
	@rm -f ${WRAPPER} ${HARNESS_WRAPPER} ${MANPAGE} ${HARNESS_MANPAGE} ${COMPLETION} ${HARNESS_COMPLETION}
	@echo "uninstall: ${WRAPPER}, ${HARNESS_WRAPPER}, ${MANPAGE}, ${HARNESS_MANPAGE}, ${COMPLETION} and ${HARNESS_COMPLETION} removed"

# --- stage and package ----------------------------------------------------
# 'stage' lays this checkout out as the package has it: elebake.sh, its
# other names and elvboot.sh, include/ and template/ under ${PKGLIBDIR}, the
# wrappers elebake and elvboot in bin/, the manual page, the bash
# completion, the docs, and VERSION (the
# commit: from git in a checkout, from the substituted VERSION file in a
# git archive) -- NOT the development install above (which execs this
# checkout). The port (port/Makefile) calls 'stage' into its STAGEDIR.
# 'package' is the self-contained way: the +MANIFEST from the name and the
# commit count (0.0.<count> until a tag names a release), the plist from the
# staged tree, 'pkg create' into ${PKGDIR}.
PKGNAME=	elvboot
PKGVERSION!=	printf '0.0.%s' "$$(git rev-list --count HEAD 2>/dev/null || echo 0)"
PKGDIR?=	${.CURDIR}/pkg
PKGSTAGE?=	${.CURDIR}/pkgstage
PKGPREFIX?=	/usr/local
PKGLIBDIR=	${PKGPREFIX}/lib/elebake
PKGABI!=	pkg config ABI 2>/dev/null || echo unknown

PKGCOMMIT!=	git rev-parse --short HEAD 2>/dev/null || cat VERSION 2>/dev/null || echo unknown

.PHONY: stage package package-clean

stage: docs/elebake.8 docs/elvboot.8
	@mkdir -p ${PKGSTAGE}${PKGPREFIX}/bin ${PKGSTAGE}${PKGLIBDIR}/include ${PKGSTAGE}${PKGLIBDIR}/docs \
	    ${PKGSTAGE}${PKGPREFIX}/share/man/man8 ${PKGSTAGE}${PKGPREFIX}/share/bash-completion/completions \
	    ${PKGSTAGE}${PKGPREFIX}/share/doc/${PKGNAME}
	@install -m 0555 elebake.sh elebake-binary.sh elebake-compile.sh elebake-walkthrough.sh elvboot.sh ${PKGSTAGE}${PKGLIBDIR}/
	@printf '%s\n' '${PKGCOMMIT}' > ${PKGSTAGE}${PKGLIBDIR}/VERSION && chmod 0444 ${PKGSTAGE}${PKGLIBDIR}/VERSION
	@install -m 0444 include/*.sh ${PKGSTAGE}${PKGLIBDIR}/include/
	@cp -R template ${PKGSTAGE}${PKGLIBDIR}/
	@find ${PKGSTAGE}${PKGLIBDIR}/template -type f -exec chmod 0444 {} \; -o -type d -exec chmod 0755 {} \;
	@install -m 0444 docs/elebake.8 docs/elvboot.8 ${PKGSTAGE}${PKGPREFIX}/share/man/man8/
	@install -m 0444 completion/elebake.bash ${PKGSTAGE}${PKGPREFIX}/share/bash-completion/completions/elebake
	@install -m 0444 completion/elvboot.bash ${PKGSTAGE}${PKGPREFIX}/share/bash-completion/completions/elvboot
	@install -m 0444 README.md LICENSE docs/TUTORIAL.md docs/ARCHITECTURE.md docs/QUICKSTART.md ${PKGSTAGE}${PKGPREFIX}/share/doc/${PKGNAME}/
	@printf '#!/bin/sh\n# elebake -- the %s package: the tool under %s\nexec /bin/sh %s/elebake.sh "$$@"\n' \
	    '${PKGNAME}' '${PKGLIBDIR}' '${PKGLIBDIR}' > ${PKGSTAGE}${PKGPREFIX}/bin/elebake
	@chmod 0555 ${PKGSTAGE}${PKGPREFIX}/bin/elebake
	@printf '#!/bin/sh\n# elvboot -- the %s package: the report over the kept boots, under %s\nexec /bin/sh %s/elvboot.sh "$$@"\n' \
	    '${PKGNAME}' '${PKGLIBDIR}' '${PKGLIBDIR}' > ${PKGSTAGE}${PKGPREFIX}/bin/elvboot
	@chmod 0555 ${PKGSTAGE}${PKGPREFIX}/bin/elvboot

package: package-clean stage
	@mkdir -p ${PKGDIR}
	@printf 'name: "%s"\nversion: "%s"\norigin: "sysutils/%s"\ncomment: "elevated boot: the compiler of a verified-boot trust chain (elebake)"\n' \
	    '${PKGNAME}' '${PKGVERSION}' '${PKGNAME}' > ${PKGSTAGE}/+MANIFEST
	@printf 'desc: "elebake builds, signs, attests and deploys a FreeBSD loader that measures the platform it boots on, with the records that judge each boot. BSD-2-Clause."\n' >> ${PKGSTAGE}/+MANIFEST
	@printf 'maintainer: "dr.johannes.bruegmann@gmail.com"\nwww: "https://github.com/enk-ode/elvboot"\nprefix: "%s"\narch: "%s"\nlicenselogic: "single"\nlicenses: ["BSD2CLAUSE"]\ndeps: { gnupg: { origin: "security/gnupg", version: "0" } }\n' \
	    '${PKGPREFIX}' '${PKGABI}' >> ${PKGSTAGE}/+MANIFEST
	@(cd ${PKGSTAGE}${PKGPREFIX} && find . \( -type f -o -type l \) | sed 's|^\./||' | sort) > ${PKGSTAGE}/plist
	@pkg create -r ${PKGSTAGE} -M ${PKGSTAGE}/+MANIFEST -p ${PKGSTAGE}/plist -o ${PKGDIR}
	@echo "package: ${PKGDIR}/${PKGNAME}-${PKGVERSION}.pkg ($$(wc -l < ${PKGSTAGE}/plist | tr -d ' ') files)"

package-clean:
	@test ! -d ${PKGSTAGE} || chmod -R u+w ${PKGSTAGE}; rm -rf ${PKGSTAGE}
