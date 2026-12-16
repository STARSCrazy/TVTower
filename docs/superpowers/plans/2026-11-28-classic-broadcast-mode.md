# Classic-Sendemodus – Umsetzungsplan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Optionaler Spielmodus „Klassisch" wie MadTV 1991: Arbeitstag 17–01 Uhr, Sendungen 18–01 Uhr, Feierabend mit Animation, Nacht im Schnelldurchlauf, morgens zum Chef.

**Architecture:** Die 24h-Weltuhr bleibt unverändert. Neue Regelfelder in `TGameRules` beschreiben das Sendefenster; reine Hilfsmethoden dort entscheiden „ist Sendestunde?". Ein neuer Zustandsautomat `TClassicWorkday` steuert Feierabend → Nacht → Arbeitsbeginn. Bestehende Systeme fragen nur die Hilfsmethoden ab; im 24h-Modus liefern diese immer „wie bisher".

**Tech Stack:** BlitzMax NG (`D:\Dev-Tools\BlitzMax\bin\bmk.exe`), BRL.MaxUnit (`TVTowerTests.bmx`, `unittests/`), Lua-KI (`res/ai/DefaultAIPlayer`).

**Spec:** `docs/superpowers/specs/2026-11-28-classic-broadcast-mode-design.md` (vor jeder Task lesen).

## Global Constraints

- 24h-Modus verhält sich in jedem Commit exakt wie vorher. Bestehende Unit-Tests bleiben grün.
- Alte Spielstände laden im 24h-Modus (fehlende Felder = `Reset()`-Werte).
- Fenster als Daten: `workdayStartHour = 17`, `broadcastStartHour = 18`, `broadcastEndHour = 1` (exklusiv). Keine dieser Zahlen außerhalb von `TGameRules` vergleichen.
- Abrechnung bleibt um Mitternacht (`Game_OnDay`).
- Missionen erzwingen 24h.
- Datenbank-XML bleibt unverändert; Klassik-Anpassungen per Filter/Faktor.
- Code und Kommentare englisch, Projektstil (Tabs, `SuperStrict`, `{_exposeToLua}` wo Lua es braucht).
- Neue UI-Texte in `res/lang/` für alle vorhandenen Sprachen: de/en sorgfältig, übrige mit englischem Text.
- Kleine, thematisch getrennte Commits (für spätere Upstream-PRs). Commit-Ende:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
- Nicht anfassen: lokale Änderung `source/Dig/base.util.longintmap.c` und `build.log` (nicht committen).

## Build und Test

- Tests bauen: `cd D:\Entwicklung\Games\TVTower && D:\Dev-Tools\BlitzMax\bin\bmk.exe makeapp -r -t console -a TVTowerTests.bmx`
- Tests laufen: `.\TVTowerTests.exe` – erwartet: Zusammenfassung ohne Failures/Errors.
- Spiel bauen: `D:\Dev-Tools\BlitzMax\bin\bmk.exe makeapp -r -t gui -a TVTower.bmx`
- Neue Testdatei `unittests/test_classicmode.bmx` wird in `unittests/test_testsuite.bmx` per `Include` eingehängt (Task 1).
- Live-Checks: Spiel mit DEV.xml-Schlüssel `DEV_BROADCAST_MODE=1` starten (Task 1), Dev-Schnellvorlauf nutzen (`main.bmx:1436 __SwitchFastForward`).

## Review Focus

1. **Alter Spielstand** ohne neue Felder lädt → 24h-Modus, keine Sperren. Test in Task 1.
2. **Spieler steht um 01:00 im Fahrstuhl, in einem Dialog oder hält ein Objekt** → wird sauber abgebrochen, keine verlorenen Lizenzen. Test/Live-Check in Task 7.
3. **Spieler ändert Geschwindigkeit oder pausiert während der Nacht** → Nacht läuft trotzdem durch, danach alte Geschwindigkeit. Test in Task 7.
4. **Film mit 3 Blöcken ab 23 Uhr** → nicht platzierbar; 1 Block um 0 Uhr ja. Test in Task 3.
5. **Werbevertrag läuft genau in der Nacht ab** → Strafe wie gewohnt um Mitternacht, aber Frist wurde mit Klassik-Faktor vergeben. Test in Task 10.

---

