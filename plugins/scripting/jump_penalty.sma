/* Jump Penalty
 *
 * Makes the Counter-Strike jump penalty lighter, closer to CS:GO stamina.
 *
 * On each jump, CS movement code sets pev->fuser2 to 1315.79 (ms). While
 * fuser2 is above zero, the next jump is lower and the ground speed is
 * multiplied by (100 - fuser2 * 0.019) / 100 on every movement frame.
 * The value decays by the command time (msec).
 *
 * This plugin scales the new fuser2 value once, right after the jump.
 * fuser2 is part of clientdata_t (delta.lst), so client prediction gets
 * the same value from the server.
 *
 * The game rules force sv_accelerate 5, sv_friction 4 and sv_stopspeed 75
 * at each round restart and once each second (CHalfLifeMultiplay). With
 * movement_lock_physics 1, the plugin replaces each of these CVarSetFloat
 * calls with the values below, so the values do not depend on when the
 * server config runs.
 *
 * Cvars:
 *   movement_jump_penalty  0.2   1.0 = standard CZ, 0.0 = no penalty
 *   movement_lock_physics  1     1 = use the three values below
 *   movement_accelerate    5.5   sv_accelerate (CS:GO 5.5, CZ 5)
 *   movement_friction      5.2   sv_friction (CS:GO 5.2, CZ 4)
 *   movement_stopspeed     80    sv_stopspeed (CS:GO 80, CZ 75)
 */

#include <amxmodx>
#include <fakemeta>

#define PLUGIN  "Jump Penalty"
#define VERSION "1.2"
#define AUTHOR  "KonScanner"

new Float:g_lastFuser2[MAX_PLAYERS + 1];
new g_pScale, g_pLock, g_pAccelerate, g_pFriction, g_pStopspeed;
new bool:g_bSetting;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pScale = register_cvar("movement_jump_penalty", "0.2");
	g_pLock  = register_cvar("movement_lock_physics", "1");
	g_pAccelerate = register_cvar("movement_accelerate", "5.5");
	g_pFriction   = register_cvar("movement_friction", "5.2");
	g_pStopspeed  = register_cvar("movement_stopspeed", "80");

	register_forward(FM_PlayerPostThink, "fw_PlayerPostThink");
	register_forward(FM_CVarSetFloat, "fw_CVarSetFloat");
	register_event("HLTV", "event_new_round", "a", "1=0", "2=0");
}

public plugin_cfg()
{
	apply_physics();
}

public event_new_round()
{
	apply_physics();
}

apply_physics()
{
	if (!get_pcvar_num(g_pLock))
		return;

	set_physics("sv_accelerate", get_pcvar_float(g_pAccelerate));
	set_physics("sv_friction", get_pcvar_float(g_pFriction));
	set_physics("sv_stopspeed", get_pcvar_float(g_pStopspeed));
}

set_physics(const name[], Float:value)
{
	g_bSetting = true;
	set_cvar_float(name, value);
	g_bSetting = false;
}

// The game rules reset the three cvars through CVarSetFloat. Replace the
// value of each reset with the configured one.
public fw_CVarSetFloat(const name[], Float:value)
{
	if (g_bSetting || !get_pcvar_num(g_pLock))
		return FMRES_IGNORED;

	new Float:wanted;
	if (equal(name, "sv_accelerate"))
		wanted = get_pcvar_float(g_pAccelerate);
	else if (equal(name, "sv_friction"))
		wanted = get_pcvar_float(g_pFriction);
	else if (equal(name, "sv_stopspeed"))
		wanted = get_pcvar_float(g_pStopspeed);
	else
		return FMRES_IGNORED;

	// The game checks once each second; only change a value that differs,
	// so the server does not announce the same change again.
	if (get_cvar_float(name) != wanted)
		set_physics(name, wanted);

	return FMRES_SUPERCEDE;
}

public client_putinserver(id)
{
	g_lastFuser2[id] = 0.0;
}

// PostThink runs after the movement code for this command.
public fw_PlayerPostThink(id)
{
	if (!is_user_alive(id))
		return FMRES_IGNORED;

	new Float:fuser2;
	pev(id, pev_fuser2, fuser2);

	// The value only goes up when the movement code starts a new jump.
	if (fuser2 > g_lastFuser2[id] + 1.0)
	{
		new Float:scale = floatclamp(get_pcvar_float(g_pScale), 0.0, 1.0);
		if (scale < 1.0)
		{
			fuser2 *= scale;
			set_pev(id, pev_fuser2, fuser2);
		}
	}

	g_lastFuser2[id] = fuser2;
	return FMRES_IGNORED;
}
