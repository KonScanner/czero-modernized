/* Offscreen render test for the CS2 radar in cs2_radar.c (64-bit host build).
 * It draws the radar with fake players into an EGL pbuffer and writes raw RGBA
 * files for a look, and checks the GL state, the levels and the panel pixels.
 * Build: gcc -O1 -w radar_render_test.c -o radar_render_test -ldl -lEGL -lGL
 * Run from a folder that has czero/addons/cs2_crosshair/radar/ (the data).
 * With map names as arguments, it also draws each map in all radar modes and on
 * all levels, and writes one strip for each map to strips/<map>.rgba
 * (STRIP_CELL px high, top row first). */
#include "../client/cs2_crosshair.c"

typedef void *EGLDisplay;
typedef void *EGLConfig;
typedef void *EGLSurface;
typedef void *EGLContext;
extern EGLDisplay eglGetDisplay(void *native);
extern int eglInitialize(EGLDisplay d, int *major, int *minor);
extern int eglChooseConfig(EGLDisplay d, const int *attribs, EGLConfig *configs, int size, int *count);
extern EGLSurface eglCreatePbufferSurface(EGLDisplay d, EGLConfig c, const int *attribs);
extern int eglBindAPI(unsigned int api);
extern EGLContext eglCreateContext(EGLDisplay d, EGLConfig c, EGLContext share, const int *attribs);
extern int eglMakeCurrent(EGLDisplay d, EGLSurface draw, EGLSurface read, EGLContext ctx);
extern void *fopen(const char *path, const char *mode);
extern unsigned long fwrite(const void *ptr, unsigned long size, unsigned long n, void *f);
extern int printf(const char *format, ...);
extern unsigned long strlen(const char *text);

extern void glReadPixels(int x, int y, int w, int h, unsigned int format, unsigned int type, void *data);
extern void glClearColor(float r, float g, float b, float a);
extern void glClear(unsigned int mask);
extern void glBindTexture(unsigned int target, unsigned int tex);
extern void glGetIntegerv(unsigned int name, int *v);
extern unsigned int glGetError(void);
extern void *memset(void *dest, int value, unsigned long n);

#define W 2560      /* the screen of the user */
#define H 1440
#define STRIP_CELL 400
#define STRIP_MODES 6

static char g_fakeEngine[0x400];
static char g_ents[40][0xc00];
static const char *g_levelName = "maps/de_dust2_cz.bsp";
static int g_fail;
static cvar_t cv[9];
static float g_msgnum = 0;

static void *fake_local(void) { return g_ents[1]; }
static void *fake_entity(int i) { return i > 0 && i < 40 ? g_ents[i] : 0; }
static const char *fake_level(void) { return g_levelName; }
static int fake_cmd(const char *t) { printf("client command: %s\n", t); return 1; }

static void set_ent(int i, float x, float y, float z, float yaw, int fresh)
{
	*(int *)(g_ents[i] + ENT_INDEX) = i;
	*(int *)(g_ents[i] + ENT_MESSAGENUM) = fresh ? 7 : 3;
	float *o = (float *)(g_ents[i] + ENT_ORIGIN), *a = (float *)(g_ents[i] + ENT_ANGLES);
	o[0] = x; o[1] = y; o[2] = z; a[1] = yaw;
}

static void team(int id, const char *name)
{
	unsigned char buf[16] = { (unsigned char)id };
	memcpy((char *)buf + 1, name, strlen(name) + 1);
	msg_teaminfo("TeamInfo", 2 + (int)strlen(name), buf);
}

static void radar_msg(int id, float x, float y, float z)
{
	unsigned char b[7] = { (unsigned char)id };
	short v[3] = { (short)(x * 8), (short)(y * 8), (short)(z * 8) };
	memcpy(b + 1, v, 6);
	g_radarSeen[id] = g_clientTime;
	radar_note(id, b, 7);
}

static void hostage_msg(int index, float x, float y, float z)
{
	unsigned char b[8] = { 1, (unsigned char)index };
	short v[3] = { (short)(x * 8), (short)(y * 8), (short)(z * 8) };
	memcpy(b + 2, v, 6);
	msg_hostagepos("HostagePos", 8, b);
}

static int hostage_count(void)
{
	int n = 0;
	for (int i = 0; i < RADAR_HOSTAGES; i++)
		n += g_hostage[i].valid;
	return n;
}

