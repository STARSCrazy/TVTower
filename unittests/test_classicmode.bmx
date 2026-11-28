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

	'a window not running over midnight keeps all hours on the same day
	Method TestNonWrappingWindow() { test }
		SetClassic()
		GameRules.workdayStartHour = 9
		GameRules.broadcastStartHour = 10
		GameRules.broadcastEndHour = 16
		assertEqualsI(6, GameRules.GetEveningHourCount(), "hour count")
		assertEqualsI(5, GameRules.GetEveningDay(5, 0), "evening day at 0")
		assertEqualsI(5, GameRules.GetEveningDay(5, 10), "evening day at 10")
		assertEqualsI(5, GameRules.GetEveningDay(5, 15), "evening day at 15")

		Local day:Int, hour:Int
		GameRules.GetPlanDayAndHour(5, 0, day, hour)
		assertEqualsI(5, day, "plan day of first hour")
		assertEqualsI(10, hour, "plan hour of first hour")
		GameRules.GetPlanDayAndHour(5, 5, day, hour)
		assertEqualsI(5, day, "plan day of last hour")
		assertEqualsI(15, hour, "plan hour of last hour")

		For Local i:Int = 0 Until GameRules.GetEveningHourCount()
			GameRules.GetPlanDayAndHour(5, i, day, hour)
			assertEqualsI(5, GameRules.GetEveningDay(day, hour), "round trip " + i)
		Next
	End Method

	'start = end: no evening hour exists, nothing may index the hours
	Method TestEmptyWindow() { test }
		SetClassic()
		GameRules.broadcastStartHour = 18
		GameRules.broadcastEndHour = 18
		assertEqualsI(0, GameRules.GetEveningHours().Length, "no evening hours")
		assertEqualsI(-1, GameRules.GetEveningHourAt(0), "hour at 0")

		Local day:Int = 99, hour:Int = 99
		GameRules.GetPlanDayAndHour(4, 0, day, hour)
		assertEqualsI(4, day, "plan day")
		assertEqualsI(-1, hour, "plan hour")
		assertEqualsI(-1, GameRules.GetPlanHour(4, 3), "Lua plan hour")
		assertEqualsI(4, GameRules.GetPlanDay(4, 3), "Lua plan day")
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

	'selling a station (or a restart) recomputes the current broadcast;
	'in a pause hour that is the stale broadcast of the last evening and
	'must not bring audience or an outage into the pause
	Method TestPauseHourRecomputeKeepsZero() { test }
		SetClassic()
		BroadcastProgrammeAt(6, 0)
		SetTime(6, 17, 30)
		GetBroadcastManager().ResetAudienceResults()
		Local pauseResult:TAudienceResult = GetBroadcastManager().GetAudienceResult(1)

		GetBroadcastManager().ReComputePlayerAudience(1)
		assertTrue(pauseResult = GetBroadcastManager().GetAudienceResult(1), "recompute keeps the pause result")
		assertEqualsI(0, GetBroadcastManager().GetCurrentAudience(1), "audience after recompute")

		GetBroadcastManager().SetBroadcastMalfunction(1)
		assertTrue(pauseResult = GetBroadcastManager().GetAudienceResult(1), "malfunction keeps the pause result")
		assertFalse(GetBroadcastManager().GetAudienceResult(1).broadcastOutage, "no outage in the pause")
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


