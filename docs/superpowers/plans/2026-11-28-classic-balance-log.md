# Classic mode – balancing log (Task 10)

Goal (plan, Task 10 step 5): AI vs. AI, 4 AIs, classic mode, 14 game days.
Targets: at least 70 % of ad contracts fulfilled; no AI permanently in the red
because of penalties. At most 3 tuning rounds.

## Setup

- GUI build (`bmk makeapp -r -t gui -a TVTower.bmx`) plus a **temporary, uncommitted**
  harness (`source/tmp_balancerun.bmx` + 2 lines in `main.bmx`, removed afterwards).
  Environment variable `TVT_BALANCE_RUN=classic|24h` drives it:
  - start a single-player game from the main menu (menu checkbox decides the mode);
  - ingame help off; player 1 switched to AI → 4 AIs;
  - debug "AI Game" (continuous fast forward, `DEV_AI_GAME_SPEED` 1000 from `config/DEV.xml`);
  - factor overrides via `TVT_BAL_DAYS` / `TVT_BAL_SPOTS` / `TVT_BAL_NIGHT` (set right after the start);
  - listeners on `AdContract.onFinish` / `AdContract.onFail` count fulfilled / failed
    contracts and sum profit / penalty per player;
  - one CSV line per player at 02:00 of every day (after the classic 01:00 deadline
    and after the midnight accounting), quits after day 14.
- "After day N" = the line written at 02:00 when N game days have passed
  (in classic: N complete evenings including their 0:00 slot).
- `config/DEV.xml` unchanged (mode comes from the menu checkbox, not `DEV_BROADCAST_MODE`).
- Real time: classic ≈ 40 s per game day (≈ 10 min per run), 24h ≈ 90–120 s per day.
- Every run is **one** game with random content, so differences of a few contracts
  between runs are noise, not effects.
- Fulfilled share = finished / (finished + failed), counted over contracts that ended
  within the measured period (still running contracts are not counted).

## Round 1 – default factors (days 1.5, spots 1.0, night 0.5)

| AI | after day | money | credit | fulfilled | failed | share | penalties | ad profit |
|---|---|---|---|---|---|---|---|---|
| P1 | 7 | 332,887 | 390,000 | 23 | 2 | 92 % | 23,000 | 1,089,000 |
| P2 | 7 | 374,412 | 410,000 | 22 | 1 | 96 % | 12,000 | 1,001,000 |
| P3 | 7 | 358,128 | 350,700 | 19 | 0 | 100 % | 0 | 997,000 |
| P4 | 7 | 247,396 | 589,632 | 17 | 4 | 81 % | 207,000 | 863,000 |
| P1 | 14 | 120,850 | 296,344 | 43 | 4 | 91 % | 87,000 | 2,152,000 |
| P2 | 14 | 77,409 | 297,817 | 44 | 3 | 94 % | 130,000 | 2,251,000 |
| P3 | 14 | 62,572 | 376,040 | 37 | 1 | 97 % | 34,000 | 1,871,000 |
| P4 | 14 | 400,007 | 489,632 | 36 | 7 | 84 % | 318,000 | 1,884,000 |

Total after day 7: 81 fulfilled / 7 failed = **92.0 %**.
Total after day 14: 160 fulfilled / 15 failed = **91.4 %**, penalties 569,000 vs. ad profit 8,158,000.

Negative balance: P4 once (after day 5: −79,632), P1 at exactly 0 after day 13
(credit taken). Both recovered the next day; nobody stayed in the red.
Penalties are about 7 % of the ad income.

## Control – no classic modifiers (days 1.0, night 1.0)

Not a tuning round: the same harness with the factors switched off, to see whether
the days factor has an effect at all.

| AI | after day | money | credit | fulfilled | failed | share | penalties | ad profit |
|---|---|---|---|---|---|---|---|---|
| P1 | 7 | 19,537 | 420,000 | 23 | 2 | 92 % | 34,500 | 1,041,000 |
| P2 | 7 | 178,766 | 420,000 | 21 | 4 | 84 % | 72,000 | 975,000 |
| P3 | 7 | 197,485 | 385,691 | 20 | 1 | 95 % | 8,000 | 976,000 |
| P4 | 7 | 284,237 | 400,000 | 20 | 2 | 91 % | 42,000 | 965,000 |
| P1 | 14 | 367,304 | 520,000 | 44 | 9 | 83 % | 253,500 | 2,277,000 |
| P2 | 14 | 96,220 | 280,000 | 35 | 6 | 85 % | 297,000 | 2,109,000 |
| P3 | 14 | 139,008 | 285,691 | 45 | 4 | 92 % | 89,000 | 2,170,000 |
| P4 | 14 | 326,725 | 285,000 | 40 | 4 | 91 % | 162,000 | 2,312,000 |

