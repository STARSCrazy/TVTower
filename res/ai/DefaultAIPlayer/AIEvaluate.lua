-- File: AIEvaluate.lua
-- Fair evaluation functions of the AI: opponent strength, audience
-- prediction and programme value. They only use what a human player can
-- know too: own objects and market offers, the engine's audience model
-- (TVT.audiencePredictor) and the past audience of all channels (as the
-- statistics screen shows it). Hidden values like the quality of an
-- opponent's programme are never read.
--
-- The functions are pure: every engine access goes through an injected
-- "env" table, so tests can stub it. TaskSchedule builds the real one.
--
-- env fields used here:
--   me                                  own player ID
--   memory[playerID][hour + 1]          opponent strength memory (see below)
--   defaultStrength(hour)               strength assumed without history
--   getPastShare(playerID, day, hour)   past audience quote 0..1, -1 = not over yet
--   potentialShare(day, hour)           share of the population watching TV
--   predict(broadcast, day, hour, prev, prevNews, opponents) -> total, audience
--   audienceCorrection(hour) (optional) learnt model bias, see UpdateAccuracy
--   blocks(licence)                     number of blocks
--   blockAudienceFactor(licence, day, hour, blocks) (optional) average
--                                       audience of all blocks relative to the first
--   moneyPerViewer                      ad revenue per viewer (own contracts)
--   topicalityLoss(licence)             money lost by one broadcast
--   imageFactor(licence) (optional)     image effect of the programme, 1 = neutral
--   phase                               game phase ("early", "mid", "late")
--   topicalityLoss(licence, cut)        cut (optional): share of the
--                                       topicality the broadcast cuts
--
-- game knowledge (all optional, see the section GAME KNOWLEDGE):
--   quoteCut, receivers, wearoff(licence)  topicality cut by the quote
--   crowding(hour)                      opponents' profile per target group
--   groupShares(audience)               own audience share per target group
--   experienceFactor(broadcast, hour)   learnt correction per genre/hour class
--   trailerPlan                         first prime run gets planned trailers
--
-- buying and selling (LicenceWorth, MaxBid, SellWorth) also use:
--   day                                 today
--   slotClasses                         list of slot classes {hour,
--                                       alternative, valueDay}: hour =
--                                       representative hour, alternative =
--                                       value per block of the owned licence
--                                       filling the class anyway (0 = not
--                                       covered), valueDay = day predicted for
--   price(licence)                      price to pay now
--   episodes(licence)                   broadcastable episodes (1 = single)
--   canBroadcastAt(licence, day, hour) (optional) time limits (x-rated ...)
--   liveSlot(licence) (optional)        the slot {day, hour, alternative} of
--                                       a live licence, nil if none
--   broadcastLimit(licence) (optional)  broadcasts left (-1/nil: no limit)
--   topicalityRefresh(licence, maxTop) (optional) refresh per day
--   licenceWeight(licence) (optional)   extra preference factor
--   bettyPointsOf(licence) (optional)   Betty points of a broadcast hour
--                                       (see BettyPoints, BettyFactor)
--   licence.topicality/maxTopicality/timesRun (luaLicence fields, optional)
--   genreOf(licence) (optional)         genre for the personality weight
--   targetGroupsOf(licence) (optional)  list of target groups (weights)
--   sellPrice(licence)                  money a sale brings now
--   slotClasses[i].longAlternative/coveredBy/nextAlternative (optional)
--                                       see TaskMovieDistributor:SetSlotAlternatives
--   licence.slotValues (optional)       table: the values per slot class of
--                                       the licence are kept in it, see SlotValue
--   valueVersion (optional)             changes whenever programme values may
--                                       change without the licence changing
--                                       (money per viewer, phase, opponent
--                                       memory); kept slot values of another
--                                       version are dropped
--
-- AIEvaluate itself keeps env.relativeWeights (see ProgrammeValue).

_G["AIEvaluate"] = {}

-- a planned programme is replaced when the new value is this much better
AIEvaluate.SLOT_IMPROVEMENT_THRESHOLD = 0.15
-- weight of a new observation in the opponent strength memory
AIEvaluate.MEMORY_RATE = 0.35
-- weight of a new observation in the prediction accuracy statistics
AIEvaluate.ACCURACY_RATE = 0.2
-- relative topicality cut of one broadcast; the engine cuts at least
-- 0.2 * 0.9 + 0.1 = 28 % (TProgrammeData.CutTopicality)
AIEvaluate.TOPICALITY_CUT = 0.28
-- image term relative to the money term (before personality and phase)
AIEvaluate.IMAGE_SCALE = 0.3
-- learnt model bias (actual / predicted): limits of one observation and
-- observations needed per hour before it is used
AIEvaluate.BIAS_MIN = 0.25
AIEvaluate.BIAS_MAX = 4
AIEvaluate.MIN_OBSERVATIONS = 3
-- safety factor for ads = 1 - weight * relative error, limited
AIEvaluate.SAFETY_ERROR_WEIGHT = 0.75
AIEvaluate.SAFETY_MIN = 0.7
AIEvaluate.SAFETY_MAX = 0.95

-- attraction multiplier of the engine market model by participant count
-- (TAudienceMarketCalculation.GetCompetitionAttractionModifier)
local COMPETITION_MULTIPLIER = {0.4, 0.52, 0.6, 0.65}



-- ===== OPPONENT STRENGTH =====

-- multiplier "k" of the engine market model; hours with few viewers get
-- a bonus of up to 0.15
function AIEvaluate.CompetitionMultiplier(participants, potentialShare)
	local k = COMPETITION_MULTIPLIER[math.max(1, math.min(4, participants))]
	return k + math.max(0, (0.25 - (potentialShare or 0.25)) * 0.6)
end


-- Inverts the engine market model: each channel's audience quote is
-- q_i = a_i * M with M = (1 - prod_j(1 - k * a_j)) / sum_j(a_j).
-- From the observed quotes of all channels the common M is found by
-- bisection (sum q = 1 - prod(1 - k * q_j / M)), the attraction of each
-- channel is then q_i / M.
-- shares: playerID -> quote (0..1); returns playerID -> attraction (0..1)
function AIEvaluate.AttractionsFromShares(shares, k)
	local sum = 0
	local maxShare = 0
	for _, q in pairs(shares) do
		sum = sum + q
		if q > maxShare then maxShare = q end
	end

	local result = {}
	if sum <= 0 then
		for playerID, _ in pairs(shares) do result[playerID] = 0 end
		return result
	end

	local function excess(m)
		local product = 1
		for _, q in pairs(shares) do
			product = product * (1 - k * q / m)
		end
		return 1 - product - sum
	end

	-- excess(k * maxShare) = 1 - sum >= 0, excess(k) <= 0
	local low = k * maxShare
	local high = k
	if sum < 1 then
		for i = 1, 40 do
			local middle = (low + high) / 2
			if excess(middle) > 0 then
				low = middle
			else
				high = middle
			end
		end
	end
	local m = math.max((low + high) / 2, 0.0001)

	for playerID, q in pairs(shares) do
		result[playerID] = math.min(1, q / m)
	end
	return result
end


-- Updates the strength memory with the observed quotes of a past hour.
-- Returns false if the hour is not over yet or the own quote is missing.
function AIEvaluate.UpdateOpponentMemory(env, memory, day, hour)
	local shares = {}
	local participants = 0
	for playerID = 1, 4 do
		local share = env.getPastShare(playerID, day, hour)
		if share ~= nil and share >= 0 then
			shares[playerID] = share
			participants = participants + 1
		end
	end
	if shares[env.me] == nil then return false end
	-- nobody broadcast anything (e.g. before the game started): no information
	local sum = 0
	for _, share in pairs(shares) do sum = sum + share end
	if sum <= 0 then return false end

	local k = AIEvaluate.CompetitionMultiplier(participants, env.potentialShare(day, hour))
	local attractions = AIEvaluate.AttractionsFromShares(shares, k)
	for playerID, attraction in pairs(attractions) do
		if playerID ~= env.me then
			if memory[playerID] == nil then memory[playerID] = {} end
			local old = memory[playerID][hour + 1]
			if old == nil then
				memory[playerID][hour + 1] = attraction
			else
				memory[playerID][hour + 1] = old + AIEvaluate.MEMORY_RATE * (attraction - old)
			end
		end
	end
	return true
end


-- strength (attraction 0..1) of an opponent at the given hour, learnt
-- from his past audience at that hour - never from hidden quality
function AIEvaluate.EstimateOpponentStrength(env, playerID, hour)
	local hours = env.memory and env.memory[playerID]
	if hours ~= nil and hours[hour + 1] ~= nil then
		return hours[hour + 1]
	end
	return env.defaultStrength(hour)
end


-- playerID -> estimated strength of all opponents
function AIEvaluate.OpponentStrengths(env, hour)
	local result = {}
	for playerID = 1, 4 do
		if playerID ~= env.me then
			result[playerID] = AIEvaluate.EstimateOpponentStrength(env, playerID, hour)
		end
	end
	return result
end



-- ===== AUDIENCE AND VALUE =====

-- own audience for the broadcast via the engine model with the opponents'
-- estimated strengths, corrected by the learnt bias of the model at that
-- hour (env.audienceCorrection, optional). Returns the corrected total,
-- the uncorrected audience object (if the env provides one) and the
-- correction factor.
function AIEvaluate.PredictAudience(env, broadcast, day, hour, prevBroadcast, prevNews)
	local opponents = AIEvaluate.OpponentStrengths(env, hour)
	local total, audience = env.predict(broadcast, day, hour, prevBroadcast, prevNews, opponents)
	local correction = 1
	if env.audienceCorrection then correction = env.audienceCorrection(hour) end
	if env.experienceFactor then correction = correction * env.experienceFactor(broadcast, hour) end
	return total * correction, audience, correction
end


-- image term weight relative to the money term: personality (profitImage)
-- and phase via AIProfile.PhaseWeight
function AIEvaluate.ImageWeight(personality, phase)
	if personality == nil or AIProfile == nil then return AIEvaluate.IMAGE_SCALE end
	local imageWeight = AIProfile.PhaseWeight(personality, phase, "image")
	local moneyWeight = AIProfile.PhaseWeight(personality, phase, "money")
	return AIEvaluate.IMAGE_SCALE * imageWeight / math.max(0.1, moneyWeight)
end


-- image weight (ImageWeight) and Betty weight (BettyMoneyRatio) of the
-- personality in the env's phase. ProgrammeValue needs them for every
-- candidate, so they are kept in the env while personality, its
-- profitImage and the phase stay the same.
local function relativeWeights(env, personality)
	local phase = env.phase
	local profitImage = personality and personality.profitImage
	local cached = env.relativeWeights
	if cached ~= nil and cached.personality == personality and cached.phase == phase and cached.profitImage == profitImage then
		return cached.image, cached.betty
	end
	local image = AIEvaluate.ImageWeight(personality, phase)
	local betty = AIEvaluate.BettyMoneyRatio(personality, phase)
	env.relativeWeights = { personality = personality, phase = phase, profitImage = profitImage, image = image, betty = betty }
	return image, betty
end


-- value of broadcasting the licence in the slot (money per broadcast hour):
-- predicted audience x money per viewer, minus the topicality loss in money
-- (2007 idea "value loss per broadcast", spread over the blocks), plus an
-- image term weighted by profitImage and phase
-- Returns the value and the expected whole market quote of the first block
-- (nil without env.receivers). Opponents crowding the programme's target
-- groups lower the value (env.crowding, NicheFactor).
function AIEvaluate.ProgrammeValue(env, licence, day, hour, prev, personality, skill)
	local audience, audienceObject = AIEvaluate.PredictAudience(env, licence, day, hour, prev, nil)
	local quote = nil
	if env.receivers ~= nil and env.receivers > 0 then quote = audience / env.receivers end
	local niche = 1
	if env.crowding ~= nil and audienceObject ~= nil and env.groupShares ~= nil then
		local crowding = env.crowding(hour)
		if crowding ~= nil then
			niche = AIEvaluate.NicheFactor(crowding, env.groupShares(audienceObject), personality)
		end
	end
	local blocks = math.max(1, env.blocks(licence) or 1)
	if env.blockAudienceFactor then
		audience = audience * env.blockAudienceFactor(licence, day, hour, blocks)
	end

	local money = audience * env.moneyPerViewer
	local loss = env.topicalityLoss(licence, 1 - AIEvaluate.TopicalityKeepFor(env, licence, quote)) / blocks
	local imageFactor = 1
	if env.imageFactor then imageFactor = env.imageFactor(licence) end
	local imageWeight, bettyRatio = relativeWeights(env, personality)
	local image = money * imageWeight * imageFactor
	local betty = 0
	if env.bettyPointsOf then
		local points = env.bettyPointsOf(licence)
		betty = money * AIEvaluate.BettyFactor(points, hour, personality, env.phase, bettyRatio)
		if env.phase == "win" then betty = betty + AIEvaluate.WinLoveValue(points, hour, bettyRatio) end
	end

	return (money + image + betty) * niche - loss, quote
end


