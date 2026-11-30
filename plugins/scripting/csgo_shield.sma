/* CS:GO Shield
 *
 * Makes the tactical shield closer to the CS:GO/CS2 shield.
 *
 * Legs:
 *   The stock shield hitbox covers the head and torso when the shield is
 *   raised, but not the legs. A shot from the front (inside
 *   csgo_shield_legs_angle of the view direction) that hits a leg of a
 *   player with a raised shield is stopped, with the stock sparks, metal
 *   sound and view punch. This applies to all players, bots included.
 *   Limit: the bullet itself goes on (FireBullets3 penetration), so a
 *   player behind the shield owner can still be hit.
 *
 * Explosions:
 *   HE grenade and C4 damage is multiplied by csgo_shield_blast (CS2
 *   sv_shield_explosive_damage_scale 0.5) for a player who holds a shield.
 *   A crouched player gets csgo_shield_blast_crouch (CS2
 *   sv_shield_explosive_damage_crouch_bonus 0.1) less again.
 *
 * Log:
 *   csgo_shield_log 1 writes each hit on a human player who has a shield to
 *   addons/amxmodx/logs/csgo_shield.log: attacker, weapon, body part,
 *   shield raised or down, shot direction and the result.
 *   The game stops a bullet on the shield hitbox before the damage code,
 *   so these lines come from the bullet trace ("stopped by shield").
 *
 * Cvars:
 *   csgo_shield              1     0 = off
 *   csgo_shield_legs         1     raised shield also covers the legs
 *   csgo_shield_legs_angle   60    half angle of the covered front (degrees)
 *   csgo_shield_blast        0.5   explosion damage scale with a shield
 *   csgo_shield_blast_crouch 0.1   extra protection when crouched
 *   csgo_shield_log          0     1 = log hits on human shield players
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "CS:GO Shield"
#define VERSION "1.1"
#define AUTHOR  "KonScanner"

#if !defined DMG_EXPLOSION
	#define DMG_EXPLOSION (1<<24)
#endif

#define LOG_FILE "csgo_shield.log"

new const g_partNames[][] = { "generic", "head", "chest", "stomach", "left arm", "right arm", "left leg", "right leg", "shield" };

new bool:g_botHams;
new g_lastTraceAttacker;
new Float:g_lastTraceTime;

new g_pEnable, g_pLegs, g_pLegsAngle, g_pBlast, g_pBlastCrouch, g_pLog;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable      = register_cvar("csgo_shield", "1");
	g_pLegs        = register_cvar("csgo_shield_legs", "1");
	g_pLegsAngle   = register_cvar("csgo_shield_legs_angle", "60");
	g_pBlast       = register_cvar("csgo_shield_blast", "0.5");
	g_pBlastCrouch = register_cvar("csgo_shield_blast_crouch", "0.1");
	g_pLog         = register_cvar("csgo_shield_log", "0");

	RegisterHam(Ham_TraceAttack, "player", "fw_TraceAttack");
	RegisterHam(Ham_TakeDamage, "player", "fw_TakeDamage");
	register_forward(FM_TraceLine, "fw_TraceLine_Post", 1);
	register_logevent("ev_RoundStart", 2, "1=Round_Start");
}

public client_putinserver(id)
{
	// CZ bots use their own entity class, so the "player" hooks do not reach them.
	if (is_user_bot(id) && !g_botHams)
		set_task(0.1, "task_bot_hams", id);
}

public task_bot_hams(id)
{
	// The slot can belong to a human if the bot left within 0.1 s.
	if (g_botHams || !is_user_connected(id) || !is_user_bot(id))
		return;

	g_botHams = true;
	RegisterHamFromEntity(Ham_TraceAttack, id, "fw_TraceAttack");
	RegisterHamFromEntity(Ham_TakeDamage, id, "fw_TakeDamage");
}

public ev_RoundStart()
{
	if (get_pcvar_num(g_pLog))
		log_to_file(LOG_FILE, "---- round start ----");
}

// The stock rule (CBasePlayer::IsHittingShield): no shield with the C4 in hand.
bool:holds_shield(id)
{
	if (!get_ent_data(id, "CBasePlayer", "m_bOwnsShield"))
		return false;
	return get_user_weapon(id) != CSW_C4;
}

bool:shield_raised(id)
{
	return holds_shield(id) && get_ent_data(id, "CBasePlayer", "m_bShieldDrawn") != 0;
}

// Angle between the view direction of the victim and the direction that the
// shot comes from: 0 = from the front, 180 = from behind.
Float:shot_angle(victim, const Float:shotDir[3])
{
	new Float:angles[3], Float:facing[3];
	pev(victim, pev_v_angle, angles);
	angles[0] = 0.0;
	angles[2] = 0.0;
	angle_vector(angles, ANGLEVECTOR_FORWARD, facing);

	new Float:from[3];
	from[0] = -shotDir[0];
	from[1] = -shotDir[1];
	from[2] = 0.0;
	new Float:len = vector_length(from);
	if (len < 0.001)
		return 0.0;

	new Float:dot = (from[0] * facing[0] + from[1] * facing[1]) / len;
	dot = floatclamp(dot, -1.0, 1.0);
	return floatacos(dot, degrees);
}

dir_name(Float:angle, out[], len)
{
	if (angle <= 60.0)
		copy(out, len, "front");
	else if (angle >= 120.0)
		copy(out, len, "back");
	else
		copy(out, len, "side");
}

attacker_desc(attacker, out[], len)
{
	if (attacker < 1 || attacker > MaxClients || !is_user_connected(attacker))
	{
		copy(out, len, "world");
		return;
	}

	new name[32], weapon[32];
	get_user_name(attacker, name, charsmax(name));
	get_weaponname(get_user_weapon(attacker), weapon, charsmax(weapon));
	formatex(out, len, "%s (%s)", name, weapon[7]);
}

log_hit(victim, attacker, hitgroup, Float:damage, const Float:shotDir[3], const result[])
{
	if (!get_pcvar_num(g_pLog) || is_user_bot(victim) || !holds_shield(victim))
		return;

	new who[64], dir[8];
	attacker_desc(attacker, who, charsmax(who));
	new Float:angle = shot_angle(victim, shotDir);
	dir_name(angle, dir, charsmax(dir));
	log_to_file(LOG_FILE, "HIT  %s | part %s | dmg %.0f | shield %s%s | from %s %.0f deg | %s",
		who, (0 <= hitgroup < sizeof g_partNames) ? g_partNames[hitgroup] : "?", damage,
		shield_raised(victim) ? "raised" : "down",
		(pev(victim, pev_flags) & FL_DUCKING) ? " crouched" : "",
		dir, angle, result);
}

block_hit(victim, Float:damage, tr)
{
	new Float:end[3];
	get_tr2(tr, TR_vecEndPos, end);

	emit_sound(victim, CHAN_VOICE, random_num(0, 1) ? "weapons/ric_metal-1.wav" : "weapons/ric_metal-2.wav",
		VOL_NORM, ATTN_NORM, 0, PITCH_NORM);

	message_begin_f(MSG_PVS, SVC_TEMPENTITY, end);
	write_byte(TE_SPARKS);
	engfunc(EngFunc_WriteCoord, end[0]);
	engfunc(EngFunc_WriteCoord, end[1]);
	engfunc(EngFunc_WriteCoord, end[2]);
	message_end();

	// Same view punch as CBaseEntity::HitShield, limited to 4 degrees.
	new Float:punch[3];
	pev(victim, pev_punchangle, punch);
	if (floatabs(punch[0]) < 4.0)
	{
		punch[0] = floatclamp(damage * random_float(-0.15, 0.15), -4.0, 4.0);
		set_pev(victim, pev_punchangle, punch);
	}
}

public fw_TraceAttack(victim, attacker, Float:damage, Float:direction[3], tr, damagebits)
{
	if (!get_pcvar_num(g_pEnable) || !is_user_alive(victim) || !holds_shield(victim))
		return HAM_IGNORED;

	new hitgroup = get_tr2(tr, TR_iHitgroup);

	// Shotgun pellets reach TraceAttack also on the shield hitbox; the game stops them.
	if (hitgroup == HIT_SHIELD)
	{
		log_hit(victim, attacker, hitgroup, damage, direction, "stopped by shield");
		return HAM_IGNORED;
	}

	if (get_pcvar_num(g_pLegs) && (hitgroup == HIT_LEFTLEG || hitgroup == HIT_RIGHTLEG)
		&& shield_raised(victim) && shot_angle(victim, direction) <= get_pcvar_float(g_pLegsAngle))
	{
		block_hit(victim, damage, tr);
		log_hit(victim, attacker, hitgroup, damage, direction, "BLOCKED (legs behind raised shield)");
		return HAM_SUPERCEDE;
	}

	log_hit(victim, attacker, hitgroup, damage, direction, "damage");
	return HAM_IGNORED;
}

public fw_TakeDamage(victim, inflictor, attacker, Float:damage, damagebits)
{
	if (!get_pcvar_num(g_pEnable) || !(damagebits & (DMG_BLAST | DMG_EXPLOSION)) || !holds_shield(victim))
		return HAM_IGNORED;

	new Float:scale = get_pcvar_float(g_pBlast);
	new bool:crouched = (pev(victim, pev_flags) & FL_DUCKING) != 0;
	if (crouched)
		scale *= 1.0 - get_pcvar_float(g_pBlastCrouch);

	SetHamParamFloat(4, damage * scale);

	if (get_pcvar_num(g_pLog) && !is_user_bot(victim))
	{
		new who[64];
		attacker_desc(attacker, who, charsmax(who));
		log_to_file(LOG_FILE, "BLAST %s | dmg %.0f -> %.0f%s", who, damage, damage * scale, crouched ? " (crouched)" : "");
	}
	return HAM_HANDLED;
}

// FireBullets3 stops a bullet on the shield hitbox before TraceAttack, so the
// log finds these hits on the bullet trace. One line per attacker and frame.
public fw_TraceLine_Post(const Float:start[3], const Float:end[3], noMonsters, skip, tr)
{
	if (noMonsters != DONT_IGNORE_MONSTERS || !get_pcvar_num(g_pLog) || get_tr2(tr, TR_iHitgroup) != HIT_SHIELD)
		return FMRES_IGNORED;

	new victim = get_tr2(tr, TR_pHit);
	if (victim < 1 || victim > MaxClients || victim == skip || !is_user_alive(victim) || is_user_bot(victim))
		return FMRES_IGNORED;
	if (skip < 1 || skip > MaxClients || !is_user_alive(skip))
		return FMRES_IGNORED;

	new Float:now = get_gametime();
	if (skip == g_lastTraceAttacker && now == g_lastTraceTime)
		return FMRES_IGNORED;
	g_lastTraceAttacker = skip;
	g_lastTraceTime = now;

	new Float:dir[3];
	for (new i = 0; i < 3; i++)
		dir[i] = end[i] - start[i];
	log_hit(victim, skip, HIT_SHIELD, 0.0, dir, "stopped by shield");
	return FMRES_IGNORED;
}
