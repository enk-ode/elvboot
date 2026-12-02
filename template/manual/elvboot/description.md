# DESCRIPTION

**elvboot** is the owner's reading of what a machine under a verified
boot recorded about its own boots. The loader measures and decides, the
boot hooks (earlboot, elvbootd) keep one snapshot per boot in their state
directory; **elvboot** renders these snapshots as a Markdown report: one
line per boot, the fallen claims with the leaves behind them, the
witnesses' receipts, the chain that links each snapshot to the one
before, and the sources with their digests.

It is the second harness of **elebake**(8) and stands on the same
database and engine: the `ELEBAKE_*` variables name the database, the
pins and the templates of both. Its vocabulary is its own. Nothing here
builds, signs or deploys a stage; that is **elebake**.

Every **elvboot** command is a *generator*: it emits shell text
describing an action, and an *interpreter* the operator controls per
function decides whether that text is displayed or executed (see
ENVIRONMENT). The acts that read the hooks' state directory are root's
and are pinned to `sudo sh`; with `cat` in their place a command shows
what it would run.

The command reference below is generated from the tool's own help
corpus and is therefore always current; `elvboot help` renders the same
corpus in the terminal.