-- best candidate for the slot by value; with probability skill.mistakeRate
-- the second best. Returns the licence and its value (nil if no candidate).
-- laterSlots (optional): later prime-time slots {day, hour} of the same
-- evening still to fill; a candidate worth clearly more there (weaker
-- opponents, more viewers; see HeadToHeadScore) is kept for them. The
-- value returned is the value in this slot.
function AIEvaluate.BestForSlot(env, candidates, day, hour, prev, personality, skill, rnd, laterSlots)
	local best, bestValue, bestScore = nil, nil, nil
	local second, secondValue, secondScore = nil, nil, nil
	local topValue = nil
	for _, licence in ipairs(candidates) do
		local value = AIEvaluate.ProgrammeValue(env, licence, day, hour, prev, personality, skill)
		if topValue == nil or value > topValue then topValue = value end
		local score = value
		if laterSlots ~= nil and #laterSlots > 0 then
			local later = {}
			for i, slot in ipairs(laterSlots) do
				later[i] = AIEvaluate.ProgrammeValue(env, licence, slot.day, slot.hour, nil, personality, skill)
			end
			score = AIEvaluate.HeadToHeadScore(value, later)
		end
		if bestScore == nil or score > bestScore then
			second, secondValue, secondScore = best, bestValue, bestScore
			best, bestValue, bestScore = licence, value, score
		elseif secondScore == nil or score > secondScore then
			second, secondValue, secondScore = licence, value, score
		end
	end

	local mistakeRate = (skill and skill.mistakeRate) or 0
	if second ~= nil and mistakeRate > 0 and (rnd or math.random)() < mistakeRate then
		return second, secondValue, false
	end
	-- third result: a candidate worth more here was kept for a later slot
	return best, bestValue, best ~= nil and bestValue < topValue
end


-- whether a planned programme should be replaced by the new one
function AIEvaluate.IsSlotImprovement(currentValue, newValue)
	if newValue <= currentValue then return false end
	return newValue - currentValue >= AIEvaluate.SLOT_IMPROVEMENT_THRESHOLD * math.abs(currentValue)
end



-- ===== BUYING AND SELLING LICENCES =====
--
-- A licence is bought once and broadcast several times. Its worth is the
-- sum of the gains of its future broadcasts within LIFETIME_DAYS: each
-- broadcast goes to the slot class where it adds most over what the AI
-- owns for that class anyway (gap analysis over all broadcast hours), with
-- the topicality following the engine rules (cut per broadcast, refresh
-- per day, lower maximum after each broadcast). So the first runs usually
-- go to prime time and later reruns to cheaper slots. Broadcasts within
-- skill.planDays count fully, later ones are discounted per day (time and
-- uncertainty). Plus what a later sale brings back, minus the price.

-- share of the price a bought licence is counted to bring back later.
-- Low on purpose: the AI rarely sells (minimum stock, see TaskArchive)
-- and the money is tied up instead of building stations. Benches with
-- 0.8: the AI hoarded licences (136 at day 27) and lost reach and share.
AIEvaluate.RESALE_SHARE = 0.5
-- share of today's sell price an own licence still brings when sold
-- later (ageing, tied-up money); keeping must gain more than the rest
AIEvaluate.KEEP_RESALE_SHARE = 0.8
-- days between two broadcasts of the same licence/episode (topicality
-- needs that long to recover)
AIEvaluate.RERUN_DAYS = 4
-- broadcasts of one licence/episode counted at most, and the days ahead
AIEvaluate.MAX_BROADCASTS = 4
AIEvaluate.LIFETIME_DAYS = 21
-- weight of a broadcast t days ahead: 1 within planDays, then this per day
AIEvaluate.DISCOUNT_PER_DAY = 0.95
-- maximum topicality lost after n broadcasts in total (engine:
-- TProgrammeData.GetMaxTopicality, 0.6 x 5/12/22/37/57/72/82 %)
AIEvaluate.MAX_TOPICALITY_LOSS = {0.03, 0.072, 0.132, 0.222, 0.342, 0.432, 0.492}
-- days the coverage of the slot classes is planned for (need per class,
-- the near-term window and when the long alternative starts). The same
-- for every skill: skill.planDays only sets how far ahead broadcasts
-- count fully (BroadcastWeight). Benches: with planDays here hard bought
-- more and earlier than normal and lost reach and prime share.
AIEvaluate.COVERAGE_DAYS = 2
-- Betty: share of the broadcast money added per Betty point of a
-- broadcast hour (x engine hour modifier, x Betty weight of personality
-- and phase), kept within these bounds (a weight, no ban). Part of
-- ProgrammeValue, so it steers both buying and the schedule.
-- (Betty points come almost only from these licence facts: the engine's
-- per-programme Betty modifiers are set for 1-2 database entries)
-- (benches: a licence worth factor alone did not raise Betty's love: the
-- loss came from erotic films aired in prime time and at night)
AIEvaluate.BETTY_VALUE_PER_POINT = 0.1
-- positive points (culture: 100 x quality) are far larger than the
-- negative ones (-3 .. -20 per block), so they get a smaller value per
-- point: at 0.1 every culture programme hit the bound (a step function)
AIEvaluate.BETTY_VALUE_PER_POSITIVE_POINT = 0.01
AIEvaluate.BETTY_FACTOR_MIN = -0.7
AIEvaluate.BETTY_FACTOR_MAX = 0.5
-- bounds while playing to win (phase "win"): culture may be worth much
-- more than its ad money, erotic/trash/infomercials much less
AIEvaluate.WIN_BETTY_FACTOR_MIN = -1.5
AIEvaluate.WIN_BETTY_FACTOR_MAX = 1.5
-- money kept after a licence purchase: this share of a day's fixed costs
-- (they are paid at midnight; BudgetManager keeps the hour-based part) ...
-- Benches: 2 days blocked nearly every purchase after day 10 (fixed costs
-- 0.35-0.9M per day vs. 0.7-2M money) and the programme fell behind.
AIEvaluate.RESERVE_DAYS = 0.5
-- ... plus this share of the money per point of expansion drive
-- (stations come first; licences are never bought on credit)
AIEvaluate.RESERVE_SHARE_PER_EXPANSION = 0.02
-- below this many programme blocks in stock the reserve shrinks in
-- proportion (to zero for an empty archive): an outage costs more than
-- the reserve protects; each purchase raises the count and so the reserve.
-- What stays in any case is the part of the day's fixed costs due by the
-- hour (FixedCostsDayShare): nothing in the morning, all of them at night,
-- so a purchase late in the day does not overdraw the account when the
-- fixed costs are paid at midnight (they are paid in full then).
AIEvaluate.EMERGENCY_BLOCKS = 36
-- a licence is bought only if its worth is at least this share of its
-- price: money has other uses (stations, prime-time films later)
AIEvaluate.MIN_WORTH_PER_MONEY = 0.5
-- share of a licence's highest acceptable price (gross / (1 + minimum
-- worth per money)) bid at most: base + per risk point
-- (risk 1..10 -> 0.77..0.95)
AIEvaluate.BID_SHARE_BASE = 0.75
AIEvaluate.BID_SHARE_PER_RISK = 0.02
-- how strongly genre/target group preferences of the personality scale
-- the gain (0 = not at all, 1 = fully)
AIEvaluate.PERSONALITY_WEIGHT_SHARE = 0.5
-- relative change of the money per viewer that outdates kept programme
-- values (TaskSchedule:UpdateEvaluationEnv raises env.valueVersion)
AIEvaluate.VALUE_VERSION_MONEY_CHANGE = 0.05


-- topicality refresh per day (TProgrammeData.RefreshTopicality without
-- the genre/flag modifiers)
function AIEvaluate.RefreshPerDay(maxTopicality)
	return (0.025 + 0.15 * (1.15 - maxTopicality)) * maxTopicality
end


