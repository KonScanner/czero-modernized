/* Bot Team Flash
 *
 * Bots on the team of a human player throw their flashbangs so that the
 * flash pops out of the sight of that human, but in the sight of the enemies.
 *
 * Why: CZ bots throw a flash at a visible enemy, or "along their path":
 * at the farthest point of their path that they can see, around the next
 * corner (CCSBot::FindGrenadeTossPathTarget). When the human goes first, that
 * point is where the human stands or looks. The stock flash (RadiusFlash in
 * cs.so) blinds each player with a clear line to the flash within 1500 units,
 * also from behind (then with a shorter fade). Thus only a wall between the
 * flash and the human keeps the human safe.
 *
 * 1. Aim (when the grenade is created, after csgo_grenades set its throw):
 *    - The plugin predicts the pop point of the throw (flight with bounces,
 *      the real gravity and fuse). If no human of the team can see it, the
 *      throw stays as it is.
 *    - Else it looks for a pop point near the target of the bot
 *      (CCSBot::m_lookAtSpot), past it, and short of it. A good point:
 *        - is hidden from each human of the team: now, and where the human
 *          will be at the pop (current speed, max. 200 units);
 *        - is visible to the target spot and to the enemies near it (CS:GO
 *          visibility and facing, as in csgo_flash), and not to the
 *          teammate bots;
 *        - has a clear arc from the hand, at most 35 degrees to the side of
 *          the view of the bot, speed 150 - 760, fuse 1.2 - 1.8 s.
 *      The plugin sets the speed and the fuse, so the flash pops in the air
 *      at that point. With no good point, the throw stays as it is.
 *    The fuse: CGrenade::TumbleThink thinks each 0.1 s. The first think at
 *    or after pev->dmgtime arms the flash; it pops at the next think.
 *
 * 2. Guard (all flashes of teammate bots):
 *    - At the arming think, if a human of the team can see the flash, the
 *      pop waits for 0.1 s more, up to bot_team_flash_delay in total.
 *    - At the pop, a human of the team is not blinded if bot_team_flash_protect is 1:
 *      the plugin blocks the screen fade and restores the blind state.
 *
 * Plugin order: load this plugin after csgo_grenades and csgo_flash.
 *
 * Cvars:
 *   bot_team_flash          1    0 = off
 *   bot_team_flash_aim      1    0 = no aim change (guard only)
 *   bot_team_flash_delay    0.4  max. extra fuse time while a human sees it
 *   bot_team_flash_protect  0    1 = teammate bot flashes never blind humans
 *   bot_team_flash_log      1    1 = logs/bot_team_flash.log
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "Bot Team Flash"
#define VERSION "1.1"
#define AUTHOR  "KonScanner"

#define FLASH_MODEL     "models/w_flashbang.mdl"
#define LOG_FILE        "bot_team_flash.log"
#define MAX_ENTS        2048

#define STOCK_RANGE     1500.0  // RadiusFlash (cs.so)
#define CSGO_RANGE      3000.0  // csgo_flash
#define SIDE_OFFSET     75.0
#define SIDE_FRACTION   0.167
#define THINK_STEP      0.1
#define MIN_SPEED       150.0
#define MAX_SPEED       760.0
#define MAX_YAW         35.0
#define MAX_PITCH       75.0
#define EFF_MIN         0.2
#define TARGET_WEIGHT   0.7
#define TEAM_PENALTY    0.5
#define NEAR_RADIUS     1500.0
#define MAX_NEAR        3
#define TRACE_BUDGET    2500
#define TARGET_RAISE    24.0    // check the target spot above the floor
#define ARC_STEPS       8
#define SIM_STEP        0.02
#define MOVE_AHEAD      200.0
#define TARGET_ANGLE    0.906   // cos(25): the bot looks at its target

new const Float:g_fuses[] = { 1.6, 1.4, 1.8, 1.2 };
new const Float:g_rings[] = { 0.0, 96.0, 192.0 };
new const Float:g_heights[] = { 16.0, 80.0, 160.0 };

// State of each flashbang of a teammate bot, by entity index.
new bool:g_tracked[MAX_ENTS];
new bool:g_armed[MAX_ENTS];
new bool:g_planned[MAX_ENTS];
new Float:g_delay[MAX_ENTS];
new Float:g_plan[MAX_ENTS][3];
new g_team[MAX_ENTS];
new g_thrower[MAX_ENTS];

// The pop in progress.
new g_popEnt;
new bool:g_snap[MAX_PLAYERS + 1];
new Float:g_preUntil[MAX_PLAYERS + 1], Float:g_preStart[MAX_PLAYERS + 1];
new Float:g_preHold[MAX_PLAYERS + 1], Float:g_preFade[MAX_PLAYERS + 1];
new g_preAlpha[MAX_PLAYERS + 1];

new g_pEnable, g_pAim, g_pDelay, g_pProtect, g_pLog;
new g_pGravity, g_pCsgoHumans;
new g_tr, g_budget, g_msgScreenFade;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable  = register_cvar("bot_team_flash", "1");
	g_pAim     = register_cvar("bot_team_flash_aim", "1");
	g_pDelay   = register_cvar("bot_team_flash_delay", "0.4");
	g_pProtect = register_cvar("bot_team_flash_protect", "0");
	g_pLog     = register_cvar("bot_team_flash_log", "1");

	RegisterHam(Ham_Think, "grenade", "fw_Think");
	RegisterHam(Ham_Think, "grenade", "fw_Think_Post", 1);
	register_forward(FM_SetModel, "fw_SetModel_Post", 1);

	g_msgScreenFade = get_user_msgid("ScreenFade");
	register_message(g_msgScreenFade, "msg_ScreenFade");

	g_tr = create_tr2();
}

public plugin_cfg()
{
	g_pGravity = get_cvar_pointer("sv_gravity");
	g_pCsgoHumans = get_cvar_pointer("csgo_flash_humans");
}

public plugin_end()
{
	free_tr2(g_tr);
}

/* ---------- Vectors and traces ---------- */

