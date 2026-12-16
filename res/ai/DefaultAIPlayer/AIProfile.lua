-- File: AIProfile.lua
-- The knob board of the AI: how well it plays (Skill, from the AI skill
-- level) and what it wants (Personality, from two of six play styles).
-- Later decisions read these values as weights inside a shared
-- evaluation - a personality never bans an option.
--
-- Skill and Personality hang on the player (playerAI.Skill,
-- playerAI.Personality) and are saved by SLF, so they only hold plain
-- data (numbers, strings, booleans, tables).
--
-- Random values come from an injectable function "rnd" with the
-- semantics of math.random: rnd() -> [0,1), rnd(m, n) -> integer m..n.
-- Tests pass a deterministic one.

-- engine constants (TVTProgrammeGenre, TVTTargetGroup in
-- game.gameconstants.bmx); numbers so the presets need no engine
local GENRE = {
	Adventure = 1, Action = 2, Animation = 3, Crime = 4, Comedy = 5,
	Documentary = 6, Drama = 7, Erotic = 8, Family = 9, Fantasy = 10,
	History = 11, Horror = 12, Monumental = 13, Mystery = 14, Romance = 15,
	SciFi = 16, Thriller = 17, Western = 18,
	Show = 100, Show_Politics = 101, Show_Music = 102, Show_Talk = 103, Show_Game = 104,
	Event = 200, Event_Politics = 201, Event_Music = 202, Event_Sport = 203, Event_Showbiz = 204,
	Feature = 300, Feature_YellowPress = 301
}
local TG = {
	CHILDREN = 1, TEENAGERS = 2, HOUSEWIVES = 4, EMPLOYEES = 8,
	UNEMPLOYED = 16, MANAGERS = 32, PENSIONERS = 64, WOMEN = 128, MEN = 256
}


-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
-- how well the AI plays (set by the AI skill level easy/normal/hard)
_G["AISkill"] = class(KIDataObjekt, function(c)
	KIDataObjekt.init(c)	-- must init base!
	c.level = "normal"
	-- chance x/10 for an extra task tick per OnTick (legacy BrainSpeed)
	c.brainSpeed = 5
	-- idle until the next task reaches this priority
	c.startTaskAtPriority = 19
	-- task priorities are multiplied with 1 +- priorityNoise
	c.priorityNoise = 0.25
	-- how many days ahead the AI values a licence; not used yet, consumer is
	-- AIEvaluate.LicenceWorth (licence trading, plan Task 6)
	c.planDays = 1
	-- chance (0..1) to take the second-best option
	c.mistakeRate = 0
	-- which analyses run
	c.useSlotImprovement = false
	c.useROIExpansion = false
	c.useAdAssignment = false
	-- game knowledge switches (AISkill.KNOWLEDGE) are set by FromLevel and
	-- left nil here: a skill of an old savegame has none, AISkill.Uses
	-- falls back to the level's preset then
end)


function AISkill:typename()
	return "AISkill"
end


