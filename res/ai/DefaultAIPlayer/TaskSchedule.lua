-- File: TaskSchedule
-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
--require "SLF" -- load SFL.lua

ADSLOTSTATE_OK = 0
ADSLOTSTATE_INSUFFICIENT_AUDIENCE = 2
ADSLOTSTATE_SPOTPLAN_CHANGED = 4
ADSLOTSTATE_SPOTMAX_REACHED = 8
ADSLOTSTATE_TRAILERMAX_REACHED = 16
ADSLOTSTATE_NO_AD_FOUND = 32
ADSLOTSTATE_NO_TRAILER_FOUND = 64

-- candidates (best by the cheap heuristic) whose value is calculated with
-- the audience model
local VALUE_CANDIDATE_COUNT = 6

-- opponent strengths last given to the engine predictor (playerID ->
-- value, see RunAudiencePrediction). A module local like the env below.
local predictorStrengths = {}
-- the "luaLicences" of the day (see GetAllProgrammeLicences): licence ID
-- -> luaLicence while day and licence count stay the same. Module local:
-- they hold engine objects.
local dayLicences = { day = nil, count = nil, byId = {} }
-- the AIEvaluate env of this AI (see GetEvaluationEnv). A module local and
-- not a task field: it holds functions and engine objects, which must not
-- end up in savegames (one AI per Lua state).
local evaluationEnv = nil
-- the latest own news show attraction (engine object, see
-- ExpectedNewsAttraction) and the planned predecessors' attractions for
-- the audience flow (FlowPredecessor), kept for the game hour
local newsEstimate = { key = nil, attraction = nil }
local flowPredecessors = { key = nil, byKey = {} }
-- per game hour: the opponents' target group strings for the predictor
-- (playerID:hour -> string or false) and ContractEndsBefore results
local groupStrings = { key = nil, byKey = {} }
local contractEnds = { key = nil, byKey = {} }

_G["TaskSchedule"] = class(AITask, function(c)
	AITask.init(c)	-- must init base!
	c.Id = _G["TASK_SCHEDULE"]
	c.TargetRoom = TVT.ROOM_OFFICE_PLAYER_ME
	c.BudgetWeight = 0
	--no priortiy for scheduling; default player sets situation priority at xx:06
	c.BasePriority = 0

	--no budget to spare
	c.RequiresBudgetHandling = false

	-- tables containing GUIDs on each entry (or none for an outage)
	c.currentProgrammeSlots = {}
	c.currentAdSlots = {}
	c.changedProgrammeSlots = {}
	c.changedAdSlots = {}

	-- states are bitmasks describing the state of the slot
	c.adSlotsState = {}
    for i=1, 24 do
		c.adSlotsState[i-1] = ADSLOTSTATE_OK
	end

	c.SpotRequisition = {}
	c.Player = nil
	c.log = {}

	c.ScheduleTaskStartTime = 0
	c.JobStartTime = 0

	--we run more than one AdScheduleJob
	c.adScheduleJobIndex = 0
	c.lastScheduleHour = -1

	--guessed audience for an hour for comparison with actual audience
	c.guessedAudienceHour = {}
	--raw predicted programme audience (total) by day*24+hour
	c.predictedAudience = {}
	--ad revenue per viewer of the own contracts (last known)
	c.moneyPerViewer = nil

	-- basic audience statistics: relative prediction error (AIEvaluate.UpdateAccuracy)
	-- this value can then be adjusted for each hour in a long term
    c.guessedAudienceAccuracyTotal = 0.25
    c.guessedAudienceAccuracyTotalCount = 0
    c.guessedAudienceAccuracyHourly = {}
    c.guessedAudienceAccuracyHourlyCount = {}
    for i=1, 24 do
		-- we start with some "basic assumptions"
		c.guessedAudienceAccuracyHourly[i] = c.guessedAudienceAccuracyTotal
		c.guessedAudienceAccuracyHourlyCount[i] = 1
    end
end)



function TaskSchedule:typename()
	return "TaskSchedule"
end



--override to assign more ticks
function TaskSchedule:InitializeMaxTicks()
	AITask.InitializeMaxTicks(self) -- "." and "self" as param!

	local ticksRequired = 0
	--AnalyzeEnvironment
	ticksRequired = ticksRequired + 5
	--AnalyzeSchedule
	ticksRequired = ticksRequired + 5

	local slotsToCheck = 16
	local slotsPerTick = 2

	--programme
	ticksRequired = ticksRequired +  slotsToCheck / slotsPerTick + 2
	--ad requisitions (new ads
	ticksRequired = ticksRequired +  slotsToCheck / slotsPerTick + 2
	--ads
	ticksRequired = ticksRequired +  slotsToCheck / slotsPerTick + 2

	self.MaxTicks = math.max(self.MaxTicks, ticksRequired)
end



function TaskSchedule:Activate()
	self.AnalyzeEnvironmentJob = JobAnalyzeEnvironment()
	self.AnalyzeEnvironmentJob.Task = self

	self.PreAnalyzeScheduleJob = JobPreAnalyzeSchedule()
	self.PreAnalyzeScheduleJob.Task = self

	self.FulfillRequisitionJob = JobFulfillRequisition()
	self.FulfillRequisitionJob.Task = self

	self.ProgrammeScheduleJob = JobProgrammeSchedule()
	self.ProgrammeScheduleJob.Task = self

	self.AdScheduleJob = JobAdSchedule()
	self.AdScheduleJob.Task = self

	--currently deactivated, because it does nothing
	self.PostAnalyzeScheduleJob = JobPostAnalyzeSchedule()
	self.PostAnalyzeScheduleJob.Task = self

	self.Player = getPlayer()
	self.adScheduleJobIndex = 0
	self.availableProgrammes = nil -- cached list of licences from TVT API
	self.useMaxTopicalityOnly = false
	self.SpotRequisition = self.Player:GetRequisitionsByOwner(_G["TASK_SCHEDULE"])
	--self.LogLevel = LOG_TRACE
end



function TaskSchedule:GetNextJobInTargetRoom()
	self.Player.onOwnFloor = true
	if (self.AnalyzeEnvironmentJob.Status ~= JOB_STATUS_DONE) then
		return self.AnalyzeEnvironmentJob
	elseif (self.PreAnalyzeScheduleJob.Status ~= JOB_STATUS_DONE) then
		return self.PreAnalyzeScheduleJob
	elseif (self.FulfillRequisitionJob.Status ~= JOB_STATUS_DONE) then
		return self.FulfillRequisitionJob
	elseif (self.AdScheduleJob.Status ~= JOB_STATUS_DONE) then
		--wait a little to optimize current ad
		if self.Player.minute > 54 then
			self:SetIdle(66-self.Player.minute)
		elseif self.Player.minute < 5 then
			self:SetIdle(6-self.Player.minute)
		end
		--set number of hours to Plan based on index
		self.AdScheduleJob.hoursToPlan = 3
		if (self.adScheduleJobIndex == 1) then
			if IsClassicMode() then
				-- classic: the whole evening (24h: daytime only)
				self.AdScheduleJob.hoursToPlan = GetEveningSlotCount()
			elseif self.Player.hour < 16 then
				self.AdScheduleJob.hoursToPlan = 15
			end
		end
		return self.AdScheduleJob
	elseif (self.ProgrammeScheduleJob.Status ~= JOB_STATUS_DONE) then
		self.ProgrammeScheduleJob.hoursToPlan = 16
		if (self.lastScheduleHour == self.Player.hour) then
			--full planning need not be done multiple times per hour
			--programme optimization for upcoming programme and ad is OK
			self.ProgrammeScheduleJob.hoursToPlan = 5
		end
		--activate regular ad schedule run
		self.lastScheduleHour = self.Player.hour
		self.AdScheduleJob.Status = JOB_STATUS_NEW
		self.adScheduleJobIndex = 1
		return self.ProgrammeScheduleJob
	--elseif (self.PostAnalyzeScheduleJob.Status ~= JOB_STATUS_DONE) then
	--	return self.PostAnalyzeScheduleJob
	end

	--TODO maybe run another ad schedule job after waiting if minute is between 55 and 6
	--ensure that the next hour's ad is optimal as well

	--when done invalidate cache of available licences
	self.availableProgrammes = nil

	local taskTime = self.Player.minutesGone - self.StartTask
	if taskTime < 7 then
		self:SetIdle(7-taskTime)
	else
		self:SetDone()
	end
end



-- called when changing a programme slot
-- method
function TaskSchedule:OnUpdateProgrammeSlot(day, hour, newBroadcastMaterial, oldBroadcastMaterial)
end



-- called when changing an ad slot
-- method
function TaskSchedule:OnUpdateAdSlot(day, hour, newBroadcastMaterial, oldBroadcastMaterial)
-- eg. remove existing requisitions of that slot?
end


--allow reacting to programme changes, own planning but also events
--TODO review and optimize usage later
function TaskSchedule:BackupPlan(slotType, day)
	local slots = {}
	-- slots are stored by hour (0-23)
	local planSlots = {}
	if IsClassicMode() then
		-- the upcoming evening (it continues after midnight)
		planSlots = GetUpcomingBroadcastSlots(day, getPlayer().hour, GetEveningSlotCount())
	else
		for i=0, 23 do
			local fixedDay, fixedHour = FixDayAndHour(day, i)
			table.insert(planSlots, {day = fixedDay, hour = fixedHour})
		end
	end

	for _, slot in ipairs(planSlots) do
		local currentBroadcastMaterial
		if slotType == TVT.Constants.BroadcastMaterialType.ADVERTISEMENT then
			currentBroadcastMaterial = MY.GetProgrammePlan().GetAdvertisement(slot.day, slot.hour)
		elseif slotType == TVT.Constants.BroadcastMaterialType.PROGRAMME then
			currentBroadcastMaterial = MY.GetProgrammePlan().GetProgramme(slot.day, slot.hour)
		end
		if currentBroadcastMaterial then
			slots[slot.hour] = currentBroadcastMaterial
		else
			slots[slot.hour] = nil
		end
	end
	return slots
end



function TaskSchedule:OnChangeAdSlot(broadcastMaterial, day, hour)
	-- default to 16 upcoming slots
	local checkHourAmount = 16

	-- fetch material of that slot if none was given
	if broadcastMaterial == nil then
		local response = TVT.of_getAdvertisementSlot(day, hour)
		if response.result == TVT.RESULT_OK then
			broadcastMaterial = response.data
		end
	end


	-- check later planned spots of this ad - and remove excess spots
	if broadcastMaterial ~= nil and broadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1 then
		local contract = broadcastMaterial.GetSource()
		-- (only needed if there are more spots planned than available)
		if contract ~= nil and contract.GetSpotsPlanned() > contract.GetSpotCount() then
			local spotsTillNow = MY.GetProgrammePlan().GetAdvertisementsPlanned(contract, contract.GetDaySigned(), 0, day, hour, 1)
			local spotsAfter = 0
			local checkHourMin = 1
			local checkHourMax = checkHourAmount
			-- find lastest (total) hour of spots for this contract
			local latestSpotHour = MY.GetProgrammePlan().GetAdContractLatestStartHour(contract, day, hour + 1, -1, -1)
			if latestSpotHour > 0 then checkHourMax = math.min(checkHourAmount, latestSpotHour - (day*24 + hour)) end

			for i= checkHourMin, checkHourMax do
				local planDay, planHour = FixDayAndHour(day, hour + i)
				local result = TVT.of_getAdvertisementSlot(planDay, planHour)
				if result.result == TVT.RESULT_OK and result.data ~= nil and result.data.GetReferenceID() == contract.GetID() then
					-- this spot is still within the limit
					if spotsAfter + spotsTillNow < contract.GetSpotCount() then
						spotsAfter = spotsAfter + 1
					-- reached limit?
					else
						-- remove ad
						local response = TVT.of_setAdvertisementSlot(nil, planDay, planHour)
						TaskSchedule.ForgetContractEnds()
						if response == TVT.RESULT_OK then
							--self:LogDebug("Removed excess ad from slot: " .. planHour .."   " .. result.data.GetTitle())
							self.adSlotsState[planHour] = bitmaskSetBit(self.adSlotsState[planHour], ADSLOTSTATE_SPOTMAX_REACHED)
						else
							self:LogError("FAILED to remove excess ad from slot: " .. planHour ..". Error code: " .. response)
						end
					end
				end
			end
		end
	end
end



-- returns amount of broadcasts of the given type (infomercials , programmes)
function TaskSchedule:GetBroadcastTypeCount(slotType, broadcastType, beginDay, beginHour, hours)
	if slotType == nil then return 0 end
	if beginHour == nil then beginHour = 0 end
	if hours == nil then hours = 24 end

	local result = 0
	result = 0
	local fixedStartDay, fixedStartHour = FixDayAndHour(beginDay, beginHour)
	local fixedEndDay, fixedEndHour = FixDayAndHour(beginDay, beginHour + hours)
	local response = TVT.of_GetBroadcastMaterialSlotsInTimeSpan(slotType, fixedStartDay, fixedStartHour, fixedEndDay, fixedEndHour)
	if response.result == TVT.RESULT_OK then
		broadcastSlots = response.DataArray()
		for _, broadcastMaterial in ipairs(broadcastSlots) do
			-- requested outage count
			if (broadcastType == TVT.Constants.BroadcastMaterialType.UNKNOWN and broadcastMaterial == nil) then
				result = result + 1
			-- requested special type
			elseif broadcastType ~= nil and broadcastMaterial ~= nil and broadcastMaterial.isType(broadcastType) == 1 then
				result = result + 1
			-- requested no outage
			elseif broadcastType == nil and broadcastMaterial ~= nil then
				result = result + 1
			end
		end
	end

	return result
end




function TaskSchedule:GetTrailerCount(day, beginHour, hours)
	return self:GetBroadcastTypeCount(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT, TVT.Constants.BroadcastMaterialType.PROGRAMME, day, 0, 24)
end




-- return the individual audience riskyness
function TaskSchedule:GetGuessedAudienceRiskyness(day, hour, broadcast, block, player)
	local playerHour = player.hour
	-- 1.0 means assuming to get all
	--local baseRiskyness = 0.90

	-- once the prediction error of that hour is known: a safety margin
	-- from it (the prediction is bias corrected, see GuessedAudienceForHour)
	local safety = AIEvaluate.SafetyFactor(self, hour % 24)
	if safety ~= nil then return safety end

	-- fixed guesses for the uncorrected model
	if hour > 0 and hour < 18 then
		local factor = 1
		--guess for the next day, topicality regain not considered in quess
		if hour < playerHour then factor = 1.1 end
		if self.useMaxTopicalityOnly == true or player.coverage > 0.9 then
			return factor
		else
			return 1.3*factor
		end
	elseif hour > 18 then
		return 0.90
	else 
		return 1.0
	end
end


--[[
--TODO list should be "LUA-Objects"
--store all values for attraction
function TaskSchedule:SortProgrammeLicencesByAttraction(licenceList, day, hour)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	if (table.count(licenceList) > 1) then
		-- precache complex weight calculation
		local weights = {}
		for k,v in pairs(licenceList) do
			-- TODO: take time of broadcast into consideration ?
			weights[ v.Id ] = AITools:GetBroadcastAttraction(v.licence, fixedDay, fixedHour) -- * (0.4 + 0.6 * 0.9 ^ a.GetProgrammedTimes(fixedDay))
		end

		-- sort
		local sortMethod = function(a, b)
			return weights[ a.Id ] > weights[ b.Id ]
		end
		table.sort(licenceList, sortMethod)
	end

	return licenceList
end
--]]
-- the best "luaLicences" by the cheap heuristic (AITools:GetBroadcastAttraction)
function TaskSchedule:PrefilterCandidates(licenceList, day, hour, count)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)
	if #licenceList <= count then return licenceList end

	local weights = {}
	for _, luaLicence in ipairs(licenceList) do
		weights[luaLicence.Id] = AITools:GetBroadcastAttraction(luaLicence.licence, fixedDay, fixedHour)
	end
	local sorted = table.copy(licenceList)
	table.sort(sorted, function(a, b) return weights[a.Id] > weights[b.Id] end)

	local result = {}
	for i = 1, count do
		table.insert(result, sorted[i])
	end
	return result
end


-- the licence with the highest programme value (AIEvaluate) for the slot;
-- returns the "luaLicence", its value and whether a better one is kept
-- for a later slot. prev (optional): the planned predecessor for the
-- audience flow (FlowPredecessor); laterSlots (optional): see
-- LaterPrimeSlots
function TaskSchedule:ChooseBestLicence(licenceList, day, hour, prev, laterSlots)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)
	local candidates = self:PrefilterCandidates(licenceList, fixedDay, fixedHour, VALUE_CANDIDATE_COUNT)
	local player = getPlayer()
	return AIEvaluate.BestForSlot(self:GetEvaluationEnv(), candidates, fixedDay, fixedHour, prev, player.Personality, player.Skill, math.random, laterSlots)
end


-- the planned programme before the slot as predecessor for the audience
-- flow (skill switch useAudienceFlow): {attraction (engine object, its
-- own attraction in that hour), flowKey (for the prediction cache)}, nil
-- if there is none or the hour is not in the future (predictions take
-- past hours from the statistics)
function TaskSchedule:FlowPredecessor(day, hour)
	if not AISkill.Uses(getPlayer().Skill, "useAudienceFlow") then return nil end
	local prevDay, prevHour = FixDayAndHour(day, hour - 1)
	if prevDay * 24 + prevHour <= TVT.GetDay() * 24 + TVT.GetDayHour() then return nil end
	local plan = MY.GetProgrammePlan()
	local material = plan.GetProgramme(prevDay, prevHour)
	if material == nil or material.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) ~= 1 then return nil end
	local block = math.max(1, plan.GetProgrammeBlock(prevDay, prevHour))
	local flowKey = tostring(material.GetReferenceID()) .. "_" .. block

	local now = TVT.GetDay() * 24 + TVT.GetDayHour()
	if flowPredecessors.key ~= now then flowPredecessors = { key = now, byKey = {} } end
	local cacheKey = (prevDay * 24 + prevHour) .. ":" .. flowKey
	local known = flowPredecessors.byKey[cacheKey]
	if known == nil then
		local attraction = material.GetAudienceAttraction(prevHour, block, nil, nil, false, false)
		known = { attraction = attraction, flowKey = flowKey }
		flowPredecessors.byKey[cacheKey] = known
	end
	if known.attraction == nil then return nil end
	return known
end


-- later prime-time slots of the same evening for the head-to-head check
-- (skill switch useHeadToHead): {day, hour} of the broadcast hours after
-- the slot up to 22:00; nil outside prime time
function TaskSchedule:LaterPrimeSlots(day, hour)
	if not AISkill.Uses(getPlayer().Skill, "useHeadToHead") then return nil end
	if hour < AIEvaluate.TRAILER_TARGET_FIRST_HOUR or hour >= 22 then return nil end
	local slots = {}
	for later = hour + 1, 22 do
		if TVT.Rules.IsBroadcastHour(later) == 1 then
			table.insert(slots, { day = day, hour = later })
		end
	end
	if #slots == 0 then return nil end
	return slots
