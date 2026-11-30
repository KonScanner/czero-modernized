/* CS2 Prices
 *
 * CS2 prices for some items. The game has its prices fixed in the code, so
 * the plugin changes the money around each buy. All stock rules stay active:
 * buy zone, buy time, team, armor already full. Humans and bots pay the same.
 *
 *   Lower price:  just before the game checks the price, the plugin adds
 *                 the difference to the money, if the buyer has the new price.
 *                 If the buy fails, the plugin removes the difference again.
 *   Higher price: the plugin stops the buy if the buyer does not have the
 *                 new price. After the buy, it takes the difference.
 *
 * The buy menu shows its own prices: czero_addon/resource/UI/Buy*.res and
 * czero_addon/resource/czero_english.txt.
 *
 * Cvars:
 *   cs2_prices  1  0 = stock prices
 */

#include <amxmodx>
#include <cstrike>
#include <fakemeta>

#define PLUGIN  "CS2 Prices"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define VEST_STOCK_PRICE 650

// The new price for each CSI item, 0 = stock price.
new g_price[CSI_MAX_COUNT];

new g_pEnable;
new g_added[MAX_PLAYERS + 1];     // money added for lower prices, not spent yet
new g_extra[MAX_PLAYERS + 1];     // money to take for higher prices
new bool:g_queued[MAX_PLAYERS + 1];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("cs2_prices", "1");

	g_price[CSI_GLOCK18] = 200;
	g_price[CSI_USP] = 200;
	g_price[CSI_P228] = 300;
	g_price[CSI_ELITE] = 300;
	g_price[CSI_FIVESEVEN] = 500;
	g_price[CSI_DEAGLE] = 700;
	g_price[CSI_AK47] = 2700;
	g_price[CSI_M4A1] = 2900;
	g_price[CSI_VEST] = 600;
}

stock stock_price(item)
{
	if (item == CSI_VEST)
		return VEST_STOCK_PRICE;
	return cs_get_weapon_info(item, CS_WEAPONINFO_COST);
}

public CS_OnBuyAttempt(id, item)
{
	if (item <= 0 || item >= CSI_MAX_COUNT || !g_price[item] || !get_pcvar_num(g_pEnable))
		return PLUGIN_CONTINUE;

	new price = g_price[item];
	new diff = stock_price(item) - price;
	new account = get_ent_data(id, "CBasePlayer", "m_iAccount");
	new money = account - g_added[id];   // the real money of the player

	if (money < price)
	{
		if (diff < 0)
		{
			// The stock check would pass: stop it here.
			client_print(id, print_center, "#Not_Enough_Money");
			return PLUGIN_HANDLED;
		}
		return PLUGIN_CONTINUE;
	}

	if (diff > 0)
	{
		// No money message here: the client must see only the final amount.
		g_added[id] += diff;
		set_ent_data(id, "CBasePlayer", "m_iAccount", account + diff);
	}
	queue_check(id);
	return PLUGIN_CONTINUE;
}

// The buy passed all of the stock checks.
public CS_OnBuy(id, item)
{
	if (item <= 0 || item >= CSI_MAX_COUNT || !g_price[item] || !get_pcvar_num(g_pEnable))
		return PLUGIN_CONTINUE;

	new diff = stock_price(item) - g_price[item];
	if (diff > 0)
		g_added[id] = max(g_added[id] - diff, 0);   // the added money is spent
	else if (diff < 0)
		g_extra[id] -= diff;
	queue_check(id);
	return PLUGIN_CONTINUE;
}

queue_check(id)
{
	if (g_queued[id])
		return;
	g_queued[id] = true;
	RequestFrame("frame_check", id);
}

// After the buy command: remove the money that was not spent, take the
// extra price, and send the final amount to the client.
public frame_check(id)
{
	g_queued[id] = false;
	if (!is_user_connected(id))
	{
		g_added[id] = 0;
		g_extra[id] = 0;
		return;
	}
	if (!g_added[id] && !g_extra[id])
		return;
	new money = cs_get_user_money(id) - g_added[id] - g_extra[id];
	g_added[id] = 0;
	g_extra[id] = 0;
	cs_set_user_money(id, max(money, 0), 1);
}

public client_disconnected(id)
{
	g_added[id] = 0;
	g_extra[id] = 0;
}
