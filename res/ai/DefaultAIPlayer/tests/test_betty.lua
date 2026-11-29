-- Tests for the long-term goals: Betty presents (AIEvaluate.PresentWorth,
-- TaskBetty), targeted sabotage (AIEvaluate.PickSabotageTarget,
-- SabotageChance), production budget and focus, award interest

LoadAIModule("DefaultAIPlayer")


-- rnd without jitter (see test_profile.lua)
local function middleRnd(m, n)
	if m == nil then return 0.5 end
	return m
end


local function personalityOf(main, secondary)
	return AIProfile.MakePersonality(main, secondary, middleRnd)
end


-- a present env: nothing given yet, own love 0
local function presentEnv(fields)
	local env = {
		love = 0, fixedCosts = 100000, personality = personalityOf("Image", "Specialist"), crisis = false,
		givenCount = function(index) return 0 end,
		ownGivenCount = function(index) return 0 end
	}
	for k, v in pairs(fields or {}) do env[k] = v end
	return env
end


local NOVEL = { index = 3, price = 30000 }
local DINNER = { index = 1, price = 500 }
local FEET_SPRAY = { index = 0, price = 99 }


function Test_NoPresentWhenPoor()
	local env = presentEnv()
	-- rich: the novel is worth it late in the game
	assert(AIEvaluate.PresentWorth(env, NOVEL, 2000000, 40, "late") > 0, "rich: novel worth it")
	-- the money after the present must cover 2 days of fixed costs
	assert(AIEvaluate.PresentWorth(env, NOVEL, 229999, 40, "late") <= 0, "below 2 days of fixed costs")
	assert(AIEvaluate.PresentWorth(env, NOVEL, 230001, 40, "late") > 0, "just enough left")
	assert(AIEvaluate.PresentWorth(env, DINNER, 150000, 40, "late") <= 0, "even a cheap present needs the reserve")
	-- no presents in a crisis
	assert(AIEvaluate.PresentWorth(presentEnv({ crisis = true }), NOVEL, 2000000, 40, "late") <= 0, "crisis")
	-- love capped by the image: no present beyond 1.5 x image
	assert(AIEvaluate.PresentWorth(presentEnv({ love = 600 }), NOVEL, 2000000, 4, "late") <= 0, "image 4 % caps love at 600")
	assert(AIEvaluate.PresentWorth(presentEnv({ love = 600 }), NOVEL, 2000000, 40, "late") > 0, "image 40 % leaves room")
	-- presents that cost love are never worth it
	assert(AIEvaluate.PresentWorth(env, FEET_SPRAY, 2000000, 40, "late") <= 0, "negative present")

	-- the task picks nothing when poor
	local best = TaskBetty.BestPresent(env, 10, function(i) return ({[0] = 99, 500, 1000, 30000, 60000, 80000, 100000, 250000, 500000, 1000000})[i] end, 100000, 40, "late")
	LuaTest.AssertEquals(-1, best, "poor: no present")
	best = TaskBetty.BestPresent(env, 10, function(i) return ({[0] = 99, 500, 1000, 30000, 60000, 80000, 100000, 250000, 500000, 1000000})[i] end, 5000000, 40, "late")
	assert(best >= 0 and AIEvaluate.PRESENT_KNOWLEDGE[best].love > 0, "rich: a positive present")
end


function Test_PresentLateBeforeEarly()
	local env = presentEnv()
	local early = AIEvaluate.PresentWorth(env, NOVEL, 2000000, 40, "early")
	local mid = AIEvaluate.PresentWorth(env, NOVEL, 2000000, 40, "mid")
	local late = AIEvaluate.PresentWorth(env, NOVEL, 2000000, 40, "late")
	assert(late > mid and mid > early, "late > mid > early: " .. early .. " " .. mid .. " " .. late)

	-- the image style values Betty more than the growth style
	local growth = presentEnv({ personality = personalityOf("Growth", "Expander") })
	assert(AIEvaluate.PresentWorth(env, NOVEL, 2000000, 40, "mid") > AIEvaluate.PresentWorth(growth, NOVEL, 2000000, 40, "mid"), "Image > Growth")

	-- presents lose value the more often they were given (novel: all
	-- channels), the dinner gains with own dinners
	local given = presentEnv({ givenCount = function(index) return 10 end })
	assert(AIEvaluate.PresentLoveGain(given, 3) < AIEvaluate.PresentLoveGain(env, 3), "novel given often")
	local dinners = presentEnv({ ownGivenCount = function(index) return 5 end })
	assert(AIEvaluate.PresentLoveGain(dinners, 1) > AIEvaluate.PresentLoveGain(env, 1), "dinner grows")

	-- the Betty task has a low priority in the early phase
	local player = { phase = "early", Personality = personalityOf("Image", "Specialist") }
	globalPlayer = player
	local task = LuaTest.NewInstance(TaskBetty, { LogLevel = LOG_OFF })
	local earlyPriority = task:getStrategicPriority()
	player.phase = "late"
	local latePriority = task:getStrategicPriority()
	assert(earlyPriority < latePriority, "task priority early < late")
	assert(earlyPriority <= 0.3, "early priority low")
	globalPlayer = nil