end


-- genre of a broadcast ("luaLicence" or broadcast material), nil if none
-- (infomercials)
function TaskSchedule.GenreOf(broadcast)
	if broadcast == nil then return nil end
	if type(broadcast) == "table" then
		if broadcast.genre == nil and broadcast.licence ~= nil then broadcast.genre = broadcast.licence.GetGenre() end
		return broadcast.genre
	end
	if broadcast.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) ~= 1 then return nil end
	local source = broadcast.GetSource()
	if source == nil then return nil end
	return source.GetGenre()
end


-- the own news show attraction to expect at an hour not over yet: the
-- latest one in the statistics (the news quality changes slowly), kept
-- for the game hour. nil if there was none in the last day.
function TaskSchedule:ExpectedNewsAttraction()
	local now = TVT.GetDay() * 24 + TVT.GetDayHour()
	if newsEstimate.key == now then return newsEstimate.attraction end
	local statistics = getPlayer().Stats.BroadcastStatistics
	local attraction = nil
	for back = 0, 23 do
		local d, h = FixDayAndHour(TVT.GetDay(), TVT.GetDayHour() - back)
		attraction = statistics:GetAttraction(d, h, TVT.Constants.BroadcastMaterialType.NEWSSHOW)
		if attraction ~= nil then break end
	end
	newsEstimate = { key = now, attraction = attraction }
	return attraction
end


-- env for AIEvaluate (see there), built once per game day (topicalities
-- refresh at the begin of a day); money per viewer, phase and the opponent
-- memory are updated each hour. Predictions are cached per hour, licence
-- and day; TaskSchedule.ForgetPredictions drops outdated ones.
function TaskSchedule:GetEvaluationEnv()
	local player = getPlayer()
	local today = TVT.GetDay()
	local hourKey = today * 24 + player.hour
	if evaluationEnv ~= nil and evaluationEnv.hourKey == hourKey then
		return evaluationEnv
	end
	if evaluationEnv ~= nil and evaluationEnv.day == today then
		self:UpdateEvaluationEnv(evaluationEnv, hourKey)
		return evaluationEnv
	end

	local task = self
	-- hour -> licenceID -> day -> {total, audience}
	local predictionCache = {}
	local potentialCache = {}
	local function potentialShare(day, hour)
		local key = day * 24 + hour
		if potentialCache[key] == nil then
			potentialCache[key] = TVT.getPotentialAudiencePercentage(day, hour)
		end
		return potentialCache[key]
	end

	local env = {
		day = today,
		me = TVT.ME,
		predictionCache = predictionCache,
		defaultStrength = GetDefaultProgrammeQualityByHour,
		potentialShare = potentialShare,
		getPastShare = function(playerID, day, hour) return TVT.GetPastAudienceShare(playerID, day, hour) end,
		audienceCorrection = function(hour) return AIEvaluate.AudienceCorrection(task, hour) end
	}

	-- broadcast: broadcast material or "luaLicence" (cached, no audience flow).
	-- A luaLicence with "market" set is not (necessarily) owned: an offer of
	-- the movie agency/auction or a series header, see
	-- TaskMovieDistributor.WrapLicence
	-- prev: nil or a flow predecessor (TaskSchedule:FlowPredecessor), whose
	-- flowKey keeps the cache usable
	env.predict = function(broadcast, day, hour, prev, prevNews, opponents)
		local entries = nil
		local cacheKey = day
		if type(broadcast) == "table" then
			if prevNews == nil and (prev == nil or prev.flowKey ~= nil) then
				if predictionCache[hour] == nil then predictionCache[hour] = {} end
				if predictionCache[hour][broadcast.Id] == nil then predictionCache[hour][broadcast.Id] = {} end
				entries = predictionCache[hour][broadcast.Id]
				if prev ~= nil then cacheKey = day .. ":" .. prev.flowKey end
				local cached = entries[cacheKey]
				if cached ~= nil then return cached.total, cached.audience end
			end
			if broadcast.market then
				broadcast = TVT.CreateEvaluationBroadcastMaterial(broadcast.licence)
			else
				broadcast = TVT.CreateBroadcastMaterialFromSource(broadcast.licence)
			end
		end

		local total, audience = 0, nil
		if broadcast ~= nil then
			local prevAttraction = prev
			if type(prev) == "table" then prevAttraction = prev.attraction end
			audience = task:RunAudiencePrediction(broadcast, day, hour, 1, prevAttraction, prevNews, opponents, true)
			total = audience.GetTotalSum()
		end
		if entries ~= nil then entries[cacheKey] = {total = total, audience = audience} end
		return total, audience
	end

	env.blocks = function(luaLicence) return luaLicence.blocks end

	-- later blocks see as many viewers as the hour has (potential audience)
	env.blockAudienceFactor = function(luaLicence, day, hour, blocks)
		if blocks <= 1 then return 1 end
		local first = potentialShare(day, hour)
		if first <= 0 then return 1 end
		local sum = 0
		for block = 0, blocks - 1 do
			local blockDay, blockHour = FixDayAndHour(day, hour + block)
			sum = sum + potentialShare(blockDay, blockHour)
		end
		return sum / (blocks * first)
	end

	env.topicalityLoss = function(luaLicence, cut) return TaskSchedule.TopicalityLoss(luaLicence, cut) end

	-- image follows the audience quote ranking; paid and trash programmes
	-- cost image (TProgramme.FinishBroadcastingAsProgramme)
	env.imageFactor = function(luaLicence)
		local data = luaLicence.licence.GetData()
		if data.IsPaid() > 0 then return -1 end
		if data.IsTrash() > 0 then return 0.5 end
		return 1
	end

	-- Betty's view of a programme (AIEvaluate.BettyPoints), per licence
	-- and day (licence facts and the quality of the day)
	local bettyCache = {}
	env.bettyPointsOf = function(luaLicence)
		if luaLicence.betty ~= nil then return AIEvaluate.BettyPoints(luaLicence.betty) end
		local id = luaLicence.Id or luaLicence.licence.GetID()
		if bettyCache[id] == nil then
			bettyCache[id] = AIEvaluate.BettyPoints(TaskSchedule.BettyFacts(luaLicence.licence, luaLicence.blocks))
		end
		return bettyCache[id]
	end

	-- game knowledge (skill switches, AISkill.Uses; see AIEvaluate GAME
	-- KNOWLEDGE): topicality cut by the quote, opponents' target groups,
	-- experience, trailers
	local skill = player.Skill
	env.quoteCut = AISkill.Uses(skill, "useTopicalityCut")
	env.wearoff = function(luaLicence)
		if luaLicence.wear == nil then
			local licence = luaLicence.licence
			luaLicence.wear = AIEvaluate.WearoffModifier(licence.GetGenre(), AIEvaluate.ProgrammeFlagsOf(licence))
		end
		return luaLicence.wear
	end
	if AISkill.Uses(skill, "useNiche") then
		local crowdingCache = { key = nil, byHour = {} }
		env.crowding = function(hour)
			if crowdingCache.key ~= env.hourKey then crowdingCache = { key = env.hourKey, byHour = {} } end
			local known = crowdingCache.byHour[hour]
			if known == nil then
				known = AIEvaluate.GroupCrowding(env, hour) or false
				crowdingCache.byHour[hour] = known
			end
			return known or nil
		end
		-- shares per audience object (the prediction cache keeps them)
		local sharesOf = setmetatable({}, { __mode = "k" })
		env.groupShares = function(audience)
			local known = sharesOf[audience]
			if known == nil then
				known = TaskSchedule.GroupShares(audience) or false
				sharesOf[audience] = known
			end
			return known or nil
		end
	end
	if AISkill.Uses(skill, "useExperience") then
		env.experienceFactor = function(broadcast, hour)
			return AIEvaluate.ExperienceFactor(player.experience, TaskSchedule.GenreOf(broadcast), hour, 1)
		end
	end
	env.trailerPlan = AISkill.Uses(skill, "useTrailerPlan")

	self:UpdateEvaluationEnv(env, hourKey)
	evaluationEnv = env
	return env
end


-- own audience share per target group (AIEvaluate.TARGET_GROUPS order) of
-- an audience object; nil if it is empty
function TaskSchedule.GroupShares(audience)
	local shares, sum = {}, 0
	for i, group in ipairs(AIEvaluate.TARGET_GROUPS) do
		shares[i] = audience.GetTotalValue(group)
		sum = sum + shares[i]
	end
	if sum <= 0 then return nil end
	for i = 1, #shares do shares[i] = shares[i] / sum end
	return shares
end


-- facts Betty scores (TBetty.CalculateProgrammeScore) of a licence
-- (an episode for series); 128 = women
function TaskSchedule.BettyFacts(licence, blocks)
	local data = licence.GetData()
	return {
		blocks = blocks or data.GetBlocks(2),
		quality = licence.GetQuality(),
		culture = data.IsCulture() > 0,
		trash = data.IsTrash() > 0,
		paid = data.IsPaid() > 0,
		live = data.IsLive() > 0,
		eroticGenre = data.GetGenre() == TVT.Constants.ProgrammeGenre.Erotic,
		eroticSubGenre = data.HasSubGenre(TVT.Constants.ProgrammeGenre.Erotic) > 0,
		women = data.HasTargetGroup(128) > 0
	}
end


-- the hourly part of the evaluation env
function TaskSchedule:UpdateEvaluationEnv(env, hourKey)
	local player = getPlayer()
	env.hourKey = hourKey
	local moneyPerViewer = self:GetMoneyPerViewer()
	-- programme values kept with licences (slotValues) follow phase and
	-- money per viewer: a new version drops them (AIEvaluate.SlotValue)
	local lastMoney = env.moneyPerViewer
	if env.phase ~= player.phase or lastMoney == nil
	   or math.abs(moneyPerViewer - lastMoney) > AIEvaluate.VALUE_VERSION_MONEY_CHANGE * math.max(lastMoney, 0.0001) then
		env.valueVersion = (env.valueVersion or 0) + 1
	else
		-- small changes: keep the old rate, so kept values stay consistent
		moneyPerViewer = lastMoney
	end
	env.phase = player.phase
	env.memory = player.Stats:GetOpponentMemory()
	env.habits = player.Stats:GetOpponentHabits()
	env.moneyPerViewer = moneyPerViewer
	env.receivers = TVT.getReceivers()

	local opponentText = ""
	for playerID, strength in pairs(AIEvaluate.OpponentStrengths(env, player.hour)) do
		opponentText = opponentText .. string.format(" P%d=%.3f", playerID, strength)
	end
	self:LogDebug(string.format("Evaluation: moneyPerViewer=%.4f, opponents at %02d:%s", env.moneyPerViewer, player.hour, opponentText))
end


-- drops cached predictions: of a licence whose topicality changed by a
-- broadcast and/or of an hour whose opponent estimate changed
function TaskSchedule.ForgetPredictions(licenceID, hour)
	if evaluationEnv == nil then return end
	local cache = evaluationEnv.predictionCache
	if hour ~= nil then
		cache[hour] = nil
		-- the opponent estimate changed: kept slot values are outdated
		evaluationEnv.valueVersion = (evaluationEnv.valueVersion or 0) + 1
	end
	if licenceID ~= nil then
		for _, licences in pairs(cache) do
			licences[licenceID] = nil
		end
	end
end


-- money lost by broadcasting the licence once: the engine cuts the
-- topicality (cut: share cut, see AIEvaluate.TopicalityKeep; default the
-- minimum of 28 %) and the price falls by half of the topicality lost
-- (TProgrammeData.GetPrice)
function TaskSchedule.TopicalityLoss(luaLicence, cut)
	local price = luaLicence.licence.GetPrice(TVT.ME)
	if price == nil or price <= 0 then return 0 end
	local topicality = luaLicence.topicality or 0
	local maxTopicality = luaLicence.maxTopicality or topicality
	local fullPrice = price / math.max(0.5, 1 - (maxTopicality - topicality) / 2)
	return fullPrice / 2 * (cut or AIEvaluate.TOPICALITY_CUT) * topicality
end


-- ad revenue per viewer of the own contracts (profit per spot / minimum
-- audience); remembers the last value for times without contracts
function TaskSchedule:GetMoneyPerViewer()
	local profitSum = 0
	local audienceSum = 0
	for _, contract in ipairs(self:GetAllAdContracts()) do
		local spots = contract.GetSpotCount()
		local minAudience = contract.GetMinAudience(TVT.ME)
		if spots > 0 and minAudience > 0 then
			profitSum = profitSum + contract.GetProfit(TVT.ME) / spots
			audienceSum = audienceSum + minAudience
		end
	end
	if audienceSum > 0 then
		self.moneyPerViewer = profitSum / audienceSum
	end
	return self.moneyPerViewer or 0.05
end


-- a "luaLicence" (see GetAllProgrammeLicences) for a licence
function TaskSchedule:GetLuaLicence(licence)
	local id = licence.GetID()
	if self.availableProgrammes == nil then self:GetAllProgrammeLicences({}) end
	for _, luaLicence in ipairs(self.availableProgrammes) do
		if luaLicence.Id == id then return luaLicence end
	end
	return {
		Id = id,
		title = licence.GetTitle(),
		licence = licence,
		blocks = licence.data.GetBlocks(2),
		topicality = licence:GetTopicality(),
		maxTopicality = licence.GetMaxTopicality(),
		xrated = licence.GetData().IsXRated()
	}
end


-- whether infomercials are chosen by value (skill switch useAdAssignment)
function TaskSchedule:UsesInfomercialValue()
	local player = getPlayer()
	return player ~= nil and player.Skill ~= nil and player.Skill.useAdAssignment == true
end


-- skill switch: replace planned programmes by clearly better ones
function TaskSchedule:UsesSlotImprovement()
	local skill = getPlayer().Skill
	return skill ~= nil and skill.useSlotImprovement == true
end


-- a clearly better licence (AIEvaluate.IsSlotImprovement) for a slot
-- holding a planned programme, or nil. Candidates must not be planned in
-- another upcoming slot, must not be longer than the planned programme
-- and the ads of the slot must still be satisfied.
-- upcomingLicenceIDs: set of licence IDs planned in upcoming slots
-- prev (optional): flow predecessor, see FlowPredecessor
function TaskSchedule:FindSlotImprovement(day, hour, currentMaterial, forbiddenIDs, upcomingLicenceIDs, prev)
	local currentLicence = currentMaterial.GetSource()
	if currentLicence == nil or currentLicence.IsProgrammeLicence() ~= 1 then return nil end
	-- live programmes are bound to their time
	if currentLicence:IsLive() > 0 then return nil end

	local currentBlocks = currentMaterial.GetBlocks(2)
	local currentID = currentLicence.GetID()
	local list = {}
	for _, luaLicence in ipairs(self:GetProgrammeLicencesForBlock(day, hour, nil, forbiddenIDs)) do
		if luaLicence.Id ~= currentID and luaLicence.blocks <= currentBlocks and not upcomingLicenceIDs[luaLicence.Id] then
			table.insert(list, luaLicence)
		end
	end
	if #list == 0 then return nil end

	local best, bestValue = self:ChooseBestLicence(list, day, hour, prev)
	if best == nil then return nil end

	local player = getPlayer()
	local currentValue = AIEvaluate.ProgrammeValue(self:GetEvaluationEnv(), self:GetLuaLicence(currentLicence), day, hour, prev, player.Personality, player.Skill)
	if not AIEvaluate.IsSlotImprovement(currentValue, bestValue) then return nil end
	if not self:AdsStillFit(day, hour, best) then return nil end

	return best, bestValue, currentValue
end


-- whether the ads planned after each block of the licence would still
-- pass: genre/flag limits and minimum audience (AIEvaluate.AdsFitProgramme)
function TaskSchedule:AdsStillFit(day, hour, luaLicence)
	local plan = MY.GetProgrammePlan()
	local contracts = {}
	for block = 0, math.max(1, luaLicence.blocks) - 1 do
		local adDay, adHour = FixDayAndHour(day, hour + block)
		local ad = plan.GetAdvertisement(adDay, adHour)
		if ad ~= nil and ad.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1 then
			local contract = TVT.of_getAdContractByID(ad.GetReferenceID())
			if contract ~= nil then table.insert(contracts, contract) end
		end
	end
	if #contracts == 0 then return true end

	local env = self:GetEvaluationEnv()
	local total, audience, correction = AIEvaluate.PredictAudience(env, luaLicence, day, hour, nil, nil)
	if audience == nil then return false end
	local riskyness = self:GetGuessedAudienceRiskyness(day, hour, nil, 1, getPlayer())
	local licence = luaLicence.licence
	return AIEvaluate.AdsFitProgramme(contracts, AIEvaluate.ProgrammeGenreOf(licence), AIEvaluate.ProgrammeFlagsOf(licence),
		function(contract) return audience.GetTotalValue(contract.GetLimitedToTargetGroup()) * correction * riskyness end,
		TVT.ME)
end


-- remember the raw predicted audience of the programme planned for a slot;
-- audience (optional): the predicted audience object (its split over the
-- target groups) and the programme's genre for the experience
function TaskSchedule:StorePrediction(day, hour, total, audience, genre)
	if total == nil or total <= 0 then return end
	if self.predictedAudience == nil then self.predictedAudience = {} end
	self.predictedAudience[day * 24 + hour] = total
	if self.predictedGroups == nil then self.predictedGroups = {} end
	if audience ~= nil and genre ~= nil then
		self.predictedGroups[day * 24 + hour] = { genre = genre, shares = TaskSchedule.GroupShares(audience) }
	else
		self.predictedGroups[day * 24 + hour] = nil
	end
end


-- compare the prediction for the hour with the actual audience
-- (guessedAudienceAccuracy*); old predictions are dropped
-- actualAudience (optional): the audience object of the hour (experience
-- per target group)
function TaskSchedule:TrackPredictionAccuracy(day, hour, actual, actualAudience)
	if self.predictedAudience == nil then self.predictedAudience = {} end
	if self.predictedGroups == nil then self.predictedGroups = {} end
	local key = day * 24 + hour
	local predicted = self.predictedAudience[key]
	local relError = nil
	if predicted ~= nil then
		self:LearnExperience(hour, predicted, self.predictedGroups[key], actual, actualAudience)
		relError = AIEvaluate.UpdateAccuracy(self, hour, predicted, actual)
		self:LogDebug(string.format("Audience prediction %d/%02d: predicted %d, actual %d, error %.2f (hour avg %.2f, total %.2f)",
			day, hour, predicted, actual, relError, self.guessedAudienceAccuracyHourly[hour + 1], self.guessedAudienceAccuracyTotal))
	end
	for k, _ in pairs(self.predictedAudience) do
		if k <= key then self.predictedAudience[k] = nil end
	end
	for k, _ in pairs(self.predictedGroups) do
		if k <= key then self.predictedGroups[k] = nil end
	end
	return relError
end


