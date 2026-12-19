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


-- Betty's office with a present, else the supermarket
function TaskBetty.TargetRoomFor(carrying)
	if carrying then return TVT.ROOM_BETTY end
	return TVT.ROOM_SUPERMARKET
end


function TaskBetty:Activate()
	self.carrying = TVT.be_getCurrentPresent() >= 0
	self.TargetRoom = TaskBetty.TargetRoomFor(self.carrying)
	if self.carrying then
		self.GiveJob = JobGivePresent()
		self.GiveJob.Task = self
	else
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
	local carried = TVT.be_getCurrentPresent()
	if carried >= 0 then
		if self.rejectedDay == TVT.GetDay() then return 0 end
		-- with the switch on: the dinner for tomorrow (own dinner given today)
		if player.playToWin and TaskBetty.IsDinner(carried) and self.dinnerDay == TVT.GetDay() then return 0 end
		return TaskBetty.CARRY_PRIORITY
	end
	self:PlanPresent()
	if self.wantedPresent < 0 then return 0 end
	local price = math.max(1, TVT.be_getPresentPrice(self.wantedPresent))
	return math.min(TaskBetty.BUY_PRIORITY_MAX, TaskBetty.BUY_PRIORITY * (1 + self.wantedWorth / price))
end


-- playing to win, the AI carries the dinner to Betty's door before her
-- office opens (9:00) and goes in at once: Betty takes one dinner a day
-- for all channels, the first one. Bench: all AIs came between 9:02 and
-- 9:16, the win AI got the dinner on about every fourth day.
TaskBetty.RACE_PRIORITY = 1000
TaskBetty.RACE_HOUR = 8
TaskBetty.RACE_MINUTE = 40
-- minutes to wait in front of the closed door, minutes between tries
TaskBetty.RACE_WAIT_MINUTES = 25
TaskBetty.RACE_REDO_MINUTES = 1


function TaskBetty.IsDinner(index)
	local known = AIEvaluate.PRESENT_KNOWLEDGE[index]
	return known ~= nil and known.own == true
end


-- whether to race for today's dinner now (switch on - in every phase,
-- also in a crisis -, carrying the dinner, none given or rejected today;
-- from RACE_HOUR:RACE_MINUTE until Betty's office closes after 16:59)
function TaskBetty.IsDinnerRace(playToWin, hour, minute, carryingDinner, givenToday, rejectedToday)
	if not playToWin or not carryingDinner or givenToday or rejectedToday then return false end
	if hour == TaskBetty.RACE_HOUR then return (minute or 0) >= TaskBetty.RACE_MINUTE end
	return hour > TaskBetty.RACE_HOUR and hour <= 16
end


-- buying the dinner with the switch on (any phase): empty hands and the
-- planned present is the dinner (TaskBetty.WinPresentRule: before 9:00
-- and from 16:00 only the dinner, in the morning the dinner first)
TaskBetty.DINNER_BUY_PRIORITY = 200
function TaskBetty.IsDinnerBuy(playToWin, carrying, wantedPresent)
	return playToWin and not carrying and wantedPresent ~= nil and TaskBetty.IsDinner(wantedPresent)
end


function TaskBetty:IsRacing()
	local player = getPlayer()
	local today = TVT.GetDay()
	return TaskBetty.IsDinnerRace(player.playToWin == true, player.hour or 0, player.minute or 0,
		TaskBetty.IsDinner(TVT.be_getCurrentPresent()), self.dinnerDay == today, self.rejectedDay == today)
end


