# inventory-drop -- a member of a learned set moves between boots: take it out, relearn the set's digest

# When: an inventory claim (LoadedImages, AcpiTables, EfiVariables, PciDevices)
# fell and the records show one member with a changing digest -- a
# firmware volume whose data section moves, a volatile ACPI table. The
# set is what the owner took in; a moving member leaves it. The set's
# digest is a compiled baseline, so the drop is followed by
# baseline-relearn and a PCR round.

elebake stage inventory import <stage>           # the loader's records of the last boots into the stage
elebake stage inventory show <stage> images | grep " + " | grep -v same   # the members that moved (id, digests per boot)
elebake stage inventory drop <stage> images fv/5f59b483                    # one item out of the set
elebake stage site mk <stage>                    # the set without it
elebake stage make <stage>
elebake stage earlboot mk <stage> && elebake stage earlboot install <stage>
elebake stage elvbootd mk <stage> && elebake stage elvbootd install <stage>
elebake stage push <stage> b

# Boot: the claim still fails -- against the OLD digest baseline. This
# boot publishes the new one; continue with baseline-relearn for
# LOADER_TRUST_IMAGES_DIGEST (loader.trust.inventory.images.sha256), then
# pcr-learn. Two more boots.
