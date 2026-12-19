-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
-- File: TaskMovieDistributor
-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>

-- Buying works by value (AIEvaluate.LicenceWorth): what a licence adds in
-- the evening slots of the planning horizon over what the AI would
-- broadcast there anyway, plus what a later sale brings back, minus its
-- price. The state below holds functions and engine objects, so it lives
-- in module locals and never in task fields (savegames); it is rebuilt
-- on each visit.

-- the AIEvaluate env for buying (see TaskMovieDistributor:GetBuyEnv),
-- kept while day and own licence count stay the same
local buyEnv = nil
local buyEnvKey = nil
-- the ratings of today before the last coverage change
local earlierWorths = {}
-- licence ID -> {worth, gross, perMoney, maxBid, used, allowed}
local licenceWorths = {}
-- licence ID -> highest bid we would make (for the outbid event)
local auctionMaxBids = {}
-- licence ID -> true: outbid while below our highest bid, bid again
local outbidLicences = {}
-- licence ID -> {day, hour} of a live licence, false if none found
local liveSlotCache = {}
-- the "luaLicences" of today (see GetWrappedLicence): licence ID ->
-- luaLicence, own licences and market offers apart
local wrappedDay = nil
local wrappedOwn = {}
local wrappedMarket = {}
-- the own licences that could fill a slot (see GetOwnCandidates)
local ownCandidatesCache = nil
-- days a live licence's broadcast time is searched for
local LIVE_SEARCH_DAYS = 8
-- own licences rated per slot when looking for what fills it anyway
local ALTERNATIVE_CANDIDATES = 3
-- a class not covered by own licences is not worth nothing: the AI fills
-- it with infomercials or reruns. Its alternative is this share of the
-- best own licence rated for it.
local UNCOVERED_SHARE = 0.5

_G["TaskMovieDistributor"] = class(AITask, function(c)
	AITask.init(c)	-- must init base!
	c.Id = _G["TASK_MOVIEDISTRIBUTOR"]
	c.TargetRoom = TVT.ROOM_MOVIEAGENCY
	c.MoviesAtDistributor = nil
	c.MoviesAtAuctioneer = nil
	c.NiveauChecked = false
	c.CheckMode = 0
	c.MovieList = nil
	c.BuyStartProgrammeJob = nil
	c.BuyRequisitedLicencesJob = nil
	c.CheckMoviesJob = nil
	c.AppraiseMovies = nil
	c.CurrentBargainBudget = 0
	c.MovieQuality = nil
	c:ResetDefaults()
end)

function TaskMovieDistributor:typename()
	return "TaskMovieDistributor"
end


--override to assign more ticks
function TaskMovieDistributor:InitializeMaxTicks()
	AITask.InitializeMaxTicks(self) -- "." and "self" as param!

	self.MaxTicks = math.max(self.MaxTicks, 40)
end


function TaskMovieDistributor:ResetDefaults()
	self.BudgetWeight = 8
	self.BasePriority = 3
	self.NeededInvestmentBudget = 75000
	self.InvestmentPriority = 6
end

function TaskMovieDistributor:Activate()
	self.MovieQuality = StatisticEvaluator()

	--init movie count for task's decisions
	local player = getPlayer()
	local stats = player.Stats.MovieQuality
	self.blocksCount = player.blocksCount

	-- Was getan werden soll:
	self.BuyStartProgrammeJob = JobBuyStartProgramme()
	self.BuyStartProgrammeJob.Task = self

	self.BuyRequisitedLicencesJob = JobBuyRequisitedLicences()
	self.BuyRequisitedLicencesJob.Task = self

	self.CheckMoviesJob = JobCheckMovies()
	self.CheckMoviesJob.Task = self

	self.AppraiseMovies = JobAppraiseMovies()
	self.AppraiseMovies.Task = self

	self.BuyMovies = JobBuyMovies()
	self.BuyMovies.Task = self

	self.BidAuctions = JobBidAuctions()
	self.BidAuctions.Task = self

	self.MoviesAtDistributor = {}
	self.MoviesAtAuctioneer = {}

	--self.LogLevel = LOG_TRACE

	self:LogDebug("    Task information: CurrentBudget=" .. self.CurrentBudget .. "  CurrentBargainBudget=" .. self.CurrentBargainBudget .. "  blocksOwned=" .. self.blocksCount .. "  startProgrammeAmount=" .. player.Strategy.startProgrammeAmount)

	--added entry for movie selling
	self.SellSuitcaseLicences = JobSellSuitcaseLicences()
	self.SellSuitcaseLicences.Task = self
end


function TaskMovieDistributor:GetNextJobInTargetRoom()
	getPlayer().onOwnFloor = false
	--added entry for programme licence selling, needs to come first
	--add "existence check" to skip errors in older savegames not knowing
	--the new job
	if (self.SellSuitcaseLicences ~= nil and self.SellSuitcaseLicences.Status ~= JOB_STATUS_DONE) then
		return self.SellSuitcaseLicences
	-- Check for "nice to have" licences
	elseif (self.CheckMoviesJob.Status ~= JOB_STATUS_DONE) then
		return self.CheckMoviesJob
	elseif (self.BuyStartProgrammeJob.Status ~= JOB_STATUS_DONE) then
		return self.BuyStartProgrammeJob
	elseif (self.BuyRequisitedLicencesJob.Status ~= JOB_STATUS_DONE) then
		return self.BuyRequisitedLicencesJob

	elseif (self.AppraiseMovies.Status ~= JOB_STATUS_DONE) then
		return self.AppraiseMovies
	else
		if getPlayer().coverage > 0.7 then
			if (self.BidAuctions.Status ~= JOB_STATUS_DONE) then
				return self.BidAuctions
			elseif (self.BuyMovies.Status ~= JOB_STATUS_DONE) then
				return self.BuyMovies
			end
		else
			if (self.BuyMovies.Status ~= JOB_STATUS_DONE) then
				return self.BuyMovies
			elseif (self.BidAuctions.Status ~= JOB_STATUS_DONE) then
				return self.BidAuctions
			end
		end
	end
	self:SetDone()
end


function TaskMovieDistributor:getStrategicPriority()
	--self:LogTrace("TaskMovieDistributor:getStrategicPriority")
	local player = getPlayer()
	-- no money to buy things? skip even looking...
	if player.money <= 50000 then
		return 0.0
	elseif player.coverage < 0.94 and player.blocksCount > 48 and player.hour < 6 then
		return 0.0
	elseif player.hour > 18 then
		return 0.5
	end
	return 1.0
end

function TaskMovieDistributor:BeforeBudgetSetup()
	local player = getPlayer()
	local totalReceivers = player.totalReceivers
	local maxTopBlocks = player.maxTopicalityBlocksCount
	local blocks = player.blocksCount

	self.BudgetWeight = 8
	if blocks >= 36 and (totalReceivers==nil or totalReceivers  <= 2500000) then
		--reduce budget for buying antenna
		self.BudgetWeight = 2
	elseif player.coverage > 0.9 then
		self.BudgetWeight = 3
	elseif maxTopBlocks < 8 then
		--do not reduce budget
	elseif maxTopBlocks >= 12 then
		self.BudgetWeight = 1
	elseif blocks >= 150 then
		self.BudgetWeight = 2
	elseif blocks >= 75 then
		self.BudgetWeight = 6
	end

	--increase chance of station purchase
	if blocks > 60 and player.hour < 12 and player.coverage < 0.9 then
		self.BudgetWeight = 0
	end
end

