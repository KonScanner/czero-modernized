/* CS2 Economy
 *
 * CS2 round money, and the CS2 money and MVP information.
 *
 * Round money (paid at the next round start, as in the stock game):
 *   Win by elimination or time       $3250   (CZ $3000 / $3250)
 *   Win by bomb explosion            $3500   (CZ $3500)
 *   Win by defuse                    $3500   (CZ $3250)
 *   Other wins (hostage, VIP)        stock amount
 *   Loss: $1400 + $500 for each loss in the streak, max $3400 (CZ max $3000).
 *   A win takes one loss off the streak; it does not reset it.
 *   Terrorists that lose after a bomb plant get $800 more (as in CZ).
 *   A draw changes nothing.
 * The game sends the new round message before it pays the round money, so
 * the plugin keeps the money of each player at that time. In the next frame
 * it sets the money to that amount plus the CS2 amount.
 *
 * Personal awards: $300 for the planter, $300 for the defuser.
 *
 * Information for humans:
 *   - Chat lines for each award, as in CS2: "+$3250: Team award for ...".
 *   - Freeze time: a list with the money of each teammate, and the loss
 *     bonus that the team gets if it loses this round.
 *   - Round end: the round MVP. Bomb explosion: the planter. Defuse: the
 *     defuser. Else the player on the winning team with the most kills.
 *     The MVP count for the map shows next to the name.
 *
 * Cvars:
 *   cs2_economy             1  0 = stock round money and no information
 *   cs2_economy_start_loss  1  losses in the streak at the match start
 *                              (CS2 starts with 1: a pistol round loss pays $1900)
 *   cs2_economy_teammoney   1  0 = no teammate money list
 *   cs2_economy_mvp         1  0 = no round MVP
 */

#include <amxmodx>
#include <cstrike>
#include <fakemeta>

#define PLUGIN  "CS2 Economy"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define MAX_MONEY        16000
#define LOSS_BASE        1400
#define LOSS_STEP        500
#define LOSS_MAX_STREAK  5       // 1400, 1900, 2400, 2900, 3400
#define PLANT_TEAM_BONUS 800
#define PERSONAL_AWARD   300
#define STOCK_PAY        -1      // keep the stock amount for the winners

#define TEAM_T  1
#define TEAM_CT 2

#define TASK_TEAMMONEY 7300

enum _:Reason
{
	R_Text[40],
	R_Winner,
	R_Pay,
	R_Award[48]
};

new const g_reasons[][Reason] =
{
	{ "#Terrorists_Win",        TEAM_T,  3250, "winning by eliminating the enemy team" },
	{ "#CTs_Win",               TEAM_CT, 3250, "winning by eliminating the enemy team" },
	{ "#Target_Bombed",         TEAM_T,  3500, "winning by detonating the bomb" },
	{ "#Bomb_Defused",          TEAM_CT, 3500, "winning by defusing the bomb" },
	{ "#Target_Saved",          TEAM_CT, 3250, "winning by running down the clock" },
	{ "#All_Hostages_Rescued",  TEAM_CT, STOCK_PAY, "winning by rescuing the hostages" },
	{ "#Hostages_Not_Rescued",  TEAM_T,  STOCK_PAY, "winning by running down the clock" },
	{ "#VIP_Escaped",           TEAM_CT, STOCK_PAY, "winning by the VIP escape" },
	{ "#VIP_Assassinated",      TEAM_T,  STOCK_PAY, "winning by killing the VIP" },
	{ "#VIP_Not_Escaped",       TEAM_T,  STOCK_PAY, "winning by running down the clock" },
	{ "#Terrorists_Escaped",    TEAM_T,  STOCK_PAY, "winning by the escape" },
	{ "#CTs_PreventEscape",     TEAM_CT, STOCK_PAY, "winning by stopping the escape" },
	{ "#Escaping_Terrorists_Neutralized", TEAM_CT, STOCK_PAY, "winning by eliminating the enemy team" }
};

new g_pEnable, g_pStartLoss, g_pTeamMoney, g_pMvp;
new g_hudTeam, g_hudMvp;

new g_loss[3];                  // losses in the streak, by team
new bool:g_roundOver;
new g_reason = -1;              // index in g_reasons, -1 = draw or unknown
new g_lossPay;                  // round money for each loser
new g_plantBonus;               // more money for the terrorists who lost after a plant
new bool:g_planted;
new g_planter, g_defuser;
new g_kills[MAX_PLAYERS + 1];
new g_mvps[MAX_PLAYERS + 1];

