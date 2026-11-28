/*
 * Crash reports and hang watchdog for TVTower (Windows only).
 *
 * Crash: an unhandled exception filter writes logfiles/crash-<stamp>.dmp
 * (minidump) and crash-<stamp>.txt (exception, module+offset, game time,
 * AI player running Lua, last log lines). Then Windows ends the process
 * as before.
 *
 * Hang watchdog (only when started, the AI benchmark does): a background
 * thread checks the main loop heartbeat and how long every AI is inside
 * one event. A stall longer than the limit writes hang-<stamp>.dmp/.txt
 * and ends the process with TVT_HANG_EXIT_CODE.
 *
 * dbghelp.dll is loaded only when a report is written. No admin rights
 * needed; nothing changes while nothing crashes.
 */
#ifdef _WIN32

#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#include <brl.mod/blitz.mod/blitz.h>
#include <pub.mod/lua.mod/lua-5.1.4/src/lua.h>

#define TVT_HANG_EXIT_CODE 0x48414E47 /* "HANG" */
#define TVT_MAX_AI 4

typedef BOOL (WINAPI *MiniDumpWriteDumpFunc)(HANDLE, DWORD, HANDLE, int, void*, void*, void*);

typedef struct {
	DWORD ThreadId;
	EXCEPTION_POINTERS* ExceptionPointers;
	BOOL ClientPointers;
} TVT_MINIDUMP_EXCEPTION_INFORMATION;

static char tvt_dir[MAX_PATH] = "logfiles";
static char tvt_context[256] = "";
static volatile LONG tvt_installed = 0;
static volatile LONG tvt_reporting = 0;
static LPTOP_LEVEL_EXCEPTION_FILTER tvt_previous_filter = NULL;

/* per AI: busy flag, event id, start tick, Lua state, thread */
static volatile LONG tvt_ai_busy[TVT_MAX_AI];
static volatile LONG tvt_ai_event[TVT_MAX_AI];
static volatile ULONGLONG tvt_ai_start[TVT_MAX_AI];
static lua_State* volatile tvt_ai_lua[TVT_MAX_AI];
static volatile DWORD tvt_ai_thread[TVT_MAX_AI];
static __thread int tvt_current_ai = 0;

static volatile ULONGLONG tvt_main_beat = 0;
static volatile LONG tvt_watchdog_seconds = 0;
static volatile LONG tvt_debug_hang = 0;
/* 1 = end the process right after the report, no Windows error dialog (bench) */
static volatile LONG tvt_quiet = 0;

/* where a hung Lua state was found by the count hook */
static char tvt_lua_where[TVT_MAX_AI][256];


static void tvt_stamp(char* out, size_t size) {
	SYSTEMTIME t;
	GetLocalTime(&t);
	_snprintf(out, size, "%04d%02d%02d-%02d%02d%02d", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
	out[size - 1] = 0;
}


static void tvt_module_of(void* address, char* out, size_t size) {
	HMODULE module = NULL;
	char path[MAX_PATH] = "?";
	if (GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
			(LPCSTR)address, &module) && module) {
		GetModuleFileNameA(module, path, MAX_PATH);
		const char* name = strrchr(path, '\\');
		_snprintf(out, size, "%s+0x%lX", name ? name + 1 : path, (unsigned long)((char*)address - (char*)module));
	} else {
		_snprintf(out, size, "unknown module");
	}
	out[size - 1] = 0;
}


