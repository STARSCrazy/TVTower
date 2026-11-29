-- Tests for credit, station purchases and news by value (AIEvaluate and
-- their use in TaskBoss, TaskStationMap, TaskNewsAgency)

LoadAIModule("AIProfile")
LoadAIModule("AIEvaluate")
LoadAIModule("TaskBoss")
LoadAIModule("TaskStationMap")
LoadAIModule("TaskNewsAgency")
LoadAIModule("TaskAdAgency")
LoadAIModule("TaskMovieDistributor")
LoadAIModule("TaskArchive")


local function newSkill(useROIExpansion)
	local skill = AISkill()
	skill.useROIExpansion = useROIExpansion
	return skill
end


-- a boss visit: player state, the boss task and its credit job
local function newBossVisit(fields)
	local player = {
		money = 800000, hour = 6, gameDay = 3, coverage = 0.3,
		Skill = newSkill(true), Personality = AIPersonality(),
		Budget = { CurrentFixedCosts = 100000 }, TaskList = {}
	}
	for k, v in pairs(fields or {}) do player[k] = v end
	globalPlayer = player
	local credit = player.credit or 0
	TVT.GetDay = function() return 3 end
	TVT.bo_getCreditAvailable = function() return 600000 end
	TVT.bo_getBossMoodlevel = function() return 5 end
	MY.GetCredit = function() return credit end
	local task = LuaTest.NewInstance(TaskBoss, { NeededInvestmentBudget = 0, LogLevel = LOG_OFF })
	local job = LuaTest.NewInstance(JobCheckCredit, { Task = task, LogLevel = LOG_OFF })
	job:Prepare({})
	return task
end