function TaskMovieDistributor:BudgetSetup()
	-- Tagesbudget für gute Angebote ohne konkreten Bedarf
	--TODO was self.BudgetWholeDay / 2, preventing buying good movies; problem to solve is recalculation of budget...
	--late in the game use saved money - prevent buying "bad" programmes
	local player=getPlayer()
	if player.coverage > 0.9 and player.money > 20000000 then self.BudgetWholeDay = self.BudgetWholeDay + 6000000 end
	self.CurrentBargainBudget = self.BudgetWholeDay
end


function TaskMovieDistributor:OnMoneyChanged(value, reason, reference)
	if (tostring(reason) == tostring(TVT.Constants.PlayerFinanceEntryType.PAY_PROGRAMMELICENCE)) then
		--self:PayFromBudget(value)
		--self.CurrentBargainBudget = self.CurrentBargainBudget - value
	elseif (tostring(reason) == tostring(TVT.Constants.PlayerFinanceEntryType.SELL_PROGRAMMELICENCE)) then
		--Wird im Budgetmanager neu verteilt
	elseif (tostring(reason) == tostring(TVT.Constants.PlayerFinanceEntryType.PAY_AUCTIONBID)) then
		--self:PayFromBudget(value)	Wird unten gemacht, damit der Kontostand gleich aktuell ist. Muss man mal Debuggen
	elseif (tostring(reason) == tostring(TVT.Constants.PlayerFinanceEntryType.PAYBACK_AUCTIONBID)) then
		self.CurrentBudget = self.CurrentBudget + value -- Zurück zahlen
	end
end

function TaskMovieDistributor:IsErotic(prog)
	if prog:GetGenre() == TVT.Constants.ProgrammeGenre.Erotic then
		return true
	elseif prog.data:HasSubGenre(TVT.Constants.ProgrammeGenre.Erotic) > 0 then
		return true
	else
		return false
	end
end



-- ===== VALUE-BASED BUYING =====

function TaskMovieDistributor.ForgetWorths()
	licenceWorths = {}
end


function TaskMovieDistributor.RememberWorth(licenceID, entry)
	licenceWorths[licenceID] = entry
end


function TaskMovieDistributor.WorthOf(licenceID)
	return licenceWorths[licenceID]
end


-- the "luaLicence" (see TaskSchedule:GetAllProgrammeLicences) of any
-- licence the AI may evaluate: an offer, an own licence or a series
-- header (rated by its first episode). market: not (necessarily) owned,
-- predicted via TVT.CreateEvaluationBroadcastMaterial
function TaskMovieDistributor.WrapLicence(licence, market, withoutTargetGroups)
	local episode = licence
	local episodes = 1
	local subCount = licence.GetSubLicenceCount()
	if subCount > 0 then
		episode = licence.GetSubLicenceAtIndex(0)
		if episode == nil then return nil end
		episodes = subCount
		market = true
	end
	local data = episode.GetData()
	-- target groups only matter for the personality weight of offers
	local groups = {}
	if not withoutTargetGroups then
		for _, group in ipairs({1, 2, 4, 8, 16, 32, 64, 128, 256}) do
			if data.HasTargetGroup(group) > 0 then table.insert(groups, group) end
		end
	end
	return {
		Id = episode.GetID(),
		title = licence.GetTitle(),
		licence = episode,
		header = licence,
		market = market,
		blocks = data.GetBlocks(2),
		topicality = episode:GetTopicality(),
		maxTopicality = episode.GetMaxTopicality(),
		xrated = data.IsXRated(),
		episodes = episodes,
		-- broadcasts left (-1 = no limit) and done so far (all channels,
		-- as the engine counts them for the maximum topicality)
		broadcastLimit = episode.GetBroadcastLimit(),
		timesRun = episode:GetTimesBroadcasted(-1),
		price = licence.GetPrice(TVT.ME),
		genre = licence.GetGenre(),
		targetGroups = groups,
		-- facts Betty scores (TBetty.CalculateProgrammeScore)
		betty = TaskSchedule.BettyFacts(episode, data.GetBlocks(2))
	}
end


