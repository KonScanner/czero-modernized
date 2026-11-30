/* Spawn Guard
 *
 * Stops the round start deaths ("telefrags").
 *
 * CBasePlayer::Spawn picks a team spawn point with no player within 64
 * units. When no point is free, the game takes the first point and does
 * 200 damage to every player within 64 units of it. The check also
 * counts dead players (bodies and spectators) and players that the round
 * restart has not moved yet, so a full team can run out of points on a
 * map with enough of them.
 *
 * While a player spawns, the plugin:
 *   - skips dead players in the 64 unit search, and, in the round restart
 *     frame, the players that have not spawned again yet;
 *   - blocks the 200 point spawn damage;
 *   - moves the new player to a free spot if it is inside another player.
 *
 * Missed spawns: sometimes a team player is dead at round start with no
 * death this round (the bot did not spawn). The plugin checks 0.25 and 1 s
 * after the round restart, and 0.5, 5 and 15 s after the freeze time. It logs
 * the player state and revives each team player that is dead and did not
 * die this round. A player that dies in the round (also a bot that a human
 * takes over) is not revived.
 *
 * Cvars:
 *   spawn_guard        1   0 = off, 1 = on
 *   spawn_guard_revive 1   1 = revive players that missed the round spawn
 *   spawn_guard_log    1   1 = write spawn_guard.log (blocked kills, moves,
 *                          deaths less than 3 s after spawn, missed spawns)
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "Spawn Guard"
#define VERSION "1.2"
#define AUTHOR  "KonScanner"

#define LOG_FILE "spawn_guard.log"
#define SPAWN_RADIUS 64.0
#define SPAWN_KILL_DAMAGE 200.0
#define EARLY_DEATH 3.0
#define REVIVE_TASK 7300

new g_pEnable, g_pLog, g_pRevive;
new bool:g_botHams;
new bool:g_inFind;
new g_spawning;
new Float:g_restartTime = -1.0;
new Float:g_spawnTime[MAX_PLAYERS + 1];
new Float:g_deathTime[MAX_PLAYERS + 1];
new Float:g_connectTime[MAX_PLAYERS + 1];
new g_lastDamageBits[MAX_PLAYERS + 1];
new Float:g_lastDamage[MAX_PLAYERS + 1];
new g_lastInflictor[MAX_PLAYERS + 1][32];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("spawn_guard", "1");
	g_pLog    = register_cvar("spawn_guard_log", "1");
	g_pRevive = register_cvar("spawn_guard_revive", "1");

	RegisterHam(Ham_Spawn, "player", "fw_Spawn");
	RegisterHam(Ham_Spawn, "player", "fw_Spawn_Post", 1);
	RegisterHam(Ham_TakeDamage, "player", "fw_TakeDamage");
	RegisterHam(Ham_Killed, "player", "fw_Killed_Post", 1);
	register_forward(FM_FindEntityInSphere, "fw_FindEntityInSphere");

	// RestartRound sends this before it spawns the players again.
	register_event("HLTV", "event_new_round", "a", "1=0", "2=0");
	register_logevent("event_freeze_end", 2, "1=Round_Start");
}

public client_putinserver(id)
{
	g_spawnTime[id] = 0.0;
	g_deathTime[id] = 0.0;
	g_connectTime[id] = get_gametime();

	// CZ bots use their own class, so RegisterHam(..., "player") does not
	// reach them. Register the player hooks from the first bot too.
	if (is_user_bot(id) && !g_botHams)
		set_task(0.1, "task_bot_hams", id);
}

public task_bot_hams(id)
{
	// The slot can belong to a human if the bot left within 0.1 s.
	if (g_botHams || !is_user_connected(id) || !is_user_bot(id))
		return;

	g_botHams = true;
	RegisterHamFromEntity(Ham_Spawn, id, "fw_Spawn");
	RegisterHamFromEntity(Ham_Spawn, id, "fw_Spawn_Post", 1);
	RegisterHamFromEntity(Ham_TakeDamage, id, "fw_TakeDamage");
	RegisterHamFromEntity(Ham_Killed, id, "fw_Killed_Post", 1);
}

public event_new_round()
{
	g_restartTime = get_gametime();
	remove_task(REVIVE_TASK);
	set_task(0.25, "task_check_spawns", REVIVE_TASK);
	set_task(1.0, "task_check_spawns", REVIVE_TASK);
}

public event_freeze_end()
{
	remove_task(REVIVE_TASK);
	set_task(0.5, "task_check_spawns", REVIVE_TASK);
	set_task(5.0, "task_check_spawns", REVIVE_TASK);
	set_task(15.0, "task_check_spawns", REVIVE_TASK);
}

// Revive team players that are dead but did not die this round.
public task_check_spawns()
{
	if (!get_pcvar_num(g_pEnable) || g_restartTime < 0.0)
		return;

	new Float:now = get_gametime();
	for (new id = 1; id <= MaxClients; id++)
	{
		if (!is_user_connected(id) || is_user_alive(id) || g_deathTime[id] >= g_restartTime)
			continue;
		new team = get_ent_data(id, "CBasePlayer", "m_iTeam");
		if (team != 1 && team != 2)
			continue;

		write_log("missed spawn: %n%s team %d, %.1f s after restart, connected %.1f s ago, last spawn %.1f s ago, spawns %d, menu %d, joining %d, just connected %d, deadflag %d, health %.0f, deaths %d",
			id, is_user_bot(id) ? " (bot)" : "", team, now - g_restartTime, now - g_connectTime[id],
			g_spawnTime[id] > 0.0 ? now - g_spawnTime[id] : -1.0,
			get_ent_data(id, "CBasePlayer", "m_iNumSpawns"), get_ent_data(id, "CBasePlayer", "m_iMenu"),
			get_ent_data(id, "CBasePlayer", "m_iJoiningState"), get_ent_data(id, "CBasePlayer", "m_bJustConnected"),
			pev(id, pev_deadflag), entity_health(id), get_ent_data(id, "CBasePlayer", "m_iDeaths"));

		// Not in the class menu: the game would not spawn the player either.
		if (!get_pcvar_num(g_pRevive) || get_ent_data(id, "CBasePlayer", "m_iMenu") == 3)
			continue;

		ExecuteHamB(Ham_CS_RoundRespawn, id);
		write_log("revived %n: alive %d", id, is_user_alive(id));
	}
}

Float:entity_health(id)
{
	new Float:health;
	pev(id, pev_health, health);
	return health;
}

public fw_Spawn(id)
{
	g_spawnTime[id] = get_gametime();
	g_spawning = get_pcvar_num(g_pEnable) ? id : 0;
	return HAM_IGNORED;
}

public fw_Spawn_Post(id)
{
	new spawned = g_spawning;
	g_spawning = 0;

	// A player with no team spawns as a spectator at the first point.
	new team = get_ent_data(id, "CBasePlayer", "m_iTeam");
	if (spawned != id || !is_user_alive(id) || (team != 1 && team != 2) || pev(id, pev_iuser1))
		return HAM_IGNORED;

	// In the round restart frame, players that spawn later in the frame
	// still stand at their old positions. Check after they moved.
	if (g_restartTime == get_gametime())
		set_task(0.1, "task_unstick", id);
	else if (!hull_free(id))
		move_to_free_spot(id);
	return HAM_IGNORED;
}

public task_unstick(id)
{
	if (is_user_alive(id) && !hull_free(id))
		move_to_free_spot(id);
}

// Does this player count as a blocker for the spawn point search?
bool:is_blocker(ent)
{
	if (!is_user_alive(ent))
		return false;

	// In the round restart frame, a player that has not spawned yet will
	// move to its own spawn point in the same frame.
	new Float:now = get_gametime();
	if (g_restartTime == now && g_spawnTime[ent] != now)
		return false;
	return true;
}

public fw_FindEntityInSphere(start, const Float:origin[3], Float:radius)
{
	if (!g_spawning || g_inFind || radius != SPAWN_RADIUS)
		return FMRES_IGNORED;

	g_inFind = true;
	new ent = start;
	while ((ent = engfunc(EngFunc_FindEntityInSphere, ent, origin, radius)) > 0)
	{
		if (ent > MaxClients || ent == g_spawning || is_blocker(ent))
			break;
	}
	g_inFind = false;

	forward_return(FMV_CELL, max(ent, 0));
	return FMRES_SUPERCEDE;
}

public fw_TakeDamage(victim, inflictor, attacker, Float:damage, damagebits)
{
	g_lastDamage[victim] = damage;
	g_lastDamageBits[victim] = damagebits;
	if (inflictor > 0)
		pev(inflictor, pev_classname, g_lastInflictor[victim], charsmax(g_lastInflictor[]));
	else
		copy(g_lastInflictor[victim], charsmax(g_lastInflictor[]), "world");

	// The spawn kill: world inflictor and attacker, 200 generic damage,
	// while another player spawns.
	if (!g_spawning || victim == g_spawning || inflictor != 0 || attacker != 0
		|| damagebits != DMG_GENERIC || damage != SPAWN_KILL_DAMAGE)
		return HAM_IGNORED;

	write_log("blocked spawn kill: %n (spawning %n)", victim, g_spawning);
	return HAM_SUPERCEDE;
}

public fw_Killed_Post(victim, attacker)
{
	g_deathTime[victim] = get_gametime();
	new Float:alive = get_gametime() - g_spawnTime[victim];
	if (g_spawnTime[victim] <= 0.0 || alive > EARLY_DEATH)
		return HAM_IGNORED;

	new who[64];
	if (1 <= attacker <= MaxClients && is_user_connected(attacker))
		formatex(who, charsmax(who), "%n", attacker);
	else if (attacker > 0)
		pev(attacker, pev_classname, who, charsmax(who));
	else
		copy(who, charsmax(who), "world");

	write_log("early death: %n %.2f s after spawn, attacker %s, inflictor %s, damage %.0f, bits %d",
		victim, alive, who, g_lastInflictor[victim], g_lastDamage[victim], g_lastDamageBits[victim]);
	return HAM_IGNORED;
}

bool:hull_free_at(id, const Float:pos[3])
{
	new hull = (pev(id, pev_flags) & FL_DUCKING) ? HULL_HEAD : HULL_HUMAN;
	engfunc(EngFunc_TraceHull, pos, pos, DONT_IGNORE_MONSTERS, hull, id, 0);
	return !get_tr2(0, TR_StartSolid) && !get_tr2(0, TR_AllSolid) && get_tr2(0, TR_InOpen);
}

bool:hull_free(id)
{
	new Float:pos[3];
	pev(id, pev_origin, pos);
	return hull_free_at(id, pos);
}

// A free spot must have floor less than 64 units below it.
bool:has_floor(id, const Float:pos[3])
{
	new Float:end[3];
	end[0] = pos[0];
	end[1] = pos[1];
	end[2] = pos[2] - 64.0;
	engfunc(EngFunc_TraceLine, pos, end, IGNORE_MONSTERS, id, 0);
	new Float:fraction;
	get_tr2(0, TR_flFraction, fraction);
	return fraction < 1.0;
}

move_to_free_spot(id)
{
	new Float:from[3], Float:pos[3];
	pev(id, pev_origin, from);

	// First choice: a free spawn point of the team.
	new spotClass[32] = "info_player_deathmatch";
	if (get_ent_data(id, "CBasePlayer", "m_iTeam") == 2)
		spotClass = "info_player_start";
	new ent = -1;
	while ((ent = engfunc(EngFunc_FindEntityByString, ent, "classname", spotClass)) > 0)
	{
		pev(ent, pev_origin, pos);
		pos[2] += 1.0;
		if (hull_free_at(id, pos))
		{
			place(id, from, pos);
			return;
		}
	}

	// Then a ring search around the point.
	for (new Float:radius = 40.0; radius <= 280.0; radius += 40.0)
	{
		for (new step = 0; step < 12; step++)
		{
			new Float:angle = step * 30.0;
			pos[0] = from[0] + radius * floatcos(angle, degrees);
			pos[1] = from[1] + radius * floatsin(angle, degrees);
			pos[2] = from[2];
			if (hull_free_at(id, pos) && has_floor(id, pos) && visible_from(id, from, pos))
			{
				place(id, from, pos);
				return;
			}
		}
	}

	write_log("no free spot for %n at %.0f %.0f %.0f", id, from[0], from[1], from[2]);
}

// The new spot must not be on the other side of a wall.
bool:visible_from(id, const Float:from[3], const Float:pos[3])
{
	engfunc(EngFunc_TraceLine, from, pos, IGNORE_MONSTERS, id, 0);
	new Float:fraction;
	get_tr2(0, TR_flFraction, fraction);
	return fraction >= 1.0;
}

place(id, const Float:from[3], const Float:pos[3])
{
	engfunc(EngFunc_SetOrigin, id, pos);
	write_log("moved %n out of a player: %.0f %.0f %.0f -> %.0f %.0f %.0f",
		id, from[0], from[1], from[2], pos[0], pos[1], pos[2]);
}

write_log(const fmt[], any:...)
{
	if (!get_pcvar_num(g_pLog))
		return;

	new text[192], map[32];
	vformat(text, charsmax(text), fmt, 2);
	get_mapname(map, charsmax(map));
	log_to_file(LOG_FILE, "[%s] %s", map, text);
}
