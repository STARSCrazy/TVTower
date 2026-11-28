-- File: TestRunner.lua
-- Test harness for the Lua AI unit tests.
--
-- Loaded by unittests/test_luaai.bmx into a fresh TLuaEngine (the same
-- binding the game uses) once per test file. The host sets
-- CURRENT_WORKING_DIR to the DefaultAIPlayer directory before loading this
-- file, exactly as TLuaEngine.SetSourceFile() does for the real AI.
--
-- A test file (tests/test_*.lua) loads the AI modules it needs with
-- LoadAIModule("<name>") and defines global functions named Test_*.
-- Each Test_* function runs in a protected call with a fresh TVT/MY stub
-- (and an optional global Setup() run before it). A failing assert() fails
-- the test with its message.

AI_SCRIPT_DIR = CURRENT_WORKING_DIR

-- TLuaEngine leaves a metatable on nil (side effect of its fenv setup), so
-- in the game indexing nil only logs an engine error and yields nil.
-- Tests use plain Lua semantics: indexing nil raises an error.
debug.setmetatable(nil, nil)

LuaTest = {}


-- minimal stand-in for the engine's TVT object (TLuaFunctions).
-- Only what loading the modules and logging needs; tests add the
-- functions they use, e.g. TVT.GetDay = function() return 3 end
function LuaTest.NewTVTStub()
	local tvt = {}
	tvt.ME = 1
	tvt.RESULT_OK = 1
	tvt.RESULT_FAILED = 0
	tvt.Constants = {}
	tvt.Rules = {}
	tvt.addToLog = function(message) end
	tvt.PrintOut = function(message) end
	tvt.GetMillisecsString = function() return "0" end
	return tvt
end


-- minimal stand-in for the engine's MY object (the player)
function LuaTest.NewMYStub()
	local my = {}
	my.RemoveAIData = function(self, key) end
	my.SetAIData = function(self, key, value) end
	my.GetAIData = function(self, key) return nil end
	return my
end


function LuaTest.ResetStubs()
	TVT = LuaTest.NewTVTStub()
	MY = LuaTest.NewMYStub()
	globalPlayer = nil
end


-- creates an object of an AI class without running its constructor
-- (constructors often query the engine)
function LuaTest.NewInstance(class, fields)
	return setmetatable(fields or {}, class)
end


function LuaTest.AssertEquals(expected, actual, message)
	if expected ~= actual then
		error((message or "values differ") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
	end
end


function LuaTest.AssertNear(expected, actual, delta, message)
	if type(actual) ~= "number" or math.abs(expected - actual) > delta then
		error((message or "values differ") .. ": expected " .. tostring(expected) .. " (+-" .. tostring(delta) .. "), got " .. tostring(actual), 2)
	end
end


-- load a DefaultAIPlayer module (file name without ".lua")
function LoadAIModule(name)
	dofile(AI_SCRIPT_DIR .. "/" .. name .. ".lua")
end


-- error handler: keep the message, add the test file line if the error
-- was raised elsewhere (e.g. inside an AI module)
local function describeError(err)
	local message = tostring(err)
	local level = 2
	while true do
		local info = debug.getinfo(level, "Sl")
		if not info then break end
		if info.currentline and info.currentline > 0 and string.find(info.short_src, "test_", 1, true) then
			local location = info.short_src .. ":" .. info.currentline .. ":"
			if string.find(message, location, 1, true) then return message end
			local file = string.match(info.short_src, "([^/\\]+)$") or info.short_src
			return message .. " [" .. file .. ":" .. info.currentline .. "]"
		end
		level = level + 1
	end
	return message
end


local function escapeLine(text)
	return (string.gsub(string.gsub(tostring(text), "\r", ""), "\n", "\\n"))
end


-- Runs all Test_* functions of a test file.
-- Returns one line per test: "PASS<TAB>name" or "FAIL<TAB>name<TAB>message",
-- or a single "LOAD<TAB>message" line if the file could not be loaded.
function LuaTest_RunFile(path)
	LuaTest.ResetStubs()
	local loaded, loadError = xpcall(function() dofile(path) end, describeError)
	if not loaded then
		return "LOAD\t" .. escapeLine(loadError)
	end

	local names = {}
	for name, value in pairs(_G) do
		if type(value) == "function" and string.sub(name, 1, 5) == "Test_" then
			table.insert(names, name)
		end
	end
	table.sort(names)

	local lines = {}
	for _, name in ipairs(names) do
		LuaTest.ResetStubs()
		local ok, err = xpcall(function()
			if type(Setup) == "function" then Setup() end
			_G[name]()
		end, describeError)
		if ok then
			table.insert(lines, "PASS\t" .. name)
		else
			table.insert(lines, "FAIL\t" .. name .. "\t" .. escapeLine(err))
		end
	end
	return table.concat(lines, "\n")
end


-- the CommonAI helpers every module builds on
LuaTest.ResetStubs()
dofile(AI_SCRIPT_DIR .. "/../CommonAI/AIEngine.lua")
