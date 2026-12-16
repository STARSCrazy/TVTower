-- File: TaskNewsAgency
-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["TaskNewsAgency"] = class(AITask, function(c)
	AITask.init(c)	-- must init base!
	c.Id = _G["TASK_NEWSAGENCY"]
	c.TargetRoom = TVT.ROOM_NEWSAGENCY_PLAYER_ME
	c.BudgetWeight = 2
	c.BasePriority = 7
	c.AbonnementBudget = 0

	-- store current abonnement fees (only fetchable while in news studio)
	-- player starts with a single genre
	c.newsAbonnementFees = {}
	c.newsAbonnementFees[TVT.Constants.NewsGenre.CURRENTAFFAIRS] = TVT.GetNewsAbonnementFee(TVT.Constants.NewsGenre.CURRENTAFFAIRS, 1)
	c.newsAbonnementFees[TVT.Constants.NewsGenre.POLITICS_ECONOMY] = 0
	c.newsAbonnementFees[TVT.Constants.NewsGenre.SPORT] = 0
	c.newsAbonnementFees[TVT.Constants.NewsGenre.SHOWBIZ] = 0
	c.newsAbonnementFees[TVT.Constants.NewsGenre.TECHNICS_MEDIA] = 0
	c.newsAbonnementFees[TVT.Constants.NewsGenre.CULTURE] = 0
	c.newsAbonnementTotalFees = c.newsAbonnementFees[TVT.Constants.NewsGenre.CURRENTAFFAIRS]

	c.newsGenrePriority = {
	                        TVT.Constants.NewsGenre.CURRENTAFFAIRS,
	                        TVT.Constants.NewsGenre.POLITICS_ECONOMY,
	                        TVT.Constants.NewsGenre.SPORT,
	                        TVT.Constants.NewsGenre.SHOWBIZ,
	                        TVT.Constants.NewsGenre.TECHNICS_MEDIA,
	                        TVT.Constants.NewsGenre.CULTURE
	                      }
end)


function TaskNewsAgency:typename()
	return "TaskNewsAgency"
end


-- days without a news of a genre in the news show before its abonnement
-- counts as unused (and is lowered)
TaskNewsAgency.UNUSED_DAYS = 2
-- days a lowered abonnement is not raised again
TaskNewsAgency.REUPGRADE_DAYS = 4


-- whether news are bought by value per price and unused abonnements are
-- lowered (skill switch useROIExpansion)
function TaskNewsAgency.UsesNewsValue()
	local player = getPlayer()
	return player ~= nil and player.Skill ~= nil and player.Skill.useROIExpansion == true
end


-- a news of the genre went into the news show on that day
function TaskNewsAgency:MarkNewsUsed(genre, day)
	if self.newsGenreUsedDay == nil then self.newsGenreUsedDay = {} end
	self.newsGenreUsedDay[genre] = day
end


-- whether the genre's news were not used for UNUSED_DAYS (an abonnement
-- taken within that time counts as used)
function TaskNewsAgency:IsAbonnementUnused(genre, day)
	local used = self.newsGenreUsedDay and self.newsGenreUsedDay[genre]
	if used ~= nil and day - used <= TaskNewsAgency.UNUSED_DAYS then return false end
	local subscribed = self.newsGenreSubscribedDay and self.newsGenreSubscribedDay[genre]
	if subscribed ~= nil and day - subscribed <= TaskNewsAgency.UNUSED_DAYS then return false end
	return true
end


-- abonnement level to plan: an unused genre one level below its current
-- one (at most the planned level), else the planned level
function TaskNewsAgency.PlannedLevel(current, planned, unused)
	if unused then return math.max(0, math.min(planned, current - 1)) end
	return planned
end


function TaskNewsAgency:Activate()
	self.hour = getPlayer().hour

	-- sub tasks => jobs
	self.CheckEventNewsJob = JobCheckEventNews()
	self.CheckEventNewsJob.Task = self

	self.NewsAgencyAbonnementsJob = JobNewsAgencyAbonnements()
	self.NewsAgencyAbonnementsJob.Task = self

	self.NewsAgencyJob = JobNewsAgency()
	self.NewsAgencyJob.Task = self

	--self.LogLevel = LOG_TRACE
