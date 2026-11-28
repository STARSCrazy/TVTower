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
				elseif vm.timesRun > 0 and vm.planned <= 0 then
					-- planned licences stay (selling one leaves a gap in the plan)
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

	local newLicenceToSell = nil

	-- sell the licence whose sale brings more than keeping it
	-- (AIEvaluate.SellWorth < 0), at most two pending sales
	if toSellCount < 2 and table.count(movies) - toSellCount > minLicenceCount then
		local env = self:GetSellEnv()
		for _, vm in ipairs(movies) do
			local luaLicence = TaskMovieDistributor.WrapLicence(vm.licence, false, true)
			if luaLicence ~= nil then
				vm.sellWorth = AIEvaluate.SellWorth(env, luaLicence)
			end
		end
		newLicenceToSell = self:FindLicenceToSell(movies)
	end

	if newLicenceToSell ~= nil then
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

-- the AIEvaluate env for SellWorth: the schedule's evaluation env plus
-- sell prices and the hours a kept licence is valued at (a module local
-- is not needed: it is built and used within one tick)
function JobSellMovies:GetSellEnv()
	local player = getPlayer()
	local base = player.TaskList[_G["TASK_SCHEDULE"]]:GetEvaluationEnv()
	local env = setmetatable({}, { __index = base })
	env.day = TVT.GetDay()
	env.sellPrice = function(luaLicence) return luaLicence.header.GetSellPrice(TVT.ME) end
	env.episodes = function(luaLicence) return luaLicence.episodes end
	env.broadcastLimit = function(luaLicence) return luaLicence.broadcastLimit end
	env.keepHours = {}
	if IsClassicMode() then
		for _, class in ipairs(TaskMovieDistributor.SlotClasses()) do table.insert(env.keepHours, class.hour) end
	else
		env.keepHours = {14, 20}
	end
	return env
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
