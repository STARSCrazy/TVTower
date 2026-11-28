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
