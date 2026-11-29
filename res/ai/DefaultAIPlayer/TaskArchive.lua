_G["TaskArchive"] = class(AITask, function(c)
	AITask.init(c)	-- must init base!
	c.Id = _G["TASK_ARCHIVE"]
	c.TargetRoom = TVT.ROOM_ARCHIVE_PLAYER_ME
	c.BudgetWeight = 0
	c.BasePriority = 1
	c.NeededInvestmentBudget = 0
	c.InvestmentPriority = 0

	c.Player = nil

	--no budget to spare
	c.RequiresBudgetHandling = false

	c.latestSaleOnDay = -1
end)

function TaskArchive:typename()
	return "TaskArchive"
end

function TaskArchive:getStrategicPriority()
	self:LogTrace("TaskArchive:getStrategicPriority")
	local player = getPlayer()
	if not IsNotTooLateToday(player.hour, 17) or not player.onOwnFloor then
		return 0.0
	end
	return 1.0
end

function TaskArchive:Activate()
	self.Player = getPlayer()

	self.SellMoviesJob = JobSellMovies()
	self.SellMoviesJob.Task = self
	--self.LogLevel = LOG_TRACE
end

function TaskArchive:GetNextJobInTargetRoom()
	--nur einmal am Tag verkaufen, ausser im Notfall
	if self.latestSaleOnDay >= TVT.GetDay() then
		self:LogDebug("was here today, already")
	elseif (self.SellMoviesJob.Status ~= JOB_STATUS_DONE) then
		return self.SellMoviesJob
	end

	local taskTime = getPlayer().minutesGone - self.StartTask
	if taskTime < 7 then
		self:SetIdle(7-taskTime)
	else
		self:SetDone()
	end
end


-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<


_G["JobSellMovies"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil

end)

function JobSellMovies:typename()
	return "JobSellMovies"
end

function JobSellMovies:Prepare(pParams)
	--refresh stats
	self.Task.Player.programmeLicencesInArchiveCount = TVT.ar_GetProgrammeLicenceCount()
	self.Task.Player.programmeLicencesInSuitcaseCount = TVT.ar_GetSuitcaseProgrammeLicenceCount()
end


-- licences (episodes count) marked for selling at once; enough that
-- selling keeps up with buying (benches: 2 let the stock grow past 140)
local MAX_PENDING_SALES = 4

