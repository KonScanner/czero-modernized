/* Hostage Assist
 *
 * Keeps following hostages with their leader in Condition Zero.
 *
 * CZ hostages walk along the bot navigation mesh. They can get stuck on
 * geometry, other hostages or doors, and they stop following when the
 * leader is more than 1000 units away (HostageFollowState::OnUpdate).
 *
 * Hostages do not collide with other hostages or with players, so they do
 * not block each other in doors and corridors. They still collide with the
 * world and touch the rescue zone. While a player moves, solid hostages are
 * not solid for that player; this starts after the game handles "use" in
 * PreThink, so traces for "use" and bullets still hit hostages.
 *
 * This plugin tracks the leader of each hostage through the "use" event.
 * When a following hostage does not move for a time while its leader is
 * away, or when it falls too far behind, the plugin moves it to a free
 * spot near the leader. The spot must be reachable in a straight line
 * from the leader, so a hostage never goes through a wall.
 *
 * Client command:
 *   hostage_unstuck          move the nearest hostage that follows you (or
 *                            else the nearest hostage) to a free spot near
 *                            you at once. The hostage keeps its follow state.
 *
 * Cvars:
 *   hostage_assist           1     0 = off, 1 = on
 *   hostage_assist_noclip    1     1 = no collisions with hostages and players
 *   hostage_assist_stucktime 2.0   seconds without movement = stuck
 *   hostage_assist_minrange  250   no stuck check when the leader is nearer
 *   hostage_assist_catchup   700   always catch up beyond this range
 *   hostage_assist_debug     0     1 = log every move to the AMXX log
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "Hostage Assist"
#define VERSION "1.3"
#define AUTHOR  "KonScanner"

#define MAX_HOSTAGES  16
#define TASK_CHECK    5150
#define CHECK_PERIOD  0.5
#define MOVED_EPSILON 16.0
#define GIVEUP_RANGE  1000.0
#define TEAM_CT       2

new g_hostage[MAX_HOSTAGES];
new g_leader[MAX_HOSTAGES];
new Float:g_lastPos[MAX_HOSTAGES][3];
new Float:g_lastMove[MAX_HOSTAGES];
new bool:g_madeNonSolid[MAX_HOSTAGES];
new Float:g_nextUnstuck[MAX_PLAYERS + 1];
new g_count;
new Float:g_nextChangePre;

new g_pEnable, g_pNoclip, g_pStuckTime, g_pMinRange, g_pCatchup, g_pDebug;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable    = register_cvar("hostage_assist", "1");
	g_pNoclip    = register_cvar("hostage_assist_noclip", "1");
	g_pStuckTime = register_cvar("hostage_assist_stucktime", "2.0");
	g_pMinRange  = register_cvar("hostage_assist_minrange", "250");
	g_pCatchup   = register_cvar("hostage_assist_catchup", "700");
	g_pDebug     = register_cvar("hostage_assist_debug", "0");

	RegisterHam(Ham_Use, "hostage_entity", "fw_HostageUse_Pre");
	RegisterHam(Ham_Use, "hostage_entity", "fw_HostageUse_Post", 1);
	RegisterHam(Ham_Killed, "player", "fw_PlayerKilled_Post", 1);
	register_event("HLTV", "event_new_round", "a", "1=0", "2=0");

	register_forward(FM_ShouldCollide, "fw_ShouldCollide");
	register_forward(FM_PlayerPreThink, "fw_PlayerPreThink_Post", 1);
	register_forward(FM_PlayerPostThink, "fw_PlayerPostThink");

	register_clcmd("hostage_unstuck", "cmd_unstuck");

	set_task(CHECK_PERIOD, "task_check", TASK_CHECK, _, _, "b");
}

bool:noclip_on()
{
	return get_pcvar_num(g_pEnable) && get_pcvar_num(g_pNoclip);
}

// The engine asks this for every entity that a moving entity can touch.
// "other" is the entity that moves (the trace's pass entity).
public fw_ShouldCollide(touched, other)
{
	if (!noclip_on() || find_slot(other) == -1)
		return FMRES_IGNORED;

	if (find_slot(touched) != -1 || (1 <= touched <= MaxClients))
	{
		forward_return(FMV_CELL, 0);
		return FMRES_SUPERCEDE;
	}

	return FMRES_IGNORED;
}

// After PreThink (which handles "use"), make solid hostages non-solid for
// the movement of this player. PostThink restores them.
public fw_PlayerPreThink_Post(id)
{
	if (!noclip_on() || !is_user_alive(id))
		return FMRES_IGNORED;

	for (new i = 0; i < g_count; i++)
	{
		new ent = g_hostage[i];
		if (pev_valid(ent) && pev(ent, pev_solid) == SOLID_SLIDEBOX)
		{
			set_pev(ent, pev_solid, SOLID_NOT);
			g_madeNonSolid[i] = true;
		}
	}
	return FMRES_IGNORED;
}

public fw_PlayerPostThink(id)
{
	restore_solid();
	return FMRES_IGNORED;
}

restore_solid()
{
	for (new i = 0; i < g_count; i++)
	{
		if (!g_madeNonSolid[i])
			continue;

		g_madeNonSolid[i] = false;
		if (pev_valid(g_hostage[i]))
			set_pev(g_hostage[i], pev_solid, SOLID_SLIDEBOX);
	}
}

public plugin_cfg()
{
	collect_hostages();
}

public event_new_round()
{
	collect_hostages();
}

collect_hostages()
{
	restore_solid();
	g_count = 0;

	new ent = -1;
	while ((ent = engfunc(EngFunc_FindEntityByString, ent, "classname", "hostage_entity")) > 0)
	{
		if (g_count >= MAX_HOSTAGES)
			break;

		g_hostage[g_count] = ent;
		g_leader[g_count] = 0;
		g_madeNonSolid[g_count] = false;
		pev(ent, pev_origin, g_lastPos[g_count]);
		g_lastMove[g_count] = get_gametime();
		g_count++;
	}
}

find_slot(ent)
{
	for (new i = 0; i < g_count; i++)
	{
		if (g_hostage[i] == ent)
			return i;
	}
	return -1;
}

public fw_HostageUse_Pre(hostage)
{
	g_nextChangePre = get_ent_data_float(hostage, "CHostage", "m_flNextChange");
	return HAM_IGNORED;
}

public fw_HostageUse_Post(hostage, caller, activator, useType, Float:value)
{
	if (activator < 1 || activator > MaxClients || !is_user_alive(activator))
		return HAM_IGNORED;

	// "use" repeats on each frame while E is held, but the game acts only
	// once per second (m_flNextChange). Toggle only when the game acted.
	if (get_ent_data_float(hostage, "CHostage", "m_flNextChange") == g_nextChangePre)
		return HAM_IGNORED;

	if (get_user_team(activator) != TEAM_CT)
		return HAM_IGNORED;

	new slot = find_slot(hostage);
	if (slot == -1)
		return HAM_IGNORED;

	// Same toggle as CHostage::HostageUse: use again to stop following.
	g_leader[slot] = (g_leader[slot] == activator) ? 0 : activator;

	pev(hostage, pev_origin, g_lastPos[slot]);
	g_lastMove[slot] = get_gametime();

	return HAM_IGNORED;
}

public fw_PlayerKilled_Post(victim, attacker, shouldgib)
{
	for (new i = 0; i < g_count; i++)
	{
		if (g_leader[i] == victim)
			g_leader[i] = 0;
	}
}

public cmd_unstuck(id)
{
	if (!get_pcvar_num(g_pEnable) || !is_user_alive(id))
		return PLUGIN_HANDLED;

	new Float:now = get_gametime();
	if (g_nextUnstuck[id] > now)
		return PLUGIN_HANDLED;
	g_nextUnstuck[id] = now + 1.0;

	if (pev(id, pev_movetype) == MOVETYPE_FLY || !(pev(id, pev_flags) & FL_ONGROUND))
	{
		client_print(id, print_center, "Stand on the ground to call a hostage");
		return PLUGIN_HANDLED;
	}
	if (pev(id, pev_flags) & FL_DUCKING)
	{
		client_print(id, print_center, "Stand up to call a hostage");
		return PLUGIN_HANDLED;
	}

	// Prefer a hostage that follows this player, then any hostage.
	new Float:pos[3], Float:hPos[3], Float:dist;
	pev(id, pev_origin, pos);

	new best = -1, bool:bestFollows = false, Float:bestDist = 999999.0;
	for (new i = 0; i < g_count; i++)
	{
		new ent = g_hostage[i];
		if (!hostage_active(ent))
			continue;

		pev(ent, pev_origin, hPos);
		dist = get_distance_f(pos, hPos);
		new bool:follows = (g_leader[i] == id);

		if ((follows && !bestFollows) || (follows == bestFollows && dist < bestDist))
		{
			best = i;
			bestFollows = follows;
			bestDist = dist;
		}
	}

	if (best == -1)
	{
		client_print(id, print_center, "No hostage to call");
		return PLUGIN_HANDLED;
	}

	if (!move_near_leader(g_hostage[best], id))
	{
		client_print(id, print_center, "No free space here - move to a more open area");
		return PLUGIN_HANDLED;
	}

	pev(g_hostage[best], pev_origin, g_lastPos[best]);
	g_lastMove[best] = now;

	if (get_pcvar_num(g_pDebug))
		log_amx("unstuck: moved hostage %d to player %d (range %.0f, follows %d)", g_hostage[best], id, bestDist, bestFollows);

	client_print(id, print_center, bestFollows ? "Hostage moved to you" : "Hostage moved to you - press E on him to lead him");
	return PLUGIN_HANDLED;
}

bool:hostage_active(ent)
{
	if (!pev_valid(ent))
		return false;

	if (pev(ent, pev_deadflag) != DEAD_NO)
		return false;

	// A rescued hostage is hidden and not solid.
	if (pev(ent, pev_solid) == SOLID_NOT || (pev(ent, pev_effects) & EF_NODRAW))
		return false;

	return true;
}

public task_check()
{
	if (!get_pcvar_num(g_pEnable))
		return;

	new Float:now = get_gametime();
	new Float:stuckTime = get_pcvar_float(g_pStuckTime);
	new Float:minRange = get_pcvar_float(g_pMinRange);
	new Float:catchup = get_pcvar_float(g_pCatchup);

	new Float:hPos[3], Float:lPos[3];

	for (new i = 0; i < g_count; i++)
	{
		new leader = g_leader[i];
		if (!leader)
			continue;

		new ent = g_hostage[i];
		if (!hostage_active(ent) || !is_user_alive(leader))
		{
			g_leader[i] = 0;
			continue;
		}

		pev(ent, pev_origin, hPos);
		pev(leader, pev_origin, lPos);

		if (get_distance_f(hPos, g_lastPos[i]) > MOVED_EPSILON)
		{
			g_lastPos[i] = hPos;
			g_lastMove[i] = now;
		}

		new Float:range = get_distance_f(hPos, lPos);
		new bool:stuck = (range > minRange && now - g_lastMove[i] > stuckTime);

		if (range <= catchup && !stuck)
			continue;

		if (move_near_leader(ent, leader))
		{
			if (get_pcvar_num(g_pDebug))
				log_amx("moved hostage %d to leader %d (range %.0f, %s)", ent, leader, range, stuck ? "stuck" : "catch-up");

			pev(ent, pev_origin, g_lastPos[i]);
			g_lastMove[i] = now;
		}
		else if (range > GIVEUP_RANGE)
		{
			// The game stops the follow at this range.
			g_leader[i] = 0;
		}
	}
}

bool:move_near_leader(ent, leader)
{
	// No good spot when the leader is on a ladder or in the air.
	if (pev(leader, pev_movetype) == MOVETYPE_FLY || !(pev(leader, pev_flags) & FL_ONGROUND))
		return false;

	// A ducking leader can be in a vent that a hostage cannot enter.
	if (pev(leader, pev_flags) & FL_DUCKING)
		return false;

	new Float:lPos[3], Float:angles[3], Float:fwd[3], Float:right[3];
	pev(leader, pev_origin, lPos);
	pev(leader, pev_v_angle, angles);
	angles[0] = 0.0;
	angle_vector(angles, ANGLEVECTOR_FORWARD, fwd);
	angle_vector(angles, ANGLEVECTOR_RIGHT, right);

	// Prefer spots behind the leader, then to the sides, then in front.
	static const Float:offsets[][2] =
	{
		{-80.0, 0.0}, {-64.0, -48.0}, {-64.0, 48.0}, {0.0, -72.0},
		{0.0, 72.0}, {-120.0, 0.0}, {48.0, -64.0}, {48.0, 64.0}
	};

	new tr = create_tr2();
	new Float:cand[3], Float:end[3], Float:fraction;
	new bool:found = false;

	for (new i = 0; i < sizeof offsets && !found; i++)
	{
		for (new a = 0; a < 3; a++)
			cand[a] = lPos[a] + fwd[a] * offsets[i][0] + right[a] * offsets[i][1];

		// Straight hull path from the leader: no walls in between.
		engfunc(EngFunc_TraceHull, lPos, cand, IGNORE_MONSTERS, HULL_HUMAN, leader, tr);
		get_tr2(tr, TR_flFraction, fraction);
		if (fraction < 1.0 || get_tr2(tr, TR_StartSolid) || get_tr2(tr, TR_AllSolid))
			continue;

		// Find the floor below the spot.
		end = cand;
		end[2] -= 128.0;
		engfunc(EngFunc_TraceHull, cand, end, IGNORE_MONSTERS, HULL_HUMAN, leader, tr);
		get_tr2(tr, TR_flFraction, fraction);
		if (fraction >= 1.0)
			continue;
		get_tr2(tr, TR_vecEndPos, end);

		// The spot must be free of players and other hostages too.
		engfunc(EngFunc_TraceHull, end, end, DONT_IGNORE_MONSTERS, HULL_HUMAN, ent, tr);
		if (get_tr2(tr, TR_StartSolid) || get_tr2(tr, TR_AllSolid))
			continue;

		found = true;
	}

	free_tr2(tr);

	if (!found)
		return false;

	// The player hull origin is 36 units above the feet. The hostage
	// origin is at its feet (hull mins z = 0).
	end[2] -= 36.0;
	engfunc(EngFunc_SetOrigin, ent, end);
	set_pev(ent, pev_velocity, Float:{0.0, 0.0, 0.0});

	new Float:face[3];
	face[0] = lPos[0] - end[0];
	face[1] = lPos[1] - end[1];
	face[2] = 0.0;
	vector_to_angle(face, angles);
	angles[0] = 0.0;
	set_pev(ent, pev_angles, angles);

	return true;
}
