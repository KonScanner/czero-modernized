/* ---------- CS2 radar ----------
 *
 * The wrapper draws a CS2-style radar in the top left corner, in place of
 * the stock radar. cs2_crosshair.c includes this file.
 *
 * Data (made by tools/gen_radar.py from the BSP and the bot nav mesh):
 *   radar/<map>.rad   header, markers (bomb site letters, rescue zones) and
 *                     one zlib RGBA picture (premultiplied alpha) for each
 *                     level of the map;
 *   radar/icons.rad   the icon atlas (radar_icons.svg).
 * A map with no file keeps the stock radar.
 *
 * Levels: a map with floors above each other has more than one picture.
 * The radar shows the level of your feet (with 16 units of hysteresis at
 * the split height). A player on another level gets an up or down mark.
 *
 * Drawing: OpenGL from libGL.so.1 (the engine already has it loaded), in
 * HUD_Redraw. The code saves and restores the GL state that it changes,
 * and the bound texture (the engine keeps a copy of that value).
 *
 * Player data: the messages TeamInfo, ScoreAttrib, DeathMsg, Radar (team
 * mates, and spotted enemies from radar_spot.amxx), BombDrop, BombPickup,
 * HostagePos and HostageK; and the entity of each player that the client
 * has in this frame.
 *
 * Cvars (CS2 names and meanings; the defaults are your CS2 settings):
 *   cs2_radar                        1      0 = the stock radar
 *   cl_radar_scale                   0.3    0.25 = the full map, 1 = near
 *   cl_hud_radar_scale               1      size on the screen
 *   cl_radar_rotate                  1      the view direction is up
 *   cl_radar_always_centered         0      0 = keep the map in the radar
 *   cl_hud_radar_background_alpha    0.627
 *   cl_hud_radar_map_additive        1
 *   cl_radar_icon_scale_min          0.6
 *   cl_radar_square_with_scoreboard  1      with TAB: the full map, north up
 */

extern void *malloc(unsigned long size);
extern void free(void *ptr);
extern unsigned long fread(void *ptr, unsigned long size, unsigned long count, void *stream);
extern int fseek(void *stream, long offset, int whence);
extern long ftell(void *stream);
extern char *strstr(const char *text, const char *part);
extern int memcmp(const void *a, const void *b, unsigned long size);

#define RADAR_DIR          "czero/addons/cs2_crosshair/radar/"
#define RADAR_MAX_LEVELS   4
#define RADAR_MAX_MARKERS  16
#define RADAR_MAX_SIZE     4096
#define RADAR_PLAYERS      33
#define RADAR_HOSTAGES     24
#define RADAR_SIZE         0.245f   /* panel size, part of the screen height, at scale 1 */
#define RADAR_VIEW         0.28f    /* map part across the panel = RADAR_VIEW / cl_radar_scale */
#define RADAR_ICON         0.11f    /* player icon size, part of the panel size */
#define RADAR_LEVEL_HYST   16.0f
#define RADAR_MSG_HOLD     4.0f     /* a Radar position is valid this long */
#define ENEMY_FADE         2.0f     /* a spotted enemy fades out in this time */
#define PI_F               3.14159265f

#define ENG_CLIENTCMD      0x50
#define ENG_GETMAXCLIENTS  0x90
#define ENG_GETLOCALPLAYER 0xcc
#define ENG_GETENTITY      0xd4
#define ENG_GETLEVELNAME   0x128
#define ENT_INDEX          0x0
#define ENT_MESSAGENUM     0x2bc   /* curstate.messagenum */
#define ENT_ORIGIN         0xb48
#define ENT_ANGLES         0xb54

typedef int (*clientcmd_fn)(const char *text);
typedef int (*maxclients_fn)(void);
typedef void *(*getentity_fn)(int index);
typedef void *(*localplayer_fn)(void);
typedef const char *(*levelname_fn)(void);
typedef int (*uncompress_fn)(unsigned char *dest, unsigned long *destLen, const unsigned char *src,
	unsigned long srcLen);

/* ---------- OpenGL ---------- */

typedef unsigned int GLenum;
typedef unsigned int GLuint;
typedef unsigned int GLbitfield;
typedef int GLint;
typedef int GLsizei;
typedef float GLfloat;
typedef double GLdouble;

#define GL_TRIANGLE_FAN          0x0006
#define GL_QUADS                 0x0007
#define GL_CULL_FACE             0x0B44
#define GL_LIGHTING              0x0B50
#define GL_FOG                   0x0B60
#define GL_DEPTH_TEST            0x0B71
#define GL_STENCIL_TEST          0x0B90
#define GL_ALPHA_TEST            0x0BC0
#define GL_BLEND                 0x0BE2
#define GL_SCISSOR_TEST          0x0C11
#define GL_TEXTURE_2D            0x0DE1
#define GL_UNSIGNED_BYTE         0x1401
#define GL_MODELVIEW             0x1700
#define GL_PROJECTION            0x1701
#define GL_TEXTURE               0x1702
#define GL_RGBA                  0x1908
#define GL_SMOOTH                0x1D01
#define GL_EXTENSIONS            0x1F03
#define GL_MODULATE              0x2100
#define GL_TEXTURE_ENV_MODE      0x2200
#define GL_TEXTURE_ENV           0x2300
#define GL_LINEAR                0x2601
#define GL_LINEAR_MIPMAP_LINEAR  0x2703
#define GL_TEXTURE_MAG_FILTER    0x2800
#define GL_TEXTURE_MIN_FILTER    0x2801
#define GL_TEXTURE_WRAP_S        0x2802
#define GL_TEXTURE_WRAP_T        0x2803
#define GL_ONE                   1
#define GL_ONE_MINUS_SRC_ALPHA   0x0303
#define GL_CLAMP_TO_EDGE         0x812F
#define GL_TEXTURE_MAX_LEVEL     0x813D
#define GL_TEXTURE_BINDING_2D    0x8069
#define GL_ACTIVE_TEXTURE        0x84E0
#define GL_TEXTURE0              0x84C0
#define GL_MAX_ANISOTROPY        0x84FE
#define GL_UNPACK_ALIGNMENT      0x0CF5
#define GL_UNPACK_ROW_LENGTH     0x0CF2
#define GL_UNPACK_SKIP_ROWS      0x0CF3
#define GL_UNPACK_SKIP_PIXELS    0x0CF4
#define GL_ALL_ATTRIB_BITS       0x000FFFFF
#define GL_CLIENT_PIXEL_STORE_BIT 0x1

