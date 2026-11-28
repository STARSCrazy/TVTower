Type ClassicModeRulesTest Extends TTest
	Method InitTest() { before }
		GameRules.Reset()
	End Method

	Method ExitTest() { after }
		GameRules.Reset()
	End Method

	Method SetClassic()
		GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
	End Method

	Method TestDefaultIs24h() { test }
		assertFalse(GameRules.IsClassicMode())
		For Local h:Int = 0 To 23
			assertTrue(GameRules.IsBroadcastHour(h), "broadcast hour " + h)
			assertTrue(GameRules.IsWorkdayHour(h), "workday hour " + h)
		Next
		assertEqualsI(24, GameRules.GetEveningHours().Length)
		assertEqualsI(5, GameRules.GetEveningDay(5, 0))
	End Method

	Method TestClassicBroadcastHours() { test }
		SetClassic()
		assertTrue(GameRules.IsClassicMode())
		For Local h:Int = 0 To 23
			Local expected:Int = (h >= 18 Or h = 0)
			assertEqualsI(expected, GameRules.IsBroadcastHour(h), "broadcast hour " + h)
		Next
	End Method

	Method TestClassicWorkdayHours() { test }
		SetClassic()
		For Local h:Int = 0 To 23
			Local expected:Int = (h >= 17 Or h = 0)
			assertEqualsI(expected, GameRules.IsWorkdayHour(h), "workday hour " + h)
		Next
	End Method

	Method TestEveningHours() { test }
		SetClassic()
		Local hours:Int[] = GameRules.GetEveningHours()
		Local expected:Int[] = [18, 19, 20, 21, 22, 23, 0]
		assertEqualsI(expected.Length, hours.Length)
		For Local i:Int = 0 Until expected.Length
			assertEqualsI(expected[i], hours[i])
			assertEqualsI(expected[i], GameRules.GetEveningHourAt(i))
		Next
		assertEqualsI(7, GameRules.GetEveningHourCount())
		assertEqualsI(-1, GameRules.GetEveningHourAt(7))
		assertEqualsI(-1, GameRules.GetEveningHourAt(-1))
	End Method

	Method TestEveningMapping() { test }
		SetClassic()
		assertEqualsI(4, GameRules.GetEveningDay(5, 0))
		assertEqualsI(5, GameRules.GetEveningDay(5, 18))
		assertEqualsI(5, GameRules.GetEveningDay(5, 17))

		Local day:Int, hour:Int
		GameRules.GetPlanDayAndHour(4, 6, day, hour)
		assertEqualsI(5, day)
		assertEqualsI(0, hour)
		GameRules.GetPlanDayAndHour(4, 0, day, hour)
		assertEqualsI(4, day)
		assertEqualsI(18, hour)

		'Lua friendly variants
		assertEqualsI(5, GameRules.GetPlanDay(4, 6))
		assertEqualsI(0, GameRules.GetPlanHour(4, 6))
		assertEqualsI(4, GameRules.GetPlanDay(4, 0))
		assertEqualsI(18, GameRules.GetPlanHour(4, 0))
	End Method

	Method TestPlanRoundTrip() { test }
		SetClassic()
		For Local i:Int = 0 Until GameRules.GetEveningHourCount()
			Local day:Int, hour:Int
			GameRules.GetPlanDayAndHour(4, i, day, hour)
			assertEqualsI(4, GameRules.GetEveningDay(day, hour))
		Next
	End Method

	Method TestPlan24h() { test }
		assertEqualsI(4, GameRules.GetPlanDay(4, 0))
		assertEqualsI(0, GameRules.GetPlanHour(4, 0))
		assertEqualsI(4, GameRules.GetPlanDay(4, 23))
		assertEqualsI(23, GameRules.GetPlanHour(4, 23))
	End Method

	Method TestOldSaveDefaults() { test }
		'a savegame without the new fields leaves them untouched after
		'Reset() (loader only overwrites fields found in the save)
		SetClassic()
		GameRules.workdayStartHour = 3
		GameRules.Reset()
		assertFalse(GameRules.IsClassicMode())
		assertEqualsI(17, GameRules.workdayStartHour)
		assertEqualsI(18, GameRules.broadcastStartHour)
		assertEqualsI(1, GameRules.broadcastEndHour)

		Local fresh:TGameRules = New TGameRules
		assertFalse(fresh.IsClassicMode())
		assertTrue(fresh.IsBroadcastHour(12))
	End Method

	Method TestDevKey() { test }
		Local data:TData = New TData
		data.AddInt("DEV_BROADCAST_MODE", 1)
		GameRules.AssignFromData(data)
		assertTrue(GameRules.IsClassicMode())
	End Method
