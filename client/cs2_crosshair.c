/* CS2 Crosshair - client wrapper for Counter-Strike: Condition Zero (Linux, i386)
 *
 * The engine loads this file as czero_addon/cl_dlls/client.so. The wrapper
 * loads the real czero/cl_dlls/client.so, lets it fill the engine function
 * table, and replaces only the entries that it needs. The Steam files stay
 * unchanged. Remove czero_addon/cl_dlls/client.so to go back to stock.
 *
 * The wrapper:
 *   - hides the native crosshair (HideWeapon flag) and draws its own, pixel
 *     by pixel, with the CS2 styles and settings;
 *   - follows the recoil like CS2: the screen keeps 45% of the view kick and
 *     the crosshair moves to where the bullets go. This changes only the
 *     picture; the bullets stay where the server sends them. If the local
 *     server runs the CS2 recoil (cs2_weapons.amxx, cs2_weapons_recoil 1),
 *     the server punch already is the 45% screen part (see "Recoil view");
 *   - adds the CS2 screen kick of each shot with that server recoil
 *     (client cvar cs2_view_punch: 1 = CS2 size, 0 = off);
 *   - opens the crosshair gap with the CS2 inaccuracy model (gun table from
 *     CS2 weapons.vdata): a penalty for each shot and, if "Open when moving"
 *     is on, also speed, jump and crouch;
 *   - has a builder panel in the game, with live preview on the real map;
 *   - keeps the career round end and match end menus open on ESC and Enter
 *     (see "Career menus" below);
 *   - shows enemies that the team can see as red dots on the radar, with the
 *     server plugin radar_spot.amxx (see "Radar spotting" below);
 *   - draws a CS2-style radar (map picture, levels, team colours, bomb,
 *     hostages) in place of the stock radar, for each map with data in
 *     czero/addons/cs2_crosshair/radar/ (see cs2_radar.c).
 *
 * Client commands:
 *   xhair_builder            open or close the builder panel
 *   xhair_toggle             switch between this crosshair and the native one
 *   xhair_set KEY VALUE      change one setting
 *   xhair_code               print the share code to the console
 *   xhair_import CODE        read a share code (the CS2 format, "CS...")
 *   xhair_ui_mouse X Y DOWN  move the panel cursor (for tests)
 *
 * The settings are in czero/addons/cs2_crosshair/crosshair.cfg.
 */

#include "cs2_crosshair_data.h"
#include "cs2_share_code.h"

extern void *dlopen(const char *file, int mode);
extern void *dlsym(void *handle, const char *name);
extern char *dlerror(void);
extern void *fopen(const char *path, const char *mode);
extern int fprintf(void *stream, const char *format, ...);
extern char *fgets(char *text, int size, void *stream);
extern int fclose(void *stream);
extern int snprintf(char *text, unsigned int size, const char *format, ...);
extern int sscanf(const char *text, const char *format, ...);
extern int strcmp(const char *a, const char *b);
extern void *memcpy(void *to, const void *from, unsigned int size);
extern int strcasecmp(const char *a, const char *b);
extern int mprotect(void *addr, unsigned int size, int prot);
typedef struct { const char *dli_fname; void *dli_fbase; const char *dli_sname; void *dli_saddr; } Dl_info;
extern int dladdr(const void *addr, Dl_info *info);

#define RTLD_NOW 2
#define RTLD_NOLOAD 4
#define EXPORT __attribute__((visibility("default")))
#define REAL_CLIENT "czero/cl_dlls/client.so"
#define LOG_FILE "czero/addons/cs2_crosshair/cs2_crosshair.log"
#define CFG_FILE "czero/addons/cs2_crosshair/crosshair.cfg"

/* cl_enginefunc_t entries, as byte offsets. */
#define ENG_FILLRGBA      0x2c
#define ENG_GETSCREENINFO 0x30
#define ENG_REGISTERCVAR  0x38
#define ENG_GETCVARFLOAT  0x3c
#define ENG_ADDCOMMAND    0x44
#define ENG_HOOKUSERMSG   0x48
#define ENG_DRAWSTRING    0x6c
#define ENG_DRAWCOLOR     0x70
#define ENG_DRAWSTRINGLEN 0x74
#define ENG_CONSOLEPRINT  0x78
#define ENG_GETVIEWANGLES 0x88
#define ENG_SETVIEWANGLES 0x8c
#define ENG_CVAR_SETVALUE 0x94
#define ENG_CMD_ARGC      0x98
#define ENG_CMD_ARGV      0x9c
#define ENG_FILLRGBABLEND 0x208
#define ENGINE_TABLE_SIZE 0x400

#define HIDEHUD_WEAPONS   1
#define HIDEHUD_ALL       4
#define HIDEHUD_CROSSHAIR 64

#define K_ENTER      13
#define K_ESCAPE     27
#define K_UPARROW    128
#define K_DOWNARROW  129
#define K_LEFTARROW  130
#define K_RIGHTARROW 131
#define K_MWHEELDOWN 239
#define K_MWHEELUP   240
#define K_MOUSE1     241

/* CS2 values of CWeaponCSBase::GetInaccuracy. */
#define DUCK_SPEED_FACTOR 0.34f
#define LN10 2.302585f
#define JUMP_IMPULSE_SQRT 17.378f
/* Part of the view kick that the screen keeps when the crosshair follows the recoil. */
#define VIEW_TRACKING 0.45f
/* cs2_weapons.amxx (CS2 recoil): the bullets go to 2x the aim punch and the
 * server punch (the screen part) is 0.9x the aim punch. */
#define SERVER_BULLETS_PER_PUNCH (2.0f / 0.9f)
/* CS:GO weapon_recoil_view_punch_extra and view_punch_decay: each shot also
 * kicks the screen (not the bullets) up by recoil magnitude x 0.055, and the
 * kick decays with e^(-18 t). */
#define VIEW_PUNCH_EXTRA 0.055f
#define VIEW_PUNCH_DECAY 18.0f

enum {
	GUN_SPREAD, GUN_STAND, GUN_CROUCH, GUN_MOVE, GUN_JUMP, GUN_FIRE, GUN_REC_STAND, GUN_REC_CROUCH,
	GUN_SPEED, GUN_RECOIL, GUN_RECOIL_ALT
};

enum {
	STYLE_DYN_CROSS, STYLE_DYN_CIRCLE, STYLE_CLASSIC, STYLE_STATIC_CIRCLE, STYLE_STATIC_CROSS,
	STYLE_SHOT_FEEDBACK, STYLE_DOT, STYLE_DYN_QUAD, STYLE_STATIC_SQUARE, STYLE_STATIC_QUADRANT, STYLE_COUNT
};

static const char *const g_styleNames[STYLE_COUNT] = {
	"Dynamic Cross", "Dynamic Circle", "Classic Dynamic", "Static Circle", "Static Cross",
	"Shot Feedback", "Dot Only", "Dynamic Quad", "Static Square", "Static Quadrant"
};

typedef struct {
	int iSize, iWidth, iHeight, iFlags, iCharHeight;
	short charWidths[256];
} screeninfo_t;

typedef struct {
	float vieworg[3], viewangles[3], forward[3], right[3], up[3];
	float frametime, time;
	int intermission, paused, spectator, onground, waterlevel;
	float simvel[3], simorg[3], viewheight[3], idealpitch, cl_viewangles[3];
	int health;
	float crosshairangle[3], viewsize, punchangle[3];
} ref_params_t;

typedef int (*init_fn)(void *engine, int version);
typedef int (*hudinit_fn)(void);
typedef int (*redraw_fn)(float time, int intermission);
typedef int (*key_fn)(int down, int key, const char *binding);
typedef void (*refdef_fn)(ref_params_t *params);
typedef void (*createmove_fn)(float frametime, void *cmd, int active);
typedef void (*mouse_fn)(void);
typedef void (*fill_fn)(int x, int y, int w, int h, int r, int g, int b, int a);
typedef int (*screeninfo_fn)(screeninfo_t *info);
typedef int (*drawstring_fn)(int x, int y, const char *text);
typedef void (*drawcolor_fn)(float r, float g, float b);
typedef void (*stringlen_fn)(const char *text, int *w, int *h);
typedef void (*consoleprint_fn)(const char *text);
typedef void (*angles_fn)(float *angles);
typedef void (*command_fn)(void);
typedef struct cvar_s { char *name; char *string; int flags; float value; struct cvar_s *next; } cvar_t;
typedef cvar_t *(*registercvar_fn)(const char *name, const char *value, int flags);
typedef float (*getcvarfloat_fn)(const char *name);
typedef void (*cvar_setvalue_fn)(const char *name, float value);
typedef int (*addcommand_fn)(const char *name, command_fn fn);
typedef int (*msg_fn)(const char *name, int size, void *buffer);
typedef int (*hookmsg_fn)(const char *name, msg_fn fn);
typedef int (*argc_fn)(void);
typedef const char *(*argv_fn)(int index);
typedef void *(*factory_fn)(const char *name, int *ret);
typedef void (*F_fn)(void **table);
typedef unsigned int (*sdl_relmouse_fn)(int *x, int *y);
typedef int (*sdl_setclip_fn)(const char *text);
typedef char *(*sdl_getclip_fn)(void);

