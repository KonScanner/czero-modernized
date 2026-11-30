/* Bot Sight Log
 *
 * A diagnostic plugin. It writes one line to logs/bot_sight.log each time a
 * bot fires at a human player (at most one line for each bot in 0.3 s).
 *
 * Stock CZ bot code (cs.so) fires in three cases only:
 *   - CCSBot::FireWeaponAtEnemy: needs m_isEnemyVisible. CCSBot::IsVisible
 *     sets it with a trace that ignores glass: any brush entity with a
 *     render mode (fences, bars, railings, some opaque walls too).
 *   - Blind fire: a flashed bot fires blindly (m_blindFire, 10 % chance).
 *   - A grenade throw.
 * The line shows the bot state (visible flag, visible body parts, blind)
 * and a trace from the bot eyes to the head, body, feet and both sides of
 * the human. A trace that a wall stops shows the class, render mode and
 * texture of that wall.
 *
 * Cvars:
 *   bot_sight_log  1  0 = off
 */

#include <amxmodx>
#include <fakemeta>

#define PLUGIN  "Bot Sight Log"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define LOG_FILE      "bot_sight.log"
#define LOG_INTERVAL  0.3
#define SIDE_OFFSET   13.0

// CCSBot::VisiblePartType
#define PART_GUT    1
#define PART_HEAD   2
#define PART_LEFT   4
#define PART_RIGHT  8
#define PART_FEET   16

new g_pEnable;
new Float:g_next[MAX_PLAYERS + 1];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	g_pEnable = register_cvar("bot_sight_log", "1");
	register_forward(FM_CmdStart, "fw_CmdStart");
}

public fw_CmdStart(id, uc)
{
	if (!get_pcvar_num(g_pEnable) || !is_user_bot(id) || !is_user_alive(id)
		|| !(get_uc(uc, UC_Buttons) & IN_ATTACK))
		return FMRES_IGNORED;

	new weapon = get_user_weapon(id);
	if (weapon == CSW_HEGRENADE || weapon == CSW_FLASHBANG || weapon == CSW_SMOKEGRENADE
		|| weapon == CSW_C4 || weapon == CSW_KNIFE)
		return FMRES_IGNORED;

	new enemy = get_ent_data_entity(id, "CCSBot", "m_enemy");
	if (enemy > 0 && (enemy > MaxClients || is_user_bot(enemy)))
		return FMRES_IGNORED;   // bot against bot: not the problem

	new Float:now = get_gametime();
	if (now < g_next[id])
		return FMRES_IGNORED;
	g_next[id] = now + LOG_INTERVAL;

	new bool:blind = get_ent_data_float(id, "CBasePlayer", "m_blindUntilTime") > now;
	new line[512];
	new len = formatex(line, charsmax(line), "%n -> %s | visible %d parts %s | blind %d blindFire %d | ",
		id, enemy > 0 ? "human" : "nobody",
		get_ent_data(id, "CCSBot", "m_isEnemyVisible"),
		parts_text(get_ent_data(id, "CCSBot", "m_visibleEnemyParts")),
		blind, get_ent_data(id, "CCSBot", "m_blindFire"));

	if (enemy > 0 && is_user_alive(enemy))
		len += trace_text(id, enemy, line[len], charsmax(line) - len);
	log_to_file(LOG_FILE, "%s", line);
	return FMRES_IGNORED;
}

parts_text(parts)
{
	new text[24];
	formatex(text, charsmax(text), "%s%s%s%s%s%s",
		parts & PART_HEAD ? "H" : "", parts & PART_GUT ? "B" : "",
		parts & PART_FEET ? "F" : "", parts & PART_LEFT ? "L" : "",
		parts & PART_RIGHT ? "R" : "", parts ? "" : "-");
	return text;
}

// The real view from the bot eyes to five points of the human.
trace_text(bot, human, out[], maxlen)
{
	new Float:eye[3], Float:ofs[3], Float:origin[3], Float:mins[3];
	pev(bot, pev_origin, eye);
	pev(bot, pev_view_ofs, ofs);
	for (new i = 0; i < 3; i++)
		eye[i] += ofs[i];
	pev(human, pev_origin, origin);
	pev(human, pev_view_ofs, ofs);
	pev(human, pev_mins, mins);

	// The side direction is at right angles to the line from the bot.
	new Float:side[3];
	side[0] = -(origin[1] - eye[1]);
	side[1] = origin[0] - eye[0];
	side[2] = 0.0;
	new Float:sideLen = vector_length(side);
	if (sideLen > 0.0)
		for (new i = 0; i < 2; i++)
			side[i] *= SIDE_OFFSET / sideLen;

	new Float:points[5][3];
	for (new i = 0; i < 3; i++)
	{
		points[0][i] = origin[i] + ofs[i];   // head
		points[1][i] = origin[i];            // body
		points[2][i] = origin[i];            // feet
		points[3][i] = origin[i] + side[i];  // left side
		points[4][i] = origin[i] - side[i];  // right side
	}
	points[2][2] = origin[2] + mins[2] + 5.0;

	static const names[5][] = { "H", "B", "F", "L", "R" };
	new len = formatex(out, maxlen, "dist %.0f |", get_distance_f(eye, origin));
	for (new p = 0; p < 5; p++)
	{
		new what[96];
		blocker(bot, eye, points[p], what, charsmax(what));
		len += formatex(out[len], maxlen - len, " %s:%s", names[p], what);
	}
	return len;
}

// "clear", or what stops a trace that does not ignore glass.
blocker(bot, const Float:from[3], const Float:to[3], what[], maxlen)
{
	new tr = create_tr2();
	engfunc(EngFunc_TraceLine, from, to, IGNORE_MONSTERS, bot, tr);
	new Float:fraction;
	get_tr2(tr, TR_flFraction, fraction);
	new hit = get_tr2(tr, TR_pHit);
	free_tr2(tr);
	if (fraction >= 1.0)
	{
		copy(what, maxlen, "clear");
		return;
	}

	new texture[32], classname[32];
	new ent = hit > 0 ? hit : 0;
	engfunc(EngFunc_TraceTexture, ent, from, to, texture, charsmax(texture));
	if (ent > 0)
	{
		pev(ent, pev_classname, classname, charsmax(classname));
		formatex(what, maxlen, "%s(render %d)[%s]", classname, pev(ent, pev_rendermode), texture);
	}
	else
		formatex(what, maxlen, "world[%s]", texture);
}

public client_disconnected(id)
{
	g_next[id] = 0.0;
}
