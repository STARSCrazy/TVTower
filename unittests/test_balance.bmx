'Engine balance: multi-flag average, genre trend, trailers
Type BalanceTest Extends TTest
	Field savedRandomRange:Int
	Field savedChanceCompletely:Int
	Field savedChanceChange:Int
	Field savedChanceAdjust:Int

	Method InitTest() { before }
		'remove chance from the genre popularity so steps are exact
		savedRandomRange = TGameBalance.genreTrendRandomRange
		savedChanceCompletely = TGameBalance.genreLongTermChanceChangeCompletely
		savedChanceChange = TGameBalance.genreLongTermChanceChange
		savedChanceAdjust = TGameBalance.genreLongTermChanceAdjust
		TGameBalance.genreTrendRandomRange = 0
		TGameBalance.genreLongTermChanceChangeCompletely = 0
		TGameBalance.genreLongTermChanceChange = 0
		TGameBalance.genreLongTermChanceAdjust = 0
	End Method

	Method ExitTest() { after }
		TGameBalance.genreTrendRandomRange = savedRandomRange
		TGameBalance.genreLongTermChanceChangeCompletely = savedChanceCompletely
		TGameBalance.genreLongTermChanceChange = savedChanceChange
		TGameBalance.genreLongTermChanceAdjust = savedChanceAdjust
	End Method


	'=== MULTI-FLAG TARGET GROUP MOD ===

	Method TestTwoNeutralFlagsStayNeutral() { test }
		Local mods:SAudience[] = [New SAudience(1.0, 1.0), New SAudience(1.0, 1.0)]
		assertEqualsF(1.0, TProgramme.AverageFlagTargetGroupMods(mods).GetTotalAverage(), 0.0001)
	End Method

	Method TestOneFlagUnchanged() { test }
		Local mods:SAudience[] = [New SAudience(0.7, 1.3)]
		Local result:SAudience = TProgramme.AverageFlagTargetGroupMods(mods)
		assertEqualsF(0.7, result.GetGenderValue(TVTTargetGroup.Children, TVTPersonGender.MALE), 0.0001)
		assertEqualsF(1.3, result.GetGenderValue(TVTTargetGroup.Children, TVTPersonGender.FEMALE), 0.0001)
	End Method

	Method TestFlagsAreAveraged() { test }
		Local mods:SAudience[] = [New SAudience(1.2, 1.2), New SAudience(0.8, 0.8)]
		assertEqualsF(1.0, TProgramme.AverageFlagTargetGroupMods(mods).GetTotalAverage(), 0.0001)
	End Method

	Method TestNoFlagsIsNeutral() { test }
		Local mods:SAudience[]
		assertEqualsF(1.0, TProgramme.AverageFlagTargetGroupMods(mods).GetTotalAverage(), 0.0001)
	End Method


	'=== GENRE POPULARITY ===

	Method CrGenrePopularity:TGenrePopularity(popularity:Float, longTerm:Float)
		Local p:TGenrePopularity = TGenrePopularity.Create(9001, popularity, longTerm)
		p.referenceGUID = "moviegenre-1"
		Return p
	End Method

	'audience equal to the top channel = full weight
	Method Broadcast(p:TGenrePopularity, blocks:Int)
		Local data:TData = New TData
		data.AddFloat("attractionQuality", 0.6)
		data.AddFloat("audienceSum", 1000000)
		data.AddFloat("audienceWholeMarketQuote", 0.08)
		data.AddFloat("broadcastTopAudience", 1000000)
		p.FinishBroadcastingProgramme(data, blocks)
	End Method

	'same order as TPopularityManager.Update (every 12 game hours)
	Method UpdateStep(p:TGenrePopularity)
		p.UpdatePopularity()
		p.AdjustTrendDirectionRandomly()
		p.UpdateTrend()
	End Method

	Method TestBroadcastLowersPopularity() { test }
		Local p:TGenrePopularity = CrGenrePopularity(10, 10)
		Broadcast(p, 1)
		assertEqualsF(10 - TGameBalance.genreBroadcastPopularityLoss, p.popularity, 0.0001)
		'a broadcast no longer pushes the trend up
		assertEqualsF(0, p.trend, 0.0001)
	End Method

	Method TestHeavyAiringSaturates() { test }
		'two channels, three prime films (2 blocks) per 12 hours, 2.5 days
		Local p:TGenrePopularity = CrGenrePopularity(10, 10)
		For Local stepIndex:Int = 0 Until 5
			For Local i:Int = 0 Until 3
				Broadcast(p, 2)
			Next
			UpdateStep(p)
		Next
		Local drop:Float = 10 - p.popularity
		assertTrue(drop >= 15, "heavy airing drop >= 15, got " + drop)
		assertTrue(drop <= 30, "heavy airing drop <= 30, got " + drop)
	End Method

	Method TestQuietGenreRecoversTowardsLongTerm() { test }
		Local p:TGenrePopularity = CrGenrePopularity(-10, 10)
		UpdateStep(p)
		assertTrue(p.popularity > -10 + 4, "recovers, got " + p.popularity)
		assertTrue(p.popularity <= 10, "not above long term, got " + p.popularity)
		For Local i:Int = 0 Until 10
			UpdateStep(p)
		Next
		assertTrue(Abs(p.popularity - p.longTermPopularity) < 3, "close to long term, got " + p.popularity + " / " + p.longTermPopularity)
	End Method

	Method TestQuietRecoveryStopsAtLongTerm() { test }
		'popularity at long term: the quiet bonus does not push it above
		Local p:TGenrePopularity = CrGenrePopularity(10, 10)
		UpdateStep(p)
		assertEqualsF(10, p.popularity, 0.0001)
	End Method

	Method TestSaturatedGenreDoesNotGetQuietBonus() { test }
		Local p:TGenrePopularity = CrGenrePopularity(10, 20)
		Broadcast(p, 2)
		Broadcast(p, 2)
		Local before:Float = p.popularity
		p.UpdatePopularity()
		'only trend (0) applies, no quiet recovery
		assertEqualsF(before, p.popularity, 0.0001)
	End Method


	'=== TRAILERS ===

	Method CrQuote:TAudience(value:Float)
		Return New TAudience(New SAudience(value, value))
	End Method

	Method TestPrimeTrailerValue() { test }
		Local data:TProgrammeData = New TProgrammeData
		data.AddTrailerEffect(1, CrQuote(0.08))
		'audience effect = 0.5 * mod; prime trailer (8 % quote) about +9 %
		Local effect:Float = TAudienceAttraction.MODINFLUENCE_TRAILER * data.GetTrailerMod(1).GetTotalAverage()
		assertEqualsF(0.09, effect, 0.0001)
		assertEqualsI(1, data.GetTimesTrailerAiredSinceLastBroadcast(1))
		'other players are unaffected
		assertNull(data.GetTrailerMod(2, False))
	End Method

	Method TestTrailerDiminishes() { test }
		Local data:TProgrammeData = New TProgrammeData
		data.AddTrailerEffect(1, CrQuote(0.08))
		Local first:Float = data.GetTrailerMod(1).GetTotalAverage()
		data.AddTrailerEffect(1, CrQuote(0.08))
		Local second:Float = data.GetTrailerMod(1).GetTotalAverage() - first
		assertEqualsF(first * TGameBalance.trailerDiminishing, second, 0.0001)
	End Method

	Method TestTrailerCap() { test }
		Local data:TProgrammeData = New TProgrammeData
		For Local i:Int = 0 Until 30
			data.AddTrailerEffect(1, CrQuote(0.2))
		Next
		Local effect:Float = TAudienceAttraction.MODINFLUENCE_TRAILER * data.GetTrailerMod(1).GetTotalAverage()
		assertEqualsF(0.5, effect, 0.0001)
	End Method

	Method TestTrailerDecaysByElapsedTime() { test }
		Local data:TProgrammeData = New TProgrammeData
		data.AddTrailerEffect(1, CrQuote(0.08))
		Local before:Float = data.GetTrailerMod(1).GetTotalAverage()
		'one hour (e.g. 23:00 -> 00:00) loses only about 1 %
		data.DecayTrailerMods(1)
		Local afterHour:Float = data.GetTrailerMod(1).GetTotalAverage()
		assertTrue(afterHour > before * 0.985, "one hour keeps > 98.5 %, got " + (afterHour / before))
		'a full day (24 hourly steps) loses trailerDailyDecay
		For Local h:Int = 1 Until 24
			data.DecayTrailerMods(1)
		Next
		assertEqualsF(before * (1 - TGameBalance.trailerDailyDecay), data.GetTrailerMod(1).GetTotalAverage(), 0.0001)
		'decay does not create missing mods
		assertNull(data.GetTrailerMod(2, False))
	End Method
End Type