/* The order of the members is the order of g_glNames. */
static struct {
	void (*GenTextures)(GLsizei n, GLuint *textures);
	void (*DeleteTextures)(GLsizei n, const GLuint *textures);
	void (*BindTexture)(GLenum target, GLuint texture);
	void (*TexImage2D)(GLenum target, GLint level, GLint internal, GLsizei w, GLsizei h, GLint border,
		GLenum format, GLenum type, const void *pixels);
	void (*TexParameteri)(GLenum target, GLenum name, GLint value);
	void (*TexParameterf)(GLenum target, GLenum name, GLfloat value);
	void (*PixelStorei)(GLenum name, GLint value);
	void (*GetIntegerv)(GLenum name, GLint *value);
	const unsigned char *(*GetString)(GLenum name);
	void (*Enable)(GLenum cap);
	void (*Disable)(GLenum cap);
	void (*BlendFunc)(GLenum src, GLenum dst);
	void (*Color4f)(GLfloat r, GLfloat g, GLfloat b, GLfloat a);
	void (*Begin)(GLenum mode);
	void (*End)(void);
	void (*TexCoord2f)(GLfloat s, GLfloat t);
	void (*Vertex2f)(GLfloat x, GLfloat y);
	void (*PushAttrib)(GLbitfield mask);
	void (*PopAttrib)(void);
	void (*PushClientAttrib)(GLbitfield mask);
	void (*PopClientAttrib)(void);
	void (*MatrixMode)(GLenum mode);
	void (*PushMatrix)(void);
	void (*PopMatrix)(void);
	void (*LoadIdentity)(void);
	void (*Ortho)(GLdouble l, GLdouble r, GLdouble b, GLdouble t, GLdouble n, GLdouble f);
	void (*TexEnvi)(GLenum target, GLenum name, GLint value);
	void (*ShadeModel)(GLenum mode);
} gl;

static const char *const g_glNames[] = {
	"glGenTextures", "glDeleteTextures", "glBindTexture", "glTexImage2D", "glTexParameteri",
	"glTexParameterf", "glPixelStorei", "glGetIntegerv", "glGetString", "glEnable", "glDisable",
	"glBlendFunc", "glColor4f", "glBegin", "glEnd", "glTexCoord2f", "glVertex2f", "glPushAttrib",
	"glPopAttrib", "glPushClientAttrib", "glPopClientAttrib", "glMatrixMode", "glPushMatrix",
	"glPopMatrix", "glLoadIdentity", "glOrtho", "glTexEnvi", "glShadeModel",
};

static int g_glState;   /* 0 = not tried, 1 = ready, -1 = not available */
static int g_anisotropy;
static uncompress_fn g_uncompress;

static int gl_ready(void)
{
	if (g_glState)
		return g_glState > 0;
	g_glState = -1;
	void *lib = dlopen("libGL.so.1", RTLD_NOW | RTLD_NOLOAD);
	if (!lib)
		lib = dlopen("libGL.so.1", RTLD_NOW);
	void *z = dlopen("libz.so.1", RTLD_NOW);
	g_uncompress = z ? (uncompress_fn)dlsym(z, "uncompress") : 0;
	if (!lib || !g_uncompress) {
		log_line("radar: %s", !lib ? "no libGL.so.1, stock radar" : "no libz.so.1, stock radar");
		return 0;
	}
	void **slot = (void **)&gl;
	for (unsigned int i = 0; i < sizeof(g_glNames) / sizeof(g_glNames[0]); i++) {
		slot[i] = dlsym(lib, g_glNames[i]);
		if (!slot[i]) {
			log_line("radar: no %s, stock radar", g_glNames[i]);
			return 0;
		}
	}
	const char *ext = (const char *)gl.GetString(GL_EXTENSIONS);
	g_anisotropy = ext && strstr(ext, "GL_EXT_texture_filter_anisotropic") != 0;
	g_glState = 1;
	return 1;
}

/* ---------- Small maths ---------- */

static float sin_(float x)
{
	const float twoPi = 2.0f * PI_F;
	x -= twoPi * (float)(int)(x / twoPi);
	if (x > PI_F)
		x -= twoPi;
	else if (x < -PI_F)
		x += twoPi;
	if (x > PI_F / 2.0f)
		x = PI_F - x;
	else if (x < -PI_F / 2.0f)
		x = -PI_F - x;
	float x2 = x * x;
	return x * (1.0f - x2 / 6.0f * (1.0f - x2 / 20.0f * (1.0f - x2 / 42.0f * (1.0f - x2 / 72.0f))));
}

static float cos_(float x)
{
	return sin_(x + PI_F / 2.0f);
}

static unsigned int u32_at(const unsigned char *p)
{
	unsigned int v;
	memcpy(&v, p, 4);
	return v;
}

static float f32_at(const unsigned char *p)
{
	float v;
	memcpy(&v, p, 4);
	return v;
}

/* ---------- Files and textures ---------- */

static unsigned char *read_whole(const char *path, long *size)
{
	void *f = fopen(path, "rb");
	if (!f)
		return 0;
	unsigned char *buf = 0;
	long n = -1;
	if (!fseek(f, 0, 2))
		n = ftell(f);
	if (n > 0 && n < (64L << 20) && !fseek(f, 0, 0)) {
		buf = malloc((unsigned long)n);
		if (buf && fread(buf, 1, (unsigned long)n, f) != (unsigned long)n) {
			free(buf);
			buf = 0;
		}
	}
	fclose(f);
	*size = n;
	return buf;
}

/* RGBA pixels from a zlib blob, or 0. The caller frees them. */
static unsigned char *inflate_rgba(const unsigned char *blob, unsigned long blobSize, int w, int h)
{
	unsigned long want = (unsigned long)w * (unsigned long)h * 4UL, got = want;
	unsigned char *pixels = malloc(want);
	if (!pixels)
		return 0;
	if (g_uncompress(pixels, &got, blob, blobSize) != 0 || got != want) {
		free(pixels);
		return 0;
	}
	return pixels;
}

/* Upload with a full mipmap chain (box filter; the alpha is premultiplied,
 * so the average is correct). The pixels buffer is used as work space. */