local function maxTopicalityLoss(times)
	if times <= 0 then return 0 end
	local losses = AIEvaluate.MAX_TOPICALITY_LOSS
	return losses[math.min(times, #losses)]
end


-- topicality at each of the given broadcast days (ascending, days from
-- now): cut by TOPICALITY_CUT per broadcast, refreshed daily up to the
-- maximum, which falls with each broadcast. refresh(maxTopicality)
-- (optional) replaces RefreshPerDay; keeps (optional) is the share each
-- broadcast keeps (list, missing entries: 1 - TOPICALITY_CUT; see
-- TopicalityKeep). Returns a list of topicalities.
function AIEvaluate.TopicalityPath(topicality, maxTopicality, timesBroadcasted, days, refresh, keeps)
	refresh = refresh or AIEvaluate.RefreshPerDay
	local result = {}
	local times = timesBroadcasted or 0
	local maxTop0 = maxTopicality + maxTopicalityLoss(times)
	local top, day = topicality, days[1] or 0
	for i, broadcastDay in ipairs(days) do
		local currentMax = math.max(0.01, maxTop0 - maxTopicalityLoss(times))
		for d = day + 1, broadcastDay do
			top = math.min(currentMax, top + refresh(currentMax))
		end
		day = broadcastDay
		result[i] = top
		top = top * ((keeps and keeps[i]) or (1 - AIEvaluate.TOPICALITY_CUT))
		times = times + 1
	end
	return result
end


-- weight of a broadcast t days ahead
function AIEvaluate.BroadcastWeight(t, planDays)
	if t < planDays then return 1 end
	return AIEvaluate.DISCOUNT_PER_DAY ^ (t - planDays + 1)
end


-- preference of the personality for the licence (genre and target
-- groups), damped by PERSONALITY_WEIGHT_SHARE; a weight, never a ban
function AIEvaluate.PersonalityWeight(env, licence, personality)
	if personality == nil then return 1 end
	local weight = 1
	local genre = nil
	if env.genreOf then genre = env.genreOf(licence) end
	if genre ~= nil and personality.genreWeights ~= nil then
		weight = weight * (personality.genreWeights[genre] or 1)
	end
	if env.targetGroupsOf and personality.targetGroupWeights ~= nil then
		local groups = env.targetGroupsOf(licence)
		if groups ~= nil and #groups > 0 then
			local sum = 0
			for _, group in ipairs(groups) do sum = sum + (personality.targetGroupWeights[group] or 1) end
			weight = weight * sum / #groups
		end
	end
	return 1 + AIEvaluate.PERSONALITY_WEIGHT_SHARE * (weight - 1)
end


-- the broadcast days (from now) of each episode: first runs one per day,
-- reruns every RERUN_DAYS (series: once all episodes ran), within
-- LIFETIME_DAYS and MAX_BROADCASTS (or the licence's broadcast limit)
function AIEvaluate.BroadcastPlan(episodes, firstDay, limit)
	local interval = math.max(AIEvaluate.RERUN_DAYS, episodes)
	local maxBroadcasts = AIEvaluate.MAX_BROADCASTS
	if limit ~= nil and limit >= 0 then maxBroadcasts = math.min(maxBroadcasts, limit) end
	local plan = {}
	for episode = 1, episodes do
		local days = {}
		for k = 0, maxBroadcasts - 1 do
			local day = firstDay + (episode - 1) + k * interval
			if day >= AIEvaluate.LIFETIME_DAYS then break end
			table.insert(days, day)
		end
		if #days > 0 then table.insert(plan, days) end
	end
	return plan
end


-- topicality ratio (now = 1) at each broadcast of the plan; keeps: see
-- TopicalityPath (optional)
local function topicalityRatios(env, licence, days, keeps)
	local topicality = licence.topicality or 1
	local maxTopicality = licence.maxTopicality or topicality
	local refresh = nil
	if env.topicalityRefresh then
		refresh = function(maxTop) return env.topicalityRefresh(licence, maxTop) end
	end
	local path = AIEvaluate.TopicalityPath(topicality, maxTopicality, licence.timesRun, days, refresh, keeps)
	local ratios = {}
	for k = 1, #days do
		if topicality > 0 then ratios[k] = path[k] / topicality else ratios[k] = 1 end
	end
	return ratios
end


-- value per block of a fresh broadcast of the licence at that time, nil
-- if it may not run then (env.canBroadcastAt). The audience prediction
-- behind it is the costly part of rating a licence, so the result is kept
-- in licence.slotValues if the licence has that table: whoever creates
-- the licence object decides how long its values hold for changes of the
-- licence itself (see TaskMovieDistributor.GetWrappedLicence); values of
-- an older env.valueVersion (money per viewer, phase or opponent memory
-- changed since) are dropped here.
-- Returns the value and the expected quote (see ProgrammeValue).
function AIEvaluate.SlotValue(env, licence, day, hour, personality, skill)
	local known = licence.slotValues
	if known ~= nil and known.version ~= env.valueVersion then
		for k, _ in pairs(known) do known[k] = nil end
		known.version = env.valueVersion
	end
	local key = day * 24 + hour
	if known ~= nil and known[key] ~= nil then
		return known[key] or nil, known.quotes and known.quotes[key]
	end
	local value, quote = false, nil
	if env.canBroadcastAt == nil or env.canBroadcastAt(licence, day, hour) then
		value, quote = AIEvaluate.ProgrammeValue(env, licence, day, hour, nil, personality, skill)
	end
	if known ~= nil then
		known[key] = value
		if quote ~= nil then
			if known.quotes == nil then known.quotes = {} end
			known.quotes[key] = quote
		end
	end
	return value or nil, quote
end


-- what owning the licence brings: the weighted gains of its future
-- broadcasts (see above) times the personality weight, plus what a
-- later sale brings back. Returns the gross value and the broadcasts
-- {day (from now), hour, value, gain, slot, nearTerm}.
function AIEvaluate.LicenceGrossValue(env, licence, personality, skill)
	local blocks = math.max(1, env.blocks(licence) or 1)
	local episodes = math.max(1, (env.episodes and env.episodes(licence)) or 1)
	local planDays = math.max(1, (skill and skill.planDays) or 1)
	local coverDays = AIEvaluate.COVERAGE_DAYS
	local today = env.day or 0

	-- value per block of a fresh broadcast in each class (and the quote,
	-- which decides the topicality cut)
	local classes = env.slotClasses or {}
	local classValues, classQuotes = {}, {}
	for i, slot in ipairs(classes) do
		classValues[i], classQuotes[i] = AIEvaluate.SlotValue(env, licence, slot.valueDay or today, slot.hour, personality, skill)
	end

	local live = env.liveSlot and env.liveSlot(licence)
	local firstDay = 0
	if live ~= nil then firstDay = math.max(0, live.day - today) end
	local limit = env.broadcastLimit and env.broadcastLimit(licence)

	-- what a broadcast on that day replaces in the class: within the plan
	-- days the weakest covering licence; later the average covering one
	-- (own licences rotate and recover). When rating an own licence for
	-- keeping (env.keepLicenceId), a class it covers falls back to what
	-- steps in without it.
	local keepID = env.keepLicenceId
	local function alternativeOf(slot, day)
		if day >= coverDays then return slot.longAlternative or slot.alternative or 0 end
		if keepID ~= nil and slot.coveredBy ~= nil and slot.coveredBy[keepID] then
			return slot.nextAlternative or 0
		end
		return slot.alternative or 0
	end

	local gain = 0
	local used = {}
	-- all episodes run at the same intervals (one day apart, the later
	-- ones with fewer broadcasts within the lifetime): the topicality
	-- ratios of the first episode hold for all. With the quote-dependent
	-- cut (env.quoteCut) each broadcast of the first episode keeps the
	-- share its chosen slot's quote leaves, so its ratios are found one
	-- broadcast after the other.
	local ratios = nil
	local liveValue, liveQuote = nil, nil
	for _, days in ipairs(AIEvaluate.BroadcastPlan(episodes, firstDay, limit)) do
		local keeps = nil
		if ratios == nil then
			if env.quoteCut then
				ratios, keeps = {}, {}
			else
				ratios = topicalityRatios(env, licence, days)
			end
		end
		for k, day in ipairs(days) do
			if keeps ~= nil then
				local prefix = {}
				for j = 1, k do prefix[j] = days[j] end
				ratios[k] = topicalityRatios(env, licence, prefix, keeps)[k]
			end
			local bestSlot, bestValue, bestGain, bestQuote = nil, nil, nil, nil
			if live ~= nil and k == 1 then
				if liveValue == nil then
					liveValue, liveQuote = AIEvaluate.ProgrammeValue(env, licence, live.valueDay or live.day, live.hour, nil, personality, skill)
				end
				bestSlot, bestValue, bestQuote = live, liveValue, liveQuote
				bestGain = (liveValue - (live.alternative or 0)) * blocks
			else
				local ratio = ratios[k]
				for i, slot in ipairs(classes) do
					local classValue = classValues[i]
					if classValue ~= nil then
						local value = classValue * ratio
						-- trailers are planned for the first prime-time run
						if k == 1 and env.trailerPlan and slot.hour >= AIEvaluate.TRAILER_TARGET_FIRST_HOUR then
							value = value * (1 + AIEvaluate.TRAILER_PLAN_GAIN)
						end
						local slotGain = (value - alternativeOf(slot, day)) * blocks
						if bestGain == nil or slotGain > bestGain then
							bestSlot, bestValue, bestGain, bestQuote = slot, value, slotGain, classQuotes[i]
						end
					end
				end
			end
			if keeps ~= nil then
				local quote = nil
				if bestQuote ~= nil then quote = bestQuote * (ratios[k] or 1) end
				keeps[k] = AIEvaluate.TopicalityKeepFor(env, licence, quote)
			end
			if bestGain ~= nil and bestGain > 0 then
				gain = gain + bestGain * AIEvaluate.BroadcastWeight(day, planDays)
				table.insert(used, { day = day, hour = bestSlot.hour, value = bestValue, gain = bestGain, slot = bestSlot, nearTerm = day < coverDays })
			end
		end
	end

	local weight = AIEvaluate.PersonalityWeight(env, licence, personality)
	if env.licenceWeight then weight = weight * env.licenceWeight(licence) end
	return gain * weight + AIEvaluate.RESALE_SHARE * env.price(licence), used
end


-- what buying the licence for its price brings (> 0: worth buying)
function AIEvaluate.LicenceWorth(env, licence, personality, skill)
	local gross = AIEvaluate.LicenceGrossValue(env, licence, personality, skill)
	-- genres the opponents air a lot (env.genreCrowd: habits, me)
	if env.genreCrowd ~= nil and env.genreOf ~= nil then
		gross = gross * AIEvaluate.GenreCrowdFactor(env.genreCrowd.habits, env.genreCrowd.me, env.genreOf(licence), personality)
	end
	return gross - env.price(licence)
end


-- Betty points of one broadcast of a programme, as the engine scores it
-- (TBetty.CalculateProgrammeScore without the hour modifier and without
-- the per-programme Betty modifiers): only facts of the licence itself
-- (genre, flags, quality). info: {blocks, quality, culture, trash, paid,
-- eroticGenre, eroticSubGenre, women, live}
function AIEvaluate.BettyPoints(info)
	if info == nil then return 0 end
	local blocks = math.max(1, info.blocks or 1)
	local points = 0
	if info.eroticGenre and not info.women then
		points = -20 * blocks
	elseif info.eroticSubGenre and not info.women then
		points = -10 * blocks
	elseif info.paid then
		points = -5 * blocks
	elseif info.trash then
		points = -3 * blocks
	elseif info.culture then
		points = 100 * (info.quality or 0)
	end
	if blocks > 1 then points = points / blocks * 1.1 ^ (blocks - 1) end
	if info.live then points = points * 1.1 end
	return points
end


-- money worth of the love one broadcast hour brings while playing to win
-- (phase "win"): its Betty points x the money a love point is worth
-- (MONEY_PER_LOVE x Betty/money ratio, as for presents). Only positive
-- points (culture). Betty's love does not depend on the audience: a share
-- of the broadcast money alone (BettyFactor) ranks culture far too low in
-- hours with few viewers.
function AIEvaluate.WinLoveValue(points, hour, bettyRatio)
	if points == nil or points <= 0 then return 0 end
	return points * AIEvaluate.BettyHourFactor(hour) * AIEvaluate.MONEY_PER_LOVE * (bettyRatio or 1)
end


-- engine hour modifier of Betty points (TBetty.CalculateProgrammeScore)
function AIEvaluate.BettyHourFactor(hour)
	if hour ~= nil and hour > 0 and hour < 7 then return 0.75 end
	if hour ~= nil and hour > 18 then return 1.25 end
	return 1
end


-- Betty weight of the profile against its money weight
function AIEvaluate.BettyMoneyRatio(personality, phase)
	if personality == nil or AIProfile == nil then return 1 end
	return AIProfile.PhaseWeight(personality, phase, "betty") / math.max(0.1, AIProfile.PhaseWeight(personality, phase, "money"))
end


-- share of the broadcast money a broadcast hour's Betty points are worth:
-- the profile's Betty weight against its money weight (profitImage, phase:
-- more in the late phase), bounded (a weight, no ban)
-- bettyRatio (optional): BettyMoneyRatio(personality, phase), if known
function AIEvaluate.BettyFactor(points, hour, personality, phase, bettyRatio)
	local bettyWeight = bettyRatio or AIEvaluate.BettyMoneyRatio(personality, phase)
	points = points or 0
	local perPoint = AIEvaluate.BETTY_VALUE_PER_POINT
	if points > 0 then perPoint = AIEvaluate.BETTY_VALUE_PER_POSITIVE_POINT end
	local factor = perPoint * bettyWeight * AIEvaluate.BettyHourFactor(hour) * points
	-- soft bound (bound x tanh(factor / bound)): close to linear for small
	-- factors, so culture of different quality keeps different values
	-- instead of all hitting the bound (a step function before)
	local bound = AIEvaluate.BETTY_FACTOR_MAX
	if factor < 0 then bound = -AIEvaluate.BETTY_FACTOR_MIN end
	if phase == "win" then
		bound = AIEvaluate.WIN_BETTY_FACTOR_MAX
		if factor < 0 then bound = -AIEvaluate.WIN_BETTY_FACTOR_MIN end
	end
	if bound <= 0 then return 0 end
	local e = math.exp(math.max(-40, math.min(40, 2 * factor / bound)))
	return bound * (e - 1) / (e + 1)
end


-- share of the day's fixed costs to have ready at that hour (as
-- BudgetManager:UpdateBudget saves for them: nothing until 7:00, then
-- growing to all of them by 20:00)
function AIEvaluate.FixedCostsDayShare(hour)
	if hour == nil or hour <= 7 then return 0 end
	return math.min(24, 4 + hour) / 24
end


-- money to keep after buying a licence: fixed costs (stations, credit
-- interest, ...) of the next RESERVE_DAYS plus an expansion share, at
-- least the fixed costs due by the hour (paid in full at midnight)
-- blocksCount (optional): programme blocks in stock, see EMERGENCY_BLOCKS
-- hour (optional): hour of the day, for the part of the fixed costs due
function AIEvaluate.BuyReserve(money, fixedCostsPerDay, personality, blocksCount, hour)
	local drive = (personality and personality.expansionDrive) or 5
	local fixedCosts = math.max(0, fixedCostsPerDay or 0)
	local reserve = AIEvaluate.RESERVE_DAYS * fixedCosts + AIEvaluate.RESERVE_SHARE_PER_EXPANSION * drive * math.max(0, money or 0)
	if blocksCount ~= nil and blocksCount < AIEvaluate.EMERGENCY_BLOCKS then
		reserve = reserve * math.max(0, blocksCount) / AIEvaluate.EMERGENCY_BLOCKS
	end
	return math.max(reserve, fixedCosts * AIEvaluate.FixedCostsDayShare(hour))
end


-- whether paying the price keeps the reserve (never into credit)
function AIEvaluate.CanAfford(price, money, reserve)
	return (money or 0) - price >= math.max(0, reserve or 0)
end


-- whether a rated licence would be broadcast within the plan days
-- (used: see LicenceGrossValue). A licence only worth something later
-- is not bought now: the market keeps offering new licences, and
-- buying ahead filled the archive (130+ licences by day 27 in benches,
-- money missing for stations, planning cost per tick up)
function AIEvaluate.HasNearTermUse(used)
	for _, entry in ipairs(used or {}) do
		if entry.nearTerm and (entry.gain or 0) > 0 then return true end
	end
	return false
end


-- whether a licence of that worth and price is worth buying
function AIEvaluate.IsWorthBuying(worth, price)
	return worth > 0 and worth >= AIEvaluate.MIN_WORTH_PER_MONEY * price
end


-- the highest bid for a gross value: a share of the highest price that
-- still passes IsWorthBuying, more with a risky personality
function AIEvaluate.MaxBidForGross(gross, personality)
	local risk = (personality and personality.risk) or 5
	local share = math.min(0.99, AIEvaluate.BID_SHARE_BASE + AIEvaluate.BID_SHARE_PER_RISK * risk)
	return math.floor(math.max(0, gross) / (1 + AIEvaluate.MIN_WORTH_PER_MONEY) * share)
end


-- the highest bid for a licence in an auction (stays below its gross
-- value, the price at which buying stops paying)
function AIEvaluate.MaxBid(env, licence, personality, skill)
	return AIEvaluate.MaxBidForGross(AIEvaluate.LicenceGrossValue(env, licence, personality, skill), personality)
end


-- licences sorted by worth per money (best first); entries
-- {licence, worth, perMoney}
function AIEvaluate.RankByWorthPerMoney(env, licences, personality, skill)
	local ranked = {}
	for _, licence in ipairs(licences) do
		local worth = AIEvaluate.LicenceWorth(env, licence, personality, skill)
		local price = math.max(1, env.price(licence))
		table.insert(ranked, { licence = licence, worth = worth, perMoney = worth / price })
	end
	table.sort(ranked, function(a, b) return a.perMoney > b.perMoney end)
	return ranked
end


-- a bought licence covers the classes of its near-term broadcasts: they
-- are no gaps any more. used: the broadcasts from LicenceGrossValue
function AIEvaluate.ReserveSlots(used)
	for _, entry in ipairs(used or {}) do
		if entry.nearTerm and entry.slot ~= nil then
			entry.slot.alternative = math.max(entry.slot.alternative or 0, entry.value)
		end
	end
end


-- keeping vs selling an own licence: the gain of its next broadcasts
-- over what fills the slot classes without it (same model as buying,
-- LicenceGrossValue with env.keepLicenceId), plus what a later sale
-- brings back, minus what selling it now brings. < 0: selling pays more.
function AIEvaluate.SellWorth(env, licence, personality, skill)
	local keepEnv = setmetatable({
		keepLicenceId = licence.Id,
		price = function() return 0 end,
		liveSlot = function() return nil end
	}, { __index = env })
	local gain = AIEvaluate.LicenceGrossValue(keepEnv, licence, personality, skill)
	local sellPrice = env.sellPrice(licence)
	return gain + AIEvaluate.KEEP_RESALE_SHARE * sellPrice - sellPrice
end



-- ===== ADS =====

-- bitwise and of two non-negative integers (no bit operators needed)
local function bitAnd(a, b)
	local result, bit = 0, 1
	while a > 0 and b > 0 do
		if a % 2 == 1 and b % 2 == 1 then result = result + bit end
		a, b, bit = math.floor(a / 2), math.floor(b / 2), bit * 2
	end
	return result
end

-- programme flags the engine checks ad limits against
-- (TProgramme.GetProgrammeFlags = data flags like LIVE or XRATED).
-- Not licence.GetFlags(): that is the licence's own base flag field.
function AIEvaluate.ProgrammeFlagsOf(licence)
	return licence.GetDataFlags()
end


-- programme genre the engine checks genre limits against
function AIEvaluate.ProgrammeGenreOf(licence)
	return licence.GetGenre()
end


-- whether an ad contract accepts a programme of that genre and with those
-- flags in front of it (as TAdContract.IsPassingRequirements: a genre
-- limit -1 means "not limited", genre 0 is a real genre; flags are bit
-- masks). genre or flags nil/-1: unknown, that check is skipped.
function AIEvaluate.AdAcceptsProgramme(contract, genre, flags)
	if genre ~= nil and genre >= 0 then
		local limitedGenre = contract.GetLimitedToProgrammeGenre()
		if limitedGenre >= 0 and limitedGenre ~= genre then return false end
	end
	if flags ~= nil and flags >= 0 then
		local limitedFlag = contract.GetLimitedToProgrammeFlag()
		if limitedFlag > 0 and bitAnd(limitedFlag, flags) == 0 then return false end
		local forbiddenFlag = contract.GetForbiddenProgrammeFlag()
		if forbiddenFlag > 0 and bitAnd(forbiddenFlag, flags) ~= 0 then return false end
	end
	return true
end


-- whether all ad contracts planned after the blocks of a programme still
-- pass with it: genre/flag limits and the minimum audience.
-- expectedAudience(contract): audience the AI counts on in the contract's
-- target group; me: own playerID (for GetMinAudience)
function AIEvaluate.AdsFitProgramme(contracts, genre, flags, expectedAudience, me)
	for _, contract in ipairs(contracts) do
		if not AIEvaluate.AdAcceptsProgramme(contract, genre, flags) then return false end
		if expectedAudience(contract) < contract.GetMinAudience(me) then return false end
	end
	return true
end



-- ===== AD CONTRACT VALUE AND ASSIGNMENT =====
--
-- A contract pays its profit when all its spots ran in time and costs
-- its penalty when it fails. Its value per spot is the profit times the
-- chance to make it minus the failure chance times the penalty. The chance
-- comes from the audience the AI expects in the contract's target group
-- in the slots it could use (own past or predicted audience).
-- "slots": list of {audienceFor(targetGroup) -> audience (target group 0
-- = all), genre, flags (of the programme before the ad; both nil =
-- unknown), count (optional, how often the slot occurs per day)}.
-- env: me, audienceError (optional, relative error of the audience
-- estimates), openSpots (optional, unsent spots of the own contracts that
-- need the same slots)

-- relative error of an audience estimate when the env gives none
AIEvaluate.AD_AUDIENCE_ERROR = 0.25
-- slot uses a contract should have per spot: with fewer it may fail
-- (other contracts need slots too, audiences vary); at one use per spot
-- the failure chance is 1/2, at none it is 1
AIEvaluate.CONTRACT_SLOT_MARGIN = 2
-- weight of the penalty per risk point below 5 (risk 8: 0.82, risk 3: 1.12)
AIEvaluate.RISK_PENALTY_WEIGHT = 0.06
-- highest failure chance of a "good" contract signed without need
-- (risk 5), per risk point +GOOD_CONTRACT_RISK_FAIL
AIEvaluate.GOOD_CONTRACT_FAIL = 0.15
AIEvaluate.GOOD_CONTRACT_RISK_FAIL = 0.03
-- percent chance per risk point to take a hard contract with a surplus
-- spot anyway (risk 5: 35 %, the old AI took 40 % below difficulty hard)
AIEvaluate.RISK_SIGN_CHANCE = 7


-- highest failure chance of a contract signed without need ("good"
-- contracts); in a crisis CrisisMaxFail
function AIEvaluate.GoodContractFailLimit(personality, crisis)
	if crisis then return AIEvaluate.CrisisMaxFail(personality) end
	local risk = (personality and personality.risk) or 5
	return math.max(0, AIEvaluate.GOOD_CONTRACT_FAIL + AIEvaluate.GOOD_CONTRACT_RISK_FAIL * (risk - 5))
end


-- highest failure chance of a contract with more spots than a
-- requisition needs: the more surplus spots, the safer it has to be
function AIEvaluate.SurplusFailLimit(personality, surplusSpots)
	return AIEvaluate.GoodContractFailLimit(personality, false) * 2 / (1 + math.max(1, surplusSpots or 1))
end


-- the one signing rule for a rated offer (rated: {value, fail} of
-- ContractValue): the value must be positive, in a crisis the failure
-- chance within CrisisMaxFail, and with surplus spots (more spots than a
-- requisition needs) within SurplusFailLimit. Returns ok, reason.
function AIEvaluate.OfferAcceptable(rated, personality, crisis, surplusSpots)
	if rated == nil then return false, "not rated" end
	if rated.value <= 0 then return false, "no value" end
	if crisis and rated.fail > AIEvaluate.CrisisMaxFail(personality) then return false, "crisis risk" end
	if (surplusSpots or 0) > 0 and rated.fail > AIEvaluate.SurplusFailLimit(personality, surplusSpots) then
		return false, "surplus spots too risky"
	end
	return true
end


-- a rated offer is a "good" contract (signed without need): positive
-- value and a failure chance within GoodContractFailLimit
function AIEvaluate.GoodOffer(rated, personality, crisis)
	if rated == nil then return false end
	return rated.value > 0 and rated.fail <= AIEvaluate.GoodContractFailLimit(personality, crisis)
end


-- percent chance to sign a hard contract with a surplus spot
function AIEvaluate.RiskSignChance(personality)
	local risk = (personality and personality.risk) or 5
	return AIEvaluate.RISK_SIGN_CHANCE * risk
end


-- chance that a slot with that expected audience satisfies a minimum
-- audience: 0 below (1 - error), 1 above (1 + error), linear between
function AIEvaluate.AdSuccessChance(audience, minAudience, relError)
	if minAudience <= 0 then return 1 end
	local err = math.max(0.01, relError or AIEvaluate.AD_AUDIENCE_ERROR)
	local ratio = (audience or 0) / minAudience
	return math.max(0, math.min(1, (ratio - (1 - err)) / (2 * err)))
end


-- whether a contract is limited to genres or programme flags
-- (genre limit -1 = not limited, see AdAcceptsProgramme)
function AIEvaluate.HasProgrammeLimits(contract)
	return contract.GetLimitedToProgrammeGenre() >= 0 or contract.GetLimitedToProgrammeFlag() > 0 or contract.GetForbiddenProgrammeFlag() > 0
end


-- whether the programme before an ad slot allows the contract; with an
-- unknown programme only contracts without genre/flag limits fit
function AIEvaluate.ContractFitsSlot(contract, slot)
	if slot.genre == nil and slot.flags == nil then
		return not AIEvaluate.HasProgrammeLimits(contract)
	end
	return AIEvaluate.AdAcceptsProgramme(contract, slot.genre, slot.flags)
end


-- chance (0..1) that the contract fails: the expected successful slot
-- uses within its days (minus what the own open spots need) against
-- CONTRACT_SLOT_MARGIN uses per spot
function AIEvaluate.ContractFailChance(env, contract, slots)
	local spots = math.max(1, contract.GetSpotCount())
	local targetGroup = contract.GetLimitedToTargetGroup()
	local minAudience = contract.GetMinAudience(env.me)
	local days = math.max(1, contract.GetDaysToFinish())
	local chances, count = 0, 0
	for _, slot in ipairs(slots or {}) do
		local n = slot.count or 1
		count = count + n
		if AIEvaluate.ContractFitsSlot(contract, slot) then
			chances = chances + n * AIEvaluate.AdSuccessChance(slot.audienceFor(targetGroup), minAudience, env.audienceError)
		end
	end
	if count == 0 then return 1 end
	local free = 1
	if env.openSpots ~= nil then free = math.max(0, 1 - env.openSpots / (count * days)) end
	local usesPerSpot = chances * days * free / spots
	local margin = AIEvaluate.CONTRACT_SLOT_MARGIN
	return math.max(0, math.min(1, (margin - usesPerSpot) / margin))
end


-- value per spot of signing the contract: profit per spot x chance to
-- make it - failure chance x penalty per spot. A risky personality weighs
-- the penalty less, a cautious one more; target group contracts get the
-- personality's target group weight on the profit (a weight, no ban).
-- Returns the value and the failure chance.
function AIEvaluate.ContractValue(env, contract, slots, personality, skill)
	local spots = math.max(1, contract.GetSpotCount())
	local profit = contract.GetProfit(env.me) / spots
	local penalty = contract.GetPenalty(env.me) / spots
	local fail = AIEvaluate.ContractFailChance(env, contract, slots)
	local risk = (personality and personality.risk) or 5
	local penaltyWeight = math.max(0.5, 1 + AIEvaluate.RISK_PENALTY_WEIGHT * (5 - risk))
	-- in a crisis a penalty hurts twice: safe contracts first
	if env.crisis then penaltyWeight = 2 * penaltyWeight end
	local weight = 1
	local targetGroup = contract.GetLimitedToTargetGroup()
	if targetGroup > 0 and personality ~= nil and personality.targetGroupWeights ~= nil then
		weight = 1 + AIEvaluate.PERSONALITY_WEIGHT_SHARE * ((personality.targetGroupWeights[targetGroup] or 1) - 1)
	end
	return profit * weight * (1 - fail) - fail * penalty * penaltyWeight, fail
end


-- Assigns the open spots of the own contracts to the ad slots of the
-- planning window. contracts: list of {spots (to place in the window),
-- profitPerSpot, minAudience, targetGroup, mustSend (has to run now,
-- e.g. its last day), acuteness, fits(slotIndex) (optional: genre/flag
-- limits, deadline)}; slots: list of {audienceFor(targetGroup)} (the
-- audience counted on, safety margin included).
-- skill.useAdAssignment: greedy by value density - must-send contracts
-- first, then the pairs with the highest profit per viewer of the slot
-- (a contract takes the smallest slot it fits, big slots stay for big
-- contracts). Without it today's order: each slot in turn gets the most
-- acute fitting contract (minimum audience x acuteness).
-- Returns slotIndex -> contract (slots without a contract stay nil).
function AIEvaluate.AssignContracts(env, contracts, slots, skill)
	local assignment = {}
	local left = {}
	for k, contract in ipairs(contracts) do left[k] = contract.spots or 0 end
	local function feasible(contract, i)
		if contract.fits ~= nil and not contract.fits(i) then return false end
		return slots[i].audienceFor(contract.targetGroup) >= contract.minAudience
	end

	if skill == nil or not skill.useAdAssignment then
		for i = 1, #slots do
			local best, bestWeight = nil, nil
			for k, contract in ipairs(contracts) do
				if left[k] > 0 and feasible(contract, i) then
					local weight = math.floor(contract.minAudience / 1000 + 0.5) * (contract.acuteness or 0)
					if bestWeight == nil or weight > bestWeight then best, bestWeight = k, weight end
				end
			end
			if best ~= nil then
				assignment[i] = contracts[best]
				left[best] = left[best] - 1
			end
		end
		return assignment
	end

	local candidates = {}
	for k, contract in ipairs(contracts) do
		if left[k] > 0 then
			for i, slot in ipairs(slots) do
				if feasible(contract, i) then
					table.insert(candidates, {
						k = k, i = i,
						must = (contract.mustSend and 1) or 0,
						density = contract.profitPerSpot / math.max(1, slot.audienceFor(0)),
						slack = slot.audienceFor(contract.targetGroup) - contract.minAudience
					})
				end
			end
		end
	end
	table.sort(candidates, function(a, b)
		if a.must ~= b.must then return a.must > b.must end
		if a.density ~= b.density then return a.density > b.density end
		if a.slack ~= b.slack then return a.slack < b.slack end
		if a.i ~= b.i then return a.i < b.i end
		return a.k < b.k
	end)
	for _, candidate in ipairs(candidates) do
		if assignment[candidate.i] == nil and left[candidate.k] > 0 then
			assignment[candidate.i] = contracts[candidate.k]
			left[candidate.k] = left[candidate.k] - 1
		end
	end
	return assignment
end


-- image cost of an infomercial relative to the image term of a programme
-- (the engine lowers the image with each infomercial, like paid programmes)
AIEvaluate.INFOMERCIAL_IMAGE_COST = 1
-- share of the alternative's value an infomercial has to gain (or lose)
-- before the slot is switched to it (or back)
AIEvaluate.INFOMERCIAL_SWITCH_MARGIN = 0.15


-- what an infomercial brings over a programme: for every hour (block) it
-- occupies its value minus the value of the best alternative there
-- (programme + ad; in prime time or the classic window that is a lot).
-- slots: list of {hour, audience (expected for the infomercial),
-- alternative (value of the alternative in that hour)}; > 0: worth it
function AIEvaluate.InfomercialGain(env, slots, revenuePerViewer, personality)
	local gain = 0
	for _, slot in ipairs(slots) do
		gain = gain + AIEvaluate.InfomercialValue(env, slot.audience, revenuePerViewer, slot.hour, personality) - (slot.alternative or 0)
	end
	return gain
end

-- value of an infomercial in a slot (money per broadcast hour, comparable
-- with ProgrammeValue): audience x revenue per viewer, minus the image
-- cost (weighted by profitImage and phase: Growth accepts more, Image
-- less) and Betty's dislike of infomercials
function AIEvaluate.InfomercialValue(env, audience, revenuePerViewer, hour, personality)
	local money = (audience or 0) * (revenuePerViewer or 0)
	local imageWeight, bettyRatio = relativeWeights(env, personality)
	local betty = AIEvaluate.BettyFactor(AIEvaluate.BettyPoints({ paid = true }), hour, personality, env.phase, bettyRatio)
	return money * (1 - imageWeight * AIEvaluate.INFOMERCIAL_IMAGE_COST + betty)
end



-- ===== CREDIT AND STATIONS =====

-- credit interest per day (on the highest credit of the day before,
-- config/gamesettings default interestRateCredit)
AIEvaluate.CREDIT_INTEREST = 0.05
-- days a credit taken for a purchase is assumed to be kept
AIEvaluate.CREDIT_FINANCING_DAYS = 5
-- money kept besides the fixed costs and planned purchases before
-- repaying credit (licences, news, room for small purchases)
AIEvaluate.CREDIT_OPERATING_RESERVE = 400000
-- credit is taken in steps of this
AIEvaluate.CREDIT_STEP = 10000
-- days a station purchase is rated for by phase: early stations pay
-- longer (and before opponents share the area)
AIEvaluate.STATION_DAYS = { early = 35, mid = 28, late = 21, win = 21 }


-- credit to take now (0 = none): only to pay planned purchases with a
-- positive return (plannedSpend) and the fixed costs due (fixedCosts24h)
-- when the money does not cover them. env: money, creditAvailable,
-- reserve (optional, extra money to keep)
function AIEvaluate.CreditNeed(env, plannedSpend, fixedCosts24h)
	local need = math.max(0, plannedSpend or 0) + math.max(0, fixedCosts24h or 0) + (env.reserve or 0) - (env.money or 0)
	if need <= 0 then return 0 end
	need = math.ceil(need / AIEvaluate.CREDIT_STEP) * AIEvaluate.CREDIT_STEP
	return math.max(0, math.min(need, env.creditAvailable or 0))
end


-- credit to repay now: what the money holds beyond the fixed costs of a
-- day, the planned purchases and CREDIT_OPERATING_RESERVE (credit costs
-- interest every day, so it is repaid as soon as it is not needed).
-- The reserve is flat: a reserve growing with the spending kept the
-- credit forever late in the game (bench: credit 28M at day 56).
-- env: money, credit
function AIEvaluate.CreditRepay(env, fixedCosts24h, plannedSpend)
	local keep = math.max(0, fixedCosts24h or 0) + math.max(0, plannedSpend or 0) + AIEvaluate.CREDIT_OPERATING_RESERVE
	local repay = math.floor(math.max(0, (env.money or 0) - keep) / AIEvaluate.CREDIT_STEP) * AIEvaluate.CREDIT_STEP
	return math.max(0, math.min(repay, env.credit or 0))
end


-- can a purchase be paid with money and credit and still leave the
-- liquidity (money + remaining credit line) at the crisis exit level?
-- Without this check a large planned station took the whole credit line,
-- was bought and started a crisis (bench: credit 10M+ at day 56).
-- finance: money, creditAvailable, fixedCosts
function AIEvaluate.PurchaseFinanceable(price, finance, personality)
	local _, exitLevel = AIEvaluate.CrisisLevels(finance.fixedCosts or 0, personality)
	local liquidity = (finance.money or 0) + math.max(0, finance.creditAvailable or 0)
	return price <= liquidity - exitLevel
end


-- weight of reach against money in the personality's phase (Expander
-- higher)
function AIEvaluate.ReachWeight(personality, phase)
	if AIProfile == nil then return 1 end
	return AIProfile.PhaseWeight(personality, phase, "reach") / math.max(0.1, AIProfile.PhaseWeight(personality, phase, "money"))
