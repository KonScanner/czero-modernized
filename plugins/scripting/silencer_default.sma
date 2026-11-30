/* Silencer Default
 *
 * The M4A1 and the USP get their silencer when a player receives them
 * (spawn equipment, purchase or pickup), like the M4A1-S and USP-S in
 * CS:GO. The player can still remove it with the secondary attack.
 *
 * Cvars:
 *   silencer_default       1   0 = off, 1 = on
 *   silencer_default_m4a1  1   apply to the M4A1
 *   silencer_default_usp   1   apply to the USP
 *   silencer_default_team  0   0 = all players, 1 = Terrorists, 2 = CTs
 *   silencer_default_bots  1   1 = also bots, and bots cannot remove it
 *                              (CCSBot::SilencerCheck removes the silencer
 *                              when the bot profile does not prefer it);
 *                              0 = bots keep the CZ behavior
 */

#include <amxmodx>
#include <cstrike>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "Silencer Default"
#define VERSION "1.2"
#define AUTHOR  "KonScanner"

new g_pEnable, g_pM4a1, g_pUsp, g_pTeam, g_pBots;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("silencer_default", "1");
	g_pM4a1   = register_cvar("silencer_default_m4a1", "1");
	g_pUsp    = register_cvar("silencer_default_usp", "1");
	g_pTeam   = register_cvar("silencer_default_team", "0");
	g_pBots   = register_cvar("silencer_default_bots", "1");

	RegisterHam(Ham_Item_AddToPlayer, "weapon_m4a1", "fw_Item_AddToPlayer_Post", 1);
	RegisterHam(Ham_Item_AddToPlayer, "weapon_usp", "fw_Item_AddToPlayer_Post", 1);
	RegisterHam(Ham_Weapon_SecondaryAttack, "weapon_m4a1", "fw_SecondaryAttack");
	RegisterHam(Ham_Weapon_SecondaryAttack, "weapon_usp", "fw_SecondaryAttack");
}

// Bots use the secondary attack only to put the silencer on or off.
// Keep it on.
public fw_SecondaryAttack(weapon)
{
	if (!get_pcvar_num(g_pEnable) || !get_pcvar_num(g_pBots) || !cs_get_weapon_silen(weapon))
		return HAM_IGNORED;

	new id = get_ent_data_entity(weapon, "CBasePlayerItem", "m_pPlayer");
	if (id < 1 || id > MaxClients || !is_user_bot(id))
		return HAM_IGNORED;

	new team = get_pcvar_num(g_pTeam);
	if (team && get_user_team(id) != team)
		return HAM_IGNORED;
	return HAM_SUPERCEDE;
}

// Runs before the player switches to the new weapon, so the draw
// animation already shows the silencer.
public fw_Item_AddToPlayer_Post(weapon, id)
{
	if (!get_pcvar_num(g_pEnable) || !is_user_connected(id))
		return HAM_IGNORED;
	if (is_user_bot(id) && !get_pcvar_num(g_pBots))
		return HAM_IGNORED;

	new team = get_pcvar_num(g_pTeam);
	if (team && get_user_team(id) != team)
		return HAM_IGNORED;

	new weaponId = cs_get_weapon_id(weapon);
	if (weaponId == CSW_M4A1 && !get_pcvar_num(g_pM4a1))
		return HAM_IGNORED;
	if (weaponId == CSW_USP && !get_pcvar_num(g_pUsp))
		return HAM_IGNORED;

	if (!cs_get_weapon_silen(weapon))
		cs_set_weapon_silen(weapon, 1, 0);

	return HAM_IGNORED;
}
