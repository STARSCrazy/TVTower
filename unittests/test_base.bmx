Type TestAssert Extends TTest
	Const AUDIENCE_DELTA:Float = 0.00005

	'compares both gender parts (male and female) of both audiences
	Function assertEqualsAud(expected:TAudience, actual:TAudience, message:String = Null)
		assertEqualsI(expected.Id, actual.Id, message + " [-> Id]")
		assertEqualsAudBase(expected.data.audienceFemale, actual.data.audienceFemale, message + " [female]")
		assertEqualsAudBase(expected.data.audienceMale, actual.data.audienceMale, message + " [male]")
	End Function

	'compares the final attraction of an attraction object (the id of the
	'attraction depends on the player and is not compared)
	Function assertEqualsAud(expected:TAudience, actual:TAudienceAttraction, message:String = Null)
		If Not actual Or Not actual.FinalAttraction
			fail("Attraction or final attraction missing. " + message)
			Return
		EndIf
		assertEqualsAudBase(expected.data.audienceFemale, actual.FinalAttraction.data.audienceFemale, message + " [female]")
		assertEqualsAudBase(expected.data.audienceMale, actual.FinalAttraction.data.audienceMale, message + " [male]")
	End Function

	Function assertEqualsAudBase(expected:SAudienceBase, actual:SAudienceBase, message:String = Null)
		assertEqualsF(expected.Children, actual.Children, AUDIENCE_DELTA, message + " [-> Children]")
		assertEqualsF(expected.Teenagers, actual.Teenagers, AUDIENCE_DELTA, message + " [-> Teenagers]")
		assertEqualsF(expected.HouseWives, actual.HouseWives, AUDIENCE_DELTA, message + " [-> HouseWives]")
		assertEqualsF(expected.Employees, actual.Employees, AUDIENCE_DELTA, message + " [-> Employees]")
		assertEqualsF(expected.Unemployed, actual.Unemployed, AUDIENCE_DELTA, message + " [-> Unemployed]")
		assertEqualsF(expected.Managers, actual.Managers, AUDIENCE_DELTA, message + " [-> Managers]")
		assertEqualsF(expected.Pensioners, actual.Pensioners, AUDIENCE_DELTA, message + " [-> Pensioners]")
	End Function

	'compares the target group totals (male + female) of an audience with
	'the given values: children, teenagers, housewives, employees,
	'unemployed, managers, pensioners [, women, men]
	Function assertAudienceTotals(expected:Float[], actual:TAudience, message:String = Null)
		assertEqualsF(expected[0], actual.GetTotalValue(TVTTargetGroup.Children), AUDIENCE_DELTA, message + " [-> Children]")
		assertEqualsF(expected[1], actual.GetTotalValue(TVTTargetGroup.Teenagers), AUDIENCE_DELTA, message + " [-> Teenagers]")
		assertEqualsF(expected[2], actual.GetTotalValue(TVTTargetGroup.HouseWives), AUDIENCE_DELTA, message + " [-> HouseWives]")
		assertEqualsF(expected[3], actual.GetTotalValue(TVTTargetGroup.Employees), AUDIENCE_DELTA, message + " [-> Employees]")
		assertEqualsF(expected[4], actual.GetTotalValue(TVTTargetGroup.Unemployed), AUDIENCE_DELTA, message + " [-> Unemployed]")
		assertEqualsF(expected[5], actual.GetTotalValue(TVTTargetGroup.Managers), AUDIENCE_DELTA, message + " [-> Manager]")
		assertEqualsF(expected[6], actual.GetTotalValue(TVTTargetGroup.Pensioners), AUDIENCE_DELTA, message + " [-> Pensioners]")
		If expected.length >= 9
			assertEqualsF(expected[7], actual.GetGenderSum(TVTPersonGender.FEMALE), AUDIENCE_DELTA, message + " [-> Women]")
			assertEqualsF(expected[8], actual.GetGenderSum(TVTPersonGender.MALE), AUDIENCE_DELTA, message + " [-> Men]")
		EndIf
	End Function

	Function assertEqualsExceptions(expected:TBlitzException, actual:TBlitzException, message:String = Null)	
		assertEquals(TTypeId.ForObject(expected).Name(), TTypeId.ForObject(actual).Name(), message + " [-> Type]")
		assertEquals(expected.ToString(), actual.ToString(), message + " [-> Type]")
	End Function
End Type