end


-- days a station purchase is rated for in the phase
function AIEvaluate.StationDays(phase)
	return AIEvaluate.STATION_DAYS[phase] or AIEvaluate.STATION_DAYS.mid
end


-- what a station brings over the days: its additional receivers x the
-- ad income per receiver and day (own income, so it follows how well
-- programme and ads use the reach) x the reach weight, minus its running
-- costs and its price (and the interest if it is paid by credit).
-- station: {price, exclusiveReceivers, runningCosts (per day),
-- financingCost (optional)}; env: revenuePerReceiver, reachWeight
-- (optional). < 0: the station does not pay.
-- For selling: price = what selling brings now (keeping forgoes it).
function AIEvaluate.StationROI(env, station, days)
	local revenue = (station.exclusiveReceivers or 0) * (env.revenuePerReceiver or 0) * (env.reachWeight or 1)
	return (revenue - (station.runningCosts or 0)) * days - (station.price or 0) - (station.financingCost or 0)
end


-- interest for paying the price (partly) by credit
function AIEvaluate.FinancingCost(creditPart)
	return math.max(0, creditPart or 0) * AIEvaluate.CREDIT_INTEREST * AIEvaluate.CREDIT_FINANCING_DAYS
end



-- ===== NEWS =====

-- share of the news audience's money a news item of quality x topicality
-- 1 is worth (it leads the audience into the next programme and adds
-- image); a guess for ranking news against their price
AIEvaluate.NEWS_VALUE_SHARE = 0.15
-- added to a news price when ranking value per price (paid news cost 0)
AIEvaluate.NEWS_PRICE_FLOOR = 5000


