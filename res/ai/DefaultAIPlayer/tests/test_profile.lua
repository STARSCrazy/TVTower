-- Tests for AIProfile.lua (Skill, Personality, play styles, phases)
-- and its use by DefaultAIPlayer (init, resume of old savegames)

LoadAIModule("DefaultAIPlayer")


-- rnd without jitter: rnd() = 0.5 -> factor 1.0, rnd(m, n) = m
local function middleRnd(m, n)
	if m == nil then return 0.5 end
	return m
end


-- rnd with maximum jitter: rnd() close to 1 -> factor close to 1.1
local function highRnd(m, n)
	if m == nil then return 0.999999 end
	if n == nil then return m end
	return n
end


local function assertInRange(value, minValue, maxValue, message)
	if type(value) ~= "number" or value < minValue or value > maxValue then
		error(message .. ": " .. tostring(value) .. " not in " .. minValue .. ".." .. maxValue, 2)
	end
end


local function assertValidProfile(player)
	assert(player.Skill ~= nil, "Skill missing")
	assert(player.Personality ~= nil, "Personality missing")
	assertInRange(player.Skill.brainSpeed, 1, 10, "brainSpeed")
	assertInRange(player.Skill.mistakeRate, 0, 1, "mistakeRate")
	for _, key in ipairs(AIProfile.KNOBS) do
		local range = AIProfile.RANGES[key]
		assertInRange(player.Personality[key], range[1], range[2], key)
	end
	assert(AIProfile.STYLE_PRESETS[player.Personality.mainStyle] ~= nil, "main style invalid")
	assert(AIProfile.STYLE_PRESETS[player.Personality.secondaryStyle] ~= nil, "secondary style invalid")
	assert(player.Personality.mainStyle ~= player.Personality.secondaryStyle, "main equals secondary style")
	-- legacy mirrors
	LuaTest.AssertEquals(player.Skill.brainSpeed, player.BrainSpeed, "BrainSpeed mirror")
	LuaTest.AssertEquals(player.Skill.startTaskAtPriority, player.startTaskAtPriority, "startTaskAtPriority mirror")
	LuaTest.AssertEquals(player.Personality.risk, player.Ventruesome, "Ventruesome mirror")
	LuaTest.AssertEquals(player.Personality.news, player.NewsPriority, "NewsPriority mirror")
	LuaTest.AssertEquals(player.Personality.expansion, player.ExpansionPriority, "ExpansionPriority mirror")
end


-- engine functions DefaultAIPlayer:initParameters() needs
local function stubEngine(day, skillLevel, gameID)
	TVT.ME = 2
	TVT.GetDayHour = function(self) return 8 end
	TVT.GetDayMinute = function(self) return 0 end
	TVT.GetDaysRun = function(self) return day - 1 end
	TVT.GetTimeGoneInMinutes = function(self) return (day - 1) * 24 * 60 + 8 * 60 end
	TVT.GetMoney = function(self) return 500000 end
	TVT.GetImage = function(self, playerID) return 0 end
	TVT.GetAISkill = function() return skillLevel end
	TVT.GetGameID = function() return gameID end
end


function Test_SkillPresetsOrdered()
	for i = 1, 20 do
		local easy = AISkill.FromLevel("easy")
		local normal = AISkill.FromLevel("normal")
		local hard = AISkill.FromLevel("hard")
		assert(hard.brainSpeed > normal.brainSpeed, "hard brainSpeed > normal")
		assert(normal.brainSpeed > easy.brainSpeed, "normal brainSpeed > easy")
		assert(hard.mistakeRate <= normal.mistakeRate, "hard mistakeRate <= normal (both 0: normal = today)")
		assert(normal.mistakeRate < easy.mistakeRate, "normal mistakeRate < easy")
		assert(hard.priorityNoise < normal.priorityNoise, "hard noise < normal")
		assert(hard.startTaskAtPriority < normal.startTaskAtPriority, "hard idles less")

		-- normal = today's AI
		assertInRange(normal.brainSpeed, 4, 6, "normal brainSpeed")
		LuaTest.AssertEquals(19, normal.startTaskAtPriority, "normal startTaskAtPriority")
		LuaTest.AssertNear(0.25, normal.priorityNoise, 0.0001, "normal priorityNoise")
	end
	LuaTest.AssertEquals("normal", AISkill.FromLevel("unknown").level, "unknown level")
