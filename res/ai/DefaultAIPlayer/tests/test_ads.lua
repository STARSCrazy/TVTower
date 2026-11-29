-- Tests for the value of ad contracts and their assignment to slots
-- (AIEvaluate) and the contract choice of the ad agency (TaskAdAgency)

LoadAIModule("AIProfile")
LoadAIModule("AIEvaluate")
LoadAIModule("TaskAdAgency")

local TG_TEENAGERS = 2


-- a stub ad contract (profit and penalty for all spots, as the engine)
local function newContract(fields)
	local c = {
		id = 1, profit = 30000, penalty = 30000, spots = 3, minAudience = 100000,
		targetGroup = 0, days = 3, genre = -1, flag = 0, forbiddenFlag = 0
	}
	for k, v in pairs(fields or {}) do c[k] = v end
	return {
		GetID = function() return c.id end,
		GetTitle = function() return "contract " .. c.id end,
		GetProfit = function(playerID) return c.profit end,
		GetPenalty = function(playerID) return c.penalty end,
		GetSpotCount = function() return c.spots end,
		GetMinAudience = function(playerID) return c.minAudience end,
		GetLimitedToTargetGroup = function() return c.targetGroup end,
		GetDaysToFinish = function() return c.days end,
		GetLimitedToProgrammeGenre = function() return c.genre end,
		GetLimitedToProgrammeFlag = function() return c.flag end,
		GetForbiddenProgrammeFlag = function() return c.forbiddenFlag end
	}
end


-- an ad slot with that total audience (and per target group)
local function newSlot(total, perGroup, genre, flags)
	return {
		audienceFor = function(targetGroup)
			if targetGroup == nil or targetGroup <= 0 then return total end
			return (perGroup or {})[targetGroup] or 0
		end,
		genre = genre or 1,
		flags = flags or 0
	}
end


local function slotsOf(count, total, perGroup)
	local slots = {}
	for i = 1, count do slots[i] = newSlot(total, perGroup) end
	return slots
end


local function personalityWithRisk(risk)
	local p = AIPersonality()
	p.risk = risk
	return p
end


local function newSkill(useAdAssignment)
	local skill = AISkill()
	skill.useAdAssignment = useAdAssignment
	return skill
end



-- the value per spot is the profit when the audience is safely reached,
-- minus the penalty when it is not; between the two the failure chance
-- weighs the penalty, a risky personality weighs it less
function Test_ContractValuePenaltyRisk()
	local env = { me = 1 }
	local neutral = personalityWithRisk(5)

	-- 24 slots with twice the minimum audience: no risk, penalty irrelevant
	local safe = slotsOf(24, 200000)
	local value, fail = AIEvaluate.ContractValue(env, newContract(), safe, neutral)
	LuaTest.AssertNear(0, fail, 0.0001, "safe contract cannot fail")
	LuaTest.AssertNear(10000, value, 0.01, "profit per spot")
	local highPenalty = AIEvaluate.ContractValue(env, newContract({ penalty = 90000 }), safe, neutral)
	LuaTest.AssertNear(10000, highPenalty, 0.01, "penalty does not matter when safe")

	-- the audience is never reached: the penalty is certain
	value, fail = AIEvaluate.ContractValue(env, newContract({ minAudience = 400000 }), safe, neutral)
	LuaTest.AssertNear(1, fail, 0.0001, "unreachable contract fails")
	LuaTest.AssertNear(-10000, value, 0.01, "minus the penalty per spot")

	-- only two fitting slots on one day for three spots: a real risk
	local tight = { newSlot(200000), newSlot(200000), newSlot(50000), newSlot(50000) }
	local lowRisk, tightFail = AIEvaluate.ContractValue(env, newContract({ days = 1 }), tight, neutral)
	assert(tightFail > 0 and tightFail < 1, "tight contract may fail: " .. tightFail)
	local higherRisk = AIEvaluate.ContractValue(env, newContract({ days = 1, penalty = 90000 }), tight, neutral)
	assert(higherRisk < lowRisk, "higher penalty lowers the value: " .. higherRisk .. " vs " .. lowRisk)

	-- risky personalities weigh the penalty less
	local risky = AIEvaluate.ContractValue(env, newContract({ days = 1 }), tight, personalityWithRisk(8))
	local cautious = AIEvaluate.ContractValue(env, newContract({ days = 1 }), tight, personalityWithRisk(3))
	assert(risky > lowRisk and lowRisk > cautious, "risk weighs the penalty: " .. risky .. " / " .. lowRisk .. " / " .. cautious)

	-- open spots of own contracts take slots away
	local busy = AIEvaluate.ContractValue({ me = 1, openSpots = 3 }, newContract({ days = 1 }), tight, neutral)
	assert(busy < lowRisk, "busy slots raise the risk")

	-- a genre contract only counts slots with that genre before the ad
	local genreSlots = { newSlot(200000, nil, 5), newSlot(200000, nil, 7), newSlot(200000, nil, 7) }
	local _, genreFail = AIEvaluate.ContractValue(env, newContract({ genre = 5, days = 1 }), genreSlots, neutral)
	local _, plainFail = AIEvaluate.ContractValue(env, newContract({ days = 1 }), genreSlots, neutral)
	assert(genreFail > plainFail, "genre limit counts only fitting slots")