end


function TaskNewsAgency:GetNextJobInTargetRoom()
	if (self.CheckEventNewsJob.Status ~= JOB_STATUS_DONE) then
		return self.CheckEventNewsJob
	end
	if (self.NewsAgencyAbonnementsJob.Status ~= JOB_STATUS_DONE) then
		return self.NewsAgencyAbonnementsJob
	end
	if (self.NewsAgencyJob.Status ~= JOB_STATUS_DONE) then
		return self.NewsAgencyJob
	end

	local taskTime = getPlayer().minutesGone - self.StartTask
	if taskTime < 7 then
		self:SetIdle(7-taskTime)
	else
		self:SetDone()
	end
end


--override
function TaskNewsAgency:getStrategicPriority()
	-- adjust priority according to player character
	local player = getPlayer()
	if not player.onOwnFloor then
		return 0.0
	end
	local result = 0.9
	if player.NewsPriority > 7 then
		result = 1.25
	elseif player.NewsPriority >= 6 then
		result = 1.15
	elseif player.NewsPriority >= 5 then
		result = 1.0
	end

	-- MODIFIERS

	-- increased priority if the news-sammy is to award (more for
	-- image-minded profiles)
	if player.currentAwardType == TVT.Constants.AwardType.NEWS then
		result = math.max(result, 1 + 0.25 * AIEvaluate.AwardInterest(player.Personality, player.phase))
	end

	if player.hour < 8 then 
		result = result * 0.75
	elseif player.hour > 16 then
		result = result * 1.15
	end

	return result
end


function TaskNewsAgency:UpdateNewsAbonnementFees()
	-- can only update if in the news studio
	if TVT.ne_getNewsAbonnementFee(TVT.Constants.NewsGenre.CURRENTAFFAIRS) ~= TVT.RESULT_WRONGROOM then
		self.newsAbonnementFees[TVT.Constants.NewsGenre.CURRENTAFFAIRS] = TVT.ne_getNewsAbonnementFee(TVT.Constants.NewsGenre.CURRENTAFFAIRS)
		self.newsAbonnementFees[TVT.Constants.NewsGenre.POLITICS_ECONOMY] = TVT.ne_getNewsAbonnementFee(TVT.Constants.NewsGenre.POLITICS_ECONOMY)
		self.newsAbonnementFees[TVT.Constants.NewsGenre.SPORT] = TVT.ne_getNewsAbonnementFee(TVT.Constants.NewsGenre.SPORT)
		self.newsAbonnementFees[TVT.Constants.NewsGenre.SHOWBIZ] = TVT.ne_getNewsAbonnementFee(TVT.Constants.NewsGenre.SHOWBIZ)
		self.newsAbonnementFees[TVT.Constants.NewsGenre.TECHNICS_MEDIA] =  TVT.ne_getNewsAbonnementFee(TVT.Constants.NewsGenre.TECHNICS_MEDIA)
		self.newsAbonnementFees[TVT.Constants.NewsGenre.CULTURE] = TVT.ne_getNewsAbonnementFee(TVT.Constants.NewsGenre.CULTURE)
		self.newsAbonnementTotalFees = TVT.ne_getTotalNewsAbonnementFees()
	end
end


function TaskNewsAgency:BeforeBudgetSetup()
	self:CalculateFixedCosts()

	-- adjust budget weighting according to player character
	local player = getPlayer()

	if player.NewsPriority > 7 then
		self.BudgetWeight = 4
	elseif player.NewsPriority >= 6 then
		self.BudgetWeight = 3
	elseif player.NewsPriority >= 5 then
		self.BudgetWeight = 2
	else
		self.BudgetWeight = 1
	end

	-- MODIFIERS

	-- increased priority if the news-sammy is to award
	if player.currentAwardType == TVT.Constants.AwardType.NEWS then
		self.BudgetWeight = 4
	end
end


