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
		crisis = false, playToWin = true, presentRule = "dinnerFirst", givenCount = function() return 0 end, ownGivenCount = function() return 5 end }
	local prices = {[0] = 99, 500, 1000, 30000, 60000, 80000, 100000, 250000, 500000, 1000000}
	LuaTest.AssertEquals(1, TaskBetty.BestPresent(env, 10, function(i) return prices[i] end, 10000000, 40, "win"), "dinner first")
	env.presentRule = nil
	assert(TaskBetty.BestPresent(env, 10, function(i) return prices[i] end, 10000000, 40, "win") ~= 1, "then other presents")
end


function Test_WinDinnerHours()
	LuaTest.AssertEquals("dinner", TaskBetty.WinPresentRule(true, 8, false), "before the office opens: the dinner")
	LuaTest.AssertEquals("dinnerFirst", TaskBetty.WinPresentRule(true, 10, false), "morning, none given yet")
	LuaTest.AssertEquals("others", TaskBetty.WinPresentRule(true, 10, true), "given today")
	LuaTest.AssertEquals("others", TaskBetty.WinPresentRule(true, 13, false), "afternoon: a rival had it")
	LuaTest.AssertEquals("dinner", TaskBetty.WinPresentRule(true, 16, true), "late afternoon: the dinner for tomorrow")
	LuaTest.AssertEquals("dinner", TaskBetty.WinPresentRule(true, 21, true), "evening: the dinner for tomorrow")
	LuaTest.AssertEquals(nil, TaskBetty.WinPresentRule(false, 8, false), "only with the switch")
end


-- expensive presents keep 2 days of fixed costs also when playing to win
-- (1 day led into a money crisis)
function Test_WinKeepsReserve()
	local env = { love = 3000, fixedCosts = 1000000, personality = AIProfile.MakePersonality("Growth", "Expander", middleRnd),
		crisis = false, givenCount = function() return 0 end, ownGivenCount = function() return 0 end }
	local ring = { index = 8, price = 500000 }
	assert(AIEvaluate.PresentWorth(env, ring, 1800000, 40, "win") <= 0, "win: 2 days of fixed costs left")
	assert(AIEvaluate.PresentWorth(env, ring, 2600000, 40, "win") > 0, "win: enough money")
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


-- with the switch on, the dinner (500) needs no reserve of fixed costs
function Test_WinDinnerWithoutReserve()
	local env = { love = 500, fixedCosts = 1000000, personality = AIProfile.MakePersonality("Growth", "Expander", middleRnd),
		crisis = false, playToWin = false, givenCount = function() return 0 end, ownGivenCount = function() return 3 end }
	local dinner = { index = 1, price = 500 }
	assert(AIEvaluate.PresentWorth(env, dinner, 200000, 40, "mid") <= 0, "switch off: reserve first")
	env.playToWin = true
	assert(AIEvaluate.PresentWorth(env, dinner, 200000, 40, "mid") > 0, "switch on: the dinner anyway")
	assert(AIEvaluate.PresentWorth(env, { index = 3, price = 30000 }, 200000, 40, "win") <= 0, "the novel still needs the reserve")
	env.crisis = true
	assert(AIEvaluate.PresentWorth(env, dinner, 200000, 40, "mid") > 0, "the dinner even in a crisis")
	env.playToWin = false
	assert(AIEvaluate.PresentWorth(env, dinner, 200000, 40, "mid") <= 0, "switch off: not in a crisis")
end


-- "others": never the dinner (it would block the slot all day); "dinner":
-- only the dinner, nothing else
function Test_WinPresentRules()
	local env = { love = 3000, fixedCosts = 1000000, personality = AIProfile.MakePersonality("Growth", "Expander", middleRnd),
		crisis = false, playToWin = true, givenCount = function() return 0 end, ownGivenCount = function() return 40 end }
	local prices = {[0] = 99, 500, 1000, 30000, 60000, 80000, 100000, 250000, 500000, 1000000}
	local priceOf = function(i) return prices[i] end
	env.presentRule = "others"
	assert(TaskBetty.BestPresent(env, 10, priceOf, 10000000, 40, "win") ~= 1, "others: no dinner")
	env.presentRule = "dinner"
	LuaTest.AssertEquals(1, TaskBetty.BestPresent(env, 10, priceOf, 10000000, 40, "win"), "dinner only")
	env.love = 10000
	LuaTest.AssertEquals(-1, TaskBetty.BestPresent(env, 10, priceOf, 10000000, 40, "win"), "dinner only, and none worth it")
	env.love = 3000
	-- a second novel of the day is rejected by Betty
	env.presentRule = "others"
	local pricesNovel = {[0] = 99, 500, 1000, 30000, 1e9, 1e9, 1e9, 1e9, 1e9, 1e9}
	LuaTest.AssertEquals(3, TaskBetty.BestPresent(env, 10, function(i) return pricesNovel[i] end, 10000000, 40, "win"), "the novel")
	env.givenToday = function(index) return index == 3 end
	LuaTest.AssertEquals(-1, TaskBetty.BestPresent(env, 10, function(i) return pricesNovel[i] end, 10000000, 40, "win"), "not a second novel today")