new g_before[MAX_PLAYERS + 1];
new g_team[MAX_PLAYERS + 1];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("cs2_economy", "1");
	g_pStartLoss = register_cvar("cs2_economy_start_loss", "1");
	g_pTeamMoney = register_cvar("cs2_economy_teammoney", "1");
	g_pMvp = register_cvar("cs2_economy_mvp", "1");

	register_event("TextMsg", "ev_round_text", "a", "1=4");
	register_event("HLTV", "ev_new_round", "a", "1=0", "2=0");
	register_event("DeathMsg", "ev_death", "a");
	register_logevent("ev_round_start", 2, "1=Round_Start");
	register_logevent("ev_planted", 3, "2=Planted_The_Bomb");
	register_logevent("ev_defused", 3, "2=Defused_The_Bomb");

	g_hudTeam = CreateHudSyncObj();
	g_hudMvp = CreateHudSyncObj();

	reset_streaks();
}

reset_streaks()
{
	new start = clamp(get_pcvar_num(g_pStartLoss), 0, LOSS_MAX_STREAK - 1);
	g_loss[TEAM_T] = start;
	g_loss[TEAM_CT] = start;
	arrayset(g_mvps, 0, sizeof g_mvps);
}

loss_bonus(streak)
{
	return LOSS_BASE + LOSS_STEP * (clamp(streak, 1, LOSS_MAX_STREAK) - 1);
}

public client_disconnected(id)
{
	g_mvps[id] = 0;
	g_kills[id] = 0;
	remove_task(TASK_TEAMMONEY + id);
}

/* ---------- Round end ---------- */

public ev_round_text()
{
	if (g_roundOver || !get_pcvar_num(g_pEnable))
		return;

	new text[48];
	read_data(2, text, charsmax(text));
	if (equal(text, "#Round_Draw"))
	{
		g_roundOver = true;
		g_reason = -1;
		return;
	}

	new reason = -1;
	for (new i = 0; i < sizeof g_reasons; i++)
	{
		if (equal(text, g_reasons[i][R_Text]))
		{
			reason = i;
			break;
		}
	}
	if (reason == -1)
		return;   // not a round end message

	g_roundOver = true;
	g_reason = reason;

	new winner = g_reasons[reason][R_Winner];
	new loser = (winner == TEAM_T) ? TEAM_CT : TEAM_T;
	g_loss[loser] = min(g_loss[loser] + 1, LOSS_MAX_STREAK);
	g_loss[winner] = max(g_loss[winner] - 1, 0);
	g_lossPay = loss_bonus(g_loss[loser]);
	g_plantBonus = (loser == TEAM_T && g_planted) ? PLANT_TEAM_BONUS : 0;

	if (get_pcvar_num(g_pMvp))
		show_mvp(winner, reason);
}

show_mvp(winner, reason)
{
	new mvp = 0, why[48];
	if (equal(g_reasons[reason][R_Text], "#Target_Bombed") && is_on_team(g_planter, winner))
	{
		mvp = g_planter;
		copy(why, charsmax(why), "for planting the bomb");
	}
	else if (equal(g_reasons[reason][R_Text], "#Bomb_Defused") && is_on_team(g_defuser, winner))
	{
		mvp = g_defuser;
		copy(why, charsmax(why), "for defusing the bomb");
	}
	else
	{
		new players[MAX_PLAYERS], count;
		get_players(players, count);
		for (new i = 0; i < count; i++)
		{
			new id = players[i];
			if (is_on_team(id, winner) && g_kills[id] > 0 && (!mvp || g_kills[id] > g_kills[mvp]))
				mvp = id;
		}
		if (mvp)
			formatex(why, charsmax(why), "for most eliminations (%d)", g_kills[mvp]);
	}
	if (!mvp)
		return;

	g_mvps[mvp]++;
	new name[32];
	get_user_name(mvp, name, charsmax(name));

	set_hudmessage(255, 210, 60, -1.0, 0.18, 0, 0.0, 5.0, 0.2, 0.5, -1);
	ShowSyncHudMsg(0, g_hudMvp, "Round MVP: %s^n%s  (MVP x%d)", name, why, g_mvps[mvp]);
	client_print_color(0, mvp, "^4Round MVP:^3 %s^1 %s (MVP x%d)", name, why, g_mvps[mvp]);
}

is_on_team(id, team)
{
	return (1 <= id <= MaxClients) && is_user_connected(id) && get_user_team(id) == team;
}

/* ---------- Round money ---------- */

public ev_new_round()
{
	remove_teammoney_tasks();

	if (get_gamerules_int("CHalfLifeMultiplay", "m_bCompleteReset"))
	{
		// Game commencing or a full restart: the stock start money is right.
		reset_streaks();
	}
	else if (g_roundOver && g_reason != -1 && get_pcvar_num(g_pEnable))
	{
		new players[MAX_PLAYERS], count;
		get_players(players, count);
		for (new id = 1; id <= MaxClients; id++)
			g_team[id] = 0;
		for (new i = 0; i < count; i++)
		{
			new id = players[i];
			new team = get_user_team(id);
			if (team != TEAM_T && team != TEAM_CT)
				continue;
			g_team[id] = team;
			g_before[id] = cs_get_user_money(id);
		}
		// The game pays the round money after this message, in this frame.
		RequestFrame("frame_pay", g_reason);
	}

	g_roundOver = false;
	g_planted = false;
	g_planter = 0;
	g_defuser = 0;
	arrayset(g_kills, 0, sizeof g_kills);

	if (get_pcvar_num(g_pEnable) && get_pcvar_num(g_pTeamMoney))
		start_teammoney();
}