-- value of a news item in the news show at that hour: expected news
-- audience (env.newsAudience(hour)) x money per viewer x quality x
-- topicality, weighted by the personality's interest in news; culture
-- news while the culture award runs (env.cultureAward) count 1 + 2 x
-- env.awardInterest (AIEvaluate.AwardInterest, default 1: x3)
function AIEvaluate.NewsValue(env, news, hour, personality)
	local audience = (env.newsAudience and env.newsAudience(hour)) or 0
	local interest = 0.6 + 0.08 * ((personality and personality.news) or 5)
	local value = audience * (env.moneyPerViewer or 0) * AIEvaluate.NEWS_VALUE_SHARE * news.GetQuality() * news.GetTopicality() * interest
	if env.cultureAward and env.cultureGenre ~= nil and news.GetGenre() == env.cultureGenre then value = value * (1 + 2 * (env.awardInterest or 1)) end
	-- culture news raise Betty's love: worth more while playing to win
	if env.winMode and env.cultureGenre ~= nil and news.GetGenre() == env.cultureGenre then value = value * (1 + AIEvaluate.WIN_CULTURE_NEWS) end
	return value
end


-- price still to pay for a news item (0 if already paid)
function AIEvaluate.NewsPrice(env, news)
	if news.IsPaid() == 1 then return 0 end
	return math.max(0, news.GetPrice(env.me))
end


-- the news sorted by value per price (best first; a copy)
function AIEvaluate.RankNews(env, newsList, hour, personality)
	local scores = {}
	local ranked = {}
	for i, news in ipairs(newsList) do
		local price = AIEvaluate.NewsPrice(env, news)
		scores[news] = AIEvaluate.NewsValue(env, news, hour, personality) / (price + AIEvaluate.NEWS_PRICE_FLOOR)
		ranked[i] = news
	end
	table.sort(ranked, function(a, b) return scores[a] > scores[b] end)
	return ranked
end



-- ===== PREDICTION ACCURACY =====

-- The engine model misses parts of the real audience (news lead-in,
-- audience flow, sequence effects), so the AI learns per hour how far off
-- it is: "bias" = actual / model value. Statistics live in the schedule
-- task (hourly tables are 1 based):
--   guessedAudienceBias[h], guessedAudienceBiasCount[h]  learnt correction
--   guessedAudienceAccuracy*  relative error of the corrected prediction
-- rawPredicted: the uncorrected model value; returns the relative error
function AIEvaluate.UpdateAccuracy(stats, hour, rawPredicted, actual)
	if rawPredicted == nil or actual == nil or rawPredicted <= 0 or actual < 0 then return nil end
	local rate = AIEvaluate.ACCURACY_RATE
	local index = hour + 1
	if stats.guessedAudienceBias == nil then stats.guessedAudienceBias = {} end
	if stats.guessedAudienceBiasCount == nil then stats.guessedAudienceBiasCount = {} end
	if stats.guessedAudienceAccuracyHourly == nil then stats.guessedAudienceAccuracyHourly = {} end
	if stats.guessedAudienceAccuracyHourlyCount == nil then stats.guessedAudienceAccuracyHourlyCount = {} end

	-- error of what we predicted (with the correction known so far)
	local predicted = rawPredicted * AIEvaluate.AudienceCorrection(stats, hour)
	local relError = math.abs(predicted - actual) / math.max(actual, 1)

	stats.guessedAudienceAccuracyTotal = (stats.guessedAudienceAccuracyTotal or relError) * (1 - rate) + relError * rate
	stats.guessedAudienceAccuracyTotalCount = (stats.guessedAudienceAccuracyTotalCount or 0) + 1
	local old = stats.guessedAudienceAccuracyHourly[index] or relError
	stats.guessedAudienceAccuracyHourly[index] = old * (1 - rate) + relError * rate
	stats.guessedAudienceAccuracyHourlyCount[index] = (stats.guessedAudienceAccuracyHourlyCount[index] or 0) + 1

	-- learn the bias (single outliers are limited)
	local ratio = math.max(AIEvaluate.BIAS_MIN, math.min(AIEvaluate.BIAS_MAX, actual / rawPredicted))
	local oldBias = stats.guessedAudienceBias[index]
	if oldBias == nil then
		stats.guessedAudienceBias[index] = ratio
	else
		stats.guessedAudienceBias[index] = oldBias * (1 - rate) + ratio * rate
	end
	stats.guessedAudienceBiasCount[index] = (stats.guessedAudienceBiasCount[index] or 0) + 1
	return relError
end


-- learnt correction of the model for the hour (1 until enough data)
function AIEvaluate.AudienceCorrection(stats, hour)
	local counts = stats.guessedAudienceBiasCount
	if counts == nil or (counts[hour + 1] or 0) < AIEvaluate.MIN_OBSERVATIONS then return 1 end
	return stats.guessedAudienceBias[hour + 1] or 1
end


-- share of the corrected prediction the AI counts on when choosing ads:
-- the larger its past error at that hour, the more careful it is.
-- nil until enough data (callers keep their old factors).
function AIEvaluate.SafetyFactor(stats, hour)
	local counts = stats.guessedAudienceBiasCount
	if counts == nil or (counts[hour + 1] or 0) < AIEvaluate.MIN_OBSERVATIONS then return nil end
	local relError = (stats.guessedAudienceAccuracyHourly and stats.guessedAudienceAccuracyHourly[hour + 1]) or 0.25
	return math.max(AIEvaluate.SAFETY_MIN, math.min(AIEvaluate.SAFETY_MAX, 1 - AIEvaluate.SAFETY_ERROR_WEIGHT * relError))
end



-- ===== CHEAP HEURISTIC =====