static GLuint upload_texture(unsigned char *pixels, int w, int h)
{
	GLuint tex = 0;
	gl.GenTextures(1, &tex);
	gl.BindTexture(GL_TEXTURE_2D, tex);
	gl.PushClientAttrib(GL_CLIENT_PIXEL_STORE_BIT);
	gl.PixelStorei(GL_UNPACK_ALIGNMENT, 4);
	gl.PixelStorei(GL_UNPACK_ROW_LENGTH, 0);
	gl.PixelStorei(GL_UNPACK_SKIP_ROWS, 0);
	gl.PixelStorei(GL_UNPACK_SKIP_PIXELS, 0);
	gl.TexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, pixels);

	unsigned char *work = malloc((unsigned long)(w / 2 + 1) * (unsigned long)(h / 2 + 1) * 4UL);
	unsigned char *src = pixels;
	int level = 0;
	while (work && (w > 1 || h > 1)) {
		int nw = w > 1 ? w / 2 : 1, nh = h > 1 ? h / 2 : 1;
		unsigned char *dst = src == pixels ? work : pixels;
		for (int y = 0; y < nh; y++) {
			int y0 = 2 * y, y1 = 2 * y + 1 < h ? 2 * y + 1 : h - 1;
			for (int x = 0; x < nw; x++) {
				int x0 = 2 * x, x1 = 2 * x + 1 < w ? 2 * x + 1 : w - 1;
				const unsigned char *a = src + (y0 * w + x0) * 4, *b = src + (y0 * w + x1) * 4;
				const unsigned char *c = src + (y1 * w + x0) * 4, *d = src + (y1 * w + x1) * 4;
				unsigned char *o = dst + (y * nw + x) * 4;
				for (int k = 0; k < 4; k++)
					o[k] = (unsigned char)((a[k] + b[k] + c[k] + d[k] + 2) >> 2);
			}
		}
		level++;
		gl.TexImage2D(GL_TEXTURE_2D, level, GL_RGBA, nw, nh, 0, GL_RGBA, GL_UNSIGNED_BYTE, dst);
		src = dst;
		w = nw;
		h = nh;
	}
	free(work);
	gl.PopClientAttrib();
	gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAX_LEVEL, level);
	gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, level ? GL_LINEAR_MIPMAP_LINEAR : GL_LINEAR);
	gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
	gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
	gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
	if (g_anisotropy)
		gl.TexParameterf(GL_TEXTURE_2D, GL_MAX_ANISOTROPY, 8.0f);
	return tex;
}

/* ---------- Map data ---------- */

typedef struct {
	int kind;          /* 1 = bomb site, 2 = rescue zone, 3 = VIP escape */
	char label[4];
	float pos[3];
} radar_marker_t;

static struct {
	char map[64];      /* the map of this data ("" = none) */
	int state;         /* 1 = loaded, -1 = no file or a bad file */
	int size;
	float x0, y1, upp, bounds[4];
	int levels;
	float split[RADAR_MAX_LEVELS];
	GLuint tex[RADAR_MAX_LEVELS];
	int markers;
	radar_marker_t marker[RADAR_MAX_MARKERS];
} g_rm;

static GLuint g_iconTex;
static int g_iconState, g_iconCols = 8, g_iconRows = 2;

enum {
	ICON_DISC, ICON_POINTER, ICON_DEAD, ICON_BOMB, ICON_HOSTAGE, ICON_A, ICON_B, ICON_C, ICON_R, ICON_E,
	ICON_UP, ICON_DOWN, ICON_QUESTION, ICON_RING, ICON_GLOW, ICON_CONE
};

static void unload_map(void)
{
	for (int i = 0; i < g_rm.levels; i++) {
		if (g_rm.tex[i])
			gl.DeleteTextures(1, &g_rm.tex[i]);
		g_rm.tex[i] = 0;
	}
	g_rm.levels = 0;
	g_rm.markers = 0;
	g_rm.state = 0;
}

static int parse_map(const unsigned char *buf, long size)
{
	if (size < 48 || memcmp(buf, "CSRD", 4) || u32_at(buf + 4) != 1)
		return 0;
	int n = (int)u32_at(buf + 8);
	int levels = (int)u32_at(buf + 40);
	if (n < 64 || n > RADAR_MAX_SIZE || levels < 1 || levels > RADAR_MAX_LEVELS)
		return 0;
	g_rm.size = n;
	g_rm.x0 = f32_at(buf + 12);
	g_rm.y1 = f32_at(buf + 16);
	g_rm.upp = f32_at(buf + 20);
	for (int i = 0; i < 4; i++)
		g_rm.bounds[i] = f32_at(buf + 24 + 4 * i);
	if (!(g_rm.upp > 0.0f))
		return 0;

	long pos = 44 + 8L * levels;
	if (pos + 4 > size)
		return 0;
	unsigned int blobSize[RADAR_MAX_LEVELS];
	for (int i = 0; i < levels; i++) {
		g_rm.split[i] = f32_at(buf + 44 + 8 * i);
		blobSize[i] = u32_at(buf + 48 + 8 * i);
	}
	int markers = (int)u32_at(buf + pos);
	pos += 4;
	if (markers < 0 || markers > 256 || pos + 16L * markers > size)
		return 0;
	for (int i = 0; i < markers; i++, pos += 16) {
		if (g_rm.markers >= RADAR_MAX_MARKERS)
			continue;
		radar_marker_t *m = &g_rm.marker[g_rm.markers++];
		m->kind = buf[pos];
		memcpy(m->label, buf + pos + 1, 3);
		m->label[3] = 0;
		for (int k = 0; k < 3; k++)
			m->pos[k] = f32_at(buf + pos + 4 + 4 * k);
	}
	for (int i = 0; i < levels; i++) {
		if (pos + (long)blobSize[i] > size)
			return 0;
		unsigned char *pixels = inflate_rgba(buf + pos, blobSize[i], n, n);
		if (!pixels)
			return 0;
		g_rm.tex[i] = upload_texture(pixels, n, n);
		free(pixels);
		g_rm.levels = i + 1;
		pos += blobSize[i];
	}
	return 1;
}

