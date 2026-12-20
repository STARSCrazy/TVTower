# Stärkere KI – Messprotokoll

Jede Messrunde des Projekts „Stärkere KI" mit Zahlen. Werkzeug und Score:
`tools/aibench/README.md`. Rohdaten (CSV, Logs, Configs je Lauf) liegen
außerhalb des Repos unter `D:\AIPC\tvtower-aibench\<serie>\`.

Score je Spieler und Stichtag (z-Werte innerhalb der Partie):
`0.30 z(netWorth) + 0.20 z(primeShare) + 0.10 z(totalShare) + 0.15 z(image) + 0.10 z(reach) + 0.15 z(bettyLove) − 1 je Bankrott`.
Gewichtung: Vermögen als wichtigste Größe (wie in der KI-Analyse), Marktanteil
Hauptsendezeit vor Gesamtanteil, Image und Betty gleich stark (Spielziel Betty),
Reichweite niedrig, weil sie schon in Anteil und Vermögen steckt.

## 2026-11-28 – Task 4: Messaufbau und Ausgangslage

### Aufbau

- Harness `source/gameDebug/game.debug.aibench.bmx`, aktiv nur mit Umgebungsvariable
  `TVT_AI_BENCH=<bench.xml>`. Startet die Partie selbst über den Einstellungs-Bildschirm
  (kein Klick, keine Tastatur), überschreibt `devConfig` nur im Speicher, schreibt je
  Spieltag um 02:00 eine CSV-Zeile je Spieler und beendet das Spiel.
- `tools/aibench/run_series.ps1` startet n Partien parallel, jede Instanz mit eigener
  Exe-Kopie (Logs und Spielstände landen neben der Exe) und Junctions auf `res`,
  `config`, `docs`. Fenster minimiert.
- Referenz-KI: `git archive a7808af8 res/ai` nach `D:\AIPC\tvtower-ai-reference\`.
- Release-Build (`bmk makeapp -r`), win32 x86.

### Tempo

Vorher (Zeitfaktor per Spielgeschwindigkeit, 60 Updates/s, Rendering an):

| Zeitfaktor | s je Spieltag |
|---|---|
| 1000 | 86,4 |
| 3000 | 28,9 |
| 6000 | 14,4 |
| 12000 | 7,2 |

Bis 12000 rein zeitgebunden (86400 / Faktor). Bei 12000 und 60 UPS trat ein
Sendeausfall auf: der Spielschritt je Update wird zu groß.

Nachher (kein Rendern, `quietLog`, Updates/s mitskaliert: UPS = Faktor · 60 / 1000,
damit der Schritt je Update dem von Faktor 1000 entspricht):

| Zeitfaktor | UPS | s je Spieltag |
|---|---|---|
| 12000 | 720 | 7,0–7,6 |
| **24000** | **1440** | **3,6** |
| 48000 | 2880 | 3,9 (CPU-gebunden, kein Gewinn) |

Gewählt: 24000 (Standard der Harness). Faktor 24 gegenüber dem Ausgangswert bei
Zeitfaktor 1000.

Korrektheit bei 24000: 1440 Spielminuten je Tag, KI-Ticks = Minuten (±1 durch den
Messzeitpunkt), höchste KI-Warteschlange ≤ 5, 0 Lua-Fehler, 0 Sendeausfälle.
`DEV_SYNC_AI_ON_TIME` bleibt an: der Hauptthread wartet jede Minute, bis die KIs
ihre Ereignisse abgearbeitet haben. Die KI kommt also nie in Rückstand, das Tempo
verschiebt nur die Echtzeit. `aiTickMs` hängt trotzdem vom Tempo ab (0,9 ms bei
1000 gegenüber 0,12 ms bei 24000) und ist nur bei gleichem Tempo vergleichbar.

Parallelität (3-Tage-Läufe): 1 Partie 3,8 s/Tag, 6 Partien 4,4 s/Tag, 10 Partien
4,2 s/Tag – nahezu linear. Standard `-Parallel 10`; wer nebenher arbeitet, nimmt weniger.

**Eine 8 × 14-Tage-Serie dauert 100–130 s Wanduhrzeit** (8 parallel, ~70–85 s je Partie).

### Rauschen: Referenz gegen Referenz (8 × 14, Seed 1000, Plätze rotiert)

- Wanduhr 114 s. 0 Lua-Fehler, 0 Bankrotte, 0 Sendeausfälle.
- Tag 7: refA − refB = 0,013 ± 0,571. Tag 14: 0,047 ± 0,776 (nicht signifikant).
- Streuung der Differenz je Partie ≈ 0,93. Nötige Partien, damit das 95-%-Intervall
  schmaler als d wird: d = 0,5 → ~13, d = 0,3 → ~37, d = 0,2 → ~83.
  8 Partien trennen also nur grobe Unterschiede (≥ 0,7); für feinere Vergleiche
  20 × 28 an Meilensteinen, oder Serien mit ~40 Partien (≈ 5 × 100 s).

### Aktuelle Zweig-KI gegen Referenz (8 × 14, Seed 2000)

| Gegner | Tag 7 (Differenz Zweig − Ref.) | Tag 14 | Siege Tag 14 |
|---|---|---|---|
| current, Skill normal (Stand Task 3) | −0,120 ± 0,500 | **−0,710 ± 0,518, signifikant** | 0 : 8 |
| task1 (Stand 183e6205, vor dem Profil), Skill normal | +0,050 ± 0,471 | −0,004 ± 0,710 | 3 : 5 |
| current, Skill hard | +0,139 ± 0,775 | −0,163 ± 0,564 | 3 : 5 |

Mittelwerte Tag 14, current/normal gegen Referenz: Vermögen 1,94 Mio. zu 2,33 Mio.,
Anteil Hauptsendezeit 0,216 zu 0,284, Image 8,57 zu 10,95, Reichweite 3,58 Mio. zu
3,81 Mio., Betty 457 zu 452, Werbeverträge erfüllt 112 zu 110, geplatzt 1,9 zu 1,75,
Sendeausfall-Stunden der Serie 9 zu 0.

Befund: Das Ziel „nicht schwächer“ verfehlt die Zweig-KI mit Skill normal. Die
Bugfixes aus Task 1 sind neutral; der Abstand entsteht mit dem Profil aus Task 3.
Mit Skill hard verschwindet er im Rauschen. Naheliegende Ursache: „normal“ bringt
absichtlich Prioritätsrauschen (0,25) und Fehlerquote (0,08) mit, die Referenz-KI
nicht. Ob „normal“ so schwach sein soll, ist eine Entscheidung für die nächsten Tasks.

### Klassischer Modus (2 × 2 Tage, Seed 3000)

Läuft: ~18–21 s je Partie (Nachtzeit läuft schnell durch), 0 Lua-Fehler, Verträge
werden erfüllt, 0 Sendeausfälle. Start 17:00; die Stunden davor zählt die Harness
am ersten Tag nicht mehr als Ausfall.

### Phasen-Spielstände

Aus einer Partie (Seed 5000, current gegen Referenz, 24h-Modus), 25 Tage in 166 s:
`D:\AIPC\tvtower-ai-saves\phase-24h-day001.zst`, `-day010.zst`, `-day025.zst`.
Laden geprüft: `configs/from-save.xml` lädt Tag 10 mit frischen KIs und spielt bis Tag 12.

Zwei Hänger dabei:

1. Laden eines Spielstands blieb stehen (Verklemmung). Beim Laden wird der
   GUID-Cache der Lizenzen geleert; braucht ihn zuerst ein KI-Thread, wartet er
   auf den Hauptthread, der seinerseits auf die KI wartet (`DEV_SYNC_AI_ON_TIME`).
   Die Harness baut den Cache jetzt direkt nach dem Laden. Der Fehler steckt im
   Spiel selbst und kann auch außerhalb der Bench auftreten.
2. Der erste Phasenlauf hing nach Tag 6 (Hauptthread und ein weiterer Thread bei
   voller CPU, keine Logzeile). Mit gleichem Seed und vollem Log nicht wieder
   aufgetreten; Ursache offen. `run_series.ps1 -TimeoutMinutes` beendet solche
   Partien.

### Sonstiges

- In den Fehler-Logs erscheint nur die Engine-Meldung
  „REMOVESCRIPT(): Trying to remove script not in player possession anymore“ –
  bei beiden KIs, also bestehendes Verhalten.
- Lua-Tests: 16 Läufe, 0 Fehler. BlitzMax-Tests: 109, davon 11 bekannte Fehlschläge.

## 2026-11-28 – Task 4, Nachbesserung 1

### Tempo: Standard gegen Maximum (gleicher Seed 4242, 3 Tage)

Zwei Läufe von `configs/speed.xml`, Rohdaten `D:/AIPC/tvtower-aibench/speedcmp/`:

| | langsam | schnell |
|---|---|---|
| Einstellung | Zeitfaktor 1000, 60 UPS, Zeichnen an (60 fps), minimiert | Zeitfaktor 24000, 1440 UPS, ohne Zeichnen |
| Echtzeit | 272 s (≈ 87 s je Spieltag) | 17 s (≈ 3,6 s je Spieltag) |
| Werbeverträge erfüllt nach 3 Tagen (P1–P4) | 20 / 24 / 22 / 28 = 94 | 23 / 20 / 28 / 22 = 93 |
| geplatzt | 0 | 0 |
| Ausfallstunden | 0 | 0 |
| Lua-Fehler | 0 | 0 |
| Spielminuten je Tag / KI-Ticks | 1559, 1440, 1440 / gleich (±1) | gleich |
| Stunden mit Programm / mit Werbung (`hourlyCsv`, 74 Stunden × 4 Sender) | 296 / 296 | 296 / 296 |

Die Partien laufen trotz gleichem Seed auseinander (die KI-Threads sind nicht
deterministisch), deshalb unterscheiden sich die Einzelwerte. In keiner Kennzahl
zeigt das hohe Tempo einen Schaden: jede Stunde läuft bei allen vier Sendern
Programm und Werbung, Verträge werden in gleicher Zahl erfüllt, keiner platzt.

Wichtig: Der Minutenzähler allein beweist nichts. Er zählt nur, dass jede
Spielminute als Ereignis kam; ob die KI in dieser Zeit auch gehandelt hat
(Programm geplant, Werbung gesendet, Verträge erfüllt), zeigen erst die
Stundenzeilen und die Vertragszahlen.

### Ungültige Läufe

`run_series.ps1` und `evaluate.py` werten nur Läufe, die mit Exit-Code 0, ohne
Timeout und bis zum Zieltag gelaufen sind. Abgestürzte oder hängende Läufe
fallen ganz heraus, auch mit ihren Tagen vor dem Absturz (ein Absturz kann vom
Zustand der KI kommen). Gezählt und angezeigt werden sie getrennt nach Absturz,
Hänger, Timeout und unvollständig.

### Absturz- und Hängeberichte

Absturzbericht (immer an) und Hänge-Wächter (Bench, 60 s) einmal erzwungen
(`D:/AIPC/tvtower-aibench/failtest/`): Absturz → `crash-*.dmp` (620 KB) +
`.txt`, Exit 0xC0000005; Hänger der Hauptschleife, eines KI-Ereignisses und
einer Lua-Endlosschleife → `hang-*.dmp/.txt`, Exit 0x48414E47. Bei der
Lua-Schleife nennt der Bericht Datei, Zeile 6 und Funktion `spinForever`.
Die Dumps sind gültige Minidumps (Kopf `MDMP`); der Release-Build hat keine
Symbole, ein Debugger zeigt also nur `TVTower.exe+Offset`, keine BlitzMax-Namen
(cdb/WinDbg sind nicht installiert, `addr2line` findet nichts).

Gleich beim ersten Test kamen zwei echte Abstürze heraus, beide im Thread der
Referenz-KI (Spieler 4) während `OnTick`:

- einer beim Beenden, nachdem die Bench schon „quit" geschrieben hatte. Die
  Bench stoppt die KI-Threads jetzt vor dem Beenden; danach trat es nicht mehr auf.
- einer mitten in Tag 3 (Lesezugriff auf eine ungültige Adresse,
  `TVTower.exe+0x7D1DC8`). Ursache offen; passt zu den ~3 Abstürzen in ~190
  Läufen aus der Task-3-Bench.

## 2026-11-28 – Task 4b: Funktionsnamen in Absturzberichten

Bench-Build jetzt `bmk makeapp -r -gdb … -o TVTower.gdb.exe`; `post.bmk` macht
daraus `TVTower.bench.exe` + `TVTower.gdb.exe.debug`. Die Berichte listen
Absturzstelle und Rücksprung-Kandidaten vom Stack, `tools/aibench/symbolize.py`
löst sie mit `addr2line` auf.

Nachweis (erzwungener Absturz `debugCrash`, Schreibzugriff auf Adresse 0 in
BlitzMax-Code):

```
exception 0xC0000005 at 007772de (TVTower.bench.exe+0x372DE)
  at   +0x372DE  __m_main_TAIBench_DebugCrashHere at …/game.debug.aibench.bmx:487
  from +0x371A6  __m_main_TAIBench_DebugFailures_i at …/game.debug.aibench.bmx:472
  from +0x3710F  __m_main_TAIBench_OnHour_TTEventBase at …/game.debug.aibench.bmx:463
  …  TEventManager_TriggerEvent … TGame_Update … TApp_Update … StartTVTower … _bb_main