function TaskNewsAgency:BudgetSetup()
	-- calculate abonnement budget
	-- to have at least news, we need a minimum budget to be able to sub-
	-- scribe to current affairs
	local baseFee = TVT.GetNewsAbonnementFee(TVT.Constants.NewsGenre.CURRENTAFFAIRS, 1)
	local tempAbonnementBudget = math.max(baseFee, self.BudgetWholeDay * 0.35)
	if getPlayer().blocksCount < 48 then tempAbonnementBudget = math.min(2 * baseFee, tempAbonnementBudget) end
	--TODO ensure abonnement bugdet is not subtracted multiple times over the day
	self.AbonnementBudget = tempAbonnementBudget
	self.CurrentBudget = self.CurrentBudget - self.AbonnementBudget
	self:LogTrace("BudgetSetup: AbonnementBudget: " .. self.AbonnementBudget .. "   - CurrentBudget: " .. self.CurrentBudget)
end


function TaskNewsAgency:BudgetMaximum()
	local player = getPlayer()
	local money = player.money
	if money <= 500000 or player.gameDay < 3 then
		return math.max(50000, math.floor(money / 15))
	elseif money < 1000000 or player.coverage < 0.15 then
		return math.max(150000, math.floor(money / 15))
	elseif money < 2000000 or player.coverage < 0.25 then
		return math.max(250000, math.floor(money / 15))
	elseif player.coverage > 0.35 then
		return 1250000
	else
		return 500000
	end
end


function TaskNewsAgency:OnMoneyChanged(value, reason, reference)
	reason = tonumber(reason)
	if (reason == TVT.Constants.PlayerFinanceEntryType.PAY_NEWS) then
		self:PayFromBudget(math.abs(value))
		self:CalculateFixedCosts()
	elseif (reason == TVT.Constants.PlayerFinanceEntryType.PAY_NEWSAGENCIES) then
		self:PayFromBudget(math.abs(value))
		self:CalculateFixedCosts()
	end
end


--override
function TaskNewsAgency:CalculateFixedCosts()
	self.FixedCosts = self.newsAbonnementTotalFees
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobCheckEventNews"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)

function JobCheckEventNews:typename()
	return "JobCheckEventNews"
end

function JobCheckEventNews:Prepare(pParams)

end

function JobCheckEventNews:Tick()
	local terrorLevel = TVT.ne_getTerroristAggressionLevel(-1)
	local maxTerrorLevel = TVT.ne_getTerroristAggressionLevelMax()
	local levelDiff = maxTerrorLevel - terrorLevel

	-- group 0 targets the "frduban" room, group 1 the "vrduban" room
	-- (TNewsAgency.GetTerroristNewsEvent)
	local frLevel = TVT.ne_getTerroristAggressionLevel(0)
	local vrLevel = TVT.ne_getTerroristAggressionLevel(1)

	local player = getPlayer()
	local checkSignsTask = player.TaskList[TASK_CHECKSIGNS]
	local roomBoardTask = player.TaskList[TASK_ROOMBOARD]

	if checkSignsTask ~= nil then
		if checkSignsTask.terrorLevel > terrorLevel then
			checkSignsTask.checkStudio = 1
		end
		checkSignsTask.terrorLevel = terrorLevel
	end
	if roomBoardTask ~= nil then
		-- mark the situation of a soon happening attack; once per attack
		-- the personality decides whether to move the terrorists' sign to
		-- the strongest opponent (aggression, AIEvaluate.SabotageChance)
		if levelDiff < 2 then
			if TaskRoomBoard.DecideSabotage(roomBoardTask) then
				roomBoardTask.forceChangeSigns = true
				roomBoardTask.SituationPriority = math.max(roomBoardTask.SituationPriority or 0, 10)
			end
			roomBoardTask.RecognizedTerrorLevel = true
		else
			TaskRoomBoard.EndTerrorWave(roomBoardTask)
		end
		roomBoardTask.FRDubanTerrorLevel = frLevel
		roomBoardTask.VRDubanTerrorLevel = vrLevel
	end

	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobNewsAgencyAbonnements"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)


function JobNewsAgencyAbonnements:typename()
	return "JobNewsAgencyAbonnements"
end


function JobNewsAgencyAbonnements:Prepare(pParams)
	-- update current fees
	self.Task:UpdateNewsAbonnementFees()
end