-- override: while racing for the dinner the closed door does not lower
-- the priority, and the AI waits at the door and tries every minute
function TaskBetty:RecalcPriority()
	local player = getPlayer()
	-- the room it goes to now (Activate sets it only when the task starts):
	-- with a stale Betty office the closed door (17:00-9:00) lowered the
	-- priority of buying tomorrow's dinner in the supermarket to 0.2
	-- (not while running: its jobs go to the room chosen on Activate)
	if getPlayer().CurrentTask ~= self then self.TargetRoom = TaskBetty.TargetRoomFor(TVT.be_getCurrentPresent() >= 0) end
	AITask.RecalcPriority(self)
	-- with the switch on the dinner for the next morning is bought in every
	-- phase (missing a day costs the chain about a day; bench c5: 3.5 days
	-- missed a game, mostly outside the win phase)
	if TaskBetty.IsDinnerBuy(player.playToWin == true, TVT.be_getCurrentPresent() >= 0, self.wantedPresent)
	   and TVT.TimeToMinutes(TVT.GetRoomBlockedTimeString(self.TargetRoom)) < 1 then
		self.CurrentPriority = math.max(self.CurrentPriority, TaskBetty.DINNER_BUY_PRIORITY)
	end
	if self:IsRacing() then
		self.CurrentPriority = TaskBetty.RACE_PRIORITY
		self.WaitBlockedMinutes = TaskBetty.RACE_WAIT_MINUTES
		self.GoToRedoMinutes = TaskBetty.RACE_REDO_MINUTES
	else
		self.WaitBlockedMinutes = nil
		self.GoToRedoMinutes = nil
	end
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
		presentRule = TaskBetty.WinPresentRule(player.playToWin == true, player.hour or 0, self.dinnerDay == TVT.GetDay()),
		givenToday = function(index) return self.givenDays ~= nil and self.givenDays[index] == TVT.GetDay() end,
		givenCount = function(index) return math.max(0, TVT.be_getPresentGivenCount(index)) end,
		ownGivenCount = function(index) return counts[index] or 0 end
	}
end


-- with the switch on (every phase), which presents to buy now (only one
-- can be carried):
-- "dinner" outside Betty's office hours (for her next opening, see
-- IsDinnerRace) and from WIN_LAST_PRESENT_HOUR on (no other present can
-- be given today any more); "dinnerFirst" in the morning if none was given
-- today; else "others" (not the dinner: given today, or after noon a rival
-- had it - carried all day it would block all other presents; neither a
-- second novel of the day, env.givenToday).
-- nil: switch off, any present.
function TaskBetty.WinPresentRule(playToWin, hour, givenToday)
	if not playToWin then return nil end
	if hour < 9 or hour >= AIEvaluate.WIN_LAST_PRESENT_HOUR then return "dinner" end
	if not givenToday and hour < AIEvaluate.WIN_DINNER_HOUR then return "dinnerFirst" end
	return "others"
end


-- the present worth most now (index, worth); -1 if none is worth it
function TaskBetty.BestPresent(env, presentCount, priceOf, money, image, phase)
	local best, bestWorth = -1, 0
	local rule = env.presentRule
	-- playing to win: the dinner first (if worth it at all), or only it
	if rule == "dinner" or rule == "dinnerFirst" then
		for index = 0, presentCount - 1 do
			if TaskBetty.IsDinner(index) then
				local worth = AIEvaluate.PresentWorth(env, { index = index, price = priceOf(index) }, money, image, phase)
				if worth > 0 then return index, worth end
			end
		end
		if rule == "dinner" then return best, bestWorth end
	end
	for index = 0, presentCount - 1 do
		local known = AIEvaluate.PRESENT_KNOWLEDGE[index]
		local rejected = rule == "others" and (TaskBetty.IsDinner(index)
			or (known ~= nil and known.oncePerDay and env.givenToday ~= nil and env.givenToday(index)))
		if not rejected then
			local worth = AIEvaluate.PresentWorth(env, { index = index, price = priceOf(index) }, money, image, phase)
			if worth > bestWorth then
				best, bestWorth = index, worth
			end
		end
	end
	return best, bestWorth
end


function TaskBetty.HourStamp(day, hour)
	return day * 24 + hour
end


-- plans the present to buy, at most once per game hour
function TaskBetty:PlanPresent(force)
	local player = getPlayer()
	-- the clock hour (the present rules change on full hours, eg. the
	-- dinner for tomorrow from 16:00; minutesGone / 60 did not match them)
	local hourStamp = TaskBetty.HourStamp(TVT.GetDay(), player.hour or 0)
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
	if self.givenDays == nil then self.givenDays = {} end
	self.givenDays[index] = TVT.GetDay()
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
			if TaskBetty.IsDinner(index) then TaskSchedule.CountDecision(nil, "dinnerBuy") end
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
