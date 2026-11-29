-- Tests for the game knowledge of AIEvaluate.lua (topicality cut by the
-- quote, audience flow, trailers, head-to-head, niche, experience) and the
-- skill gating in AIProfile.lua

LoadAIModule("AIProfile")
LoadAIModule("AIEvaluate")


local function near(a, b, eps)
	return math.abs(a - b) <= (eps or 0.01)
end


local function newEnv(fields)
	local env = {
		me = 1,
		memory = {},
		phase = "mid",
		moneyPerViewer = 0.1,
		receivers = 10000000,
		defaultStrength = function(hour) return 0.2 end,
		potentialShare = function(day, hour) return 0.3 end,
		getPastShare = function(playerID, day, hour) return -1 end,
		blocks = function(licence) return licence.blocks or 1 end,
		topicalityLoss = function(licence, cut) return (licence.loss or 0) * (cut or AIEvaluate.TOPICALITY_CUT) / AIEvaluate.TOPICALITY_CUT end,
		predict = function(licence, day, hour, prev, prevNews, opponents)
			local audience = (licence.attraction[hour] or 0) * 3000000
			-- audience flow: a strong predecessor brings viewers along
			if prev ~= nil and prev.attraction ~= nil then audience = audience * (1 + prev.attraction) end
			return audience, nil
		end
	}
	for k, v in pairs(fields or {}) do env[k] = v end
	return env
end


-- engine values (TProgrammeData.CutTopicality): the cut grows with the quote
function Test_TopicalityKeepFollowsQuote()
	assert(near(AIEvaluate.TopicalityKeep(0.005, 1), 0.67, 0.03), "0.5 %: " .. AIEvaluate.TopicalityKeep(0.005, 1))
	assert(near(AIEvaluate.TopicalityKeep(0.05, 1), 0.27, 0.03), "5 %: " .. AIEvaluate.TopicalityKeep(0.05, 1))
	LuaTest.AssertEquals(0, AIEvaluate.TopicalityKeep(0.3, 1), "30 % keeps nothing")
	assert(AIEvaluate.TopicalityKeep(0.02, 1.3) < AIEvaluate.TopicalityKeep(0.02, 1), "higher wear-off keeps less")
	-- without the knowledge: the fixed cut
	LuaTest.AssertEquals(1 - AIEvaluate.TOPICALITY_CUT, AIEvaluate.TopicalityKeepFor({}, {}, 0.2), "fixed cut")
	-- wear-off of genre and flags
	assert(near(AIEvaluate.WearoffModifier(200, 1 + 16), 1.15 * 1.25 * 1.10), "show x live x trash")
	LuaTest.AssertEquals(1, AIEvaluate.WearoffModifier(1, 0), "action, no flags")
end


-- a high quote costs more topicality: the value with the quote cut is
-- lower than with the fixed cut
function Test_QuoteCutLowersPrimeValue()
	local licence = { Id = 1, attraction = { [20] = 0.5 }, loss = 100000 }
	local fixed = AIEvaluate.ProgrammeValue(newEnv(), licence, 3, 20, nil, AIPersonality(), AISkill())
	local cut = AIEvaluate.ProgrammeValue(newEnv({ quoteCut = true }), licence, 3, 20, nil, AIPersonality(), AISkill())
	assert(cut < fixed, "quote cut " .. cut .. " not below fixed " .. fixed)
end


-- flow: the planned predecessor raises the value of a slot
function Test_FlowBonus()
	local licence = { Id = 1, attraction = { [21] = 0.3 } }
	local env = newEnv()
	local alone = AIEvaluate.ProgrammeValue(env, licence, 3, 21, nil, AIPersonality(), AISkill())
	local after = AIEvaluate.ProgrammeValue(env, licence, 3, 21, { attraction = 0.4, flowKey = "x" }, AIPersonality(), AISkill())
	assert(after > alone, "flow " .. after .. " not above " .. alone)
end


-- trailers: diminishing per trailer, decaying until the broadcast,
-- capped at the mod maximum
function Test_TrailerValue()
	local first = AIEvaluate.TrailerGain(0.1, 0, 0, 0)
	assert(near(first, 0.5 * 0.225, 0.001), "first trailer " .. first)
	assert(AIEvaluate.TrailerGain(0.1, 3, 0, 0) < first, "later trailers add less")
	assert(AIEvaluate.TrailerGain(0.1, 0, 0, 48) < first, "decays until the broadcast")
	LuaTest.AssertEquals(0, AIEvaluate.TrailerGain(0.1, 0, 1, 0), "mod at the maximum")

	local near_ = { audience = 2000000, airedBefore = 0, mod = 0, hoursUntil = 5 }
	local saturated = { audience = 3000000, airedBefore = 5, mod = 0.95, hoursUntil = 5 }
	local best = AIEvaluate.BestTrailerTarget(0.05, { saturated, near_ }, 0.1)
	LuaTest.AssertEquals(near_, best, "the film the trailer still helps")
	assert(AIEvaluate.TrailerBeatsAd(1000, 500), "trailer worth twice the ad")
	assert(not AIEvaluate.TrailerBeatsAd(1000, 900), "ad worth almost as much")
end