-- WrapLicence, kept for the day: wrapping costs some twenty engine calls
-- and rating a licence five audience predictions, but neither changes
-- while the licence stays as it is. The luaLicence keeps what was worked
-- out for it (slotValues: AIEvaluate.SlotValue, allowedAt: CanBroadcastAt;
-- slot values of another env.valueVersion - money per viewer, phase,
-- opponent estimate changed - are dropped by SlotValue, live licences
-- keep no allowedAt as their live time moves) and is wrapped anew on the next day (topicality refresh, values are
-- rated for "tomorrow") or when its topicality (a broadcast), its
-- maximum topicality or its price (reach, dealer) changed. So buying env, ratings and the sell
-- check can be worked out again after a purchase without new predictions.
-- market: an offer (with target groups), else an own licence (without)
function TaskMovieDistributor.GetWrappedLicence(licence, market)
	local today = TVT.GetDay()
	if wrappedDay ~= today then
		wrappedDay = today
		wrappedOwn = {}
		wrappedMarket = {}
	end
	local wrapped = (market and wrappedMarket) or wrappedOwn
	local id = licence.GetID()
	local topicality = licence:GetTopicality()
	local maxTopicality = licence.GetMaxTopicality()
	local price = licence.GetPrice(TVT.ME)
	local luaLicence = wrapped[id]
	if luaLicence ~= nil and luaLicence.wrappedTopicality == topicality and luaLicence.wrappedMaxTopicality == maxTopicality
	   and luaLicence.wrappedPrice == price then
		return luaLicence
	end
	luaLicence = TaskMovieDistributor.WrapLicence(licence, market, not market)
	if luaLicence ~= nil then
		luaLicence.wrappedTopicality = topicality
		luaLicence.wrappedMaxTopicality = maxTopicality
		luaLicence.wrappedPrice = price
		luaLicence.slotValues = {}
		-- live licences: whether they may start depends on the live time
		-- (as TaskSchedule's startableAt), so it is checked each time
		if licence.IsLive() == 0 then luaLicence.allowedAt = {} end
	end
	wrapped[id] = luaLicence
	return luaLicence
end


-- drops the luaLicences kept for the day and what was built from them
function TaskMovieDistributor.ForgetWrappedLicences()
	wrappedDay = nil
	wrappedOwn = {}
	wrappedMarket = {}
	ownCandidatesCache = nil
	buyEnv = nil
	buyEnvKey = nil
end


-- the slot classes of the broadcast day {name, hour = representative
-- hour, hours = hours per day}: 24h mode night/morning/afternoon/early
-- evening/prime (together all 24 hours), classic mode one class per
-- window hour
function TaskMovieDistributor.SlotClasses()
	if IsClassicMode() then
		local classes = {}
		for _, slot in ipairs(GetUpcomingBroadcastSlots(0, 0, GetEveningSlotCount())) do
			table.insert(classes, {name = "window" .. slot.hour, hour = slot.hour, hours = 1})
		end
		return classes
	end
	return {
		{name = "prime", hour = 20, hours = 4},          -- 20-23
		{name = "early evening", hour = 18, hours = 3},  -- 17-19
		{name = "afternoon", hour = 14, hours = 5},      -- 12-16
		{name = "morning", hour = 9, hours = 6},         -- 6-11
		{name = "night", hour = 1, hours = 6}            -- 0-5
	}
end


-- whether the licence may start at that time (licence time slots, live
-- time, broadcast window, x-rated only at night). Kept in
-- luaLicence.allowedAt if the luaLicence has that table.
function TaskMovieDistributor.CanBroadcastAt(luaLicence, day, hour)
	local known = luaLicence.allowedAt
	local key = day * 24 + hour
	if known ~= nil and known[key] ~= nil then return known[key] end
	local allowed = true
	if luaLicence.licence.CanStartBroadcastAtTime(TVT.Constants.BroadcastMaterialType.PROGRAMME, day, hour) ~= 1 then
		allowed = false
	elseif TVT.Rules.AreBlocksInBroadcastWindow(hour, luaLicence.blocks) ~= 1 then
		allowed = false
	elseif luaLicence.xrated == 1 and hour < 22 and hour + luaLicence.blocks > 5 then
		allowed = false
	end
	if known ~= nil then known[key] = allowed end
	return allowed
end


-- day and hour of a live broadcast (first time the licence may start),
-- nil for licences without a fixed live time
function TaskMovieDistributor.FindLiveTime(luaLicence)
	local licence = luaLicence.licence
	if licence.IsLive() == 0 or licence.IsAlwaysLive() > 0 then return nil end
	local cached = liveSlotCache[luaLicence.Id]
	if cached == false then return nil end
	if cached ~= nil then return cached.day, cached.hour end

	local today = TVT.GetDay()
	for day = today, today + LIVE_SEARCH_DAYS do
		for hour = 0, 23 do
			if licence.CanStartBroadcastAtTime(TVT.Constants.BroadcastMaterialType.PROGRAMME, day, hour) == 1 then
				liveSlotCache[luaLicence.Id] = {day = day, hour = hour}
				return day, hour
			end
		end
	end
	liveSlotCache[luaLicence.Id] = false
	return nil
end


-- own licences that could fill a slot (no headers, broadcastable, not
-- marked for selling)
function TaskMovieDistributor:GetOwnCandidates()
	-- the same within a game hour (unless licences were bought/sold)
	local count = TVT.GetProgrammeLicenceCount()
	local key = TVT.GetDay() * 24 + getPlayer().hour
	if ownCandidatesCache ~= nil and ownCandidatesCache.key == key and ownCandidatesCache.count == count then
		return ownCandidatesCache.list
	end
	local player = getPlayer()
	local toSell = player.licencesToSell or {}
	local result = {}
	for i = 0, TVT.GetProgrammeLicenceCount() - 1 do
		local licence = TVT.GetProgrammeLicenceAtIndex(i)
		if licence ~= nil and licence.GetSubLicenceCount() == 0 and licence.isNewBroadcastPossible() > 0
		   and not table.contains(toSell, licence:GetReferenceID()) then
			local luaLicence = TaskMovieDistributor.GetWrappedLicence(licence, false)
			if luaLicence ~= nil then table.insert(result, luaLicence) end
		end
	end
	-- best first by the cheap heuristic (prime time, no audience model)
	local weights = {}
	local day = TVT.GetDay() + 1
	for _, luaLicence in ipairs(result) do
		weights[luaLicence.Id] = AITools:GetBroadcastAttraction(luaLicence.licence, day, 20)
	end
	table.sort(result, function(a, b) return weights[a.Id] > weights[b.Id] end)
	ownCandidatesCache = {key = key, count = count, list = result}
	return result
end


-- coverage of each slot class by owned licences: a class needs
-- hours x AIEvaluate.COVERAGE_DAYS blocks of programme; owned
-- licences are given to the classes (best class first, best licence by
-- the cheap heuristic first, then rated by value). alternative = value
-- per block of the weakest licence needed to cover the class (the one a
-- bought licence would replace); if the class is not covered,
-- UNCOVERED_SHARE of the best own licence for it (0 without any).
-- Also sets longAlternative (average covering licence, used after the
-- plan days), coveredBy (licence IDs covering the class) and
-- nextAlternative (what fills in when a covering licence is sold).
-- own: own candidates (GetOwnCandidates), usedIDs: licence IDs taken
function TaskMovieDistributor:SetSlotAlternatives(env, classes, own, usedIDs)
	local player = getPlayer()
	for _, class in ipairs(classes) do
		class.alternative = 0
		local need = (class.hours or 1) * AIEvaluate.COVERAGE_DAYS
		-- own is sorted by the cheap heuristic (see GetOwnCandidates)
		local candidates = {}
		for _, luaLicence in ipairs(own) do
			if not usedIDs[luaLicence.Id] and TaskMovieDistributor.CanBroadcastAt(luaLicence, class.valueDay, class.hour) then
				table.insert(candidates, luaLicence)
			end
		end

		-- rate a few more than needed, take the best by value
		local rated = {}
		local blocks = 0
		for _, luaLicence in ipairs(candidates) do
			if blocks >= need + ALTERNATIVE_CANDIDATES then break end
			local value = AIEvaluate.SlotValue(env, luaLicence, class.valueDay, class.hour, player.Personality, player.Skill)
			if value ~= nil then
				table.insert(rated, {luaLicence = luaLicence, value = value})
				blocks = blocks + math.max(1, luaLicence.blocks)
			end
		end
		table.sort(rated, function(a, b) return a.value > b.value end)

		local covered = 0
		local coverSum, coverCount = 0, 0
		local nextIndex = nil
		class.coveredBy = {}
		for i, entry in ipairs(rated) do
			if covered >= need then nextIndex = i; break end
			usedIDs[entry.luaLicence.Id] = true
			class.coveredBy[entry.luaLicence.Id] = true
			covered = covered + math.max(1, entry.luaLicence.blocks)
			coverSum = coverSum + entry.value
			coverCount = coverCount + 1
			if covered >= need then class.alternative = math.max(0, entry.value) end
		end
		local uncovered = 0
		if #rated > 0 then uncovered = math.max(0, UNCOVERED_SHARE * rated[1].value) end
		if covered < need then class.alternative = uncovered end
		-- beyond the plan days the own licences rotate (they recover between
		-- broadcasts): a new licence replaces an average covering one, not
		-- the weakest
		if covered >= need and coverCount > 0 then
			class.longAlternative = math.max(class.alternative, coverSum / coverCount)
		else
			class.longAlternative = class.alternative
		end
		-- what steps in when a covering licence is sold (see SellWorth)
		if nextIndex ~= nil then
			class.nextAlternative = math.max(0, rated[nextIndex].value)
		else
			class.nextAlternative = uncovered
		end
	end
end


-- the AIEvaluate env for buying: the schedule's evaluation env (audience
-- model, opponent memory, prediction cache) plus the slot classes of the
-- day and how well owned licences cover them. Built once per day and
-- again whenever the own stock changes (purchase, sale): the coverage is
-- worked out anew from the luaLicences of the day (GetWrappedLicence),
-- which keep their values per class, so that costs no new predictions.
function TaskMovieDistributor:GetBuyEnv()
	local key = TVT.GetDay() .. ":" .. TVT.GetProgrammeLicenceCount()
	if buyEnv ~= nil and buyEnvKey == key then return buyEnv end
	-- coverage changed: all ratings are outdated (kept as an upper bound
	-- for the rest of the day, see JobBuyMovies:Tick)
	if buyEnvKey ~= nil and buyEnvKey:match("^%d+") == tostring(TVT.GetDay()) then
		earlierWorths = licenceWorths
	else
		earlierWorths = {}
	end
	licenceWorths = {}
	buyEnvKey = key
	local player = getPlayer()
	local scheduleTask = player.TaskList[_G["TASK_SCHEDULE"]]
	local base = scheduleTask:GetEvaluationEnv()
	local env = setmetatable({}, { __index = base })

	local today = TVT.GetDay()
	-- all classes are rated for tomorrow (one prediction per class)
	local valueDay = today + 1
	local classes = TaskMovieDistributor.SlotClasses()
	for _, class in ipairs(classes) do class.valueDay = valueDay end

	env.day = today
	env.slotClasses = classes
	env.price = function(luaLicence) return luaLicence.price end
	env.episodes = function(luaLicence) return luaLicence.episodes end
	env.genreOf = function(luaLicence) return luaLicence.genre end
	env.targetGroupsOf = function(luaLicence) return luaLicence.targetGroups end
	env.broadcastLimit = function(luaLicence) return luaLicence.broadcastLimit end
	env.canBroadcastAt = TaskMovieDistributor.CanBroadcastAt
	if player.Stats ~= nil and AISkill.Uses(player.Skill, "useNiche") then
		env.genreCrowd = { habits = player.Stats:GetOpponentHabits(), me = TVT.ME }
	end

	local own = self:GetOwnCandidates()
	self:SetSlotAlternatives(env, classes, own, {})

	-- live slot: what fills that hour anyway (same coverage rule)
	local task = self
	local liveSlots = {}
	env.liveSlot = function(luaLicence)
		local liveDay, liveHour = TaskMovieDistributor.FindLiveTime(luaLicence)
		if liveDay == nil then return nil end
		local key = liveDay * 24 + liveHour
		if liveSlots[key] == nil then
			local slot = {day = liveDay, hour = liveHour, hours = 1, valueDay = liveDay}
			task:SetSlotAlternatives(env, {slot}, own, {})
			liveSlots[key] = slot
		end
		return liveSlots[key]
	end

	local text = ""
	for _, class in ipairs(classes) do text = text .. string.format(" %s(%02d)=%d", class.name, class.hour, class.alternative) end
	self:LogDebug("Buy classes (value per block of what covers them):" .. text)

	buyEnv = env
	return env
