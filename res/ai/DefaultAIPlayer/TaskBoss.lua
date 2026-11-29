-- File: TaskBoss
-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["TaskBoss"] = class(AITask, function(c)
	AITask.init(c)	-- must init base!
	c.Id = _G["TASK_BOSS"]
	c.TargetRoom = TVT.ROOM_BOSS_PLAYER_ME
	c.BudgetWeight = 0
	c.BasePriority = 1
	c.NeededInvestmentBudget = 0
	c.InvestmentPriority = 0

	c.GuessCreditAvailable = 100000
	c.TryToGetCredit = 0
	c.TryToRepayCredit = 0
	c.LastMoodLevel = 5
end)


function TaskBoss:typename()
	return "TaskBoss"
end


function TaskBoss:getStrategicPriority()
	local player = getPlayer()
	if not player.onOwnFloor then
		return 0.0
	end
	return 1.0
end


function TaskBoss:Activate()
	-- Was getan werden soll:
	self.CheckCreditJob = JobCheckCredit()
	self.CheckCreditJob.Task = self
	--self.LogLevel = LOG_TRACE
end


function TaskBoss:GetNextJobInTargetRoom()
	if (self.CheckCreditJob.Status ~= JOB_STATUS_DONE) then
		return self.CheckCreditJob
	end

	self:SetDone()
end


-- whether credit follows need (AIEvaluate.CreditNeed/CreditRepay):
-- skill switch useROIExpansion
function TaskBoss.UsesCreditNeed()
	local player = getPlayer()
	return player ~= nil and player.Skill ~= nil and player.Skill.useROIExpansion == true
end


-- money planned for purchases that pay (a station worth buying that the
-- money does not cover), only from today's plans
function TaskBoss.PlannedSpend()
	local player = getPlayer()
	local stationTask = player.TaskList and player.TaskList[_G["TASK_STATIONMAP"]]
	if stationTask ~= nil and stationTask.PlannedSpend ~= nil and stationTask.PlannedSpendDay == TVT.GetDay() then
		return stationTask.PlannedSpend
	end
	return 0
end


-- daily fixed costs as the budget knows them
function TaskBoss.DailyFixedCosts()
	local player = getPlayer()
	return (player.Budget and player.Budget.CurrentFixedCosts) or 0
end


function TaskBoss:BeforeBudgetSetup()
	self:CalculateFixedCosts()
	self.InvestmentPriority = 1

	local player = getPlayer()
	local money = player.money
	if TaskBoss.UsesCreditNeed() then
		-- credit costs interest every day: repay what is not needed
		self.BudgetWeight = 0
		local repay = AIEvaluate.CreditRepay({ money = money, credit = MY.GetCredit(-1), dailyExpense = (player.Budget and player.Budget.LastDayExpense) or 0 }, TaskBoss.DailyFixedCosts(), TaskBoss.PlannedSpend())
		self.NeededInvestmentBudget = repay
		if repay > 0 then self.InvestmentPriority = 1 else self.InvestmentPriority = 0 end
		return
	end
	if player.coverage > 0.9 and player.maxTopicalityBlocksCount > 12 then
		--do not spend all available money (image 0-100)
		self.BudgetWeight = player.image / 15
	else
		self.BudgetWeight = 0
	end
	
	local credit = MY.GetCredit(-1)
	self.NeededInvestmentBudget = credit
	if credit == 0 then
		self.NeededInvestmentBudget = 0
		self.CurrentInvestmentPriority = 0
		self.InvestmentPriority = 0
	elseif (money - credit) > 3000000 then
		if credit > 300000 then
			self.NeededInvestmentBudget = credit / 5
		end
	elseif (money - credit) > 350000 then
		if credit > 100000 then
			self.NeededInvestmentBudget = credit / 5
		end
	elseif (money - credit) > 100000 then
		self.NeededInvestmentBudget = credit / 10
	elseif money > 3000000 and credit > 500000 then
		self.NeededInvestmentBudget = 500000
	else
		self.InvestmentPriority = 0
		self.NeededInvestmentBudget = 10000
	end
end


function TaskBoss:OnMoneyChanged(value, reason, reference)
	reason = tonumber(reason)
	if (reason == TVT.Constants.PlayerFinanceEntryType.CREDIT_TAKE) then
		self:CalculateFixedCosts()
	elseif (reason == TVT.Constants.PlayerFinanceEntryType.CREDIT_REPAY) then
		self:CalculateFixedCosts()
	end
end


