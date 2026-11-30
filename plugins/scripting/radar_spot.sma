/* Radar Spot
 *
 * CS2 radar spotting. When a living player of a team can see an enemy, that
 * enemy shows on the radar of all human players of the team.
 *
 * The stock radar shows team mates only. Each 0.2 s, this plugin sends the
 * stock Radar message (player index and position) for each spotted enemy to
 * the human players of the other team. The client wrapper
 * (czero_addon/cl_dlls/client.so) then draws that enemy as a red dot while
 * these messages come in. Without the wrapper, the messages do nothing.
 *
 * Spotted: a living enemy is in the view cone of the spotter, and a line from
 * the eyes of the spotter reaches the head or the body of the enemy. Walls
 * stop the line. Glass and other players do not. Smoke stops the line, as
 * in CS2: the line must not pass near the centre of an active smoke cloud.
 *
 * Cvars:
 *   radar_spot      1    0 = off
 *   radar_spot_fov  110  width of the view cone, in degrees
 */

#include <amxmodx>
#include <fakemeta>
#include <xs>

#define PLUGIN  "Radar Spot"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define TASK_SPOT      7300
#define SPOT_INTERVAL  0.2
#define SMOKE_RADIUS   92.0   // the bots use 115 for the full cloud; the edge stays see-through
#define MAX_SMOKES     16
#define TEAM_T         1
#define TEAM_CT        2

new g_pEnable, g_pFov;
new g_msgRadar;
new g_smokeCount;
new Float:g_smoke[MAX_SMOKES][3];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("radar_spot", "1");
	g_pFov = register_cvar("radar_spot_fov", "110");
	g_msgRadar = get_user_msgid("Radar");

	set_task(SPOT_INTERVAL, "task_spot", TASK_SPOT, _, _, "b");
}

public task_spot()
{
	if (!g_msgRadar || !get_pcvar_num(g_pEnable))
		return;

	new alive[MAX_PLAYERS], aliveCount;
	get_players(alive, aliveCount, "a");
	if (aliveCount < 2)
		return;

	new humans[MAX_PLAYERS], humanCount;
	get_players(humans, humanCount, "ch");
	if (!humanCount)
		return;

	find_smokes();
	new Float:cosHalf = floatcos(get_pcvar_float(g_pFov) / 2.0, degrees);

	for (new i = 0; i < aliveCount; i++)
	{
		new enemy = alive[i];
		new enemyTeam = get_user_team(enemy);
		if (enemyTeam != TEAM_T && enemyTeam != TEAM_CT)
			continue;
		new spotTeam = enemyTeam == TEAM_T ? TEAM_CT : TEAM_T;

		new bool:spotted = false;
		for (new j = 0; j < aliveCount && !spotted; j++)
		{
			if (get_user_team(alive[j]) == spotTeam && can_see(alive[j], enemy, cosHalf))
				spotted = true;
		}
		if (!spotted)
			continue;

		new Float:origin[3];
		pev(enemy, pev_origin, origin);
		for (new h = 0; h < humanCount; h++)
		{
			if (get_user_team(humans[h]) == spotTeam)
				send_radar(humans[h], enemy, origin);
		}
	}
}

send_radar(receiver, enemy, const Float:origin[3])
{
	message_begin(MSG_ONE_UNRELIABLE, g_msgRadar, _, receiver);
	write_byte(enemy);
	write_coord_f(origin[0]);
	write_coord_f(origin[1]);
	write_coord_f(origin[2]);
	message_end();
}

bool:can_see(spotter, enemy, Float:cosHalf)
{
	new Float:eye[3], Float:offset[3], Float:angles[3], Float:aim[3];
	pev(spotter, pev_origin, eye);
	pev(spotter, pev_view_ofs, offset);
	xs_vec_add(eye, offset, eye);
	pev(spotter, pev_v_angle, angles);
	angle_vector(angles, ANGLEVECTOR_FORWARD, aim);

	new Float:body[3], Float:points[2][3];
	pev(enemy, pev_origin, body);
	pev(enemy, pev_view_ofs, offset);
	xs_vec_copy(body, points[0]);
	xs_vec_add(body, offset, points[1]);

	for (new p = 0; p < 2; p++)
	{
		new Float:dir[3];
		xs_vec_sub(points[p], eye, dir);
		new Float:length = xs_vec_len(dir);
		if (length < 1.0)
			return true;
		xs_vec_div_scalar(dir, length, dir);
		if (xs_vec_dot(dir, aim) < cosHalf)
			continue;

		engfunc(EngFunc_TraceLine, eye, points[p], IGNORE_MONSTERS | IGNORE_GLASS, spotter, 0);
		new Float:fraction;
		get_tr2(0, TR_flFraction, fraction);
		if (fraction >= 1.0 && !smoke_blocks(eye, points[p]))
			return true;
	}
	return false;
}

// Active smoke clouds: a smoke grenade that popped. The game removes the
// grenade when its smoke ends.
find_smokes()
{
	g_smokeCount = 0;
	new ent = -1;
	new model[32];
	while ((ent = engfunc(EngFunc_FindEntityByString, ent, "classname", "grenade")) > 0)
	{
		if (g_smokeCount >= MAX_SMOKES)
			break;
		pev(ent, pev_model, model, charsmax(model));
		if (!equal(model, "models/w_smokegrenade.mdl"))
			continue;
		if (!get_ent_data(ent, "CGrenade", "m_bDetonated"))
			continue;
		pev(ent, pev_origin, g_smoke[g_smokeCount]);
		g_smokeCount++;
	}
}

// True if the line from start to end passes near the centre of a smoke cloud.
bool:smoke_blocks(const Float:start[3], const Float:end[3])
{
	if (!g_smokeCount)
		return false;

	new Float:line[3];
	xs_vec_sub(end, start, line);
	new Float:lengthSq = xs_vec_dot(line, line);

	for (new s = 0; s < g_smokeCount; s++)
	{
		new Float:toCentre[3];
		xs_vec_sub(g_smoke[s], start, toCentre);
		new Float:t = lengthSq > 0.0 ? xs_vec_dot(toCentre, line) / lengthSq : 0.0;
		t = floatclamp(t, 0.0, 1.0);

		new Float:closest[3];
		xs_vec_mul_scalar(line, t, closest);
		xs_vec_add(start, closest, closest);
		if (get_distance_f(closest, g_smoke[s]) < SMOKE_RADIUS)
			return true;
	}
	return false;
}