Type ClassicModePlannerTest Extends TTest
	Field oldTimeGone:Long

	Method InitTest() { before }
		GameRules.Reset()
		oldTimeGone = GetWorldTime().GetTimeGone()
	End Method

	Method ExitTest() { after }
		GetWorldTime().SetTimeGone(oldTimeGone)
		GameRules.Reset()
	End Method

	Method SetClassic()
		GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
	End Method

	Method SetTime(day:Int, hour:Int, minute:Int)
		GetWorldTime().SetTimeGone(GetWorldTime().GetTimeGoneForGameTime(0, day, hour, minute))
	End Method

	Method Test24hPageIsCalendarDay() { test }
		assertEqualsI(24, TScreenHandler_ProgrammePlanner.GetSlotCount())
		Local day:Int, hour:Int
		For Local slot:Int = 0 To 23
			TScreenHandler_ProgrammePlanner.GetSlotDayHour(4, slot, day, hour)
			assertEqualsI(4, day, "day of slot " + slot)
			assertEqualsI(slot, hour, "hour of slot " + slot)
			assertEqualsI(slot, TScreenHandler_ProgrammePlanner.GetSlotForDayHour(4, 4, slot))
		Next
		'blocks behind the page are passed on unchanged (as before)
		TScreenHandler_ProgrammePlanner.GetSlotDayHour(4, 25, day, hour)
		assertEqualsI(4, day)
		assertEqualsI(25, hour)
		assertEqualsI(-1, TScreenHandler_ProgrammePlanner.GetSlotForDayHour(4, 5, 0))
	End Method

	Method TestEveningPageSlots() { test }
		SetClassic()
		assertEqualsI(7, TScreenHandler_ProgrammePlanner.GetSlotCount())
		Local expectedDay:Int[] = [4, 4, 4, 4, 4, 4, 5]
		Local expectedHour:Int[] = [18, 19, 20, 21, 22, 23, 0]
		Local day:Int, hour:Int
		For Local slot:Int = 0 Until 7
			TScreenHandler_ProgrammePlanner.GetSlotDayHour(4, slot, day, hour)
			assertEqualsI(expectedDay[slot], day, "day of slot " + slot)
			assertEqualsI(expectedHour[slot], hour, "hour of slot " + slot)
			assertEqualsI(slot, TScreenHandler_ProgrammePlanner.GetSlotForDayHour(4, day, hour), "slot of " + day + "/" + hour)
		Next
	End Method

	Method TestEveningPageHidesOtherHours() { test }
		SetClassic()
		'the 0:00 slot of day 4 belongs to the evening of day 3
		assertEqualsI(-1, TScreenHandler_ProgrammePlanner.GetSlotForDayHour(4, 4, 0))
		assertEqualsI(6, TScreenHandler_ProgrammePlanner.GetSlotForDayHour(3, 4, 0))
		'broadcast pause and next evening are not on the page
		assertEqualsI(-1, TScreenHandler_ProgrammePlanner.GetSlotForDayHour(4, 4, 17))
		assertEqualsI(-1, TScreenHandler_ProgrammePlanner.GetSlotForDayHour(4, 5, 1))
		assertEqualsI(-1, TScreenHandler_ProgrammePlanner.GetSlotForDayHour(4, 5, 18))
	End Method

	Method TestEveningBlocksBehindPage() { test }
		SetClassic()
		'2nd block of a programme dropped at 0:00 -> 1:00 next day
		Local day:Int, hour:Int
		TScreenHandler_ProgrammePlanner.GetSlotDayHour(4, 7, day, hour)
		assertEqualsI(5, day)
		assertEqualsI(1, hour)
		TScreenHandler_ProgrammePlanner.GetSlotDayHour(4, -1, day, hour)
		assertEqualsI(4, day)
		assertEqualsI(17, hour)
	End Method

	Method TestCurrentPage() { test }
		SetTime(5, 0, 30)
		assertEqualsI(5, TScreenHandler_ProgrammePlanner.GetCurrentPageDay(), "24h 0:30")
		SetClassic()
		assertEqualsI(4, TScreenHandler_ProgrammePlanner.GetCurrentPageDay(), "classic 0:30")
		SetTime(5, 17, 0)
		assertEqualsI(5, TScreenHandler_ProgrammePlanner.GetCurrentPageDay(), "classic 17:00")
		SetTime(5, 23, 0)
		assertEqualsI(5, TScreenHandler_ProgrammePlanner.GetCurrentPageDay(), "classic 23:00")
	End Method

	Method TestShownOnPage() { test }
		Local base:TAdContractBase = New TAdContractBase
		base.title = New TLocalizedString.Set("ad")
		base.description = New TLocalizedString.Set("ad")
		Local material:TBroadcastMaterial = New TAdvertisement.Create(New TAdContract.Create(base))
		material.programmedDay = 5
		material.programmedHour = 0
		assertTrue(TScreenHandler_ProgrammePlanner.IsShownOnPage(material, 5), "24h day 5")
		assertFalse(TScreenHandler_ProgrammePlanner.IsShownOnPage(material, 4), "24h day 4")
		SetClassic()
		assertTrue(TScreenHandler_ProgrammePlanner.IsShownOnPage(material, 4), "classic evening 4")
		assertFalse(TScreenHandler_ProgrammePlanner.IsShownOnPage(material, 5), "classic evening 5")
		material.programmedDay = -1
		assertFalse(TScreenHandler_ProgrammePlanner.IsShownOnPage(material, 4), "not programmed")
	End Method
End Type