/* Settings, in the order of the share code. */
typedef struct {
	int enabled, style, length, thickness, gap, dot, tstyle, recoil, outline;
	int r, g, b, a, or_, og, ob, oa;
	int limit, scale, quadrant, openMoving;
} settings_t;

static const settings_t g_defaults = {
	1, STYLE_DYN_CROSS, 5, 2, 3, 0, 0, 1, 0,
	50, 250, 50, 255, 0, 0, 0, 255,
	64, 50, 8, 0
};
static settings_t g_set;

static const struct { const char *key; int *value; int min, max; } g_keys[] = {
	{"enabled", &g_set.enabled, 0, 1}, {"style", &g_set.style, 0, STYLE_COUNT - 1},
	{"length", &g_set.length, 0, 60}, {"thickness", &g_set.thickness, 1, 16},
	{"gap", &g_set.gap, -20, 60}, {"dot", &g_set.dot, 0, 1}, {"tstyle", &g_set.tstyle, 0, 1},
	{"recoil", &g_set.recoil, 0, 1}, {"outline", &g_set.outline, 0, 2},
	{"r", &g_set.r, 0, 255}, {"g", &g_set.g, 0, 255}, {"b", &g_set.b, 0, 255}, {"a", &g_set.a, 0, 255},
	{"outline_r", &g_set.or_, 0, 255}, {"outline_g", &g_set.og, 0, 255}, {"outline_b", &g_set.ob, 0, 255},
	{"outline_a", &g_set.oa, 0, 255}, {"limit", &g_set.limit, 0, 200}, {"scale", &g_set.scale, 5, 200},
	{"quadrant", &g_set.quadrant, 2, 40}, {"open_moving", &g_set.openMoving, 0, 1},
};
#define KEY_COUNT ((int)(sizeof(g_keys) / sizeof(g_keys[0])))

/* Each setting is also a cvar xhair_KEY, so the game Options window can change it. */
static cvar_t *g_cvars[KEY_COUNT];
static int g_cvarSeen[KEY_COUNT];
static char g_cvarNames[KEY_COUNT][24];

static void *g_real;
static char *g_engine;
static char g_engineCopy[ENGINE_TABLE_SIZE];
static init_fn g_realInit;
static hudinit_fn g_realHudInit;
static redraw_fn g_realRedraw;
static key_fn g_realKey;
static refdef_fn g_realRefdef;
static createmove_fn g_realCreateMove;
static mouse_fn g_realActivateMouse, g_realDeactivateMouse;
static factory_fn g_realCreateInterface;
static msg_fn g_realCurWeapon, g_realSetFOV, g_realHideWeapon;
static screeninfo_t g_screen;

/* Game state. */
static int g_weapon, g_clip, g_fov = 90, g_hideFlags, g_spectator, g_health = 100, g_onground = 1;
static int g_silentReload;   /* 1 while the server runs a silent reload for you */
static float g_speed, g_vertical, g_viewHeight = 17.0f, g_recoilOffset[2];
static float g_shotKicks;   /* recoil magnitudes of the shots since the last frame */
static float g_penalty, g_lastTime, g_shownDyn;

/* Panel state. */
static int g_panel, g_cursorX, g_cursorY, g_mouseDown, g_active = -1, g_keyRow, g_preview;
static float g_previewPhase;
static char g_status[96];

/* A short message in the screen centre (F3). The redraw sets the end time. */
static char g_notice[48];
static int g_noticeNew;
static float g_noticeEnd;
static sdl_relmouse_fn g_sdlRelMouse;
static sdl_setclip_fn g_sdlSetClip;
static sdl_getclip_fn g_sdlGetClip;

#define ENGINE(type, offset) (*(type *)(g_engine + (offset)))

static void log_line(const char *format, const char *arg)
{
	void *f = fopen(LOG_FILE, "a");
	if (!f)
		return;
	fprintf(f, format, arg ? arg : "");
	fprintf(f, "\n");
	fclose(f);
}

static int clampi(int v, int lo, int hi)
{
	return v < lo ? lo : (v > hi ? hi : v);
}

static float clampf(float v, float lo, float hi)
{
	return v < lo ? lo : (v > hi ? hi : v);
}

static float sqrtf_(float v)
{
	return v > 0.0f ? __builtin_sqrtf(v) : 0.0f;
}

/* e^-x for x >= 0; x is small for one frame. */
static float exp_neg(float x)
{
	if (x > 6.0f)
		return 0.0f;
	return 1.0f / (1.0f + x + x * x * 0.5f + x * x * x / 6.0f + x * x * x * x / 24.0f);
}

/* ---------- Settings ---------- */

static void set_key(const char *key, int value)
{
	for (int i = 0; i < KEY_COUNT; i++) {
		if (!strcmp(g_keys[i].key, key)) {
			*g_keys[i].value = clampi(value, g_keys[i].min, g_keys[i].max);
			return;
		}
	}
}

static void save_settings(void)
{
	void *f = fopen(CFG_FILE, "w");
	if (!f)
		return;
	for (int i = 0; i < KEY_COUNT; i++)
		fprintf(f, "%s %d\n", g_keys[i].key, *g_keys[i].value);
	fclose(f);
}

static void load_settings(void)
{
	g_set = g_defaults;
	void *f = fopen(CFG_FILE, "r");
	if (!f)
		return;
	char line[64], key[32];
	int value;
	while (fgets(line, sizeof(line), f)) {
		if (sscanf(line, "%31s %d", key, &value) == 2)
			set_key(key, value);
	}
	fclose(f);
}

/* Share code: the real CS2 format. CS2 sizes are pixels for the screen height in the code,
 * so the sizes change with the height of this screen. */
static int scaled(int value, int fromHeight, int toHeight)
{
	if (fromHeight <= 0 || toHeight <= 0)
		return value;
	int doubled = 2 * value * toHeight / fromHeight;
	return (doubled + (doubled >= 0 ? 1 : -1)) / 2;
}

static void make_code(char *out)
{
	unsigned char b[SHARE_BYTES];
	int height = g_screen.iHeight > 0 ? g_screen.iHeight : 1080;
	for (int i = 0; i < SHARE_BYTES; i++)
		b[i] = 0;
	b[1] = 1;
	b[2] = (unsigned char)(height & 255);
	b[3] = (unsigned char)(height >> 8);
	b[4] = (unsigned char)(g_set.style | (g_set.recoil << 5) | (g_set.dot << 6) | (g_set.tstyle << 7));
	b[5] = (unsigned char)g_set.r;
	b[6] = (unsigned char)g_set.g;
	b[7] = (unsigned char)g_set.b;
	b[8] = (unsigned char)g_set.a;
	b[9] = (unsigned char)g_set.or_;
	b[10] = (unsigned char)g_set.og;
	b[11] = (unsigned char)g_set.ob;
	b[12] = (unsigned char)g_set.oa;
	b[13] = (unsigned char)(g_set.thickness | (g_set.outline << 6));
	b[14] = (unsigned char)(g_set.gap & 255);
	b[15] = (unsigned char)((g_set.gap >> 8) & 255);
	b[16] = (unsigned char)g_set.length;
	b[17] = (unsigned char)g_set.limit;
	/* Split values and scope dot: the values of a default CS2 code. */
	b[18] = 0x03;
	b[19] = 0x80;
	b[20] = 0x91;
	b[21] = 0x0c;
	b[22] = 0x5a;
	share_encode(b, out);
}

static int read_code(const char *code)
{
	unsigned char b[SHARE_BYTES];
	if (!share_decode(code, b))
		return 0;

	int from = b[2] | (b[3] << 8), to = g_screen.iHeight;
	int gap = (short)(b[14] | (b[15] << 8));
	set_key("style", b[4] & 0x1f);
	set_key("recoil", (b[4] & 0x20) != 0);
	set_key("dot", (b[4] & 0x40) != 0);
	set_key("tstyle", (b[4] & 0x80) != 0);
	set_key("r", b[5]);
	set_key("g", b[6]);
	set_key("b", b[7]);
	set_key("a", b[8]);
	set_key("outline_r", b[9]);
	set_key("outline_g", b[10]);
	set_key("outline_b", b[11]);
	set_key("outline_a", b[12]);
	set_key("outline", b[13] >> 6);
	set_key("thickness", scaled(b[13] & 0x3f, from, to));
	set_key("gap", scaled(gap, from, to));
	set_key("length", scaled(b[16], from, to));
	set_key("limit", scaled(b[17], from, to));
	return 1;
}

/* ---------- Cvars ---------- */

static void apply_hide(void);

static void register_cvars(void)
{
	registercvar_fn reg = ENGINE(registercvar_fn, ENG_REGISTERCVAR);
	for (int i = 0; i < KEY_COUNT; i++) {
		char value[16];
		snprintf(g_cvarNames[i], sizeof(g_cvarNames[i]), "xhair_%s", g_keys[i].key);
		snprintf(value, sizeof(value), "%d", *g_keys[i].value);
		g_cvars[i] = reg(g_cvarNames[i], value, 0);
		g_cvarSeen[i] = *g_keys[i].value;
	}
}

