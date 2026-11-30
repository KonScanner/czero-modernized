/* Weapon Drop Bounce
 *
 * A gun that a player drops with the drop key bounces off walls and objects.
 * It stops at the first floor contact, so it does not slide.
 *
 * A gun from a dead player falls straight down from the position of the
 * player. It does not get the speed of the player, which the game gives it.
 * The game alone drops only the main gun, after the death animation. This
 * plugin drops the pistol and the main gun at the moment of death. The second
 * item lies next to the first item. Other items that the game drops later
 * (grenades) also fall straight down from the body.
 *
 * Each item that lands next to a wall moves away from the wall, so that the
 * player can see it and pick it up. An item that goes into solid or that
 * does not land goes back to the position of the player.
 *
 * Cvars:
 *   drop_bounce           1     0 = off
 *   drop_bounce_friction  0.55  0 = full bounce, 1 = almost no bounce
 *   drop_bounce_clear     24    distance from walls after landing, in units
 *   drop_bounce_both      1     0 = a dead player drops only the main gun
 */

#include <amxmodx>
#include <cstrike>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "Weapon Drop Bounce"
#define VERSION "1.2"
#define AUTHOR  "KonScanner"

#define SLOT_PRIMARY 1
#define SLOT_PISTOL  2

#define MAX_WATCH 64
#define MAX_DEATH_ITEMS 8
#define WATCH_TIME 6.0
#define DIRECTIONS 8
#define SIDE_DISTANCE 14.0
#define SIDE_ANGLE 60.0

enum _:Watch
{
	W_Ent,
	W_Floor,	// the item touched the floor and no longer bounces
	W_Cleared,	// the item has had its move away from walls
	Float:W_Until,
	Float:W_LastZ,	// vertical speed in the last frame
	Float:W_Safe[3]
};

new g_pEnable, g_pFriction, g_pClear, g_pBoth;
new g_watch[MAX_WATCH][Watch];
new g_watchCount;

new g_dying;
new g_deathItems[MAX_DEATH_ITEMS];
new g_deathCount;
new bool:g_botHams;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable   = register_cvar("drop_bounce", "1");
	g_pFriction = register_cvar("drop_bounce_friction", "0.55");
	g_pClear    = register_cvar("drop_bounce_clear", "24");
	g_pBoth     = register_cvar("drop_bounce_both", "1");

	register_forward(FM_SetModel, "fw_SetModel_Post", 1);
	register_forward(FM_StartFrame, "fw_StartFrame");
	RegisterHam(Ham_Killed, "player", "fw_Killed");
	RegisterHam(Ham_Killed, "player", "fw_Killed_Post", 1);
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

bool:is_drop(ent)
{
	new classname[16];
	pev(ent, pev_classname, classname, charsmax(classname));
	return equal(classname, "weaponbox") || equal(classname, "weapon_shield");
}

public fw_Killed(id)
{
	g_dying = id;
	g_deathCount = 0;
	if (get_pcvar_num(g_pBoth) && !cs_get_user_vip(id))
		drop_guns(id);
	return HAM_IGNORED;
}

// The items come out with the speed of the player, so the fix must be here
// and not one frame later.
public fw_Killed_Post(id)
{
	g_dying = 0;

	new Float:center[3], Float:yaw[3];
	pev(id, pev_origin, center);
	pev(id, pev_angles, yaw);

	// The last item is the main gun: it stays at the center.
	for (new i = g_deathCount - 1, n = 0; i >= 0; i--, n++)
		place_death_item(g_deathItems[i], center, yaw[1] + 90.0 + (n - 1) * SIDE_ANGLE, n > 0);

	g_deathCount = 0;
	return HAM_IGNORED;
}

drop_guns(id)
{
	new pistol = get_ent_data_entity(id, "CBasePlayer", "m_rgpPlayerItems", SLOT_PISTOL);
	new primary = get_ent_data_entity(id, "CBasePlayer", "m_rgpPlayerItems", SLOT_PRIMARY);
	new bool:shield = bool:cs_get_user_shield(id);
	if (pistol <= 0)
	{
		drop_main(id, primary, shield);
		return;
	}

	new classname[32];
	pev(pistol, pev_classname, classname, charsmax(classname));

	// With a shield the first drop command drops the shield, so the pistol
	// needs a second command.
	engclient_cmd(id, "drop", classname);
	if (shield)
		engclient_cmd(id, "drop", classname);

	drop_main(id, primary, false);
}