static void load_icons(void)
{
	g_iconState = -1;
	long size = 0;
	unsigned char *buf = read_whole(RADAR_DIR "icons.rad", &size);
	if (buf && size > 20 && !memcmp(buf, "CSIC", 4)) {
		int w = (int)u32_at(buf + 4), h = (int)u32_at(buf + 8), cell = (int)u32_at(buf + 12);
		unsigned int blob = u32_at(buf + 16);
		if (w > 0 && h > 0 && w <= 4096 && h <= 4096 && cell > 0 && 20L + (long)blob <= size) {
			unsigned char *pixels = inflate_rgba(buf + 20, blob, w, h);
			if (pixels) {
				g_iconTex = upload_texture(pixels, w, h);
				free(pixels);
				g_iconCols = w / cell;
				g_iconRows = h / cell;
				g_iconState = 1;
			}
		}
	}
	free(buf);
	if (g_iconState < 0)
		log_line("radar: %s", "icons.rad missing or bad, no icons");
}

/* The current map, from the level name ("maps/de_dust2.bsp" -> "de_dust2"). */
static void map_name(char *out, unsigned int size)
{
	out[0] = 0;
	const char *level = ENGINE(levelname_fn, ENG_GETLEVELNAME)();
	if (!level || !level[0])
		return;
	const char *base = level;
	for (const char *p = level; *p; p++) {
		if (*p == '/' || *p == '\\')
			base = p + 1;
	}
	unsigned int n = 0;
	while (base[n] && base[n] != '.' && n + 1 < size) {
		char c = base[n];
		out[n] = (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;  /* the radar files have lower-case names */
		n++;
	}
	out[n] = 0;
}

/* Load the data of the current map, once for each map. */
static void radar_load(const char *map)
{
	if (!strcmp(map, g_rm.map))
		return;
	GLint bound = 0;
	gl.GetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
	unload_map();
	snprintf(g_rm.map, sizeof(g_rm.map), "%s", map);
	if (!g_iconState)
		load_icons();

	char path[160];
	snprintf(path, sizeof(path), RADAR_DIR "%s.rad", map);
	long size = 0;
	unsigned char *buf = read_whole(path, &size);
	if (buf && parse_map(buf, size)) {
		g_rm.state = 1;
		log_line("radar: %s loaded", map);
	} else {
		unload_map();
		g_rm.state = -1;
		log_line("radar: no radar data for %s, stock radar", map);
	}
	free(buf);
	gl.BindTexture(GL_TEXTURE_2D, (GLuint)bound);
}

/* ---------- Player state ---------- */

static struct {
	int team;            /* 1 = T, 2 = CT, 0 = none */
	int dead, bomb;      /* ScoreAttrib */
	float msgPos[3];     /* last Radar message */
	float msgTime;
	float lastPos[3];    /* last known position */
	float lastSeen;
	float deathPos[3];
	int deathMark;       /* an X until the next round */
} g_rp[RADAR_PLAYERS];

static struct {
	int state;           /* 0 = none or carried, 1 = dropped, 2 = planted */
	float pos[3];
} g_bomb;

static struct {
	int valid;
	float pos[3];
} g_hostage[RADAR_HOSTAGES];
static char g_hostageMap[64];   /* the map of the hostages in g_hostage */

/* The server sends hostage positions on a hostage map only, and nothing at a map
 * change. So forget the hostages of the last map at the first hostage message or
 * the first frame on a new map. Else a bomb map after cs_havana shows hostages. */
static void hostage_map(const char *map)
{
	if (!strcmp(map, g_hostageMap))
		return;
	for (int i = 0; i < RADAR_HOSTAGES; i++)
		g_hostage[i].valid = 0;
	snprintf(g_hostageMap, sizeof(g_hostageMap), "%s", map);
}

static void hostage_map_now(void)
{
	char map[64];
	map_name(map, sizeof(map));
	hostage_map(map);
}

static command_fn g_realShowScores, g_realHideScores;
static int g_scoresDown;

/* The view of this frame, from V_CalcRefdef. */
static float g_viewPos[3], g_viewYaw, g_viewFeet;

static float coord_at(const unsigned char *p)
{
	short v = (short)(p[0] | (p[1] << 8));
	return (float)v * 0.125f;
}

static int call_real(msg_fn real, const char *name, int size, void *buffer)
{
	return real ? real(name, size, buffer) : 1;
}

/* The Radar message: byte index, coord x, y, z. */
static void radar_note(int id, const unsigned char *data, int size)
{
	if (id <= 0 || id >= RADAR_PLAYERS || size < 7)
		return;
	for (int k = 0; k < 3; k++)
		g_rp[id].msgPos[k] = coord_at(data + 1 + 2 * k);
	g_rp[id].msgTime = g_clientTime;
}

static int msg_teaminfo(const char *name, int size, void *buffer)
{
	const unsigned char *d = buffer;
	if (size >= 2 && d[0] < RADAR_PLAYERS) {
		const char *team = (const char *)d + 1;
		g_rp[d[0]].team = !strcmp(team, "TERRORIST") ? 1 : (!strcmp(team, "CT") ? 2 : 0);
	}
	return call_real(g_realTeamInfo, name, size, buffer);
}

static int msg_scoreattrib(const char *name, int size, void *buffer)
{
	const unsigned char *d = buffer;
	if (size >= 2 && d[0] < RADAR_PLAYERS) {
		g_rp[d[0]].dead = (d[1] & 1) != 0;
		g_rp[d[0]].bomb = (d[1] & 2) != 0;
	}
	return call_real(g_realScoreAttrib, name, size, buffer);
}

static int player_position(int id, float *pos, float *yaw);

static int msg_deathmsg(const char *name, int size, void *buffer)
{
	const unsigned char *d = buffer;
	if (size >= 2 && d[1] > 0 && d[1] < RADAR_PLAYERS) {
		float pos[3], yaw;
		if (player_position(d[1], pos, &yaw)) {
			memcpy(g_rp[d[1]].deathPos, pos, sizeof(pos));
			g_rp[d[1]].deathMark = 1;
		}
		g_rp[d[1]].dead = 1;
	}
	return call_real(g_realDeathMsg, name, size, buffer);
}

static int msg_bombdrop(const char *name, int size, void *buffer)
{
	const unsigned char *d = buffer;
	if (size >= 6) {
		for (int k = 0; k < 3; k++)
			g_bomb.pos[k] = coord_at(d + 2 * k);
		g_bomb.state = size >= 7 && d[6] ? 2 : 1;
	}
	return call_real(g_realBombDrop, name, size, buffer);
}

static int msg_bombpickup(const char *name, int size, void *buffer)
{
	g_bomb.state = 0;
	return call_real(g_realBombPickup, name, size, buffer);
}

static int msg_hostagepos(const char *name, int size, void *buffer)
{
	const unsigned char *d = buffer;
	hostage_map_now();
	if (size >= 8 && d[1] < RADAR_HOSTAGES) {
		g_hostage[d[1]].valid = 1;
		for (int k = 0; k < 3; k++)
			g_hostage[d[1]].pos[k] = coord_at(d + 2 + 2 * k);
	}
	return call_real(g_realHostagePos, name, size, buffer);
}

static int msg_hostagek(const char *name, int size, void *buffer)
{
	const unsigned char *d = buffer;
	hostage_map_now();
	if (size >= 1 && d[0] < RADAR_HOSTAGES)
		g_hostage[d[0]].valid = 0;
	return call_real(g_realHostageK, name, size, buffer);
}

static int g_stockHidden = -1;   /* -1 = send the stock radar command again */

/* A new round (ResetHUD at your spawn). */
static void radar_round_reset(void)
{
	g_stockHidden = -1;
	for (int i = 0; i < RADAR_PLAYERS; i++) {
		g_rp[i].deathMark = 0;
		g_rp[i].lastSeen = 0.0f;
		g_rp[i].msgTime = 0.0f;
	}
	g_bomb.state = 0;
}

static void my_showscores(void)
{
	g_scoresDown = 1;
	if (g_realShowScores)
		g_realShowScores();
}

static void my_hidescores(void)
{
	g_scoresDown = 0;
	if (g_realHideScores)
		g_realHideScores();
}

/* The client adds its commands through this copy of the engine table. */
static int my_addcommand(const char *name, command_fn fn)
{
	addcommand_fn add = ENGINE(addcommand_fn, ENG_ADDCOMMAND);
	if (!strcmp(name, "+showscores")) {
		g_realShowScores = fn;
		return add(name, my_showscores);
	}
	if (!strcmp(name, "-showscores")) {
		g_realHideScores = fn;
		return add(name, my_hidescores);
	}
	return add(name, fn);
}

static void radar_view(const ref_params_t *params)
{
	int alive = !params->spectator && params->health > 0;
	const float *org = alive ? params->simorg : params->vieworg;
	for (int k = 0; k < 3; k++)
		g_viewPos[k] = org[k];
	g_viewYaw = alive ? params->cl_viewangles[1] : params->viewangles[1];
	/* The origin is the centre of the hull: 36 units over the feet, 18 ducked. */
	g_viewFeet = alive ? org[2] - (params->viewheight[2] < 14.0f ? 18.0f : 36.0f) : org[2] - 64.0f;
}

static char *entity(int id)
{
	return ENGINE(getentity_fn, ENG_GETENTITY)(id);
}

/* The position of a player: its entity if the client has it in this frame,
 * else the last Radar message. */
static int player_position(int id, float *pos, float *yaw)
{
	char *ent = entity(id), *local = ENGINE(localplayer_fn, ENG_GETLOCALPLAYER)();
	*yaw = -1000.0f;
	if (ent && local && *(int *)(ent + ENT_MESSAGENUM) == *(int *)(local + ENT_MESSAGENUM)) {
		memcpy(pos, ent + ENT_ORIGIN, 12);
		*yaw = ((float *)(ent + ENT_ANGLES))[1];
		return 1;
	}
	float t = g_rp[id].msgTime;
	if (t > 0.0f && t <= g_clientTime && g_clientTime - t < RADAR_MSG_HOLD) {
		memcpy(pos, g_rp[id].msgPos, 12);
		return 1;
	}
	return 0;
}

/* ---------- Drawing ---------- */

typedef struct {
	float cx, cy;      /* radar centre on the screen */
	float wx, wy;      /* world point at the radar centre */
	float k;           /* pixels for each world unit */
	float phi;         /* rotation of the map, radians (counter-clockwise) */
	float c, s;        /* cos and sin of phi */
	float x, y, size;  /* panel */
	float icon;
} radar_xform_t;

static void to_screen(const radar_xform_t *t, float x, float y, float *sx, float *sy)
{
	float dx = x - t->wx, dy = y - t->wy;
	*sx = t->cx + (t->c * dx - t->s * dy) * t->k;
	*sy = t->cy - (t->s * dx + t->c * dy) * t->k;
}

static void to_world(const radar_xform_t *t, float sx, float sy, float *x, float *y)
{
	float rx = (sx - t->cx) / t->k, ry = (t->cy - sy) / t->k;
	*x = t->wx + t->c * rx + t->s * ry;
	*y = t->wy - t->s * rx + t->c * ry;
}

#define CORNER_STEPS 6
#define PANEL_POINTS (4 * (CORNER_STEPS + 1))

static void panel_shape(const radar_xform_t *t, float *pts)
{
	float r = t->size * 0.045f;
	float cx[4] = { t->x + r, t->x + t->size - r, t->x + t->size - r, t->x + r };
	float cy[4] = { t->y + r, t->y + r, t->y + t->size - r, t->y + t->size - r };
	int n = 0;
	for (int c = 0; c < 4; c++) {
		for (int i = 0; i <= CORNER_STEPS; i++) {
			float a = (180.0f + 90.0f * (float)c + 90.0f * (float)i / CORNER_STEPS) * PI_F / 180.0f;
			pts[n++] = cx[c] + r * cos_(a);
			pts[n++] = cy[c] + r * sin_(a);
		}
	}
}

static void radar_panel(const radar_xform_t *t, int level, int additive, float bgAlpha)
{
	float pts[2 * PANEL_POINTS];
	panel_shape(t, pts);

	gl.Disable(GL_TEXTURE_2D);
	gl.BlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
	gl.Color4f(0.02f * bgAlpha, 0.025f * bgAlpha, 0.03f * bgAlpha, bgAlpha);
	gl.Begin(GL_TRIANGLE_FAN);
	for (int i = 0; i < PANEL_POINTS; i++)
		gl.Vertex2f(pts[2 * i], pts[2 * i + 1]);
	gl.End();

	gl.Enable(GL_TEXTURE_2D);
	gl.BindTexture(GL_TEXTURE_2D, g_rm.tex[level]);
	gl.BlendFunc(GL_ONE, additive ? GL_ONE : GL_ONE_MINUS_SRC_ALPHA);
	gl.Color4f(1.0f, 1.0f, 1.0f, 1.0f);
	float span = (float)g_rm.size * g_rm.upp;
	gl.Begin(GL_TRIANGLE_FAN);
	for (int i = 0; i < PANEL_POINTS; i++) {
		float wx, wy;
		to_world(t, pts[2 * i], pts[2 * i + 1], &wx, &wy);
		gl.TexCoord2f((wx - g_rm.x0) / span, (g_rm.y1 - wy) / span);
		gl.Vertex2f(pts[2 * i], pts[2 * i + 1]);
	}
	gl.End();
}

static void draw_icon(int cell, float x, float y, float size, float angle, float r, float g, float b, float a)
{
	if (g_iconState <= 0 || a <= 0.0f)
		return;
	float du = 1.0f / (float)g_iconCols, dv = 1.0f / (float)g_iconRows;
	float u = (float)(cell % g_iconCols) * du, v = (float)(cell / g_iconCols) * dv;
	float h = size * 0.5f, c = cos_(angle), s = sin_(angle);
	static const float corner[4][2] = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } };
	gl.Color4f(r * a, g * a, b * a, a);
	gl.Begin(GL_QUADS);
	for (int i = 0; i < 4; i++) {
		float px = corner[i][0] * h, py = corner[i][1] * h;
		gl.TexCoord2f(u + (corner[i][0] > 0 ? du : 0.0f), v + (corner[i][1] > 0 ? dv : 0.0f));
		gl.Vertex2f(x + c * px - s * py, y + s * px + c * py);
	}
	gl.End();
}