/* A changed cvar wins (Options window, console); else the panel value goes to the cvar. */
static void sync_cvars(void)
{
	int changed = 0;
	for (int i = 0; i < KEY_COUNT; i++) {
		if (!g_cvars[i])
			continue;
		int now = (int)g_cvars[i]->value;
		if (now != g_cvarSeen[i]) {
			*g_keys[i].value = clampi(now, g_keys[i].min, g_keys[i].max);
			g_cvarSeen[i] = now;
			changed = 1;
		} else if (*g_keys[i].value != now) {
			ENGINE(cvar_setvalue_fn, ENG_CVAR_SETVALUE)(g_cvarNames[i], (float)*g_keys[i].value);
			g_cvarSeen[i] = *g_keys[i].value;
		}
	}
	if (changed) {
		save_settings();
		apply_hide();
	}
}

/* ---------- Native crosshair ---------- */

static void apply_hide(void)
{
	if (!g_realHideWeapon)
		return;
	unsigned char flags = (unsigned char)g_hideFlags;
	if (g_set.enabled)
		flags |= HIDEHUD_CROSSHAIR;
	g_realHideWeapon("HideWeapon", 1, &flags);
}

static int msg_hideweapon(const char *name, int size, void *buffer)
{
	unsigned char *data = buffer;
	g_hideFlags = data[0];
	if (g_set.enabled)
		data[0] |= HIDEHUD_CROSSHAIR;
	return g_realHideWeapon(name, size, buffer);
}

static int msg_curweapon(const char *name, int size, void *buffer)
{
	const signed char *data = buffer;
	int state = data[0], id = (unsigned char)data[1], clip = data[2];
	if (!state && !id) {
		g_weapon = 0;
	} else if (state) {
		if (id == g_weapon && clip < g_clip && id > 0 && id < 31) {
			g_penalty += g_gun[id][GUN_FIRE];
			/* Scoped guns use the alternate mode. The client does not know the silencer or burst
			 * state: the USP and M4A1 use the silenced values (the data table), the Glock and FAMAS
			 * the values without burst. */
			g_shotKicks += g_gun[id][g_fov < 90 ? GUN_RECOIL_ALT : GUN_RECOIL];
		} else if (id != g_weapon && id > 0 && id < 31)
			g_penalty = g_gun[id][GUN_STAND];
		if (id != g_weapon)
			g_silentReload = 0;   /* a weapon switch stops the reload */
		g_weapon = id;
		g_clip = clip;
	}
	return g_realCurWeapon(name, size, buffer);
}

static int msg_setfov(const char *name, int size, void *buffer)
{
	g_fov = *(unsigned char *)buffer;
	return g_realSetFOV(name, size, buffer);
}

static msg_fn g_realRadar, g_realBarTime, g_realBarTime2, g_realResetHUD;
static int msg_radar(const char *name, int size, void *buffer);   /* "Radar spotting" below */
static int msg_silentrld(const char *name, int size, void *buffer);  /* "Silent reload" below */
static int msg_bartime(const char *name, int size, void *buffer);  /* "View model" below */
static int msg_bartime2(const char *name, int size, void *buffer);
static int msg_resethud(const char *name, int size, void *buffer);  /* "Round state" below */

/* "CS2 radar" (cs2_radar.c). */
static msg_fn g_realTeamInfo, g_realScoreAttrib, g_realDeathMsg, g_realBombDrop, g_realBombPickup,
	g_realHostagePos, g_realHostageK;
static int msg_teaminfo(const char *name, int size, void *buffer);
static int msg_scoreattrib(const char *name, int size, void *buffer);
static int msg_deathmsg(const char *name, int size, void *buffer);
static int msg_bombdrop(const char *name, int size, void *buffer);
static int msg_bombpickup(const char *name, int size, void *buffer);
static int msg_hostagepos(const char *name, int size, void *buffer);
static int msg_hostagek(const char *name, int size, void *buffer);
static void radar_note(int id, const unsigned char *data, int size);
static void radar_round_reset(void);
static int my_addcommand(const char *name, command_fn fn);

/* The messages that the wrapper reads before the real client does. */
static const struct {
	const char *name;
	msg_fn mine;
	msg_fn *real;
} g_msgHooks[] = {
	{ "CurWeapon", msg_curweapon, &g_realCurWeapon },
	{ "SetFOV", msg_setfov, &g_realSetFOV },
	{ "HideWeapon", msg_hideweapon, &g_realHideWeapon },
	{ "Radar", msg_radar, &g_realRadar },
	{ "BarTime", msg_bartime, &g_realBarTime },
	{ "BarTime2", msg_bartime2, &g_realBarTime2 },
	{ "ResetHUD", msg_resethud, &g_realResetHUD },
	{ "TeamInfo", msg_teaminfo, &g_realTeamInfo },
	{ "ScoreAttrib", msg_scoreattrib, &g_realScoreAttrib },
	{ "DeathMsg", msg_deathmsg, &g_realDeathMsg },
	{ "BombDrop", msg_bombdrop, &g_realBombDrop },
	{ "BombPickup", msg_bombpickup, &g_realBombPickup },
	{ "HostagePos", msg_hostagepos, &g_realHostagePos },
	{ "HostageK", msg_hostagek, &g_realHostageK },
};

/* The client hooks its messages through this copy of the engine table. */
static int my_hookmsg(const char *name, msg_fn fn)
{
	hookmsg_fn hook = ENGINE(hookmsg_fn, ENG_HOOKUSERMSG);
	for (unsigned int i = 0; i < sizeof(g_msgHooks) / sizeof(g_msgHooks[0]); i++) {
		if (!strcmp(name, g_msgHooks[i].name)) {
			*g_msgHooks[i].real = fn;
			return hook(name, g_msgHooks[i].mine);
		}
	}
	return hook(name, fn);
}

/* ---------- Inaccuracy ---------- */

static int gun_valid(void)
{
	return g_weapon > 0 && g_weapon < 31 && g_gun[g_weapon][GUN_SPEED] > 0.0f;
}

static void update_penalty(float now)
{
	float dt = clampf(now - g_lastTime, 0.0f, 0.5f);
	g_lastTime = now;
	if (!gun_valid())
		return;

	const float *gun = g_gun[g_weapon];
	int duck = g_viewHeight < 14.0f;
	float target = duck ? gun[GUN_CROUCH] : gun[GUN_STAND];
	if (!g_onground)
		target = gun[GUN_STAND] + gun[GUN_JUMP];

	if (target > g_penalty) {
		g_penalty = target;
	} else {
		float recovery = duck ? gun[GUN_REC_CROUCH] : gun[GUN_REC_STAND];
		if (recovery <= 0.0f)
			recovery = 0.3f;
		g_penalty = target + (g_penalty - target) * exp_neg(dt * LN10 / recovery);
	}
}

/* The gap from the shots only, or also from the movement, in screen pixels. */
static float dynamic_pixels(int shotsOnly)
{
	if (g_preview == 1)
		return g_previewPhase * (float)g_set.limit;
	if (g_preview == 2)
		return g_previewPhase * g_previewPhase * g_previewPhase * (float)g_set.limit;
	if (!gun_valid())
		return 0.0f;

	const float *gun = g_gun[g_weapon];
	float rest = g_viewHeight < 14.0f ? gun[GUN_CROUCH] : gun[GUN_STAND];
	float inacc = g_penalty - rest;

	if (!shotsOnly && g_set.openMoving) {
		float lo = gun[GUN_SPEED] * DUCK_SPEED_FACTOR, hi = gun[GUN_SPEED] * 0.95f;
		float scale = clampf((g_speed - lo) / (hi - lo), 0.0f, 1.0f);
		if (scale > 0.0f)
			inacc += sqrtf_(sqrtf_(scale)) * gun[GUN_MOVE];
		if (!g_onground) {
			float air = (sqrtf_(g_vertical < 0.0f ? -g_vertical : g_vertical) - JUMP_IMPULSE_SQRT * 0.25f)
				/ (JUMP_IMPULSE_SQRT * 0.75f);
			inacc += clampf(air, 0.0f, 2.0f) * gun[GUN_JUMP] * 0.25f;
		}
	}
	/* At FOV 90 the distance to the screen is half of the width in pixels. */
	float pixels = inacc * (float)g_screen.iWidth * 0.5f * (float)g_set.scale / 100.0f;
	return clampf(pixels, 0.0f, (float)g_set.limit);
}

/* ---------- Drawing ---------- */

static void rect(int x, int y, int w, int h, int r, int g, int b, int a)
{
	if (w > 0 && h > 0)
		ENGINE(fill_fn, ENG_FILLRGBABLEND)(x, y, w, h, r, g, b, a);
}

/* One crosshair bar with its outline. */
static void bar(int x, int y, int w, int h)
{
	if (w <= 0 || h <= 0)
		return;
	if (g_set.outline) {
		rect(x - 1, y - 1, w + 2, 1, g_set.or_, g_set.og, g_set.ob, g_set.oa);
		rect(x - 1, y, 1, h, g_set.or_, g_set.og, g_set.ob, g_set.oa);
		if (g_set.outline == 1) {
			rect(x - 1, y + h, w + 2, 1, g_set.or_, g_set.og, g_set.ob, g_set.oa);
			rect(x + w, y, 1, h, g_set.or_, g_set.og, g_set.ob, g_set.oa);
		}
	}
	rect(x, y, w, h, g_set.r, g_set.g, g_set.b, g_set.a);
}

