'AI benchmark harness: plays AI-vs-AI games without any input and writes
'one CSV row per player and game day (dev tool, see tools/aibench/README.md)
'
'Off in normal games. Enabled by the environment variable
'   TVT_AI_BENCH=<path to bench xml>
'
'This file is included by main.bmx (it needs TApp, TSaveGame and the main
'menu screen from there). main.bmx calls TAIBench.Update() once per loop
'when TAIBench.IsEnabled().
'
'Bench xml (all elements <name value="..."/> inside <aibench>):
'   days           game day (days run since game start) to quit after
'   outCsv         CSV file the rows are appended to
'   broadcastMode  0 = 24h, 1 = classic
'   savegame       optional: load this savegame instead of a new game
'   aiScript<N>    optional: Lua AI script for seat N (1-4)
'   aiName<N>      optional: label for the CSV ("script" column)
'   aiSkill<N>     optional: easy/normal/hard (default normal)
'   aiStyles<N>    optional: "Main/Secondary" forced play styles
'   aiPlayToWin<N> optional: 1/0 overrides <aiPlayToWin> of the game settings
'   seed           optional: engine random seed (0 = random)
'   run            optional: run number for the CSV
'   rotate         optional: seat rotation, player P gets seat ((P-1+rotate) mod 4)+1
'   speed          optional: world time factor (default 24000, see the speed search in
'                  docs/superpowers/plans/2026-11-28-strong-ai-log.md)
'   syncAI         optional: 1 = game waits for the AI every minute (default 1)
'   renderFps      optional: frames per second while running, 0 = no
'                  drawing at all (default 0)
'   ups            optional: updates per second (default speed * 60 / 1000,
'                  so every update advances the same game time as speed
'                  1000 at the normal 60 updates)
'   quietLog       optional: 1 = no AI log files, app log only warnings and
'                  errors (default 1)
'   saveAtDays     optional: e.g. "1,10,25" - save at the end of these days
'   saveDir        optional: directory for these savegames
'   saveName       optional: name prefix of these savegames (default "phase")
'   freshAI        optional: 1 = loaded savegames start fresh AIs (default 1)
'   startYear      optional: start year of new games (default 1985)
'   maxRealMinutes optional: quit after this many real minutes (default 0 = off)
'   stopAtLove     optional: quit after the row of the first day on which a
'                  player has this much Betty love (10000 = Betty won, 0 = off)
'   watchdogSeconds optional: hang watchdog - main loop without heartbeat or
'                  one AI event running longer than this writes
'                  logfiles/hang-*.dmp/.txt and exits with code 0x48414E47
'                  (default 60, 0 = off)
'   hourlyCsv      optional: CSV with one row per player and game hour
'                  (programme/ad on air, audience, contracts so far)
'   debugCrash     tests only: crash (access violation in DebugCrashHere) at
'                  02:00 of this day
'   debugHang      tests only: "main:<day>", "ai:<day>" or "ailoop:<day>" -
'                  hang the main loop, the next AI event or the next AI
'                  update thread loop with events queued, at 02:00 of this day
'
'Rows are written at 02:00 of each day for the game day that just ended
'(after the classic mode deadline and the midnight accounting).
Type TAIBench
	Global _checked:Int = False
	Global _enabled:Int = False
	Global _instance:TAIBench

	Const STATE_WAIT_MENU:Int = 0
	Const STATE_SETTINGS:Int = 1
	Const STATE_STARTING:Int = 2
	Const STATE_RUNNING:Int = 3
	Const STATE_QUIT:Int = 4

	Const ROW_HOUR:Int = 2

	Field config:TData = New TData
	Field configURI:String
	Field state:Int = STATE_WAIT_MENU
	Field stateLoops:Int = 0
	Field loadedSavegame:Int = False

	Field days:Int = 28
	Field run:Int = 1
	Field rotate:Int = 0
	Field speed:Int = 24000
	Field renderFps:Int = 0
	Field ups:Int = 60
	Field saveAtDays:Int[]
	Field saveDir:String
	Field saveName:String
	Field outCsv:String
	Field logURI:String
	Field maxRealMinutes:Int = 0
	Field hourlyCsv:String

	'per player (index 0-3), seat values after rotation
	Field scripts:String[4]
	Field names:String[4]
	Field skills:String[4]
	Field styles:String[4]
	Field playToWin:Int[] = [-1, -1, -1, -1]

	'cumulative counters per player
	Field contractsDone:Int[4]
	Field contractsFailed:Int[4]
	'Betty's love from broadcasts since the start (as TBetty scores them)
	'and broadcast culture programme blocks
	Field loveProgramme:Int[4]
	Field loveNews:Int[4]
	Field cultureBlocks:Int[4]
	Field luaErrorsBase:Int[4]
	'last seen AI object and its counters (AIs are replaced on bankruptcy)
	Field lastAI:TAiBase[4]
	Field lastAIErrors:Int[4]
	Field lastAIEventTime:Long[4]
	Field lastAITicks:Long[4]
	'values of the running day
	Field dayEventTime:Long[4]
	Field dayTicks:Long[4]
	Field dayMaxQueue:Int[4]
	Field dayMinutes:Int = 0

	Field lastRowDay:Int = 0
	'hours before the start of the (loaded) game are not counted
	Field startDay:Int
	Field startHour:Int
	Field startRealTime:Long
	Field dayRealTime:Long
	Field _eventListeners:TEventListenerBase[]


	Function IsEnabled:Int()
		If Not _checked
			_checked = True
			Local uri:String = getenv_("TVT_AI_BENCH")
			If uri
				_instance = New TAIBench
				_enabled = _instance.LoadConfig(uri)
				'unattended: a crash ends the game without the Windows error dialog
				If _enabled Then TVTCrash_SetQuiet(1)
			EndIf
		EndIf
		Return _enabled
	End Function


	Function Update()
		If _instance Then _instance._Update()
	End Function


	Method LoadConfig:Int(uri:String)
		configURI = uri
		If FileType(uri) <> FILETYPE_FILE
			Print "AIBENCH: config ~q" + uri + "~q not found."
			Return False
		EndIf

		Local xml:TXmlHelper = TXmlHelper.Create(uri, "", False)
		If Not xml Or Not xml.GetRootNode()
			Print "AIBENCH: config ~q" + uri + "~q not readable."
			Return False
		EndIf
		For Local node:TxmlNode = EachIn TXmlHelper.GetNodeChildElements(xml.GetRootNode())
			config.AddString(node.GetName(), TXmlHelper.FindAttribute(node, "value", ""))
		Next

		days = config.GetInt("days", 28)
		run = config.GetInt("run", 1)
		rotate = config.GetInt("rotate", 0)
		speed = config.GetInt("speed", 24000)
		renderFps = config.GetInt("renderFps", 0)
		ups = config.GetInt("ups", Max(60, speed * 60 / 1000))
		maxRealMinutes = config.GetInt("maxRealMinutes", 0)
		hourlyCsv = config.GetString("hourlyCsv", "")
		outCsv = config.GetString("outCsv", "logfiles/aibench.csv")
		logURI = outCsv + ".log"
		saveDir = config.GetString("saveDir", "D:/AIPC/tvtower-ai-saves")
		saveName = config.GetString("saveName", "phase")
		For Local s:String = EachIn config.GetString("saveAtDays", "").Split(",")
			If s.Trim() Then saveAtDays :+ [Int(s.Trim())]
		Next

		For Local playerID:Int = 1 To 4
			Local seat:Int = ((playerID - 1 + rotate) Mod 4) + 1
			scripts[playerID-1] = config.GetString("aiScript" + seat, "")
			names[playerID-1] = config.GetString("aiName" + seat, "")
			If Not names[playerID-1]
				If scripts[playerID-1] Then names[playerID-1] = scripts[playerID-1] Else names[playerID-1] = "current"
			EndIf
			skills[playerID-1] = config.GetString("aiSkill" + seat, "normal").ToLower()
			styles[playerID-1] = config.GetString("aiStyles" + seat, "")
			playToWin[playerID-1] = config.GetInt("aiPlayToWin" + seat, -1)
		Next

		Log("config ~q" + uri + "~q loaded: run=" + run + " rotate=" + rotate + " days=" + days + " speed=" + speed + " ups=" + ups + " mode=" + config.GetInt("broadcastMode", 0) + " cwd=~q" + CurrentDir() + "~q")
		Return True
	End Method


	Method Log(text:String)
		Local line:String = "[" + CurrentDate() + " " + CurrentTime() + "] run " + run + ": " + text
		Print "AIBENCH: " + line
		If ExtractDir(logURI) Then TFileHelper.EnsureWriteableDirectoryExists(ExtractDir(logURI))
		Local stream:TStream = AppendStream(logURI)
		If Not stream Then stream = WriteStream(logURI)
		If stream
			stream.WriteLine(line)
			stream.Close()
		EndIf
	End Method


	'overrides in memory only - config/DEV.xml stays untouched
	Method ApplyDevConfig()
		For Local playerID:Int = 1 To 4
			If scripts[playerID-1]
				GameRules.devConfig.AddString("playerAIScript" + playerID, scripts[playerID-1])
			Else
				GameRules.devConfig.Remove("playerAIScript" + playerID)
			EndIf
			If styles[playerID-1]
				GameRules.devConfig.AddString("aiStyles" + playerID, styles[playerID-1])
			Else
				GameRules.devConfig.Remove("aiStyles" + playerID)
			EndIf
			If playToWin[playerID-1] >= 0
				GameRules.devConfig.AddInt("aiPlayToWin" + playerID, playToWin[playerID-1])
			Else
				GameRules.devConfig.Remove("aiPlayToWin" + playerID)
			EndIf
		Next
		GameRules.devConfig.AddBool("DEV_SYNC_AI_ON_TIME", config.GetInt("syncAI", 1) = 1)
	End Method


	Method _Update()
		stateLoops :+ 1

		Select state
			Case STATE_WAIT_MENU
				'wait until the main menu is shown
				If GetGame().gamestate <> TGame.STATE_MAINMENU Or Not ScreenMainMenu Then Return
				If stateLoops < 10 Then Return

				PrepareApp()
				startRealTime = Time.MilliSecsLong()
				If config.GetString("savegame", "")
					StartFromSavegame(config.GetString("savegame", ""))
				Else
					ScreenMainMenu.PrepareGameObject()
					GetGame().onlinegame = False
					GetGame().networkgame = False
					GetGame().SetGamestate(TGame.STATE_SETTINGSMENU)
					SetState(STATE_SETTINGS)
				EndIf

			Case STATE_SETTINGS
				'let the settings screen initialize (it sets a random seed)
				If stateLoops < 10 Then Return
				If ScreenCollection.GetCurrentScreen() And ScreenCollection.GetCurrentScreen().name <> "GameSettings" Then Return
				StartNewGame()
				SetState(STATE_STARTING)

			Case STATE_STARTING
				If GetGame().gamestate <> TGame.STATE_RUNNING Then Return
				OnGameRunning()
				SetState(STATE_RUNNING)

			Case STATE_RUNNING
				'classic mode resets the speed after the night
				If TClassicWorkday.GetInstance().IsSpeedChangeAllowed() And Int(GetWorldTime()._timeFactor) <> speed
					GetGame().SetGameSpeed(speed)
				EndIf
				GameConfig.InRoomTimeSlowDownMod = 1.0

				SampleAI()

				If maxRealMinutes > 0 And Time.MilliSecsLong() - startRealTime > maxRealMinutes * 60000
					Log("real time limit of " + maxRealMinutes + " minutes reached - quitting")
					SetState(STATE_QUIT)
				EndIf

			Case STATE_QUIT
				'let a pending save finish first
				If TSaveGame.toSaveNow And stateLoops < 20000 Then Return
				Log("quit after " + ((Time.MilliSecsLong() - startRealTime) / 1000) + " s")
				'stop the AI threads first: exiting with running AI threads can crash
				For Local playerID:Int = 1 To 4
					If GetPlayer(playerID) Then GetPlayer(playerID).StopAI()
				Next
				TApp.ExitApp = True
		End Select
	End Method


	Method SetState(newState:Int)
		state = newState
		stateLoops = 0
	End Method


	'nothing may pause the game or need a click
	Method PrepareApp()
		IngameHelpWindowCollection.showHelp = False
		GameConfig.autoSaveIntervalHours = 0
		GameConfig.InRoomTimeSlowDownMod = 1.0
		GetSoundManagerBase().Mute(True)
	End Method


	Method StartNewGame()
		'same as the start button of the settings screen (singleplayer)
		GetGame().mission = Null
		GameRules.devConfig = GameRules.devConfigBackup.Copy()
		ApplyDevConfig()
		If config.GetInt("broadcastMode", 0) = 1
			GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
		Else
			GameRules.broadcastMode = TGameRules.BROADCASTMODE_24H
		EndIf
		Local startYear:Int = config.GetInt("startYear", 1985)
		GetGame().userStartYear = startYear
		GetGame().SetStartYear(startYear)
		Local seed:Int = config.GetInt("seed", 0)
		If seed <> 0 Then GetGame().SetRandomizerBase(seed)

		For Local playerID:Int = 1 To 4
			'AI players: skill only, their economy stays "normal"
			GetPlayer(playerID).SetDifficulty(skills[playerID-1])
		Next

		Log("starting new game: seed=" + GetGame().GetRandomizerBase() + " startYear=" + startYear)
		GetGame().SetGamestate(TGame.STATE_PREPAREGAMESTART)
	End Method


	Method StartFromSavegame(uri:String)
		ApplyDevConfig()
		Log("loading savegame ~q" + uri + "~q")
		If Not TSaveGame.Load(uri, "", False, True)
			Log("loading savegame ~q" + uri + "~q failed - quitting")
			SetState(STATE_QUIT)
			Return
		EndIf
		'loading clears the licence GUID cache. If an AI thread is the first
		'to need it, it waits for the main thread to build it, while the main
		'thread waits for the AI (DEV_SYNC_AI_ON_TIME): deadlock. Build it here.
		GetProgrammeLicenceCollection()._GetLicencesGUID()
		loadedSavegame = True
		SetState(STATE_STARTING)
	End Method


	Method OnGameRunning()
		'savegames may bring their own dev config values
		ApplyDevConfig()
		PrepareApp()

		Local freshAI:Int = loadedSavegame And config.GetInt("freshAI", 1) = 1
		For Local playerID:Int = 1 To 4
			Local player:TPlayer = GetPlayer(playerID)
			If loadedSavegame
				player.SetDifficulty(skills[playerID-1])
				player.aiSkillGUID = skills[playerID-1]
			EndIf
			If freshAI Or Not player.IsLocalAI()
				player.StopAI()
				player.SetLocalAIControlled()
				player.InitAI( New TAI.Create(playerID, GetGame().GetPlayerAIFileURI(playerID)) )
				player.playerAI.CallOnInit()
			EndIf
		Next

		GetGame().SetGameSpeed(speed)
		GetDeltaTimer().SetUpdateRate(ups)
		If renderFps > 0
			GetDeltaTimer().SetRenderRate(renderFps)
		Else
			'simulation only: no drawing (a rate > 0 keeps the loop's idle delay)
			GetDeltaTimer().SetRenderRate(1)
			GetDeltaTimer()._funcRender = Null
		EndIf
		If config.GetInt("quietLog", 1) = 1
			AiLogEnabled = False
			TLogger.setLogMode(LOG_ERROR | LOG_WARNING)
			TLogger.setPrintMode(0)
		EndIf

		_eventListeners :+ [ EventManager.registerListenerMethod(GameEventKeys.Game_OnHour, Self, "OnHour") ]
		_eventListeners :+ [ EventManager.registerListenerMethod(GameEventKeys.Game_OnMinute, Self, "OnMinute") ]
		_eventListeners :+ [ EventManager.registerListenerMethod(GameEventKeys.AdContract_OnFinish, Self, "OnAdContract") ]
		_eventListeners :+ [ EventManager.registerListenerMethod(GameEventKeys.AdContract_OnFail, Self, "OnAdContract") ]
		_eventListeners :+ [ EventManager.registerListenerMethod(GameEventKeys.Broadcasting_BeforeFinishAllProgrammeBlockBroadcasts, Self, "OnProgrammeBlocks") ]
		_eventListeners :+ [ EventManager.registerListenerMethod(GameEventKeys.Broadcasting_BeforeFinishAllNewsShowBroadcasts, Self, "OnNewsShows") ]

		Local watchdogSeconds:Int = config.GetInt("watchdogSeconds", 60)
		If watchdogSeconds > 0 Then TVTCrash_StartWatchdog(watchdogSeconds)

		lastRowDay = GetWorldTime().GetDaysRun()
		startDay = GetWorldTime().GetDay()
		startHour = GetWorldTime().GetDayHour()
		dayRealTime = Time.MilliSecsLong()
		Local text:String
		For Local i:Int = 0 Until 4
			text :+ " P" + (i+1) + "=" + names[i] + "/" + skills[i] + "/" + styles[i]
		Next
		Log("game running at day " + lastRowDay + ", " + GetWorldTime().GetFormattedGameDate() + ":" + text)
	End Method


	Method OnAdContract:Int(triggerEvent:TEventBase)
		Local contract:TNamedGameObject = TNamedGameObject(triggerEvent.GetSender())
		If Not contract Or contract.owner < 1 Or contract.owner > 4 Then Return False
		If triggerEvent.GetEventKey() = GameEventKeys.AdContract_OnFinish
			contractsDone[contract.owner-1] :+ 1
		Else
			contractsFailed[contract.owner-1] :+ 1
		EndIf
	End Method


	Method OnProgrammeBlocks:Int(triggerEvent:TEventBase)
		Local broadcasts:TBroadcastMaterial[] = TBroadcastMaterial[](triggerEvent.GetData().Get("broadcasts"))
		Local hour:Int = triggerEvent.GetData().GetInt("hour", -1)
		For Local material:TBroadcastMaterial = EachIn broadcasts
			If material.owner < 1 Or material.owner > 4 Then Continue
			loveProgramme[material.owner-1] :+ TBetty.CalculateProgrammeScore(material, hour)
			Local programme:TProgramme = TProgramme(material)
			If programme And programme.data.HasFlag(TVTProgrammeDataFlag.CULTURE) Then cultureBlocks[material.owner-1] :+ 1
		Next
	End Method


	Method OnNewsShows:Int(triggerEvent:TEventBase)
		Local broadcasts:TBroadcastMaterial[] = TBroadcastMaterial[](triggerEvent.GetData().Get("broadcasts"))
		For Local newsShow:TNewsShow = EachIn broadcasts
			If newsShow.owner < 1 Or newsShow.owner > 4 Then Continue
			loveNews[newsShow.owner-1] :+ TBetty.CalculateNewsShowScore(newsShow)
		Next
	End Method


	Method OnMinute:Int(triggerEvent:TEventBase)
		dayMinutes :+ 1
		'exact game time for crash/hang reports (main.bmx updates only once per real second)
		TVTCrash_SetContext(GetWorldTime().GetFormattedGameDate())
	End Method


	'collect AI counters (Lua errors, time, ticks); a replaced AI (bankrupt
	'player) starts its counters at 0 again
	Method SampleAI()
		For Local i:Int = 0 Until 4
			Local ai:TAiBase = GetPlayer(i+1).playerAI
			If Not ai Or Not ai._luaEngine Then Continue

			If ai <> lastAI[i]
				If lastAI[i] Then luaErrorsBase[i] :+ lastAIErrors[i]
				lastAI[i] = ai
				lastAIErrors[i] = 0
				lastAIEventTime[i] = 0
				lastAITicks[i] = 0
			EndIf

			lastAIErrors[i] = ai._luaEngine.errorCount
			dayEventTime[i] :+ ai.eventTimeTotal - lastAIEventTime[i]
			dayTicks[i] :+ ai.ticks - lastAITicks[i]
			lastAIEventTime[i] = ai.eventTimeTotal
			lastAITicks[i] = ai.ticks
			dayMaxQueue[i] = Max(dayMaxQueue[i], ai.GetNextEventCount())
		Next
	End Method


	Method OnHour:Int(triggerEvent:TEventBase)
		If state <> STATE_RUNNING Then Return False
		Local eventTime:Long = triggerEvent.GetData().GetLong("time", -1)
		If hourlyCsv Then WriteHourlyRows(eventTime)
		If GetWorldTime().GetDayHour(eventTime) <> ROW_HOUR Then Return False

		Local day:Int = GetWorldTime().GetDaysRun(eventTime)
		If day <= lastRowDay Then Return False
		lastRowDay = day

		SampleAI()
		WriteRows(day, GetWorldTime().GetDay(eventTime) - 1)
		LogDinners(day - 1)

		Local realSeconds:Float = (Time.MilliSecsLong() - dayRealTime) / 1000.0
		Log("day " + day + " done in " + StringHelper.printf("%.1f", [String(realSeconds)]) + " s (minutes=" + dayMinutes + ")")
		Log("genre popularity moved (summed, since start): broadcasts=" + StringHelper.printf("%.1f", [String(TPopularity.genreMoveByBroadcast)]) + " update=" + StringHelper.printf("%.1f", [String(TPopularity.genreMoveByUpdate)]))
		Local genreLine:String = ""
		For Local pop:TPopularity = EachIn GetPopularityManager().popularities.Values()
			If Not pop.referenceGUID.StartsWith("moviegenre") Then Continue
			genreLine :+ " " + pop.referenceGUID.Replace("moviegenre-", "g") + "=" + Int(pop.Popularity) + "/" + Int(pop.LongTermPopularity)
		Next
		Log("genre day " + day + ":" + genreLine)
		dayRealTime = Time.MilliSecsLong()
		For Local i:Int = 0 Until 4
			dayEventTime[i] = 0
			dayTicks[i] = 0
			dayMaxQueue[i] = 0
		Next
		dayMinutes = 0

		For Local saveDay:Int = EachIn saveAtDays
			If saveDay = day
				Local uri:String = saveDir + "/" + saveName + "-day" + StringHelper.RSetChar(day, 3, "0") + "." + GameConfig.GetSavegameExtension()
				TFileHelper.EnsureWriteableDirectoryExists(saveDir)
				Log("saving ~q" + uri + "~q (done when saving is allowed)")
				TSaveGame.PrepareAutoSave(uri)
			EndIf
		Next

		If day >= days Then SetState(STATE_QUIT)
		'stopAtLove: quit as soon as one player has this much love (Betty won)
		Local stopAtLove:Int = config.GetInt("stopAtLove", 0)
		If stopAtLove > 0
			For Local playerID:Int = 1 To 4
				If GetBetty().GetInLove(playerID) >= stopAtLove
					Log("player " + playerID + " reached Betty love " + GetBetty().GetInLove(playerID) + " on day " + day + ": stopping")
					SetState(STATE_QUIT)
					Exit
				EndIf
			Next
		EndIf
		DebugFailures(day)
		Return True
	End Method


	'who gave Betty the dinner of that game day (days run) and when
	'(once a day for all channels), and all other presents of the day
	Method LogDinners(daysRun:Int)
		Local text:String
		For Local playerID:Int = 1 To 4
			For Local action:TBettyPresentGivingAction = EachIn GetBetty().GetPresentHistory(playerID)
				If GetWorldTime().GetDaysRun(action.time) <> daysRun Then Continue
				text :+ " P" + playerID + ":" + action.present.index + "@" + GetWorldTime().GetFormattedTime(action.time)
			Next
		Next
		If text Then Log("presents day " + daysRun + ":" + text)
	End Method


	'tests of the crash reports / hang watchdog (bench xml debugCrash, debugHang)
	Method DebugFailures(day:Int)
		If config.GetInt("debugCrash", 0) = day
			Log("debugCrash: crashing now")
			DebugCrashHere()
		EndIf
		Local hang:String[] = config.GetString("debugHang", "").Split(":")
		If hang.length = 2 And Int(hang[1]) = day
			Log("debugHang: hanging " + hang[0])
			Select hang[0]
				Case "ai"     TVTCrash_Debug(3)
				Case "ailoop" TVTCrash_Debug(4)
				Default       TVTCrash_Debug(2)
			End Select
		EndIf
	End Method


	'access violation inside BlitzMax code (write to address 0):
	'tests that crash reports resolve to this function and line
	Method DebugCrashHere()
		'(a Null object would not crash: it is the shared null instance)
		Local target:Int Ptr = Int Ptr(Byte Ptr(config.GetInt("debugCrashAddress", 0)))
		target[0] = run
		Log("debugCrash: survived")
	End Method


	'one row per player for the hour that just ended
	Method WriteHourlyRows(eventTime:Long)
		Local hourTime:Long = eventTime - TWorldTime.HOURLENGTH
		Local hour:Int = GetWorldTime().GetDayHour(hourTime)
		Local stat:TDailyBroadcastStatistic = GetDailyBroadcastStatistic(GetWorldTime().GetDay(hourTime))
		Local isNew:Int = FileType(hourlyCsv) <> FILETYPE_FILE
		If isNew Then TFileHelper.EnsureWriteableDirectoryExists(ExtractDir(hourlyCsv))
		Local stream:TStream
		If isNew Then stream = WriteStream(hourlyCsv) Else stream = AppendStream(hourlyCsv)
		If Not stream Then Return
		If isNew Then stream.WriteLine("run,day,hour,player,programme,ad,audience,contractsDone,contractsFailed,aiTicks")
		For Local i:Int = 0 Until 4
			Local programme:Int = 0
			Local ad:Int = 0
			Local audience:Long = 0
			If stat
				Local result:TAudienceResultBase = stat.GetAudienceResult(i+1, hour, False)
				If result And result.broadcastMaterial And Not result.broadcastOutage Then programme = 1
				If result And result.audience Then audience = result.audience.GetTotalSum()
				Local adResult:TAudienceResultBase = stat.GetAdAudienceResult(i+1, hour, False)
				If adResult And adResult.broadcastMaterial And Not adResult.broadcastOutage Then ad = 1
			EndIf
			Local ticks:Long = 0
			If GetPlayer(i+1).playerAI Then ticks = GetPlayer(i+1).playerAI.ticks
			stream.WriteLine(run + "," + GetWorldTime().GetDaysRun(hourTime) + "," + hour + "," + (i+1) + "," + programme + "," + ad + "," + audience + "," + contractsDone[i] + "," + contractsFailed[i] + "," + ticks)
		Next
		stream.Close()
	End Method


	Method WriteRows(day:Int, broadcastDay:Int)
		Local isNew:Int = FileType(outCsv) <> FILETYPE_FILE
		If isNew Then TFileHelper.EnsureWriteableDirectoryExists(ExtractDir(outCsv))
		Local stream:TStream
		If isNew Then stream = WriteStream(outCsv) Else stream = AppendStream(outCsv)
		If Not stream
			Log("cannot write ~q" + outCsv + "~q")
			Return
		EndIf
		If isNew
			stream.WriteLine("run,day,player,script,skill,styles,money,credit,netWorth,primeShare,totalShare,image,reach,bettyLove,contractsDone,contractsFailed,outageHours,luaErrors,aiTickMs,bankruptcies,minutes,aiTicks,aiMaxQueue,penalties,adIncome,creditInterest,stations,crisisEntries,crisisHours,bettyPresents,bettySpend,sabotages,sabotageTargets,productions,winDay,bettyDinners,castSlots,castReused,loveProgramme,loveNews,cultureBlocks")
		EndIf

		Local primeShare:Float[4]
		Local totalShare:Float[4]
		Local outageHours:Int[4]
		Local firstHour:Int = 0
		If broadcastDay = startDay Then firstHour = startHour
		CalculateShares(broadcastDay, firstHour, primeShare, totalShare, outageHours)

		For Local i:Int = 0 Until 4
			Local playerID:Int = i + 1
			Local player:TPlayer = GetPlayer(playerID)
			Local finance:TPlayerFinance = GetPlayerFinance(playerID)
			Local money:Long = finance.GetMoney()
			Local credit:Long = finance.GetCredit()

			Local skill:String = player.GetAISkillGUID().ToLower()
			Local usedStyles:String = "-"
			If player.aiData And player.aiData.GetString("profileStyles", "") Then usedStyles = player.aiData.GetString("profileStyles", "")
			'crisis mode of the current AI (entries, hours in crisis; "0" for others)
			Local crisisEntries:String = "0"
			Local crisisHours:String = "0"
			If player.aiData
				crisisEntries = player.aiData.GetString("crisisEntries", "0")
				crisisHours = player.aiData.GetString("crisisHours", "0")
			EndIf
			'long-term goals of the current AI: Betty presents (count, money),
			'sabotage (count, "day:target" list) and started productions
			Local goalFields:String[] = ["0", "0", "0", "-", "0", "-", "0", "0", "0"]
			If player.aiData
				goalFields = [player.aiData.GetString("bettyPresents", "0"), player.aiData.GetString("bettySpend", "0"), ..
				              player.aiData.GetString("sabotages", "0"), CsvText(player.aiData.GetString("sabotageTargets", "-")), ..
				              player.aiData.GetString("productions", "0"), ..
				              player.aiData.GetString("winDay", "-"), player.aiData.GetString("bettyDinners", "0"), ..
				              "0", "0"]
				If player.playerAI
					goalFields[7] = String(player.playerAI.castSlots)
					goalFields[8] = String(player.playerAI.castReused)
				EndIf
			EndIf

			Local aiTickMs:Float = 0
			If dayTicks[i] > 0 Then aiTickMs = Float(dayEventTime[i]) / dayTicks[i]
			'sums since the game start: ad penalties, ad and infomercial income, credit interest
			Local totalFinance:TPlayerFinance = GetPlayerFinanceCollection().GetTotal(playerID)

			Local fields:String[] = [..
				String(run), String(day), String(playerID), CsvText(names[i]), skill, usedStyles, ..
				String(money), String(credit), String(GetNetWorth(playerID)), ..
				StringHelper.printf("%.5f", [String(primeShare[i])]), ..
				StringHelper.printf("%.5f", [String(totalShare[i])]), ..
				StringHelper.printf("%.3f", [String(GetPublicImage(playerID).GetAverageImage())]), ..
				String(GetStationMap(playerID).GetReceivers()), ..
				String(GetBetty().GetInLove(playerID)), ..
				String(contractsDone[i]), String(contractsFailed[i]), String(outageHours[i]), ..
				String(luaErrorsBase[i] + lastAIErrors[i]), ..
				StringHelper.printf("%.4f", [String(aiTickMs)]), ..
				String(player.bankruptcyTimes.length), String(dayMinutes), String(dayTicks[i]), String(dayMaxQueue[i]), ..
				String(totalFinance.expense_penalty), String(totalFinance.income_ads), ..
				String(totalFinance.expense_creditInterest), String(GetStationMap(playerID).GetStationCount()), ..
				crisisEntries, crisisHours, ..
				goalFields[0], goalFields[1], goalFields[2], goalFields[3], goalFields[4], goalFields[5], goalFields[6], goalFields[7], goalFields[8], ..
				String(loveProgramme[i]), String(loveNews[i]), String(cultureBlocks[i]) ..
			]
			stream.WriteLine(",".Join(fields))
		Next
		stream.Close()

		WriteDecisionRows(day)
	End Method


	'decision statistics of the current AI (aiData "decisionStats" =
	'"key=value;key=value", counters since the game start): one row per
	'player and key in <outCsv without .csv>.decisions.csv
	Method WriteDecisionRows(day:Int)
		Local uri:String = outCsv
		If uri.ToLower().EndsWith(".csv") Then uri = uri[.. uri.length - 4]
		uri :+ ".decisions.csv"
		Local stream:TStream
		For Local i:Int = 0 Until 4
			Local player:TPlayer = GetPlayer(i + 1)
			If Not player.aiData Then Continue
			Local stats:String = player.aiData.GetString("decisionStats", "")
			If Not stats Then Continue
			If Not stream
				Local isNew:Int = FileType(uri) <> FILETYPE_FILE
				If isNew Then stream = WriteStream(uri) Else stream = AppendStream(uri)
				If Not stream Then Return
				If isNew Then stream.WriteLine("run,day,player,script,skill,styles,key,value")
			EndIf
			Local usedStyles:String = player.aiData.GetString("profileStyles", "-")
			Local prefix:String = run + "," + day + "," + (i + 1) + "," + CsvText(names[i]) + "," + player.GetAISkillGUID().ToLower() + "," + CsvText(usedStyles) + ","
			For Local entry:String = EachIn stats.Split(";")
				Local parts:String[] = entry.Split("=")
				If parts.length = 2 And parts[0].Trim() Then stream.WriteLine(prefix + CsvText(parts[0].Trim()) + "," + parts[1].Trim())
			Next
		Next
		If stream Then stream.Close()
	End Method


	Function CsvText:String(text:String)
		If text.Find(",") >= 0 Or text.Find("~q") >= 0 Then Return "~q" + text.Replace("~q", "~q~q") + "~q"
		Return text
	End Function


	'money minus credit plus what stations and licences would sell for
	Function GetNetWorth:Long(playerID:Int)
		Local finance:TPlayerFinance = GetPlayerFinance(playerID)
		Local result:Long = finance.GetMoney() - finance.GetCredit()

		Local map:TStationMap = GetStationMap(playerID)
		For Local station:TStationBase = EachIn map.stations
			result :+ station.GetSellPrice()
		Next

		Local collection:TPlayerProgrammeCollection = GetPlayerProgrammeCollection(playerID)
		Local lists:TList[] = [collection.singleLicences, collection.seriesLicences, collection.collectionLicences]
		For Local list:TList = EachIn lists
			For Local licence:TProgrammeLicence = EachIn list
				result :+ licence.GetSellPrice(playerID)
			Next
		Next
		Return result
	End Function


	'market share among the four channels: own programme audience divided
	'by the audience of all channels, averaged over the broadcast hours
	'(prime time: 18-23); outage = broadcast hour without programme;
	'hours before firstHour are skipped (game not started yet)
	Function CalculateShares(broadcastDay:Int, firstHour:Int, primeShare:Float[], totalShare:Float[], outageHours:Int[])
		Local stat:TDailyBroadcastStatistic = GetDailyBroadcastStatistic(broadcastDay)
		Local primeHours:Int
		Local totalHours:Int
		For Local hour:Int = firstHour To 23
			If Not GameRules.IsBroadcastHour(hour) Then Continue

			Local audience:Float[4]
			Local sum:Float = 0
			For Local i:Int = 0 Until 4
				Local result:TAudienceResultBase
				If stat Then result = stat.GetAudienceResult(i+1, hour, False)
				If Not result Or result.broadcastOutage Or Not result.broadcastMaterial
					outageHours[i] :+ 1
				EndIf
				If result And result.audience Then audience[i] = result.audience.GetTotalSum()
				sum :+ audience[i]
			Next
			If sum <= 0 Then Continue

			totalHours :+ 1
			If hour >= 18 Then primeHours :+ 1
			For Local i:Int = 0 Until 4
				totalShare[i] :+ audience[i] / sum
				If hour >= 18 Then primeShare[i] :+ audience[i] / sum
			Next
		Next
		For Local i:Int = 0 Until 4
			If totalHours > 0 Then totalShare[i] :/ totalHours
			If primeHours > 0 Then primeShare[i] :/ primeHours
		Next
	End Function
End Type