end


function Test_BlendMainSecondary()
	local p = AIProfile.MakePersonality("Expander", "Image", middleRnd)
	local main = AIProfile.STYLE_PRESETS.Expander
	local secondary = AIProfile.STYLE_PRESETS.Image

	LuaTest.AssertEquals("Expander", p.mainStyle, "main style")
	LuaTest.AssertEquals("Image", p.secondaryStyle, "secondary style")
	for _, key in ipairs(AIProfile.KNOBS) do
		LuaTest.AssertNear(0.7 * main[key] + 0.3 * secondary[key], p[key], 0.0001, key)
	end
	-- the main style dominates
	assert(p.expansionDrive > secondary.expansionDrive, "expansionDrive follows the main style")
	-- legacy traits are drawn like today's AI, not from the styles
	LuaTest.AssertEquals(3, p.risk, "risk = today's draw")
	LuaTest.AssertEquals(4, p.news, "news = today's draw")
	LuaTest.AssertEquals(3, p.expansion, "expansion = today's draw")
	-- weights of the secondary style count 30 %
	local erotic = 8
	LuaTest.AssertNear(0.7 * 1.0 + 0.3 * secondary.genreWeights[erotic], p:GetGenreWeight(erotic), 0.0001, "erotic weight")
	LuaTest.AssertEquals(1.0, p:GetGenreWeight(1), "unlisted genre")

	-- jitter stays within 10 %
	local high = AIProfile.MakePersonality("Image", "Growth", highRnd)
	local productionBlend = 0.7 * AIProfile.STYLE_PRESETS.Image.production + 0.3 * AIProfile.STYLE_PRESETS.Growth.production
	assert(high.production > productionBlend, "jitter applied")
	assert(high.production <= productionBlend * 1.1 + 0.0001, "jitter at most 10 %")
	assert(high.profitImage <= 100, "profitImage clamped")

	-- invalid secondary style gets replaced
	local fixed = AIProfile.MakePersonality("Saboteur", "Saboteur", middleRnd)
	assert(fixed.secondaryStyle ~= "Saboteur", "secondary differs from main")

	-- every style blend gives positive weights (no hard ban) and
	-- legacy traits in today's ranges (Ventruesome 3-8, NewsPriority 4-8,
	-- ExpansionPriority 3-8) - other values made the AI weaker
	for _, mainStyle in ipairs(AIProfile.STYLES) do
		for _, secondaryStyle in ipairs(AIProfile.STYLES) do
			local blend = AIProfile.MakePersonality(mainStyle, secondaryStyle, math.random)
			assertInRange(blend.risk, 3, 8, "risk")
			assertInRange(blend.news, 4, 8, "news")
			assertInRange(blend.expansion, 3, 8, "expansion")
			LuaTest.AssertEquals(blend.risk, math.floor(blend.risk), "risk is an integer")
			for _, w in pairs(blend.genreWeights) do assert(w > 0, "genre weight > 0") end
			for _, w in pairs(blend.targetGroupWeights) do assert(w > 0, "target group weight > 0") end
		end
	end

	-- specialist focuses one or two target groups
	local specialist = AIProfile.MakePersonality("Specialist", "Saboteur", math.random)
	local focused = 0
	for _, w in pairs(specialist.targetGroupWeights) do
		if w > 1.2 then focused = focused + 1 end
	end
	assertInRange(focused, 1, 2, "specialist target groups")

	-- producer gets a production focus
	local producer = AIProfile.MakePersonality("Producer", "Image", middleRnd)
	LuaTest.AssertEquals("Show", producer.productionFocus, "producer focus")
end