end


-- rates a licence of the dealer or the auction (AIEvaluate.LicenceWorth)
-- and remembers the result; allowed = within the price limits
function TaskMovieDistributor:AppraiseLicence(licence, maxPrice, maxPricePerBlock)
	local player = getPlayer()
	local env = self:GetBuyEnv()
	local id = licence.GetID()
	local allowed = TaskMovieDistributor.IsAllowed(licence, maxPrice, maxPricePerBlock)
	local entry = licenceWorths[id]
	if entry ~= nil and (entry.rated or not allowed) then
		-- rated already today with the same coverage; limits may differ
		entry.allowed = allowed
		return entry
	end
	if not allowed then
		-- cannot be bought: skip the (costly) audience predictions
		entry = {worth = -1e12, gross = 0, perMoney = -1000, maxBid = 0, used = {}, allowed = false, rated = false}
		licenceWorths[id] = entry
		return entry
	end
	local luaLicence = TaskMovieDistributor.GetWrappedLicence(licence, true)
	if luaLicence == nil then return nil end

	local gross, used = AIEvaluate.LicenceGrossValue(env, luaLicence, player.Personality, player.Skill)
	local price = math.max(1, luaLicence.price)
	entry = {
		worth = gross - luaLicence.price,
		gross = gross,
		perMoney = (gross - luaLicence.price) / price,
		maxBid = AIEvaluate.MaxBidForGross(gross, player.Personality),
		used = used,
		allowed = true,
		rated = true
	}
	licenceWorths[id] = entry
	return entry
end


-- money to keep after a licence purchase (AIEvaluate.BuyReserve);
-- blocksCount: programme blocks in stock (default: as counted by the schedule)
function TaskMovieDistributor:BuyReserve(money, blocksCount)
	local player = getPlayer()
	local fixedCosts = (player.Budget and player.Budget.CurrentFixedCosts) or 0
	if blocksCount == nil then blocksCount = self.blocksCount end
	return AIEvaluate.BuyReserve(money, fixedCosts, player.Personality, blocksCount, player.hour)
end


-- programme blocks of a licence (all episodes of a series)
function TaskMovieDistributor.LicenceBlocks(licence)
	local blocks = 1
	local data = licence.GetData and licence.GetData()
	if data ~= nil then blocks = data.GetBlocks(2) or 1 end
	local episodes = (licence.GetSubLicenceCount and licence.GetSubLicenceCount()) or 0
	return blocks * math.max(1, episodes)
end


-- AppraiseLicence with the price limits of the licence type
-- (JobAppraiseMovies:AdjustMovieNiveau)
function TaskMovieDistributor:AppraiseWithLimits(licence)
	local appraise = self.AppraiseMovies
	local limit = appraise.MovieMaxPrice
	if licence:isSingle() ~= 1 then limit = appraise.SeriesMaxPrice end
	local perBlock = appraise.MaxPricePerBlock
	-- playing to win: culture is rated above the price limits (as in
	-- JobBuyMovies:CheckPrice; the money reserve still applies there)
	local player = getPlayer()
	if player.phase == "win" and TaskMovieDistributor.WinCultureOverBudget(player.phase, licence.GetData().IsCulture() > 0, licence:GetPrice(TVT.ME), player.money) then
		limit, perBlock = nil, nil
	end
	return self:AppraiseLicence(licence, limit, perBlock)
end


-- whether a licence may be bought at all: no call-in shows (image), no
-- live series (cannot be planned by time), within the price limits
function TaskMovieDistributor.IsAllowed(licence, maxPrice, maxPricePerBlock)
	if licence.isPaid() > 0 then return false end
	if licence.GetSubLicenceCount() > 0 and licence.isLive() > 0 then return false end
	if maxPrice ~= nil and not CheckMovieBuyConditions(licence, maxPrice, maxPricePerBlock, nil) then return false end
	return true
end


-- outbid in an auction: come back and bid again while below our limit
function TaskMovieDistributor.OnOutbid(licence, bid)
	local id = licence.GetID()
	local maxBid = auctionMaxBids[id]
	if maxBid == nil or bid >= maxBid then return end
	outbidLicences[id] = true
	local player = getPlayer()
	local task = player and player.TaskList and player.TaskList[_G["TASK_MOVIEDISTRIBUTOR"]]
	if task ~= nil and IsNotTooLateToday(player.hour, 22) then
		task.SituationPriority = math.max(task.SituationPriority or 0, 150)
	end
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobBuyStartProgramme"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.CurrentMovieIndex = 0
	c.Task = nil
	c.AllMoviesChecked = false
end)


function JobBuyStartProgramme:typename()
	return "JobBuyStartProgramme"
end


function JobBuyStartProgramme:Prepare(pParams)
end


function JobBuyStartProgramme:Tick()
	local player = getPlayer()

	local movieBlocksNeeded = -1
	if player.blocksCount ~= nil then
		movieBlocksNeeded = player.Strategy.startProgrammeAmount * 3 - player.blocksCount
	end
	if movieBlocksNeeded <= 0 then
		self.Status = JOB_STATUS_DONE
		return True
	end

	local licencesResponse = TVT.md_getProgrammeLicences()
	if ((licencesResponse.result == TVT.RESULT_WRONGROOM) or (licencesResponse.result == TVT.RESULT_NOTFOUND)) then
		self.Status = JOB_STATUS_DONE
		return True
	end
	local budget = player.money

	local movies = TVT.convertToProgrammeLicences(licencesResponse.data)
	local goodMovies = {}

	local allowSeries = True

	-- add "okay" movies to the list of candidates
	for k,v in pairs(movies) do
		--TODO improve rules for startprogramme ("bad" qualtiy OK if very new and price OK...; handle series differently?)
		local pricePerBlock = v:GetPricePerBlock(TVT.ME, TVT.Constants.BroadcastMaterialType.PROGRAMME)
		local isSeries = v:IsSeries()
		if isSeries > 0 and allowSeries == False then
			self:LogDebug("IGNORING PROGRAMME (series) "..v:getTitle())
