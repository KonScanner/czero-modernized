/* CS2 Kill Rewards
 *
 * The stock game pays $300 for each kill. This plugin pays the CS2 kill award
 * of the gun that made the kill, for humans and bots. Examples: AWP $100,
 * most SMGs $600, Nova (M3) $900, knife $1500. See cs2_rules_data.inc.
 *
 * Team kills and all other money changes stay as they are.
 *
 * A human killer gets a chat line as in CS2:
 *   +$600: Award for neutralizing an enemy with MAC-10
 *
 * Load this plugin before kill_assist: kill_assist measures the money of the
 * killer after the kill, and pays a share of that reward.
 *
 * Cvars:
 *   cs2_kill_rewards       1  0 = stock rewards
 *   cs2_kill_rewards_chat  1  0 = no chat line
 */

#include <amxmodx>
#include <cstrike>
#include <hamsandwich>
#include "cs2_rules_data.inc"

#define PLUGIN  "CS2 Kill Rewards"
#define VERSION "1.1"
#define AUTHOR  "KonScanner"

#define MAX_MONEY 16000

// CS2 names, by CSW index.
new const g_cs2Name[][] =
{
	"", "P250", "Shield", "SSG 08", "HE Grenade", "XM1014", "C4", "MAC-10",
	"AUG", "Smoke Grenade", "Dual Berettas", "Five-SeveN", "UMP-45", "SCAR-20",
	"Galil AR", "FAMAS", "USP-S", "Glock-18", "AWP", "MP5-SD", "M249", "Nova",
	"M4A1-S", "MP9", "G3SG1", "Flashbang", "Desert Eagle", "SG 553", "AK-47",
	"Knife", "P90"
};

new g_pEnable, g_pChat;
new g_killer, g_victim, g_moneyBefore;
new g_weapon[32];
new bool:g_botHams;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("cs2_kill_rewards", "1");
	g_pChat = register_cvar("cs2_kill_rewards_chat", "1");

	RegisterHam(Ham_Killed, "player", "fw_Killed");
	RegisterHam(Ham_Killed, "player", "fw_Killed_Post", 1);
	register_event("DeathMsg", "event_death", "a");
	register_message(get_user_msgid("Money"), "message_money");
}

public client_putinserver(id)
{
	// CZ bots use their own class, so "player" hooks do not reach them.
	if (is_user_bot(id) && !g_botHams)
		set_task(0.1, "task_bot_hams", id);
}

public task_bot_hams(id)
{
	if (g_botHams || !is_user_connected(id) || !is_user_bot(id))
		return;

	g_botHams = true;
	RegisterHamFromEntity(Ham_Killed, id, "fw_Killed");
	RegisterHamFromEntity(Ham_Killed, id, "fw_Killed_Post", 1);
}

public fw_Killed(victim, attacker)
{
	g_killer = 0;
	if (!get_pcvar_num(g_pEnable) || attacker == victim || !(1 <= attacker <= MaxClients) || !is_user_connected(attacker))
		return HAM_IGNORED;

	g_killer = attacker;
	g_victim = victim;
	g_moneyBefore = cs_get_user_money(attacker);
	g_weapon[0] = EOS;
	return HAM_IGNORED;
}

// The game sends this message inside Killed, with the real weapon name.
public event_death()
{
	if (g_killer && read_data(2) == g_victim)
		read_data(4, g_weapon, charsmax(g_weapon));
}

// The stock $300 must not show on the HUD: fw_Killed_Post sends the real amount.
public message_money(msgId, msgDest, msgEnt)
{
	return (g_killer && msgEnt == g_killer) ? PLUGIN_HANDLED : PLUGIN_CONTINUE;
}

public fw_Killed_Post(victim)
{
	new killer = g_killer;
	if (!killer || victim != g_victim)
		return HAM_IGNORED;
	g_killer = 0;

	new money = cs_get_user_money(killer);
	new weapon = kill_weapon(killer);
	new award = (0 < weapon < sizeof g_cs2Award) ? g_cs2Award[weapon] : 0;

	// Only a paid kill changes: a team kill costs money, and it stays.
	new bool:paid = money > g_moneyBefore && award > 0;
	if (paid)
		money = min(g_moneyBefore + award, MAX_MONEY);

	cs_set_user_money(killer, money, 1);

	if (paid && get_pcvar_num(g_pChat) && !is_user_bot(killer) && weapon < sizeof g_cs2Name)
		client_print_color(killer, print_team_default, "^4+$%d^1: Award for neutralizing an enemy with %s", award, g_cs2Name[weapon]);
	return HAM_IGNORED;
}

kill_weapon(killer)
{
	new weapon = 0;
	if (equal(g_weapon, "grenade"))
		weapon = CSW_HEGRENADE;
	else if (g_weapon[0])
	{
		new name[40];
		formatex(name, charsmax(name), "weapon_%s", g_weapon);
		weapon = get_weaponid(name);
	}

	// The name is missing or not a weapon: use the gun in the hand.
	if (!weapon)
		weapon = get_user_weapon(killer);

	return weapon;
}