Type ClassicModeOfferTest Extends TTest
	Method InitTest() { before }
		GameRules.Reset()
		TTestKit.SetGame()
		TTestKit.SetPlayer()
	End Method

	Method ExitTest() { after }
		GameRules.Reset()
		TTestKit.RemoveGame()
	End Method

	Method SetClassic()
		GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
	End Method

	Method CrLicence:TProgrammeLicence(slotStart:Int, slotEnd:Int)
		Local licence:TProgrammeLicence = TTestKit.CrProgrammeLicence("offer", 1, TVTProgrammeLicenceType.SINGLE)
		licence.broadcastTimeSlotStart = slotStart
		licence.broadcastTimeSlotEnd = slotEnd
		Return licence
	End Method

	Method CrLiveLicence:TProgrammeLicence(kickOffHour:Int)
		Local licence:TProgrammeLicence = CrLicence(-1, -1)
		licence.data.SetFlag(TVTProgrammeDataFlag.LIVE, True)
		licence.data.releaseTime = GetWorldTime().GetTimeGoneForGameTime(1990, 5, kickOffHour, 0)
		Return licence
	End Method

	Method CrScript:TScript(slotStart:Int, slotEnd:Int, blocks:Int = 1)
		Local script:TScript = New TScript
		script.blocks = blocks
		script.broadcastTimeSlotStart = slotStart
		script.broadcastTimeSlotEnd = slotEnd
		Return script
	End Method

	Method TestLicenceSlots() { test }
		SetClassic()
		assertFalse(CrLicence(6, 10).IsBroadcastableInWindow(), "slot 6-10")
		assertTrue(CrLicence(22, 2).IsBroadcastableInWindow(), "slot 22-2")
		assertTrue(CrLicence(-1, -1).IsBroadcastableInWindow(), "no slot")
		assertTrue(CrLicence(18, 23).IsBroadcastableInWindow(), "slot 18-23")
		assertFalse(CrLicence(1, 17).IsBroadcastableInWindow(), "slot 1-17")
	End Method

	Method TestLiveKickOff() { test }
		SetClassic()
		assertFalse(CrLiveLicence(15).IsBroadcastableInWindow(), "kick off 15")
		assertFalse(CrLiveLicence(14).IsBroadcastableInWindow(), "kick off 14")
		assertTrue(CrLiveLicence(19).IsBroadcastableInWindow(), "kick off 19")
	End Method

	Method TestScriptSlots() { test }
		SetClassic()
		assertFalse(CrScript(6, 10).IsBroadcastableInWindow(), "slot 6-10")
		assertTrue(CrScript(22, 2).IsBroadcastableInWindow(), "slot 22-2")
		assertTrue(CrScript(-1, -1).IsBroadcastableInWindow(), "no slot")
	End Method

	Method TestMultiBlockSlotMustEndInWindow() { test }
		SetClassic()
		Local l3:TProgrammeLicence = CrLicence(23, 2)
		l3.data.blocks = 3
		assertFalse(l3.IsBroadcastableInWindow(), "3 blocks slot 23-2")
		Local l1:TProgrammeLicence = CrLicence(23, 2)
		assertTrue(l1.IsBroadcastableInWindow(), "1 block slot 23-2")
		Local l2:TProgrammeLicence = CrLicence(0, 2)
		l2.data.blocks = 2
		assertFalse(l2.IsBroadcastableInWindow(), "2 blocks slot 0-2")
		Local l2b:TProgrammeLicence = CrLicence(22, 2)
		l2b.data.blocks = 2
		assertTrue(l2b.IsBroadcastableInWindow(), "2 blocks slot 22-2")

		assertFalse(CrScript(23, 2, 3).IsBroadcastableInWindow(), "script 3 blocks slot 23-2")
		assertTrue(CrScript(23, 2, 1).IsBroadcastableInWindow(), "script 1 block slot 23-2")
	End Method

	Method TestMultiBlockLiveMustEndInWindow() { test }
		SetClassic()
		Local live:TProgrammeLicence = CrLiveLicence(23)
		live.data.blocks = 4
		assertFalse(live.IsBroadcastableInWindow(), "4 blocks live at 23")
		live.data.blocks = 2
		assertTrue(live.IsBroadcastableInWindow(), "2 blocks live at 23")
		Local live2:TProgrammeLicence = CrLiveLicence(20)
		live2.data.blocks = 4
		assertTrue(live2.IsBroadcastableInWindow(), "4 blocks live at 20")
	End Method

	Method Test24hAlwaysTrue() { test }
		assertTrue(CrLicence(6, 10).IsBroadcastableInWindow(), "licence slot")
		assertTrue(CrLiveLicence(15).IsBroadcastableInWindow(), "live")
		assertTrue(CrScript(6, 10).IsBroadcastableInWindow(), "script slot")
	End Method
End Type


