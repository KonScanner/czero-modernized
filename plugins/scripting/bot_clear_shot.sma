/* Bot Clear Shot
 *
 * Team mate bots do not fire through you. When you stand in the line of
 * fire of a bot, the bot holds its fire and steps to the side, away from
 * you. The bot keeps its aim on the enemy, so it fires again as soon as
 * the line is clear.
 *
 * Why: the stock check (CCSBot::IsFriendInLineOfFire in cs.so) traces one
 * thin ray along the aim, and only with mp_friendlyfire 1. The spread and
 * the recoil of the gun still hit a team mate near that ray. High-skill
 * bots with a pistol use "rapid fire": CCSBot::Upkeep presses the trigger
 * in each frame with no team mate check. And a stock bot never moves to
 * get a clear shot.
 *
 * How: each frame, a bot sends its view angles, moves and buttons to the
 * engine (pfnRunPlayerMove). The plugin hooks this call:
 *   1. The line of fire starts at the gun of the bot and follows its view
 *      (with the punch angle). The target is the nearest visible enemy
 *      within 10 degrees of the view, else the first wall.
 *   2. A team mate is in the line of fire when the team mate:
 *        - is in front of the bot and not farther than the target,
 *        - has no wall between the bot and the team mate,
 *        - is on the line, or close to it: the line passes through the
 *          body box (32 x 32 x 72 units, 36 high when crouched), or nearer
 *          to it than bot_clear_shot_margin + bot_clear_shot_spread x the
 *          distance from the bot. A shot close past the team mate is
 *          allowed; a shot through the team mate is not.
 *   3. The bot wants to fire when it presses fire, or when a visible enemy
 *      is within 10 degrees of its view. (The stock check can stop the
 *      fire before the plugin sees it.)
 *   4. When 2 and 3 are true, the plugin sends the input again with:
 *        - no fire button;
 *        - a strafe away from the side of the team mate. If the team mate
 *          is on the line, the bot goes to the side with more room. A side
 *          with a wall or a drop is not used. The side stays for 0.5 s, so
 *          the bot does not shake;
 *        - a step back when the team mate is nearer than 96 units, else no
 *          forward move.
 *      On a ladder, the bot only holds its fire.
 *   Grenades, the C4 and the knife are not changed.
 *
 * Cvars:
 *   bot_clear_shot         1     0 = off
 *   bot_clear_shot_margin  2     units from the line to the body box
 *   bot_clear_shot_spread  0.01  extra units for each unit of distance
 *                                (0.01 = 5 units at 500 units)
 *   bot_clear_shot_bots    0     1 = also keep team mate bots safe
 *   bot_clear_shot_log     0     1 = logs/bot_clear_shot.log: one line when
 *                                a bot holds its fire, one when it is clear
 */

#include <amxmodx>
#include <fakemeta>

#define PLUGIN  "Bot Clear Shot"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define LOG_FILE      "bot_clear_shot.log"
#define MAX_RANGE     8192.0
#define AIM_CONE      0.985   // cos(10 degrees)
#define TARGET_DEPTH  24.0    // a team mate this far past the target still counts
#define BACK_RANGE    96.0
#define BACK_SCALE    0.6
#define SIDE_HOLD     0.5
#define SIDE_ROOM     48.0
#define SIDE_CENTER   8.0     // a team mate this near the line: use the side with more room
#define MIN_ROOM      0.5
#define STEP_DOWN     40.0

const SKIP_WEAPONS = (1 << CSW_KNIFE) | (1 << CSW_HEGRENADE) | (1 << CSW_FLASHBANG) |
	(1 << CSW_SMOKEGRENADE) | (1 << CSW_C4);

new g_pEnable, g_pMargin, g_pSpread, g_pBots, g_pLog;
new g_tr;
new bool:g_inMove;

new g_side[MAX_PLAYERS + 1];             // -1 left, 1 right, 0 no room
new Float:g_sideUntil[MAX_PLAYERS + 1];
new bool:g_holding[MAX_PLAYERS + 1];
new Float:g_holdStart[MAX_PLAYERS + 1];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("bot_clear_shot", "1");
	g_pMargin = register_cvar("bot_clear_shot_margin", "2");
	g_pSpread = register_cvar("bot_clear_shot_spread", "0.01");
	g_pBots   = register_cvar("bot_clear_shot_bots", "0");
	g_pLog    = register_cvar("bot_clear_shot_log", "0");

	register_forward(FM_RunPlayerMove, "fw_RunPlayerMove");

	g_tr = create_tr2();
}

public plugin_end()
{
	free_tr2(g_tr);
}

public client_disconnected(id)
{
	g_side[id] = 0;
	g_sideUntil[id] = 0.0;
	g_holding[id] = false;
}

/* ---------- Input hook ---------- */

