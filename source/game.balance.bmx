SuperStrict
Import "Dig/base.util.data.bmx"

'Engine balance values shared by all players (human and AI).
'Defaults live here; config/gamesettings/default.xml (<engineBalance>)
'may override them. Not saved: a loaded game uses the current config.
Type TGameBalance
	'=== TRAILERS ===
	'trailer mod gained per aired trailer = whole market quote (per
	'target group) * quoteFactor * diminishing^(trailers aired before)
	Global trailerQuoteFactor:Float = 2.25
	Global trailerDiminishing:Float = 0.85
	'upper limit of the trailer mod (audience effect is 0.5 * mod)
	Global trailerModMax:Float = 1.0
	'share of the trailer mod lost each game day
	Global trailerDailyDecay:Float = 0.22

	'=== GENRE POPULARITY ===
	'popularity lost per broadcast of a genre, scaled by the
	'broadcast weight (audience relative to the top channel * blocks)
	Global genreBroadcastPopularityLoss:Float = 1.5
	'factor for the old "a broadcast raises the trend" effect
	Global genreBroadcastTrendBoost:Float = 0.0
	'saturation (sum of broadcast weights) kept per 12h update
	Global genreSaturationKeep:Float = 0.5
	'below this saturation a genre counts as "aired little" and recovers
	Global genreQuietSaturation:Float = 1.0
	'popularity regained per update by a genre aired little
	'(at zero saturation; moves towards the long term popularity)
	Global genreQuietRecovery:Float = 5.0
	'random trend change per update: +- range / 5
	Global genreTrendRandomRange:Int = 6
	'chances (percent) for long term popularity changes
	Global genreLongTermChanceChangeCompletely:Int = 1
	Global genreLongTermChanceChange:Int = 8
	Global genreLongTermChanceAdjust:Int = 18
	'range of a random long term change
	Global genreLongTermChangeRange:Int = 20


	Function Load(data:TData)
		If Not data Then Return

		trailerQuoteFactor = ReadFloat(data, "trailerQuoteFactor", trailerQuoteFactor, 0.0, 10.0)
		trailerDiminishing = ReadFloat(data, "trailerDiminishing", trailerDiminishing, 0.0, 1.0)
		trailerModMax = ReadFloat(data, "trailerModMax", trailerModMax, 0.0, 2.0)
		trailerDailyDecay = ReadFloat(data, "trailerDailyDecay", trailerDailyDecay, 0.0, 1.0)

		genreBroadcastPopularityLoss = ReadFloat(data, "genreBroadcastPopularityLoss", genreBroadcastPopularityLoss, 0.0, 10.0)
		genreBroadcastTrendBoost = ReadFloat(data, "genreBroadcastTrendBoost", genreBroadcastTrendBoost, 0.0, 2.0)
		genreSaturationKeep = ReadFloat(data, "genreSaturationKeep", genreSaturationKeep, 0.0, 1.0)
		genreQuietSaturation = ReadFloat(data, "genreQuietSaturation", genreQuietSaturation, 0.0, 100.0)
		genreQuietRecovery = ReadFloat(data, "genreQuietRecovery", genreQuietRecovery, 0.0, 50.0)
		genreTrendRandomRange = Int(ReadFloat(data, "genreTrendRandomRange", genreTrendRandomRange, 0, 50))
		genreLongTermChanceChangeCompletely = Int(ReadFloat(data, "genreLongTermChanceChangeCompletely", genreLongTermChanceChangeCompletely, 0, 100))
		genreLongTermChanceChange = Int(ReadFloat(data, "genreLongTermChanceChange", genreLongTermChanceChange, 0, 100))
		genreLongTermChanceAdjust = Int(ReadFloat(data, "genreLongTermChanceAdjust", genreLongTermChanceAdjust, 0, 100))
		genreLongTermChangeRange = Int(ReadFloat(data, "genreLongTermChangeRange", genreLongTermChangeRange, 0, 100))
	End Function


	Function ReadFloat:Float(data:TData, key:String, defaultValue:Float, minValue:Float, maxValue:Float)
		Return Min(Max(minValue, data.GetFloat(key, defaultValue)), maxValue)
	End Function
End Type
