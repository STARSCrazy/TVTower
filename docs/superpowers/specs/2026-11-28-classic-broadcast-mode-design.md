# Classic-Sendemodus (MadTV-Sendezeiten) – Design

Stand: 2026-11-28 · Zweig: `feature/classic-broadcast-mode` · Fork `STARSCrazy/TVTower`

Dies ist Projekt 1 von 3 (Sendezeit-Modus → KI → Bugs). KI-Stärke und Bugfixes sind eigene Projekte.

## Absicht

TVTower kennt nur den 24-Stunden-Sendetag. Manuel will zusätzlich den Tagesablauf des Originals
MadTV (1991) spielen können: kurzer Arbeitstag am Abend, Sendeschluss, Feierabend, nächster Tag.
Die Wahl erfolgt beim Spielstart als Option „24 Stunden" oder „Klassisch". Ziel ist auch, das
Feature als Pull-Request ins Original (`TVTower/TVTower`) anbieten zu können. Darum: wenig
Eingriff, nichts Bestehendes kaputt machen, 24h-Modus verhält sich exakt wie vorher.

## Vorbild: so lief es in MadTV

Aus der Analyse von `MTV.EXE` mit decovery (Arbeitsordner `D:\AIPC\madtv-decovery`):

- Spieluhr zählt Sekunden ab **17:00**; Stunde = 17 + Sekunden/3600 (über Mitternacht weiter).
- Bei 28.800 s (= **01:00**) ist Sendeschluss. Alle Figuren verlassen ihre Räume, Tagesabschluss,
  Uhr wieder auf **17:00** am nächsten Tag. Es gibt keinen Vormittag.
- Gesendet wird sehr wahrscheinlich ab 18:00 (Slot-Index = Stunde − 17; Werbung/Nachrichten nur
  bei Index > 0). 17–18 Uhr ist Vorbereitung. Nicht live geprüft.
- Text im Spiel: „Um 1 Uhr ist Sendeschluss!"

## Ziele

1. Neue Spielregel „Sendemodus": `24h` (Standard) oder `Klassisch`.
2. Klassisch: Arbeitstag 17:00–01:00, Sendungen 18:00–01:00 (Slots 18–23 und 0 = 7 Stunden).
3. Um 01:00: alle Figuren laufen sichtbar aus dem Haus, Feierabend-Bildschirm, die Nacht läuft im Hintergrund
   durch, um 17:00 kommen alle herein und gehen zuerst zu ihrem Chef.
4. Stunden außerhalb des Fensters sind saubere **Sendepause**: keine Strafe, kein Imageverlust,
   kein Ärger mit dem Chef, kein „Sendeausfall" in der Statistik.
5. Der Programmplaner zeigt die Pause-Stunden gesperrt; man kann dort nichts planen.
6. Zeiten sind Daten (Arbeitsbeginn, Sendebeginn, Sendeschluss), nicht fest verdrahtet.
   Später sollen andere Fenster (z. B. bis 02:00) ohne Umbau möglich sein.
7. Die vorhandene KI spielt im Klassik-Modus ohne Fehler mit (nicht unbedingt gut).

## Nicht-Ziele

- KI stark machen (Projekt 2).
- Weitere Fenster im Menü anbieten (bis 02:00 o. ä.). Nur das Datenmodell muss es erlauben.
- Abrechnung auf 01:00 verschieben. Sie bleibt um Mitternacht (`Game_OnDay`). Spätere Idee.
- Missionen im Klassik-Modus. Missionen erzwingen 24h.
- Netzwerkspiel voll ausbauen (ist im Original selbst unfertig). Die Regel wird übertragen,
  mehr nicht garantiert.
- Neue Grafiken, außer einem einfachen Testbild/Sendepause-Hinweis aus vorhandenem Material.

## Anti-Ziele (wäre ein Fehlschlag, auch wenn es „läuft")

- Der 24h-Modus verhält sich anders als vorher.
- Alte Spielstände laden nicht oder landen im Klassik-Modus.
- Spieler bekommen jeden Morgen Strafen/Imageverlust/Chef-Ärger für die Nachtstunden.
- Der Nachtsprung friert das Spiel spürbar ein oder verliert Ereignisse (Produktionen, Lieferungen,
  Nachrichten).

## Gewählter Weg und Alternativen

**Gewählt: Weg A – Nachtsprung auf normaler 24h-Uhr.** Die Weltuhr bleibt unverändert. Der
Klassik-Modus sperrt Slots außerhalb des Fensters und spult um 01:00 bis 17:00 vor.

