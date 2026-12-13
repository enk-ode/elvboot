# code-seal -- the code before the passphrase: a measure register, a sealed object, six digits the owner compares with a second device

# When: first provisioning of the code, and again -- the last block only --
# after every change of the loader (PCR 4 moved), of the firmware (PCR 0, 2,
# 7) or of a measured value the owner accepts (an inventory relearned, a
# claim added to a measured gate). The problem it answers: every gate
# compares its measurements in the loader, so a loader that is not the
# owner's says "all passed" and asks for the passphrase of the disk. The
# rule: the loader measures, the TPM judges. Every measurement of the gates
# before the dialog -- name and value, not the verdict -- goes into a PCR
# of its own; an object sealed to that PCR and to PCR 0, 2, 4, 7 (4: the
# firmware's measurement of the loader itself) holds the secret of a time
# code. The owner's loader on the owner's machine with the measurements of
# the sealed boot shows six digits; the second device shows the same.
# Anything else shows "no code", the reason and the fallen claims, and
# asks the unlock passphrase. Detection, not prevention: the disk is not
# sealed to the register, the recovery slot and the unlock passphrase work
# without the object.
# Assumed: the firmware below PCR 4 is honest; the second device is the
# owner's; the RTC is UTC. Whoever starts the owner's loader with the RTC
# set ahead reads the digits of that minute -- once per boot, counted by
# the anchors. The second device must support SHA256 time codes.
# Do it in a stage of its own (stage add <stage> <parent>): the policies
# below have new names, the parent's stay what they were -- the way back.

# --- the leafs (template/tbl/boot-leafs.tbl, gate-free) ---
elebake stage kenv add <stage> loader.trust.tpm.measure.pcr 12             # 8..15 (the others reset or belong to the DRTM), not the cap PCR, not in keyfile.pcrs, not in pcr.require
elebake stage kenv add <stage> loader.trust.tpm.code.pcrs 0,2,4,7,12       # must name the measure register
elebake stage kenv add <stage> loader.trust.tpm.code.handle 0x81010003     # a free persistent handle (stage tpm status)

# --- the triggers and the measured policies (the foundation is the database's: new names, the parent's policies stay) ---
elebake trigger add extend-always when_always extend_act
elebake trigger add code-always when_always code_act
elebake trigger add unlock-always when_always unlock_act                   # the TPM decides between quiet and loud, not when_fail
elebake policy add guard-bootlock-measured bootlock
elebake policy trigger add guard-bootlock-measured publish-always
elebake policy trigger add guard-bootlock-measured extend-always
elebake policy trigger add guard-bootlock-measured report-skipped
elebake policy add backstop-loaderlock-measured loaderlock
elebake policy trigger add backstop-loaderlock-measured publish-always
elebake policy trigger add backstop-loaderlock-measured extend-always
elebake policy add watch-inventory-measured inventory
elebake policy trigger add watch-inventory-measured publish-always
elebake policy trigger add watch-inventory-measured extend-always
elebake policy trigger add watch-inventory-measured report-skipped
elebake policy trigger add watch-inventory-measured taint-fail
elebake policy add watch-strict-measured strictwatch
elebake policy trigger add watch-strict-measured publish-always
elebake policy trigger add watch-strict-measured extend-always
elebake policy trigger add watch-strict-measured taint-fail
elebake policy add guard-kernellock-measured kernellock
elebake policy trigger add guard-kernellock-measured publish-always
elebake policy trigger add guard-kernellock-measured extend-always
elebake policy trigger add guard-kernellock-measured code-always           # the digits, or "no code" -- BEFORE the dialog
elebake policy trigger add guard-kernellock-measured unlock-always         # quiet when the TPM answered, else the unlock passphrase
elebake policy trigger add guard-kernellock-measured sentinel-always       # the dialog of the boot: the passphrase of the disk
elebake policy trigger add guard-kernellock-measured report-skipped
elebake policy trigger add guard-kernellock-measured record-always
elebake policy trigger add guard-kernellock-measured expire-always
elebake policy trigger add guard-kernellock-measured taint-fail