/* Keep a point in the panel (team mates and the bomb stay on the edge). */
static int clamp_to_panel(const radar_xform_t *t, float *sx, float *sy, float inset)
{
	float x0 = t->x + inset, x1 = t->x + t->size - inset, y0 = t->y + inset, y1 = t->y + t->size - inset;
	int inside = *sx >= x0 && *sx <= x1 && *sy >= y0 && *sy <= y1;
	*sx = clampf(*sx, x0, x1);
	*sy = clampf(*sy, y0, y1);
	return inside;
}

static int level_of(float feetZ)
{
	int level = 0;
	for (int i = 1; i < g_rm.levels; i++) {
		if (feetZ >= g_rm.split[i])
			level = i;
	}
	return level;
}

static int g_level;

static void update_level(void)
{
	if (g_level >= g_rm.levels)
		g_level = 0;
	while (g_level + 1 < g_rm.levels && g_viewFeet >= g_rm.split[g_level + 1] + RADAR_LEVEL_HYST)
		g_level++;
	while (g_level > 0 && g_viewFeet < g_rm.split[g_level] - RADAR_LEVEL_HYST)
		g_level--;
}

/* CS2 team colours: yellow, purple, green, blue, orange. */
static const float g_teamColors[5][3] = {
	{ 0.97f, 0.86f, 0.24f }, { 0.65f, 0.38f, 0.91f }, { 0.25f, 0.78f, 0.46f },
	{ 0.31f, 0.64f, 0.97f }, { 0.97f, 0.55f, 0.17f },
};

