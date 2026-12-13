# inventory-identity.awk -- the lines that are an identity as the loader lists them.
#
#   ... | awk -f $ELEBAKE_TEMPLATE_DIR/awk/inventory-identity.awk
#
# Input: one candidate per line. Output: the lines of the form <a>/<b>,
# both of letters, digits, _ . and -, with the ordinal ~<n> (from 2 on in
# the loader's lists; any number without a leading zero here) behind an
# identity the firmware shows more than once. The loader writes every
# identity in this alphabet (item_char in measure_platform.c). A boot
# record is a file the running system writes: whatever else a line of it
# holds reaches neither a set nor a site.mk line. The one definition of
# the form -- stage inventory entry valid and stage inventory known line
# both read it.
/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(~[1-9][0-9]*)?$/