Type ClassicWorkdayTest Extends TTest
	Global fakeRealTime:Long
	Global workdayEndsCount:Int
	Global workdayBeginsCount:Int

	Field workday:TClassicWorkday
	Field oldTimeGone:Long
	Field oldTimeFactor:Float
	Field listeners:TEventListenerBase[]

	Method InitTest() { before }
		GameRules.Reset()
		TTestKit.SetGame()
		oldTimeGone = GetWorldTime().GetTimeGone()
		oldTimeFactor = GetWorldTime().GetRawTimeFactor()

		workday = TClassicWorkday.GetInstance()
		workday.Reset()
		fakeRealTime = 100000
		workday.realTimeSource = GetFakeRealTime

		workdayEndsCount = 0
		workdayBeginsCount = 0
		listeners = [ EventManager.RegisterListenerFunction(GameEventKeys.Game_OnWorkdayEnds, OnWorkdayEnds), ..
		              EventManager.RegisterListenerFunction(GameEventKeys.Game_OnWorkdayBegins, OnWorkdayBegins) ]
	End Method

	Method ExitTest() { after }
		EventManager.UnregisterListenersArray(listeners)
		workday.Reset()
		workday.realTimeSource = TClassicWorkday.DefaultRealTime
		GetWorldTime().SetTimeGone(oldTimeGone)
		GetWorldTime().SetTimeFactor(oldTimeFactor)
		GameRules.Reset()
		TTestKit.RemoveGame()
	End Method

	Function GetFakeRealTime:Long()
		Return fakeRealTime
	End Function

	Function OnWorkdayEnds:Int(triggerEvent:TEventBase)
		workdayEndsCount :+ 1
	End Function

	Function OnWorkdayBegins:Int(triggerEvent:TEventBase)
		workdayBeginsCount :+ 1
	End Function

	Method SetClassic()
		GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
	End Method

	Method SetTime(day:Int, hour:Int, minute:Int)
		GetWorldTime().SetTimeGone(GetWorldTime().GetTimeGoneForGameTime(0, day, hour, minute))
	End Method

	Method GoToLeaving()
		SetTime(5, 23, 30)
		workday.Update()
		SetTime(6, 1, 0)
		workday.Update()
	End Method

	Method GoToNight()
		GoToLeaving()
		workday.OnAllFiguresLeft()
		SetTime(6, 8, 0)
		workday.Update()
	End Method

	Method GoToArriving()
		GoToNight()
		SetTime(6, 17, 0)
		workday.Update()
	End Method

	Method TestEntersLeavingAt0100() { test }
		SetClassic()
		SetTime(5, 18, 0)
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState(), "18:00")
		SetTime(6, 0, 59)
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState(), "00:59")
		assertFalse(workday.IsTransitionDue(), "no transition at 00:59")

		SetTime(6, 1, 0)
		assertTrue(workday.IsTransitionDue(), "transition due at 01:00")
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_LEAVING, workday.GetState(), "01:00")
		assertTrue(workday.IsClockHeld(), "clock held while leaving")
		assertTrue(workday.IsInputLocked(), "input locked while leaving")
		assertEqualsF(0.0, GetWorldTime().GetTimeFactor(), 0.0001, "world time stopped")
		assertEqualsI(1, workdayEndsCount, "workday ends event")
		assertEqualsI(0, workdayBeginsCount, "no workday begins event")
	End Method

	Method TestNightAfterAllLeft() { test }
		SetClassic()
		GoToLeaving()
		workday.OnAllFiguresLeft()
		assertEqualsI(TClassicWorkday.STATE_NIGHT, workday.GetState())
		assertFalse(workday.IsClockHeld(), "clock runs at night")
		assertTrue(workday.IsInputLocked(), "input locked at night")
		assertEqualsF(TClassicWorkday.NIGHT_TIME_FACTOR, GetWorldTime().GetRawTimeFactor(), 0.0001, "night fast forward")

		'callback outside of LEAVING is ignored
		workday.OnAllFiguresLeft()
		assertEqualsI(TClassicWorkday.STATE_NIGHT, workday.GetState())
	End Method

	Method TestArrivingAt1700() { test }
		SetClassic()
		GoToNight()
		SetTime(6, 16, 59)
		assertFalse(workday.IsTransitionDue(), "no transition at 16:59")
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_NIGHT, workday.GetState(), "16:59")

		SetTime(6, 17, 0)
		assertTrue(workday.IsTransitionDue(), "transition due at 17:00")
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_ARRIVING, workday.GetState(), "17:00")
		assertTrue(workday.IsClockHeld(), "clock held while arriving")
		assertFalse(workday.IsInputLocked(), "input free while arriving")
		assertEqualsF(0.0, GetWorldTime().GetTimeFactor(), 0.0001, "world time stopped")
	End Method

	Method TestWorkingAfterArrival() { test }
		SetClassic()
		GoToArriving()
		workday.OnArrivalComplete()
		assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState())
		assertFalse(workday.IsClockHeld())
		assertFalse(workday.IsInputLocked())
		assertEqualsI(1, workdayBeginsCount, "workday begins event")

		'stays working through the evening
		SetTime(6, 23, 0)
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState())
	End Method

	Method TestSavingBlockedAtNight() { test }
		SetClassic()
		assertTrue(workday.IsSavingAllowed(), "working")
		GoToLeaving()
		assertFalse(workday.IsSavingAllowed(), "leaving")
		workday.OnAllFiguresLeft()
		assertFalse(workday.IsSavingAllowed(), "night")
		SetTime(6, 17, 0)
		workday.Update()
		assertFalse(workday.IsSavingAllowed(), "arriving")
		workday.OnArrivalComplete()
		assertTrue(workday.IsSavingAllowed(), "working again")
	End Method

	Method TestSpeedRestoredAfterNight() { test }
		SetClassic()
		GetGame().SetGameSpeedPreset(2)
		Local preset2:Float = GameRules.worldTimeSpeedPresets[2]
		assertEqualsF(preset2, GetWorldTime().GetRawTimeFactor(), 0.0001, "preset 2 set")

		GoToNight()
		'player tries to slow down at night: ignored
		GetGame().SetGameSpeedPreset(0)
		assertEqualsF(TClassicWorkday.NIGHT_TIME_FACTOR, GetWorldTime().GetRawTimeFactor(), 0.0001, "speed change ignored")
		workday.Update()
		assertEqualsF(TClassicWorkday.NIGHT_TIME_FACTOR, GetWorldTime().GetRawTimeFactor(), 0.0001, "night speed kept")

		SetTime(6, 17, 0)
		workday.Update()
		GetGame().SetGameSpeedPreset(1)
		assertEqualsF(0.0, GetWorldTime().GetTimeFactor(), 0.0001, "arriving: clock held")

		workday.OnArrivalComplete()
		assertEqualsF(preset2, GetWorldTime().GetRawTimeFactor(), 0.0001, "preset 2 restored")
	End Method

	Method TestLeavingAndArrivingTimeouts() { test }
		SetClassic()
		GoToLeaving()
		fakeRealTime :+ TClassicWorkday.LEAVING_TIMEOUT - 1
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_LEAVING, workday.GetState(), "before leaving timeout")
		fakeRealTime :+ 1
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_NIGHT, workday.GetState(), "leaving timeout")

		SetTime(6, 17, 0)
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_ARRIVING, workday.GetState())
		fakeRealTime :+ TClassicWorkday.ARRIVING_TIMEOUT - 1
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_ARRIVING, workday.GetState(), "before arriving timeout")
		fakeRealTime :+ 1
		workday.Update()
		assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState(), "arriving timeout")
		assertEqualsI(1, workdayBeginsCount, "workday begins event")
	End Method

	Method TestResetReturnsToWorking() { test }
		SetClassic()
		GetGame().SetGameSpeedPreset(2)
		GoToNight()
		workday.Reset()
		assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState())
		assertTrue(workday.IsSavingAllowed())
		assertEqualsF(GameRules.worldTimeSpeedPresets[2], GetWorldTime().GetRawTimeFactor(), 0.0001, "speed restored")
	End Method

	Method Test24hNeverLeavesWorking() { test }
		GetGame().SetGameSpeedPreset(1)
		For Local hour:Int = 0 To 23
			SetTime(6, hour, 0)
			assertFalse(workday.IsTransitionDue(), "no transition at " + hour)
			workday.Update()
			assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState(), "hour " + hour)
		Next
		assertEqualsI(0, workdayEndsCount, "no workday ends event")
		assertTrue(workday.IsSavingAllowed())
		assertEqualsF(GameRules.worldTimeSpeedPresets[1], GetWorldTime().GetRawTimeFactor(), 0.0001, "speed untouched")
	End Method

	Method TestFigureCommandsLocked() { test }
		SetClassic()
		SetTime(5, 20, 0)
		workday.Update()
		assertFalse(workday.IsFigureCommandLocked(1), "working")

		GoToLeaving()
		assertTrue(workday.IsFigureCommandLocked(1), "leaving")
		workday.OnAllFiguresLeft()
		assertTrue(workday.IsFigureCommandLocked(1), "night")

		SetTime(6, 17, 0)
		workday.Update()
		'no figure at its boss yet
		assertTrue(workday.IsFigureCommandLocked(1), "arriving")

		workday.OnArrivalComplete()
		assertFalse(workday.IsFigureCommandLocked(1), "working again")
	End Method

	Method TestFigureCommandsNeverLockedIn24h() { test }
		For Local hour:Int = 0 To 23
			SetTime(6, hour, 0)
			workday.Update()
			assertFalse(workday.IsFigureCommandLocked(1), "hour " + hour)
		Next
	End Method

	Method TestClassicGameStartArrives() { test }
		SetClassic()
		GetGame().SetGameSpeedPreset(2)
		SetTime(0, 17, 0)
		workday.BeginGameStart()
		assertEqualsI(TClassicWorkday.STATE_ARRIVING, workday.GetState(), "game start: arriving")
		assertEqualsF(0.0, GetWorldTime().GetTimeFactor(), 0.0001, "clock held")

		workday.OnArrivalComplete()
		assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState())
		assertEqualsF(GameRules.worldTimeSpeedPresets[2], GetWorldTime().GetRawTimeFactor(), 0.0001, "speed restored")
		assertEqualsI(1, workdayBeginsCount, "workday begins event")
	End Method

	Method Test24hGameStartKeepsWorking() { test }
		SetTime(0, 0, 0)
		workday.BeginGameStart()
		assertEqualsI(TClassicWorkday.STATE_WORKING, workday.GetState())
		assertEqualsI(0, workdayBeginsCount, "no workday begins event")
	End Method
