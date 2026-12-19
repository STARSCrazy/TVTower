-- File: DefaultAIPlayer
-- ============================
-- Autoren: Manuel Vögele (STARS_crazy@gmx.de)
--          Ronny Otto
-- Version: 06.07.2019

_G["APP_VERSION"] = "1.8"

-- this is defined by the game engine if called from there
-- else the file was opened via a direct call
if CURRENT_WORKING_DIR == nil and debug.getinfo(2, "S") then
	CURRENT_WORKING_DIR = debug.getinfo(2, "S").source:sub(2):match("(.*[/\\])") or "."
	package.path = CURRENT_WORKING_DIR .. '/?.lua;' .. package.path .. ';'
end

-- ##### INCLUDES #####
-- use slash for directories - windows accepts it, linux needs it
-- or maybe package.config:sub(1,1)
--[[
require "AIEngine"
require "CommonObjects"
require "BudgetManager"
require "Strategy"
require "TaskMovieDistributor"
require "TaskNewsAgency"
require "TaskAdAgency"
require "TaskSchedule"
require "TaskStationMap"
require "TaskBoss"
require "TaskRoomBoard"
require "TaskRoomAgency"
require "TaskArchive"
if (unitTestMode) then require "UnitTests" end
]]
--
dofile(CURRENT_WORKING_DIR .. "/../CommonAI/AIEngine.lua")

local scriptPath = CURRENT_WORKING_DIR .. "/"
dofile(scriptPath .. "CommonObjects.lua")
dofile(scriptPath .. "AIProfile.lua")
dofile(scriptPath .. "AIEvaluate.lua")
dofile(scriptPath .. "BudgetManager.lua")
dofile(scriptPath .. "Strategy.lua")
dofile(scriptPath .. "TaskMovieDistributor.lua")
dofile(scriptPath .. "TaskNewsAgency.lua")
dofile(scriptPath .. "TaskAdAgency.lua")
dofile(scriptPath .. "TaskSchedule.lua")
dofile(scriptPath .. "TaskStationMap.lua")
dofile(scriptPath .. "TaskBoss.lua")
dofile(scriptPath .. "TaskRoomBoard.lua")
dofile(scriptPath .. "TaskRoomAgency.lua")
dofile(scriptPath .. "TaskCheckSigns.lua")
dofile(scriptPath .. "TaskArchive.lua")
dofile(scriptPath .. "TaskScripts.lua")
dofile(scriptPath .. "TaskBetty.lua")
if (unitTestMode) then
	dofile(scriptPath .. "UnitTests.lua")
end
--]]

--TODO log levels for "global" functions in this file, replace debugMsg

-- ##### GLOBALS #####
aiIsActive = true

TASK_MOVIEDISTRIBUTOR	= "MovieDistributor"
TASK_NEWSAGENCY			= "NewsAgency"
TASK_ARCHIVE			= "Archive"
TASK_ADAGENCY			= "AdAgency"
TASK_SCHEDULE			= "Schedule"
TASK_STATIONMAP			= "StationMap"
TASK_BETTY				= "Betty"
TASK_BOSS				= "Boss"
TASK_ROOMBOARD			= "RoomBoard"
TASK_ROOMAGENCY			= "RoomAgency"
TASK_CHECKSIGNS			= "CheckSigns"
TASK_SCRIPTS			= "Scripts"

_G["TASK_MOVIEDISTRIBUTOR"] = TASK_MOVIEDISTRIBUTOR
_G["TASK_NEWSAGENCY"] = TASK_NEWSAGENCY
_G["TASK_ARCHIVE"] = TASK_ARCHIVE
_G["TASK_ADAGENCY"] = TASK_ADAGENCY
_G["TASK_SCHEDULE"] = TASK_SCHEDULE
_G["TASK_STATIONMAP"] = TASK_STATIONMAP
_G["TASK_BETTY"] = TASK_BETTY
_G["TASK_BOSS"] = TASK_BOSS
_G["TASK_ROOMBOARD"] = TASK_ROOMBOARD
_G["TASK_ROOMAGENCY"] = TASK_ROOMAGENCY
_G["TASK_CHECKSIGNS"] = TASK_CHECKSIGNS
_G["TASK_SCRIPTS"] = TASK_SCRIPTS

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["DefaultAIPlayer"] = class(AIPlayer, function(c)
	AIPlayer.init(c)	-- must init base!
	c.Strategy = nil
	--c.Budget = nil  --darf nicht überschrieben werden
	--c.Stats = nil  --darf nicht überschrieben werden
	--c.Requisitions = nil  --darf nicht überschrieben werden

	c.LastStationMapMarketAnalysis = 0
	c.LogLevel = LOG_INFO
end)

function DefaultAIPlayer:typename()
	return "DefaultAIPlayer"
end

function DefaultAIPlayer:LogInfo(message)
	logWithLevel(self.LogLevel, LOG_INFO, message)
end

function DefaultAIPlayer:LogDebug(message)
	logWithLevel(self.LogLevel, LOG_DEBUG, message)
end

function DefaultAIPlayer:initParameters()
	if self.hour == nil then
		self.hour = TVT:GetDayHour()
		self.minute = TVT:GetDayMinute()
		self.gameDay = TVT:GetDaysRun() + 1
		self.minutesGone = TVT:GetTimeGoneInMinutes()
	end
	--station map, boss, news, archive should be visited if the player is on his own floor anyway
	self.onOwnFloor = true
	if self.coverage == nil then self.coverage = 0 end
	if self.coverages == nil then
		self.coverages = {}
		for i = 1, 4 do
			self.coverages[i] = 0
		end
	end
	if self.maxStudioSize == nil then self.maxStudioSize = 1 end
	self.money = TVT:GetMoney()
	self.image = TVT:GetImage(TVT.ME)

	self:initProfile()
	self:AdvanceBasePhase(self.gameDay)
	self:UpdateWinMode()

	--for checking that the same parameters are still used after loading a saved game
	self:LogInfo("AI profile: " .. AIProfile.Describe(self) .. " | phase=" .. self.phase)
