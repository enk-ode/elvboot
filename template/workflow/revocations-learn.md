# revocations-learn -- dbx, the revocation list: bind its digest once, relearn it after a revocation update

# When, the first part (once): the key digest stops at db. A dbx put back
# to an older one admits revoked loaders again and moves no key claim.
# Revocations is the sha256 over dbx; its expectation is a kenv record,
# so a revocation update is relearned without a build. A key expectation
# is read from loader.trust.conf: the claim belongs in a gate of
# PHASE_KERNEL -- here kernellock, beside pcr. Where the PCR bank is
# claimed, PCR 7 moves with dbx too; this claim names the cause, and it
# holds on a machine without a TPM. If d719b2cb/dbx is a member of the
# efivars set, take it out first (inventory-drop): the set's digest is
# compiled, with dbx in it an update still costs a build.
elebake expectation add revocations-expected key Revocations revocations.expected
elebake claim add revocations measure_revocations diagnose_revocations revocations.sha256 revocations-expected
elebake gate claim add kernellock revocations
elebake stage foundation check <stage>
elebake stage make <stage>                       # a claim is code: foundation.c, a new loader
elebake stage earlboot mk <stage> && elebake stage earlboot install <stage>
elebake stage elvbootd mk <stage> && elebake stage elvbootd install <stage>
elebake stage push <stage> b

# Boot: Revocations is skipped, no record names its value yet;
# loader.trust.kernellock.revocations.sha256 and revocations.bytes are
# published. Now the second part without its drop line, then pcr-learn
# (the new loader moved PCR 4).

# When, the second part: Revocations failed on a boot you understand --
# you or a firmware update wrote a new dbx, revocations.bytes grew. A dbx
# that shrank or is gone (none) is the rollback: nothing is typed, the
# machine goes to the workbench.
sudo kenv | grep "loader.trust.kernellock.revocations"   # this boot's sha256 and bytes
elebake stage kenv drop <stage> loader.trust.kernellock.revocations.expected   # records are immutable: drop first
elebake stage kenv learn <stage> loader.trust.kernellock.revocations.expected loader.trust.kernellock.revocations.sha256
elebake stage loaderconf mk <stage>              # the new expectation into loader.trust.conf
elebake stage include <stage>                    # the conf into the boot tree
elebake stage push <stage> b                     # no rebuild: the loader is unchanged

# Boot: Revocations passes. PcrBank fell with the same dbx update when
# PCR 7 is in loader.trust.pcr.require: pcr-learn.
