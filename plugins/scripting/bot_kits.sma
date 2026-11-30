/* Bot Kits
 *
 * CT bots buy a defuse kit when they have money to spare after their own
 * buy. This applies on bomb maps, at Hard and Expert level only.
 *
 * The math (defaults):
 *   - The kit costs $200 (the stock CZ price; cs2_prices does not change it).
 *   - A bot buys the kit only if it keeps bot_kits_keep ($1000) after it.
 *     So it needs $1200 or more after its own buy.
 *   - The smallest round income is the loss bonus, $1400 (cs2_economy).
 *     $1000 + $1400 = $2400, so after a loss the bot can still buy a
 *     FAMAS ($2250) or a Galil ($2000) the next round.
 *
 * Timing: the stock bot code buys its weapons in the first second of the
 * round, and sometimes a kit (50 % chance). The plugin waits until the
 * money of the bot has not changed for 1 s. Thus the kit never takes the
 * money of the rifle or the armor. The stock buy rules stay active: buy
 * zone, buy time, team, bomb map.
 *
 * Level:
 *   - Career: the game does not send the campaign level to the server. The
 *     plugin reads it from the career save of the human player name:
 *     Save/CZProfile-<name>.czp, or MissionPacks/<pack>/Save/CZProfile-<name>.czp
 *     (the newest file). Byte layout: "CZP\0", version (4 bytes), name,
 *     points (4 bytes), level (2 bytes: 0 Easy, 1 Normal, 2 Hard, 3 Expert).
 *   - Other games (Create Server): the bot_difficulty cvar.
 *
 * Cvars:
 *   bot_kits            1     0 = off
 *   bot_kits_keep       1000  the money that the bot keeps after the kit
 *   bot_kits_min_level  2     0 Easy, 1 Normal, 2 Hard, 3 Expert
 *   bot_kits_log        1     1 = one line in logs/bot_kits.log for each kit
 */

#include <amxmodx>
#include <cstrike>
#include <fakemeta>

#define PLUGIN  "Bot Kits"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define KIT_PRICE      200
#define TEAM_CT        2
#define LOG_FILE       "bot_kits.log"

#define CHECK_STEP     0.5     // money samples at 0.5 s, 1.0 s, ... 10 s
#define CHECK_COUNT    20
#define STABLE_TIME    1.0     // no money change for this long = buy done

#define TASK_CHECK     7400

new g_pEnable, g_pKeep, g_pMinLevel, g_pLog, g_pBotDifficulty;
new g_lastMoney[MAX_PLAYERS + 1];
new Float:g_stableSince[MAX_PLAYERS + 1];
new bool:g_done[MAX_PLAYERS + 1];

// Career level cache for one human name, for this map.
new g_levelName[32];
new g_level = -1;
new bool:g_career;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("bot_kits", "1");
	g_pKeep = register_cvar("bot_kits_keep", "1000");
	g_pMinLevel = register_cvar("bot_kits_min_level", "2");
	g_pLog = register_cvar("bot_kits_log", "1");
	g_pBotDifficulty = get_cvar_pointer("bot_difficulty");

	register_event("HLTV", "ev_new_round", "a", "1=0", "2=0");
}

public ev_new_round()
{
	remove_task(TASK_CHECK);
	if (!get_pcvar_num(g_pEnable) || !get_gamerules_int("CHalfLifeMultiplay", "m_bMapHasBombTarget"))
		return;

	for (new id = 1; id <= MaxClients; id++)
	{
		g_lastMoney[id] = -1;
		g_done[id] = false;
	}
	set_task(CHECK_STEP, "task_check", TASK_CHECK, _, _, "a", CHECK_COUNT);
}