static void tvt_write_dump(const char* path, EXCEPTION_POINTERS* info) {
	HMODULE dbghelp = LoadLibraryA("dbghelp.dll");
	if (!dbghelp) return;
	MiniDumpWriteDumpFunc write = (MiniDumpWriteDumpFunc)GetProcAddress(dbghelp, "MiniDumpWriteDump");
	if (!write) return;
	HANDLE file = CreateFileA(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
	if (file == INVALID_HANDLE_VALUE) return;
	TVT_MINIDUMP_EXCEPTION_INFORMATION exception;
	exception.ThreadId = GetCurrentThreadId();
	exception.ExceptionPointers = info;
	exception.ClientPointers = FALSE;
	/* MiniDumpNormal | MiniDumpWithThreadInfo (0x1000): stacks of all threads */
	write(GetCurrentProcess(), GetCurrentProcessId(), file, 0x1000, info ? &exception : NULL, NULL, NULL);
	CloseHandle(file);
}


/* the last lines of logfiles/log.app.txt (written immediately by TLogger) */
static void tvt_write_log_tail(FILE* out, int maxLines) {
	char path[MAX_PATH + 32];
	_snprintf(path, sizeof(path), "%s\\log.app.txt", tvt_dir);
	path[sizeof(path) - 1] = 0;
	FILE* in = fopen(path, "rb");
	if (!in) return;
	static char buffer[16384];
	fseek(in, 0, SEEK_END);
	long size = ftell(in);
	long start = size > (long)sizeof(buffer) - 1 ? size - (long)sizeof(buffer) + 1 : 0;
	fseek(in, start, SEEK_SET);
	size_t got = fread(buffer, 1, sizeof(buffer) - 1, in);
	fclose(in);
	buffer[got] = 0;
	int lines = 0;
	char* p = buffer + got;
	while (p > buffer) {
		p--;
		if (*p == '\n' && p < buffer + got - 1 && ++lines >= maxLines) { p++; break; }
	}
	fprintf(out, "\nlast lines of %s:\n%s\n", path, p);
}


static void tvt_write_ai_states(FILE* out, ULONGLONG now) {
	int i;
	for (i = 0; i < TVT_MAX_AI; i++) {
		if (tvt_ai_busy[i]) {
			fprintf(out, "AI player %d: in event %ld for %llu ms (thread %lu)%s%s\n", i + 1, tvt_ai_event[i],
				now - tvt_ai_start[i], (unsigned long)tvt_ai_thread[i],
				tvt_lua_where[i][0] ? ", Lua at " : "", tvt_lua_where[i]);
		} else {
			fprintf(out, "AI player %d: idle\n", i + 1);
		}
	}
}


static LONG WINAPI tvt_crash_filter(EXCEPTION_POINTERS* info) {
	/* a filter installed before (e.g. GC write barrier) may handle it */
	LONG previous = EXCEPTION_CONTINUE_SEARCH;
	if (tvt_previous_filter) {
		previous = tvt_previous_filter(info);
		if (previous == EXCEPTION_CONTINUE_EXECUTION) return previous;
	}
	if (InterlockedExchange(&tvt_reporting, 1)) return previous;

	char stamp[32], path[MAX_PATH + 64], where[MAX_PATH + 32];
	tvt_stamp(stamp, sizeof(stamp));
	CreateDirectoryA(tvt_dir, NULL);

	_snprintf(path, sizeof(path), "%s\\crash-%s.dmp", tvt_dir, stamp);
	tvt_write_dump(path, info);

	_snprintf(path, sizeof(path), "%s\\crash-%s.txt", tvt_dir, stamp);
	FILE* out = fopen(path, "w");
	if (out) {
		void* address = info->ExceptionRecord->ExceptionAddress;
		tvt_module_of(address, where, sizeof(where));
		fprintf(out, "TVTower crash %s\n", stamp);
		fprintf(out, "exception 0x%08lX at %p (%s), thread %lu\n",
			(unsigned long)info->ExceptionRecord->ExceptionCode, address, where, (unsigned long)GetCurrentThreadId());
		if (info->ExceptionRecord->ExceptionCode == EXCEPTION_ACCESS_VIOLATION && info->ExceptionRecord->NumberParameters >= 2) {
			fprintf(out, "access violation: %s address %p\n",
				info->ExceptionRecord->ExceptionInformation[0] ? "write to" : "read from",
				(void*)info->ExceptionRecord->ExceptionInformation[1]);
		}
		fprintf(out, "game: %s\n", tvt_context);
		if (tvt_current_ai) fprintf(out, "crashing thread runs Lua of AI player %d\n", tvt_current_ai);
		else fprintf(out, "crashing thread is not inside an AI event\n");
		tvt_write_ai_states(out, GetTickCount64());
		fprintf(out, "dump: crash-%s.dmp\n", stamp);
		tvt_write_log_tail(out, 50);
		fclose(out);
	}
	if (tvt_quiet) return EXCEPTION_EXECUTE_HANDLER;
	return previous;
}


/* count hook, set from the watchdog (lua_sethook may be called from
   another thread): runs inside the hung Lua state and notes its position */
static void tvt_lua_hook(lua_State* L, lua_Debug* ar) {
	int i;
	for (i = 0; i < TVT_MAX_AI; i++) {
		if (tvt_ai_lua[i] != L) continue;
		lua_Debug info;
		if (lua_getstack(L, 0, &info) && lua_getinfo(L, "Sln", &info)) {
			_snprintf(tvt_lua_where[i], sizeof(tvt_lua_where[i]), "%s:%d (function %s)",
				info.short_src, info.currentline, info.name ? info.name : "?");
			tvt_lua_where[i][sizeof(tvt_lua_where[i]) - 1] = 0;
		}
	}
	lua_sethook(L, NULL, 0, 0);
}


static void tvt_report_hang(const char* what, int ai) {
	if (InterlockedExchange(&tvt_reporting, 1)) return;
	ULONGLONG now = GetTickCount64();
	int i;

	/* ask hung Lua states where they are (only answers if Lua code runs) */
	for (i = 0; i < TVT_MAX_AI; i++) {
		if (tvt_ai_busy[i] && tvt_ai_lua[i]) lua_sethook(tvt_ai_lua[i], tvt_lua_hook, LUA_MASKCOUNT, 1);
	}
	Sleep(500);

	char stamp[32], path[MAX_PATH + 64];
	tvt_stamp(stamp, sizeof(stamp));
	CreateDirectoryA(tvt_dir, NULL);

	_snprintf(path, sizeof(path), "%s\\hang-%s.dmp", tvt_dir, stamp);
	tvt_write_dump(path, NULL);

	_snprintf(path, sizeof(path), "%s\\hang-%s.txt", tvt_dir, stamp);
	FILE* out = fopen(path, "w");
	if (out) {
		fprintf(out, "TVTower hang %s\n", stamp);
		if (ai) fprintf(out, "stalled: AI player %d, one event longer than %ld s\n", ai, tvt_watchdog_seconds);
		else fprintf(out, "stalled: %s, no heartbeat for %llu ms (limit %ld s)\n", what, now - tvt_main_beat, tvt_watchdog_seconds);
		/* the main loop waits for busy AIs (DEV_SYNC_AI_ON_TIME) */
		for (i = 0; i < TVT_MAX_AI; i++) {
			if (!ai && tvt_ai_busy[i] && now - tvt_ai_start[i] > 5000)
				fprintf(out, "probable cause: AI player %d busy in one event for %llu ms\n", i + 1, now - tvt_ai_start[i]);
		}
		fprintf(out, "game: %s\n", tvt_context);
		tvt_write_ai_states(out, now);
		fprintf(out, "(\"Lua at\" is only known when the AI hangs inside Lua code)\n");
		fprintf(out, "dump: hang-%s.dmp, exit code 0x%08X\n", stamp, TVT_HANG_EXIT_CODE);
		tvt_write_log_tail(out, 50);
		fclose(out);
	}
	TerminateProcess(GetCurrentProcess(), TVT_HANG_EXIT_CODE);
}


static DWORD WINAPI tvt_watchdog(LPVOID unused) {
	for (;;) {
		Sleep(1000);
		ULONGLONG limit = (ULONGLONG)tvt_watchdog_seconds * 1000;
		ULONGLONG now = GetTickCount64();
		int i;
		if (limit == 0) continue;
		for (i = 0; i < TVT_MAX_AI; i++) {
			if (tvt_ai_busy[i] && now - tvt_ai_start[i] > limit) tvt_report_hang("AI", i + 1);
		}
		if (tvt_main_beat && now - tvt_main_beat > limit) tvt_report_hang("main loop", 0);
	}
	return 0;
}


void tvt_crash_install(BBString* dir) {
	if (InterlockedExchange(&tvt_installed, 1)) return;
	char* text = (char*)bbStringToUTF8String(dir);
	_snprintf(tvt_dir, sizeof(tvt_dir), "%s", text);
	tvt_dir[sizeof(tvt_dir) - 1] = 0;
	bbMemFree(text);
	char* p;
	for (p = tvt_dir; *p; p++) if (*p == '/') *p = '\\';
	tvt_previous_filter = SetUnhandledExceptionFilter(tvt_crash_filter);
}


void tvt_crash_set_context(BBString* text) {
	char* utf8 = (char*)bbStringToUTF8String(text);
	_snprintf(tvt_context, sizeof(tvt_context), "%s", utf8);
	tvt_context[sizeof(tvt_context) - 1] = 0;
	bbMemFree(utf8);
}


void tvt_crash_main_beat(void) {
	tvt_main_beat = GetTickCount64();
	if (tvt_debug_hang == 1) { for (;;) Sleep(100); }
}


void tvt_crash_ai_enter(int playerID, int eventID, void* luaState) {
	if (playerID < 1 || playerID > TVT_MAX_AI) return;
	int i = playerID - 1;
	tvt_current_ai = playerID;
	tvt_ai_event[i] = eventID;
	tvt_ai_lua[i] = (lua_State*)luaState;
	tvt_ai_thread[i] = GetCurrentThreadId();
	tvt_ai_start[i] = GetTickCount64();
	tvt_ai_busy[i] = 1;
	if (tvt_debug_hang == 2 && InterlockedCompareExchange(&tvt_debug_hang, 0, 2) == 2) { for (;;) Sleep(100); }
}


void tvt_crash_ai_leave(int playerID) {
	if (playerID < 1 || playerID > TVT_MAX_AI) return;
	tvt_ai_busy[playerID - 1] = 0;
	tvt_current_ai = 0;
}


void tvt_crash_start_watchdog(int seconds) {
	static volatile LONG started = 0;
	tvt_watchdog_seconds = seconds;
	tvt_main_beat = GetTickCount64();
	if (!InterlockedExchange(&started, 1)) CreateThread(NULL, 0, tvt_watchdog, NULL, 0, NULL);
}


void tvt_crash_set_quiet(int quiet) {
	tvt_quiet = quiet;
}


/* bench tests only: 1 = crash now, 2 = hang the main loop, 3 = hang the next AI event */
void tvt_crash_debug(int what) {
	if (what == 1) { volatile int* p = NULL; *p = 42; }
	if (what == 2) tvt_debug_hang = 1;
	if (what == 3) tvt_debug_hang = 2;
}

#else

void tvt_crash_install(void* dir) {}
void tvt_crash_set_context(void* text) {}
void tvt_crash_main_beat(void) {}
void tvt_crash_ai_enter(int playerID, int eventID, void* luaState) {}
void tvt_crash_ai_leave(int playerID) {}
void tvt_crash_start_watchdog(int seconds) {}
void tvt_crash_debug(int what) {}
void tvt_crash_set_quiet(int quiet) {}

#endif