function JobNewsAgencyAbonnements:Tick()
	local availableBudget = self.Task.AbonnementBudget

	local oldFees = self.Task.newsAbonnementTotalFees


	-- loop over all genres and try to subscribe as much as possible
	local newSubscriptionLevels = {}
	-- start with level 0
	for genreIndex, genreID in ipairs(self.Task.newsGenrePriority) do
		newSubscriptionLevels[genreID] = 0
	end
	local budgetLeft = true
	local tempAvailableBudget = availableBudget
	-- do NEVER stop abonnements to current affairs
	-- so budget must be minimimum at level 1
	tempAvailableBudget = math.max(tempAvailableBudget, TVT.GetNewsAbonnementFee(TVT.Constants.NewsGenre.CURRENTAFFAIRS, 1))

	-- fill a "plan" (allows optimization before real adjustment is done)
	while budgetLeft == true do
		budgetLeft = false
		for genreIndex, genreID in ipairs(self.Task.newsGenrePriority) do

			local nextLevel = newSubscriptionLevels[genreID] + 1
			local nextLevelFee = TVT.GetNewsAbonnementFee(genreID, nextLevel)
			if nextLevel <= 3 and tempAvailableBudget >= nextLevelFee then
				if tempAvailableBudget >= nextLevelFee then
					budgetLeft = true
				end
				newSubscriptionLevels[genreID] = nextLevel
				tempAvailableBudget = tempAvailableBudget - nextLevelFee
			end
		end
	end

	local player = getPlayer()
	--TODO raise on day before award?; randomize
	-- culture news for the culture award and for Betty when playing to win
	if player.currentAwardType == TVT.Constants.AwardType.CULTURE or player.phase == "win" then
		if newSubscriptionLevels[TVT.Constants.NewsGenre.CULTURE] == 0 then
			newSubscriptionLevels[TVT.Constants.NewsGenre.CULTURE] = 1
		end
	end

	local preventDowngrade = true
	local player = getPlayer()
