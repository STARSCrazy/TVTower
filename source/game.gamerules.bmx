SuperStrict
Import "Dig/base.util.data.bmx"

'specific variables shared across the whole game
Type TGameRules {_exposeToLua}
	Const BROADCASTMODE_24H:Int = 0
	Const BROADCASTMODE_CLASSIC:Int = 1

	'should a game start with a credit already given
	Field startGameWithCredit:Int = True
	'should licence attributes from the database be randomized
	Field randomizeLicenceAttributes:Int = False

	Field baseProductionTimeHours:Int = 9

	'maximum level a news genre abonnement can have
	Field maxAbonnementLevel:Int = 3
	'how many movies can be carried in suitcase
	Field maxProgrammeLicencesInSuitcase:Int = 12
	'how many movies can a player have per filter ("genre")
	Field maxProgrammeLicencesPerFilter:Int = 60

	'how many scripts can be carried in suitcase
	Field maxScriptsInSuitcase:int = 10
	'is the amount of user owned scripts limited?
	Field maxScripts:int = -1
	'how many production concepts could be "planned" at the same time
	'(per script - for series and shows ...)
	Field maxProductionConceptsPerScript:int = 8
	'in current database real persons are not castable - change db at your own risk
	'currently no DEV.xml switch implemented
	Field castOnlyFictional:Int = False
	
	'(game)time until a news genre subscription increase gets "fixed"
	Field newsSubscriptionIncreaseFixTime:Int = 30 * 60 * 1000 '30 Minutes

	'speed of the world (1.0 means "normal", 2.0 = double as fast)
	'speed is used for figures, elevator, ...
	Field worldSpeed:float = 1.0
	'0.25*60, 0.5*60, 3*60, 10*60
	Field worldTimeSpeedPresets:Int[] = [15, 30, 180, 600]

	Field globalEntityWorldSpeedFactor:Float = 1.0

	'pixels per "second"
	Field elevatorSpeed:int = 160
	'how long in MS to wait until closing the door
	Field elevatorWaitAtFloorTime:int = 1500
	Field elevatorAnimSpeed:int = 60

	'refill movie agency every X Minutes
	Field refillMovieAgencyTimer:Int = 180
	'refill script agency every X Minutes
	Field refillScriptAgencyTimer:Int = 200
	'refill ad agency every X Minutes
	Field refillAdAgencyTimer:Int = 150
	'refill completely on next refill run?
	Field refillAdAgencyPercentage:Float = 0.5

	'how many time an original room owner waits until he re-rents a room
	'which got free again (no longer used as additional studio)
	Field roomReRentTime:Long = 12 * 3600*1000 '12 * TWorldTime.HOURLENGTH

	'if disabled, player is allowed to place a live programme
	'also at later times (eg. 2 hours later)
	Field onlyExactLiveProgrammeTimeAllowedInProgrammePlan:int = False

	'pay live productions already on finish of preproduction (True)
	'or on finish of actual shooting (False)
	Field payLiveProductionInAdvance:Int = False

	'how many productions (jobs, so theoretically less productions)
	'are required to make a person a celebrity
	Field UpgradeInsignificantOnProductionJobsCount:Int = 3

	'does the boss has to get visited daily?
	Field dailyBossVisit:int = True
	
	Field onlyFictionalInCustomProduction:int = True


	'=== ADCONTRACTS ===
	'how many contracts can a player collection store
	Field adContractsPerPlayerMax:int = 12
	'how many contracts of the same contractBase can exist at the
	'same time? (0 disables any limit)
	Field adContractInstancesMax:int = 1
	'randomize profit/penalty
	Field adContractRandomize:int= 0

	'=== ADAGENCY ===
	Field adagencySortContractsBy:string = "minaudience"
	Field adagencyRefillMode:int = 10

	'=== NEWS STUDIO ===
	Field newsStudioSortNewsBy:string = "age"

	'=== STATIONMAP ===
	Field stationInitialIntendedReach:int = 1200000
	Field antennaStationsRequireBroadcastPermission:Int = True
	Field antennaStationsRequireBroadcastPermissionUntilRadius:Int = 35


	'=== BROADCAST MODE ===
	'24h: programme is broadcasted around the clock
	'classic: only inside the evening window (like MadTV 1991)
	Field broadcastMode:Int = 0
	'hour the (classic) workday starts (planning etc. possible from now on)
	Field workdayStartHour:Int = 17
	'first hour broadcasted in classic mode
	Field broadcastStartHour:Int = 18
	'first hour NOT broadcasted anymore (exclusive, wraps over midnight)
	Field broadcastEndHour:Int = 1
	'classic balancing: fewer slots per evening, so ad contracts get
	'more days (rounded up) and/or fewer spots (at least 1)
	Field classicAdDaysToFinishMod:Float = 1.5
	Field classicAdSpotCountMod:Float = 1.0
	'classic balancing: night programme (call-in shows, erotic) is
	'offered less often by the movie agency (chance to keep an offer,
	'checked on every refill - so a skipped offer may appear later)
	Field classicNightProgrammeOfferMod:Float = 0.5


	'=== DEV.xml ===
	Field devMode:Int = False
	Field devConfig:TData = new TData
	Field devConfigBackup:TData = new TData {nosave}


	Method Reset()
		devMode = False
		dailyBossVisit = True

		elevatorSpeed = 160
		elevatorWaitAtFloorTime = 1500


		adagencySortContractsBy = "minaudience"
		adagencyRefillMode = 10 'mixed mode

		newsStudioSortNewsBy = "age"

		adContractInstancesMax = 1
		adContractsPerPlayerMax = 12
		adContractRandomize = 0
		castOnlyFictional = False

		broadcastMode = BROADCASTMODE_24H
		workdayStartHour = 17
		broadcastStartHour = 18
		broadcastEndHour = 1
		classicAdDaysToFinishMod = 1.5
		classicAdSpotCountMod = 1.0
		classicNightProgrammeOfferMod = 0.5
	End Method


	Method IsClassicMode:Int()
		Return broadcastMode = BROADCASTMODE_CLASSIC
	End Method


	'is hour inside [startHour, endHour) - wrapping over midnight
	Function IsHourInWindow:Int(hour:Int, startHour:Int, endHour:Int)
		If startHour <= endHour
			Return hour >= startHour And hour < endHour
		Else
			Return hour >= startHour Or hour < endHour
		EndIf
	End Function


	Method IsBroadcastHour:Int(hour:Int)
		If Not IsClassicMode() Then Return True
		Return IsHourInWindow(hour, broadcastStartHour, broadcastEndHour)
	End Method


	'do all blocks of content starting at "hour" lie inside the broadcast window?
	Method AreBlocksInBroadcastWindow:Int(hour:Int, blocks:Int)
		For Local i:Int = 0 Until Max(1, blocks)
			If Not IsBroadcastHour((hour + i) Mod 24) Then Return False
		Next
		Return True
	End Method


	Method IsWorkdayHour:Int(hour:Int)
		If Not IsClassicMode() Then Return True
		Return IsHourInWindow(hour, workdayStartHour, broadcastEndHour)
	End Method


	'hours of one "evening" in broadcast order
	'classic: [18,19,20,21,22,23,0] - 24h: [0..23]
	Method GetEveningHours:Int[]()
		Local result:Int[]
		If Not IsClassicMode()
			result = New Int[24]
			For Local h:Int = 0 Until 24
				result[h] = h
			Next
			Return result
		EndIf

		Local count:Int = (broadcastEndHour - broadcastStartHour + 24) Mod 24
		result = New Int[count]
		For Local i:Int = 0 Until count
			result[i] = (broadcastStartHour + i) Mod 24
		Next
		Return result
	End Method


	'Lua friendly variants (no arrays / Var parameters needed)
	Method GetEveningHourCount:Int()
		Return GetEveningHours().Length
	End Method


	Method GetEveningHourAt:Int(index:Int)
		Local hours:Int[] = GetEveningHours()
		If index < 0 Or index >= hours.Length Then Return -1
		Return hours[index]
	End Method


	'does the broadcast window run over midnight (eg. 18-1)?
	Method IsBroadcastWindowWrapping:Int()
		Return broadcastStartHour > broadcastEndHour
	End Method


	'the "evening day" a given day/hour belongs to
	'classic: hours after midnight belong to the evening of the day before
	Method GetEveningDay:Int(day:Int, hour:Int)
		If IsClassicMode() And IsBroadcastWindowWrapping() And hour < broadcastEndHour Then Return day - 1
		Return day
	End Method


	'reverse of GetEveningDay: real day and hour of the evening hour
	'with the given index (index in GetEveningHours())
	Method GetPlanDayAndHour(eveningDay:Int, eveningIndex:Int, day:Int Var, hour:Int Var)
		Local hours:Int[] = GetEveningHours()
		day = eveningDay
		'empty broadcast window (start = end): there is no evening hour
		If hours.Length = 0
			hour = -1
			Return
		EndIf
		eveningIndex = Max(0, Min(hours.Length - 1, eveningIndex))
		hour = hours[eveningIndex]
		If IsClassicMode() And IsBroadcastWindowWrapping() And hour < broadcastEndHour Then day = eveningDay + 1
	End Method


	Method GetPlanDay:Int(eveningDay:Int, eveningIndex:Int)
		Local d:Int, h:Int
		GetPlanDayAndHour(eveningDay, eveningIndex, d, h)
		Return d
	End Method


	Method GetPlanHour:Int(eveningDay:Int, eveningIndex:Int)
		Local d:Int, h:Int
		GetPlanDayAndHour(eveningDay, eveningIndex, d, h)
		Return h
	End Method


	'days to finish an ad contract (classic: modified, rounded up)
	Method GetAdContractDaysToFinish:Int(days:Int)
		If Not IsClassicMode() Then Return days
		'small epsilon avoids rounding up float noise (eg. 3.0000002)
		Return Max(0, Int(Ceil(days * classicAdDaysToFinishMod - 0.0001)))
	End Method


	'spots of an ad contract (classic: modified, at least 1)
	Method GetAdContractSpotCount:Int(spots:Int)
		If Not IsClassicMode() Then Return spots
		Return Max(1, Int(spots * classicAdSpotCountMod + 0.5))
	End Method


	'hour of the day at which ad contracts of a day/evening expire:
	'24h: midnight - classic: when the broadcast of the evening ends
	Method GetAdContractDeadlineHour:Int()
		If Not IsClassicMode() Then Return 0
		Return broadcastEndHour
	End Method


	Method AssignFromData:int(data:TData)
		if not data then return False

		devMode = data.GetBool("DEV_KEYS", FALSE)
		broadcastMode = data.GetInt("DEV_BROADCAST_MODE", broadcastMode)
		dailyBossVisit = data.GetInt("DEV_DAILY_BOSS_VISIT", dailyBossVisit)

		adContractInstancesMax = data.GetInt("DEV_ADCONTRACT_INSTANCES_MAX", adContractInstancesMax)
		adContractsPerPlayerMax = data.GetInt("DEV_ADCONTRACTS_PER_PLAYER_MAX", adContractsPerPlayerMax)
		adContractRandomize = data.GetBool("DEV_ADCONTRACT_RANDOMIZE", False)

		'=== ADAGENCY ===
		adagencySortContractsBy = data.GetString("DEV_ADAGENCY_SORT_CONTRACTS_BY", adagencySortContractsBy).Trim().ToLower()
		adagencyRefillMode = data.GetInt("DEV_ADAGENCY_REFILL_MODE", adagencyRefillMode)

		'=== NEWS STUDIO ===
		newsStudioSortNewsBy = data.GetString("DEV_NEWSSTUDIO_SORT_NEWS_BY", newsStudioSortNewsBy).Trim().ToLower()


		'=== ELEVATOR ===
		elevatorWaitAtFloorTime = Max(1000, Min(2000, data.GetInt("DEV_ELEVATOR_WAITTIME", elevatorWaitAtFloorTime)))
		elevatorSpeed = Max(50, Min(240, data.GetInt("DEV_ELEVATOR_SPEED", elevatorSpeed)))
		elevatorAnimSpeed = Max(30, Min(100, data.GetInt("DEV_ELEVATOR_ANIMSPEED", elevatorAnimSpeed)))


		'=== STATION(MAP) ===
		stationInitialIntendedReach = data.GetInt("DEV_STATION_INITIAL_INTENDED_REACH", stationInitialIntendedReach)

		return True
	End Method

End Type

Global GameRules:TGameRules = new TGameRules
