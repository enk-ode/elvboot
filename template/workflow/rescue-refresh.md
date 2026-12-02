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

elebake stage rescue passphrase <stage>
elebake stage rescue push <stage> b                          # the increment since the card's receipt
elebake stage rescue push <stage> a
elebake stage rescue verify <stage> b
elebake ram close
elebake stage rescue show <stage>                            # the cards' receipts
# Every rescue push moves the card's labels and its table: the witnesses anew --
# the receipts, the conf, the anchor in the TPM (the owner's passphrase), the conf
# onto both cards (workflow witness-learn). The push is in the signed manifest, no rebuild.
elebake stage witness measure <stage>
elebake stage witness conf <stage>
elebake ram open
elebake stage witness anchor <stage>
elebake ram close
elebake stage loaderconf mk <stage>
elebake stage include <stage>
elebake stage push <stage> b
elebake stage push <stage> a                                  # the other card in the slot
elebake stage witness show <stage>                            # the receipt lines: paper and the public commit