Total after day 7: 84 / 9 = **90.3 %**. After day 14: 164 / 23 = **87.7 %**,
penalties 801,500 vs. ad profit 8,868,000 (9 %).

Negative balance: P1 −117,259 (day 8), P2 −23,907 (day 8) and −18,576 (day 12),
P3 −13,220 (day 10) and −9,902 (day 12). All recovered within a day.

## 24h reference (unchanged rules)

For comparison only (classic factors are not applied in 24h).

| AI | after day | money | credit | fulfilled | failed | share | penalties | ad profit |
|---|---|---|---|---|---|---|---|---|
| P1 | 7 | 172,796 | 204,900 | 55 | 1 | 98 % | 55,000 | 2,605,750 |
| P2 | 7 | 106,645 | 203,290 | 54 | 1 | 98 % | 55,000 | 2,348,750 |
| P3 | 7 | 210,820 | 124,952 | 56 | 0 | 100 % | 0 | 2,640,500 |
| P4 | 7 | 254,719 | 141,856 | 63 | 0 | 100 % | 0 | 2,980,000 |
| P1 | 14 | 655,544 | 169,206 | 109 | 2 | 98 % | 79,000 | 7,301,250 |
| P2 | 14 | 471,924 | 361,240 | 108 | 2 | 98 % | 97,000 | 5,436,000 |
| P3 | 14 | 485,678 | 326,794 | 108 | 3 | 97 % | 160,000 | 7,108,000 |
| P4 | 14 | 877,312 | 213,756 | 127 | 2 | 98 % | 152,000 | 10,122,000 |

Total after day 7: 228 / 2 = **99.1 %**. After day 14: 452 / 9 = **98.0 %**,
penalties 488,000 vs. ad profit 29,967,250 (1.6 %). One dip into the red
(P2 after day 8: −40,466).

Classic handles roughly a third of the contracts of 24h (175 vs. 461 ended contracts)
and earns about 27 % of the ad income. That follows from 7 instead of 24 slots and is
intended (MadTV pace). The fulfilled share is lower than 24h (91 % vs. 98 %) but well
above the target.

## Assessment

- Both classic runs clear the 70 % target by a wide margin. The default AI
  plans the 7 evening slots well (see Task 9: 7/7 slots every evening).
- The days factor 1.5 roughly cuts failed contracts by a third (23 → 15) and
  penalties from 801,500 to 569,000. Short dips into the red
  are rarer and smaller, too. With one game per setting this is a trend,
  not a proven effect.
- Ad income is about the same in both runs (8.2 M vs. 8.9 M, within noise): the
  extra days do not make contracts "free money", because the AI still has only
  7 slots per evening and takes on about as many contracts.
- `classicAdSpotCountMod` stays at 1.0: with ≥ 90 % fulfilled there is no reason
  to cut spots (which would also cut profit, since profit scales with spot count).
- `classicNightProgrammeOfferMod` 0.5 cannot be measured with these numbers;
  it only affects how often call-in/erotic licences appear at the movie agency.
  No sign that it hurt the AI (money and fulfilled share fine).

**Decision: keep the defaults (1.5 / 1.0 / 0.5). No tuning round was needed**, so
rounds 2 and 3 were not used.

## Open points

- A human player who plans less tightly than the AI may need the 1.5 days more
  than the AI does; a human test session is worth it.
- All runs show 2 Lua errors at the very start (17:00 of day 1, engine #4:
  `AIEngine.lua:315 OnReachTarget` / `:310 OnEnterRoom` on a nil task) and the known
  `REMOVESCRIPT()` message. They appear before any ad contract is involved and
  look like the start-of-game task abort described in the Task 9 report; not
  caused by these factors. The 24h reference run had no Lua errors, so this is a
  classic game-start issue (Task 8/9 area) worth a look.