static void draw_arms(int cx, int cy, int gap, int length)
{
	int th = g_set.thickness, half = th / 2, odd = th & 1;
	bar(cx - gap - length, cy - half, length, th);
	bar(cx + gap + odd, cy - half, length, th);
	bar(cx - half, cy + gap + odd, th, length);
	if (!g_set.tstyle)
		bar(cx - half, cy - gap - length, th, length);
}

static void span_ring(int cx, int cy, int inner, int outer, int r, int g, int b, int a)
{
	for (int dy = -outer; dy <= outer; dy++) {
		int o = (int)(sqrtf_((float)(outer * outer - dy * dy)) + 0.5f);
		int i = (dy > -inner && dy < inner) ? (int)(sqrtf_((float)(inner * inner - dy * dy)) + 0.5f) : 0;
		if (i > 0) {
			rect(cx - o, cy + dy, o - i, 1, r, g, b, a);
			rect(cx + i, cy + dy, o - i, 1, r, g, b, a);
		} else {
			rect(cx - o, cy + dy, 2 * o, 1, r, g, b, a);
		}
	}
}

static void draw_circle(int cx, int cy, int radius)
{
	int th = g_set.thickness;
	if (radius < 1)
		radius = 1;
	if (g_set.outline)
		span_ring(cx, cy, radius - 1, radius + th + 1, g_set.or_, g_set.og, g_set.ob, g_set.oa);
	span_ring(cx, cy, radius, radius + th, g_set.r, g_set.g, g_set.b, g_set.a);
}

static void draw_crosshair(int cx, int cy)
{
	int th = g_set.thickness, half = th / 2, gap = g_set.gap, len = g_set.length;
	int style = g_set.style;

	if (g_set.recoil) {
		float perDegree = (float)g_screen.iWidth * 0.5f * 0.01745f;
		cx -= (int)(g_recoilOffset[1] * perDegree);
		cy += (int)(g_recoilOffset[0] * perDegree);
	}

	float want = 0.0f;
	if (style == STYLE_DYN_CROSS || style == STYLE_DYN_CIRCLE || style == STYLE_CLASSIC || style == STYLE_DYN_QUAD)
		want = dynamic_pixels(0);
	else if (style == STYLE_SHOT_FEEDBACK)
		want = dynamic_pixels(1);
	g_shownDyn += (want - g_shownDyn) * 0.35f;
	int dyn = (int)(g_shownDyn + 0.5f);

	switch (style) {
	case STYLE_DYN_CROSS:
	case STYLE_CLASSIC:
	case STYLE_SHOT_FEEDBACK:
		draw_arms(cx, cy, gap + dyn, len);
		break;
	case STYLE_STATIC_CROSS:
		draw_arms(cx, cy, gap, len);
		break;
	case STYLE_DYN_CIRCLE:
		draw_circle(cx, cy, gap + dyn);
		break;
	case STYLE_STATIC_CIRCLE:
		draw_circle(cx, cy, gap);
		break;
	case STYLE_DYN_QUAD:
		/* Four fixed bars, and a layer that opens as the accuracy drops. */
		draw_arms(cx, cy, gap, len);
		draw_arms(cx, cy, gap + len + 2 + dyn, len > 3 ? len / 2 : 2);
		break;
	case STYLE_STATIC_SQUARE: {
		int s = gap > 1 ? gap : 1;
		bar(cx - s - th, cy - s - th, 2 * s + 2 * th, th);
		bar(cx - s - th, cy + s, 2 * s + 2 * th, th);
		bar(cx - s - th, cy - s, th, 2 * s);
		bar(cx + s, cy - s, th, 2 * s);
		break;
	}
	case STYLE_STATIC_QUADRANT: {
		int s = gap > 1 ? gap : 1, q = g_set.quadrant;
		bar(cx - s - q, cy - s - th, q, th);
		bar(cx - s - th, cy - s - q, th, q - th);
		bar(cx + s, cy - s - th, q, th);
		bar(cx + s, cy - s - q, th, q - th);
		bar(cx - s - q, cy + s, q, th);
		bar(cx - s - th, cy + s + th, th, q - th);
		bar(cx + s, cy + s, q, th);
		bar(cx + s, cy + s + th, th, q - th);
		break;
	}
	default:
		break;
	}

	if (g_set.dot || style == STYLE_DOT)
		bar(cx - half, cy - half, th, th);
}

/* ---------- Builder panel ---------- */

enum { ROW_CHOICE, ROW_SLIDER, ROW_TOGGLE, ROW_BUTTONS };

typedef struct { const char *label; int type; int *value; int min, max; const char *const *names; } row_t;

static const char *const g_outlineNames[3] = {"Off", "Full", "Half"};
static const char *const g_previewNames[3] = {"Off", "Moving", "Firing"};
static const char *const g_offOn[2] = {"Off", "On"};

static const row_t g_rows[] = {
	{"Style", ROW_CHOICE, &g_set.style, 0, STYLE_COUNT - 1, g_styleNames},
	{"Length", ROW_SLIDER, &g_set.length, 0, 60, 0},
	{"Thickness", ROW_SLIDER, &g_set.thickness, 1, 16, 0},
	{"Gap", ROW_SLIDER, &g_set.gap, -20, 60, 0},
	{"Center dot", ROW_TOGGLE, &g_set.dot, 0, 1, g_offOn},
	{"T style", ROW_TOGGLE, &g_set.tstyle, 0, 1, g_offOn},
	{"Follow recoil", ROW_TOGGLE, &g_set.recoil, 0, 1, g_offOn},
	{"Open when moving", ROW_TOGGLE, &g_set.openMoving, 0, 1, g_offOn},
	{"Red", ROW_SLIDER, &g_set.r, 0, 255, 0},
	{"Green", ROW_SLIDER, &g_set.g, 0, 255, 0},
	{"Blue", ROW_SLIDER, &g_set.b, 0, 255, 0},
	{"Alpha", ROW_SLIDER, &g_set.a, 0, 255, 0},
	{"Outline", ROW_CHOICE, &g_set.outline, 0, 2, g_outlineNames},
	{"Outline red", ROW_SLIDER, &g_set.or_, 0, 255, 0},
	{"Outline green", ROW_SLIDER, &g_set.og, 0, 255, 0},
	{"Outline blue", ROW_SLIDER, &g_set.ob, 0, 255, 0},
	{"Outline alpha", ROW_SLIDER, &g_set.oa, 0, 255, 0},
	{"Spread limit", ROW_SLIDER, &g_set.limit, 0, 200, 0},
	{"Spread scale %", ROW_SLIDER, &g_set.scale, 5, 200, 0},
	{"Quadrant size", ROW_SLIDER, &g_set.quadrant, 2, 40, 0},
	{"Preview", ROW_CHOICE, &g_preview, 0, 2, g_previewNames},
	{0, ROW_BUTTONS, 0, 0, 0, 0},
};
#define ROW_COUNT ((int)(sizeof(g_rows) / sizeof(g_rows[0])))

static const char *const g_buttons[4] = {"Reset", "Copy code", "Paste code", "Close"};

/* Panel layout, from the screen size. */
static int g_px, g_py, g_pw, g_rowH, g_labelW, g_charH;

/* iCharHeight is not the height of the console font: measure the font. */
static int char_height(void)
{
	if (!g_charH) {
		int w = 0, h = 0;
		ENGINE(stringlen_fn, ENG_DRAWSTRINGLEN)("Ag", &w, &h);
		g_charH = h > 0 ? h : 16;
	}
	return g_charH;
}

static void layout(void)
{
	int ch = char_height();
	g_px = g_screen.iHeight / 30;
	g_rowH = ch + ch / 2 + 4;
	g_pw = ch * 32;
	g_labelW = ch * 11;
	g_py = (g_screen.iHeight - (ROW_COUNT + 2) * g_rowH) / 2;
	if (g_py < 8)
		g_py = 8;
}

static void text(int x, int y, const char *s, float r, float g, float b)
{
	ENGINE(drawcolor_fn, ENG_DRAWCOLOR)(r, g, b);
	ENGINE(drawstring_fn, ENG_DRAWSTRING)(x, y, s);
}

static int row_y(int row)
{
	return g_py + (row + 1) * g_rowH + g_rowH / 2;
}

static void slider_area(int *x, int *w)
{
	*x = g_px + g_labelW;
	*w = g_pw - g_labelW - char_height() * 4;
}

static int hit(int x, int y, int w, int h)
{
	return g_cursorX >= x && g_cursorX < x + w && g_cursorY >= y && g_cursorY < y + h;
}

static void do_copy(void)
{
	char code[64];
	make_code(code);
	if (g_sdlSetClip)
		g_sdlSetClip(code);
	snprintf(g_status, sizeof(g_status), "Copied: %s", code);
	ENGINE(consoleprint_fn, ENG_CONSOLEPRINT)(code);
	ENGINE(consoleprint_fn, ENG_CONSOLEPRINT)("\n");
}