-- experience (skill switch useExperience): actual against expected
-- audience (raw prediction x the hourly correction known before this
-- hour) per target group, kept with the player (AIEvaluate.LearnExperience)
function TaskSchedule:LearnExperience(hour, predicted, groups, actual, actualAudience)
	local player = getPlayer()
	if not AISkill.Uses(player.Skill, "useExperience") then return end
	if groups == nil or groups.shares == nil or actualAudience == nil then return end
	local corrected = predicted * AIEvaluate.AudienceCorrection(self, hour)
	local expected, observed = { corrected }, { actual }
	for i, group in ipairs(AIEvaluate.TARGET_GROUPS) do
		expected[i + 1] = corrected * (groups.shares[i] or 0)
		observed[i + 1] = actualAudience.GetTotalValue(group)
	end
	if player.experience == nil then player.experience = {} end
	AIEvaluate.LearnExperience(player.experience, groups.genre, hour, expected, observed)
end

function TaskSchedule:FilterInfomercialsByMaxRerunsToday(infomercialList, maxRerunsToday, day)
	local fixedDay, fixedHour = FixDayAndHour(day, 0)
	local resultList = {}
	if infomercialList then
		for i, infomercial in ipairs(infomercialList) do
			if maxRerunsToday >= TVT.of_GetBroadcastMaterialInProgrammePlanCount(infomercial.GetID(), fixedDay, 1, 1, 0) then
				table.insert(resultList, infomercial)
			end
		end
	end
	return resultList
end




function TaskSchedule:SortInfomercialsByAttraction(infomercialList, day, hour)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	if (table.count(infomercialList) > 1) then
		-- precache complex weight calculation
		local weights = {}
		for k,v in pairs(infomercialList) do
			-- TODO: take time of broadcast into consideration ?
			weights[ v.GetID() ] = (v.GetPerViewerRevenue()^0.5) * AITools:GetBroadcastAttraction(v, fixedDay, fixedHour) -- * (0.4 + 0.6 * 0.9 ^ a.GetProgrammedTimes(fixedDay))
		end

		-- sort
		local sortMethod = function(a, b)
			return weights[ a.GetID() ] > weights[ b.GetID() ]
		end
		table.sort(infomercialList, sortMethod)
	end

	return infomercialList
end




--returns a list/table of available contracts
-- hour:               hour of this day (past contracts are already
--                     removed from player collection then)
-- includePlannedEnds: whether to include contracts which are planned
--                     to be finished in that time
-- onlyInfomercials:   whether to only include contracts allowing infomercials
function TaskSchedule:GetAvailableContractsList(day, hour, includePlannedEnds, onlyInfomercials, forbiddenIDs)
-- forbiddenIDs:       table containing IDs of contracts ( c.GetID() )
	--defaults
	if (includePlannedEnds == nil) then includePlannedEnds = true end
	if (onlyInfomercials == nil) then onlyInfomercials = false end

	day, hour = FixDayAndHour(day, hour)

	local allContracts = self:GetAllAdContracts()
	local filteredContracts = self:FilterAdContractsByBroadcastableState( allContracts, day, hour, forbiddenIDs)

	if onlyInfomercials then
		local allInfomercials = {}
		for i, contract in ipairs(filteredContracts) do
			if contract.IsInfomercialAllowed() == 1 and (includePlannedEnds or not self:ContractEndsBefore(contract, day, hour)) then
				table.insert(allInfomercials, contract)
			end
		end

		return allInfomercials
	end

	return filteredContracts
end




-- whether the ad spots planned before the slot complete the contract: the
-- engine then removes its planned infomercials (outage in that hour)
-- whether an infomercial of the contract is planned from now on (next
-- two days, programme slots)
function TaskSchedule:HasPlannedInfomercial(contract)
	local day, hour = TVT.GetDay(), TVT.GetDayHour()
	local count = TVT.of_GetBroadcastMaterialProgrammedCountInTimeSpan(contract, TVT.Constants.BroadcastMaterialType.PROGRAMME, day, hour, day + 2, 23)
	return count ~= nil and count > 0
end


-- planned ads changed: the ContractEndsBefore results are outdated
function TaskSchedule.ForgetContractEnds()
	contractEnds = { key = nil, byKey = {} }
end


function TaskSchedule:ContractEndsBefore(contract, day, hour)
	local endDay, endHour = FixDayAndHour(day, hour - 1)
	local nowDay, nowHour = TVT.GetDay(), TVT.GetDayHour()
	-- kept for the game minute: planning ads changes the count
	local now = TVT.GetTimeGoneInMinutes()
	if contractEnds.key ~= now then contractEnds = { key = now, byKey = {} } end
	local cacheKey = contract.GetID() .. ":" .. (endDay * 24 + endHour)
	local known = contractEnds.byKey[cacheKey]
	if known == nil then
		known = self:ContractEndsBeforeUncached(contract, endDay, endHour, nowDay, nowHour)
		contractEnds.byKey[cacheKey] = known
	end
	return known
end


function TaskSchedule:ContractEndsBeforeUncached(contract, endDay, endHour, nowDay, nowHour)
	local planned = 0
	if endDay * 24 + endHour >= nowDay * 24 + nowHour then
		planned = TVT.of_GetBroadcastMaterialProgrammedCountInTimeSpan(contract, TVT.Constants.BroadcastMaterialType.ADVERTISEMENT, nowDay, nowHour, endDay, endHour)
		if planned == nil or planned < 0 then planned = 0 end
	end
	return contract.GetSpotsSent() + planned >= contract.GetSpotCount()
end


-- return list of all contracts broadcastable as infomercial that time
function TaskSchedule:GetAvailableInfomercialList(fixedDay, fixedHour, forbiddenIDs)
	-- 1. false = do not include contracts "planned" to end earlier
	-- 2. true = only infomercials
	return self:GetAvailableContractsList(fixedDay, fixedHour, false, true, forbiddenIDs)
end




-- drops the luaLicences kept for the day
function TaskSchedule.ForgetDayLicences()
	dayLicences = { day = nil, count = nil, byId = {} }
end


-- fetch ALL "somehow broadcastable" licences of the player
-- fetch only once per task, then use cached list.
-- Reading a licence takes some twenty engine calls and the task starts
-- two dozen times a day, so the luaLicence of a licence is kept for the
-- day and read anew only when the licence changed (topicality, maximum
-- topicality, quality, own runs) or the licence count did (the quality
-- levels depend on it). What is kept with it: startableAt (see
-- FilterProgrammeLicencesByBroadcastableState).
function TaskSchedule:GetAllProgrammeLicences(forbiddenIDs)
	local allLicences = {}
	local licenceCount = TVT.of_getProgrammeLicenceCount()
	if self.availableProgrammes == nil then
		local player = getPlayer()
		local ignoreLicences = player.licencesToSell
		local maxTopicalityBlocks = 0
		local lowMaxTopBlocks = 0
		local totalBlocks = 0
		local maxTopThreshold = 0.5
		if player.blocksCount ~=nil then
			if player.blocksCount > 60 then maxTopThreshold = 0.6 end
			if player.blocksCount > 100 then maxTopThreshold = 0.7 end
			if player.blocksCount > 150 then maxTopThreshold = 0.8 end
		end
		local tl = {} --top licences
		self.availableProgrammes = {}

		function newLuaLicence (licence)
			local t =
			{
				GUID = "";
				title = "";
				Id = -1;
				refId = "";
				blocks = 0;
				relativeTopicality = 0;
				topicality = 0;
				maxTopicality = 0;
				quality = 0;
				exceedingBroadcastLimit = 0;
				xrated = 0;
				qualityLevel = 0;
				sentAndPlanned = 0;
				licence = nil;
			}
			t.GUID = licence.GetGUID()
			t.title = licence.GetTitle()
			t.Id = licence.GetID()
			t.refId = licence:GetReferenceID()
			t.blocks = licence.data.GetBlocks(2);
			t.relativeTopicality = licence.GetRelativeTopicality()
			t.topicality = licence:GetTopicality()
			t.maxTopicality = licence.GetMaxTopicality()
			t.quality = licence:GetQuality()
			t.exceedingBroadcastLimit = licence.isExceedingBroadcastLimit()
			t.xrated = licence.GetData().IsXRated()
			t.qualityLevel = AITools:GetBroadcastQualityLevel(licence, licenceCount) -- TODO optimize
			if t.qualityLevel == 5 and licence.GetGenre() == TVT.Constants.ProgrammeGenre.Animation then
				t.qualityLevel = 4
			end
			--increase probability custom live productions are broadcasted
			if t.maxTopicality > 0.95 and licence.IsAlwaysLive() > 0 then
				t.qualityLevel = math.random(4, 5)
				-- drawn anew whenever the list is built
				t.randomLevel = true
			end
			-- live licences may start at changing times: their time check is not kept
			if licence.IsLive() == 0 then t.startableAt = {} end
--TODO!!!
--			t.sentAndPlanned = TVT.of_GetBroadcastMaterialInProgrammePlanCount(licence.GetID(), fixedDay, 1, 1, 0)
--			t.planned = licence.isPlanned()
--			t.quality = licence.GetQualityRaw() * t.maxTopicality
			t.timesRun = licence:GetTimesBroadcasted(TVT.ME)
			t.licence = licence
			return t;
		end

		local today = TVT.GetDay()
		if dayLicences.day ~= today or dayLicences.count ~= licenceCount then
			dayLicences = { day = today, count = licenceCount, byId = {} }
		end
		local known = dayLicences.byId

		for i=0,licenceCount-1 do
			local licence = TVT.of_getProgrammeLicenceAtIndex(i)
			local luaLicence
			if (licence ~= nil) then
				local addIt = true
				-- ignore collection/series headers
				if ( licence.GetSubLicenceCount() > 0 ) then addIt = false end
				-- skip if no new broadcast is possible (controllable and available)
				if (licence.isNewBroadcastPossible() == 0) then addIt = false end

				if ( addIt == true ) then
					local id = licence.GetID()
					luaLicence = known[id]
					if luaLicence == nil or luaLicence.topicality ~= licence:GetTopicality() or luaLicence.maxTopicality ~= licence.GetMaxTopicality()
					   or luaLicence.quality ~= licence:GetQuality() or luaLicence.timesRun ~= licence:GetTimesBroadcasted(TVT.ME) then
						luaLicence = newLuaLicence(licence)
						known[id] = luaLicence
					elseif luaLicence.randomLevel then
						luaLicence.qualityLevel = math.random(4, 5)
					end
					if licenceCount > 70 and luaLicence.relativeTopicality < 1 and (luaLicence.relativeTopicality > 0.85 or luaLicence.maxTopicality > 0.6) then
						--if many licences and almost full topicality - do not add
					else
						table.insert(self.availableProgrammes, luaLicence)
					end
					--self:LogInfo(";"..luaLicence.title .. ";"..luaLicence.blocks..";"..luaLicence.licence.GetQualityRaw()..";"..luaLicence.maxTopicality .. ";"..luaLicence.topicality .. ";"..luaLicence.quality .. ";"..luaLicence.qualityLevel)

					--statistics
					if not table.contains(ignoreLicences, luaLicence.refId) then
						local blocks = luaLicence.blocks
						totalBlocks = totalBlocks + blocks
						if luaLicence.relativeTopicality > 0.99 then
							if luaLicence.topicality >= maxTopThreshold then 
								table.insert(tl, luaLicence.refId)
								maxTopicalityBlocks = maxTopicalityBlocks + blocks
							else
								lowMaxTopBlocks = lowMaxTopBlocks + blocks
							end
						end
					end
				end
			end
		end
		--for some reason the total count is occasionally 0 although there are licences (NPEs?)
		--self:LogInfo("new count: "..player.blocksCount.." "..totalBlocks)
		if totalBlocks > 0 then
			player.blocksCount = totalBlocks
			player.maxTopicalityBlocksCount = maxTopicalityBlocks
		end
		--TODO check if max topicality blocks should be used for scheduling
		if lowMaxTopBlocks > 20 then self.useMaxTopicalityOnly = true end
		if maxTopicalityBlocks > 15 then tl={} end
		self.primeLicenceIds = tl
		self:LogInfo("licences: "..licenceCount.." blocks: "..totalBlocks.." maxTopBlocks: "..player.maxTopicalityBlocksCount)
	end
	if forbiddenIDs == nil or #forbiddenIDs == 0 then
		allLicences = table.copy(self.availableProgrammes)
	else
		for k,luaLicence in pairs(self.availableProgrammes) do
			if not table.contains(forbiddenIDs, luaLicence.refId) then table.insert(allLicences, luaLicence) end
		end
	end
	return allLicences
end



function TaskSchedule:FilterProgrammeLicencesByBroadcastableState(luaLicenceList, day, hour, forbiddenIDs)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)
	local filteredList = {}

	if luaLicenceList ~= nil then
		local timeKey = fixedDay * 24 + fixedHour
		-- add every licence broadcastable at the given time
		for k,luaLicence in pairs(luaLicenceList) do
			-- the checks of licence and time: the same slots are asked for
			-- again and again, so the answer is kept in luaLicence.startableAt
			-- (if the luaLicence has that table, see GetAllProgrammeLicences)
			local startableAt = luaLicence.startableAt
			local addIt = startableAt and startableAt[timeKey]
			if addIt == nil then
				addIt = true
				-- ignore when exceeding broadcast limits
				if ( luaLicence.exceedingBroadcastLimit == 1 ) then addIt = false; end
				-- ignore programme licences not allowed for that time
				if ( addIt and luaLicence.licence.CanStartBroadcastAtTime(TVT.Constants.BroadcastMaterialType.PROGRAMME, fixedDay, fixedHour) ~= 1 ) then addIt = false; end
				-- classic mode: all blocks have to end before the broadcast window closes
				if ( addIt and TVT.Rules.AreBlocksInBroadcastWindow(fixedHour, luaLicence.blocks) ~= 1 ) then addIt = false; end
				-- skip xrated programme during daytime
				if (luaLicence.xrated == 1) and (fixedHour < 22 and fixedHour + luaLicence.blocks > 5) then addIt = false; end
				if startableAt then startableAt[timeKey] = addIt end
			end
			-- skip forbidden IDs
			if addIt and table.contains(forbiddenIDs, luaLicence.refId) then addIt = false end

			if ( addIt == true ) then
				table.insert(filteredList, luaLicence)
			end
		end
	end
	return filteredList
end


-- whether an x-rated licence may get a lower quality level at that hour
-- (so it is chosen for the night more often). The engine allows x-rated
-- broadcasts 22:00-5:59 only; starting before 4:00 leaves room for
-- multi-block licences.
function TaskSchedule.IsXRatedNightSlot(hour, xrated)
	return (hour > 21 or hour < 4) and xrated == 1
end


--TODO check usage and fallbacks!!
function TaskSchedule:GetFilteredProgrammeLicenceList(minLevel, maxLevel, maxRerunsToday, fixedDay, fixedHour, useLicences)
	if useLicences == nil then
		useLicences = {}
	end

	-- select suiting ones from the list of broadcastable licences
	local resultingLicences = {}
	for k,luaLicence in pairs(useLicences) do
		--TODO determine broadcastlevel depending on all existing licences!!
		local qLevel = luaLicence.qualityLevel
		if TaskSchedule.IsXRatedNightSlot(fixedHour, luaLicence.xrated) then
			if qLevel + 1 == maxLevel or qLevel - 2 >= minLevel then
				if math.random(0, 10) > 6 then qLevel = minLevel end
			end
		end
		if (minLevel < 0 or qLevel >= minLevel) and (maxLevel < 0 or qLevel <= maxLevel) then
			local sentAndPlannedToday = -1
			if maxRerunsToday < 0 then
				--ignoring number of runs
				table.insert(resultingLicences, luaLicence)
			else
				-- only do the costly programme plan count if needed
				--TODO count todays broadcast times for licences in Lua!!
				sentAndPlannedToday = TVT.of_GetBroadcastMaterialInProgrammePlanCount(luaLicence.Id, fixedDay, 1, 1, 0)
				if sentAndPlannedToday <= maxRerunsToday then
					--TODO store other log attributes
					--self:LogDebug("GetProgrammeLicenceList: " .. luaLicence.title .. " - " .. sentAndPlannedToday .. " <= " .. maxRerunsToday .. " - A:" .. licence.GetAttractiveness() .. " Qa:" .. licence.GetQualityLevel() .. " Qo:" .. licence.GetQuality() .. " T:" .. licence.GetTopicality())
					table.insert(resultingLicences, luaLicence)
				else
					--TODO store other log attributes
					--self:LogDebug("GetProgrammeLicenceList: " .. licence.GetTitle() .. " - " .. sentAndPlannedToday .. " <= " .. maxRerunsToday ..  " - A:" .. licence.GetAttractiveness() .. " Qa:" .. licence.GetQualityLevel() .. " Qo:" .. licence.GetQuality() .. " T:" .. licence.GetTopicality() .. "   failed Runs " .. maxRerunsToday)
				end
			end
		--else
			--local sentAndPlannedToday = TVT.of_GetBroadcastMaterialInProgrammePlanCount(licence.GetID(), day, 1)
			--self:LogDebug("GetProgrammeLicenceList: " .. licence.GetTitle() .. " - " .. sentAndPlannedToday .. " <= " .. maxRerunsToday ..  " - A:" .. licence.GetAttractiveness() .. " Qa:" .. licence.GetQualityLevel() .. " Qo:" .. licence.GetQuality() .. " T:" .. licence.GetTopicality() .. "   failed level " .. qualityLevel)
		end
	end

	return resultingLicences
end

--TODO check usage
function TaskSchedule:GetMaxTopicalityLicences(licencesToUse, level)
	--TODO with luaLicence weight table not necessary anymore!?
	local weights = {}
	for k,l in pairs(licencesToUse) do
		weights[ l.Id ] = l.quality
	end
	local sortMethod = function(a, b)
		return weights[ a.Id ] < weights[ b.Id ]
	end
	table.sort(licencesToUse, sortMethod)
	local count=#licencesToUse
	local allowedCount = count / 2
	if level == 2 then 
		allowedCount = count / 3
	elseif level == 1 then 
		allowedCount = count / 4
	end
	local result = {}
	--self:LogInfo("maxTopLicences for level "..level .."total count ".. count .. " sublist count "..allowedCount)
	for k,l in pairs(licencesToUse) do
		--self:LogInfo("    "..l.getTitle() .." ".. weights[l.GetID()])
		table.insert(result, l)
		if #result >= allowedCount then return result end
	end
	return result
end

function TaskSchedule:GetProgrammeLicencesForBlock(day, hour, level, forbiddenIDs)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	--average quality level suitable for the given time of the day
	if level == nil then level = AITools:GetAudienceQualityLevel(fixedDay, fixedHour) end
	local allLicences = self:GetAllProgrammeLicences(forbiddenIDs)
	-- filter them to only broadcastable ones
	local filteredLicences = self:FilterProgrammeLicencesByBroadcastableState(allLicences, fixedDay, fixedHour, forbiddenIDs)

	local player = getPlayer()

