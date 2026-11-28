-- Tests for AIEvaluate.lua (fair audience prediction and programme value)
-- The check that no AI source calls a hidden-information API lives in the
-- BlitzMax runner (unittests/test_luaai.bmx, TestNoHiddenApiCalls): the
-- test Lua state has no "io" library to read the sources.

LoadAIModule("AIProfile")
LoadAIModule("AIEvaluate")


-- a stub licence: attraction by hour, loss in money, blocks
local function newLicence(id, attractionByHour, loss, blocks)
	return { Id = id, attraction = attractionByHour, loss = loss or 0, blocks = blocks or 1 }
end


-- an env whose audience is "attraction at that hour x potential viewers"
local function newEnv(fields)
	local env = {
		me = 1,
		memory = {},
		phase = "mid",
		moneyPerViewer = 0.1,
		defaultStrength = function(hour) return 0.2 end,
		potentialShare = function(day, hour) return 0.3 end,
		getPastShare = function(playerID, day, hour) return -1 end,
		blocks = function(licence) return licence.blocks end,
		topicalityLoss = function(licence) return licence.loss end,
		predict = function(licence, day, hour, prev, prevNews, opponents)
			local potential = 1000000
			if hour >= 18 then potential = 3000000 end
			local attraction = licence.attraction[hour] or 0
			return attraction * potential, nil
		end
	}
	for k, v in pairs(fields or {}) do env[k] = v end
	return env
end


local function newPersonality()
	return AIPersonality()
end


local function newSkill(mistakeRate)
	local skill = AISkill()
	skill.mistakeRate = mistakeRate or 0
	return skill
end


-- engine market model (TAudienceMarketCalculation), aggregated over all
-- target groups: quotes of all channels for the given attractions
local function marketShares(attractions, k)
	local product, sum = 1, 0
	for _, a in pairs(attractions) do
		product = product * (1 - k * a)
		sum = sum + a
	end
	local m = (1 - product) / sum
	local shares = {}
	for playerID, a in pairs(attractions) do shares[playerID] = a * m end
	return shares
end



-- a genre fitting the evening better than the morning (engine
-- genre x time modifier) gives a higher value in the evening
function Test_ValuePrefersFittingHour()
	local env = newEnv()
	local licence = newLicence(1, { [10] = 0.15, [20] = 0.30 }, 5000)

	local value10 = AIEvaluate.ProgrammeValue(env, licence, 3, 10, nil, newPersonality(), newSkill())
	local value20 = AIEvaluate.ProgrammeValue(env, licence, 3, 20, nil, newPersonality(), newSkill())
	assert(value20 > value10, "value at 20h (" .. value20 .. ") not above 10h (" .. value10 .. ")")

	-- and the choice between two licences follows the fitting hour
	local eveningFilm = newLicence(2, { [10] = 0.10, [20] = 0.35 })
	local morningShow = newLicence(3, { [10] = 0.20, [20] = 0.15 })
	local candidates = { eveningFilm, morningShow }
	LuaTest.AssertEquals(morningShow, (AIEvaluate.BestForSlot(env, candidates, 3, 10, nil, newPersonality(), newSkill(), math.random)), "best at 10h")
	LuaTest.AssertEquals(eveningFilm, (AIEvaluate.BestForSlot(env, candidates, 3, 20, nil, newPersonality(), newSkill(), math.random)), "best at 20h")
end