static void do_paste(void)
{
	char *code = g_sdlGetClip ? g_sdlGetClip() : 0;
	if (code && read_code(code)) {
		snprintf(g_status, sizeof(g_status), "Code read");
		save_settings();
	} else {
		snprintf(g_status, sizeof(g_status), "No valid CS2 code in the clipboard");
	}
}

static void panel_close(void)
{
	g_panel = 0;
	g_preview = 0;
	g_active = -1;
	g_mouseDown = 0;
	save_settings();
	if (g_realActivateMouse)
		g_realActivateMouse();
}

static void panel_open(void)
{
	g_panel = 1;
	g_status[0] = 0;
	/* The panel builds this crosshair: with the native one also on, there are two. */
	if (!g_set.enabled) {
		g_set.enabled = 1;
		apply_hide();
		save_settings();
		snprintf(g_status, sizeof(g_status), "Crosshair is on again (F3 turns it off)");
	}
	g_cursorX = g_screen.iWidth / 2;
	g_cursorY = g_screen.iHeight / 2;
	layout();
	char info[96];
	snprintf(info, sizeof(info), "panel x=%d y=%d w=%d row=%d label=%d char=%d", g_px, g_py, g_pw, g_rowH, g_labelW, char_height());
	log_line("%s", info);
	if (g_realDeactivateMouse)
		g_realDeactivateMouse();
	if (g_sdlRelMouse)
		g_sdlRelMouse(0, 0);
}

static void press_button(int index)
{
	switch (index) {
	case 0:
		g_set = g_defaults;
		apply_hide();
		snprintf(g_status, sizeof(g_status), "Default settings");
		break;
	case 1:
		do_copy();
		break;
	case 2:
		do_paste();
		break;
	default:
		panel_close();
		break;
	}
}

static void step_row(int row, int delta)
{
	const row_t *r = &g_rows[row];
	if (r->type == ROW_BUTTONS)
		return;
	int v = *r->value + delta;
	if (r->type == ROW_CHOICE || r->type == ROW_TOGGLE)
		v = v > r->max ? r->min : (v < r->min ? r->max : v);
	*r->value = clampi(v, r->min, r->max);
}

static void slider_from_mouse(int row)
{
	const row_t *r = &g_rows[row];
	int x, w;
	slider_area(&x, &w);
	float t = clampf((float)(g_cursorX - x) / (float)w, 0.0f, 1.0f);
	*r->value = r->min + (int)(t * (float)(r->max - r->min) + 0.5f);
}

static void panel_click(void)
{
	int x, w;
	slider_area(&x, &w);
	for (int row = 0; row < ROW_COUNT; row++) {
		int y = row_y(row);
		if (!hit(g_px, y, g_pw, g_rowH))
			continue;
		g_keyRow = row;
		const row_t *r = &g_rows[row];
		if (r->type == ROW_BUTTONS) {
			int bw = g_pw / 4;
			for (int i = 0; i < 4; i++)
				if (hit(g_px + i * bw, y, bw, g_rowH))
					press_button(i);
		} else if (r->type == ROW_SLIDER) {
			if (g_cursorX >= x - 4) {
				g_active = row;
				slider_from_mouse(row);
			}
		} else {
			step_row(row, g_cursorX < x + w / 2 && r->type == ROW_CHOICE ? -1 : 1);
		}
		return;
	}
}

static void draw_panel(void)
{
	char value[64];
	int ch = char_height();
	layout();
	int x, w;
	slider_area(&x, &w);
	int top = g_py, height = (ROW_COUNT + 2) * g_rowH + g_rowH / 2;

	if (g_active >= 0 && g_mouseDown)
		slider_from_mouse(g_active);

	rect(g_px, top, g_pw, height, 16, 20, 26, 225);
	rect(g_px, top, g_pw, 2, 222, 155, 53, 255);
	text(g_px + ch, top + g_rowH / 3, "CROSSHAIR", 0.87f, 0.61f, 0.21f);

	for (int row = 0; row < ROW_COUNT; row++) {
		const row_t *r = &g_rows[row];
		int y = row_y(row), ty = y + (g_rowH - ch) / 2;
		int hover = hit(g_px, y, g_pw, g_rowH);
		if (hover || row == g_keyRow)
			rect(g_px + 2, y, g_pw - 4, g_rowH, 255, 255, 255, hover ? 22 : 12);

		if (r->type == ROW_BUTTONS) {
			int bw = g_pw / 4;
			for (int i = 0; i < 4; i++) {
				int bx = g_px + i * bw + 4, on = hit(bx, y, bw - 8, g_rowH);
				rect(bx, y + 2, bw - 8, g_rowH - 4, on ? 222 : 60, on ? 155 : 66, on ? 53 : 76, 255);
				text(bx + 6, ty, g_buttons[i], 1.0f, 1.0f, 1.0f);
			}
			continue;
		}

		text(g_px + ch, ty, r->label, 0.86f, 0.88f, 0.90f);
		if (r->type == ROW_SLIDER) {
			int bary = y + g_rowH / 2 - 2;
			float t = (float)(*r->value - r->min) / (float)(r->max - r->min);
			rect(x, bary, w, 4, 70, 76, 86, 255);
			rect(x, bary, (int)(t * (float)w), 4, 222, 155, 53, 255);
			rect(x + (int)(t * (float)w) - 3, y + g_rowH / 2 - 7, 6, 14, 240, 240, 240, 255);
			snprintf(value, sizeof(value), "%d", *r->value);
			text(x + w + ch, ty, value, 1.0f, 1.0f, 1.0f);
		} else {
			snprintf(value, sizeof(value), "<  %s  >", r->names[*r->value - r->min]);
			text(x, ty, value, 1.0f, 1.0f, 1.0f);
		}
	}

	if (g_status[0])
		text(g_px + ch, row_y(ROW_COUNT) + (g_rowH - ch) / 2, g_status, 0.6f, 0.9f, 0.6f);
	else
		text(g_px + ch, row_y(ROW_COUNT) + (g_rowH - ch) / 2, "Esc = save and close. Arrows or mouse.", 0.6f, 0.62f, 0.66f);

	/* Mouse cursor. */
	if (g_sdlRelMouse) {
		int dx = 0, dy = 0;
		g_sdlRelMouse(&dx, &dy);
		g_cursorX = clampi(g_cursorX + dx, 0, g_screen.iWidth - 1);
		g_cursorY = clampi(g_cursorY + dy, 0, g_screen.iHeight - 1);
	}
	/* An arrow pointer: a "+" looks like a second crosshair. The tip is at the
	 * cursor position. Size follows the screen height. */
	int size = clampi(g_screen.iHeight / 48, 12, 40);
	for (int i = 0; i < size; i++) {
		int width = i * 2 / 3 + 1;
		rect(g_cursorX - 1, g_cursorY + i, width + 2, 1, 0, 0, 0, 255);
		if (i > 0 && i < size - 1)
			rect(g_cursorX, g_cursorY + i, width, 1, 255, 255, 255, 255);
	}
}

/* ---------- Commands ---------- */

static const char *arg(int index)
{
	return ENGINE(argv_fn, ENG_CMD_ARGV)(index);
}

static void cmd_builder(void)
{
	if (g_panel)
		panel_close();
	else
		panel_open();
}

static void cmd_toggle(void)
{
	g_set.enabled = !g_set.enabled;
	apply_hide();
	save_settings();
	snprintf(g_notice, sizeof(g_notice), "%s", g_set.enabled
		? "CS2 crosshair ON (F3)" : "CS2 crosshair OFF - native crosshair (F3)");
	g_noticeNew = 1;
	ENGINE(consoleprint_fn, ENG_CONSOLEPRINT)(g_notice);
	ENGINE(consoleprint_fn, ENG_CONSOLEPRINT)("\n");
}

static void cmd_set(void)
{
	if (ENGINE(argc_fn, ENG_CMD_ARGC)() < 3)
		return;
	int value = 0;
	sscanf(arg(2), "%d", &value);
	set_key(arg(1), value);
	apply_hide();
	save_settings();
}

static void cmd_code(void)
{
	char code[64];
	make_code(code);
	ENGINE(consoleprint_fn, ENG_CONSOLEPRINT)(code);
	ENGINE(consoleprint_fn, ENG_CONSOLEPRINT)("\n");
}

static void cmd_import(void)
{
	if (ENGINE(argc_fn, ENG_CMD_ARGC)() >= 2 && read_code(arg(1))) {
		apply_hide();
		save_settings();
		ENGINE(consoleprint_fn, ENG_CONSOLEPRINT)("Crosshair code read\n");
	} else {
		ENGINE(consoleprint_fn, ENG_CONSOLEPRINT)("Not a valid crosshair code\n");
	}
}

