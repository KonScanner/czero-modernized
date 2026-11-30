/* C4 Beep
 *
 * The stock bomb beeps at the same rate (one beep each 1.4 s) from the plant
 * to the explosion. Only the beep sound changes, one time each quarter of the
 * timer. Thus the beep does not tell how much time is left.
 *
 * This plugin uses the CS:GO and CS2 rule: the time between two beeps is
 *   max(0.1 + 0.9 * time_left / timer_length, 0.15)
 * The beep starts at 1 s apart and becomes faster until it is 0.15 s at the end.
 *
 * The stock code still selects the beep sound and its range. This plugin
 * blocks the stock beeps and plays the selected sound at the new rate. It
 * stops when the stock beeps stop (the bomb is defused or explodes).
 *
 * Cvars:
 *   c4_beep  1  0 = stock beep, 1 = CS2 beep
 */

#include <amxmodx>
#include <fakemeta>

#define PLUGIN  "C4 Beep"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define BEEP_BASE    0.1   // seconds between beeps = BASE + RANGE * part of time left
#define BEEP_RANGE   0.9
#define BEEP_MIN     0.15  // seconds between beeps at the end
#define STOCK_LOST   2.0   // stock beeps come each 1.4 s: after 2 s without one, the bomb is not active

new g_pEnable;
new g_c4;                 // the planted bomb, or 0
new Float:g_length;       // seconds from the first beep to the explosion
new Float:g_next;         // time of the next beep
new Float:g_lastStock;    // time of the last stock beep
new g_sample[64];
new Float:g_volume;
new Float:g_attn;
new g_pitch;
new g_channel;
new bool:g_ours;          // true while this plugin plays a beep

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("c4_beep", "1");

	register_forward(FM_EmitSound, "fw_EmitSound");
	register_forward(FM_StartFrame, "fw_StartFrame");
	register_event("HLTV", "ev_NewRound", "a", "1=0", "2=0");
}

public ev_NewRound()
{
	g_c4 = 0;
}

public fw_EmitSound(ent, channel, const sample[], Float:volume, Float:attn, flags, pitch)
{
	if (g_ours || !get_pcvar_num(g_pEnable) || !pev_valid(ent))
		return FMRES_IGNORED;
	if (containi(sample, "c4_beep") == -1)
		return FMRES_IGNORED;

	new Float:now = get_gametime();
	if (ent != g_c4)
	{
		new Float:blow = get_ent_data_float(ent, "CGrenade", "m_flC4Blow");
		if (blow <= now)
			return FMRES_IGNORED;
		g_c4 = ent;
		g_length = blow - now;
		g_next = now;
	}

	// The stock code selects the sound and the range. Keep them.
	copy(g_sample, charsmax(g_sample), sample);
	g_volume = volume;
	g_attn = attn;
	g_pitch = pitch;
	g_channel = channel;
	g_lastStock = now;

	return FMRES_SUPERCEDE;
}

public fw_StartFrame()
{
	if (!g_c4)
		return FMRES_IGNORED;

	new Float:now = get_gametime();
	if (!pev_valid(g_c4) || now - g_lastStock > STOCK_LOST || !get_pcvar_num(g_pEnable))
	{
		g_c4 = 0;
		return FMRES_IGNORED;
	}
	if (now < g_next)
		return FMRES_IGNORED;

	new Float:left = get_ent_data_float(g_c4, "CGrenade", "m_flC4Blow") - now;
	if (left <= 0.0)
		return FMRES_IGNORED;

	g_ours = true;
	engfunc(EngFunc_EmitSound, g_c4, g_channel, g_sample, g_volume, g_attn, 0, g_pitch);
	g_ours = false;

	new Float:wait = BEEP_BASE + BEEP_RANGE * left / g_length;
	g_next = now + floatmax(wait, BEEP_MIN);
	return FMRES_IGNORED;
}
