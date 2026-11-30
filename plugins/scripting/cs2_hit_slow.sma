/* CS2 Hit Slowdown
 *
 * The stock game has only two slowdown values (0.5 and 0.65, by weapon group),
 * and the effect grows with the frame rate. This plugin uses the CS2 values of
 * the gun that made the hit (m_flFlinchVelocityModifierLarge and Small):
 * the first hit limits the speed to Large, and each hit during the slowdown
 * multiplies the limit by Small. The limit then goes back to full speed.
 * A value of 0 (the SMGs) stops the player for a moment.
 *
 * As in the stock game, the limit works only on the ground.
 *
 * Cvars:
 *   cs2_hit_slow          1    0 = stock slowdown
 *   cs2_hit_slow_recover  0.4  seconds from the limit back to full speed
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>
#include "cs2_rules_data.inc"

#define PLUGIN  "CS2 Hit Slowdown"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#if !defined DMG_GRENADE
	#define DMG_GRENADE (1 << 24)
#endif

new g_pEnable, g_pRecover;
new Float:g_limit[MAX_PLAYERS + 1];
new Float:g_hitTime[MAX_PLAYERS + 1];
new Float:g_endTime[MAX_PLAYERS + 1];
new bool:g_botHams;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable  = register_cvar("cs2_hit_slow", "1");
	g_pRecover = register_cvar("cs2_hit_slow_recover", "0.4");

	RegisterHam(Ham_TakeDamage, "player", "fw_TakeDamage_Post", 1);
	RegisterHam(Ham_Spawn, "player", "fw_Spawn_Post", 1);
	register_forward(FM_PlayerPreThink, "fw_PreThink_Post", 1);
}

public client_putinserver(id)
{
	g_endTime[id] = 0.0;

	// CZ bots use their own class, so "player" hooks do not reach them.
	if (is_user_bot(id) && !g_botHams)
		set_task(0.1, "task_bot_hams", id);
}

public task_bot_hams(id)
{
	if (g_botHams || !is_user_connected(id) || !is_user_bot(id))
		return;

	g_botHams = true;
	RegisterHamFromEntity(Ham_TakeDamage, id, "fw_TakeDamage_Post", 1);
	RegisterHamFromEntity(Ham_Spawn, id, "fw_Spawn_Post", 1);
}

public fw_Spawn_Post(id)
{
	g_endTime[id] = 0.0;
	return HAM_IGNORED;
}

Float:current_limit(id, Float:now)
{
	if (now >= g_endTime[id])
		return 1.0;
	return g_limit[id] + (1.0 - g_limit[id]) * (now - g_hitTime[id]) / (g_endTime[id] - g_hitTime[id]);
}

public fw_TakeDamage_Post(victim, inflictor, attacker, Float:damage, bits)
{
	if (!get_pcvar_num(g_pEnable) || !(1 <= attacker <= MaxClients) || !is_user_connected(attacker) || !is_user_alive(victim))
		return HAM_IGNORED;

	// A plugin blocked the damage, or the game took none (team hit with friendly fire off).
	new taken;
	GetOrigHamReturnInteger(taken);
	if (GetHamReturnStatus() == HAM_SUPERCEDE || !taken)
		return HAM_IGNORED;

	new weapon;
	if (bits & DMG_GRENADE)
		weapon = CSW_HEGRENADE;
	else if (bits & DMG_BULLET)
		weapon = get_user_weapon(attacker);
	else
		return HAM_IGNORED;

	if (!(0 < weapon < sizeof g_cs2SlowLarge) || g_cs2Award[weapon] == 0)
		return HAM_IGNORED;

	new Float:now = get_gametime(), Float:limit = g_cs2SlowLarge[weapon];
	if (now < g_endTime[victim])
		limit = floatmin(limit, current_limit(victim, now) * g_cs2SlowSmall[weapon]);

	g_limit[victim] = limit;
	g_hitTime[victim] = now;
	g_endTime[victim] = now + floatmax(get_pcvar_float(g_pRecover), 0.01);

	// Stop the stock slowdown: 1.0 means no stock effect in PreThink.
	set_ent_data_float(victim, "CBasePlayer", "m_flVelocityModifier", 1.0);
	return HAM_IGNORED;
}

public fw_PreThink_Post(id)
{
	new Float:now = get_gametime();
	if (now >= g_endTime[id] || !is_user_alive(id) || !(pev(id, pev_flags) & FL_ONGROUND))
		return FMRES_IGNORED;

	new Float:maxspeed, Float:velocity[3];
	pev(id, pev_maxspeed, maxspeed);
	pev(id, pev_velocity, velocity);

	new Float:speed = floatsqroot(velocity[0] * velocity[0] + velocity[1] * velocity[1]);
	new Float:top = maxspeed * current_limit(id, now);
	if (speed <= top || speed <= 0.0)
		return FMRES_IGNORED;

	velocity[0] *= top / speed;
	velocity[1] *= top / speed;
	set_pev(id, pev_velocity, velocity);
	return FMRES_IGNORED;
}