```

Zeile 487 ist genau `target[0] = run`. Beim Lua-Hänger zeigt der Bericht den
KI-Thread bis `TAiBase_HandleAIEvent` (game.ai.base.bmx:96) →
`TLuaEngine_CallLuaFunction` → Lua-Interpreter (Lua-Modul ohne Symbole, `??`).
Unter den `from`-Zeilen stehen einzelne alte Stack-Werte (z. B. `MilliSecsLong`);
die echte Aufrufkette ist trotzdem lesbar.

Der frühere echte Absturz `TVTower.exe+0x7D1DC8` lässt sich nicht mehr auflösen:
die Exe von damals (gestrippter Release-Build) ist überschrieben.

Tempo (Zeitfaktor 24000, 3 Tage, abwechselnd je 2 Läufe, ohne Tag 1):

| Build | s je Spieltag |
|---|---|
| Release (`TVTower.exe`) | 3,6 3,6 3,6 3,6 4,0 3,5 4,8 3,4 → Mittel 3,8 |
| Bench (`TVTower.bench.exe`) | 3,7 3,6 4,3 4,0 3,7 4,3 4,1 4,2 → Mittel 4,0 |

Bei 48000 (CPU-gebunden): Release 3,4–3,6, Bench 3,6–4,3. Der Bench-Build ist
damit höchstens ~5–15 % langsamer; die Streuung durch Last auf dem PC
(±0,4 s) ist ähnlich groß. Eine 8 × 14-Serie dauert dadurch etwa 10 s länger.

## 2026-11-28 – Task 5: faire Zuschauerprognose, Programmwert, Slot-Verbesserung

Die KI liest keine Programmqualität der Gegner mehr (`getBroadcastedProgrammeQuality`,
`GetCurrentProgrammeQuality` sind aus dem Lua-Code verschwunden; der Test
`TestNoHiddenApiCalls` prüft das). Die Stärke eines Gegners zu einer Stunde
schätzt sie aus dessen vergangenen Zuschaueranteilen: das Marktmodell der Engine
wird per Bisektion umgekehrt und das Ergebnis je Stunde gleitend gemittelt.
Die Prognose lernt je Stunde, wie weit das Modell danebenliegt (Ist / Prognose,
anfangs ungefähr Faktor 1,2–2,7, nachts am stärksten), und rechnet das heraus;
aus dem Restfehler ergibt sich der Sicherheitsabschlag bei Werbeverträgen.

Bench-Ordner: `D:/AIPC/tvtower-aibench/t5/` (Seed 2000, Plätze rotiert, 10 parallel).

### Zweig-KI (normal) gegen Referenz (die noch schummelt)

| Serie | Tag 14 (Differenz Zweig − Ref.) | Tag 28 | Siege |
|---|---|---|---|
| Stand vor Task 5 (t3fix, 28 Partien) | −0,088 ± 0,344 | – | – |
| Zwischenstand it1 (24 × 14) | −0,030 ± 0,323 | – | 8 : 16 |
| Zwischenstand it2 (24 × 14, Modellkorrektur) | −0,181 ± 0,274 | – | 11 : 13 |
| **Endstand (31 × 28)** | **+0,132 ± 0,334** | **+0,032 ± 0,312** | 16 : 15 |

Keiner der Unterschiede ist signifikant: die Zweig-KI ist ohne den Blick auf die
Gegnerqualität etwa gleich stark wie die schummelnde Referenz.
Mittelwerte Tag 28 (Zweig zu Referenz): Vermögen 4,09 Mio. zu 4,53 Mio., Anteil
Hauptsendezeit 0,263 zu 0,238, Gesamtanteil 0,261 zu 0,239, Image 20,6 zu 18,4,
Reichweite 10,3 Mio. zu 9,7 Mio., Betty 1111 zu 1081, Verträge erfüllt 229 zu 222,
geplatzt 1,9 zu 4,2, 0 Lua-Fehler, 0 Sendeausfälle. Die Zweig-KI holt mehr
Zuschauer und Image, verdient aber weniger Vermögen.

Ein Lauf (run 14) stürzte ab (0xC0000005) und fehlt in der Wertung: Thread der
Referenz-KI (Spieler 4) in `TLuaFunctions.isRoomUnused` →
`TRoomBase.isOccupant` → `TRoomCollection.GetInstance` (game.room.bmx:28),
aufgerufen über die Lua-Reflection. Gleiches Muster wie die früheren seltenen
Abstürze im KI-Thread; nicht weiter untersucht.

### Skill hard gegen normal (24 × 14)

Tag 7: +0,008 ± 0,260; Tag 14: **−0,342 ± 0,303, signifikant** (6 : 18 Siege).
Schon vor Task 5 war hard nicht besser (−0,092 ± 0,341). hard plant drei Tage
voraus und reagiert schneller; die Slot-Verbesserung haben beide. Offene Frage
für den nächsten Task, warum mehr Vorausplanung hier schadet.

### Klassischer Modus (5 × 14, Seed 3000)

Tag 7: −0,564 ± 0,382 (signifikant, 0 : 5), Tag 14: +0,059 ± 0,997 (3 : 2).
0 Lua-Fehler, 0 Sendeausfälle, keine Abstürze.

### Rechenzeit

`aiTickMs` (gleiche Serie, gleiches Tempo, 10 parallel): Zweig 0,466 ms zu
Referenz 0,441 ms (Tag 28), 0,483 zu 0,455 (Tag 14), also etwa +6 %. Der erste
Entwurf lag bei +22 %; die Prognosen werden jetzt je Spieltag, Stunde und Lizenz
zwischengespeichert und nur verworfen, wenn eine Ausstrahlung die Aktualität der
Lizenz senkt oder sich die Gegnerschätzung der Stunde ändert. Bewertet werden je
Slot nur die 6 besten Kandidaten der alten Heuristik.

### Nachtrag Task 5: Werbung bei Slot-Verbesserung, hard gegen normal

`AdsStillFit` prüfte nur die Mindestzuschauer. Jetzt prüft es auch Genre-,
Pflicht- und Verbots-Flags der Werbung wie die Engine. Isolierende Serien
(24 × 14, Seed 2000, Differenz zu normal an Tag 14):

| Variante | Differenz |
|---|---|
| hard, aktueller Code | +0,166 ± 0,284 |
| hard ohne Slot-Verbesserung | −0,448 ± 0,222, signifikant |
| hard mit Tempo und Startschwelle von normal | −0,105 ± 0,319 |
| normal ohne Slot-Verbesserung | −0,066 ± 0,336 |
| alter Code (e8becc1c), hard gegen normal | −0,212 ± 0,363 |
| hard, aktueller Code, Seed 2100 | −0,021 ± 0,278 |

Die −0,342 von vorher ließen sich nicht wiederholen. Die Slot-Verbesserung ist
der große Hebel. Tempo und Schwelle von hard sind neutral. Zur Kontrolle
normal gegen Referenz (16 × 14): −0,178 ± 0,414, Vermögen gleich (2,19 Mio.).
`planDays` hat noch keinen Verbraucher, vorgesehen ist `LicenceWorth` in Task 6.

<!-- RESULTS -->

### Task 6: Lizenzkauf nach Wert, Auktionen, Archiv

Lizenzen werden nach Lebenswert bewertet: Ausstrahlungen über 21 Tage,
Erstausstrahlung in der besten Slotklasse, Wiederholungen in billigeren Klassen,
sobald die Aktualität sinkt (Engine-Regeln für Schnitt und Erholung). Nach
`planDays` wird mit 0,95 je Tag abgezinst. Bewertet wird gegen das, was eigene
Lizenzen in der Klasse ohnehin senden würden (Lückenanalyse über alle 24 Stunden,
im klassischen Modus über jede Fensterstunde). Die zufällige Genre-Sperre ist
entfallen. Auktionen: Gebote bis MaxBid, nach dem Überbieten wird nachgeboten.
Das Archiv verkauft, wenn `SellWorth` < 0 ist.

Die erste Fassung (Wiederverkauf 0,8) kaufte zu viel: 136 Lizenzen an Tag 27,
weniger Reichweite, Primetime 5 Punkte schlechter. Gegen Task 5 an Tag 14
−0,345 ± 0,244, signifikant; gegen Referenz signifikant schlechter. Korrektur:
Wiederverkauf 0,5, Mindestwert 0,5 je Geld, Kauf nur bei Nutzung innerhalb von
`planDays`. Damit gegen Task 5 (20 × 28): +0,120 ± 0,319 an Tag 14 und
+0,083 ± 0,398 an Tag 28, beides nicht signifikant. Vermögen 5,44 zu 4,32 Mio.
an Tag 28, Primetime 0,242 zu 0,258.

`aiTickMs` liegt +17 % (Tag 14) bzw. +47 % (Tag 28) über Task 5. Ursache ist vor
allem die Programmplanung über mehr Lizenzen, Serienfolgen zählen mit. Die
Abschlussserien für den Endstand (gegen Referenz, hard gegen normal, klassisch)
wurden wegen Speichermangels abgebrochen und fehlen noch.

### Task 6, Korrekturrunde 1

Vor der Korrektur (954114c8, 24 × 28 gegen Task 5): −0,526 ± 0,275 an Tag 14
(signifikant), −0,210 ± 0,280 an Tag 28. `aiTickMs` lag an Tag 28 bei +56 %, der
Bestand bei bis zu 178 Lizenzen inklusive Folgen.

Korrekturen:
- **Auktionen.** Die Auktionen werden neu bewertet, wenn ein Kauf beim Händler
  die Bewertungen verworfen hat.
- **Verkauf.** `SellWorth` rechnet wie der Kauf mit dem Gewinn gegenüber dem,
  was die Slotklasse ohne die Lizenz füllt.
- **Konkurrenz durch den Bestand.** Nach `planDays` ersetzt eine neue Lizenz
  eine durchschnittliche eigene, nicht die schwächste. Je Klasse und Tag gibt es
  nur `hours` Plätze.
- **Mindestbestand und Verkaufstempo.** Der Mindestbestand zählt jetzt alle
  Lizenzen im Archiv. Bis zu 4 Verkäufe dürfen offen sein.

Abschlussserien (63525f99, 6 parallel):

| Serie | Tag 14 | Tag 28 |
|---|---|---|
| gegen Task 5, 24 × 28 | −0,059 ± 0,412 | +0,129 ± 0,394 |
| gegen Referenz, 24 × 28 | −0,288 ± 0,276, signifikant | −0,199 ± 0,264 |
| hard gegen normal, 24 × 14 | −0,324 ± 0,274, signifikant | – |
| klassisch, 5 × 14 | +0,250 ± 0,644 | – |

Vermögen gegen Task 5: 5,69 zu 4,00 Mio. an Tag 28.

`aiTickMs` an Tag 28:

| Vergleich | Zweig | Gegner | Mehr |
|---|---|---|---|
| gegen Task 5 | 0,454 | 0,373 | +22 % |
| gegen Referenz | 0,488 | 0,381 | +28 % |

Bestand an Tag 28: 114 zu 101 Lizenzen inklusive Folgen.

Offen sind hard gegen normal und das Ziel von +20 % Rechenzeit.

## Task 6, Korrekturrunde 2

Commits fb4ce4bb, 73776f6c; `evaluate.py --per-metric` in 5b1aba92.

**Änderungen**
- **Betty als Gewicht.** `AIEvaluate.BettyPoints` bildet die Engine-Formel `TBetty.CalculateProgrammeScore` nach. Sie nutzt nur Fakten der Lizenz selbst: Erotik, Frauen-Zielgruppe, Paid, Trash, Kultur × Qualität, Live und Blöcke.
  - `BettyWeight` = 1 + 0,025 × Imagegewicht (Persönlichkeit und Phase) × Punkte, begrenzt auf 0,3–1,5.
  - Es ersetzt die festen Faktoren für Erotik (0,2) und Kultur (1,3). Es bleibt ein Gewicht, kein Verbot.
- **Abdeckung.** `COVERAGE_DAYS = 2` gilt für alle Skills. planDays bestimmt nur noch den Horizont der vollen Gewichtung.
- **Geldreserve.**
  - Reserve = 0,5 Tage Fixkosten + 0,02 × Expansionsdrang × Geld.
  - Händlerkäufe und Auktionen kaufen nur, wenn danach die Reserve übrig bleibt, also nie auf Kredit.
  - Der erste Ansatz (2 Tage + 0,03) hat ab Tag 10 fast alle Käufe blockiert: −1,4 an Tag 28. Deshalb wurde die Reserve gesenkt.
- **Re-Review.**
  - Der Mindestbestand im Archiv zählt nur Lizenzen der obersten Ebene.
  - Pro Besuch gibt es höchstens einen Verkauf je gedeckter Slot-Klasse.
  - Die tote Kapazitätslogik ist entfernt.
  - Die Schleife über `toSell[0]` ist korrigiert.
- **Verworfen.** Doppelt so starke Betty-Gewichte haben Betty nicht verbessert, kosteten aber Score.

**Tests**
- RED: 39 Tests, 5 fehlgeschlagen.
- GREEN: 39 Tests, 0 fehlgeschlagen. BlitzMax: 110 Tests, davon 11 alte Fehler.

**Serien** (-Parallel 6, Score-Differenz)

| Vergleich | Tag 7 | Tag 14 | Tag 28 |
|---|---|---|---|
| gegen Referenz (24 × 28) | – | −0,386 ± 0,302, signifikant | −0,117, nicht signifikant |
| hart gegen normal (24 × 14) | −0,356, signifikant | −0,115, nicht signifikant | – |
| gegen task5 (24 × 28) | – | −0,137, nicht signifikant | −0,145, nicht signifikant |

- **aiTickMs an Tag 28:** +20 % gegenüber task5 (0,489 zu 0,408). Das ist genau an der Grenze.
- **Geld:** gleichauf mit der Referenz (−18k statt −146k).
- **bettyLove:** Fast der ganze Rückstand kommt daher (−0,19 bis −0,22 Score, signifikant, überall). Ohne Betty lägen alle Vergleiche im Rauschen.
- **Absturz:** ein Absturz in der Serie hart gegen normal (Lauf 16). Ursache ist die Engine (Sound-Manager-TreeMap), nicht die KI.

**Offen: Betty**

Der Betty-Rückstand hängt nicht an der Kaufentscheidung, denn das Lizenzgewicht wirkt nicht. Wahrscheinlich liegt die Ursache im gesendeten Programm-Mix (Task 5, ProgrammeValue ohne Betty-Term) oder in den Nachrichten.

Nächster Schritt: Betty-Punkte pro gesendetem Programm mitschreiben, task5 gegen t6.


## Task 6, Korrekturrunde 3

Commit c99f8a7a.

**Diagnose**

Logging-Kopien außerhalb des Repos, 8 Spiele × 14 Tage. Pro Stunde mitgeschrieben: Betty-Liebe, ihre Änderung und das gesendete Programm.

| Tag 14 | t6 | task5 |
|---|---|---|
| Betty-Liebe | 308 | 549 |
| Erotikfilme im Bestand | 2,8 | 0 |
| Trash im Bestand | 0,9 | 0 |

- t6 sendete die Erotikfilme um 22–23 Uhr und nachts. Das kostete −181, Trash weitere −52.
- Bei Kultur, Nachrichten, Preisen und Geschenken gab es keinen Unterschied.
- Ursache: Der alte Kaufcode hatte Erotik und Trash praktisch verboten. Task 6 hat das Verbot durch ein Gewicht ersetzt, das zu schwach war. Die Sendeplanung kannte Betty gar nicht.

**Fix**

- **Betty-Term in ProgrammeValue:** Geld × 0,1 × Betty-Gewicht des Profils (gegen das Geld-Gewicht, je Phase) × Stundenfaktor der Engine × Betty-Punkte.
  - Begrenzt auf −0,7 … +0,5. Ein Gewicht, kein Verbot.
  - Er wirkt auf Sendeplanung und Kauf.
  - Das alte Lizenzgewicht ist entfernt.
  - Screens mit Faktor 0,02 / 0,06 / 0,1: Betty-Liebe t6 zu task5 311 zu 574, 408 zu 530, 631 zu 646.
- **Notfall-Reserve:** Unter 36 Programmblöcken im Bestand schrumpft die Kaufreserve anteilig bis auf 0.
  - Jeder Kauf zählt sofort zum Bestand, die Reserve wächst also wieder.
  - Nie auf Kredit.

**Tests**

- RED: 3 fehlgeschlagen.
- GREEN: 41 Tests, 0 fehlgeschlagen. BlitzMax: 110 Tests, davon 11 alte Fehler.

**Serien** (alle Läufe gültig, keine Abstürze)

| Vergleich | Tag 7 | Tag 14 | Tag 28 |
|---|---|---|---|
| gegen Referenz | – | −0,201, nicht signifikant | −0,147, nicht signifikant |
| hart gegen normal | −0,482, signifikant (wie in Runde 2) | −0,017, nicht signifikant | – |
| gegen task5 | – | +0,338 | +0,487, signifikant |

- Der Betty-Rückstand gegen task5 ist weg: +25 an Tag 14, +1 an Tag 28.

**Offen**

- **aiTickMs an Tag 28:** +31 % gegen task5, Ziel waren +20 %. Verfehlt.
  - Die Sendeplanung kostet laut Profil gleich viel wie bei task5.
  - Die Mehrkosten liegen in Bewertung, Kauf-Env und Verkaufsprüfung. Sie wachsen mit dem Bestand: 108 Lizenzen gegen 75.
- **Hart an Tag 7:** weiterhin signifikant hinter normal.

## Task 6, Korrekturrunde 4: Rechenzeit

**Ursache**

- Eine Zuschauerprognose kostet rund 0,115 ms. Kauf, Auktion und Archiv machten davon 300 bis 350 am Tag.
- Jedes Angebot wurde bei jedem Besuch bewertet, auch wenn es gar nicht bezahlbar war: rund 450 Bewertungen am Tag.
- Die Sendeplanung las bei jedem ihrer zwei Dutzend Besuche jede Lizenz mit etwa zwanzig Engine-Aufrufen neu. Das wächst mit dem Bestand.

**Änderungen** (Entscheidungen bleiben gleich)

- Slotwerte, erlaubte Sendezeiten und eingelesene Lizenzen bleiben pro Lizenz und Tag erhalten. Neu gelesen wird, wenn sich Aktualität, maximale Aktualität, Qualität, Preis oder Ausstrahlungszahl ändern.
- Angebote und Auktionen werden nur bewertet, wenn Kauf oder Gebot gerade möglich sind (Budget, Höchstpreis, Geldreserve, Wartezeit für Gebote).
- Profilgewichte einmal pro Bewertungsumgebung statt viermal pro Programmwert.
- Prognose: Gegnerstärken nur bei Änderung an die Engine, keine Statistikabfrage für künftige Slots.
- Eine Bestandsobergrenze war nicht nötig.
- **Mitternachtsboden:** Im Notfall bleibt der bis Mitternacht fällige Anteil der Fixkosten liegen (bis 7 Uhr nichts, danach wachsend).

**Nachweis gleicher Entscheidungen**

- Lizenzwert alt gegen neu: 3000 Zufallsfälle, bitgleich.
- In echten Spielen mitgeprüft: 49.916 Prognosen, 247.459 behaltene Lizenzen, 1.201.767 behaltene Startzeitprüfungen, keine Abweichung.
- Eine seltene Ausnahme: Steigt das Geld zwischen Bewertung und Kauf, kommt eine spät bewertete Lizenz zuletzt statt nach Wert an die Reihe.

**Tests**

- 12 neue Tests. RED: 4 und 7 fehlgeschlagen.
- GREEN: 53 Tests, 0 fehlgeschlagen. BlitzMax: 110 Tests, davon 11 alte Fehler.

**Profil** (Runde 3 gegen Runde 4 im selben Spiel, ms pro Spieltag, Tag 22 bis 28)

- Gesamt 561 → 481 (−14 %). Bewertungen 450 → 41 am Tag. Sendeplanung 168 → 133.

**Serien** (Commit 17d97e25, keine Abstürze, keine Pleiten)

| Vergleich | Score Tag 14 | Score Tag 28 | aiTickMs Tag 14 | aiTickMs Tag 28 |
|---|---|---|---|---|
| gegen task5, 24 × 28 | −0,025, nicht signifikant | +0,278, signifikant | −1,9 % | **+4,3 %** (Ziel höchstens +20 %) |
| gegen Referenz, 24 × 28 | −0,074, nicht signifikant | +0,309, nicht signifikant | +5,6 % | +12,2 % |
| hart gegen normal, 24 × 14 | Tag 7: −0,187, nicht signifikant | Tag 14: −0,214, nicht signifikant | Tag 7: +3,5 % | Tag 14: +3,4 % |

- Hart gegen normal: 23 gültige Läufe, ein Lauf hing in der Engine.
- Hart liegt an Tag 7 nicht mehr signifikant zurück.

## 2026-11-29 – Task 7: Werbung und Finanzen

**Umgesetzt** (Commits 52a3235f, a5366fb6, 805e3b8f, 190dd4db; alles hinter den Skill-Schaltern `useAdAssignment` und `useROIExpansion`, klassische Skills unverändert)

- **Werbeverträge nach Wert** (`AIEvaluate.ContractValue`): Gewinn gegen Strafe mal Ausfallwahrscheinlichkeit in den eigenen Slots, die Strafe wiegt je nach `risk` schwerer. Zielgruppen-, Genre- und Flag-Verträge werden genommen, wenn sie in die eigenen Slots passen. Der Münzwurf in TaskAdAgency folgt `risk` (7 % pro Punkt).
- **Zuteilung** (`AIEvaluate.AssignContracts`): Muss-Verträge zuerst, dann nach Ertrag pro Zuschauer. Slots ohne Zuteilung laufen wie bisher. Ein Fehler wurde gefunden: Um 0 Uhr zählte `hour - 1` alle Spots als schon gesendet, daher „0 Verträge mit offenen Spots“.
- **Dauerwerbesendungen**: nie verboten, die Entscheidung fällt nach Wert. Für jede belegte Stunde wird gegen Programm plus Werbung gerechnet, mit Imagekosten. Eine Schaltmarge von 15 % verhindert Hin-und-her-Wechsel. Entscheidungen werden pro Spielstunde zwischengespeichert.
- **Kredit nach Bedarf** (`CreditNeed`, `CreditRepay`): Kredit gibt es nur für geplante Käufe und fällige Fixkosten. Getilgt wird, was über Fixkosten, Planung und 400.000 Reserve hinausgeht.
- **Sender nach Rendite** (`StationROI`): eigene Werbeeinnahmen pro Empfänger über 28/21/14 Tage, abzüglich Preis, Laufkosten und Zinsen. Früher Ausbau wird höher gewichtet. Ein Sender wird nur gekauft oder geplant, wenn Geld plus Kreditrahmen danach über der Krisen-Ausstiegsschwelle bleiben (`PurchaseFinanceable`).
- **Nachrichten nach Wert pro Preis** (`NewsValue`, `RankNews`): Abos, die zwei Tage ungenutzt bleiben, werden herabgestuft und vier Tage nicht wieder erhöht.
- **Krisenmodus** (`UpdateCrisis`):
  - Eintritt, wenn Geld plus Kreditrahmen unter einen Tag Fixkosten fallen oder die Schulden über das hinausgehen, was `risk` erlaubt.
  - Austritt mit Hysterese: zwei Tage Fixkosten über mehrere Stunden.
  - Hohes `risk` tritt später ein und früher aus.
  - In der Krise: keine Sender, keine Auktionen, nur Notfüller, Verkauf der schlechtesten Lizenzen und Verlustsender, nur sichere Verträge, Nachrichtenabos kündigen.
  - Ein- und Austritte stehen im Log und in der Bench-CSV.
- **Task-6-Nachträge**:
  - Slotwerte haben eine Versionsnummer (bei Prognose-Reset, Phasenwechsel und mehr als 5 % Änderung bei Geld pro Zuschauer).
  - Der Mitternachtsboden nutzt die vollen Tagesfixkosten.
  - `allowedAt` gilt nicht für Live-Lizenzen.
- **Bench-CSV**: neue Spalten penalties, adIncome, creditInterest, stations, crisisEntries, crisisHours.

**Unterwegs gefunden** (Iterationen 8 × 14 gegen task6)

- Die Krise am ersten Tag kam von der Tilgung des Startkredits. Jetzt zählt die Liquidität, also Geld plus Kreditrahmen.
- Der Wert als Sortierung in der Agentur kostete Werbeeinnahmen. Jetzt dient er nur als Filter, die alte Reihenfolge bleibt.
- Eine Zuteilung in Zeitreihenfolge war klar schlechter (−1,18, signifikant) und wurde verworfen.
- **Kreditspirale ab Tag 28** (erste Endserie):
  - Kredit im Schnitt 2,2 Mio. an Tag 28 und 28 Mio. an Tag 56, höchstens 99 Mio.
  - Ursache 1: Die Reserve wuchs mit den Tagesausgaben.
  - Ursache 2: Große geplante Sender nahmen den ganzen Kreditrahmen und lösten nach dem Kauf eine Krise aus.
  - Behoben in 190dd4db.

**Endserien** (Stand 190dd4db, `--per-metric`; ein Lauf in vst6 und einer in long hingen in der Engine mit allen KIs idle, nicht in Lua)

| Vergleich | Score Tag 14 | Score Tag 28 / 56 | aiTickMs Tag 28 |
|---|---|---|---|
| t7 gegen task6, 24 × 28 | −0,209, n. s. | −0,008, n. s.; Nettowert +697 k signifikant | +12,4 % |
| Referenz gegen t7, 24 × 28 | +0,497, **signifikant** | +0,249, n. s.; Nettowert t7 +1,05 Mio. signifikant | +32 % |
| hart gegen normal, 24 × 14 | +0,056, n. s. | – | −0,5 % |
| klassisch, Referenz gegen t7, 5 × 14 | −0,612, n. s. (t7 vorn) | – | ±0 |
| t7 gegen task6, 8 × 56 | −0,297, n. s. | Tag 28 −0,014, Tag 56 −0,256, beide n. s.; Image an Tag 56 signifikant schlechter | Tag 56 −2,5 % |

**Finanzen und Überleben an Tag 28** (Schnitt pro Spieler; Mindestgeld und Höchstkredit über das ganze Spiel)

| Serie | Strafen | Werbeeinnahmen | Kreditzinsen | Sender | Reichweite | Krisen | Pleiten | Mindestgeld | Höchstkredit |
|---|---|---|---|---|---|---|---|---|---|
| vst6 t7 | 151 k | 31,2 Mio. | 331 k | 14,7 | 8,2 Mio. | 0,50 (8,7 h) | 0 | 48 k | 1,58 Mio. |
| vst6 task6 | 445 k | 35,5 Mio. | 544 k | 17,4 | 9,1 Mio. | – | 0 | −522 k | 1,88 Mio. |
| vsref t7 | 177 k | 31,7 Mio. | 338 k | 14,9 | 7,9 Mio. | 0,79 | 0 | 382 | 2,89 Mio. |
| vsref Referenz | 438 k | 40,8 Mio. | 542 k | 19,7 | 10,2 Mio. | – | 0 | −413 k | 1,47 Mio. |
| long t7 (Tag 56) | 2,24 Mio. | 242 Mio. | 1,20 Mio. | 52,0 | 42,3 Mio. | 3,57 (89 h) | 0 | 45 k | 7,79 Mio. |
| long task6 (Tag 56) | 4,36 Mio. | 284 Mio. | 2,50 Mio. | 66,4 | 51,1 Mio. | – | 0 | −1,21 Mio. | 8,06 Mio. |

**Bewertung**

- t7 überlebt sicherer: in keiner Serie eine Pleite und nie deutlich im Minus. Strafen und Zinsen sind etwa halbiert, der Nettowert an Tag 28 ist höher.
- Dafür bleibt die Reichweite zurück: weniger Sender und weniger Werbeeinnahmen.
- Im Score ist das an Tag 28 neutral. An Tag 14 liegt t7 signifikant hinter der Referenz, die noch schummelt.
- Das Ziel „besser an Tag 28“ ist nicht erreicht.
- Nächster Hebel: `PurchaseFinanceable` und die ROI-Tage weniger vorsichtig einstellen.

## 2026-11-29 – Task 8: Engine-Balance (Mehrfach-Flags, Genre-Trend, Trailer)

Drei Regeländerungen für alle Spieler, Mensch und KI, auf Manuels Wunsch. Die Werte stehen in `config/gamesettings/default.xml` unter `<engineBalance>`; die Vorgaben stehen in `source/game.balance.bmx`. Sie werden nicht gespeichert. Ein geladener Spielstand nutzt also die aktuellen Werte. Alte Spielstände laden: das neue Feld `saturation` beginnt bei 0, die gespeicherten Zufallswerte der Genres werden bei jedem Update aus der Config überschrieben.

**1. Mehrere Flags (Fehler behoben, 38f8d918)**
- Alt: `GetFlagsTargetGroupMod` multiplizierte die Flag-Werte und teilte durch die Anzahl. Zwei neutrale Flags (z. B. Trash + B-Movie) ergaben ×0,5, drei ×0,33.
- Neu: Durchschnitt je Zielgruppe, wie bei `GetFlagsPopularityMod`/`GetFlagsTimeMod`, weiter auf 0..2 begrenzt. Zwei neutrale Flags ergeben 1,0; 1,2 und 0,8 ergeben 1,0; ein Flag bleibt unverändert.
- Betrifft 314 von 5598 Programmen (5,6 %) mit mindestens zwei Flags. Sie sind jetzt nicht mehr halb so attraktiv.

**2. Genre-Trend folgt den Ausstrahlungen (22b2ccd4)**

| Wert | alt | neu |
|---|---|---|
| Ausstrahlung hebt den Trend (`genreBroadcastTrendBoost`) | +0,25..1,5 je Sendung | aus (0) |
| Popularität je Ausstrahlung | −0,7^(n−1), nur wenn Pop > −5 | −1,5 × Gewicht (Gewicht = Zuschauer/Top-Sender (0,1..1) × Blöcke 1/1,4/1,6/1,8) |
| Sättigung | – | Summe der Gewichte, je 12-h-Update ×0,5 |
| Erholung bei wenig Ausstrahlung | weniger als 3 Sendungen in 12 h: +7/+4/+1 (bis über den Langzeitwert) | Sättigung < 1: bis zu +5 je Update in Richtung Langzeitwert, nie darüber; Langzeitwert +5/+3/+1 wie bisher, skaliert mit der Ruhe |
| Zufall im Trend | ±15/5 = ±3 je Update | ±6/5 = ±1,2 |
| Langzeitwert springt komplett | 2 % | 1 % |
| Langzeitwert zufällig ändern | 13 %, Gauss ±35 | 7 %, Gauss ±20 |
| Langzeitwert an Pop angleichen | 10 % | 10 % |

- Grenzen (Langzeit −50..+50, Trend ±10, Übersättigung) und die Wirkung ×0,5..1,8 auf die Zuschauer bleiben.
- Beispiel aus dem Test ohne Zufall: zwei Sender senden 2,5 Tage lang je 12 h drei Zweiteiler zur Primetime im selben Genre (volles Gewicht). Die Popularität fällt um 15 bis 30 Punkte. Ein Sender allein bewegt etwa die Hälfte.
- Verhältnis Zufall zu Sendungen grob geschätzt: Der Zufall sinkt auf etwa 40 % des alten Werts. Eine Sendung zur Primetime bewegt jetzt 1,5 bis 2,5 Punkte statt netto etwa 0. Bei normalem Programm aller vier Sender kommt damit ungefähr die Hälfte der Bewegung aus den Sendungen. Gemessen ist das nicht.

**3. Trailer (ad91c5ac)**

| Wert | alt | neu |
|---|---|---|
| Zuwachs je Trailer | Quote × 0,9 × 0,98^n | Quote × 2,25 × 0,85^(Trailer davor) |
| Prime-Trailer (8 % Quote) | +3,6 % Zuschauer | +9 % |
| Obergrenze | Mod 1,0 = +50 % | unverändert |
| Abklingen | keins | −22 % je 24 Stunden seit dem Trailer, stündlich angewandt (Korrektur d9a22ddd) |
| Zurücksetzen | bei Ausstrahlung | unverändert |

- Nebenbei behoben: Der Zähler der Trailer seit der letzten Ausstrahlung wurde unter dem Besitzer der Programmdaten gespeichert, nicht unter dem Sender. Das Nachlassen 0,98^n griff deshalb nie.
- Begründung des Werts: Der Trailer ersetzt einen Werbespot. +9 % auf das Publikum eines Primetime-Films sind etwa die Zuschauer, die ein durchschnittlicher Spot zur Primetime bezahlt. Nachgerechnet ist das nur grob, nicht über eine Serie.

**Tests:** TVTowerTests 123 Tests, 11 bekannte Fehler (TAudienceTest 1, ProgrammesTest 10); neu `unittests/test_balance.bmx` mit 13 Tests, alle grün. Lua-KI-Tests 68, 0 Fehler.

**Bench auf der neuen Engine** (Bench-Build ad91c5ac, je 8 × 14, Sitzplätze rotiert)

| Serie | Ergebnis Tag 14 | Läufe |
|---|---|---|
| aktuelle KI gegen Referenz | −0,388 ± 0,494, n. s.; Referenz gewinnt 7 von 8 | 8 gültig, 0 Abstürze, 0 Hänger, 0 Lua-Fehler |
| Referenz gegen Referenz | −0,010 ± 0,446, n. s. | 8 gültig, 0 Abstürze, 0 Hänger |

- Die eingefrorene Referenz-KI läuft auf der neuen Engine ohne Fehler.
- Das Rauschen Referenz gegen Referenz bleibt klein (Task 4: 0,047 ± 0,776).
- Absolutwerte Referenz gegen Referenz an Tag 14 (Schnitt je Spieler), alt (Task-4-Serie) → neu: Nettowert 2,20 → 1,75 Mio., Reichweite 3,71 → 3,55 Mio., Image 9,9 → 10,0, Werbeverträge erfüllt 111,5 → 110,5, gescheitert 1,6 → 2,3. Die alte Serie lief auf einem älteren Stand; der Unterschied geht nicht nur auf Task 8 zurück.
- Aktuelle KI gegen Referenz (Unterschiede, * = signifikant): Reichweite −526 k*, Image −2,0*, Kredit −143 k*, erfüllte Verträge +12*, gescheiterte −1,9*, aiTickMs +0,05*.
- Bekannte Meldungen „REMOVESCRIPT(): Trying to remove script not in player possession anymore“ in 2 Läufen, nicht neu.

**Hinweis für Spieler (Changelog-Zeile):** Programme mit mehreren Flags verlieren nicht mehr die Hälfte ihrer Zuschauer; Genres nutzen sich ab, wenn alle Sender sie oft zeigen, und erholen sich in Sendepausen; Trailer bringen spürbar mehr Zuschauer (+9 % je Primetime-Trailer, höchstens +50 %), verblassen aber um 22 % pro Tag.
- Das Repo führt kein eigenes Changelog; `tools/changeLog.sh` erzeugt es aus `git log`. Die Zeile steht deshalb hier und in den Commit-Betreffs.

## 2026-11-29 – Task 9: Betty, gezielte Sabotage, Produktionsfokus

**Umsetzung**
- Neuer `TaskBetty` (Supermarkt kaufen, bei Betty abgeben). Wert je Geschenk: `AIEvaluate.PresentWorth`. Gekauft wird nur, wenn danach noch 2 Tage Fixkosten übrig sind, keine Krise herrscht und das Image die Zuneigung nicht deckelt (1,5 × Image; in `game.betty.bmx` ist die Deckelung derzeit auskommentiert, die KI nimmt sie trotzdem an). Geschenkwerte stammen aus Spielwissen (wie ein erfahrener Mensch); negative Geschenke nie. Frühe Phase: Priorität 0,3.
- Sabotage: `PickSabotageTarget` wählt den stärksten Gegner nach vergangenem Marktanteil (24 h) und Image – nur öffentliche Daten. Chance `SabotageChance` = 0,1 × Aggression (3 = die alten 30 %), eine Entscheidung je Terrorwelle (vorher wurde bei jedem Besuch neu gewürfelt).
- Produktion: Budget = alte Tabelle × Produktions-/Geld-Verhältnis von Persönlichkeit und Phase, nichts in der Krise, unter 0,35 nichts (außer für den Kultur-Preis). Studio wird nur gemietet, wenn das Budget ≥ 20 Tagesmieten. Drehbücher nach Genre-Gewicht und Producer-Fokus (Show/Serie/Film, schon in Task 3 gewählt und gespeichert).
- Preise: `AwardInterest` (Image-/Geld-Gewicht) skaliert Kultur-News (×3 bei Interesse 1), News-Preis-Priorität und Produktion für Preise.
- Betty-Faktor: positive Punkte 0,01 statt 0,1 je Punkt und weiche Grenze (tanh) – Kultur unterschiedlicher Qualität ist nicht mehr gleich viel wert.
- Bench-CSV: Spalten `bettyPresents, bettySpend, sabotages, sabotageTargets, productions`.

**Tests:** 9 neue Lua-Tests (test_betty.lua), vorher rot (fehlende Funktionen, „graded: 0.5 < 0.5“), jetzt 77/77 grün; Gesamt 123 Tests, 11 bekannte alte Fehler.

**Bench (je 28 Tage, hard, 24h-Modus)** – gelaufen vor der Korrektur „eine Sabotage-Entscheidung je Terrorwelle“ (danach war der PC für einen anderen Agenten gesperrt; Wiederholung offen). Darum sabotierten Saboteur (≈ 18) und Image (≈ 14) noch fast gleich oft.
- t9 gegen t8 (16 Spiele, rotiert): Tag 28 +0,41 ± 0,44 für t9 (n. s.), 11 von 16 Siegen; Image +3,1, Kredit −148 k*, aiTickMs +0,10 ms je Minute* (Mehrkosten; Ursache nicht gemessen).
- Betty-Liebe Tag 28 nach Hauptstil, t9 (t8): Image 1334 (907), Producer 1195 (708), Specialist 826 (543); Growth 548 (780), Saboteur 602 (738) – steigt bei Betty/Image-Gewicht, sinkt bei Geld-Stilen (Geschenke der anderen senken die eigene Liebe).
- Sabotage trifft in 64 % der Fälle den Marktanteils-Führer des Vortags (Zufall: 33 %).
- 4 × t9 hard (12 Spiele): Score je Hauptstil Growth +0,61, Saboteur +0,33, Producer −0,04, Expander −0,06, Specialist −0,46, Image −0,53; t8 zum Vergleich Image −0,42, Producer +0,44. Kein Stil hoffnungslos, Image bleibt der schwächste.
- Klassik (4 × t9, 3 Tage): 0 Lua-Fehler, 0 Fehlerzeilen. Die alten Fehler `AIEngine.lua:315/310` stammten aus dem Klassik-Zweig vor 1147f4d3 (Nil-Schutz der Raum-Ereignisse) und treten nicht mehr auf.

**Offen:** Serien mit dem Endstand wiederholen (Sabotage je Welle, Rechenzeit). `TaskSchedule.lua:2861 GetBlocks` (nil) seit Task 7, 1 Lauf mit 4 Lua-Fehlern; t8-Serie hatte 1 Hänger (alte KI).

**Korrekturrunde 1 (Sabotage einmal je Terrorwelle, gemeinsame Entscheidung von Nachrichtenagentur und Schilderprüfung):**
- t9 gegen t8 (16 × 28): +0,37 ± 0,41 für t9 (n. s.), 12 von 16 Siegen; aiTickMs jetzt n. s. (−0,01).
- Sabotagen je KI über 28 Tage: Saboteur 6–7, Image 1–2 (vorher 18 zu 14); 65–69 % treffen den Führenden.
- 4 × t9 hard: Score je Hauptstil von +0,29 (Saboteur) bis −0,24 (Expander, Specialist); kein Stil hoffnungslos.
- Klassik 4 × 3 Tage: 0 Lua-Fehler, aber 2 Spieler-Tage mit je 1 Ausfallstunde (offen).
- Image-Einheit der Betty-Deckelung geprüft: Prozent (0–100), passt zur Engine.

## 2026-11-29 – Task 10: Spielwissen und Erfahrung

**Umsetzung** (Abschnitt GAME KNOWLEDGE in `AIEvaluate.lua`, Schalter je Skill in `AISkill.PRESETS`, `AISkill.Uses` mit Rückfall auf das Preset für alte Spielstände)
- Aktualitätsverlust nach Quote statt fester 28 % (`TopicalityKeep`, Genre- und Flag-Abnutzung aus `programmedatamods.xml`); im Lizenzwert Schritt für Schritt je Ausstrahlung.
- Vorhersage mit der Nachrichtensendung derselben Stunde und Sequenz-Effekt (wie die Engine); für künftige Stunden die letzte eigene News-Attraktivität.
- Gegner je Zielgruppe: Profil aus dem öffentlichen Publikum je Sender und Zielgruppe (neue API `GetPastAudienceTargetGroup`), an den Predictor über `SetTargetGroupAttractionString`. Nischen-Faktor 0,9–1,15, Specialist am stärksten. Genre-Gewohnheiten der Gegner (`GetPastProgrammeGenre`) senken den Lizenzwert stark belegter Genres.
- Zuschauerfluss: geplanter Vorgänger geht in Vorhersage und Wert ein (Cache nach Vorgänger).
- Kopf-an-Kopf (nur hard): Spitzenfilm bleibt für den späteren Primetime-Slot, wenn er dort viel mehr bringt.
- Trailer: Ziel ist der eigene Primetime-Film, dem der Trailer am meisten bringt (Engine-Formel, Abklingen 22 %/Tag); im Lizenzwert +8 % für die erste Primetime-Ausstrahlung.
- Erfahrung: Fehler je Genre × Stundenklasse × Zielgruppe, am Spieler gespeichert, begrenzt (0,5–2, ab 3 Beobachtungen).
- Bench: `<csv>.decisions.csv` (Käufe nach Wertklasse, Tausch, Werbung, Trailerplan, Kopf-an-Kopf, Infomercial-Ende).
- Fehler: `GetBlocks` nil abgesichert; undefiniertes `oldSpot`; Infomercials, deren Vertrag vorher voll wird, werden nicht mehr geplant bzw. ersetzt.
- Skill: easy nur Trailerplan; normal alles außer Fluss und Kopf-an-Kopf; hard alles.

**Tests:** test_knowledge.lua (8 Tests), Lua 87/87 grün; gesamt 123 Tests, 11 bekannte alte Fehler.

**Bench (24 × 28 Tage, rotiert, 24h-Modus)**
- t10 gegen t9 (hard): +0,567 ± 0,334 für t10 (signifikant), 18 von 24 Siegen; Betty, Reichweite, Image, Gesamtanteil signifikant besser. aiTickMs +0,18 ms je Minute (signifikant, Mehrkosten).
- t10 gegen Referenz: +1,007 ± 0,239 (signifikant), 21 von 22 Siegen.
- hard gegen normal: −0,09 ± 0,35 (n. s.) – Fluss und Kopf-an-Kopf bringen keinen messbaren Vorteil.
- Abstürze/Hänger: je 1 Absturz (0xC0000005) und 1 Hänger in hard-vs-normal und vs-Referenz (Dumps in `D:\AIPC\tvtower-aibench\t10\*\dumps`), Ursache nicht untersucht.
- Klassik (8 × 3 Tage): 0 Lua-Fehler; noch 2 Spieler-Tage mit je 1 Ausfallstunde (vorher Ursache Infomercial um 00:00; teilweise behoben).

**Offen:** Absturz/Hänger-Dumps prüfen; Rest-Ausfälle Klassik; altes `TaskMovieDistributor.lua:920 isAvailable` (nil) einmal gesehen; Rechenzeit +0,18 ms.


**Korrekturrunde 1 (Task 10)**
- Abstürze und Hänger (I-3): Alle 4 Dumps sind mit `symbolize.py` aufgelöst.
  - Absturz 1: `isRoomUnused → TRoomBase.isOccupant → TRoomCollection.GetInstance` (game.room.bmx:28) im KI-Thread.
  - Absturz 2: `of_setAdvertisementSlot → ProgrammePlanner.onChangeProgrammePlan → CheckObservedFigureInRoom`, ein UI-Ereignis, das aus dem KI-Thread ausgelöst wird.
  - Hänger: `PlayersOnMinute` (main.bmx:5674) bzw. `OnMinute`/Finanzen im Hauptthread.
  - Alle vier Signaturen sind aus Projekt 3 bekannt (Task 4/5). Keine Task-10-API steht im Stack. Nicht behoben.
- Rechenzeit (I-2): Zwischengespeichert werden jetzt
  - die Zielgruppen-Strings je Gegner und Stunde,
  - `ContractEndsBefore` je Spielminute,
  - die Zielgruppenanteile je Publikumsobjekt.
- Messung je Schalter (16 × 14 Tage, Durchschnitt aiTickMs):

| Lauf | t10 | ohne Schalter | t9 |
|---|---|---|---|
| normal | 0,451 | ohne Cut 0,472; ohne Trailerplan 0,490 | 0,459 |
| hard | 0,548 (vorher 0,579) | ohne Fluss 0,539; ohne Gegner-Zielgruppen 0,490 | 0,459 |

  - normal liegt auf t9-Niveau.
  - Bei hard bleiben etwa +0,09 ms Mehrkosten, fast ganz durch die Gegner-Schätzung je Zielgruppe.
- Skill (I-1): Die Diagnose hard − normal zeigt einen Primetime-Anteil von −0,26 z: Kopf-an-Kopf opfert den 20-Uhr-Slot.
  - Kopf-an-Kopf ist jetzt aus.
  - normal bekommt nur Quoten-Cut und Trailerplan; hard bekommt alles außer Kopf-an-Kopf.
  - `TrailerBeatsAd` ist entfernt.
- Serien (je 28 Tage):

| Serie | Ergebnis | Siege | Anmerkung |
|---|---|---|---|
| hard gegen normal (23 gültig) | +0,435 ± 0,376 für hard, signifikant | 14 von 23 | 1 Hänger (PlayersOnMinute, bekannt) |
| t10 gegen t9 (16 Spiele) | +0,323 ± 0,390, n. s. | 12 von 16 | aiTickMs +0,17*, gemessen vor dem letzten Cache |
| Klassik (4 × 3 Tage) | 0 Lua-Fehler | – | 3 Ausfallstunden (offen) |

## 2026-12-01 – Genre-Beliebtheit bewegt sich stärker (Wunsch Manuel)

Ziel: Die Beliebtheit der Film-Genres soll sich über die Zeit stärker ändern. Messung: neue Zeile `genre day N` im Bench-Log (Beliebtheit/Langzeitwert je Genre), dazu Summe der Änderungen durch Ausstrahlungen und durch das 12-h-Update. Ausgewertet nur Film-Genres 0–18, je 4 Partien × 28 Tage, 4 × hard.

| Variante | Zittern | Langzeit-Wechsel (komplett/ändern/anpassen, Spanne) | je Tag | je Woche | Spanne im Spiel | Abstand der Genres |
|---|---|---|---|---|---|---|
| g0 bisher | 6 | 1/8/18, ±20 | 3,3 | 9,1 | 32 | 16,8 |
| g1 alte Werte vor Task 8 | 15 | 2/15/25, ±35 | 5,6 | 16,2 | 51 | 22,3 |
| **g2 übernommen** | 6 | 3/20/30, ±35 | 5,6 | 17,6 | 53 | 21,3 |

g2: wenig Zittern, dafür öfter Trendwechsel, die einige Tage halten. Kontrolle 8 × 28 (hard/normal/easy/ref, 7 gültig, 1 Hänger): hard +0,65 ± 0,28 vorne; normal und easy tauschen, bei ±0,5–0,6 nicht aussagekräftig. Rechenzeit ist laut Manuel kein Abnahmekriterium mehr.

## 2026-12-01 – Task 11, Tuning-Runde 2 (Saboteur)

Saboteur: profitImage 25 → 15, Genre-Vorlieben Action/Thriller/Krimi 1,1. Alle Serien schon mit den neuen Genre-Werten.
- hard/normal/easy/ref (20 × 28): hard +0,595 ± 0,323, normal +0,002, easy −0,259, ref −0,338. hard nicht schlechter als Runde 1 (+0,561) → behalten.
- 4 × hard, Siege je Hauptstil (20 Spiele): Growth 7, Producer 4, Specialist 3, Image 3, Saboteur 2 (vorher 1), Expander 1 (vorher 2).
- 0 Lua-Fehler, 0 Ausfallstunden, 0 Pleiten, keine Abstürze/Hänger.
- Offen: Expander knapp unter 2 Siegen (Rauschen möglich); easy liegt knapp über der Referenz (Plan: easy < ref).

## 2026-12-16 – Task 11, Tuning-Runde 3 (Expander, easy) und Abnahme

Änderungen (Serien r4, je 28 Tage, Bench-Exe vom 2026-12-01):
- Expander: expansionDrive 10 → 8, profitImage 30 → 20. Grund aus r3: Expander hatte die meisten Schulden (362 000 Kredit), die niedrigste Primetime-Quote (0,214) und trotzdem nicht mehr Reichweite als die anderen.
- easy: mistakeRate 0,25 → 0,35 – **zurückgenommen**, kein messbarer Effekt (easy −0,017, normal −0,125, beides im Rauschen).

| Serie | Ergebnis | Kriterium |
|---|---|---|
| hard gegen Referenz (19 gültig) | +1,168 ± 0,339, signifikant, 16 Siege (r1 +1,056) | erfüllt (> 2 × KI-Halbbreite) |
| hard/normal/easy/ref (20) | hard +0,679, easy −0,017, normal −0,125, ref −0,537 | hard vorn, normal ≥ ref erfüllt; normal > easy und easy < ref **nicht** |
| 4 × hard, Siege je Hauptstil (18 gültig) | Producer 6, Image 4, Saboteur 3, Expander 2, Specialist 2, Growth 1 (nur 6 Partien) | fast erfüllt; Growth hatte in r3 7 Siege, Rauschen der Stilverteilung |
| Klassik (5) | normal +0,750, hard +0,399, ref −0,574 | 0 Lua-Fehler, 0 Ausfallstunden der neuen KI |
| Spielstände Tag 1/10/25 (je 3) | neue KI vor der Referenz außer hard ab Tag 10 (n = 3, KI ±0,8–1,7) | nicht aussagekräftig |

- Lua-Fehler 0 in allen Serien. Hänger: 1 (vsref) und 2 (styles), Signaturen nicht neu untersucht.
- Ausfallstunden der neuen KI: 3 Spieler-Tage in hne (6, 17, 4 h; 2 × normal, 1 × easy), keine Krise, Geld vorhanden. Gleiches Muster schon in r0 (4 Tage) und r2 (3 Tage), also nicht durch Runde 3. Ursache offen.
- aiTickMs +0,48 ms gegenüber der Referenz (signifikant); laut Manuel kein Abnahmekriterium mehr.
- hard > normal > easy: hard ist in jeder Serie klar vorn. normal und easy liegen seit Runde 1 im Rauschen voneinander (r1 normal vorn, r3 normal vorn, r4 easy vorn); easy schlägt die Referenz. Mit dem Wunsch „easy nutzt alle Spielfunktionen" (7c522aaa) reichen Denkpausen und Fehler allein nicht, um easy unter die Referenz zu drücken.
- Tests: Lua 88/88 grün, gesamt 123 Tests, nur die 11 bekannten alten Fehler. GUI-Build OK.

## 2026-12-16 – easy schwächer (Wunsch Manuel) und Dauer bis zum Betty-Sieg

**easy** (hard/normal/easy/ref, je 20 × 28 Tage):

| Variante | hard | normal | easy | ref | easy-Ausfallstunden |
|---|---|---|---|---|---|
| vorher (r4) | +0,679 | −0,125 | −0,017 | −0,537 | 17 |
| e1: ohne Slot-Verbesserung | +0,593 | +0,118 | −0,228 | −0,483 | 0 |
| e2: e1 + ohne Trailerplan, mistakeRate 0,5 | +0,645 | +0,038 | −0,255 | −0,481 | 14 |
| **e3 übernommen:** e1 + ohne Trailerplan, brainSpeed 2, Schwelle 25, Rauschen 0,5 | +0,517 | +0,053 | −0,328 | −0,242 | 33 |

e3 erfüllt hard > normal > easy und easy < ref. Ausfallstunden easy: 33 in 532 Spieler-Tagen (normal in derselben Serie 15, also nahe am Rauschen). Lua 88/88, gesamt 11 bekannte Fehler.

**Betty-Sieg** (Mission „Betty 100 %" = 10 000 Punkte; 8 × 240 Tage, 4 × hard; 5 gültig, 2 Hänger, 1 Absturz):
- Erster Spieler bei 10 000 an Tag 113, 114, 115, 132, 132 (Mittel ≈ 121, rund 4 Monate).
- Bester Wert an Tag 28: 760–2310, an Tag 56: 2650–5170.
- Geschenke: der spätere Sieger gab bis Tag 135 rund 30 Geschenke für zusammen ≈ 190 000 – bei 20–75 Mio. Geld auf dem Konto ab Tag 60.

## 2026-12-16 – Siegmodus (Schalter `aiPlayToWin`, Wunsch Manuel)

Schalter in `config/gamesettings/default.xml` (`<aiPlayToWin value="0"/>`, Standard aus), kombinierbar mit jeder Stufe; Lua `TVT.GetAIPlayToWin()`, Bench `aiPlayToWin<N>`. Mit Schalter wechselt die KI in die Phase „win", sobald die Grundlagen stimmen (nicht early, keine Krise, Geld − Kredit ≥ 1 Tag Fixkosten + 0,5 Mio.; bleibt bis zur Hälfte davon). Phase „win": Betty-Gewicht 3, Geld 0,5; Kultur in Sendungen (BettyFactor bis ±1,5), Kultur-News ×3, Kultur-Drehbücher ×1,5; Geschenke ohne Image-Grenze, Reserve 1 statt 2 Tage Fixkosten; vormittags zuerst das Abendessen des Tages. Neue CSV-Spalten `winDay`, `bettyDinners`.

Serien je 8 × 150 Tage, hard; „one" = 1 × Siegmodus gegen 3 × ohne (Sitz rotiert):

| Variante | Start Siegmodus | Siegmodus zuerst bei 100 % | Tag (Siegmodus) | Abendessen win / andere |
|---|---|---|---|---|
| w1: Start bei 5 Tagen Fixkosten + 1 Mio., Abendessen ×10 immer | Tag 84–131, größtes Sendernetz nie | 1/7 | 126 | ≈ 33 / 37 |
| w2: Start 1 Tag + 0,5 Mio., ohne Abendessen-Bonus | Tag 10–22 | 4/8 | 78, 96, 96, 106 | 8–28 / 40–50 |
| **w3 übernommen:** w2 + vormittags zuerst Abendessen, Reserve 1 Tag | Tag 10–22 | 4/6 | 72, 81, 99, 114 | 23–40 / 30–51 |
| w4: w3 + abends Abendessen für den nächsten Tag | Tag 11–22 | 4/6 | 62, 77, 86, 106 | 26–43 / 29–49 |

- Ohne Siegmodus ist der erste Spieler meist an Tag 110–135 bei 100 %. Der Siegmodus führt an Tag 60 deutlich (≈ 5 000–9 700 gegen 1 000–4 700) durch teure Geschenke (1,3–2,2 Mio.), danach holen die anderen über die Abendessen-Kette auf (jedes eigene +10 %, spät ≈ 700 Punkte, senkt zugleich die Liebe der anderen; nur eines pro Tag für alle Sender).
- w1: Abendessen ×10 immer blockierte alle anderen Geschenke (nur eins tragbar, Betty lehnt das zweite Abendessen des Tages ab).
- w4 brachte nicht mehr Abendessen (Mittel 33 gegen 32) → zurückgenommen.
- Kontrolle Schalter aus (w1-hne, 19 × 28): hard +0,561, normal +0,299, easy −0,350, ref −0,510 – wie e3.
- Abstürze/Hänger in 150-Tage-Partien 1–2 von 8 je Serie, auch ohne Siegmodus (betty-long, w1-hne). Einmal Lua-Fehler `TaskMovieDistributor.lua:920` (`isAvailable` nil), alt, nicht angefasst.
- Tests: Lua 98/98, gesamt nur die 11 bekannten Fehler.

## 2026-12-17 – Siegmodus nachgemessen, Stars, Hänger und Abstürze

**Siegmodus** (1 × Siegmodus gegen 3 × ohne, 150 Tage):
- w5 (Stand wie committet, neue Seeds, 7 gültig von 10 fertigen; Reihe bei Speicherknappheit vom System abgebrochen): Siegmodus 6/7 zuerst bei 100 %, Tag 68, 70, 81, 86, 88, 96; einmal nie (ohne Siegmodus erster an Tag 126).
- w6: dazu Abendessen ab 16 Uhr für den nächsten Tag und vor Bettys Tür warten (Betty nur 9–16 Uhr im Büro). 6/9 zuerst, Tag 84–103; Abendessen 30–39 wie ohne → **zurückgenommen**.

**Stars bei Eigenproduktionen** (`sm_PlanProduction`): vor jedem Besetzungs-Versuch bekommt der Produzent die Darsteller der eigenen bisherigen Produktionen (Lizenzen im Besitz, `producerID` = Spieler) als Favoriten. Neue CSV-Spalten `castSlots`, `castReused`. w6: 35–45 % der Rollen an Leute früherer eigener Produktionen, 10–44 Produktionen je KI in 150 Tagen.

**Hänger und Abstürze** (Berichte mit Update-Thread-Zustand, `symbolize.py`, Symboltabelle für `??`):
- Hänger w5 run003: unbehandelte BlitzMax-Ausnahme in einem KI-Ereignis → `bbExThrow` → `exit` → `EndGraphics` → `SDL_DestroyWindow` aus dem KI-Thread → hängt. Behoben: `HandleAIEvent` fängt Ausnahmen, loggt sie als Fehler und zählt sie als KI-Fehler. In w6 zweimal gefangen („Unknown Event id 965247", „FillScoresFromString: Invalid serialized string").
- Hänger w5 run009 und Absturz w4 run002: KI-Thread in `st_StartProduction` → `CalculateCastFit` → `GetFinishedProductionProgrammeDataList` (`TList.Sort` endlos bzw. Zugriffsfehler).
- Abstürze w3, w6: KI-Thread in `isRoomUnused`/`doLeaveRoom` → `TRoomBase.isOccupant` → `MapContains` (Zugriffsfehler).
- Gemeinsame Ursache: Lua läuft im KI-Thread und ruft Spielfunktionen auf, während der Hauptthread dieselben Daten ändert (Caches, Raum-Belegung). Behoben am 2026-12-19 (Spieldaten-Sperre `TWorldLock`, siehe unten).

## 2026-12-19 – Siegmodus schneller: das Abendessen-Rennen um 9 Uhr

Messung: 1 × Siegmodus gegen 3 × ohne, hard, Sitz rotiert, Seeds 14000–14003, Partie endet beim ersten Spieler mit 10 000 Liebe (`stopAtLove`). Neue Bench-Spalten `loveProgramme`, `loveNews`, `cultureBlocks` und eine Logzeile je Tag, wer welches Geschenk wann gab.

**Befund (b0 = Stand vorher):** Betty öffnet um 9:00. Alle KIs brachten ihr Abendessen zwischen 9:02 und 9:16, die Siegmodus-KI bekam es an etwa jedem vierten Tag. Oft war sie zuerst da, trug aber ein Buch vom Vortag (nur ein Geschenk tragbar, ein zweites Buch am Tag lehnt Betty ab). Nach Ring und Sportwagen an zwei Tagen (Reserve 1 Tag Fixkosten) folgte eine Geldkrise, in der sie gar nichts schenkte, auch kein Abendessen für 500.

| Variante | gültig | Siegmodus zuerst | Tag (Siegmodus zuerst) | Abendessen Siegmodus / andere |
|---|---|---|---|---|
| b0: Stand vorher | 7 | 4/7 | 72, 80, 86, 92 (Mittel 82,5); sonst ohne Siegmodus 99, 123, 134 | 13–39 / 7–41 |
| b1: Kultur-Punkte mit festem Geldwert statt Anteil am Werbegeld | abgebrochen | – | – | Sendungs-Liebe bis Tag 55 nur 20–450 statt 1 200–2 700 (Erotik/Trash kaum noch bestraft) |
| b2: alte Bewertung + fester Geldwert ×3 | 1 (abgebrochen) | 1/1 | 86 | wie b0 |
| **b4:** b2 + Abendessen-Rennen und Geschenk-Regeln | 15 | 15/15 | 41–50, einmal 62 (Mittel 45,9) | 38–43 / 0–9 |
| **b5 übernommen:** b4 ohne den festen Geldwert für Kultur | 15 | 15/15 | 39–53 (Mittel 45,1, Median 44) | 36–44 / 0–5 |

Übernommen (nur mit Schalter `aiPlayToWin`, in jeder Phase, auch in der Krise):
- **Abendessen-Rennen** (`TaskBetty.IsDinnerRace`): mit dem Abendessen in der Hand ab 8:40 zu Bettys Tür (Priorität 1000, `ForceNextTask` um 8:40), dort bis 25 min vor dem geschlossenen Büro warten und jede Minute versuchen (`AIJobGoToRoom` liest `WaitBlockedMinutes`, `GoToRedoMinutes` der Aufgabe; Standard 10/10 wie vorher). Ergebnis: Abendessen um 9:01–9:03.
- **Geschenk-Regeln** (`TaskBetty.WinPresentRule`): vor 9 Uhr und ab 16 Uhr nur das Abendessen (für die nächste Öffnung), vormittags zuerst das Abendessen, sonst andere Geschenke, aber nie das Abendessen (abgelehnt trüge es die KI den ganzen Tag) und kein zweites Buch am Tag.
- **Abendessen ohne Reserve und auch in der Krise** (`WIN_PETTY_PRESENT_PRICE` 1000).
- Reserve nach Geschenken im Siegmodus wieder 2 Tage Fixkosten (wie sonst; `WIN_PRESENT_RESERVE_DAYS` entfällt).

Nicht übernommen: fester Geldwert für Betty-Punkte von Sendungen (b1, b2, b4 gegen b5: kein Gewinn).

- Liebe der Siegmodus-KI beim Sieg (b5, Tag ≈ 45): Sendungen 1 000–3 000, Nachrichten 800–1 500, der Rest aus Geschenken, davon die Abendessen-Kette ≈ 6 000 (100 × (1,1^n − 1)).
- Sitz 1 gewinnt etwas später (b5: 46–53, sonst 39–46). Ursache nicht untersucht.
- Kontrolle Schalter aus (b4-hne, 20 × 28, Seeds wie w1-hne): hard +0,606, normal +0,196, easy −0,348, ref −0,454 – wie w1-hne (+0,561, +0,299, −0,350, −0,510).
- Abstürze: b4 1 von 16 (KI-Thread in `st_StartProduction` → `CalculateCastFit` → `GenerateProducedProgrammesCache`, bekannte Thread-Ursache), b5 1 Hänger von 16 (Hauptfaden um 6:00 an Tag 9, alle KIs untätig; nicht ausgewertet).
- Tests: Lua 101/101, gesamt nur die 11 bekannten Fehler.
- 4 × Siegmodus (b6-all, abgebrochen nach 5 von 8): erster bei 100 % an Tag 90, 106, 109, 134, 1 Absturz, kein Hänger. Alle warten um 9:00 vor Bettys Tür und teilen sich die Abendessen; wer verliert, trägt das abgelehnte Abendessen den Tag über (die Lua-API kann kein Geschenk zurückgeben) und schenkt nichts anderes.

## 2026-12-19 – Kultur hilft im Siegmodus, Spieldaten-Sperre, Betty-Aufgabe

Messung wie oben (1 × Siegmodus gegen 3 × ohne, hard, Sitz rotiert, Seeds 14000–14003, `stopAtLove` 10 000). Neue Lua-Zähler in `decisions.csv`: `cultureOffer`, `culturePayable`, `cultureBuy` (Filmhändler), `raceWithDinner`, `raceNoDinner` (8:40 im Siegmodus), `dinnerBuy`.

**Kultur kam nie zur Bewertung (c0, 8 × 40 Tage):** je KI ≈ 380 Kultur-Angebote gesehen, nur ≈ 23 im Preisrahmen, ≈ 11 gekauft – Siegmodus wie ohne. 94 % der Kultur-Lizenzen fielen an den Preisgrenzen heraus (`JobBuyMovies:CheckPrice`: Budget/Höchstpreis; `TaskMovieDistributor:AppraiseWithLimits`: Höchstpreis je Film und Block, sonst `allowed = false`). Darum brachte der feste Geldwert für Kultur in b1/b2 nichts.

Übernommen (nur Phase „win"):
- `TaskMovieDistributor.WinCultureOverBudget`: Kultur darf über Budget und beide Preisgrenzen, höchstens Geld / 2,5 (wie eine Serie über Budget); die Geldreserve (`CanAfford`) gilt weiter.
- `AIEvaluate.WinLoveValue` in `ProgrammeValue`: zusätzlich zum Anteil am Werbegeld die Liebe selbst, Betty-Punkte × Stundenfaktor × `MONEY_PER_LOVE` × Betty/Geld-Verhältnis (wie bei Geschenken). Nur positive Punkte; Erotik/Trash bleiben über `BettyFactor` bestraft (der Fehler von b1).

**Spieldaten-Sperre (`source/game.worldlock.bmx`):** Ursache der Abstürze im KI-Thread: `PopNextEvent` nimmt das Ereignis vor dem Abarbeiten aus der Warteschlange, die Minuten-Abstimmung (`DEV_SYNC_AI_ON_TIME`) sah eine leere Schlange und ließ das Spiel weiterlaufen, während die KI ihr letztes Ereignis (meist `OnMinute`) noch rechnete. Jetzt hält der Hauptthread `TWorldLock` ab Beginn der Spielschleife; der KI-Thread nimmt ihn für seine Ereignisse (`TAI.CallUpdate`, Merker `_busy`). Freigegeben wird er nur in `TAiBase.WaitForIdle` (Ende jeder Schleifenrunde, Minuten-/Sekunden-Abstimmung, vor dem Speichern mit 5 s Zeitlimit, `Stop`). Spiel und KI ändern die Daten nie gleichzeitig. Die beiden Caches, die bisher nur der Hauptthread bauen durfte (`_GetLicencesGUID`, `_GetAllAntennasLayer`), baut jetzt auch ein KI-Thread, der die Sperre hält (sonst Verklemmung). Tempo gleich (≈ 7 s je Spieltag bei 6–8 Partien parallel).

**Betty-Aufgabe (c1–c3 zeigten es; Fehler galt für alle KIs):** Mit der Sperre kaufte die Siegmodus-KI das Abendessen nur noch an jedem zweiten Tag (`raceNoDinner` ≈ die Hälfte; c2 = alte KI b5 mit neuem Spiel: Tag 58–81). Zwei Fehler in `TaskBetty`:
- `TargetRoom` blieb Bettys Büro vom letzten Start; ab 17:00 ist es zu, `AITask.RecalcPriority` setzte die Priorität für den Einkauf im Supermarkt auf 0,2–0,4. Jetzt setzt `TaskBetty:RecalcPriority` das Ziel nach dem, was die KI trägt (`TargetRoomFor`), außer während die Aufgabe läuft.
- `PlanPresent` plante je `minutesGone / 60`, nicht je Uhr-Stunde; die Regel „ab 16:00 das Abendessen" griff oft erst spät. Jetzt `HourStamp(Tag, Stunde)`.

| Reihe | Stand | gültig | Siegmodus zuerst | Sieg-Tag | Sendungs-Liebe | Kultur-Käufe Siegmodus / andere |
|---|---|---|---|---|---|---|
| b5 | vorher | 15/16 (1 Hänger) | 15/15 | 39–53, Mittel 45,1 | ≈ 1 650 | – |
| c1 | + Sperre + Kultur | 16/16 | 16/16 | 53–72, Mittel 62,6 | ≈ 2 300 | – |
| c2 | KI b5 + Sperre | 8/8 | 8/8 | 58–81, Mittel 64,6 | – | – |
| c4 | c1 + Betty-Aufgabe | 16/16 | 16/16 | 42–50, Mittel 45,1 | 1 945 | 15 / 12 |
| **c5 übernommen** | c4 + Kultur auch über die Bewertungs-Preisgrenze | 16/16 | 16/16 | 39–52, Mittel 43,8 | 2 926 | 26 / 9 |

- Kontrolle Schalter aus (c5-hne, 20 × 28, Seeds wie b4-hne): hard +0,550, normal +0,123, easy −0,216, ref −0,457 – wie b4-hne (+0,606, +0,196, −0,348, −0,454).
- Abstürze/Hänger: 0 in 84 Partien (c1–c5, c5-hne); vorher etwa 1 je 16.
- Tests: Lua 104/104, gesamt nur die 11 bekannten Fehler.

## 2026-12-19 – Abendessen-Kette reißt nicht mehr ab

Befund c5: die Siegmodus-KI gab das Abendessen schon ab Tag 1–2, verpasste aber im Mittel 3,5 Tage je Partie, oft mehrere am Stück, an Tagen außerhalb der Phase „win" (Geld knapp, Kredit hoch). Ursachen: `PresentWorth` begrenzte außerhalb von „win" die Liebe auf 1,5 × Image (eine Annahme; im Spiel abgeschaltet), und der Einkauf hatte dort nur die normale, niedrige Priorität.

Übernommen (nur mit Schalter `aiPlayToWin`, in jeder Phase):
- `PresentWorth`: keine Image-Grenze mit Schalter.
- `TaskBetty.IsDinnerBuy` / `DINNER_BUY_PRIORITY` 200: mit leeren Händen und dem Abendessen als geplantem Geschenk hohe Priorität für den Einkauf (nicht bei gesperrtem Supermarkt).

| Reihe | gültig | Sieg-Tag | Abendessen Siegmodus / andere |
|---|---|---|---|
| c5 | 16/16 | 39–52, Mittel 43,8 | 34–43 / 0–6 |
| **c6** | 16/16 | 35–42, Mittel 39,2 | an jedem Tag / 0–1 |

Langfristig (c5-long gegen c6-long, 8 × 90 Tage ohne Stopp, Seeds 14000–14001), Mittel der Siegmodus-KI:

| Tag | Reinvermögen c5 / c6 | Reichweite c5 / c6 | Prime-Anteil c5 / c6 |
|---|---|---|---|
| 30 | 4,8 / 5,0 Mio. | 7,6 / 7,4 Mio. | 0,221 / 0,200 |
| 60 | 21,2 / 17,2 Mio. | 44,8 / 46,1 Mio. | 0,191 / 0,172 |
| 90 | 83,8 / 85,1 Mio. | 70,5 / 70,8 Mio. | 0,207 / 0,204 |

Kein Nachteil auf lange Sicht (Unterschiede im Rauschen, keine Pleite). Beide Siegmodus-Stände liegen wirtschaftlich deutlich hinter den KIs ohne Schalter (Tag 90 Reinvermögen ≈ 85 gegen ≈ 159 Mio., Score −0,6 bis −0,7 gegen +0,2): der Preis des Siegmodus, nicht der Abendessen-Änderung. In den langen Partien Sieg-Tag 41,0 (c6) gegen 45,1 (c5). Abstürze: 0 in 32 Partien. Tests: Lua 105/105.

Handtest 2026-12-20: normales Spiel mit Bild (Release-Build mit Spieldaten-Sperre) gestartet, gespielt, gespeichert und geladen. Läuft.