static void dump(const char *path)
{
	static unsigned char px[W * H * 4];
	glReadPixels(0, 0, W, H, 0x1908, 0x1401, px);
	void *f = fopen(path, "wb");
	fwrite(px, 1, sizeof(px), f);
	fclose(f);
}


static float g_clear = -1.0f;   /* < 0: a game picture colour behind the HUD, else this grey */

static void scene(void)
{
	if (g_clear < 0.0f)
		glClearColor(0.35f, 0.33f, 0.3f, 1.0f);
	else
		glClearColor(g_clear, g_clear, g_clear, 1.0f);
	glClear(0x4000);
	glBindTexture(GL_TEXTURE_2D, 0);
	radar_draw(0);
	int bound = -1;
	glGetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
	if (bound != 0) {
		printf("FAIL: texture binding not restored (%d)\n", bound);
		g_fail = 1;
	}
}

static void fail(const char *map, const char *what, int value)
{
	printf("FAIL: %s: %s (%d)\n", map, what, value);
	g_fail = 1;
}

/* Draws one scene, checks it, and copies the panel into cell `col` of the strip. */
static void strip_cell(const char *map, unsigned char *strip, int col, int square)
{
	static unsigned char px[STRIP_CELL * STRIP_CELL * 4], dark[STRIP_CELL * STRIP_CELL * 4];
	/* Coverage: the panel changes each pixel that it covers on a white background (the dark
	 * panel) or on a black background (the map, which is additive and stays white on white). */
	g_clear = 0.0f;
	scene();
	glReadPixels(0, H - STRIP_CELL, STRIP_CELL, STRIP_CELL, 0x1908, 0x1401, dark);
	g_clear = 1.0f;
	scene();
	glReadPixels(0, H - STRIP_CELL, STRIP_CELL, STRIP_CELL, 0x1908, 0x1401, px);
	g_clear = -1.0f;
	radar_xform_t t;
	radar_layout(&t, square);
	int x0 = (int)t.x, y0 = (int)t.y, n = (int)t.size;
	if (n > STRIP_CELL - x0)
		n = STRIP_CELL - x0;
	long changed = 0;
	for (int y = y0; y < y0 + n; y++) {
		const unsigned char *row = px + (long)(STRIP_CELL - 1 - y) * STRIP_CELL * 4;
		const unsigned char *drow = dark + (long)(STRIP_CELL - 1 - y) * STRIP_CELL * 4;
		for (int x = x0; x < x0 + n; x++)
			changed += (765 - row[x * 4] - row[x * 4 + 1] - row[x * 4 + 2]) > 24
				|| (drow[x * 4] + drow[x * 4 + 1] + drow[x * 4 + 2]) > 24;
	}
	/* The panel is a rounded square: almost all of its box is covered. */
	if (changed < (long)n * n * 9 / 10)
		fail(map, "panel not drawn, per mille covered", (int)(changed * 1000 / ((long)n * n)));

	while (glGetError())
		;
	scene();
	unsigned int err = glGetError();
	if (err)
		fail(map, "GL error", (int)err);
	glReadPixels(0, H - STRIP_CELL, STRIP_CELL, STRIP_CELL, 0x1908, 0x1401, px);
	for (int y = 0; y < STRIP_CELL; y++)
		memcpy(strip + ((long)y * STRIP_CELL * STRIP_MODES + (long)col * STRIP_CELL) * 4,
			px + (long)(STRIP_CELL - 1 - y) * STRIP_CELL * 4, STRIP_CELL * 4);
}