# --- the stage's phases: the measured policy in the place of the plain one ---
elebake stage phase policy drop <stage> PHASE_BOOT guard-bootlock
elebake stage phase policy insert <stage> PHASE_BOOT guard-bootlock-measured 1
elebake stage phase policy drop <stage> PHASE_LOADER backstop-loaderlock
elebake stage phase policy insert <stage> PHASE_LOADER backstop-loaderlock-measured 1
elebake stage phase policy drop <stage> PHASE_LOADER watch-inventory
elebake stage phase policy insert <stage> PHASE_LOADER watch-inventory-measured 2
elebake stage phase policy drop <stage> PHASE_LOADER watch-strict
elebake stage phase policy insert <stage> PHASE_LOADER watch-strict-measured 3
elebake stage phase policy drop <stage> PHASE_KERNEL guard-kernellock
elebake stage phase policy insert <stage> PHASE_KERNEL guard-kernellock-measured 1
elebake stage phase show <stage>                  # kernellock first in PHASE_KERNEL: everything measured stands before the dialog

# --- build, install, push (a forked stage has no worktree, no obj, no destdir: the first build is a whole one) ---
elebake stage checkout <stage> elvboot-dev-15.1   # the fork's own worktree, with code.c in it
elebake stage trust <stage>                      # the fresh worktree has no trust anchor
elebake stage foundation check <stage>           # extend_act and code_act resolve against this checkout's catalog
elebake stage foundation make <stage>
elebake stage site mk <stage>
elebake stage loaderconf mk <stage>
elebake stage build kernel <stage>               # destdir is empty: the kernel from the fork, then
elebake stage install kernel <stage>             # ... into the stage's boot tree (SoftPcr moves if the kernel did: relearn with the PCR bank)
elebake stage make <stage>
elebake stage earlboot mk <stage> && elebake stage earlboot install <stage>   # earlboot learns the sixth bit of the handover word
elebake stage elvbootd mk <stage> && elebake stage elvbootd install <stage>
elebake stage push <stage> b

# Boot 1 (cold): PCR 4 moved with the new loader -- PcrBank falls as after
# every rebuild. No object yet: "no code" with the reason, then the unlock
# passphrase by hand, the dialog as ever. pcr-learn. The loader published
# the bank the code will be held against (kenv loader.trust.tpm.code.bank).

# --- seal: after a boot whose measurements the owner accepts (repeat from here after every change) ---
# The acts of the code's role carry interpreter pins of their own: a database
# initialised before this version gets them with 'elebake environment init all'
# (the package's update step); without them an act prints its script.
elebake ram open
gpg --decrypt ~/.local/share/hkdf-tree/seed.gpg | hkdf-tree show --config ~/.config/hkdf-tree/inventory.yaml --entry enk-ode/<host>/boot-code-v1 | base64 -d > ~/.elebake/db/.ram/code.bin    # the time code's secret, 32 bytes: a new entry of the inventory
gpg --decrypt ~/.local/share/hkdf-tree/seed.gpg | hkdf-tree show --config ~/.config/hkdf-tree/inventory.yaml --entry enk-ode/<host>/tpm-hierarchy-v1 | base64 -d | hexdump -ve '1/1 "%02x"' > ~/.elebake/db/.ram/auth-hierarchy.hex
elebake stage tpm seal <stage> code ~/.elebake/db/.ram/code.bin
elebake stage tpm probe <stage> code ~/.elebake/db/.ram/code.bin     # policy-code-ok, then 'code NNN NNN' of this half minute
elebake stage tpm enroll <stage> ~/.elebake/db/.ram/code.bin         # once: the otpauth URI for the second device; it must show the probe's digits
elebake stage tpm clean
elebake ram close

# Boot 2 (cold): "kernellock: code NNN NNN (..s, then NNN NNN)" before the
# passphrase of the disk -- compare with the second device, then type. No
# unlock passphrase: the TPM answered. A boot that shows "no code" where
# nothing was changed is the finding this workflow exists for: do not type
# the passphrase of the disk; read the reason and the fallen claims.
# The other card: the same loader and the same measurements give the same
# code; a card whose measurements differ (LoadOrigin of another partition)
# shows "no code" and asks the unlock passphrase -- a boot from the
# reserve is a deviation the owner acknowledges.
# Not sealed here: the disk (keyfile.pcrs stays 0,2,7), the recovery slot,
# the owner's and the duress object -- none of them knows the register.
