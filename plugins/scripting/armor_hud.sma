/* Armor HUD
 *
 * A helmet upgrade (vest at 100, then kevlar + helmet) changes the armor icon,
 * but the value stays 100, so the HUD does not flash and the change is easy
 * to miss. The client flashes the armor display only when the value changes.
 *
 * When a player gets a helmet, the plugin sends the Battery message two times:
 * value - 1, then the value. The player sees the flash and no wrong number.
 *
 * Cvars:
 *   armor_hud   1   0 = off, 1 = on
 */

#include <amxmodx>
#include <fakemeta>

#define PLUGIN  "Armor HUD"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

new g_pEnable, g_msgBattery;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("armor_hud", "1");
	g_msgBattery = get_user_msgid("Battery");

	register_message(get_user_msgid("ItemPickup"), "msg_item_pickup");
}

public msg_item_pickup(msg, dest, id)
{
	new item[20];
	get_msg_arg_string(1, item, charsmax(item));
	if (get_pcvar_num(g_pEnable) && equal(item, "item_assaultsuit"))
		set_task(0.0, "task_flash", id);
	return PLUGIN_CONTINUE;
}

public task_flash(id)
{
	if (!is_user_connected(id))
		return;

	new Float:armor;
	pev(id, pev_armorvalue, armor);
	new value = floatround(armor);
	if (value <= 0)
		return;

	send_battery(id, value - 1);
	send_battery(id, value);
}

send_battery(id, value)
{
	message_begin(MSG_ONE, g_msgBattery, _, id);
	write_short(value);
	message_end();
}
