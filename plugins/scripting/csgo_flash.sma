/* CS:GO Flash
 *
 * CS:GO flashbang rules for the CZ bots, and a visible pop.
 * Values come from the CS:GO source (flashbang_projectile.cpp RadiusFlash,
 * PercentageOfFlashForPlayer; CCSPlayer::Blind).
 *
 * The plugin runs right after the stock flash: the grenade Think in which
 * CGrenade::Explode clears the grenade model. The stock code has then
 * already blinded the players; the plugin replaces that result for bots.
 *
 * CS:GO formula:
 *   Range 3000. Strength 3 (sv_flashbang_strength 3.55 read as an integer):
 *   amount = 3 - distance * 3 / 3000.
 *   Looking at the flash (dot >= 0.6): fade 2.5x, hold 1.25x the amount;
 *   dot >= 0.3: 1.75x / 0.8x; dot >= -0.2: 1.0x / 0.5x; away: 0.5x / 0.25x.
 *   Visibility: 1.0 with a clear line to the eyes, else 0.167 for each of
 *   3 points next to the flash (up, up-right, up-left) with a clear path.
 *   Players and glass do not block the flash.
 *
 * Bots: blind until now + hold + half the fade (CS:GO), or longer if a
 * flash before this one lasts longer. A bot that the CS:GO formula does not
 * flash gets its state from before this flash back. While blind, a CZ bot
 * does not see, moves away and fires blindly (stock bot code).
 *
 * Humans: the stock CZ screen effect stays unless csgo_flash_humans is 1;
 * then the plugin sends the CS:GO fade in place of the stock one.
 *
 * Pop: a short bright white light and a flare sprite at the detonation.
 *
 * Cvars:
 *   csgo_flash          1   0 = off
 *   csgo_flash_bots     1   CS:GO blind rules for bots
 *   csgo_flash_humans   0   1 = CS:GO screen effect for human players too
 *   csgo_flash_pop      1   light burst and flare at the detonation
 *   csgo_flash_debug    0   1 = log each flashed player to the AMXX log
 */

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "CS:GO Flash"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define FLASH_RADIUS     3000.0
#define FLASH_STRENGTH   3.0
#define FLASH_FRACTION   0.167
#define SIDE_OFFSET      75.0
#define FLASH_MODEL      "models/w_flashbang.mdl"
#define FLARE_SPRITE     "sprites/flare1.spr"
#define FADE_UNIT        4096.0	// ScreenFade times are seconds * (1 << 12)
#define FFADE_IN         0x0000

new bool:g_inFlash;
new Float:g_preUntil[MAX_PLAYERS + 1], Float:g_preStart[MAX_PLAYERS + 1];
new Float:g_preHold[MAX_PLAYERS + 1], Float:g_preFade[MAX_PLAYERS + 1];
new g_preAlpha[MAX_PLAYERS + 1];
new g_flareSprite, g_msgScreenFade;

new g_pEnable, g_pBots, g_pHumans, g_pPop, g_pDebug;

public plugin_precache()
{
	g_flareSprite = precache_model(FLARE_SPRITE);
}

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("csgo_flash", "1");
	g_pBots   = register_cvar("csgo_flash_bots", "1");
	g_pHumans = register_cvar("csgo_flash_humans", "0");
	g_pPop    = register_cvar("csgo_flash_pop", "1");
	g_pDebug  = register_cvar("csgo_flash_debug", "0");

	RegisterHam(Ham_Think, "grenade", "fw_GrenadeThink");
	RegisterHam(Ham_Think, "grenade", "fw_GrenadeThink_Post", 1);

	g_msgScreenFade = get_user_msgid("ScreenFade");
	register_message(g_msgScreenFade, "msg_ScreenFade");
}

bool:is_live_flashbang(ent)
{
	if (!pev_valid(ent))
		return false;

	new model[32];
	pev(ent, pev_model, model, charsmax(model));
	return equal(model, FLASH_MODEL) != 0;
}

