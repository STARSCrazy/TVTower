SuperStrict
'crash reports (minidump + text) and the hang watchdog, see game.crashreport.c
Import "game.crashreport.c"

Extern
	'install the unhandled exception filter, reports go into this directory
	Function TVTCrash_Install(dir:String) = "void tvt_crash_install(BBString*)"
	'short description of the game state (game time) for the reports
	Function TVTCrash_SetContext(text:String) = "void tvt_crash_set_context(BBString*)"
	'heartbeat of the main loop (watched by the hang watchdog)
	Function TVTCrash_MainBeat() = "void tvt_crash_main_beat()"
	'an AI starts/ends handling one event (thread of that AI)
	Function TVTCrash_AIEnter(playerID:Int, eventID:Int, luaState:Byte Ptr) = "void tvt_crash_ai_enter(int, int, void*)"
	Function TVTCrash_AILeave(playerID:Int) = "void tvt_crash_ai_leave(int)"
	'every loop of an AI update thread: queue length, next event, flags (1 active, 2 started)
	Function TVTCrash_AILoop(playerID:Int, queue:Int, nextEvent:Int, flags:Int) = "void tvt_crash_ai_loop(int, int, int, int)"
	'the main loop waits for an AI's event queue (playerID 0: no longer)
	Function TVTCrash_MainWaits(playerID:Int, queue:Int) = "void tvt_crash_main_waits(int, int)"
	'start the hang watchdog: report and exit when a heartbeat stalls longer
	Function TVTCrash_StartWatchdog(seconds:Int) = "void tvt_crash_start_watchdog(int)"
	'1 = after a crash report end the process at once, without the Windows
	'error dialog (unattended benchmark runs)
	Function TVTCrash_SetQuiet(quiet:Int) = "void tvt_crash_set_quiet(int)"
	'tests only: 1 = crash, 2 = hang the main loop, 3 = hang the next AI event
	Function TVTCrash_Debug(what:Int) = "void tvt_crash_debug(int)"
End Extern

'exit code of a process ended by the hang watchdog ("HANG")
Const TVTCRASH_HANG_EXIT_CODE:Int = $48414E47
