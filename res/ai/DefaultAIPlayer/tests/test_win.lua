-- Tests for playing to win (AIEvaluate.WinReady, phase "win"): optional,
-- only once the basics are fine, money and programme choice for Betty

LoadAIModule("DefaultAIPlayer")


local function middleRnd(m, n)
	if m == nil then return 0.5 end
	return m
end


-- basics fine: mid phase, 3 M money, no credit, 100 000 fixed costs a day
local function winEnv(fields)
	local env = { playToWin = true, active = false, crisis = false, basePhase = "mid",
		money = 3000000, credit = 0, fixedCosts = 100000 }
	for k, v in pairs(fields or {}) do env[k] = v end
	return env
end


function Test_WinOnlyWithSwitch()
	assert(AIEvaluate.WinReady(winEnv()), "switch on, basics fine")
	assert(not AIEvaluate.WinReady(winEnv({ playToWin = false })), "switch off: never")
	assert(not AIEvaluate.WinReady(nil), "no env")
end


function Test_WinNeedsBasics()
	assert(not AIEvaluate.WinReady(winEnv({ basePhase = "early" })), "early phase: basics first")
	assert(not AIEvaluate.WinReady(winEnv({ crisis = true })), "crisis")
	-- needed: 1 day of fixed costs + 0.5 M = 0.6 M money minus credit
	assert(not AIEvaluate.WinReady(winEnv({ money = 1150000, credit = 600000 })), "0.55 M net is too little")
	assert(AIEvaluate.WinReady(winEnv({ money = 1200000, credit = 600000 })), "0.6 M net is enough")
	-- once winning, it stays down to half of that
	assert(AIEvaluate.WinReady(winEnv({ active = true, money = 300000 })), "stays at 0.3 M")
	assert(not AIEvaluate.WinReady(winEnv({ active = true, money = 290000 })), "leaves below 0.3 M")
end


function Test_WinPhaseWeightsBetty()
	local personality = AIProfile.MakePersonality("Growth", "Expander", middleRnd)
	local late = AIEvaluate.BettyMoneyRatio(personality, "late")
	local win = AIEvaluate.BettyMoneyRatio(personality, "win")
	assert(win > 2 * late, "win weighs Betty against money much more: " .. win .. " vs " .. late)
end


-- rich and playing to win: an expensive present, not only the dinner
-- (Betty takes one dinner a day for all channels)
function Test_WinBuysExpensivePresents()
	local env = { love = 3000, fixedCosts = 1000000, personality = AIProfile.MakePersonality("Growth", "Expander", middleRnd),
		crisis = false, playToWin = true, givenCount = function() return 0 end, ownGivenCount = function() return 5 end }
	local prices = {[0] = 99, 500, 1000, 30000, 60000, 80000, 100000, 250000, 500000, 1000000}
	local best = TaskBetty.BestPresent(env, 10, function(i) return prices[i] end, 10000000, 40, "win")
	assert(best == 7 or best == 8, "sports car or ring, got " .. best)
end


-- the dinner of the day first (chain), then the expensive presents
function Test_WinDinnerFirst()
	local env = { love = 3000, fixedCosts = 1000000, personality = AIProfile.MakePersonality("Growth", "Expander", middleRnd),
		crisis = false, playToWin = true, dinnerFirst = true, givenCount = function() return 0 end, ownGivenCount = function() return 5 end }
	local prices = {[0] = 99, 500, 1000, 30000, 60000, 80000, 100000, 250000, 500000, 1000000}
	LuaTest.AssertEquals(1, TaskBetty.BestPresent(env, 10, function(i) return prices[i] end, 10000000, 40, "win"), "dinner first")
	env.dinnerFirst = false
	assert(TaskBetty.BestPresent(env, 10, function(i) return prices[i] end, 10000000, 40, "win") ~= 1, "then other presents")
end


function Test_WinDinnerHours()
	assert(TaskBetty.DinnerFirst("win", 8, false), "morning, none given yet")
	assert(not TaskBetty.DinnerFirst("win", 8, true), "given today")
	assert(not TaskBetty.DinnerFirst("win", 15, false), "afternoon: other presents")
	assert(not TaskBetty.DinnerFirst("win", 21, false), "evening: other presents")
	assert(not TaskBetty.DinnerFirst("late", 8, false), "only playing to win")
end


function Test_WinKeepsSmallerReserve()
	local env = { love = 3000, fixedCosts = 1000000, personality = AIProfile.MakePersonality("Growth", "Expander", middleRnd),
		crisis = false, givenCount = function() return 0 end, ownGivenCount = function() return 0 end }
	local ring = { index = 8, price = 500000 }
	assert(AIEvaluate.PresentWorth(env, ring, 1800000, 40, "late") <= 0, "late: 2 days of fixed costs left")
	assert(AIEvaluate.PresentWorth(env, ring, 1800000, 40, "win") > 0, "win: 1 day is enough")
end


function Test_WinCultureWorthMore()
	local personality = AIProfile.MakePersonality("Growth", "Expander", middleRnd)
	local late = AIEvaluate.BettyFactor(90, 20, personality, "late")
	local win = AIEvaluate.BettyFactor(90, 20, personality, "win")
	assert(late <= AIEvaluate.BETTY_FACTOR_MAX, "late within its bound")
	assert(win > late and win > AIEvaluate.BETTY_FACTOR_MAX, "culture beyond the normal bound: " .. win)
	-- erotic in prime time costs more
	assert(AIEvaluate.BettyFactor(-20, 20, personality, "win") < AIEvaluate.BettyFactor(-20, 20, personality, "late"), "erotic costs more")
end


function Test_WinIgnoresImageCap()
	local env = { love = 600, fixedCosts = 100000, personality = AIProfile.MakePersonality("Image", "Specialist", middleRnd),
		crisis = false, givenCount = function() return 0 end, ownGivenCount = function() return 0 end }
	local novel = { index = 3, price = 30000 }
	assert(AIEvaluate.PresentWorth(env, novel, 2000000, 4, "late") <= 0, "late: image 4 % caps the love")
	assert(AIEvaluate.PresentWorth(env, novel, 2000000, 4, "win") > 0, "win: no image cap")
end


function Test_WinOldSaveGetsBasePhase()
	-- an AI saved before the win mode: phase set, no basePhase
	local player = { phase = "late", money = 0, coverage = 0, LogInfo = function() end }
	setmetatable(player, { __index = DefaultAIPlayer })
	player:AdvanceBasePhase(20)
	LuaTest.AssertEquals("late", player.basePhase, "base phase from the saved phase")
	LuaTest.AssertEquals("late", player.phase, "phase unchanged")
	-- a saved "win" phase keeps its base at late
	player = { phase = "win", money = 0, coverage = 0, LogInfo = function() end }
	setmetatable(player, { __index = DefaultAIPlayer })
	player:AdvanceBasePhase(20)
	LuaTest.AssertEquals("late", player.basePhase, "win saved: base late")
	LuaTest.AssertEquals("win", player.phase, "win stays until UpdateWinMode decides")
end