--	if player.Budget.CurrentFixedCosts > 300000 or oldFees < 40000 then
--		self:LogDebug(" preventing downgrade") 
--		preventDowngrade = true
--	end
	local preventUpgrade = false

	-- value mode: abonnements whose news are not used are lowered (any
	-- time of the day, current affairs stays at level 1), a lowered one is
	-- not raised again for some days; in a crisis unused ones are cancelled
	-- and nothing is raised
	local lowered = {}
	if TaskNewsAgency.UsesNewsValue() then
		local day = TVT.GetDay()
		local crisis = AIEvaluate.InCrisis(player)
		if self.Task.newsGenreLoweredDay == nil then self.Task.newsGenreLoweredDay = {} end
		for genreIndex, genreID in ipairs(self.Task.newsGenrePriority) do
			local oldLevel = TVT.ne_getNewsAbonnement(genreID)
			local planned = newSubscriptionLevels[genreID]
			if crisis then planned = math.min(planned, oldLevel) end
			if oldLevel > 0 and self.Task:IsAbonnementUnused(genreID, day) then
				planned = TaskNewsAgency.PlannedLevel(oldLevel, planned, true)
				if crisis then planned = 0 end
				if genreID == TVT.Constants.NewsGenre.CURRENTAFFAIRS then planned = math.max(1, planned) end
				if planned < oldLevel then lowered[genreID] = true end
			end
			local loweredDay = self.Task.newsGenreLoweredDay[genreID]
			if planned > oldLevel and loweredDay ~= nil and day - loweredDay < TaskNewsAgency.REUPGRADE_DAYS then
				planned = oldLevel
			end
			newSubscriptionLevels[genreID] = planned
		end
	end

	-- finally adjust levels
	for genreIndex, genreID in ipairs(self.Task.newsGenrePriority) do
		local oldLevel = TVT.ne_getNewsAbonnement(genreID)
		local newFee = TVT.GetNewsAbonnementFee(genreID, newSubscriptionLevels[i])
		local newLevel = newSubscriptionLevels[genreID]
		if lowered[genreID] then
			TVT.ne_setNewsAbonnement(genreID, newLevel)
			self.Task.newsGenreLoweredDay[genreID] = TVT.GetDay()
			self:LogInfo("Lowering unused genre " ..genreID.. " abonnement level from " .. oldLevel .. " to " .. newLevel)
		elseif oldLevel > newLevel and (self.Task.hour < 21 or preventDowngrade) then
			--TODO subscriptions must be optimized anyway - permanent changes make no sense
			--once the fixed costs reach a certain level, unsubscribing does not save much
			self:LogDebug("no cancelling of subscription before 22 o'clock") 
		elseif oldLevel < newLevel and (self.Task.hour > 7 or self.Task.hour == 0 or preventUpgrade) then
			self:LogDebug("no subscription upgrade after 8 o'clock")
		elseif newLevel > 1 and player.coverage < 0.15 then
			self:LogDebug("subscription level 2 too early")
		elseif newLevel > 2 and player.coverage < 0.35 then
			self:LogDebug("subscription level 3 too early")
		elseif oldLevel ~= newLevel then
			TVT.ne_setNewsAbonnement(genreID, newSubscriptionLevels[genreID])
			if(oldLevel < newLevel) then 
				if self.Task.newsGenreSubscribedDay == nil then self.Task.newsGenreSubscribedDay = {} end
				self.Task.newsGenreSubscribedDay[genreID] = TVT.GetDay()
				preventUpgrade = true
			else 
				preventDowngrade = true
			end
			self:LogInfo("Changing genre " ..genreID.. " abonnement level from " .. oldLevel .. " to " .. newSubscriptionLevels[genreID] .. " (new level=" .. TVT.ne_getNewsAbonnement(genreID) .. ")")
		else
			self:LogTrace("Keeping genre " ..genreID.. " abonnement level at " .. oldLevel)
		end
	end

	-- update current fees
	self.Task:UpdateNewsAbonnementFees()


	-- subract new expenses
	local newFees = self.Task.newsAbonnementTotalFees
	if newFees ~= oldFees then
		self:LogDebug("Adjusted news budget by " .. (newFees - oldFees) .. ". CurrentBudget=" .. self.Task.CurrentBudget)
		self.Task.CurrentBudget = self.Task.CurrentBudget - (newFees - oldFees)
	else
		self:LogTrace("News budget stays the same. CurrentBudget=" .. self.Task.CurrentBudget)
	end

	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobNewsAgency"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)


function JobNewsAgency:typename()
	return "JobNewsAgency"
end


function JobNewsAgency:Prepare(pParams)
end


function JobNewsAgency:Tick()
	local price = 0

	-- fetch a list of all news, sorted by attractivity
	-- and modified by a bonus for already paid news (so a news
	-- is preferred if just a bit less good but already paid)
	local newsList = self.GetNewsList()

	if self.Task.CurrentBudget < 0 then
		local player = getPlayer()
		if player.Budget.CurrentFixedCosts > 120000 and player.money > 150000 then
			--TODO with high fixed costs often there is a negative budget although there is money
			self:LogDebug("raised news budget because there is money")
			self.Task.CurrentBudget = 50000
		end
	end

	-- loop over all 3 slots
	for slot=1,3 do
		if (table.count(newsList) > 0) then
			local selectedNews = nil

			-- find the best one we can afford
			for i, news in ipairs(newsList) do
				price = news.GetPrice(TVT.ME)
				if (self.Task.CurrentBudget >= price or news.IsPaid() == 1) then
					--skip setting if already done
					local existingNews = TVT.ne_getBroadcastedNews(slot-1).data

					-- we cannot compare objects generally, as their
					-- memory adress is different
					if existingNews == news then
						self:LogTrace("- SKIP filling slot "..slot..". Already set there.")
					else
						if (news.IsPaid() == 1) then
							self:LogTrace("- filling slot "..slot..". Re-use news: '" .. news.GetTitle() .. "'.")
						else
							self:LogTrace("- filling slot "..slot..". Buying news: '" .. news.GetTitle() .. "' - Price: " .. price)
						end
						TVT.ne_doNewsInPlan(slot-1, news.GetGUID())
						--self.Task:PayFromBudget(price)
					end
					self.Task:MarkNewsUsed(news.GetGenre(), TVT.GetDay())

					selectedNews = news

					-- remove from list, so next slot wont use that again
					table.remove(newsList, i)
				end
				-- do not search any longer
				if selectedNews ~= nil then break end
			end
		else
			self:LogTrace("- filling slot "..slot..". No news available, skipping slot.")
		end
	end

	self.Status = JOB_STATUS_DONE