end


-- Skill (from the AI skill level) and Personality (from the play styles);
-- created for a new game, a restarted AI or an old savegame without them.
-- The legacy fields (Ventruesome, NewsPriority, ExpansionPriority,
-- BrainSpeed, startTaskAtPriority) stay as mirrors of the profile.
-- hourly: enters or leaves the crisis mode (AIEvaluate.UpdateCrisis) from
-- own finance data; only with the skill switch useROIExpansion
function DefaultAIPlayer:UpdateCrisis()
	if self.Skill == nil or self.Skill.useROIExpansion ~= true then
		self.crisis = nil
		return
	end
	local finance = {
		money = TVT:GetMoney(),
		credit = MY.GetCredit(-1),
		creditAvailable = MY.GetCreditAvailable(),
		fixedCosts = (self.Budget and self.Budget.CurrentFixedCosts) or 0
	}
	local state, change = AIEvaluate.UpdateCrisis(self.crisis, finance, self.Personality)
	self.crisis = state
	if state.active then state.hours = state.hours + 1 end
	-- for the benchmark (CSV columns crisisEntries, crisisHours)
	MY.SetAIStringData("crisisEntries", tostring(state.entries))
	MY.SetAIStringData("crisisHours", tostring(state.hours or 0))
	if change ~= nil then
		local enter, exit = AIEvaluate.CrisisLevels(finance.fixedCosts, self.Personality)
		self:LogInfo(string.format("CRISIS %s #%d: day %d %02d:00 money=%d credit=%d creditAvailable=%d fixedCosts=%d enter<%d exit>=%d",
			change, state.entries, self.gameDay or 0, self.hour or 0, finance.money, finance.credit, finance.creditAvailable, finance.fixedCosts, enter, exit))
	end
end


-- the phase by day and state (self.basePhase, only moves forward); the
-- current phase self.phase is that one or "win" (UpdateWinMode). Old
-- savegames have no basePhase yet.
function DefaultAIPlayer:AdvanceBasePhase(day)
	local base = self.basePhase or self.phase
	if base == "win" then base = "late" end
	local phase = AIProfile.AdvancePhase(base, day, self.money, self.coverage)
	if phase ~= self.basePhase and self.basePhase ~= nil then
		self:LogInfo("AI phase: " .. tostring(self.basePhase) .. " -> " .. phase .. " (day " .. tostring(day) .. ")")
	end
	self.basePhase = phase
	if self.phase ~= "win" then self.phase = phase end
	return phase
end


-- hourly: plays to win (phase "win") if the switch is on and the basics
-- are fine (AIEvaluate.WinReady), else the phase by day and state
function DefaultAIPlayer:UpdateWinMode()
	self.playToWin = TVT.GetAIPlayToWin ~= nil and TVT.GetAIPlayToWin() == 1
	if self.basePhase == nil then self:AdvanceBasePhase(self.gameDay) end
	local ready = self.playToWin and AIEvaluate.WinReady({
		playToWin = true,
		active = self.phase == "win",
		crisis = AIEvaluate.InCrisis(self),
		basePhase = self.basePhase,
		money = TVT:GetMoney(),
		credit = MY.GetCredit(-1),
		fixedCosts = (self.Budget and self.Budget.CurrentFixedCosts) or 0
	})
	local phase = self.basePhase
	if ready then phase = "win" end
	if phase ~= self.phase then
		self:LogInfo("AI phase: " .. tostring(self.phase) .. " -> " .. phase .. " (play to win, day " .. tostring(self.gameDay) .. ")")
		self.phase = phase
	end
	if ready and self.winDay == nil then
		self.winDay = self.gameDay
		MY.SetAIStringData("winDay", tostring(self.winDay))
	end
end


function DefaultAIPlayer:initProfile()
	if self.Skill == nil or self.Personality == nil then
		local mainStyle = AIProfile.GetMainStyle(TVT.ME, TVT.GetGameID())
		-- AI benchmark harness only: forced "Main/Secondary" play styles
		local forcedMain, forcedSecondary = nil, nil
		if TVT.GetForcedAIStyles then
			forcedMain, forcedSecondary = AIProfile.ParseForcedStyles(TVT.GetForcedAIStyles())
		end
		AIProfile.MigrateLegacy(self, TVT.GetAISkill(), forcedMain or mainStyle, math.random, forcedSecondary)
	else
		AIProfile.SyncLegacy(self)
	end
	-- visible for measurement tools (benchmark CSV), not used by the AI
	if MY and MY.SetAIStringData then
		MY.SetAIStringData("profileStyles", self.Personality.mainStyle .. "/" .. self.Personality.secondaryStyle)
	end
end

