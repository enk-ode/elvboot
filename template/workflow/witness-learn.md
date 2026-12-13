# witness-learn -- the integrity witnesses of zcard and zempty: record, measure, build the loader with the baseline, bind the claims, keep the hash outside

# When: after a rollout of the rescue card or of the quarantine container
# (a new image pushed, zempty filled anew). A witness is a GELI container the
# loader reads but never opens: the hash of its four ZFS vdev labels and its
# GELI metadata sector in the ciphertext changes with every transaction group
# written into it -- so it says whether anything was written since the
# rollout, without a key. Prerequisite: after the rollout the pool is never
# imported read-write again (the probe below shows whether a rescue boot
# does; until the import is read-only the witness of the card is worthless).
elebake stage witness add <stage> zcard-b da1p3                # the card b; card a in the slot: zcard-a da1p3 -- its own witness, told apart by the medium of its first receipt (the sha256 of its GELI metadata sector: the cards are dd clones with one GPT uuid), measure and check skip the card that is not in the slot
elebake stage witness add <stage> zempty nda1p1
elebake stage witness measure <stage>                           # root: per witness the labels receipt (UTC, uuid, medium, digest) and the table receipt (<name>.gpt: the GPT of its disk), the containers closed
elebake stage witness show <stage>                              # the receipt lines: on paper beside the rescue passphrase, and into the public commit (the one witness outside the machine)
elebake expectation add witness-labels byte WitnessLabels 1
elebake expectation add witness-present byte WitnessPresent 1
elebake claim add witness-labels measure_witness_labels diagnose_witness witness.state witness-labels
elebake claim add witness-present measure_witness_present - - witness-present
elebake gate claim add inventory witness-labels                  # the labels of every witness present match their receipts
elebake expectation add witness-tables byte WitnessTables 1
elebake claim add witness-tables measure_witness_tables diagnose_witness_tables witness.tables witness-tables
elebake gate claim add inventory witness-tables                  # the partition table of every present witness's disk matches its .gpt receipt (the cards differ in size: each its own witness, not a term in PartitionTables)
elebake stage kenv add <stage> loader.trust.inventory.witness.slot zcard-a,zcard-b   # the witnesses that share one slot
elebake expectation add witness-slot byte WitnessSlot 1
elebake claim add witness-slot measure_witness_slot - - witness-slot
elebake gate claim add inventory witness-slot                    # at least one card the conf knows is in the slot
# WitnessPresent (every listed witness present) stays unbound while one slot serves two cards: one is always absent, and the absent card is its own state -- witness.state names it. Bind it on a machine with a slot per card.
elebake stage make <stage>                                      # the claims into the loader, once
elebake stage earlboot mk <stage> && elebake stage earlboot install <stage>    # the hooks carry the loader's digest: after every make
elebake stage elvbootd mk <stage> && elebake stage elvbootd install <stage>
elebake stage witness conf <stage>                              # the receipts as kenv records: loader.trust.inventory.witnesses, .witness.<name>.guid/medium/digest
elebake stage loaderconf mk <stage>
elebake stage include <stage>
elebake stage push <stage> b
# The third witness, the anchor in the TPM: an NV index holds sha256 over
# the table "<name>:<medium>:<digest>" of the conf, written by the owner
# under PolicyPCR of the production AND PolicySecret over the owner
# hierarchy (its password comes from the seed and is never on the running
# machine; the index's own auth value stays empty, so the loader reads it
# with the empty password) -- root on the running machine cannot move it, a conf
# rewritten on a medium by whoever holds the signing key carries a table the
# index does not. The loader reads it (WitnessAnchor: match, differ; absent
# without TPM, index or witnesses -- a rescue on another board never fails
# here), elvbootd reads it again at STARTUP (witness_anchor_act). Once:
elebake stage kenv add <stage> loader.trust.tpm.witness.nv 0x01c10e26
elebake expectation add witness-anchor byte WitnessAnchor 1
elebake claim add witness-anchor measure_witness_anchor diagnose_witness_anchor witness.anchor witness-anchor
elebake gate claim add inventory witness-anchor                  # the claim into the loader: stage make once more (foundation.c), then the hooks
elebake trigger add witness-anchor-always when_always witness_anchor_act
elebake policy trigger add runtime-watch witness-anchor-always
# After every stage witness conf (a rollout moved a receipt): the anchor
# anew -- root, the RAM disk open with the hierarchy password on it
# (workflow tpm-seal: the gpg line into auth-hierarchy.hex).
elebake ram open
elebake stage witness anchor <stage>
elebake ram close
elebake stage witness show <stage>                              # the anchor line (UTC, digest) beside the receipts
# Boot: WitnessLabels passes; the kenv leaf
# loader.trust.inventory.witness.state names each witness with match, differ
# or absent. PcrBank falls once (new loader): pcr-learn.
# Every later rollout of a card (a rescue push moves its labels) is:
#   stage witness measure, stage witness conf, stage loaderconf mk, stage
#   include, stage push -- the conf is in the signed manifest, no rebuild.
# Probe (once per card, before trusting the card's witness): boot the rescue
# from the card, come back, compare -- a CHANGED card means the rescue boot
# imported the pool read-write.
elebake stage witness check <stage>
# The whole-card receipt (minutes per card): the witness's partition from
# its first sector to its last and the free space after the last partition
# of its disk -- a byte written into the container or behind the partitions
# since the rollout shows here. The ESP and the boot pool partition are not
# in it (the loader appends to the ESP at every boot); the partition table
# has its own receipt. The loader never reads it; the report and the owner
# on suspicion do. Take it with the labels at every rollout.
elebake stage witness measure full <stage>
elebake stage witness check full <stage>