-- The old attraction heuristic of the AI (quality, topicality, reruns,
-- first broadcasts in prime time). No audience model, so it is cheap; used
-- to prefilter candidates before the expensive value calculation and for
-- infomercials.
function AIEvaluate.HeuristicAttraction(broadcastMaterialSource, hour, forPlayer)
	if broadcastMaterialSource == nil then return 0 end

	-- how much does time affect the attraction (horror/infomercials at night)
	local timeMod = 1.0
	-- how much does the audience like a genre/flag
	local audienceMod = 1.0
	-- how much likes the player to send this kind of programme/infomercial
	local playerMod = 1.0

	-- "GetQuality()" already contains topicality-influence for infomercials and programmes
	local quality = broadcastMaterialSource.GetQuality()
	local isLive = false
	local isCustomProd = false

	-- infomercials?
	if broadcastMaterialSource.IsAdContract() == 1 then
		audienceMod = 0.55
		--infomercials are more appreciated during night and morning
		--and less during afternoon/primetime
		if hour ~= nil then
			if hour >= 0 and hour <= 7 then timeMod = 1.07 end
			if hour >=10 and hour <=12 then timeMod = 1.05 end
			if hour >=13 and hour <=16 then timeMod = 0.95 end
			if hour >=17 and hour <=23 then timeMod = 0.85 end
		end

		-- modify attraction by a player-individual modifier.
		playerMod = forPlayer.Strategy.GetInfomercialWeight()

	-- paid programming?
	elseif broadcastMaterialSource.IsProgrammeLicence() == 1 then
		if broadcastMaterialSource.HasDataFlag(TVT.Constants.ProgrammeDataFlag.PAID) == 1 then
			audienceMod = 0.75
			--infomercials are more appreciated during night and morning
			--and less during afternoon/primetime
			if hour ~= nil then
				if hour >= 0 and hour <=14 then timeMod = 1.10 end
				if hour >=20 and hour <=22 then timeMod = 0.90 end
			end
		else
			--for custom live productions quality data is not yet available...
			if broadcastMaterialSource:IsLive() > 0 then
				quality = math.max(quality, 0.4)
				isLive = true
			end
			if broadcastMaterialSource.data:IsAPlayersCustomProduction() > 0 then
				isCustomProd = true
			end
		end
	end

	local result = playerMod * timeMod * audienceMod * quality

	if broadcastMaterialSource.IsProgrammeLicence() == 1 then
		local top = broadcastMaterialSource:GetTopicality()
		local relTop = broadcastMaterialSource:GetRelativeTopicality()
		if relTop == 1 then
			result = result * 1.5
		else
			result = result * relTop
			if (forPlayer.blocksCount > 56) or hour > 16 then
				result = result * relTop
			end
		end
		if forPlayer.blocksCount > 144 and relTop < 0.99 then result=result * 0.5 end
		local timesShown = broadcastMaterialSource:GetTimesBroadcasted(forPlayer)
		if timesShown >= 7 then
			result=result * 0.3
		elseif timesShown >= 5 then
			result=result * 0.6
		elseif timesShown >= 3 then
			result=result * 0.8
		elseif timesShown == 0 then
			result=result * 1.3
			if isLive then result = result * 1.5 end
			if isCustomProd then result = result * 1.5 end
			local minHour = 19
			if top > 0.99 then result = result * 1.5 end

			--in growth phase send good programmes earlier, later they may be too expensive
			--to waste before prime time
			if forPlayer.coverage > 0.4 and forPlayer.coverage < 0.9 then minHour = 17 end
			if (hour < minHour or hour > 22) and not isLive then
				--TODO make genre dependent; many blocks - new cheap stuff also earlier
				if top > 0.8 then
					result= result * 0.3
				end
			end
		end
		if hour == 19 or hour == 0 then
			local blocks = broadcastMaterialSource:GetBlocks(2)
			if blocks == 1 then result = result * 1.75 end
		end
		if TVT.Constants.AwardType.CULTURE == forPlayer.currentAwardType then
			if broadcastMaterialSource.data:IsCulture() > 0 then
				result = result * 3
			end
		end
	end
	return result
end



-- ===== CRISIS =====
--
-- When the AI cannot pay its way - in debt beyond what its personality
-- accepts, or with money and remaining credit line together below the
-- fixed costs of a day - it plays safe until it recovered: no stations,
-- auctions or licences beyond emergency fillers, licences and stations
-- that do not pay are sold, ad contracts are chosen by safety, money
-- repays credit first, unused news abonnements are cancelled. Only own
-- finance data is used. A risky personality enters later (it accepts
-- deeper debt and a thinner cushion) and leaves sooner.

-- money + credit still available below this many daily fixed costs
-- enters the crisis (risk 5), recovered above CRISIS_EXIT_DAYS (and money
-- not negative); each risk point above 5 lowers both by CRISIS_RISK_DAYS
AIEvaluate.CRISIS_ENTER_DAYS = 1.0
AIEvaluate.CRISIS_EXIT_DAYS = 2.0
AIEvaluate.CRISIS_RISK_DAYS = 0.2
-- debt (negative account, 10 % interest a day) accepted without a crisis:
-- this many daily fixed costs per risk point above 3 (risk 3: none,
-- risk 5: half a day, risk 8: 1.25 days)
AIEvaluate.CRISIS_DEBT_DAYS_PER_RISK = 0.25
-- hours the money has to stay recovered before the crisis ends (risk 5);
-- each risk point changes it by CRISIS_RISK_HOURS
AIEvaluate.CRISIS_EXIT_HOURS = 8
AIEvaluate.CRISIS_RISK_HOURS = 2
-- the lowest fixed costs the levels are based on (start of the game)
AIEvaluate.CRISIS_MIN_FIXED_COSTS = 50000
-- in a crisis cash now counts this share of a licence's sell price more
-- than keeping it (TaskArchive sells licences that pay little)
AIEvaluate.CRISIS_CASH_PREMIUM = 0.3
-- highest failure chance of an ad contract signed in a crisis at risk 3
-- (only safe ones); each risk point above adds CRISIS_RISK_FAIL (risk 8:
-- medium-risk contracts are still taken)
AIEvaluate.CRISIS_MAX_FAIL = 0.05
AIEvaluate.CRISIS_RISK_FAIL = 0.04


-- highest failure chance of an ad contract signed in a crisis
function AIEvaluate.CrisisMaxFail(personality)
	local risk = (personality and personality.risk) or 5
	return math.max(0, AIEvaluate.CRISIS_MAX_FAIL + AIEvaluate.CRISIS_RISK_FAIL * (risk - 3))
end


-- levels for the personality (fixedCosts: daily fixed costs): enter and
-- exit level of money + available credit, hours to stay recovered, the
-- debt accepted without a crisis
function AIEvaluate.CrisisLevels(fixedCosts, personality)
	local risk = (personality and personality.risk) or 5
	local base = math.max(AIEvaluate.CRISIS_MIN_FIXED_COSTS, fixedCosts or 0)
	local shift = AIEvaluate.CRISIS_RISK_DAYS * (risk - 5)
	local enter = base * math.max(0, AIEvaluate.CRISIS_ENTER_DAYS - shift)
	local exit = base * math.max(0.5, AIEvaluate.CRISIS_EXIT_DAYS - shift)
	local hours = math.max(1, AIEvaluate.CRISIS_EXIT_HOURS - AIEvaluate.CRISIS_RISK_HOURS * (risk - 5))
	local debt = base * math.max(0, AIEvaluate.CRISIS_DEBT_DAYS_PER_RISK * (risk - 3))
	return enter, exit, hours, debt
end


-- the crisis state after an hour. state (kept with the player, plain
-- data): {active, okHours, entries, hours (in crisis, counted by the
-- caller)}; finance: {money, creditAvailable, fixedCosts (daily)}.
-- Returns the new state and "enter", "exit" or nil.
function AIEvaluate.UpdateCrisis(state, finance, personality)
	state = state or {}
	local new = { active = state.active == true, okHours = state.okHours or 0, entries = state.entries or 0, hours = state.hours or 0 }
	local enter, exit, hours, debt = AIEvaluate.CrisisLevels(finance.fixedCosts, personality)
	local money = finance.money or 0
	local liquidity = money + math.max(0, finance.creditAvailable or 0)
	if not new.active then
		if liquidity < enter or money < -debt then
			new.active = true
			new.okHours = 0
			new.entries = new.entries + 1
			return new, "enter"
		end
		return new, nil
	end
	if money >= 0 and liquidity >= exit then
		new.okHours = new.okHours + 1
		if new.okHours >= hours then
			new.active = false
			new.okHours = 0
			return new, "exit"
		end
	else
		new.okHours = 0
	end
	return new, nil
end


-- whether the player is in a crisis right now (nil state: no)
function AIEvaluate.InCrisis(player)
	return player ~= nil and player.crisis ~= nil and player.crisis.active == true
end




-- ===== BETTY, AWARDS, SABOTAGE, PRODUCTION =====
--
-- Long-term goals of the AI: Betty's love (presents), awards, targeted
-- sabotage of the strongest opponent and own productions. All of them are
-- weights of the profile (personality and phase), never bans.

-- Betty's love maximum (TBetty.LOVE_MAXIMUM)
AIEvaluate.LOVE_MAXIMUM = 10000
-- what a human player knows of the supermarket's presents (game manual,
-- strategy guides, experience): love per present (position 0..9 as
-- be_getPresentPrice) and how it changes with every earlier present of
-- that kind (factor ^ count). The game does not show the value, so the AI
-- uses this knowledge like a human who played before; TaskBetty logs the
-- love change it observes. Presents with negative love are never worth it.
AIEvaluate.PRESENT_KNOWLEDGE = {
	[0] = { love = -250, factor = 1.5 },  -- feet spray
	[1] = { love = 10, factor = 1.1, own = true }, -- dinner (own count; once a day for all channels)
	[2] = { love = -500, factor = 1.5 },  -- nose operation
	[3] = { love = 100, factor = 0.95, oncePerDay = true },  -- novel (once a day per channel)
	[4] = { love = 150, factor = 0.80 },  -- pearl necklace
	[5] = { love = -500, factor = 1.5 },  -- fur coat
	[6] = { love = -700, factor = 1.5 },  -- diamond necklace
	[7] = { love = 350, factor = 0.4 },   -- sports car
	[8] = { love = 450, factor = 0.6 },   -- ring
	[9] = { love = 0, factor = 1 }        -- yacht (only accepted at full love)
}
-- money one point of Betty's love is worth for a profile with equal
-- Betty and money weight. Love only decides the end of the game, so its
-- value follows the Betty/money ratio of the profile (low early, high
-- late, Image style highest).
AIEvaluate.MONEY_PER_LOVE = 300
-- love gained also lowers the love of the others by 0.75 x gain in total
-- (TBetty.AdjustLove); counted as this share of the gain
AIEvaluate.LOVE_RIVAL_SHARE = 0.25
-- days of fixed costs that must be left after buying a present (also
-- playing to win - bench: with 1 day a ring and a sports car on two days
-- led into a money crisis and four days without dinner)
AIEvaluate.PRESENT_RESERVE_DAYS = 2


-- the love a present brings now, from the knowledge table and the
-- public (supermarket) and own present counts.
-- env: givenCount(index) (all channels), ownGivenCount(index) (own, since
-- the last negative present)
function AIEvaluate.PresentLoveGain(env, index)
	local known = AIEvaluate.PRESENT_KNOWLEDGE[index]
	if known == nil or known.love <= 0 then return 0 end
	local count
	if known.own then
		count = (env.ownGivenCount and env.ownGivenCount(index)) or 0
	else
		count = (env.givenCount and env.givenCount(index)) or 0
	end
	return known.love * known.factor ^ math.max(0, count)
end


-- the most love the own image allows (Mad TV rule: love up to 1.5 x the
-- image). game.betty.bmx has the rule switched off at the moment, so it
-- is a conservative assumption: no presents for a channel whose love is
-- far above its image.
function AIEvaluate.LoveLimit(image)
	return math.min(AIEvaluate.LOVE_MAXIMUM, math.ceil(1.5 * 0.01 * math.max(0, image or 0) * AIEvaluate.LOVE_MAXIMUM))
end


-- what buying and giving a present is worth now in money (> 0: worth
-- it). present: {index, price}; image: own average image in percent.
-- env: love (own Betty love), fixedCosts (daily), personality, crisis
-- (bool), givenCount, ownGivenCount.
-- Negative when the money after the present would not cover
-- PRESENT_RESERVE_DAYS of fixed costs, in a crisis, or when the image
-- caps the love.
function AIEvaluate.PresentWorth(env, present, money, image, phase)
	if present == nil or present.price == nil or present.price < 0 then return -1 end
	local refused = -present.price - 1
	-- with the switch on, a petty present (the dinner) even in a crisis
	local petty = env.playToWin and present.price <= AIEvaluate.WIN_PETTY_PRESENT_PRICE
	if env.crisis and not petty then return refused end
	local reserve = AIEvaluate.PRESENT_RESERVE_DAYS * math.max(0, env.fixedCosts or 0)
	-- ... and needs no reserve
	if petty then reserve = 0 end
	if (money or 0) - present.price < reserve then return refused end

	local gain = AIEvaluate.PresentLoveGain(env, present.index)
	-- the image cap is an assumption (switched off in the engine); playing
	-- to win (and with the switch on also outside the win phase: the dinner
	-- chain broke on days with too little image, bench c5) the AI goes for
	-- the love regardless
	local limit = AIEvaluate.LoveLimit(image)
	if phase == "win" or env.playToWin then limit = AIEvaluate.LOVE_MAXIMUM end
	gain = math.min(gain, limit - (env.love or 0))
	if gain <= 0 then return refused end

	local value = gain * (1 + AIEvaluate.LOVE_RIVAL_SHARE) * AIEvaluate.MONEY_PER_LOVE * AIEvaluate.BettyMoneyRatio(env.personality, phase)
	return value - present.price
end


-- interest in winning an award (prize: money and image) relative to
-- money: the profile's image weight against its money weight, bounded;
-- 1 = as the AI always valued awards
function AIEvaluate.AwardInterest(personality, phase)
	if personality == nil or AIProfile == nil then return 1 end
	local ratio = AIProfile.PhaseWeight(personality, phase, "image") / math.max(0.1, AIProfile.PhaseWeight(personality, phase, "money"))
	return math.max(0.5, math.min(2, ratio))
end


-- ===== PLAY TO WIN =====
--
-- Optional (config <aiPlayToWin>, TVT.GetAIPlayToWin): normally the AI is
-- a strong opponent but does not race for the win. Playing to win, it
-- switches to the phase "win" (AIProfile.PHASE_WEIGHTS.win) once its
-- basics are fine and leaves it again when they are not.

