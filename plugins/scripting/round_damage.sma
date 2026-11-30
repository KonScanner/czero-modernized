/* Round Damage Report
 *
 * At the end of each round, each human player sees the damage that the player
 * gave to and took from each other player, with the number of hits, like the
 * CS2 report. The full list goes to the console, in the CS2 format. A short
 * list shows on the HUD.
 *
 * The damage is the real health loss, so armor is included and a hit can not
 * count more than the health that the target had.
 *
 * Cvars:
 *   round_damage      1  0 = off
 *   round_damage_hud  1  0 = console only
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "Round Damage Report"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define HUD_ROWS 8
#define HUD_HOLD 8.0
#define REPORT_DELAY 0.3

new g_pEnable, g_pHud, g_hudSync;
new g_damage[MAX_PLAYERS + 1][MAX_PLAYERS + 1];
new g_hits[MAX_PLAYERS + 1][MAX_PLAYERS + 1];
new Float:g_healthBefore[MAX_PLAYERS + 1];
new bool:g_botHams;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("round_damage", "1");
	g_pHud    = register_cvar("round_damage_hud", "1");

	RegisterHam(Ham_TakeDamage, "player", "fw_TakeDamage");
	RegisterHam(Ham_TakeDamage, "player", "fw_TakeDamage_Post", 1);
	register_event("HLTV", "event_new_round", "a", "1=0", "2=0");
	register_logevent("event_round_end", 2, "1=Round_End");

	g_hudSync = CreateHudSyncObj();
}

public client_putinserver(id)
{
	clear_player(id);

	// CZ bots use their own class, so "player" hooks do not reach them.
	if (is_user_bot(id) && !g_botHams)
		set_task(0.1, "task_bot_hams", id);
}

public client_disconnected(id)
{
	clear_player(id);
}

public task_bot_hams(id)
{
	if (g_botHams || !is_user_connected(id) || !is_user_bot(id))
		return;

	g_botHams = true;
	RegisterHamFromEntity(Ham_TakeDamage, id, "fw_TakeDamage");
	RegisterHamFromEntity(Ham_TakeDamage, id, "fw_TakeDamage_Post", 1);
}

clear_player(id)
{
	for (new other = 0; other <= MAX_PLAYERS; other++)
	{
		g_damage[id][other] = g_damage[other][id] = 0;
		g_hits[id][other] = g_hits[other][id] = 0;
	}
}

public event_new_round()
{
	for (new id = 1; id <= MaxClients; id++)
		clear_player(id);
}

public fw_TakeDamage(victim)
{
	pev(victim, pev_health, g_healthBefore[victim]);
	return HAM_IGNORED;
}

public fw_TakeDamage_Post(victim, inflictor, attacker)
{
	if (!(1 <= attacker <= MaxClients) || attacker == victim || !is_user_connected(attacker))
		return HAM_IGNORED;

	new Float:health;
	pev(victim, pev_health, health);

	new loss = floatround(g_healthBefore[victim] - floatmax(health, 0.0));
	if (loss > 0)
	{
		g_damage[attacker][victim] += loss;
		g_hits[attacker][victim]++;
	}
	return HAM_IGNORED;
}

// The game logs the round end inside the last kill, before that hit is counted.
// The delay also puts the HUD list after the statsx messages, which take its channel.
public event_round_end()
{
	if (get_pcvar_num(g_pEnable))
		set_task(REPORT_DELAY, "task_report");
}

public task_report()
{
	for (new id = 1; id <= MaxClients; id++)
		if (is_user_connected(id) && !is_user_bot(id))
			report(id);
}

report(id)
{
	new hud[512], len = 0, rows = 0, more = 0;
	new name[32];

	client_print(id, print_console, "------- Round damage -------");
	for (new other = 1; other <= MaxClients; other++)
	{
		if (other == id || !is_user_connected(other) || (!g_hits[id][other] && !g_hits[other][id]))
			continue;

		get_user_name(other, name, charsmax(name));
		if (g_hits[id][other])
			client_print(id, print_console, "Damage Given to ^"%s^" - %d in %d %s", name, g_damage[id][other], g_hits[id][other], g_hits[id][other] == 1 ? "hit" : "hits");
		if (g_hits[other][id])
			client_print(id, print_console, "Damage Taken from ^"%s^" - %d in %d %s", name, g_damage[other][id], g_hits[other][id], g_hits[other][id] == 1 ? "hit" : "hits");

		if (rows >= HUD_ROWS)
		{
			more++;
			continue;
		}
		rows++;
		len += formatex(hud[len], charsmax(hud) - len, "%s:", name);
		if (g_hits[id][other])
			len += formatex(hud[len], charsmax(hud) - len, " gave %d in %d", g_damage[id][other], g_hits[id][other]);
		if (g_hits[other][id])
			len += formatex(hud[len], charsmax(hud) - len, "%s took %d in %d", g_hits[id][other] ? "," : "", g_damage[other][id], g_hits[other][id]);
		len += formatex(hud[len], charsmax(hud) - len, "^n");
	}

	if (!rows)
	{
		client_print(id, print_console, "No damage this round.");
		return;
	}

	if (more)
		formatex(hud[len], charsmax(hud) - len, "+%d more in the console", more);

	if (get_pcvar_num(g_pHud))
	{
		set_hudmessage(255, 255, 255, 0.02, 0.28, 0, 0.0, HUD_HOLD, 0.1, 0.5, -1);
		ShowSyncHudMsg(id, g_hudSync, "Round damage^n%s", hud);
	}
}