// Before the Think that can detonate: keep each player's blind state.
public fw_GrenadeThink(ent)
{
	g_inFlash = false;
	if (!get_pcvar_num(g_pEnable) || !is_live_flashbang(ent))
		return HAM_IGNORED;

	new Float:dmgtime;
	pev(ent, pev_dmgtime, dmgtime);
	if (dmgtime > get_gametime())
		return HAM_IGNORED;

	for (new id = 1; id <= MaxClients; id++)
	{
		if (!is_user_alive(id))
			continue;
		g_preUntil[id] = get_ent_data_float(id, "CBasePlayer", "m_blindUntilTime");
		g_preStart[id] = get_ent_data_float(id, "CBasePlayer", "m_blindStartTime");
		g_preHold[id]  = get_ent_data_float(id, "CBasePlayer", "m_blindHoldTime");
		g_preFade[id]  = get_ent_data_float(id, "CBasePlayer", "m_blindFadeTime");
		g_preAlpha[id] = get_ent_data(id, "CBasePlayer", "m_blindAlpha");
	}
	g_inFlash = true;
	return HAM_IGNORED;
}

// CGrenade::Explode clears the model: the flash popped in this Think.
public fw_GrenadeThink_Post(ent)
{
	if (!g_inFlash)
		return HAM_IGNORED;
	g_inFlash = false;

	if (!pev_valid(ent) || is_live_flashbang(ent))
		return HAM_IGNORED;

	new Float:src[3];
	pev(ent, pev_origin, src);
	src[2] += 1.0;

	if (get_pcvar_num(g_pPop))
		pop_effect(src);

	for (new id = 1; id <= MaxClients; id++)
	{
		if (!is_user_alive(id))
			continue;

		new bool:bot = is_user_bot(id) != 0;
		if (bot ? !get_pcvar_num(g_pBots) : !get_pcvar_num(g_pHumans))
			continue;

		new Float:fade, Float:hold;
		if (!csgo_flash_amount(id, src, fade, hold))
		{
			restore_blind(id);
			continue;
		}
		apply_blind(id, fade, hold, bot);
	}
	return HAM_IGNORED;
}

// The stock fade for humans is replaced only with csgo_flash_humans 1.
public msg_ScreenFade(msgId, dest, id)
{
	if (g_inFlash && get_pcvar_num(g_pHumans) && (1 <= id <= MaxClients) && !is_user_bot(id))
		return PLUGIN_HANDLED;
	return PLUGIN_CONTINUE;
}

bool:line_clear(const Float:from[3], const Float:to[3], Float:endpos[3])
{
	new tr = create_tr2();
	engfunc(EngFunc_TraceLine, from, to, IGNORE_MONSTERS | IGNORE_GLASS, 0, tr);
	new Float:fraction;
	get_tr2(tr, TR_flFraction, fraction);
	get_tr2(tr, TR_vecEndPos, endpos);
	free_tr2(tr);
	return fraction >= 1.0;
}

// PercentageOfFlashForPlayer: 1.0 for a clear line, else 0.167 for each
// point next to the flash that has a clear path to the eyes.
Float:flash_visibility(const Float:src[3], const Float:eye[3])
{
	new Float:endpos[3];
	if (line_clear(src, eye, endpos))
		return 1.0;

	// Right and up vectors of the line from the flash to the eyes.
	new Float:dir[3], Float:right[3], Float:up[3];
	for (new i = 0; i < 3; i++)
		dir[i] = eye[i] - src[i];
	normalize_vec(dir);
	right[0] = dir[1];
	right[1] = -dir[0];
	right[2] = 0.0;
	if (!normalize_vec(right))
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
		line_clear(src, points[p], endpos);
		if (line_clear(endpos, eye, endpos))
			visible += FLASH_FRACTION;
	}
	return visible;
}

bool:normalize_vec(Float:v[3])
{
	new Float:len = vector_length(v);
	if (len < 0.0001)
		return false;
	for (new i = 0; i < 3; i++)
		v[i] /= len;
	return true;
}

