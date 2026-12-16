-- File: TaskBetty
-- Presents for Betty: buy the present worth most (AIEvaluate.PresentWorth)
-- in the supermarket, give it in Betty's room on the next visit. Only
-- what a human sees is used: prices and how often a present was given
-- (supermarket), the own love and image, own finances.
-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["TaskBetty"] = class(AITask, function(c)
	AITask.init(c)	-- must init base!
	c.Id = _G["TASK_BETTY"]
	c.TargetRoom = TVT.ROOM_SUPERMARKET
	c.BudgetWeight = 0
	c.BasePriority = 0
	c.NeededInvestmentBudget = 0
	c.InvestmentPriority = 0
	-- money is checked by AIEvaluate.PresentWorth (reserve of fixed costs)
	c.RequiresBudgetHandling = false

	-- plain data only (saved): present index -> own count since the last
	-- negative present (dinner gains with every own dinner)
	c.ownGivenCounts = {}
	-- the present worth buying (index, -1 none), planned once an hour
	c.wantedPresent = -1
	c.wantedWorth = 0
	c.planHour = -1
	-- day Betty rejected the present (dinner once a day for all channels,
	-- novel once a day per channel): try again tomorrow
	c.rejectedDay = -1
	-- day of the last own dinner (playing to win: the dinner comes first)
	c.dinnerDay = -1
	-- for the benchmark
	c.presentsGiven = 0
	c.presentSpend = 0
end)

function TaskBetty:typename()
	return "TaskBetty"
end


-- situation priority while carrying a present (go to Betty soon) and
-- for a planned purchase (scaled by how much it is worth)
TaskBetty.CARRY_PRIORITY = 6
TaskBetty.BUY_PRIORITY = 2
TaskBetty.BUY_PRIORITY_MAX = 5


function TaskBetty:Activate()
	self.carrying = TVT.be_getCurrentPresent() >= 0
	if self.carrying then
		self.TargetRoom = TVT.ROOM_BETTY
		self.GiveJob = JobGivePresent()
		self.GiveJob.Task = self
	else
		self.TargetRoom = TVT.ROOM_SUPERMARKET
		self.BuyJob = JobBuyPresent()
		self.BuyJob.Task = self
	end
end


function TaskBetty:GetNextJobInTargetRoom()
	getPlayer().onOwnFloor = false
	if self.carrying and self.GiveJob ~= nil and self.GiveJob.Status ~= JOB_STATUS_DONE then
		return self.GiveJob
	elseif not self.carrying and self.BuyJob ~= nil and self.BuyJob.Status ~= JOB_STATUS_DONE then
		return self.BuyJob
	end
	self:SetDone()
end


-- low in the early phase (money and reach first; not when playing to
-- win: the dinner chain should start early), higher late and when winning
TaskBetty.WIN_PRIORITY_MAX = 3
function TaskBetty:getStrategicPriority()
	local player = getPlayer()
	if player.phase == "early" and not player.playToWin then return 0.3 end
	local cap = 2
	if player.phase == "win" then cap = TaskBetty.WIN_PRIORITY_MAX end
	return math.min(cap, AIProfile.PhaseWeight(player.Personality, player.phase, "betty"))
end


function TaskBetty:getSituationPriority()
	local player = getPlayer()
	if TVT.be_getCurrentPresent() >= 0 then
		if self.rejectedDay == TVT.GetDay() then return 0 end
		return TaskBetty.CARRY_PRIORITY
	end
	self:PlanPresent()
	if self.wantedPresent < 0 then return 0 end
	local price = math.max(1, TVT.be_getPresentPrice(self.wantedPresent))
	return math.min(TaskBetty.BUY_PRIORITY_MAX, TaskBetty.BUY_PRIORITY * (1 + self.wantedWorth / price))
end


-- the env for AIEvaluate.PresentWorth from the own state and the
-- supermarket counts
function TaskBetty:GetPresentEnv()
	local player = getPlayer()
	local counts = self.ownGivenCounts or {}
	return {
		love = TVT.be_getInLove(),
		fixedCosts = (player.Budget and player.Budget.CurrentFixedCosts) or 0,
		personality = player.Personality,
		crisis = AIEvaluate.InCrisis(player),
		playToWin = player.playToWin == true,
		dinnerFirst = TaskBetty.DinnerFirst(player.phase, player.hour or 0, self.dinnerDay == TVT.GetDay()),
		givenCount = function(index) return math.max(0, TVT.be_getPresentGivenCount(index)) end,
		ownGivenCount = function(index) return counts[index] or 0 end
	}
end