--using only max topicality licences did not cause good available licences
--to be used for early day programme
--[[
	if self.useMaxTopicalityOnly == true then
		--self:LogDebug("using only maxTop licences for hour "..fixedHour)
		local maxTop = {}
		for k,luaLicence in pairs(filteredLicences) do
			if luaLicence.relativeTopicality > 0.995 then
				table.insert(maxTop, luaLicence)
			end
		end
		if level < 4 then return self:GetMaxTopicalityLicences(maxTop, level) end
		filteredLicences = maxTop
	end
--]]
	local allLicenceCount = table.count(allLicences)

	local minLevel = level
	local maxLevel = level
	local maxReruns = 0
	local licenceList

	-- === ADJUST START CONDITIONS ===
	-- adjust (start) rerun limit during night times
	if level == 2 then maxReruns = 1 end --midnight/morning
	if level == 1 then maxReruns = 2 end --even more during night

	-- use worse programmes if you cannot choose from a big pool
	if allLicenceCount < 7 then minLevel = math.max(1, minLevel - 2) end

	--try to find a programme of the given quality/level

	--late in the game, do not distinguish between levels 1, 2 and 3
	if player.coverage > 0.9 then
		if level < 4 then
			maxLevel = 3
		elseif level == 4 and hour < 22 then
			maxLevel = 5
		end
	end

	--exact fit?
	licenceList = self:GetFilteredProgrammeLicenceList(minLevel, maxLevel, maxReruns, fixedDay, fixedHour, filteredLicences, forbiddenIDs)
	--check for some worse/better quality program - if selection is too small
	--once a certail level is achieved, look only for better licences
	local minSelectionSize = 3 -- allLicenceCount/4
	if player.coverage > 0.3 then minSelectionSize = 15 end
	if level <= 3 and player.coverage < 0.25 then
		if (table.count(licenceList) < minSelectionSize) then licenceList = self:GetFilteredProgrammeLicenceList(minLevel-1, maxLevel, maxReruns + 1, fixedDay, fixedHour, filteredLicences, forbiddenIDs) end
	else
		if (table.count(licenceList) < minSelectionSize) then licenceList = self:GetFilteredProgrammeLicenceList(minLevel, maxLevel+1, maxReruns, fixedDay, fixedHour, filteredLicences, forbiddenIDs) end
	end
	if (table.count(licenceList) == 0) then licenceList = self:GetFilteredProgrammeLicenceList(minLevel-1, maxLevel+2, maxReruns + 1, fixedDay, fixedHour, filteredLicences, forbiddenIDs) end

	-- with so few licences we accept also repetitions of much worse
	-- suiting or slightly better programmes
	if allLicenceCount < 5 then
		if (table.count(licenceList) == 0) then licenceList = self:GetFilteredProgrammeLicenceList(minLevel-2, maxLevel+1, maxReruns + 2, fixedDay, fixedHour, filteredLicences, forbiddenIDs) end
	end

	if level >= 3 then
		if (table.count(licenceList) == 0) then licenceList = self:GetFilteredProgrammeLicenceList(minLevel-2, maxLevel+2, maxReruns + 2, fixedDay, fixedHour, filteredLicences, forbiddenIDs) end
	end

	-- try to find something at all costs
	if (table.count(licenceList) == 0) then licenceList = self:GetFilteredProgrammeLicenceList(-1, -1, -1, fixedDay, fixedHour, filteredLicences, forbiddenIDs) end

	--self:LogDebug(" --> found = " .. table.count(licenceList) .. " of " .. table.count(filteredLicences))
	return licenceList
end




-- prev, laterSlots (optional): see ChooseBestLicence
function TaskSchedule:GetBestProgrammeLicenceForBlock(day, hour, level, forbiddenIDs, prev, laterSlots)
	local licenceList = self:GetProgrammeLicencesForBlock(day, hour, level, forbiddenIDs)
	return self:ChooseBestLicence(licenceList, day, hour, prev, laterSlots)
end



--TODO obtain contracts only once - update cache on minute 0/1?
-- fetch ALL "somehow broadcastable" licences of the player
function TaskSchedule:GetAllAdContracts()
	local response = TVT.of_getAdContracts()
	if ((response.result == TVT.RESULT_WRONGROOM) or (response.result == TVT.RESULT_NOTFOUND)) then
		return {}
	end
	local allContracts = {}

	for i, contract in ipairs(response.DataArray()) do
		--only add contracts
		if (contract ~= nil) then
			-- local addIt = true
			-- if ... checks ... are any required?

			table.insert(allContracts, contract)
		end
	end
	return allContracts
end




-- filter a given list to only contain adcontracts with broadcastable
-- ad spots (so not "spot 5 of 3") at the given time
function TaskSchedule:FilterAdContractsByBroadcastableState(contractList, day, hour, forbiddenIDs)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)
	local filteredList = {}
	if contractList ~= nil then
		-- add every adcontract broadcastable (= open spots) at the given time
		for k,v in pairs(contractList) do
			local addIt = true
			-- ends before?
			-- (classic: the 0:00 slot still belongs to the evening before)
			if addIt and v.GetDaysLeft(TVT.Rules.GetEveningDay(fixedDay, fixedHour)) < 0 then addIt = false end
			-- no open spots / all planned before the given hour??
			if addIt and MY.GetProgrammePlan().GetAdvertisementsPlanned(v, v.GetDaySigned(), 0, fixedDay, fixedHour-1, 1) >= v.GetSpotCount() then addIt = false end
			-- skip forbidden IDs
			if addIt and table.contains(forbiddenIDs, v.GetID()) then addIt = false end

			if addIt then table.insert(filteredList, v)	end
		end
	end
	return filteredList
end


-- filter a given list to only contain adcontracts with the given genre
-- and/or flags
function TaskSchedule:FilterAdContractsByFlagsGenresTargetgroups(contractList, flags, genre, targetgroups, forbiddenIDs)
	if flags == nil then flags = -1 end
	if genre == nil then genre = -1 end
	if targetgroups == nil then targetgroups = -1 end
	local filteredList = {}
	if contractList ~= nil then
		-- add every adcontract suiting the filter
		-- -> not limited or with suiting limit
		for k,v in pairs(contractList) do
			local addIt = true
			--self:LogDebug(" - " .. v.GetTitle() .. "    " .. flags .." ~= " .. v.GetLimitedToProgrammeFlag() .. "    " .. genre .." ~= " .. v.GetLimitedToProgrammeGenre() )
			-- genre and flag limits as the engine checks them (genre 0 is a
			-- real genre, forbidden flags count too); -1 = not filtered
			if addIt and not AIEvaluate.AdAcceptsProgramme(v, genre, flags) then addIt = false end
			-- targetgroups
			if addIt and targetgroups > 0 and (v.GetLimitedToTargetGroup() > 0 and v.IsLimitedToTargetGroup(targetgroups) == 0) then addIt = false end

			-- skip forbidden IDs
			if addIt and table.contains(forbiddenIDs, v.GetID()) then addIt = false end

			if addIt then table.insert(filteredList, v)	end
		end
	end
	return filteredList
end






function TaskSchedule:SortAdContractsByAcuteness(contractList, day, hour, audienceSum)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	-- precache complex weight calculation
	-- else it would get called for each sort-comparison (a-b, a-c, a-d, b-c, c-d...)
	local weights = {}
	for k,v in pairs(contractList) do
		-- sort the list by highest acuteness (takes spots-to-send into consideration)
		-- but also take into consideration the minimum required audience
		if audienceSum ~= nil and tonumber(audienceSum) > 0 then
			weights[ v.GetID() ] = (0.5 + 0.5 * v.GetMinAudience(TVT.ME) / audienceSum) * v.GetAcuteness()
		else
			weights[ v.GetID() ] = math.round(v.GetMinAudience(TVT.ME)/1000) * v.GetAcuteness()
		end
	end

	-- sort by "weight"
	local sortMethod = function(a, b)
		return weights[ a.GetID() ] > weights[ b.GetID() ]
	end
	table.sort(contractList, sortMethod)

	return contractList
end




-- get a list of spots fitting the given requirements
function TaskSchedule:GetFilteredAdContractList(guessedAudience, day, hour, forBroadcastMaterial, onlyBroadcastable)
	if onlyBroadcastable == nil then onlyBroadcastable = true end

	-- convert number to audience-object
	if type(guessedAudience) == "number" then
		guessedAudience = TVT.audiencePredictor.GetAudienceWithPopulation(guessedAudience)
	end

	local fixedDay, fixedHour = FixDayAndHour(day, hour)
	local allContracts = self:GetAllAdContracts()
	local filteredContracts
	-- keep only contracts with open spots
	if onlyBroadcastable then
		filteredContracts = self:FilterAdContractsByBroadcastableState(allContracts, fixedDay, fixedHour)
	end

	-- keep only contracts with suiting genre/flags
	if forBroadcastMaterial and forBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.Programme) == 1 then
		filteredContracts = self:FilterAdContractsByFlagsGenresTargetgroups(filteredContracts, AIEvaluate.ProgrammeFlagsOf(forBroadcastMaterial.licence), AIEvaluate.ProgrammeGenreOf(forBroadcastMaterial.licence))
	end
-- a) just return all allowed contracts
	filteredContracts = FilterAdContractsByMinAudience(filteredContracts, nil, guessedAudience)

-- or b) this does useless stuff - remove?
--[[
	-- keep only contracts with the desired (tolerable) minAudience
	if guessedAudience then
		local allContractsBelow = FilterAdContractsByMinAudience(filteredContracts, 0, guessedAudience)
		local allContractsBelowCount = table.count(allContractsBelow)
		if allContractsBelowCount > 0 then
			filteredContracts = FilterAdContractsByMinAudience(allContractsBelow, guessedAudience.Copy().MultiplyString("0.8"), guessedAudience)

			-- lower accepted minaudience
			if table.count(filteredContracts) == 0 then
				filteredContracts = FilterAdContractsByMinAudience(allContractsBelow, guessedAudience.Copy().MultiplyString("0.6"), guessedAudience)

				if (table.count(filteredContracts) == 0) then
					filteredContracts = FilterAdContractsByMinAudience(allContractsBelow, guessedAudience.Copy().MultiplyString("0.4"), guessedAudience)

					-- fallback to all below
					if (table.count(filteredContracts) == 0) then
						filteredContracts = allContractsBelow
					end
				end
			end
		else
			filteredContracts = {}
		end
	else
		self:LogError("GetFilteredAdContractList without guessedAudience!")
	end
--]]

	return filteredContracts
end




-- method
function TaskSchedule:GetAdvertisementsForBlock(day, hour, guessedAudience)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	local allContracts = self:GetAllAdContracts()
	local filteredContracts

	-- keep all contracts with open spots
	filteredContracts = self:FilterAdContractsByBroadcastableState(allContracts, day, hour)

	-- keep all with less minAudience requirement than guessed
	if table.count(filteredContracts) > 0 then
		local guessedAudienceSum = 0
		if guessedAudience == nil then
			-- fetch the programme aired before the ad
			local previousProgramme = MY.GetProgrammePlan().GetProgramme(fixedDay, fixedHour)
			if previousProgramme == nil then
				guessedAudienceSum = 0
			else
				local previousProgrammeBlock = math.max(1, MY.GetProgrammePlan().GetProgrammeBlock(fixedDay, fixedHour))
				guessedAudience = self.Task:GuessedAudienceForHour(fixedDay, fixedHour, previousProgramme, previousProgrammeBlock)
				guessedAudienceSum = guessedAudience.GetTotalSum()
			end
		end

		filteredContracts = FilterAdContractsByMinAudience(filteredContracts, 0, guessedAudience)
	end

	return filteredContracts
end


-- returns most useable advertisement for the given time
-- method
function TaskSchedule:GetBestAdvertisementForBlock(day, hour, contractsList, forbiddenIDs)
	if contractsList == nil then
		contractsList = self:GetAvailableContractsList(day, hour, false, false, forbiddenIDs)
	end

	-- work on copy
	local weightedList = table.copy(contractsList)
	-- sort
	self:SortAdContractsByAcuteness(weightedList, day, hour)

	return table.first(weightedList)
end



-- returns most promising infomercial for the given time
function TaskSchedule:GetBestInfomercialForBlock(day, hour, forbiddenIDs)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)
	-- fetch all contracts still available at that time
	-- (assume "all planned" to be run successful then - which
	--  means the contract is gone then)
	local infomercialList = self:GetAvailableInfomercialList(fixedDay, fixedHour, forbiddenIDs)

	-- filter too often run Elements
	local filteredInfomercialList = self:FilterInfomercialsByMaxRerunsToday(infomercialList, 2, fixedDay)

	-- unfiltered if there are none
	if (table.count(filteredInfomercialList) == 0) then
		filteredInfomercialList = self:FilterInfomercialsByMaxRerunsToday(infomercialList, -1, fixedDay)
	end

	-- sort the list by highest "PerViewerRevenue * Topicality * attract"
	filteredInfomercialList = self:SortInfomercialsByAttraction(filteredInfomercialList, fixedDay, fixedHour)

	-- return first or "nil" if empty
	return table.first(filteredInfomercialList)
end



-- the own planned programme from TRAILER_TARGET_FIRST_HOUR on within
-- TRAILER_TARGET_HOURS a trailer in the slot is worth most for
-- (AIEvaluate.BestTrailerTarget); slotAudience: expected audience of the
-- trailer's slot. Returns the licence or nil.
function TaskSchedule:ChooseTrailerTarget(day, hour, slotAudience)
	local receivers = TVT.getReceivers()
	if receivers == nil or receivers <= 0 then return nil end
	local quote = (slotAudience or 0) / receivers
	local plan = MY.GetProgrammePlan()
	local targets, seen = {}, {}
	for ahead = 1, AIEvaluate.TRAILER_TARGET_HOURS do
		local d, h = FixDayAndHour(day, hour + ahead)
		if h >= AIEvaluate.TRAILER_TARGET_FIRST_HOUR then
			local material = plan.GetProgramme(d, h)
			if material ~= nil and material.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1
			   and plan.GetProgrammeBlock(d, h) <= 1 then
				local id = material.GetReferenceID()
				local licence = MY.GetProgrammeCollection().GetProgrammeLicence(id)
				if licence ~= nil and not seen[id] then
					seen[id] = true
					local data = licence.GetData()
					local mod = data.GetTrailerMod(TVT.ME, true)
					local audience = (self.predictedAudience and self.predictedAudience[d * 24 + h]) or slotAudience * 3
					table.insert(targets, {
						licence = licence,
						audience = audience,
						airedBefore = data.GetTimesTrailerAiredSinceLastBroadcast(TVT.ME),
						mod = (mod and mod.GetWeightedAverage()) or 0,
						hoursUntil = ahead
					})
				end
			end
		end
	end
	local best = AIEvaluate.BestTrailerTarget(quote, targets, self.moneyPerViewer or 1)
	return best and best.licence
end


-- decision statistics for the benchmark (aiData "decisionStats",
-- counters since the game start)
function TaskSchedule:CountDecision(key, amount)
	local player = getPlayer()
	if player.decisionStats == nil then player.decisionStats = {} end
	player.decisionStats[key] = (player.decisionStats[key] or 0) + (amount or 1)
	local parts = {}
	for k, v in pairs(player.decisionStats) do table.insert(parts, k .. "=" .. math.floor(v)) end
	table.sort(parts)
	if MY and MY.SetAIStringData then MY.SetAIStringData("decisionStats", table.concat(parts, ";")) end
end


--returns a list/table of upcoming programme licences (for choice of trailer)
function TaskSchedule:GetUpcomingProgrammesLicenceList(startHoursBefore, endHoursAfter)
	local currentLicenceList = {}

	if (startHoursBefore == nil) then startHoursBefore = 0 end
	if (endHoursAfter == nil) then endHoursAfter = 12 end

	local dayBegin = TVT.GetDay()
	local hourBegin = getPlayer().hour + startHoursBefore
	local dayEnd = dayBegin
	local hourEnd = getPlayer().hour + endHoursAfter

	dayBegin, hourBegin = FixDayAndHour(dayBegin, hourBegin)
	dayEnd, hourEnd = FixDayAndHour(dayEnd, hourEnd)


	--fetch all upcoming objects, last param = true, so only programmes
	--are returned, no infomercials
	local response = TVT.of_GetBroadcastMaterialInTimeSpan(TVT.Constants.BroadcastMaterialType.PROGRAMME, dayBegin, hourBegin, dayEnd, hourEnd, false, true)
	plannedProgrammes = response.DataArray()

	for i, broadcastMaterial in ipairs(plannedProgrammes) do
		local licence = MY.GetProgrammeCollection().GetProgrammeLicence(broadcastMaterial.GetReferenceID())
		if (licence ~= nil) then
			table.insert(currentLicenceList, licence)
		end
	end

	return currentLicenceList
end




-- helper function: find element in list "l" via function f(v)
function TaskSchedule:GetBroadcastSourceFromTable(referenceID, l)
	for _, v in ipairs(l) do
		if v.GetReferenceID() == referenceID then
			return v
		end
	end
	return nil
end




-- Returns an assumption about potential audience for the given hour and
-- (optional) broadcast
-- without given broadcast, an average quality for the hour is used
function TaskSchedule:GuessedAudienceForHour(day, hour, broadcast, block, guessCurrentHour)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	if (guessCurrentHour == nil) then guessCurrentHour = true; end
	local player = getPlayer()

	--requesting audience for the current broadcast?
	if (guessCurrentHour == false) and (TVT.GetDay() == fixedDay and player.hour == fixedHour and player.minute >= 5) then
		return TVT.GetCurrentProgrammeAudienceResult().Audience
	end

	-- predicted level of the news show for the given time
	--self:GuessedNewsAudienceForHour(day, hour)

	-- opponents: estimated from their past audience (AIEvaluate)
	local guessedAudience = self:PredictAudience(broadcast, nil, fixedDay, fixedHour, block, nil, nil)
	self.lastPredictedAudienceTotal = guessedAudience.GetTotalSum()

--	local globalPercentageByHour = AITools:GetMaxAudiencePercentage(fixedDay, fixedHour)
--	local exclusiveMaxAudience = TVT.getExclusiveMaxAudience()
--	local sharedMaxAudience = MY.getReceivers() - exclusiveMaxAudience
	local riskyness = self:GetGuessedAudienceRiskyness(day, hour, broadcast, block, player)
--	self.log["GuessedAudienceForHour"] = "GUESSED: Hour=" .. hour .. "  Lvl=" .. level .. "  Audience: guess=" .. math.round(guessedAudience.GetTotalSum()) .. "  atTV=".. math.round(MY.getReceivers()*globalPercentageByHour) .. "  avgQ="..avgQuality .. "  statQ="..statQuality1.."/"..statQuality2.."/"..statQuality3.."/"..statQuality4 .. "   riskyness="..riskyness
--	self:LogDebug( self.log["GuessedAudienceForHour"] )

	--modify by the learnt bias of the model, some player specific riskyness
	--about guessing wrong and history stats about how wrong we guessed in the past
	local correction = AIEvaluate.AudienceCorrection(self, fixedHour)
	if AISkill.Uses(player.Skill, "useExperience") then
		correction = correction * AIEvaluate.ExperienceFactor(player.experience, TaskSchedule.GenreOf(broadcast), fixedHour, 1)
	end
	guessedAudience = guessedAudience.MultiplyString(tostring(correction * riskyness))

	return guessedAudience
end


