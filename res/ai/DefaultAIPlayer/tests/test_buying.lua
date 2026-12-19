-- Tests for value-based licence buying, auctions and selling
-- (AIEvaluate.LicenceWorth/MaxBid/SellWorth and their use in
-- TaskMovieDistributor/TaskArchive)

LoadAIModule("CommonObjects")
LoadAIModule("AIProfile")
LoadAIModule("AIEvaluate")
LoadAIModule("TaskMovieDistributor")
LoadAIModule("TaskArchive")
LoadAIModule("TaskSchedule")

local GENRE_HORROR = 12


-- a stub licence: attraction by hour, price; full topicality
local function newLicence(id, attractionByHour, price, fields)
	local licence = { Id = id, attraction = attractionByHour, loss = 0, blocks = 1, price = price,
		episodes = 1, genre = 1, topicality = 1, maxTopicality = 1 }
	for k, v in pairs(fields or {}) do licence[k] = v end
	return licence
end


-- slot classes (night, morning, afternoon, early evening, prime) with the
-- value per block of the owned licence filling them anyway (0 = gap)
local function newClasses(alternatives)
	local classes = {}
	for _, hour in ipairs({2, 9, 14, 18, 20}) do
		table.insert(classes, { hour = hour, alternative = (alternatives and alternatives[hour]) or 0 })
	end
	return classes
end


-- an env whose audience is "attraction at that hour x 1 million"
local function newEnv(fields)
	local env = {
		day = 3,
		me = 1,
		memory = {},
		phase = "mid",
		moneyPerViewer = 0.1,
		defaultStrength = function(hour) return 0.2 end,
		potentialShare = function(day, hour) return 0.3 end,
		getPastShare = function(playerID, day, hour) return -1 end,
		blocks = function(licence) return licence.blocks end,
		topicalityLoss = function(licence) return licence.loss end,
		-- no image term: values are plain audience money
		imageFactor = function(licence) return 0 end,
		predict = function(licence, day, hour, prev, prevNews, opponents)
			local attraction = licence.attraction[hour] or 0
			return attraction * 1000000, nil
		end,
		price = function(licence) return licence.price end,
		episodes = function(licence) return licence.episodes end,
		genreOf = function(licence) return licence.genre end,
		broadcastLimit = function(licence) return licence.limit end,
		sellPrice = function(licence) return licence.price end,
		slotClasses = newClasses()
	}
	for k, v in pairs(fields or {}) do env[k] = v end
	return env
end


local function newSkill(planDays)
	local skill = AISkill()
	skill.planDays = planDays or 2
	skill.mistakeRate = 0
	return skill
end


local function newPersonality(risk)
	local personality = AIPersonality()
	personality.risk = risk or 5
	return personality
end



-- the price counts: same value, cheaper licence -> more worth; the
-- buying order follows worth per money, not the absolute worth
function Test_WorthUsesPricePerValue()
	local env = newEnv()
	local cheap = newLicence(1, { [20] = 0.3 }, 100000)
	local expensive = newLicence(2, { [20] = 0.3 }, 200000)
	local worthCheap = AIEvaluate.LicenceWorth(env, cheap, newPersonality(), newSkill())
	local worthExpensive = AIEvaluate.LicenceWorth(env, expensive, newPersonality(), newSkill())
	assert(worthCheap > worthExpensive, "price ignored: " .. worthCheap .. " vs " .. worthExpensive)
	-- the difference is the part of the price not coming back by a later sale
	LuaTest.AssertNear(100000 * (1 - AIEvaluate.RESALE_SHARE), worthCheap - worthExpensive, 0.01, "price difference")

	-- three times the value for four times the price comes later
	local bigTicket = newLicence(3, { [20] = 0.9 }, 400000)
	local worthBig = AIEvaluate.LicenceWorth(env, bigTicket, newPersonality(), newSkill())
	assert(worthBig > worthCheap, "test setup: big ticket must have more absolute worth")
	local ranked = AIEvaluate.RankByWorthPerMoney(env, { bigTicket, cheap }, newPersonality(), newSkill())
	LuaTest.AssertEquals(cheap, ranked[1].licence, "best worth per money first")
	LuaTest.AssertEquals(bigTicket, ranked[2].licence, "second")

	-- no value at all: buying only costs
	local useless = newLicence(4, {}, 100000)
	assert(AIEvaluate.LicenceWorth(env, useless, newPersonality(), newSkill()) < 0, "a licence without value has negative worth")
end