function DefaultAIPlayer:initializePlayer()
	self:LogInfo("Initialisiere DefaultAIPlayer-KI ...")
	self.Stats = BusinessStats()
	self.Stats:Initialize()
	self.Budget = BudgetManager()
	self.Budget:Initialize()
	self.Requisitions = {}
	--self.NameX = "zzz"

	self:initParameters()

	--strategy of the player
	self.Strategy = DefaultStrategy()

	--TODO if saving is too low, boss credit will not be repaid (budget for boss task?
	--if it is too big, not enough money is available for movies (investment savings?) 
	-- budget saving from 10-30%
	--self.Budget.SavingParts = 0.1 + 0.05 * math.random(0,4)
	self.Budget.SavingParts = 0
	-- extra safety add-to-fixed-costs from 40-70%
	--self.Budget.ExtraFixedCostsSavingsPercentage = 0.4 + 0.10 * math.random(0,3)
	self.Budget.ExtraFixedCostsSavingsPercentage = 0

	self.archEnemyID = -1

	self.programmeLicencesInSuitcaseCount = 0
	self.programmeLicencesInArchiveCount = 0
	self.licencesToSell = {}
	self.blocksCount = 0
	self.maxTopicalityBlocksCount = 0
	self.coverage = 0

	self.currentAwardType = -1
	self.currentAwardStartTime = -1
	self.currentAwardEndTime = -1
	self.nextAwardType = -1
	self.nextAwardStartTime = -1
	self.nextAwardEndTime = -1
end

function DefaultAIPlayer:resume()
	-- during loading in of a savegame, this might be used by other
	-- elements, so better set it already
	_G["globalPlayer"] = self

	if (self.Strategy == nil) then
		self:LogInfo(self:typename() .. ": Resume Strategy")
		self.Strategy = DefaultStrategy()
	end

	if (self.TaskList[TASK_CHECKSIGNS] == nil) then
		self.TaskList[TASK_CHECKSIGNS] = TaskCheckSigns()
	end
	if (self.TaskList[TASK_ROOMAGENCY] == nil) then
		self.TaskList[TASK_ROOMAGENCY] = TaskRoomAgency()
	end
	if (self.TaskList[TASK_SCRIPTS] == nil) then
		self.TaskList[TASK_SCRIPTS] = TaskScripts()
	end
	if (self.TaskList[TASK_BETTY] == nil) then
		self.TaskList[TASK_BETTY] = TaskBetty()
	end
	if self.licencesToSell == nil then
		self.licencesToSell = {}
		self.blocksCount = 0
		self.maxTopicalityBlocksCount = 0
	end

	self:initParameters()

	-- savegames before the fair audience prediction: opponent qualities
	-- are no longer collected
	if self.Stats ~= nil then self.Stats.playerProgrammeQualities = nil end

	self:CleanUp()

	--TODO snippet can be removed after release
	--removes statistics with wrong type
	if self.Stats.BroadcastStatistics ~= nil then
		local st = self.Stats.BroadcastStatistics.hourlyProgrammeAudience
		if st ~=nil then
			local toRemove = {}
			for k,v in pairs(st) do
				--debugMsg("existing "..k)
				if v~=nil and type(v)=="number" then
					table.insert(toRemove, k)
					--debugMsg("remove "..k)
				end
			end
			for k,v in pairs(toRemove) do
				--debugMsg("removing "..v)
				st[v] = nil--.removeElement(st, v)
			end
		end
	end
end

function DefaultAIPlayer:initializeTasks()
	self.TaskList = {}
	self.TaskList[TASK_MOVIEDISTRIBUTOR]	= TaskMovieDistributor()
	self.TaskList[TASK_NEWSAGENCY]			= TaskNewsAgency()
	self.TaskList[TASK_ADAGENCY]			= TaskAdAgency()
	self.TaskList[TASK_SCHEDULE]			= TaskSchedule()
	self.TaskList[TASK_STATIONMAP]			= TaskStationMap()
	self.TaskList[TASK_BOSS]				= TaskBoss()
	self.TaskList[TASK_ROOMBOARD]			= TaskRoomBoard()
	self.TaskList[TASK_ROOMAGENCY]			= TaskRoomAgency()
	self.TaskList[TASK_CHECKSIGNS]			= TaskCheckSigns()
	self.TaskList[TASK_ARCHIVE]				= TaskArchive()
	self.TaskList[TASK_SCRIPTS]				= TaskScripts()
	self.TaskList[TASK_BETTY]				= TaskBetty()
	--when adding new tasks, they may have to be added in "resume" as well (save game compatibility)

	--TODO: WarteTask erstellen. Gehört aber in AIEngine
end


function DefaultAIPlayer:TickAnalyse()
	self.Stats:ReadStats()
end


function DefaultAIPlayer:OnGameBegins()
	self.Strategy:Start(self)

	--LOAD COMPATIBILITY
	if (self.Stats.SpotProfit == nil) then
		--spot statistics were renamed - prevent NPE
		self.Stats.SpotProfit = StatisticEvaluator()
		self.Stats.SpotProfitPerSpot = StatisticEvaluator()
		self.Stats.SpotPenalty = StatisticEvaluator()
		self.Stats.SpotPenaltyPerSpot = StatisticEvaluator()
		self.Stats.MovieQuality = StatisticEvaluator()
	end
	--END LOAD COMPATIBILITY

	if self.LogLevel >= LOG_DEBUG then
		self:LogDebug("--------------------")
		local se = StatisticEvaluator()
		for j = 0, 3 do
			self:LogInfo("run " .. j)
			for i = 0, 2 do
				se:AddValue(1 + i*2)
				self:LogDebug("added " .. i .. ".  AverageValue=" .. se.AverageValue .. "  minValue=" .. se.MinValue .. "  maxValue=" .. se.MaxValue .. "  TotalSum=" .. se.TotalSum .. "  CurrentValue=" .. se.CurrentValue .. "  Values=" .. se.Values)
			end
			se:Adjust()
			self:LogDebug("adjusted.  AverageValue=" .. se.AverageValue .. "  minValue=" .. se.MinValue .. "  maxValue=" .. se.MaxValue .. "  TotalSum=" .. se.TotalSum .. "  CurrentValue=" .. se.CurrentValue .. "  Values=" .. se.Values)
		end
		self:LogDebug("--------------------")
	end
end


function DefaultAIPlayer:OnInit()
	self.Strategy:Start(self)

	--on start, schedule should be high priority
	playerAI.TaskList[TASK_SCHEDULE].SituationPriority = 25
end


function DefaultAIPlayer:OnDayBegins()
	--ensure money value is correct for all onDayBegins-calls
	self.money = TVT:GetMoney()
	self.image = TVT:GetImage(TVT.ME)
	self.difficulty = MY.difficultyGUID

	if IsClassicMode() then
		-- midnight lies within the last broadcast hour of the evening,
		-- so only do the bookkeeping now - the day planning starts with
		-- the next workday (OnWorkdayBegins)
		self.Stats:OnDayBegins()
	else
		--just in case we missed a "OnGameBegins"
		self.Strategy:Start(self)

		self.Stats:OnDayBegins()

		self:PlanNewDay()
	end

	self:CleanUp()
end


-- classic mode: the workday begins (figure was sent to the boss)
function DefaultAIPlayer:OnWorkdayBegins()
	self.money = TVT:GetMoney()
	self.image = TVT:GetImage(TVT.ME)
	self.difficulty = MY.difficultyGUID
	--just in case we missed a "OnGameBegins"
	self.Strategy:Start(self)

	self:PlanNewDay()

	--the evening's broadcasts begin soon - plan them first
	self.TaskList[TASK_SCHEDULE].SituationPriority = 300
end


function DefaultAIPlayer:PlanNewDay()
	self.Strategy:UpdatePhase(self)

	--Strategie vorher anpassen / Aufgabenparameter anpassen
	for k,v in pairs(self.TaskList) do
		v:AdjustmentsForNextDay()
	end

	self.Budget:CalculateNewDayBudget()

	for k,v in pairs(self.TaskList) do
		v:OnDayBegins()
	end
end


-- classic mode: the engine refuses all figure commands during closing
-- time, the night and until the figure reached its boss at workday
-- start. The figure gets moved by the engine meanwhile, so a running
-- task is abandoned and a fresh one starts once commands are allowed.
function DefaultAIPlayer:IsFigureLocked()
	if TVT.IsFigureCommandLocked() ~= 1 then
		-- unlocked: OnTick continues with Tick() -> TickProcessTask(),
		-- which starts the normal task selection when no task exists yet
		-- (classic game start) or the aborted one is finished
		self.figureLocked = false
		return false
	end

	if not self.figureLocked then
		self.figureLocked = true
		if self.CurrentTask ~= nil then
			self:LogInfo("Figure locked (closing time) - aborting task " .. self.CurrentTask:typename())
			-- a cancelled task is replaced by the next one once commands
			-- are allowed again (TickProcessTask); keep it as CurrentTask
			-- as room/target events are still forwarded to it
			self.CurrentTask:SetAbort()
		end
	end
	return true
end


-- a player just went bankrupt
function DefaultAIPlayer:OnPlayerGoesBankrupt(playerID)
	playerID = tonumber(playerID)
	if playerID < 1 or playerID > 4 then
		return
	end

	-- forget what we learnt about the old channel
	self.Stats:GetOpponentMemory()[playerID] = nil
	self.Stats:GetOpponentHabits()[playerID] = nil
end


function DefaultAIPlayer:OnMoneyChanged(value, reason, reference)
	value = tonumber(value)
	--multiple fixed-costs events trigger unnecessary calls; but modifying the current value would result
	--in invalid value (after onDayBegins)
	self.money = TVT:GetMoney()
	self.Budget:OnMoneyChanged(value, reason, reference)
	for k,v in pairs(self.TaskList) do
		v:OnMoneyChanged(value, reason, reference)
	end
end


function DefaultAIPlayer:AddRequisition(requisition)
	table.insert(self.Requisitions, requisition)
end


function DefaultAIPlayer:RemoveRequisition(requisition)
	local index = table.getIndex(self.Requisitions, requisition)
	if (index ~= -1) then
		table.remove(self.Requisitions, index)
	end
end


function DefaultAIPlayer:RemoveRequisitionByReason(reason)
	if self.Requisitions == nil then return; end

	local removeList = {}
	for k,v in pairs(self.Requisitions) do
		if v.reason and v.reason == reason then
			table.insert(removeList, v)
		end
	end

	for k,v in pairs(removeList) do
		self:RemoveRequisition(v)
	end
end


function DefaultAIPlayer:GetRequisitionPriority(taskId)
	local prio = 0
	for k,v in pairs(self.Requisitions) do
		if (v.TaskId == taskId and v:CheckActuality()) then
			prio = prio + v.Priority
		end
	end

	return prio
end


function DefaultAIPlayer:GetRequisitionsByTaskId(taskId, ignoreActuality)
	local result = {}

	for k,v in pairs(self.Requisitions) do
		if (v.TaskId == taskId and (v:CheckActuality() or ignoreActuality == true)) then
			table.insert(result, v)
		end
	end

	return result
end


function DefaultAIPlayer:GetRequisitionsByOwner(TaskOwnerId, ignoreActuality)
	local result = {}

	for k,v in pairs(self.Requisitions) do
		if (v.TaskOwnerId == TaskOwnerId and (v:CheckActuality() or ignoreActuality == true)) then
			table.insert(result, v)
		end
	end

	return result
end


-- the opponent to sabotage: the strongest one by public information
-- (past audience share and image, AIEvaluate.PickSabotageTarget)
function DefaultAIPlayer:GetArchEnemyId()
	local opponents = {}
	for playerID = 1, 4 do
		if playerID ~= TVT.ME then table.insert(opponents, playerID) end
	end
	local env = {
		day = TVT.GetDay(),
		hour = TVT:GetDayHour(),
		getPastShare = function(playerID, day, hour) return TVT.GetPastAudienceShare(playerID, day, hour) end,
		image = function(playerID) return TVT:GetImage(playerID) end
	}
	local target = AIEvaluate.PickSabotageTarget(env, opponents)
	if target > 0 then
		self.archEnemyID = target
	elseif not self.archEnemyID or self.archEnemyID <= 0 then
		repeat
			self.archEnemyID = math.random(1, 4)
		until self.archEnemyID ~= TVT.ME
	end
	return self.archEnemyID
end


-- the opponent the next sabotage aims at (always the strongest one)
function DefaultAIPlayer:GetNextEnemyId()
	return self:GetArchEnemyId()
end

function DefaultAIPlayer:CleanUp()
	self:LogDebug(self:typename() .. ": CleanUp")

	self:LogDebug("Requisitions (before): " .. table.count(self.Requisitions))

	-- iterate backwards so removing keeps the remaining indices valid
	for i = #self.Requisitions, 1, -1 do
		if (not self.Requisitions[i]:CheckActuality()) then
			table.remove(self.Requisitions, i)
			self:LogDebug("Requisition removed")
		end
	end

	local day = TVT.GetDay() - 2
	for hour = 0, 23 do
		MY:RemoveAIData("guessedaudience_" .. day .."_".. hour)
	end

	self:LogDebug("Requisitions (after): " .. table.count(self.Requisitions))
end

-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["LicencePerformance"] = class(SLFDataObject, function(c)
	SLFDataObject.init(c)	-- must init base!
	c.idToDataMap = {};

end)

function LicencePerformance:typename()
	return "LicencePerformance"
end

function LicencePerformance:addData(hour, broadcast, audienceResult)
	if broadcast~=nil then
		local src=broadcast:getSource()
		if broadcast.isType(TVT.Constants.BroadcastMaterialType.PROGRAMME) == 1 then
			local licence = broadcast.licence
			if (licence ~= nil and licence:GetRelativeTopicality() > 0.97) then
				--use referenceID for easy integration with archive task
				local licenceId = licence.GetReferenceID()
				--aggreagate series results (easier for selling, more genre data in one place)
				if licence:HasParentLicence() > 0 then
					local parent = licence:GetParentLicence()
					if parent ~= nil then
						licenceId = parent.GetReferenceID()
					end
				end
				local data = self.idToDataMap[licenceId]
				if data == nil then
					data = {
						licenceId = licenceId;
						genre = licence.GetGenre(); --for potential genre performance analysis
						best = -2; --global best quote
						worst = 2; --global worst quote
						hourAvg = {}; --quote per hour (genre performance)
					}
					self.idToDataMap[licenceId] = data
				end
				local quote = audienceResult.GetAudienceQuotePercentage(-1)
				if data.best < quote then
					data.best = quote
				end
				if data.worst > quote then
					data.worst = quote
				end
				local ha = data.hourAvg[hour]
				if (ha == nil) then
					data.hourAvg[hour] = quote
				else
					--favouring current value is OK
					data.hourAvg[hour] = (ha + quote)/2.0
				end
			end
		end
	end
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<

-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["BusinessStats"] = class(SLFDataObject, function(c)
	SLFDataObject.init(c)	-- must init base!
	c.Audience = nil;
	c.BroadcastStatistics = nil;
	c.SpotProfit = nil;
	c.SpotProfitPerSpot = nil;
	c.SpotPenalty = nil;
	c.SpotPenaltyPerSpot = nil;
	c.MoviePricePerBlockAcceptable = nil;
	c.SeriesPricePerBlockAcceptable = nil;
	c.MovieQualityAcceptable = nil;
	c.SeriesQualityAcceptable = nil;
	c.PerformanceData = nil

	-- opponent strength by playerID and hour (1 based), learnt from their
	-- past audience (AIEvaluate.UpdateOpponentMemory)
	c.opponentStrength = {}

	c.lastStatsReadMinute = -1
end)

function BusinessStats:typename()
	return "BusinessStats"
end

function BusinessStats:Initialize()
	self.Audience = StatisticEvaluator()
	self.BroadcastStatistics = BroadcastStatistics()
	self.SpotProfit = StatisticEvaluator()
	self.SpotProfitPerSpot = StatisticEvaluator()
	self.SpotPenalty = StatisticEvaluator()
	self.SpotPenaltyPerSpot = StatisticEvaluator()
	self.MoviePricePerBlockAcceptable = StatisticEvaluator()
	self.SeriesPricePerBlockAcceptable = StatisticEvaluator()
	self.MovieQualityAcceptable = StatisticEvaluator()
	self.SeriesQualityAcceptable = StatisticEvaluator()
	if self.PerformanceData == nil then
		self.PerformanceData = LicencePerformance()
	end

	self.opponentStrength = {}
end


-- opponent strength memory (created for old savegames without it)
function BusinessStats:GetOpponentMemory()
	if self.opponentStrength == nil then self.opponentStrength = {} end
	return self.opponentStrength
end


-- opponent habits (target group profile per hour, genres per hour class;
-- AIEvaluate.UpdateOpponentGroups), created for old savegames without them
function BusinessStats:GetOpponentHabits()
	if self.opponentHabits == nil then self.opponentHabits = {} end
	return self.opponentHabits
end

function BusinessStats:OnDayBegins()
	self.Audience:Adjust()
	self.SpotProfit:Adjust()
	self.SpotProfitPerSpot:Adjust()
	self.SpotPenalty:Adjust()
	self.SpotPenaltyPerSpot:Adjust()
	self.MoviePricePerBlockAcceptable:Adjust()
	self.SeriesPricePerBlockAcceptable:Adjust()
	self.MovieQualityAcceptable:Adjust()
	self.SeriesQualityAcceptable:Adjust()
end

function BusinessStats:ReadStats()
	local player = getAIPlayer()
	local hour = player.hour
	local minute = player.minute
	-- classic mode: nothing is broadcast outside the evening window
	if self.lastStatsReadMinute ~= minute and TVT.Rules.IsBroadcastHour(hour) ~= 1 then
		self.lastStatsReadMinute = minute
	end
	if self.lastStatsReadMinute ~= minute then
		-- read in new audience stats
		if minute == 0 then
			--local currentBroadcast = TVT.GetCurrentNewsShow()
			local currentAudience = TVT.GetCurrentNewsAudience().GetTotalSum()
			local currentAttraction = TVT.GetCurrentNewsAudienceAttraction()
			self.BroadcastStatistics:AddBroadcast(TVT.GetDay(), hour, TVT.Constants.BroadcastMaterialType.NEWSSHOW, currentAttraction, currentAudience)
		end
		if minute == 5 then
			--TODO store genre attraction based on max topicality
			local currentBroadcast = TVT.GetCurrentProgramme()
			--debugMsg("top "..currentBroadcast.getSource().GetTopicality() .." "..currentBroadcast.getSource().GetMaxTopicality().." "..currentBroadcast.getSource().getGenre())
			local currentAudienceResult = TVT.GetCurrentProgrammeAudienceResult()
			local currentAudience = currentAudienceResult.Audience.GetTotalSum()
			local currentAttraction = TVT.GetCurrentProgrammeAudienceAttraction()
			self.BroadcastStatistics:AddBroadcast(TVT.GetDay(), hour, TVT.Constants.BroadcastMaterialType.PROGRAMME, currentAttraction, currentAudienceResult)

			if self.PerformanceData == nil then
				self.PerformanceData = LicencePerformance()
			end
			self.PerformanceData:addData(hour, currentBroadcast, currentAudienceResult)


			self.Audience:AddValue(currentAudience)
			--debugMsg("BusinessStats: Audience (current="..self.Audience.CurrentValue.."  avg=" .. self.Audience.AverageValue .. "  min/max=" .. self.Audience.MinValue .. " - " .. self.Audience.MaxValue .. ")")


			-- how well did we predict this hour?
			local task = player.TaskList[_G["TASK_SCHEDULE"]]
			if task ~= nil and task.TrackPredictionAccuracy ~= nil then
				task:TrackPredictionAccuracy(TVT.GetDay(), hour, currentAudience, currentAudienceResult.Audience)
			end

			-- learn the opponents' strength from the audience of the
			-- hour that just ended (like the statistics screen shows it)
			self:LearnOpponentStrength(TVT.GetDay(), hour - 1)
		end

		self.lastStatsReadMinute = minute
	end
end


function BusinessStats:AddSpot(spot)
	local profit = spot.GetProfit(TVT.ME)
	local penalty = spot.GetPenalty(TVT.ME)

	self.SpotProfit:AddValue(profit)
	self.SpotProfitPerSpot:AddValue(profit / spot.GetSpotCount())

	self.SpotPenalty:AddValue(penalty)
	self.SpotPenaltyPerSpot:AddValue(penalty / spot.GetSpotCount())
end


function BusinessStats:AddMovie(licence)
	local maxPrice = globalPlayer.TaskList[TASK_MOVIEDISTRIBUTOR].BudgetWholeDay * 0.75
	--add licences suiting to our potential limits
	if (CheckMovieBuyConditions(licence, maxPrice)) then
		if licence ~= nil then
			if licence.IsSingle() == 1 then
				self.MovieQualityAcceptable:AddValue( licence.GetQuality() )
				self.MoviePricePerBlockAcceptable:AddValue(licence:GetPricePerBlock(TVT.ME, TVT.Constants.BroadcastMaterialType.PROGRAMME))
			else
				self.SeriesQualityAcceptable:AddValue( licence.GetQuality() )
				self.SeriesPricePerBlockAcceptable:AddValue(licence:GetPricePerBlock(TVT.ME, TVT.Constants.BroadcastMaterialType.PROGRAMME))
			end
		end
	end
end


function BusinessStats:LearnOpponentStrength(day, hour)
	local fixedDay, fixedHour = FixDayAndHour(day, hour)
	-- classic mode: nothing was broadcast outside the evening window
	if TVT.Rules.IsBroadcastHour(fixedHour) ~= 1 then return end
	local env = {
		me = TVT.ME,
		getPastShare = function(playerID, d, h) return TVT.GetPastAudienceShare(playerID, d, h) end,
		potentialShare = function(d, h) return TVT.getPotentialAudiencePercentage(d, h) end
	}
	if AIEvaluate.UpdateOpponentMemory(env, self:GetOpponentMemory(), fixedDay, fixedHour) then
		-- predictions for that hour used the old estimate
		TaskSchedule.ForgetPredictions(nil, fixedHour)
	end
	-- habits from the public statistics: target groups and genres
	local skill = getAIPlayer().Skill
	local habits = self:GetOpponentHabits()
	if AISkill.Uses(skill, "useOpponentGroups") or AISkill.Uses(skill, "useNiche") then
		env.getPastGroupAudience = function(playerID, d, h, group) return TVT.GetPastAudienceTargetGroup(playerID, d, h, group) end
		AIEvaluate.UpdateOpponentGroups(env, habits, fixedDay, fixedHour)
	end
	if TVT.GetPastProgrammeGenre ~= nil then
		for playerID = 1, 4 do
			if playerID ~= TVT.ME then
				AIEvaluate.RecordOpponentGenre(habits, playerID, fixedHour, TVT.GetPastProgrammeGenre(playerID, fixedDay, fixedHour))
			end
		end
	end
	-- the programme of that hour lost topicality
	local programme = MY.GetProgrammePlan().GetProgramme(fixedDay, fixedHour)
	if programme ~= nil then
		TaskSchedule.ForgetPredictions(programme.GetReferenceID(), nil)
	end
end


function BusinessStats:GetAverageQualityByLevel(level)
	-- todo: if still needed - sum up all averages of hours belonging to
	--       a level
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<


-- ###################################################################################################
-- Events die aus dem BlitzMax-Programm aufgerufen werden
-- ###################################################################################################

function getAIPlayer()
	if globalPlayer == nil then
		globalPlayer = DefaultAIPlayer()
		globalPlayer:initialize()

		globalPlayer.logs = {}
		_G["globalPlayer"] = globalPlayer --Macht "GlobalPlayer" als globale Variable verfügbar auch in eingebundenen Dateien
	end
	return globalPlayer
end

-- ##### EVENTS #####

function OnBossCalls(latestTimeString)
	--debugMsg("Boss calls me! " .. latestTimeString)
end

function OnBossCallsForced()
	--debugMsg("Boss calls me NOW!")
end

function OnPlayerGoesBankrupt(playerID)
	getAIPlayer():OnPlayerGoesBankrupt(playerID)
end


function OnMoneyChanged(value, reason, reference)
	if (aiIsActive) then
		getAIPlayer():OnMoneyChanged(value, reason, reference)
	end
end

function OnChat(fromID, message, chatType)
	debugMsg("got a message: " .. message .. "  sub:".. message:sub(0, 4))

	if (message:sub(0, 4) == "CMD_") then
		OnCommand( message:sub(5) )
	else
		debugMsg("got a message: " .. message)
		if (message == "stop") then
			aiIsActive = false
			--debugMsg("AI stopped!")
		elseif (message == "start") then
			aiIsActive = true
			--debugMsg("AI started!")
		end
	end
end


function OnCommand(command)
	local data = split(command, " ")
	local command

	if table.count(data) > 0 then
		command = data[1]
		debugMsg("  command: " .. command)
	end

	if (command == "forcetask") then
		if table.count(data) > 2 then
			local taskID = data[2]
			local priority = tonumber(data[3])
			getAIPlayer():ForceTask(taskID, priority)
			debugMsg("command forcetask executed.")
		else
			debugMsg("command forcetask failed: data missing.")
		end
	elseif (command == "visitBoss") then
		TVT.SendToChat("Go to boss now")
		TVT.DoGoToRoom(TVT.ROOM_BOSS_PLAYER_ME)
	elseif (message == "start") then
		aiIsActive = true
		--debugMsg("AI started!")
	end
end

function OnGameBegins()
	debugMsg("AI-Event: OnGameBegins")
	getAIPlayer():OnGameBegins()
end


function OnDayBegins()
	if (aiIsActive) then
		debugMsg("AI-Event: OnDayBegins")
		getAIPlayer():OnDayBegins()
	end

	for i=0, #globalPlayer.logs do
		debugMsg(globalPlayer.logs[i])
	end
	--reset
	globalPlayer.logs = {}
end


-- classic mode: the workday begins (17:00)
function OnWorkdayBegins()
	if (aiIsActive) then
		debugMsg("AI-Event: OnWorkdayBegins")
		getAIPlayer():OnWorkdayBegins()
	end
end


function OnInit()
	if (aiIsActive) then
		getAIPlayer():OnInit()
	end
end



function OnProgrammeLicenceAuctionGetOutbid(licence, bid, bidderID)
	debugMsg("Outbid on auction: " .. licence.GetTitle() .. " (bid " .. tostring(bid) .. ")")
	-- go back and bid again while below our highest bid
	if (aiIsActive) then
		TaskMovieDistributor.OnOutbid(licence, tonumber(bid) or 0)
	end
end

function OnProgrammeLicenceAuctionWin(licence, bid)
	--todo
	debugMsg("TODO: Won auction: " .. licence.GetTitle())
end

function OnPublicAuthoritiesConfiscateProgrammeLicence(confiscatedLicence, targetLicence)
	--todo
	debugMsg("Programme licence confiscated: " .. confiscatedLicence.GetTitle())
end


function OnAchievementCompleted(achievement)
	--debugMsg("OnAchievementCompleted")
	if (aiIsActive) then
		getAIPlayer():OnAchievementCompleted(achievement)
	end
end


function OnWonAward(award)
	--debugMsg("OnWonAward")
	if (aiIsActive) then
		getAIPlayer():OnWonAward(award)
	end
end


function OnLeaveRoom()
	--debugMsg("OnLeaveRoom")
end

-- figure approached the target room - will try to open the door soon
function OnReachRoom(roomId)
	roomId = tonumber(roomId) --incoming roomId is "string"
	--debugMsg("OnReachRoom" .. roomId)
end

-- figure is now trying to enter this room ("open door")
-- this is used for "gotoRoom"-jobs to decide weather to wait or not
-- at an occupied room
function OnBeginEnterRoom(roomId, result)
	roomId = tonumber(roomId) --incoming roomId is "string"

	--debugMsg("OnBeginEnterRoom" .. roomId .. " result=" .. result)
	if (aiIsActive) then
		getAIPlayer():OnBeginEnterRoom(roomId, result)
	end
end

-- figure is now in this room
function OnEnterRoom(roomId)
	roomId = tonumber(roomId) --incoming roomId is "string"

	if (aiIsActive) then
		local player = getAIPlayer()
		player:OnEnterRoom(roomId)

		-- when visiting the boss or betty, update sammy information
		if roomId == TVT.ROOM_BOSS_PLAYER_ME then
			--debugMsg("Visiting my boss", true)

			player.currentAwardType = TVT.bo_GetCurrentAwardType()
			player.currentAwardStartTime = tonumber(TVT.bo_GetCurrentAwardStartTimeString())
			player.currentAwardEndTime = tonumber(TVT.bo_GetCurrentAwardEndTimeString())

			player.nextAwardType = TVT.bo_GetNextAwardType()
			player.nextAwardStartTime = tonumber(TVT.bo_GetNextAwardStartTimeString())
			player.nextAwardEndTime = tonumber(TVT.bo_GetNextAwardEndTimeString())
		end
	end
	
	-- prepone next "onTick" as we are ready to do something now
	--TVT.ScheduleNextOnTick()
	-- alternative: 
	-- already start with the current task (run 1 TickProcessTask()
	--if (aiIsActive) then
	--	player:Tick()
	--end
end

-- figure is now at the desired target
function OnReachTarget(target, targetText)
	--debugMsg("OnReachTarget")
	if (aiIsActive) then
		getAIPlayer():OnReachTarget()
	end
end

-- called when forced by game logic to do the next task
function OnForceNextTask(timeGone)
	debugMsg("OnForceNextTask")
	if (aiIsActive) then
		getAIPlayer():ForceNextTask()
	end
end

-- called before "reloading" a script
function OnSaveState(timeGone)
	debugMsg("Serializing AI data")
	SLFManager.StoreDefinition.Player = getAIPlayer()
	return SLFManager:save()
end

function OnLoadState(data)
	SLFManager:load(data)
	if SLFManager.LoadedData.Player:typename() == "DefaultAIPlayer" then
		debugMsg("Successfully restored AI state!")
		_G["globalPlayer"] = SLFManager.LoadedData.Player
	else
		debugMsg("Restoring AI state failed!")
	end
	local player = _G["globalPlayer"]

	player.hour = TVT:GetDayHour()
	player.minute = TVT:GetDayMinute()
	player.gameDay = TVT:GetDaysRun() + 1
	player.minutesGone = TVT:GetTimeGoneInMinutes()
	player.money = TVT:GetMoney()
end

-- called when "saving" a game
function OnSave(timeGone)
	return OnSaveState()
end

function OnLoad(data)
	OnLoadState(data)
end


function OnRealTimeSecond(millisecondsPassed)
	--if (aiIsActive) then
		--getAIPlayer():Tick()
	--end
end


-- called by main loop or AI thread within blitzmax code
function Update()
	debugMsg("next count = "  .. TVT.GetNextEventCount())

	-- AI deactivated / (game) paused?
	if TVT.IsActive() == 0 then
		return
	end

	-- process all happened events

--	local nextEvent
--	if MY.GetNextEventCount() > 0 then
	local nextEvent = TVT.PopNextEvent()
	if nextEvent == nil then
--		MY.sleep(1)
		debugMsg("next is nil")
		return false
	else
		debugMsg("next is OK")
	end

--	while nextEvent do
	--	debugMsg("nextEvent: name=" .. nextEvent.name .. "  data=" .. nextEvent.data)

		--if nextEvent.name ...

		--OnTick
		--OnMinute
		--	...

		--nextEvent = MY.PopNextEvent()
--	end
	return
end


function OnTick(realTimeGone, gameTimeGone, systemTicks, totalTicks)
	--systemTicks = ticks by the system alone (here: "onMinute")
	--totalTicks = ticks by system, "real time second" and AI-scheduled ticks
	--debugMsg("OnTick  gameTime:" .. gameTimeGone .." realTime:" .. realTimeGone .. "  systemTicks:" .. systemTicks .. "  totalTicks:" .. totalTicks .."  gameMinute:" .. TVT.GetDayMinuteForTime(gameTimeGone) .. "  mainThread's gameMinute:" .. TVT.GetDayMinute())
	getAIPlayer().WorldTicks = tonumber(totalTicks)


	if (aiIsActive) then
		-- classic mode: no actions while the figure is locked (night)
		if getAIPlayer():IsFigureLocked() then
			return
		end

		-- run tick analyze (read/save stats)
		-- also run 1 TickProcessTask()
		getAIPlayer():Tick()

		-- 1 Task processing is done already in "Tick()"
		-- with higher brain speed there is a higher chance
		-- for doing another tick
		if math.random(1,10) <= getAIPlayer().Skill.brainSpeed then
			getAIPlayer():TickProcessTask()
		end
	end
end


function OnMinute(number)
	--param "number" is passed as string
	local player = getAIPlayer()
	local minute = tonumber(number)
	player.minute = minute
	player.minutesGone = player.minutesGone + 1
	if minute == 0 then
		player.hour = TVT:GetDayHour()
		if player.hour == 0 then
			player.gameDay = TVT:GetDaysRun() + 1
		end
		player:UpdateCrisis()
		player:UpdateWinMode()
	end

	-- playing to win: off to Betty's door with the dinner (TaskBetty.IsDinnerRace)
	if minute == TaskBetty.RACE_MINUTE and player.hour == TaskBetty.RACE_HOUR and player.playToWin then
		local betty = player.TaskList[_G["TASK_BETTY"]]
		if betty and betty:IsRacing() and player.CurrentTask ~= betty then player:ForceNextTask() end
		-- benchmark: how often the race starts without the dinner in hand
		if player.phase == "win" then
			if betty and betty:IsRacing() then TaskSchedule.CountDecision(nil, "raceWithDinner")
			else TaskSchedule.CountDecision(nil, "raceNoDinner") end
		end
	end

	if minute == 6 then
		local task = player.TaskList[_G["TASK_SCHEDULE"]]
		if task then
			--no base priority for scheduling
			--activate task every hour (without force)
			--as a consequence ads for the current programme should always be "optimal"
			task.SituationPriority = 300

--[[
			-- on xx:06 check if there is an unsatisfiable ad planned for this hour
			if TVT:CurrentAdvertisementRequirementsPassed() == TVT.RESULT_FAILED then
				--debugMsg("#recognized failing ad")
				task.SituationPriority = 200
				if player.CurrentTask ~= nil and player.CurrentTask.typename() ~= task.typename() then
					player:ForceNextTask()
				end
			--the following block was never active
			--idea: if audience is higher than guessed, try rescheduling (better ad)
			--however impact will be small - guessed audience is less relevant than
			--audience required by ad (reschedule if there is a better ad available)
			elseif task.guessedAudienceHour ~= nil then
				local guessed = task.guessedAudienceHour[player.hour]
				if guessed ~= nil then
					local actualSum = TVT.GetCurrentProgrammeAudienceResult().Audience.GetTotalSum()
					local guessedSum = guessed.GetTotalSum()
					if actualSum > guessedSum * 1.25 then
						debugMsg("#recognized higher audience")
						task.SituationPriority = 200
						if player.CurrentTask ~= nil and player.CurrentTask.typename() ~= task.typename() then
							player:ForceNextTask()
						end
					end
				end
			end

			--TODO handle outage as well (should not happen with current scheduling)
			--local broadcast = TVT.GetCurrentAdvertisement()
			--if broadcast ~= nil then...
			--if broadcast.isType(TVT.Constants.BroadcastMaterialType.ADVERTISEMENT) == 1 then
--]]
		end
	end
end

function OnMalfunction()
	debugMsg("OnMalfunction")
	local task = getAIPlayer().TaskList[_G["TASK_SCHEDULE"]]
	task.SituationPriority = 10
end

--TVTMoviePurchase
--	BudgetWeight = 7
--	BasePriority = 8

--TVTNewsAgency
--	BudgetWeight = 3
--	BasePriority = 8

--TVTAdAgency
--	BudgetWeight = 0
--	BasePriority = 8

--TVTScheduling
--	BudgetWeight = 0
--	BasePriority = 10

--TVTStations
--	BudgetWeight = 2
--	BasePriority = 3

--TVTBettyTask
--	BudgetWeight = 1
--	BasePriority = 2

--TVTBossTask
--	BudgetWeight = 0
--	BasePriority = 5

--TVTArchive
--	BudgetWeight = 0
--	BasePriority = 3


--TVT.addLog(text)