### Task 0: Test-Build reparieren

Stand 2026-11-28: `TVTowerTests.bmx` kompiliert nicht (`Compile Error: Identifier 'Children' not found.` in `unittests/test_base.bmx:4`). `TAudience` hat sich geändert, die Tests sind veraltet. Ohne lauffähige Tests gibt es kein Rot/Grün.

**Files:**
- Modify: `unittests/test_base.bmx`, ggf. weitere `unittests/*.bmx`, `unittests/test_testsuite.bmx`

- [ ] **Step 1:** Tests bauen, alle Compile-Fehler sammeln (Liste in den Commit-Text).
- [ ] **Step 2:** Veraltete Zugriffe an die aktuelle API anpassen (z. B. `TAudience`-Felder → aktuelle Getter in `source/game.broadcast.audience.bmx`). Erwartete Werte in Tests **nicht** ändern, nur Zugriffe.
- [ ] **Step 3:** Was sich mit vertretbarem Aufwand (≈ 1 Stunde) nicht reparieren lässt: Datei in `test_testsuite.bmx` auskommentieren mit Kommentar `'TODO(classic-mode): outdated, see commit`, nicht löschen.
- [ ] **Step 4:** Tests bauen und laufen; Ergebnis (grün/rot je Testklasse) im Commit-Text festhalten. Rote Alt-Tests sind Baseline, nicht Ziel dieses Plans.
- [ ] **Step 5: Commit** `test: make unit test build compile again` (eigener Commit, Upstream-Kandidat)

### Task 1: Regelfelder und Fenster-Logik

**Files:**
- Modify: `source/game.gamerules.bmx` (Felder, `Reset()` :107, `AssignFromData()` :127)
- Create: `unittests/test_classicmode.bmx`
- Modify: `unittests/test_testsuite.bmx`

**Interfaces:**
- Produces (alle in `TGameRules`, Lua-sichtbar):
  - `Const BROADCASTMODE_24H:Int = 0`, `Const BROADCASTMODE_CLASSIC:Int = 1`
  - `Field broadcastMode:Int = 0`, `Field workdayStartHour:Int = 17`, `Field broadcastStartHour:Int = 18`, `Field broadcastEndHour:Int = 1`
  - `Method IsClassicMode:Int()`
  - `Method IsBroadcastHour:Int(hour:Int)` – 24h: immer True; Klassik: Stunde im Fenster `[start, end)` mit Umbruch über Mitternacht.
  - `Method IsWorkdayHour:Int(hour:Int)` – 24h: immer True; Klassik: `[workdayStartHour, broadcastEndHour)`.
  - `Method GetEveningHours:Int[]()` – Klassik: `[18,19,20,21,22,23,0]`; 24h: `[0..23]`.
  - `Method GetEveningDay:Int(day:Int, hour:Int)` – Klassik: Stunde < `broadcastEndHour` gehört zum Abend `day-1`, sonst `day`; 24h: `day`.
  - `Method GetPlanDayAndHour(eveningDay:Int, eveningIndex:Int, day:Int Var, hour:Int Var)` – Umkehrung für Planer/KI.
  - DEV-Schlüssel: `DEV_BROADCAST_MODE` (Int).

- [ ] **Step 1: Baseline** – Tests bauen und laufen lassen (Befehle oben). Ergebnis mit der Baseline aus Task 0 vergleichen.
- [ ] **Step 2: Failing tests** in `unittests/test_classicmode.bmx`, `Type ClassicModeRulesTest Extends TTest`:
  - `TestDefaultIs24h`: nach `Reset()` → `IsClassicMode()=False`, `IsBroadcastHour(h)=True` für h=0..23.
  - `TestClassicBroadcastHours`: classic → True für 18..23 und 0; False für 1..17.
  - `TestClassicWorkdayHours`: True für 17..23 und 0; False für 1..16.
  - `TestEveningMapping`: `GetEveningDay(5,0)=4`, `GetEveningDay(5,18)=5`, `GetEveningDay(5,17)=5`; `GetPlanDayAndHour(4,6,…)` → day 5, hour 0; `GetPlanDayAndHour(4,0,…)` → day 4, hour 18.
  - `TestOldSaveDefaults`: Objekt mit `broadcastMode` per Reflection nicht gesetzt (frische Instanz + `Reset()`) → 24h.
  - `TestDevKey`: `AssignFromData` mit `DEV_BROADCAST_MODE=1` → classic.
  Include in `test_testsuite.bmx`.