function JobSellMovies:Tick()
	function newarchivedMovie (licence)
		local t =
		{
			Title = "N/A";
			GUID = "";
			Id = -1;
			planned = -1;
			quality = 0;
			timesRun = 0;
			licence = nil;
		}
		t.Title = licence.GetTitle()
		t.GUID = licence.GetGUID()
		t.referenceId = licence.GetReferenceID()
		t.Id = licence.GetID()
		t.relativeTopicality = licence.GetRelativeTopicality()
		t.maxTopicality = licence.GetMaxTopicality()
		t.planned = licence.isPlanned()
		t.quality = licence.GetQualityRaw() * t.maxTopicality
		t.timesRun = licence:GetTimesBroadcasted(TVT.ME)
		t.licence = licence
		return t;
	end

	--fetch licences
	local nArchive = TVT.ar_GetProgrammeLicenceCount()
	local toSell = self.Task.Player.licencesToSell
	local toSellCount = table.count(toSell)
	self:LogDebug("# archived licences: "..nArchive.. ", marked for selling (including episodes) "..toSellCount)

	local movies = {}
	local case = {}
	local allIds = {}
	-- top-level available licences (a series counts once) and how many
	-- of them are marked for selling
	local stockCount = 0
	local pendingCount = 0
	for i=0, (nArchive-1)
	do
		m = TVT.convertToProgrammeLicence(TVT.ar_GetProgrammeLicence(i).data)
		if m ~= nil and m.isAvailable() == 1 then
			table.insert(allIds, m.GetReferenceID())
			--ignore episodes/collection-elements
			if m.HasParentLicence()==0 then stockCount = stockCount + 1 end
			if m.HasParentLicence()==0 and m.isTradeable() > 0 then
				vm = newarchivedMovie(m)
				self:LogTrace("# found "..vm.Title.." (guid="..vm.GUID.."  id="..vm.Id.."), planned: "..tostring(vm.planned))
				if table.contains(toSell, vm.referenceId) then
					pendingCount = pendingCount + 1
					if (vm.relativeTopicality > 0.95 or vm.maxTopicality < 0.35) and vm.planned <= 0 then
						self:LogInfo("  placing "..vm.Title.." (max topicality "..vm.maxTopicality.. ", times run " ..vm.timesRun ..") into suitcase for selling")
						table.insert(case, vm)
					end
				elseif self:IsSellable(vm) then
					table.insert(movies,vm)
				end
			end
		end
	end

	--remove elements already sold
	for i=#toSell, 1, -1
	do
		if not table.contains(allIds, toSell[i]) then
			table.remove(toSell, i)
		end
	end

	-- keep a minimum stock of licences for all slots of the day
	local receivers = self.Task.Player.totalReceivers
	local minLicenceCount = 50
	if receivers == nil then
		-- should not happen
	elseif receivers < 2300000 then
		minLicenceCount = 25
	elseif receivers < 4700000 then
		minLicenceCount = 35
	end

	-- sell the licences whose sale brings more than keeping them
	-- (AIEvaluate.SellWorth < 0), most negative first, while fewer than
	-- MAX_PENDING_SALES are pending and the stock stays above the minimum
	local maxNew = math.min(MAX_PENDING_SALES - pendingCount, stockCount - pendingCount - minLicenceCount)
	if maxNew > 0 and #movies > 0 then
		local env = self:GetSellEnv()
		local player = getPlayer()
		for _, vm in ipairs(movies) do
			-- kept for the day with its values per slot class: a second
			-- visit rates the licences again without new predictions
			local luaLicence = TaskMovieDistributor.GetWrappedLicence(vm.licence, false)
			if luaLicence ~= nil then
				vm.luaId = luaLicence.Id
				vm.sellWorth = AIEvaluate.SellWorth(env, luaLicence, player.Personality, player.Skill)
				vm.sellPrice = env.sellPrice(luaLicence)
			end
		end
		-- crisis: cash now counts more than keeping a licence that pays little
		local cashPremium = 0
		if AIEvaluate.InCrisis(player) then cashPremium = AIEvaluate.CRISIS_CASH_PREMIUM end
		for _, newLicenceToSell in ipairs(self:PickLicencesToSell(movies, env.slotClasses, maxNew, cashPremium)) do
			self:LogInfo("mark worst licence for selling: "..newLicenceToSell.Title .. " (sell worth " .. math.floor(newLicenceToSell.sellWorth) .. ")")
			table.insert(toSell, newLicenceToSell.referenceId)

			local childCount =  newLicenceToSell.licence:GetSubLicenceCount()
			if childCount > 0 then
				for i=0, (childCount-1)
				do
					local child = newLicenceToSell.licence:GetSubLicenceAtIndex(i)
					if child ~= nil then
						table.insert(toSell, child:GetReferenceID())
					end
				end
			end
			table.removeElement(movies, newLicenceToSell)
		end
	end

	self:LogDebug("# selected for suitcase: "..#case.. ", # marked for selling: " ..#toSell)
	-- move licences to suitcase
	for i=1, #case do
		ec = TVT.ar_AddProgrammeLicenceToSuitcaseByGUID(case[i].GUID)
		if ec == TVT.RESULT_OK then
			self:LogDebug("  put "..case[i].Title.." in suitcase, OK")

			self.Task.Player.programmeLicencesInArchiveCount = math.max(0, self.Task.Player.programmeLicencesInArchiveCount - 1)
			self.Task.Player.programmeLicencesInSuitcaseCount = self.Task.Player.programmeLicencesInSuitcaseCount + 1
		else
			self:LogError("# put "..case[i].Title.." in suitcase, errorcode: "..ec)
		end
	end

	self.Status = JOB_STATUS_DONE

	-- if there is something to sell, send figure to movie dealer now
	if table.count(case) > 0 or newLicenceToSell ~=nil then
		--set day only if something is to be sold
		self.Task.latestSaleOnDay = TVT.GetDay()

		if self.Task.Player ~= nil then
			local t = self.Task.Player.TaskList[_G["TASK_MOVIEDISTRIBUTOR"]]
			if t ~= nil then
				self:LogDebug("# increasing SituationPriority for movie distributor task")
				t.SituationPriority = 150 --arbitrary value, maybe needs higher one
			end
		end
	end
end

-- the AIEvaluate env for SellWorth: the buying env (slot classes and how
-- own licences cover them, TaskMovieDistributor:GetBuyEnv) plus sell
-- prices. Built within one tick, not stored.
function JobSellMovies:GetSellEnv()
	local player = getPlayer()
	local base = player.TaskList[_G["TASK_MOVIEDISTRIBUTOR"]]:GetBuyEnv()
	local env = setmetatable({}, { __index = base })
	env.sellPrice = function(luaLicence) return luaLicence.header.GetSellPrice(TVT.ME) end
	return env
end


-- whether an archived licence may be sold at all: planned (or airing)
-- licences stay, selling one leaves a gap in the plan; never broadcast
-- ones were bought for a reason
function JobSellMovies:IsSellable(vm)
	return vm.timesRun > 0 and vm.planned <= 0
end


-- up to maxCount licences to sell, most negative sell worth first. The
-- ratings assume all other licences stay: after one sale, licences
-- covering a class it covered are not sold in the same visit (they may
-- be needed now). classes: slot classes with coveredBy (luaLicence IDs);
-- cashPremium (optional, crisis): see FindLicenceToSell
function JobSellMovies:PickLicencesToSell(movies, classes, maxCount, cashPremium)
	local picked = {}
	local blocked = {}
	local candidates = {}
	for _, vm in ipairs(movies) do table.insert(candidates, vm) end
	local function coversBlocked(vm)
		for i, class in ipairs(classes or {}) do
			if blocked[i] and class.coveredBy and class.coveredBy[vm.luaId] then return true end
		end
		return false
	end
	while #picked < maxCount do
		local free = {}
		for _, vm in ipairs(candidates) do
			if not coversBlocked(vm) then table.insert(free, vm) end
		end
		local worst = self:FindLicenceToSell(free, cashPremium)
		if worst == nil then break end
		table.insert(picked, worst)
		table.removeElement(candidates, worst)
		for i, class in ipairs(classes or {}) do
			if class.coveredBy and class.coveredBy[worst.luaId] then blocked[i] = true end
		end
	end
	return picked
end


-- the archived licence with the most negative sell worth, nil if keeping
-- pays for all. movies: entries with "sellWorth" (and "sellPrice").
-- cashPremium (optional): share of the sell price cash counts more than
-- keeping (crisis): licences whose keep value is below it are sold too
function JobSellMovies:FindLicenceToSell(movies, cashPremium)
	local worst = nil
	for _, movie in ipairs(movies) do
		local limit = (cashPremium or 0) * (movie.sellPrice or 0)
		if movie.sellWorth ~= nil and movie.sellWorth < limit and (worst == nil or movie.sellWorth < worst.sellWorth) then
			worst = movie
		end
	end
	if worst ~= nil then
		self:LogDebug("worst licence (sell worth) " .. worst.Title .. " " .. math.floor(worst.sellWorth))
	end
	return worst
end