-- playing to win, the dinner of the day comes first: in the morning if
-- none was given today (bench: also buying it in the evening for the
-- next day, carried over midnight, gave no more dinners)
function TaskBetty.DinnerFirst(phase, hour, givenToday)
	return phase == "win" and hour < AIEvaluate.WIN_DINNER_HOUR and not givenToday
end


-- the present worth most now (index, worth); -1 if none is worth it
function TaskBetty.BestPresent(env, presentCount, priceOf, money, image, phase)
	local best, bestWorth = -1, 0
	-- playing to win: the dinner of the day first (if worth it at all)
	if env.dinnerFirst then
		for index = 0, presentCount - 1 do
			local known = AIEvaluate.PRESENT_KNOWLEDGE[index]
			if known ~= nil and known.own then
				local worth = AIEvaluate.PresentWorth(env, { index = index, price = priceOf(index) }, money, image, phase)
				if worth > 0 then return index, worth end
			end
		end
	end
	for index = 0, presentCount - 1 do
		local worth = AIEvaluate.PresentWorth(env, { index = index, price = priceOf(index) }, money, image, phase)
		if worth > bestWorth then
			best, bestWorth = index, worth
		end
	end
	return best, bestWorth
end


-- plans the present to buy, at most once per game hour
function TaskBetty:PlanPresent(force)
	local player = getPlayer()
	local hourStamp = math.floor((player.minutesGone or 0) / 60)
	if not force and self.planHour == hourStamp then return end
	self.planHour = hourStamp
	local money = TVT:GetMoney()
	self.wantedPresent, self.wantedWorth = TaskBetty.BestPresent(self:GetPresentEnv(), TVT.be_getPresentCount(),
		function(index) return TVT.be_getPresentPrice(index) end,
		money, TVT:GetImage(TVT.ME), player.phase)
end


-- a present was accepted: own counts (a negative present resets them)
function TaskBetty:CountGiven(index)
	if self.ownGivenCounts == nil then self.ownGivenCounts = {} end
	local known = AIEvaluate.PRESENT_KNOWLEDGE[index]
	if known ~= nil and known.love < 0 then
		self.ownGivenCounts = {}
	else
		self.ownGivenCounts[index] = (self.ownGivenCounts[index] or 0) + 1
	end
	self.presentsGiven = (self.presentsGiven or 0) + 1
	MY.SetAIStringData("bettyPresents", tostring(self.presentsGiven))
	if known ~= nil and known.own then
		self.dinnerDay = TVT.GetDay()
		self.dinnersGiven = (self.dinnersGiven or 0) + 1
		MY.SetAIStringData("bettyDinners", tostring(self.dinnersGiven))
	end
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<


-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobBuyPresent"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)

function JobBuyPresent:typename()
	return "JobBuyPresent"
end

function JobBuyPresent:Prepare(pParams)
end

function JobBuyPresent:Tick()
	local task = self.Task
	-- prices and money as they are now
	task:PlanPresent(true)
	local index = task.wantedPresent
	if index >= 0 then
		local price = TVT.be_getPresentPrice(index)
		local result = TVT.be_buyPresent(index)
		if result == TVT.RESULT_OK then
			task.presentSpend = (task.presentSpend or 0) + price
			MY.SetAIStringData("bettySpend", tostring(task.presentSpend))
			self:LogInfo(string.format("BETTY bought present %d for %d (worth %.0f, love %d)", index, price, task.wantedWorth, TVT.be_getInLove()))
			-- go to Betty soon
			task.rejectedDay = -1
		else
			self:LogInfo("BETTY could not buy present " .. index .. " (result " .. tostring(result) .. ")")
		end
	end
	task.wantedPresent = -1
	task.planHour = -1
	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<


-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobGivePresent"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)

function JobGivePresent:typename()
	return "JobGivePresent"
end

function JobGivePresent:Prepare(pParams)
end

function JobGivePresent:Tick()
	local task = self.Task
	local index = TVT.be_getCurrentPresent()
	local loveBefore = TVT.be_getInLove()
	local result = TVT.be_givePresent()
	if result == TVT.RESULT_OK then
		task:CountGiven(index)
		-- the observed effect (the game does not show the present's value)
		self:LogInfo(string.format("BETTY gave present %d: love %d -> %d", index, loveBefore, TVT.be_getInLove()))
	elseif result == TVT.RESULT_NOTALLOWED then
		-- one per day: keep it and come back tomorrow
		task.rejectedDay = TVT.GetDay()
		self:LogInfo("BETTY rejected present " .. index .. " today")
	end
	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
