# Starke KI mit Schwierigkeit und Spielwegen — Design

Stand: 2026-12-16, umgesetzt auf `feature/strong-ai` (Tasks 1–11), freigegeben von Manuel am 2026-11-28 (Variante A, Partien 1–2 Monate). Umsetzungsstand siehe Ende.
Projekt 2 von 3. Projekt 1 (Classic-Modus) ist fertig auf `feature/classic-broadcast-mode`.

## Absicht

Die mitgelieferte Lua-KI (`res/ai/DefaultAIPlayer/`, `res/ai/CommonAI/`) soll deutlich besser spielen.
- Auf **schwer** spielt sie so stark wie möglich, **ohne zu schummeln**: Sie nutzt nur Informationen, die auch ein menschlicher Spieler im Spiel sehen kann.
- Die KI-Gegner spielen **unterschiedlich**: Jede verfolgt das Spielziel (Bettys Gunst) auf einem eigenen Weg.
- Gebaut wird **auf dem vorhandenen Code**, nicht neu. Ein zentrales „Gehirn" (Nutzwert-Planer über allen Aufgaben, Weg B) kann später darübergelegt werden. Der Entwurf hält diesen Weg offen.

Warum: Die heutige KI ist für erfahrene Spieler kein Gegner, alle KIs spielen fast gleich, und sie strebt das eigentliche Ziel (Betty) gar nicht an.

## Ausgangslage (Analyse des Codes)