Verworfen:
- **Weg B – Spieltag wirklich auf 8 Stunden verkürzen.** Fast alle Systeme rechnen mit
  Stunden 0–23 (`day*24+hour`, ~21× `Mod 24`, ~70 Stundenschwellen in Lua). Sehr viel Arbeit,
  viele neue Fehler, für das Original kaum annehmbar.
- **Echter Zeitsprung ohne Minutenschleife** (`_timeGone` und `lastTimeMinuteGone` zugleich
  setzen). Schnell, aber minutengenaue Ereignisse würden übersprungen: Chef 03:00/16:00,
  Nachrichten-Aufräumen 03:00, Nachfüll-Countdowns der Händler, Produktionsende um xx:05.
  Zu viel Folgeschaden.

**Gewählt für die Nacht: Schnelldurchlauf hinter dem Feierabend-Bildschirm.** Die bestehende
Minutenschleife in `TGame.Update` (`game.game.bmx:2304-2357`) läuft mit hohem Zeitfaktor weiter
(Mechanik wie `__SwitchFastForward`, `main.bmx:1436`), Eingaben sind gesperrt, der Bildschirm
zeigt „Sendeschluss – Feierabend". So feuern alle Ereignisse wie gewohnt. Zielzeit: einige
Sekunden. Der genaue Faktor ist Sache des Builders (siehe unten).

## Entscheidungen im Detail

### Regel und Menü
- Neue Felder in `TGameRules` (`game.gamerules.bmx`), in `Reset()` auf 24h-Werte:
  `broadcastMode:Int` (0 = 24h, 1 = Klassisch), `workdayStartHour = 17`,
  `broadcastStartHour = 18`, `broadcastEndHour = 1` (Ende exklusiv: letzter Slot ist 0 Uhr).
  Eine Hilfsfunktion (z. B. `IsBroadcastHour(hour)`, `IsClassicMode()`) kapselt die Prüfung;
  nirgends sonst werden die Zahlen verglichen.
- `TGameRules` wird schon per Reflection gespeichert (`main.bmx:2036/2271/2333`) und ist in Lua
  als `TVT.Rules` sichtbar. Alte Spielstände ohne Feld bekommen den `Reset()`-Wert → 24h.
- Menü: die vorhandene, deaktivierte Checkbox `gui24HoursDay` (`game.screen.menu.bmx:99-101`,
  Text `24_HOURS_GAMEDAY`) wird aktiviert. Angehakt = 24h, nicht angehakt = Klassisch.
  Bei Missionen bleibt sie versteckt und 24h erzwungen.
- Netzwerk: die Regel kommt in die `NET_GAMESETTINGS`-Nachricht
  (`game.network.networkhelper.bmx:52-85`).
- Optionaler DEV.xml-Schlüssel über `AssignFromData` für Tests (Builder entscheidet).

### Spielstart
- Klassisch: Neues Spiel startet an Tag 1 um 17:00 statt 00:00. Die Spielerfiguren kommen
  von außen herein und gehen zum eigenen Chef (heute laufen sie zur Nachrichtenraum-Tür,
  `game.game.bmx:843-859`), siehe „Feierabend um 01:00", Schritt 4–5. Das Startprogramm
  (`game.game.bmx:1081-1129`) landet im ersten Sende-Slot (18:00).

### Programmplaner im Klassik-Modus (Entscheidung Manuel)
- Eine Planer-Seite = **ein Sendeabend**: 18–23 Uhr von Tag D plus 0 Uhr von Tag D+1, alles
  in der linken Spalte. Intern bleibt der Plan nach `day*24+hour` geschlüsselt; nur die Ansicht
  bildet „Abend D" auf diese 7 Slots ab. Blättern geht abendweise.
- Die rechte Spalte (heute 12–23 Uhr) wird frei für eine nützliche Übersicht. Vorschlag (Claudes
  Entscheidung, änderbar): Werbeverträge des Abends mit offenen Spots und Frist, weil die Fristen
  im Klassik-Modus enger sind. Inhalt kann später getauscht werden.
- Die Hinweistexte Nacht/Primetime (`game.screen.programmeplanner.bmx:2084-2096`) passen sich an.
- KI-Planung (`TaskSchedule.lua`) plant ebenfalls je Abend (18–0), nicht je Kalendertag.

