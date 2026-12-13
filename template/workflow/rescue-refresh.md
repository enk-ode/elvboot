# rescue-refresh -- the rescue root changed (a tool, a mirrored file, a database): build again, snapshot, send the increment

# When: after every change to the rescue root -- a package added to the
# tool list, a mirrored path that moved, a user, and always after a change
# to a database (the image carries the databases: an old pair in the
# resource directory builds an old database into it). The meta package is
# rebuilt (its version is the next export serial) and 'stage rescue build'
# runs its phases again -- pkg upgrades what changed, the mirrors are
# copied anew, the patches import the current pairs, the baseline is signed
# again; the card receives only what changed since its last receipt (zfs
# send -I), and the snapshot GUID on the card proves the arrival.

elebake export redacted ~/.elebake/db/.resource/elvboot/dump.sh ~/.elebake/db/.resource/elvboot/bundle.tar.gz        # the current pairs (serial + 1) ...
vpn-switch export full ~/.elebake/db/.resource/vpn-switch/dump.sh ~/.elebake/db/.resource/vpn-switch/bundle.tar.gz   # ... the patches import them (signer.asc stays from the build)
elebake stage rescue dataset open <stage>
elebake stage rescue tool package <stage> elvboot            # when a tool's checkout moved on
elebake stage rescue tool package <stage> vpn-switch
elebake stage rescue package build <stage>                   # the meta package of the next serial
elebake stage rescue build <stage>                           # package install, kernel mirror (the stage's kernel, the one the medium boots), config mirror, local write, user mirror, transient write, patch apply, baseline
elebake stage rescue baseline <stage>                        # the token's PIN comes at the very end of the long run: when pinentry timed out, this line signs the baseline alone
elebake stage rescue dataset close <stage>
elebake stage rescue snapshot <stage>

# One card at a time, and a boot between them: the card that is not in the
# slot keeps the state the machine last booted from. A card whose push or
# whose loader went wrong leaves the other as the way back; both written in
# one go leave none. The lines below are the round for ONE card (<medium>:
# a or b, the one in the slot); then a cold boot from it, then the same
# lines for the other card.
#
# Old snapshots: the card needs the snapshot of its last receipt and the
# new one, nothing older. Drop the older ones on the machine before the
# push: the stream is sent with -R and received with -F, which takes from
# the card what the machine no longer has -- the room the increment needs.
# The recorded snapshot and a card's receipt are refused.
elebake stage rescue status <stage>                          # the snapshots the machine holds, the recorded one and the receipts
elebake stage rescue snapshot drop <stage> <snapshot>        # one line per old snapshot (the part after the @)
elebake stage rescue passphrase <stage>
elebake stage rescue card zero <stage> <medium>              # once per card, and after every card-grow: sectors without a valid HMAC get zeros (the kernel logs 'Failed to authenticate' for each until then)
elebake stage rescue push <stage> <medium>                   # the increment since the card's receipt
elebake stage rescue verify <stage> <medium>                 # the tree on the card against the signed baseline (long; sudo asks again for the close: a prompt left unanswered leaves the card open -- 'stage rescue card close')
elebake stage rescue show <stage>                            # the cards' receipts
# Every rescue push moves the card's labels and its table: the witnesses anew --
# the receipts, the conf, the anchor in the TPM (the owner's passphrase: the file
# auth-hierarchy.hex on the RAM disk, written as in workflow tpm-seal), the conf
# onto the card. The push is in the signed manifest, no rebuild.
elebake stage witness measure <stage>
elebake stage witness conf <stage>
elebake stage witness anchor <stage>
elebake ram close
elebake stage loaderconf mk <stage>
elebake stage include <stage>
elvboot freeze <stage>                                        # a mark there: 'elvboot freeze ack <stage>' before the push
elebake stage push <stage> <medium>
elebake stage witness show <stage>                            # the receipt lines: paper and the public commit
# Cold boot from <medium> (shutdown -p, power on). The other card was the
# last one booted: the gates that watch the medium report the change once.
# All gates pass: the other card into the slot, the lines from 'stage rescue
# passphrase' again for it. The anchor is one for all witnesses: after the
# second card's round the conf goes onto the first card once more
# (stage push <stage> <first medium>), or its table is the older one.
