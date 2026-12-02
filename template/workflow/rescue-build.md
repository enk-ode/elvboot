# rescue-build -- the rescue system: a boot environment on the production pool, described by a meta package, built in phases, sent to every card

# When: first provisioning of the rescue system, or a rebuild from the
# description on a second machine. The rescue root is ONE dataset on the
# production pool (zroot/ROOT/rescue: mountpoint /, canmount noauto -- a boot
# environment bectl sees), built here in phases by 'stage rescue build'
# (package install, kernel mirror, config mirror, local write, user
# mirror, transient write, patch apply, baseline), snapshotted here, and sent to a GELI
# partition of every boot medium (the card) by zfs send. The rescue is
# FINISHED, not a kit: the databases are built INTO the image by the
# recorded patches -- a patch is a script, a user and a resource directory
# $ELEBAKE_BASE/.resource/<name>/ the owner fills beforehand (here: the
# export pair of each database and the signer's public key); the patches
# run INSIDE the root (a one-shot jail on it, the resources hung in
# read-only), the shipped patch scripts call the IMAGE's own tool as the
# user, and import makes the database when there is none. The stage records the description
# only; the repository is built, what a card holds is read from the card.
# Replace <stage>, the medium letter, the paths and the names with yours.

elebake stage rescue dataset add <stage> zroot/ROOT/rescue   # the rescue root, a boot environment
elebake stage rescue pool add <stage> zcard                  # the pool every card carries
elebake stage rescue package add <stage> <host>-rescue      # the meta package that describes the system
elebake stage rescue keyfile add <stage> /boot/keys/zroot.key   # the cards open with the passphrase AND this
elebake stage rescue source add <stage> elvboot /home/<user>/git/elvboot        # 'make package' there
elebake stage rescue source add <stage> vpn-switch /home/<user>/git/vpn-switch
elebake stage rescue tools add <stage> elvboot               # the dependencies of the meta package ...
elebake stage rescue tools add <stage> vpn-switch
elebake stage rescue tools add <stage> tpm2-tools            # ... one package per line (pkg prime-list is a start)
elebake stage rescue tools add <stage> gnupg
elebake stage rescue tools add <stage> xorg-server
elebake stage rescue tools add <stage> wmx
elebake stage rescue config add <stage> /etc/rc.conf         # the network 1:1 ...
elebake stage rescue config add <stage> /etc/pf.conf
elebake stage rescue config add <stage> /etc/wpa_supplicant.conf
elebake stage rescue config add <stage> /var/unbound
elebake stage rescue config add <stage> /etc/ssh             # ... the host keys too: the same identity. NEVER seed.gpg: the card carries revocable secrets only, the seed stays on zroot
elebake stage rescue config add <stage> /usr/local/etc/cups
elebake stage rescue local add <stage> 'sshd_enable="NO"'    # what the rescue keeps different (rc.conf.local)
elebake stage rescue local add <stage> 'kldxref_enable="NO"'  # /boot stays read-only: no linker.hints at boot
elebake stage rescue local add <stage> 'entropy_file="NO"'    # the root stays read-only: no seed file at /entropy ...
elebake stage rescue local add <stage> 'entropy_boot_file="NO"'  # ... nor at /boot/entropy (the hardware sources feed the pool)
elebake stage rescue local add <stage> 'root_rw_mount="NO"'   # the card's pool is imported read-only (the loader's divert sets vfs.zfs.rootpool_readonly): rc must not remount / read-write
elebake stage rescue user add <stage> <user>                    # read from this machine's passwd; the hash follows at mirror
elebake stage rescue user add <stage> root                   # root's password only
elebake stage rescue transient add <stage> /home             # the rescue is transient: these get a memory layer at boot ...
elebake stage rescue transient add <stage> /etc
elebake stage rescue transient add <stage> /var              # ... (rc.d rescue_union, tmpmfs; the root itself is read-only on the card)
elebake stage rescue transient add <stage> /root             # root's home, the shell history
elebake stage rescue transient add <stage> /usr/local/etc    # cupsd rewrites printers.conf there
elebake stage rescue transient add <stage> /usr/local/var    # the run state of cups, dbus, pcscd
elebake stage rescue transient add <stage> /compat/linux/tmp # the Linuxolator's tmp
elebake stage rescue patch add <stage> elvboot /usr/local/lib/elebake/template/rescue/elvboot-import-db-patch.sh <user>           # the databases, built into the image as <user> by the image's own tools (the script paths are paths IN the image: the template tree of each tool's package) ...
elebake stage rescue patch add <stage> vpn-switch /usr/local/lib/vpn-switch/template/rescue/vpn-switch-import-db-patch.sh <user>  # ... from the pairs under ~/.elebake/db/.resource/<name>/
elebake stage rescue card add <stage> b da1p3                # the medium's rescue partition (stage device b first)
elebake stage rescue show <stage>

elebake export redacted ~/.elebake/db/.resource/elvboot/dump.sh ~/.elebake/db/.resource/elvboot/bundle.tar.gz        # the pair the elvboot patch takes (redacted: no marker values, no site.mk baselines -- the rescue learns them on the machine)
vpn-switch export full ~/.elebake/db/.resource/vpn-switch/dump.sh ~/.elebake/db/.resource/vpn-switch/bundle.tar.gz   # the pair the vpn-switch patch takes (full: the configurations travel)
gpg --export --armor <keyid> > ~/.elebake/db/.resource/elvboot/signer.asc                                 # the signer's PUBLIC key: the scripts seed the user's keyring in the image with it ...
gpg --export --armor <keyid> > ~/.elebake/db/.resource/vpn-switch/signer.asc                              # ... (the image has no keyring of yours; the rescue keeps the public key)
elebake stage rescue dataset make <stage>                    # zfs create, one dataset
elebake stage rescue dataset open <stage>                    # mounted for editing under $ELEBAKE_ROOT/mnt/<stage>-rescue
elebake stage rescue tool package <stage> elvboot            # the two tools as packages into the stage's repository
elebake stage rescue tool package <stage> vpn-switch
elebake stage rescue package build <stage>                   # +MANIFEST rendered, pkg create, pkg repo
elebake stage rescue build <stage>                           # package install, kernel mirror, config mirror, local write, user mirror, transient write, patch apply, baseline (minutes; the baseline signs)
elebake stage rescue baseline <stage>                        # the token's PIN comes at the very end of the long run: when pinentry timed out, this line signs the baseline alone (the snapshot refuses an unsigned one)
elebake stage rescue dataset close <stage>
elebake stage rescue snapshot <stage>                        # <dataset>@<stage>-<stamp>, recorded -- the image the baseline describes

elebake stage rescue passphrase <stage>                      # the rescue passphrase (hidden, twice) -> .ram/auth-rescue.txt; opens the RAM disk
elebake stage rescue card init <stage> b                     # ONCE per card: geli (passphrase + key file), zeros, pool with ROOT, exported (minutes)
elebake stage rescue push <stage> b                          # the whole root the first time, bootfs set, root read-only, verified by snapshot GUID
elebake stage rescue verify <stage> b                        # GUID, read-only, and the tree against the signed baseline (nothing missing, changed or unlisted)
elebake ram close                                         # the passphrase file wiped, the RAM disk gone
elebake stage rescue status <stage>

# The second card: stage rescue card add <stage> a da1p3, card init a, push a.
# After a change: workflow rescue-refresh. After a rotation of zroot.key:
# stage rescue card rekey <stage> <medium> <old key file>. What the rescue
# boot needs from the loader (the leaf naming the rescue root, the deliberate
# divert) is the loader's side and stays in its own workflow.