-- Returns an assumption about potential audience for the given hour and
-- (optional) broadcast
-- without given broadcast, an average quality for the hour is used
function TaskSchedule:GuessedNewsAudienceForHour(day, hour, newsBroadcast, guessCurrentHour)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	if (guessCurrentHour == nil) then guessCurrentHour = true; end

	--requesting audience for the current broadcast?
	if (guessCurrentHour == false) and (TVT.GetDay() == fixedDay and getPlayer().hour == fixedHour and getPlayer().minute < 5) then
		return TVT.GetCurrentNewsAudience()
	end

	-- predicted level of the news show for the given time
	local level = AITools:GetAudienceQualityLevel(fixedDay, fixedHour)
	-- average quality of a broadcast with the predicted level
	local avgQuality = AITools:GetAverageBroadcastQualityByLevel(level)

	local qualities = {avgQuality, avgQuality, avgQuality, avgQuality}
	local guessedAudience = self:PredictAudience(broadcast, qualities, fixedDay, fixedHour, 1, nil, nil)

--	local globalPercentageByHour = AITools:GetMaxAudiencePercentage(fixedDay, fixedHour)
--	local exclusiveMaxAudience = TVT.getExclusiveMaxAudience()
--	local sharedMaxAudience = MY.getReceivers() - exclusiveMaxAudience
--	self.log["GuessedAudienceForHour"] = "Hour=" .. hour .. "  Lvl=" .. level .. "  %  guessedAudience=" .. math.round(guessedAudience.GetTotalSum()) .. "  aud=".. math.round(MY.getReceivers()*globalPercentageByHour) .. " (".. math.floor(100*globalPercentageByHour) .."% of max="..MY.getReceivers()..")"
	--self:LogDebug( self.log["GuessedAudienceForHour"] )

	return guessedAudience
end


-- own audience for the broadcast via the engine model (TVT.audiencePredictor)
-- qualities: optional table playerID -> assumed attraction of the
-- opponents; without it they are estimated from their past audience
-- (AIEvaluate.EstimateOpponentStrength) - never from hidden quality
function TaskSchedule:PredictAudience(broadcast, qualities, day, hour, block, previousBroadcastAttraction, previousNewsBroadcastAttraction)
	if broadcast == nil then
		return TVT.audiencePredictor.GetEmptyAudience()
	end

	local opponents
	if qualities ~= nil then
		opponents = {}
		for playerID = 1, 4 do
			if playerID ~= TVT.ME then opponents[playerID] = qualities[playerID] end
		end
	else
		opponents = AIEvaluate.OpponentStrengths(self:GetEvaluationEnv(), hour)
	end
	return self:RunAudiencePrediction(broadcast, day, hour, block, previousBroadcastAttraction, previousNewsBroadcastAttraction, opponents, qualities == nil)
end


-- runs the engine prediction for the own broadcast against opponents with
-- the given strengths (playerID -> average attraction).
-- withOpponentGroups: the strengths are the learnt ones (opponent memory),
-- so with the skill switch useOpponentGroups the opponents get their
-- learnt attraction per target group instead.
-- With the skill switch useNewsSequence the news show of the same hour is
-- the one passed on (as the engine does), the own expected one for hours
-- not over yet, and the sequence effect is part of the prediction.
function TaskSchedule:RunAudiencePrediction(broadcast, day, hour, block, previousBroadcastAttraction, previousNewsBroadcastAttraction, opponents, withOpponentGroups)
	if block == nil then block = 1; end
	-- other tasks (buying, archive) predict before this task ever ran
	if self.Player == nil then self.Player = getPlayer() end

	if self.Player.LastStationMapMarketAnalysis == 0 or TVT.audiencePredictor.GetMarketCount() == 0 then
		TVT.audiencePredictor.RefreshMarkets()
		self.Player.LastStationMapMarketAnalysis = self.Player.WorldTicks
		self:LogDebug("RefreshMarkets() - never analyzed before")
	-- until stationmap tasks are balanced in - we avoid outdated ones
	elseif self.Player.WorldTicks - self.Player.LastStationMapMarketAnalysis > 1000  then
		TVT.audiencePredictor.RefreshMarkets()
		self.Player.LastStationMapMarketAnalysis = self.Player.WorldTicks
		self:LogDebug("RefreshMarkets() - previous analysis too old")
	end

	local skill = self.Player.Skill
	local groupEnv = nil
	if withOpponentGroups and AISkill.Uses(skill, "useOpponentGroups") then groupEnv = self:GetEvaluationEnv() end

	-- the predictor keeps the opponents' attractions: only changed
	-- strengths are set (each costs a string conversion and new engine objects)
	local now = TVT.GetDay() * 24 + TVT.GetDayHour()
	if groupEnv ~= nil and groupStrings.key ~= now then groupStrings = { key = now, byKey = {} } end
	for playerID, strength in pairs(opponents) do
		local key = strength
		local groups = nil
		if groupEnv ~= nil then
			local cacheKey = playerID .. ":" .. hour .. ":" .. strength
			groups = groupStrings.byKey[cacheKey]
			if groups == nil then
				local values = AIEvaluate.OpponentGroupStrengths(groupEnv, playerID, hour)
				groups = false
				if values ~= nil then
					local parts = {}
					for i, value in ipairs(values) do parts[i] = string.format("%.4f", value) end
					groups = table.concat(parts, ",")
				end
				groupStrings.byKey[cacheKey] = groups
			end
			if groups then key = groups else groups = nil end
		end
		if predictorStrengths[playerID] ~= key then
			if groups ~= nil then
				TVT.audiencePredictor.SetTargetGroupAttractionString(playerID, key)
			else
				TVT.audiencePredictor.SetAverageValueAttractionString(playerID, tostring(strength))
			end
			predictorStrengths[playerID] = key
		end
	end

	-- the statistics hold broadcasts up to the current hour (BusinessStats
	-- adds them as they run): slots after it have none, no need to look
	local statistics = self.Player.Stats.BroadcastStatistics
	local now = TVT.GetDay() * 24 + TVT.GetDayHour()
	local function pastAttraction(pastDay, pastHour, broadcastType)
		if pastDay * 24 + pastHour > now then return nil end
		return statistics:GetAttraction(pastDay, pastHour, broadcastType)
	end

	local previousDay, previousHour = FixDayAndHour(day, hour-1)
	if previousBroadcastAttraction == nil then
		previousBroadcastAttraction = pastAttraction(previousDay, previousHour, TVT.Constants.BroadcastMaterialType.PROGRAMME)
	end
	local withSequence = AISkill.Uses(skill, "useNewsSequence")
	if withSequence then
		if previousNewsBroadcastAttraction == nil then
			previousNewsBroadcastAttraction = pastAttraction(day, hour, TVT.Constants.BroadcastMaterialType.NEWSSHOW) or self:ExpectedNewsAttraction()
		end
	elseif previousNewsBroadcastAttraction == nil then
		previousNewsBroadcastAttraction = pastAttraction(previousDay, previousHour, TVT.Constants.BroadcastMaterialType.NEWSSHOW)
		if previousNewsBroadcastAttraction == nil then
			--check for older news show (up to 6 hours) but with less
			--attractivity the older the news is
			for i = 1, 6 do
				local lastNewsDay, lastNewsHour = FixDayAndHour(previousDay, previousHour - i)
				previousNewsBroadcastAttraction = pastAttraction(lastNewsDay, lastNewsHour, TVT.Constants.BroadcastMaterialType.NEWSSHOW)
				if previousNewsBroadcastAttraction ~= nil then
					previousNewsBroadcastAttraction = TVT.CopyBasicAudienceAttraction(previousNewsBroadcastAttraction, 1.0 - i*0.1)
					break
				end
			end
		end
	end

	-- assign our well known basic attraction (this already includes
	-- audience flow assumptions)
	if block > 1 then
		--#547 when passing the actual attraction of a programme for the followup block,
		--the prediction is sometimes off by more than 200%
		previousBroadcastAttraction = nil
	end
	local broadcastAttraction = broadcast.GetAudienceAttraction(hour, block, previousBroadcastAttraction, previousNewsBroadcastAttraction, withSequence, false)
	TVT.audiencePredictor.SetAttraction(TVT.ME, broadcastAttraction)
	-- do the real prediction work
	TVT.audiencePredictor.RunPrediction(day, hour)
	return TVT.audiencePredictor.GetAudience(TVT.ME)
end


-- add the requirement for a (new) specific ad contract
-- - each time the same requirement (level, audience) is requested,
--   its priority increases
-- - as soon as the requirement is fulfilled (new contract signed), it
--   might get placed (if possible)
function TaskSchedule:AddSpotRequisition(broadcastMaterialGUID, guessedAudience, level, day, hour)
	local slotReq = SpotSlotRequisition()
	slotReq.Day = day
	slotReq.Hour = hour
	slotReq.Minute = 55 -- xx:55 adspots start
	slotReq.guessedAudience = guessedAudience
	slotReq.level = level
	slotReq.broadcastMaterialGUID = broadcastMaterialGUID

	-- TODO Ronny: for now it groups by total sum - find a way to group
	--             by the various target groups

	--TODO: req nicht nach Level!? es spielt keine Rolle, ob 80K Zuschauer für 16 oder 20 Uhr
	--gebraucht werden; es besteht die Gefahr, dass 2x 80K-Ads mit überschüssigen Spots geholt werden
	--stattdessen

	local reqToReturn = nil
	local currentTotalSum = guessedAudience.GetTotalSum()

	-- increase priority if guessedAudience/level is requested again
	for k,v in pairs(self.SpotRequisition) do
		-- remove outdated slot requisitions (to avoid multiple reqs
		-- for the same time slot)
		v:RemoveSlotRequisitionByTime(day, hour)
		if (v.Level == level) then

			-- store "lowest" audience to avoid "hard to fulfill
			-- contracts" (lvl5 contract with 100k min requested by
			-- 70k/lvl5 predicted programme)
			-- TODO: what happens to target groups
			--       (a.Total < b.Total but a.children > b.children) ??

			local reqTotalSum = v.GuessedAudience.GetTotalSum()
			--if the difference is too great rather create a new requisition
			local reuseReq = 1 
			if level == 5 then
				local ratio = reqTotalSum / currentTotalSum
				self:LogInfo("check level 5: "..  currentTotalSum .." vs " ..reqTotalSum .." =" ..ratio)
				if ratio < 0.75 or ratio > 1.25 then 
					reuseReq = 0
				end
			end
			if reuseReq == 1 then
				if reqTotalSum > currentTotalSum then
					v.GuessedAudience = guessedAudience
				end
				v.Count = v.Count + 1
				if (v.Priority < 5) then v.Priority = v.Priority + 1 end

				self:LogInfo("Raise demand on spots of level " .. level .. " (Audience: " .. math.floor(currentTotalSum) .. "). Time: " .. day .. "/" .. string.format("%02d", hour) .. ":55  / Spot requisition: count="..v.Count.."  priority="..v.Priority)
				table.insert(v.SlotReqs, slotReq)
				reqToReturn = v
			end
		end
	end

	if reqToReturn ~= nil then return reqToReturn end

	--create a new requisition if above did not find an existing one
	local requisition = SpotRequisition()
	requisition.TaskId = _G["TASK_ADAGENCY"]
	requisition.TaskOwnerId = _G["TASK_SCHEDULE"]
	requisition.Priority = 3
	requisition.Hour = hour
	requisition.Level = level
	requisition.GuessedAudience = guessedAudience
	requisition.Count = 1
	requisition.SlotReqs = {}
	table.insert(requisition.SlotReqs, slotReq)
	table.insert(self.SpotRequisition, requisition)
	getPlayer():AddRequisition(requisition)

	self:LogInfo("Create demand on spots of level " .. level .. " (Audience: " .. math.floor(guessedAudience.GetTotalSum()) .. "). Time: " .. day .. "/" .. string.format("%02d", hour) .. ":55  / Spot requisition: count="..requisition.Count.."  priority="..requisition.Priority)

	return requisition
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobAnalyzeEnvironment"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil

	c.initialMarketRefreshDone = false
end)


function JobAnalyzeEnvironment:typename()
	return "JobAnalyzeEnvironment"
end


function JobAnalyzeEnvironment:Prepare(pParams)
	if not self.initialMarketRefreshDone then
		-- one could do this on each audience calculation but this is a rather
		-- complex function needing  some execution time
		TVT.audiencePredictor.RefreshMarkets()

		self.initialMarketRefreshDone = true
		local player = getPlayer()
		player.LastStationMapMarketAnalysis = player.WorldTicks
	end

end


function JobAnalyzeEnvironment:Tick()
	-- not enough programmes ?
	-- Raise interest for movie distributor to buy start programme
	local Player = getPlayer()

	--refresh stats
	Player.programmeLicencesInArchiveCount = TVT.of_GetProgrammeLicenceCount()

	local totalLicenceCount = Player.programmeLicencesInArchiveCount -- + player.programmeLicencesInSuitcaseCount
	local moviesNeeded = Player.Strategy.startProgrammeAmount - totalLicenceCount
	if moviesNeeded > 0 then
		local mdTask = Player.TaskList[TASK_MOVIEDISTRIBUTOR]
		mdTask.SituationPriority = 10 + moviesNeeded * 4
		self:LogInfo("Startprogramme missing: Raising priority for movie distributor! " .. mdTask.SituationPriority)
	end

	--remove requisitions - create new ones when planning now
	local receivers = 0
	if Player.totalReceivers ~= nil then receivers = Player.totalReceivers end
	for k,v in pairs(self.Task.SpotRequisition) do
		local ratio = 0.03
		if receivers > 0 then ratio = math.floor(v.GuessedAudience.GetTotalSum()) / receivers end
		--self:LogInfo(v.GuessedAudience.GetTotalSum() .." "..ratio)
		if (v.Level > 4) and (Player.hour > 19 or ratio > 0.07) then
			self:LogDebug("removing prime requisitions - new planning")
			Player:RemoveRequisition(v)
		end
		if ratio < 0.003 then
			self:LogDebug("removing low requisitions - new planning")
			Player:RemoveRequisition(v)
		end
	end


--TODO remove creating requisitions; all licences are iterated once more 
--and the condition will almost never hit; enough licences are strategic issue
--[[
	-- only order new programmes if the start programmes are fulfilled already
	if moviesNeeded <= 0 then
		-- not enough "useful" programmes?
		local okTopicalityCount = 0
		local okTopicality = 0.25
		for i=0,TVT.of_getProgrammeLicenceCount()-1 do
			local licence = TVT.of_getProgrammeLicenceAtIndex(i)
			if (licence ~= nil) then
				if licence.GetTopicality() > okTopicality then
					okTopicalityCount = okTopicalityCount + 1
				end
			end
		end

		if okTopicalityCount < 3 then
			self:LogInfo("LOW on good topicality licences ... ordering new ones")

			-- we need money - if needed, use all we have (only keep some money
			-- for news
			-- 0 - 400.000
			local budget = math.min(math.max(0, Player.money - 5000), 400000)

			if budget > 0 then
				-- remove old "topicality count" requisition
				Player.RemoveRequisitionByReason("programmelicences_low_oktopicalitycount")

				-- amount of "good" licences needed
				local neededLicences = 6 - okTopicalityCount

				local requisition = BuyProgrammeLicencesRequisition()
				requisition.TaskId = _G["TASK_MOVIEDISTRIBUTOR"]
				requisition.TaskOwnerId = _G["TASK_SCHEDULE"]
				requisition.Priority = 3 --5
				requisition.reason = "programmelicences_low_oktopicalitycount"

				for i=0, neededLicences-1 do
					--0 - 200.000
					local licenceBudget = math.min(budget, 250000)
					if licenceBudget > 0 then
						local licenceReq = BuySingleProgrammeLicenceRequisition()
						licenceReq.minPrice = 0
						licenceReq.maxPrice = licenceBudget
						--12 hours from now (time is in seconds!)
						licenceReq.lifeTime = tonumber(TVT.GetTimeGoneInSeconds()) + 12 * 3600
						requisition:AddLicenceReq(licenceReq)

						budget = budget - licenceBudget
					end
				end

				--store this to avoid duplicates?
				--table.insert(self.MoviedistributorRequisitions, requisition)
				Player:AddRequisition(requisition)
			end
		end
	end
--]]
	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobPreAnalyzeSchedule"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)


function JobPreAnalyzeSchedule:typename()
	return "JobPreAnalyzeSchedule"
end


function JobPreAnalyzeSchedule:Prepare(pParams)
end


function JobPreAnalyzeSchedule:Tick()
	-- STORE CURRENT SLOTS
	-- only if current-tables are empty/nil (so on start)
	-- MAYBE also do this when 3rd party changed slots?
	--if table.count(self.Task.currentProgrammeSlots) = 0 then
		local day = TVT.GetDay()
		self.Task.currentProgrammeSlots = self.Task:BackupPlan(TVT.Constants.BroadcastMaterialType.PROGRAMME, day)
		self.Task.currentAdSlots = self.Task:BackupPlan(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT, day)
	--end

	for i=0,23 do
		self.Task.changedProgrammeSlots[i] = false
		self.Task.changedAdSlots[i] = false
	end
	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<



--currently disabled as it does nothing
-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobPostAnalyzeSchedule"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil;
end)



function JobPostAnalyzeSchedule:typename()
	return "JobPostAnalyzeSchedule"
end



function JobPostAnalyzeSchedule:Prepare(pParams)
end



function JobPostAnalyzeSchedule:Tick()
	-- handled
	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobFulfillRequisition"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
	c.SpotSlotRequisitions = nil
end)



function JobFulfillRequisition:typename()
	return "JobFulfillRequisition"
end



function JobFulfillRequisition:Prepare(pParams)
	self.Player = getPlayer()
	self.SpotSlotRequisitions = self.Player:GetRequisitionsByTaskId(_G["TASK_SCHEDULE"])
end