-- presets per level; brainSpeed is a range {min, max}
-- Game knowledge (the use* switches of AISkill.KNOWLEDGE): hard uses all
-- of it, normal most (no planned audience flow, no head-to-head check),
-- easy none.
AISkill.PRESETS = {
	-- easy keeps value-based ads and stations by return, but does not
	-- improve planned slots, thinks slowly,
	-- has noisy priorities, makes mistakes and uses no game knowledge.
	-- Benches: with only slower thinking and mistakes easy stayed level
	-- with normal and above the reference AI.
	easy   = { brainSpeed = {2, 2}, startTaskAtPriority = 25, priorityNoise = 0.5, planDays = 1, mistakeRate = 0.25,
	           useSlotImprovement = false, useROIExpansion = true, useAdAssignment = true,
	           useTopicalityCut = false, useNewsSequence = false, useOpponentGroups = false, useNiche = false,
	           useTrailerPlan = false, useExperience = false, useAudienceFlow = false, useHeadToHead = false },
	-- today's AI: BrainSpeed 4-6, threshold 19, noise 0.75-1.25
	normal = { brainSpeed = {4, 6}, startTaskAtPriority = 19, priorityNoise = 0.25, planDays = 2, mistakeRate = 0,
	           useSlotImprovement = true, useROIExpansion = true, useAdAssignment = true,
	           useTopicalityCut = true, useNewsSequence = false, useOpponentGroups = false, useNiche = false,
	           useTrailerPlan = true, useExperience = false, useAudienceFlow = false, useHeadToHead = false },
	hard   = { brainSpeed = {9, 10}, startTaskAtPriority = 15, priorityNoise = 0.05, planDays = 3, mistakeRate = 0,
	           useSlotImprovement = true, useROIExpansion = true, useAdAssignment = true,
	           useTopicalityCut = true, useNewsSequence = true, useOpponentGroups = true, useNiche = true,
	           useTrailerPlan = true, useExperience = true, useAudienceFlow = true, useHeadToHead = false }
}

-- the game knowledge switches:
--   useTopicalityCut   topicality cut by the expected audience quote
--   useNewsSequence    predictions with this hour's news show (sequence effect)
--   useOpponentGroups  opponents per target group (from their public audience)
--   useNiche           target groups/genres the opponents crowd count less
--   useTrailerPlan     trailers for the next prime-time film, valued
--   useExperience      learnt prediction error per genre, hour class, target group
--   useAudienceFlow    the planned predecessor's audience flow in the value
--   useHeadToHead      keep a top film for a later prime hour with weaker opponents
AISkill.KNOWLEDGE = { "useTopicalityCut", "useNewsSequence", "useOpponentGroups", "useNiche",
	"useTrailerPlan", "useExperience", "useAudienceFlow", "useHeadToHead" }


-- whether the skill uses that switch; a skill from an old savegame has
-- no game knowledge fields yet and gets the preset of its level
function AISkill.Uses(skill, name)
	if skill == nil then return false end
	local value = skill[name]
	if value == nil then
		local preset = AISkill.PRESETS[skill.level or "normal"] or AISkill.PRESETS.normal
		value = preset[name]
	end
	return value == true
end


-- level: "easy" | "normal" | "hard" (anything else counts as "normal")
function AISkill.FromLevel(level, rnd)
	rnd = rnd or math.random
	if AISkill.PRESETS[level] == nil then level = "normal" end
	local preset = AISkill.PRESETS[level]

	local skill = AISkill()
	skill.level = level
	skill.brainSpeed = rnd(preset.brainSpeed[1], preset.brainSpeed[2])
	skill.startTaskAtPriority = preset.startTaskAtPriority
	skill.priorityNoise = preset.priorityNoise
	skill.planDays = preset.planDays
	skill.mistakeRate = preset.mistakeRate
	skill.useSlotImprovement = preset.useSlotImprovement
	skill.useROIExpansion = preset.useROIExpansion
	skill.useAdAssignment = preset.useAdAssignment
	for _, name in ipairs(AISkill.KNOWLEDGE) do skill[name] = preset[name] == true end
	return skill
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
-- what the AI wants (blend of a main and a secondary play style)
-- risk/news/expansion are the legacy traits: drawn as today (not from the
-- styles), because the legacy code using them was tuned for that range
-- the defaults are the averages of today's random legacy values
_G["AIPersonality"] = class(KIDataObjekt, function(c)
	KIDataObjekt.init(c)	-- must init base!
	-- 1-10, legacy "Ventruesome"
	c.risk = 5
	-- 0 = cheapest programme that fulfils the contracts, image irrelevant
	-- 100 = profit irrelevant, image matters most (2007 idea)
	c.profitImage = 30
	-- 1-10, legacy "NewsPriority"
	c.news = 6
	-- 1-10, legacy "ExpansionPriority"
	c.expansion = 5
	-- 0-10, sabotage against opponents
	c.aggression = 3
	-- 0-10, own productions
	c.production = 3
	-- 0-10, wish for reach (style knob for new decisions; the legacy
	-- station code keeps using "expansion")
	c.expansionDrive = 5
	-- genreID -> factor, missing genres count 1.0
	c.genreWeights = {}
	-- targetGroupID -> factor, missing groups count 1.0
	c.targetGroupWeights = {}
	c.mainStyle = ""
	c.secondaryStyle = ""
	-- producer only: "Show" | "Series" | "Movie"
	c.productionFocus = ""
end)