public fw_RunPlayerMove(id, const Float:angles[3], Float:fmove, Float:smove, Float:upmove, buttons, impulse, msec)
{
	if (g_inMove || !get_pcvar_num(g_pEnable) || !is_user_alive(id))
		return FMRES_IGNORED;

	if (SKIP_WEAPONS & (1 << get_user_weapon(id)))
	{
		end_hold(id);
		return FMRES_IGNORED;
	}

	new Float:gun[3], Float:ofs[3], Float:aim[3], Float:dir[3];
	pev(id, pev_origin, gun);
	pev(id, pev_view_ofs, ofs);
	pev(id, pev_punchangle, aim);
	for (new i = 0; i < 3; i++)
	{
		gun[i] += ofs[i];
		aim[i] += angles[i];
	}
	angle_vector(aim, ANGLEVECTOR_FORWARD, dir);

	new team = get_user_team(id);
	new Float:t, Float:off;

	// Most frames stop here: no team mate near the line, no trace needed.
	if (!find_mate(id, team, gun, dir, MAX_RANGE, false, t, off))
	{
		end_hold(id);
		return FMRES_IGNORED;
	}

	new bool:enemy;
	new Float:target = target_range(id, team, gun, dir, enemy);
	if (!enemy && !(buttons & IN_ATTACK))
	{
		end_hold(id);
		return FMRES_IGNORED;
	}

	new mate = find_mate(id, team, gun, dir, target + TARGET_DEPTH, true, t, off);
	if (!mate)
	{
		end_hold(id);
		return FMRES_IGNORED;
	}

	new side = 0;
	new Float:newF = fmove, Float:newS = smove;
	if (pev(id, pev_movetype) != MOVETYPE_FLY)
	{
		new Float:speed;
		pev(id, pev_maxspeed, speed);
		side = pick_side(id, mate, angles, gun);
		newS = float(side) * speed;
		newF = (t < BACK_RANGE) ? -BACK_SCALE * speed : 0.0;
	}
	start_hold(id, mate, t, off, target, enemy, side, newF < 0.0);

	new Float:view[3];
	view[0] = angles[0];
	view[1] = angles[1];
	view[2] = angles[2];
	new newButtons = buttons & ~IN_ATTACK;

	g_inMove = true;
	engfunc(EngFunc_RunPlayerMove, id, view, newF, newS, upmove, newButtons, impulse, msec);
	g_inMove = false;
	return FMRES_SUPERCEDE;
}

/* ---------- Line of fire ---------- */

// The nearest team mate near the line of fire, nearer than maxT along the
// line. With traces, a team mate behind a wall does not count.
find_mate(id, team, const Float:gun[3], const Float:dir[3], Float:maxT, bool:traces, &Float:bestT, &Float:bestOff)
{
	new best = 0;
	new bool:bots = get_pcvar_num(g_pBots) != 0;
	new Float:margin = get_pcvar_float(g_pMargin);
	new Float:spread = get_pcvar_float(g_pSpread);
	new Float:pos[3], Float:mn[3], Float:mx[3], Float:eye[3];
	bestT = maxT;

	for (new m = 1; m <= MaxClients; m++)
	{
		if (m == id || !is_user_alive(m) || get_user_team(m) != team)
			continue;
		if (!bots && is_user_bot(m))
			continue;

		pev(m, pev_origin, pos);
		new Float:t = (pos[0] - gun[0]) * dir[0] + (pos[1] - gun[1]) * dir[1] + (pos[2] - gun[2]) * dir[2];
		if (t <= 0.0 || t >= bestT)
			continue;

		// The distance from the point of the line nearest to the team mate
		// to the body box. 0 = the line goes through the box.
		pev(m, pev_absmin, mn);
		pev(m, pev_absmax, mx);
		new Float:off2 = 0.0;
		for (new i = 0; i < 3; i++)
		{
			new Float:c = gun[i] + dir[i] * t;
			new Float:d = 0.0;
			if (c < mn[i])
				d = mn[i] - c;
			else if (c > mx[i])
				d = c - mx[i];
			off2 += d * d;
		}

		new Float:limit = margin + spread * t;
		if (off2 > limit * limit)
			continue;

		if (traces)
		{
			pev(m, pev_view_ofs, eye);
			for (new i = 0; i < 3; i++)
				eye[i] += pos[i];
			if (!clear_line(id, gun, pos) && !clear_line(id, gun, eye))
				continue;
		}

		best = m;
		bestT = t;
		bestOff = floatsqroot(off2);
	}
	return best;
}

