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

End Type
