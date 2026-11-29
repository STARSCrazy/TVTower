-- Tests for TaskSchedule.lua

LoadAIModule("TaskSchedule")


-- x-rated licences may only air 22:00-5:59 (engine: main.bmx forbids
-- them 6:00-21:59); the night level shift applies to x-rated ones only
function Test_XRatedAfter21OnlyXRated()
	for hour = 0, 23 do
		assert(not TaskSchedule.IsXRatedNightSlot(hour, 0), "non x-rated licence at hour " .. hour)
	end

	for hour = 0, 23 do
		local expected = (hour >= 22 or hour <= 3)
		LuaTest.AssertEquals(expected, TaskSchedule.IsXRatedNightSlot(hour, 1), "x-rated licence at hour " .. hour)
	end
end



-- an own engine licence as the schedule reads it; "reads" counts how
-- often all its values were read (GetGUID is asked once per reading),
-- "startChecks" how often the engine was asked for a start time
local function newEngineLicence(id, fields)
	local licence = { reads = 0, startChecks = 0, topicality = 0.8, maxTopicality = 1, quality = 0.3, timesRun = 1,
		live = 0, alwaysLive = 0, startable = 1 }
	for k, v in pairs(fields or {}) do licence[k] = v end
	licence.data = { GetBlocks = function() return 2 end, IsXRated = function() return 0 end }
	licence.GetData = function() return licence.data end
	licence.GetGUID = function() licence.reads = licence.reads + 1; return "guid" .. id end
	licence.GetTitle = function() return "licence " .. id end
	licence.GetID = function() return id end
	licence.GetReferenceID = function() return id end
	licence.GetRelativeTopicality = function() return licence.topicality / licence.maxTopicality end
	licence.GetTopicality = function() return licence.topicality end
	licence.GetMaxTopicality = function() return licence.maxTopicality end
	licence.GetQuality = function() return licence.quality end
	licence.isExceedingBroadcastLimit = function() return 0 end
	licence.GetGenre = function() return 1 end
	licence.IsAlwaysLive = function() return licence.alwaysLive end
	licence.IsLive = function() return licence.live end
	licence.GetTimesBroadcasted = function() return licence.timesRun end
	licence.GetSubLicenceCount = function() return 0 end
	licence.isNewBroadcastPossible = function() return 1 end
	licence.CanStartBroadcastAtTime = function(broadcastType, day, hour)
		licence.startChecks = licence.startChecks + 1
		return licence.startable
	end
	return licence
end


-- a schedule task over stubbed own licences; each call of the returned
-- "visit" function reads the licence list as a new visit of the task does
local function newScheduleVisit(stock)
	local day = 5
	TVT.GetDay = function() return day end
	TVT.of_getProgrammeLicenceCount = function() return #stock end
	TVT.of_getProgrammeLicenceAtIndex = function(index) return stock[index + 1] end
	TVT.Constants.ProgrammeGenre = { Animation = 3 }
	TVT.Constants.BroadcastMaterialType = { PROGRAMME = 1 }
	TVT.Rules.AreBlocksInBroadcastWindow = function() return 1 end
	local savedTools = AITools
	AITools = { GetBroadcastQualityLevel = function(self, licence, count) return 3 end }
	globalPlayer = { licencesToSell = {}, blocksCount = 10 }
	TaskSchedule.ForgetDayLicences()
	local task = LuaTest.NewInstance(TaskSchedule, { LogLevel = LOG_OFF })
	local function visit()
		task.availableProgrammes = nil
		return task:GetAllProgrammeLicences({})
	end
	local function restore()
		AITools = savedTools
		TaskSchedule.ForgetDayLicences()
	end
	return task, visit, restore, function(newDay) day = newDay end
end


