SuperStrict
Import "Dig/base.util.event.bmx"
Import "Dig/base.util.time.bmx"
Import "game.gameeventkeys.bmx"
Import "game.gamerules.bmx"
Import "game.world.worldtime.bmx"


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
	'fallbacks (ms real time) in case nobody reports that all
	'figures left / arrived
	Const LEAVING_TIMEOUT:Int = 5000
	Const ARRIVING_TIMEOUT:Int = 5000

	Field state:Int = STATE_WORKING
	Field stateBeginRealTime:Long
	'world time factor the player had chosen before closing time
	Field savedTimeFactor:Float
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
				If GetRealTime() - stateBeginRealTime >= LEAVING_TIMEOUT Then OnAllFiguresLeft()
			Case STATE_NIGHT
				If IsTransitionDue() Then BeginArriving()
			Case STATE_ARRIVING
				If GetRealTime() - stateBeginRealTime >= ARRIVING_TIMEOUT Then OnArrivalComplete()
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
		ApplyTimeFactor()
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
End Type