function AIPersonality:typename()
	return "AIPersonality"
end


function AIPersonality:GetGenreWeight(genreID)
	return self.genreWeights[genreID] or 1.0
end


function AIPersonality:GetTargetGroupWeight(targetGroupID)
	return self.targetGroupWeights[targetGroupID] or 1.0
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<




-- >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>
_G["AIProfile"] = {}

AIProfile.STYLES = {"Image", "Growth", "Specialist", "Saboteur", "Expander", "Producer"}

-- blend of main and secondary style
AIProfile.MAIN_SHARE = 0.7
-- maximum relative random deviation of every blended value
AIProfile.JITTER = 0.1

-- the numeric knobs blended from the styles (ordered) and their ranges
AIProfile.KNOBS = {"profitImage", "aggression", "production", "expansionDrive"}
AIProfile.RANGES = {
	risk = {1, 10}, profitImage = {0, 100}, news = {1, 10},
	expansion = {1, 10}, aggression = {0, 10}, production = {0, 10}, expansionDrive = {0, 10}
}
-- legacy traits, drawn like today's AI (Ventruesome 3-8, NewsPriority
-- 4-8, ExpansionPriority 3-8). Deriving them from the styles made the
-- AI measurably weaker (e.g. Expander -> ExpansionPriority > 8 always
-- ignores the station budget), see the task 3 fix report.
AIProfile.LEGACY_KNOBS = {"risk", "news", "expansion"}
AIProfile.LEGACY_RANGES = { risk = {3, 8}, news = {4, 8}, expansion = {3, 8} }
-- weights stay positive: a style prefers, it never bans
AIProfile.WEIGHT_RANGE = {0.3, 2.0}

AIProfile.STYLE_PRESETS = {
	-- good reputation, culture, little trash/erotic, early Betty
	Image = { profitImage = 75, expansionDrive = 5, aggression = 1, production = 4,
		genreWeights = { [GENRE.Documentary] = 1.3, [GENRE.History] = 1.2, [GENRE.Drama] = 1.15,
			[GENRE.Monumental] = 1.15, [GENRE.Feature] = 1.25, [GENRE.Show_Politics] = 1.2,
			[GENRE.Event_Politics] = 1.15, [GENRE.Erotic] = 0.5, [GENRE.Horror] = 0.8,
			[GENRE.Feature_YellowPress] = 0.7 },
		targetGroupWeights = { [TG.MANAGERS] = 1.15, [TG.PENSIONERS] = 1.1, [TG.EMPLOYEES] = 1.05 } },
	-- money and audience first, aggressive advertising, infomercials allowed
	Growth = { profitImage = 10, expansionDrive = 6, aggression = 3, production = 2,
		genreWeights = { [GENRE.Action] = 1.2, [GENRE.Comedy] = 1.15, [GENRE.Erotic] = 1.15,
			[GENRE.Show_Game] = 1.15, [GENRE.Event_Sport] = 1.1, [GENRE.Thriller] = 1.1 },
		targetGroupWeights = { [TG.TEENAGERS] = 1.1, [TG.EMPLOYEES] = 1.1, [TG.MEN] = 1.05 } },
	-- one or two target groups (picked in MakePersonality)
	Specialist = { profitImage = 45, expansionDrive = 4, aggression = 2, production = 3,
		genreWeights = {}, targetGroupWeights = {} },
	-- targeted sabotage against the strongest opponent, snatching auctions
	Saboteur = { profitImage = 15, expansionDrive = 5, aggression = 9, production = 2,
		genreWeights = { [GENRE.Action] = 1.1, [GENRE.Thriller] = 1.1, [GENRE.Crime] = 1.1 },
		targetGroupWeights = {} },
	-- early many stations, cable, satellites
	Expander = { profitImage = 20, expansionDrive = 8, aggression = 2, production = 2,
		genreWeights = {}, targetGroupWeights = {} },
	-- own productions later in the game (focus picked in MakePersonality)
	Producer = { profitImage = 55, expansionDrive = 4, aggression = 2, production = 10,
		genreWeights = { [GENRE.Show] = 1.1, [GENRE.Show_Talk] = 1.1, [GENRE.Show_Game] = 1.1 },
		targetGroupWeights = {} }
}