End Type


Type ClassicModePlanTest Extends TTest
	Field plan:TPlayerProgrammePlan

	Method InitTest() { before }
		GameRules.Reset()
		TTestKit.SetGame()
		TTestKit.SetPlayer()
		plan = New TPlayerProgrammePlan.Create(1)
	End Method

	Method ExitTest() { after }
		GameRules.Reset()
		TTestKit.RemoveGame()
	End Method

	Method SetClassic()
		GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
	End Method

	Method CrMovie:TProgramme(blocks:Int)
		Local programme:TProgramme = TTestKit.CrProgramme("blocks" + blocks, 1, TVTProgrammeLicenceType.SINGLE)
		programme.licence.data.blocks = blocks
		Return programme
	End Method

	Method CrAd:TAdvertisement()
		Local base:TAdContractBase = New TAdContractBase
		base.title = New TLocalizedString.Set("ad")
		base.description = New TLocalizedString.Set("ad")
		Local contract:TAdContract = New TAdContract.Create(base)
		contract.owner = 1
		Return New TAdvertisement.Create(contract)
	End Method

	Method TestPauseSlotNotUseable() { test }
		SetClassic()
		assertFalse(TPlayerProgrammePlan.IsUseableTimeSlot(TVTBroadcastMaterialType.PROGRAMME, 5, 3, 1, 0, 0), "hour 3")
		assertTrue(TPlayerProgrammePlan.IsUseableTimeSlot(TVTBroadcastMaterialType.PROGRAMME, 5, 20, 1, 0, 0), "hour 20")
		assertTrue(TPlayerProgrammePlan.IsUseableTimeSlot(TVTBroadcastMaterialType.PROGRAMME, 5, 0, 1, 0, 0), "hour 0")
		assertFalse(plan.IsModifiableSlot(TVTBroadcastMaterialType.PROGRAMME, 5, 3, 1, 0, 0), "modifiable hour 3")
		assertTrue(plan.IsModifiableSlot(TVTBroadcastMaterialType.PROGRAMME, 5, 20, 1, 0, 0), "modifiable hour 20")
	End Method

	Method TestMultiBlockMustEndByClose() { test }
		SetClassic()
		Local movie3:TProgramme = CrMovie(3)
		assertEqualsI(3, movie3.GetBlocks())
		assertTrue(plan.ProgrammePlaceable(movie3, 5, 23) < 0, "start 23")
		assertEqualsI(1, plan.ProgrammePlaceable(movie3, 5, 22))
		assertTrue(plan.ProgrammePlaceable(movie3, 5, 17) < 0, "start 17")

		Local movie1:TProgramme = CrMovie(1)
		assertEqualsI(1, plan.ProgrammePlaceable(movie1, 5, 0))
		assertTrue(plan.ProgrammePlaceable(movie1, 5, 1) < 0, "1 block start 1")
		assertFalse(plan.SetProgrammeSlot(movie1, 5, 1))
	End Method

	Method TestAdSlotOutsideWindow() { test }
		SetClassic()
		Local ad:TAdvertisement = CrAd()
		assertTrue(plan.AdvertisementPlaceable(ad, 5, 10) < 0, "ad at 10")
		assertEqualsI(1, plan.AdvertisementPlaceable(ad, 5, 20))
	End Method

	Method Test24hUnchanged() { test }
		assertTrue(TPlayerProgrammePlan.IsUseableTimeSlot(TVTBroadcastMaterialType.PROGRAMME, 5, 3, 1, 0, 0))
		assertEqualsI(1, plan.ProgrammePlaceable(CrMovie(3), 5, 23))
		assertEqualsI(1, plan.AdvertisementPlaceable(CrAd(), 5, 10))
	End Method