end


-- past shares by player (same for every hour)
local function sabotageEnv(shares, images)
	return {
		day = 5, hour = 10,
		getPastShare = function(playerID, day, hour) return shares[playerID] end,
		image = function(playerID) return (images and images[playerID]) or 20 end
	}
end


function Test_SabotageTargetsLeader()
	LuaTest.AssertEquals(3, AIEvaluate.PickSabotageTarget(sabotageEnv({ [1] = 0.10, [3] = 0.30, [4] = 0.20 }), {1, 3, 4}), "highest share")
	LuaTest.AssertEquals(4, AIEvaluate.PickSabotageTarget(sabotageEnv({ [1] = 0.40, [3] = 0.10, [4] = 0.20 }), {3, 4}), "only opponents count")
	-- equal share: the higher image decides
	LuaTest.AssertEquals(1, AIEvaluate.PickSabotageTarget(sabotageEnv({ [1] = 0.2, [3] = 0.2, [4] = 0.2 }, { [1] = 50, [3] = 20, [4] = 30 }), {1, 3, 4}), "image breaks a tie")
	-- unknown hours (not over yet) are skipped
	local env = sabotageEnv({ [1] = -1, [3] = 0.05, [4] = 0.01 })
	LuaTest.AssertEquals(3, AIEvaluate.PickSabotageTarget(env, {1, 3, 4}), "unknown share")
	LuaTest.AssertEquals(-1, AIEvaluate.PickSabotageTarget(env, {}), "no opponents")

	-- the hours looked at go back over midnight
	local asked = {}
	local wrapEnv = { day = 5, hour = 2, getPastShare = function(p, d, h) table.insert(asked, d * 100 + h); return 0.1 end }
	AIEvaluate.PickSabotageTarget(wrapEnv, {1})
	LuaTest.AssertEquals(501, asked[1], "previous hour")
	LuaTest.AssertEquals(423, asked[3], "yesterday 23:00")
	for _, v in ipairs(asked) do assert(v % 100 < 24 and v % 100 >= 0, "valid hour " .. v) end
end


function Test_AggressionScalesChance()
	local saboteur = personalityOf("Saboteur", "Growth")
	local image = personalityOf("Image", "Specialist")
	assert(AIEvaluate.SabotageChance(saboteur) > 0.7, "Saboteur sabotages most of the time")
	assert(AIEvaluate.SabotageChance(image) < 0.25, "Image rarely")
	assert(AIEvaluate.SabotageChance(saboteur) > AIEvaluate.SabotageChance(image), "aggression scales the chance")
	assert(AIEvaluate.SabotageChance(image) > 0, "a weight, no ban")
	LuaTest.AssertNear(0.3, AIEvaluate.SabotageChance(nil), 0.0001, "default as the AI always had")

	-- the dice follow the chance
	globalPlayer = { Personality = saboteur }
	local count = 0
	for i = 1, 400 do
		if TaskRoomBoard.WantsSabotage() then count = count + 1 end
	end
	globalPlayer = { Personality = image }
	local imageCount = 0
	for i = 1, 400 do
		if TaskRoomBoard.WantsSabotage() then imageCount = imageCount + 1 end
	end
	globalPlayer = nil
	assert(count > imageCount * 2, "Saboteur " .. count .. " vs Image " .. imageCount)
end


