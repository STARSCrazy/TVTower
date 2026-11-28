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
	local image = money * AIEvaluate.ImageWeight(personality, env.phase) * imageFactor

	return money + image - loss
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
