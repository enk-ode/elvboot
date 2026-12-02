# WHAT THE REPORT READS

The state directory of the hooks (`ELEBAKE_STATE_DB`, `/var/db/elvboot`)
: written by earlboot and elvbootd at every boot and readable by root
only: `boots/` with one snapshot per kept boot, and the freeze mark
with the findings that set it.

The database of **elebake** (`~/.elebake/db`)
: read as the owner: the stage with its keys, loader, manifest,
requirements, baselines, witnesses and rescue. `report forensic` puts
this part first, so a third party reads what was expected before
reading what was observed.

A stage must exist in the database before any report over it; the hooks
must have kept at least one boot before a report has lines.