static void cmd_ui_mouse(void)
{
	if (ENGINE(argc_fn, ENG_CMD_ARGC)() < 4 || !g_panel)
		return;
	int x = 0, y = 0, down = 0;
	sscanf(arg(1), "%d", &x);
	sscanf(arg(2), "%d", &y);
	sscanf(arg(3), "%d", &down);
	g_cursorX = x;
	g_cursorY = y;
	if (down && !g_mouseDown)
		panel_click();
	if (!down)
		g_active = -1;
	g_mouseDown = down;
}

/* ---------- Career menus ----------
 *
 * In a career match, the round end menu and the match end menu close on
 * every command. ESC sends "Cancel" and Enter sends "Ok". The Surrender
 * question box also sends its ESC and Enter commands up to the round end
 * menu. Then the menu closes, but the server still waits for
 * career_continue, and the game cannot continue.
 *
 * The wrapper puts its own OnCommand function into the vtables of the two
 * menus. It ignores "Cancel" and "Ok" and gives all other commands to the
 * real function. The menu buttons send other commands (career_continue,
 * disconnect, surrender, career_restart, career_choosemap), so they work
 * as before.
 *
 * The addresses are from the Steam build of czero/cl_dlls/client.so. Before
 * the change, the wrapper makes sure that each vtable slot holds the
 * expected function. If not, it changes nothing and writes a log line.
 */

#define REAL_F_ADDR        0x000a5530   /* exported F, to identify the build */
#define VTABLE_ONCOMMAND   (8 + 0x160)  /* 2 header words, then slot 88 */
#define ROUNDEND_VTABLE    0x0017fbb8   /* _ZTV21CCSCareerRoundEndMenu */
#define ROUNDEND_ONCOMMAND 0x000840c0   /* CCSCareerRoundEndMenu::OnCommand */
#define MATCHEND_VTABLE    0x0017f344   /* _ZTV21CCSCareerMatchEndMenu */
#define MATCHEND_ONCOMMAND 0x00082610   /* CCSCareerMatchEndMenu::OnCommand */
#define PAGE_SIZE          4096UL
#define PROT_READ          1
#define PROT_WRITE         2
#define PROT_EXEC          4

/* A C++ member function on Linux i386: "this" is the first stack argument. */
typedef void (*menu_command_fn)(void *self, const char *command);
static menu_command_fn g_realRoundCommand, g_realMatchCommand;

static int key_command(const char *command)
{
	return command && (!strcasecmp(command, "Cancel") || !strcasecmp(command, "Ok"));
}

static void my_round_command(void *self, const char *command)
{
	if (key_command(command))
		return;
	g_realRoundCommand(self, command);
}

static void my_match_command(void *self, const char *command)
{
	if (key_command(command))
		return;
	g_realMatchCommand(self, command);
}

static void patch_slot(char *base, unsigned int vtable, unsigned int real, menu_command_fn mine,
	menu_command_fn *keep, const char *name)
{
	void **slot = (void **)(base + vtable + VTABLE_ONCOMMAND);
	if (*slot != (void *)(base + real)) {
		log_line("career menu: %s not changed, unknown vtable value", name);
		return;
	}
	/* The vtable is in the read-only segment. The slot does not cross a page. */
	void *page = (void *)((unsigned long)slot & ~(PAGE_SIZE - 1));
	if (mprotect(page, PAGE_SIZE, PROT_READ | PROT_WRITE | PROT_EXEC)) {
		log_line("career menu: %s not changed, mprotect failed", name);
		return;
	}
	*keep = (menu_command_fn)*slot;
	*slot = (void *)mine;
	mprotect(page, PAGE_SIZE, PROT_READ | PROT_EXEC);
	log_line("career menu: %s keeps open on ESC and Enter", name);
}

/* ---------- Radar spotting ----------
 *
 * The server plugin radar_spot.amxx sends the stock Radar message (player
 * index and position) for each enemy that the team can see, 5 times each
 * second. The client stores the position for any player, but
 * CHudHealth::DrawRadar draws only the players whose team name is the same
 * as the local team name (a strcmp call in its player loop).
 *
 * The wrapper changes two calls in that loop:
 *   - the strcmp call: an enemy with a Radar message in the last
 *     SPOT_HOLD seconds counts as "same team", so the loop draws it;
 *   - the DrawRadarDot call: such an enemy gets a red dot.
 * The loop calls strcmp for each player before DrawRadarDot, so the
 * strcmp function remembers if the current player is a spotted enemy.
 */

#define RADAR_STRCMP_CALL  0x000b0640   /* in CHudHealth::DrawRadar */
#define RADAR_DOT_CALL     0x000b08d1   /* in CHudHealth::DrawRadar */
#define RADAR_DOT_FUNC     0x000b01a0   /* CHudHealth::DrawRadarDot */
#define EXTRA_INFO_TEAM    0x001f944c   /* g_PlayerExtraInfo[0].teamname */
#define EXTRA_INFO_SIZE    0x74
#define EXTRA_INFO_COUNT   34
#define SPOT_HOLD          0.6f
#define ENEMY_R 255
#define ENEMY_G 40
#define ENEMY_B 40

typedef int (*strcmp_fn)(const char *a, const char *b);
typedef void (*radardot_fn)(void *self, int x, int y, float z, int size, int flags,
	int r, int g, int b, int a);

static strcmp_fn g_realRadarCmp;
static radardot_fn g_realRadarDot;
static char *g_extraTeam;
static float g_clientTime, g_radarSeen[EXTRA_INFO_COUNT];
static int g_radarEnemy;

static int msg_radar(const char *name, int size, void *buffer)
{
	int id = *(unsigned char *)buffer;
	if (id < EXTRA_INFO_COUNT)
		g_radarSeen[id] = g_clientTime;
	radar_note(id, buffer, size);
	return g_realRadar(name, size, buffer);
}

static int my_radar_cmp(const char *localTeam, const char *otherTeam)
{
	int result = g_realRadarCmp(localTeam, otherTeam);
	g_radarEnemy = 0;
	if (result == 0 || !g_extraTeam)
		return result;
	int offset = otherTeam - g_extraTeam;
	if (offset < 0 || offset % EXTRA_INFO_SIZE)
		return result;
	int id = offset / EXTRA_INFO_SIZE;
	float seen = id < EXTRA_INFO_COUNT ? g_radarSeen[id] : 0.0f;
	if (seen > 0.0f && seen <= g_clientTime && g_clientTime - seen < SPOT_HOLD) {
		g_radarEnemy = 1;
		return 0;
	}
	return result;
}

static void my_radar_dot(void *self, int x, int y, float z, int size, int flags,
	int r, int g, int b, int a)
{
	if (g_radarEnemy) {
		r = ENEMY_R;
		g = ENEMY_G;
		b = ENEMY_B;
	}
	g_realRadarDot(self, x, y, z, size, flags, r, g, b, a);
}

/* Change the target of a "call rel32" instruction, after a check of the old target. */
static int patch_call(char *base, unsigned int site, void *expect, void *mine, void **keep,
	const char *name)
{
	unsigned char *code = (unsigned char *)(base + site);
	int rel;
	if (code[0] != 0xe8) {
		log_line("%s: not changed, no call instruction", name);
		return 0;
	}
	memcpy(&rel, code + 1, 4);
	void *target = code + 5 + rel;
	if (target != expect) {
		log_line("%s: not changed, unknown call target", name);
		return 0;
	}
	void *page = (void *)((unsigned long)code & ~(PAGE_SIZE - 1));
	unsigned int length = (unsigned int)((unsigned long)(code + 5) - (unsigned long)page);
	if (mprotect(page, length, PROT_READ | PROT_WRITE | PROT_EXEC)) {
		log_line("%s: not changed, mprotect failed", name);
		return 0;
	}
	rel = (int)((char *)mine - (char *)(code + 5));
	memcpy(code + 1, &rel, 4);
	mprotect(page, length, PROT_READ | PROT_EXEC);
	*keep = target;
	return 1;
}

static void patch_radar(char *base)
{
	void *dot = base + RADAR_DOT_FUNC;
	if (!patch_call(base, RADAR_DOT_CALL, dot, (void *)my_radar_dot, (void **)&g_realRadarDot,
			"radar dot call"))
		return;
	if (!patch_call(base, RADAR_STRCMP_CALL, (void *)strcmp, (void *)my_radar_cmp,
			(void **)&g_realRadarCmp, "radar team check")) {
		/* Put the dot call back: without the team check it has no use. */
		void *unused;
		patch_call(base, RADAR_DOT_CALL, (void *)my_radar_dot, dot, &unused, "radar dot call undo");
		return;
	}
	g_extraTeam = base + EXTRA_INFO_TEAM;
	log_line("radar: %s", "spotted enemies show as red dots");
}

/* ---------- View model ----------
 *
 * CS2 view model position: the cvars viewmodel_offset_x (right),
 * viewmodel_offset_y (forward) and viewmodel_offset_z (up) move the gun,
 * with the CS2 defaults 2.5, 0 and -1.5. They are saved in config.cfg.
 *
 * Defuse: while you defuse the bomb, the gun goes down out of view, as in
 * CS2. The server shows a defuse with the BarTime (or BarTime2) message.
 * The plant also uses it, so a bar while the current weapon is the C4 does
 * not count.
 */