function JobFulfillRequisition:Tick()
	local requisitionCount = table.count(self.SpotSlotRequisitions)

	if requisitionCount > 0 then
		local gameDay = TVT.GetDay()
		local gameHour = getPlayer().hour
		local gameMinute = getPlayer().minute
		--check the upcoming advertisements
		--for key, value in pairs(self.SpotSlotRequisitions) do

		-- check up to 2 requisitions per slot
		for i=0, math.min(2, requisitionCount) do
			local value = table.first(self.SpotSlotRequisitions)
			if value ~= nil then
				-- tomorrow OR (today AND (after current hour OR(current hour but no started yet)))
				local timeOK = (value.Day > gameDay or (value.Day == gameDay and (value.Hour > gameHour or (value.Hour == gameHour and gameMinute < 55))))

				if (timeOK and value.ContractId ~= -1) then
					local contract = TVT.of_getAdContractByID(value.ContractId)

					if (contract ~= nil) then
						-- no open spots / all planned before the given hour??
						local plannedSpots = MY.GetProgrammePlan().GetAdvertisementsPlanned(contract, contract.GetDaySigned(), 0, value.Day, value.Hour-1, 1)
						if contract.GetSpotCount() > plannedSpots then
							self:LogInfo("Set advertisement by requisition: " .. value.Day .. "/" .. string.format("%02d", value.Hour) .. ":" .. value.Minute .. "  contract: " .. contract.GetTitle() .. " [" .. contract.GetID() .."]  MinAud: " .. math.floor(contract.GetMinAudience(TVT.ME)) .. "  acuteness: " .. contract.GetAcuteness() .. "  plannedspots=" .. plannedSpots .. " / " ..contract.GetSpotCount() )

							-- TODO: MARK as based on a specific requisition (to keep it!)
							local result = TVT.of_setAdvertisementSlot(contract, value.Day, value.Hour)
							TaskSchedule.ForgetContractEnds()
							if result == TVT.RESULT_OK then
								self.Task:OnChangeAdSlot(nil, value.Day, value.Hour)
							elseif result == TVT.RESULT_WRONGROOM then
								self:LogError("Set advertisement: failed - wrong room.")
							elseif result == TVT.RESULT_FAILED then
								self:LogError("Set advertisement: corresponding contract not found.")
							elseif result == TVT.RESULT_SKIPPED then
								self:LogError("Set advertisement: skipped, already placed at this spot.")
							elseif result == TVT.RESULT_NOTALLOWED then
								self:LogError("Set advertisement: too late / not allowed. planned=" .. value.Day.."/"..value.Hour .."  now=" .. gameDay .. "/" .. string.format("%02d", gameHour) .. ":" .. string.format("%02d", gameHour))
							end
						else
							self:LogInfo("Skip setting advertisement by requisition: " .. value.Day .. "/" .. string.format("%02d", value.Hour) .. ":" .. value.Minute .. "  contract: " .. contract.GetTitle() .. " [" .. contract.GetID() .."] - No spots left.")
						end
					end
				end
				-- completes and removes from the global requisition list
				value:Complete()

				--remove from our cached/prefetched variable too
				table.removeElement(self.SpotSlotRequisitions, value)
			end
		end
	end

	-- do the next during the next tick
	if table.count(self.SpotSlotRequisitions) > 0 then
		return
	end

	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobAdSchedule"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
	c.plannedHours = 0
	--how many times should we retry to optimize and fill empty slots
	c.planRunsLeft = 5
	c.planRuns = 5
	c.hoursToPlan = 0 -- must be set when initialized
end)



function JobAdSchedule:typename()
	return "JobAdSchedule"
end



function JobAdSchedule:Prepare(pParams)
	self.plannedHours = 0
	-- slot -> assigned contract (false: none) and the audience guesses of
	-- the window (assignment mode, worked out on the first tick)
	self.assigned = nil
	self.guessed = nil
	--up to 5 planning tries
	self.planRunsLeft = self.planRuns

	-- increase max ticks
	-- optimization takes a while ...
	self.Task.MaxTicks = 16 + self.Task.MaxTicks
end



function JobAdSchedule:OnStop(pParams)
	-- HANDLE ALL CHANGED SLOTS
--[[
	local day = TVT.GetDay()
	local newAdSlots = self.Task:BackupPlan(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT, day)

	--iterating with "ipairs" means to skip "nil" values!
	--for index, newMaterial in ipairs(newAdSlots) do
	--we know store 0-23 so iterate like this
    for index=0, 23 do
		local oldMaterial = self.Task.currentAdSlots[index]
		local newMaterial = newAdSlots[index]
		if ((newMaterial ~= nil) ~= (oldMaterial ~= nil)) or (newMaterial and oldMaterial and newMaterial.GetGUID() ~= oldMaterial.GetGUID()) then
			self.Task.OnUpdateAdSlot(day, index, newMaterial, oldMaterial)
			self.Task.changedAdSlots[index] = true
		end
	end
	-- STORE NEW SLOTS
	self.Task.currentAdSlots = newAdSlots
]]--
end



function JobAdSchedule:Tick()
	--self:LogDebug("JobAdSchedule:Tick()  Time: " .. getPlayer().hour..":"..getPlayer().minute)
	local currentDay = TVT.GetDay()
	local currentHour = getPlayer().hour
	local planSlots = 3
	-- only broadcast hours (classic mode: evening window) are planned
	local planHours = math.min(self.hoursToPlan, GetEveningSlotCount())
	local broadcastSlots = GetUpcomingBroadcastSlots(currentDay, currentHour, planHours)
--TODO plan advertisement less far
--	if self.planRunsLeft > 0 then
		-- Add planRunsLeft checks

		if self.plannedHours == 0 and self.assigned == nil and getPlayer().Skill ~= nil and getPlayer().Skill.useAdAssignment then
			self:AssignContracts(broadcastSlots, planHours, currentHour)
		end

		if self.plannedHours < planHours then
			for i=1, planSlots do
				local slot = broadcastSlots[self.plannedHours + 1]

				-- skip current hour if ad already started
				if slot == nil or (slot.hour == currentHour and getPlayer().minute >= 55) then
					--
				else
					if TVT.of_IsModifyableProgrammePlanSlot(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT, slot.day, slot.hour) == TVT.RESULT_OK then
						local fixedDay, fixedHour = FixDayAndHour(slot.day, slot.hour)
						local guess = self.guessed and self.guessed[fixedDay * 24 + fixedHour]
						if guess ~= nil then
							self:HandleSlot(slot.day, slot.hour, guess.audience, guess.predicted)
						else
							self:HandleSlot(slot.day, slot.hour)
						end
					end
				end

				--move on to next hour
				self.plannedHours = self.plannedHours + 1
			end
		end

		if self.plannedHours < planHours then
			--finished current tick
			return
		end
--	end
	self.Status = JOB_STATUS_DONE
end




-- Assignment mode: guesses the audience of every modifiable ad slot of
-- the window once and assigns the open spots of the own contracts to them
-- (AIEvaluate.AssignContracts: must-send first, then by value density)
function JobAdSchedule:AssignContracts(broadcastSlots, planHours, currentHour)
	local player = getPlayer()
	local plan = MY.GetProgrammePlan()
	self.assigned = {}
	self.guessed = {}
	local slots = {}
	for i = 1, planHours do
		local slot = broadcastSlots[i]
		if slot ~= nil and not (slot.hour == currentHour and player.minute >= 55)
		   and TVT.of_IsModifyableProgrammePlanSlot(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT, slot.day, slot.hour) == TVT.RESULT_OK then
			local fixedDay, fixedHour = FixDayAndHour(slot.day, slot.hour)
			local programme = plan.GetProgramme(fixedDay, fixedHour)
			local block = math.max(1, plan.GetProgrammeBlock(fixedDay, fixedHour))
			self.Task.lastPredictedAudienceTotal = nil
			local audience = self.Task:GuessedAudienceForHour(fixedDay, fixedHour, programme, block, false)
			local key = fixedDay * 24 + fixedHour
			self.guessed[key] = { audience = audience, predicted = self.Task.lastPredictedAudienceTotal }
			local entry = { day = fixedDay, hour = fixedHour, key = key }
			if programme ~= nil and programme.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1 and programme.licence ~= nil then
				entry.genre = AIEvaluate.ProgrammeGenreOf(programme.licence)
				entry.flags = AIEvaluate.ProgrammeFlagsOf(programme.licence)
			end
			local known = {}
			entry.audienceFor = function(targetGroup)
				targetGroup = targetGroup or 0
				local value = known[targetGroup]
				if value == nil then
					if targetGroup <= 0 then value = audience.GetTotalSum() else value = audience.GetTotalValue(targetGroup) end
					known[targetGroup] = value
				end
				return value
			end
			table.insert(slots, entry)
		end
	end
	if #slots == 0 then return end

	local first = slots[1]
	local contracts = {}
	for _, contract in ipairs(self.Task:GetAllAdContracts()) do
		-- spots still to place from the window on (sent and planned before count)
		-- (hour -1 would not mean "the day before": fix day and hour first)
		local beforeDay, beforeHour = FixDayAndHour(first.day, first.hour - 1)
		local before = 0
		if beforeDay >= contract.GetDaySigned() then
			before = plan.GetAdvertisementsPlanned(contract, contract.GetDaySigned(), 0, beforeDay, beforeHour, 1)
		end
		local open = contract.GetSpotCount() - before
		-- an infomercial of the contract planned ahead: completing the
		-- contract before it would make the engine remove it (outage),
		-- so one spot stays open
		if open > 0 and self.Task:HasPlannedInfomercial(contract) then open = open - 1 end
		if open > 0 then
			local spotCount = math.max(1, contract.GetSpotCount())
			table.insert(contracts, {
				contract = contract,
				spots = open,
				profitPerSpot = contract.GetProfit(TVT.ME) / spotCount,
				minAudience = contract.GetMinAudience(TVT.ME),
				targetGroup = contract.GetLimitedToTargetGroup(),
				mustSend = contract.GetDaysLeft(-1) <= 0,
				acuteness = contract.GetAcuteness(),
				fits = function(i)
					local s = slots[i]
					if contract.GetDaysLeft(TVT.Rules.GetEveningDay(s.day, s.hour)) < 0 then return false end
					return AIEvaluate.ContractFitsSlot(contract, s)
				end
			})
		end
	end

	local assignment = AIEvaluate.AssignContracts({ me = TVT.ME }, contracts, slots, player.Skill)
	local assignedCount = 0
	for i, s in ipairs(slots) do
		local entry = assignment[i]
		if entry ~= nil then
			self.assigned[s.key] = entry.contract
			assignedCount = assignedCount + 1
		else
			self.assigned[s.key] = false
		end
	end
	self:LogInfo("ad assignment: " .. assignedCount .. " of " .. #slots .. " slots, " .. #contracts .. " contracts with open spots")
end


function JobAdSchedule:HandleSlot(day, hour, guessedAudience, predictedTotal)
	-- as soon as a new programme/infomercial was set...
	-- check if new requisition of ad contracts are required

	local index = hour % 24
	if self.Task.changedProgrammeSlots[index] == true then
		local guessed = guessedAudience ~= nil
		local result = self:CheckSlot(day, hour, guessedAudience)
		guessedAudience = result["guessedAudience"]
		-- CheckSlot guessed it: its model prediction is the last one
		if not guessed then predictedTotal = self.Task.lastPredictedAudienceTotal end
	end

	-- fill with new / better ad or trailer
	self:FillSlot(day, hour, guessedAudience, predictedTotal)
end



-- check an ad slot if there are enough adcontracts available
-- if not it adds a new requisition to sign an according contract
function JobAdSchedule:CheckSlot(day, hour, guessedAudience)
	fixedDay, fixedHour = FixDayAndHour(day, hour)
	--local currentAd = MY.GetProgrammePlan().GetAdvertisement(fixedDay, fixedHour)
	local currentProgramme = MY.GetProgrammePlan().GetProgramme(fixedDay, fixedHour)
	local addedSpotRequisition = nil
	self:LogDebug("CheckSlot: " .. (fixedDay - TVT.GetStartDay()) .."/" .. string.format("%02d", fixedHour))
	if guessedAudience == nil then
		local previousProgrammeBlock = math.max(1, MY.GetProgrammePlan().GetProgrammeBlock(fixedDay, fixedHour))
		guessedAudience = self.Task:GuessedAudienceForHour(fixedDay, fixedHour, currentProgramme, previousProgrammeBlock, false)
	end
	local guessedAudienceSum = guessedAudience.GetTotalSum()


	local allContracts = self.Task:GetAllAdContracts()
	local filteredContracts = {}
	local addRequisition = true

	--TODO completely ignore if audience is below lowAudience threshold

	-- keep only contracts with open spots
	if table.count(allContracts) > 0 then
		if onlyBroadcastable then
			filteredContracts = self.Task:FilterAdContractsByBroadcastableState(allContracts, fixedDay, fixedHour)
		else
			filteredContracts = allContracts --reference!
		end

		-- keep only contracts with suiting genre/flags
		if table.count(filteredContracts) > 0 then
			if currentProgramme and currentProgramme.isType(TVT.Constants.BroadcastMaterialType.Programme) == 1 then
				filteredContracts = self.Task:FilterAdContractsByFlagsGenresTargetgroups(filteredContracts, AIEvaluate.ProgrammeFlagsOf(currentProgramme.licence), AIEvaluate.ProgrammeGenreOf(currentProgramme.licence))
			end
			self:LogTrace("  with suiting genre/flags: " .. table.count(filteredContracts))

			if table.count(filteredContracts) > 0 then
				local threshold = "0.5"
				local minSpots = 1
				local player = getPlayer()
				if hour > 18 and (player.blocksCount > 48 or player.maxTopicalityBlocksCount > 8) then
					threshold = "0.65"
				elseif hour > 21 then
					--TODO more spots only if player coverage is low enough?
					if player.blocksCount > 72 and player.maxTopicalityBlocksCount > 8 then
						--threshold = "0.5"
						minSpots = 2
					end
				end
				-- keep only contracts with a minimum tolerable minaudience
				filteredContracts = FilterAdContractsByMinAudience(filteredContracts, guessedAudience.Copy().MultiplyString(threshold), guessedAudience)
				self:LogDebug("  all contracts between 0.5 - 1.0 *minAudience: " .. table.count(filteredContracts))

				-- only add a requisition if we do not have some older
				-- but "lower" ads available
				if table.count(filteredContracts) > 0 then
					--TODO make null safer
					local spotCount = 0
					for key, contract in pairs(filteredContracts) do
						spotCount = spotCount + contract.GetSpotsToSend() --TODO? -contract.GetSpotsPlanned()
					end
					if spotCount > minSpots then
						self:LogTrace("    more than one spot to send no requisition created")
						addRequisition = false
					end
				end
			end
		end
	end

	if addRequisition then
		local requisitionLevel = AITools:GetAudienceQualityLevel(fixedDay, fixedHour)
		addedSpotRequisition = self.Task:AddSpotRequisition(TVT.GetBroadcastMaterialGUIDInProgrammePlan("", -1, -1), guessedAudience, requisitionLevel, fixedDay, fixedHour)
	end

	return {["guessedAudience"]=guessedAudience, ["addedSpotRequisition"]=addedSpotRequisition}
end



-- guessedAudience: optional; predictedTotal: the model prediction behind
-- a given guessedAudience (for the accuracy statistics)
function JobAdSchedule:FillSlot(day, hour, guessedAudience, predictedTotal)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	-- replace ads with trailers if ads have to high requirements
	-- also replace ads with better performing ones

	--rate of "ad-MinAudience / guessedAudience". Ads below get replaced
	--with trailers
	local replaceBadAdsWithTrailerRatePrimeTime = 0.05
	local replaceBadAdsWithTrailerRateDay = 0.10
	local replaceBadAdsWithTrailerRateNight = 0.25

	-- do not send more than X trailers a day
	-- if reaching that limit, keep sending "low requirement" ad spots
	local totalTrailerCount = self.Task:GetTrailerCount(fixedDay)
	local totalTrailerMax = 6
	local placedTrailerCount = 0



	-- increase trailer rate during night
	local replaceBadAdsWithTrailerRate = replaceBadAdsWithTrailerRateDay
	if (fixedHour >= 1 and fixedHour <= 7) then
		replaceBadAdsWithTrailerRate = replaceBadAdsWithTrailerRateNight
	elseif (fixedHour >= 19 and fixedHour <= 23) then
		replaceBadAdsWithTrailerRate = replaceBadAdsWithTrailerRatePrimeTime
	end
	-- without programme, we cannot send trailers
	-- TODO: limit to broadcastable licences...
	if TVT.of_getProgrammeLicenceCount() <= 1 then replaceBadAdsWithTrailerRate = 0 end

	local myProgrammePlan = MY.GetProgrammePlan()
	local chosenBroadcastSource = nil
	local chosenBroadcastLog = ""
	local currentBroadcastMaterial = myProgrammePlan.GetAdvertisement(fixedDay, fixedHour)
	local currentAdFails = false
	local sendTrailer = false
	local sendTrailerReason = ""
	local sendAd = true
	-- the new ad contract to send (if chosen to do so)
	local newAdContract = nil

	local previousProgramme = myProgrammePlan.GetProgramme(fixedDay, fixedHour)
	local previousProgrammeBlock = math.max(1, myProgrammePlan.GetProgrammeBlock(fixedDay, fixedHour))
	if guessedAudience == nil then
		guessedAudience = self.Task:GuessedAudienceForHour(fixedDay, fixedHour, previousProgramme, previousProgrammeBlock, false)
		predictedTotal = self.Task.lastPredictedAudienceTotal
	end
	local guessedAudienceSum = guessedAudience.GetTotalSum()

--	self:LogDebug("Fill ad slot " .. (fixedDay - TVT.GetStartDay()) .. "/" .. string.format("%02d", fixedHour) .. ":55. guessedAudienceSum=" .. math.floor(guessedAudienceSum))

	-- add for debug screen - do not overwrite, if it is not a guessed but the real audience
	if fixedHour ~= getPlayer().hour then
		self.Task.guessedAudienceHour[fixedHour] = guessedAudience
		MY.SetAIData("guessedaudience_" .. fixedDay .."_".. fixedHour, guessedAudience)
		-- for the prediction accuracy statistics (model value without riskyness)
		if previousProgramme ~= nil and predictedTotal ~= nil then
			self.Task:StorePrediction(fixedDay, fixedHour, predictedTotal, guessedAudience, TaskSchedule.GenreOf(previousProgramme))
		end
	end

	-- send a trailer:
	-- ===============
	-- (to avoid outages ... later stages might set an advertisement
	--  instead)
	-- a) outage / no ad
	-- b) not satisfiable advertisement
	-- c) replace existing trailer with better one


	-- a)
	-------------
	-- send trailer: if nothing is send
	-- ignore trailer limit here
	if (currentBroadcastMaterial == nil) then
		sendTrailerReason = "no ad"
		sendTrailer = true

	-- b)
	-------------
	-- send trailer: if a planned advertisement is not satisfiable
	-- take care of trailer limit!
	elseif (currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1) then
		local adContract = TVT.of_getAdContractByID( currentBroadcastMaterial.GetReferenceID() )
		if (previousProgramme ~= nil and adContract ~= nil) then
			local guessedAudienceValue = guessedAudience.GetTotalValue(adContract.GetLimitedToTargetGroup())
			if guessedAudienceValue < adContract.GetMinAudience(TVT.ME) then
