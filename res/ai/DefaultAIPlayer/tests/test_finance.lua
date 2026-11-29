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
	LuaTest.AssertEquals(500000, AIEvaluate.CreditRepay({ money = 2000000, credit = 500000, dailyExpense = 30000000 }, 100000, 0), "high spending does not keep the credit")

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


-- a purchase is financed only while money and the remaining credit
-- line stay above the crisis exit level afterwards
function Test_PurchaseFinanceableKeepsLiquidity()
	local p = AIPersonality()
	p.risk = 5
	local finance = { money = 850000, creditAvailable = 1100000, fixedCosts = 800000 }
	-- exit level at risk 5: 2 days of fixed costs = 1.6M
	LuaTest.AssertEquals(true, AIEvaluate.PurchaseFinanceable(300000, finance, p), "small station")
	LuaTest.AssertEquals(false, AIEvaluate.PurchaseFinanceable(1210000, finance, p), "would start a crisis")
	LuaTest.AssertEquals(false, AIEvaluate.PurchaseFinanceable(8835000, finance, p), "far beyond money and credit")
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
	local oldCreditAvailable = MY.GetCreditAvailable
	MY.GetCreditAvailable = function() return 0 end
	local task = LuaTest.NewInstance(TaskStationMap, { CurrentBudget = 1000000, LogLevel = LOG_OFF })
	task.GetROIEnv = function(self) return { revenuePerReceiver = 0.02, reachWeight = 1, days = 21 } end
	local job = LuaTest.NewInstance(JobBuyStation, { Task = task, LogLevel = LOG_OFF })
	local attraction = job:GetAttraction(newStation(500000, 100000, 20000))
	assert(attraction < 0, "negative return skipped: " .. attraction)
	local goodAttraction = job:GetAttraction(newStation(500000, 3000000, 20000))
	assert(goodAttraction > 0, "paying station taken: " .. goodAttraction)
	local betterAttraction = job:GetAttraction(newStation(500000, 4000000, 20000))
	assert(betterAttraction > goodAttraction, "more return per money first")
	-- a paying station that money and credit cannot pay without a crisis
	globalPlayer.money = 550000
	assert(job:GetAttraction(newStation(500000, 3000000, 20000)) < 0, "not financeable: skipped")
	MY.GetCreditAvailable = oldCreditAvailable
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


-- ===== crisis mode =====

local function personalityRisk(risk)
	local p = AIPersonality()
	p.risk = risk
	return p
end


-- in debt beyond what the personality accepts, or with money and the
-- remaining credit line below the fixed costs of a day, the AI enters the
-- crisis mode
function Test_CrisisEntersOnDebt()
	local p = personalityRisk(5)
	local fixedCosts = 400000
	local finance = { money = 1000000, credit = 0, creditAvailable = 500000, fixedCosts = fixedCosts }
	local state, change = AIEvaluate.UpdateCrisis(nil, finance, p)
	LuaTest.AssertEquals(false, state.active, "enough money: no crisis")
	LuaTest.AssertEquals(nil, change, "no change")

	finance.money = -300000
	state, change = AIEvaluate.UpdateCrisis(state, finance, p)
	LuaTest.AssertEquals(true, state.active, "deep in debt: crisis")
	LuaTest.AssertEquals("enter", change, "entered")
	LuaTest.AssertEquals(1, state.entries, "counted")

	-- little money and the credit line nearly used up
	state = AIEvaluate.UpdateCrisis(nil, { money = 150000, credit = 900000, creditAvailable = 100000, fixedCosts = fixedCosts }, p)
	LuaTest.AssertEquals(true, state.active, "credit at the limit: crisis")
	-- little money, but credit to cover it
	state = AIEvaluate.UpdateCrisis(nil, { money = 150000, credit = 0, creditAvailable = 500000, fixedCosts = fixedCosts }, p)
	LuaTest.AssertEquals(false, state.active, "credit covers: no crisis")
	-- start of the game: small fixed costs, the levels have a floor
	state = AIEvaluate.UpdateCrisis(nil, { money = 20000, credit = 500000, creditAvailable = 0, fixedCosts = 10000 }, p)
	LuaTest.AssertEquals(true, state.active, "broke at the start: crisis")

	-- in a crisis no stations, auctions or licences beyond fillers
	globalPlayer = { crisis = { active = true }, hour = 10, maxTopicalityBlocksCount = 0 }
	local job = LuaTest.NewInstance(JobBidAuctions, { Task = { CurrentBudget = 1000000, blocksCount = 100 } })
	LuaTest.AssertEquals(false, job:IsBidding(), "no auctions")
	local buy = LuaTest.NewInstance(JobBuyMovies, { Task = { CurrentBudget = 1000000, blocksCount = 100 } })
	LuaTest.AssertEquals(false, buy:IsBuying(), "no licences with a stock")
	buy.Task.blocksCount = 10
	LuaTest.AssertEquals(true, buy:IsBuying(), "emergency fillers")
	globalPlayer.crisis = nil
	LuaTest.AssertEquals(true, job:IsBidding(), "auctions again after the crisis")