#define ENG_GETVIEWMODEL   0xd0          /* cl_enginefunc_t::GetViewModel */
#define VIEWMODEL_ORIGIN   0xb48         /* cl_entity_t::origin */
#define CSW_C4             6
#define DEFUSE_DROP        40.0f         /* units down: below the screen */
#define DEFUSE_MOVE_TIME   0.3f          /* seconds to go down or up */
#define FCVAR_ARCHIVE      1

typedef void *(*getviewmodel_fn)(void);

static cvar_t *g_vmOffset[3], *g_viewPunchScale;
static float g_barEnd, g_drop;

static void register_view_cvars(void)
{
	static const char *const names[3] = {
		"viewmodel_offset_x", "viewmodel_offset_y", "viewmodel_offset_z"
	};
	static const char *const defaults[3] = { "2.5", "0", "-1.5" };
	registercvar_fn reg = ENGINE(registercvar_fn, ENG_REGISTERCVAR);
	for (int i = 0; i < 3; i++)
		g_vmOffset[i] = reg(names[i], defaults[i], FCVAR_ARCHIVE);
	g_viewPunchScale = reg("cs2_view_punch", "1", FCVAR_ARCHIVE);
}

static void bar_started(int seconds)
{
	if (seconds > 0 && g_weapon != CSW_C4)
		g_barEnd = g_clientTime + (float)seconds + 0.2f;   /* also ends if no stop message comes */
	else
		g_barEnd = 0.0f;
}

static int msg_bartime(const char *name, int size, void *buffer)
{
	bar_started(*(short *)buffer);
	return g_realBarTime(name, size, buffer);
}

static int msg_bartime2(const char *name, int size, void *buffer)
{
	bar_started(*(short *)buffer);
	return g_realBarTime2(name, size, buffer);
}

/* Call after the real V_CalcRefdef, which places the view model. */
static void move_viewmodel(ref_params_t *params)
{
	/* In these states the client does not place the view model again, so
	 * an offset would add up from frame to frame. */
	if (params->paused || params->intermission || params->spectator)
		return;
	int defusing = g_barEnd > 0.0f && g_clientTime < g_barEnd && g_health > 0 && !g_spectator;
	float step = params->frametime / DEFUSE_MOVE_TIME;
	g_drop = defusing ? g_drop + step : g_drop - step;
	g_drop = clampf(g_drop, 0.0f, 1.0f);
	float ease = g_drop * g_drop * (3.0f - 2.0f * g_drop);

	float right = g_vmOffset[0] ? g_vmOffset[0]->value : 0.0f;
	float ahead = g_vmOffset[1] ? g_vmOffset[1]->value : 0.0f;
	float upward = (g_vmOffset[2] ? g_vmOffset[2]->value : 0.0f) - ease * DEFUSE_DROP;
	if (right == 0.0f && ahead == 0.0f && upward == 0.0f)
		return;

	char *view = ENGINE(getviewmodel_fn, ENG_GETVIEWMODEL)();
	if (!view)
		return;
	float *origin = (float *)(view + VIEWMODEL_ORIGIN);
	for (int i = 0; i < 3; i++)
		origin[i] += params->right[i] * right + params->forward[i] * ahead + params->up[i] * upward;
}

/* ---------- Silent reload ----------
 *
 * silent_reload.amxx sends SilentRld 1 when you hold the reload key in a
 * reload, and SilentRld 0 when the silent part ends. While it is 1:
 *   - your reload sounds (studio event 5004 on the view model) do not play;
 *   - the gun animation runs at SILENT_SPEED, the same as the server timers.
 *
 * The engine (hw.so, R_DrawViewModel) sets the view model framerate to 1 and
 * its animtime to a global "weapon start time" on each frame. So the wrapper
 * moves that global forward by (1 - SILENT_SPEED) of each frame time. The
 * address is from the Steam build of hw.so; the wrapper checks the
 * instruction that reads it before it uses it.
 */

#define SILENT_SPEED        0.5f
#define STUDIO_EVENT_SOUND  5004
#define HW_CREATEINTERFACE  0x001bf570   /* exported, to identify the build */
#define HW_READ_STARTTIME   0x0016dc47   /* R_DrawViewModel: flds weaponstarttime */
#define HW_WEAPONSTARTTIME  0x00dd5350

typedef struct { int frame, event, type; char options[64]; } studioevent_t;
typedef void (*studioevent_fn)(const studioevent_t *event, const void *entity);

static studioevent_fn g_realStudioEvent;
static float *g_weaponStartTime;

static int msg_silentrld(const char *name, int size, void *buffer)
{
	g_silentReload = *(unsigned char *)buffer != 0;
	return 1;
}

static void find_weapon_start_time(void)
{
	Dl_info info;
	void *engineFn = ENGINE(void *, ENG_FILLRGBA);
	if (!engineFn || !dladdr(engineFn, &info) || !info.dli_fname) {
		log_line("silent reload: %s", "engine library not found, normal animation speed");
		return;
	}
	char *base = info.dli_fbase;
	void *engine = dlopen(info.dli_fname, RTLD_NOW | RTLD_NOLOAD);
	void *create = engine ? dlsym(engine, "CreateInterface") : 0;
	if ((char *)create - base != HW_CREATEINTERFACE) {
		log_line("silent reload: unknown engine build (%s), normal animation speed", info.dli_fname);
		return;
	}
	unsigned char *code = (unsigned char *)(base + HW_READ_STARTTIME);
	unsigned int operand;
	memcpy(&operand, code + 2, 4);
	if (code[0] != 0xd9 || code[1] != 0x05 || operand != (unsigned int)(base + HW_WEAPONSTARTTIME)) {
		log_line("silent reload: %s", "unknown engine code, normal animation speed");
		return;
	}
	g_weaponStartTime = (float *)(base + HW_WEAPONSTARTTIME);
	log_line("silent reload: %s", "engine weapon start time found");
}

static void slow_reload_animation(ref_params_t *params)
{
	if (!g_silentReload || !g_weaponStartTime || params->paused)
		return;
	/* 0 = a new animation starts; the engine sets the time on the next draw. */
	if (*g_weaponStartTime != 0.0f)
		*g_weaponStartTime += params->frametime * (1.0f - SILENT_SPEED);
}

static void my_studioevent(const studioevent_t *event, const void *entity)
{
	if (g_silentReload && event && event->event == STUDIO_EVENT_SOUND
		&& entity == ENGINE(getviewmodel_fn, ENG_GETVIEWMODEL)())
		return;
	g_realStudioEvent(event, entity);
}

/* ---------- Recoil view ----------
 *
 * CZ recoil: the bullets go along the view + the server punch. The screen
 * keeps 45% of the punch when the crosshair follows the recoil.
 *
 * CS2 recoil (cs2_weapons.amxx on the local server): the server punch is
 * already the 45% screen part, so the screen keeps all of it, and the bullets
 * go to SERVER_BULLETS_PER_PUNCH x the punch. Each shot also kicks the
 * screen up (CS:GO weapon_recoil_view_punch_extra); the bullets do not move.
 * The client computes this kick in each frame, so it is smooth at any frame
 * rate.
 */
static float g_viewKick, g_viewKickTime;   /* pitch, negative = up */

/* The local server shares its cvars with the client. On another server the
 * cvars do not exist, and GetCvarFloat gives 0. */
static int server_cs2_recoil(void)
{
	getcvarfloat_fn get = ENGINE(getcvarfloat_fn, ENG_GETCVARFLOAT);
	return get("cs2_weapons") != 0.0f && get("cs2_weapons_recoil") != 0.0f;
}

/* The screen kick of the shots at this time, in degrees. */
static float shot_view_kick(float time)
{
	float dt = time - g_viewKickTime;
	g_viewKickTime = time;
	if (dt > 0.0f)
		g_viewKick *= exp_neg(dt * VIEW_PUNCH_DECAY);
	float scale = g_viewPunchScale ? g_viewPunchScale->value : 1.0f;
	g_viewKick -= g_shotKicks * VIEW_PUNCH_EXTRA * scale;
	g_shotKicks = 0.0f;
	return g_viewKick;
}

static float angle_diff(float a, float b)
{
	float d = a - b;
	if (d > 180.0f)
		d -= 360.0f;
	else if (d < -180.0f)
		d += 360.0f;
	return d;
}

/* Sets the screen angles and the crosshair offset: where the bullets go,
 * relative to the screen centre. */
static void recoil_view(ref_params_t *params)
{
	int cs2 = server_cs2_recoil();
	float shotKick = shot_view_kick(params->time);
	if (!cs2)
		shotKick = g_viewKick = 0.0f;

	g_recoilOffset[0] = g_recoilOffset[1] = 0.0f;
	if (g_spectator || g_health <= 0)
		return;
	int follow = g_set.enabled && g_set.recoil && g_fov >= 90;
	for (int i = 0; i < 2; i++) {
		/* The client adds the server punch to the view. */
		float punch = angle_diff(params->viewangles[i], params->cl_viewangles[i]);
		float screen, bullets;
		if (cs2) {
			screen = punch + (i == 0 ? shotKick : 0.0f);
			bullets = params->punchangle[i] * SERVER_BULLETS_PER_PUNCH;
		} else {
			screen = follow ? punch * VIEW_TRACKING : punch;
			bullets = params->punchangle[i];
		}
		params->viewangles[i] = params->cl_viewangles[i] + screen;
		if (follow)
			g_recoilOffset[i] = bullets - screen;
	}
}

