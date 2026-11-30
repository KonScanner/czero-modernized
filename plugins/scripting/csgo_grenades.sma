/* CS:GO Grenades
 *
 * CS:GO grenade throws and flight for HE, flashbang and smoke grenades.
 * Values come from the CS:GO source (weapon_basecsgrenade.cpp,
 * basecsgrenade_projectile.h, smokegrenade_projectile.cpp).
 *
 * Throws:
 *   Left click = full throw, right click = underhand lob, both = medium.
 *   The strength moves to the target value at 1.3 per second, as in CS:GO,
 *   so a change from right to both takes about 0.4 seconds.
 *   Speed = 675 * lerp(strength, 0.3, 1.0), at all view angles.
 *   The throw adds 1.25 times the player velocity.
 *   The pitch gets a 10 degree upward boost that goes to 0 at +/-90.
 *   An underhand throw starts 12 units lower. The start point is traced
 *   22 units out and pulled back 6, so a grenade does not go into walls.
 *
 * Flight:
 *   Gravity 0.4 and elasticity 0.45. GoldSrc bounce uses
 *   backoff = 2 - friction, so friction = 1 - elasticity.
 *   A smoke grenade waits until it stops before it pops (max. 2 s extra).
 *
 * Death:
 *   CZ drops a live grenade (1.5 s fuse) at the body of a player who dies
 *   with the attack button held and a grenade in the hand. CS:GO and CS2
 *   do not do this. The plugin releases the attack button before the death
 *   code runs, so the grenade drops only as a normal pickup. CZ bots use
 *   their own Killed function, so the hook is also set on the first bot.
 *   A grenade that the game still creates for a dead owner is removed.
 *
 * With cl_lw 1 the client copies the server's pev->weaponanim when its own
 * predicted animation differs, so the right-click pin pull, throw and draw
 * play without extra messages. With cl_lw 0 the game sends them itself.
 * For a lob the plugin changes the throw animation to "underhand"
 * (sequence 4 in the CS:GO models).
 *
 * Cvars:
 *   csgo_nades             1      0 = off
 *   csgo_nades_bots        1      1 = bot grenades use the same flight
 *   csgo_nades_velocity    675    full throw speed
 *   csgo_nades_runboost    1.25   part of the player velocity added
 *   csgo_nades_gravity     0.4    grenade gravity (CZ 0.5 - 0.55)
 *   csgo_nades_elasticity  0.45   bounce (CZ 0.2 - 0.3)
 *   csgo_nades_smoke_wait  1      smoke pops only when it stops
 *   csgo_nades_death_live  0      1 = CZ live grenade drop at death
 *   csgo_nades_debug       0      1 = log each throw to the AMXX log
 */

#include <amxmodx>
#include <cstrike>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "CS:GO Grenades"
#define VERSION "1.5"
#define AUTHOR  "KonScanner"

#define STRENGTH_RATE      1.3
#define UNDERHAND_STRENGTH 0.33
#define UNDERHAND_DAMPING  0.3
#define UNDERHAND_LOWER    12.0
#define SMOKE_STOP_SPEED   20.0
#define SMOKE_MAX_WAIT     2.0

// View model sequence of the underhand throw (CS:GO weapon models).
#define ANIM_UNDERHAND 4

new const g_grenadeWeapons[][] = { "weapon_hegrenade", "weapon_flashbang", "weapon_smokegrenade" };

new bool:g_pinned[MAX_PLAYERS + 1];
new bool:g_underhand[MAX_PLAYERS + 1];
new bool:g_inSecondary[MAX_PLAYERS + 1];
new g_weapon[MAX_PLAYERS + 1];
new Float:g_strength[MAX_PLAYERS + 1];
new Float:g_lastThink[MAX_PLAYERS + 1];

