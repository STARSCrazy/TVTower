Type SequenceCalculationTest Extends TTest
	Method GetSequenceDefault() { test }	
	
		Local sequenceCalc:SSequenceCalculation = New SSequenceCalculation		
		sequenceCalc.PredecessorShareOnRise = TTestKit.CrAudienceValue(0.25).data
		sequenceCalc.PredecessorShareOnShrink = TTestKit.CrAudienceValue(0.5).data
		sequenceCalc.Successor = New TAudienceAttraction		
		sequenceCalc.Successor.BaseAttraction = TTestKit.CrAudienceValue(100)
		'sequenceCalc.Successor.Recalculate() 

		TestAssert.assertEqualsAud(TTestKit.CrAudienceValue(-25), New TAudience(sequenceCalc.GetSequenceDefault(New SAudience(1, 1), New SAudience(1, 1))))
		
		sequenceCalc.Successor.BaseAttraction = TTestKit.CrAudienceBoth(10, 20, 30, 40, 50, 60, 70)
		'sequenceCalc.Successor.CalculateFinalAttraction()
		TestAssert.assertEqualsAud(TTestKit.CrAudienceBoth(-2.5, -5, -7.5, -10, -12.5, -15, -17.5), New TAudience(sequenceCalc.GetSequenceDefault(New SAudience(1, 1), New SAudience(1, 1))))
		
		Local riseMod:TAudience = TTestKit.CrAudienceValue(1.3)
		Local shrinkMod:TAudience = TTestKit.CrAudienceValue(1.3)		
		Local expected:TAudience = TTestKit.CrAudienceBoth(-2, -4, -6, -8, -10, -12, -14)
		TestAssert.assertEqualsAud(expected, New TAudience(sequenceCalc.GetSequenceDefault(riseMod.data, shrinkMod.data)))	
		
		riseMod = TTestKit.CrAudienceValue(0.3)
		shrinkMod = TTestKit.CrAudienceValue(0.3)		
		
		'riseMod kann nicht kleiner als 0.8 sein. Wird gecutted.
		expected = TTestKit.CrAudienceBoth(-3.125, -6.25, -9.375, -12.5, -15.625, -18.75, -21.875)
		TestAssert.assertEqualsAud(expected, New TAudience(sequenceCalc.GetSequenceDefault(riseMod.data, shrinkMod.data)))
		
		
		
		
		sequenceCalc.Predecessor = New TAudienceAttraction
		sequenceCalc.Predecessor.FinalAttraction = TTestKit.CrAudienceValue(100)
		'sequenceCalc.Predecessor.CalculateFinalAttraction()
		sequenceCalc.Successor.BaseAttraction = TTestKit.CrAudienceValue(0)
		'sequenceCalc.Successor.CalculateFinalAttraction()		
		
		TestAssert.assertEqualsAud(TTestKit.CrAudienceValue(50), New TAudience(sequenceCalc.GetSequenceDefault(New SAudience(1, 1), New SAudience(1, 1))))
		
		sequenceCalc.Predecessor.FinalAttraction = TTestKit.CrAudienceBoth(10, 20, 30, 40, 50, 60, 70)
		'sequenceCalc.Predecessor.CalculateFinalAttraction()
		TestAssert.assertEqualsAud(TTestKit.CrAudienceBoth(5, 10, 15, 20, 25, 30, 35), New TAudience(sequenceCalc.GetSequenceDefault(New SAudience(1, 1), New SAudience(1, 1))))
		
		riseMod = TTestKit.CrAudienceValue(1.5) 'Maximum wird auf 1.3 reduziert
		shrinkMod = TTestKit.CrAudienceValue(1.5) 'Maximum wird auf 1.3 reduziert
		expected = TTestKit.CrAudienceBoth(6.25, 12.5, 18.75, 25, 31.25, 37.50, 43.75)
		TestAssert.assertEqualsAud(expected, New TAudience(sequenceCalc.GetSequenceDefault(riseMod.data, shrinkMod.data)))
		
		riseMod = TTestKit.CrAudienceValue(0.3)
		shrinkMod = TTestKit.CrAudienceValue(0.3)		
		expected = TTestKit.CrAudienceBoth(1.5, 3, 4.5, 6, 7.50000048, 9, 10.5)
		TestAssert.assertEqualsAud(expected, New TAudience(sequenceCalc.GetSequenceDefault(riseMod.data, shrinkMod.data)))
		
		riseMod = TTestKit.CrAudienceValue(0.1)
		shrinkMod = TTestKit.CrAudienceValue(0.1)
		expected = TTestKit.CrAudienceBoth(1.25, 2.5, 3.75, 5, 6.25, 7.50, 8.75)
		TestAssert.assertEqualsAud(expected, New TAudience(sequenceCalc.GetSequenceDefault(riseMod.data, shrinkMod.data)))
		
		riseMod = TTestKit.CrAudienceValue(2)
		shrinkMod = TTestKit.CrAudienceValue(2)
		expected = TTestKit.CrAudienceBoth(6.25, 12.5, 18.75, 25, 31.25, 37.50, 43.75)
		TestAssert.assertEqualsAud(expected, New TAudience(sequenceCalc.GetSequenceDefault(riseMod.data, shrinkMod.data)))	
	End Method

	Method CalcSequenceCase() { test }	
		Local sequenceCalc:SSequenceCalculation = New SSequenceCalculation			
		
		assertEqualsF(-12.50, sequenceCalc.CalcSequenceCase(50, 100, 1, 1, 0.25, 0.5), 0, "a")
		assertEqualsF(25, sequenceCalc.CalcSequenceCase(100, 50, 1, 1, 0.25, 0.5), 0, "b")
		
		assertEqualsF(-6.25, sequenceCalc.CalcSequenceCase(50, 100, 2, 1, 0.25, 0.5), 0, "c")
		assertEqualsF(25, sequenceCalc.CalcSequenceCase(100, 50, 2, 1, 0.25, 0.5), 0, "d")
		
		assertEqualsF(-12.5, sequenceCalc.CalcSequenceCase(50, 100, 1, 2, 0.25, 0.5), 0, "e")
		assertEqualsF(50, sequenceCalc.CalcSequenceCase(100, 50, 1, 2, 0.25, 0.5), 0, "f")
		
		assertEqualsF(-25, sequenceCalc.CalcSequenceCase(50, 100, 0.5, 0.5, 0.25, 0.5), 0, "g")
		assertEqualsF(12.5, sequenceCalc.CalcSequenceCase(100, 50, 0.5, 0.5, 0.25, 0.5), 0, "h")
		
		assertEqualsF(-8.33333302, sequenceCalc.CalcSequenceCase(50, 100, 1.5, 1.5, 0.25, 0.5), 0, "i")
		assertEqualsF(37.5000000, sequenceCalc.CalcSequenceCase(100, 50, 1.5, 1.5, 0.25, 0.5), 0, "j")	
	End Method
End Type