/* ---------- Round state ----------
 *
 * ResetHUD comes at each spawn, also on a new map. The client time starts
 * again on a new map, so end times from the old map are not valid: a defuse
 * bar end at 1500 s would keep the gun down for 25 minutes. A silent reload
 * that was on during a map change never gets its SilentRld 0.
 */
static int msg_resethud(const char *name, int size, void *buffer)
{
	g_barEnd = 0.0f;
	g_drop = 0.0f;
	g_silentReload = 0;
	g_viewKick = g_viewKickTime = g_shotKicks = 0.0f;
	for (int i = 0; i < EXTRA_INFO_COUNT; i++)
		g_radarSeen[i] = 0.0f;
	radar_round_reset();
	return g_realResetHUD(name, size, buffer);
}

#include "cs2_radar.c"

static void patch_client(void)
{
	Dl_info info;
	void *f = dlsym(g_real, "F");
	if (!f || !dladdr(f, &info) || (char *)f - (char *)info.dli_fbase != REAL_F_ADDR) {
		log_line("client patches: %s", "not changed, unknown client build");
		return;
	}
	char *base = info.dli_fbase;
	patch_slot(base, ROUNDEND_VTABLE, ROUNDEND_ONCOMMAND, my_round_command, &g_realRoundCommand,
		"round end menu");
	patch_slot(base, MATCHEND_VTABLE, MATCHEND_ONCOMMAND, my_match_command, &g_realMatchCommand,
		"match end menu");
	patch_radar(base);
}

/* ---------- Client entries ---------- */

static int my_init(void *engine, int version)
{
	g_engine = engine;
	memcpy(g_engineCopy, engine, sizeof(g_engineCopy));
	*(hookmsg_fn *)(g_engineCopy + ENG_HOOKUSERMSG) = my_hookmsg;
	*(addcommand_fn *)(g_engineCopy + ENG_ADDCOMMAND) = my_addcommand;
	load_settings();
	return g_realInit(g_engineCopy, version);
}

static int my_hudinit(void)
{
	int ret = g_realHudInit();
	addcommand_fn add = ENGINE(addcommand_fn, ENG_ADDCOMMAND);
	add("xhair_builder", cmd_builder);
	add("xhair_toggle", cmd_toggle);
	add("xhair_set", cmd_set);
	add("xhair_code", cmd_code);
	add("xhair_import", cmd_import);
	add("xhair_ui_mouse", cmd_ui_mouse);
	register_cvars();
	register_view_cvars();
	radar_init();
	/* Our own message from silent_reload.amxx: the real client does not hook it. */
	ENGINE(hookmsg_fn, ENG_HOOKUSERMSG)("SilentRld", msg_silentrld);
	find_weapon_start_time();
	/* The engine already has SDL loaded; this returns the same library. */
	void *sdl = dlopen("libSDL2-2.0.so.0", RTLD_NOW);
	if (sdl) {
		g_sdlRelMouse = dlsym(sdl, "SDL_GetRelativeMouseState");
		g_sdlSetClip = dlsym(sdl, "SDL_SetClipboardText");
		g_sdlGetClip = dlsym(sdl, "SDL_GetClipboardText");
	}
	log_line("HUD_Init, SDL mouse %s", g_sdlRelMouse ? "found" : "missing");
	return ret;
}

static void my_refdef(ref_params_t *params)
{
	g_realRefdef(params);
	g_onground = params->onground;
	g_speed = sqrtf_(params->simvel[0] * params->simvel[0] + params->simvel[1] * params->simvel[1]);
	g_vertical = params->simvel[2];
	g_viewHeight = params->viewheight[2];
	g_spectator = params->spectator;
	g_health = params->health;
	move_viewmodel(params);
	slow_reload_animation(params);
	recoil_view(params);
	radar_view(params);
}

static int my_redraw(float time, int intermission)
{
	g_clientTime = time;
	int ret = g_realRedraw(time, intermission);

	g_screen.iSize = sizeof(g_screen);
	ENGINE(screeninfo_fn, ENG_GETSCREENINFO)(&g_screen);
	sync_cvars();
	update_penalty(time);
	radar_draw(intermission);

	if (g_preview) {
		/* One cycle in 1.5 s, up and down. */
		float t = time / 1.5f;
		t -= (float)(int)t;
		g_previewPhase = t < 0.5f ? t * 2.0f : (1.0f - t) * 2.0f;
	}

	int hidden = !g_set.enabled || intermission || g_spectator || g_health <= 0 || !g_weapon
		|| g_fov < 90 || (g_hideFlags & (HIDEHUD_WEAPONS | HIDEHUD_ALL));
	if (!hidden || g_panel)
		draw_crosshair(g_screen.iWidth / 2, g_screen.iHeight / 2);
	if (g_panel)
		draw_panel();

	if (g_noticeNew) {
		g_noticeNew = 0;
		g_noticeEnd = time + 2.0f;
	}
	if (g_notice[0] && time < g_noticeEnd && g_noticeEnd - time <= 2.0f) {
		int length = 0;
		while (g_notice[length])
			length++;
		int ch = char_height();
		text(g_screen.iWidth / 2 - length * ch / 4, g_screen.iHeight / 3, g_notice, 0.6f, 0.95f, 0.6f);
	} else {
		g_noticeEnd = 0.0f;
	}
	return ret;
}

static int my_key(int down, int key, const char *binding)
{
	if (!g_panel)
		return g_realKey(down, key, binding);

	if (key == K_MOUSE1) {
		if (down)
			panel_click();
		else
			g_active = -1;
		g_mouseDown = down;
		return 0;
	}
	if (!down)
		return g_realKey(down, key, binding);

	switch (key) {
	case K_ESCAPE:
		panel_close();
		return 0;
	case K_UPARROW:
		g_keyRow = (g_keyRow + ROW_COUNT - 1) % ROW_COUNT;
		return 0;
	case K_DOWNARROW:
		g_keyRow = (g_keyRow + 1) % ROW_COUNT;
		return 0;
	case K_LEFTARROW:
	case K_MWHEELDOWN:
		step_row(g_keyRow, -1);
		return 0;
	case K_RIGHTARROW:
	case K_MWHEELUP:
	case K_ENTER:
		step_row(g_keyRow, 1);
		return 0;
	default:
		break;
	}
	/* The console key and the panel key still work. */
	if (binding && (!strcmp(binding, "toggleconsole") || !strcmp(binding, "xhair_builder")))
		return g_realKey(down, key, binding);
	return 0;
}

/* The view does not turn while the panel is open. */
static void my_createmove(float frametime, void *cmd, int active)
{
	if (!g_panel) {
		g_realCreateMove(frametime, cmd, active);
		return;
	}
	float angles[3];
	ENGINE(angles_fn, ENG_GETVIEWANGLES)(angles);
	g_realCreateMove(frametime, cmd, active);
	ENGINE(angles_fn, ENG_SETVIEWANGLES)(angles);
}

static void load_real(void)
{
	if (g_real)
		return;
	g_real = dlopen(REAL_CLIENT, RTLD_NOW);
	if (!g_real)
		log_line("load failed: %s", dlerror());
}

static void *swap_entry(void **table, const char *name, void *mine, void **keep)
{
	void *real = dlsym(g_real, name);
	*keep = real;
	for (int i = 0; i < 48; i++) {
		if (table[i] == real && real) {
			table[i] = mine;
			return mine;
		}
	}
	log_line("table entry missing: %s", name);
	return 0;
}

EXPORT void F(void **table)
{
	load_real();
	if (!g_real)
		return;

	((F_fn)dlsym(g_real, "F"))(table);

	/* Find the entries by value, so the wrapper needs no table layout. */
	swap_entry(table, "Initialize", (void *)my_init, (void **)&g_realInit);
	swap_entry(table, "HUD_Init", (void *)my_hudinit, (void **)&g_realHudInit);
	swap_entry(table, "HUD_Redraw", (void *)my_redraw, (void **)&g_realRedraw);
	swap_entry(table, "HUD_Key_Event", (void *)my_key, (void **)&g_realKey);
	swap_entry(table, "V_CalcRefdef", (void *)my_refdef, (void **)&g_realRefdef);
	swap_entry(table, "CL_CreateMove", (void *)my_createmove, (void **)&g_realCreateMove);
	swap_entry(table, "HUD_StudioEvent", (void *)my_studioevent, (void **)&g_realStudioEvent);
	g_realActivateMouse = dlsym(g_real, "IN_ActivateMouse");
	g_realDeactivateMouse = dlsym(g_real, "IN_DeactivateMouse");
	patch_client();
}

EXPORT void *CreateInterface(const char *name, int *ret)
{
	load_real();
	if (!g_realCreateInterface && g_real)
		g_realCreateInterface = dlsym(g_real, "CreateInterface");
	return g_realCreateInterface ? g_realCreateInterface(name, ret) : 0;
}