- [ ] **Step 3:** Tests bauen/laufen → neue Tests FAIL (Methoden fehlen = Compile-Fehler gilt als rot).
- [ ] **Step 4:** Felder/Methoden implementieren; `Reset()` setzt die vier Felder auf die Standardwerte.
- [ ] **Step 5:** Tests → alle PASS.
- [ ] **Step 6: Commit** `feat(rules): broadcast window rules for optional classic mode`

### Task 2: Menü-Option, Missionen, Netzwerk, Texte

**Files:**
- Modify: `source/game.screen.menu.bmx:99-101` (Checkbox `gui24HoursDay` aktivieren), `:654`, `:677` (Missionen), `:736-748` (`onCheckCheckboxes`)
- Modify: `source/game.network.networkhelper.bmx:52-85` (`NET_GAMESETTINGS` senden/empfangen)
- Modify: `res/lang/gen_settings/genSettings_*.txt` (Tooltip/Text, falls nötig)

**Interfaces:**
- Consumes: `GameRules.broadcastMode`, Konstanten aus Task 1.

- [ ] **Step 1:** Checkbox aktiv, Standard angehakt (= 24h). Abhaken setzt `GameRules.broadcastMode = BROADCASTMODE_CLASSIC`, anhaken `BROADCASTMODE_24H`.
- [ ] **Step 2:** Bei Missionen: Checkbox bleibt versteckt und `broadcastMode = BROADCASTMODE_24H` wird beim Start erzwungen.
- [ ] **Step 3:** `NET_GAMESETTINGS` überträgt `broadcastMode` (Host schreibt, Client übernimmt).
- [ ] **Step 4:** Spiel bauen; Live-Check: Menü zeigt aktive Checkbox; Neustart mit abgehakter Box → Debug-Ausgabe/Log zeigt classic. Unit-Tests weiter grün.
- [ ] **Step 5: Commit** `feat(menu): enable 24h/classic broadcast mode option`

### Task 3: Planungsregeln (Sperre und Sendeschluss-Grenze)

**Files:**
- Modify: `source/game.player.programmeplan.bmx` – `IsModifiableSlot` (:480), `IsUseableTimeSlot` (:501), `ObjectPlaceable` (:984-1005)
- Test: `unittests/test_classicmode.bmx`

**Interfaces:**
- Consumes: `GameRules.IsBroadcastHour`.
- Produces: Slots außerhalb des Fensters sind für Mensch und KI (`TVT.of_IsModifyableProgrammePlanSlot`) nicht nutzbar.

- [ ] **Step 1: Failing tests** `Type ClassicModePlanTest Extends TTest` (Setup wie `BroadcastTest`: `TTestKit.SetGame()`, `SetPlayer()`):
  - `TestPauseSlotNotUseable`: classic → `IsUseableTimeSlot` für Stunde 3 False, für 20 True.
  - `TestMultiBlockMustEndByClose`: classic; Programm mit 3 Blöcken: Start 23 → nicht platzierbar; Start 22 → platzierbar (22,23,0). Programm mit 1 Block: Start 0 → platzierbar; Start 1 → nicht.
  - `TestAdSlotOutsideWindow`: Werbung um Stunde 10 nicht platzierbar.
  - `Test24hUnchanged`: 24h → Stunde 3 nutzbar, 3-Block-Film ab 23 platzierbar.
- [ ] **Step 2:** Tests → FAIL.
- [ ] **Step 3:** In den drei Methoden: jeder belegte Block muss `IsBroadcastHour` erfüllen (Start bis Start+Blöcke−1).
- [ ] **Step 4:** Tests → PASS (inkl. alter Tests).
- [ ] **Step 5: Commit** `feat(plan): block programme plan slots outside broadcast window`

### Task 4: Sendepause ohne Strafen

