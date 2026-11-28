SuperStrict
Import "Dig/base.util.event.bmx"
Import "Dig/base.util.time.bmx"
Import "game.gameeventkeys.bmx"
Import "game.gamerules.bmx"
Import "game.world.worldtime.bmx"
Import "game.player.bmx"
Import "game.roomhandler.base.bmx"


'workday of the classic broadcast mode:
'at broadcast end the clock stops and all figures leave (LEAVING),
'the night runs fast forward behind a "closed" screen (NIGHT), at
'workday start the clock stops again while the figures arrive
'(ARRIVING), then play resumes (WORKING).
'In 24h mode the state machine stays inert (always WORKING).
'The state is not saved: saving is only allowed while WORKING.
Type TClassicWorkday
	Const STATE_WORKING:Int = 0
	Const STATE_LEAVING:Int = 1
	Const STATE_NIGHT:Int = 2
	Const STATE_ARRIVING:Int = 3

	'world time factor while the night runs: 16 game hours (57600 s)
	'take 57600 / 6000 = 9.6 s real time at 60 updates per second
	'(about 1.7 game minutes per update, so no single update stalls)
	Const NIGHT_TIME_FACTOR:Int = 6000
	'fallbacks (ms real time - wall clock, so they keep running while
	'the game is paused or the escape menu is open; a long pause ends
	'the walk animation early):
	'figures still inside after this time get hidden (eg. stuck at
	'the elevator) so the night can begin
	Const LEAVING_TIMEOUT:Int = 20000
	'play resumes after this time even if a human figure did not reach
	'its boss (also the fallback if no figures are controlled)
	Const ARRIVING_TIMEOUT:Int = 30000

	Field state:Int = STATE_WORKING
	Field stateBeginRealTime:Long
	'world time factor the player had chosen before closing time
	Field savedTimeFactor:Float
	'players whose figure reached its boss while arriving (index =
	'playerID) - they may leave the boss room again before the others
	'arrived
	Field arrivedAtBoss:Int[] = New Int[5]
	'source of real time (ms) - replaceable for tests
	Field realTimeSource:Long() = DefaultRealTime

	Global _instance:TClassicWorkday


	Function GetInstance:TClassicWorkday()
		If Not _instance Then _instance = New TClassicWorkday
		Return _instance
	End Function


	Function DefaultRealTime:Long()
		Return Time.GetTimeGone()
	End Function


	'back to WORKING (new game, loaded game, game end)
	Method Reset()
		If state <> STATE_WORKING Then GetWorldTime().SetTimeFactor(savedTimeFactor)
		state = STATE_WORKING
	End Method


	Method GetState:Int()
		Return state
	End Method


	Method IsSavingAllowed:Int()
		Return state = STATE_WORKING
	End Method


	'player may not act (figures leave or the night runs)
	Method IsInputLocked:Int()
		Return state = STATE_LEAVING Or state = STATE_NIGHT
	End Method


	'world time stands still while figures leave or arrive
	Method IsClockHeld:Int()
		Return state = STATE_LEAVING Or state = STATE_ARRIVING
	End Method


	'game speed is controlled by the workday outside of WORKING
	Method IsSpeedChangeAllowed:Int()
		Return state = STATE_WORKING
	End Method


	'may the figure of the given player receive (AI) commands?
	'locked while leaving and at night, and while arriving until the
	'figure is at its boss
	Method IsFigureCommandLocked:Int(playerID:Int)
		Select state
			Case STATE_LEAVING, STATE_NIGHT
				Return True
			Case STATE_ARRIVING
				Return Not HasArrivedAtBoss(playerID)
		End Select
		Return False
	End Method


	'does the current world time require a state change?
	'(the minute loop stops there so the clock does not run past
	' closing time / workday start)
	Method IsTransitionDue:Int()
		If Not GameRules.IsClassicMode() Then Return False

		Local isWorkdayHour:Int = GameRules.IsWorkdayHour(GetWorldTime().GetDayHour())
		If state = STATE_WORKING Then Return Not isWorkdayHour
		If state = STATE_NIGHT Then Return isWorkdayHour
		Return False
	End Method


	'called each update
	Method Update()
		If state = STATE_WORKING And Not GameRules.IsClassicMode() Then Return

		Select state
			Case STATE_WORKING
				If IsTransitionDue() Then BeginLeaving()
			Case STATE_LEAVING
				If IsControllingFigures() And UpdateFiguresLeaving()
					OnAllFiguresLeft()
				ElseIf GetStateRealTimeGone() >= LEAVING_TIMEOUT
					If IsControllingFigures() Then HideFiguresInside()
					OnAllFiguresLeft()
				EndIf
			Case STATE_NIGHT
				If IsTransitionDue() Then BeginArriving()
			Case STATE_ARRIVING
				If IsControllingFigures() And HaveFiguresArrived()
					OnArrivalComplete()
				ElseIf GetStateRealTimeGone() >= ARRIVING_TIMEOUT
					OnArrivalComplete()
				EndIf
		End Select

		'others (speed keys, network) might have changed the speed
		ApplyTimeFactor()
	End Method


	'all figures left the building: run the night
	Method OnAllFiguresLeft()
		If state <> STATE_LEAVING Then Return
		SetState(STATE_NIGHT)
		ApplyTimeFactor()
	End Method


	'all figures arrived (conversation with the boss begins): play on
	Method OnArrivalComplete()
		If state <> STATE_ARRIVING Then Return
		SetState(STATE_WORKING)
		GetWorldTime().SetTimeFactor(savedTimeFactor)

		TriggerBaseEvent(GameEventKeys.Game_OnWorkdayBegins, New TData.AddLong("time", GetWorldTime().GetTimeGone()))
	End Method


	Method BeginLeaving()
		SetState(STATE_LEAVING)
		'inform first so listeners can stop own speed changes (eg. dev
		'fast forward) before the speed gets stored
		TriggerBaseEvent(GameEventKeys.Game_OnWorkdayEnds, New TData.AddLong("time", GetWorldTime().GetTimeGone()))

		savedTimeFactor = GetWorldTime().GetRawTimeFactor()
		ApplyTimeFactor()
	End Method


	Method BeginArriving()
		SetState(STATE_ARRIVING)
		arrivedAtBoss = New Int[5]
		ApplyTimeFactor()
		If IsControllingFigures() Then SendFiguresToBoss()
	End Method


	'classic game start: like a workday start the figures come in and
	'go to their boss first (the clock waits for them)
	Method BeginGameStart()
		If Not GameRules.IsClassicMode() Then Return
		If state <> STATE_WORKING Then Return

		savedTimeFactor = GetWorldTime().GetRawTimeFactor()
		BeginArriving()
	End Method


	Method SetState(newState:Int)
		state = newState
		stateBeginRealTime = GetRealTime()
	End Method


	Method ApplyTimeFactor()
		Local timeFactor:Float
		Select state
			Case STATE_LEAVING, STATE_ARRIVING
				timeFactor = 0
			Case STATE_NIGHT
				timeFactor = NIGHT_TIME_FACTOR
			Default
				Return
		End Select
		If GetWorldTime().GetRawTimeFactor() <> timeFactor Then GetWorldTime().SetTimeFactor(timeFactor)
	End Method


	Method GetRealTime:Long()
		Return realTimeSource()
	End Method


	Method GetStateRealTimeGone:Long()
		Return GetRealTime() - stateBeginRealTime
	End Method



	'=== FIGURE CONTROL ===
	'player figures (human and AI) leave the building at closing time
	'and walk to their boss at workday start

	'figures only exist in a running game (not in unit tests)
	Method IsControllingFigures:Int()
		Return GetGameBase().PlayingAGame()
	End Method


	'sends figures out, returns True once all player figures are outside
	Method UpdateFiguresLeaving:Int()
		Local allOutside:Int = True
		For Local playerID:Int = 1 To 4
			Local figure:TFigure = GetPlayerFigure(playerID)
			If Not figure Or IsOutside(figure) Then Continue

			allOutside = False
			'wait until entering/leaving a room is finished
			If figure.IsChangingRoom() Then Continue
			If Not figure.inRoom And IsHeadingOffscreen(figure) Then Continue

			SendFigureOut(figure)
		Next
		Return allOutside
	End Method


	'instantly remove figures still inside (eg. stuck at the elevator)
	Method HideFiguresInside()
		For Local playerID:Int = 1 To 4
			Local figure:TFigure = GetPlayerFigure(playerID)
			If Not figure Or IsOutside(figure) Then Continue

			TLogger.Log("TClassicWorkday", "Figure ~q" + figure.name + "~q did not leave in time - hiding it.", LOG_DEBUG)
			HideFigure(figure)
		Next
	End Method


	'all human players reached their boss - the clock runs from the
	'moment their talk begins. AI figures are not waited for: they
	'walk to their boss too (forced target, no commands until they
	'are there), but a slow or stuck AI figure must not hold the clock.
	Method HaveFiguresArrived:Int()
		For Local playerID:Int = 1 To 4
			Local player:TPlayer = GetPlayer(playerID)
			If Not player Or Not player.GetFigure() Or Not player.IsHuman() Then Continue
			If Not HasArrivedAtBoss(playerID) Then Return False
		Next
		Return True
	End Method


	Method SendFiguresToBoss()
		For Local playerID:Int = 1 To 4
			Local player:TPlayer = GetPlayer(playerID)
			If Not player Or Not player.GetFigure() Then Continue

			'start outside the building
			Local figure:TFigure = player.GetFigure()
			HideFigure(figure)
			'avoid figures walking "inside each other"
			figure.area.MoveX(playerID*3 + (playerID Mod 2)*15)

			'forced target - figure is not controllable until it arrives
			player.SendToBoss()
		Next
	End Method


	Method SendFigureOut(figure:TFigure)
		Local roomName:String = "-"
		If figure.inRoom Then roomName = figure.inRoom.GetName()
		TLogger.Log("TClassicWorkday", "Sending figure ~q" + figure.name + "~q out (room: " + roomName + ", in elevator: " + figure.IsInElevator() + ").", LOG_DEBUG)

		If figure.inRoom
			AbortScreenActions(figure)
			figure.LeaveRoom(True)
		EndIf
		If figure.IsInElevator() Then GetElevator().LeaveTheElevator(figure)
		GetElevator().RemoveRoutesOfFigure(figure)

		'forced target - figure is not controllable until it is outside
		figure.SendToOffscreen(True)
	End Method


	Method HideFigure(figure:TFigure)
		If figure.IsInElevator() Then GetElevator().LeaveTheElevator(figure)
		GetElevator().RemoveRoutesOfFigure(figure)

		If figure.IsEnteringRoom() Then figure.FinishEnterRoom()
		If figure.inRoom
			AbortScreenActions(figure)
			figure.LeaveRoom(True)
		EndIf
		If figure.IsLeavingRoom() Then figure.FinishLeaveRoom()

		figure.ClearTargets()
		figure.currentReachTargetStep = 0
		figure.MoveToOffscreen()
	End Method


	'drop back dragged items etc. (only the local player has a screen)
	Method AbortScreenActions(figure:TFigure)
		If Not figure.inRoom Or Not GetPlayer() Or figure <> GetPlayer().GetFigure() Then Return

		Local roomHandler:TRoomHandler = GetRoomHandlerCollection().GetHandler(figure.inRoom.GetName())
		If roomHandler Then roomHandler.AbortScreenActions()
	End Method


	Method IsOutside:Int(figure:TFigure)
		If figure.inRoom Or figure.IsChangingRoom() Or figure.IsInElevator() Then Return False
		Return figure.IsOffscreen()
	End Method


	Method IsHeadingOffscreen:Int(figure:TFigure)
		If Not TVec2D(figure.GetTargetObject()) Then Return False
		Return figure.GetMoveToPosition().x = GetBuildingBase().figureOffscreenX
	End Method


	'did the figure of the player reach its boss since arriving began?
	Method HasArrivedAtBoss:Int(playerID:Int)
		If playerID < 1 Or playerID >= arrivedAtBoss.length Then Return False
		If Not arrivedAtBoss[playerID] Then arrivedAtBoss[playerID] = IsAtBoss(GetPlayer(playerID))
		Return arrivedAtBoss[playerID]
	End Method


	'is the figure of the player in its boss' room (talk has begun)?
	Method IsAtBoss:Int(player:TPlayer)
		If Not player Or Not player.GetFigure() Then Return False

		Local figure:TFigure = player.GetFigure()
		If Not figure.inRoom Then Return False

		Local bossDoor:TRoomDoorBase = GetRoomDoorCollection().GetFirstByDetails("boss", player.playerID)
		Return bossDoor And figure.inRoom.id = bossDoor.roomID
	End Method


	Method GetPlayerFigure:TFigure(playerID:Int)
		Local player:TPlayer = GetPlayer(playerID)
		If Not player Then Return Null
		Return player.GetFigure()
	End Method
End Type