End Type



'boss, betty and game start in classic mode
Type ClassicModeDayTest Extends TTest
	Field oldTimeGone:Long
	Field oldTimeStart:Long

	Method InitTest() { before }
		GameRules.Reset()
		TTestKit.SetGame()
		oldTimeGone = GetWorldTime().GetTimeGone()
		oldTimeStart = GetWorldTime().GetTimeStart()
	End Method

	Method ExitTest() { after }
		GetWorldTime().SetTimeGone(oldTimeGone)
		GetWorldTime().SetTimeStart(oldTimeStart)
		GameRules.Reset()
		TTestKit.RemoveGame()
	End Method

	Method SetClassic()
		GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
	End Method

	Method GetTime:Long(day:Int, hour:Int, minute:Int)
		Return GetWorldTime().GetTimeGoneForGameTime(0, day, hour, minute)
	End Method

	'boss which never calls its player (no events/toasts needed)
	Method CreateBoss:TPlayerBoss(malfunctions:Int)
		Local boss:TPlayerBoss = New TPlayerBoss
		boss.awaitingPlayerCalled = True
		boss.awaitingPlayerAccepted = True
		boss.registeredNewsMalfunctions = malfunctions
		boss.registeredProgrammeMalfunctions = malfunctions
		Return boss
	End Method

	Method TestBossClassicTalksDailyAtWorkdayStart() { test }
		SetClassic()
		Local boss:TPlayerBoss = CreateBoss(0)
		boss.onGameMinute(GetTime(3, 16, 0))
		assertFalse(boss.awaitingPlayerVisit, "no call at 16:00")
		boss.onGameMinute(GetTime(3, 17, 0))
		assertTrue(boss.awaitingPlayerVisit, "daily talk at workday start, even without malfunctions")
	End Method

	Method TestBossClassicKeepsMalfunctionsOverNight() { test }
		SetClassic()
		Local boss:TPlayerBoss = CreateBoss(2)
		boss.onGameMinute(GetTime(4, 3, 0))
		assertEqualsI(2, boss.registeredNewsMalfunctions, "not reset at 03:00")
		boss.onGameMinute(GetTime(4, 17, 0))
		assertTrue(boss.awaitingPlayerVisit, "called at workday start")
		assertEqualsI(2, boss.registeredProgrammeMalfunctions, "kept for the talk")

		boss.onGameMinute(GetTime(4, 18, 0))
		assertEqualsI(0, boss.registeredNewsMalfunctions, "news reset when the evening begins")
		assertEqualsI(0, boss.registeredProgrammeMalfunctions, "programme reset when the evening begins")
	End Method

	Method TestBoss24hUnchanged() { test }
		Local boss:TPlayerBoss = CreateBoss(0)
		boss.onGameMinute(GetTime(3, 17, 0))
		assertFalse(boss.awaitingPlayerVisit, "no daily talk without malfunctions")

		boss = CreateBoss(1)
		boss.onGameMinute(GetTime(3, 17, 0))
		assertFalse(boss.awaitingPlayerVisit, "no call at 17:00")
		boss.onGameMinute(GetTime(3, 18, 0))
		assertEqualsI(1, boss.registeredNewsMalfunctions, "no reset at 18:00")
		boss.onGameMinute(GetTime(3, 16, 0))
		assertTrue(boss.awaitingPlayerVisit, "call at 16:00 with malfunctions")

		boss.onGameMinute(GetTime(4, 3, 0))
		assertEqualsI(0, boss.registeredNewsMalfunctions, "reset at 03:00")
	End Method

	Method TestBettyOfficeHours() { test }
		assertFalse(RoomHandler_Betty.IsOfficeHour(8), "24h: 8")
		assertTrue(RoomHandler_Betty.IsOfficeHour(9), "24h: 9")
		assertTrue(RoomHandler_Betty.IsOfficeHour(16), "24h: 16")
		assertFalse(RoomHandler_Betty.IsOfficeHour(17), "24h: 17")

		SetClassic()
		assertFalse(RoomHandler_Betty.IsOfficeHour(16), "classic: 16")
		For Local hour:Int = 17 To 23
			assertTrue(RoomHandler_Betty.IsOfficeHour(hour), "classic: " + hour)
		Next
		assertTrue(RoomHandler_Betty.IsOfficeHour(0), "classic: 0")
		assertFalse(RoomHandler_Betty.IsOfficeHour(1), "classic: 1")
		assertFalse(RoomHandler_Betty.IsOfficeHour(9), "classic: 9")
	End Method

	Method TestClassicStartTime() { test }
		SetClassic()
		GetGame().SetStartYear(1985)
		Local startDay:Int = GetWorldTime().GetDay(GetWorldTime().GetTimeStart())
		GetGame().SetClassicStartTime()
		assertEqualsI(startDay, GetWorldTime().GetDay(), "start day")
		assertEqualsI(GameRules.workdayStartHour, GetWorldTime().GetDayHour(), "workday start hour")
		assertEqualsI(0, GetWorldTime().GetDayMinute(), "minute")
		assertEqualsI(0, GetWorldTime().GetDayHour(GetWorldTime().GetTimeStart()), "world start stays at midnight")
	End Method

	Method Test24hStartTimeUnchanged() { test }
		GetGame().SetStartYear(1985)
		Local startTime:Long = GetWorldTime().GetTimeGone()
		GetGame().SetClassicStartTime()
		assertEqualsL(startTime, GetWorldTime().GetTimeGone(), "24h starts at midnight")
	End Method

	Method TestClassicStartProgrammeSlot() { test }
		SetClassic()
		assertEqualsL(GetTime(3, 18, 0), TGame.GetClassicStartSlotTime(GetTime(3, 17, 0)), "17:00 -> 18:00")
		assertEqualsL(GetTime(3, 18, 0), TGame.GetClassicStartSlotTime(GetTime(3, 18, 4)), "18:04 -> 18:00")
		assertEqualsL(GetTime(3, 19, 0), TGame.GetClassicStartSlotTime(GetTime(3, 18, 5)), "18:05 -> 19:00")
		assertEqualsL(GetTime(4, 0, 0), TGame.GetClassicStartSlotTime(GetTime(3, 23, 30), 1), "23:30 -> 0:00 next day (1 block)")
		assertEqualsL(GetTime(4, 18, 0), TGame.GetClassicStartSlotTime(GetTime(4, 0, 30)), "0:30 -> 18:00")
	End Method

	'all blocks of the opening show must fit into the broadcast window
	Method TestClassicStartProgrammeSlotMultiBlock() { test }
		SetClassic()
		assertEqualsL(GetTime(3, 18, 0), TGame.GetClassicStartSlotTime(GetTime(3, 17, 0), 5), "17:00, 5 blocks -> 18:00")
		assertEqualsL(GetTime(3, 19, 0), TGame.GetClassicStartSlotTime(GetTime(3, 18, 30), 5), "18:30, 5 blocks -> 19:00")
		assertEqualsL(GetTime(4, 18, 0), TGame.GetClassicStartSlotTime(GetTime(3, 20, 30), 5), "20:30, 5 blocks -> next evening")
		assertEqualsL(GetTime(4, 18, 0), TGame.GetClassicStartSlotTime(GetTime(3, 23, 30), 4), "23:30, 4 blocks -> next evening")
		'restart of a bankrupt player at the midnight check
		assertEqualsL(GetTime(4, 18, 0), TGame.GetClassicStartSlotTime(GetTime(4, 0, 0), 4), "0:00, 4 blocks -> 18:00 same day")
	End Method