-- update value of fixed costs (eg. credit interest)
function TaskBoss:CalculateFixedCosts()
	self.FixedCosts = MY.GetCreditInterest()
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["JobCheckCredit"] = class(AIJob, function(c)
	AIJob.init(c)	-- must init base!
	c.Task = nil
end)


function JobCheckCredit:typename()
	return "JobCheckCredit"
end


function JobCheckCredit:Prepare(pParams)
	local player = getPlayer()
	local money = player.money
	local creditAvailable = TVT.bo_getCreditAvailable()
	self.Task.TryToGetCredit = 0
	self.Task.TryToRepayCredit = 0
	if TaskBoss.UsesCreditNeed() then
		-- credit only for a need: planned purchases that pay and the fixed
		-- costs due; repaid as soon as it is not needed (in a crisis too:
		-- the credit is the most expensive debt besides a negative account)
		local fixedCosts = TaskBoss.DailyFixedCosts()
		local planned = TaskBoss.PlannedSpend()
		if AIEvaluate.InCrisis(player) then planned = 0 end
		local credit = MY.GetCredit(-1)
		self.Task.TryToGetCredit = AIEvaluate.CreditNeed({ money = money, creditAvailable = creditAvailable }, planned, fixedCosts)
		if self.Task.TryToGetCredit == 0 then
			self.Task.TryToRepayCredit = AIEvaluate.CreditRepay({ money = money, credit = credit, dailyExpense = (player.Budget and player.Budget.LastDayExpense) or 0 }, fixedCosts, planned)
		end
		if self.Task.TryToGetCredit > 0 or self.Task.TryToRepayCredit > 0 then
			self:LogInfo(string.format("credit: money=%d credit=%d planned=%d fixedCosts=%d -> take %d repay %d", money, credit, planned, fixedCosts, self.Task.TryToGetCredit, self.Task.TryToRepayCredit))
		end
		self.Task.GuessCreditAvailable = creditAvailable
		self.Task.LastMoodLevel = TVT.bo_getBossMoodlevel()
		return
	end
	if money < -30000 and player.hour > 5 then
		-- ATTENTION: money might change until "tick()", we could handle
		-- it but this behaviour seems more "natural" (to not see the
		-- money change in time)
		-- negative balance typically when the day begins (fixed costs, failed contracts);
		-- try to achieve positive balance with minimal budget for buying news items
		self.Task.TryToGetCredit = math.min( math.abs(money) + 100000, creditAvailable)
	end
	if self.Task.NeededInvestmentBudget > 0 then
		self.Task.TryToRepayCredit = math.max(0, math.min(money, self.Task.NeededInvestmentBudget))
	end
	if MY.GetCredit(-1) == 0 and player.hour < 8 then
		self.Task.TryToRepayCredit = 0
		--get credit and increase chance for good investment
		if player.coverage > 0.9 then
			--no credit necessary for station purchase
		else
			self.Task.TryToGetCredit = creditAvailable
		end
	end


	self.Task.GuessCreditAvailable = creditAvailable
	self.Task.LastMoodLevel = TVT.bo_getBossMoodlevel()
end


function JobCheckCredit:Tick()
	if self.Task.LastMoodLevel < 3 then
		self:LogDebug("TODO: Boss in bad mood: " .. self.Task.LastMoodLevel)
	end

	-- REPAY credit
	if self.Task.TryToRepayCredit > 0 then
		local repay = self.Task.TryToRepayCredit
		if repay > MY.GetCredit(-1) then
			repay = MY.GetCredit(-1)
		end

		if TVT.bo_doRepayCredit(repay) == TVT.RESULT_OK then
			self.Task.TryToRepayCredit = self.Task.TryToRepayCredit - repay
			-- adjust budget
			self.Task.NeededInvestmentBudget = self.Task.NeededInvestmentBudget - repay
			self:LogDebug("Repaid " .. repay .. " from credit to boss.")
		else
			self:LogError("FAILED to repay " .. repay .. " from credit to boss.")
		end

	-- TAKE credit
	elseif self.Task.TryToGetCredit > 0 then
		local credit = self.Task.TryToGetCredit
		if credit > self.Task.GuessCreditAvailable then
			credit = self.Task.GuessCreditAvailable
		end

		if credit > 0 then
			if TVT.bo_doTakeCredit(credit) == TVT.RESULT_OK then
				self:LogInfo("Took a credit of " .. credit .." from boss.")
			else
				self:LogError("FAILED to get credit of " .. credit .." from boss.")
			end

			self.Task.TryToGetCredit = math.max(0, self.Task.TryToGetCredit - credit)
		end
	end
	self.Status = JOB_STATUS_DONE
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<

--TODO: Auf schlechte Stimmung reagieren
