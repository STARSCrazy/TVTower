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
 * Both reports list "TVTower.exe+0x..." addresses: the crash site and,
 * per stalled/crashed thread, return address candidates found on its
 * stack. tools/aibench/symbolize.py turns them into BlitzMax function and
 * source line with addr2line against the matching exe built with -gdb
 * (the report names the exe's link time stamp to check the match).
 *
 * dbghelp.dll is loaded only when a report is written. No admin rights
 * needed; nothing changes while nothing crashes.
 *
 * Times are 32-bit GetTickCount() values (atomic reads on x86), compared as
 * signed differences: wrap-safe, and a start written after "now" was read
 * gives a negative age instead of a huge one.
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
static volatile DWORD tvt_ai_start[TVT_MAX_AI];
static lua_State* volatile tvt_ai_lua[TVT_MAX_AI];
static volatile DWORD tvt_ai_thread[TVT_MAX_AI];
static __thread int tvt_current_ai = 0;

/* per AI update thread (TAiBase.UpdateThread, every loop): last loop tick,
   thread, event queue length, next event id, flags (1 active, 2 started) */
static volatile DWORD tvt_ai_loop_beat[TVT_MAX_AI];
static volatile LONG tvt_ai_loop_set[TVT_MAX_AI];
static volatile DWORD tvt_ai_loop_thread[TVT_MAX_AI];
static volatile LONG tvt_ai_queue[TVT_MAX_AI];
static volatile LONG tvt_ai_next[TVT_MAX_AI];
static volatile LONG tvt_ai_flags[TVT_MAX_AI];
static volatile LONG tvt_ai_loop_stall = 0;
/* the main loop waiting for an AI's queue (DEV_SYNC_AI_ON_TIME): player
   (0 = not waiting), since, its queue length seen by the main loop */
static volatile LONG tvt_wait_ai = 0;
static volatile DWORD tvt_wait_start = 0;
static volatile LONG tvt_wait_queue = 0;

static volatile DWORD tvt_main_beat = 0;
static volatile LONG tvt_main_beat_set = 0;
static DWORD tvt_main_thread = 0;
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


/* milliseconds since a tick, negative if it lies in the future */
static LONG tvt_age(DWORD now, DWORD then) {
	return (LONG)(now - then);
}


/* link time stamp and preferred base of the exe (to match it for symbols) */
static void tvt_write_exe_info(FILE* out) {
	char path[MAX_PATH] = "?";
	unsigned char* base = (unsigned char*)GetModuleHandleA(NULL);
	GetModuleFileNameA(NULL, path, MAX_PATH);
	IMAGE_NT_HEADERS* nt = (IMAGE_NT_HEADERS*)(base + ((IMAGE_DOS_HEADER*)base)->e_lfanew);
	fprintf(out, "exe: %s, loaded at %p, preferred base 0x%lX, link stamp 0x%08lX\n", path, base,
		(unsigned long)nt->OptionalHeader.ImageBase, (unsigned long)nt->FileHeader.TimeDateStamp);
}


/* code range of the exe (executable sections) */
static void tvt_exe_code(unsigned char** start, unsigned char** end) {
	unsigned char* base = (unsigned char*)GetModuleHandleA(NULL);
	IMAGE_NT_HEADERS* nt = (IMAGE_NT_HEADERS*)(base + ((IMAGE_DOS_HEADER*)base)->e_lfanew);
	IMAGE_SECTION_HEADER* section = IMAGE_FIRST_SECTION(nt);
	int i;
	*start = *end = NULL;
	for (i = 0; i < nt->FileHeader.NumberOfSections; i++, section++) {
		if (section->Characteristics & IMAGE_SCN_MEM_EXECUTE) {
			unsigned char* a = base + section->VirtualAddress;
			unsigned char* b = a + section->Misc.VirtualSize;
			if (!*start || a < *start) *start = a;
			if (b > *end) *end = b;
		}
	}
}


/* instruction pointer plus values on the stack that point into the exe's
   code (return address candidates, innermost first; may contain stale
   values - symbolize.py marks the plausible call sites) */
static void tvt_write_stack(FILE* out, const char* title, CONTEXT* context) {
	unsigned char *codeStart, *codeEnd;
	tvt_exe_code(&codeStart, &codeEnd);
	unsigned char* base = (unsigned char*)GetModuleHandleA(NULL);
#if defined(_M_X64) || defined(__x86_64__)
	DWORD_PTR ip = context->Rip, sp = context->Rsp;
#else
	DWORD_PTR ip = context->Eip, sp = context->Esp;
#endif
	fprintf(out, "\nstack %s:\n", title);
	if ((unsigned char*)ip >= codeStart && (unsigned char*)ip < codeEnd)
		fprintf(out, "  ip   TVTower.exe+0x%lX\n", (unsigned long)((unsigned char*)ip - base));
	else
		fprintf(out, "  ip   %p (outside TVTower.exe)\n", (void*)ip);

	MEMORY_BASIC_INFORMATION info;
	if (!sp || !VirtualQuery((void*)sp, &info, sizeof(info))) return;
	DWORD_PTR* p = (DWORD_PTR*)sp;
	DWORD_PTR* end = (DWORD_PTR*)((unsigned char*)info.BaseAddress + info.RegionSize);
	int found = 0;
	for (; p < end && found < 48; p++) {
		unsigned char* value = (unsigned char*)*p;
		if (value >= codeStart && value < codeEnd) {
			fprintf(out, "  ret? TVTower.exe+0x%lX\n", (unsigned long)(value - base));
			found++;
		}
	}
}


/* stack of another thread (watchdog): suspend it and read its context */
static void tvt_write_thread_stack(FILE* out, const char* title, DWORD threadID) {
	HANDLE thread = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, threadID);
	if (!thread) return;
	if (SuspendThread(thread) != (DWORD)-1) {
		CONTEXT context;
		memset(&context, 0, sizeof(context));
		context.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER;
		if (GetThreadContext(thread, &context)) tvt_write_stack(out, title, &context);
		ResumeThread(thread);
	}
	CloseHandle(thread);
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


static void tvt_write_ai_states(FILE* out, DWORD now) {
	int i;
	for (i = 0; i < TVT_MAX_AI; i++) {
		if (tvt_ai_busy[i]) {
			fprintf(out, "AI player %d: in event %ld for %ld ms (thread %lu)%s%s\n", i + 1, tvt_ai_event[i],
				tvt_age(now, tvt_ai_start[i]), (unsigned long)tvt_ai_thread[i],
				tvt_lua_where[i][0] ? ", Lua at " : "", tvt_lua_where[i]);
		} else {
			fprintf(out, "AI player %d: idle\n", i + 1);
		}
		if (tvt_ai_loop_set[i]) {
			fprintf(out, "  update thread %lu: last loop %ld ms ago, queue %ld (next event %ld), active %ld, started %ld\n",
				(unsigned long)tvt_ai_loop_thread[i], tvt_age(now, tvt_ai_loop_beat[i]) > 0 ? tvt_age(now, tvt_ai_loop_beat[i]) : 0, tvt_ai_queue[i], tvt_ai_next[i],
				tvt_ai_flags[i] & 1, (tvt_ai_flags[i] >> 1) & 1);
		}
	}
	if (tvt_wait_ai) {
		fprintf(out, "main loop waits for the event queue of AI player %ld since %ld ms (queue %ld, DEV_SYNC_AI_ON_TIME)\n",
			tvt_wait_ai, tvt_age(now, tvt_wait_start), tvt_wait_queue);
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
		tvt_write_ai_states(out, GetTickCount());
		tvt_write_exe_info(out);
		fprintf(out, "dump: crash-%s.dmp\n", stamp);
		tvt_write_stack(out, "of the crashing thread", info->ContextRecord);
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
	int i;

	/* ask hung Lua states where they are (only answers if Lua code runs) */
	for (i = 0; i < TVT_MAX_AI; i++) {
		if (tvt_ai_busy[i] && tvt_ai_lua[i]) lua_sethook(tvt_ai_lua[i], tvt_lua_hook, LUA_MASKCOUNT, 1);
	}
	Sleep(500);
	DWORD now = GetTickCount();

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
		else fprintf(out, "stalled: %s, no heartbeat for %ld ms (limit %ld s)\n", what, tvt_age(now, tvt_main_beat), tvt_watchdog_seconds);
		/* the main loop waits for busy AIs (DEV_SYNC_AI_ON_TIME) */
		for (i = 0; i < TVT_MAX_AI; i++) {
			if (!ai && tvt_ai_busy[i] && tvt_age(now, tvt_ai_start[i]) > 5000)
				fprintf(out, "probable cause: AI player %d busy in one event for %ld ms\n", i + 1, tvt_age(now, tvt_ai_start[i]));
		}
		/* the main loop waits for a queue that is not worked off */
		if (!ai && tvt_wait_ai >= 1 && tvt_wait_ai <= TVT_MAX_AI && tvt_age(now, tvt_wait_start) > 5000) {
			int w = tvt_wait_ai - 1;
			if (!tvt_ai_loop_set[w])
				fprintf(out, "probable cause: AI player %d has no update thread loop (thread never ran or not started)\n", w + 1);
			else if (tvt_age(now, tvt_ai_loop_beat[w]) > 5000)
				fprintf(out, "probable cause: update thread of AI player %d stopped looping %ld ms ago%s\n", w + 1,
					tvt_age(now, tvt_ai_loop_beat[w]), tvt_ai_busy[w] ? " (inside an event)" : " (outside an event: thread ended, or blocked, see its stack)");
			else
				fprintf(out, "probable cause: update thread of AI player %d loops but does not take its %ld events (active %ld, started %ld)\n",
					w + 1, tvt_ai_queue[w], tvt_ai_flags[w] & 1, (tvt_ai_flags[w] >> 1) & 1);
		}
		fprintf(out, "game: %s\n", tvt_context);
		tvt_write_ai_states(out, now);
		fprintf(out, "(\"Lua at\" is only known when the AI hangs inside Lua code)\n");
		tvt_write_exe_info(out);
		fprintf(out, "dump: hang-%s.dmp, exit code 0x%08X\n", stamp, TVT_HANG_EXIT_CODE);
		if (tvt_main_thread) tvt_write_thread_stack(out, "of the main thread", tvt_main_thread);
		for (i = 0; i < TVT_MAX_AI; i++) {
			char title[64];
			if (tvt_ai_busy[i]) {
				_snprintf(title, sizeof(title), "of AI player %d", i + 1);
				title[sizeof(title) - 1] = 0;
				tvt_write_thread_stack(out, title, tvt_ai_thread[i]);
			}
			/* the update thread too when it is not the busy one (stalled
			   outside an event, e.g. waiting for a mutex) */
			if (tvt_ai_loop_set[i] && !(tvt_ai_busy[i] && tvt_ai_thread[i] == tvt_ai_loop_thread[i])) {
				_snprintf(title, sizeof(title), "of the update thread of AI player %d", i + 1);
				title[sizeof(title) - 1] = 0;
				tvt_write_thread_stack(out, title, tvt_ai_loop_thread[i]);
			}
		}
		tvt_write_log_tail(out, 50);
		fclose(out);
	}
	TerminateProcess(GetCurrentProcess(), TVT_HANG_EXIT_CODE);
}


static DWORD WINAPI tvt_watchdog(LPVOID unused) {
	for (;;) {
		Sleep(1000);
		LONG limit = tvt_watchdog_seconds * 1000;
		DWORD now = GetTickCount();
		int i;
		if (limit <= 0) continue;
		for (i = 0; i < TVT_MAX_AI; i++) {
			/* busy is set after the start time (interlocked = barrier) */
			if (tvt_ai_busy[i] && tvt_age(now, tvt_ai_start[i]) > limit) tvt_report_hang("AI", i + 1);
		}
		if (tvt_main_beat_set && tvt_age(now, tvt_main_beat) > limit) tvt_report_hang("main loop", 0);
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
	tvt_main_thread = GetCurrentThreadId();
	tvt_previous_filter = SetUnhandledExceptionFilter(tvt_crash_filter);
}


void tvt_crash_set_context(BBString* text) {
	char* utf8 = (char*)bbStringToUTF8String(text);
	_snprintf(tvt_context, sizeof(tvt_context), "%s", utf8);
	tvt_context[sizeof(tvt_context) - 1] = 0;
	bbMemFree(utf8);
}


void tvt_crash_main_beat(void) {
	tvt_main_beat = GetTickCount();
	if (tvt_debug_hang == 1) { for (;;) Sleep(100); }
}


void tvt_crash_ai_enter(int playerID, int eventID, void* luaState) {
	if (playerID < 1 || playerID > TVT_MAX_AI) return;
	int i = playerID - 1;
	tvt_current_ai = playerID;
	tvt_ai_event[i] = eventID;
	tvt_ai_lua[i] = (lua_State*)luaState;
	tvt_ai_thread[i] = GetCurrentThreadId();
	tvt_ai_start[i] = GetTickCount();
	InterlockedExchange(&tvt_ai_busy[i], 1);
	if (tvt_debug_hang == 2 && InterlockedCompareExchange(&tvt_debug_hang, 0, 2) == 2) { for (;;) Sleep(100); }
}


void tvt_crash_ai_leave(int playerID) {
	if (playerID < 1 || playerID > TVT_MAX_AI) return;
	InterlockedExchange(&tvt_ai_busy[playerID - 1], 0);
	tvt_current_ai = 0;
}


void tvt_crash_ai_loop(int playerID, int queue, int nextEvent, int flags) {
	if (playerID < 1 || playerID > TVT_MAX_AI) return;
	int i = playerID - 1;
	tvt_ai_loop_thread[i] = GetCurrentThreadId();
	tvt_ai_queue[i] = queue;
	tvt_ai_next[i] = nextEvent;
	tvt_ai_flags[i] = flags;
	tvt_ai_loop_beat[i] = GetTickCount();
	InterlockedExchange(&tvt_ai_loop_set[i], 1);
	if (tvt_ai_loop_stall && queue > 0 && InterlockedCompareExchange(&tvt_ai_loop_stall, 0, 1) == 1) { for (;;) Sleep(100); }
}


void tvt_crash_main_waits(int playerID, int queue) {
	if (playerID != tvt_wait_ai) tvt_wait_start = GetTickCount();
	tvt_wait_queue = queue;
	InterlockedExchange(&tvt_wait_ai, playerID);
}


void tvt_crash_start_watchdog(int seconds) {
	static volatile LONG started = 0;
	tvt_watchdog_seconds = seconds;
	tvt_main_beat = GetTickCount();
	InterlockedExchange(&tvt_main_beat_set, 1);
	if (!InterlockedExchange(&started, 1)) CreateThread(NULL, 0, tvt_watchdog, NULL, 0, NULL);
}


void tvt_crash_set_quiet(int quiet) {
	tvt_quiet = quiet;
}


/* bench tests only: 1 = crash now, 2 = hang the main loop, 3 = hang the
   next AI event, 4 = stall the next AI update loop that has a queue */
void tvt_crash_debug(int what) {
	if (what == 1) { volatile int* p = NULL; *p = 42; }
	if (what == 2) tvt_debug_hang = 1;
	if (what == 3) tvt_debug_hang = 2;
	if (what == 4) InterlockedExchange(&tvt_ai_loop_stall, 1);
}

#else

void tvt_crash_install(void* dir) {}
void tvt_crash_set_context(void* text) {}
void tvt_crash_main_beat(void) {}
void tvt_crash_ai_enter(int playerID, int eventID, void* luaState) {}
void tvt_crash_ai_leave(int playerID) {}
void tvt_crash_ai_loop(int playerID, int queue, int nextEvent, int flags) {}
void tvt_crash_main_waits(int playerID, int queue) {}
void tvt_crash_start_watchdog(int seconds) {}
void tvt_crash_debug(int what) {}
void tvt_crash_set_quiet(int quiet) {}

#endif