-- money minus credit needed to start playing to win: these days of fixed
-- costs plus a minimum. Bench: 5 days + 1 M started only around day 85
-- (fixed costs reach 3 M a day by day 40), the biggest station network
-- never; presents keep their own reserve (PRESENT_RESERVE_DAYS)
AIEvaluate.WIN_RESERVE_DAYS = 1
AIEvaluate.WIN_MIN_NET_MONEY = 500000
-- share of that needed to stay in the win phase (no flipping every hour)
AIEvaluate.WIN_STAY_SHARE = 0.5
-- playing to win, the dinner of the day comes first until this hour
-- (TaskBetty.BestPresent, env.presentRule): every own dinner raises all
-- later ones (and lowers the rivals), Betty takes one a day for all
-- channels. Bench: without it the win AI carried expensive presents and
-- gave 8-28 dinners in 150 days, the others 40-50; late dinners
-- (10 x 1.1^45 = 700 love) then overtook it. Dinner first all day long
-- (x10 value) blocked all other presents.
AIEvaluate.WIN_DINNER_HOUR = 12
-- playing to win, other presents are bought only before this hour (Betty's
-- office is open until 16:59); later only the dinner for the next day.
-- Bench: a novel carried over midnight cost the dinner of the next day.
AIEvaluate.WIN_LAST_PRESENT_HOUR = 16
-- with the switch on, presents up to this price (the dinner: 500) need
-- no reserve and are bought even in a crisis: the dinner chain should not
-- wait for the money of a day
AIEvaluate.WIN_PETTY_PRESENT_PRICE = 1000
-- extra weight of culture news (Betty points) while playing to win
AIEvaluate.WIN_CULTURE_NEWS = 2
-- extra attractivity of culture scripts while playing to win
AIEvaluate.WIN_CULTURE_SCRIPT = 1.5


-- whether to play to win now. env: playToWin (switch), active (already in
-- the win phase), crisis, basePhase (phase by day and state), money,
-- credit, fixedCosts (daily)
function AIEvaluate.WinReady(env)
	if env == nil or not env.playToWin or env.crisis then return false end
	if env.basePhase == nil or env.basePhase == "early" then return false end
	local needed = AIEvaluate.WIN_RESERVE_DAYS * math.max(0, env.fixedCosts or 0) + AIEvaluate.WIN_MIN_NET_MONEY
	if env.active then needed = needed * AIEvaluate.WIN_STAY_SHARE end
	return (env.money or 0) - (env.credit or 0) >= needed
end


-- hours of past audience looked at for the sabotage target
AIEvaluate.SABOTAGE_HOURS = 24
-- one image point (percent) counts like this audience share (0..1)
AIEvaluate.SABOTAGE_IMAGE_WEIGHT = 0.002

-- the opponent to sabotage: the strongest by public information only -
-- its average audience share of the last SABOTAGE_HOURS hours (as the
-- statistics screen shows it) plus its image.
-- env: day, hour, getPastShare(playerID, day, hour) (0..1, < 0 = not
-- known), image(playerID) (average image in percent).
-- Returns the player ID, -1 without opponents.
function AIEvaluate.PickSabotageTarget(env, opponents)
	local best, bestScore = -1, nil
	for _, playerID in ipairs(opponents or {}) do
		local sum, count = 0, 0
		for back = 1, AIEvaluate.SABOTAGE_HOURS do
			local day, hour = env.day, env.hour - back
			while hour < 0 do hour = hour + 24; day = day - 1 end
			local share = env.getPastShare(playerID, day, hour)
			if share ~= nil and share >= 0 then
				sum = sum + share
				count = count + 1
			end
		end
		local score = 0
		if count > 0 then score = sum / count end
		score = score + AIEvaluate.SABOTAGE_IMAGE_WEIGHT * ((env.image and env.image(playerID)) or 0)
		if bestScore == nil or score > bestScore then
			best, bestScore = playerID, score
		end
	end
	return best
end


-- chance to sabotage when the chance comes up (terror attack soon):
-- 0.1 per aggression point (3 = the 30 % the AI always had), bounded
function AIEvaluate.SabotageChance(personality)
	local aggression = (personality and personality.aggression) or 3
	return math.max(0.02, math.min(0.95, 0.1 * aggression))
end


-- production interest: the profile's production weight against its
-- money weight (production knob and phase: low early, high late), 0..2
function AIEvaluate.ProductionRatio(personality, phase)
	if personality == nil or AIProfile == nil then return 1 end
	local ratio = AIProfile.PhaseWeight(personality, phase, "production") / math.max(0.1, AIProfile.PhaseWeight(personality, phase, "money"))
	return math.max(0, math.min(2, ratio))
end

-- below this production ratio the AI spends nothing on productions
AIEvaluate.PRODUCTION_MIN_RATIO = 0.35
-- days of fixed costs kept when spending on a production
AIEvaluate.PRODUCTION_RESERVE_DAYS = 2
-- a (bigger) studio is rented when the production budget is at least
-- this many days of its rent
AIEvaluate.STUDIO_RENT_DAYS = 20

-- budget for production spending: the base budget (by reach and money,
-- as the AI always planned) x production ratio; 0 in a crisis, below the
-- minimum ratio, and never more than leaves PRODUCTION_RESERVE_DAYS of
-- fixed costs. state: {money, fixedCosts, crisis, baseBudget}
function AIEvaluate.ProductionBudget(state, personality, phase)
	if state.crisis then return 0 end
	local ratio = AIEvaluate.ProductionRatio(personality, phase)
	if ratio < AIEvaluate.PRODUCTION_MIN_RATIO then return 0 end
	local budget = (state.baseBudget or 0) * ratio
	local free = (state.money or 0) - AIEvaluate.PRODUCTION_RESERVE_DAYS * math.max(0, state.fixedCosts or 0)
	return math.max(0, math.min(budget, free))
end


-- whether renting a studio pays: the production budget it serves against
-- its daily rent
function AIEvaluate.StudioWorthRenting(productionBudget, rentPerDay)
	if productionBudget == nil or productionBudget <= 0 then return false end
	return productionBudget >= AIEvaluate.STUDIO_RENT_DAYS * math.max(0, rentPerDay or 0)
end


-- preference of a script: the personality's genre weight x the
-- producer's focus ("Show", "Series", "Movie"; no focus: 1)
AIEvaluate.FOCUS_MATCH = 1.3
AIEvaluate.FOCUS_MISS = 0.85
function AIEvaluate.ScriptFocusFactor(personality, genre, isSeries)
	if personality == nil then return 1 end
	local factor = (personality.genreWeights and personality.genreWeights[genre]) or 1
	local focus = personality.productionFocus
	if focus ~= nil and focus ~= "" then
		local kind = "Movie"
		if genre ~= nil and genre >= 100 and genre < 200 then
			kind = "Show"
		elseif isSeries then
			kind = "Series"
		end
		if kind == focus then
			factor = factor * AIEvaluate.FOCUS_MATCH
		else
			factor = factor * AIEvaluate.FOCUS_MISS
		end
	end
	return factor
end




-- ===== GAME KNOWLEDGE =====
--
-- What a player who knows the game uses: fixed rules and constants of the
-- engine (the same for everyone, written down in the game data) and what
-- can be seen of the opponents - their past audience per channel and
-- target group and the genre they aired, as the statistics screen and the
-- TV show it. Never their programme quality, licences or plans. Plus the
-- AI's own experience: how far off its predictions were, per genre, hour
-- class and target group. Rules: engine-audience-rules.md of the plan.

-- topicality cut of a broadcast (TBroadcastMaterial.GetTopicalityCutModifier,
-- TProgrammeData.CutTopicality): base wear-off of all programmes
-- (TProgrammeDataCollection.wearoffFactor), minimum relative cut, base cut,
-- minimum absolute cut. The AI plays at economy difficulty "normal"
-- (topicality cut modifier 1).
AIEvaluate.WEAROFF_FACTOR = 1.25
AIEvaluate.CUT_MIN_RELATIVE = 0.2
AIEvaluate.CUT_BASE = 0.1
AIEvaluate.CUT_MIN_ABSOLUTE = 0.15
-- wear-off of the main genre (config/programmedatamods.xml "wearoff-mod";
-- missing genres 1)
AIEvaluate.GENRE_WEAROFF = {
	[2] = 1.05, [4] = 1.05, [5] = 0.9, [6] = 0.85, [7] = 0.95, [8] = 0.9, [9] = 0.85,
	[10] = 1.05, [13] = 1.1, [14] = 1.05, [16] = 1.1, [17] = 1.05, [18] = 1.1,
	[100] = 1.1, [101] = 1.1, [102] = 1.1, [103] = 1.1, [104] = 1.1,
	[200] = 1.15, [201] = 1.15, [202] = 1.15, [203] = 1.15, [204] = 1.15,
	[300] = 1.05, [301] = 1.05
}
-- wear-off of programme data flags (TProgrammeDataCollection.GetFlagsWearoffModifier):
-- live, culture, cult, trash, b-movie, paid
AIEvaluate.FLAG_WEAROFF = { [1] = 1.25, [4] = 0.95, [8] = 0.85, [16] = 1.10, [32] = 1.15, [128] = 1.30 }


-- wear-off modifier of a programme (genre x flags)
function AIEvaluate.WearoffModifier(genre, flags)
	local mod = AIEvaluate.GENRE_WEAROFF[genre or -1] or 1
	flags = flags or 0
	if flags > 0 then
		for flag, factor in pairs(AIEvaluate.FLAG_WEAROFF) do
			if bitAnd(flags, flag) ~= 0 then mod = mod * factor end
		end
	end
	return mod
end


-- share of its topicality a broadcast keeps: the higher its whole market
-- quote (0..1), the more people saw it. 0.5 % keeps 0.67, 2 % 0.46, 5 %
-- 0.27, 10 % 0.12, from 17 % nothing (wear 1). The AI used a fixed
-- 28 % cut before (TOPICALITY_CUT), far too little for prime time.
function AIEvaluate.TopicalityKeep(quote, wear)
	local q = math.min(1, 1.25 * math.sqrt(math.max(0, quote or 0)))
	local keepModifier = 1 - math.atan(3 * q) / math.atan(3)
	local toCut = (1 - keepModifier) * AIEvaluate.WEAROFF_FACTOR * (wear or 1)
	toCut = math.max(toCut, AIEvaluate.CUT_MIN_RELATIVE)
	toCut = toCut * (1 - AIEvaluate.CUT_BASE) + AIEvaluate.CUT_BASE
	toCut = math.max(AIEvaluate.CUT_MIN_ABSOLUTE, math.min(1, toCut))
	return 1 - toCut
end


-- the share a broadcast of the licence keeps at that quote: TopicalityKeep
-- with env.quoteCut, else the fixed cut (1 - TOPICALITY_CUT)
function AIEvaluate.TopicalityKeepFor(env, licence, quote)
	if not env.quoteCut or quote == nil then return 1 - AIEvaluate.TOPICALITY_CUT end
	local wear = 1
	if env.wearoff then wear = env.wearoff(licence) or 1 end
	return AIEvaluate.TopicalityKeep(quote, wear)
end



-- trailers (TProgrammeData.AddTrailerEffect, config engineBalance): each
-- trailer adds its slot's whole market quote x QUOTE_FACTOR x
-- DIMINISHING^(trailers since the last broadcast) to the programme's
-- trailer mod (at most MOD_MAX); the audience gets x (1 + 0.5 x mod); the
-- mod loses DAILY_DECAY per 24 hours and resets when the programme airs.
AIEvaluate.TRAILER_QUOTE_FACTOR = 2.25
AIEvaluate.TRAILER_DIMINISHING = 0.85
AIEvaluate.TRAILER_MOD_MAX = 1.0
AIEvaluate.TRAILER_DAILY_DECAY = 0.22
AIEvaluate.TRAILER_AUDIENCE_EFFECT = 0.5
-- trailers promote own films running from this hour on (prime time) ...
AIEvaluate.TRAILER_TARGET_FIRST_HOUR = 19
-- ... within this many hours
AIEvaluate.TRAILER_TARGET_HOURS = 36
-- audience gain counted for the first prime-time run of a licence that
-- gets planned trailers (licence worth): about two day-time trailers
AIEvaluate.TRAILER_PLAN_GAIN = 0.08


-- relative audience gain of the target broadcast from one more trailer
-- now: slot quote (whole market, 0..1), trailers aired since its last
-- broadcast, its current trailer mod (0..1), hours until it airs
function AIEvaluate.TrailerGain(quote, airedBefore, currentMod, hoursUntil)
	local mod = math.max(0, currentMod or 0)
	local added = math.max(0, quote or 0) * AIEvaluate.TRAILER_QUOTE_FACTOR * AIEvaluate.TRAILER_DIMINISHING ^ math.max(0, airedBefore or 0)
	local newMod = math.min(AIEvaluate.TRAILER_MOD_MAX, mod + added)
	local decay = (1 - AIEvaluate.TRAILER_DAILY_DECAY) ^ (math.max(0, hoursUntil or 0) / 24)
	return AIEvaluate.TRAILER_AUDIENCE_EFFECT * math.max(0, newMod - mod) * decay
end


-- money a trailer in a slot with that quote brings: the gain x the
-- audience the target expects x money per viewer.
-- target: {audience, airedBefore, mod, hoursUntil}
function AIEvaluate.TrailerValue(quote, target, moneyPerViewer)
	return AIEvaluate.TrailerGain(quote, target.airedBefore, target.mod, target.hoursUntil) * (target.audience or 0) * (moneyPerViewer or 0)
