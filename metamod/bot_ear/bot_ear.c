/* Bot Ear - Metamod plugin for Counter-Strike: Condition Zero (Linux, i386)
 *
 * CZ bots hear game sounds (footsteps, shots, reloads, doors, grenade
 * bounces ...) through walls: CCSBot::OnEvent only checks the straight
 * distance to the sound. This plugin replaces CCSBot::OnEvent in the
 * CCSBot vtable with a filter:
 *
 *   1. Sounds that are not from a player, sounds from team mates, and
 *      global sounds (range 99999: HE grenade, AWP shot) go to the bot
 *      unchanged.
 *   2. If the bot has a clear line from its eyes to the eyes or the origin
 *      of the source, the bot hears the sound (stock rule).
 *   3. If walls block the line, the sound must travel along the walkable
 *      path (nav mesh). The bot hears it only if the path distance times
 *      bot_ear_path_scale is less than the stock range of the sound.
 *   4. bot_ear_wall > 0 lets a part of the range go through walls
 *      (0.3 = 30% of the stock range, e.g. 330 units for footsteps).
 *
 * 1.1: silent reload support (silent_reload.amxx): the reload noise of a
 * human player waits until the reload key is released, and goes away if
 * the reload ends silently. See "Silent reload" below.
 * 1.2: 1.1 dropped each reload noise of a human player (a time check was
 * wrong by one frame), so bots did not hear it at all. Fixed.
 *
 * The game library (dlls/cs.so) is not stripped. The plugin reads the
 * addresses from its .symtab at load time, so it does not use fixed
 * offsets. If a symbol is missing (game update), the plugin does nothing.
 *
 * Cvars:
 *   bot_ear             1     0 = stock hearing
 *   bot_ear_path_scale  1.0   multiplier for the path distance
 *   bot_ear_wall        0     part of the range heard straight through walls
 *   bot_ear_debug       0     1 = log each blocked sound to
 *                             czero/addons/amxmodx/logs/bot_ear.log,
 *                             2 = also log sounds heard along the path
 *
 * Build: see build.sh (gcc -m32, no standard library; libc functions come
 * from the game process at load time).
 */

typedef unsigned int u32;
typedef unsigned short u16;
typedef unsigned long size_t;

/* libc, resolved from the game process */
extern int open(const char *path, int flags, ...);
extern int close(int fd);
extern long lseek(int fd, long offset, int whence);
extern void *mmap(void *addr, size_t len, int prot, int flags, int fd, long off);
extern int munmap(void *addr, size_t len);
extern int mprotect(void *addr, size_t len, int prot);
extern long write(int fd, const void *buf, size_t n);
extern int snprintf(char *buf, size_t n, const char *fmt, ...);

#define O_RDONLY   0
#define O_WRONLY   1
#define O_CREAT    0100
#define O_APPEND   02000
#define SEEK_END   2
#define PROT_READ  1
#define PROT_WRITE 2
#define PROT_EXEC  4
#define MAP_PRIVATE 2
#define MAP_FAILED ((void *)-1)

struct dl_phdr_info {
	u32 dlpi_addr;
	const char *dlpi_name;
	const void *dlpi_phdr;
	u16 dlpi_phnum;
};
extern int dl_iterate_phdr(int (*cb)(struct dl_phdr_info *, size_t, void *), void *data);

/* 32-bit HLSDK offsets (computed from progdefs.h / eiface.h with -m32) */
#define PEV(ent)            (*(char **)((char *)(ent) + 4))
#define EV_ORIGIN(pev)      ((float *)((pev) + 8))
#define EV_VIEW_OFS(pev)    ((float *)((pev) + 372))
#define EV_FLAGS(pev)       (*(int *)((pev) + 420))
#define EV_NETNAME(pev)     (*(int *)((pev) + 464))
#define EV_EDICT(pev)       (*(void **)((pev) + 520))
#define FL_CLIENT           8
#define PL_TEAM             476	/* CBasePlayer::m_iTeam (linux), as in CBot::IsEnemy */
#define ENG_TRACELINE       124
#define ENG_CVARREGISTER    224
#define ENG_CVARGETPOINTER  464
#define ENG_INDEXOFEDICT    284
#define TR_FRACTION         16
#define TR_SIZE             56
#define GV_TIME             0
#define GV_STRINGBASE       152
#define IGNORE_MONSTERS     1
#define GLOBAL_RANGE        99999.0f
#define CACHE_TIME          0.3f

