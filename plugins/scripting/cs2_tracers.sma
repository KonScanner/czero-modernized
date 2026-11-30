/* CS2 Tracers
 *
 * Draw local tracers from real weapon fire events. The event carries the
 * computed spread, so the tracer follows the shot instead of only the view.
 * The trace stops at the first hit; wall penetration is not drawn.
 *
 * Cvars:
 *   cs2_tracers           1  master switch
 *   cs2_tracers_bots      1  show bot shots too
 *   cs2_tracers_style     1  0 = TE_TRACER, 1 = warm TE_USERTRACER
 *   cs2_tracers_color     5  engine color index for style 1
 *   cs2_tracers_frequency 0  0 = per weapon, N = every N shots for all guns
 *   cs2_tracers_debug     0  log each emitted tracer
 */

#include <amxmodx>
#include <engine>
#include <fakemeta>
#include <vector>

#define PLUGIN  "CS2 Tracers"
#define VERSION "1.0"
#define AUTHOR  "KonScanner"

new const g_eventFiles[][] =
{
	"", "p228", "", "scout", "", "xm1014", "", "mac10", "aug", "",
	"", "fiveseven", "ump45", "sg550", "galil", "famas", "usp",
	"glock18", "awp", "mp5n", "m249", "m3", "m4a1", "tmp", "g3sg1",
	"", "deagle", "sg552", "ak47", "", "p90"
};

// CS2-like frequency: rifles and SMGs every third shot, others every shot.
new const g_frequency[31] =
{
	0, 1, 0, 1, 0, 1, 0, 3, 3, 0,
	1, 1, 3, 1, 3, 3, 1, 1, 1, 3,
	1, 1, 3, 3, 1, 0, 1, 3, 3, 0, 3
};

new g_events[31], g_eliteLeft, g_eliteRight;
new g_shotCount[MAX_PLAYERS + 1];
new g_pEnable, g_pBots, g_pStyle, g_pColor, g_pFrequency, g_pDebug, g_pEmitted;

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	g_pEnable = register_cvar("cs2_tracers", "1");
	g_pBots = register_cvar("cs2_tracers_bots", "1");
	g_pStyle = register_cvar("cs2_tracers_style", "1");
	g_pColor = register_cvar("cs2_tracers_color", "5");
	g_pFrequency = register_cvar("cs2_tracers_frequency", "0");
	g_pDebug = register_cvar("cs2_tracers_debug", "0");
	g_pEmitted = register_cvar("cs2_tracers_emitted", "0");

	// Precache here, not in plugin_precache: this preserves the client's
	// event table order, as required by the AMX Mod X documentation.
	for (new i = 0; i < sizeof g_eventFiles; i++)
	{
		if (!g_eventFiles[i][0])
			continue;
		new path[32];
		formatex(path, charsmax(path), "events/%s.sc", g_eventFiles[i]);
		g_events[i] = precache_event(1, path);
	}
	g_eliteLeft = precache_event(1, "events/elite_left.sc");
	g_eliteRight = precache_event(1, "events/elite_right.sc");

	register_forward(FM_PlaybackEvent, "fw_PlaybackEvent");
}

public client_putinserver(id)
	g_shotCount[id] = 0;