End Type


Type ClassicModePauseTest Extends TTest
	Field plan:TPlayerProgrammePlan
	Field boss:TPlayerBoss
	Field oldTimeGone:Long

	Method InitTest() { before }
		GameRules.Reset()
		TTestKit.SetGame()
		TTestKit.SetPlayer()
		TTestKit.SetPublicImages()
		GetBroadcastManager().Reset()
		GetDailyBroadcastStatisticCollection().Initialize()
		plan = New TPlayerProgrammePlan.Create(1)

		boss = New TPlayerBoss
		GetPlayerBossCollection().Set(1, boss)
		GetPlayerBossCollection().Initialize()

		oldTimeGone = GetWorldTime().GetTimeGone()
	End Method

	Method ExitTest() { after }
		GetWorldTime().SetTimeGone(oldTimeGone)
		EventManager.UnregisterListenersArray(TPlayerBossCollection._eventListeners)
		TPlayerBossCollection._eventListeners = New TEventListenerBase[0]
		GetPlayerBossCollection().Set(1, Null)
		GetBroadcastManager().Reset()
		GameRules.Reset()
		TTestKit.RemoveGame()
	End Method

	Method SetClassic()
		GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
	End Method

	Method SetTime(day:Int, hour:Int, minute:Int)
		GetWorldTime().SetTimeGone(GetWorldTime().GetTimeGoneForGameTime(0, day, hour, minute))
	End Method

	'runs all broadcast steps of an hour like GameEvents.OnMinute does
	'withTestMarket: compute the audience with a test market instead
	'of CalculateCurrentBroadcastAudience() (which needs a station map)
	Method RunHour(day:Int, hour:Int, withTestMarket:Int = False)
		For Local minute:Int = EachIn [0, 4, 5, 54, 55, 59]
			SetTime(day, hour, minute)
			If minute = 0 Or minute = 5 Or minute = 55
				plan.LogInCurrentBroadcast(day, hour, minute)
				If Not withTestMarket
					TPlayerProgrammePlan.CalculateCurrentBroadcastAudience(day, hour, minute)
				ElseIf minute = 0
					GetBroadcastManager().BroadcastCommon(day, hour, TVTBroadcastMaterialType.NEWSSHOW, 0, CrTestBroadcast())
				ElseIf minute = 5
					GetBroadcastManager().BroadcastProgramme(day, hour, 0, CrTestBroadcast())
				EndIf
			EndIf
			plan.InformCurrentBroadcast(day, hour, minute)
		Next
	End Method

	Method CrTestBroadcast:TBroadcast()
		Local bc:TBroadcast = New TBroadcast
		bc.AudienceMarkets.AddLast(TTestKit.CrAudienceMarketCalculation(1000000, [1]))
		Return bc
	End Method

	'broadcasts the currently logged in programme with a test market
	'(no station map needed)
	Method BroadcastProgrammeAt:TBroadcast(day:Int, hour:Int)
		SetTime(day, hour, 5)
		plan.LogInCurrentBroadcast(day, hour, 5)
		Local bc:TBroadcast = CrTestBroadcast()
		GetBroadcastManager().BroadcastProgramme(day, hour, 0, bc)
		Return bc
	End Method

	Method TestPauseHourIsGate() { test }
		assertFalse(TPlayerProgrammePlan.IsBroadcastPauseHour(3), "24h: 3")
		SetClassic()
		assertTrue(TPlayerProgrammePlan.IsBroadcastPauseHour(3), "classic: 3")
		assertTrue(TPlayerProgrammePlan.IsBroadcastPauseHour(17), "classic: 17")
		assertFalse(TPlayerProgrammePlan.IsBroadcastPauseHour(18), "classic: 18")
		assertFalse(TPlayerProgrammePlan.IsBroadcastPauseHour(0), "classic: 0")
	End Method

	Method TestPauseHourNoOutageStatistic() { test }
		SetClassic()
		RunHour(5, 3)
		Local stat:TDailyBroadcastStatistic = GetDailyBroadcastStatistic(5, False)
		If stat
			assertNull(stat.GetAudienceResult(1, 3), "programme stat at 3")
			assertNull(stat.GetNewsAudienceResult(1, 3), "news stat at 3")
			assertNull(stat.GetAdAudienceResult(1, 3), "ad stat at 3")
		EndIf
		assertEqualsI(0, boss.registeredProgrammeMalfunctions, "programme malfunctions")
		assertEqualsI(0, boss.registeredNewsMalfunctions, "news malfunctions")
		assertEqualsI(0, GetBroadcastManager().GetCurrentAudience(1), "audience")
	End Method

	Method TestPauseHourNoNews() { test }
		SetClassic()
		'a news show logged in at 0:00 (inside the window) ...
		SetTime(6, 0, 0)
		assertNotNull(plan.LogInCurrentBroadcast(6, 0, 0), "news at 0")
		assertNotNull(GetBroadcastManager().GetCurrentNewsShowBroadcastMaterial(1), "current news at 0")
		'... must not stay on air in the pause and no new one is made
		SetTime(6, 3, 0)
		assertNull(plan.LogInCurrentBroadcast(6, 3, 0), "news at 3")
		assertNull(GetBroadcastManager().GetCurrentNewsShowBroadcastMaterial(1), "current news at 3")
		assertNull(plan.GetObject(TVTBroadcastMaterialType.NEWSSHOW, 6, 3), "no news show produced at 3")
	End Method

	Method TestMalfunctionChainResetsAt18() { test }
		SetClassic()
		'consecutive outages inside the window chain up
		Local bc:TBroadcast = BroadcastProgrammeAt(5, 23)
		assertEqualsI(1, bc.Attractions[0].Malfunction, "outage at 23")
		bc = BroadcastProgrammeAt(6, 0)
		assertEqualsI(2, bc.Attractions[0].Malfunction, "outage at 0 follows 23")

		'broadcast pause
		For Local hour:Int = 1 To 17
			RunHour(6, hour)
		Next

		'the chain starts fresh with the first broadcast hour
		bc = BroadcastProgrammeAt(6, 18)
		Local fresh:TAudienceAttraction = TBroadcast.CalculateMalfunction(Null)
		assertEqualsI(fresh.Malfunction, bc.Attractions[0].Malfunction, "outage at 18")
		assertEqualsF(fresh.QualityOverTimeEffectMod, bc.Attractions[0].QualityOverTimeEffectMod, 0.0001, "no malus from the night")
		assertNull(bc.Attractions[0].AudienceFlowBonus, "no audience flow from the night")
	End Method

	Method Test24hOutageUnchanged() { test }
		RunHour(5, 3, True)
		Local stat:TDailyBroadcastStatistic = GetDailyBroadcastStatistic(5, False)
		assertNotNull(stat, "statistic")
		assertNotNull(stat.GetAudienceResult(1, 3), "programme outage stored at 3")
		assertEqualsI(1, boss.registeredProgrammeMalfunctions, "programme malfunctions")

		'outage chain continues from hour to hour
		Local bc4:TBroadcast = BroadcastProgrammeAt(5, 4)
		Local bc5:TBroadcast = BroadcastProgrammeAt(5, 5)
		assertTrue(bc4.Attractions[0].Malfunction > 1, "outage at 4 follows 3")
		assertEqualsI(bc4.Attractions[0].Malfunction + 1, bc5.Attractions[0].Malfunction, "outage at 5 follows 4")
	End Method
End Type