-- the topicality loss (value loss per broadcast) is part of the value:
-- same audience, higher loss -> lower value; at low-audience hours an
-- expensive licence loses against a cheap one with less audience
function Test_TopicalityLossCounts()
	local env = newEnv()
	local cheap = newLicence(1, { [10] = 0.20 }, 1000)
	local expensive = newLicence(2, { [10] = 0.20 }, 15000)
	local valueCheap = AIEvaluate.ProgrammeValue(env, cheap, 3, 10, nil, newPersonality(), newSkill())
	local valueExpensive = AIEvaluate.ProgrammeValue(env, expensive, 3, 10, nil, newPersonality(), newSkill())
	assert(valueCheap > valueExpensive, "loss ignored: " .. valueCheap .. " vs " .. valueExpensive)
	LuaTest.AssertNear(14000, valueCheap - valueExpensive, 0.01, "difference is the loss difference")

	-- top film (more audience, big loss) vs. rerun: rerun at 10h, film at 20h
	local film = newLicence(3, { [10] = 0.25, [20] = 0.30 }, 60000)
	local rerun = newLicence(4, { [10] = 0.18, [20] = 0.12 }, 2000)
	local candidates = { film, rerun }
	LuaTest.AssertEquals(rerun, (AIEvaluate.BestForSlot(env, candidates, 3, 10, nil, newPersonality(), newSkill(), math.random)), "best at 10h")
	LuaTest.AssertEquals(film, (AIEvaluate.BestForSlot(env, candidates, 3, 20, nil, newPersonality(), newSkill(), math.random)), "best at 20h")

	-- the loss of a multi-block licence is spread over its blocks
	local twoBlocks = newLicence(5, { [10] = 0.20 }, 15000, 2)
	local valueTwoBlocks = AIEvaluate.ProgrammeValue(env, twoBlocks, 3, 10, nil, newPersonality(), newSkill())
	LuaTest.AssertNear(7500, valueTwoBlocks - valueExpensive, 0.01, "loss per block")
end


function Test_MistakeRateZeroAlwaysBest()
	local env = newEnv()
	local best = newLicence(1, { [20] = 0.30 })
	local second = newLicence(2, { [20] = 0.29 })
	local third = newLicence(3, { [20] = 0.10 })
	local candidates = { third, second, best }

	-- rnd always "0": any mistake rate above 0 would take the second best
	local alwaysZero = function() return 0 end
	for i = 1, 20 do
		LuaTest.AssertEquals(best, (AIEvaluate.BestForSlot(env, candidates, 3, 20, nil, newPersonality(), newSkill(0), alwaysZero)), "mistakeRate 0")
	end

	-- with mistakes the second best is taken (never the third)
	LuaTest.AssertEquals(second, (AIEvaluate.BestForSlot(env, candidates, 3, 20, nil, newPersonality(), newSkill(0.25), alwaysZero)), "mistakeRate 0.25, rnd 0")
	local alwaysHigh = function() return 0.9 end
	LuaTest.AssertEquals(best, (AIEvaluate.BestForSlot(env, candidates, 3, 20, nil, newPersonality(), newSkill(0.25), alwaysHigh)), "mistakeRate 0.25, rnd 0.9")

	-- no candidates
	LuaTest.AssertEquals(nil, (AIEvaluate.BestForSlot(env, {}, 3, 20, nil, newPersonality(), newSkill(0), alwaysZero)), "empty list")
	-- a single candidate even with mistakes
	LuaTest.AssertEquals(third, (AIEvaluate.BestForSlot(env, { third }, 3, 20, nil, newPersonality(), newSkill(0.25), alwaysZero)), "single candidate")
end


function Test_SlotImprovementThreshold()
	assert(not AIEvaluate.IsSlotImprovement(100, 114), "14 % better must not swap")
	assert(AIEvaluate.IsSlotImprovement(100, 116), "16 % better must swap")
	assert(not AIEvaluate.IsSlotImprovement(100, 100), "equal must not swap")
	assert(not AIEvaluate.IsSlotImprovement(100, 90), "worse must not swap")
	-- negative values (loss bigger than income): improvement relative to |value|
	assert(not AIEvaluate.IsSlotImprovement(-100, -86), "-100 -> -86 is 14 %")
	assert(AIEvaluate.IsSlotImprovement(-100, -84), "-100 -> -84 is 16 %")
	assert(AIEvaluate.IsSlotImprovement(0, 1), "anything above 0")
end