-- favourite genres of a specialised target group
AIProfile.TARGETGROUP_GENRES = {
	[TG.CHILDREN] = { GENRE.Animation, GENRE.Family, GENRE.Fantasy },
	[TG.TEENAGERS] = { GENRE.Action, GENRE.SciFi, GENRE.Comedy, GENRE.Show_Music },
	[TG.HOUSEWIVES] = { GENRE.Romance, GENRE.Drama, GENRE.Show_Talk },
	[TG.EMPLOYEES] = { GENRE.Crime, GENRE.Thriller, GENRE.Event_Sport },
	[TG.UNEMPLOYED] = { GENRE.Action, GENRE.Show_Game, GENRE.Erotic },
	[TG.MANAGERS] = { GENRE.Documentary, GENRE.Show_Politics, GENRE.History },
	[TG.PENSIONERS] = { GENRE.Western, GENRE.History, GENRE.Show_Music }
}
AIProfile.SPECIALIST_GROUPS = { TG.CHILDREN, TG.TEENAGERS, TG.HOUSEWIVES, TG.EMPLOYEES,
	TG.UNEMPLOYED, TG.MANAGERS, TG.PENSIONERS }
AIProfile.SPECIALIST_GROUP_WEIGHT = 1.5
AIProfile.SPECIALIST_GENRE_WEIGHT = 1.3
AIProfile.PRODUCTION_FOCUS = {"Show", "Series", "Movie"}

AIProfile.PHASES = {"early", "mid", "late"}
-- early: money/reach, mid: programme/expansion, late: Betty/image/production
AIProfile.PHASE_WEIGHTS = {
	early = { money = 1.4, reach = 1.3, programme = 1.0, betty = 0.6, image = 0.8, production = 0.5 },
	mid   = { money = 1.0, reach = 1.1, programme = 1.3, betty = 0.9, image = 1.0, production = 0.9 },
	late  = { money = 0.8, reach = 0.9, programme = 1.1, betty = 1.5, image = 1.3, production = 1.3 },
	-- play to win (AIEvaluate.WinReady): the basics are fine, money goes
	-- into Betty's love - presents, culture, productions
	win   = { money = 0.5, reach = 0.8, programme = 1.1, betty = 3.0, image = 1.5, production = 1.5 }
}


local function clamp(value, minValue, maxValue)
	return math.max(minValue, math.min(maxValue, value))
end


local function copyList(list)
	local result = {}
	for i, v in ipairs(list) do result[i] = v end
	return result
end