function Test_AssignStylesDistinct()
	local assignment = AIProfile.AssignStyles({1, 2, 3, 4}, {}, math.random)
	local seen = {}
	for id = 1, 4 do
		local style = assignment[id]
		assert(AIProfile.STYLE_PRESETS[style] ~= nil, "valid style for player " .. id)
		assert(not seen[style], "style " .. style .. " used twice")
		seen[style] = true
	end

	-- taken styles are used last
	local rest = AIProfile.AssignStyles({3, 1}, {"Image", "Growth", "Specialist", "Saboteur"}, math.random)
	assert(rest[1] == "Expander" or rest[1] == "Producer", "free style for player 1")
	assert(rest[3] == "Expander" or rest[3] == "Producer", "free style for player 3")
	assert(rest[1] ~= rest[3], "free styles distinct")

	-- more players than styles: styles repeat, no error
	local many = AIProfile.AssignStyles({1, 2, 3, 4, 5, 6, 7, 8}, nil, math.random)
	for id = 1, 8 do assert(many[id] ~= nil, "style for player " .. id) end

	-- each AI computes its own style from the shared game ID:
	-- 4 AIs get 4 distinct main styles, other game IDs reshuffle
	local differentGames = false
	for _, gameID in ipairs({0, 1, 42, -7, 123456789, 2147483647}) do
		local styles = {}
		for id = 1, 4 do
			local style = AIProfile.GetMainStyle(id, gameID)
			assert(not styles[style], "game " .. gameID .. ": style " .. style .. " twice")
			styles[style] = true
			LuaTest.AssertEquals(style, AIProfile.GetMainStyle(id, gameID), "deterministic")
			if style ~= AIProfile.GetMainStyle(id, 42) then differentGames = true end
		end
	end
	assert(differentGames, "game ID changes the assignment")
end


function Test_PhaseProgression()
	LuaTest.AssertEquals("early", AIProfile.GetPhase(1, 10000000, 0.9), "day 1 is early")
	LuaTest.AssertEquals("early", AIProfile.GetPhase(3, 300000, 0.02), "day 3 poor")
	LuaTest.AssertEquals("mid", AIProfile.GetPhase(5, 300000, 0.10), "day 5 with reach")
	LuaTest.AssertEquals("mid", AIProfile.GetPhase(12, 0, 0), "day 12 at least mid")
	LuaTest.AssertEquals("late", AIProfile.GetPhase(28, 6000000, 0.30), "day 28 good state")
	LuaTest.AssertEquals("mid", AIProfile.GetPhase(28, 200000, 0.05), "day 28 poor state")
	LuaTest.AssertEquals("late", AIProfile.GetPhase(40, 0, 0), "day 40 late")

	-- weights shift: early money/reach, late betty/image/production
	local early = function(key) return AIProfile.PhaseWeight(nil, "early", key) end
	local late = function(key) return AIProfile.PhaseWeight(nil, "late", key) end
	assert(early("money") > late("money"), "money matters early")
	assert(early("reach") > late("reach"), "reach matters early")
	assert(late("betty") > early("betty"), "betty matters late")
	assert(late("image") > early("image"), "image matters late")
	assert(late("production") > early("production"), "production matters late")
	assert(AIProfile.PhaseWeight(nil, "mid", "programme") > early("programme"), "programme matters mid")

	-- personality shapes the weights
	local image = AIProfile.MakePersonality("Image", "Producer", middleRnd)
	local growth = AIProfile.MakePersonality("Growth", "Expander", middleRnd)
	assert(AIProfile.PhaseWeight(image, "late", "betty") > AIProfile.PhaseWeight(growth, "late", "betty"), "image style wants betty")
	assert(AIProfile.PhaseWeight(growth, "early", "money") > AIProfile.PhaseWeight(image, "early", "money"), "growth style wants money")
	assert(AIProfile.PhaseWeight(growth, "early", "reach") > AIProfile.PhaseWeight(image, "early", "reach"), "expander wants reach")
	LuaTest.AssertEquals(1.0, AIProfile.PhaseWeight(image, "mid", "unknown"), "unknown key")

	-- the strategy hook moves the phase forward only
	stubEngine(28, "normal", 1)
	local player = LuaTest.NewInstance(DefaultAIPlayer, { LogLevel = LOG_OFF, money = 6000000, coverage = 0.3 })
	local strategy = DefaultStrategy()
	LuaTest.AssertEquals("late", strategy:UpdatePhase(player), "hook phase")
	player.money = 0
	player.coverage = 0
	LuaTest.AssertEquals("late", strategy:UpdatePhase(player), "phase does not fall back")
	LuaTest.AssertEquals(AIProfile.PhaseWeight(nil, "late", "betty"), strategy:GetPhaseWeight(player, "betty"), "hook weight")