// The distance to the target of the bot: the nearest visible enemy within
// 10 degrees of the view, else the first wall along the view.
Float:target_range(id, team, const Float:gun[3], const Float:dir[3], &bool:enemy)
{
	new Float:end[3], Float:pos[3], Float:eye[3], Float:fraction;
	for (new i = 0; i < 3; i++)
		end[i] = gun[i] + dir[i] * MAX_RANGE;
	engfunc(EngFunc_TraceLine, gun, end, IGNORE_MONSTERS, id, g_tr);
	get_tr2(g_tr, TR_flFraction, fraction);
	new Float:best = fraction * MAX_RANGE;
	enemy = false;

	for (new e = 1; e <= MaxClients; e++)
	{
		if (e == id || !is_user_alive(e) || get_user_team(e) == team)
			continue;

		pev(e, pev_origin, pos);
		new Float:to[3];
		for (new i = 0; i < 3; i++)
			to[i] = pos[i] - gun[i];
		new Float:dist = floatsqroot(to[0] * to[0] + to[1] * to[1] + to[2] * to[2]);
		if (dist < 1.0 || (to[0] * dir[0] + to[1] * dir[1] + to[2] * dir[2]) < AIM_CONE * dist)
			continue;
		if (enemy && dist >= best)
			continue;

		pev(e, pev_view_ofs, eye);
		for (new i = 0; i < 3; i++)
			eye[i] += pos[i];
		if (!clear_line(id, gun, pos) && !clear_line(id, gun, eye))
			continue;

		best = dist;
		enemy = true;
	}
	return best;
}

bool:clear_line(id, const Float:from[3], const Float:to[3])
{
	new Float:fraction;
	engfunc(EngFunc_TraceLine, from, to, IGNORE_MONSTERS, id, g_tr);
	get_tr2(g_tr, TR_flFraction, fraction);
	return fraction >= 1.0;
}

/* ---------- Strafe ---------- */

// -1 = left, 1 = right, 0 = no room on either side.
pick_side(id, mate, const Float:angles[3], const Float:gun[3])
{
	new Float:yaw[3], Float:right[3], Float:pos[3];
	yaw[1] = angles[1];
	angle_vector(yaw, ANGLEVECTOR_RIGHT, right);

	new Float:now = get_gametime();
	if (g_side[id] != 0 && now < g_sideUntil[id] && side_room(id, right, g_side[id]) >= MIN_ROOM)
		return g_side[id];

	pev(mate, pev_origin, pos);
	new Float:lateral = (pos[0] - gun[0]) * right[0] + (pos[1] - gun[1]) * right[1];

	new side;
	if (lateral > SIDE_CENTER)
		side = -1;
	else if (lateral < -SIDE_CENTER)
		side = 1;
	else
		side = side_room(id, right, 1) >= side_room(id, right, -1) ? 1 : -1;

	if (side_room(id, right, side) < MIN_ROOM)
		side = side_room(id, right, -side) >= MIN_ROOM ? -side : 0;

	g_side[id] = side;
	g_sideUntil[id] = now + SIDE_HOLD;
	return side;
}

// The part of SIDE_ROOM that the bot can move to that side (0.0 - 1.0).
// 0.0 when the floor at the end is more than STEP_DOWN below the feet.
Float:side_room(id, const Float:right[3], side)
{
	new Float:from[3], Float:to[3], Float:mins[3], Float:end[3], Float:fraction, Float:below;
	pev(id, pev_origin, from);
	pev(id, pev_mins, mins);
	for (new i = 0; i < 2; i++)
		to[i] = from[i] + right[i] * SIDE_ROOM * float(side);
	to[2] = from[2];

	new hull = (pev(id, pev_flags) & FL_DUCKING) ? HULL_HEAD : HULL_HUMAN;
	engfunc(EngFunc_TraceHull, from, to, DONT_IGNORE_MONSTERS, hull, id, g_tr);
	if (get_tr2(g_tr, TR_StartSolid) || get_tr2(g_tr, TR_AllSolid))
		return 0.0;
	get_tr2(g_tr, TR_flFraction, fraction);
	get_tr2(g_tr, TR_vecEndPos, end);

	to[0] = end[0];
	to[1] = end[1];
	to[2] = end[2] + mins[2] - STEP_DOWN;
	engfunc(EngFunc_TraceLine, end, to, IGNORE_MONSTERS, id, g_tr);
	get_tr2(g_tr, TR_flFraction, below);
	return below < 1.0 ? fraction : 0.0;
}

/* ---------- Log ---------- */

start_hold(id, mate, Float:t, Float:off, Float:target, bool:enemy, side, bool:back)
{
	if (g_holding[id])
		return;
	g_holding[id] = true;
	g_holdStart[id] = get_gametime();

	if (!get_pcvar_num(g_pLog))
		return;
	new map[32];
	get_mapname(map, charsmax(map));
	log_to_file(LOG_FILE, "[%s] %n holds fire: %n %.0f u ahead, line %.0f u from the body; target %s at %.0f u; move %s%s",
		map, id, mate, t, off, enemy ? "enemy" : "wall", target,
		side < 0 ? "left" : (side > 0 ? "right" : "none"), back ? " and back" : "");
}

end_hold(id)
{
	if (!g_holding[id])
		return;
	g_holding[id] = false;

	if (!get_pcvar_num(g_pLog))
		return;
	new map[32];
	get_mapname(map, charsmax(map));
	log_to_file(LOG_FILE, "[%s] %n clear after %.2f s", map, id, get_gametime() - g_holdStart[id]);
}