Type TTestKit
	Function SetGame(debugMode:Int=False)
		If debugMode Then
			TLogger.setLogMode(LOG_ALL)
			TLogger.setPrintMode(LOG_ALL)
		Else
			TLogger.setLogMode(0)
			TLogger.setPrintMode(0)
		EndIf
		
		App = TApp.Create(30, -1, True, False) 'create with screen refreshrate and vsync
		'App.LoadResources("config/resources.xml")		
		
		GetGame()
	End Function
	
	Function RemoveGame()
		TGame._instance = null
		TGame._initDone = false
	End Function
	
	Function SetPlayer:TPlayer()
		Local player:TPlayer = new TPlayer
		player.playerID = 1
		player.Name = "Test"
		TPublicImage.Create(player.GetPlayerID())
		GetPlayerCollection().Set(1, player)
		Return player
	End Function

	'broadcasts change the image of all four channels
	Function SetPublicImages()
		For Local playerID:Int = 1 To 4
			If Not GetPublicImageCollection().Get(playerID) Then TPublicImage.Create(playerID)
		Next
	End Function
	
	Function CrProgrammeData:TProgrammeData(title:String = null, genre:Int = 0, fixQuality:Float = 1, year:Int = 1985)
		Local localizedTitle:TLocalizedString = new TLocalizedString.Set(title)
		Local data:TProgrammeData = New TProgrammeData
		data.title = localizedTitle
		data.description = localizedTitle
		data.productType = TVTProgrammeProductType.MOVIE
		data.review = Max(0, Min(1.0, fixQuality))
		data.speed = Max(0, Min(1.0, fixQuality))
		data.outcome = Max(0, Min(1.0, fixQuality))
		data.genre = Max(0, genre)
		data.blocks = 1
		data.country = "DE"
		data.releaseTime = GetWorldTime().GetTimeGoneForGameTime(year, 0, 0, 0)
		data.topicality = data.GetTopicality()
		GetProgrammeDataCollection().Add(data)
	
		Return data
	End Function
	
	Function CrProgrammeLicence:TProgrammeLicence(title:String = null, genre:Int = 0, licenceType:Int, fixQuality:Float = 1, year:Int = 1985)
		Local data:TProgrammeData = CrProgrammeData(title, genre, fixQuality, year)		
		Local licence:TProgrammeLicence = new TProgrammeLicence
		licence.SetData(data)
		licence.licenceType = licenceType
		Return licence
	End Function
	
	Function CrProgrammeSmall:TProgramme(title:String = null, genre:Int = 0, licenceType:Int = 8, fixQuality:Float = 1, year:Int = 1985)
		Local licence:TProgrammeLicence = CrProgrammeLicence(title, genre, licenceType, fixQuality, year)		
		licence.data.genreDefinitionCache = CrMovieGenreDefinition()
		Return TProgramme.Create(licence)
	End Function	
	
	Function CrProgramme:TProgramme(title:String = null, genre:Int = 0, licenceType:Int, fixQuality:Float = 1, genreDef:TMovieGenreDefinition = Null)
		Local licence:TProgrammeLicence = CrProgrammeLicence(title, genre, licenceType, fixQuality)		
		If genreDef Then licence.data.genreDefinitionCache = genreDef
		Local programme:TProgramme = TProgramme.Create(licence)
		programme.owner = 1
		Return programme
	End Function
	
	Function CrMovieGenreDefinition:TMovieGenreDefinition(id:Int = 1, outcomeMod:Float = 0.5, reviewMod:Float = 0.3, speedMod:Float = 0.2 )
		Local definition:TMovieGenreDefinition = New TMovieGenreDefinition
		definition.referenceId = id
		definition.OutcomeMod = outcomeMod
		definition.ReviewMod = reviewMod
		definition.SpeedMod = speedMod
		definition._popularity = New TGenrePopularity
		definition.AudienceAttraction = TTestKit.CrAudienceValue(0.5)
		definition.TimeMods = definition.TimeMods[..24]
		For Local i:Int = 0 To 23
			definition.TimeMods[i] = 1.0
		Next
		Return definition
	End Function
	
	'every target group of both genders has the given value
	Function CrAudienceValue:TAudience(value:Float)
		Return New TAudience.Set(value, value)
	End Function

	'the same values for the female and the male part
	Function CrAudienceBoth:TAudience(children:Float, teenagers:Float, houseWives:Float, employees:Float, unemployed:Float, managers:Float, pensioners:Float)
		Return New TAudience.Set(-1, children, teenagers, houseWives, employees, unemployed, managers, pensioners)
	End Function

	'target group totals, split evenly between female and male
	Function CrAudience:TAudience(children:Float, teenagers:Float, houseWives:Float, employees:Float, unemployed:Float, managers:Float, pensioners:Float)
		Local audience:TAudience = New TAudience
		audience.SetTotalValue(TVTTargetGroup.Children, children)
		audience.SetTotalValue(TVTTargetGroup.Teenagers, teenagers)
		audience.SetTotalValue(TVTTargetGroup.HouseWives, houseWives)
		audience.SetTotalValue(TVTTargetGroup.Employees, employees)
		audience.SetTotalValue(TVTTargetGroup.Unemployed, unemployed)
		audience.SetTotalValue(TVTTargetGroup.Managers, managers)
		audience.SetTotalValue(TVTTargetGroup.Pensioners, pensioners)
		Return audience
	End Function

	Function CrAudienceMarketCalculation:TAudienceMarketCalculation(audience:Int, players:Int[])
		if not players or players.length = 0 then players = [1]
		Local market:TAudienceMarketCalculation = New TAudienceMarketCalculation
		market.maxAudience = New TAudience.Set(audience, AudienceManager.GetTargetGroupBreakdown())
		for local p:int = eachin players
			market.AddChannel(p)
		next		
		Return market
	End Function
EndType