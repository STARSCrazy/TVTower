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
	for i=0, (nArchive-1)
	do
		m = TVT.convertToProgrammeLicence(TVT.ar_GetProgrammeLicence(i).data)
		if m ~= nil and m.isAvailable() == 1 then
			table.insert(allIds, m.GetReferenceID())
			--ignore episodes/collection-elements
			if m.HasParentLicence()==0 and m.isTradeable() > 0 then
				vm = newarchivedMovie(m)
				self:LogTrace("# found "..vm.Title.." (guid="..vm.GUID.."  id="..vm.Id.."), planned: "..tostring(vm.planned))
				if table.contains(toSell, vm.referenceId) then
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
	for i=#toSell, 0, -1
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
	-- MAX_PENDING_SALES are pending; the minimum stock counts all archived
	-- licences, not only the sellable ones
	local rated = false
	while toSellCount < MAX_PENDING_SALES and nArchive - toSellCount > minLicenceCount do
		if not rated then
			local env = self:GetSellEnv()
			local player = getPlayer()
			for _, vm in ipairs(movies) do
				local luaLicence = TaskMovieDistributor.WrapLicence(vm.licence, false, true)
				if luaLicence ~= nil then
					vm.sellWorth = AIEvaluate.SellWorth(env, luaLicence, player.Personality, player.Skill)
				end
			end
			rated = true
		end
		local newLicenceToSell = self:FindLicenceToSell(movies)
		if newLicenceToSell == nil then break end

		self:LogInfo("mark worst licence for selling: "..newLicenceToSell.Title .. " (sell worth " .. math.floor(newLicenceToSell.sellWorth) .. ")")
		table.insert(toSell, newLicenceToSell.referenceId)
		toSellCount = toSellCount + 1

		local childCount =  newLicenceToSell.licence:GetSubLicenceCount()
		if childCount > 0 then
			for i=0, (childCount-1)
			do
				local child = newLicenceToSell.licence:GetSubLicenceAtIndex(i)
				if child ~= nil then
					table.insert(toSell, child:GetReferenceID())
					toSellCount = toSellCount + 1
				end
			end
		end

		table.removeElement(movies, newLicenceToSell)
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


-- the archived licence with the most negative sell worth, nil if keeping
-- pays for all. movies: entries with "sellWorth"
function JobSellMovies:FindLicenceToSell(movies)
	local worst = nil
	for _, movie in ipairs(movies) do
		if movie.sellWorth ~= nil and movie.sellWorth < 0 and (worst == nil or movie.sellWorth < worst.sellWorth) then
			worst = movie
		end
	end
	if worst ~= nil then
		self:LogDebug("worst licence (sell worth) " .. worst.Title .. " " .. math.floor(worst.sellWorth))
	end
	return worst
end
