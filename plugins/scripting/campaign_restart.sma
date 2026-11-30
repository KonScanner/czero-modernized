/* Campaign Restart
 *
 * In a career (campaign) match, "sv_restart <n>" and "sv_restartround <n>"
 * restart the round but keep the campaign state.
 *
 * The stock command calls CHalfLifeMultiplay::CareerRestart, which resets
 * every career task (completed tasks become open again) and sets a
 * complete reset (score, money and round count go back to the start).
 * This plugin reads the two cvars before the game rules do, sets them back
 * to 0 and starts the same round restart timer without the complete reset
 * and without CareerRestart. Completed tasks stay completed, the score and
 * money stay, and the tasks that are still open count as usual.
 *
 * Outside a career match the stock behavior stays.
 *
 * Cvars:
 *   campaign_restart  1   0 = stock behavior, 1 = keep the campaign state
 */

#include <amxmodx>
#include <fakemeta>

#define PLUGIN  "Campaign Restart"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define HUD_PRINTCONSOLE 2
#define HUD_PRINTCENTER  4

new g_pEnable, g_pRestart, g_pRestartRound;
new g_msgTextMsg;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable       = register_cvar("campaign_restart", "1");
	g_pRestart      = get_cvar_pointer("sv_restart");
	g_pRestartRound = get_cvar_pointer("sv_restartround");
	g_msgTextMsg    = get_user_msgid("TextMsg");

	// StartFrame runs CHalfLifeMultiplay::Think, which reads the cvars.
	// The pre hook sees them first.
	register_forward(FM_StartFrame, "fw_StartFrame");
}

public fw_StartFrame()
{
	new delay = get_pcvar_num(g_pRestartRound);
	if (delay <= 0)
		delay = get_pcvar_num(g_pRestart);
	if (delay <= 0 || !get_pcvar_num(g_pEnable) || !get_gamerules_int("CHalfLifeMultiplay", "m_bInCareerGame"))
		return FMRES_IGNORED;

	delay = min(delay, 60);
	set_pcvar_num(g_pRestartRound, 0);
	set_pcvar_num(g_pRestart, 0);

	// Same timer as the stock command, but no complete reset.
	set_gamerules_float("CHalfLifeMultiplay", "m_fTeamCount", get_gametime() + float(delay));
	set_gamerules_int("CHalfLifeMultiplay", "m_bCompleteReset", 0);

	new seconds[8];
	num_to_str(delay, seconds, charsmax(seconds));
	new const unit[] = "SECONDS";
	text_msg(HUD_PRINTCENTER, "#Game_will_restart_in", seconds, delay == 1 ? "SECOND" : unit);
	text_msg(HUD_PRINTCONSOLE, "#Game_will_restart_in_console", seconds, delay == 1 ? "SECOND" : unit);

	log_message("World triggered ^"Restart_Round_(%d_%s)^" (campaign state kept)", delay, delay == 1 ? "second" : "seconds");
	return FMRES_IGNORED;
}

text_msg(dest, const key[], const arg1[], const arg2[])
{
	message_begin(MSG_ALL, g_msgTextMsg);
	write_byte(dest);
	write_string(key);
	write_string(arg1);
	write_string(arg2);
	message_end();
}