local function shuffle(list, rnd)
	for i = #list, 2, -1 do
		local j = rnd(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end


local function jitter(rnd)
	return 1 + (rnd() * 2 - 1) * AIProfile.JITTER
end


local function isStyle(style)
	return AIProfile.STYLE_PRESETS[style] ~= nil
end


-- deterministic random function (Park-Miller) with math.random semantics,
-- so all AIs of a game derive the same values from a shared seed
function AIProfile.SeededRandom(seed)
	local state = math.abs(math.floor(tonumber(seed) or 0)) % 2147483646 + 1
	local function nextValue()
		state = (state * 16807) % 2147483647
		return (state - 1) / 2147483646
	end
	-- the first values of close seeds are close
	for i = 1, 8 do nextValue() end

	return function(m, n)
		local r = nextValue()
		if m == nil then return r end
		if n == nil then m, n = 1, m end
		return m + math.floor(r * (n - m + 1))
	end
end


-- the values of one style; Specialist and Producer pick their focus
local function styleValues(style, rnd, picks)
	local preset = AIProfile.STYLE_PRESETS[style]
	local values = {}
	for _, key in ipairs(AIProfile.KNOBS) do values[key] = preset[key] end
	values.genreWeights = {}
	for k, v in pairs(preset.genreWeights) do values.genreWeights[k] = v end
	values.targetGroupWeights = {}
	for k, v in pairs(preset.targetGroupWeights) do values.targetGroupWeights[k] = v end

	if style == "Specialist" then
		local groups = shuffle(copyList(AIProfile.SPECIALIST_GROUPS), rnd)
		local groupCount = rnd(1, 2)
		for i = 1, groupCount do
			local group = groups[i]
			values.targetGroupWeights[group] = AIProfile.SPECIALIST_GROUP_WEIGHT
			for _, genre in ipairs(AIProfile.TARGETGROUP_GENRES[group]) do
				values.genreWeights[genre] = AIProfile.SPECIALIST_GENRE_WEIGHT
			end
		end
	elseif style == "Producer" then
		picks.productionFocus = AIProfile.PRODUCTION_FOCUS[rnd(1, #AIProfile.PRODUCTION_FOCUS)]
	end
	return values
end


local function blendWeights(mainWeights, secondaryWeights, rnd)
	local result = {}
	local seen = {}
	local keys = {}
	for _, weights in ipairs({mainWeights, secondaryWeights}) do
		for k, _ in pairs(weights) do
			if not seen[k] then seen[k] = true; table.insert(keys, k) end
		end
	end
	-- sorted, so a seeded rnd gives the same result every time
	table.sort(keys)
	local share = AIProfile.MAIN_SHARE
	for _, k in ipairs(keys) do
		local w = share * (mainWeights[k] or 1.0) + (1 - share) * (secondaryWeights[k] or 1.0)
		result[k] = clamp(w * jitter(rnd), AIProfile.WEIGHT_RANGE[1], AIProfile.WEIGHT_RANGE[2])
	end
	return result
end


-- a personality of main (~70 %) and secondary (~30 %) style with up to
-- 10 % jitter on every value; an invalid/equal secondary is replaced
function AIProfile.MakePersonality(main, secondary, rnd)
	rnd = rnd or math.random
	if not isStyle(main) then
		main = AIProfile.STYLES[rnd(1, #AIProfile.STYLES)]
	end
	if not isStyle(secondary) or secondary == main then
		secondary = AIProfile.PickSecondaryStyle(main, rnd)
	end

	local picks = {}
	local mainValues = styleValues(main, rnd, picks)
	local secondaryValues = styleValues(secondary, rnd, picks)

	local p = AIPersonality()
	p.mainStyle = main
	p.secondaryStyle = secondary
	local share = AIProfile.MAIN_SHARE
	for _, key in ipairs(AIProfile.KNOBS) do
		local range = AIProfile.RANGES[key]
		local value = share * mainValues[key] + (1 - share) * secondaryValues[key]
		p[key] = clamp(value * jitter(rnd), range[1], range[2])
	end
	for _, key in ipairs(AIProfile.LEGACY_KNOBS) do
		local range = AIProfile.LEGACY_RANGES[key]
		p[key] = rnd(range[1], range[2])
	end
	p.genreWeights = blendWeights(mainValues.genreWeights, secondaryValues.genreWeights, rnd)
	p.targetGroupWeights = blendWeights(mainValues.targetGroupWeights, secondaryValues.targetGroupWeights, rnd)
	p.productionFocus = picks.productionFocus or ""
	return p
end


function AIProfile.PickSecondaryStyle(main, rnd)
	rnd = rnd or math.random
	local others = {}
	for _, style in ipairs(AIProfile.STYLES) do
		if style ~= main then table.insert(others, style) end
	end
	return others[rnd(1, #others)]
end


-- main style per player ID: distinct while there are free styles
-- (takenStyles are skipped first), then styles repeat
-- returns playerID -> style
function AIProfile.AssignStyles(playerIDs, takenStyles, rnd)
	rnd = rnd or math.random
	local taken = {}
	for _, style in ipairs(takenStyles or {}) do taken[style] = true end

	local pool = {}
	for _, style in ipairs(AIProfile.STYLES) do
		if not taken[style] then table.insert(pool, style) end
	end
	shuffle(pool, rnd)

	-- sorted, so every caller gets the same result for the same rnd
	local ids = copyList(playerIDs)
	table.sort(ids)

	local result = {}
	for _, id in ipairs(ids) do
		if #pool == 0 then pool = shuffle(copyList(AIProfile.STYLES), rnd) end
		result[id] = table.remove(pool, 1)
	end
	return result
end


-- Each AI runs in its own Lua state and cannot see the others' choice.
-- All AIs of a game share the game ID (TVT.GetGameID(), random per game,
-- unrelated to the game's random seed and to any game state), so each
-- one computes the same assignment of all four player IDs and takes its
-- own entry - 4 players get 4 distinct main styles, a new game reshuffles.
function AIProfile.GetMainStyle(playerID, gameSeed)
	local assignment = AIProfile.AssignStyles({1, 2, 3, 4}, nil, AIProfile.SeededRandom(gameSeed))
	return assignment[playerID] or AIProfile.STYLES[1]
end


-- "early" | "mid" | "late" by game day (1 = first day) and state
-- (money, reachShare = share of all receivers, 0..1)
function AIProfile.GetPhase(day, money, reachShare)
	day = day or 1
	money = money or 0
	reachShare = reachShare or 0
	if day >= 35 or (day >= 18 and (reachShare >= 0.25 or money >= 5000000)) then
		return "late"
	elseif day >= 10 or (day >= 4 and (reachShare >= 0.08 or money >= 1500000)) then
		return "mid"
	end
	return "early"
end


-- index of a phase (1 early .. 3 late), phases only move forward
function AIProfile.GetPhaseIndex(phase)
	for i, name in ipairs(AIProfile.PHASES) do
		if name == phase then return i end
	end
	return 0
end


-- the phase for the current day and state; never moves back (a bad day
-- late in the game does not restart the early game)
function AIProfile.AdvancePhase(currentPhase, day, money, reachShare)
	local phase = AIProfile.GetPhase(day, money, reachShare)
	if AIProfile.GetPhaseIndex(currentPhase) > AIProfile.GetPhaseIndex(phase) then
		return currentPhase
	end
	return phase
end


-- weight of a goal in a phase, shaped by the personality
-- keys: "money", "reach", "programme", "betty", "image", "production"
-- (unknown keys and phases give 1.0; personality may be nil)
function AIProfile.PhaseWeight(personality, phase, key)
	local phaseWeights = AIProfile.PHASE_WEIGHTS[phase] or AIProfile.PHASE_WEIGHTS.mid
	local weight = phaseWeights[key] or 1.0
	if personality == nil then return weight end

	-- each factor is 1.0 in the middle of its knob (profitImage 50,
	-- expansionDrive 5, production 5); the constructor defaults
	-- (profitImage 30, production 3) give money 1.12, image/betty 0.88
	-- and production 0.8 - callers compare weights, they do not rely on 1.0
	local image = personality.profitImage / 100
	if key == "money" then
		weight = weight * (1.3 - 0.6 * image)
	elseif key == "image" or key == "betty" then
		weight = weight * (0.7 + 0.6 * image)
	elseif key == "reach" then
		weight = weight * (0.6 + 0.08 * (personality.expansionDrive or 5))
	elseif key == "production" then
		weight = weight * (0.5 + 0.1 * personality.production)
	end
	return weight
end


local function isSet(value)
	return type(value) == "number" and value > 0
end


-- Creates player.Skill / player.Personality when missing (new game,
-- restarted AI, savegame from before the profile) - pure, no engine calls.
-- Legacy values of an old savegame are kept: Ventruesome/NewsPriority/
-- ExpansionPriority become risk/news/expansion, and on "normal" skill
-- BrainSpeed/startTaskAtPriority stay as they were (= today's AI).
-- level: AI skill level, mainStyle: see GetMainStyle
-- secondaryStyle: optional (nil = random), e.g. forced by the benchmark
function AIProfile.MigrateLegacy(player, level, mainStyle, rnd, secondaryStyle)
	rnd = rnd or math.random

	if player.Skill == nil then
		local skill = AISkill.FromLevel(level, rnd)
		if skill.level == "normal" then
			if isSet(player.BrainSpeed) then skill.brainSpeed = player.BrainSpeed end
			if isSet(player.startTaskAtPriority) then skill.startTaskAtPriority = player.startTaskAtPriority end
		end
		player.Skill = skill
	end

	if player.Personality == nil then
		local personality = AIProfile.MakePersonality(mainStyle, secondaryStyle, rnd)
		if isSet(player.Ventruesome) then personality.risk = player.Ventruesome end
		if isSet(player.NewsPriority) then personality.news = player.NewsPriority end
		if isSet(player.ExpansionPriority) then personality.expansion = player.ExpansionPriority end
		player.Personality = personality
	end

	AIProfile.SyncLegacy(player)
end


-- "Main/Secondary" (e.g. "Image/Growth") -> main, secondary
-- Only the AI benchmark harness sets such a value (TVT.GetForcedAIStyles);
-- empty or unknown styles give nil (the normal assignment is used).
function AIProfile.ParseForcedStyles(text)
	if type(text) ~= "string" or text == "" then return nil, nil end
	local main, secondary = text:match("^%s*([%a]+)%s*/?%s*([%a]*)%s*$")
	if not isStyle(main) then return nil, nil end
	if not isStyle(secondary) or secondary == main then secondary = nil end
	return main, secondary
end


-- legacy fields as mirrors for code not yet migrated to the profile
function AIProfile.SyncLegacy(player)
	player.Ventruesome = player.Personality.risk
	player.NewsPriority = player.Personality.news
	player.ExpansionPriority = player.Personality.expansion
	player.BrainSpeed = player.Skill.brainSpeed
	player.startTaskAtPriority = player.Skill.startTaskAtPriority
end


function AIProfile.Describe(player)
	local s = player.Skill
	local p = player.Personality
	return "skill=" .. s.level .. " brainSpeed=" .. s.brainSpeed .. " taskPrio=" .. s.startTaskAtPriority ..
		" noise=" .. s.priorityNoise .. " mistakes=" .. s.mistakeRate ..
		" | styles=" .. p.mainStyle .. "/" .. p.secondaryStyle ..
		string.format(" risk=%.1f profitImage=%.0f news=%.1f expansion=%.1f aggression=%.1f production=%.1f expansionDrive=%.1f",
			p.risk, p.profitImage, p.news, p.expansion, p.aggression, p.production, (p.expansionDrive or 5)) ..
		(p.productionFocus ~= "" and (" focus=" .. p.productionFocus) or "")
end
-- <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