--		elseif v:GetQuality() < 0.07 or v:GetQualityRaw() < 0.18 then
--			--avoid the absolute trash :-)
--			self:LogDebug("IGNORING PROGRAMME (quality) "..v:getTitle())
		elseif v:GetQuality() < 0.07 or v:GetQualityRaw() < 0.15 then
			--avoid the absolute trash :-)
			self:LogDebug("IGNORING PROGRAMME (quality) "..v:getTitle())
		elseif v.GetData().IsTrash() > 0 then
			self:LogDebug("IGNORING PROGRAMME (trash) "..v:getTitle())
		elseif (v:isPaid() > 0 or v:getTopicality() < 0.15 or v:GetGenre() == TVT.Constants.ProgrammeGenre.Horror or self.Task:IsErotic(v)) then
			--prevent other problematic start programmes: call-in, horror, too old
			self:LogDebug("IGNORING PROGRAMME (old, genre) "..v:getTitle())
		elseif pricePerBlock > 35000 then
			self:LogDebug("IGNORING PROGRAMME (price) "..v:getTitle() .. " ".. pricePerBlock)
		else
			if isSeries > 0 then allowSeries = False end
			table.insert(goodMovies, v)
		end
	end
	-- best worth per money first (AIEvaluate.LicenceWorth)
	local perMoney = {}
	for _, v in ipairs(goodMovies) do
		local entry = self.Task:AppraiseLicence(v)
		perMoney[v:GetId()] = (entry and entry.perMoney) or -1000
	end
	table.sort(goodMovies, function(a, b) return perMoney[a:GetId()] > perMoney[b:GetId()] end)


	local buyStartMovies = {}
	for _, v in ipairs(goodMovies) do
		local price = v:GetPrice(TVT.ME)
		-- skip what the remaining budget cannot pay
		if budget >= price then
			table.insert(buyStartMovies, v)
			budget = budget - price
		end
	end

	local boughtCount = 0
	for _, v in ipairs(buyStartMovies) do
		--Fairness - leave licences for other players
		--TODO find a better way to ensure all AIs have access to a "good" start programme
		--Always buy the least bad programme, so at least one licence is bought on every visit?
		--Change offers more often during the opening show?
		if boughtCount > 3 then break end

		local price = v:GetPrice(TVT.ME)
		self:LogInfo("Buying start programme licence: " .. v:GetTitle() .. " price=" .. price)
		if TVT.md_doBuyProgrammeLicence(v:GetId()) == TVT.RESULT_OK then
			local entry = licenceWorths[v:GetId()]
			if entry ~= nil then AIEvaluate.ReserveSlots(entry.used) end
		end

		--attention: we subtract from the overall "buying programme" budget!
		self.Task:PayFromBudget(price)
		self.Task.CurrentBargainBudget = self.Task.CurrentBargainBudget - price
		boughtCount = boughtCount + 1
	end

	self.Status = JOB_STATUS_DONE
	--as long as start programme is not complete, skip the other jobs
	self:LogDebug("skipping regular buying and auctions")
	self.Task.AppraiseMovies.Status = JOB_STATUS_DONE
	self.Task.BuyMovies.Status = JOB_STATUS_DONE
	self.Task.BidAuctions.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobBuyRequisitedLicences"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Id = c.typename()
	c.Task = nil
end)

function JobBuyRequisitedLicences:typename()
	return "JobBuyStartProgramme"
end

function JobBuyRequisitedLicences:Prepare(pParams)
end

function JobBuyRequisitedLicences:Tick()
	local player = getPlayer()
	local qualityStats = self.Task.MovieQuality
	local qualityGate = (2 * qualityStats.AverageValue + qualityStats.MinValue) / 3

	-- try to fulfill the requisitions

	-- fetch all (also outdated) requisitions
	local buyLicencesRequisitions = player:GetRequisitionsByTaskId(_G["TASK_MOVIEDISTRIBUTOR"], true)
	-- fetch all available licences
	local licencesResponse = TVT.md_getProgrammeLicences()
	if ((licencesResponse.result == TVT.RESULT_WRONGROOM) or (licencesResponse.result == TVT.RESULT_NOTFOUND)) then
		self.Status = JOB_STATUS_DONE
		return True
	end
	local availableLicences = TVT.convertToProgrammeLicences(licencesResponse.data)


	-- sort by attractivity/price
	local sortByAttractivity = function(a, b)
		--TODO check if price should be involved
		--return a:GetQuality() * a:GetPrice(TVT.ME) < b:GetQuality() * b:GetPrice(TVT.ME)
		return a:GetQuality() > b:GetQuality()
	end


	for k,buyLicencesReq in pairs(buyLicencesRequisitions) do
		-- loop over all buy-licences-requisitions (which each could
		-- contain multiple entries)
		if buyLicencesReq.requisitionID ~= nil and buyLicencesReq.requisitionID == "BuyProgrammeLicencesRequisition" then
			-- delete old ones (also removes in-actual singleLicenceReqs)
			if not buyLicencesReq:CheckActuality() then
				self:LogInfo("buyLicencesReq outdated")
				player:RemoveRequisition(buyLicencesReq)

			-- process others
			else
				--- loop over all single licence requisitions in the group
				for buySingleLicenceReqKey, buySingleLicenceReq in pairs(buyLicencesReq.licenceReqs) do
					-- collect fitting licences
					local relevantLicences = {}
					for licenceKey, licence in pairs(availableLicences) do
						local valid = true
						local price = licence:GetPrice(TVT.ME)
						if valid and price < buySingleLicenceReq.minPrice then valid = false; end
						if valid and price > buySingleLicenceReq.maxPrice and buySingleLicenceReq.maxPrice > 0 then valid = false; end
						if valid and licence:getQuality() < qualityGate then valid = false; end 
						if valid and licence:isPaid() > 0 then valid = false; end

						if valid then
							table.insert(relevantLicences, licence)
						end
					end
					-- sort by quality/price
					table.sort(relevantLicences, sortByAttractivity)

					-- buy best one
					local licence = table.first(relevantLicences)
					if licence ~= nil then
						if TVT.md_doBuyProgrammeLicence(licence:GetId()) == TVT.RESULT_OK then
							self:LogInfo("Bought requisition programme licence: " .. licence:GetTitle() .. " (" .. licence:GetId() .. ") - Price: " .. licence:GetPrice(TVT.ME))
							buySingleLicenceReq:Complete()
						else
							self:LogError("Buying requisition programme licence FAILED: " .. licence:GetTitle() .. " (" .. licence:GetId() .. ") - Price: " .. licence:GetPrice(TVT.ME))
						end

						--TODO really remove? - another req. might match the licence
						-- remove from the available licences so it is not
						-- tried to get bought again. Remove even if buy failed!
						table.removeElement(availableLicences, licence)
					end
				end
			end
		end
	end


	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobCheckMovies"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.CurrentMovieIndex = 0
	c.CurrentAuctionIndex = 0
	c.Task = nil
	c.AllMoviesChecked = false
	c.AllAuctionsChecked = false
end)

function JobCheckMovies:typename()
	return "JobCheckMovies"
end

function JobCheckMovies:Prepare(pParams)
	self.CurrentMovieIndex = 0
	--calculate quality gate based on owned licences
	local qualityStats = self.Task.MovieQuality
	local maxTopBlocks = getPlayer().maxTopicalityBlocksCount
	for i=0, (TVT.GetProgrammeLicenceCount()-1)
	do
		local movie = TVT.GetProgrammeLicenceAtIndex(i)
		if movie.isAvailable() > 0 and movie.hasParentLicence() < 1 then
			--ensure buying licences if there are no fresh movies
	--		if maxTopBlocks > 0 then
	--			qualityStats:AddValue(movie.getQualityRaw()*movie.getMaxTopicality())
	--		else
				qualityStats:AddValue(movie.getQuality())
	--		end
		end
	end
	--store quality data in player statistics
	getPlayer().Stats.MovieQuality = qualityStats