end


-- the env for AIEvaluate.NewsValue: own audience of yesterday at the
-- hour (else a share of the receivers), money per viewer of the own ads
function JobNewsAgency.GetNewsEnv(cultureAward)
	local player = getPlayer()
	local receivers = MY.GetChannelReceivers()
	local stats = player.Stats and player.Stats.BroadcastStatistics
	local audiences = stats and stats.hourlyProgrammeAudience
	local yesterday = TVT.GetDay() - 1
	local schedule = player.TaskList and player.TaskList[_G["TASK_SCHEDULE"]]
	local moneyPerViewer = 0
	if schedule ~= nil and schedule.GetMoneyPerViewer ~= nil then moneyPerViewer = schedule:GetMoneyPerViewer() end
	return {
		me = TVT.ME,
		moneyPerViewer = moneyPerViewer,
		cultureAward = cultureAward,
		winMode = player.phase == "win",
		awardInterest = AIEvaluate.AwardInterest(player.Personality, player.phase),
		cultureGenre = TVT.Constants.NewsGenre.CULTURE,
		newsAudience = function(hour)
			local entry = audiences and audiences[tostring(yesterday) .. string.format("%02d", hour)]
			if entry ~= nil and entry.Audience ~= nil then return entry.Audience.GetTotalSum() end
			return receivers * 0.05
		end
	}
end


-- retrieve a (attractivity sorted) list of news candidates
function JobNewsAgency:GetNewsList()
	local currentNewsList = {}
	--keep paid news early in the day
	paidBonus = 0.35
	--but prefer new news when reaching higher audience
	if getPlayer().hour > 15 then paidBonus = 0.15 end
	--prefer new news late in the game
	if getPlayer().coverage > 0.9 then paidBonus = 0.05 end


	-- fetch all news, insert all available to a list
	-- fetch available ones
	local response = TVT.ne_getAllAvailableNews()
	if ((response.result == TVT.RESULT_WRONGROOM) or (response.result == TVT.RESULT_NOTFOUND)) then
		return {}
	end
	local allNews = response.DataArray()
	for i, news in ipairs(allNews) do
		if news ~= nil then
			table.insert(currentNewsList, news)
		end
	end

	-- fetch news show news
	response = TVT.ne_getAllBroadcastedNews()
	if ((response.result == TVT.RESULT_WRONGROOM) or (response.result == TVT.RESULT_NOTFOUND)) then
		return {}
	end
	local broadcastedNews = response.DataArray()
	-- "pairs", not "ipairs" as the result might contains empty slots
	-- which "ipairs" does not like
	for i, news in pairs(broadcastedNews) do
		if news ~= nil then
			table.insert(currentNewsList, news)
		end
	end

	local cultureAward = 0
	if getPlayer().currentAwardType == TVT.Constants.AwardType.CULTURE then
		cultureAward = 1
	end

	-- value mode: value per price (AIEvaluate.RankNews)
	if TaskNewsAgency.UsesNewsValue() then
		return AIEvaluate.RankNews(JobNewsAgency.GetNewsEnv(cultureAward == 1), currentNewsList, (getPlayer().hour + 1) % 24, getPlayer().Personality)
	end

	-- sort by attractivity modifed by paid-state-bonus
	-- precache complex weight calculation
	local weights = {}
	for k,v in pairs(currentNewsList) do
		local weight = v.GetQuality() * v.GetTopicality() * (1.0 + v.IsPaid() * paidBonus)
		if cultureAward == 1 and v.GetGenre() == TVT.Constants.NewsGenre.CULTURE then
			weight = weight * 3
		end
		weights[ v.GetID() ] = weight
	end

	-- sort
	local sortMethod = function(a, b)
		return weights[ a.GetID() ] > weights[ b.GetID() ]
	end
	table.sort(currentNewsList, sortMethod)


	return currentNewsList
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<