End Type

'AI: the workday event reaches the local AI players (classic day planning)
Type ClassicModeAITest Extends TTest
	Method InitTest() { before }
		GameRules.Reset()
		TTestKit.SetGame()
	End Method

	Method CleanUp() { after }
		GetPlayerCollection().Set(1, Null)
	End Method

	Method TestWorkdayBeginsEventName() { test }
		assertEquals("OnWorkdayBegins", TAIEvent.GetNameByID(TAIEvent.OnWorkdayBegins))
	End Method

	Method TestWorkdayBeginsReachesLocalAI() { test }
		Local player:TPlayer = TTestKit.SetPlayer()
		player.SetLocalAIControlled()
		Local ai:TRecordingAI = New TRecordingAI
		player.playerAI = ai

		GameEvents.PlayersOnWorkdayBegins(Null)
		assertEqualsI(1, ai.receivedIDs.length, "one event")
		assertEqualsI(TAIEvent.OnWorkdayBegins, ai.receivedIDs[0], "workday event")
	End Method

	Method TestWorkdayBeginsSkipsHumans() { test }
		Local player:TPlayer = TTestKit.SetPlayer()
		player.SetLocalHumanControlled()
		Local ai:TRecordingAI = New TRecordingAI
		player.playerAI = ai

		GameEvents.PlayersOnWorkdayBegins(Null)
		assertEqualsI(0, ai.receivedIDs.length, "no event for humans")
	End Method