-- the opponent estimate comes from the observed past audience quotes
-- (inverting the engine market model), never from hidden quality
function Test_OpponentEstimateFromHistory()
	local hour = 20
	local attractions = { [1] = 0.30, [2] = 0.50, [3] = 0.10, [4] = 0.30 }
	local k = AIEvaluate.CompetitionMultiplier(4, 0.3)
	LuaTest.AssertNear(0.65, k, 0.0001, "k with 4 channels in prime time")
	local shares = marketShares(attractions, k)

	local env = newEnv({
		getPastShare = function(playerID, day, h)
			if day == 3 and h == hour then return shares[playerID] end
			return -1
		end
	})

	-- without history: the default
	LuaTest.AssertNear(0.2, AIEvaluate.EstimateOpponentStrength(env, 2, hour), 0.0001, "default before history")

	-- current or future hours are not known yet
	assert(not AIEvaluate.UpdateOpponentMemory(env, env.memory, 3, hour + 1), "future hour must not update")
	-- an hour without any broadcast (before the game started) tells nothing
	local silentEnv = newEnv({ getPastShare = function(playerID, day, h) return 0 end })
	assert(not AIEvaluate.UpdateOpponentMemory(silentEnv, silentEnv.memory, 3, hour), "hour without audience must not update")
	LuaTest.AssertEquals(nil, silentEnv.memory[2], "no memory from an hour without audience")
	LuaTest.AssertNear(0.2, AIEvaluate.EstimateOpponentStrength(env, 2, hour), 0.0001, "still the default")

	assert(AIEvaluate.UpdateOpponentMemory(env, env.memory, 3, hour), "past hour updates")
	LuaTest.AssertNear(0.50, AIEvaluate.EstimateOpponentStrength(env, 2, hour), 0.001, "strong opponent")
	LuaTest.AssertNear(0.10, AIEvaluate.EstimateOpponentStrength(env, 3, hour), 0.001, "weak opponent")
	LuaTest.AssertNear(0.30, AIEvaluate.EstimateOpponentStrength(env, 4, hour), 0.001, "average opponent")
	LuaTest.AssertEquals(nil, env.memory[1], "no memory about oneself")
	-- other hours keep the default
	LuaTest.AssertNear(0.2, AIEvaluate.EstimateOpponentStrength(env, 2, 10), 0.0001, "other hour")

	-- a new day with a weaker opponent moves the memory towards it
	local weaker = { [1] = 0.30, [2] = 0.20, [3] = 0.10, [4] = 0.30 }
	local weakerShares = marketShares(weaker, k)
	env.getPastShare = function(playerID, day, h) return weakerShares[playerID] end
	AIEvaluate.UpdateOpponentMemory(env, env.memory, 4, hour)
	local estimate = AIEvaluate.EstimateOpponentStrength(env, 2, hour)
	assert(estimate < 0.50 and estimate > 0.20, "memory moves towards the new observation: " .. estimate)
	LuaTest.AssertNear(0.50 + AIEvaluate.MEMORY_RATE * (0.20 - 0.50), estimate, 0.001, "memory rate")

	-- the estimates reach the prediction as opponent strengths
	local seen = nil
	env.predict = function(licence, day, h, prev, prevNews, opponents)
		seen = opponents
		return 1000, nil
	end
	AIEvaluate.PredictAudience(env, newLicence(9, {}), 5, hour, nil, nil)
	LuaTest.AssertEquals(nil, seen[1], "no estimate for oneself")
	LuaTest.AssertNear(estimate, seen[2], 0.0001, "opponent 2 estimate passed on")
	LuaTest.AssertNear(0.10, seen[3], 0.001, "opponent 3 estimate passed on")
end


