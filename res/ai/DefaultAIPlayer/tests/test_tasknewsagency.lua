-- Tests for TaskNewsAgency.lua

-- loads all modules (TASK_* ids live in DefaultAIPlayer.lua)
LoadAIModule("DefaultAIPlayer")


-- terrorist group 0 targets the "frduban" room, group 1 the "vrduban"
-- room (TNewsAgency.GetTerroristNewsEvent)
function Test_DubanTerrorLevelsNotSwapped()
	local levels = { [0] = 3, [1] = 1 }
	TVT.ne_getTerroristAggressionLevel = function(group)
		if group == -1 then return math.max(levels[0], levels[1]) end
		return levels[group]
	end
	TVT.ne_getTerroristAggressionLevelMax = function() return 4 end

	local roomBoardTask = { FRDubanTerrorLevel = 0, VRDubanTerrorLevel = 0, RecognizedTerrorLevel = false }
	local taskList = {}
	taskList[TASK_ROOMBOARD] = roomBoardTask
	globalPlayer = { TaskList = taskList }

	local job = LuaTest.NewInstance(JobCheckEventNews, { LogLevel = LOG_OFF })
	job:Tick()

	LuaTest.AssertEquals(3, roomBoardTask.FRDubanTerrorLevel, "FR Duban level (group 0)")
	LuaTest.AssertEquals(1, roomBoardTask.VRDubanTerrorLevel, "VR Duban level (group 1)")
end