**Files:**
- Modify: `source/main.bmx` – `GameEvents.OnMinute` :6922-7054 (Einloggen/Zuschauer/Inform), X-Rated-Check :6944 bleibt
- Modify: `source/game.player.programmeplan.bmx` – `LogInCurrentBroadcast` :1802, `InformCurrentBroadcast` :1862-2060
- Modify: `source/game.broadcast.base.bmx` – Störungskette `CalculateMalfunction` :687
- Modify: `source/game.ingameinterface.bmx` :512, :878 (Sendepause-Hinweis)
- Test: `unittests/test_classicmode.bmx`

**Interfaces:**
- Consumes: `GameRules.IsBroadcastHour`.
- Produces: `Method IsBroadcastPauseHour:Int(hour:Int)` in `TPlayerProgrammePlan` (= `Not GameRules.IsBroadcastHour(hour)`), als einziger Gate-Punkt für OnMinute.

- [ ] **Step 1: Failing tests** `Type ClassicModePauseTest Extends TTest`:
  - `TestPauseHourNoOutageStatistic`: classic; `LogInCurrentBroadcast`/`InformCurrentBroadcast` für Stunde 3 mit leerem Plan → Tagesstatistik ohne Ausfall-Eintrag für Stunde 3; `GetPlayerBoss(1).registeredProgrammeMalfunctions = 0`.
  - `TestPauseHourNoNews`: Nachrichtensendung in Stunde 3 wird nicht eingeloggt.
  - `TestMalfunctionChainResetsAt18`: Ausfall um 00 Uhr (im Fenster) erzeugt Störung; Folge-Sendung um 18 Uhr hat keinen Malus aus der Nacht.
  - `Test24hOutageUnchanged`: 24h; leerer Slot um 3 → Ausfall wie bisher.
- [ ] **Step 2:** Tests → FAIL.
- [ ] **Step 3:** Gate in den genannten Stellen: in Pause-Stunden kein Einloggen, keine Zuschauer, kein `ChangeImageCauseOfBroadcast`, keine `Broadcast_common_*`-Events mit leerem Material, kein Statistik-Ausfall. Störungszähler beim Eintritt in `broadcastStartHour` zurücksetzen. Ingame-Anzeige: Pause-Text statt Ausfallbild (neuer Sprachschlüssel `BROADCAST_PAUSE`).
- [ ] **Step 4:** Tests → PASS.
- [ ] **Step 5: Commit** `feat(broadcast): clean broadcast pause outside window`

### Task 5: Programmplaner als Abend-Seite

**Files:**
- Modify: `source/game.screen.programmeplanner.bmx` (Schleifen :257, :271, :285, :454, :518, :1380, :1449, :2084; Tag-Blättern; Hinweistexte :2084-2096)
- Modify: `source/game.screen.programmeplanner.gui.bmx` (Spalten-Layout `i<12`, `SetItemLimit(24)` :690)

**Interfaces:**
- Consumes: `GameRules.GetEveningHours`, `GetEveningDay`, `GetPlanDayAndHour`.
- Produces: `Method GetDisplayedEveningDay:Int()` im Planer-Screen; Slotindex i (0..6) ↔ (day, hour) nur über `GetPlanDayAndHour`.

- [ ] **Step 1:** Klassik: linke Spalte zeigt 7 Slots (18…0) des Abends; Blättern springt abendweise; Planer öffnet auf dem aktuellen Abend (`GetEveningDay(heute, jetzt)`).
- [ ] **Step 2:** Rechte Spalte: Übersicht „Werbeverträge des Abends" – je Vertrag Name, gesendete/benötigte Spots, verbleibende Tage. Daten aus den Verträgen des Spielers (bestehende Getter in `game.programme.adcontract.bmx`). Sprachschlüssel `PLANNER_EVENING_CONTRACTS`.
- [ ] **Step 3:** 24h-Modus: Layout und Verhalten unverändert (Code-Pfad per `IsClassicMode()` trennen).
- [ ] **Step 4:** Spiel bauen. Live-Check classic: Film um 23 Uhr planen, dann 0-Uhr-Slot auf derselben Seite belegen; nächster Abend zeigt leere Slots; 24h-Planer sieht aus wie vorher (Screenshot vorher/nachher).
- [ ] **Step 5: Commit** `feat(planner): evening page with contract overview in classic mode`

### Task 6: Angebote ohne Sendemöglichkeit aussortieren

