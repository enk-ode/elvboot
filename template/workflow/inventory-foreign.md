# inventory-foreign -- an ACPI table or an EFI image added beside the learned sets: two claims count them

# When: the sets of acpi and images are learned and their claims are bound
# (tutorial 18). A set's digest runs over its members: a table or an image
# the firmware shows beside them moves it by nothing. An added SSDT is AML
# the kernel runs, an added driver or option ROM ran before the loader.
# AcpiForeign and ImagesForeign count the items that are neither in the set
# nor in any imported record (LOADER_TRUST_ACPI_KNOWN,
# LOADER_TRUST_IMAGES_KNOWN: what you saw and left out on purpose, PHAT,
# the loader itself). Both expect 0. In the gate inventory a fall taints
# the ledger like acpi and images do.
elebake stage inventory import <stage>           # the known lists are every identity of every imported record: import first
elebake expectation add acpi-foreign byte AcpiForeign 0
elebake expectation add images-foreign byte ImagesForeign 0
elebake claim add acpi-foreign measure_acpi_foreign diagnose_acpi_foreign - acpi-foreign
elebake claim add images-foreign measure_images_foreign diagnose_images_foreign - images-foreign
elebake gate claim add inventory acpi-foreign
elebake gate claim add inventory images-foreign
elebake stage site mk <stage>                    # the sets and the known lists into site.mk
elebake stage make <stage>
elebake stage earlboot mk <stage> && elebake stage earlboot install <stage>
elebake stage elvbootd mk <stage> && elebake stage elvbootd install <stage>
elebake stage push <stage> b

# Boot: both pass with count=0 (loader.trust.inventory.acpi.foreign,
# loader.trust.inventory.images.foreign). PcrBank fell with the new loader:
# pcr-learn.
#
# When one falls later: the leaf names the items. An item you brought
# yourself -- a dock's option ROM, a table after a setup change -- becomes
# known with the next record: stage inventory import, stage site mk,
# rebuild. An item nobody brought is a finding for the workbench, not for
# a relearn.
