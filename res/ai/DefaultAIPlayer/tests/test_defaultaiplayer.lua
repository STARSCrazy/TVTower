-- Tests for DefaultAIPlayer.lua

LoadAIModule("DefaultAIPlayer")


local function newRequisition(name, reason, isActual)
	return {
		name = name,
		reason = reason,
		CheckActuality = function(self) return isActual end
	}
end


local function newPlayer(requisitions)
	return LuaTest.NewInstance(DefaultAIPlayer, { Requisitions = requisitions, LogLevel = LOG_OFF })
end


function Test_CleanUpRemovesOnlyInvalid()
	TVT.GetDay = function() return 5 end
	local validA = newRequisition("validA", nil, true)
	local staleA = newRequisition("staleA", nil, false)
	local validB = newRequisition("validB", nil, true)
	local staleB = newRequisition("staleB", nil, false)
	local player = newPlayer({ staleA, validA, staleB, validB })

	player:CleanUp()

	LuaTest.AssertEquals(2, #player.Requisitions, "requisitions left")
	LuaTest.AssertEquals("validA", player.Requisitions[1].name, "first requisition left")
	LuaTest.AssertEquals("validB", player.Requisitions[2].name, "second requisition left")
end


function Test_RemoveRequisitionByReason()
	local keep = newRequisition("keep", "other", true)
	local dropA = newRequisition("dropA", "reason", true)
	local dropB = newRequisition("dropB", "reason", true)
	local player = newPlayer({ dropA, keep, dropB })

	player:RemoveRequisitionByReason("reason")

	LuaTest.AssertEquals(1, #player.Requisitions, "requisitions left")
	LuaTest.AssertEquals("keep", player.Requisitions[1].name, "requisition left")
end