**Files:**
- Modify: `source/game.broadcastmaterialsource.base.bmx` (:325-350 `CanStartBroadcastAtTimeSlot`)
- Modify: Händler-Auswahl in `source/game.roomhandler.movieagency.bmx`, Drehbuchagentur `source/game.roomhandler.scriptagency.bmx`, Sport-Live-Lizenzen (Erzeugung in `game.newsagency.sports*.bmx` bzw. dort, wo Live-Lizenzen angeboten werden)
- Test: `unittests/test_classicmode.bmx`

**Interfaces:**
- Produces: `Method IsBroadcastableInWindow:Int()` in der Basis-Quelle: 24h immer True; Klassik True, wenn mindestens eine Fensterstunde erlaubt ist (Zeitslot-Grenzen und, bei Live, Startzeit im Fenster).

- [ ] **Step 1: Failing tests** `ClassicModeOfferTest`: Quelle mit Slot 6–10 → False; 22–2 → True; ohne Slot → True; Live-Sport Anstoß 15 Uhr → False, 19 Uhr → True; 24h → alle True.
- [ ] **Step 2:** Tests → FAIL.
- [ ] **Step 3:** Methode implementieren; Händler/Drehbuchagentur/Live-Sport-Angebot filtern damit (beim Befüllen der Angebotslisten).
- [ ] **Step 4:** Tests → PASS.
- [ ] **Step 5: Commit** `feat(offers): skip unbroadcastable offers in classic mode`

### Task 7: Arbeitstag-Zustandsautomat (Feierabend, Nacht, Speichersperre)

**Files:**
- Create: `source/game.classicworkday.bmx` (in `main.bmx` importieren)
- Modify: `source/game.game.bmx` – `TGame.Update` Minutenschleife :2304-2357 (Aufruf), Geschwindigkeit :114-140
- Modify: `source/main.bmx` – Quicksave F5 :975, Autosave :1538; Eingabesperre
- Modify: `source/game.gameeventkeys.bmx` – neue Keys
- Test: `unittests/test_classicmode.bmx`

**Interfaces:**
- Produces:
  - `Type TClassicWorkday` mit `Const STATE_WORKING=0, STATE_LEAVING=1, STATE_NIGHT=2, STATE_ARRIVING=3`; `Function GetInstance:TClassicWorkday()`
  - `Method Update()` – pro Frame, nur im Klassik-Modus aktiv.
  - `Method GetState:Int()`, `Method IsSavingAllowed:Int()` (nur WORKING), `Method IsInputLocked:Int()` (LEAVING, NIGHT), `Method IsClockHeld:Int()` (LEAVING, ARRIVING bis Gesprächsstart)
  - `Method OnAllFiguresLeft()`, `Method OnArrivalComplete()` – von Task 8 aufgerufen.
  - Events: `GameEventKeys.Game_OnWorkdayEnds`, `Game_OnWorkdayBegins`.
- Ablauf: Erreicht die Uhr `broadcastEndHour:00` → LEAVING (Uhr hält, Event WorkdayEnds) → `OnAllFiguresLeft()` → NIGHT (Feierabend-Bildschirm, gespeicherte Geschwindigkeit merken, Zeitfaktor hoch, Ziel ≤ 10 s Echtzeit) → Uhr erreicht `workdayStartHour:00` → Zeitfaktor zurück, ARRIVING (Uhr hält) → `OnArrivalComplete()` → WORKING, Event WorkdayBegins, fälliger Autosave nachholen.

- [ ] **Step 1: Failing tests** `ClassicWorkdayTest` (Uhr per `GetWorldTime().SetTimeGone`):
  - `TestEntersLeavingAt0100`, `TestNightAfterAllLeft`, `TestArrivingAt1700`, `TestWorkingAfterArrival`.
  - `TestSavingBlockedAtNight`: `IsSavingAllowed()` False in LEAVING/NIGHT/ARRIVING.
  - `TestSpeedRestoredAfterNight`: Geschwindigkeit vor 01:00 auf Preset 2; während NIGHT Spieler-Änderung ignoriert; nach ARRIVING wieder Preset 2.
  - `Test24hNeverLeavesWorking`: 24h → bleibt WORKING über 01:00.