drop_main(id, primary, bool:shield)
{
	if (shield)
		engclient_cmd(id, "drop", "weapon_shield");
	else if (primary > 0)
	{
		new classname[32];
		pev(primary, pev_classname, classname, charsmax(classname));
		engclient_cmd(id, "drop", classname);
	}
}

place_death_item(ent, const Float:center[3], Float:angle, bool:side)
{
	if (!pev_valid(ent) || !is_drop(ent))
		return;

	new Float:pos[3];
	pos = center;
	if (side)
		find_side_spot(ent, center, angle, pos);

	engfunc(EngFunc_SetOrigin, ent, pos);
	set_pev(ent, pev_velocity, Float:{0.0, 0.0, 0.0});
	set_pev(ent, pev_movetype, MOVETYPE_TOSS);
	set_pev(ent, pev_flags, pev(ent, pev_flags) & ~FL_ONGROUND);

	// MOVETYPE_TOSS stops at the first floor contact.
	new i = find_watch(ent);
	if (i >= 0)
	{
		g_watch[i][W_Floor] = true;
		g_watch[i][W_Safe] = center;
	}
}

find_side_spot(ent, const Float:center[3], Float:angle, Float:pos[3])
{
	new Float:end[3], Float:fraction;
	for (new turn = 0; turn < 2; turn++, angle += 180.0)
	{
		end[0] = center[0] + SIDE_DISTANCE * floatcos(angle, degrees);
		end[1] = center[1] + SIDE_DISTANCE * floatsin(angle, degrees);
		end[2] = center[2];
		engfunc(EngFunc_TraceLine, center, end, IGNORE_MONSTERS, ent, 0);
		get_tr2(0, TR_flFraction, fraction);
		if (fraction >= 1.0)
		{
			pos = end;
			return;
		}
	}
}

public fw_SetModel_Post(ent, const model[])
{
	if (!pev_valid(ent) || !model[0] || !is_drop(ent))
		return FMRES_IGNORED;

	// The game sets a model two times for each box. Record the box one time.
	if (g_dying && pev(ent, pev_owner) == g_dying && g_deathCount < MAX_DEATH_ITEMS && !in_death_items(ent))
		g_deathItems[g_deathCount++] = ent;

	if (!get_pcvar_num(g_pEnable))
		return FMRES_IGNORED;

	new i = find_watch(ent);
	if (i < 0)
		i = add_watch(ent);
	if (i < 0)
		return FMRES_IGNORED;

	set_pev(ent, pev_movetype, MOVETYPE_BOUNCE);
	set_pev(ent, pev_friction, get_pcvar_float(g_pFriction));

	new Float:origin[3], owner = pev(ent, pev_owner);
	pev(ent, pev_origin, origin);
	g_watch[i][W_Safe] = origin;
	g_watch[i][W_Floor] = false;
	g_watch[i][W_Cleared] = false;
	g_watch[i][W_LastZ] = 0.0;
	g_watch[i][W_Until] = get_gametime() + WATCH_TIME;

	if (1 <= owner <= MaxClients && is_user_connected(owner))
	{
		// The game drops items from a dead player after the death animation.
		if (!g_dying && pev(owner, pev_deadflag) != DEAD_NO)
		{
			set_pev(ent, pev_velocity, Float:{0.0, 0.0, 0.0});
			set_pev(ent, pev_movetype, MOVETYPE_TOSS);
			g_watch[i][W_Floor] = true;
			return FMRES_IGNORED;
		}

		new Float:from[3];
		pev(owner, pev_origin, from);
		g_watch[i][W_Safe] = from;
		bring_to_side(ent, from, origin);
	}
	return FMRES_IGNORED;
}

bool:in_death_items(ent)
{
	for (new i = 0; i < g_deathCount; i++)
		if (g_deathItems[i] == ent)
			return true;
	return false;
}

// A drop point behind a wall: put the item on the side of the player.
bring_to_side(ent, const Float:from[3], const Float:origin[3])
{
	new Float:fraction;
	engfunc(EngFunc_TraceLine, from, origin, IGNORE_MONSTERS, ent, 0);
	get_tr2(0, TR_flFraction, fraction);
	if (fraction >= 1.0)
		return;

	new Float:end[3], Float:normal[3];
	get_tr2(0, TR_vecEndPos, end);
	get_tr2(0, TR_vecPlaneNormal, normal);
	for (new i = 0; i < 3; i++)
		end[i] += normal[i] * 4.0;
	engfunc(EngFunc_SetOrigin, ent, end);
}

find_watch(ent)
{
	for (new i = 0; i < g_watchCount; i++)
		if (g_watch[i][W_Ent] == ent)
			return i;
	return -1;
}

