-- Tests for TaskAdAgency.lua

LoadAIModule("TaskAdAgency")

local TARGETGROUP_TEENAGERS = 2


local function newAudience(total, perTargetGroup)
	return {
		-- like TAudience.GetTotalValue: target group <= 0 (or nil) = all
		GetTotalValue = function(targetGroup)
			if targetGroup == nil or targetGroup <= 0 then return total end
			return perTargetGroup[targetGroup] or 0
		end
	}
end


local function newJob(audienceYesterday)
	TVT.GetDay = function() return 5 end
	local hourlyAudience = {}
	-- key = day * 100 + hour
	hourlyAudience[tostring(4 * 100 + 20)] = { Audience = audienceYesterday }
	local player = { Stats = { BroadcastStatistics = { hourlyProgrammeAudience = hourlyAudience } } }
	return LuaTest.NewInstance(SignContracts, { player = player, ownedContracts = {}, LogLevel = LOG_OFF })
end


-- a target group contract counts as achieved only if that group was reached
function Test_AnalyzeGoodContractUsesTargetGroup()
	local contract = {
		GetLimitedToTargetGroup = function() return TARGETGROUP_TEENAGERS end,
		-- min audience within the target group (what the engine checks)
		GetMinAudience = function(playerID) return 9000 end,
	}
	local totalMinAudience = 90000

	-- total audience easily reached, teenagers not
	local missedGroup = newJob(newAudience(100000, { [TARGETGROUP_TEENAGERS] = 5000 }))
	local achieved = missedGroup:AnalyzeGoodContract(contract, totalMinAudience)
	LuaTest.AssertEquals(0, achieved, "teenagers missed")

	-- teenagers reached
	local reachedGroup = newJob(newAudience(100000, { [TARGETGROUP_TEENAGERS] = 10000 }))
	achieved = reachedGroup:AnalyzeGoodContract(contract, totalMinAudience)
	LuaTest.AssertEquals(1, achieved, "teenagers reached")
end