End Type


'AI stub recording the events it receives
Type TRecordingAI Extends TAiBase
	Field receivedIDs:Int[]

	Method AddEventObj(aiEvent:TAIEvent, handleNow:Int = False) override
		receivedIDs :+ [aiEvent.id]
	End Method

	Method CallUpdate() override
	End Method
	Method CallOnRealtimeSecondTick(realTimeGone:Long, gameTimeGone:Long) override
	End Method
	Method CallOnInternalTick(gameTimeGone:Long) override
	End Method
	Method CallOnTick(gameTimeGone:Long) override
	End Method
	Method CallOnLoadState() override
	End Method
	Method CallOnSaveState() override
	End Method
	Method CallOnLoad() override
	End Method
	Method CallOnSave() override
	End Method
	Method CallOnInit() override
	End Method
End Type


'classic balancing factors and the ad contract deadline (end of the evening)
Type ClassicModeBalanceTest Extends TTest
	Field oldTimeGone:Long
	Field collection:TPlayerProgrammeCollection

	Method InitTest() { before }
		GameRules.Reset()
		TTestKit.SetGame()
		TTestKit.SetPlayer()
		collection = New TPlayerProgrammeCollection.Create(1)
		oldTimeGone = GetWorldTime().GetTimeGone()
	End Method

	Method ExitTest() { after }
		GetWorldTime().SetTimeGone(oldTimeGone)
		GetPlayerProgrammeCollectionCollection().Set(1, Null)
		GetPlayerCollection().Set(1, Null)
		GameRules.Reset()
		TTestKit.RemoveGame()
	End Method

	Method SetClassic()
		GameRules.broadcastMode = TGameRules.BROADCASTMODE_CLASSIC
	End Method

	Method GetTime:Long(day:Int, hour:Int, minute:Int)
		Return GetWorldTime().GetTimeGoneForGameTime(0, day, hour, minute)
	End Method

	Method SetTime(day:Int, hour:Int, minute:Int)
		GetWorldTime().SetTimeGone(GetTime(day, hour, minute))
	End Method

	Method CrContract:TAdContract(daysToFinish:Int, spotCount:Int)
		Local base:TAdContractBase = New TAdContractBase
		base.title = New TLocalizedString.Set("ad")
		base.description = New TLocalizedString.Set("ad")
		base.daysToFinish = daysToFinish
		base.spotCount = spotCount
		Return New TAdContract.Create(base)
	End Method

	'contract signed by player 1 (fixed prices, no price calculation)
	Method CrSignedContract:TAdContract(daySigned:Int, daysToFinish:Int, spotCount:Int)
		Local contract:TAdContract = CrContract(daysToFinish, spotCount)
		contract.owner = 1
		contract.daySigned = daySigned
		contract.profit = 1000
		contract.penalty = 500
		collection.adContracts.AddLast(contract)
		Return contract
	End Method

	Method TestDaysToFinish() { test }
		Local contract:TAdContract = CrContract(2, 4)
		assertEqualsI(2, contract.GetDaysToFinish(), "24h")
		SetClassic()
		assertEqualsI(3, contract.GetDaysToFinish(), "classic 2 * 1.5")
		assertEqualsI(3, contract.GetDaysLeft(), "classic unsigned days left")
		assertEqualsI(5, CrContract(3, 1).GetDaysToFinish(), "classic 3 * 1.5 rounded up")
		GameRules.classicAdDaysToFinishMod = 1.0
		assertEqualsI(2, contract.GetDaysToFinish(), "classic mod 1.0")
	End Method

	Method TestSpotCount() { test }
		Local contract:TAdContract = CrContract(2, 4)
		GameRules.classicAdSpotCountMod = 0.5
		assertEqualsI(4, contract.GetSpotCount(), "24h ignores the mod")
		SetClassic()
		GameRules.classicAdSpotCountMod = 1.0
		assertEqualsI(4, contract.GetSpotCount(), "mod 1.0")
		assertEqualsI(4, contract.GetSpotsToSend(), "spots to send, mod 1.0")
		GameRules.classicAdSpotCountMod = 0.5
		assertEqualsI(2, contract.GetSpotCount(), "mod 0.5")
		assertEqualsI(2, contract.GetSpotsToSend(), "spots to send, mod 0.5")
		GameRules.classicAdSpotCountMod = 0.1
		assertEqualsI(1, contract.GetSpotCount(), "mod 0.1: at least 1")
	End Method

	'classic: the last day of a contract is an evening, it ends with the
	'broadcast end (01:00 of the next calendar day)
	Method TestClassicDaysLeftCountEvenings() { test }
		SetClassic()
		GameRules.classicAdDaysToFinishMod = 1.0
		Local contract:TAdContract = CrSignedContract(1, 2, 1)
		SetTime(3, 20, 0)
		assertEqualsI(0, contract.GetDaysLeft(), "last evening")
		SetTime(4, 0, 30)
		assertEqualsI(0, contract.GetDaysLeft(), "0:30 still belongs to the last evening")
		SetTime(4, 1, 0)
		assertEqualsI(-1, contract.GetDaysLeft(), "after broadcast end")
		assertEqualsI(0, contract.GetDaysLeft(3), "evening day given explicitly")
		assertEqualsL(GetTime(4, 1, 0), contract.GetEndTime(), "ends with the broadcast end")
	End Method

	Method TestClassicSpotAtMidnightCounts() { test }
		SetClassic()
		GameRules.classicAdDaysToFinishMod = 1.0
		Local contract:TAdContract = CrSignedContract(1, 2, 1)

		'midnight of the last evening: no penalty yet
		SetTime(4, 0, 0)
		GetGame().ComputeDueContractPenalties(GetTime(4, 0, 0))
		assertFalse(contract.IsFailed(), "not failed at midnight")
		assertTrue(collection.adContracts.Contains(contract), "still signed at midnight")

		'the 0:00 slot broadcasts the last spot
		contract.spotsSent = 1
		assertTrue(contract.CanComplete(), "completed by the 0:00 spot")
		contract.Finish(GetTime(4, 0, 55))
		collection.RemoveAdContract(contract)

		SetTime(4, 1, 0)
		GetGame().ComputeDueContractPenalties(GetTime(4, 1, 0))
		assertFalse(contract.IsFailed(), "fulfilled, no penalty")
		assertTrue(contract.IsCompleted(), "completed")
	End Method

	Method TestClassicPenaltyAtBroadcastEnd() { test }
		SetClassic()
		GameRules.classicAdDaysToFinishMod = 1.0
		Local contract:TAdContract = CrSignedContract(1, 2, 1)

		SetTime(4, 0, 0)
		GetGame().ComputeDueContractPenalties(GetTime(4, 0, 0))
		assertFalse(contract.IsFailed(), "no penalty at midnight")

		SetTime(4, 1, 0)
		GetGame().ComputeDueContractPenalties(GetTime(4, 1, 0))
		assertTrue(contract.IsFailed(), "penalty at broadcast end")
		assertFalse(collection.adContracts.Contains(contract), "removed")
		assertEqualsL(GetTime(4, 1, 0), contract.stateTime, "failed at 01:00")
	End Method

	Method Test24hPenaltyAtMidnight() { test }
		Local contract:TAdContract = CrSignedContract(1, 2, 1)

		SetTime(3, 23, 0)
		GetGame().ComputeDueContractPenalties(GetTime(3, 23, 0))
		assertFalse(contract.IsFailed(), "no check at 23:00")

		SetTime(4, 0, 0)
		GetGame().ComputeDueContractPenalties(GetTime(4, 0, 0))
		assertTrue(contract.IsFailed(), "penalty at midnight")
		assertFalse(collection.adContracts.Contains(contract), "removed")
		assertEqualsL(GetTime(4, 0, 0), contract.GetEndTime(), "24h end time")
	End Method

	'classic: signing between 0:00 and 1:00 belongs to the running evening
	Method TestClassicSignAfterMidnight() { test }
		SetClassic()
		SetTime(4, 0, 30)
		Local contract:TAdContract = CrContract(2, 1)
		Local daysToFinish:Int = contract.GetDaysLeft()
		Local endTime:Long = contract.GetEndTime()
		assertEqualsI(3, TAdContract.GetCurrentSignDay(), "evening day")
		'what Sign() does (full Sign() needs a complete player setup)
		contract.owner = 1
		contract.daySigned = TAdContract.GetCurrentSignDay()
		assertEqualsI(daysToFinish, contract.GetDaysLeft(), "days left = days to finish")
		assertEqualsL(endTime, contract.GetEndTime(), "same end time as before signing")
		assertEqualsL(GetTime(7, 1, 0), contract.GetEndTime(), "last evening 3 + 3 = 6")
	End Method

	Method Test24hSignAfterMidnight() { test }
		SetTime(4, 0, 30)
		Local contract:TAdContract = CrContract(2, 1)
		assertEqualsI(4, TAdContract.GetCurrentSignDay(), "calendar day")
		contract.owner = 1
		contract.daySigned = TAdContract.GetCurrentSignDay()
		assertEqualsI(2, contract.GetDaysLeft(), "days left")
	End Method

	Method TestNightProgrammeOffer() { test }
		Local paid:TProgrammeLicence = TTestKit.CrProgrammeLicence("callin", 0, TVTProgrammeLicenceType.SINGLE)
		paid.data.SetFlag(TVTProgrammeDataFlag.PAID, True)
		Local erotic:TProgrammeLicence = TTestKit.CrProgrammeLicence("erotic", TVTProgrammeGenre.Erotic, TVTProgrammeLicenceType.SINGLE)
		Local movie:TProgrammeLicence = TTestKit.CrProgrammeLicence("movie", 0, TVTProgrammeLicenceType.SINGLE)
		assertTrue(RoomHandler_MovieAgency.IsNightProgramme(paid), "call-in")
		assertTrue(RoomHandler_MovieAgency.IsNightProgramme(erotic), "erotic")
		assertFalse(RoomHandler_MovieAgency.IsNightProgramme(movie), "movie")

		GameRules.classicNightProgrammeOfferMod = 0.0
		assertFalse(RoomHandler_MovieAgency.SkipNightProgrammeOffer(paid), "24h offers everything")
		SetClassic()
		assertTrue(RoomHandler_MovieAgency.SkipNightProgrammeOffer(paid), "classic mod 0: no call-in")
		assertTrue(RoomHandler_MovieAgency.SkipNightProgrammeOffer(erotic), "classic mod 0: no erotic")
		assertFalse(RoomHandler_MovieAgency.SkipNightProgrammeOffer(movie), "classic: other programme unaffected")
		GameRules.classicNightProgrammeOfferMod = 1.0
		assertFalse(RoomHandler_MovieAgency.SkipNightProgrammeOffer(paid), "classic mod 1: all offered")
	End Method
End Type