--self:LogDebug("   current ad: " .. adContract.GetTitle() .. "   audValue=" .. guessedAudienceValue .. "   tg="..adContract.GetLimitedToTargetGroup())
				if totalTrailerCount < totalTrailerMax then
					sendTrailerReason = "unsatisfiable ad (guessedAud "..math.floor(guessedAudienceValue) .. "  <  minAud " .. adContract.GetMinAudience(TVT.ME) .. ")"
					sendTrailer = true
				end
				currentAdFails = true
			end
		end


	-- c)
	-------------
	-- send trailer: if there is a better one available?
	-- ignore trailer limit here (replacing trailer with trailer)
	elseif (currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1) then
		local upcomingProgrammesLicences = self.Task:GetUpcomingProgrammesLicenceList()
		local licenceID = currentBroadcastMaterial.GetReferenceID()
		-- is the trailer of the past?
		if (not self.Task:GetBroadcastSourceFromTable(licenceID, upcomingProgrammesLicences)) then
			-- is there something planned in the future?
			if (table.count(upcomingProgrammesLicences) > 0) then
				sendTrailerReason = "better trailer (of upcoming programme)"
				sendTrailer = true
			end
		end
	end


	-- find better suiting ad
	-- ======================
	-- factor defines when to show an ad or an trailer
	local minAudienceFactor = 0.3
	-- during afternoon/evening prefer ads (lower ad requirements)
	if fixedHour >= 14 and fixedHour < 24 then minAudienceFactor = 0.15 end
	-- during primetime, send ad at up to all cost?
	if fixedHour >= 19 and fixedHour <= 23 then minAudienceFactor = 0.05 end
	-- if we do not have any programme, allow every audience factor...
	if TVT.of_getProgrammeLicenceCount() <= 1 then minAudienceFactor = 0 end

	-- assignment mode (AIEvaluate.AssignContracts at the start of the job):
	-- the slot gets its assigned contract; a slot without one is handled
	-- as before (best fitting ad or trailer)
	local assigned = self.assigned and self.assigned[fixedDay * 24 + fixedHour]
	if assigned then
		local currentAdID = nil
		if currentBroadcastMaterial ~= nil and currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1 then
			currentAdID = currentBroadcastMaterial.GetReferenceID()
		end
		sendTrailer = false
		if currentAdID ~= assigned.GetID() then
			chosenBroadcastSource = assigned
			chosenBroadcastLog = "Set ad (assigned): " .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":55  " .. assigned.GetTitle() .. " [" .. assigned.GetID() .."]  MinAud=" .. assigned.GetMinAudience(TVT.ME)
		end
	else
		local betterAdContractList = self.Task:GetFilteredAdContractList(guessedAudience, fixedDay, fixedHour, previousProgramme, true)
		if (table.count(betterAdContractList) > 0) then
			local oldAdContract
			local oldMinAudience = 0
			local oldMinAudienceTargetGroup = -1
			-- sending an ad on the current slot?
			if (currentBroadcastMaterial ~= nil and currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1) then
				oldAdContract = TVT.of_getAdContractByID( currentBroadcastMaterial.GetReferenceID() )
				if (oldAdContract ~= nil) then
					oldMinAudience = oldAdContract.GetMinAudience(TVT.ME)
					oldMinAudienceTargetGroup = oldAdContract.GetLimitedToTargetGroup()
				end
			end

			-- fetch best fitting spot (most emerging one)
			newAdContract = self.Task:GetBestAdvertisementForBlock(fixedDay, fixedHour, betterAdContractList, forbiddenIDs)
			local oldAudienceCoverage = 1.0
			local newAudienceCoverage = 1.0 --a 0-guessedAudience is always covered by 100%
			if oldAdContract == nil then oldAudienceCoverage = 0 end

			if guessedAudienceSum > 0 then
				oldAudienceCoverage = oldMinAudience / guessedAudience.GetTotalValue(oldMinAudienceTargetGroup)
				--if the old ad would not get satisfied, it does not cover anything
				if oldAudienceCoverage > 1 then oldAudienceCoverage = -1 end

				if newAdContract ~= nil then
					newAudienceCoverage = newAdContract.GetMinAudience(TVT.ME) / guessedAudience.GetTotalValue(newAdContract.GetLimitedToTargetGroup())
				end
			end
			-- if the ad will fail then it does not cover anything
			if currentAdFails then oldAudienceCoverage = 0 end

			local audienceCoverageIncrease = newAudienceCoverage - oldAudienceCoverage

			-- if new spot only covers <x% of guessed Audience, do not place
			-- an ad, better place a trailer
			-- replace "minAudience=0"-spots with trailers!
			if (newAudienceCoverage > replaceBadAdsWithTrailerRate) then
				-- only different spots - and when audience requirement is at better or it should be finished today
				if (newAdContract ~= oldAdContract and (audienceCoverageIncrease > 0 or newAdContract.GetDaysLeft(-1) == 0)) then
					chosenBroadcastSource = newAdContract
					if currentAdFails then
						chosenBroadcastLog = "Set ad (avoid failing ad): " .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":55  " .. newAdContract.GetTitle() .. " [" .. newAdContract.GetID() .."]  MinAud=" .. newAdContract.GetMinAudience(TVT.ME) .. " (old=" .. oldMinAudience .. ")  guessedAud="..math.floor(guessedAudience.GetTotalValue(newAdContract.GetLimitedToTargetGroup()))
					else
						chosenBroadcastLog = "Set ad (optimized): " .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":55  " .. newAdContract.GetTitle() .. " [" .. newAdContract.GetID() .."]  MinAud=" .. newAdContract.GetMinAudience(TVT.ME) .. " (old=" .. oldMinAudience .. ")  guessedAud="..math.floor(guessedAudience.GetTotalValue(newAdContract.GetLimitedToTargetGroup()))
					end
					sendTrailer = false
				end
			else
				-- only place a trailer, if previous is an advertisement
				-- take care of trailer limit here
				if (oldAdContract ~= nil and totalTrailerCount < totalTrailerMax) then
					sendTrailerReason = "new ad below ReplaceWithTrailerRate"
					sendTrailer = true
				end
			end


			-- avoid keeping an failing ad
			if currentAdFails and chosenBroadcastSource == nil and newAdContract then
				sendAd = false
				sendTrailer = false
				chosenBroadcastSource = newAdContract
				chosenBroadcastLog = "Set ad (avoid failing ad): " .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":55  " .. newAdContract.GetTitle() .. " [" .. newAdContract.GetID() .."]  MinAud=" .. newAdContract.GetMinAudience(TVT.ME) .. " (old=" .. oldMinAudience .. ")  guessedAud="..math.floor(guessedAudience.GetTotalValue(newAdContract.GetLimitedToTargetGroup()))
			-- nothing chosen but having an old one?
			elseif (chosenBroadcastSource == nil and oldAdContract ~= nil) then
				sendAd = false
				sendTrailer = false
				chosenBroadcastSource = oldAdContract
				chosenBroadcastLog = "Set ad (keep old): " .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":55  " .. oldAdContract.GetTitle() .. " [" .. oldAdContract.GetID() .."]  MinAud=" .. oldAdContract.GetMinAudience(TVT.ME) .. " (old=" .. oldMinAudience .. ")  guessedAud="..math.floor(guessedAudience.GetTotalValue(oldAdContract.GetLimitedToTargetGroup()))
			end
		end
	end


	-- avoid outage and set to send a trailer in all cases
	if (chosenBroadcastSource == nil and currentBroadcastMaterial == nil and sendTrailer ~= true) then
		sendTrailer = true
		sendTrailerReason = "avoid outage"
	end


	-- send a trailer
	-- ==============
	if (sendTrailer == true) then
		local upcomingProgrammesLicences = self.Task:GetUpcomingProgrammesLicenceList()

		local oldTrailer
		if (currentBroadcastMaterial ~= nil and currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1) then
			oldTrailer = TVT.of_getProgrammeLicenceByID( currentBroadcastMaterial.GetReferenceID() )
		end

		-- old trailer no longer promoting upcoming programme?
		local reuseOldTrailer = false
		if (oldTrailer ~= nil) then
			reuseOldTrailer = true
			--not in the upcoming list?
			if (self.Task:GetBroadcastSourceFromTable(oldTrailer.GetID(), upcomingProgrammesLicences) ~= nil) then
				reuseOldTrailer = false
			end
		end

		if (reuseOldTrailer == false) then
			-- look for upcoming programmes
			if (table.count(upcomingProgrammesLicences) == 0) then
				-- nothing found: use a random one (if possible)
				if TVT.of_getProgrammeLicenceCount() > 0 then
					local choosenLicence = TVT.of_getProgrammeLicenceAtIndex( math.random(0, TVT.of_getProgrammeLicenceCount()-1) )
					if choosenLicence.IsNewBroadcastPossible() > 0 then
						upcomingProgrammesLicences = { choosenLicence }
					end
				end
			end

			-- trailer plan: promote the own prime-time film it is worth most for
			local planned = nil
			if AISkill.Uses(getPlayer().Skill, "useTrailerPlan") then
				planned = self.Task:ChooseTrailerTarget(fixedDay, fixedHour, guessedAudienceSum)
			end
			if planned ~= nil then
				chosenBroadcastSource = planned
				chosenBroadcastLog = "Set trailer (plan): " .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":55  " .. planned.GetTitle() .. "  Reason: " .. sendTrailerReason
				self.Task:CountDecision("trailerPlan")
			elseif (table.count(upcomingProgrammesLicences) > 0) then
				local choosenLicence = upcomingProgrammesLicences[ math.random( #upcomingProgrammesLicences ) ]
				if (choosenLicence ~= nil) then
					chosenBroadcastSource = choosenLicence
					chosenBroadcastLog = "Set trailer: " .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":55  " .. choosenLicence.GetTitle() .. "  Reason: " .. sendTrailerReason
				end
			end
		else
			-- reuse the old trailer
			if (reuseOldTrailer) then
				sendAd = false
				sendTrailer = false
				chosenBroadcastSource = oldTrailer
				--self:LogDebug("Belasse alten Trailer: " .. fixedDay .. "/" ..fixedHour .. ":55  " .. oldTrailer.GetTitle())
			end
		end
	end


	-- avoid outage
	-- ============
	-- send a random ad spot if nothing else is available
	if (chosenBroadcastSource == nil and currentBroadcastMaterial == nil) then
		if TVT.of_getAdContractCount() > 0 then
			chosenBroadcastSource = TVT.of_getAdContractAtIndex( math.random(0, TVT.of_getAdContractCount()-1) )
			chosenBroadcastLog = "Set ad (no alternative): " .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":55  " .. chosenBroadcastSource.GetTitle() .. " [" ..chosenBroadcastSource.GetID() .."]  MinAud: " .. chosenBroadcastSource.GetMinAudience(TVT.ME)
		end
	end


	-- set new material
	-- ================
	if (chosenBroadcastSource ~= nil) then
		local result = TVT.of_setAdvertisementSlot(chosenBroadcastSource, fixedDay, fixedHour)
		TaskSchedule.ForgetContractEnds()
		if (result == TVT.RESULT_OK) then
			--self:LogDebug(chosenBroadcastLog)

			self.Task:OnChangeAdSlot(nil, fixedDay, fixedHour)
			-- slot state is fine again
			self.Task.adSlotsState[fixedHour] = ADSLOTSTATE_OK
		end
	end
	--self:LogTrace("JobSchedule:PlanAdForBlock(day="..day..", hour="..hour..") done." )
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobProgrammeSchedule"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
	c.plannedHours = 0
	--how many times should we retry to optimize and fill empty slots
	c.planRunsLeft = 5
	c.planRuns = 5
	c.hoursToPlan = 0 -- must be set when initialized
end)



function JobProgrammeSchedule:typename()
	return "JobProgrammeSchedule"
end



function JobProgrammeSchedule:Prepare(pParams)
	self.plannedHours = 0
	-- rebuilt on first use (GetUpcomingLicenceIDs)
	self.upcomingLicenceIDs = nil
	--up to 5 planning tries
	self.planRunsLeft = self.planRuns
	self.Task:GetAllProgrammeLicences({})
	if getPlayer().blocksCount == 0 then
		self.planRunsLeft = 0
		self:LogDebug("no planning - nothing to broadcast")
	end

	-- increase max ticks
	-- optimization takes a while ...
	self.Task.MaxTicks = 36 + self.Task.MaxTicks
end


--TODO backup also with lua objects?
function JobProgrammeSchedule:OnStop(pParams)
	-- HANDLE ALL CHANGED SLOTS
	local day = TVT.GetDay()
	local newProgrammeSlots = self.Task:BackupPlan(TVT.Constants.BroadcastMaterialType.PROGRAMME, day)

	--iterating with "ipairs" means to skip "nil" values!
	--for index, newMaterial in ipairs(newProgrammeSlots) do
	--we know store 0-23 so iterate like this
    for index=0, 23 do
		local oldMaterial = self.Task.currentProgrammeSlots[index]
		local newMaterial = newProgrammeSlots[index]
		local oldText = "-/-"
		local newText = "-/-"
		if oldMaterial then oldText = oldMaterial.GetTitle() end
		if newMaterial then newText = newMaterial.GetTitle() end
		if ((newMaterial ~= nil) ~= (oldMaterial ~= nil)) or (newMaterial and oldMaterial and newMaterial.GetGUID() ~= oldMaterial.GetGUID()) then
			self.Task.OnUpdateProgrammeSlot(day, index, newMaterial, oldMaterial)
			self.Task.changedProgrammeSlots[index] = true
		end
	end

	-- STORE NEW SLOTS
	self.Task.currentProgrammeSlots = newProgrammeSlots
end



function JobProgrammeSchedule:Tick()
	--self:LogDebug("JobProgrammeSchedule:Tick()  Time: " .. getPlayer().hour ..":"..getPlayer().minute .. "   Max Ticks ".. self.Task.MaxTicks .."  TickTime: " .. string.format("%.4f", 1000 * self.TicksTotalTime) .."ms.")

	--plan/optimize existing schedule
	--==========================
	local currentDay = TVT.GetDay()
	local player = getPlayer()
	local currentHour = player.hour

	local planSlots = 3
	-- only broadcast hours (classic mode: evening window) are planned
	local planHours = math.min(self.hoursToPlan, GetEveningSlotCount())
	local broadcastSlots = GetUpcomingBroadcastSlots(currentDay, currentHour, planHours)

	--programmes
	--==========
	if self.planRunsLeft > 0 then
		-- plan/optimize up to x slots per tick
		for i=1, planSlots do
			if self.plannedHours < planHours then
				local slot = broadcastSlots[self.plannedHours + 1]
				local fixedDay, fixedHour = slot.day, slot.hour

				-- skip current hour if already started or about to start
				if fixedHour == currentHour and player.minute >= 4 then
					--
				-- skip if we cannot change this slot
				elseif TVT.of_IsModifyableProgrammePlanSlot(TVT.Constants.BroadcastMaterialType.PROGRAMME, fixedDay, fixedHour) ~= TVT.RESULT_OK then
					--TODO do not skip blocks; the (long) programme may have started much earlier
					--to many blocks skipped causing outage in the next block
					--determine with MY.GetProgrammePlan().GetProgrammeBlock(fixedDay, fixedHour) ?
					--self:LogDebug(" skip nonmodifyable: " .. fixedDay .. "/" .. fixedHour)
					--[[
					local response = TVT.of_getProgrammeSlot(fixedDay, fixedHour)
					if (response.result == TVT.RESULT_OK) then
						-- skip other still occupied slots
						self.plannedHours = self.plannedHours + (response.data.GetBlocks(2)-1)
					end
					--]]
				else
					local adjustedBlocks = self:FillSlot(fixedDay, fixedHour)
					-- skip already adjusted blocks
					if adjustedBlocks > 1 then
						self.plannedHours = self.plannedHours + (adjustedBlocks-1)
					end
				end

				--move on to next hour
				self.plannedHours = self.plannedHours + 1
			end
		end

		-- planned/optimized all - check if we need to run it again due to outages
		if self.plannedHours >= planHours then
			-- still outages left? repeat process, if possible
			if self.plannedHours > 0 then
				local usedSlotsCount
				if IsClassicMode() then
					-- slots outside the broadcast window are no outages
					usedSlotsCount = 0
					local myProgrammePlan = MY.GetProgrammePlan()
					for _, slot in ipairs(broadcastSlots) do
						if myProgrammePlan.GetProgramme(slot.day, slot.hour) ~= nil then
							usedSlotsCount = usedSlotsCount + 1
						end
					end
				else
					usedSlotsCount = self.Task:GetBroadcastTypeCount(TVT.Constants.BroadcastMaterialType.PROGRAMME, nil, currentDay, currentHour, planHours)
				end

				-- finished, no empty slot left
				if usedSlotsCount >= planHours then
					self:LogTrace("JobProgrammeSchedule:Tick(): FINISHED: no outage slots.")
					self.planRunsLeft = 0
				else
					self:LogDebug("JobProgrammeSchedule:Tick(): NOT all slots used: " .. usedSlotsCount .."/" .. planHours .. ".")
				end
			end

			-- start all over - do not check where the outage was, just run again
			if self.planRunsLeft > 0 then
				self.planRunsLeft = self.planRunsLeft - 1
				self.plannedHours = 0
				self.Task.MaxTicks = self.Task.MaxTicks + planHours
			end
		end
		if self.planRunsLeft > 0 then
			--finished current tick
			return
		end
	end

	--done
	--====
	self.Status = JOB_STATUS_DONE
end




-- set of licence IDs planned for the next 24 hours (plain numbers only,
-- the job is saved with the task); kept up to date while planning
function JobProgrammeSchedule:GetUpcomingLicenceIDs()
	if self.upcomingLicenceIDs == nil then
		self.upcomingLicenceIDs = {}
		for _, licence in ipairs(self.Task:GetUpcomingProgrammesLicenceList(0, 24)) do
			self.upcomingLicenceIDs[licence.GetID()] = true
		end
	end
	return self.upcomingLicenceIDs
end


-- plan/optimize the existing schedule for the given time slot
-- Value mode: the best infomercial for a slot against the programme that
-- runs there otherwise (the chosen one, the planned one or, replacing a
-- planned infomercial, the best licence) in every hour the infomercial
-- would occupy (AIEvaluate.InfomercialGain; an infomercial reaching into
-- prime time pays for the prime hours it takes). Returns the source to
-- set (infomercial or programme licence) and a log line, or nil to keep
-- the slot. Decisions are kept per slot and alternative for the day.
function JobProgrammeSchedule:InfomercialChoice(day, hour, current, currentBlock, chosenMaterial, forbiddenIDs)
	if current ~= nil and currentBlock > 1 then return nil end
	-- the search for the best infomercial and licence is costly: the
	-- decision for an unchanged slot is kept for the game hour
	local now = TVT.GetDay() * 24 + TVT.GetDayHour()
	if self.Task.infomercialDecisions == nil or self.Task.infomercialDecisionsHour ~= now then
		self.Task.infomercialDecisions = {}
		self.Task.infomercialDecisionsHour = now
	end
	local decisionKey = string.format("%d_%d_%s_%s", day, hour,
		(current and tostring(current.GetReferenceID())) or "-",
		(chosenMaterial and tostring(chosenMaterial.GetReferenceID())) or "-")
	local decision = self.Task.infomercialDecisions[decisionKey]
	if decision == nil then
		-- the best infomercial of a slot is searched once per game hour too
		local slotKey = day * 24 + hour
		if self.Task.bestInfomercials == nil or self.Task.bestInfomercialsHour ~= now then
			self.Task.bestInfomercials = {}
			self.Task.bestInfomercialsHour = now
		end
		if self.Task.bestInfomercials[slotKey] == nil then
			self.Task.bestInfomercials[slotKey] = self.Task:GetBestInfomercialForBlock(day, hour, forbiddenIDs) or false
		end
		decision = { self:EvaluateInfomercialChoice(day, hour, current, chosenMaterial, forbiddenIDs, self.Task.bestInfomercials[slotKey] or nil) }
		self.Task.infomercialDecisions[decisionKey] = decision
	end
	return decision[1], decision[2]
end


function JobProgrammeSchedule:EvaluateInfomercialChoice(day, hour, current, chosenMaterial, forbiddenIDs, contract)
	if contract == nil then return nil end
	local currentIsInfomercial = current ~= nil and current.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1
	local alternative = chosenMaterial
	local alternativeSource = nil
	if alternative == nil and current ~= nil and not currentIsInfomercial then alternative = current end
	if alternative == nil and currentIsInfomercial then
		local best = self.Task:GetBestProgrammeLicenceForBlock(day, hour, nil, forbiddenIDs)
		if best ~= nil then
			alternativeSource = best.licence
			alternative = TVT.CreateBroadcastMaterialFromSource(alternativeSource)
		end
	end
	if currentIsInfomercial and current.GetReferenceID() == contract.GetID() and alternative == nil then return nil end

	local key = string.format("%d_%d_%d_%s", day, hour, contract.GetID(), (alternative and tostring(alternative.GetReferenceID())) or "-")
	if self.Task.infomercialChoices == nil or self.Task.infomercialChoicesDay ~= TVT.GetDay() then
		self.Task.infomercialChoices = {}
		self.Task.infomercialChoicesDay = TVT.GetDay()
	end
	local choice = self.Task.infomercialChoices[key]
	if choice == nil then
		local player = getPlayer()
		local env = self.Task:GetEvaluationEnv()
		local material = TVT.CreateBroadcastMaterialFromSource(contract)
		-- the contract may be gone meanwhile (finished, failed)
		if material == nil then return nil end
		local blocks = math.max(1, material.GetBlocks(2))
		local altBlocks = (alternative and alternative.GetBlocks(2)) or 0
		local plan = MY.GetProgrammePlan()
		local slots = {}
		for b = 0, blocks - 1 do
			local d, h = FixDayAndHour(day, hour + b)
			local audience = self.Task:PredictAudience(material, nil, d, h, b + 1).GetTotalSum()
			local altMaterial, altBlock = nil, 1
			if b < altBlocks then
				altMaterial, altBlock = alternative, b + 1
			elseif b > 0 then
				altMaterial = plan.GetProgramme(d, h)
				altBlock = math.max(1, plan.GetProgrammeBlock(d, h))
				if altMaterial ~= nil and altMaterial.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1 then altMaterial = nil end
			end
			local altValue = 0
			if altMaterial ~= nil then
				altValue = self.Task:PredictAudience(altMaterial, nil, d, h, altBlock).GetTotalSum() * (env.moneyPerViewer or 0)
			end
			table.insert(slots, { hour = h, audience = audience, alternative = altValue })
		end
		local alternatives = 0
		for _, s in ipairs(slots) do alternatives = alternatives + s.alternative end
		choice = {
			gain = AIEvaluate.InfomercialGain(env, slots, contract.GetPerViewerRevenue(), player.Personality),
			margin = AIEvaluate.INFOMERCIAL_SWITCH_MARGIN * alternatives
		}
		self.Task.infomercialChoices[key] = choice
	end
	local gain = choice.gain

	-- a margin both ways: estimates of different alternatives must not
	-- swap infomercial and programme back and forth
	if gain > choice.margin then
		if currentIsInfomercial and current.GetReferenceID() == contract.GetID() then return nil end
		return contract, "Set infomercial (value) \"" .. contract.GetTitle() .. "\" [" .. contract.GetID() .. "] " .. day .. "/" .. string.format("%02d", hour) .. "  gain " .. math.floor(gain)
	end
	if currentIsInfomercial and alternativeSource ~= nil and gain < -choice.margin then
		return alternativeSource, "Set programme instead of infomercial \"" .. alternativeSource.GetTitle() .. "\" " .. day .. "/" .. string.format("%02d", hour) .. "  gain " .. math.floor(gain)
	end
	return nil
end


function JobProgrammeSchedule:FillSlot(day, hour)
	-- a) replace infomercials with programme during primetime
	-- b) replace infomercials with ones providing higher income
	-- c) replace infomercials of "potentially obsolete contracts" then

	local fixedDay, fixedHour = FixDayAndHour(day, hour)

	local adjustedBlocks = 0
	local chosenBroadcastSource = nil
	local chosenBroadcastMaterial = nil
	local chosenBroadcastLog = ""

	--TODO allow infomercials again if programme selection has been improved
	local infomercialAllowed = false --getPlayer().gameDay <= 1
	local programmeAllowed = true
	-- value mode: infomercials are weighed against the programme (with its
	-- ads) in every hour they occupy (InfomercialChoice), no random
	-- acceptance; a planned infomercial stays until a programme beats it
	local infomercialByValue = self.Task:UsesInfomercialValue()
	if infomercialByValue then infomercialAllowed = true end

	local myProgrammePlan = MY.GetProgrammePlan()
	local currentBroadcastMaterial = myProgrammePlan.GetProgramme(fixedDay, fixedHour)
	local currentBroadcastBlock = math.max(1, myProgrammePlan.GetProgrammeBlock(fixedDay, fixedHour))
	local previousBroadcastMaterial = myProgrammePlan.GetProgramme(fixedDay, fixedHour - currentBroadcastBlock)
