# rebuild -- a new loader from a changed checkout or policy, then relearn the PCR bank

# When: the fork branch moved (recheckout), a policy, trigger, claim or
# gate changed (foundation.c), a baseline changed (site.mk). Anything that
# changes loader.efi changes PCR 4, so PcrBank falls once and is relearned.
# Replace <stage> and the medium letter with yours.

elebake stage recheckout <stage> elvboot-dev-15.1   # only when the branch moved
elebake stage trust <stage>                      # the fresh worktree has no trust anchor
elebake stage foundation check <stage>           # the bindings resolve (stage make renders foundation.c itself, first thing in the build)
elebake stage site mk <stage>                    # the baselines into site.mk (and the inventory sets)
elebake stage loaderconf mk <stage>              # loader.trust.conf from the kenv records -- after EVERY kenv change
elebake stage build kernel <stage>               # when the checkout moved: the kernel from the fork (ELEBAKE_KERNCONF set); then
elebake stage install kernel <stage>             # ... installkernel into the stage's boot tree -- without this line the medium keeps the old kernel and SoftPcr stays
elebake stage make <stage>                       # build, install, include, sign (include takes the kernel from destdir/boot)
elebake stage earlboot mk <stage> && elebake stage earlboot install <stage>    # the hooks carry the loader's digest:
elebake stage elvbootd mk <stage> && elebake stage elvbootd install <stage>    # regenerate after every make (install: never with sudo, the pins do it)
elebake stage push <stage> b                     # manifest, attest, tree onto the medium, loader onto the ESP
elebake stage kernel install <stage>             # when the kernel moved: the same kernel over /boot/kernel of the root (modules rc loads at run time), behind a boot environment pre-kernel-<UTC>; stage kernel rollback <be> brings the old root back

# Boot. Expected: kernellock reports PcrBank and, with unlock-fail bound,
# asks the unlock passphrase (the informed decision); everything else
# green. Then the PCR bank of the new loader becomes the expectation:

elebake stage kenv drop <stage> loader.trust.kernellock.pcr.expected
elebake stage kenv learn <stage> loader.trust.kernellock.pcr.expected loader.trust.kernellock.pcr.sha256
elebake stage loaderconf mk <stage>
elebake stage include <stage>                    # the conf into the boot tree, no rebuild
elebake stage push <stage> b

# Boot: silent but for the dialog (GELI passphrase, boot answer, the
# sentinel question). Then the other medium: clone it from this one and
# boot it once (PCR 5, the boot disk's GPT, is out of pcr.require, so
# both cards measure the same).