public frame_pay(reason)
{
	new winner = g_reasons[reason][R_Winner];
	new winPay = g_reasons[reason][R_Pay];
	new plantBonus = g_plantBonus;

	for (new id = 1; id <= MaxClients; id++)
	{
		new team = g_team[id];
		g_team[id] = 0;
		if (!team || !is_user_connected(id))
			continue;

		new now = cs_get_user_money(id);
		new paid = now - g_before[id];
		new target;
		if (team == winner)
			target = (winPay == STOCK_PAY) ? paid : winPay;
		else
			target = g_lossPay + ((team == TEAM_T) ? plantBonus : 0);

		new money = min(g_before[id] + target, MAX_MONEY);
		if (money != now)
			cs_set_user_money(id, money, 1);

		if (is_user_bot(id))
			continue;
		if (team == winner)
			client_print_color(id, print_team_default, "^4+$%d^1: Team award for %s", target, g_reasons[reason][R_Award]);
		else
		{
			client_print_color(id, print_team_default, "^4+$%d^1: Income for losing the round", g_lossPay);
			if (team == TEAM_T && plantBonus)
				client_print_color(id, print_team_default, "^4+$%d^1: Team award for planting the bomb", plantBonus);
		}
	}
}

/* ---------- Plant and defuse ---------- */

public ev_planted()
{
	new id = log_user();
	g_planted = true;
	g_planter = id;
	personal_award(id, "planting the bomb");
}

public ev_defused()
{
	new id = log_user();
	g_defuser = id;
	personal_award(id, "defusing the bomb");
}

log_user()
{
	new text[96], name[32], userid;
	read_logargv(0, text, charsmax(text));
	parse_loguser(text, name, charsmax(name), userid);
	return find_player("k", userid);
}

personal_award(id, const what[])
{
	if (!id || !is_user_connected(id) || !get_pcvar_num(g_pEnable))
		return;
	cs_set_user_money(id, min(cs_get_user_money(id) + PERSONAL_AWARD, MAX_MONEY), 1);
	if (!is_user_bot(id))
		client_print_color(id, print_team_default, "^4+$%d^1: Award for %s", PERSONAL_AWARD, what);
}

/* ---------- Kills for the MVP ---------- */

public ev_death()
{
	new killer = read_data(1);
	new victim = read_data(2);
	if (g_roundOver || killer == victim || !(1 <= killer <= MaxClients) || !is_user_connected(killer))
		return;
	if (get_user_team(killer) != get_user_team(victim))
		g_kills[killer]++;
}

/* ---------- Teammate money in the freeze time ---------- */

start_teammoney()
{
	new players[MAX_PLAYERS], count;
	get_players(players, count, "ch");
	for (new i = 0; i < count; i++)
		set_task(0.5, "task_teammoney", TASK_TEAMMONEY + players[i], _, _, "b");
}

remove_teammoney_tasks()
{
	for (new id = 1; id <= MaxClients; id++)
		remove_task(TASK_TEAMMONEY + id);
}

public ev_round_start()
{
	remove_teammoney_tasks();
}

public task_teammoney(taskid)
{
	new id = taskid - TASK_TEAMMONEY;
	new team = get_user_team(id);
	if (!is_user_connected(id) || (team != TEAM_T && team != TEAM_CT))
		return;

	new players[MAX_PLAYERS], count;
	get_players(players, count, "e", (team == TEAM_T) ? "TERRORIST" : "CT");

	// Sort by money, most first.
	new money[MAX_PLAYERS];
	for (new i = 0; i < count; i++)
		money[i] = cs_get_user_money(players[i]);
	for (new i = 1; i < count; i++)
	{
		new p = players[i], m = money[i], j = i - 1;
		while (j >= 0 && money[j] < m)
		{
			players[j + 1] = players[j];
			money[j + 1] = money[j];
			j--;
		}
		players[j + 1] = p;
		money[j + 1] = m;
	}

	new text[512], len, name[20];
	len = formatex(text, charsmax(text), "Team money^n");
	for (new i = 0; i < count && i < 10; i++)
	{
		get_user_name(players[i], name, charsmax(name));
		len += formatex(text[len], charsmax(text) - len, "$%d  %s^n", money[i], name);
	}
	len += formatex(text[len], charsmax(text) - len, "^nLoss bonus if lost: $%d", loss_bonus(g_loss[team] + 1));

	set_hudmessage(120, 220, 120, 0.80, 0.30, 0, 0.0, 0.6, 0.0, 0.0, -1);
	ShowSyncHudMsg(id, g_hudTeam, "%s", text);
}
