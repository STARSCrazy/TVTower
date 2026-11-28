-- Tests for TaskSchedule.lua

LoadAIModule("TaskSchedule")


-- x-rated licences may only air 22:00-5:59 (engine: main.bmx forbids
-- them 6:00-21:59); the night level shift applies to x-rated ones only
function Test_XRatedAfter21OnlyXRated()
	for hour = 0, 23 do
		assert(not TaskSchedule.IsXRatedNightSlot(hour, 0), "non x-rated licence at hour " .. hour)
	end

	for hour = 0, 23 do
		local expected = (hour >= 22 or hour <= 3)
		LuaTest.AssertEquals(expected, TaskSchedule.IsXRatedNightSlot(hour, 1), "x-rated licence at hour " .. hour)
	end
end