// CS:GO RadiusFlash for one player. Returns false if not flashed.
bool:csgo_flash_amount(id, const Float:src[3], &Float:fade, &Float:hold)
{
	new Float:eye[3], Float:ofs[3];
	pev(id, pev_origin, eye);
	pev(id, pev_view_ofs, ofs);
	for (new i = 0; i < 3; i++)
		eye[i] += ofs[i];

	new Float:distance = get_distance_f(src, eye);
	if (distance > FLASH_RADIUS)
		return false;

	new Float:visible = flash_visibility(src, eye);
	new Float:amount = FLASH_STRENGTH - distance * FLASH_STRENGTH / FLASH_RADIUS;
	if (visible <= 0.0 || amount <= 0.0)
		return false;

	new Float:angles[3], Float:fwd[3], Float:los[3];
	pev(id, pev_v_angle, angles);
	angle_vector(angles, ANGLEVECTOR_FORWARD, fwd);
	for (new i = 0; i < 3; i++)
		los[i] = src[i] - eye[i];
	normalize_vec(los);
	new Float:dot = fwd[0] * los[0] + fwd[1] * los[1] + fwd[2] * los[2];

	if (dot >= 0.6)
	{
		fade = amount * 2.5;
		hold = amount * 1.25;
	}
	else if (dot >= 0.3)
	{
		fade = amount * 1.75;
		hold = amount * 0.8;
	}
	else if (dot >= -0.2)
	{
		fade = amount * 1.0;
		hold = amount * 0.5;
	}
	else
	{
		fade = amount * 0.5;
		hold = amount * 0.25;
	}

	fade *= visible;
	hold *= visible;

	if (get_pcvar_num(g_pDebug))
		log_amx("flash %n: distance %.0f visible %.2f dot %.2f -> hold %.2f fade %.2f blind %.2f s",
			id, distance, visible, dot, hold, fade, hold + 0.5 * fade);
	return true;
}

// CCSPlayer::Blind: blind until now + hold + half the fade, or longer.
apply_blind(id, Float:fade, Float:hold, bool:bot)
{
	new Float:now = get_gametime();
	new Float:until = floatmax(g_preUntil[id], now + hold + 0.5 * fade);

	set_ent_data_float(id, "CBasePlayer", "m_blindUntilTime", until);
	set_ent_data_float(id, "CBasePlayer", "m_blindStartTime", now);
	set_ent_data_float(id, "CBasePlayer", "m_blindHoldTime", hold);
	set_ent_data_float(id, "CBasePlayer", "m_blindFadeTime", fade);
	set_ent_data(id, "CBasePlayer", "m_blindAlpha", 255);

	if (!bot)
	{
		message_begin(MSG_ONE, g_msgScreenFade, _, id);
		write_short(min(floatround(fade * FADE_UNIT), 0xFFFF));
		write_short(min(floatround(hold * FADE_UNIT), 0xFFFF));
		write_short(FFADE_IN);
		write_byte(255);
		write_byte(255);
		write_byte(255);
		write_byte(255);
		message_end();
	}
}

// Undo the stock flash for a player that the CS:GO formula does not flash.
restore_blind(id)
{
	set_ent_data_float(id, "CBasePlayer", "m_blindUntilTime", g_preUntil[id]);
	set_ent_data_float(id, "CBasePlayer", "m_blindStartTime", g_preStart[id]);
	set_ent_data_float(id, "CBasePlayer", "m_blindHoldTime", g_preHold[id]);
	set_ent_data_float(id, "CBasePlayer", "m_blindFadeTime", g_preFade[id]);
	set_ent_data(id, "CBasePlayer", "m_blindAlpha", g_preAlpha[id]);
}

pop_effect(const Float:origin[3])
{
	message_begin_f(MSG_PVS, SVC_TEMPENTITY, origin);
	write_byte(TE_DLIGHT);
	engfunc(EngFunc_WriteCoord, origin[0]);
	engfunc(EngFunc_WriteCoord, origin[1]);
	engfunc(EngFunc_WriteCoord, origin[2]);
	write_byte(60);		// radius (x10 units)
	write_byte(255);
	write_byte(255);
	write_byte(255);
	write_byte(3);		// life (x0.1 s)
	write_byte(200);	// decay (x10 units per s)
	message_end();

	message_begin_f(MSG_PVS, SVC_TEMPENTITY, origin);
	write_byte(TE_GLOWSPRITE);
	engfunc(EngFunc_WriteCoord, origin[0]);
	engfunc(EngFunc_WriteCoord, origin[1]);
	engfunc(EngFunc_WriteCoord, origin[2]);
	write_short(g_flareSprite);
	write_byte(3);		// life (x0.1 s)
	write_byte(20);		// scale (x0.1)
	write_byte(255);	// brightness
	message_end();
}