static const float *team_color(int id, int team)
{
	int slot = 0;
	for (int i = 1; i < id && i < RADAR_PLAYERS; i++) {
		if (g_rp[i].team == team)
			slot++;
	}
	return g_teamColors[slot % 5];
}

/* The screen angle (clockwise from up) of a world yaw (degrees,
 * counter-clockwise from +x): 90 degrees - yaw - the map rotation. */
static float yaw_angle(const radar_xform_t *t, float yaw)
{
	return PI_F / 2.0f - yaw * PI_F / 180.0f - t->phi;
}

static void draw_level_mark(const radar_xform_t *t, float sx, float sy, float feetZ, float alpha)
{
	if (g_rm.levels < 2)
		return;
	int other = level_of(feetZ);
	if (other == g_level)
		return;
	draw_icon(other > g_level ? ICON_UP : ICON_DOWN, sx + t->icon * 0.62f, sy - t->icon * 0.45f,
		t->icon * 0.62f, 0.0f, 1.0f, 1.0f, 1.0f, alpha);
}

static void draw_player(const radar_xform_t *t, int id, const float *pos, float yaw, const float *rgb,
	float size, float alpha, int clamp)
{
	float sx, sy;
	to_screen(t, pos[0], pos[1], &sx, &sy);
	if (!clamp_to_panel(t, &sx, &sy, size * 0.5f) && !clamp)
		return;
	float feet = pos[2] - 36.0f;
	int sameLevel = g_rm.levels < 2 || level_of(feet) == g_level;
	float a = sameLevel ? alpha : alpha * 0.6f;
	if (yaw > -999.0f)
		draw_icon(ICON_POINTER, sx, sy, size * 1.35f, yaw_angle(t, yaw), rgb[0], rgb[1], rgb[2], a);
	draw_icon(ICON_DISC, sx, sy, size, 0.0f, rgb[0], rgb[1], rgb[2], a);
	if (id > 0 && g_rp[id].bomb)
		draw_icon(ICON_BOMB, sx + size * 0.45f, sy + size * 0.4f, size * 0.7f, 0.0f, 0.95f, 0.55f, 0.15f, a);
	draw_level_mark(t, sx, sy, feet, a);
}

