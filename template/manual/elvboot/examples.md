# EXAMPLES

The report over every kept boot of a stage, the ten newest, and the
boots since a time (UTC, any prefix):

    elvboot report daily-v1 > report.md
    elvboot report last daily-v1 10
    elvboot report since daily-v1 2026-10-01

One boot in full, by its counter or by the stamp its snapshot begins
with:

    elvboot boot daily-v1 42
    elvboot boot daily-v1 20261012T15

The receipt lines of the witnesses, for paper and the public commit:

    elvboot witness daily-v1

The document for a third party, signed with the attest key of the
stage, and its verification:

    elvboot report forensic daily-v1 > report-20261014.md
    elvboot report sign daily-v1 report-20261014.md
    gpg --verify report-20261014.md.asc report-20261014.md

A fallen narrow gate freezes push and seal until the owner has read
the findings:

    elvboot freeze daily-v1
    elvboot freeze ack daily-v1

See what a command would run before it runs (the pin is set with
**elebake**):

    elebake setintp report_render cat
    elvboot report daily-v1
    elebake setintp report_render 'sudo sh'
