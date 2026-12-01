SuperStrict
Import "Dig/base.util.data.bmx"
Import "game.popularity.bmx"
Import "game.balance.bmx"


Type TGenrePopularity Extends TPopularity

	Field broadCastCountSinceUpdate:Int = 0
	'sum of broadcast weights (audience relative to the top channel *
	'blocks), partially kept per update; high = genre aired a lot
	Field saturation:Float = 0

	Function Create:TGenrePopularity(referenceID:Int, popularity:Float = 0.0, longTermPopularity:Float = 0.0)
		Local obj:TGenrePopularity = New TGenrePopularity

		obj.LongTermPopularityLowerBound     = -50
		obj.LongTermPopularityUpperBound     =  50

		obj.SurfeitLowerBoundAdd             = -30
		obj.SurfeitUpperBoundAdd             =  35
		obj.SurfeitTrendMalus                =   5
		obj.SurfeitCounterUpperBoundAdd      =   3

		obj.TrendLowerBound                  = -10
		obj.TrendUpperBound                  =  10
		obj.TrendAdjustDivider               =   5
		obj.TrendRandRangLower               = -15
		obj.TrendRandRangUpper               =  15

		obj.ChanceToChangeCompletely         =   2
		obj.ChanceToChange                   =  15
		obj.ChanceToAdjustLongTermPopularity =  25

		obj.ChangeLowerBound                 = -35
		obj.ChangeUpperBound                 =  35

		obj.ApplyBalance()

		obj.referenceID = referenceID
		obj.SetPopularity(popularity)
		obj.SetLongTermPopularity(longTermPopularity)

		Return obj
	End Function


	'random drift values come from the config (also for loaded games,
	'which saved the old values in the fields)
	Method ApplyBalance()
		TrendRandRangLower = -TGameBalance.genreTrendRandomRange
		TrendRandRangUpper = TGameBalance.genreTrendRandomRange
		ChanceToChangeCompletely = TGameBalance.genreLongTermChanceChangeCompletely
		ChanceToChange = TGameBalance.genreLongTermChanceChange
		ChanceToAdjustLongTermPopularity = TGameBalance.genreLongTermChanceAdjust
		ChangeLowerBound = -TGameBalance.genreLongTermChangeRange
		ChangeUpperBound = TGameBalance.genreLongTermChangeRange
	End Method


	'a programme just finished airing (called for every channel)
	Method FinishBroadcastingProgramme(data:TData, blocks:Int)
		Local quality:Float = data.GetFloat("attractionQuality", 0)
		'scale audiencefactor (decrease total number by *0.75)
		Local audienceFactor:Float = data.GetFloat("audienceSum", 0) / (data.GetFloat("broadcastTopAudience", 1) * 0.75)
		audienceFactor = Min(Max(audienceFactor, 0.1), 1)

		Local blocksMod:Float
		select blocks
			case 1	blocksMod = 1
			case 2	blocksMod = 1.4
			case 3	blocksMod = 1.6
			default	blocksMod = 1.8
		end select

		'old effect: a broadcast raises the trend (scaled by config)
		If TGameBalance.genreBroadcastTrendBoost > 0
			Local changeVal:Float = Min(Max(quality * audienceFactor * blocksMod, 0.25), 1.5)
			ChangeTrend(changeVal * TGameBalance.genreBroadcastTrendBoost)
		EndIf

		Local wholeMarketQuote:Float = data.GetFloat("audienceWholeMarketQuote")
		'do not count as broadcast if audience was too small
		If Not wholeMarketQuote Or wholeMarketQuote >= 0.01
			broadCastCountSinceUpdate:+ 1
		EndIf

		'saturation: the more (and the more watched) a genre is aired,
		'the more popularity it loses
		Local weight:Float = audienceFactor * blocksMod
		saturation :+ weight
		If Popularity > LongTermPopularityLowerBound
			Local before:Float = Popularity
			Popularity = Max(LongTermPopularityLowerBound, Popularity - TGameBalance.genreBroadcastPopularityLoss * weight)
			If referenceGUID.StartsWith("moviegenre") Then genreMoveByBroadcast :+ Abs(Popularity - before)
		EndIf

		'decrease long term popularity if genre was broadcasted too often
		If broadCastCountSinceUpdate = 3 And LongTermPopularity > -5 Then SetLongTermPopularity(LongTermPopularity - 1)
	End Method


	'a programme just finished airing
	Method FinishBroadcastingNews(data:TData, newsSlot:Int)
		'scale audiencefactor (decrease total number by *0.75)
		Local quality:Float = data.GetFloat("attractionQuality", 0)
		Local audienceFactor:Float = data.GetInt("audienceSum", 0) / (data.GetInt("broadcastTopAudience", 1) * 0.75)
		audienceFactor = Min(Max(audienceFactor, 0.1), 1)

		Local changeVal:Float = quality * audienceFactor

		'each news slot has less influence to the trends
		select newsSlot
			case 1	changeVal :* 0.6
			case 2	changeVal :* 0.4
			case 3	changeVal :* 0.2
		end select

		changeVal = Min(Max(changeVal, 0.25), 1.5)

		ChangeTrend(changeVal)
		'Print "BroadcastedNews: Change Trend '" + referenceGUID + "': " + changeVal +"  newsSlot:"+newsSlot +". New Trend: "+ Popularity
	End Method

	Method UpdatePopularity() override
		ApplyBalance()

		'genres aired little recover towards their long term popularity
		'(exclude erotic)
		If saturation < TGameBalance.genreQuietSaturation And referenceGUID.startsWith("moviegenre") And referenceGUID <> "moviegenre-8"
			Local quietFactor:Float = 1.0
			If TGameBalance.genreQuietSaturation > 0 Then quietFactor = 1.0 - saturation / TGameBalance.genreQuietSaturation
			If Popularity < LongTermPopularity
				Popularity = Min(LongTermPopularity, Popularity + TGameBalance.genreQuietRecovery * quietFactor)
			EndIf
			'the long term value itself recovers slowly (as before)
			If LongTermPopularity < 0
				SetLongTermPopularity(LongTermPopularity + 5 * quietFactor)
			ElseIf LongTermPopularity < 10
				SetLongTermPopularity(LongTermPopularity + 3 * quietFactor)
			ElseIf LongTermPopularity < 20
				SetLongTermPopularity(LongTermPopularity + 1 * quietFactor)
			EndIf
		EndIf
		super.UpdatePopularity()
		broadCastCountSinceUpdate = 0
		saturation :* TGameBalance.genreSaturationKeep
	EndMethod
End Type
