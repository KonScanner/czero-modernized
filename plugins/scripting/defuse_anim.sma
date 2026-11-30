/* Defuse Animation
 *
 * In the stock game, a player who defuses the bomb stands still with the gun
 * in the hands. As in CS2, other players now see the defuser kneel and work
 * on the bomb: the plugin plays the crouched C4 animation (crouch_shoot_c4
 * on the upper body, crouch_idle on the legs) while the defuse continues.
 * The server hit boxes follow the animation, so the defuser is lower.
 *
 * The first person part (your own gun goes down out of view) is in the
 * client wrapper (czero_addon/cl_dlls/client.so).
 *
 * Cvars:
 *   defuse_anim  1  0 = off
 */

#include <amxmodx>
#include <fakemeta>

#define PLUGIN  "Defuse Animation"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define LOOP_TIME 4.0   // crouch_shoot_c4: 121 frames at 30 fps, no loop

new g_pEnable;
new bool:g_active[MAX_PLAYERS + 1];
new Float:g_start[MAX_PLAYERS + 1];
new g_upper[MAX_PLAYERS + 1];
new g_legs[MAX_PLAYERS + 1];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	g_pEnable = register_cvar("defuse_anim", "1");
	// After CBasePlayer::PostThink, which sets the stock animation.
	register_forward(FM_PlayerPostThink, "fw_PostThink", 1);
}

public fw_PostThink(id)
{
	if (!get_pcvar_num(g_pEnable) || !is_user_alive(id)
		|| !get_ent_data(id, "CBasePlayer", "m_bIsDefusing"))
	{
		g_active[id] = false;
		return FMRES_IGNORED;
	}

	new Float:now = get_gametime();
	if (!g_active[id])
	{
		g_upper[id] = lookup_sequence(id, "crouch_shoot_c4");
		g_legs[id] = lookup_sequence(id, "crouch_idle");
		if (g_upper[id] < 0 || g_legs[id] < 0)
			return FMRES_IGNORED;
		g_active[id] = true;
		g_start[id] = now;
	}
	else if (now - g_start[id] >= LOOP_TIME)
	{
		g_start[id] = now;
	}

	// The client computes the frame from animtime, so frame 0 at g_start
	// plays the animation from the start of each loop.
	set_pev(id, pev_sequence, g_upper[id]);
	set_pev(id, pev_gaitsequence, g_legs[id]);
	set_pev(id, pev_frame, 0.0);
	set_pev(id, pev_animtime, g_start[id]);
	set_pev(id, pev_framerate, 1.0);
	return FMRES_IGNORED;
}

public client_disconnected(id)
{
	g_active[id] = false;
}