public task_check()
{
	new level = current_level();
	if (level < get_pcvar_num(g_pMinLevel))
		return;

	new Float:now = get_gametime();
	new keep = max(get_pcvar_num(g_pKeep), 0);
	new players[MAX_PLAYERS], num;
	get_players(players, num, "adeh", "CT");
	for (new i = 0; i < num; i++)
	{
		new id = players[i];
		if (g_done[id])
			continue;
		if (cs_get_user_defuse(id))
		{
			g_done[id] = true;
			continue;
		}

		new money = cs_get_user_money(id);
		if (money != g_lastMoney[id])
		{
			g_lastMoney[id] = money;
			g_stableSince[id] = now;
			continue;
		}
		if (now - g_stableSince[id] < STABLE_TIME - 0.01)
			continue;

		// The bot is done with its own buy: decide one time for this round.
		g_done[id] = true;
		if (money < KIT_PRICE + keep || !cs_get_user_buyzone(id))
			continue;

		engclient_cmd(id, "defuser");
		if (get_pcvar_num(g_pLog))
			log_to_file(LOG_FILE, "%n: $%d -> %s (level %d)", id, money,
				cs_get_user_defuse(id) ? "bought a kit" : "buy failed", level);
	}
}

/* ---------- Level ---------- */

current_level()
{
	new name[32];
	if (!human_name(name, charsmax(name)))
		return bot_difficulty();

	if (!equal(name, g_levelName))
	{
		copy(g_levelName, charsmax(g_levelName), name);
		g_level = career_level(name);
		g_career = g_level >= 0;
	}
	return g_career ? g_level : bot_difficulty();
}

bot_difficulty()
{
	return g_pBotDifficulty ? get_pcvar_num(g_pBotDifficulty) : 0;
}

bool:human_name(name[], len)
{
	new players[MAX_PLAYERS], num;
	get_players(players, num, "ch");
	if (!num)
		return false;
	get_user_name(players[0], name, len);
	return true;
}

// The level from the newest career save of this name, or -1.
career_level(const name[])
{
	new path[256], best[256], bestTime = -1;
	formatex(path, charsmax(path), "Save/CZProfile-%s.czp", name);
	newer_file(path, best, charsmax(best), bestTime);

	new pack[128], FileType:type;
	new dir = open_dir("MissionPacks", pack, charsmax(pack), type);
	if (dir)
	{
		do
		{
			if (type != FileType_Directory || pack[0] == '.')
				continue;
			formatex(path, charsmax(path), "MissionPacks/%s/Save/CZProfile-%s.czp", pack, name);
			newer_file(path, best, charsmax(best), bestTime);
		}
		while (next_file(dir, pack, charsmax(pack), type));
		close_dir(dir);
	}
	return bestTime < 0 ? -1 : read_level(best, name);
}

newer_file(const path[], best[], len, &bestTime)
{
	if (!file_exists(path))
		return;
	new time = GetFileTime(path, FileTime_LastChange);
	if (time > bestTime)
	{
		bestTime = time;
		copy(best, len, path);
	}
}

read_level(const path[], const name[])
{
	new file = fopen(path, "rb");
	if (!file)
		return -1;
	new data[80];
	new size = fread_blocks(file, data, sizeof data, BLOCK_CHAR);
	fclose(file);

	if (size < 12 || (data[0] & 0xFF) != 'C' || (data[1] & 0xFF) != 'Z'
		|| (data[2] & 0xFF) != 'P' || (data[3] & 0xFF))
		return -1;

	// The name starts at byte 8 and ends with a zero byte.
	new pos = 8;
	for (new i = 0; name[i]; i++, pos++)
		if (pos >= size || (data[pos] & 0xFF) != name[i])
			return -1;
	if (pos >= size || (data[pos] & 0xFF))
		return -1;
	pos += 1 + 4;   // the zero byte, then the points
	if (pos + 1 >= size)
		return -1;

	new level = (data[pos] & 0xFF) | ((data[pos + 1] & 0xFF) << 8);
	return (0 <= level <= 3) ? level : -1;
}

public plugin_end()
{
	remove_task(TASK_CHECK);
}