--	local previousBroadcastBlock = math.max(1, myProgrammePlan.GetProgrammeBlock(fixedDay, fixedHour - currentBroadcastBlock))
	local previousHourBroadcastMaterial = myProgrammePlan.GetProgramme(fixedDay, fixedHour - 1)
	local previousHourBroadcastBlock = math.max(1, myProgrammePlan.GetProgrammeBlock(fixedDay, fixedHour - 1))

	local guessedAudience = self.Task:GuessedAudienceForHour(fixedDay, fixedHour, previousHourBroadcastMaterial, previousHourBroadcastBlock).GetTotalSum()

	-- table/list of forbidden programme/adcontract IDs
	local forbiddenIDs = table.copy(getPlayer().licencesToSell)
	if fixedHour < 19 and self.Task.primeLicenceIds~=nil then
		for k,id in pairs(self.Task.primeLicenceIds) do
			table.insert(forbiddenIDs, id)
		end
		--if self.Task.primeLicenceIds ~= nil then
		--end
		--TODO if not prime - add best prime programmes
	end
	--TODO always add prime programmes that should recover
	
	local replaceCurrentBroadcast = false


	-- SKIP OPTIMIZATION
	-- =================
	-- - if running
	-- - if not controllable (eg. opening show)



	-- CHECK CURRENT BROADCAST
	-- =======================
	-- Need to replace current broadcast?
	-- - outtages
	-- - do not send too often
	-- - try to avoid sending a programme right after itself
	-- - do not send infomercials if not wanted
	-- - do not send programme if not wanted

	-- outage
	if currentBroadcastMaterial == nil then
		replaceCurrentBroadcast = true
		chosenBroadcastLog = "Avoid outage."

	-- no interest in sending an infomercial there
	elseif not infomercialAllowed and currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1 then
		replaceCurrentBroadcast = true
		chosenBroadcastLog = "Avoid infomercials."

	-- no interest in sending an programme there
	elseif not programmeAllowed and currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1 then
		replaceCurrentBroadcast = true
		chosenBroadcastLog = "Avoid programmes."

	-- an infomercial whose contract the ads planned before it complete:
	-- the engine removes it then (outage)
	elseif currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1
	       and currentBroadcastMaterial.GetSource() ~= nil
	       and fixedDay * 24 + fixedHour > TVT.GetDay() * 24 + TVT.GetDayHour()
	       and self.Task:ContractEndsBefore(currentBroadcastMaterial.GetSource(), fixedDay, fixedHour) then
		replaceCurrentBroadcast = true
		chosenBroadcastLog = "Infomercial contract ends before."
		self.Task:CountDecision("infomercialEnds")

	-- avoid running the same programme each after another
	-- (so programmes differ, but licences are the same)
	elseif previousBroadcastMaterial ~= nil and previousBroadcastMaterial.GetID() ~= currentBroadcastMaterial.GetID() and previousBroadcastMaterial.GetSource() == currentBroadcastMaterial.GetSource() then
		replaceCurrentBroadcast = true
		chosenBroadcastLog = "Avoid duplicate."

		-- done later when "improving"
		-- table.insert(forbiddenIDs, previousBroadcastMaterial.GetReferenceID())

	-- avoid running the same programme too often a day
	-- (the count includes this slot: replace only if it also runs elsewhere
	--  today - otherwise every planning run would replace every slot)
	elseif currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1 then
		local sentAndPlannedToday = TVT.of_GetBroadcastMaterialInProgrammePlanCount(currentBroadcastMaterial.GetReferenceID(), fixedDay, 1, 1, 0)
		if sentAndPlannedToday >= 2 and TVT.of_getProgrammeLicenceCount() >= 4 then
			replaceCurrentBroadcast = true
			chosenBroadcastLog = "Run too often (" .. sentAndPlannedToday .. "x)."

			table.insert(forbiddenIDs, currentBroadcastMaterial.GetReferenceID())
		end
	end




	-- IMPROVE PROGRAMME SLOT
	-- ======================
	-- - if it is an outage
	-- - or there is a better programme / infomercial available

	-- even think about sending a programme?
	local licenceCount = TVT.of_getProgrammeLicenceCount()
	local canSendProgramme = programmeAllowed
	if licenceCount == 0 then canSendProgramme = false end

	-- avoid fetching this one again (yes this is here and some
	-- lines above for )
	if previousBroadcastMaterial ~= nil then table.insert(forbiddenIDs, previousBroadcastMaterial.GetReferenceID()) end


	-- try to send programme
	if replaceCurrentBroadcast and canSendProgramme then
		local bestLuaProgrammeLicence, _, keptForLater = self.Task:GetBestProgrammeLicenceForBlock(fixedDay, fixedHour, nil, forbiddenIDs, self.Task:FlowPredecessor(fixedDay, fixedHour), self.Task:LaterPrimeSlots(fixedDay, fixedHour))
		if keptForLater then self.Task:CountDecision("headToHead") end

		if bestLuaProgrammeLicence ~= nil then
			if chosenBroadcastSource == nil then
				chosenBroadcastLog = "Set programme (avoid outage) \"" .. bestLuaProgrammeLicence.title .. "\" [" .. bestLuaProgrammeLicence.Id .."]."
			else
				chosenBroadcastLog = "Set programme (optimized) \"" .. bestLuaProgrammeLicence.title .. "\" [" .. bestLuaProgrammeLicence.Id .."]. Reason: " .. chosenBroadcastLog
			end
			chosenBroadcastSource = bestLuaProgrammeLicence.licence
			chosenBroadcastMaterial = TVT.CreateBroadcastMaterialFromSource(chosenBroadcastSource)
		else
--			self:LogDebug("Set programme (avoid outage): " .. fixedDay .. "/" .. fixedHour .. ":55  FAILED - no best programme.", true)
		end

	-- slot improvement: replace a planned programme by a clearly better one
	elseif canSendProgramme and currentBroadcastMaterial ~= nil and currentBroadcastBlock == 1
	       and currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1
	       and self.Task:UsesSlotImprovement() then
		local better, betterValue, currentValue = self.Task:FindSlotImprovement(fixedDay, fixedHour, currentBroadcastMaterial, forbiddenIDs, self:GetUpcomingLicenceIDs(), self.Task:FlowPredecessor(fixedDay, fixedHour))
		if better ~= nil then
			self.Task:CountDecision("swap")
			chosenBroadcastLog = "Set programme (improved) \"" .. better.title .. "\" [" .. better.Id .."] instead of \"" .. currentBroadcastMaterial.GetTitle() .. "\". Value: " .. math.floor(betterValue) .. " vs " .. math.floor(currentValue)
			self:LogInfo(chosenBroadcastLog)
			chosenBroadcastSource = better.licence
			chosenBroadcastMaterial = TVT.CreateBroadcastMaterialFromSource(chosenBroadcastSource)
		end
	end



	if infomercialByValue then
		local source, log = self:InfomercialChoice(fixedDay, fixedHour, currentBroadcastMaterial, currentBroadcastBlock, chosenBroadcastMaterial, forbiddenIDs)
		if source ~= nil then
			chosenBroadcastSource = source
			chosenBroadcastMaterial = TVT.CreateBroadcastMaterialFromSource(source)
			chosenBroadcastLog = log
			self:LogInfo(log)
		end
	end

	-- even think about sending an infomercial?
	local canSendInfomercial = infomercialAllowed and not infomercialByValue
	local infomercialAcceptance = 0
	-- send an infomercial if we have no other chance (even if forbidden)
	-- (no programme or just 1-2 to repeat over and over)
	if licenceCount <= 2 and not infomercialByValue then canSendInfomercial = true end
	-- with enough licences we want to avoid sending infomercials
	if canSendInfomercial then
		-- start with 100%
		infomercialAcceptance = 1.0
		if (fixedHour >= 1 and fixedHour <= 4) then infomercialAcceptance = 0.35 + 0.65 * math.max(0, 1 - licenceCount/15) end
		if (fixedHour >= 5 and fixedHour <= 9) then infomercialAcceptance = 0.25 + 0.55 * math.max(0, 1 - licenceCount/10) end
		if (fixedHour >=10 and fixedHour <=18) then infomercialAcceptance = 0.15 + 0.45 * math.max(0, 1 - licenceCount/5) end
		if (fixedHour >=19 or fixedHour == 0) then infomercialAcceptance = 0.10 + 0.20 * math.max(0, 1 - licenceCount/3) end

		-- randomly say no?
		if math.random() > infomercialAcceptance ^ 2 then
			canSendInfomercial = false
		end
--		self:LogDebug("JobProgrammeSchedule:FillSlot(" .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":05):  acceptance=" .. infomercialAcceptance .."  canSend="..tostring(canSendInfomercial))
	end


	-- send best possible infomercial (if allowed and feasible)
	if canSendInfomercial then -- and infomercialAcceptance > 0 then
		-- fetch best possible infomercial for that hour (skip forbidden ones)
		local bestInfomercialContract = self.Task:GetBestInfomercialForBlock(fixedDay, fixedHour, forbiddenIDs)

		if bestInfomercialContract ~= nil then
			if currentBroadcastMaterial == nil then
				chosenBroadcastSource = bestInfomercialContract
				chosenBroadcastMaterial = TVT.CreateBroadcastMaterialFromSource(bestInfomercialContract)

				chosenBroadcastLog = "Set infomercial (avoid outage) \"" .. bestInfomercialContract.GetTitle() .. "\" [" .. bestInfomercialContract.GetID() .."]  CPM: " .. string.format("%.4f", bestInfomercialContract.GetPerViewerRevenue())
			else
				-- compare existing broadcast
				if currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1 then
					-- nothing to check as we already fetched the best
					-- infomercial for that time now
					chosenBroadcastLog = "Set infomercial (optimized) \"" .. bestInfomercialContract.GetTitle() .. "\" [" .. bestInfomercialContract.GetID() .."]  CPM:" .. string.format("%.4f", bestInfomercialContract.GetPerViewerRevenue()) .."  (previous: \"" .. currentBroadcastMaterial.GetTitle() .. "\"  CPM:" .. string.format("%.4f", currentBroadcastMaterial.GetSource().GetPerViewerRevenue()) ..") . Reason: " .. chosenBroadcastLog
--self:LogDebug("  JobProgrammeSchedule:FillSlot(" .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":05):  BETTER INFOMERCIAL")

				-- replace programme with infomercials if they are better
				elseif currentBroadcastMaterial.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1 then
					local infomercialAttraction = AITools:GetBroadcastAttraction( bestInfomercialContract, fixedDay, fixedHour )
					local programmeAttraction = AITools:GetBroadcastAttraction( currentBroadcastMaterial.GetSource(), fixedDay, fixedHour )
--self:LogDebug("  JobProgrammeSchedule:FillSlot(" .. fixedDay .. "/" .. string.format("%02d", fixedHour) .. ":05):  programmeAttraction=" .. programmeAttraction .. "  infomercialAttraction="..infomercialAttraction)

					-- modify infomercialAttraction by acceptance
					-- (the higher the acceptance, the more acceptable
					--  an infomercial becomes even with low attraction)
					infomercialAttraction = infomercialAttraction * (1 + 0.4 * infomercialAcceptance)

					if infomercialAttraction > programmeAttraction then
						chosenBroadcastSource = bestInfomercialContract
						chosenBroadcastMaterial = TVT.CreateBroadcastMaterialFromSource(bestInfomercialContract)
					end

					chosenBroadcastLog = "Set infomercial (replaced programme) \"" .. bestInfomercialContract.GetTitle() .. "\" [" .. bestInfomercialContract.GetID() .."]  CPM:" .. string.format("%.4f", bestInfomercialContract.GetPerViewerRevenue()) .."  (previous: \"" .. currentBroadcastMaterial.GetTitle() .. "\"). Reason: " .. chosenBroadcastLog .. "   attraction: infomercial=" .. infomercialAttraction .."  programme=" .. programmeAttraction
				end
			end
		end
	end




	-- set new material
	-- ================
	-- no new programme/infomercial assigned, keep the old one
	if chosenBroadcastSource == nil then
		if currentBroadcastMaterial ~= nil then
			--self:LogDebug("PlanProgrammeSchedule: Skip placing broadcast \"" .. currentBroadcastMaterial.GetTitle() .. "\" source for "..fixedDay .."/" .. fixedHour .. ":05. Already placed")
			-- skip other still occupied slots
			adjustedBlocks = currentBroadcastMaterial.GetBlocks(2) - myProgrammePlan.GetProgrammeBlock(fixedDay, fixedHour)
		else
			--self:LogDebug("JobProgrammeSchedule:FillSlot "..fixedDay .."/" .. string.format("%02d", fixedHour) .. ":05. Found no suitable broadcast to avoid outage.")
		end
	-- try to place selected one
	else
--		self:LogDebug("PlanProgrammeSchedule: Placing broadcast \"" .. chosenBroadcastSource.GetTitle() .. "\" source for "..fixedDay .."/" .. fixedHour .. ":05")
		local result = TVT.of_setProgrammeSlot(chosenBroadcastSource, fixedDay, fixedHour)
		if (result > 0) then
			local response = TVT.of_getProgrammeSlot(fixedDay, fixedHour)
			if ((response.result ~= TVT.RESULT_WRONGROOM) and (response.result ~= TVT.RESULT_NOTFOUND)) then
--				self:LogDebug("JobProgrammeSchedule:FillSlot "..fixedDay .."/" .. string.format("%02d", fixedHour) .. ":05. " .. chosenBroadcastLog)
				-- skip other now occupied slots
				adjustedBlocks = response.data.GetBlocks(2)

				currentBroadcastMaterial = response.data
				if self.upcomingLicenceIDs ~= nil and chosenBroadcastSource.IsProgrammeLicence() == 1 then
					self.upcomingLicenceIDs[chosenBroadcastSource.GetID()] = true
				end
			end
		else
			self:LogError("JobProgrammeSchedule:FillSlot "..fixedDay .."/" .. string.format("%02d", fixedHour) .. ":05. Failed to place broadcast. Result code: " .. result)
		end
	end

	--self:LogDebug("JobProgrammeSchedule:FillSlot() done." )

	return adjustedBlocks
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