function Test_ProducerSubFocusStable()
	local function seeded() return AIProfile.SeededRandom(1234) end
	local a = AIProfile.MakePersonality("Producer", "Image", seeded())
	local b = AIProfile.MakePersonality("Producer", "Image", seeded())
	assert(a.productionFocus ~= "", "producer has a focus")
	LuaTest.AssertEquals(a.productionFocus, b.productionFocus, "same seed, same focus")
	local valid = false
	for _, f in ipairs(AIProfile.PRODUCTION_FOCUS) do if f == a.productionFocus then valid = true end end
	assert(valid, "focus is one of Show/Series/Movie")
	LuaTest.AssertEquals("", AIProfile.MakePersonality("Image", "Growth", seeded()).productionFocus, "no focus without the Producer style")

	-- kept by save/load and by init with an existing profile
	local player = {}
	AIProfile.MigrateLegacy(player, "hard", "Producer", seeded())
	local focus = player.Personality.productionFocus
	local oldDefinition = SLFManager.StoreDefinition
	SLFManager.StoreDefinition = { FocusTest = { Personality = player.Personality } }
	local ok, err = pcall(function() SLFManager:load(SLFManager:save()) end)
	SLFManager.StoreDefinition = oldDefinition
	assert(ok, tostring(err))
	LuaTest.AssertEquals(focus, SLFManager.LoadedData.FocusTest.Personality.productionFocus, "focus survives save/load")
	AIProfile.MigrateLegacy(player, "hard", "Image", seeded())
	LuaTest.AssertEquals(focus, player.Personality.productionFocus, "focus not rerolled")

	-- the focus steers the scripts: matching kind preferred
	local p = AIPersonality()
	p.productionFocus = "Series"
	assert(AIEvaluate.ScriptFocusFactor(p, 1, true) > AIEvaluate.ScriptFocusFactor(p, 1, false), "series preferred")
	p.productionFocus = "Show"
	assert(AIEvaluate.ScriptFocusFactor(p, 100, false) > AIEvaluate.ScriptFocusFactor(p, 1, false), "show preferred")
	p.productionFocus = ""
	LuaTest.AssertNear(1, AIEvaluate.ScriptFocusFactor(p, 1, false), 0.0001, "no focus: neutral")
end


function Test_ProductionBudgetByProfile()
	local producer = personalityOf("Producer", "Image")
	local growth = personalityOf("Growth", "Expander")
	local state = { money = 5000000, fixedCosts = 200000, crisis = false, baseBudget = 1000000 }
	local lateProducer = AIEvaluate.ProductionBudget(state, producer, "late")
	assert(lateProducer > AIEvaluate.ProductionBudget(state, producer, "early"), "late > early")
	assert(lateProducer > AIEvaluate.ProductionBudget(state, growth, "late"), "Producer > Growth")
	LuaTest.AssertEquals(0, AIEvaluate.ProductionBudget({ money = 5000000, fixedCosts = 200000, crisis = true, baseBudget = 1000000 }, producer, "late"), "no production spending in a crisis")
	LuaTest.AssertEquals(0, AIEvaluate.ProductionBudget(state, growth, "early"), "growth early: not worth it")
	-- the reserve of fixed costs stays
	LuaTest.AssertEquals(100000, AIEvaluate.ProductionBudget({ money = 500000, fixedCosts = 200000, baseBudget = 1000000 }, producer, "late"), "reserve kept")

	-- a studio is rented only for a production budget worth its rent
	assert(AIEvaluate.StudioWorthRenting(lateProducer, 10000), "producer rents")
	assert(not AIEvaluate.StudioWorthRenting(0, 10000), "no budget, no studio")
	assert(not AIEvaluate.StudioWorthRenting(100000, 10000), "budget below 20 days of rent")
end


function Test_AwardInterestByProfile()
	local image = personalityOf("Image", "Specialist")
	local growth = personalityOf("Growth", "Expander")
	assert(AIEvaluate.AwardInterest(image, "late") > AIEvaluate.AwardInterest(growth, "late"), "Image > Growth")
	LuaTest.AssertEquals(1, AIEvaluate.AwardInterest(nil, "mid"), "default 1")
	-- culture news during the culture award
	local news = { GetQuality = function() return 0.5 end, GetTopicality = function() return 1 end, GetGenre = function() return 5 end }
	local env = { newsAudience = function() return 1000 end, moneyPerViewer = 1, cultureAward = true, cultureGenre = 5 }
	local plain = AIEvaluate.NewsValue({ newsAudience = env.newsAudience, moneyPerViewer = 1 }, news, 20, nil)
	LuaTest.AssertNear(plain * 3, AIEvaluate.NewsValue(env, news, 20, nil), 0.0001, "default x3 as before")
	env.awardInterest = 2
	LuaTest.AssertNear(plain * 5, AIEvaluate.NewsValue(env, news, 20, nil), 0.0001, "more interest, more value")
end


function Test_BettyFactorGraded()
	local p = personalityOf("Image", "Specialist")
	-- culture of different quality keeps different values (no step)
	local low = AIEvaluate.BettyFactor(20, 20, p, "mid")
	local high = AIEvaluate.BettyFactor(80, 20, p, "mid")
	assert(high > low and low > 0, "graded: " .. low .. " < " .. high)
	assert(high < AIEvaluate.BETTY_FACTOR_MAX, "below the bound")
	assert(AIEvaluate.BettyFactor(100000, 20, p, "mid") <= AIEvaluate.BETTY_FACTOR_MAX + 1e-9, "bounded above")
	assert(AIEvaluate.BettyFactor(-100000, 20, p, "mid") >= AIEvaluate.BETTY_FACTOR_MIN - 1e-9, "bounded below")
	LuaTest.AssertEquals(0, AIEvaluate.BettyFactor(0, 20, p, "mid"), "neutral")
	assert(AIEvaluate.BettyFactor(-20, 20, p, "mid") < AIEvaluate.BettyFactor(-3, 20, p, "mid"), "erotic worse than trash")