-- gap analysis: without an own film for 20:00 a licence fitting 20:00 is
-- worth more than when a good film is ready for that slot anyway
function Test_GapRaisesWorth()
	local film = newLicence(1, { [18] = 0.05, [20] = 0.3 }, 100000)

	local gapEnv = newEnv({ slotClasses = newClasses({ [18] = 30000, [20] = 0 }) })
	local fullEnv = newEnv({ slotClasses = newClasses({ [18] = 30000, [20] = 28000 }) })
	local worthGap = AIEvaluate.LicenceWorth(gapEnv, film, newPersonality(), newSkill())
	local worthFull = AIEvaluate.LicenceWorth(fullEnv, film, newPersonality(), newSkill())
	assert(worthGap > worthFull, "gap ignored: " .. worthGap .. " vs " .. worthFull)
	assert(worthGap > 0, "filling the gap pays: " .. worthGap)
	assert(worthFull < 0, "no gap, little gain: " .. worthFull)

	-- the first broadcast fills the gap; buying it closes the gap
	local _, used = AIEvaluate.LicenceGrossValue(gapEnv, film, newPersonality(), newSkill())
	LuaTest.AssertEquals(20, used[1].hour, "the gap hour")
	LuaTest.AssertEquals(0, used[1].day, "right away")
	AIEvaluate.ReserveSlots(used)
	local worthAfter = AIEvaluate.LicenceWorth(gapEnv, film, newPersonality(), newSkill())
	assert(worthAfter < worthGap, "a reserved class is no gap any more")

	-- series: every episode is broadcast (first runs on following days)
	local series = newLicence(2, { [20] = 0.3 }, 150000, { episodes = 10 })
	local single = newLicence(3, { [20] = 0.3 }, 150000)
	local grossSeries, seriesBroadcasts = AIEvaluate.LicenceGrossValue(newEnv(), series, newPersonality(), newSkill())
	local grossSingle = AIEvaluate.LicenceGrossValue(newEnv(), single, newPersonality(), newSkill())
	assert(#seriesBroadcasts > 10, "all episodes count: " .. #seriesBroadcasts)
	assert(grossSeries > grossSingle, "ten episodes are worth more than one film")

	-- live licences start at their live slot, even beyond the plan days
	local live = newLicence(4, { [15] = 0.3, [20] = 0.3 }, 100000)
	local liveEnv = newEnv({ liveSlot = function(licence)
		if licence == live then return { day = 6, hour = 15, alternative = 0 } end
		return nil
	end })
	local _, liveBroadcasts = AIEvaluate.LicenceGrossValue(liveEnv, live, newPersonality(), newSkill())
	LuaTest.AssertEquals(15, liveBroadcasts[1].hour, "at the live hour")
	LuaTest.AssertEquals(3, liveBroadcasts[1].day, "on the live day (3 days ahead)")
end


-- every broadcast hour counts, not only prime time: an afternoon slot
-- without an owned fit raises the worth of an afternoon licence; in
-- classic mode only the window hours are slot classes
function Test_GapAcrossAllSlots()
	local afternoonShow = newLicence(1, { [14] = 0.15, [20] = 0.15 }, 60000)
	local uncovered = newEnv({ slotClasses = newClasses({ [14] = 0, [18] = 40000, [20] = 40000 }) })
	local covered = newEnv({ slotClasses = newClasses({ [14] = 14000, [18] = 40000, [20] = 40000 }) })
	local worthUncovered = AIEvaluate.LicenceWorth(uncovered, afternoonShow, newPersonality(), newSkill())
	local worthCovered = AIEvaluate.LicenceWorth(covered, afternoonShow, newPersonality(), newSkill())
	assert(worthUncovered > worthCovered, "afternoon gap ignored: " .. worthUncovered .. " vs " .. worthCovered)
	assert(worthUncovered > 0, "filling the afternoon pays: " .. worthUncovered)
	local _, used = AIEvaluate.LicenceGrossValue(uncovered, afternoonShow, newPersonality(), newSkill())
	LuaTest.AssertEquals(14, used[1].hour, "goes to the afternoon")

	-- 24h mode: the classes cover all 24 hours (stubs restored below)
	local savedRules = { IsClassicMode = TVT.Rules.IsClassicMode, IsBroadcastHour = TVT.Rules.IsBroadcastHour,
		GetEveningHourCount = TVT.Rules.GetEveningHourCount }
	TVT.Rules.IsClassicMode = function() return 0 end
	local hours = 0
	for _, class in ipairs(TaskMovieDistributor.SlotClasses()) do
		hours = hours + class.hours
		assert(class.hour >= 0 and class.hour <= 23, "representative hour")
	end
	LuaTest.AssertEquals(24, hours, "24h mode: all hours")

	-- classic mode: one class per window hour (here 18-23)
	TVT.Rules.IsClassicMode = function() return 1 end
	TVT.Rules.IsBroadcastHour = function(hour) if hour >= 18 and hour <= 23 then return 1 end return 0 end
	TVT.Rules.GetEveningHourCount = function() return 6 end
	local classic = TaskMovieDistributor.SlotClasses()
	LuaTest.AssertEquals(6, #classic, "classic: window hours")
	for i, class in ipairs(classic) do
		LuaTest.AssertEquals(17 + i, class.hour, "classic class hour")
		LuaTest.AssertEquals(1, class.hours, "one hour per class")
	end
	TVT.Rules.IsClassicMode = savedRules.IsClassicMode
	TVT.Rules.IsBroadcastHour = savedRules.IsBroadcastHour
	TVT.Rules.GetEveningHourCount = savedRules.GetEveningHourCount
end


-- a licence is bought once and broadcast several times: a licence whose
-- topicality recovers (reruns) at a moderate price beats a slightly
-- better one-shot licence at a higher price; reruns move to cheaper slots
-- as topicality drops
function Test_RerunValueCounts()
	local env = newEnv()
	local rerunnable = newLicence(1, { [20] = 0.3 }, 200000)
	local oneShot = newLicence(2, { [20] = 0.33 }, 260000, { limit = 1 })
	local worthRerun = AIEvaluate.LicenceWorth(env, rerunnable, newPersonality(), newSkill())
	local worthOneShot = AIEvaluate.LicenceWorth(env, oneShot, newPersonality(), newSkill())
	assert(worthRerun > worthOneShot, "reruns ignored: " .. worthRerun .. " vs " .. worthOneShot)
	local _, broadcasts = AIEvaluate.LicenceGrossValue(env, rerunnable, newPersonality(), newSkill())
	assert(#broadcasts >= 3, "several broadcasts counted: " .. #broadcasts)
	local _, oneBroadcast = AIEvaluate.LicenceGrossValue(env, oneShot, newPersonality(), newSkill())
	LuaTest.AssertEquals(1, #oneBroadcast, "broadcast limit")
	-- later broadcasts are worth less (topicality, discount)
	assert(broadcasts[#broadcasts].value < broadcasts[1].value, "reruns have less topicality")

	-- slow topicality refresh: prime first, the later reruns go to the afternoon
	local film = newLicence(3, { [14] = 0.15, [20] = 0.5 }, 200000)
	local slowEnv = newEnv({
		slotClasses = newClasses({ [20] = 25000 }),
		topicalityRefresh = function(licence, maxTopicality) return 0.02 end
	})
	local _, path = AIEvaluate.LicenceGrossValue(slowEnv, film, newPersonality(), newSkill())
	LuaTest.AssertEquals(20, path[1].hour, "first run in prime time")
	LuaTest.AssertEquals(14, path[#path].hour, "late rerun in the afternoon")

	-- the engine topicality rules: cut per broadcast, daily refresh, lower maximum
	local tops = AIEvaluate.TopicalityPath(1, 1, 0, {0, 1, 8})
	LuaTest.AssertNear(1, tops[1], 0.0001, "fresh")
	assert(tops[2] < 0.8, "one day after a broadcast still cut: " .. tops[2])
	assert(tops[3] > tops[2] and tops[3] <= 0.97 + 0.0001, "refreshed up to the lower maximum: " .. tops[3])
end


-- genres are weighted by the personality, never banned at random
function Test_NoRandomGenreBan()
	local job = LuaTest.NewInstance(JobBuyMovies, { LogLevel = LOG_OFF })
	local horror = {
		GetId = function() return 77 end,
		GetGenre = function() return GENRE_HORROR end
	}
	TaskMovieDistributor.ForgetWorths()
	TaskMovieDistributor.RememberWorth(77, { worth = 150000, gross = 250000, perMoney = 1.5, allowed = true, used = { { nearTerm = true, gain = 1000 } } })

	-- the old code skipped 75 % of all horror films; a random source
	-- returning its maximum triggered every ban
	local oldRandom = math.random
	math.random = function(m, n)
		if n ~= nil then return n end
		if m ~= nil then return m end
		return 0.999
	end
	local ok, result = pcall(function() return job:shouldBuyMovie(horror) end)
	math.random = oldRandom
	assert(ok, tostring(result))
	LuaTest.AssertEquals(1, result, "horror with positive worth is bought")

	TaskMovieDistributor.RememberWorth(77, { worth = -1, gross = 99000, perMoney = -0.00001, allowed = true })
	LuaTest.AssertEquals(0, job:shouldBuyMovie(horror), "negative worth is not bought")
	-- money has other uses: a tiny worth for the price is not enough
	TaskMovieDistributor.RememberWorth(77, { worth = 1000, gross = 101000, perMoney = 0.01, allowed = true })
	LuaTest.AssertEquals(0, job:shouldBuyMovie(horror), "worth below the minimum per money")
	-- worth only in later weeks: buy later
	TaskMovieDistributor.RememberWorth(77, { worth = 150000, gross = 250000, perMoney = 1.5, allowed = true, used = { { nearTerm = false, gain = 1000 } } })
	LuaTest.AssertEquals(0, job:shouldBuyMovie(horror), "no use within the plan days")
	TaskMovieDistributor.ForgetWorths()

	-- the genre weight of the personality scales the gain
	local env = newEnv()
	local film = newLicence(1, { [20] = 0.3 }, 150000, { genre = GENRE_HORROR })
	local neutral = newPersonality()
	local horrorFan = newPersonality()
	horrorFan.genreWeights[GENRE_HORROR] = 1.5
	local horrorHater = newPersonality()
	horrorHater.genreWeights[GENRE_HORROR] = 0.5
	local worthNeutral = AIEvaluate.LicenceWorth(env, film, neutral, newSkill())
	assert(AIEvaluate.LicenceWorth(env, film, horrorFan, newSkill()) > worthNeutral, "liked genre worth more")
	local worthHater = AIEvaluate.LicenceWorth(env, film, horrorHater, newSkill())
	assert(worthHater < worthNeutral, "disliked genre worth less")
	-- a weight, not a ban: a disliked genre still has a value
	local grossHater = AIEvaluate.LicenceGrossValue(env, film, horrorHater, newSkill())
	assert(grossHater > 150000 * AIEvaluate.RESALE_SHARE, "disliked genre keeps a gain")
end


-- the highest bid stays below the break-even price (price + worth); a
-- more risky personality goes closer to it
function Test_MaxBidBelowWorth()
	local env = newEnv()
	local film = newLicence(1, { [20] = 0.5 }, 100000)
	local skill = newSkill()
	local worth = AIEvaluate.LicenceWorth(env, film, newPersonality(5), skill)
	local breakEven = film.price + worth

	local careful = AIEvaluate.MaxBid(env, film, newPersonality(3), skill)
	local risky = AIEvaluate.MaxBid(env, film, newPersonality(8), skill)
	assert(careful < breakEven, "careful bid " .. careful .. " not below break-even " .. breakEven)
	assert(risky < breakEven, "risky bid " .. risky .. " not below break-even " .. breakEven)
	assert(risky > careful, "risk raises the bid: " .. risky .. " vs " .. careful)
	-- auctions start at 75 % of the price
	assert(careful > 0.75 * film.price, "a licence with worth gets bids")
	-- buying at the highest bid still passes the worth-per-money minimum
	local gross = AIEvaluate.LicenceGrossValue(env, film, newPersonality(8), skill)
	assert(AIEvaluate.IsWorthBuying(gross - risky, risky), "highest bid still worth buying")
	LuaTest.AssertEquals(math.floor(careful), careful, "bids are whole money")

	-- no value: the bid stays below what a sale brings back
	local useless = newLicence(2, {}, 100000)
	assert(AIEvaluate.MaxBid(env, useless, newPersonality(8), skill) < 100000 * AIEvaluate.RESALE_SHARE, "no value, low bid")
end


-- worn out (low topicality, so few viewers) and expensive: selling beats
-- keeping; a fresh licence with viewers is kept
function Test_SellWhenWornOut()
	-- prime is covered by licence 1; without it a weak licence (5000)
	-- steps in. The afternoon is covered by others.
	local classes = newClasses({ [14] = 8000, [20] = 20000 })
	for _, class in ipairs(classes) do
		class.nextAlternative = class.alternative
		class.coveredBy = {}
		if class.hour == 20 then class.nextAlternative = 5000; class.coveredBy = { [1] = true } end
	end
	local env = newEnv({ slotClasses = classes })
	local skill = newSkill()
	local covering = newLicence(1, { [14] = 0.1, [20] = 0.3 }, 100000, { loss = 4000 })
	local surplus = newLicence(3, { [14] = 0.1, [20] = 0.3 }, 100000, { loss = 4000 })
	local wornOut = newLicence(2, { [14] = 0.01, [20] = 0.02 }, 100000, { loss = 1000, topicality = 0.3, maxTopicality = 0.4, timesRun = 6 })
	local keepCovering = AIEvaluate.SellWorth(env, covering, nil, skill)
	local keepSurplus = AIEvaluate.SellWorth(env, surplus, nil, skill)
	local keepWornOut = AIEvaluate.SellWorth(env, wornOut, nil, skill)
	-- the gain over what fills the slot anyway counts, not the plain value
	assert(keepCovering > 0, "a licence covering prime is kept: " .. keepCovering)
	assert(keepSurplus < keepCovering, "the same film as surplus is worth less: " .. keepSurplus)
	assert(keepSurplus < 0, "a surplus licence is sold: " .. keepSurplus)
	assert(keepWornOut < 0, "worn out licence is sold: " .. keepWornOut)

	-- among candidates the most negative is chosen
	local job = LuaTest.NewInstance(JobSellMovies, { LogLevel = LOG_OFF })
	local movies = {
		{ Title = "covering", sellWorth = keepCovering },
		{ Title = "surplus", sellWorth = keepSurplus },
		{ Title = "worn", sellWorth = keepWornOut }
	}
	local expected = "worn"
	if keepSurplus < keepWornOut then expected = "surplus" end
	LuaTest.AssertEquals(expected, job:FindLicenceToSell(movies).Title, "most negative sell worth")
	LuaTest.AssertEquals(nil, job:FindLicenceToSell({ movies[1] }), "nothing to sell")

	-- planned (or airing) and never broadcast licences are not sellable
	LuaTest.AssertEquals(true, job:IsSellable({ timesRun = 2, planned = 0 }), "run, not planned")
	LuaTest.AssertEquals(false, job:IsSellable({ timesRun = 2, planned = 1 }), "planned stays")
	LuaTest.AssertEquals(false, job:IsSellable({ timesRun = 0, planned = 0 }), "never run stays")
end


-- a dealer purchase drops all ratings (new coverage); the auction job
-- rates its licences again and still bids, also after being outbid
function Test_AuctionBidsAfterDealerPurchase()
	globalPlayer = { hour = 20 }
	local entry = { worth = 200000, gross = 300000, perMoney = 2, maxBid = 150000, used = {}, allowed = true, rated = true }
	local rated = 0
	local auction = { GetId = function() return 55 end, GetTitle = function() return "auction" end }
	local task = {
		CurrentBudget = 1000000, CurrentBargainBudget = 1000000, blocksCount = 48,
		MoviesAtAuctioneer = { auction },
		PayFromBudget = function(self, money) self.CurrentBudget = self.CurrentBudget - money end,
		AppraiseWithLimits = function(self, licence) rated = rated + 1; return entry end,
		BuyReserve = function(self, money) return 100000 end
	}
	local money = 2000000
	TVT.GetMoney = function() return money end
	local nextBid, highest, bids = 100000, 2, 0
	TVT.md_getAuctionProgrammeLicenceBlockIndex = function(id) return 0 end
	TVT.md_GetAuctionProgrammeLicenceNextBid = function(index) return nextBid end
	TVT.md_GetAuctionProgrammeLicenceHighestBidder = function(index) return highest end
	TVT.md_doBidAuctionProgrammeLicence = function(id) bids = bids + 1; highest = TVT.ME end

	-- the dealer purchase of this visit dropped the ratings
	TaskMovieDistributor.ForgetWorths()
	local job = LuaTest.NewInstance(JobBidAuctions, { LogLevel = LOG_OFF, Task = task })
	local oldRandom = math.random
	-- late enough in the day: no waiting
	math.random = function(m, n) return m or 0 end
	job:Prepare({})
	job:Tick()
	LuaTest.AssertEquals(1, bids, "bids although the ratings were dropped")
	assert(rated >= 1, "auction licence rated again")

	-- outbid below the highest bid: bid again
	highest = 3
	nextBid = 140000
	TaskMovieDistributor.OnOutbid({ GetID = function() return 55 end }, 130000)
	job:Tick()
	LuaTest.AssertEquals(2, bids, "bids again below the highest bid")

	-- next bid above the highest bid: stop
	highest = 3
	nextBid = 160000
	job:Tick()
	LuaTest.AssertEquals(2, bids, "no bid above the highest bid")

	-- a bid that would eat the money reserve is not placed
	nextBid = 140000
	money = 200000
	job:Tick()
	math.random = oldRandom
	LuaTest.AssertEquals(2, bids, "auctions keep the reserve")
end


-- a series competes with own licences for the same slots: after the
-- coverage days a new licence replaces an average own one (long alternative)
function Test_SeriesCompetesWithOwnStock()
	local series = newLicence(1, { [20] = 0.2 }, 200000, { episodes = 13 })
	local free = newEnv({ slotClasses = newClasses({ [20] = 5000 }) })
	local classes = newClasses({ [20] = 5000 })
	for _, class in ipairs(classes) do class.longAlternative = class.alternative end
	classes[5].longAlternative = 18000
	local stocked = newEnv({ slotClasses = classes })
	local grossFree = AIEvaluate.LicenceGrossValue(free, series, nil, newSkill())
	local grossStocked = AIEvaluate.LicenceGrossValue(stocked, series, nil, newSkill())
	assert(grossStocked < 0.5 * grossFree, "own stock ignored after the plan days: " .. grossStocked .. " vs " .. grossFree)
end


-- the schedule airs a worn former prime film in a cheap slot rather than
-- a fresh filler: its topicality loss (price x topicality) is small
function Test_WornPrimeFilmBeatsFreshFiller()
	local function engineLicence(price) return { GetPrice = function() return price end } end
	local env = newEnv({ topicalityLoss = TaskSchedule.TopicalityLoss })
	local wornPrime = newLicence(1, { [14] = 0.12, [20] = 0.2 }, 120000, { topicality = 0.2, maxTopicality = 0.5, licence = engineLicence(120000) })
	local freshFiller = newLicence(2, { [14] = 0.10, [20] = 0.1 }, 40000, { topicality = 1, maxTopicality = 1, licence = engineLicence(40000) })
	local freshPrime = newLicence(3, { [14] = 0.2, [20] = 0.5 }, 150000, { topicality = 1, maxTopicality = 1, licence = engineLicence(150000) })
	local skill = newSkill()
	LuaTest.AssertEquals(wornPrime, (AIEvaluate.BestForSlot(env, { freshFiller, wornPrime }, 3, 14, nil, nil, skill, math.random)), "worn film in the afternoon")
	LuaTest.AssertEquals(freshPrime, (AIEvaluate.BestForSlot(env, { freshPrime, wornPrime }, 3, 20, nil, nil, skill, math.random)), "fresh film at prime")
end


-- Betty: erotic and trash fillers lose worth, culture gains; weights
-- only (an erotic film with a big gap value is still worth buying)
function Test_BettyWeightsWorth()
	LuaTest.AssertEquals(-20, AIEvaluate.BettyPoints({ blocks = 1, eroticGenre = true }), "erotic genre")
	LuaTest.AssertEquals(0, AIEvaluate.BettyPoints({ blocks = 1, eroticGenre = true, women = true }), "erotic for women")
	LuaTest.AssertEquals(-3, AIEvaluate.BettyPoints({ blocks = 1, trash = true }), "trash")
	LuaTest.AssertNear(30, AIEvaluate.BettyPoints({ blocks = 1, culture = true, quality = 0.3 }), 0.001, "culture")
	LuaTest.AssertNear(-20 * 1.1, AIEvaluate.BettyPoints({ blocks = 2, eroticGenre = true }), 0.001, "two blocks")

	local env = newEnv({ bettyPointsOf = function(licence) return AIEvaluate.BettyPoints(licence.betty) end })
	local plain = newLicence(1, { [20] = 0.3 }, 50000, { betty = {} })
	local erotic = newLicence(2, { [20] = 0.3 }, 50000, { betty = { eroticGenre = true } })
	local trash = newLicence(3, { [20] = 0.3 }, 50000, { betty = { trash = true } })
	local culture = newLicence(4, { [20] = 0.3 }, 50000, { betty = { culture = true, quality = 0.3 } })
	local skill = newSkill()
	local p = newPersonality()
	local wPlain = AIEvaluate.LicenceWorth(env, plain, p, skill)
	local wErotic = AIEvaluate.LicenceWorth(env, erotic, p, skill)
	local wTrash = AIEvaluate.LicenceWorth(env, trash, p, skill)
	local wCulture = AIEvaluate.LicenceWorth(env, culture, p, skill)
	assert(wErotic < wTrash and wTrash < wPlain and wPlain < wCulture, "Betty order: " .. wErotic .. " " .. wTrash .. " " .. wPlain .. " " .. wCulture)
	local cheapErotic = newLicence(5, { [20] = 0.3 }, 5000, { betty = { eroticGenre = true } })
	local wCheap = AIEvaluate.LicenceWorth(env, cheapErotic, p, skill)
	assert(wCheap > 0, "weighted, not banned: " .. wCheap)

	-- an image-minded personality weighs Betty more
	local imageMinded = newPersonality()
	imageMinded.profitImage = 90
	local moneyMinded = newPersonality()
	moneyMinded.profitImage = 10
	assert(AIEvaluate.BettyFactor(-3, 20, imageMinded, "mid") < AIEvaluate.BettyFactor(-3, 20, moneyMinded, "mid"), "personality weighs Betty")
	assert(AIEvaluate.BettyFactor(-1000, 20, imageMinded, "mid") >= AIEvaluate.BETTY_FACTOR_MIN, "bounded")
	-- the engine's hour modifier: more at prime time, less at night
	assert(AIEvaluate.BettyFactor(-3, 20, p, "mid") < AIEvaluate.BettyFactor(-3, 3, p, "mid"), "prime time counts more")
end


-- the schedule weighs Betty too (ProgrammeValue): at prime time a plain
-- film beats an erotic one with a little more audience; with far more
-- audience the erotic one still wins (a weight, no ban)
function Test_ScheduleWeighsBetty()
	local env = newEnv({ bettyPointsOf = function(licence) return AIEvaluate.BettyPoints(licence.betty) end })
	local p = newPersonality()
	local plain = newLicence(1, { [20] = 0.30 }, 50000, { betty = {} })
	local erotic = newLicence(2, { [20] = 0.33 }, 50000, { betty = { eroticGenre = true } })
	local best = AIEvaluate.BestForSlot(env, { erotic, plain }, 3, 20, nil, p, newSkill())
	LuaTest.AssertEquals(1, best.Id, "plain film at prime time")
	local strongErotic = newLicence(3, { [20] = 1.2 }, 50000, { betty = { eroticGenre = true } })
	best = AIEvaluate.BestForSlot(env, { strongErotic, plain }, 3, 20, nil, p, newSkill())
	LuaTest.AssertEquals(3, best.Id, "weighted, not banned")
	local culture = newLicence(4, { [20] = 0.28 }, 50000, { betty = { culture = true, quality = 0.3 } })
	best = AIEvaluate.BestForSlot(env, { plain, culture }, 3, 20, nil, p, newSkill())
	LuaTest.AssertEquals(4, best.Id, "culture preferred at a small audience loss")
end


-- the coverage window is the same for every skill: planDays only sets how
-- far broadcasts count fully, not which ones are "near term"
function Test_CoverageIndependentOfPlanDays()
	local env = newEnv({ slotClasses = newClasses({ [20] = 5000 }) })
	local series = newLicence(1, { [20] = 0.2 }, 100000, { episodes = 6 })
	local _, usedNormal = AIEvaluate.LicenceGrossValue(env, series, nil, newSkill(2))
	local _, usedHard = AIEvaluate.LicenceGrossValue(env, series, nil, newSkill(3))
	local nearNormal, nearHard = 0, 0
	for _, u in ipairs(usedNormal) do if u.nearTerm then nearNormal = nearNormal + 1 end end
	for _, u in ipairs(usedHard) do if u.nearTerm then nearHard = nearHard + 1 end end
	LuaTest.AssertEquals(nearNormal, nearHard, "same near-term broadcasts")
	LuaTest.AssertEquals(AIEvaluate.COVERAGE_DAYS, nearNormal, "one per coverage day")
end


-- licences are never bought into the reserve (running costs, expansion)
function Test_BuyKeepsReserve()
	local p = newPersonality()
	p.expansionDrive = 5
	local reserve = AIEvaluate.BuyReserve(1000000, 50000, p)
	LuaTest.AssertNear(AIEvaluate.RESERVE_DAYS * 50000 + 5 * AIEvaluate.RESERVE_SHARE_PER_EXPANSION * 1000000, reserve, 0.01, "fixed costs plus expansion share")
	local eager = newPersonality()
	eager.expansionDrive = 10
	assert(AIEvaluate.BuyReserve(1000000, 50000, eager) > reserve, "expansion drive keeps more")
	assert(AIEvaluate.CanAfford(1000000 - reserve, 1000000, reserve), "affordable")
	assert(not AIEvaluate.CanAfford(1000000 - reserve + 1, 1000000, reserve), "would eat the reserve")
	assert(not AIEvaluate.CanAfford(100000, 50000, 0), "never into credit")
end


-- a poor AI with a near-empty archive still buys a cheap filler (the
-- reserve shrinks with the stock: an outage is worse); with a full archive
-- the same purchase keeps the reserve
local function buyTickWithStock(blocksCount, money, hour)
	globalPlayer = {
		hour = hour or 6, money = money, maxTopicalityBlocksCount = 0, coverage = 0.3,
		Budget = { CurrentFixedCosts = 1000000 }, Personality = newPersonality()
	}
	local bought = 0
	local filler = {
		GetId = function() return 77 end, GetTitle = function() return "filler" end,
		GetPrice = function() return 60000 end, isSingle = function() return 1 end,
		GetQuality = function() return 0.3 end, GetMaxTopicality = function() return 1 end,
		GetData = function() return { GetBlocks = function() return 2 end, IsCulture = function() return 0 end } end,
		GetSubLicenceCount = function() return 0 end
	}
	local entry = { worth = 50000, gross = 110000, perMoney = 0.8, maxBid = 80000, used = {}, allowed = true, rated = true }
	local task = LuaTest.NewInstance(TaskMovieDistributor, {
		CurrentBudget = 1000000, CurrentBargainBudget = 1000000, blocksCount = blocksCount,
		MoviesAtDistributor = { filler },
		PayFromBudget = function(self, m) self.CurrentBudget = self.CurrentBudget - m end,
		AppraiseWithLimits = function(self, licence) return entry end
	})
	TVT.GetMoney = function() return money end
	TVT.md_doBuyProgrammeLicence = function(id) bought = bought + 1; return TVT.RESULT_OK end
	TaskMovieDistributor.ForgetWorths()
	local job = LuaTest.NewInstance(JobBuyMovies, { LogLevel = LOG_OFF, Task = task })
	job.shouldBuyMovie = function(self, movie) return 1 end
	job:Prepare({})
	job:Tick()
	return bought
end

function Test_EmergencyBuyIgnoresReserve()
	-- 300k money, 1M fixed costs per day: the full reserve is above 500k
	LuaTest.AssertEquals(1, buyTickWithStock(4, 300000), "near-empty archive buys a filler")
	LuaTest.AssertEquals(0, buyTickWithStock(200, 300000), "full archive keeps the reserve")
	LuaTest.AssertEquals(0, buyTickWithStock(4, 50000), "never into credit")
	local p = newPersonality()
	assert(AIEvaluate.BuyReserve(300000, 1000000, p, 30) > AIEvaluate.BuyReserve(300000, 1000000, p, 4), "reserve grows back with the stock")
	LuaTest.AssertNear(AIEvaluate.BuyReserve(300000, 1000000, p), AIEvaluate.BuyReserve(300000, 1000000, p, 200), 0.01, "full stock: full reserve")
end


-- a purchase must not overdraw the account at midnight: the part of the
-- day's fixed costs due by the hour stays in any case (nothing in the
-- morning, all of them at night - they are paid in full at midnight);
-- an emergency purchase still gives up the reserve beyond that
function Test_EmergencyBuyKeepsMidnightCosts()
	local p = newPersonality()
	p.expansionDrive = 5
	local fixedCosts = 1000000
	LuaTest.AssertEquals(0, AIEvaluate.FixedCostsDayShare(6), "morning: a day of income ahead")
	LuaTest.AssertNear(16 / 24, AIEvaluate.FixedCostsDayShare(12), 0.0001, "noon")
	LuaTest.AssertEquals(1, AIEvaluate.FixedCostsDayShare(21), "night: all of it")
	LuaTest.AssertEquals(0, AIEvaluate.BuyReserve(300000, fixedCosts, p, 0, 6), "empty archive in the morning: no reserve")
	LuaTest.AssertNear(fixedCosts, AIEvaluate.BuyReserve(300000, fixedCosts, p, 0, 21), 0.01, "empty archive at night: the full fixed costs stay")
	LuaTest.AssertNear(fixedCosts, AIEvaluate.BuyReserve(300000, fixedCosts, p, 200, 21), 0.01, "full stock at night: the fixed costs are above the reserve")
	LuaTest.AssertNear(AIEvaluate.BuyReserve(300000, fixedCosts, p, 200), AIEvaluate.BuyReserve(300000, fixedCosts, p, 200, 6), 0.01, "full stock in the morning: the reserve")
	LuaTest.AssertNear(AIEvaluate.BuyReserve(300000, fixedCosts, p, 4), AIEvaluate.BuyReserve(300000, fixedCosts, p, 4, 6), 0.01, "without hour: as in the morning")
	-- a big account: the reserve (half a day + expansion share) is above the costs due at noon
	LuaTest.AssertNear(AIEvaluate.BuyReserve(5000000, fixedCosts, p, 200), AIEvaluate.BuyReserve(5000000, fixedCosts, p, 200, 12), 0.01, "reserve above the share due")

	-- the filler costs 60k: at night 300k do not leave the 1M due at midnight
	LuaTest.AssertEquals(1, buyTickWithStock(4, 300000, 6), "morning: buys the filler")
	LuaTest.AssertEquals(0, buyTickWithStock(4, 300000, 21), "night: would overdraw at midnight")
	LuaTest.AssertEquals(0, buyTickWithStock(4, 1050000, 21), "night: 990k left are below the 1M due")
	LuaTest.AssertEquals(1, buyTickWithStock(4, 1070000, 21), "night with the fixed costs covered: buys")
	LuaTest.AssertEquals(1, buyTickWithStock(200, 1070000, 21), "full archive: the costs due are the reserve at night")
end


-- several sales per visit: after one sale, a licence covering the same
-- class stays (the ratings assumed the other one kept)
function Test_OneSalePerCoveredClass()
	local job = LuaTest.NewInstance(JobSellMovies, { LogLevel = LOG_OFF })
	local classes = { { coveredBy = { [1] = true, [2] = true } }, { coveredBy = { [3] = true } } }
	local movies = {
		{ Title = "a", luaId = 1, sellWorth = -50 },
		{ Title = "b", luaId = 2, sellWorth = -40 },
		{ Title = "c", luaId = 3, sellWorth = -30 },
		{ Title = "d", luaId = 4, sellWorth = -20 },
		{ Title = "keep", luaId = 5, sellWorth = 10 }
	}
	local picked = job:PickLicencesToSell(movies, classes, 4)
	local titles = {}
	for _, vm in ipairs(picked) do table.insert(titles, vm.Title) end
	LuaTest.AssertEquals("a,c,d", table.concat(titles, ","), "b covers a's class")
	LuaTest.AssertEquals(1, #job:PickLicencesToSell(movies, classes, 1), "at most maxCount")
end



-- ===== values kept per licence (cost per tick) =====

-- an env counting its audience predictions
local function newCountingEnv(fields)
	local env = newEnv(fields)
	env.predictions = 0
	local predict = env.predict
	env.predict = function(licence, ...)
		env.predictions = env.predictions + 1
		return predict(licence, ...)
	end
	return env
end


-- rating a licence needs one prediction per slot class; a licence with a
-- "slotValues" table keeps them: rating it again (new coverage after a
-- purchase, sell check) predicts nothing and gives the same result
function Test_SlotValuesKeptPerLicence()
	local skill = newSkill()
	local env = newCountingEnv()
	local plain = newLicence(1, { [14] = 0.1, [18] = 0.2, [20] = 0.3 }, 100000)
	local grossPlain = AIEvaluate.LicenceGrossValue(env, plain, nil, skill)
	LuaTest.AssertEquals(5, env.predictions, "one prediction per class")
	AIEvaluate.LicenceGrossValue(env, plain, nil, skill)
	LuaTest.AssertEquals(10, env.predictions, "no table, nothing kept")

	env.predictions = 0
	local kept = newLicence(2, { [14] = 0.1, [18] = 0.2, [20] = 0.3 }, 100000, { slotValues = {} })
	local gross, used = AIEvaluate.LicenceGrossValue(env, kept, nil, skill)
	LuaTest.AssertEquals(5, env.predictions, "first rating predicts")
	LuaTest.AssertNear(grossPlain, gross, 0.001, "same worth with and without kept values")
	local again, usedAgain = AIEvaluate.LicenceGrossValue(env, kept, nil, skill)
	LuaTest.AssertEquals(5, env.predictions, "second rating predicts nothing")
	LuaTest.AssertEquals(gross, again, "same result")
	LuaTest.AssertEquals(#used, #usedAgain, "same broadcasts")

	-- the coverage is not part of what is kept: a covered prime lowers the worth
	local covered = newCountingEnv({ slotClasses = newClasses({ [20] = 25000 }) })
	local grossCovered = AIEvaluate.LicenceGrossValue(covered, kept, nil, skill)
	LuaTest.AssertEquals(0, covered.predictions, "new coverage, no prediction")
	assert(grossCovered < gross, "coverage ignored: " .. grossCovered .. " vs " .. gross)
	local fresh = newLicence(3, { [14] = 0.1, [18] = 0.2, [20] = 0.3 }, 100000)
	LuaTest.AssertNear(AIEvaluate.LicenceGrossValue(covered, fresh, nil, skill), grossCovered, 0.001, "as rated from scratch")

	-- a time the licence may not run at is kept as well (and stays nil)
	local nightOnly = newLicence(4, { [2] = 0.1, [20] = 0.3 }, 100000, { slotValues = {} })
	local limited = newCountingEnv({ canBroadcastAt = function(licence, day, hour) return hour < 6 end })
	LuaTest.AssertEquals(nil, AIEvaluate.SlotValue(limited, nightOnly, 4, 20, nil, skill), "not allowed at 20:00")
	LuaTest.AssertEquals(nil, AIEvaluate.SlotValue(limited, nightOnly, 4, 20, nil, skill), "still not allowed")
	LuaTest.AssertEquals(0, limited.predictions, "nothing predicted for a forbidden time")
	LuaTest.AssertNear(10000, AIEvaluate.SlotValue(limited, nightOnly, 4, 2, nil, skill), 0.001, "night value")
	-- another day is another value
	AIEvaluate.SlotValue(limited, nightOnly, 5, 2, nil, skill)
	LuaTest.AssertEquals(2, limited.predictions, "kept per day and hour")
end


-- the image and Betty weights are kept in the env, but follow the
-- personality, its profitImage and the phase
function Test_RelativeWeightsFollowProfile()
	local function valueWith(env, personality)
		local film = newLicence(1, { [20] = 0.3 }, 100000)
		return AIEvaluate.ProgrammeValue(env, film, 3, 20, nil, personality, newSkill())
	end
	local function newImageEnv(phase)
		return newEnv({ phase = phase, imageFactor = function() return 1 end, bettyPointsOf = function() return 3 end })
	end
	local p = newPersonality()
	p.profitImage = 20
	local env = newImageEnv("mid")
	local first = valueWith(env, p)
	LuaTest.AssertEquals(first, valueWith(env, p), "same inputs, same value")
	LuaTest.AssertNear(30000 * (1 + AIEvaluate.ImageWeight(p, "mid") + AIEvaluate.BettyFactor(3, 20, p, "mid")), first, 0.001, "money + image + Betty")

	p.profitImage = 90
	local imageMinded = valueWith(env, p)
	assert(imageMinded > first, "changed profitImage ignored: " .. imageMinded .. " vs " .. first)
	LuaTest.AssertNear(valueWith(newImageEnv("mid"), p), imageMinded, 0.001, "as with a fresh env")

	env.phase = "late"
	LuaTest.AssertNear(valueWith(newImageEnv("late"), p), valueWith(env, p), 0.001, "phase change followed")
	local other = newPersonality()
	other.profitImage = 5
	LuaTest.AssertNear(valueWith(newImageEnv("late"), other), valueWith(env, other), 0.001, "other personality followed")
	LuaTest.AssertNear(valueWith(newImageEnv("late"), nil), valueWith(env, nil), 0.001, "no personality")
end


-- an engine licence as TaskMovieDistributor wraps it; "calls" counts how
-- often it was wrapped (GetTitle is asked once per WrapLicence).
-- attraction: at all hours; primeOnly: only at 20:00
local function newEngineLicence(id, attraction, blocks, price, primeOnly)
	local licence = { attraction = { [20] = attraction }, calls = 0, topicality = 1, price = price or 50000 }
	if not primeOnly then
		for hour = 0, 23 do licence.attraction[hour] = attraction end
	end
	local data = {
		GetBlocks = function() return blocks end, IsXRated = function() return 0 end,
		HasTargetGroup = function() return 0 end, IsCulture = function() return 0 end,
		IsTrash = function() return 0 end, IsPaid = function() return 0 end,
		IsLive = function() return 0 end, GetGenre = function() return 1 end,
		HasSubGenre = function() return 0 end
	}
	licence.GetID = function() return id end
	licence.GetReferenceID = licence.GetID
	licence.GetTitle = function() licence.calls = licence.calls + 1; return "licence " .. id end
	licence.GetSubLicenceCount = function() return 0 end
	licence.GetData = function() return data end
	licence.GetTopicality = function() return licence.topicality end
	licence.GetMaxTopicality = function() return 1 end
	licence.GetBroadcastLimit = function() return -1 end
	licence.GetTimesBroadcasted = function() return 0 end
	licence.GetPrice = function() return licence.price end
	licence.GetGenre = function() return 1 end
	licence.GetQuality = function() return attraction end
	licence.isNewBroadcastPossible = function() return 1 end
	licence.isPaid = function() return 0 end
	licence.isLive = function() return 0 end
	licence.IsLive = function() return 0 end
	licence.IsAlwaysLive = function() return 0 end
	licence.CanStartBroadcastAtTime = function() return 1 end
	return licence
end


-- a movie agency visit with real TaskMovieDistributor code over stubbed
-- engine licences: "stock" are the own licences, the schedule env counts
-- its predictions. Returns the task, the schedule env and a restore function.
local function newBuyVisit(stock)
	local saved = { AITools = AITools, TASK_SCHEDULE = _G["TASK_SCHEDULE"] }
	_G["TASK_SCHEDULE"] = "Schedule"
	AITools = { GetBroadcastAttraction = function(self, licence, day, hour) return licence.GetQuality() end }
	local base = newCountingEnv({ topicalityLoss = function() return 0 end })
	base.predict = function(luaLicence, day, hour)
		base.predictions = base.predictions + 1
		return (luaLicence.licence.attraction[hour] or 0) * 1000000, nil
	end
	base.slotClasses = nil
	globalPlayer = {
		hour = 10, licencesToSell = {}, Personality = newPersonality(), Skill = newSkill(),
		TaskList = { Schedule = { GetEvaluationEnv = function() return base end } }
	}
	TVT.GetDay = function() return 3 end
	TVT.GetProgrammeLicenceCount = function() return #stock end
	TVT.GetProgrammeLicenceAtIndex = function(index) return stock[index + 1] end
	TVT.Constants.BroadcastMaterialType = { PROGRAMME = 1 }
	TVT.Constants.ProgrammeGenre = { Erotic = 99 }
	TVT.Rules.IsClassicMode = function() return 0 end
	TVT.Rules.AreBlocksInBroadcastWindow = function() return 1 end
	TaskMovieDistributor.ForgetWrappedLicences()
	TaskMovieDistributor.ForgetWorths()
	local task = LuaTest.NewInstance(TaskMovieDistributor, { LogLevel = LOG_OFF })
	return task, base, function()
		AITools = saved.AITools
		_G["TASK_SCHEDULE"] = saved.TASK_SCHEDULE
		TaskMovieDistributor.ForgetWrappedLicences()
		TaskMovieDistributor.ForgetWorths()
	end
end


-- the buying env still follows the stock: a purchase that fills the prime
-- class raises what a further prime film has to beat, and the offer is
-- rated again with the new coverage - without wrapping the old licences
-- or predicting their audience a second time
function Test_BuyEnvFollowsPurchases()
	-- prime needs 4 hours x COVERAGE_DAYS blocks: three 2-block films leave a gap
	local stock = { newEngineLicence(1, 0.1, 2), newEngineLicence(2, 0.1, 2), newEngineLicence(3, 0.1, 2) }
	local task, base, restore = newBuyVisit(stock)
	local offer = newEngineLicence(8, 0.3, 2, 100000, true)
	local bought = newEngineLicence(9, 0.3, 2, 100000)

	local env = task:GetBuyEnv()
	local prime = env.slotClasses[1]
	LuaTest.AssertEquals(20, prime.hour, "test setup: prime first")
	LuaTest.AssertNear(5000, prime.alternative, 0.001, "prime not covered: half of the best own film")
	LuaTest.AssertEquals(3, base.predictions, "own films rated for prime")
	LuaTest.AssertEquals(task:GetBuyEnv(), env, "same stock: same env")
	LuaTest.AssertEquals(3, base.predictions, "no new prediction for the same env")

	local before = task:AppraiseLicence(offer)
	LuaTest.AssertEquals(8, base.predictions, "the offer: one prediction per class")
	LuaTest.AssertEquals(before, task:AppraiseLicence(offer), "rated once per coverage")

	-- the purchase: one more own licence
	table.insert(stock, bought)
	local envAfter = task:GetBuyEnv()
	assert(envAfter ~= env, "the env must be rebuilt after a purchase")
	local primeAfter = envAfter.slotClasses[1]
	LuaTest.AssertNear(10000, primeAfter.alternative, 0.001, "prime covered now: the weakest covering film")
	LuaTest.AssertEquals(true, primeAfter.coveredBy[9], "the bought film covers prime")
	LuaTest.AssertEquals(9, base.predictions, "only the bought film was predicted")
	for _, licence in ipairs({ stock[1], stock[2], stock[3] }) do
		LuaTest.AssertEquals(1, licence.calls, "old own licence wrapped once")
	end

	-- the offer is rated again with the new coverage, from its kept values
	local after = task:AppraiseLicence(offer)
	assert(after ~= before, "the rating of the old coverage must be dropped")
	assert(after.gross < before.gross, "new coverage ignored: " .. after.gross .. " vs " .. before.gross)
	LuaTest.AssertEquals(9, base.predictions, "re-rating predicts nothing")
	LuaTest.AssertEquals(1, offer.calls, "offer wrapped once")
	restore()
end


-- the luaLicences kept for the day are dropped when the licence changed
-- (a broadcast cuts its topicality, the price follows reach and dealer)
-- and on the next day; own licences and offers are kept apart
function Test_WrappedLicenceFollowsLicenceState()
	local stock = { newEngineLicence(1, 0.1, 2) }
	local task, base, restore = newBuyVisit(stock)
	local licence = stock[1]
	local wrapped = TaskMovieDistributor.GetWrappedLicence(licence, false)
	LuaTest.AssertEquals(wrapped, TaskMovieDistributor.GetWrappedLicence(licence, false), "kept while unchanged")
	wrapped.slotValues[4 * 24 + 20] = 12345
	LuaTest.AssertEquals(12345, AIEvaluate.SlotValue(base, wrapped, 4, 20, nil, newSkill()), "kept value used")

	local asOffer = TaskMovieDistributor.GetWrappedLicence(licence, true)
	assert(asOffer ~= wrapped, "offers are wrapped apart (target groups, evaluation material)")
	LuaTest.AssertEquals(true, asOffer.market, "offer")

	licence.topicality = 0.72
	local afterBroadcast = TaskMovieDistributor.GetWrappedLicence(licence, false)
	assert(afterBroadcast ~= wrapped, "a broadcast must drop the kept luaLicence")
	LuaTest.AssertEquals(0.72, afterBroadcast.topicality, "new topicality")
	LuaTest.AssertEquals(nil, afterBroadcast.slotValues[4 * 24 + 20], "values of the old state are gone")

	licence.price = 80000
	local afterPrice = TaskMovieDistributor.GetWrappedLicence(licence, false)
	assert(afterPrice ~= afterBroadcast, "a new price must drop the kept luaLicence")
	LuaTest.AssertEquals(80000, afterPrice.price, "new price")

	TVT.GetDay = function() return 4 end
	assert(TaskMovieDistributor.GetWrappedLicence(licence, false) ~= afterPrice, "a new day must drop the kept luaLicences")

	-- the time check is kept with the luaLicence
	local checks = 0
	licence.CanStartBroadcastAtTime = function() checks = checks + 1; return 1 end
	local today = TaskMovieDistributor.GetWrappedLicence(licence, false)
	LuaTest.AssertEquals(true, TaskMovieDistributor.CanBroadcastAt(today, 5, 20), "allowed")
	LuaTest.AssertEquals(true, TaskMovieDistributor.CanBroadcastAt(today, 5, 20), "allowed (kept)")
	LuaTest.AssertEquals(1, checks, "engine asked once")
	restore()
end



-- ===== only what can be bought is rated =====

-- an offer of the movie agency for the buy and appraise jobs
local function newOffer(id, price, series)
	local single = (series and 0) or 1
	return {
		GetId = function() return id end, GetID = function() return id end, GetTitle = function() return "offer " .. id end,
		GetPrice = function() return price end, isSingle = function() return single end, IsSingle = function() return single end,
		GetQuality = function() return 0.3 end, GetMaxTopicality = function() return 1 end,
		GetData = function() return { GetBlocks = function() return 2 end, IsCulture = function() return 0 end } end,
		GetSubLicenceCount = function() return 0 end
	}
end


-- a movie agency task whose ratings are counted (all offers are worth
-- buying); returns the task, the list of rated IDs and of bought IDs
local function newCountingTask(offers, player, money, budget)
	globalPlayer = player
	globalPlayer.Personality = newPersonality()
	globalPlayer.money = money
	local rated, bought = {}, {}
	local entry = { worth = 50000, gross = 110000, perMoney = 0.8, maxBid = 400000, used = {}, allowed = true, rated = true }
	local task = LuaTest.NewInstance(TaskMovieDistributor, {
		CurrentBudget = budget, CurrentBargainBudget = budget, blocksCount = 200,
		MoviesAtDistributor = {}, MoviesAtAuctioneer = {},
		PayFromBudget = function(self, m) self.CurrentBudget = self.CurrentBudget - m end,
		AppraiseWithLimits = function(self, licence) table.insert(rated, licence.GetId()); return entry end,
		AppraiseLicence = function(self, licence) table.insert(rated, licence.GetId()); return entry end
	})
	for i, offer in ipairs(offers) do task.MoviesAtDistributor[i - 1] = offer end
	task.BuyMovies = LuaTest.NewInstance(JobBuyMovies, { LogLevel = LOG_OFF, Task = task })
	task.BuyMovies.shouldBuyMovie = function(self, movie) return 1 end
	task.BidAuctions = LuaTest.NewInstance(JobBidAuctions, { LogLevel = LOG_OFF, Task = task })
	TVT.GetMoney = function() return money end
	TVT.md_doBuyProgrammeLicence = function(id) table.insert(bought, id); return TVT.RESULT_OK end
	TaskMovieDistributor.ForgetWorths()
	-- the buy job goes through the offers by worth: keep the given order
	for i, offer in ipairs(offers) do
		TaskMovieDistributor.RememberWorth(offer.GetId(), { worth = 1000 - i, gross = 2000, rated = false })
	end
	return task, rated, bought
end


-- a rating costs five audience predictions: a licence that cannot be paid
-- (budget, highest price, money reserve) is not rated; the purchases are
-- the same as with all licences rated
function Test_UnpayableLicencesNotRated()
	local player = { hour = 10, maxTopicalityBlocksCount = 0, coverage = 0.3, Budget = { CurrentFixedCosts = 0 } }
	local task, rated, bought = newCountingTask({ newOffer(1, 100000), newOffer(2, 500000), newOffer(3, 90000), newOffer(4, 20000) }, player, 1000000, 200000)
	task.BuyMovies:Prepare({})
	task.BuyMovies:Tick()
	-- 1 fits the budget; 2 is above it; after 1 the budget is 100000: 3 fits, then 4 does not (10000 left)
	LuaTest.AssertEquals("1,3", table.concat(bought, ","), "bought within the budget")
	LuaTest.AssertEquals("1,3", table.concat(rated, ","), "only payable licences rated")

	-- the money reserve: 150000 money, expansion share 15000, price 140000
	task, rated, bought = newCountingTask({ newOffer(1, 140000), newOffer(2, 100000) }, player, 150000, 200000)
	task.BuyMovies:Prepare({})
	task.BuyMovies:Tick()
	LuaTest.AssertEquals("2", table.concat(bought, ","), "the reserve stays")
	LuaTest.AssertEquals("2", table.concat(rated, ","), "what would eat the reserve is not rated")

	-- not buying at all (enough fresh films late in the day): nothing rated
	local late = { hour = 19, maxTopicalityBlocksCount = 5, coverage = 0.3, Budget = { CurrentFixedCosts = 0 } }
	task, rated, bought = newCountingTask({ newOffer(1, 100000) }, late, 1000000, 200000)
	task.BuyMovies:Prepare({})
	task.BuyMovies:Tick()
	LuaTest.AssertEquals(0, #rated + #bought, "no buying, no rating")
end


-- one series per visit may be bought over budget (coverage above 75 %):
-- it is rated although over budget, and the first series worth buying
-- uses the exception up - bought or not, as before
function Test_SeriesOverBudgetStillRated()
	local player = { hour = 10, maxTopicalityBlocksCount = 0, coverage = 0.8, Budget = { CurrentFixedCosts = 0 } }
	local task, rated, bought = newCountingTask({ newOffer(1, 300000, true), newOffer(2, 300000, true), newOffer(3, 300000) }, player, 1000000, 200000)
	task.BuyMovies:Prepare({})
	task.BuyMovies:Tick()
	LuaTest.AssertEquals("1", table.concat(bought, ","), "one series over budget")
	LuaTest.AssertEquals("1", table.concat(rated, ","), "second series and the film over budget are not rated")

	-- the reserve forbids the series (fixed costs 2M): the exception is used up all the same
	local costly = { hour = 10, maxTopicalityBlocksCount = 0, coverage = 0.8, Budget = { CurrentFixedCosts = 2000000 } }
	task, rated, bought = newCountingTask({ newOffer(1, 300000, true), newOffer(2, 300000, true) }, costly, 1000000, 200000)
	task.BuyMovies:Prepare({})
	task.BuyMovies:Tick()
	LuaTest.AssertEquals(0, #bought, "the reserve stays")
	LuaTest.AssertEquals("1", table.concat(rated, ","), "exception used up by the first series")
end


-- the appraise job rates for the sort order of the buy and bid jobs: only
-- what they could act on right now
function Test_AppraiseOnlyWhatCanBeBought()
	local function appraise(task, hour)
		globalPlayer.hour = hour
		local job = LuaTest.NewInstance(JobAppraiseMovies, { LogLevel = LOG_OFF, Task = task, CurrentMovieIndex = 0, CurrentAuctionIndex = 0,
			MovieMaxPrice = 1000000, SeriesMaxPrice = 1000000, MaxPricePerBlock = -1 })
		job:Tick()
	end
	local player = { hour = 10, maxTopicalityBlocksCount = 0, coverage = 0.3, Budget = { CurrentFixedCosts = 0 } }
	local task, rated = newCountingTask({ newOffer(1, 100000), newOffer(2, 500000) }, player, 1000000, 200000)
	local nextBid, bidder = 150000, 2
	task.MoviesAtAuctioneer[0] = newOffer(7, 100000)
	TVT.md_getAuctionProgrammeLicenceBlockIndex = function(id) return 0 end
	TVT.md_GetAuctionProgrammeLicenceNextBid = function(index) return nextBid end
	TVT.md_GetAuctionProgrammeLicenceHighestBidder = function(index) return bidder end

	appraise(task, 9)
	LuaTest.AssertEquals("1", table.concat(rated, ","), "morning: the payable offer; bids wait")
	appraise(task, 15)
	LuaTest.AssertEquals("1,1,7", table.concat(rated, ","), "afternoon: the auction too")
	nextBid = 250000
	appraise(task, 15)
	LuaTest.AssertEquals("1,1,7,1", table.concat(rated, ","), "next bid above the budget: auction not rated")
	bidder = TVT.ME
	appraise(task, 9)
	LuaTest.AssertEquals("1,1,7,1,1,7", table.concat(rated, ","), "leading the auction: our highest bid stays current")

	-- no base collection yet: no bids; no buying late in the day with fresh films
	task.blocksCount = 12
	globalPlayer.maxTopicalityBlocksCount = 5
	local before = #rated
	appraise(task, 19)
	LuaTest.AssertEquals(before, #rated, "neither buying nor bidding: nothing rated")
end


-- the bid job rates an auction only when a bid is possible or we lead it
function Test_AuctionRatedOnlyWhenBidPossible()
	local player = { hour = 9, maxTopicalityBlocksCount = 0, coverage = 0.3, Budget = { CurrentFixedCosts = 0 } }
	local task, rated = newCountingTask({}, player, 1000000, 200000)
	local auction = newOffer(7, 100000)
	task.MoviesAtAuctioneer[0] = auction
	local nextBid, bidder, bids = 150000, 2, 0
	TVT.md_getAuctionProgrammeLicenceBlockIndex = function(id) return 0 end
	TVT.md_GetAuctionProgrammeLicenceNextBid = function(index) return nextBid end
	TVT.md_GetAuctionProgrammeLicenceHighestBidder = function(index) return bidder end
	TVT.md_doBidAuctionProgrammeLicence = function(id) bids = bids + 1; bidder = TVT.ME end
	local job = task.BidAuctions
	job:Prepare({})
	job:Tick()
	LuaTest.AssertEquals(0, #rated + bids, "early in the day: waits without rating")
	globalPlayer.hour = 20
	job:Tick()
	LuaTest.AssertEquals(1, bids, "evening: bids")
	LuaTest.AssertEquals(1, #rated, "rated for the bid")
	job:Tick()
	LuaTest.AssertEquals(1, bids, "leading: no further bid")
	LuaTest.AssertEquals(2, #rated, "leading: rated (highest bid for the outbid event)")
	bidder = 3
	nextBid = 500000
	job:Tick()
	LuaTest.AssertEquals(2, #rated, "next bid above the budget: not rated")
end


-- kept slot values follow the env's value version (money per viewer,
-- phase, opponent estimate changed within the day); live licences keep
-- no allowedAt (their live time decides)
function Test_SlotValuesFollowValueVersion()
	local stock = { newEngineLicence(1, 0.1, 2) }
	local task, base, restore = newBuyVisit(stock)
	local wrapped = TaskMovieDistributor.GetWrappedLicence(stock[1], false)
	base.valueVersion = 1
	wrapped.slotValues[4 * 24 + 20] = 12345
	wrapped.slotValues.version = 1
	LuaTest.AssertEquals(12345, AIEvaluate.SlotValue(base, wrapped, 4, 20, nil, newSkill()), "same version: kept value")
	base.valueVersion = 2
	assert(AIEvaluate.SlotValue(base, wrapped, 4, 20, nil, newSkill()) ~= 12345, "new version: value worked out again")
	LuaTest.AssertEquals(2, wrapped.slotValues.version, "kept values now of the new version")
	assert(wrapped.allowedAt ~= nil, "normal licence keeps allowedAt")

	local live = newEngineLicence(2, 0.1, 2)
	live.IsLive = function() return 1 end
	local wrappedLive = TaskMovieDistributor.GetWrappedLicence(live, false)
	LuaTest.AssertEquals(nil, wrappedLive.allowedAt, "live licence: no allowedAt")
	restore()
end
