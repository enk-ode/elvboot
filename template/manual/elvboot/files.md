# FILES

`/var/db/elvboot/boots/`
:   the snapshots the hooks kept, one per boot (root's; `ELEBAKE_STATE_DB` names the directory)

`/var/db/elvboot/freeze`
:   the freeze mark: one line per finding that set it (`elvboot freeze`, `elvboot freeze ack`)

`/var/db/elvboot/acknowledged`
:   the journal of acknowledged findings, each with the time of its acknowledgement; the report lists them

`~/.elebake/db`
:   the active database of **elebake** (symlink); `stage/<stage>/` below it is the stage a report names

`~/.elebake/<name>/.env/{local,default}/`
:   the layered variable store with the interpreter pins of the acts

`~/.elebake/<name>/.log/YYYY-MM-DD/`
:   per-invocation traces