end


function Test_BettyTaskOnResume()
	-- an old savegame without the Betty task gets one on resume
	TVT.ME = 2
	TVT.GetDayHour = function(self) return 8 end
	TVT.GetDayMinute = function(self) return 0 end
	TVT.GetDaysRun = function(self) return 5 end
	TVT.GetDay = function() return 6 end
	TVT.GetTimeGoneInMinutes = function(self) return 5 * 24 * 60 + 8 * 60 end
	TVT.GetMoney = function(self) return 500000 end
	TVT.GetImage = function(self, playerID) return 0 end
	TVT.GetAISkill = function() return "normal" end
	TVT.GetGameID = function() return 7 end
	local player = LuaTest.NewInstance(DefaultAIPlayer, { LogLevel = LOG_OFF, TaskList = {}, Requisitions = {}, Stats = {} })
	player:resume()
	globalPlayer = nil
	assert(player.TaskList[TASK_BETTY] ~= nil, "task created")
	LuaTest.AssertEquals("TaskBetty", player.TaskList[TASK_BETTY]:typename(), "type")
	LuaTest.AssertEquals(0, player.TaskList[TASK_BETTY].presentsGiven, "plain data")
end


-- the news agency and the room signs check share one sabotage decision
-- per terror wave (independent rolls would give 1 - (1 - p)^2)
function Test_OneSabotageDecisionPerWave()
	local rolls = 0
	local oldWants = TaskRoomBoard.WantsSabotage
	TaskRoomBoard.WantsSabotage = function() rolls = rolls + 1; return false end
	local ok, err = pcall(function()
		local roomBoardTask = { FRDubanTerrorLevel = 0, VRDubanTerrorLevel = 0, RecognizedTerrorLevel = false, SituationPriority = 0 }
		local checkSignsTask = { terrorLevel = 0, checkStudio = 0, SituationPriority = 0 }
		local taskList = {}
		taskList[TASK_ROOMBOARD] = roomBoardTask
		taskList[TASK_CHECKSIGNS] = checkSignsTask
		taskList[TASK_SCHEDULE] = { SituationPriority = 0 }
		globalPlayer = { TaskList = taskList, maxStudioSize = 1 }
		local level = 3
		TVT.ne_getTerroristAggressionLevel = function(group) return level end
		TVT.ne_getTerroristAggressionLevelMax = function() return 4 end
		TVT.ep_GetSignCount = function() return 0 end

		local function newsVisit() LuaTest.NewInstance(JobCheckEventNews, { LogLevel = LOG_OFF }):Tick() end
		local function signsVisit() LuaTest.NewInstance(JobCheckRoomSigns, { Task = checkSignsTask, LogLevel = LOG_OFF }):Tick() end

		-- attack near: both paths, several visits each -> one roll
		newsVisit()
		checkSignsTask.terrorLevel = 3
		signsVisit()
		newsVisit()
		checkSignsTask.terrorLevel = 3
		signsVisit()
		LuaTest.AssertEquals(1, rolls, "one decision for the wave")

		-- the wave ends (level dropped), the next one decides again
		level = 0
		newsVisit()
		level = 3
		checkSignsTask.terrorLevel = 3
		signsVisit()
		newsVisit()
		LuaTest.AssertEquals(2, rolls, "a new wave decides once more")
	end)
	TaskRoomBoard.WantsSabotage = oldWants
	globalPlayer = nil
	assert(ok, tostring(err))
end


-- the image the love cap uses is in percent (TVT.getImage returns
-- TPublicImage.GetAverageImage, 0..100; the engine rule is
-- 1.5 x 0.01 x image x LOVE_MAXIMUM)
function Test_LoveLimitImagePercent()
	LuaTest.AssertEquals(4125, AIEvaluate.LoveLimit(27.5), "image 27.5 %")
	LuaTest.AssertEquals(1500, AIEvaluate.LoveLimit(10), "image 10 %")
	LuaTest.AssertEquals(10000, AIEvaluate.LoveLimit(100), "capped at the maximum")
	LuaTest.AssertEquals(0, AIEvaluate.LoveLimit(0), "no image, no love")
end