static void draw_everything(const radar_xform_t *t, int local, int localTeam)
{
	gl.BindTexture(GL_TEXTURE_2D, g_iconTex);
	gl.BlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
	float icon = t->icon;

	/* Bomb sites and rescue zones. */
	for (int i = 0; i < g_rm.markers; i++) {
		const radar_marker_t *m = &g_rm.marker[i];
		float sx, sy;
		to_screen(t, m->pos[0], m->pos[1], &sx, &sy);
		float size = icon * 1.55f;
		if (!clamp_to_panel(t, &sx, &sy, size * 0.4f))
			continue;
		int cell = m->label[0] == 'B' ? ICON_B : m->label[0] == 'C' ? ICON_C : m->label[0] == 'R' ? ICON_R
			: m->label[0] == 'E' ? ICON_E : ICON_A;
		float a = g_rm.levels < 2 || level_of(m->pos[2] - 40.0f) == g_level ? 0.92f : 0.4f;
		if (m->kind == 1 && g_bomb.state == 2) {
			float dx = g_bomb.pos[0] - m->pos[0], dy = g_bomb.pos[1] - m->pos[1];
			if (dx * dx + dy * dy < 600.0f * 600.0f) {
				draw_icon(cell, sx, sy, size, 0.0f, 1.0f, 0.3f, 0.25f, a);
				continue;
			}
		}
		draw_icon(cell, sx, sy, size, 0.0f, 0.95f, 0.95f, 0.95f, a);
	}

	/* Hostages. */
	for (int i = 0; i < RADAR_HOSTAGES; i++) {
		if (!g_hostage[i].valid)
			continue;
		float sx, sy;
		to_screen(t, g_hostage[i].pos[0], g_hostage[i].pos[1], &sx, &sy);
		if (clamp_to_panel(t, &sx, &sy, icon * 0.5f))
			draw_icon(ICON_HOSTAGE, sx, sy, icon * 1.1f, 0.0f, 0.92f, 0.92f, 0.92f, 0.9f);
	}

	/* Dead team mates: an X where they died. */
	for (int i = 1; i < RADAR_PLAYERS; i++) {
		if (!g_rp[i].deathMark || g_rp[i].team != localTeam || i == local)
			continue;
		float sx, sy;
		to_screen(t, g_rp[i].deathPos[0], g_rp[i].deathPos[1], &sx, &sy);
		const float *rgb = team_color(i, localTeam);
		if (clamp_to_panel(t, &sx, &sy, icon * 0.5f))
			draw_icon(ICON_DEAD, sx, sy, icon * 0.95f, 0.0f, rgb[0], rgb[1], rgb[2], 0.75f);
	}

	/* The bomb on the ground. */
	if (g_bomb.state) {
		float sx, sy;
		to_screen(t, g_bomb.pos[0], g_bomb.pos[1], &sx, &sy);
		clamp_to_panel(t, &sx, &sy, icon * 0.5f);
		float blink = 1.0f;
		if (g_bomb.state == 2) {
			float phase = g_clientTime * 2.0f;
			phase -= (float)(int)phase;
			blink = phase < 0.5f ? 1.0f : 0.45f;
			draw_icon(ICON_GLOW, sx, sy, icon * 2.4f, 0.0f, 1.0f, 0.2f, 0.15f, 0.5f * blink);
		}
		draw_icon(ICON_BOMB, sx, sy, icon * 1.15f, 0.0f, 1.0f, g_bomb.state == 2 ? 0.25f : 0.6f,
			g_bomb.state == 2 ? 0.2f : 0.15f, blink);
	}

	/* Enemies: while the team sees them (Radar messages from radar_spot.amxx),
	 * then a fading mark at the last position. */
	for (int i = 1; i < RADAR_PLAYERS; i++) {
		if (i == local || !g_rp[i].team || g_rp[i].team == localTeam)
			continue;
		float seen = g_radarSeen[i], pos[3], yaw;
		int spotted = !g_rp[i].dead && seen > 0.0f && seen <= g_clientTime && g_clientTime - seen < SPOT_HOLD;
		static const float red[3] = { 0.93f, 0.24f, 0.22f };
		if (spotted && player_position(i, pos, &yaw)) {
			memcpy(g_rp[i].lastPos, pos, sizeof(pos));
			g_rp[i].lastSeen = g_clientTime;
			draw_player(t, -1, pos, yaw, red, icon, 1.0f, 0);
		} else if (g_rp[i].lastSeen > 0.0f && g_clientTime - g_rp[i].lastSeen < ENEMY_FADE
			&& g_clientTime >= g_rp[i].lastSeen && !g_rp[i].dead) {
			float fade = 1.0f - (g_clientTime - g_rp[i].lastSeen) / ENEMY_FADE;
			draw_player(t, -1, g_rp[i].lastPos, -1000.0f, red, icon * 0.8f, 0.7f * fade, 0);
		}
	}

	/* Team mates. */
	for (int i = 1; i < RADAR_PLAYERS; i++) {
		if (i == local || !localTeam || g_rp[i].team != localTeam || g_rp[i].dead)
			continue;
		float pos[3], yaw;
		if (player_position(i, pos, &yaw))
			draw_player(t, i, pos, yaw, team_color(i, localTeam), icon, 1.0f, 1);
	}

	/* You. */
	if (!g_spectator && g_health > 0) {
		float sx, sy;
		to_screen(t, g_viewPos[0], g_viewPos[1], &sx, &sy);
		clamp_to_panel(t, &sx, &sy, icon * 0.5f);
		float angle = yaw_angle(t, g_viewYaw);
		const float *rgb = local > 0 && localTeam ? team_color(local, localTeam) : g_teamColors[0];
		draw_icon(ICON_CONE, sx, sy, icon * 4.0f, angle, 1.0f, 1.0f, 1.0f, 0.16f);
		draw_icon(ICON_POINTER, sx, sy, icon * 1.6f, angle, rgb[0], rgb[1], rgb[2], 1.0f);
		draw_icon(ICON_DISC, sx, sy, icon * 1.18f, 0.0f, rgb[0], rgb[1], rgb[2], 1.0f);
		draw_icon(ICON_RING, sx, sy, icon * 1.18f, 0.0f, 1.0f, 1.0f, 1.0f, 0.9f);
		if (local > 0 && g_rp[local].bomb)
			draw_icon(ICON_BOMB, sx + icon * 0.55f, sy + icon * 0.5f, icon * 0.8f, 0.0f, 0.95f, 0.55f, 0.15f, 1.0f);
	}
}

/* ---------- Settings ---------- */

static cvar_t *g_cvRadar, *g_cvScale, *g_cvHudScale, *g_cvRotate, *g_cvCentered, *g_cvBgAlpha, *g_cvAdditive,
	*g_cvIconMin, *g_cvSquareScores;

static void radar_init(void)
{
	registercvar_fn reg = ENGINE(registercvar_fn, ENG_REGISTERCVAR);
	g_cvRadar = reg("cs2_radar", "1", FCVAR_ARCHIVE);
	g_cvScale = reg("cl_radar_scale", "0.3", FCVAR_ARCHIVE);
	g_cvHudScale = reg("cl_hud_radar_scale", "1", FCVAR_ARCHIVE);
	g_cvRotate = reg("cl_radar_rotate", "1", FCVAR_ARCHIVE);
	g_cvCentered = reg("cl_radar_always_centered", "0", FCVAR_ARCHIVE);
	g_cvBgAlpha = reg("cl_hud_radar_background_alpha", "0.627", FCVAR_ARCHIVE);
	g_cvAdditive = reg("cl_hud_radar_map_additive", "1", FCVAR_ARCHIVE);
	g_cvIconMin = reg("cl_radar_icon_scale_min", "0.6", FCVAR_ARCHIVE);
	g_cvSquareScores = reg("cl_radar_square_with_scoreboard", "1", FCVAR_ARCHIVE);
}

