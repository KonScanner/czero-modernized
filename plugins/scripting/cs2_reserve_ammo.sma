/* CS2 Reserve Ammo
 *
 * Ammo is free, like in CS2, but the amounts are the CZ amounts (M4A1 90,
 * AWP 30). At each spawn and at the end of the freeze time, the guns of a
 * player get a full clip and the full reserve, and a running reload stops.
 * A new gun comes with its full reserve. The ammo buy commands of
 * humans do nothing, so they do not cost money. Bots buy ammo inside the game
 * code, so the plugin cannot stop this.
 *
 * This game has one ammo pool for each ammo type, not one for each gun, so the
 * two guns of a player with one type (Glock and MP5) share one reserve.
 *
 * A dropped gun keeps its reserve in the box. The stock game loses that ammo.
 * If the owner has another gun with the same ammo type, each gun gets a half.
 *
 * Cvars:
 *   cs2_reserve_ammo  1  0 = stock ammo
 */

#include <amxmodx>
#include <cstrike>
#include <fakemeta>
#include <hamsandwich>

#define PLUGIN  "CS2 Reserve Ammo"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

#define SLOT_PRIMARY 1
#define SLOT_PISTOL  2
#define SPAWN_DELAY  0.2
#define BUY_DELAY    0.1
#define AMMO_SLOTS   32

// Stock clip size for each CZ weapon id.
new const g_clip[CSW_P90 + 1] =
{
	0, 13, 0, 10, 0, 7, 0, 30, 30, 0, 30, 20, 25, 30, 35, 25,
	12, 20, 10, 30, 100, 8, 30, 30, 20, 0, 7, 30, 30, 0, 50
};

// Maximum reserve of the game for each CZ weapon id (ItemInfo in cs.so).
new const g_maxAmmo[CSW_P90 + 1] =
{
	0, 52, 0, 90, 0, 32, 0, 100, 90, 0, 120, 100, 100, 90, 90, 90,
	100, 120, 30, 120, 200, 32, 90, 120, 90, 0, 35, 90, 90, 0, 100
};

new const g_guns[][] =
{
	"weapon_p228", "weapon_scout", "weapon_xm1014", "weapon_mac10", "weapon_aug", "weapon_elite",
	"weapon_fiveseven", "weapon_ump45", "weapon_sg550", "weapon_galil", "weapon_famas", "weapon_usp",
	"weapon_glock18", "weapon_awp", "weapon_mp5navy", "weapon_m249", "weapon_m3", "weapon_m4a1",
	"weapon_tmp", "weapon_g3sg1", "weapon_deagle", "weapon_sg552", "weapon_ak47", "weapon_p90"
};

new const g_ammoCommands[][] = {"buyammo1", "buyammo2", "primammo", "secammo"};

// Ammo name for each CZ weapon id.
new const g_ammoName[CSW_P90 + 1][] =
{
	"", "357SIG", "", "762Nato", "", "buckshot", "", "45acp", "556Nato", "", "9mm", "57mm", "45acp",
	"556Nato", "556Nato", "556Nato", "45acp", "9mm", "338Magnum", "9mm", "556NatoBox", "buckshot",
	"556Nato", "9mm", "762Nato", "", "50AE", "556Nato", "762Nato", "", "57mm"
};

new g_pEnable;
new bool:g_botHams;
new bool:g_inBox[MAX_PLAYERS + 1];
new g_removedItem[MAX_PLAYERS + 1];
new g_removedPool[MAX_PLAYERS + 1];

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pEnable = register_cvar("cs2_reserve_ammo", "1");

	RegisterHam(Ham_Spawn, "player", "fw_Spawn_Post", 1);
	RegisterHam(Ham_RemovePlayerItem, "player", "fw_RemoveItem");
	RegisterHam(Ham_Touch, "weaponbox", "fw_BoxTouch");
	RegisterHam(Ham_Touch, "weaponbox", "fw_Touch_Post", 1);

	// Weapon class hooks reach humans and bots.
	for (new i = 0; i < sizeof g_guns; i++)
		RegisterHam(Ham_Item_AddToPlayer, g_guns[i], "fw_AddToPlayer_Post", 1);

	register_forward(FM_ClientCommand, "fw_ClientCommand");
	register_forward(FM_SetModel, "fw_SetModel_Post", 1);
	register_logevent("event_round_start", 2, "1=Round_Start");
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
	RegisterHamFromEntity(Ham_Spawn, id, "fw_Spawn_Post", 1);
	RegisterHamFromEntity(Ham_RemovePlayerItem, id, "fw_RemoveItem");
}

// The game calls this when it packs a gun, before it clears the ammo.
public fw_RemoveItem(id, item)
{
	if (!(1 <= id <= MaxClients) || !pev_valid(item))
		return HAM_IGNORED;

	new weapon = get_ent_data(item, "CBasePlayerItem", "m_iId");
	if (0 < weapon < sizeof g_maxAmmo && g_maxAmmo[weapon])
	{
		g_removedItem[id] = item;
		g_removedPool[id] = cs_get_user_bpammo(id, weapon);
	}
	return HAM_IGNORED;
}