/* One map: each level (rotating, not centred), north up and centred, TAB, and a map corner. */
static void all_modes(const char *map)
{
	static unsigned char strip[STRIP_CELL * STRIP_CELL * STRIP_MODES * 4];
	static char level[96];
	memset(strip, 0, sizeof(strip));
	snprintf(level, sizeof(level), "maps/%s.bsp", map);
	g_levelName = level;
	g_bomb.state = 0;
	g_scoresDown = 0;
	cv[3].value = 1;   /* cl_radar_rotate */
	cv[4].value = 0;   /* cl_radar_always_centered */
	scene();
	if (g_rm.state != 1 || strcmp(g_rm.map, map) != 0) {
		fail(map, "not loaded, state", g_rm.state);
		return;
	}
	if (g_rm.levels < 1 || g_rm.levels > 3)
		fail(map, "level count", g_rm.levels);
	float cx = (g_rm.bounds[0] + g_rm.bounds[2]) / 2.0f, cy = (g_rm.bounds[1] + g_rm.bounds[3]) / 2.0f;
	for (int i = 2; i <= 6; i++)
		team(i, i <= 3 ? "TERRORIST" : "CT");
	for (int i = 2; i < 40; i++)
		*(int *)(g_ents[i] + ENT_MESSAGENUM) = 0;
	for (int lv = 0; lv < g_rm.levels && lv < 3; lv++) {
		float feet = g_rm.levels < 2 ? 0.0f : lv == 0 ? g_rm.split[1] - 120.0f : g_rm.split[lv] + 40.0f;
		g_viewPos[0] = cx; g_viewPos[1] = cy; g_viewPos[2] = feet + 36.0f; g_viewFeet = feet; g_viewYaw = 30;
		set_ent(1, cx, cy, feet + 36.0f, 30, 1);
		set_ent(2, cx + 400.0f, cy + 150.0f, feet + 36.0f, 120, 1);   /* a team mate on the same level */
		strip_cell(map, strip, lv, 0);
		if (g_level != lv)
			fail(map, "level shown", g_level);
	}
	/* North up and centred, at the first marker (a bomb site or a rescue zone), with a planted bomb. */
	float mx = g_rm.markers ? g_rm.marker[0].pos[0] : cx, my = g_rm.markers ? g_rm.marker[0].pos[1] : cy;
	float mz = g_rm.markers ? g_rm.marker[0].pos[2] : 0.0f;
	cv[3].value = 0; cv[4].value = 1;
	g_viewPos[0] = mx; g_viewPos[1] = my; g_viewPos[2] = mz; g_viewFeet = mz - 36.0f; g_viewYaw = 90;
	set_ent(1, mx, my, mz, 90, 1);
	if (g_rm.markers && g_rm.marker[0].kind == 1) {
		g_bomb.state = 2;
		g_bomb.pos[0] = mx + 60.0f; g_bomb.pos[1] = my; g_bomb.pos[2] = mz;
	}
	strip_cell(map, strip, 3, 0);
	g_bomb.state = 0;
	/* TAB: the full map, north up. */
	g_scoresDown = 1;
	strip_cell(map, strip, 4, 1);
	g_scoresDown = 0;
	/* A corner of the map: the view stays inside the map (not centred mode). */
	cv[3].value = 1; cv[4].value = 0;
	g_viewPos[0] = g_rm.bounds[0]; g_viewPos[1] = g_rm.bounds[1]; g_viewFeet = 0.0f; g_viewYaw = 200;
	set_ent(1, g_rm.bounds[0], g_rm.bounds[1], 36.0f, 200, 1);
	strip_cell(map, strip, 5, 0);

	char path[160];
	snprintf(path, sizeof(path), "strips/%s.rgba", map);
	void *f = fopen(path, "wb");
	if (!f) {
		fail(map, "cannot write the strip", 0);
		return;
	}
	fwrite(strip, 1, sizeof(strip), f);
	fclose(f);
	printf("%s: %d level(s), %d marker(s), ok\n", map, g_rm.levels, g_rm.markers);
}