static float cvar_value(cvar_t *cv, float fallback)
{
	return cv ? cv->value : fallback;
}

/* Show or hide the stock radar (client commands drawradar and hideradar). */
static void stock_radar(int hide)
{
	if (g_stockHidden == hide)
		return;
	g_stockHidden = hide;
	ENGINE(clientcmd_fn, ENG_CLIENTCMD)(hide ? "hideradar" : "drawradar");
}

/* The panel and the map transform of this frame. */
static void radar_layout(radar_xform_t *t, int square)
{
	float h = (float)g_screen.iHeight;
	t->size = clampf(h * RADAR_SIZE * cvar_value(g_cvHudScale, 1.0f), 80.0f, h * 0.6f);
	t->x = t->y = (float)(int)(h * 0.012f + 4.0f);
	t->cx = t->x + t->size * 0.5f;
	t->cy = t->y + t->size * 0.5f;

	float bw = g_rm.bounds[2] - g_rm.bounds[0], bh = g_rm.bounds[3] - g_rm.bounds[1];
	float extent = (bw > bh ? bw : bh) + 128.0f;
	float scale = clampf(cvar_value(g_cvScale, 0.3f), 0.1f, 2.0f);
	float view = square ? extent * 1.04f : extent * RADAR_VIEW / scale;
	t->k = t->size / view;

	float mx = (g_rm.bounds[0] + g_rm.bounds[2]) * 0.5f, my = (g_rm.bounds[1] + g_rm.bounds[3]) * 0.5f;
	if (square) {
		t->wx = mx;
		t->wy = my;
	} else if (cvar_value(g_cvCentered, 0.0f) != 0.0f) {
		t->wx = g_viewPos[0];
		t->wy = g_viewPos[1];
	} else {
		/* Keep the circle in the panel inside the map: near an edge of the
		 * map, you move away from the centre of the radar. */
		float r = view * 0.5f;
		float lx = g_rm.bounds[0] - 64.0f + r, hx = g_rm.bounds[2] + 64.0f - r;
		float ly = g_rm.bounds[1] - 64.0f + r, hy = g_rm.bounds[3] + 64.0f - r;
		t->wx = lx < hx ? clampf(g_viewPos[0], lx, hx) : mx;
		t->wy = ly < hy ? clampf(g_viewPos[1], ly, hy) : my;
	}

	if (!square && cvar_value(g_cvRotate, 1.0f) != 0.0f) {
		t->phi = (90.0f - g_viewYaw) * PI_F / 180.0f;
	} else {
		t->phi = 0.0f;
	}
	t->c = cos_(t->phi);
	t->s = sin_(t->phi);
	float iconScale = clampf(scale / 0.7f, cvar_value(g_cvIconMin, 0.6f), 1.0f);
	t->icon = t->size * RADAR_ICON * (square ? 0.75f : iconScale);
}

static void radar_draw(int intermission)
{
	char map[64];
	map_name(map, sizeof(map));
	hostage_map(map);
	int want = cvar_value(g_cvRadar, 1.0f) != 0.0f && map[0] && gl_ready();
	if (want)
		radar_load(map);
	want = want && g_rm.state == 1;
	stock_radar(want);
	if (!want || intermission || (g_hideFlags & HIDEHUD_ALL) || g_screen.iHeight <= 0)
		return;

	int square = g_scoresDown && cvar_value(g_cvSquareScores, 1.0f) != 0.0f;
	radar_xform_t t;
	radar_layout(&t, square);
	update_level();

	GLint active = GL_TEXTURE0, bound = 0;
	gl.GetIntegerv(GL_ACTIVE_TEXTURE, &active);
	if (active != GL_TEXTURE0)
		return;   /* the engine is in a multitexture state: do not draw on another unit */
	gl.GetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
	gl.PushAttrib(GL_ALL_ATTRIB_BITS);
	gl.MatrixMode(GL_TEXTURE);
	gl.PushMatrix();
	gl.LoadIdentity();
	gl.MatrixMode(GL_PROJECTION);
	gl.PushMatrix();
	gl.LoadIdentity();
	gl.Ortho(0.0, (GLdouble)g_screen.iWidth, (GLdouble)g_screen.iHeight, 0.0, -1.0, 1.0);
	gl.MatrixMode(GL_MODELVIEW);
	gl.PushMatrix();
	gl.LoadIdentity();
	gl.Disable(GL_DEPTH_TEST);
	gl.Disable(GL_CULL_FACE);
	gl.Disable(GL_ALPHA_TEST);
	gl.Disable(GL_FOG);
	gl.Disable(GL_LIGHTING);
	gl.Disable(GL_STENCIL_TEST);
	gl.Disable(GL_SCISSOR_TEST);
	gl.Enable(GL_BLEND);
	gl.ShadeModel(GL_SMOOTH);
	gl.TexEnvi(GL_TEXTURE_ENV, GL_TEXTURE_ENV_MODE, GL_MODULATE);

	radar_panel(&t, g_level, cvar_value(g_cvAdditive, 1.0f) != 0.0f,
		clampf(cvar_value(g_cvBgAlpha, 0.627f), 0.0f, 1.0f));
	char *localEnt = ENGINE(localplayer_fn, ENG_GETLOCALPLAYER)();
	int local = localEnt ? *(int *)(localEnt + ENT_INDEX) : 0;
	if (local <= 0 || local >= RADAR_PLAYERS)
		local = 0;
	if (g_iconState > 0)
		draw_everything(&t, local, local ? g_rp[local].team : 0);

	gl.MatrixMode(GL_MODELVIEW);
	gl.PopMatrix();
	gl.MatrixMode(GL_PROJECTION);
	gl.PopMatrix();
	gl.MatrixMode(GL_TEXTURE);
	gl.PopMatrix();
	gl.PopAttrib();
	gl.BindTexture(GL_TEXTURE_2D, (GLuint)bound);
}
