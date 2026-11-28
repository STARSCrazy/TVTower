'Runs the Lua unit tests of the default AI (res/ai/DefaultAIPlayer/tests).
'
'Every tests/test_*.lua file is loaded into its own TLuaEngine (the binding
'the game uses) together with tests/TestRunner.lua, which loads the CommonAI
'helpers and a stub TVT object. All global Lua functions named Test_* are
'run; a failing Lua assert fails this test with the assert message.
'New Lua tests only need a new tests/test_*.lua file.
Type TLuaAITest Extends TTest
	Const AI_DIR:String = "res/ai/DefaultAIPlayer"
	Const TEST_DIR:String = AI_DIR + "/tests"
	Const RUNNER_FILE:String = TEST_DIR + "/TestRunner.lua"


	Method TestLuaAIScripts() { test }
		Local files:String[] = FindTestFiles()
		assertTrue(files.length > 0, "no Lua test files (test_*.lua) found in " + TEST_DIR)

		Local runCount:Int
		Local failures:String[]
		For Local file:String = EachIn files
			Local lines:String[] = RunTestFile(TEST_DIR + "/" + file).Split("~n")
			For Local line:String = EachIn lines
				If line = "" Then Continue
				Local parts:String[] = line.Split("~t")
				Select parts[0]
					Case "PASS"
						runCount :+ 1
					Case "FAIL"
						runCount :+ 1
						failures :+ [file + " " + parts[1] + ": " + Unescape(parts, 2)]
					Default
						failures :+ [file + ": " + Unescape(parts, 1)]
				End Select
			Next
		Next

		Print "~nLua AI tests: " + runCount + " run, " + failures.length + " failed (" + files.length + " files)"
		If failures.length > 0
			fail(failures.length + " Lua AI test(s) failed:~n      " + "~n      ".Join(failures))
		EndIf
	End Method


	'fairness: no AI source may call an API that reveals hidden information
	'of other players (the quality of their programmes). The scan lives
	'here because the test Lua state has no "io" library. Lua resolves
	'engine methods case-insensitively, so the scan ignores case.
	Method TestNoHiddenApiCalls() { test }
		Local forbidden:String[] = ["getBroadcastedProgrammeQuality", "GetCurrentProgrammeQuality"]
		Local dirs:String[] = [AI_DIR, "res/ai/CommonAI"]
		Local found:String[]
		Local scanned:Int
		For Local dir:String = EachIn dirs
			For Local file:String = EachIn LoadDir(dir)
				If Not file.ToLower().EndsWith(".lua") Then Continue
				Local content:String = LoadText(dir + "/" + file).ToLower()
				scanned :+ 1
				For Local name:String = EachIn forbidden
					If content.Find(name.ToLower()) >= 0
						found :+ [dir + "/" + file + ": " + name]
					EndIf
				Next
			Next
		Next
		assertTrue(scanned > 0, "no Lua AI sources found in " + AI_DIR)
		If found.length > 0
			fail("AI sources use hidden-information APIs:~n      " + "~n      ".Join(found))
		EndIf
	End Method


	'test files sorted by name, so the run order is stable
	Function FindTestFiles:String[]()
		Local result:String[]
		For Local file:String = EachIn LoadDir(TEST_DIR)
			If file.StartsWith("test_") And file.EndsWith(".lua")
				result :+ [file]
			EndIf
		Next
		result.Sort()
		Return result
	End Function


	'runs all Test_* functions of a Lua test file in a fresh engine and
	'returns the runner's result lines (see TestRunner.lua LuaTest_RunFile)
	Function RunTestFile:String(path:String)
		Local engine:TLuaEngine = New TLuaEngine()
		TLuaEngine.AddEngine(engine)

		engine.RegisterString("LUA_TEST_FILE", path)
		engine.SetSource(..
			"CURRENT_WORKING_DIR = ~q" + AI_DIR + "~q~n" + ..
			"function LuaTest_Host()~n" + ..
			"  local ok, err = pcall(dofile, ~q" + RUNNER_FILE + "~q)~n" + ..
			"  if not ok then return 'LOAD\t' .. string.gsub(tostring(err), '\n', '\\n') end~n" + ..
			"  return LuaTest_RunFile(LUA_TEST_FILE)~n" + ..
			"end~n")
		engine.Start()
		Local result:String = String(engine.CallLuaFunction("LuaTest_Host"))

		TLuaEngine.RemoveEngine(engine)
		engine.CleanupLuaInstance()

		If result = "" Then Return "LOAD~tno result from the Lua test runner"
		Return result
	End Function


	'rejoins the message parts (a message may contain tabs) and restores
	'the newlines the runner escaped
	Function Unescape:String(parts:String[], startIndex:Int)
		If parts.length <= startIndex Then Return ""
		Return "~t".Join(parts[startIndex ..]).Replace("\n", "~n      ")
	End Function
End Type