new g_pEnable, g_pBots, g_pVelocity, g_pRunBoost, g_pGravity, g_pElasticity, g_pSmokeWait, g_pDebug;
new g_pDeathLive;
new bool:g_botHams;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable     = register_cvar("csgo_nades", "1");
	g_pBots       = register_cvar("csgo_nades_bots", "1");
	g_pVelocity   = register_cvar("csgo_nades_velocity", "675");
	g_pRunBoost   = register_cvar("csgo_nades_runboost", "1.25");
	g_pGravity    = register_cvar("csgo_nades_gravity", "0.4");
	g_pElasticity = register_cvar("csgo_nades_elasticity", "0.45");
	g_pSmokeWait  = register_cvar("csgo_nades_smoke_wait", "1");
	g_pDebug      = register_cvar("csgo_nades_debug", "0");
	g_pDeathLive  = register_cvar("csgo_nades_death_live", "0");

	for (new i = 0; i < sizeof g_grenadeWeapons; i++)
	{
		RegisterHam(Ham_Weapon_SecondaryAttack, g_grenadeWeapons[i], "fw_SecondaryAttack");
		RegisterHam(Ham_Weapon_PrimaryAttack, g_grenadeWeapons[i], "fw_PrimaryAttack_Post", 1);
		RegisterHam(Ham_Weapon_WeaponIdle, g_grenadeWeapons[i], "fw_WeaponIdle_Post", 1);
	}

	RegisterHam(Ham_Think, "grenade", "fw_GrenadeThink");
	RegisterHam(Ham_Killed, "player", "fw_PlayerKilled");
	register_forward(FM_SetModel, "fw_SetModel_Post", 1);
	register_forward(FM_PlayerPostThink, "fw_PlayerPostThink");
}

public client_putinserver(id)
{
	g_pinned[id] = false;
	g_underhand[id] = false;
	g_strength[id] = 1.0;

	// CZ bots use their own class (CCSBot::Killed), so the "player" hook
	// does not reach them.
	if (is_user_bot(id) && !g_botHams)
		set_task(0.1, "task_bot_hams", id);
}

public task_bot_hams(id)
{
	if (g_botHams || !is_user_connected(id) || !is_user_bot(id))
		return;

	g_botHams = true;
	RegisterHamFromEntity(Ham_Killed, id, "fw_PlayerKilled");
}

bool:is_grenade_id(weaponId)
{
	return weaponId == CSW_HEGRENADE || weaponId == CSW_FLASHBANG || weaponId == CSW_SMOKEGRENADE;
}

// CBasePlayer::Killed throws a live grenade (ShootTimed / ShootTimed2 /
// ShootSmokeGrenade, 1.5 s) when pev->button has IN_ATTACK and the active
// item is a grenade with ammo. Release the button first.
public fw_PlayerKilled(id)
{
	g_pinned[id] = false;
	g_underhand[id] = false;
	if (get_pcvar_num(g_pDeathLive))
		return HAM_IGNORED;

	new buttons = pev(id, pev_button);
	if (!(buttons & IN_ATTACK))
		return HAM_IGNORED;

	new item = get_ent_data_entity(id, "CBasePlayer", "m_pActiveItem");
	if (item <= 0 || !pev_valid(item))
		return HAM_IGNORED;

	new weapon = get_ent_data(item, "CBasePlayerItem", "m_iId");
	if (is_grenade_id(weapon))
	{
		set_pev(id, pev_button, buttons & ~IN_ATTACK);
		if (get_pcvar_num(g_pDebug))
			log_amx("death: no live grenade drop for %d (weapon %d)", id, weapon);
	}
	return HAM_IGNORED;
}

bool:applies_to(id)
{
	return get_pcvar_num(g_pEnable) && (get_pcvar_num(g_pBots) || !is_user_bot(id));
}

Float:start_throw(weapon)
{
	return get_ent_data_float(weapon, "CBaseEntity", "m_flStartThrow");
}

// Right click: pull the pin for an underhand throw.
public fw_SecondaryAttack(weapon)
{
	new id = get_ent_data_entity(weapon, "CBasePlayerItem", "m_pPlayer");
	if (!is_user_alive(id) || !applies_to(id) || cs_get_user_shield(id))
		return HAM_IGNORED;

	// PrimaryAttack through Ham does not check the delay after a throw.
	if (start_throw(weapon) == 0.0
		&& get_ent_data_float(weapon, "CBasePlayerWeapon", "m_flNextPrimaryAttack") <= 0.0)
	{
		g_inSecondary[id] = true;
		ExecuteHamB(Ham_Weapon_PrimaryAttack, weapon);
		g_inSecondary[id] = false;
	}
	return HAM_SUPERCEDE;
}

public fw_PrimaryAttack_Post(weapon)
{
	new id = get_ent_data_entity(weapon, "CBasePlayerItem", "m_pPlayer");
	if (!is_user_alive(id) || g_pinned[id] || start_throw(weapon) == 0.0)
		return HAM_IGNORED;

	g_pinned[id] = true;
	g_weapon[id] = weapon;
	g_lastThink[id] = get_gametime();
	g_strength[id] = g_inSecondary[id] ? 0.0 : 1.0;
	return HAM_IGNORED;
}

