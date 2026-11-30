/* Reload Animation Sync
 *
 * Match each reload timer to the animation in the installed view model.
 * The generated include contains (frames - 1) / fps for CS:GO Pack #4.
 * Magazine reloads, shield pistols, and shotgun reload stages are covered.
 * Ammo capacity, stock fire rates, and all other weapon behavior stay unchanged.
 *
 * Cvars:
 *   reload_animation_sync           1  match magazine reload timers
 *   reload_animation_sync_shotguns  1  match shotgun reload stage timers
 *   reload_animation_sync_debug     0  log each timer change
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>
#include "reload_animation_data.inc"

#define PLUGIN  "Reload Animation Sync"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

new const g_classnames[][] =
{
	"weapon_p228", "weapon_scout", "weapon_xm1014", "weapon_mac10", "weapon_aug",
	"weapon_elite", "weapon_fiveseven", "weapon_ump45", "weapon_sg550", "weapon_galil",
	"weapon_famas", "weapon_usp", "weapon_glock18", "weapon_awp", "weapon_mp5navy",
	"weapon_m249", "weapon_m3", "weapon_m4a1", "weapon_tmp", "weapon_g3sg1",
	"weapon_deagle", "weapon_sg552", "weapon_ak47", "weapon_p90"
};

new g_reloadBefore[MAX_PLAYERS + 1];
new g_idleBefore[MAX_PLAYERS + 1];
new g_pEnable, g_pShotguns, g_pDebug;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	g_pEnable = register_cvar("reload_animation_sync", "1");
	g_pShotguns = register_cvar("reload_animation_sync_shotguns", "1");
	g_pDebug = register_cvar("reload_animation_sync_debug", "0");

	for (new i = 0; i < sizeof g_classnames; i++)
	{
		RegisterHam(Ham_Weapon_Reload, g_classnames[i], "fw_Reload");
		RegisterHam(Ham_Weapon_Reload, g_classnames[i], "fw_Reload_Post", 1);
	}

	RegisterHam(Ham_Weapon_WeaponIdle, "weapon_m3", "fw_ShotgunIdle");
	RegisterHam(Ham_Weapon_WeaponIdle, "weapon_xm1014", "fw_ShotgunIdle");
	RegisterHam(Ham_Weapon_WeaponIdle, "weapon_m3", "fw_ShotgunIdle_Post", 1);
	RegisterHam(Ham_Weapon_WeaponIdle, "weapon_xm1014", "fw_ShotgunIdle_Post", 1);
}

public fw_Reload(weapon)
{
	if (!get_pcvar_num(g_pShotguns))
		return HAM_IGNORED;

	new id = weapon_owner(weapon);
	if (!id)
		return HAM_IGNORED;

	new w = get_ent_data(weapon, "CBasePlayerItem", "m_iId");
	if (w == CSW_M3 || w == CSW_XM1014)
		g_reloadBefore[id] = get_ent_data(weapon, "CBasePlayerWeapon", "m_fInSpecialReload");
	return HAM_IGNORED;
}

public fw_Reload_Post(weapon)
{
	new id = weapon_owner(weapon);
	if (!id)
		return HAM_IGNORED;

	new w = get_ent_data(weapon, "CBasePlayerItem", "m_iId");
	if (!(0 < w < sizeof g_reload_animation))
		return HAM_IGNORED;

	if (w == CSW_M3 || w == CSW_XM1014)
		return sync_shotgun(id, weapon, w);

	return sync_magazine(id, weapon, w);
}

weapon_owner(weapon)
{
	new id = get_ent_data_entity(weapon, "CBasePlayerItem", "m_pPlayer");
	if (!(1 <= id <= MaxClients) || !is_user_alive(id))
		return 0;
	if (get_ent_data_entity(id, "CBasePlayer", "m_pActiveItem") != weapon)
		return 0;
	return id;
}

sync_magazine(id, weapon, w)
{
	if (!get_pcvar_num(g_pEnable) || !get_ent_data(weapon, "CBasePlayerWeapon", "m_fInReload"))
		return HAM_IGNORED;

	new Float:duration = g_reload_animation[w];
	if (get_ent_data(id, "CBasePlayer", "m_bOwnsShield") && g_shield_reload_animation[w] > 0.0)
		duration = g_shield_reload_animation[w];
	if (duration <= 0.0)
		return HAM_IGNORED;

	new Float:previous = get_ent_data_float(id, "CBaseMonster", "m_flNextAttack");
	set_ent_data_float(id, "CBaseMonster", "m_flNextAttack", duration);
	set_ent_data_float(weapon, "CBasePlayerWeapon", "m_flTimeWeaponIdle", duration + 0.5);

	if (get_pcvar_num(g_pDebug))
		log_amx("reload %n csw=%d shield=%d previous=%.6f animation=%.6f", id, w, get_ent_data(id, "CBasePlayer", "m_bOwnsShield"), previous, duration);
	return HAM_IGNORED;
}

sync_shotgun(id, weapon, w)
{
	if (!get_pcvar_num(g_pShotguns))
		return HAM_IGNORED;

	new before = g_reloadBefore[id];
	new after = get_ent_data(weapon, "CBasePlayerWeapon", "m_fInSpecialReload");
	new Float:duration;

	if (before == 0 && after == 1)
	{
		// DefaultShotgunReload used a fixed 0.55 s start delay.
		duration = g_shotgun_start_animation[w];
		shift_weapon_timer(weapon, "m_flNextPrimaryAttack", duration - 0.55);
		shift_weapon_timer(weapon, "m_flNextSecondaryAttack", duration - 0.55);
		shift_weapon_timer(weapon, "m_flTimeWeaponIdle", duration - 0.55);
		shift_player_timer(id, duration - 0.55);
	}
	else if (before == 1 && after == 2)
	{
		new Float:stockDelay = (w == CSW_M3) ? 0.45 : 0.30;
		duration = g_shotgun_insert_animation[w];
		shift_weapon_timer(weapon, "m_flNextReload", duration - stockDelay);
		shift_weapon_timer(weapon, "m_flTimeWeaponIdle", duration - stockDelay);
	}
	else
		return HAM_IGNORED;

	if (get_pcvar_num(g_pDebug))
		log_amx("shotgun %n csw=%d stage=%d->%d animation=%.6f", id, w, before, after, duration);
	return HAM_IGNORED;
}

public fw_ShotgunIdle(weapon)
{
	if (!get_pcvar_num(g_pShotguns))
		return HAM_IGNORED;

	new id = weapon_owner(weapon);
	if (id)
		g_idleBefore[id] = get_ent_data(weapon, "CBasePlayerWeapon", "m_fInSpecialReload");
	return HAM_IGNORED;
}

public fw_ShotgunIdle_Post(weapon)
{
	if (!get_pcvar_num(g_pShotguns))
		return HAM_IGNORED;

	new id = weapon_owner(weapon);
	if (!id)
		return HAM_IGNORED;

	new before = g_idleBefore[id];
	new after = get_ent_data(weapon, "CBasePlayerWeapon", "m_fInSpecialReload");
	if (before == 0 || after != 0)
		return HAM_IGNORED;

	new w = get_ent_data(weapon, "CBasePlayerItem", "m_iId");
	new Float:duration = g_shotgun_finish_animation[w];
	// The stock finish branch waits 1.5 s before the next idle animation.
	shift_weapon_timer(weapon, "m_flTimeWeaponIdle", duration - 1.5);

	if (get_pcvar_num(g_pDebug))
		log_amx("shotgun finish %n csw=%d animation=%.6f", id, w, duration);
	return HAM_IGNORED;
}

shift_weapon_timer(weapon, const field[], Float:delta)
{
	new Float:value = get_ent_data_float(weapon, "CBasePlayerWeapon", field);
	set_ent_data_float(weapon, "CBasePlayerWeapon", field, value + delta);
}

shift_player_timer(id, Float:delta)
{
	new Float:value = get_ent_data_float(id, "CBaseMonster", "m_flNextAttack");
	set_ent_data_float(id, "CBaseMonster", "m_flNextAttack", value + delta);
}