end

function JobCheckMovies:Tick()
	while self.Status ~= JOB_STATUS_DONE and not self.AllMoviesChecked do
		self:CheckMovie()
	end

	while self.Status ~= JOB_STATUS_DONE and not self.AllAuctionsChecked do
		self:CheckAuction()
	end

	self.Status = JOB_STATUS_DONE
end

function JobCheckMovies:CheckMovie()
	local response = TVT.md_getProgrammeLicence(self.CurrentMovieIndex)
	if ((response.result == TVT.RESULT_WRONGROOM) or (response.result == TVT.RESULT_NOTFOUND)) then
		self.AllMoviesChecked = true
		return
	end

	local licence = TVT.convertToProgrammeLicence(response.data)
	self.Task.MoviesAtDistributor[self.CurrentMovieIndex] = licence

	local player = getPlayer()
	player.Stats:AddMovie(licence)

	self.CurrentMovieIndex = self.CurrentMovieIndex + 1
end

function JobCheckMovies:CheckAuction()
	local response = TVT.md_getAuctionProgrammeLicence(self.CurrentAuctionIndex)
	if ((response.result == TVT.RESULT_WRONGROOM) or (response.result == TVT.RESULT_NOTFOUND)) then
		self.AllAuctionsChecked = true
		return
	end

	local licence = TVT.convertToProgrammeLicence(response.data)
	self.Task.MoviesAtAuctioneer[self.CurrentAuctionIndex] = licence
	self.CurrentAuctionIndex = self.CurrentAuctionIndex + 1
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<


-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobAppraiseMovies"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.CurrentMovieIndex = 0
	c.CurrentAuctionIndex = 0
	c.Task = nil

	c.MovieMaxPrice = -1
	c.PrimetimeMovieMinQuality = -1
	c.DayMovieMinQuality = -1

	c.SeriesMaxPrice = -1
	c.PrimetimeSeriesMinQuality = -1
	c.DaySeriesMinQuality = -1

	c.AllMoviesChecked = false
	c.AllAuctionsChecked = false
end)

function JobAppraiseMovies:typename()
	return "JobAppraiseMovies"
end

function JobAppraiseMovies:Prepare(pParams)
	self.CurrentMovieIndex = 0
	self.CurrentAuctionIndex = 0
	self:AdjustMovieNiveau()

	--skip checking
	if self.Task.CurrentBudget <= 0 and self.Task.CurrentBargainBudget <= 0 then
		self.Status = JOB_STATUS_DONE
	end
end

-- Rates the offers before the buy and bid jobs sort them by worth. A
-- rating costs five audience predictions, so only licences those jobs
-- could act on right now are rated (same checks as theirs); the jobs
-- rate what becomes possible later themselves.
function JobAppraiseMovies:Tick()
	local buyJob = self.Task.BuyMovies
	self.buying = buyJob ~= nil and buyJob:IsBuying()
	self.maxPrice = (self.buying and buyJob:GetMaxPrice()) or 0
	while self.Status ~= JOB_STATUS_DONE and not self.AllMoviesChecked do
		self:AppraiseCurrentMovie()
	end

	local bidJob = self.Task.BidAuctions
	self.bidding = bidJob ~= nil and bidJob:IsBidding()
	while self.Status ~= JOB_STATUS_DONE and not self.AllAuctionsChecked do
		self:AppraiseCurrentAuction()
	end

	self.Status = JOB_STATUS_DONE
end

function JobAppraiseMovies:AdjustMovieNiveau()
	local player = getPlayer()
	local stats = player.Stats
	local movieBudget = self.Task.BudgetWholeDay

	if self.Task.blocksCount > 72 and player.coverage < 0.8 then
		movieBudget = movieBudget * 0.7
	end

	local maxQualityMovies = stats.MovieQualityAcceptable.MaxValue
	local minQualityMovies = stats.MovieQualityAcceptable.MinValue
	local maxQualitySeries = stats.SeriesQualityAcceptable.MaxValue
	local minQualitySeries = stats.SeriesQualityAcceptable.MinValue

	--TODO check - price restriction lowers quality
	if self.Task.blocksCount > 100 then
		self.MovieMaxPrice = movieBudget * 0.75
		self.SeriesMaxPrice = movieBudget * 0.9
		if player.coverage > 0.8 then self.SeriesMaxPrice =  math.max(movieBudget, player.money / 2.5) end
	else
		self.MovieMaxPrice = movieBudget
		self.SeriesMaxPrice = movieBudget
	end

	self.MaxPricePerBlock = -1
	if (player.maxIncomePerSpot ~=nil and player.maxIncomePerSpot > 0) then self.MaxPricePerBlock = player.maxIncomePerSpot end
	if self.Task.blocksCount < 144 and player.money > 2000000 then
		--restarted player, allow slightly more expensive licences
		self.MaxPricePerBlock = self.MaxPricePerBlock * 1.5 
	elseif player.coverage < 0.2 then
		--prefer "average" licences early on - more money for station purchase
		self.MaxPricePerBlock = self.MaxPricePerBlock * 0.5
	end
	--TODO factor risk sensitive/depend on difficulty
	--TODO make dynamic, increase if enough money/reach/available blocks
	local maxTopBlocks = player.maxTopicalityBlocksCount
	if maxTopBlocks > 6 then
		self.MaxPricePerBlock = self.MaxPricePerBlock * 1.3
		movieBudget = movieBudget * 0.7
	else
		self.MaxPricePerBlock = self.MaxPricePerBlock * 1.7
	end
	if player.coverage > 0.9 and self.MaxPricePerBlock > 0 then self.MaxPricePerBlock = self.MaxPricePerBlock * 1.5 end

	--TODO check quality gates
	local ScopeMovies = maxQualityMovies - minQualityMovies
	self.PrimetimeMovieMinQuality = math.max(0, math.round(minQualityMovies + (ScopeMovies * 0.70)))
	self.DayMovieMinQuality = math.max(0, math.round(minQualityMovies + (ScopeMovies * 0.25)))

	local ScopeSeries = maxQualitySeries - minQualitySeries
	self.PrimetimeSeriesMinQuality = math.max(0, math.round(minQualitySeries + (ScopeSeries * 0.70)))
	self.DaySeriesMinQuality = math.max(0, math.round(minQualitySeries + (ScopeSeries * 0.25)))

	self:LogDebug("Adjusted movies niveau:  MovieMaxPrice=" .. math.floor(self.MovieMaxPrice) .."  PrimetimeMovieMinQuality=" .. self.PrimetimeMovieMinQuality .. "  DayMovieMinQuality=" .. self.DayMovieMinQuality .. " MaxPricePerBlock=".. self.MaxPricePerBlock)
	self:LogDebug("         series niveau:  SeriesMaxPrice=" .. math.floor(self.SeriesMaxPrice) .."  PrimetimeSeriesMinQuality=" .. self.PrimetimeSeriesMinQuality .. "  DaySeriesMinQuality=" .. self.DaySeriesMinQuality)
end