- [ ] **Step 2:** Tests → FAIL.
- [ ] **Step 3:** Implementieren. Uhr halten über die bestehende Pausen-/Zeitfaktor-Mechanik in `TGame`, nicht durch Eingriff in `_timeGone`. Speichern/F5/Autosave fragen `IsSavingAllowed()`. Feierabend-Bildschirm schlicht (Overlay mit Text `WORKDAY_CLOSED` + Uhrzeit).
- [ ] **Step 4:** Tests → PASS.
- [ ] **Step 5: Commit** `feat(workday): classic workday state machine with night fast-forward`

### Task 8: Figuren-Animation, Chef-Gespräch, Betty, Spielstart

**Files:**
- Modify: `source/game.classicworkday.bmx` (Figurensteuerung)
- Modify: `source/game.figure.bmx` (:884-932 `LeaveRoom`, :1092-1105 `SendToOffscreen`), `source/game.building.elevator.bmx` (:303 `RemoveRouteOfPlayer`)
- Modify: `source/game.player.boss.bmx` :631-646
- Modify: `source/game.roomhandler.betty.bmx` :98-104
- Modify: `source/game.game.bmx` :843-859 (`PreparePlayerStep1`), Spielstart-Zeit (`SetStartYear`-Aufruf / Startstunde)

**Interfaces:**
- Consumes: `TClassicWorkday.OnAllFiguresLeft()`, `OnArrivalComplete()`, `GameRules.workdayStartHour`.

- [ ] **Step 1:** LEAVING: für jeden Spieler `AbortScreenActions` des aktuellen Raums, `LeaveRoom(True)`, Fahrstuhl verlassen + `RemoveRouteOfPlayer`, dann `SendToOffscreen(True)`. Wenn alle Spielerfiguren draußen sind (oder nach 20 s Echtzeit Zwangs-Ausblenden) → `OnAllFiguresLeft()`.
- [ ] **Step 2:** ARRIVING: Figuren kommen von offscreen herein, Ziel = Tür des eigenen Chef-Raums (`ForceChangeTarget`). Bei Ankunft betritt die Figur den Raum; beim menschlichen Spieler öffnet der Chef-Screen. Wenn alle Spieler im Chef-Raum sind → `OnArrivalComplete()` (Uhr läuft ab hier).
- [ ] **Step 3:** Chef: Klassik – Prüfung „Spieler soll kommen" bei `workdayStartHour:00` statt 16:00; Störungszähler direkt nach der Prüfung zurücksetzen statt 03:00. Der Chef hat immer ein Tagesgespräch, auch ohne Störungen (bestehende Begrüßungs-/Smalltalk-Texte nutzen). 24h unverändert.
- [ ] **Step 4:** Betty: Klassik – offen in allen `IsWorkdayHour`-Stunden.
- [ ] **Step 5:** Spielstart Klassik: Startzeit Tag 1, `workdayStartHour:00`; Ablauf wie ARRIVING. Startprogramm in Slot 18.
- [ ] **Step 6:** Live-Check (Spiel bauen, `DEV_BROADCAST_MODE=1`): neues Spiel → Figuren gehen zum Chef; per Dev-Schnellvorlauf bis 00:55 → um 01:00 laufen alle raus, auch eine Figur im Fahrstuhl und eine im Filmhändler-Dialog; Nacht ≤ 10 s; 17:00 alle zum Chef; Koffer-Inhalt danach vollständig. Ergebnis mit Screenshots/Log notieren.
- [ ] **Step 7:** Unit-Tests grün; **Commit** `feat(workday): leave/arrive animation, boss talk, betty hours in classic mode`

### Task 9: KI spielt mit

**Files:**
- Modify: `source/game.ai.bmx` (neues Event `TAIEvent.OnWorkdayBegins`, Lua-Aufruf `OnWorkdayBegins`; Engine sperrt KI-Figurbefehle wenn `TClassicWorkday.IsInputLocked()`)
- Modify: `source/main.bmx` :5690 (Event-Weitergabe analog `OnDayBegins`)
- Modify: `res/ai/DefaultAIPlayer/DefaultAIPlayer.lua` (:1014-1069 Zeit, Handler `OnWorkdayBegins`, Stats-Arrays :346-601)
- Modify: `res/ai/DefaultAIPlayer/TaskSchedule.lua` (:142-155 Horizont, :198/:1511/:1677/:2156 Stundenschleifen, :2185-2245 `JobProgrammeSchedule:Tick`)
- Modify: übrige Tasks mit festen Uhrzeiten (`TaskAdAgency`, `TaskNewsAgency`, `TaskMovieDistributor`, `TaskStationMap`, `TaskArchive`), nur wo Bedingungen im Klassik-Fenster nie wahr werden.

