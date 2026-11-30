/* Unit test for the "Recoil view" code of cs2_crosshair.c (64-bit host build).
 * Build: gcc -O1 -w -I<wrapper dir> recoil_test.c -o recoil_test -lm */
#include "../client/cs2_crosshair.c"

extern int printf(const char *format, ...);

static float g_cvWeapons, g_cvRecoil;
static int g_fail;

static float fake_getcvarfloat(const char *name)
{
	if (!strcmp(name, "cs2_weapons"))
		return g_cvWeapons;
	if (!strcmp(name, "cs2_weapons_recoil"))
		return g_cvRecoil;
	return 0.0f;
}

static int stub_msg(const char *name, int size, void *buffer) { return 1; }

static void check(const char *what, float got, float want, float tol)
{
	float d = got - want;
	if (d < 0)
		d = -d;
	printf("%s: %s (got %.4f, want %.4f)\n", d <= tol ? "PASS" : "FAIL", what, got, want);
	if (d > tol)
		g_fail = 1;
}

/* One frame: the client view is cl_viewangles + server punch. */
static ref_params_t frame(float time, float punchPitch, float punchYaw)
{
	ref_params_t p = {0};
	p.time = time;
	p.health = 100;
	p.cl_viewangles[0] = 10.0f;
	p.cl_viewangles[1] = 90.0f;
	p.punchangle[0] = punchPitch;
	p.punchangle[1] = punchYaw;
	p.viewangles[0] = p.cl_viewangles[0] + punchPitch;
	p.viewangles[1] = p.cl_viewangles[1] + punchYaw;
	recoil_view(&p);
	return p;
}

static void curweapon(int id, int clip)
{
	signed char data[3] = { 1, (signed char)id, (signed char)clip };
	msg_curweapon("CurWeapon", 3, data);
}

int main(void)
{
	static char table[0x300];
	static cvar_t scale = { "cs2_view_punch", "1", 0, 1.0f, 0 };
	g_engine = table;
	*(getcvarfloat_fn *)(table + ENG_GETCVARFLOAT) = fake_getcvarfloat;
	g_realCurWeapon = stub_msg;
	g_viewPunchScale = &scale;
	g_set.enabled = 1;
	g_set.recoil = 1;
	g_fov = 90;

	/* CZ recoil (no server cvars): the old behaviour. */
	ref_params_t p = frame(1.0f, -3.0f, 1.0f);
	check("CZ: screen keeps 45% of the punch", p.viewangles[0] - p.cl_viewangles[0], -1.35f, 1e-4f);
	check("CZ: crosshair at the bullets (pitch)", g_recoilOffset[0], -1.65f, 1e-4f);
	check("CZ: crosshair at the bullets (yaw)", g_recoilOffset[1], 0.55f, 1e-4f);
	g_set.recoil = 0;
	p = frame(1.1f, -3.0f, 1.0f);
	check("CZ, follow off: screen keeps all of the punch", p.viewangles[0] - p.cl_viewangles[0], -3.0f, 1e-4f);
	check("CZ, follow off: crosshair in the centre", g_recoilOffset[0], 0.0f, 0.0f);
	g_set.recoil = 1;

	/* CS2 recoil on the local server: aim punch -2, server punch 0.9 x -2. */
	g_cvWeapons = g_cvRecoil = 1.0f;
	p = frame(2.0f, -1.8f, 0.45f);
	check("CS2: screen keeps the server punch", p.viewangles[0] - p.cl_viewangles[0], -1.8f, 1e-4f);
	check("CS2: crosshair at 2x aim punch (pitch)", (p.viewangles[0] - p.cl_viewangles[0]) + g_recoilOffset[0], -4.0f, 1e-4f);
	check("CS2: crosshair at 2x aim punch (yaw)", (p.viewangles[1] - p.cl_viewangles[1]) + g_recoilOffset[1], 1.0f, 1e-4f);

	/* A shot of the AK-47 (magnitude 30): screen kick 30 x 0.055 = 1.65 up. */
	curweapon(28, 30);
	curweapon(28, 29);
	check("shot detected (AK-47 magnitude)", g_shotKicks, 30.0f, 0.0f);
	p = frame(3.0f, -1.8f, 0.0f);
	check("CS2 shot: screen kicks up 1.65", p.viewangles[0] - p.cl_viewangles[0], -1.8f - 1.65f, 1e-4f);
	check("CS2 shot: crosshair stays at the bullets", (p.viewangles[0] - p.cl_viewangles[0]) + g_recoilOffset[0], -4.0f, 1e-4f);
	p = frame(3.1f, -1.8f, 0.0f);
	check("kick after 0.1 s (e^-1.8)", g_viewKick, -1.65f * 0.1653f, 0.02f);
	p = frame(3.6f, 0.0f, 0.0f);
	check("kick after 0.6 s is gone", g_viewKick, 0.0f, 1e-3f);

	/* Reload: the clip goes up, no kick. Weapon switch: no kick. */
	curweapon(28, 30);
	curweapon(18, 10);
	check("reload and switch: no kick", g_shotKicks, 0.0f, 0.0f);
	/* AWP scoped uses the alternate magnitude (25). */
	g_fov = 40;
	curweapon(18, 9);
	check("scoped AWP shot magnitude", g_shotKicks, 25.0f, 0.0f);
	p = frame(4.0f, 0.0f, 0.0f);
	check("scoped: screen kick still applies", p.viewangles[0] - p.cl_viewangles[0], -25.0f * 0.055f, 1e-4f);
	check("scoped: crosshair does not follow", g_recoilOffset[0], 0.0f, 0.0f);
	g_fov = 90;

	/* USP: the silenced CS2 values (mode 1): magnitude 23, fire inaccuracy 0.052. */
	curweapon(16, 12);
	g_shotKicks = 0.0f;
	curweapon(16, 11);
	check("silenced USP shot magnitude", g_shotKicks, 23.0f, 0.0f);
	check("silenced USP fire inaccuracy", g_gun[16][GUN_FIRE], 0.052f, 1e-6f);
	p = frame(5.0f, 0.0f, 0.0f);

	/* cs2_view_punch 0 turns the kick off. */
	scale.value = 0.0f;
	frame(10.0f, 0.0f, 0.0f);
	curweapon(18, 8);
	p = frame(10.01f, 0.0f, 0.0f);
	check("cs2_view_punch 0: no kick", p.viewangles[0] - p.cl_viewangles[0], 0.0f, 1e-4f);
	scale.value = 1.0f;

	/* CS2 recoil off on the server: back to CZ, the kick is dropped. */
	curweapon(18, 7);
	g_cvRecoil = 0.0f;
	p = frame(11.0f, -3.0f, 0.0f);
	check("server recoil off: CZ screen 45%", p.viewangles[0] - p.cl_viewangles[0], -1.35f, 1e-4f);
	check("server recoil off: kick dropped", g_viewKick, 0.0f, 0.0f);

	/* Dead: nothing changes. */
	g_cvRecoil = 1.0f;
	ref_params_t d = {0};
	d.time = 12.0f;
	d.health = 0;
	d.viewangles[0] = 5.0f;
	g_health = 0;
	g_recoilOffset[0] = 7.0f;
	recoil_view(&d);
	check("dead: view unchanged", d.viewangles[0], 5.0f, 0.0f);
	check("dead: no crosshair offset", g_recoilOffset[0], 0.0f, 0.0f);

	printf(g_fail ? "TEST FAILED\n" : "TEST PASSED\n");
	return g_fail;
}

