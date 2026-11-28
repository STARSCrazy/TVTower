'Engine side of the stronger AI: economy rule for AI players, the
'separate AI skill and the fair Lua data APIs (past audience, Betty).
Type AIEngineTest Extends TTest
	Field player:TPlayer
	Field oldTimeGone:Long
	Field oldAIUsesNormalEconomy:Int

	Method InitTest() { before }
		GameRules.Reset()
		TTestKit.SetGame()
		player = TTestKit.SetPlayer()
		GetPlayerCollection().playerID = 1
		oldTimeGone = GetWorldTime().GetTimeGone()
		oldAIUsesNormalEconomy = GetPlayerDifficultyCollection().GetAIUsesNormalEconomy()
	End Method

	Method ExitTest() { after }
		GetPlayerDifficultyCollection().SetAIUsesNormalEconomy(oldAIUsesNormalEconomy)
		GetWorldTime().SetTimeGone(oldTimeGone)
		GetDailyBroadcastStatisticCollection().Initialize()
		If GetBetty().currentPresent.length > 0 Then GetBetty().currentPresent[0] = Null
		GetBetty().Initialize()
		player.SetLocalHumanControlled()
		player.SetDifficulty("normal")
		GameRules.Reset()
		TTestKit.RemoveGame()
	End Method

	Method SetTime(day:Int, hour:Int, minute:Int)
		GetWorldTime().SetTimeGone(GetWorldTime().GetTimeGoneForGameTime(0, day, hour, minute))
	End Method

	Method CrLuaFunctions:TLuaFunctions()
		Local lf:TLuaFunctions = New TLuaFunctions
		lf.ME = 1
		Return lf
	End Method

	Method NormalStartMoney:Int()
		Return GetPlayerDifficulty("normal").startMoney
	End Method

	Method HardStartMoney:Int()
		Return GetPlayerDifficulty("hard").startMoney
	End Method


	'=== ECONOMY ===

	Method TestAIEconomyIsNormal() { test }
		assertTrue(NormalStartMoney() <> HardStartMoney(), "test needs distinct normal/hard values")
		GetPlayerDifficultyCollection().SetAIUsesNormalEconomy(True)
		player.SetDifficulty("hard")
		player.SetLocalAIControlled()

		assertEqualsI(NormalStartMoney(), player.GetDifficulty().startMoney, "GetDifficulty()")
		assertEqualsI(NormalStartMoney(), GetPlayerDifficulty(1).startMoney, "GetPlayerDifficulty(playerID)")
		assertEquals("hard", player.difficultyGUID, "menu difficulty stays")
	End Method

	Method TestHumanHardEconomyUnchanged() { test }
		GetPlayerDifficultyCollection().SetAIUsesNormalEconomy(True)
		player.SetDifficulty("hard")
		player.SetLocalHumanControlled()

		assertEqualsI(HardStartMoney(), player.GetDifficulty().startMoney, "GetDifficulty()")
		assertEqualsI(HardStartMoney(), GetPlayerDifficulty(1).startMoney, "GetPlayerDifficulty(playerID)")
	End Method

	Method TestEconomySwitchOff() { test }
		GetPlayerDifficultyCollection().SetAIUsesNormalEconomy(False)
		player.SetDifficulty("hard")
		player.SetLocalAIControlled()

		assertEqualsI(HardStartMoney(), player.GetDifficulty().startMoney, "GetDifficulty()")
		assertEqualsI(HardStartMoney(), GetPlayerDifficulty(1).startMoney, "GetPlayerDifficulty(playerID)")
	End Method

	Method TestEconomySwitchDefaultOn() { test }
		'value of config/gamesettings/default.xml
		assertTrue(GetPlayerDifficultyCollection().GetAIUsesNormalEconomy(), "aiUsesNormalEconomy")
	End Method

	Method TestEconomyFollowsControl() { test }
		GetPlayerDifficultyCollection().SetAIUsesNormalEconomy(True)
		player.SetDifficulty("hard")

		player.SetLocalAIControlled()
		assertEqualsI(NormalStartMoney(), GetPlayerDifficulty(1).startMoney, "AI on")
		player.SetLocalHumanControlled()
		assertEqualsI(HardStartMoney(), GetPlayerDifficulty(1).startMoney, "AI off")
		assertEqualsI(HardStartMoney(), player.GetDifficulty().startMoney, "AI off, GetDifficulty()")
		player.SetRemoteAiControlled(2)
		assertEqualsI(NormalStartMoney(), player.GetDifficulty().startMoney, "remote AI")
	End Method


	'=== AI SKILL ===

	Method TestAISkillFallback() { test }
		player.SetDifficulty("hard")
		player.aiSkillGUID = ""
		assertEquals("hard", player.GetAISkillGUID(), "empty aiSkillGUID")
		assertEquals("hard", CrLuaFunctions().GetAISkill(), "TVT.GetAISkill()")

		player.aiSkillGUID = "easy"
		assertEquals("easy", player.GetAISkillGUID(), "own aiSkillGUID")
		assertEquals("easy", CrLuaFunctions().GetAISkill(), "TVT.GetAISkill() own")
	End Method


	'=== GAME ID ===

	Method TestGameIDSameForAllPlayers() { test }
		Local oldGameId:Int = GetGameBase().gameId
		GetGameBase().gameId = 123456
		Local own:TLuaFunctions = CrLuaFunctions()
		Local other:TLuaFunctions = CrLuaFunctions()
		other.ME = 3
		assertEquals(123456, own.GetGameID(), "TVT.GetGameID()")
		assertEquals(own.GetGameID(), other.GetGameID(), "same for all players")
		GetGameBase().gameId = oldGameId
	End Method


	'=== PAST AUDIENCE ===

	Method TestPastAudienceOnlyPast() { test }
		Local result:TAudienceResult = New TAudienceResult
		result.Audience = TTestKit.CrAudienceValue(1000)
		result.PotentialAudience = TTestKit.CrAudienceValue(4000)
		'another player (channel 2): past audience of all channels is visible
		GetDailyBroadcastStatistic(5, True).SetBroadcastResult(Null, 2, 9, result)
		GetDailyBroadcastStatistic(5, True).SetBroadcastResult(Null, 2, 10, result)
		SetTime(5, 10, 30)

		Local lf:TLuaFunctions = CrLuaFunctions()
		assertEqualsI(Int(result.Audience.GetTotalSum()), lf.GetPastAudience(2, 5, 9), "past hour")
		assertEqualsF(0.25, lf.GetPastAudienceShare(2, 5, 9), 0.0001, "past hour share")
		assertEqualsI(-1, lf.GetPastAudience(2, 5, 10), "current hour")
		assertEqualsF(-1, lf.GetPastAudienceShare(2, 5, 10), 0.0001, "current hour share")
		assertEqualsI(-1, lf.GetPastAudience(2, 5, 11), "future hour")
		assertEqualsI(-1, lf.GetPastAudience(2, 6, 0), "future day")
		'past hour without broadcast (outage) shows 0 like the statistics
		assertEqualsI(0, lf.GetPastAudience(2, 5, 8), "past hour without result")
		assertEqualsI(-1, lf.GetPastAudience(5, 5, 9), "invalid player")
	End Method


	'=== BETTY ===

	Method TestBettyBuyOnlyInRoom() { test }
		player.figure = New TFigure
		Local lf:TLuaFunctions = CrLuaFunctions()
		assertEqualsI(lf.RESULT_WRONGROOM, lf.be_buyPresent(1), "buy outside supermarket")
		assertEqualsI(lf.RESULT_WRONGROOM, lf.be_givePresent(), "give outside Betty's room")
		assertEqualsI(-1, lf.be_getCurrentPresent(), "nothing bought")

		Local room:TRoomBase = New TRoomBase
		room.name = "betty"
		TFigure(player.figure).inRoom = room
		assertEqualsI(lf.RESULT_WRONGROOM, lf.be_buyPresent(1), "buy in Betty's room")
	End Method

	Method TestBettyBuyAndGive() { test }
		player.figure = New TFigure
		Local room:TRoomBase = New TRoomBase
		room.name = "supermarket"
		TFigure(player.figure).inRoom = room
		GetPlayerFinance(1).EarnGrantedBenefits(1000000)
		Local lf:TLuaFunctions = CrLuaFunctions()

		assertEqualsI(10, lf.be_getPresentCount(), "present count")
		assertEqualsI(TBettyPresent.GetPresent(1).price, lf.be_getPresentPrice(1), "price")
		assertEqualsI(-1, lf.be_getPresentPrice(10), "price out of range")

		Local moneyBefore:Long = GetPlayerFinance(1).GetMoney()
		assertEqualsI(lf.RESULT_OK, lf.be_buyPresent(1), "buy dinner")
		assertEqualsI(1, lf.be_getCurrentPresent(), "present in suitcase")
		assertEqualsL(moneyBefore - TBettyPresent.GetPresent(1).price, GetPlayerFinance(1).GetMoney(), "paid")
		assertEqualsI(lf.RESULT_NOTALLOWED, lf.be_buyPresent(2), "only one present at a time")
		assertEqualsI(lf.RESULT_NOTFOUND, lf.be_buyPresent(10), "invalid present")

		room.name = "betty"
		Local loveBefore:Int = lf.be_getInLove()
		assertEqualsI(lf.RESULT_OK, lf.be_givePresent(), "give dinner")
		assertEqualsI(-1, lf.be_getCurrentPresent(), "suitcase empty")
		assertTrue(lf.be_getInLove() > loveBefore, "love increased")
		assertTrue(lf.be_getPresentGivenCount(1) >= 1, "given count")
		assertEqualsI(lf.RESULT_NOTFOUND, lf.be_givePresent(), "nothing to give")
	End Method
End Type