// The game sets the model of a box last: the box then has the gun in it.
public fw_SetModel_Post(ent, const model[])
{
	if (!get_pcvar_num(g_pEnable) || !pev_valid(ent))
		return FMRES_IGNORED;

	new classname[16];
	pev(ent, pev_classname, classname, charsmax(classname));
	if (!equal(classname, "weaponbox"))
		return FMRES_IGNORED;

	new owner = pev(ent, pev_owner);
	if (!(1 <= owner <= MaxClients) || !g_removedItem[owner])
		return FMRES_IGNORED;

	for (new slot = SLOT_PRIMARY; slot <= SLOT_PISTOL; slot++)
	{
		new gun = get_ent_data_entity(ent, "CWeaponBox", "m_rgpPlayerItems", slot);
		if (gun > 0 && gun == g_removedItem[owner])
		{
			g_removedItem[owner] = 0;
			fill_box(ent, gun, owner, g_removedPool[owner]);
			break;
		}
	}
	return FMRES_IGNORED;
}

fill_box(box, gun, owner, amount)
{
	new weapon = get_ent_data(gun, "CBasePlayerItem", "m_iId");

	// The other gun of the owner with this ammo type keeps a half.
	new other = get_ent_data_entity(owner, "CBasePlayer", "m_rgpPlayerItems", slot_of(weapon) == SLOT_PISTOL ? SLOT_PRIMARY : SLOT_PISTOL);
	if (other > 0 && get_ent_data(other, "CBasePlayerWeapon", "m_iPrimaryAmmoType") == get_ent_data(gun, "CBasePlayerWeapon", "m_iPrimaryAmmoType"))
	{
		new keep = amount / 2;
		amount -= keep;
		cs_set_user_bpammo(owner, get_ent_data(other, "CBasePlayerItem", "m_iId"), keep);
	}

	for (new i = 0; i < AMMO_SLOTS; i++)
	{
		set_ent_data(box, "CWeaponBox", "m_rgAmmo", 0, i);
		set_ent_data(box, "CWeaponBox", "m_rgiszAmmo", 0, i);
	}
	set_ent_data(box, "CWeaponBox", "m_rgAmmo", amount, 0);
	set_ent_data(box, "CWeaponBox", "m_rgiszAmmo", engfunc(EngFunc_AllocString, g_ammoName[weapon]), 0);
}

slot_of(weapon)
{
	return ((1 << weapon) & CSW_ALL_PISTOLS) ? SLOT_PISTOL : SLOT_PRIMARY;
}

public fw_Spawn_Post(id)
{
	// The game gives the spawn items after this hook.
	if (get_pcvar_num(g_pEnable) && is_user_alive(id))
		set_task(SPAWN_DELAY, "task_fill", id);
	return HAM_IGNORED;
}

public event_round_start()
{
	if (!get_pcvar_num(g_pEnable))
		return;

	for (new id = 1; id <= MaxClients; id++)
		task_fill(id);
}

public task_fill(id)
{
	if (!is_user_alive(id))
		return;

	for (new slot = SLOT_PRIMARY; slot <= SLOT_PISTOL; slot++)
	{
		new item = get_ent_data_entity(id, "CBasePlayer", "m_rgpPlayerItems", slot);
		if (item <= 0)
			continue;

		new weapon = get_ent_data(item, "CBasePlayerItem", "m_iId");
		if (g_clip[weapon])
			cs_set_weapon_ammo(item, g_clip[weapon]);
		set_ent_data(item, "CBasePlayerWeapon", "m_fInReload", 0);
		set_ent_data(item, "CBasePlayerWeapon", "m_fInSpecialReload", 0);
		cs_set_user_bpammo(id, weapon, g_maxAmmo[weapon]);
	}
}

public fw_ClientCommand(id)
{
	if (!get_pcvar_num(g_pEnable))
		return FMRES_IGNORED;

	new command[16];
	read_argv(0, command, charsmax(command));
	for (new i = 0; i < sizeof g_ammoCommands; i++)
		if (equali(command, g_ammoCommands[i]))
			return FMRES_SUPERCEDE;
	return FMRES_IGNORED;
}

// Autobuy (F1) reaches the buy code without a client command.
public CS_OnBuyAttempt(id, item)
{
	if (get_pcvar_num(g_pEnable) && (item == CSI_PRIAMMO || item == CSI_SECAMMO))
		return PLUGIN_HANDLED;
	return PLUGIN_CONTINUE;
}

public fw_BoxTouch(ent, id)
{
	if (1 <= id <= MaxClients)
		g_inBox[id] = true;
	return HAM_IGNORED;
}

// A new gun gets its full reserve, but a gun from a box keeps the ammo of the box.
public fw_AddToPlayer_Post(item, id)
{
	if (get_pcvar_num(g_pEnable) && 1 <= id <= MaxClients && !g_inBox[id])
	{
		new data[1];
		data[0] = item;
		set_task(BUY_DELAY, "task_new_gun", id, data, sizeof data);
	}
	return HAM_IGNORED;
}

public task_new_gun(const data[], id)
{
	new item = data[0];
	if (is_user_alive(id) && pev_valid(item) && get_ent_data_entity(item, "CBasePlayerItem", "m_pPlayer") == id)
	{
		new weapon = get_ent_data(item, "CBasePlayerItem", "m_iId");
		cs_set_user_bpammo(id, weapon, g_maxAmmo[weapon]);
	}
}

public fw_Touch_Post(ent, id)
{
	if (1 <= id <= MaxClients)
		g_inBox[id] = false;
	return HAM_IGNORED;
}
