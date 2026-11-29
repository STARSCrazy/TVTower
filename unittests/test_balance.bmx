'Engine balance: multi-flag average, genre trend, trailers
Type BalanceTest Extends TTest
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


End Type