end


-- a target group contract (higher price) is taken when the target group
-- watches enough; when it does not, it is not taken. A Specialist of that
-- group values it more.
function Test_TargetGroupContractTakenWhenFeasible()
	local env = { me = 1 }
	local p = personalityWithRisk(5)
	local plain = newContract({ id = 1, profit = 30000, minAudience = 100000 })
	local teens = newContract({ id = 2, profit = 39000, minAudience = 20000, targetGroup = TG_TEENAGERS })

	local function acceptable(contract, slots)
		local value, fail = AIEvaluate.ContractValue(env, contract, slots, p, newSkill(true))
		return AIEvaluate.OfferAcceptable({ value = value, fail = fail }, p, false, 0), value
	end

	local teensWatch = slotsOf(24, 200000, { [TG_TEENAGERS] = 30000 })
	local plainOk = acceptable(plain, teensWatch)
	local teensOk, teensValue = acceptable(teens, teensWatch)
	assert(plainOk and teensOk, "both are worth signing")
	assert(teensValue > select(2, acceptable(plain, teensWatch)), "target group contract worth more")

	local noTeens = slotsOf(24, 200000, { [TG_TEENAGERS] = 8000 })
	assert(acceptable(plain, noTeens), "plain contract stays")
	assert(not acceptable(teens, noTeens), "unreachable target group dropped")

	-- a Specialist of the group values the contract more (a weight)
	local specialist = personalityWithRisk(5)
	specialist.targetGroupWeights = { [TG_TEENAGERS] = 1.5 }
	local neutralValue = AIEvaluate.ContractValue(env, teens, teensWatch, p)
	local specialistValue = AIEvaluate.ContractValue(env, teens, teensWatch, specialist)
	assert(specialistValue > neutralValue, "specialist prefers its group: " .. specialistValue .. " vs " .. neutralValue)
	-- and the same plain contract is worth the same to both
	LuaTest.AssertNear(AIEvaluate.ContractValue(env, plain, teensWatch, p), AIEvaluate.ContractValue(env, plain, teensWatch, specialist), 0.01, "plain contract unchanged")
end