// Runs before the game's PostThink (which throws on release), so the
// strength is current when the grenade is created.
public fw_PlayerPostThink(id)
{
	if (!g_pinned[id])
		return FMRES_IGNORED;

	new weapon = g_weapon[id];
	if (!is_user_alive(id) || !pev_valid(weapon)
		|| get_ent_data_entity(id, "CBasePlayer", "m_pActiveItem") != weapon
		|| start_throw(weapon) == 0.0)
	{
		g_pinned[id] = false;
		return FMRES_IGNORED;
	}

	new Float:now = get_gametime();
	new buttons = pev(id, pev_button);

	if (buttons & (IN_ATTACK | IN_ATTACK2))
	{
		new Float:ideal = 0.5;
		if (buttons & IN_ATTACK)
			ideal += 0.5;
		if (buttons & IN_ATTACK2)
			ideal -= 0.5;

		new Float:step = (now - g_lastThink[id]) * STRENGTH_RATE;
		if (g_strength[id] < ideal)
			g_strength[id] = floatmin(g_strength[id] + step, ideal);
		else
			g_strength[id] = floatmax(g_strength[id] - step, ideal);
	}

	g_lastThink[id] = now;
	return FMRES_IGNORED;
}

// WeaponIdle creates the grenade, then sets the throw animation. Change
// that animation to "underhand" for a lob.
public fw_WeaponIdle_Post(weapon)
{
	new id = get_ent_data_entity(weapon, "CBasePlayerItem", "m_pPlayer");
	if (!(1 <= id <= MaxClients) || !g_underhand[id])
		return HAM_IGNORED;

	g_underhand[id] = false;
	if (!is_user_alive(id))
		return HAM_IGNORED;

	set_pev(id, pev_weaponanim, ANIM_UNDERHAND);

	// With cl_lw 0 the client does not copy pev->weaponanim; it plays the
	// throw animation that the game just sent, so send the new one too.
	new lw[4];
	get_user_info(id, "cl_lw", lw, charsmax(lw));
	if (lw[0] == '0')
	{
		message_begin(MSG_ONE, SVC_WEAPONANIM, _, id);
		write_byte(ANIM_UNDERHAND);
		write_byte(pev(id, pev_body));
		message_end();
	}
	return HAM_IGNORED;
}

public fw_SetModel_Post(ent, const model[])
{
	if (!pev_valid(ent) || !equal(model, "models/w_", 9))
		return FMRES_IGNORED;

	if (!equal(model[9], "hegrenade.mdl") && !equal(model[9], "flashbang.mdl") && !equal(model[9], "smokegrenade.mdl"))
		return FMRES_IGNORED;

	new classname[10];
	pev(ent, pev_classname, classname, charsmax(classname));
	if (!equal(classname, "grenade"))
		return FMRES_IGNORED;

	// Second guard: a live grenade that Killed creates for a dead owner.
	// Mark it for removal; the game still writes to it after SET_MODEL.
	new owner = pev(ent, pev_owner);
	if (1 <= owner <= MaxClients && !is_user_alive(owner) && !get_pcvar_num(g_pDeathLive))
	{
		set_pev(ent, pev_effects, pev(ent, pev_effects) | EF_NODRAW);
		set_pev(ent, pev_flags, pev(ent, pev_flags) | FL_KILLME);
		if (get_pcvar_num(g_pDebug))
			log_amx("death: removed live grenade of dead player %d", owner);
		return FMRES_IGNORED;
	}

	new id = pev(ent, pev_owner);
	if (!is_user_alive(id) || !applies_to(id))
		return FMRES_IGNORED;

	// g_pinned is still set here: the game throws in its PostThink, after
	// fw_PlayerPostThink ran for this frame.
	new Float:strength = g_pinned[id] ? floatclamp(g_strength[id], 0.0, 1.0) : 1.0;
	throw_csgo(id, ent, strength);

	g_underhand[id] = !is_user_bot(id) && strength <= UNDERHAND_STRENGTH;

	g_pinned[id] = false;
	g_strength[id] = 1.0;
	return FMRES_IGNORED;
}