add_watch(ent)
{
	if (g_watchCount >= MAX_WATCH)
		return -1;
	g_watch[g_watchCount][W_Ent] = ent;
	return g_watchCount++;
}

public fw_StartFrame()
{
	for (new i = g_watchCount - 1; i >= 0; i--)
	{
		if (watch_item(i))
			continue;
		g_watchCount--;
		g_watch[i] = g_watch[g_watchCount];
	}
	return FMRES_IGNORED;
}

// Returns false when the item needs no more watch.
bool:watch_item(i)
{
	new ent = g_watch[i][W_Ent];
	if (!pev_valid(ent) || !is_drop(ent))
		return false;

	new bool:onGround = (pev(ent, pev_flags) & FL_ONGROUND) != 0;
	if (get_gametime() > g_watch[i][W_Until])
	{
		if (!onGround)
			return_to_safe(i);
		return false;
	}

	new Float:velocity[3];
	pev(ent, pev_velocity, velocity);

	// A floor reverses the falling speed. A wall does not change its sign.
	if (!g_watch[i][W_Floor] && (onGround || (g_watch[i][W_LastZ] < 0.0 && velocity[2] > 0.0)))
	{
		g_watch[i][W_Floor] = true;
		set_pev(ent, pev_movetype, MOVETYPE_TOSS);
		set_pev(ent, pev_velocity, Float:{0.0, 0.0, 0.0});
	}
	g_watch[i][W_LastZ] = velocity[2];

	if (!onGround)
		return true;

	new Float:origin[3];
	pev(ent, pev_origin, origin);
	new contents = engfunc(EngFunc_PointContents, origin);
	if (contents == CONTENTS_SOLID || contents == CONTENTS_SKY)
	{
		return_to_safe(i);
		return true;
	}

	// One move after landing. If the item moves, it falls and lands again.
	if (g_watch[i][W_Cleared])
		return false;
	g_watch[i][W_Cleared] = true;
	if (!move_from_walls(ent))
		return false;

	set_pev(ent, pev_flags, pev(ent, pev_flags) & ~FL_ONGROUND);
	set_pev(ent, pev_velocity, Float:{0.0, 0.0, -10.0});
	return true;
}

return_to_safe(i)
{
	new ent = g_watch[i][W_Ent], Float:safe[3];
	for (new k = 0; k < 3; k++)
		safe[k] = g_watch[i][W_Safe][k];
	engfunc(EngFunc_SetOrigin, ent, safe);
	set_pev(ent, pev_velocity, Float:{0.0, 0.0, 0.0});
	set_pev(ent, pev_movetype, MOVETYPE_TOSS);
	set_pev(ent, pev_flags, pev(ent, pev_flags) & ~FL_ONGROUND);
	g_watch[i][W_Cleared] = true;
}

bool:move_from_walls(ent)
{
	new Float:origin[3], Float:start[3], Float:end[3], Float:push[3];
	new Float:clear = get_pcvar_float(g_pClear), Float:fraction, Float:normal[3];
	pev(ent, pev_origin, origin);
	start = origin;
	start[2] += 4.0;

	for (new step = 0; step < DIRECTIONS; step++)
	{
		new Float:angle = step * 360.0 / DIRECTIONS;
		end[0] = start[0] + clear * floatcos(angle, degrees);
		end[1] = start[1] + clear * floatsin(angle, degrees);
		end[2] = start[2];
		engfunc(EngFunc_TraceLine, start, end, IGNORE_MONSTERS, ent, 0);
		get_tr2(0, TR_flFraction, fraction);
		if (fraction >= 1.0 || get_tr2(0, TR_StartSolid))
			continue;
		get_tr2(0, TR_vecPlaneNormal, normal);
		// Only walls, not slopes that the item can lie on.
		if (floatabs(normal[2]) > 0.5)
			continue;
		for (new k = 0; k < 2; k++)
		{
			new Float:need = normal[k] * clear * (1.0 - fraction);
			if (floatabs(need) > floatabs(push[k]))
				push[k] = need;
		}
	}

	if (push[0] == 0.0 && push[1] == 0.0)
		return false;

	end[0] = start[0] + push[0];
	end[1] = start[1] + push[1];
	end[2] = start[2];
	engfunc(EngFunc_TraceLine, start, end, IGNORE_MONSTERS, ent, 0);
	get_tr2(0, TR_flFraction, fraction);
	if (fraction < 1.0)
		return false;

	engfunc(EngFunc_SetOrigin, ent, end);
	return true;
}