int main(int argc, char **argv)
{
	EGLDisplay d = eglGetDisplay(0);
	int major, minor, n;
	if (!eglInitialize(d, &major, &minor)) { printf("no EGL\n"); return 2; }
	int cattr[] = { 0x3033, 0x0001, 0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3021, 8, 0x3040, 0x0008, 0x3038 };
	EGLConfig cfg;
	eglChooseConfig(d, cattr, &cfg, 1, &n);
	int sattr[] = { 0x3057, W, 0x3056, H, 0x3038 };
	EGLSurface surf = eglCreatePbufferSurface(d, cfg, sattr);
	eglBindAPI(0x30A2);
	EGLContext ctx = eglCreateContext(d, cfg, 0, 0);
	if (!ctx || !eglMakeCurrent(d, surf, surf, ctx)) { printf("no GL context\n"); return 2; }

	g_engine = g_fakeEngine;
	*(clientcmd_fn *)(g_engine + ENG_CLIENTCMD) = fake_cmd;
	*(localplayer_fn *)(g_engine + ENG_GETLOCALPLAYER) = (localplayer_fn)fake_local;
	*(getentity_fn *)(g_engine + ENG_GETENTITY) = fake_entity;
	*(levelname_fn *)(g_engine + ENG_GETLEVELNAME) = fake_level;
	const float values[9] = { 1, 0.3f, 1, 1, 0, 0.627f, 1, 0.6f, 1 };
	cvar_t **slots[9] = { &g_cvRadar, &g_cvScale, &g_cvHudScale, &g_cvRotate, &g_cvCentered, &g_cvBgAlpha,
		&g_cvAdditive, &g_cvIconMin, &g_cvSquareScores };
	for (int i = 0; i < 9; i++) { cv[i].value = values[i]; *slots[i] = &cv[i]; }
	g_screen.iWidth = W;
	g_screen.iHeight = H;
	g_clientTime = 100.0f;
	g_health = 100;

	/* de_dust2_cz: you (T) near the T side of mid, looking north-east. */
	for (int i = 1; i <= 6; i++) team(i, i <= 3 ? "TERRORIST" : "CT");
	set_ent(1, -300, 600, 60, 45, 1);
	g_viewPos[0] = -300; g_viewPos[1] = 600; g_viewPos[2] = 60; g_viewYaw = 45; g_viewFeet = 24;
	set_ent(2, -900, 1400, 60, 90, 1);                       /* team mate, in view, with the bomb */
	unsigned char attr[2] = { 2, 2 };
	msg_scoreattrib("ScoreAttrib", 2, attr);
	radar_msg(3, 400, 1800, 60);                              /* team mate from a Radar message */
	g_radarSeen[3] = 0;
	set_ent(4, 1100, 2300, 140, 200, 1);                      /* spotted enemy */
	radar_msg(4, 1100, 2300, 140);
	g_rp[5].lastPos[0] = -1500; g_rp[5].lastPos[1] = 2500; g_rp[5].lastSeen = 99.0f;   /* fading enemy */
	unsigned char bomb[7];
	short bp[3] = { (short)(-1200 * 8), (short)(300 * 8), 0 };
	memcpy(bomb, bp, 6); bomb[6] = 0;
	msg_bombdrop("BombDrop", 7, bomb);
	g_bomb.state = 0;   /* the carrier has it: no dropped bomb */

	scene();
	dump("radar_dust2.rgba");
	if (g_rm.state != 1) { printf("FAIL: de_dust2_cz not loaded\n"); g_fail = 1; }

	/* TAB: the full map, north up. */
	g_scoresDown = 1;
	scene();
	dump("radar_dust2_square.rgba");
	g_scoresDown = 0;

	/* de_nuke lower level, a planted bomb, a team mate on the upper level. */
	g_levelName = "maps/de_nuke.bsp";
	g_viewPos[0] = 600; g_viewPos[1] = -700; g_viewPos[2] = -600; g_viewFeet = -636; g_viewYaw = 180;
	set_ent(1, 600, -700, -600, 180, 1);
	set_ent(2, 300, -400, -340, 0, 1);
	g_bomb.state = 2; g_bomb.pos[0] = 700; g_bomb.pos[1] = -1000; g_bomb.pos[2] = -700;
	scene();
	dump("radar_nuke.rgba");
	printf("nuke: %d level(s), showing level %d\n", g_rm.levels, g_level);
	if (g_rm.levels != 2 || g_level != 0) { printf("FAIL: nuke level\n"); g_fail = 1; }
	g_bomb.state = 0;

	/* Hostages belong to one map. cs_havana_cz has 4. On cs_office_cz the first
	 * hostage message comes before the first frame. de_torn_cz has none. */
	g_levelName = "maps/cs_havana_cz.bsp";
	for (int i = 0; i < 4; i++)
		hostage_msg(i, -1200.0f + 300.0f * (float)i, 900.0f, 16.0f);
	scene();
	if (hostage_count() != 4)
		fail("cs_havana_cz", "hostages", hostage_count());
	g_levelName = "maps/cs_office_cz.bsp";
	hostage_msg(0, -900.0f, -1700.0f, -240.0f);
	scene();
	if (hostage_count() != 1)
		fail("cs_office_cz", "hostages after a map change", hostage_count());
	g_levelName = "maps/de_torn_cz.bsp";
	scene();
	if (hostage_count() != 0)
		fail("de_torn_cz", "hostages of the last map", hostage_count());
	else
		printf("hostages: cleared at a map change\n");

	for (int i = 1; i < argc; i++)
		all_modes(argv[i]);
	if (argc > 1)
		printf("all maps: %d map(s) drawn\n", argc - 1);

	printf(g_fail ? "TEST FAILED\n" : "TEST PASSED\n");
	return g_fail;
}