Float:dot3(const Float:a[3], const Float:b[3])
{
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

bool:normalize(Float:v[3])
{
	new Float:len = vector_length(v);
	if (len < 0.0001)
		return false;
	for (new i = 0; i < 3; i++)
		v[i] /= len;
	return true;
}

eye_of(id, Float:eye[3])
{
	new Float:ofs[3];
	pev(id, pev_origin, eye);
	pev(id, pev_view_ofs, ofs);
	for (new i = 0; i < 3; i++)
		eye[i] += ofs[i];
}

// A trace of the flash light: players and glass do not block it.
bool:light_clear(const Float:from[3], const Float:to[3], Float:endpos[3])
{
	g_budget--;
	engfunc(EngFunc_TraceLine, from, to, IGNORE_MONSTERS | IGNORE_GLASS, 0, g_tr);
	new Float:fraction;
	get_tr2(g_tr, TR_flFraction, fraction);
	get_tr2(g_tr, TR_vecEndPos, endpos);
	return fraction >= 1.0;
}

// A trace of the grenade: players block it, the thrower does not.
Float:move_trace(const Float:from[3], const Float:to[3], skip, Float:endpos[3], Float:normal[3])
{
	g_budget--;
	engfunc(EngFunc_TraceLine, from, to, DONT_IGNORE_MONSTERS, skip, g_tr);
	new Float:fraction;
	get_tr2(g_tr, TR_flFraction, fraction);
	get_tr2(g_tr, TR_vecEndPos, endpos);
	get_tr2(g_tr, TR_vecPlaneNormal, normal);
	if (get_tr2(g_tr, TR_StartSolid))
		return 0.0;
	return fraction;
}

// PercentageOfFlashForPlayer (CS:GO, as in csgo_flash).
Float:csgo_visibility(const Float:src[3], const Float:eye[3])
{
	new Float:endpos[3];
	if (light_clear(src, eye, endpos))
		return 1.0;

	new Float:dir[3], Float:right[3], Float:up[3];
	for (new i = 0; i < 3; i++)
		dir[i] = eye[i] - src[i];
	normalize(dir);
	right[0] = dir[1];
	right[1] = -dir[0];
	right[2] = 0.0;
	if (!normalize(right))
	{
		right[0] = 1.0;
		right[1] = right[2] = 0.0;
	}
	up[0] = right[1] * dir[2] - right[2] * dir[1];
	up[1] = right[2] * dir[0] - right[0] * dir[2];
	up[2] = right[0] * dir[1] - right[1] * dir[0];
	if (up[2] < 0.0)
		for (new i = 0; i < 3; i++)
			up[i] = -up[i];

	new Float:points[3][3];
	for (new i = 0; i < 3; i++)
	{
		points[0][i] = src[i] + up[i] * 50.0;
		points[1][i] = src[i] + right[i] * SIDE_OFFSET + up[i] * 10.0;
		points[2][i] = src[i] - right[i] * SIDE_OFFSET + up[i] * 10.0;
	}

	new Float:visible = 0.0;
	for (new p = 0; p < 3; p++)
	{
		light_clear(src, points[p], endpos);
		if (light_clear(endpos, eye, endpos))
			visible += SIDE_FRACTION;
	}
	return visible;
}

bool:csgo_humans()
{
	return g_pCsgoHumans && get_pcvar_num(g_pCsgoHumans) != 0;
}

// True if a flash at src can blind a human with these eyes (the rules that
// apply to humans: stock CZ, or csgo_flash with csgo_flash_humans 1).
bool:human_sees(const Float:src[3], const Float:eye[3], const Float:chest[3])
{
	new bool:csgo = csgo_humans();
	if (get_distance_f(src, eye) > (csgo ? CSGO_RANGE : STOCK_RANGE))
		return false;

	new Float:endpos[3];
	if (csgo)
		return csgo_visibility(src, eye) > 0.0;
	// Stock: one trace to a point between the chest and the eyes.
	return light_clear(src, eye, endpos) || light_clear(src, chest, endpos);
}

// True if no human in the list can see a flash at src. With ahead > 0, it
// also checks the point where each human will be after that time.
bool:hidden_from(const Float:src[3], const humans[], num, Float:ahead)
{
	for (new h = 0; h < num; h++)
	{
		new id = humans[h];
		new Float:eye[3], Float:ofs[3], Float:chest[3];
		eye_of(id, eye);
		pev(id, pev_view_ofs, ofs);
		for (new i = 0; i < 3; i++)
			chest[i] = eye[i] - ofs[i] * 0.5;

		if (human_sees(src, eye, chest))
			return false;
		if (ahead <= 0.0)
			continue;

		new Float:vel[3], Float:move[3], Float:dest[3], Float:endpos[3], Float:normal[3];
		pev(id, pev_velocity, vel);
		vel[2] = 0.0;
		for (new i = 0; i < 3; i++)
			move[i] = vel[i] * ahead;
		new Float:len = vector_length(move);
		if (len < 16.0)
			continue;
		if (len > MOVE_AHEAD)
			for (new i = 0; i < 3; i++)
				move[i] *= MOVE_AHEAD / len;
		for (new i = 0; i < 3; i++)
			dest[i] = eye[i] + move[i];
		move_trace(eye, dest, id, endpos, normal);
		for (new i = 0; i < 3; i++)
		{
			move[i] = endpos[i] - eye[i];
			chest[i] += move[i];
		}
		if (human_sees(src, endpos, chest))
			return false;
	}
	return true;
}

/* ---------- Players ---------- */

humans_of(team, humans[])
{
	new num = 0;
	for (new id = 1; id <= MaxClients; id++)
		if (is_user_alive(id) && !is_user_bot(id) && get_user_team(id) == team)
			humans[num++] = id;
	return num;
}

// The players of one side (enemies or teammate bots), nearest to a spot.
nearest_players(const Float:spot[3], team, bool:sameTeam, list[], exclude)
{
	new Float:dist[MAX_PLAYERS], num = 0;
	for (new id = 1; id <= MaxClients; id++)
	{
		if (id == exclude || !is_user_alive(id))
			continue;
		if ((get_user_team(id) == team) != sameTeam)
			continue;
		if (sameTeam && !is_user_bot(id))
			continue;
		new Float:origin[3];
		pev(id, pev_origin, origin);
		new Float:d = get_distance_f(origin, spot);
		if (d > NEAR_RADIUS)
			continue;

		// Insert in distance order, keep the nearest MAX_NEAR.
		new pos = num;
		while (pos > 0 && dist[pos - 1] > d)
		{
			if (pos < MAX_NEAR)
			{
				dist[pos] = dist[pos - 1];
				list[pos] = list[pos - 1];
			}
			pos--;
		}
		if (pos < MAX_NEAR)
		{
			dist[pos] = d;
			list[pos] = id;
			if (num < MAX_NEAR)
				num++;
		}
	}
	return num;
}

// The blind amount of a bot for a flash at src (csgo_flash rules), 0 - about 3.
Float:bot_flash_amount(id, const Float:src[3])
{
	new Float:eye[3];
	eye_of(id, eye);
	new Float:distance = get_distance_f(src, eye);
	if (distance > CSGO_RANGE)
		return 0.0;
	new Float:visible = csgo_visibility(src, eye);
	if (visible <= 0.0)
		return 0.0;

	new Float:angles[3], Float:fwd[3], Float:los[3];
	pev(id, pev_v_angle, angles);
	angle_vector(angles, ANGLEVECTOR_FORWARD, fwd);
	for (new i = 0; i < 3; i++)
		los[i] = src[i] - eye[i];
	normalize(los);
	new Float:dot = dot3(fwd, los);
	new Float:facing = dot >= 0.6 ? 1.0 : (dot >= 0.3 ? 0.7 : (dot >= -0.2 ? 0.4 : 0.2));
	return visible * (1.0 - distance / CSGO_RANGE) * facing;
}

// The value of a pop point for the enemies: the target spot of the bot
// (TARGET_RAISE above it) and the enemies near it see it.
Float:enemy_value(const Float:src[3], const Float:target[3], const enemies[], numEnemies)
{
	new Float:spot[3];
	spot = target;
	spot[2] += TARGET_RAISE;
	new Float:value = 0.0;
	new Float:distance = get_distance_f(src, spot);
	if (distance < CSGO_RANGE)
		value += TARGET_WEIGHT * csgo_visibility(src, spot) * (1.0 - distance / CSGO_RANGE);
	for (new i = 0; i < numEnemies; i++)
		value += bot_flash_amount(enemies[i], src);
	return value;
}

// The loss for the teammate bots that see the flash.
Float:team_loss(const Float:src[3], const mates[], numMates)
{
	new Float:loss = 0.0;
	for (new i = 0; i < numMates; i++)
		loss += TEAM_PENALTY * bot_flash_amount(mates[i], src);
	return loss;
}

/* ---------- Grenade flight ---------- */

Float:grenade_gravity(ent)
{
	new Float:factor;
	pev(ent, pev_gravity, factor);
	if (factor == 0.0)
		factor = 1.0;
	return factor * (g_pGravity ? get_pcvar_float(g_pGravity) : 800.0);
}

// The time from now to the pop: the first think at or after dmgtime arms
// the flash, the next think pops it.
Float:pop_delay(ent)
{
	new Float:now = get_gametime(), Float:think, Float:dmgtime;
	pev(ent, pev_nextthink, think);
	pev(ent, pev_dmgtime, dmgtime);
	if (think < now)
		think = now;
	while (think < dmgtime - 0.001)
		think += THINK_STEP;
	return think + THINK_STEP - now;
}

// The flight of the grenade for a time: gravity, bounces on walls and
// floors (GoldSrc bounce: backoff = 2 - friction; 0.8 friction on a floor).
simulate(ent, skip, const Float:start[3], const Float:velocity[3], Float:time, Float:out[3])
{
	new Float:g = grenade_gravity(ent);
	new Float:friction;
	pev(ent, pev_friction, friction);
	new Float:backoff = 2.0 - friction;

	new Float:pos[3], Float:vel[3], Float:dest[3], Float:endpos[3], Float:normal[3];
	pos = start;
	vel = velocity;
	for (new Float:t = 0.0; t < time; t += SIM_STEP)
	{
		vel[2] -= g * SIM_STEP;
		for (new i = 0; i < 3; i++)
			dest[i] = pos[i] + vel[i] * SIM_STEP;
		new Float:fraction = move_trace(pos, dest, skip, endpos, normal);
		pos = endpos;
		if (fraction >= 1.0)
			continue;

		new Float:into = dot3(vel, normal) * backoff;
		for (new i = 0; i < 3; i++)
			vel[i] -= normal[i] * into;
		if (normal[2] > 0.7)
		{
			for (new i = 0; i < 3; i++)
				vel[i] *= 0.8;
			if (vector_length(vel) < 20.0)
				break;
		}
		// Move off the surface a little, so the next trace does not start in it.
		for (new i = 0; i < 3; i++)
			pos[i] += normal[i];
	}
	out = pos;
}

// True if the arc from start with this velocity reaches its end with no hit.
bool:arc_clear(const Float:start[3], const Float:velocity[3], Float:g, Float:time, skip)
{
	new Float:prev[3], Float:next[3], Float:endpos[3], Float:normal[3];
	prev = start;
	for (new s = 1; s <= ARC_STEPS; s++)
	{
		new Float:t = time * float(s) / float(ARC_STEPS);
		for (new i = 0; i < 3; i++)
			next[i] = start[i] + velocity[i] * t;
		next[2] -= 0.5 * g * t * t;
		if (move_trace(prev, next, skip, endpos, normal) < 1.0)
			return false;
		prev = next;
	}
	return true;
}

Float:yaw_of(const Float:v[3])
{
	return floatatan2(v[1], v[0], degrees);
}

Float:angle_diff(Float:a, Float:b)
{
	new Float:d = a - b;
	while (d > 180.0)
		d -= 360.0;
	while (d < -180.0)
		d += 360.0;
	return floatabs(d);
}

/* ---------- Aim ---------- */

public fw_SetModel_Post(ent, const model[])
{
	if (!get_pcvar_num(g_pEnable) || !pev_valid(ent) || ent >= MAX_ENTS || !equal(model, FLASH_MODEL))
		return FMRES_IGNORED;

	new classname[10];
	pev(ent, pev_classname, classname, charsmax(classname));
	if (!equal(classname, "grenade"))
		return FMRES_IGNORED;

	g_tracked[ent] = g_armed[ent] = g_planned[ent] = false;
	g_delay[ent] = 0.0;

	new bot = pev(ent, pev_owner);
	if (!(1 <= bot <= MaxClients) || !is_user_alive(bot) || !is_user_bot(bot))
		return FMRES_IGNORED;

	new team = get_user_team(bot);
	new humans[MAX_PLAYERS];
	new num = humans_of(team, humans);
	if (!num)
		return FMRES_IGNORED;

	g_tracked[ent] = true;
	g_team[ent] = team;
	g_thrower[ent] = bot;

	if (get_pcvar_num(g_pAim))
		aim_flash(ent, bot, team, humans, num);
	return FMRES_IGNORED;
}

aim_flash(ent, bot, team, const humans[], num)
{
	g_budget = TRACE_BUDGET;

	new Float:start[3], Float:velocity[3];
	pev(ent, pev_origin, start);
	pev(ent, pev_velocity, velocity);
	new Float:g = grenade_gravity(ent);
	new Float:fuse = pop_delay(ent);

	new Float:pop[3];
	simulate(ent, bot, start, velocity, fuse, pop);

	// The target of the bot, if it still looks at it; else the pop point.
	new Float:target[3], Float:eye[3], Float:angles[3], Float:fwd[3], Float:dir[3];
	get_ent_data_vector(bot, "CCSBot", "m_lookAtSpot", target);
	eye_of(bot, eye);
	pev(bot, pev_v_angle, angles);
	angle_vector(angles, ANGLEVECTOR_FORWARD, fwd);
	for (new i = 0; i < 3; i++)
		dir[i] = target[i] - eye[i];
	if (vector_length(dir) < 64.0 || !normalize(dir) || dot3(dir, fwd) < TARGET_ANGLE)
		target = pop;

	new enemies[MAX_NEAR], mates[MAX_NEAR];
	new numEnemies = nearest_players(target, team, false, enemies, 0);
	new numMates = nearest_players(target, team, true, mates, bot);
	if (numMates < MAX_NEAR)
		mates[numMates++] = bot;

	new Float:value0 = enemy_value(pop, target, enemies, numEnemies) - team_loss(pop, mates, numMates);
	if (hidden_from(pop, humans, num, fuse))
	{
		if (get_pcvar_num(g_pLog))
			log_to_file(LOG_FILE, "%n: throw kept, pop hidden from humans (value %.2f, fuse %.1f s)", bot, value0, fuse);
		return;
	}

	// Anchor points: the target, past it, and short of it.
	new Float:ahead[3];
	for (new i = 0; i < 2; i++)
		ahead[i] = target[i] - start[i];
	ahead[2] = 0.0;
	if (!normalize(ahead))
	{
		ahead = fwd;
		ahead[2] = 0.0;
		normalize(ahead);
	}
	new Float:anchors[4][3];
	for (new i = 0; i < 3; i++)
	{
		anchors[0][i] = target[i];
		anchors[1][i] = target[i] + ahead[i] * 192.0;
		anchors[2][i] = target[i] + ahead[i] * 384.0;
		anchors[3][i] = start[i] + (target[i] - start[i]) * 0.7;
	}

	new Float:think;
	pev(ent, pev_nextthink, think);
	new Float:now = get_gametime();
	new Float:viewYaw = angles[1];

	new Float:best = EFF_MIN, Float:bestPoint[3], Float:bestVel[3], Float:bestFuse;
	new bool:found, tried;

	for (new a = 0; a < sizeof anchors && g_budget > 0; a++)
	for (new r = 0; r < sizeof g_rings && g_budget > 0; r++)
	for (new k = 0; k < (r ? 8 : 1) && g_budget > 0; k++)
	for (new h = 0; h < sizeof g_heights && g_budget > 0; h++)
	{
		new Float:point[3];
		point[0] = anchors[a][0] + g_rings[r] * floatcos(45.0 * k, degrees);
		point[1] = anchors[a][1] + g_rings[r] * floatsin(45.0 * k, degrees);
		point[2] = anchors[a][2] + g_heights[h];
		if (engfunc(EngFunc_PointContents, point) == CONTENTS_SOLID)
			continue;
		tried++;

		// A fuse with a natural throw: speed, side angle, pitch.
		new Float:vel[3], Float:t = 0.0;
		for (new f = 0; f < sizeof g_fuses; f++)
		{
			// Pop times are think times: next think + 0.1 * n.
			new steps = floatround((now + g_fuses[f] - think) / THINK_STEP);
			new Float:tf = think + THINK_STEP * float(steps) - now;
			for (new i = 0; i < 3; i++)
				vel[i] = (point[i] - start[i]) / tf;
			vel[2] += 0.5 * g * tf;
			new Float:speed = vector_length(vel);
			if (speed < MIN_SPEED || speed > MAX_SPEED || angle_diff(yaw_of(vel), viewYaw) > MAX_YAW)
				continue;
			if (floatatan(vel[2] / floatmax(floatsqroot(vel[0] * vel[0] + vel[1] * vel[1]), 1.0), degrees) > MAX_PITCH)
				continue;
			t = tf;
			break;
		}
		if (t == 0.0 || !hidden_from(point, humans, num, t))
			continue;

		// Cheap parts first: the enemy value can only go down.
		new Float:side = 1.0 - 0.25 * angle_diff(yaw_of(vel), viewYaw) / MAX_YAW;
		new Float:score = enemy_value(point, target, enemies, numEnemies) * side;
		if (score <= best)
			continue;
		score -= team_loss(point, mates, numMates) * side;
		if (score <= best || !arc_clear(start, vel, g, t, bot))
			continue;

		best = score;
		bestPoint = point;
		bestVel = vel;
		bestFuse = t;
		found = true;
	}

	if (!found)
	{
		if (get_pcvar_num(g_pLog))
			log_to_file(LOG_FILE, "%n: throw kept, no hidden pop point (%d points, %d traces, value %.2f)",
				bot, tried, TRACE_BUDGET - g_budget, value0);
		return;
	}

	// The pop think is the think after the arming think.
	set_pev(ent, pev_velocity, bestVel);
	set_pev(ent, pev_dmgtime, now + bestFuse - THINK_STEP - 0.05);
	g_planned[ent] = true;
	g_plan[ent] = bestPoint;

	if (get_pcvar_num(g_pLog))
		log_to_file(LOG_FILE, "%n: throw aimed, pop %.0f units from the old pop, %.0f above the target, fuse %.1f s, value %.2f (old %.2f), speed %.0f, %d points, %d traces",
			bot, get_distance_f(bestPoint, pop), bestPoint[2] - target[2], bestFuse, best, value0,
			vector_length(bestVel), tried, TRACE_BUDGET - g_budget);
}

/* ---------- Guard ---------- */

bool:is_live_flash(ent)
{
	new model[32];
	pev(ent, pev_model, model, charsmax(model));
	return equal(model, FLASH_MODEL) != 0;
}

public fw_Think(ent)
{
	g_popEnt = 0;
	if (ent >= MAX_ENTS || !g_tracked[ent] || !get_pcvar_num(g_pEnable) || !pev_valid(ent) || !is_live_flash(ent))
		return HAM_IGNORED;

	new Float:now = get_gametime(), Float:dmgtime;
	pev(ent, pev_dmgtime, dmgtime);
	if (dmgtime > now)
		return HAM_IGNORED;

	new humans[MAX_PLAYERS];
	new num = humans_of(g_team[ent], humans);

	if (!g_armed[ent])
	{
		// This think arms the flash; it pops at the next think.
		if (num && g_delay[ent] + 0.01 < get_pcvar_float(g_pDelay))
		{
			new Float:origin[3], Float:vel[3];
			pev(ent, pev_origin, origin);
			pev(ent, pev_velocity, vel);
			for (new i = 0; i < 3; i++)
				origin[i] += vel[i] * THINK_STEP;
			g_budget = TRACE_BUDGET;
			if (!hidden_from(origin, humans, num, 0.0))
			{
				set_pev(ent, pev_dmgtime, now + 0.05);
				g_delay[ent] += THINK_STEP;
				return HAM_IGNORED;
			}
		}
		g_armed[ent] = true;
		return HAM_IGNORED;
	}

	// This think pops the flash: keep the blind state of the humans.
	for (new id = 1; id <= MaxClients; id++)
	{
		g_snap[id] = false;
		if (!is_user_alive(id) || is_user_bot(id) || get_user_team(id) != g_team[ent])
			continue;
		g_snap[id] = true;
		g_preUntil[id] = get_ent_data_float(id, "CBasePlayer", "m_blindUntilTime");
		g_preStart[id] = get_ent_data_float(id, "CBasePlayer", "m_blindStartTime");
		g_preHold[id]  = get_ent_data_float(id, "CBasePlayer", "m_blindHoldTime");
		g_preFade[id]  = get_ent_data_float(id, "CBasePlayer", "m_blindFadeTime");
		g_preAlpha[id] = get_ent_data(id, "CBasePlayer", "m_blindAlpha");
	}
	g_popEnt = ent;
	return HAM_IGNORED;
}

// The stock flash sends the fade during the pop think: block it.
public msg_ScreenFade(msgId, dest, id)
{
	if (g_popEnt && (1 <= id <= MaxClients) && g_snap[id] && get_pcvar_num(g_pProtect))
		return PLUGIN_HANDLED;
	return PLUGIN_CONTINUE;
}

public fw_Think_Post(ent)
{
	if (!g_popEnt || g_popEnt != ent)
		return HAM_IGNORED;
	g_popEnt = 0;
	if (pev_valid(ent) && is_live_flash(ent))
		return HAM_IGNORED;   // it did not pop

	new Float:now = get_gametime();
	new Float:origin[3];
	pev(ent, pev_origin, origin);

	new protectedCount, seenCount;
	new bool:protect = get_pcvar_num(g_pProtect) != 0;
	for (new id = 1; id <= MaxClients; id++)
	{
		if (!g_snap[id])
			continue;
		g_snap[id] = false;
		if (!is_user_alive(id))
			continue;

		new Float:eye[3], Float:ofs[3], Float:chest[3];
		eye_of(id, eye);
		pev(id, pev_view_ofs, ofs);
		for (new i = 0; i < 3; i++)
			chest[i] = eye[i] - ofs[i] * 0.5;
		g_budget = TRACE_BUDGET;
		if (human_sees(origin, eye, chest))
			seenCount++;

		new bool:changed = get_ent_data_float(id, "CBasePlayer", "m_blindStartTime") != g_preStart[id]
			|| get_ent_data_float(id, "CBasePlayer", "m_blindUntilTime") != g_preUntil[id];
		if (!changed || !protect)
			continue;

		restore_blind(id);
		protectedCount++;
		// csgo_flash sends its own fade with message_begin, which a message
		// hook does not see: replace it with the state from before.
		if (csgo_humans())
			send_fade(id, floatmax(g_preUntil[id] - now, 0.0));
	}

	// The enemies and teammates that this flash blinded (csgo_flash ran before).
	new enemies, mates;
	for (new id = 1; id <= MaxClients; id++)
	{
		if (!is_user_alive(id) || get_ent_data_float(id, "CBasePlayer", "m_blindStartTime") != now)
			continue;
		if (get_ent_data_float(id, "CBasePlayer", "m_blindUntilTime") - now < 1.0)
			continue;
		if (get_user_team(id) == g_team[ent])
			mates++;
		else
			enemies++;
	}

	if (get_pcvar_num(g_pLog))
	{
		new thrower = g_thrower[ent];
		new name[32] = "?";
		if (is_user_connected(thrower))
			get_user_name(thrower, name, charsmax(name));
		log_to_file(LOG_FILE, "%s: pop%s, delay %.1f s, humans with sight %d, protected %d, enemies blinded %d, teammates blinded %d%s",
			name, g_planned[ent] ? " (aimed)" : "", g_delay[ent], seenCount, protectedCount, enemies, mates,
			g_planned[ent] ? fmt(", %.0f units from the plan", get_distance_f(origin, g_plan[ent])) : "");
	}
	g_tracked[ent] = false;
	return HAM_IGNORED;
}

restore_blind(id)
{
	set_ent_data_float(id, "CBasePlayer", "m_blindUntilTime", g_preUntil[id]);
	set_ent_data_float(id, "CBasePlayer", "m_blindStartTime", g_preStart[id]);
	set_ent_data_float(id, "CBasePlayer", "m_blindHoldTime", g_preHold[id]);
	set_ent_data_float(id, "CBasePlayer", "m_blindFadeTime", g_preFade[id]);
	set_ent_data(id, "CBasePlayer", "m_blindAlpha", g_preAlpha[id]);
}

// A white fade that ends after this time (0 = no fade).
send_fade(id, Float:time)
{
	message_begin(MSG_ONE, g_msgScreenFade, _, id);
	write_short(min(floatround(time * 4096.0), 0xFFFF));
	write_short(0);
	write_short(0);
	write_byte(255);
	write_byte(255);
	write_byte(255);
	write_byte(time > 0.0 ? 255 : 0);
	message_end();
}