-- spots that have to run now get their slots first, the rest is placed by
-- value density (a small contract does not take the big slot a big
-- contract needs); without the skill switch each slot takes the most
-- acute contract as today
function Test_AssignMustSendFirst()
	local env = { me = 1 }
	local function entry(name, fields)
		local e = { name = name, spots = 1, profitPerSpot = 10000, minAudience = 100000, targetGroup = 0, mustSend = false, acuteness = 1 }
		for k, v in pairs(fields) do e[k] = v end
		return e
	end

	-- two slots: the well paid contract would take both, the one on its
	-- last day must get one
	local slots = { newSlot(200000), newSlot(200000) }
	local rich = entry("rich", { spots = 2, profitPerSpot = 20000 })
	local lastDay = entry("lastDay", { spots = 1, profitPerSpot = 5000, mustSend = true })
	local assignment = AIEvaluate.AssignContracts(env, { rich, lastDay }, slots, newSkill(true))
	local count = { rich = 0, lastDay = 0 }
	for i = 1, 2 do count[assignment[i].name] = count[assignment[i].name] + 1 end
	LuaTest.AssertEquals(1, count.lastDay, "must-send contract placed")
	LuaTest.AssertEquals(1, count.rich, "rest for the well paid contract")

	-- the big contract fits only the big slot, the small one fits both
	local sized = { newSlot(300000), newSlot(120000) }
	local big = entry("big", { profitPerSpot = 25000, minAudience = 250000 })
	local small = entry("small", { profitPerSpot = 30000, minAudience = 100000 })
	assignment = AIEvaluate.AssignContracts(env, { small, big }, sized, newSkill(true))
	LuaTest.AssertEquals("big", assignment[1].name, "big slot for the big contract")
	LuaTest.AssertEquals("small", assignment[2].name, "small contract in the small slot")

	-- a contract is placed only where it fits (genre, deadline)
	local onlySecond = entry("onlySecond", { fits = function(i) return i == 2 end, mustSend = true })
	assignment = AIEvaluate.AssignContracts(env, { onlySecond }, slots, newSkill(true))
	LuaTest.AssertEquals(nil, assignment[1], "does not fit slot 1")
	LuaTest.AssertEquals("onlySecond", assignment[2].name, "fits slot 2")

	-- no more spots than the contract has, never above the audience
	local tooBig = entry("tooBig", { minAudience = 500000, mustSend = true })
	assignment = AIEvaluate.AssignContracts(env, { tooBig, entry("one", {}) }, slots, newSkill(true))
	local placed = 0
	for i = 1, 2 do if assignment[i] ~= nil then placed = placed + 1; LuaTest.AssertEquals("one", assignment[i].name, "only the reachable contract") end end
	LuaTest.AssertEquals(1, placed, "one spot placed")

	-- skill switch off: slot by slot the most acute contract (as today)
	local acute = entry("acute", { spots = 2, profitPerSpot = 1000, acuteness = 3 })
	local calm = entry("calm", { spots = 2, profitPerSpot = 50000, acuteness = 1, mustSend = true })
	assignment = AIEvaluate.AssignContracts(env, { calm, acute }, slots, newSkill(false))
	LuaTest.AssertEquals("acute", assignment[1].name, "acuteness order, slot 1")
	LuaTest.AssertEquals("acute", assignment[2].name, "acuteness order, slot 2")
end


-- infomercials cost image: a profile caring for image values them less
function Test_InfomercialValueImageCost()
	local growth = AIProfile.MakePersonality("Growth", "Expander", function(m, n) if m == nil then return 0.5 end return m end)
	local image = AIProfile.MakePersonality("Image", "Producer", function(m, n) if m == nil then return 0.5 end return m end)
	local money = 100000 * 0.05
	local growthValue = AIEvaluate.InfomercialValue({ phase = "mid" }, 100000, 0.05, 2, growth)
	local imageValue = AIEvaluate.InfomercialValue({ phase = "mid" }, 100000, 0.05, 2, image)
	assert(growthValue < money, "image cost counted")
	assert(growthValue > imageValue, "growth accepts infomercials more: " .. growthValue .. " vs " .. imageValue)
end


-- an infomercial is weighed against programme + ads in every hour it
-- occupies: in the classic evening window the alternatives are worth
-- much more, at night in 24h mode a weak filler loses to it, and a long
-- infomercial reaching into prime time pays for the prime hours
function Test_InfomercialValueAgainstSlots()
	local env = { phase = "mid" }
	local p = AIPersonality()
	local revenue = 0.1
	local adMoneyPerViewer = 0.05
	local function slots(hours, infomercialAudience, programmeAudience)
		local list = {}
		for _, hour in ipairs(hours) do
			table.insert(list, { hour = hour, audience = infomercialAudience[hour] or infomercialAudience.default, alternative = (programmeAudience[hour] or programmeAudience.default) * adMoneyPerViewer })
		end
		return list
	end

	-- classic window: a 3-block infomercial against programmes with ads
	local classic = slots({ 20, 21, 22 }, { default = 80000 }, { default = 500000 })
	assert(AIEvaluate.InfomercialGain(env, classic, revenue, p) < 0, "classic window: programme + ads win")

	-- 24h night: a short infomercial against a weak filler
	local night = slots({ 3 }, { default = 30000 }, { default = 10000 })
	assert(AIEvaluate.InfomercialGain(env, night, revenue, p) > 0, "night: infomercial beats the weak filler")

	-- a long infomercial: fine at night, not when it blocks prime time
	local nightAudience = { default = 30000 }
	local fillers = { default = 10000, [19] = 600000, [20] = 800000 }
	assert(AIEvaluate.InfomercialGain(env, slots({ 1, 2, 3, 4 }, nightAudience, fillers), revenue, p) > 0, "long one at night")
	assert(AIEvaluate.InfomercialGain(env, slots({ 17, 18, 19, 20 }, nightAudience, fillers), revenue, p) < 0, "long one blocking prime time loses")
end
