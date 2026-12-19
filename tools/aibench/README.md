# KI-Benchmark (AI-vs-AI-Serien)

Werkzeug, um KI-Versionen gegeneinander spielen zu lassen und ihre Stärke
statistisch zu vergleichen. Im normalen Spiel ist es aus.

## Bestandteile

| Datei | Zweck |
|---|---|
| `source/gameDebug/game.debug.aibench.bmx` | Harness im Spiel (per `Include` in `main.bmx`, aktiv nur mit Env `TVT_AI_BENCH`) |
| `tools/aibench/run_series.ps1` | startet n Partien, bis zu `-Parallel` gleichzeitig, rotiert Sitzplätze, trennt ungültige Läufe aus |
| `tools/aibench/evaluate.py` | z-Scores, Score, Mittelwert ± 95-%-KI je Gruppe, lässt ungültige Läufe weg |
| `source/game.crashreport.c/.bmx` | Absturzberichte (immer an) und Hänge-Wächter (nur Bench), siehe unten |
| `tools/aibench/configs/*.xml` | Bench-Konfigurationen (smoke, speed, ref-vs-ref, current-vs-ref, classic, phases, from-save) |

## Ablauf einer Partie

`TVT_AI_BENCH=<bench.xml>` gesetzt → das Spiel

1. startet aus dem Hauptmenü eine Einzelspieler-Partie (wie der Start-Knopf des
   Einstellungs-Bildschirms, ohne Klick) oder lädt `savegame`,
2. setzt in `GameRules.devConfig` **nur im Speicher** `playerAIScript<N>`,
   `aiStyles<N>` und `DEV_SYNC_AI_ON_TIME` (`config/DEV.xml` bleibt unberührt),
