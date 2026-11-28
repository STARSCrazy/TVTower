-- Tests for BudgetManager.lua

LoadAIModule("BudgetManager")


local function newTask(name, weight, maximum)
	local task = LuaTest.NewInstance(AITask, { name = name, BudgetWeight = weight, CurrentBudget = 0 })
	task.BudgetMaximum = function() return maximum end
	return task
end


-- surplus of every capped task must go to the uncapped ones
function Test_SurplusBudgetAccumulates()
	local cappedA = newTask("cappedA", 2, 100)
	local cappedB = newTask("cappedB", 2, 100)
	local open = newTask("open", 4, -1)
	local manager = LuaTest.NewInstance(BudgetManager, {})

	-- 8 units, 100 per unit: capped tasks get 200 each, keep 100 each
	manager:SplitBudget(800, 8, { cappedA, cappedB, open })

	LuaTest.AssertEquals(100, cappedA.CurrentBudget, "cappedA budget")
	LuaTest.AssertEquals(100, cappedB.CurrentBudget, "cappedB budget")
	LuaTest.AssertEquals(600, open.CurrentBudget, "open budget (400 + surplus 200)")
	LuaTest.AssertEquals(600, open.BudgetWholeDay, "open whole day budget")
end
