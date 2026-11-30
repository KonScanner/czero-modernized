/* Silent Reload
 *
 * CS2 silent reload (Rush Hour update, September 2026): hold the reload key
 * and the reload is slower and makes no sound. Tap the key for a normal
 * reload. If you release the key during a silent reload, the rest of the
 * reload is normal: normal speed, and the enemies hear it.
 *
 *   - A reload becomes silent when the reload key is still held
 *     HOLD_TIME (0.2 s) after the reload starts.
 *   - A silent reload runs at SILENT_SPEED (0.5) of the normal speed: the
 *     plugin moves the reload timers (m_flNextAttack, m_flTimeWeaponIdle).
 *   - The client wrapper (czero_addon/cl_dlls/client.so) gets the message
 *     SilentRld: it plays your gun animation at the same speed and mutes
 *     its reload sounds.
 *   - Bots: the cvar silent_reload_players holds the players in a silent
 *     reload (bit mask). bot_ear holds the reload noise of a human player
 *     until the key is released, and drops it if the reload ends silently.
 *
 * Magazine reloads only. Shotguns (M3, XM1014) load shell by shell and
 * stay as they are. The game needs cl_lw 0, as for the CS2 recoil.
 *
 * Cvars:
 *   silent_reload          1  0 = off
 *   silent_reload_players  0  set by the plugin; read by bot_ear
 */

#include <amxmodx>
#include <fakemeta>

#define PLUGIN  "Silent Reload"
#define VERSION "1.3"
#define AUTHOR  "KonScanner"

#define HOLD_TIME     0.2
#define SILENT_SPEED  0.5

enum
{
	STATE_NONE,
	STATE_DECIDE,   // the reload started, the key is still down
	STATE_SILENT,
	STATE_NORMAL
};

new g_pEnable, g_pPlayers;
new g_msgSilent;
new g_state[MAX_PLAYERS + 1];
new Float:g_start[MAX_PLAYERS + 1];
new g_mask;

public plugin_precache()
{
	// A user message must exist before the clients connect.
	g_msgSilent = engfunc(EngFunc_RegUserMsg, "SilentRld", 1);
}

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	g_pEnable = register_cvar("silent_reload", "1");
	g_pPlayers = register_cvar("silent_reload_players", "0");
	set_pcvar_string(g_pPlayers, "0");
	register_forward(FM_PlayerPostThink, "fw_PostThink", 1);
}

public fw_PostThink(id)
{
	if (is_user_bot(id))
		return FMRES_IGNORED;

	new weapon = get_ent_data_entity(id, "CBasePlayer", "m_pActiveItem");
	new bool:inReload = is_user_alive(id) && weapon > 0 && pev_valid(weapon)
		&& get_ent_data(weapon, "CBasePlayerWeapon", "m_fInReload");
	if (!inReload || !get_pcvar_num(g_pEnable))
	{
		if (g_state[id] != STATE_NONE)
			end_reload(id);
		return FMRES_IGNORED;
	}

	new Float:now = get_gametime();
	new bool:held = (pev(id, pev_button) & IN_RELOAD) != 0;
	if (g_state[id] == STATE_NONE)
	{
		g_state[id] = STATE_DECIDE;
		g_start[id] = now;
	}

	switch (g_state[id])
	{
		case STATE_DECIDE:
		{
			if (!held)
				g_state[id] = STATE_NORMAL;
			else if (now - g_start[id] >= HOLD_TIME)
			{
				g_state[id] = STATE_SILENT;
				set_silent(id, true);
			}
		}
		case STATE_SILENT:
		{
			if (!held)
			{
				g_state[id] = STATE_NORMAL;
				set_silent(id, false);
			}
			else
				slow_down(id, weapon);
		}
	}
	return FMRES_IGNORED;
}

// At the end of CBasePlayer::PostThink (before this hook), the game counts the
// reload timers down by gpGlobals->frametime: the time of this player command.
// Give back a part of that same value, so the timers run at SILENT_SPEED.
// (The change of get_gametime() is not the same value: the engine sets the
// player time again for each packet.)
slow_down(id, weapon)
{
	// A float global comes back in the second argument, not as the return value.
	new Float:frametime;
	global_get(glb_frametime, frametime);
	new Float:extra = frametime * (1.0 - SILENT_SPEED);
	set_ent_data_float(id, "CBaseMonster", "m_flNextAttack",
		get_ent_data_float(id, "CBaseMonster", "m_flNextAttack") + extra);
	set_ent_data_float(weapon, "CBasePlayerWeapon", "m_flTimeWeaponIdle",
		get_ent_data_float(weapon, "CBasePlayerWeapon", "m_flTimeWeaponIdle") + extra);
}

end_reload(id)
{
	if (g_state[id] == STATE_SILENT)
		set_silent(id, false);
	g_state[id] = STATE_NONE;
}

set_silent(id, bool:on)
{
	if (on)
		g_mask |= 1 << (id - 1);
	else
		g_mask &= ~(1 << (id - 1));
	new text[16];
	num_to_str(g_mask, text, charsmax(text));
	set_pcvar_string(g_pPlayers, text);

	if (g_msgSilent && is_user_connected(id))
	{
		// Not message_begin: it accepts only the messages in the Metamod list,
		// and engfunc(EngFunc_RegUserMsg) does not add to that list.
		engfunc(EngFunc_MessageBegin, MSG_ONE, g_msgSilent, Float:{0.0, 0.0, 0.0}, id);
		write_byte(on ? 1 : 0);   // write_byte and message_end do not check the id
		message_end();
	}
}

public client_disconnected(id)
{
	if (g_state[id] == STATE_SILENT)
	{
		g_mask &= ~(1 << (id - 1));
		new text[16];
		num_to_str(g_mask, text, charsmax(text));
		set_pcvar_string(g_pPlayers, text);
	}
	g_state[id] = STATE_NONE;
}