### Angebot ohne Sendemöglichkeit aussortieren (Entscheidung Manuel)
- Im Klassik-Modus bieten Händler, Drehbuchagentur und Archiv-Neuzugänge keine Lizenzen/Drehbücher
  an, deren `broadcast_time_slot` sich nicht mit dem Fenster überschneidet (z. B. 5–11, 6–10,
  11–17). Teilweise Überschneidung bleibt erlaubt.
- Live-Sport mit Anstoß außerhalb des Fensters (heute 14/15/16 Uhr) wird im Klassik-Modus nicht
  als Live-Lizenz angeboten. Die Spiele selbst finden weiter statt (Nachrichten, Tabellen).
- Datenbank-Dateien bleiben unverändert; es wird beim Anbieten gefiltert.

### Sendepause (Stunden außerhalb des Fensters)
- Sperre an zentraler Stelle, damit Mensch und KI gleich behandelt werden:
  `TPlayerProgrammePlan.IsUseableTimeSlot` / `IsModifiableSlot` / `ObjectPlaceable`
  (`game.player.programmeplan.bmx:480-1005`).
- Mehrteilige Sendungen dürfen nicht über den Sendeschluss hinausragen (heute prüft
  `ObjectPlaceable` nur die Startstunde). Ein 2-Stunden-Film ist um 0:00 also nicht planbar.
- In `GameEvents.OnMinute` (`main.bmx:6922-7054`) werden für Pause-Stunden übersprungen:
  Einloggen der Sendung, Zuschauerberechnung, Nachrichtensendung, Imageänderung,
  `Broadcast_common_*`-Ereignisse mit leerem Material (zählt der Chef als Ausfall),
  Werbe-Prüfung. Statistik bekommt keinen Ausfall-Eintrag.
- Die Störungskette (`CalculateMalfunction`, `game.broadcast.base.bmx:687`) startet um 18:00
  frisch, ohne Malus aus der Nacht.
- Ingame-Anzeige: Statt Ausfallbild ein Sendepause-Hinweis (`game.ingameinterface.bmx:512/878`).

### Feierabend um 01:00
Ablauf wie im Original, mit sichtbarer Animation (Ergänzung Manuel):

1. **01:00 Sendeschluss.** Eingaben gesperrt. Alle Räume werden sauber verlassen
   (`AbortScreenActions`, `LeaveRoom(True)`). Offene Dialoge, gezogene Objekte und
   Koffer-Aktionen werden abgebrochen wie beim erzwungenen Verlassen.
2. **Rauslaufen.** Alle Spielerfiguren laufen sichtbar aus dem Gebäude (Fahrstuhl/Flur zum
   Ausgang, wie entlassene Spieler heute: `game.game.bmx:488-525`). Die Uhr steht dabei still,
   damit nichts gesendet wird und keine Zeit verloren geht. Hängt eine Figur fest
   (Fahrstuhl, Weg blockiert), wird sie nach einer Zeitgrenze ausgeblendet.
3. **Nacht.** Feierabend-Bildschirm, Schnelldurchlauf bis 17:00. NPCs (Hausmeister, Boten,
   Terroristen, Gerichtsvollzieher) laufen normal weiter; ihre Aufträge dürfen nicht verloren
   gehen. Die Mitternachts-Abrechnung passiert dabei wie gewohnt.
4. **17:00 Arbeitsbeginn.** Alle Spielerfiguren kommen sichtbar zur Tür herein und gehen
   **zuerst zu ihrem eigenen Chef**. Die Uhr steht still, bis die Figur angekommen ist.
5. **Gespräch beim Chef.** Beim menschlichen Spieler öffnet sich der Chef-Raum mit seinem
   Tagesgespräch (Lob/Tadel zum Vorabend, Störungen, Hinweise). Erst danach ist der Spieler frei.
   Die Uhr läuft ab dem Moment, in dem das Gespräch startet. KI-Figuren gehen ebenso zum Chef;
   die KI bekommt danach das Ereignis „Arbeitstag beginnt".
6. Das Spiel läuft mit der vorher eingestellten Geschwindigkeit weiter.

Spielstart im Klassik-Modus folgt demselben Ablauf ab Schritt 4 (hereinkommen, zum Chef).

Ob die Uhr in Schritt 2 und 4 wirklich anhält oder nur sehr langsam läuft, entscheidet der
Builder; wichtig ist, dass um 01:00 nichts mehr und vor 18:00 noch nichts gesendet wird.