public fw_PlaybackEvent(flags, invoker, eventindex, Float:delay, Float:origin[3], Float:angles[3], Float:fparam1, Float:fparam2, iparam1, iparam2, bparam1, bparam2)
{
	if (!get_pcvar_num(g_pEnable) || !(1 <= invoker <= MaxClients) || !is_user_alive(invoker))
		return FMRES_IGNORED;
	if (is_user_bot(invoker) && !get_pcvar_num(g_pBots))
		return FMRES_IGNORED;

	new w;
	new eliteSide;
	if (eventindex == g_eliteLeft || eventindex == g_eliteRight)
	{
		w = CSW_ELITE;
		eliteSide = (eventindex == g_eliteLeft) ? -5 : 5;
	}
	else
	{
		for (new i = 0; i < sizeof g_events; i++)
		{
			if (g_events[i] && eventindex == g_events[i])
			{
				w = i;
				break;
			}
		}
	}
	if (!w)
		return FMRES_IGNORED;

	new frequency = get_pcvar_num(g_pFrequency);
	if (frequency <= 0)
		frequency = g_frequency[w];
	g_shotCount[invoker]++;
	if (frequency <= 0 || (g_shotCount[invoker] - 1) % frequency)
		return FMRES_IGNORED;

	new Float:view[3], Float:punch[3];
	pev(invoker, pev_v_angle, view);
	pev(invoker, pev_punchangle, punch);
	for (new i = 0; i < 3; i++)
		view[i] += punch[i];

	new Float:fwd[3], Float:right[3], Float:up[3];
	angle_vector(view, 1, fwd);
	angle_vector(view, 2, right);
	angle_vector(view, 3, up);

	new Float:spreadX = fparam1, Float:spreadY = fparam2;
	if (w == CSW_SCOUT)
	{
		spreadX *= 0.001;
		spreadY *= 0.001;
	}
	else if (w == CSW_ELITE)
	{
		spreadX = fparam2;
		spreadY = float(iparam1) / 100.0;
	}
	else if (w == CSW_M3 || w == CSW_XM1014)
	{
		// Pellet directions are not in the event. Use the centre path.
		spreadX = spreadY = 0.0;
	}

	new Float:direction[3];
	for (new i = 0; i < 3; i++)
		direction[i] = fwd[i] + right[i] * spreadX + up[i] * spreadY;

	new Float:eye[3], Float:viewOfs[3];
	pev(invoker, pev_origin, eye);
	pev(invoker, pev_view_ofs, viewOfs);
	for (new i = 0; i < 3; i++)
		eye[i] += viewOfs[i];

	new Float:end[3];
	for (new i = 0; i < 3; i++)
		end[i] = eye[i] + direction[i] * 8192.0;
	new tr = create_tr2();
	engfunc(EngFunc_TraceLine, eye, end, DONT_IGNORE_MONSTERS, invoker, tr);
	get_tr2(tr, TR_vecEndPos, end);
	free_tr2(tr);

	new Float:start[3];
	for (new i = 0; i < 3; i++)
		start[i] = eye[i] + fwd[i] * 16.0 + right[i] * (2.0 + float(eliteSide));
	start[2] -= 4.0;

	emit_tracer(invoker, w, start, end, direction);
	return FMRES_IGNORED;
}

emit_tracer(id, w, Float:start[3], const Float:end[3], const Float:direction[3])
{
	new style = get_pcvar_num(g_pStyle);
	new sent;
	for (new i = 1; i <= MaxClients; i++)
	{
		if (!is_user_connected(i) || is_user_bot(i))
			continue;
		sent++;
		message_begin_f(MSG_ONE_UNRELIABLE, SVC_TEMPENTITY, start, i);
		if (style == 0)
		{
			write_byte(TE_TRACER);
			write_coord_f(start[0]);
			write_coord_f(start[1]);
			write_coord_f(start[2]);
			write_coord_f(end[0]);
			write_coord_f(end[1]);
			write_coord_f(end[2]);
		}
		else
		{
			write_byte(TE_USERTRACER);
			write_coord_f(start[0]);
			write_coord_f(start[1]);
			write_coord_f(start[2]);
			write_coord_f(direction[0] * 4096.0);
			write_coord_f(direction[1] * 4096.0);
			write_coord_f(direction[2] * 4096.0);
			write_byte(2); // 0.2 seconds
			write_byte(get_pcvar_num(g_pColor));
			write_byte(8); // 0.8 length units
		}
		message_end();
	}

	if (sent)
		set_pcvar_num(g_pEmitted, get_pcvar_num(g_pEmitted) + 1);
	if (get_pcvar_num(g_pDebug))
		log_amx("tracer %n csw=%d style=%d sent=%d start=%.0f %.0f %.0f end=%.0f %.0f %.0f", id, w, style, sent, start[0], start[1], start[2], end[0], end[1], end[2]);
}