- Task-System: Aufgaben (Filmhändler, Sendeplan, Werbung, News, Sender, Chef, Archiv, Drehbücher, Schilder) konkurrieren über Prioritäten; ein Budget-Manager verteilt das Tagesgeld.
- Charakterwerte existieren (`Ventruesome`, `NewsPriority`, `ExpansionPriority`, `BrainSpeed`, zufällig 3–8), wirken aber kaum.
- Die Schwierigkeit (`MY.difficultyGUID`) wird nur an einer Stelle gelesen (TaskAdAgency.lua:556).
- Engine-Schwierigkeit pro Spieler (`config/gamesettings/default.xml`) ist heute rein wirtschaftlich: „schwer" heißt 0 € Startgeld, höhere Preise und Mieten.
- **Schummeln heute:** `PredictAudience` liest über `TVT.getBroadcastedProgrammeQuality` die echte Qualität künftiger Gegnersendungen (TaskSchedule.lua:1227; Engine-Kommentar „only for DEBUG").
- **Größte Schwächen** (aus dem Code geschätzt, nicht gemessen):
  1. Programmwahl nutzt das Attraktivitätsmodell der Engine (`GetAudienceAttraction`: Genre×Uhrzeit, Zielgruppe, Flags, Trailer, Image, Audience Flow) nicht, nur eine eigene Heuristik.
  2. Belegte Sendeplätze werden nie durch Besseres ersetzt.
  3. Filmkauf bewertet nur `GetQuality()`; Preis, Zielgruppe, Kinokasse/Kritik/Tempo, Rest-Aktualität fehlen; Horror/SciFi/Animation werden zu 75 % zufällig abgelehnt.
  4. Werbung nach Dringlichkeit statt Erlös; Zielgruppen-, Genre- und Flag-Verträge (25–30 % Aufschlag) nie genommen; undefinierte Variable `tg` (TaskAdAgency.lua:792).
  5. Kredit: jeden Morgen voller Rahmen ohne Bedarf (TaskBoss.lua:139-141).
  6. Senderausbau nach festen Reichweiten-Deckeln statt Rendite.
  7. News ohne Preis/Zielgruppe, Abos werden kaum herabgestuft.
  8. Auktionen: ein Gebot pro Besuch, Live-Lizenzen ausgeschlossen. Dauerwerbung abgeschaltet.
  9. Betty: kein Task (auskommentiert), kein Engine-API. Sabotage: reiner Zufall (30 %).
  10. Fehler: `CleanUp` (DefaultAIPlayer.lua:518), Punkt statt Doppelpunkt (:443), `surplusBudget` überschrieben (BudgetManager.lua:156), undefiniertes `availableInfomercialContracts` (TaskSchedule.lua:1055), Duban-Terrorlevel vertauscht (TaskNewsAgency.lua:236-237), Operator-Vorrang (TaskSchedule.lua:656).
- Spielertipps aus der Recherche (TVTower-Handbuch, Forum, MadTV-Quellen): Genre zur Uhrzeit, nur aktuelle Filme senden und rotieren, Preis-Leistung beim Kauf, Flow durch ähnliche Genres, nur machbare Werbeverträge, Kredit früh tilgen, früh ausbauen, Betty erst mit Geld und Image angehen.

### Alte Charakter-Ideen (gefunden in Code und Git-Historie)

Manuel hat die KI 2007–2015 selbst begonnen; einige Ideen wurden nie fertig. Sie werden aufgegriffen:
- `Ventruesome` = **Risikofreude 1–10** (2015, mit „TODO: Strategie und Charakter festlegen"), heute zufällig 3–8; dazu `NewsPriority` (Interesse an News), `ExpansionPriority`, `BrainSpeed` (Handlungsgeschwindigkeit), `startTaskAtPriority` (Eifer).
- **Wechselnde Strategie-Objekte** mit `Start`/`Finalize`, die Task-Prioritäten und Sparquote umstellen (`BeginExpandStrategy` in Strategy.lua, nie benutzt). → Grundlage für die Phasen.
- Ideensammlung 2007 (gelöschte `res/ai/doku/Ideensammlung (alt)/tvg*.xls|doc`, Commit vor 2e54d964):
  - Regler **Rentabilität ↔ Image 0–100**: 0 = billigstes Programm, das die Werbeauflagen erfüllt, Image egal; 50 = mäßig rentabel mit Image; 100 = Rentabilität egal, Image am wichtigsten.
  - Regler **Risiko ↔ Sicherheit**, Film-Min/Film-Max-Prinzip (billigstes ausreichendes vs. bestes Programm mit Kostenschranke).
  - Filmwert als „Kosten pro Qualitätspunkt" und „Wertverlust pro Ausstrahlung" (Aktualitätsverlust in Geld).
  - Werbe-Priorität = (Gewinn + Strafe) / Blöcke × Dringlichkeit (offene Blöcke / Resttage) — steckt heute schon in der AdAgency.
- Diese Werte werden Teil der `Personality`: Risikofreude, Rentabilität↔Image, News-Interesse, Expansionsdrang, Aggression, Eifer. Die sechs Spielwege sind Voreinstellungen dieser Regler plus Genre-/Zielgruppen-Profil.

## Ziele

1. **Fair:** Keine Abfrage versteckter Informationen auf keiner Stufe. Der Cheat wird entfernt; Grauzonen (s. u.) werden entschieden und dokumentiert.
2. **Schwierigkeit = Spielstärke.** Für KI-Spieler bestimmt die Menü-Schwierigkeit nur, wie gut die KI spielt. Ihre Wirtschaftswerte sind immer „normal". Für menschliche Spieler bleibt alles wie bisher.
3. **Messbar stärker:** In Testserien gilt hard > normal > easy, und hard schlägt die heutige KI deutlich.
4. **Spielwege:** Sechs Wege zu Bettys Gunst, jede KI hat einen Haupt- und einen Neben-Weg.
5. **Betty wird angestrebt:** Die KI arbeitet aktiv auf Bettys Gunst hin (Geschenke, Image, Kultur-Sammy).
6. Classic-Modus und 24h-Modus funktionieren beide.

## Nicht-Ziele

- Kein Neubau der KI und noch kein zentraler Nutzwert-Planer (Weg B, später möglich).
- Keine Änderung an Spielregeln oder Datenbank-XML (Filme, Verträge, News).
- Kein Balancing der Wirtschaft für Menschen.
- Mehrspieler über Netzwerk: KI läuft wie bisher auf dem Host, keine Extra-Garantien.

## Anti-Ziele (wäre ein Fehlschlag, auch wenn es läuft)

- Die KI nutzt versteckte Informationen (Gegnerpläne, echte Qualitätszahlen, Zufallsergebnisse).
- „Schwer" ist nur durch Bonusgeld oder Rabatte stark.
- Persönlichkeiten machen die KI dumm (z. B. hartes Verbot eines Genres, das sie dann nie sendet).
- Alte Spielstände mit KI-Spielern laden nicht mehr oder die KI wirft dort Lua-Fehler.
- Die KI wird so langsam, dass das Spiel ruckelt.

## Gewählter Ansatz (A): Schrittweise auf dem Vorhandenen

Verworfen für jetzt: **B — zentrales Nutzwert-Gehirn**, das alle Aktionen bewertet. Stärker auf lange Sicht, aber halber Neubau mit langer Durststrecke. Manuel: „A machen, später eventuell B drüberstülpen."
Damit B später passt: Bewertungsfunktionen (Programmwert, Filmwert, Vertragswert, Senderrendite) werden als eigenständige, reine Funktionen in einem gemeinsamen Modul gebaut, die Tasks rufen sie auf. Ein späterer Planer kann dieselben Funktionen nutzen.

### Bausteine

**1. KI-Profil** (neues Modul, z. B. `AIProfile.lua`), hängt am Spieler und wird mitgespeichert:
- `Skill` (aus der Schwierigkeit): Denktempo (heute `BrainSpeed`), Leerlauf-Schwelle (heute fest 19), Rauschen bei Prioritäten (heute 0,75–1,25), Planungstiefe (wie viele Tage voraus), welche Analysen laufen (z. B. Sendeplan-Verbesserung, Rendite-Rechnung für Sender), Fehlerrate (easy wählt gelegentlich zweitbeste Option).
- `Personality` (aus dem Spielweg): Gewichte und Schwellen statt fester Zahlen. Die rund 30 heutigen Magic Numbers (Analyse Kap. 2) werden zu Profil-Werten.
- Die heutigen Zufallswerte werden in die Profile übernommen bzw. aus ihnen abgeleitet.

**2. Sechs Spielwege** (Manuels Liste):

| Weg | Schwerpunkt |
|---|---|
| Image | guter Ruf, Kultur, wenig Trash/FSK18, Kultur-Sammy, früh Betty |
| Wachstum | Geld und Zuschauer zuerst, aggressive Werbung, Dauerwerbung erlaubt |
| Spezialist | eine oder zwei Zielgruppen, Zielgruppenverträge, passende Filme |
| Störenfried | Sabotage gezielt gegen den stärksten Gegner (Schilder, Terror-Aufträge), Gegnern Filme in Auktionen wegschnappen |
| Ausbauer | früh viele Sendemasten, Kabel, Satelliten |
| Produzent | später im Spiel eigene Produktionen; Unterschwerpunkt je KI (z. B. Shows, Serien, Filme) |

- Jede KI bekommt pro Partie zufällig Haupt- (Gewicht ca. 70 %) und Neben-Weg (ca. 30 %), dazu leichtes Zufallsrauschen, damit gleiche Mischungen sich nicht gleich verhalten. Mehrere KIs in einer Partie bekommen möglichst verschiedene Haupt-Wege.
- **Phasen:** Gewichte verschieben sich im Spielverlauf (früh: Geld und Reichweite; mitte: Programmqualität, Ausbau; spät: Betty, Image, Produktion). Die Grenzen richten sich nach Spieltag und Lage (Geld, Reichweite), nicht nur nach dem Datum.
- Persönlichkeit wirkt immer als **Gewichtung in einer gemeinsamen Bewertung**, nie als hartes Verbot.

**3. Bessere Entscheidungen** (für alle Wege, Qualität gesteuert durch `Skill`):
- Programmwahl über die vorhergesagte Zuschauerzahl aus dem Engine-Modell (Genre×Uhrzeit, Zielgruppe, Flow, Image) minus Aktualitätsverlust; Top-Filme für die Hauptsendezeit reservieren.
- Sendeplan-Verbesserung: belegte Plätze ersetzen, wenn die Prognose deutlich besser ist; Werbeverträge mitprüfen.
- Filmkauf nach erwartetem Nutzen über mehrere Ausstrahlungen pro Euro, mit Lückenanalyse (fehlt etwas für 18/20/22 Uhr?). Auktionen mit Höchstpreis aus Nutzwert, Nachbieten beim Überboten-Werden, Live-Lizenzen erlaubt.
- Werbung als Zuordnung: Erlös pro Spot gegen Ausfallrisiko × Strafe; Zielgruppen-/Genre-/Flag-Verträge, wenn machbar.
- Kredit nur bei Bedarf oder lohnender Investition; früh tilgen.
- Senderausbau nach Rendite (zusätzliche Empfänger × Erlös minus Kosten), früh ausbauen bevor Gebiete geteilt sind.
- News nach Wirkung pro Preis; Abos auch herabstufen.
- Dauerwerbung als Nachtfüller (Image-Kosten beachtet).
- Archiv: Lizenzen verkaufen, deren Nutzwert unter dem Verkaufswert liegt.

**4. Betty-Aufgabe** (neu): Geschenke kaufen und überreichen, wenn Geld und Image reichen; Kultur-Sammy gezielt anstreben. Dafür ein neues, faires Engine-API für Lua (`be_*`: Liebe ablesen wie im Spiel sichtbar, Geschenke ansehen/kaufen/überreichen — nur was ein Mensch in Bettys Raum auch kann).

**5. Gezielte Sabotage** (Störenfried, abgeschwächt auch andere): Ziel nach Stärke der Gegner statt Zufall; nur Mittel, die das Spiel Menschen bietet.

**6. Fehler beheben:** die sechs Lua-Fehler aus der Analyse.

**7. Engine-Ergänzungen** (nur was fair ist und fehlt):
- KI-Spieler bekommen immer die Wirtschaftswerte „normal".
- Betty-API (s. o.).
- Gegner-Zuschauerzahlen pro Stunde für vergangene Stunden — ein Mensch sieht sie im Statistik-Bildschirm.
- `getBroadcastedProgrammeQuality` bleibt für Debug in der Engine, die KI ruft es nicht mehr.

### Grauzonen — meine Entscheidungen (zum Prüfen)

- `GetCurrentProgrammeQuality(Gegner)`: Titel und Genre der laufenden Gegnersendung sind sichtbar, die Qualitätszahl nicht. → Nicht mehr nutzen; Qualität aus beobachteten Gegnerquoten schätzen.
- Dynamische Genre-Popularität im Engine-Attraktivitätsmodell: kein Mensch sieht die Zahl, merkt Trends aber an Quoten. → Erlaubt, weil sie in die eigene Prognose über das Engine-Modell einfließt und ein Mensch dieselbe Erfahrung sammelt. Kostet wenig, falls falsch: einzeln abschaltbar.
- Eigene vergangene Quoten, Gegner-Image, Gegner-Senderkarte, Auktions-Höchstbieter, Terrorlevel, Sammy-Termine: sichtbar, erlaubt.
- Eigene Objekte und Marktangebote (Lizenzqualität, Aktualität, Tempo/Kritik/Kinokasse, Newsqualität), die die Oberfläche als Balken zeigt: exakte Werte erlaubt. Ein Mensch sieht dieselben Werte, nur grob; der Unterschied ist klein und eine Rundungsschicht kostet viel. Nicht erlaubt: das Ergebnis einer Eigenproduktion vor Fertigstellung.

### Weitere Entscheidungen (meine Wahl, zum Prüfen)

- **Vergleichs-KI** = die heutige KI unverändert, also **mit** ihrem Cheat, und mit Wirtschaft „normal". Sie ist damit eine harte Messlatte; schlägt die faire neue KI sie, ist das ein starker Beleg. Schritt 1 wird gegen sie gemessen mit dem Ziel „nicht schwächer", das „deutlich besser" gilt erst nach Schritt 2.
- **Wirtschaft „normal" für KI** greift dort, wo die Schwierigkeit abgefragt wird, und hängt davon ab, ob der Spieler gerade von der KI gesteuert wird. Das gilt auch für alte Spielstände ab dem Laden und bei einem Rollenwechsel. Die KI-Stärke steht in einem eigenen gespeicherten Feld, getrennt von `difficultyGUID`; ältere Stände ohne das Feld nehmen die Menü-Schwierigkeit.
- **Abschaltbar:** Die Regel „KI immer mit Wirtschaft normal" bekommt einen Schalter in `config/gamesettings/default.xml` (Standard: an), damit ein Upstream-PR sie getrennt diskutieren kann. Engine-Ergänzungen (Betty-API, Gegnerquoten, Schalter) kommen als eigene Commits.

## Messen

- **Testwerkzeug als Dev-Modul ins Repo** (hinter einem DEV-Schalter, im normalen Spiel aus): startet KI-gegen-KI-Partien mit Zeitraffer, setzt pro Spieler Schwierigkeit und Spielweg, schreibt pro Spieler und Stichtag eine CSV-Zeile. Vorbild ist die unversionierte Harness aus dem Classic-Balancing.
- **Tempo:** Testläufe so schnell wie möglich: Zeitraffer auf Maximum (`DEV_AI_GAME_SPEED` bzw. höher, soweit die Simulation stabil bleibt), Darstellung und Ton im Testlauf möglichst abgeschaltet, Logs knapp. Der Bauende misst, wo die Grenze liegt (Spielminuten pro Sekunde ohne verpasste Minuten oder Fehler).
- **Phasen-Spielstände:** Für gezielte Tests einzelner Spielphasen (früh, mitte, spät) werden Spielstände z. B. von Tag 1, 10 und 25 als Startpunkte angelegt. So lässt sich etwa die späte Phase (Betty, Produktion) testen, ohne jedes Mal 25 Tage zu spielen. Die KI-Daten im Spielstand werden beim Laden für die neue KI frisch initialisiert, wo nötig.
- **Vergleichs-KI:** Die heutige KI wird als eingefrorene Referenz außerhalb des Spielordners bereitgestellt und per `playerAIScript<N>` (DEV.xml) geladen. Keine Kopie im Repo-Baum des Spiels.
- **Score** pro Spieler, relativ zu den Gegnern derselben Partie (Tag 14 und 28): Nettovermögen, Marktanteil Hauptsendezeit und gesamt, Image, Reichweite, Bettys Gunst; minus Bankrotte. Gewichtung legt der Bauende fest und dokumentiert sie.
- **Serien statt Einzelspiele:** 10–20 Partien je Vergleich, Plätze rotieren, Auswertung mit Mittelwert und Streuung (Lua-Zufall ist nicht reproduzierbar).
- **Erfolgskriterien:**
  - hard schlägt die heutige KI in einer Serie deutlich (Score-Mittel klar über der Streuung).
  - hard > normal > easy in Serien.
  - Kein Spielweg ist auf hard dauerhaft chancenlos (jeder gewinnt mindestens einige Partien).
  - Keine Lua-Fehler; Tick-Zeit der KI nicht spürbar höher (gemessen über `TicksTotalTime`).
- Ein Messprotokoll (`docs/superpowers/plans/…-ai-log.md`) hält jede Runde mit Zahlen fest.

## Randbedingungen

- Neuer Zweig `feature/strong-ai` auf Basis von `feature/classic-broadcast-mode` (die KI braucht `TVT.Rules` aus Projekt 1).
- Alte Spielstände: neue Felder und Tasks mit nil-Absicherung in `resume`/`initParameters`, wie im vorhandenen Code.
- Laufzeit: Prognoseaufrufe vorfiltern und zwischenspeichern.
- Classic-Modus: Zeitgrenzen nur über `TVT.Rules` und die vorhandenen Helfer.
- Code und Kommentare auf Englisch (Upstream-tauglich), Dokumente auf Deutsch.
- Kein Commit von `source/Dig/base.util.longintmap.c` und `build.log`; kein Push ohne Manuels Freigabe.

## Reihenfolge

1. Testwerkzeug, Vergleichs-KI, Score; Fehler beheben; Wirtschaftswerte „normal" für KI; Cheat raus (zusammen mit 2, damit die KI nicht schwächer wird).
2. Große Hebel: Programmwahl, Sendeplan-Verbesserung, Filmkauf, Werbung.
3. KI-Profil (Skill + Personality), sechs Spielwege, Phasen.
4. Betty-API und Betty-Aufgabe, gezielte Sabotage, Produktion, Kredit, Ausbau, News, Archiv.
5. Feinschliff der Gewichte mit Testserien.

Nach jedem Schritt wird gemessen; ein Schritt, der die KI messbar schwächer macht, wird nachgebessert oder zurückgenommen.

## Dem Bauenden überlassen

- Genaue Formeln, Gewichte, Schwellen und Score-Gewichtung (mit Messung belegt).
- Namen der Module und Felder.
- Wie viele Testpartien je Runde nötig sind, solange die Aussage statistisch trägt.
- Ob der Spielweg einer KI irgendwo angezeigt wird (mindestens im KI-Log/Debug).

## Umsetzungsstand / Abweichungen

Stand 2026-12-16. Zahlen: `docs/superpowers/plans/2026-11-28-strong-ai-log.md`.

**Erreicht**
- Fair: Der Cheat ist raus. Ein Lua-Test prüft, dass die verbotenen Abfragen nicht mehr vorkommen.
- KI-Spieler spielen immer mit der Wirtschaft „normal" (abschaltbar). Die KI-Stärke steht in einem eigenen gespeicherten Feld.
- hard schlägt die heutige KI deutlich: +1,17 ± 0,34 Score, 16 von 19 Partien gewonnen (28 Tage).
- Sechs Spielwege mit Haupt- und Neben-Weg, dazu Phasen. Betty-Aufgabe, gezielte Sabotage und Produktionsfokus sind eingebaut. Auf hard gewinnt jeder Weg Partien.
- Spielwissen (Aktualität, News-Sequenz, Gegner je Zielgruppe, Nischen, Trailer, Erfahrung, Zuschauerfluss), nach Stufe zugeschaltet.
- Classic-Modus und 24h-Modus laufen ohne Lua-Fehler, alte Spielstände laden.
- Benchmark-Werkzeug im Repo (`tools/aibench`, Harness hinter `TVT_AI_BENCH`).

**Abweichungen**
- hard > normal > easy gilt nur für hard. normal und easy liegen im Rauschen voneinander, und easy schlägt die heutige KI knapp. Grund: easy nutzt auf Wunsch alle Spielfunktionen und ist nur durch langsames Denken und Fehler schwächer.
- Tick-Zeit: etwa +0,5 ms je Spielminute gegenüber der heutigen KI. Manuel hat das als Abnahmekriterium gestrichen.
- Kopf-an-Kopf-Planung ist gebaut, aber auf allen Stufen aus, weil sie Primetime kostete.
- Zusätzlich auf Wunsch: Engine-Balance (Mehrfach-Flags, Genre-Trend folgt Ausstrahlungen, Trailer mit Wirkung) und stärker schwankende Genre-Beliebtheit.

**Offen**
- Seltene Ausfallstunden der neuen KI (in der letzten Serie 3 von 1680 Spieler-Tagen), Ursache unbekannt.
- Seltene Hänger und Abstürze im KI-Thread (bekannte Signaturen, Engine-Seite).
- easy schwächer machen, falls gewünscht (z. B. weniger Funktionen für easy).