-- the AI learns the bias of the audience model per hour and tracks the
-- error of its (corrected) predictions
function Test_PredictionAccuracyTracked()
	local stats = { guessedAudienceAccuracyTotal = 0.25, guessedAudienceAccuracyTotalCount = 0,
	                guessedAudienceAccuracyHourly = {}, guessedAudienceAccuracyHourlyCount = {} }
	for i = 1, 24 do
		stats.guessedAudienceAccuracyHourly[i] = 0.25
		stats.guessedAudienceAccuracyHourlyCount[i] = 1
	end

	-- no correction and no safety factor before enough observations
	LuaTest.AssertEquals(1, AIEvaluate.AudienceCorrection(stats, 20), "correction without data")
	LuaTest.AssertEquals(nil, AIEvaluate.SafetyFactor(stats, 20), "safety without data")

	-- the model predicts half of the real audience at 20h
	local firstError = AIEvaluate.UpdateAccuracy(stats, 20, 500, 1000)
	LuaTest.AssertNear(0.5, firstError, 0.0001, "first error (uncorrected)")
	for i = 2, 30 do
		AIEvaluate.UpdateAccuracy(stats, 20, 500, 1000)
	end
	LuaTest.AssertNear(2.0, AIEvaluate.AudienceCorrection(stats, 20), 0.001, "learnt correction")
	assert(stats.guessedAudienceAccuracyHourly[21] < 0.05, "corrected predictions are accurate: " .. stats.guessedAudienceAccuracyHourly[21])
	LuaTest.AssertEquals(30, stats.guessedAudienceAccuracyTotalCount, "count")
	LuaTest.AssertEquals(31, stats.guessedAudienceAccuracyHourlyCount[21], "hourly count")
	LuaTest.AssertNear(0.25, stats.guessedAudienceAccuracyHourly[11], 0.0001, "other hour untouched")
	LuaTest.AssertEquals(1, AIEvaluate.AudienceCorrection(stats, 10), "other hour without correction")

	-- accurate hour: little safety margin; erratic hour: more
	local accurate = AIEvaluate.SafetyFactor(stats, 20)
	LuaTest.AssertNear(AIEvaluate.SAFETY_MAX, accurate, 0.0001, "accurate hour")
	for i = 1, 10 do
		AIEvaluate.UpdateAccuracy(stats, 3, 1000, 500)
		AIEvaluate.UpdateAccuracy(stats, 3, 1000, 2000)
	end
	local erratic = AIEvaluate.SafetyFactor(stats, 3)
	assert(erratic < accurate and erratic >= AIEvaluate.SAFETY_MIN, "erratic hour: " .. erratic)

	-- the prediction uses the correction
	local env = newEnv({ audienceCorrection = function(hour) return AIEvaluate.AudienceCorrection(stats, hour) end })
	local total, _, correction = AIEvaluate.PredictAudience(env, newLicence(1, { [20] = 0.1 }), 3, 20, nil, nil)
	LuaTest.AssertNear(2.0, correction, 0.001, "correction returned")
	LuaTest.AssertNear(600000, total, 1, "corrected total")
end


-- image-minded personalities weigh the image term higher
function Test_ImageWeightFollowsProfitImage()
	local profitMinded = AIPersonality()
	profitMinded.profitImage = 10
	local imageMinded = AIPersonality()
	imageMinded.profitImage = 85
	assert(AIEvaluate.ImageWeight(imageMinded, "mid") > AIEvaluate.ImageWeight(profitMinded, "mid"), "image weight")
	assert(AIEvaluate.ImageWeight(imageMinded, "late") > AIEvaluate.ImageWeight(imageMinded, "early"), "phase weight")
end


-- a stub ad contract (methods are called with "." like engine objects)
local function newContract(minAudience, limitedGenre, limitedFlag, forbiddenFlag)
	return {
		GetMinAudience = function(playerID) return minAudience end,
		GetLimitedToTargetGroup = function() return 0 end,
		GetLimitedToProgrammeGenre = function() return limitedGenre or -1 end,
		GetLimitedToProgrammeFlag = function() return limitedFlag or 0 end,
		GetForbiddenProgrammeFlag = function() return forbiddenFlag or 0 end
	}
end