throw_csgo(id, ent, Float:strength)
{
	new Float:angles[3], Float:punch[3];
	pev(id, pev_v_angle, angles);
	pev(id, pev_punchangle, punch);
	angles[0] += punch[0];
	angles[1] += punch[1];
	angles[2] = 0.0;

	// The punch can move the pitch past +/-90.
	if (angles[0] > 180.0)
		angles[0] -= 360.0;
	else if (angles[0] < -180.0)
		angles[0] += 360.0;
	angles[0] = floatclamp(angles[0], -90.0, 90.0);

	// 10 degrees upward when level, 0 at the pitch extremes.
	angles[0] -= 10.0 * (90.0 - floatabs(angles[0])) / 90.0;

	new Float:speed = floatclamp(get_pcvar_float(g_pVelocity), 15.0, 750.0);
	speed *= UNDERHAND_DAMPING + (1.0 - UNDERHAND_DAMPING) * strength;

	new Float:fwd[3];
	angle_vector(angles, ANGLEVECTOR_FORWARD, fwd);

	new Float:src[3], Float:ofs[3], Float:end[3];
	pev(id, pev_origin, src);
	pev(id, pev_view_ofs, ofs);
	for (new i = 0; i < 3; i++)
		src[i] += ofs[i];
	src[2] -= UNDERHAND_LOWER * (1.0 - strength);

	for (new i = 0; i < 3; i++)
		end[i] = src[i] + fwd[i] * 22.0;

	new tr = create_tr2();
	engfunc(EngFunc_TraceLine, src, end, DONT_IGNORE_MONSTERS, id, tr);
	get_tr2(tr, TR_vecEndPos, end);
	free_tr2(tr);

	for (new i = 0; i < 3; i++)
		end[i] -= fwd[i] * 6.0;
	engfunc(EngFunc_SetOrigin, ent, end);

	new Float:playerVel[3], Float:velocity[3];
	pev(id, pev_velocity, playerVel);
	new Float:boost = get_pcvar_float(g_pRunBoost);
	for (new i = 0; i < 3; i++)
		velocity[i] = fwd[i] * speed + playerVel[i] * boost;
	set_pev(ent, pev_velocity, velocity);

	set_pev(ent, pev_gravity, get_pcvar_float(g_pGravity));
	set_pev(ent, pev_friction, 1.0 - floatclamp(get_pcvar_float(g_pElasticity), 0.0, 0.9));

	if (get_pcvar_num(g_pDebug))
		log_amx("throw %n strength=%.2f speed=%.0f pitch=%.1f velocity=%.0f gravity=%.2f", id, strength, speed, angles[0], vector_length(velocity), get_pcvar_float(g_pGravity));
}

// Smoke grenade: SG_TumbleThink pops it at dmgtime when it is on the
// ground, even while it rolls. Move dmgtime on until it stops.
public fw_GrenadeThink(ent)
{
	if (!get_pcvar_num(g_pEnable) || !get_pcvar_num(g_pSmokeWait) || !pev_valid(ent))
		return HAM_IGNORED;

	new model[32];
	pev(ent, pev_model, model, charsmax(model));
	if (!equal(model, "models/w_smokegrenade.mdl"))
		return HAM_IGNORED;

	new id = pev(ent, pev_owner);
	if ((1 <= id <= MaxClients) && is_user_connected(id) && !applies_to(id))
		return HAM_IGNORED;

	new Float:now = get_gametime(), Float:dmgtime;
	pev(ent, pev_dmgtime, dmgtime);
	if (dmgtime > now)
		return HAM_IGNORED;

	new Float:velocity[3];
	pev(ent, pev_velocity, velocity);
	if (vector_length(velocity) <= SMOKE_STOP_SPEED)
	{
		// pev_iuser4 = 1: already logged (the smoke thinks for about 20 s).
		if (get_pcvar_num(g_pDebug) && !pev(ent, pev_iuser4))
		{
			set_pev(ent, pev_iuser4, 1);
			log_amx("smoke stopped at %.2f s after its pop time", now - dmgtime);
		}
		return HAM_IGNORED;
	}

	// pev_fuser4 holds the original pop time, for the maximum wait.
	new Float:first;
	pev(ent, pev_fuser4, first);
	if (first == 0.0)
	{
		first = dmgtime;
		set_pev(ent, pev_fuser4, first);
	}

	if (now - first < SMOKE_MAX_WAIT)
		set_pev(ent, pev_dmgtime, now + 0.1);

	return HAM_IGNORED;
}