end


-- the race for the dinner: from 8:40 with the dinner in hand until the
-- office closes, not after giving or a rejection today
function Test_WinDinnerRace()
	assert(not TaskBetty.IsDinnerRace(true, 8, 39, true, false, false), "too early")
	assert(TaskBetty.IsDinnerRace(true, 8, 40, true, false, false), "off to the door")
	assert(TaskBetty.IsDinnerRace(true, 9, 0, true, false, false), "office open")
	assert(TaskBetty.IsDinnerRace(true, 16, 30, true, false, false), "until it closes")
	assert(not TaskBetty.IsDinnerRace(true, 17, 0, true, false, false), "closed")
	assert(not TaskBetty.IsDinnerRace(true, 9, 0, false, false, false), "not carrying the dinner")
	assert(not TaskBetty.IsDinnerRace(true, 9, 0, true, true, false), "given today")
	assert(not TaskBetty.IsDinnerRace(true, 9, 0, true, false, true), "rejected today")
	assert(not TaskBetty.IsDinnerRace(false, 9, 0, true, false, false), "only with the switch")
	assert(TaskBetty.IsDinner(1) and not TaskBetty.IsDinner(3), "dinner is present 1")
end


-- culture is worth its love for Betty, not only a share of the broadcast
-- money: the same at any audience, nothing for programmes Betty dislikes
function Test_WinCultureLoveValue()
	LuaTest.AssertEquals(30 * AIEvaluate.MONEY_PER_LOVE * 6, AIEvaluate.WinLoveValue(30, 12, 6), "30 points at noon")
	LuaTest.AssertEquals(30 * 1.25 * AIEvaluate.MONEY_PER_LOVE * 6, AIEvaluate.WinLoveValue(30, 20, 6), "evening counts more")
	LuaTest.AssertEquals(0, AIEvaluate.WinLoveValue(-20, 20, 6), "erotic: no love value (BettyFactor punishes it)")
	LuaTest.AssertEquals(0, AIEvaluate.WinLoveValue(nil, 20, 6), "no points")
end


-- playing to win, culture may cost more than the movie budget
function Test_WinCultureOverBudget()
	LoadAIModule("TaskMovieDistributor")
	assert(TaskMovieDistributor.WinCultureOverBudget("win", true, 900000, 3000000), "culture to win")
	assert(not TaskMovieDistributor.WinCultureOverBudget("late", true, 900000, 3000000), "only playing to win")
	assert(not TaskMovieDistributor.WinCultureOverBudget("win", false, 900000, 3000000), "only culture")
	assert(not TaskMovieDistributor.WinCultureOverBudget("win", true, 1300000, 3000000), "at most money / 2.5")
end


-- the Betty task aims at the room it goes to now: with a stale closed
-- office it did not buy tomorrow's dinner after 17:00; presents are
-- planned per clock hour (the rules change at full hours)
function Test_BettyTargetRoomAndHour()
	assert(TaskBetty.TargetRoomFor(true) == TVT.ROOM_BETTY, "present in hand: Betty")
	assert(TaskBetty.TargetRoomFor(false) == TVT.ROOM_SUPERMARKET, "else the supermarket")
	assert(TaskBetty.HourStamp(3, 15) ~= TaskBetty.HourStamp(3, 16), "16:00 is a new hour")
	LuaTest.AssertEquals(TaskBetty.HourStamp(3, 16), TaskBetty.HourStamp(3, 16), "same hour")
end


-- with the switch on the dinner is bought in every phase: high priority
-- with empty hands, no image cap (the engine has none)
function Test_WinDinnerBuyAnyPhase()
	assert(TaskBetty.IsDinnerBuy(true, false, 1), "switch on, empty hands, dinner planned")
	assert(not TaskBetty.IsDinnerBuy(false, false, 1), "only with the switch")
	assert(not TaskBetty.IsDinnerBuy(true, true, 1), "hands full")
	assert(not TaskBetty.IsDinnerBuy(true, false, 3), "not for the novel")
	assert(not TaskBetty.IsDinnerBuy(true, false, -1), "nothing planned")
	local env = { playToWin = true, love = 6000, fixedCosts = 100000, ownGivenCount = function() return 20 end }
	assert(AIEvaluate.PresentWorth(env, { index = 1, price = 500 }, 1000000, 10, "mid") > 0, "dinner beyond the image cap with the switch")
	env.playToWin = false
	assert(AIEvaluate.PresentWorth(env, { index = 1, price = 500 }, 1000000, 10, "mid") < 0, "image cap without the switch")
end