3. setzt die KI-Stärke je Spieler (`aiSkill<N>`, Wirtschaft der KI bleibt „normal"),
4. schaltet Spieler 1 auf KI, Ingame-Hilfe/Autosave/Ton aus, Zeitraffer auf `speed`
   (mit `ups` Updates pro Sekunde), Zeichnen aus (`renderFps` 0), KI-Logdateien aus
   und App-Log nur Warnungen/Fehler (`quietLog` 1),
5. schreibt um 02:00 jedes Tages je Spieler eine CSV-Zeile für den abgelaufenen Tag,
6. speichert an `saveAtDays` nach `saveDir` und beendet sich nach `days`.

Nebenbei entsteht `<outCsv>.log` mit Startdaten und Echtzeit je Spieltag.

## Bench-XML

```xml
<aibench>
	<days value="28" />                <!-- Spieltag (seit Spielstart), nach dem beendet wird -->
	<outCsv value="D:/AIPC/tvtower-aibench/x/x.csv" />
	<broadcastMode value="0" />        <!-- 0 = 24h, 1 = klassisch -->
	<savegame value="..." />           <!-- optional: Spielstand statt neuer Partie -->
	<aiScript2 value="D:/AIPC/tvtower-ai-reference/res/ai/DefaultAIPlayer/DefaultAIPlayer.lua" />
	<aiName2 value="reference" />      <!-- Spalte "script"; ohne aiScript: "current" -->
	<aiSkill1 value="hard" />          <!-- easy/normal/hard, Standard normal -->
	<aiStyles1 value="Image/Growth" /> <!-- erzwungene Spielwege, sonst aus der Spiel-ID -->
	<seed value="1000" />              <!-- Zufallsbasis der Engine, 0 = zufällig -->
	<speed value="24000" />            <!-- Zeitfaktor (Standard 24000), siehe Tempo -->
</aibench>
```

Weitere optionale Werte: `run`, `rotate` (setzt `run_series.ps1`), `syncAI`
(Standard 1: das Spiel wartet jede Minute, bis alle KIs ihre Ereignisse
abgearbeitet haben – so hinkt keine KI bei hohem Tempo hinterher),
`renderFps` (0 = gar nicht zeichnen), `ups` (Standard `speed*60/1000`),
`quietLog` (1), `saveAtDays` (z. B. `1,10,25`), `saveDir`
(`D:/AIPC/tvtower-ai-saves`), `saveName` (`phase`), `freshAI` (1: geladene
Spielstände bekommen frisch gestartete KIs), `startYear` (1985),
`maxRealMinutes` (0 = aus), `watchdogSeconds` (60, 0 = aus; siehe
Absturz- und Hängeberichte), `hourlyCsv` (CSV je Spieler und Spielstunde:
Programm/Werbung gesendet, Publikum, Verträge bis dahin, KI-Ticks; setzt
`run_series.ps1` je Lauf auf `csv/runNNN.hourly.csv`). Nur für Tests:
`debugCrash` (Tag, an dem das Spiel um 02:00 abstürzt) und `debugHang`
(`main:<Tag>` oder `ai:<Tag>`: Hauptschleife bzw. nächstes KI-Ereignis hängt).

Sitzplätze: Spieler P spielt mit den Werten von Sitz `((P-1+rotate) mod 4)+1`.

### Erzwungene Spielwege

`aiStyles<N>` landet im Speicher-Dev-Config. Die aktuelle KI liest ihn in
`DefaultAIPlayer:initProfile()` über `TVT.GetForcedAIStyles()` – nur beim
Anlegen eines neuen Profils und nur, wenn ein gültiger Wert gesetzt ist; sonst
gilt die normale Zuteilung über `TVT.GetGameID()`. Die KI meldet die benutzten
Spielwege über `MY.SetAIStringData("profileStyles", …)`; daraus stammt die
CSV-Spalte `styles` (`-` bei der Referenz-KI).

## CSV-Spalten

| Spalte | Bedeutung |
|---|---|
| `run, day, player` | Partie, Spieltag (Tage seit Spielstart), Spieler 1–4 |
| `script, skill, styles` | Name der KI, KI-Stärke, benutzte Spielwege |
| `money, credit` | Kontostand, Kredit |
| `netWorth` | Geld − Kredit + Verkaufswert der Sender + Verkaufswert der Lizenzen |
| `primeShare, totalShare` | Marktanteil unter den 4 Sendern (eigenes Programm-Publikum / Publikum aller), Mittel über 18–23 Uhr bzw. alle Sendestunden des Vortags |
| `image` | durchschnittliches Image |
| `reach` | Reichweite (Empfänger) |
| `bettyLove` | Bettys Zuneigung (`GetBetty().GetInLove`) |
| `contractsDone, contractsFailed` | erfüllte/geplatzte Werbeverträge (kumuliert) |
| `outageHours` | Sendestunden des Vortags ohne Programm |
| `luaErrors` | Lua-Fehler der KI (kumuliert, über Neustarts nach Bankrott) |
| `aiTickMs` | Echtzeit der KI-Ereignisse des Tages / Spielminuten-Ticks (ms je Minute) |
| `bankruptcies` | Bankrotte bis zu diesem Tag |
| `bettyPresents, bettySpend` | Geschenke an Betty (Anzahl) und ihr Preis (Summe), nur aktuelle KI |
| `sabotages, sabotageTargets` | Sabotagen (Terroristen-Schild umgehängt) und ihre Ziele als `Tag:Spieler;…`, nur aktuelle KI |
| `productions` | gestartete Eigenproduktionen, nur aktuelle KI |
| `winDay, bettyDinners` | Tag des ersten Wechsels in den Siegmodus (`-` nie, Schalter `aiPlayToWin`) und eigene Abendessen für Betty, nur aktuelle KI |
| `castSlots, castReused` | Rollen der geplanten Eigenproduktionen und davon an Leute früherer eigener Produktionen vergeben (Engine, `sm_PlanProduction`) |
| `loveProgramme, loveNews, cultureBlocks` | Betty-Punkte aus Sendungen und aus Nachrichten seit Spielstart (wie `TBetty` sie wertet, ohne Deckel bei 10 000) und gesendete Kultur-Programmblöcke (Engine) |
| `minutes, aiTicks, aiMaxQueue` | Spielminuten des Tages, davon von der KI verarbeitete Ticks, größte Ereignis-Warteschlange (Kontrolle fürs Tempo) |

KI-Rechenzeit: Spätere Aufgaben vergleichen `aiTickMs` aus dieser CSV
(gemessen in der Engine, `TAIBase.eventTimeTotal` / Ticks), und zwar nur
zwischen Serien mit gleichem `speed` und gleicher Parallelität – der Wert hängt
von beidem ab. Das Lua-interne `TicksTotalTime` der Jobs (`TaskSchedule.lua`)
ist nur eine Debug-Ausgabe, wird nicht exportiert und nicht verglichen.

## Serie starten

```powershell
cd D:\Entwicklung\Games\TVTower
pwsh tools/aibench/run_series.ps1 -Config tools/aibench/configs/ref-vs-ref.xml -Runs 20 -RotateSeats
python tools/aibench/evaluate.py D:/AIPC/tvtower-aibench/ref-vs-ref/ref-vs-ref.csv
```

- `-Parallel n` (Standard 10; wer nebenher am PC arbeitet, nimmt weniger) startet bis zu n Partien gleichzeitig. Jede läuft in
  `<OutDir>/instances/instK/` mit eigener Kopie der Exe und Junctions auf `res/`,
  `config/`, `docs/` des Spiels – `logfiles/` und `savegames/` (schreibt das Spiel
  neben die Exe) sind so je Instanz getrennt. Jeder Lauf schreibt seine eigene CSV
  (`csv/runNNN.csv`); fertige Läufe werden an die Serien-CSV (`outCsv`) angehängt.
- Das Spiel startet minimiert (`Start-Process -WindowStyle Minimized`), es gibt
  keine simulierten Eingaben.
- `-RotateSeats`: Lauf r nutzt `rotate = (r-1) mod 4`; Läufe einer Runde (4 Läufe)
  teilen sich den Seed (`seed + floor((r-1)/4)`), so spielt jede KI jeden Platz in
  derselben Welt. Ohne Rotation: `seed + r - 1`.
- Überschreiben: `-Runs`, `-Days`, `-Speed`, `-OutCsv`, `-Savegame`, `-SaveAtDays`,
  `-StartRun`, `-OutDir`, `-TimeoutMinutes`. Normale Vergleiche: 8 Läufe × 14 Tage;
  20 × 28 nur an Meilensteinen.
- Ausgaben je Serie: `configs/runNNN.xml`, `csv/runNNN.csv(.log)`,
  `logs/runNNN-errors.txt` (Kopie von `logfiles/log.app.error.txt` der Instanz),
  `dumps/runNNN-crash-…/hang-….dmp/.txt` (Berichte der Instanz, verschoben),
  `runs.csv` (Echtzeit, Exit-Code, Fehlerzeilen ohne Kopfzeilen, Timeout,
  letzter CSV-Tag, `valid`, Grund).
- **Ungültige Läufe:** gültig ist ein Lauf nur mit Exit-Code 0, ohne Timeout und
  wenn seine CSV den Zieltag (`days`) erreicht. Absturz (`crash (exit 0x…)`,
  z. B. 0xC0000005), Hänger (`hang`: Exit-Code 0x48414E47 vom Hänge-Wächter,
  oder `timeout`) und unvollständige Läufe kommen **nicht** in die Serien-CSV,
  auch nicht mit den Tagen vor dem Absturz (ein Absturz kann vom Zustand der
  KI kommen, dann sind auch ihre frühen Tage nicht vertrauenswürdig). Ihre
  Zeilen landen in `<serie>.invalid.csv`. Am Ende zeigt das Skript Absturz-,
  Hänger-, Timeout- und Unvollständig-Zähler und die Liste der Läufe.
- Ergebnisse gehören nach `D:\AIPC\tvtower-aibench\` (nicht ins Repo).

## Auswertung

`evaluate.py <csv...> [--days 14,28] [--group script,skill,styles]`

- Je Partie und Stichtag z-Wert jeder Kennzahl unter den 4 Spielern
  (Populations-Standardabweichung; ohne Streuung 0).
- `score = 0.30 z(netWorth) + 0.20 z(primeShare) + 0.10 z(totalShare) + 0.15 z(image) + 0.10 z(reach) + 0.15 z(bettyLove) − 1 je Bankrott`
- Gruppen (Standard Skript/Skill/Spielwege): erst Mittel der Gruppe innerhalb
  einer Partie (Spieler einer Partie sind nicht unabhängig), dann Mittelwert und
  95-%-Konfidenzintervall (Student-t) über die Partien, dazu Siege und mittlerer Rang.
- Treffen genau zwei Gruppen in jeder Partie aufeinander, wird die gepaarte
  Differenz je Partie mit KI ausgegeben – das ist die Zahl für „A ist stärker als B".
  Für ungleich zusammengesetzte Spielwege `--group script` (oder `script,skill`) nutzen.
- Ungültige Läufe lässt die Auswertung weg (gleiche Regel wie oben; sie liest
  `runs.csv` neben der CSV, auch das ältere Format ohne `valid`: Exit-Code 0 und
  kein Timeout) und nennt Anzahl und Grund. Zusätzlich fällt eine Partie an
  einem Stichtag heraus, wenn ihr nicht alle 4 Spielerzeilen vorliegen.
- `python tools/aibench/evaluate.py --selftest` prüft die Rechnung.

## Referenz-KI

Die heutige KI (Stand `a7808af8`, vor allen KI-Änderungen dieses Zweigs) liegt
eingefroren außerhalb des Repos:

```bash
mkdir -p /d/AIPC/tvtower-ai-reference
cd /d/Entwicklung/Games/TVTower && git archive a7808af8 res/ai | tar -x -C /d/AIPC/tvtower-ai-reference/
```

Bench-XML: `aiScript<N>` = `D:/AIPC/tvtower-ai-reference/res/ai/DefaultAIPlayer/DefaultAIPlayer.lua`
(Schrägstriche, keine Backslashes – der Pfad landet in einem Lua-String).
Die Engine setzt `CURRENT_WORKING_DIR` auf den Ordner des Skripts; alle
`dofile`-Aufrufe der KI (auch `../CommonAI/`) gehen relativ dazu, die
Referenz lädt also ihre eigenen Dateien. Sie nutzt noch
`TVT.getBroadcastedProgrammeQuality` (in der Engine erhalten) – gewollt, als
harte Messlatte.

## Phasen-Spielstände

`saveAtDays` speichert am Ende der genannten Tage (um 02:00; im klassischen
Modus erst, sobald Speichern erlaubt ist) nach `saveDir/<saveName>-dayNNN.zst`.
`run_series.ps1` hängt die Laufnummer an (`<saveName>-runNNN-dayNNN.zst`),
damit parallele Läufe sich nicht überschreiben.
Spätere Läufe starten davon mit `savegame` (bzw. `run_series.ps1 -Savegame`);
`days` ist dann der absolute Spieltag. Mit `freshAI=1` (Standard) bekommen alle
vier Plätze frisch gestartete KIs mit den Skripten der Bench-XML.

Vorhandene Stände (Seed 5000, current gegen reference, 24h-Modus):
`D:/AIPC/tvtower-ai-saves/phase-24h-day001.zst`, `-day010.zst`, `-day025.zst`.
Beispiel: `configs/from-save.xml` lädt Tag 10 und spielt bis Tag 12.

Achtung: Ein Spielstand enthält `GameRules.devConfig` – also auch die von der
Bench gesetzten `playerAIScript<N>`, `aiStyles<N>` und `DEV_SYNC_AI_ON_TIME`.
Lädt man ihn in einer normalen Partie, spielen die Plätze 2 und 4 mit der
Referenz-KI aus `D:\AIPC\tvtower-ai-reference` weiter. Die Bench setzt diese
Werte beim Laden aus ihrer eigenen XML neu.

## Absturz- und Hängeberichte

- **Absturz** (immer an, auch im normalen Spiel): ein Unhandled-Exception-Filter
  schreibt `logfiles/crash-<Datum>-<Zeit>.dmp` (Minidump mit allen Threads) und
  `crash-….txt` (Ausnahme-Code und -Adresse, Modul + Offset, Spielzeit, ob der
  abstürzende Thread gerade Lua einer KI ausführt, Zustand der 4 KIs, die
  letzten 50 Zeilen von `log.app.txt`). Danach verhält sich das Spiel wie vorher
  (Windows-Fehlerdialog); in der Bench endet es sofort mit dem Ausnahme-Code.
- **Hänge-Wächter** (nur Bench, `watchdogSeconds`, Standard 60): ein
  Hintergrund-Thread prüft den Herzschlag der Hauptschleife und wie lange jede
  KI in einem Ereignis steckt. Hängt eines länger, entstehen `hang-….dmp/.txt`
  (was hängt, Spielzeit, KI-Zustände, bei einer KI in Lua-Code die Lua-Stelle
  mit Datei, Zeile und Funktion) und das Spiel endet mit Exit-Code 0x48414E47.
  Dazu je KI der Update-Thread (letzter Schleifendurchlauf, Warteschlange,
  nächstes Ereignis, aktiv/gestartet, sein Stack) und, ob die Hauptschleife
  auf die Warteschlange einer KI wartet (`DEV_SYNC_AI_ON_TIME`, seit wann);
  daraus eine Zeile `probable cause`. Test: `debugHang` `ailoop:<Tag>`.
  Im normalen Spiel aus, weil lange Ladezeiten ihn auslösen würden. Von Hand
  einschalten: Umgebungsvariable `TVT_HANG_WATCHDOG=<Sekunden>` vor dem Start
  setzen (großzügig wählen, z. B. 300).
- Inhalt der `.txt` zum Stack: Absturzstelle (`ip`) und Rücksprung-Kandidaten
  (`ret?`, Werte auf dem Stack, die in den Code der Exe zeigen) als
  `TVTower.exe+0x…`, beim Hänger für Hauptthread und hängende KI-Threads.
  Dazu der Link-Zeitstempel der Exe.
- Auflösen in BlitzMax-Funktion und Quellzeile:
  `python tools/aibench/symbolize.py <serie>/dumps/runNNN-crash-….txt`
  Das braucht den Bench-Build mit Symbolen (siehe Build); `run_series.ps1`
  legt ihn je Serie unter `exe/<linkstamp>/` ab, das Skript sucht ihn dort
  und prüft den Zeitstempel. `ret?`-Werte, vor denen kein Call-Befehl steht,
  lässt es weg (`--all` zeigt sie); übrig bleiben die plausiblen Aufrufer,
  darunter noch einzelne alte Stack-Werte.
- Ein normaler Release-Build ist ohne Symbole gelinkt (`post.bmk` strippt);
  seine Adressen lassen sich nicht auflösen.
- Debug-Build (ohne `-r`): Abstürze fängt dort zuerst der BlitzMax-Debugger
  ab und zeigt seinen eigenen Dialog – dann entsteht kein Absturzbericht.

## Tempo

Siehe Messprotokoll `docs/superpowers/plans/2026-11-28-strong-ai-log.md`
(Abschnitt Tempo): dort stehen der gewählte Zeitfaktor und die Echtzeit je Spieltag.

## Build

Gebenchmarkt wird mit dem Release-Build mit Symbolen:

```bash
bmk makeapp -r -gdb -t gui -a -o TVTower.gdb.exe TVTower.bmx
```

`-r` = release (32 bit), `-gdb` = Zeilenzuordnung zu den `.bmx`-Dateien und
DWARF-Symbole. `post.bmk` strippt diesen Build nicht und erzeugt daraus
`TVTower.bench.exe` (~21 MB, ohne Symbole, mit Debug-Link) und
`TVTower.gdb.exe.debug` (die Symbole, ~80 MB). `run_series.ps1` nimmt
`TVTower.bench.exe`, wenn vorhanden, sonst `TVTower.exe` (`-Exe` wählt
ausdrücklich), und legt Exe + Symbole je Serie unter `exe/<linkstamp>/` ab.
Tempo bei Zeitfaktor 24000: abwechselnd gemessen ~4,0 s je Spieltag gegen ~3,8 s
beim normalen Release-Build (Streuung ±0,4 s) – siehe Messprotokoll. Beide
Builds teilen sich die Objektdateien; nach einem Wechsel baut `-a` alles neu
(~3 min).

Ein Debug-Build (ohne `-r`) prüft zusätzlich jeden Array- und Objektzugriff und
ist damit langsamer; für Serien nie den Debug-Build nehmen.