function JobAppraiseMovies:AppraiseCurrentMovie()
	local movie = self.Task.MoviesAtDistributor[self.CurrentMovieIndex]
	self.CurrentMovieIndex = self.CurrentMovieIndex + 1
	if (movie ~= nil) then
		if self.buying and self.Task.BuyMovies:CheckPrice(movie, self.maxPrice, 1, self.Task.blocksCount or 0) then
			self:AppraiseMovie(movie)
		end
	elseif self.CurrentMovieIndex >= #self.Task.MoviesAtDistributor then
		self.AllMoviesChecked = true
	end
end


function JobAppraiseMovies:AppraiseCurrentAuction()
	local movie = self.Task.MoviesAtAuctioneer[self.CurrentAuctionIndex]
	self.CurrentAuctionIndex = self.CurrentAuctionIndex + 1
	if (movie ~= nil) then
		-- before 11:00 the bid job only bids on licences it was outbid on
		if self.bidding and self.Task.BidAuctions:MayBid(movie, getPlayer().hour <= 10) then
			self:AppraiseMovie(movie)
		end
	elseif self.CurrentAuctionIndex >= #self.Task.MoviesAtAuctioneer then
		self.AllAuctionsChecked = true
	end
end


-- rates a licence by worth (AIEvaluate.LicenceWorth); the budget limits
-- of AdjustMovieNiveau only decide whether it may be bought
function JobAppraiseMovies:AppraiseMovie(licence)
	local maxPrice = self.MovieMaxPrice
	if licence.IsSingle() ~= 1 then maxPrice = self.SeriesMaxPrice end
	local entry = self.Task:AppraiseLicence(licence, maxPrice, self.MaxPricePerBlock)
	if entry ~= nil then
		self:LogDebug(string.format("Appraised \"%s\": price %d, worth %d (%.3f per money), max bid %d, broadcasts %d%s",
			licence:GetTitle(), licence:GetPrice(TVT.ME), math.floor(entry.worth), entry.perMoney, entry.maxBid, #entry.used,
			(entry.allowed and "") or ", not allowed"))
	end
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<


-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobBuyMovies"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)

function JobBuyMovies:typename()
	return "JobBuyMovies"
end

-- licences of the list (0-based task tables), most worth first. Not by
-- worth per money: cheap fillers would cover the slot classes first and
-- leave no gain for the strong films (AIEvaluate.IsWorthBuying keeps the
-- worth per money up). A module local, not a job field (savegames).
local function sortedByWorth(list)
	local sorted = {}
	for _, licence in pairs(list or {}) do
		if licence ~= nil then table.insert(sorted, licence) end
	end
	local function worth(licence)
		local entry = licenceWorths[licence:GetId()] or earlierWorths[licence:GetId()]
		return (entry and entry.worth) or -1e12
	end
	table.sort(sorted, function(a, b) return worth(a) > worth(b) end)
	return sorted
end
local buyCandidates = {}
local auctionCandidates = {}


function JobBuyMovies:Prepare(pParams)
	buyCandidates = sortedByWorth(self.Task.MoviesAtDistributor)
end

-- whether licences are bought at all right now
function JobBuyMovies:IsBuying()
	local player = getPlayer()
	-- crisis: only emergency fillers (near-empty archive)
	if AIEvaluate.InCrisis(player) and (self.Task.blocksCount or 0) >= AIEvaluate.EMERGENCY_BLOCKS then return false end
	return not (self.Task.CurrentBudget < 0 or (player.maxTopicalityBlocksCount > 2 and player.hour > 18))
end


-- the highest price of a single licence right now
function JobBuyMovies:GetMaxPrice()
	local player = getPlayer()
	--TODO not many licences - do not spend everything on new one
	local maxPrice = self.Task.CurrentBargainBudget
	local blocksCount = self.Task.blocksCount
	if blocksCount > 0 and blocksCount < 120 then
		if maxPrice > 250000 then
			maxPrice = maxPrice * 0.5
		elseif maxPrice > 150000 then
			maxPrice = maxPrice * 0.7
		end
		--TODO max price added to deal with restarting after bankruptcy
		--problematic for series (price per block would be better), good threshold hard to determine
		if player.money > 2000000 then
			if blocksCount < 60 then
				maxPrice = math.min(maxPrice*2, 600000)
			elseif blocksCount < 120 then
				maxPrice = math.min(maxPrice*2, 1200000)
			end
		else
			if blocksCount < 36 then
				maxPrice = math.min(maxPrice, 300000)
			elseif blocksCount < 64 then
				maxPrice = math.min(maxPrice, 600000)
			end
		end
	end
	return maxPrice
end


-- whether the licence could be bought at its price right now. Returns
--   payable: worth rating at all (see Tick)
--   affordable: the price keeps the money reserve (stations and running
--       costs first, AIEvaluate.CanAfford); stockBlocks: programme blocks
--       in stock including this visit's purchases
--   overBudgetSeries: a series that may be bought over budget and maximum
--       price (one per visit, seriesOverBudgetOk == 1)
function JobBuyMovies:CheckPrice(licence, maxPrice, seriesOverBudgetOk, stockBlocks)
	local player = getPlayer()
	local price = licence:GetPrice(TVT.ME)
	local withinBudget = price <= self.Task.CurrentBudget and price <= maxPrice
	local overBudgetSeries = player.coverage > 0.75 and licence:isSingle() ~= 1 and price < player.money / 2.5 and seriesOverBudgetOk == 1
	-- playing to win: culture raises Betty's love, it may cost more than
	-- the movie budget (bench c0: 94 % of the culture offers were over it)
	if player.phase == "win" and TaskMovieDistributor.WinCultureOverBudget(player.phase, licence.GetData().IsCulture() > 0, price, player.money) then withinBudget = true end
	local money = TVT:GetMoney()
	local affordable = AIEvaluate.CanAfford(price, money, self.Task:BuyReserve(money, stockBlocks))
	return (withinBudget and affordable) or overBudgetSeries, affordable, overBudgetSeries
end


function JobBuyMovies:Tick()
	-- skip checks without money
	local player = getPlayer()
	if not self:IsBuying() then
		self.Status = JOB_STATUS_DONE
		return
	end

	local maxPrice = self:GetMaxPrice()
	local blocksCount = self.Task.blocksCount

	local seriesOverBudgetOk = 1
	-- stock including this visit's purchases (the emergency reserve grows back)
	local stockBlocks = blocksCount or 0
	if #buyCandidates == 0 then
		self:LogInfo("Movieagency does not offer any licences.")
	end
	for _, v in ipairs(buyCandidates) do
		-- a licence that cannot be paid is not rated at all. (A series over
		-- budget is: the first one worth buying uses up that exception,
		-- bought or not.)
		local payable, affordable, overBudgetSeries = self:CheckPrice(v, maxPrice, seriesOverBudgetOk, stockBlocks)
		local culture = v.GetData().IsCulture() > 0
		if culture then TaskSchedule.CountDecision(nil, "cultureOffer") end
		if payable and culture then TaskSchedule.CountDecision(nil, "culturePayable") end
		if payable then
			-- earlier purchases of this visit may have covered its slots
			local entry = licenceWorths[v:GetId()] or earlierWorths[v:GetId()]
			-- a purchase only raises the slot alternatives, so a licence not
			-- worth buying before is not worth it now either
			local stillCandidate = entry == nil or not entry.rated or AIEvaluate.IsWorthBuying(entry.worth, entry.gross - entry.worth)
			if stillCandidate then
				entry = self.Task:AppraiseWithLimits(v)
			end
			if (self:shouldBuyMovie(v) == 1) then
				local priceToPay = v:GetPrice(TVT.ME)
				if overBudgetSeries then seriesOverBudgetOk = 0 end
				if not affordable then
					self:LogDebug("Not buying " .. v:GetTitle() .. ": keeps the money reserve")
				else
					self:LogInfo("Buying licence: " .. v:GetTitle() .. " (" .. v:GetId() .. ") - Price: " .. priceToPay..", worth: " .. math.floor(entry.worth) .. ", Quality: ".. v.GetQuality()..", MaxTop: "..v.GetMaxTopicality())
					if TVT.md_doBuyProgrammeLicence(v:GetId()) == TVT.RESULT_OK then
						AIEvaluate.ReserveSlots(entry.used)
						TaskSchedule.CountDecision(nil, "buy")
						if culture then TaskSchedule.CountDecision(nil, "cultureBuy") end
						TaskSchedule.CountDecision(nil, "buyWorth" .. TaskMovieDistributor.WorthClass(entry.worth, priceToPay))
						stockBlocks = stockBlocks + TaskMovieDistributor.LicenceBlocks(v)
					end

					self.Task:PayFromBudget(priceToPay)
					self.Task.CurrentBargainBudget = self.Task.CurrentBargainBudget - priceToPay

					--do not spend all available money, if there are enough max-top blocks
					--saves money for antennas
					if blocksCount > 72 and player.maxTopicalityBlocksCount > 10 and player.money < 25000000 then
						self.Task.CurrentBudget = 0
					end
				end
			end
		end
	end
	self.Status = JOB_STATUS_DONE