-- the task reads its licence list on every visit (two dozen a day): the
-- luaLicence of an unchanged licence is kept for the day, a changed one
-- is read anew
function Test_DayLicencesKeptWhileUnchanged()
	local film, other = newEngineLicence(1), newEngineLicence(2)
	local stock = { film, other }
	local task, visit, restore, setDay = newScheduleVisit(stock)
	local first = visit()
	LuaTest.AssertEquals(2, #first, "both licences")
	local second = visit()
	LuaTest.AssertEquals(first[1], second[1], "unchanged licence: same luaLicence")
	LuaTest.AssertEquals(1, film.reads, "read once")

	-- a broadcast: topicality cut, one more run
	film.topicality = 0.55
	film.timesRun = 2
	local afterBroadcast = visit()
	assert(afterBroadcast[1] ~= first[1], "a broadcast licence must be read anew")
	LuaTest.AssertEquals(0.55, afterBroadcast[1].topicality, "new topicality")
	LuaTest.AssertEquals(2, afterBroadcast[1].timesRun, "new run count")
	LuaTest.AssertEquals(first[2], afterBroadcast[2], "the other one is kept")
	LuaTest.AssertEquals(1, other.reads, "the other one is not read again")

	-- each of the values checked alone
	for _, change in ipairs({ { "maxTopicality", 0.9 }, { "quality", 0.25 }, { "timesRun", 3 }, { "topicality", 0.5 } }) do
		local before = film.reads
		film[change[1]] = change[2]
		LuaTest.AssertEquals(change[2], visit()[1][change[1]], "new " .. change[1])
		LuaTest.AssertEquals(before + 1, film.reads, change[1] .. " changed: read anew")
	end

	-- the quality levels depend on the licence count: all are read anew
	table.insert(stock, newEngineLicence(3))
	visit()
	LuaTest.AssertEquals(2, other.reads, "new licence count: read anew")
	-- a new day (topicality refresh, popularity)
	setDay(6)
	visit()
	LuaTest.AssertEquals(3, other.reads, "new day: read anew")
	visit()
	LuaTest.AssertEquals(3, other.reads, "kept again")
	restore()
end


-- the level of a custom live production is drawn at random for every
-- list: also for a kept luaLicence
function Test_DayLicenceRandomLevelDrawnPerVisit()
	local show = newEngineLicence(1, { alwaysLive = 1, live = 1, maxTopicality = 1, topicality = 1 })
	local task, visit, restore = newScheduleVisit({ show })
	local oldRandom = math.random
	local draws = 0
	math.random = function(low, high) draws = draws + 1; return low + (draws % 2) end
	local levels = { visit()[1].qualityLevel, visit()[1].qualityLevel, visit()[1].qualityLevel }
	math.random = oldRandom
	LuaTest.AssertEquals(3, draws, "one draw per visit")
	LuaTest.AssertEquals("5,4,5", table.concat(levels, ","), "the level follows the draw")
	LuaTest.AssertEquals(1, show.reads, "the licence itself is read once")
	restore()
end


-- whether a licence may start at a time is asked for the same slots again
-- and again: the answer is kept with the luaLicence (not for live
-- licences); forbidden IDs are still checked on every call
function Test_StartTimeCheckKept()
	local film = newEngineLicence(1)
	local banned = newEngineLicence(2, { startable = 0 })
	local live = newEngineLicence(3, { live = 1 })
	local task, visit, restore = newScheduleVisit({ film, banned, live })
	local function ids(list)
		local result = {}
		for _, luaLicence in ipairs(list) do table.insert(result, luaLicence.Id) end
		return table.concat(result, ",")
	end
	LuaTest.AssertEquals("1,3", ids(task:FilterProgrammeLicencesByBroadcastableState(visit(), 5, 20, {})), "startable licences")
	LuaTest.AssertEquals("1,3", ids(task:FilterProgrammeLicencesByBroadcastableState(visit(), 5, 20, {})), "same on the next visit")
	LuaTest.AssertEquals(1, film.startChecks, "asked once")
	LuaTest.AssertEquals(1, banned.startChecks, "a refusal is kept too")
	LuaTest.AssertEquals(2, live.startChecks, "live licences are asked every time")
	LuaTest.AssertEquals("3", ids(task:FilterProgrammeLicencesByBroadcastableState(visit(), 5, 20, { 1 })), "forbidden ID left out")
	LuaTest.AssertEquals("1,3", ids(task:FilterProgrammeLicencesByBroadcastableState(visit(), 5, 20, {})), "and back without it")
	LuaTest.AssertEquals(1, film.startChecks, "still asked once")

	task:FilterProgrammeLicencesByBroadcastableState(visit(), 5, 21, {})
	task:FilterProgrammeLicencesByBroadcastableState(visit(), 6, 20, {})
	LuaTest.AssertEquals(3, film.startChecks, "another hour and another day are asked")

	-- a changed licence is read anew and asked again
	film.topicality = 0.5
	task:FilterProgrammeLicencesByBroadcastableState(visit(), 5, 20, {})
	LuaTest.AssertEquals(4, film.startChecks, "asked again after a change")
	restore()
end


-- the "contract ends before the slot" check is kept for the game minute,
-- but planning an ad changes the count: ForgetContractEnds refreshes it
-- (a stale "no" offered a finished contract as infomercial -> outage)
function Test_ContractEndsCacheRefreshedAfterAdPlanning()
	local planned = 1
	TVT.GetDay = function() return 3 end
	TVT.GetDayHour = function() return 10 end
	TVT.GetTimeGoneInMinutes = function() return 1000 end
	TVT.Constants.BroadcastMaterialType = { ADVERTISEMENT = 2, PROGRAMME = 1 }
	TVT.of_GetBroadcastMaterialProgrammedCountInTimeSpan = function() return planned end
	local contract = { GetID = function() return 7 end, GetSpotsSent = function() return 2 end, GetSpotCount = function() return 4 end }
	local task = setmetatable({}, { __index = TaskSchedule })

	assert(not task:ContractEndsBefore(contract, 3, 20), "2 sent + 1 planned of 4")
	planned = 2
	assert(not task:ContractEndsBefore(contract, 3, 20), "cached within the minute")
	TaskSchedule.ForgetContractEnds()
	assert(task:ContractEndsBefore(contract, 3, 20), "after planning an ad: 2 + 2 of 4 ends before")
end
