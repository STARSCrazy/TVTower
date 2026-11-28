Type TAudienceTest Extends TTest
	Function CrBoth:TAudience(children:Float, teenagers:Float, houseWives:Float, employees:Float, unemployed:Float, managers:Float, pensioners:Float)
		Return TTestKit.CrAudienceBoth(children, teenagers, houseWives, employees, unemployed, managers, pensioners)
	End Function

	Method SetByGender() { test }
		Local audience:TAudience = CrBoth(100, 200, 300, 400, 500, 600, 700)

		assertEqualsI(0, audience.Id)
		assertEqualsF(100, audience.GetGenderValue(TVTTargetGroup.Children, TVTPersonGender.FEMALE))
		assertEqualsF(100, audience.GetGenderValue(TVTTargetGroup.Children, TVTPersonGender.MALE))
		assertEqualsF(700, audience.GetGenderValue(TVTTargetGroup.Pensioners, TVTPersonGender.FEMALE))
		assertEqualsF(700, audience.GetGenderValue(TVTTargetGroup.Pensioners, TVTPersonGender.MALE))
		'women/men are the sum of all target groups of that gender
		assertEqualsF(2800, audience.GetGenderValue(TVTTargetGroup.Women, TVTPersonGender.FEMALE))
		assertEqualsF(2800, audience.GetGenderValue(TVTTargetGroup.Men, TVTPersonGender.MALE))

		'only female
		audience = New TAudience.Set(TVTPersonGender.FEMALE, 100, 200, 300, 400, 500, 600, 700)
		assertEqualsF(2800, audience.GetGenderSum(TVTPersonGender.FEMALE))
		assertEqualsF(0, audience.GetGenderSum(TVTPersonGender.MALE))
	End Method

	Method SetByGenderValues() { test }
		Local audience:TAudience = New TAudience.Set(1, 2)
		assertEqualsF(7, audience.GetGenderSum(TVTPersonGender.MALE))
		assertEqualsF(14, audience.GetGenderSum(TVTPersonGender.FEMALE))
		assertEqualsF(21, audience.GetTotalSum())
	End Method

	Method SetWithBreakdown() { test }
		Local audience:TAudience = New TAudience.Set(1000, AudienceManager.GetTargetGroupBreakdown())
		TestAssert.assertAudienceTotals([Float(90), 100, 120, 405, 45, 30, 210, 506, 494], audience)
	End Method

	Method SetValue() { test }
		Local audience:TAudience = TTestKit.CrAudienceValue(10.5)
		assertEqualsAud(CrBoth(10.5, 10.5, 10.5, 10.5, 10.5, 10.5, 10.5), audience)
	End Method

	Method Copy() { test }
		Local audience:TAudience = CrBoth(100, 200, 300, 400, 500, 600, 700)
		audience.Id = 3

		Local locCopy:TAudience = audience.Copy()

		assertNotSame(audience, locCopy)
		assertEqualsAud(audience, locCopy)
	End Method

	Method SetFromAudience() { test }
		Local audience:TAudience = CrBoth(100, 200, 300, 400, 500, 600, 700)
		audience.Id = 3

		Local locCopy:TAudience = New TAudience
		locCopy.Set(audience)

		'the id is not copied
		assertEqualsI(0, locCopy.Id)
		locCopy.Id = 3

		assertNotSame(audience, locCopy)
		assertEqualsAud(audience, locCopy)
	End Method

	Method GetAverage() { test }
		Local audience:TAudience = TTestKit.CrAudienceValue(11.5)
		assertEqualsF(11.5, audience.GetTotalAverage(), 0.0001)
		assertEqualsF(11.5, audience.GetGenderAverage(TVTPersonGender.FEMALE), 0.0001)
		assertEqualsF(11.5, audience.GetGenderAverage(TVTPersonGender.MALE), 0.0001)
	End Method

	'TODO(classic-mode): outdated, see commit
	'TAudience does not store women/men as separate values anymore (they
	'are derived from the female/male parts), so there is nothing left to
	'calculate or "fix" for the old CalcGenderBreakdown() and
	'FixGenderCount() tests

	Method CutMinimum() { test }
		Local audience:TAudience = CrBoth(100, 200, 300, 400, 500, 600, 700)
		audience.CutMinimum(480)
		assertEqualsAud(CrBoth(480, 480, 480, 480, 500, 600, 700), audience)
	End Method

	Method CutMaximum() { test }
		Local audience:TAudience = CrBoth(100, 200, 300, 400, 500, 600, 700)
		audience.CutMaximum(480)
		assertEqualsAud(CrBoth(100, 200, 300, 400, 480, 480, 480), audience)
	End Method

	Method GetTotalValue() { test }
		'split evenly: totals are the given values
		Local audience:TAudience = TTestKit.CrAudience(100, 200, 300, 400, 500, 600, 700)

		'targetGroup "0" returns the sum
		assertEqualsF(2800, audience.GetTotalValue(0))
		assertEqualsF(100, audience.GetTotalValue(TVTTargetGroup.Children))
		assertEqualsF(200, audience.GetTotalValue(TVTTargetGroup.Teenagers))
		assertEqualsF(300, audience.GetTotalValue(TVTTargetGroup.HouseWives))
		assertEqualsF(400, audience.GetTotalValue(TVTTargetGroup.Employees))
		assertEqualsF(500, audience.GetTotalValue(TVTTargetGroup.Unemployed))
		assertEqualsF(600, audience.GetTotalValue(TVTTargetGroup.Managers))
		assertEqualsF(700, audience.GetTotalValue(TVTTargetGroup.Pensioners))
		assertEqualsF(1400, audience.GetTotalValue(TVTTargetGroup.Women))
		assertEqualsF(1400, audience.GetTotalValue(TVTTargetGroup.Men))
	End Method

	Method SetTotalValue() { test }
		Local audience:TAudience = New TAudience

		audience.SetTotalValue(TVTTargetGroup.Children, 100)
		assertEqualsF(100, audience.GetTotalValue(TVTTargetGroup.Children))
		assertEqualsF(50, audience.GetGenderValue(TVTTargetGroup.Children, TVTPersonGender.FEMALE))
		assertEqualsF(50, audience.GetGenderValue(TVTTargetGroup.Children, TVTPersonGender.MALE))

		audience.SetTotalValue(TVTTargetGroup.Teenagers, 100, 0.25)
		assertEqualsF(25, audience.GetGenderValue(TVTTargetGroup.Teenagers, TVTPersonGender.FEMALE))
		assertEqualsF(75, audience.GetGenderValue(TVTTargetGroup.Teenagers, TVTPersonGender.MALE))

		audience.SetGenderValue(TVTTargetGroup.Teenagers, 10, TVTPersonGender.MALE)
		assertEqualsF(25, audience.GetGenderValue(TVTTargetGroup.Teenagers, TVTPersonGender.FEMALE))
		assertEqualsF(10, audience.GetGenderValue(TVTTargetGroup.Teenagers, TVTPersonGender.MALE))
	End Method

	Method GetSum() { test }
		Local audience:TAudience = CrBoth(100, 200, 300, 400, 500, 600, 700)
		assertEqualsF(5600, audience.GetTotalSum())
		assertEqualsF(2800, audience.GetGenderSum(TVTPersonGender.FEMALE))
	End Method

	Method MathFloat() { test }
		Local audience:TAudience = CrBoth(100, 200, 300, 400, 500, 600, 700)
		audience.Add(50)
		assertEqualsAud(CrBoth(150, 250, 350, 450, 550, 650, 750), audience)
		audience.Subtract(50)
		assertEqualsAud(CrBoth(100, 200, 300, 400, 500, 600, 700), audience)
		audience.Multiply(2)
		assertEqualsAud(CrBoth(200, 400, 600, 800, 1000, 1200, 1400), audience)
		audience.Divide(2)
		assertEqualsAud(CrBoth(100, 200, 300, 400, 500, 600, 700), audience)
	End Method

	Method MathAudience() { test }
		Local audience:TAudience = CrBoth(100, 200, 300, 400, 500, 600, 700)
		audience.Add(CrBoth(1, 2, 3, 4, 5, 6, 7))
		assertEqualsAud(CrBoth(101, 202, 303, 404, 505, 606, 707), audience)
		audience.Subtract(CrBoth(1, 2, 3, 4, 5, 6, 7))
		assertEqualsAud(CrBoth(100, 200, 300, 400, 500, 600, 700), audience)
		audience.Multiply(CrBoth(0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7))
		assertEqualsAud(CrBoth(10, 40, 90, 160, 250, 360, 490), audience)
		audience.Divide(CrBoth(0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7))
		assertEqualsAud(CrBoth(100, 200, 300, 400, 500, 600, 700), audience)
	End Method

	Method Round() { test }
		Local audience:TAudience = CrBoth(1.34, 2.4999, 2.50000000, 0, 0.444, 0.494949494, 1)
		audience.Round()
		Local expectedAudience:TAudience = CrBoth(1, 2, 3, 0, 0, 0, 1)

		assertEqualsAud(expectedAudience, audience)
	End Method

	Method ToNumberSortMap() { test }
		Local audience:TAudience = TTestKit.CrAudience(100, 200, 300, 400, 500, 600, 700)
		local aList:TNumberSortMap = audience.ToNumberSortMap()

		'out of range access only throws an exception in debug builds
		'(release builds crash with a null pointer access)
		?Debug
		'Falsch-Angaben
		Try
			aList.NumberAtIndex(-1)
			fail("No Exception")
		Catch ex:TBlitzException 'Alles gut
			assertEquals("List index out of range", ex.ToString())
		Catch ex:Object 'falsche excpetion
			fail("Wrong Exception: " + ex.ToString())
		End Try

		'Falsch-Angaben
		Try
			aList.NumberAtIndex(10)
			fail("No Exception")
		Catch ex:TBlitzException 'Alles gut
			assertEquals("List index out of range", ex.ToString())
		Catch ex:Object 'falsche excpetion
			fail("Wrong Exception: " + ex.ToString())
		End Try

		?

		assertEqualsI(7, aList.Content.Count())
		assertEqualsF(100, aList.NumberAtIndex(0))
		assertEqualsF(200, aList.NumberAtIndex(1))
		assertEqualsF(300, aList.NumberAtIndex(2))
		assertEqualsF(400, aList.NumberAtIndex(3))
		assertEqualsF(500, aList.NumberAtIndex(4))
		assertEqualsF(600, aList.NumberAtIndex(5))
		assertEqualsF(700, aList.NumberAtIndex(6))

		'TODO(classic-mode): outdated, see commit
		'ToNumberSortMap() has no "include women/men" parameter anymore,
		'so the old 9-entry variant cannot be tested
	End Method

	Method InnerSort() { test }
		Local audience1:TAudience = TTestKit.CrAudience(100, 200, 300, 400, 500, 600, 700)
		Local audience2:TAudience = TTestKit.CrAudience(99, 199, 299, 399, 499, 599, 699)
		Local audience3:TAudience = TTestKit.CrAudience(101, 201, 301, 401, 501, 601, 701)

		Local tempList:TList = CreateList()
		tempList.AddLast(audience1)
		tempList.AddLast(audience2)
		tempList.AddLast(audience3)
		SortList(tempList,False,TAudience.ChildrenSort)

		assertEqualsI(0, TAudience.InnerSort(1, audience1, audience1))
		assertTrue(0 < TAudience.InnerSort(1, audience1, audience2))
		assertTrue(0 > TAudience.InnerSort(1, audience1, audience3))

		assertEqualsF(101, TAudience(tempList.ValueAtIndex(0)).GetTotalValue(TVTTargetGroup.Children))
		assertEqualsF(100, TAudience(tempList.ValueAtIndex(1)).GetTotalValue(TVTTargetGroup.Children))
		assertEqualsF(99, TAudience(tempList.ValueAtIndex(2)).GetTotalValue(TVTTargetGroup.Children))
	End Method

	Method assertEqualsAud(expected:TAudience, actual:TAudience, message:String = Null)
		TestAssert.assertEqualsAud(expected, actual, message)
	End Method

	Method assertEqualsExceptions(expected:TBlitzException, actual:TBlitzException, message:String = Null)
		TestAssert.assertEqualsExceptions(expected, actual, message)
	End Method
End Type
