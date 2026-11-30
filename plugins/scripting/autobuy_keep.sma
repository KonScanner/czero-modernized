/* Autobuy Keep
 *
 * In a campaign, autobuy (F1) puts the gun of an open task first. With two
 * gun tasks, the game picks one of them at random on each press, so a second
 * press can buy the other gun and drop the first one.
 *
 * While autobuy runs for a player that already has a primary gun (or a
 * shield), the plugin blocks each primary gun and shield purchase. Pistols,
 * armor, ammo, the defuser and grenades are still bought.
 *
 * Cvars:
 *   autobuy_keep   1   0 = off, 1 = on
 */

#include <amxmodx>
#include <cstrike>
#include <fakemeta>

#define PLUGIN  "Autobuy Keep"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define PRIMARY_GUNS (CSI_ALL_SHOTGUNS | CSI_ALL_SMGS | CSI_ALL_RIFLES | CSI_ALL_SNIPERRIFLES | CSI_ALL_MACHINEGUNS)

new g_pEnable;
new bool:g_inAutobuy[MAX_PLAYERS + 1];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("autobuy_keep", "1");

	register_forward(FM_ClientCommand, "fw_ClientCommand");
	register_forward(FM_ClientCommand, "fw_ClientCommand_Post", 1);
}

public client_disconnected(id)
{
	g_inAutobuy[id] = false;
}

public fw_ClientCommand(id)
{
	new cmd[16];
	read_argv(0, cmd, charsmax(cmd));
	// The F1 bind "autobuy" reaches the server as "cl_autobuy", and F2 as "cl_rebuy".
	// The stock rebuy already keeps a primary gun, but it can replace a shield.
	g_inAutobuy[id] = (equali(cmd, "cl_autobuy") || equali(cmd, "autobuy") || equali(cmd, "cl_rebuy") || equali(cmd, "rebuy")) && get_pcvar_num(g_pEnable) && has_primary(id);
	return FMRES_IGNORED;
}

public fw_ClientCommand_Post(id)
{
	g_inAutobuy[id] = false;
	return FMRES_IGNORED;
}

bool:has_primary(id)
{
	return is_user_alive(id) && ((pev(id, pev_weapons) & PRIMARY_GUNS) || cs_get_user_shield(id));
}

public CS_OnBuyAttempt(id, item)
{
	if (!g_inAutobuy[id])
		return PLUGIN_CONTINUE;
	if (item == CSI_SHIELD || item == CSI_SHIELDGUN || (item <= CSI_LAST_WEAPON && (1 << item) & PRIMARY_GUNS))
		return PLUGIN_HANDLED;
	return PLUGIN_CONTINUE;
}