typedef struct cvar_s {
	const char *name;
	const char *string;
	int flags;
	float value;
	struct cvar_s *next;
} cvar_t;

#define FCVAR_SERVER 4

typedef void (*TraceLineFn)(const float *v1, const float *v2, int noMonsters, void *skip, void *tr);
typedef void (*CVarRegisterFn)(cvar_t *cvar);
typedef cvar_t *(*CVarGetPointerFn)(const char *name);
typedef int (*IndexOfEdictFn)(const void *edict);

/* cs.so functions (i386 cdecl, "this" first) */
typedef void (*OnEventFn)(void *bot, int event, void *entity, void *other);
typedef int (*IsGameEventAudibleFn)(int event, void *entity, void *other, float *range, int *priority, unsigned char *isHostile);
typedef float (*TravelDistanceFn)(const float *startPos, void *startArea, const float *goalPos, void *costFunc);
typedef void *(*GetNearestNavAreaFn)(void *grid, const float *pos, int anyZ);

static TraceLineFn g_traceLine;
static CVarRegisterFn g_cvarRegister;
static CVarGetPointerFn g_cvarGetPointer;
static IndexOfEdictFn g_indexOfEdict;
static char *g_globals;

static OnEventFn g_origOnEvent;
static IsGameEventAudibleFn g_isAudible;
static TravelDistanceFn g_travelDistance;
static GetNearestNavAreaFn g_nearestArea;
static void *g_navGrid;
static void **g_vtableSlot;

static cvar_t cv_enable     = { "bot_ear", "1", FCVAR_SERVER, 0, 0 };
static cvar_t cv_pathScale  = { "bot_ear_path_scale", "1.0", 0, 0, 0 };
static cvar_t cv_wall       = { "bot_ear_wall", "0", 0, 0, 0 };
static cvar_t cv_debug      = { "bot_ear_debug", "0", 0, 0, 0 };

/* The engine keeps its own copy of a registered cvar, so the values are read
 * through the pointers that pfnCVarGetPointer returns after registration. */
static cvar_t *g_cvEnable = &cv_enable, *g_cvPathScale = &cv_pathScale, *g_cvWall = &cv_wall, *g_cvDebug = &cv_debug;

#define PATH_CLEAR  0.0f	/* clear line between bot and source */
#define PATH_NONE  -1.0f	/* walls block the line and there is no walkable path */

/* Sound path per listener and source, kept for CACHE_TIME so footsteps do not
 * run a path search each step. The decision uses the range of each sound. */
static float g_cacheTime[33][33];
static float g_cachePath[33][33];

static int str_eq(const char *a, const char *b)
{
	while (*a && *a == *b) { a++; b++; }
	return *a == *b;
}

static int ends_with(const char *s, const char *tail)
{
	const char *p = s, *q = tail;
	while (*p) p++;
	while (*q) q++;
	while (q > tail) {
		if (p == s) return 0;
		if (*--p != *--q) return 0;
	}
	return 1;
}