end


function Test_ResumeOldSave()
	-- pure migration: player table of an old savegame
	local old = { Ventruesome = 7, NewsPriority = 8, ExpansionPriority = 3, BrainSpeed = 6, startTaskAtPriority = 19 }
	AIProfile.MigrateLegacy(old, "normal", "Saboteur", math.random)
	assertValidProfile(old)
	LuaTest.AssertEquals(7, old.Personality.risk, "risk from Ventruesome")
	LuaTest.AssertEquals(8, old.Personality.news, "news from NewsPriority")
	LuaTest.AssertEquals(3, old.Personality.expansion, "expansion from ExpansionPriority")
	LuaTest.AssertEquals(6, old.Skill.brainSpeed, "normal keeps BrainSpeed")
	LuaTest.AssertEquals(19, old.Skill.startTaskAtPriority, "normal keeps startTaskAtPriority")
	LuaTest.AssertEquals("Saboteur", old.Personality.mainStyle, "main style")

	-- an existing profile stays untouched
	local skill = old.Skill
	local personality = old.Personality
	AIProfile.MigrateLegacy(old, "hard", "Image", math.random)
	assert(old.Skill == skill and old.Personality == personality, "profile kept")

	-- old savegame of a hard AI: preset skill, legacy personality
	local oldHard = { Ventruesome = 4, NewsPriority = 5, ExpansionPriority = 6, BrainSpeed = 5, startTaskAtPriority = 19 }
	AIProfile.MigrateLegacy(oldHard, "hard", "Image", math.random)
	assertValidProfile(oldHard)
	LuaTest.AssertEquals("hard", oldHard.Skill.level, "hard skill")
	assert(oldHard.BrainSpeed >= 9, "hard brain speed mirrored")
	LuaTest.AssertEquals(4, oldHard.Ventruesome, "legacy risk kept")

	-- DefaultAIPlayer:resume() path: initParameters on a loaded player
	-- table without Skill/Personality
	stubEngine(6, "normal", 99)
	local player = LuaTest.NewInstance(DefaultAIPlayer, {
		LogLevel = LOG_OFF, Ventruesome = 5, NewsPriority = 4, ExpansionPriority = 8, BrainSpeed = 4, startTaskAtPriority = 19
	})
	player:initParameters()
	assertValidProfile(player)
	LuaTest.AssertEquals(4, player.BrainSpeed, "BrainSpeed unchanged")
	LuaTest.AssertEquals(8, player.ExpansionPriority, "ExpansionPriority unchanged")
	LuaTest.AssertEquals(AIProfile.GetMainStyle(2, 99), player.Personality.mainStyle, "main style from game ID")
	LuaTest.AssertEquals("early", player.phase, "phase set on resume (day 6, poor)")
end


function Test_BankruptRestart()
	-- a restarting AI gets a fresh Lua state: new player, late game day
	for _, level in ipairs({"easy", "normal", "hard"}) do
		stubEngine(30, level, 12345)
		local player = LuaTest.NewInstance(DefaultAIPlayer, { LogLevel = LOG_OFF })
		player:initParameters()
		assertValidProfile(player)
		LuaTest.AssertEquals(level, player.Skill.level, "skill level")
		LuaTest.AssertEquals(AIProfile.GetMainStyle(2, 12345), player.Personality.mainStyle, "same main style as before")

		-- init again (e.g. resume after load) keeps the profile
		local personality = player.Personality
		player:initParameters()
		assert(player.Personality == personality, "profile kept on re-init")
		assertValidProfile(player)
	end
end


function Test_PriorityNoiseFromSkill()
	-- AITask:RecalcPriority uses the skill's noise: hard 0.95..1.05
	local skill = AISkill.FromLevel("hard")
	for i = 1, 50 do
		assertInRange(GetPriorityNoiseFactor(skill), 0.95, 1.05, "hard noise")
		assertInRange(GetPriorityNoiseFactor(nil), 0.75, 1.25, "no skill = today's noise")
	end
