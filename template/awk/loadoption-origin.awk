# loadoption-origin.awk -- the GPT partition an EFI_LOAD_OPTION loads from, as
# the canonical lower-case GUID text (the form of gpart's rawuuid and of the
# loader's LoadOrigin).
#
#   od -An -tu1 <Boot#### variable> | awk -f $ELEBAKE_TEMPLATE_DIR/awk/loadoption-origin.awk
#
# The load option: Attributes (4), FilePathListLength (2, little endian), the
# Description as UTF-16 up to a double zero, the file path list of that
# length. The list is walked node by node (type, subtype, length of 2 bytes
# little endian) up to the end of the first device path (type 0x7f, subtype
# 0xff); the first Hard Drive node (type 4, subtype 1, 42 bytes) whose
# signature type is 2 (GUID) names the partition: its 16 signature bytes,
# the first three fields little endian, the rest as they are. Prints the
# text, exits 1 when the header does not parse or no such node is there.
# Nothing changes.
{ for (i = 1; i <= NF; i++) v[n++] = $i }
END {
	if (n <= 8) exit 1
	fplen = v[4] + v[5] * 256
	desc = -1
	for (k = 6; k + 1 < n; k += 2) if (v[k] == 0 && v[k+1] == 0) { desc = k + 2 - 6; break }
	if (desc < 0) exit 1
	p = 6 + desc
	end = p + fplen
	if (end > n) exit 1
	while (p + 4 <= end) {
		len = v[p+2] + v[p+3] * 256
		if (len < 4 || p + len > end) exit 1
		if (v[p] == 127 && v[p+1] == 255) exit 1
		if (v[p] == 4 && v[p+1] == 1 && len == 42 && v[p+41] == 2) {
			s = p + 24
			printf "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x\n", \
			    v[s+3], v[s+2], v[s+1], v[s], v[s+5], v[s+4], v[s+7], v[s+6], \
			    v[s+8], v[s+9], v[s+10], v[s+11], v[s+12], v[s+13], v[s+14], v[s+15]
			exit 0
		}
		p += len
	}
	exit 1
}