static void log_line(const char *text)
{
	int fd = open("czero/addons/amxmodx/logs/bot_ear.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
	if (fd < 0) return;
	const char *p = text;
	while (*p) p++;
	write(fd, text, (size_t)(p - text));
	close(fd);
}

static float game_time(void)
{
	return g_globals ? *(float *)(g_globals + GV_TIME) : 0.0f;
}

static const char *ent_name(char *pev)
{
	if (!g_globals) return "?";
	return *(char **)(g_globals + GV_STRINGBASE) + EV_NETNAME(pev);
}

static float dist3(const float *a, const float *b)
{
	float dx = a[0] - b[0], dy = a[1] - b[1], dz = a[2] - b[2];
	return __builtin_sqrtf(dx * dx + dy * dy + dz * dz);
}

static int line_clear(const float *from, const float *to, void *skip)
{
	union { char raw[TR_SIZE]; float align; } tr;
	g_traceLine(from, to, IGNORE_MONSTERS, skip, tr.raw);
	return *(float *)(tr.raw + TR_FRACTION) >= 1.0f;
}

/* Distance that a sound travels from the source to the bot: PATH_CLEAR for a
 * clear line, else the nav path length, or PATH_NONE without a path. */
static float sound_path(char *botPev, char *srcPev)
{
	float botEye[3], srcEye[3];
	const float *botOrg = EV_ORIGIN(botPev), *srcOrg = EV_ORIGIN(srcPev);
	int i;

	for (i = 0; i < 3; i++) {
		botEye[i] = botOrg[i] + EV_VIEW_OFS(botPev)[i];
		srcEye[i] = srcOrg[i] + EV_VIEW_OFS(srcPev)[i];
	}

	void *skip = EV_EDICT(botPev);
	if (line_clear(botEye, srcEye, skip) || line_clear(botEye, srcOrg, skip))
		return PATH_CLEAR;

	void *area = g_nearestArea(g_navGrid, botOrg, 0);
	if (!area)
		return PATH_NONE;

	char cost[4] = { 0 };
	float path = g_travelDistance(botOrg, area, srcOrg, cost);
	return path < 0.0f ? PATH_NONE : path;
}

static void hear(void *bot, int event, void *entity, void *other)
{
	if (g_cvEnable->value == 0.0f || !entity || !bot)
		goto pass;

	char *srcPev = PEV(entity);
	char *botPev = PEV(bot);
	if (!srcPev || !botPev || !(EV_FLAGS(srcPev) & FL_CLIENT) || srcPev == botPev)
		goto pass;

	/* The stock code ignores sounds from team mates; no path search for them. */
	if (*(int *)((char *)bot + PL_TEAM) == *(int *)((char *)entity + PL_TEAM))
		goto pass;

	float range = 0.0f;
	int priority = 0;
	unsigned char hostile = 0;
	if (!g_isAudible(event, entity, other, &range, &priority, &hostile))
		goto pass;
	if (range >= GLOBAL_RANGE)
		goto pass;

	float straight = dist3(EV_ORIGIN(botPev), EV_ORIGIN(srcPev));
	if (straight >= range)
		goto pass;	/* too far, the stock code ignores it */

	int bi = g_indexOfEdict(EV_EDICT(botPev)), si = g_indexOfEdict(EV_EDICT(srcPev));
	float now = game_time();
	int cacheable = bi > 0 && bi < 33 && si > 0 && si < 33;
	int fromCache = cacheable && now >= g_cacheTime[bi][si] && now - g_cacheTime[bi][si] < CACHE_TIME;
	float path = fromCache ? g_cachePath[bi][si] : sound_path(botPev, srcPev);
	if (cacheable && !fromCache) {
		g_cacheTime[bi][si] = now;
		g_cachePath[bi][si] = path;
	}

	if (path == PATH_CLEAR || straight < range * g_cvWall->value)
		goto pass;

	if (path != PATH_NONE && path * g_cvPathScale->value < range) {
		if (!fromCache && g_cvDebug->value >= 2.0f) {
			char line[256];
			snprintf(line, sizeof line, "%.1f  %s heard %s around a corner: event %d, range %.0f, straight %.0f, path %.0f\n",
				now, ent_name(botPev), ent_name(srcPev), event, range, straight, path);
			log_line(line);
		}
		goto pass;
	}

	if (g_cvDebug->value != 0.0f) {
		char line[256];
		snprintf(line, sizeof line, "%.1f  %s did not hear %s: event %d, range %.0f, straight %.0f, path %.0f%s\n",
			now, ent_name(botPev), ent_name(srcPev), event, range, straight, path,
			fromCache ? " (cached)" : path == PATH_NONE ? " (no path)" : "");
		log_line(line);
	}
	return;

pass:
	g_origOnEvent(bot, event, entity, other);
}

/* ---- Silent reload (silent_reload.amxx) ----
 *
 * The game sends the reload noise (EVENT_WEAPON_RELOADED) when a reload
 * starts. At that time, a tap and a hold of the reload key look the same.
 * So the noise of a human player waits here, for each bot:
 *   - key released: the bots get the noise now (a tap, or a silent reload
 *     that becomes normal);
 *   - key held and the player is in silent_reload_players: it waits;
 *   - key held, not silent, older than RELOAD_GRACE: the bots get it if
 *     the reload was never silent (shotguns), else it goes away (the
 *     silent reload ended while the key was down).
 */

#define EVENT_WEAPON_RELOADED  3
#define EV_BUTTON(pev)      (*(int *)((pev) + 384))
#define FL_FAKECLIENT       0x2000
#define IN_RELOAD           (1 << 13)
#define ED_FREE(ed)         (*(int *)(ed))
#define ED_PRIVATE(ed)      (*(void **)((char *)(ed) + 124))
#define ED_PEV(ed)          ((char *)(ed) + 128)
#define RELOAD_GRACE        0.35f
#define RELOAD_MAX_WAIT     10.0f

typedef struct {
	int active, wasSilent;
	float start;
	void *bot, *botEdict, *src, *srcEdict;
} pending_t;

static pending_t g_pending[33][33];
static int g_pendingCount;
static cvar_t *g_cvSilent;
static int *g_metaResult;

static unsigned int silent_mask(void)
{
	if (!g_cvSilent)
		g_cvSilent = g_cvarGetPointer("silent_reload_players");
	if (!g_cvSilent || !g_cvSilent->string)
		return 0;
	/* Pawn writes the mask as a signed number: with player 32, it is negative. */
	const char *p = g_cvSilent->string;
	int negative = *p == '-';
	if (negative)
		p++;
	unsigned int mask = 0;
	for (; *p >= '0' && *p <= '9'; p++)
		mask = mask * 10 + (unsigned int)(*p - '0');
	return negative ? 0u - mask : mask;
}

/* True if the noise waits; false if it goes to hear() now. */
static int hold_reload(void *bot, void *entity, void *other)
{
	if (!bot || !entity || other)
		return 0;
	char *srcPev = PEV(entity), *botPev = PEV(bot);
	if (!srcPev || !botPev || !(EV_FLAGS(srcPev) & FL_CLIENT) || (EV_FLAGS(srcPev) & FL_FAKECLIENT))
		return 0;
	if (*(int *)((char *)bot + PL_TEAM) == *(int *)((char *)entity + PL_TEAM))
		return 0;
	int bi = g_indexOfEdict(EV_EDICT(botPev)), si = g_indexOfEdict(EV_EDICT(srcPev));
	if (bi <= 0 || bi >= 33 || si <= 0 || si >= 33)
		return 0;

	pending_t *p = &g_pending[bi][si];
	if (!p->active)
		g_pendingCount++;
	p->active = 1;
	p->wasSilent = 0;
	p->start = game_time();
	p->bot = bot;
	p->botEdict = EV_EDICT(botPev);
	p->src = entity;
	p->srcEdict = EV_EDICT(srcPev);
	return 1;
}

static int still_there(void *edict, void *entity)
{
	return edict && !ED_FREE(edict) && ED_PRIVATE(edict) == entity;
}

static void drop(pending_t *p)
{
	p->active = 0;
	g_pendingCount--;
}

static void start_frame(void)
{
	if (g_metaResult)
		*g_metaResult = 1;	/* MRES_IGNORED */
	if (g_pendingCount <= 0)
		return;

	float now = game_time();
	unsigned int mask = silent_mask();
	for (int bi = 1; bi < 33; bi++) {
		for (int si = 1; si < 33; si++) {
			pending_t *p = &g_pending[bi][si];
			if (!p->active)
				continue;
			/* p->start is the time of the player command, which is up to one
			 * frame after the time here (the engine adds the command time
			 * first). Only a large step back means a new map. */
			if (p->start - now > 1.0f || now - p->start > RELOAD_MAX_WAIT
				|| !still_there(p->botEdict, p->bot) || !still_there(p->srcEdict, p->src)) {
				drop(p);
				continue;
			}
			int held = EV_BUTTON(ED_PEV(p->srcEdict)) & IN_RELOAD;
			int silent = (mask >> (si - 1)) & 1;
			if (silent)
				p->wasSilent = 1;
			if (held && silent)
				continue;
			if (held && now - p->start < RELOAD_GRACE)
				continue;
			int give = !held || !p->wasSilent;
			void *bot = p->bot, *src = p->src;
			drop(p);
			if (give)
				hear(bot, EVENT_WEAPON_RELOADED, src, 0);
		}
	}
}

static void hook_OnEvent(void *bot, int event, void *entity, void *other)
{
	if (g_cvEnable->value != 0.0f && event == EVENT_WEAPON_RELOADED && hold_reload(bot, entity, other))
		return;
	hear(bot, event, entity, other);
}

/* ---- symbol lookup in cs.so ---- */

struct find_lib { const char *tail; u32 base; const char *path; };

static int find_lib_cb(struct dl_phdr_info *info, size_t size, void *data)
{
	struct find_lib *f = (struct find_lib *)data;
	(void)size;
	if (info->dlpi_name && ends_with(info->dlpi_name, f->tail)) {
		f->base = info->dlpi_addr;
		f->path = info->dlpi_name;
		return 1;
	}
	return 0;
}

struct symbol { const char *name; u32 value; };

static int read_symbols(const char *path, struct symbol *syms, int count)
{
	int fd = open(path, O_RDONLY);
	if (fd < 0) return 0;
	long size = lseek(fd, 0, SEEK_END);
	unsigned char *file = (unsigned char *)mmap(0, (size_t)size, PROT_READ, MAP_PRIVATE, fd, 0);
	close(fd);
	if (file == MAP_FAILED) return 0;

	int found = 0;
	u32 shoff = *(u32 *)(file + 0x20);
	u16 shentsize = *(u16 *)(file + 0x2E), shnum = *(u16 *)(file + 0x30);
	for (u16 s = 0; s < shnum; s++) {
		unsigned char *sh = file + shoff + s * shentsize;
		if (*(u32 *)(sh + 4) != 2)	/* SHT_SYMTAB */
			continue;
		unsigned char *strsh = file + shoff + (*(u32 *)(sh + 24)) * shentsize;
		const char *strtab = (const char *)(file + *(u32 *)(strsh + 16));
		unsigned char *sym = file + *(u32 *)(sh + 16);
		u32 n = *(u32 *)(sh + 20) / 16;
		for (u32 k = 0; k < n; k++, sym += 16) {
			const char *name = strtab + *(u32 *)sym;
			for (int j = 0; j < count; j++)
				if (!syms[j].value && str_eq(name, syms[j].name)) {
					syms[j].value = *(u32 *)(sym + 4);
					found++;
				}
		}
	}
	munmap(file, (size_t)size);
	return found;
}

static const char *install_hook(void)
{
	struct find_lib lib = { "/dlls/cs.so", 0, 0 };
	dl_iterate_phdr(find_lib_cb, &lib);
	if (!lib.path)
		return "cs.so not loaded";

	struct symbol syms[] = {
		{ "_ZTV6CCSBot", 0 },
		{ "_ZN6CCSBot7OnEventE13GameEventTypeP11CBaseEntityS2_", 0 },
		{ "_Z18IsGameEventAudible13GameEventTypeP11CBaseEntityS1_PfP12PriorityTypePb", 0 },
		{ "_Z21NavAreaTravelDistanceI16ShortestPathCostEfPK6VectorP8CNavAreaS3_RT_", 0 },
		{ "_ZNK12CNavAreaGrid17GetNearestNavAreaEPK6Vectorb", 0 },
		{ "TheNavAreaGrid", 0 },
	};
	int count = (int)(sizeof syms / sizeof syms[0]);
	if (read_symbols(lib.path, syms, count) != count)
		return "symbols not found in cs.so";

	void **vtable = (void **)(lib.base + syms[0].value);
	void *onEvent = (void *)(lib.base + syms[1].value);
	g_isAudible = (IsGameEventAudibleFn)(lib.base + syms[2].value);
	g_travelDistance = (TravelDistanceFn)(lib.base + syms[3].value);
	g_nearestArea = (GetNearestNavAreaFn)(lib.base + syms[4].value);
	g_navGrid = (void *)(lib.base + syms[5].value);

	/* vtable: offset-to-top, typeinfo, then the virtual functions */
	void **slot = 0;
	for (int i = 2; i < 400; i++)
		if (vtable[i] == onEvent) { slot = &vtable[i]; break; }
	if (!slot)
		return "CCSBot::OnEvent not in vtable";

	u32 page = (u32)slot & ~0xFFFu;
	if (mprotect((void *)page, 0x2000, PROT_READ | PROT_WRITE | PROT_EXEC) != 0)
		return "mprotect failed";
	g_origOnEvent = (OnEventFn)onEvent;
	*slot = (void *)hook_OnEvent;
	mprotect((void *)page, 0x2000, PROT_READ | PROT_EXEC);
	g_vtableSlot = slot;
	return 0;
}

static void remove_hook(void)
{
	if (!g_vtableSlot) return;
	u32 page = (u32)g_vtableSlot & ~0xFFFu;
	if (mprotect((void *)page, 0x2000, PROT_READ | PROT_WRITE | PROT_EXEC) == 0) {
		*g_vtableSlot = (void *)g_origOnEvent;
		mprotect((void *)page, 0x2000, PROT_READ | PROT_EXEC);
	}
	g_vtableSlot = 0;
}

/* ---- Metamod interface ---- */

typedef struct {
	const char *ifvers, *name, *version, *date, *author, *url, *logtag;
	int loadable, unloadable;
} plugin_info_t;

enum { PT_NEVER, PT_STARTUP, PT_CHANGELEVEL, PT_ANYTIME, PT_ANYPAUSE };

static plugin_info_t g_info = {
	"5:13", "Bot Ear", "1.2", "2026-11-19", "KonScanner", "", "BOTEAR", PT_ANYTIME, PT_ANYPAUSE
};

#define EXPORT __attribute__((visibility("default")))

EXPORT void GiveFnptrsToDll(void *engfuncs, void *globals)
{
	g_traceLine = *(TraceLineFn *)((char *)engfuncs + ENG_TRACELINE);
	g_cvarRegister = *(CVarRegisterFn *)((char *)engfuncs + ENG_CVARREGISTER);
	g_cvarGetPointer = *(CVarGetPointerFn *)((char *)engfuncs + ENG_CVARGETPOINTER);
	g_indexOfEdict = *(IndexOfEdictFn *)((char *)engfuncs + ENG_INDEXOFEDICT);
	g_globals = (char *)globals;
}

/* DLL_FUNCTIONS: [25] = pfnStartFrame. Metamod gives a zeroed table. */
static int get_entity_api2(void **table, int *version)
{
	if (!table || !version || *version != 140) {
		if (version)
			*version = 140;
		return 0;
	}
	table[25] = (void *)start_frame;
	return 1;
}

EXPORT int Meta_Query(const char *ifvers, plugin_info_t **info, void *utilFuncs)
{
	(void)ifvers; (void)utilFuncs;
	*info = &g_info;
	return 1;
}

static cvar_t *register_cvar(cvar_t *cvar)
{
	g_cvarRegister(cvar);
	cvar_t *engine = g_cvarGetPointer(cvar->name);
	return engine ? engine : cvar;
}

EXPORT int Meta_Attach(int now, void **functionTable, void *metaGlobals, void *gamedllFuncs)
{
	(void)now; (void)gamedllFuncs;
	for (int i = 0; i < 8; i++)
		functionTable[i] = 0;
	/* META_FUNCTIONS: [2] = GetEntityAPI2 (StartFrame for the silent reload).
	 * meta_globals_t starts with mres, which each hook must set. */
	functionTable[2] = (void *)get_entity_api2;
	g_metaResult = (int *)metaGlobals;

	static int registered;
	if (!registered) {
		g_cvEnable = register_cvar(&cv_enable);
		g_cvPathScale = register_cvar(&cv_pathScale);
		g_cvWall = register_cvar(&cv_wall);
		g_cvDebug = register_cvar(&cv_debug);
		registered = 1;
	}

	const char *err = install_hook();
	char line[160];
	snprintf(line, sizeof line, "Bot Ear 1.2: %s\n", err ? err : "CCSBot::OnEvent hooked");
	log_line(line);
	return 1;
}

EXPORT int Meta_Detach(int now, int reason)
{
	(void)now; (void)reason;
	remove_hook();
	return 1;
}