### Dinge, die heute in die Nacht fallen
- **Betty** ist nur 09–16 Uhr offen (`game.roomhandler.betty.bmx:98-104`). Klassisch: während des
  ganzen Arbeitstags offen.
- **Chef** ruft um 16:00 wegen Störungen (`game.player.boss.bmx:639`) und setzt die gezählten
  Störungen um 03:00 zurück (`:631`). Klassisch: Prüfung um 17:00 (Arbeitsbeginn), Zurücksetzen
  direkt **nach** dieser Prüfung, nicht um 03:00. Sonst würde der Schnelldurchlauf die Störungen
  des Vorabends löschen und der Chef nie reagieren.
- **Speichern:** Während des Feierabends ist Speichern gesperrt (Schnellspeichern und
  Autosave). Ein fälliger Autosave wird um 17:00 nachgeholt. So muss kein Nachtzustand im
  Spielstand landen.
- Weitere Stunden-Regeln, die nur außerhalb des Fensters greifen (z. B. FSK-18-Verbot 06–21,
  Erotik-Malus 05–20), bleiben unverändert. Sie sind im Fenster schlicht teilweise wirksam.

### KI (nur Mitspielen, nicht Stärke)
- KI liest das Fenster aus `TVT.Rules` bzw. nutzt `of_IsModifyableProgrammePlanSlot`.
- `TaskSchedule.lua`: gesperrte Slots nicht als Ausfall zählen, nur Fenster-Stunden planen.
- Erledigungen mit festen Uhrzeiten (`hour > 17`, `< 8` usw. in den Task-Dateien) dürfen im
  Klassik-Modus nicht dauerhaft unerreichbar werden. Wo nötig auf „im Arbeitstag" umstellen.
- Erzwungenes Verlassen um 01:00 darf die KI nicht in einen kaputten Zustand bringen
  (laufende Task wird abgebrochen, Neustart um 17:00).
- Während der Nacht handelt die KI nicht: keine Tasks, keine Figurbewegung (auf Engine-Seite
  gesperrt). Um 17:00 bekommt sie ein neues Ereignis „Arbeitstag beginnt" und startet ihre
  Tagesplanung dort, weil `OnDayBegins` um Mitternacht mitten in der Nacht liegt.

### Balancing (erste Runde)
- Werbeverträge: `daysToFinish` und Spotzahl stammen aus `database_ads.xml` (meist 2–4 Tage,
  2–4 Spots, bis 7). Mit 7 statt 24 Slots werden Fristen enger. Für Klassisch eine globale
  Anpassung über Regel-Faktoren (z. B. mehr Tage oder weniger Spots), nicht die Datenbank ändern.
- Nachtware (Call-in, Infomercials, Nachtfilme) wird im Klassik-Modus weniger gebraucht.
  Angebotsmengen der Händler ggf. per Faktor anpassen.
- Startwerte der Faktoren schätzt der Builder; danach Testspiele (KI gegen KI über mehrere
  Spieltage) und nachjustieren. Prüfgrößen: Kontostand nach 7/14 Tagen, Anteil erfüllter
  Werbeverträge, Zahl der Vertragsstrafen.

### Upstream-Fähigkeit
- Kleine, thematisch getrennte Commits (Regel+Menü, Sendepause, Feierabend, KI, Balancing).
- 24h-Modus darf in keinem Commit anders laufen.
- Code und Kommentare englisch, wie im Projekt üblich; Texte über die Sprachdateien
  (`res/lang/...`) in allen vorhandenen Sprachen (Englisch/Deutsch sorgfältig, andere mindestens
  englischer Platzhalter).

## Dem Builder überlassen
- Genauer Zeitfaktor und Ablauf des Schnelldurchlaufs (Ziel: wenige Sekunden, kein Einfrieren).
- Aussehen des Feierabend-Bildschirms und des Sendepause-Hinweises (schlicht, vorhandene Mittel).
- Genaue Gestaltung der Abend-Seite im Planer und der rechten Übersicht.
- Name und Form der Hilfsfunktionen, Platz der Klassik-Balancing-Faktoren.
- Wie getestet wird (Unit-Tests in `unittests/` wo sinnvoll, sonst Testspiele mit Log).

## Offene Ideen für später
- Abrechnung im Klassik-Modus auf 01:00 verschieben.
- Weitere Fenster im Menü (z. B. bis 02:00 für Nachtfilme).