-- credit only for a need: money for planned purchases with a positive
-- return or the fixed costs due; repaid as soon as it is not needed
function Test_NoCreditWithoutNeed()
	-- pure rules
	LuaTest.AssertEquals(0, AIEvaluate.CreditNeed({ money = 800000, creditAvailable = 600000 }, 0, 100000), "money covers the fixed costs")
	LuaTest.AssertEquals(300000, AIEvaluate.CreditNeed({ money = 800000, creditAvailable = 600000 }, 1000000, 100000), "planned station: the gap, in steps")
	LuaTest.AssertEquals(600000, AIEvaluate.CreditNeed({ money = 800000, creditAvailable = 600000 }, 3000000, 100000), "at most what the boss gives")
	LuaTest.AssertEquals(150000, AIEvaluate.CreditNeed({ money = -50000, creditAvailable = 600000 }, 0, 100000), "negative account: fixed costs due")
	LuaTest.AssertEquals(500000, AIEvaluate.CreditRepay({ money = 2000000, credit = 500000 }, 100000, 0), "surplus repays all")
	LuaTest.AssertEquals(0, AIEvaluate.CreditRepay({ money = 300000, credit = 500000 }, 100000, 0), "money is needed")
	LuaTest.AssertEquals(150000, AIEvaluate.CreditRepay({ money = 650000, credit = 500000 }, 100000, 0), "only the surplus")
	LuaTest.AssertEquals(100000, AIEvaluate.CreditRepay({ money = 2000000, credit = 500000, dailyExpense = 3600000 }, 100000, 0), "half of yesterday's spending stays")

	-- the boss visit: early in the day without credit no credit is taken
	-- any more (today's AI took the full credit every morning)
	local task = newBossVisit()
	LuaTest.AssertEquals(0, task.TryToGetCredit, "no need, no credit")
	task = newBossVisit({ Skill = newSkill(false) })
	LuaTest.AssertEquals(600000, task.TryToGetCredit, "without the skill switch as today")

	-- a station worth buying that the money does not cover
	_G["TASK_STATIONMAP"] = "StationMap"
	task = newBossVisit({ TaskList = { StationMap = { PlannedSpend = 1000000, PlannedSpendDay = 3 } } })
	LuaTest.AssertEquals(300000, task.TryToGetCredit, "credit for the planned station")
	-- a plan of another day does not count
	task = newBossVisit({ TaskList = { StationMap = { PlannedSpend = 1000000, PlannedSpendDay = 2 } } })
	LuaTest.AssertEquals(0, task.TryToGetCredit, "old plan ignored")
	_G["TASK_STATIONMAP"] = nil

	-- surplus money repays the credit
	task = newBossVisit({ money = 2000000, credit = 500000 })
	LuaTest.AssertEquals(0, task.TryToGetCredit, "no credit taken")
	LuaTest.AssertEquals(500000, task.TryToRepayCredit, "credit repaid")
end


-- a stub station offer
local function newStation(price, exclusiveReceivers, runningCosts)
	return {
		GetTotalBuyPrice = function() return price end,
		GetBuyPrice = function() return price end,
		GetStationExclusiveReceivers = function() return exclusiveReceivers end,
		GetReceivers = function() return exclusiveReceivers end,
		GetRunningCosts = function() return runningCosts end,
		CanSignContract = function() return 1 end,
		GetSectionName = function() return "section" end
	}
end


-- a station is bought by its return: additional receivers x own ad
-- income per receiver over the days, minus running costs and price;
-- stations that do not pay are skipped
function Test_StationROINegativeSkipped()
	local env = { revenuePerReceiver = 0.02 }
	local small = { price = 500000, exclusiveReceivers = 100000, runningCosts = 20000 }
	LuaTest.AssertNear((2000 - 20000) * 21 - 500000, AIEvaluate.StationROI(env, small, 21), 0.01, "small station")
	assert(AIEvaluate.StationROI(env, small, 21) < 0, "small station does not pay")
	local big = { price = 500000, exclusiveReceivers = 3000000, runningCosts = 20000 }
	assert(AIEvaluate.StationROI(env, big, 21) > 0, "big station pays")
	-- reach weight (Expander) and interest of a credit
	assert(AIEvaluate.StationROI({ revenuePerReceiver = 0.02, reachWeight = 1.4 }, big, 21) > AIEvaluate.StationROI(env, big, 21), "reach weight")
	local financed = { price = 500000, exclusiveReceivers = 3000000, runningCosts = 20000, financingCost = AIEvaluate.FinancingCost(500000) }
	assert(AIEvaluate.StationROI(env, financed, 21) < AIEvaluate.StationROI(env, big, 21), "credit interest counted")
	assert(AIEvaluate.StationDays("early") > AIEvaluate.StationDays("late"), "early stations pay longer")

	-- the station job skips a station that does not pay
	globalPlayer = { Skill = newSkill(true), Personality = AIPersonality(), phase = "mid", money = 2000000, hour = 10 }
	local task = LuaTest.NewInstance(TaskStationMap, { CurrentBudget = 1000000, LogLevel = LOG_OFF })
	task.GetROIEnv = function(self) return { revenuePerReceiver = 0.02, reachWeight = 1, days = 21 } end
	local job = LuaTest.NewInstance(JobBuyStation, { Task = task, LogLevel = LOG_OFF })
	local attraction = job:GetAttraction(newStation(500000, 100000, 20000))
	assert(attraction < 0, "negative return skipped: " .. attraction)
	local goodAttraction = job:GetAttraction(newStation(500000, 3000000, 20000))
	assert(goodAttraction > 0, "paying station taken: " .. goodAttraction)
	local betterAttraction = job:GetAttraction(newStation(500000, 4000000, 20000))
	assert(betterAttraction > goodAttraction, "more return per money first")
end


-- a stub news item
local function newNews(quality, price, paid, genre)
	return {
		GetQuality = function() return quality end,
		GetTopicality = function() return 1 end,
		GetPrice = function(playerID) return price end,
		IsPaid = function() return paid or 0 end,
		GetGenre = function() return genre or 0 end
	}
end


-- news are chosen by value per price: of two equally good news the
-- cheaper one, an already paid one before a slightly better new one
function Test_NewsValuePerPrice()
	local env = { me = 1, moneyPerViewer = 0.1, newsAudience = function(hour) return 500000 end }
	local p = AIPersonality()
	local cheap = newNews(0.6, 10000)
	local expensive = newNews(0.6, 30000)
	local paid = newNews(0.5, 30000, 1)
	local best = newNews(0.6, 30000)
	local ranked = AIEvaluate.RankNews(env, { expensive, cheap }, 18, p)
	LuaTest.AssertEquals(cheap, ranked[1], "equal value: cheaper first")
	ranked = AIEvaluate.RankNews(env, { best, paid }, 18, p)
	LuaTest.AssertEquals(paid, ranked[1], "paid news costs nothing more")
	LuaTest.AssertEquals(0, AIEvaluate.NewsPrice(env, paid), "paid: no price")

	-- more audience, more value; news interest of the personality weighs
	local value = AIEvaluate.NewsValue(env, cheap, 18, p)
	assert(value > 0, "value")
	local keen = AIPersonality()
	keen.news = 9
	local indifferent = AIPersonality()
	indifferent.news = 2
	assert(AIEvaluate.NewsValue(env, cheap, 18, keen) > AIEvaluate.NewsValue(env, cheap, 18, indifferent), "news interest")
	local culture = newNews(0.6, 10000, 0, 5)
	local award = { me = 1, moneyPerViewer = 0.1, newsAudience = env.newsAudience, cultureAward = true, cultureGenre = 5 }
	LuaTest.AssertNear(3 * AIEvaluate.NewsValue(env, culture, 18, p), AIEvaluate.NewsValue(award, culture, 18, p), 0.01, "culture award")
end


-- a news abonnement whose news were not used for days is downgraded
function Test_UnusedAbonnementDowngraded()
	local task = LuaTest.NewInstance(TaskNewsAgency, { newsGenreUsedDay = { [2] = 9 }, newsGenreSubscribedDay = { [2] = 5, [3] = 9 } })
	LuaTest.AssertEquals(false, task:IsAbonnementUnused(2, 10), "used yesterday")
	LuaTest.AssertEquals(true, task:IsAbonnementUnused(2, 12), "not used for three days")
	LuaTest.AssertEquals(false, task:IsAbonnementUnused(3, 10), "just subscribed")
	LuaTest.AssertEquals(true, task:IsAbonnementUnused(4, 10), "never used, no subscription day known")
	task:MarkNewsUsed(4, 10)
	LuaTest.AssertEquals(false, task:IsAbonnementUnused(4, 11), "used now")
	-- the levels planned: unused genres one level lower
	LuaTest.AssertEquals(1, TaskNewsAgency.PlannedLevel(2, 3, true), "planned below current")
	LuaTest.AssertEquals(3, TaskNewsAgency.PlannedLevel(2, 3, false), "used genres keep their plan")
	LuaTest.AssertEquals(0, TaskNewsAgency.PlannedLevel(1, 1, true), "down to none")
end

