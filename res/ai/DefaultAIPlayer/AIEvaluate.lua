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
function AIEvaluate.ProgrammeValue(env, licence, day, hour, prev, personality, skill)
	local audience = AIEvaluate.PredictAudience(env, licence, day, hour, prev, nil)
	local blocks = math.max(1, env.blocks(licence) or 1)
	if env.blockAudienceFactor then
		audience = audience * env.blockAudienceFactor(licence, day, hour, blocks)
	end

	local money = audience * env.moneyPerViewer
	local loss = env.topicalityLoss(licence) / blocks
	local imageFactor = 1
	if env.imageFactor then imageFactor = env.imageFactor(licence) end
	local imageWeight, bettyRatio = relativeWeights(env, personality)
	local image = money * imageWeight * imageFactor
	local betty = 0
	if env.bettyPointsOf then
		betty = money * AIEvaluate.BettyFactor(env.bettyPointsOf(licence), hour, personality, env.phase, bettyRatio)
	end

	return money + image + betty - loss
end


-- best candidate for the slot by value; with probability skill.mistakeRate
-- the second best. Returns the licence and its value (nil if no candidate).
function AIEvaluate.BestForSlot(env, candidates, day, hour, prev, personality, skill, rnd)
	local best, bestValue = nil, nil
	local second, secondValue = nil, nil
	for _, licence in ipairs(candidates) do
		local value = AIEvaluate.ProgrammeValue(env, licence, day, hour, prev, personality, skill)
		if bestValue == nil or value > bestValue then
			second, secondValue = best, bestValue
			best, bestValue = licence, value
		elseif secondValue == nil or value > secondValue then
			second, secondValue = licence, value
		end
	end

	local mistakeRate = (skill and skill.mistakeRate) or 0
	if second ~= nil and mistakeRate > 0 and (rnd or math.random)() < mistakeRate then
		return second, secondValue
	end
	return best, bestValue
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
AIEvaluate.BETTY_FACTOR_MIN = -0.7
AIEvaluate.BETTY_FACTOR_MAX = 0.5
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
-- What stays even then is the part of the fixed-cost reserve due by the
-- hour (FixedCostsDayShare): nothing in the morning, all of it at night,
-- so an emergency purchase late in the day does not overdraw the account
-- when the fixed costs are paid at midnight.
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
-- (optional) replaces RefreshPerDay. Returns a list of topicalities.
function AIEvaluate.TopicalityPath(topicality, maxTopicality, timesBroadcasted, days, refresh)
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
		top = top * (1 - AIEvaluate.TOPICALITY_CUT)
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


-- topicality ratio (now = 1) at each broadcast of the plan
local function topicalityRatios(env, licence, days)
	local topicality = licence.topicality or 1
	local maxTopicality = licence.maxTopicality or topicality
	local refresh = nil
	if env.topicalityRefresh then
		refresh = function(maxTop) return env.topicalityRefresh(licence, maxTop) end
	end
	local path = AIEvaluate.TopicalityPath(topicality, maxTopicality, licence.timesRun, days, refresh)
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
-- the licence object decides how long its values hold (see
-- TaskMovieDistributor.GetWrappedLicence).
function AIEvaluate.SlotValue(env, licence, day, hour, personality, skill)
	local known = licence.slotValues
	local key = day * 24 + hour
	if known ~= nil and known[key] ~= nil then return known[key] or nil end
	local value = false
	if env.canBroadcastAt == nil or env.canBroadcastAt(licence, day, hour) then
		value = AIEvaluate.ProgrammeValue(env, licence, day, hour, nil, personality, skill)
	end
	if known ~= nil then known[key] = value end
	return value or nil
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

	-- value per block of a fresh broadcast in each class
	local classes = env.slotClasses or {}
	local classValues = {}
	for i, slot in ipairs(classes) do
		classValues[i] = AIEvaluate.SlotValue(env, licence, slot.valueDay or today, slot.hour, personality, skill)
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
	-- ratios of the first episode hold for all
	local ratios = nil
	local liveValue = nil
	for _, days in ipairs(AIEvaluate.BroadcastPlan(episodes, firstDay, limit)) do
		if ratios == nil then ratios = topicalityRatios(env, licence, days) end
		for k, day in ipairs(days) do
			local bestSlot, bestValue, bestGain = nil, nil, nil
			if live ~= nil and k == 1 then
				if liveValue == nil then
					liveValue = AIEvaluate.ProgrammeValue(env, licence, live.valueDay or live.day, live.hour, nil, personality, skill)
				end
				bestSlot, bestValue = live, liveValue
				bestGain = (liveValue - (live.alternative or 0)) * blocks
			else
				local ratio = ratios[k]
				for i, slot in ipairs(classes) do
					local classValue = classValues[i]
					if classValue ~= nil then
						local value = classValue * ratio
						local slotGain = (value - alternativeOf(slot, day)) * blocks
						if bestGain == nil or slotGain > bestGain then
							bestSlot, bestValue, bestGain = slot, value, slotGain
						end
					end
				end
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
	local factor = AIEvaluate.BETTY_VALUE_PER_POINT * bettyWeight * AIEvaluate.BettyHourFactor(hour) * (points or 0)
	return math.max(AIEvaluate.BETTY_FACTOR_MIN, math.min(AIEvaluate.BETTY_FACTOR_MAX, factor))
end


-- share of the day's fixed costs to have ready at that hour (as
-- BudgetManager:UpdateBudget saves for them: nothing until 7:00, then
-- growing to all of them by 20:00)
function AIEvaluate.FixedCostsDayShare(hour)
	if hour == nil or hour <= 7 then return 0 end
	return math.min(24, 4 + hour) / 24
end


-- money to keep after buying a licence: fixed costs (stations, credit
-- interest, ...) of the next RESERVE_DAYS plus an expansion share
-- blocksCount (optional): programme blocks in stock, see EMERGENCY_BLOCKS
-- hour (optional): hour of the day, for what an emergency purchase keeps
function AIEvaluate.BuyReserve(money, fixedCostsPerDay, personality, blocksCount, hour)
	local drive = (personality and personality.expansionDrive) or 5
	local fixedCostsReserve = AIEvaluate.RESERVE_DAYS * math.max(0, fixedCostsPerDay or 0)
	local reserve = fixedCostsReserve + AIEvaluate.RESERVE_SHARE_PER_EXPANSION * drive * math.max(0, money or 0)
	if blocksCount ~= nil and blocksCount < AIEvaluate.EMERGENCY_BLOCKS then
		reserve = reserve * math.max(0, blocksCount) / AIEvaluate.EMERGENCY_BLOCKS
		reserve = math.max(reserve, fixedCostsReserve * AIEvaluate.FixedCostsDayShare(hour))
	end
	return reserve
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