end


-- in a crisis the licence that pays least is sold for cash, even if its
-- sell worth is slightly positive
function Test_CrisisSellsWorstLicence()
	local job = LuaTest.NewInstance(JobSellMovies, { LogLevel = LOG_OFF })
	local movies = {
		{ Title = "good", luaId = 1, sellWorth = 200, sellPrice = 100 },
		{ Title = "weak", luaId = 2, sellWorth = 10, sellPrice = 100 },
		{ Title = "fair", luaId = 3, sellWorth = 50, sellPrice = 100 }
	}
	LuaTest.AssertEquals(0, #job:PickLicencesToSell(movies, {}, 4), "normally all are kept")
	local picked = job:PickLicencesToSell(movies, {}, 4, AIEvaluate.CRISIS_CASH_PREMIUM)
	LuaTest.AssertEquals(1, #picked, "crisis: one licence below the cash premium")
	LuaTest.AssertEquals("weak", picked[1].Title, "the one that pays least")
end


-- a risky personality accepts some debt before the crisis and leaves it
-- sooner; a cautious one enters early. In a crisis a risky AI still
-- takes medium-risk contracts, a cautious one only safe ones.
function Test_CrisisRiskTolerance()
	local fixedCosts = 400000
	local function entersAt(money, creditAvailable, risk)
		local state = AIEvaluate.UpdateCrisis(nil, { money = money, credit = 0, creditAvailable = creditAvailable, fixedCosts = fixedCosts }, personalityRisk(risk))
		return state.active
	end
	-- debt: risk 3 none, risk 5 half a day of fixed costs, risk 8 1.25 days
	LuaTest.AssertEquals(true, entersAt(-50000, 2000000, 3), "risk 3: any debt is a crisis")
	LuaTest.AssertEquals(false, entersAt(-50000, 2000000, 5), "risk 5: a little debt is tolerated")
	LuaTest.AssertEquals(true, entersAt(-300000, 2000000, 5), "risk 5: deeper debt is a crisis")
	LuaTest.AssertEquals(false, entersAt(-300000, 2000000, 8), "risk 8: deeper debt is tolerated")
	LuaTest.AssertEquals(true, entersAt(-600000, 2000000, 8), "risk 8: very deep debt is a crisis")
	-- cushion of money and credit: risk 3 1.4 days, risk 5 1 day, risk 8 0.4
	LuaTest.AssertEquals(true, entersAt(450000, 0, 3), "risk 3: enters with a thin cushion")
	LuaTest.AssertEquals(false, entersAt(450000, 0, 5), "risk 5: not yet")
	LuaTest.AssertEquals(true, entersAt(350000, 0, 5), "risk 5: below a day")
	LuaTest.AssertEquals(false, entersAt(350000, 0, 8), "risk 8: still enough")
	local enterLow = AIEvaluate.CrisisLevels(fixedCosts, personalityRisk(3))
	local enterHigh = AIEvaluate.CrisisLevels(fixedCosts, personalityRisk(8))
	assert(enterHigh < enterLow, "risky enters later")
	local _, _, hoursHigh = AIEvaluate.CrisisLevels(fixedCosts, personalityRisk(8))
	local _, _, hoursLow = AIEvaluate.CrisisLevels(fixedCosts, personalityRisk(3))
	assert(hoursHigh < hoursLow, "risky leaves sooner")

	assert(AIEvaluate.CrisisMaxFail(personalityRisk(8)) > 0.2, "risky: medium-risk contracts in a crisis")
	assert(AIEvaluate.CrisisMaxFail(personalityRisk(3)) <= 0.05, "cautious: only safe contracts")
	-- the ad agency in a crisis: drops what the personality finds too risky
	local function contract(minAudience)
		return {
			GetID = function() return minAudience end, GetProfit = function() return 30000 end,
			GetPenalty = function() return 30000 end, GetSpotCount = function() return 3 end,
			GetMinAudience = function() return minAudience end, GetLimitedToTargetGroup = function() return 0 end,
			GetDaysToFinish = function() return 1 end, GetLimitedToProgrammeGenre = function() return -1 end,
			GetLimitedToProgrammeFlag = function() return 0 end, GetForbiddenProgrammeFlag = function() return 0 end
		}
	end
	local slots = {}
	for i = 1, 7 do slots[i] = { audienceFor = function() return 100000 end, genre = 1, flags = 0 } end
	-- 7 slots each made with ~0.7: ~5 uses for 3 spots, fails with ~0.16
	local medium = contract(90000)
	local _, fail = AIEvaluate.ContractValue({ me = 1 }, medium, slots, personalityRisk(5))
	assert(fail > 0.1 and fail < 0.3, "medium risk: " .. fail)
	local function accepted(risk)
		local p = personalityRisk(risk)
		local value, fail = AIEvaluate.ContractValue({ me = 1, crisis = true }, medium, slots, p)
		return AIEvaluate.OfferAcceptable({ value = value, fail = fail }, p, true, 0)
	end
	assert(accepted(8), "risky takes it in a crisis")
	assert(not accepted(3), "cautious does not")
	-- the same rule outside a crisis, and with surplus spots
	local value, fail = AIEvaluate.ContractValue({ me = 1 }, medium, slots, personalityRisk(5))
	assert(AIEvaluate.OfferAcceptable({ value = value, fail = fail }, personalityRisk(5), false, 0), "no crisis: taken")
	assert(not AIEvaluate.OfferAcceptable({ value = value, fail = 0.2 }, personalityRisk(5), false, 3), "surplus spots too risky")
	assert(not AIEvaluate.OfferAcceptable({ value = 0, fail = 0 }, personalityRisk(5), false, 0), "no value")
	assert(not AIEvaluate.OfferAcceptable(nil, personalityRisk(5), false, 0), "not rated")
	assert(not AIEvaluate.GoodOffer({ value = 1, fail = 0.5 }, personalityRisk(5), false), "good: too risky")
	assert(AIEvaluate.GoodOffer({ value = 1, fail = 0.05 }, personalityRisk(5), false), "good: safe")
end


-- the crisis ends only after the money stayed above the exit level for
-- some hours; a relapse starts the count again
function Test_CrisisExitHysteresis()
	local p = personalityRisk(5)
	local fixedCosts = 400000
	local enter, exit, hours = AIEvaluate.CrisisLevels(fixedCosts, p)
	assert(exit > enter, "exit above enter")
	local state = { active = true, okHours = 0, entries = 1 }
	local finance = { money = math.floor((enter + exit) / 2), credit = 0, creditAvailable = 0, fixedCosts = fixedCosts }
	state = AIEvaluate.UpdateCrisis(state, finance, p)
	LuaTest.AssertEquals(true, state.active, "between the levels: still in crisis")
	finance.money = exit + 1000
	local change
	for i = 1, hours - 1 do
		state, change = AIEvaluate.UpdateCrisis(state, finance, p)
		LuaTest.AssertEquals(true, state.active, "recovering, hour " .. i)
	end
	-- relapse
	finance.money = enter + 1000
	state = AIEvaluate.UpdateCrisis(state, finance, p)
	LuaTest.AssertEquals(0, state.okHours, "count starts again")
	finance.money = exit + 1000
	for i = 1, hours do state, change = AIEvaluate.UpdateCrisis(state, finance, p) end
	LuaTest.AssertEquals(false, state.active, "recovered")
	LuaTest.AssertEquals("exit", change, "left")
	LuaTest.AssertEquals(1, state.entries, "entries kept")
end
