/* CS2 Fall Damage
 *
 * CZ (CHalfLifeMultiplay::FlPlayerFallDamage in cs.so):
 *     damage = (speed - 500) * 100 / 600 * 1.25 = 0.2083 * (speed - 500)
 * CS:GO and CS2 (the Source rule; sv_falldamage_scale multiplies it):
 *     damage = (speed - 580) * 100 / 520 * 1.25 = 0.2404 * (speed - 580)
 * "speed" is the fall speed at the landing. Both games use gravity 800, so
 * speed = 40 * sqrt(height) for a drop of "height" units.
 *
 *     drop    CZ    CS2
 *     160      1     0
 *     210     17     0     (CS2: damage starts at 210 units)
 *     250     28    13
 *     300     40    27
 *     400     63    53
 *     500     82    76
 *     620    103   100     (both: a drop of about 600 units kills)
 * The Valve wiki formula for CS:GO, 9.525 * sqrt(height) - 139.25, is
 * within 3 HP of the CS2 column.
 *
 * How: CBasePlayer::PostThink gets the CZ damage, then calls
 * TakeDamage(world, world, damage, DMG_FALL). Before that call,
 * FlPlayerFallDamage keeps (speed - 500) in m_flFallVelocity. This plugin
 * reads it in TakeDamage and puts the CS2 damage in place of the CZ damage.
 * If the CS2 damage is 0, the player takes no damage. The "bodysplat" sound
 * (CZ damage above the health) plays only if the CS2 damage also kills.
 *
 * Cvars:
 *   cs2_fall_damage        1    0 = CZ fall damage
 *   cs2_fall_damage_scale  1.0  the same as sv_falldamage_scale in CS2
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "CS2 Fall Damage"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define CZ_SAFE_SPEED   500.0          // the value that cs.so takes away
#define CS2_SAFE_SPEED  580.0
#define CS2_PER_SPEED   (100.0 / 520.0 * 1.25)

new g_pEnable, g_pScale;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	g_pEnable = register_cvar("cs2_fall_damage", "1");
	g_pScale = register_cvar("cs2_fall_damage_scale", "1.0");
	RegisterHam(Ham_TakeDamage, "player", "fw_TakeDamage");
	register_forward(FM_EmitSound, "fw_EmitSound");
}

// The CS2 damage for this landing, or -1.0 if this is not a fall landing.
Float:cs2_damage(id)
{
	// FlPlayerFallDamage keeps (speed - 500) here until PostThink ends.
	new Float:overSafe = get_ent_data_float(id, "CBasePlayer", "m_flFallVelocity");
	if (overSafe <= 0.0)
		return -1.0;
	new Float:damage = (overSafe + CZ_SAFE_SPEED - CS2_SAFE_SPEED) * CS2_PER_SPEED
		* get_pcvar_float(g_pScale);
	return floatmax(damage, 0.0);
}

public fw_TakeDamage(id, inflictor, attacker, Float:damage, damagebits)
{
	// PostThink gives the world as inflictor and attacker. A trigger_hurt
	// with the fall damage type has itself as inflictor, so it stays as it is.
	if (damagebits != DMG_FALL || inflictor || attacker || !get_pcvar_num(g_pEnable))
		return HAM_IGNORED;
	new Float:cs2 = cs2_damage(id);
	if (cs2 < 0.0)
		return HAM_IGNORED;
	if (cs2 < 1.0)
		return HAM_SUPERCEDE;
	SetHamParamFloat(4, cs2);
	return HAM_HANDLED;
}

// PostThink plays bodysplat when the CZ damage is more than the health.
public fw_EmitSound(id, channel, const sample[])
{
	if (id < 1 || id > MaxClients || !get_pcvar_num(g_pEnable)
		|| !equal(sample, "common/bodysplat.wav") || !is_user_alive(id))
		return FMRES_IGNORED;
	new Float:cs2 = cs2_damage(id);
	new Float:health;
	pev(id, pev_health, health);
	if (cs2 >= 0.0 && cs2 <= health)
		return FMRES_SUPERCEDE;
	return FMRES_IGNORED;
}
