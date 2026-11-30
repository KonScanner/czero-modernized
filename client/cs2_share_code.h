/* CS2 crosshair share code: "CS" + 44 base 57 characters = 32 bytes.
 * The layout comes from github.com/akiver/csgo-sharecode (MIT), format cs2-v1.
 * The first character is the least significant digit; byte 0 is the most significant byte.
 * Byte 0 = checksum of bytes 1 to 31. Multi-byte fields are little-endian.
 */
#define SHARE_BYTES 32
#define SHARE_CHARS 44

static const char g_shareAlphabet[] = "ABCDEFGHJKLMNOPQRSTUVWXYZabcdefhijkmnopqrstuvwxyz23456789";

static int share_digit(char c)
{
	for (int i = 0; i < 57; i++)
		if (g_shareAlphabet[i] == c)
			return i;
	return -1;
}

/* Returns 1 for a valid version 1 code. Spaces and line ends around the code are accepted. */
static int share_decode(const char *code, unsigned char *bytes)
{
	while (*code == ' ' || *code == '\t' || *code == '\r' || *code == '\n')
		code++;
	if (code[0] != 'C' || code[1] != 'S')
		return 0;
	code += 2;
	int len = 0;
	while (code[len] && code[len] != ' ' && code[len] != '\t' && code[len] != '\r' && code[len] != '\n')
		len++;
	if (len != SHARE_CHARS)
		return 0;

	for (int i = 0; i < SHARE_BYTES; i++)
		bytes[i] = 0;
	for (int c = SHARE_CHARS - 1; c >= 0; c--) {
		int carry = share_digit(code[c]);
		if (carry < 0)
			return 0;
		for (int i = SHARE_BYTES - 1; i >= 0; i--) {
			int v = bytes[i] * 57 + carry;
			bytes[i] = (unsigned char)(v & 255);
			carry = v >> 8;
		}
		if (carry)
			return 0;
	}

	int sum = 0;
	for (int i = 1; i < SHARE_BYTES; i++)
		sum += bytes[i];
	return bytes[0] == (sum & 255) && bytes[1] == 1 && (bytes[2] | bytes[3]);
}

/* Writes the checksum into bytes[0], and "CS" + 44 characters + 0 into out. */
static void share_encode(unsigned char *bytes, char *out)
{
	int sum = 0;
	for (int i = 1; i < SHARE_BYTES; i++)
		sum += bytes[i];
	bytes[0] = (unsigned char)(sum & 255);

	unsigned char work[SHARE_BYTES];
	for (int i = 0; i < SHARE_BYTES; i++)
		work[i] = bytes[i];
	out[0] = 'C';
	out[1] = 'S';
	for (int c = 0; c < SHARE_CHARS; c++) {
		int rem = 0;
		for (int i = 0; i < SHARE_BYTES; i++) {
			int v = (rem << 8) | work[i];
			work[i] = (unsigned char)(v / 57);
			rem = v % 57;
		}
		out[2 + c] = g_shareAlphabet[rem];
	}
	out[2 + SHARE_CHARS] = 0;
}