end

-- buy by worth (AIEvaluate.LicenceWorth): genres are weighted by the
-- personality inside the worth, never banned at random
function JobBuyMovies:shouldBuyMovie(movie)
	local entry = TaskMovieDistributor.WorthOf(movie.GetId())
	if entry ~= nil and entry.allowed ~= false and AIEvaluate.IsWorthBuying(entry.worth, entry.gross - entry.worth)
	   and AIEvaluate.HasNearTermUse(entry.used) then
		return 1
	end
	return 0
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobBidAuctions"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)


function JobBidAuctions:typename()
	return "JobBidAuctions"
end


function JobBidAuctions:Prepare(pParams)
	auctionCandidates = sortedByWorth(self.Task.MoviesAtAuctioneer)
end


-- whether bids are placed at all right now (money and a base licence
-- collection)
function JobBidAuctions:IsBidding()
	-- crisis: no auctions
	if AIEvaluate.InCrisis(getPlayer()) then return false end
	return not (self.Task.CurrentBudget < 0 or self.Task.blocksCount < 24)
end


-- whether the licence needs a rating right now: we lead its auction (our
-- highest bid is kept current for the outbid event) or a bid is possible
-- (not waiting for later in the day, next bid within the budgets and
-- the money reserve). tooEarly: bids wait unless we were outbid.
-- Also returns the auction index, the next bid and the highest bidder.
function JobBidAuctions:MayBid(licence, tooEarly)
	local id = licence:GetId()
	local auctionIndex = TVT.md_getAuctionProgrammeLicenceBlockIndex(id)
	if auctionIndex == nil or auctionIndex < 0 then return false end
	local nextBid = TVT.md_GetAuctionProgrammeLicenceNextBid(auctionIndex)
	local currentBidder = TVT.md_GetAuctionProgrammeLicenceHighestBidder(auctionIndex)
	if currentBidder == TVT.ME then return true, auctionIndex, nextBid, currentBidder end
	local mayBid = not (tooEarly and not outbidLicences[id])
		and nextBid > 0 and nextBid <= self.Task.CurrentBudget and nextBid <= self.Task.CurrentBargainBudget
		and AIEvaluate.CanAfford(nextBid, TVT:GetMoney(), self.Task:BuyReserve(TVT:GetMoney()))
	return mayBid, auctionIndex, nextBid, currentBidder
end


-- bids up to AIEvaluate.MaxBid; licences we were outbid on are bid on
-- again (also early in the day) while the next bid stays below it
function JobBidAuctions:Tick()
	local player = getPlayer()
	if not self:IsBidding() then
		--no money or no base licence collection yet
		self.Status = JOB_STATUS_DONE
		return
	end
	-- bids early in the day are often outbid before the auction ends
	local tooEarly = math.random(10,16) >= player.hour

	for _, v in ipairs(auctionCandidates) do
		local id = v:GetId()
		local mayBid, auctionIndex, nextBid, currentBidder = self:MayBid(v, tooEarly)
		-- rated (again if a purchase of this visit changed the coverage: the
		-- ratings are dropped then, see GetBuyEnv) only if it matters
		local entry = nil
		if mayBid then entry = self.Task:AppraiseWithLimits(v) end
		if entry ~= nil then
			auctionMaxBids[id] = entry.maxBid
			self:LogDebug("auction: " .. v:GetTitle() .. "  nextBid=" .. nextBid .. "  maxBid=" .. entry.maxBid .. "  currentBidder=" .. currentBidder)

			if currentBidder == TVT.ME then
				outbidLicences[id] = nil
			elseif entry.allowed ~= false and nextBid <= entry.maxBid then
				self:LogInfo("[Licence auction] placing bet for: " .. v:GetTitle() .. " (id=" .. id .. ", bid=" .. nextBid .. ", max bid=" .. entry.maxBid .. ", worth=" .. math.floor(entry.worth) .. ")")
				TVT.md_doBidAuctionProgrammeLicence(id)
				if TVT.md_GetAuctionProgrammeLicenceHighestBidder(auctionIndex) == TVT.ME then
					AIEvaluate.ReserveSlots(entry.used)
					outbidLicences[id] = nil
					self.Task:PayFromBudget(nextBid)
					self.Task.CurrentBargainBudget = self.Task.CurrentBargainBudget - nextBid
				end
			end
		end
	end

	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<



-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobSellSuitcaseLicences"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)


function JobSellSuitcaseLicences:typename()
	return "JobSellSuitcaseLicences"
end


function JobSellSuitcaseLicences:Prepare(pParams)

end


function JobSellSuitcaseLicences:Tick()
	--sell content of suitcase
	local myPC = MY:GetProgrammeCollection()
	local nCase = myPC:GetSuitcaseProgrammeLicenceCount()
	local case = myPC:GetSuitcaseProgrammeLicencesArray()
	self:LogDebug("md case has: "..#case)

	--for i=1, #case do self:LogDebug("md case "..i.." : "..tostring(case[i])) end
	if case ~= nil and #case > 0 then
		self:LogInfo("attempting licence sale")
		for i=1,#case
		do
			local v = case[i]
			if v ~= nil
			then
				err = TVT.md_doSellProgrammeLicence(v:GetId())
				if err == 1 then
					self:LogInfo("sold "..v:GetTitle())
				else
					self:LogError("sale failed for "..v:GetTitle() .. " with error code: "..err)
				end

				local player = getPlayer()
				player.programmeLicencesInSuitcaseCount = math.max(0, player.programmeLicencesInSuitcaseCount - 1)
			else
				self:LogError("md sale: nil value")
			end
		end
	else
		self:LogTrace("md: empty suitcase") 
	end

	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<


-- whether a culture licence may be bought over the movie budget and the
-- maximum price: only playing to win, at most like a series over budget
function TaskMovieDistributor.WinCultureOverBudget(phase, culture, price, money)
	return phase == "win" and culture and price < money / 2.5
end


-- class of a purchase for the decision statistics: worth against price
-- (0 = below the price, 1 = up to twice, 2 = more)
function TaskMovieDistributor.WorthClass(worth, price)
	if worth == nil or price == nil or price <= 0 then return 0 end
	local ratio = (worth + price) / price
	if ratio < 1 then return 0 end
	if ratio < 2 then return 1 end
	return 2
end