**Interfaces:**
- Consumes: `TVT.Rules.IsBroadcastHour(h)`, `TVT.Rules.IsClassicMode()`, `TVT.Rules.GetEveningHours()`.

- [ ] **Step 1:** Lua: Planung iteriert über `GetEveningHours()`; gesperrte Slots zählen nicht als Ausfall. Im 24h-Modus liefert das `0..23` → gleiches Verhalten.
- [ ] **Step 2:** Lua: `OnWorkdayBegins` startet die Tagesplanung (was heute `OnDayBegins` anstößt); im Klassik-Modus macht `OnDayBegins` nur noch Buchhaltung.
- [ ] **Step 3:** Uhrzeit-Bedingungen der Tasks: Klassik → „im Arbeitstag" statt fester Stunden, wo sie sonst nie greifen würden.
- [ ] **Step 4:** Testlauf: KI-gegen-KI (4 KI-Spieler, `DEV_BROADCAST_MODE=1`, Dev-KI-Geschwindigkeit) über 5 Spieltage. Erwartet: kein Lua-Fehler im Log (`logfiles/`), jede KI hat an jedem Abend ≥ 5 von 7 Slots belegt. Dasselbe 2 Tage im 24h-Modus: kein Lua-Fehler.
- [ ] **Step 5: Commit** `feat(ai): default AI supports classic broadcast window`

### Task 10: Balancing-Faktoren und Testspiele

**Files:**
- Modify: `source/game.gamerules.bmx` (Felder, `Reset()`)
- Modify: `source/game.programme.adcontract.bmx` :281, :1398-1410 (Frist), Spotzahl beim Vertragserstellen
- Modify: Händler-Angebotsmengen für Nachtware (Filter `TVTProgrammeDataFlag.PAID` / Infomercials) in `game.roomhandler.movieagency.bmx`, `game.roomhandler.adagency.bmx`
- Test: `unittests/test_classicmode.bmx`

**Interfaces:**
- Produces in `TGameRules`: `Field classicAdDaysToFinishMod:Float = 1.5`, `Field classicAdSpotCountMod:Float = 1.0`, `Field classicNightProgrammeOfferMod:Float = 0.5`. Nur im Klassik-Modus angewandt; Tage aufrunden, Spots mindestens 1.

- [ ] **Step 1: Failing tests** `ClassicModeBalanceTest`: Vertrag mit `daysToFinish=2` → classic 3, 24h 2; Spots 4 mit Mod 1.0 → 4; Mod 0.5 → 2; Mod 0.1 → 1. Vertrag, dessen Frist in der Nacht endet → Strafe um Mitternacht wie im 24h-Modus.
- [ ] **Step 2:** Tests → FAIL. **Step 3:** Implementieren. **Step 4:** Tests → PASS.
- [ ] **Step 5:** Testspiele KI-gegen-KI, 14 Spieltage classic. Messen und in `docs/superpowers/plans/2026-11-28-classic-balance-log.md` notieren: Kontostand je KI nach Tag 7 und 14, Anteil erfüllter Werbeverträge, Anzahl Vertragsstrafen. Ziel: erfüllte Verträge ≥ 70 %, keine KI dauerhaft im Minus durch Strafen. Faktoren in höchstens 3 Runden anpassen, jede Runde mit Messwerten im Log.
- [ ] **Step 6: Commit** `feat(balance): classic mode ad and offer modifiers`

### Task 11: Abschluss

- [ ] **Step 1:** Volle Tests grün; Spiel baut; 24h-Kurztest (1 Spieltag, Planer, Sendung, Chef 16 Uhr) unverändert.
- [ ] **Step 2:** Spec-Abschnitt „Offene Ideen" unverändert lassen; im Spec unter „Stand" den Zweig-Stand ergänzen.
- [ ] **Step 3:** Zweig nach Gitea/GitHub-Fork sichern erst nach Rückfrage bei Manuel (kein Push ohne Zustimmung).