-- head-to-head: a top film worth much more later is kept for later
function Test_HeadToHead()
	LuaTest.AssertEquals(100, AIEvaluate.HeadToHeadScore(100, { 80, 90 }), "best here")
	LuaTest.AssertEquals(50, AIEvaluate.HeadToHeadScore(100, { 200 }), "kept for later")

	local env = newEnv()
	local top = { Id = 1, attraction = { [20] = 0.30, [21] = 0.60 } }
	local fair = { Id = 2, attraction = { [20] = 0.25, [21] = 0.26 } }
	local best, _, kept = AIEvaluate.BestForSlot(env, { top, fair }, 3, 20, nil, AIPersonality(), AISkill(), math.random, { { day = 3, hour = 21 } })
	LuaTest.AssertEquals(fair, best, "20h takes the fair film")
	assert(kept, "reported as kept")
	LuaTest.AssertEquals(top, (AIEvaluate.BestForSlot(env, { top, fair }, 3, 20, nil, AIPersonality(), AISkill(), math.random)), "without the check")
end


-- niche: groups the opponents leave free count more, most for the Specialist
function Test_NicheWeighting()
	local crowding = { 0.5, 0.5, 1, 1, 1.5, 1.5, 1 }
	local nicheShares = { 0.5, 0.5, 0, 0, 0, 0, 0 }
	local crowdedShares = { 0, 0, 0, 0, 0.5, 0.5, 0 }
	local specialist = AIPersonality(); specialist.mainStyle = "Specialist"; specialist.secondaryStyle = "Trader"
	local other = AIPersonality(); other.mainStyle = "Trader"; other.secondaryStyle = "Trader"
	local s = AIEvaluate.NicheFactor(crowding, nicheShares, specialist)
	local o = AIEvaluate.NicheFactor(crowding, nicheShares, other)
	assert(s > o and o > 1, "niche: specialist " .. s .. " other " .. o)
	assert(AIEvaluate.NicheFactor(crowding, crowdedShares, specialist) < 1, "crowded groups count less")
	LuaTest.AssertEquals(1, AIEvaluate.NicheFactor(nil, nicheShares, specialist), "no profile")

	-- profile learnt from public audiences: player 2 has twice the share of group 1
	local habits = {}
	local env = { me = 1, getPastGroupAudience = function(playerID, d, h, group)
		if playerID == 2 then if group == 1 then return 200 end return 100 end
		return 100
	end }
	assert(AIEvaluate.UpdateOpponentGroups(env, habits, 3, 20), "learnt")
	local profile = habits[2].groups[21]
	assert(profile[1] > 1.3 and profile[2] < 1, "profile " .. profile[1] .. " " .. profile[2])
	LuaTest.AssertEquals(nil, habits[1], "own channel not learnt")
	local crowd = AIEvaluate.GroupCrowding({ me = 1, habits = habits }, 20)
	assert(crowd ~= nil and crowd[1] > 1, "crowding")

	-- genre habits
	for i = 1, 10 do AIEvaluate.RecordOpponentGenre(habits, 2, 21, 3) end
	assert(AIEvaluate.GenreCrowdFactor(habits, 1, 3, specialist) < 1, "crowded genre")
	assert(AIEvaluate.GenreCrowdFactor(habits, 1, 5, specialist) >= 1, "free genre")
end


-- experience: learns the error per genre and hour class, bounded, only
-- after a few observations
function Test_ExperienceCorrection()
	local experience = {}
	LuaTest.AssertEquals(1, AIEvaluate.ExperienceFactor(experience, 3, 21, 1), "nothing learnt")
	AIEvaluate.LearnExperience(experience, 3, 21, { 100 }, { 150 })
	LuaTest.AssertEquals(1, AIEvaluate.ExperienceFactor(experience, 3, 21, 1), "too few observations")
	for i = 1, 30 do AIEvaluate.LearnExperience(experience, 3, 20, { 100 }, { 150 }) end
	local f = AIEvaluate.ExperienceFactor(experience, 3, 22, 1)
	assert(f > 1.3 and f <= 1.5, "learnt " .. f)
	LuaTest.AssertEquals(1, AIEvaluate.ExperienceFactor(experience, 3, 10, 1), "other hour class")
	for i = 1, 100 do AIEvaluate.LearnExperience(experience, 4, 20, { 100 }, { 100000 }) end
	assert(AIEvaluate.ExperienceFactor(experience, 4, 20, 1) <= AIEvaluate.EXPERIENCE_MAX, "bounded")

	-- used by the prediction
	local licence = { Id = 1, attraction = { [20] = 0.3 } }
	local plain = AIEvaluate.PredictAudience(newEnv(), licence, 3, 20)
	local corrected = AIEvaluate.PredictAudience(newEnv({ experienceFactor = function() return 1.2 end }), licence, 3, 20)
	assert(near(corrected, plain * 1.2, 1), "corrected " .. corrected .. " plain " .. plain)
end


-- skill gating: hard knows the most, easy the least; old saves use the preset
function Test_SkillGating()
	local function count(level)
		local n = 0
		for _, name in ipairs(AISkill.KNOWLEDGE) do
			if AISkill.Uses(AISkill.FromLevel(level), name) then n = n + 1 end
		end
		return n
	end
	assert(count("hard") > count("normal") and count("normal") > count("easy"), "hard > normal > easy")
	local old = AISkill(); old.level = "hard"
	assert(AISkill.Uses(old, "useHeadToHead"), "old save falls back to the preset")
end