-- a slot improvement must keep the planned ads passing: genre and flag
-- limits as well as the minimum audience
function Test_AdsStillFitAfterSwap()
	local GENRE_ACTION, GENRE_DRAMA = 1, 3
	local FLAG_LIVE, FLAG_XRATED = 1, 8
	local audience = function(contract) return 1000 end

	-- genre limited ad: only a programme of that genre
	local genreAd = { newContract(500, GENRE_ACTION) }
	assert(not AIEvaluate.AdsFitProgramme(genreAd, GENRE_DRAMA, 0, audience, 1), "other genre must block the swap")
	assert(AIEvaluate.AdsFitProgramme(genreAd, GENRE_ACTION, 0, audience, 1), "fitting genre allows the swap")
	-- genre 0 is a real genre, not "unlimited"
	assert(not AIEvaluate.AdsFitProgramme({ newContract(500, 0) }, GENRE_DRAMA, 0, audience, 1), "genre 0 limit")

	-- forbidden flag
	local forbiddenAd = { newContract(500, nil, nil, FLAG_XRATED) }
	assert(not AIEvaluate.AdsFitProgramme(forbiddenAd, GENRE_DRAMA, FLAG_XRATED + FLAG_LIVE, audience, 1), "forbidden flag must block the swap")
	assert(AIEvaluate.AdsFitProgramme(forbiddenAd, GENRE_DRAMA, FLAG_LIVE, audience, 1), "without the forbidden flag")

	-- required flag
	local flagAd = { newContract(500, nil, FLAG_LIVE) }
	assert(not AIEvaluate.AdsFitProgramme(flagAd, GENRE_DRAMA, FLAG_XRATED, audience, 1), "missing required flag")
	assert(AIEvaluate.AdsFitProgramme(flagAd, GENRE_DRAMA, FLAG_LIVE + FLAG_XRATED, audience, 1), "required flag present")

	-- minimum audience, any ad of the blocks counts
	local ads = { newContract(500), newContract(1500) }
	assert(not AIEvaluate.AdsFitProgramme(ads, GENRE_DRAMA, 0, audience, 1), "second block's ad misses its audience")
	assert(AIEvaluate.AdsFitProgramme({ newContract(500) }, GENRE_DRAMA, 0, audience, 1), "unlimited ad with enough audience")
	assert(AIEvaluate.AdsFitProgramme({}, GENRE_DRAMA, 0, audience, 1), "no planned ads")
end


-- ad limits are checked against the programme's data flags (LIVE, XRATED,
-- ...), as the engine does; licence.GetFlags() is a different field
function Test_AdLimitsUseProgrammeDataFlags()
	local FLAG_LIVE, FLAG_XRATED = 1, 8
	local licence = {
		GetFlags = function() return FLAG_XRATED end,
		GetDataFlags = function() return FLAG_LIVE end,
		GetGenre = function() return 0 end
	}
	LuaTest.AssertEquals(FLAG_LIVE, AIEvaluate.ProgrammeFlagsOf(licence), "data flags")
	LuaTest.AssertEquals(0, AIEvaluate.ProgrammeGenreOf(licence), "genre")

	local audience = function(contract) return 1000 end
	local genre, flags = AIEvaluate.ProgrammeGenreOf(licence), AIEvaluate.ProgrammeFlagsOf(licence)
	assert(AIEvaluate.AdsFitProgramme({ newContract(500, nil, FLAG_LIVE) }, genre, flags, audience, 1), "live ad before a live programme")
	assert(AIEvaluate.AdsFitProgramme({ newContract(500, nil, nil, FLAG_XRATED) }, genre, flags, audience, 1), "licence flags must not count as programme flags")

	-- unknown genre/flags (-1) skip the check (ad list filter without a programme)
	assert(AIEvaluate.AdAcceptsProgramme(newContract(500, 3, FLAG_LIVE, FLAG_XRATED), -1, -1), "unknown programme")
	-- a programme without flags does not satisfy a flag-limited ad
	assert(not AIEvaluate.AdAcceptsProgramme(newContract(500, nil, FLAG_LIVE), -1, 0), "no flags")
end