end


function Test_ProfileSurvivesSaveLoad()
	-- SLF stores the player table: the profile must be plain data
	local player = {}
	AIProfile.MigrateLegacy(player, "hard", "Specialist", math.random)
	local oldDefinition = SLFManager.StoreDefinition
	SLFManager.StoreDefinition = { ProfileTest = { Skill = player.Skill, Personality = player.Personality } }
	local ok, err = pcall(function()
		SLFManager:load(SLFManager:save())
	end)
	SLFManager.StoreDefinition = oldDefinition
	assert(ok, tostring(err))

	local loaded = SLFManager.LoadedData.ProfileTest
	LuaTest.AssertEquals("AISkill", loaded.Skill:typename(), "skill class")
	LuaTest.AssertEquals("AIPersonality", loaded.Personality:typename(), "personality class")
	LuaTest.AssertEquals(player.Skill.brainSpeed, loaded.Skill.brainSpeed, "brainSpeed")
	LuaTest.AssertEquals(player.Skill.useROIExpansion, loaded.Skill.useROIExpansion, "flag")
	LuaTest.AssertEquals(player.Personality.mainStyle, loaded.Personality.mainStyle, "main style")
	LuaTest.AssertNear(player.Personality.risk, loaded.Personality.risk, 0.0001, "risk")
	for genre, w in pairs(player.Personality.genreWeights) do
		LuaTest.AssertNear(w, loaded.Personality:GetGenreWeight(genre), 0.0001, "genre weight " .. genre)
	end
end


function Test_ForcedStylesFromBench()
	-- parsing: "Main/Secondary", main only, invalid values
	local main, secondary = AIProfile.ParseForcedStyles("Saboteur/Producer")
	LuaTest.AssertEquals("Saboteur", main, "forced main")
	LuaTest.AssertEquals("Producer", secondary, "forced secondary")
	main, secondary = AIProfile.ParseForcedStyles("Growth")
	LuaTest.AssertEquals("Growth", main, "main only")
	LuaTest.AssertEquals(nil, secondary, "no secondary")
	main, secondary = AIProfile.ParseForcedStyles("Image/Image")
	LuaTest.AssertEquals("Image", main, "same style main")
	LuaTest.AssertEquals(nil, secondary, "same style secondary dropped")
	LuaTest.AssertEquals(nil, (AIProfile.ParseForcedStyles("")), "empty")
	LuaTest.AssertEquals(nil, (AIProfile.ParseForcedStyles("Nonsense/Image")), "unknown main")
	LuaTest.AssertEquals(nil, (AIProfile.ParseForcedStyles(nil)), "nil")

	-- the stubs below are restored at the end, also when an assert fails
	local oldForced, oldSetString = TVT.GetForcedAIStyles, MY.SetAIStringData
	local ok, err = pcall(function()

	-- a new AI uses the forced styles and reports them via AIData
	stubEngine(1, "hard", 12345)
	TVT.GetForcedAIStyles = function() return "Specialist/Expander" end
	local reported = {}
	MY.SetAIStringData = function(key, value) reported[key] = value end
	local player = LuaTest.NewInstance(DefaultAIPlayer, { LogLevel = LOG_OFF })
	player:initParameters()
	assertValidProfile(player)
	LuaTest.AssertEquals("Specialist", player.Personality.mainStyle, "main style forced")
	LuaTest.AssertEquals("Expander", player.Personality.secondaryStyle, "secondary style forced")
	LuaTest.AssertEquals("Specialist/Expander", reported["profileStyles"], "styles reported")

	-- without a forced value the game ID decides (normal games)
	stubEngine(1, "hard", 12345)
	TVT.GetForcedAIStyles = function() return "" end
	player = LuaTest.NewInstance(DefaultAIPlayer, { LogLevel = LOG_OFF })
	player:initParameters()
	LuaTest.AssertEquals(AIProfile.GetMainStyle(2, 12345), player.Personality.mainStyle, "game ID style")

	end)
	TVT.GetForcedAIStyles, MY.SetAIStringData = oldForced, oldSetString
	if not ok then error(err, 0) end
end