end


-- the target worth most for a trailer in a slot with that quote, and its
-- value (nil without targets)
function AIEvaluate.BestTrailerTarget(quote, targets, moneyPerViewer)
	local best, bestValue = nil, nil
	for _, target in ipairs(targets or {}) do
		local value = AIEvaluate.TrailerValue(quote, target, moneyPerViewer)
		if bestValue == nil or value > bestValue then best, bestValue = target, value end
	end
	return best, bestValue
end





-- a top film kept for a later prime-time slot: this share of what it is
-- worth more there is subtracted from its score in an earlier slot (the
-- slot then takes the next best film; the kept one is chosen later)
AIEvaluate.HEAD_TO_HEAD_SHARE = 0.5

-- score of a candidate in a slot: its value minus HEAD_TO_HEAD_SHARE of
-- what it would be worth more in the best of the later slots (values
-- there: laterValues). An opponent's typical strong hour lowers the value
-- of that hour (opponent memory), so the film moves where he is weaker.
function AIEvaluate.HeadToHeadScore(value, laterValues)
	local bestLater = nil
	for _, later in ipairs(laterValues or {}) do
		if bestLater == nil or later > bestLater then bestLater = later end
	end
	if bestLater == nil or bestLater <= value then return value end
	return value - AIEvaluate.HEAD_TO_HEAD_SHARE * (bestLater - value)
end



-- target groups of the audience (TVTTargetGroup IDs, without the genders)
AIEvaluate.TARGET_GROUPS = { 1, 2, 4, 8, 16, 32, 64 }
-- bounds of an opponent's profile ratio in one target group
AIEvaluate.GROUP_PROFILE_MIN = 0.2
AIEvaluate.GROUP_PROFILE_MAX = 3


-- an opponent's habits (kept with the player's stats, plain numbers):
-- habits[playerID] = { groups = {[hour + 1] = {ratio per target group}},
-- genres = {[hour class] = {[genre] = weight}} }
local function habitsOf(habits, playerID)
	if habits[playerID] == nil then habits[playerID] = { groups = {}, genres = {} } end
	local entry = habits[playerID]
	if entry.groups == nil then entry.groups = {} end
	if entry.genres == nil then entry.genres = {} end
	return entry
end


-- Learns how the opponents' audience of a past hour splits over the
-- target groups: each opponent's share of its audience in a group against
-- the share all channels together had there (1 = like everyone, 2 = the
-- group is twice as strong in its audience). Public: the statistics show
-- the audience per channel and target group.
-- env: me, getPastGroupAudience(playerID, day, hour, targetGroup) (< 0:
-- not known). Returns false if nothing was learnt.
function AIEvaluate.UpdateOpponentGroups(env, habits, day, hour)
	local audiences = {}
	local all, allTotal = {}, 0
	for i = 1, #AIEvaluate.TARGET_GROUPS do all[i] = 0 end
	for playerID = 1, 4 do
		local values, sum, known = {}, 0, true
		for i, group in ipairs(AIEvaluate.TARGET_GROUPS) do
			local value = env.getPastGroupAudience(playerID, day, hour, group)
			if value == nil or value < 0 then known = false; break end
			values[i] = value
			sum = sum + value
		end
		if known and sum > 0 then
			audiences[playerID] = { values = values, sum = sum }
			for i = 1, #values do all[i] = all[i] + values[i] end
			allTotal = allTotal + sum
		end
	end
	if allTotal <= 0 then return false end

	local learnt = false
	for playerID, audience in pairs(audiences) do
		if playerID ~= env.me then
			local groups = habitsOf(habits, playerID).groups
			if groups[hour + 1] == nil then groups[hour + 1] = {} end
			local profile = groups[hour + 1]
			for i = 1, #AIEvaluate.TARGET_GROUPS do
				local allShare = all[i] / allTotal
				if allShare > 0.0001 then
					local ratio = (audience.values[i] / audience.sum) / allShare
					ratio = math.max(AIEvaluate.GROUP_PROFILE_MIN, math.min(AIEvaluate.GROUP_PROFILE_MAX, ratio))
					local old = profile[i]
					if old == nil then profile[i] = ratio else profile[i] = old + AIEvaluate.MEMORY_RATE * (ratio - old) end
				elseif profile[i] == nil then
					profile[i] = 1
				end
			end
			learnt = true
		end
	end
	return learnt
end


-- the learnt profile ratios (list per target group) of an opponent at
-- that hour, nil if unknown. env.habits
function AIEvaluate.OpponentGroupProfile(env, playerID, hour)
	local habits = env.habits and env.habits[playerID]
	local profile = habits and habits.groups and habits.groups[hour + 1]
	if profile == nil or #profile < #AIEvaluate.TARGET_GROUPS then return nil end
	return profile
end


-- an opponent's attraction per target group at that hour: his estimated
-- strength x his profile ratio (limited to 0..1), nil without a profile
function AIEvaluate.OpponentGroupStrengths(env, playerID, hour)
	local profile = AIEvaluate.OpponentGroupProfile(env, playerID, hour)
	if profile == nil then return nil end
	local strength = AIEvaluate.EstimateOpponentStrength(env, playerID, hour)
	local result = {}
	for i = 1, #AIEvaluate.TARGET_GROUPS do
		result[i] = math.max(0, math.min(1, strength * profile[i]))
	end
	return result
end


-- how much the opponents crowd each target group at that hour: the mean
-- of their profile ratios (1 = average, > 1 crowded). nil without any
-- opponent profile.
function AIEvaluate.GroupCrowding(env, hour)
	local sums, count = {}, 0
	for i = 1, #AIEvaluate.TARGET_GROUPS do sums[i] = 0 end
	for playerID = 1, 4 do
		if playerID ~= env.me then
			local profile = AIEvaluate.OpponentGroupProfile(env, playerID, hour)
			if profile ~= nil then
				for i = 1, #AIEvaluate.TARGET_GROUPS do sums[i] = sums[i] + profile[i] end
				count = count + 1
			end
		end
	end
	if count == 0 then return nil end
	for i = 1, #sums do sums[i] = sums[i] / count end
	return sums
end


-- weight of niche choices: the Specialist builds on them most
AIEvaluate.NICHE_WEIGHT = 0.3
AIEvaluate.NICHE_STYLE_MAIN = 1.0
AIEvaluate.NICHE_STYLE_SECONDARY = 0.5
AIEvaluate.NICHE_STYLE_OTHER = 0.25
AIEvaluate.NICHE_MIN = 0.9
AIEvaluate.NICHE_MAX = 1.15

function AIEvaluate.NicheStyleWeight(personality)
	if personality == nil then return AIEvaluate.NICHE_STYLE_OTHER end
	if personality.mainStyle == "Specialist" then return AIEvaluate.NICHE_STYLE_MAIN end
	if personality.secondaryStyle == "Specialist" then return AIEvaluate.NICHE_STYLE_SECONDARY end
	return AIEvaluate.NICHE_STYLE_OTHER
end


-- value factor of a programme by how the opponents crowd its audience's
-- target groups: an audience in groups they leave free counts more (the
-- engine splits each group among the channels in it, image is won per
-- group by quote rank, target group ads find their audience), one in
-- crowded groups less. crowding: GroupCrowding; groupShares: own audience
-- share per target group (sum 1). A weight, bounded.
function AIEvaluate.NicheFactor(crowding, groupShares, personality)
	if crowding == nil or groupShares == nil then return 1 end
	local niche = 0
	for i = 1, #AIEvaluate.TARGET_GROUPS do
		niche = niche + (groupShares[i] or 0) * (1 - (crowding[i] or 1))
	end
	local factor = 1 + AIEvaluate.NICHE_WEIGHT * AIEvaluate.NicheStyleWeight(personality) * niche
	return math.max(AIEvaluate.NICHE_MIN, math.min(AIEvaluate.NICHE_MAX, factor))
end


-- hour classes (as TaskMovieDistributor.SlotClasses): night 0-5, morning
-- 6-11, afternoon 12-16, early evening 17-19, prime time 20-23
function AIEvaluate.HourClass(hour)
	if hour < 6 then return 1 end
	if hour < 12 then return 2 end
	if hour < 17 then return 3 end
	if hour < 20 then return 4 end
	return 5
end
AIEvaluate.PRIME_CLASS = 5

-- genre habits: each new observation of an hour class weighs the older
-- ones down by this; tiny weights are dropped (the table stays small)
AIEvaluate.GENRE_HABIT_KEEP = 0.97
AIEvaluate.GENRE_HABIT_DROP = 0.01


-- remembers the genre an opponent aired at a past hour (public: it was on
-- TV); genre < 0 (outage, infomercial) is not counted
function AIEvaluate.RecordOpponentGenre(habits, playerID, hour, genre)
	if genre == nil or genre < 0 then return end
	local genres = habitsOf(habits, playerID).genres
	local class = AIEvaluate.HourClass(hour)
	if genres[class] == nil then genres[class] = {} end
	local weights = genres[class]
	for key, weight in pairs(weights) do
		weight = weight * AIEvaluate.GENRE_HABIT_KEEP
		if weight < AIEvaluate.GENRE_HABIT_DROP then weights[key] = nil else weights[key] = weight end
	end
	weights[genre] = (weights[genre] or 0) + 1
end


-- share (0..1) of the opponents' broadcasts in the hour class that had
-- that genre (nil without observations). me: own playerID (skipped)
function AIEvaluate.OpponentGenreShare(habits, me, genre, class)
	local sum, genreSum = 0, 0
	for playerID, entry in pairs(habits or {}) do
		if playerID ~= me and entry.genres ~= nil and entry.genres[class] ~= nil then
			for key, weight in pairs(entry.genres[class]) do
				sum = sum + weight
				if key == genre then genreSum = genreSum + weight end
			end
		end
	end
	if sum <= 0 then return nil end
	return genreSum / sum
end


-- a genre the opponents air a lot in prime time wears off for everyone
-- (genre popularity falls with every broadcast of any channel) and meets
-- them head-on: licences of it are worth less, rare genres a bit more.
-- Up to this share of the opponents' prime time counts as normal.
AIEvaluate.GENRE_CROWD_FREE = 0.15
AIEvaluate.GENRE_CROWD_WEIGHT = 0.5
AIEvaluate.GENRE_CROWD_MIN = 0.85
AIEvaluate.GENRE_CROWD_MAX = 1.05

-- licence worth factor of the genre (1 without observations)
function AIEvaluate.GenreCrowdFactor(habits, me, genre, personality)
	local share = AIEvaluate.OpponentGenreShare(habits, me, genre, AIEvaluate.PRIME_CLASS)
	if share == nil then return 1 end
	local factor = 1 - AIEvaluate.GENRE_CROWD_WEIGHT * AIEvaluate.NicheStyleWeight(personality) * (share - AIEvaluate.GENRE_CROWD_FREE)
	return math.max(AIEvaluate.GENRE_CROWD_MIN, math.min(AIEvaluate.GENRE_CROWD_MAX, factor))
end



-- experience: actual / expected audience of the own broadcasts per genre,
-- hour class and target group, on top of the hourly correction
-- (AudienceCorrection). experience[genre][class] = {n = observations,
-- f = {total, factor per target group (TARGET_GROUPS order)}} - plain
-- numbers, kept with the player (saved), bounded in size (genres x 5
-- classes x 8 values) and in value.
AIEvaluate.EXPERIENCE_RATE = 0.15
AIEvaluate.EXPERIENCE_MIN = 0.5
AIEvaluate.EXPERIENCE_MAX = 2
AIEvaluate.EXPERIENCE_MIN_OBSERVATIONS = 3


-- learns from one broadcast. expected/actual: {total, per target group}
-- (audiences; expected = the corrected prediction). Returns the entry.
function AIEvaluate.LearnExperience(experience, genre, hour, expected, actual)
	if genre == nil or expected == nil or actual == nil then return nil end
	local class = AIEvaluate.HourClass(hour)
	if experience[genre] == nil then experience[genre] = {} end
	local entry = experience[genre][class]
	if entry == nil then
		entry = { n = 0, f = {} }
		experience[genre][class] = entry
	end
	for i = 1, #AIEvaluate.TARGET_GROUPS + 1 do
		local e, a = expected[i], actual[i]
		if e ~= nil and a ~= nil and e > 0 and a >= 0 then
			local ratio = math.max(AIEvaluate.EXPERIENCE_MIN, math.min(AIEvaluate.EXPERIENCE_MAX, a / e))
			local old = entry.f[i] or 1
			entry.f[i] = old + AIEvaluate.EXPERIENCE_RATE * (ratio - old)
		end
	end
	entry.n = (entry.n or 0) + 1
	return entry
end


-- the learnt correction for a broadcast of the genre at that hour: index
-- 1 = total, 2.. = target groups (TARGET_GROUPS order); 1 until there are
-- EXPERIENCE_MIN_OBSERVATIONS observations
function AIEvaluate.ExperienceFactor(experience, genre, hour, index)
	if experience == nil or genre == nil then return 1 end
	local byClass = experience[genre]
	local entry = byClass and byClass[AIEvaluate.HourClass(hour)]
	if entry == nil or (entry.n or 0) < AIEvaluate.EXPERIENCE_MIN_OBSERVATIONS then return 1 end
	return entry.f[index or 1] or 1
end
