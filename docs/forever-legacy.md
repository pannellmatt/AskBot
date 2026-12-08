# WoW Forever: Legacy system (reference)

Researched 2026-12-08 from [Warcraft Tavern](https://www.warcrafttavern.com/forever/guides/legacy/),
[Warcraft Wiki](https://warcraft.wiki.gg/wiki/Legacy_System) (rev. 15 Nov 2026) and
[Method](https://www.method.gg/wow-forever/the-best-way-to-spend-your-legacy-points-in-wow-forever-best-legacy-talent-builds) (9 Oct 2026).
Icy Veins blocked the fetch. Check anything marked "?" in game.

## How points work

- Points are **earned account-wide**, and **every character can spend all of them** on its own picks. It is not a pool shared between characters. A character's picks are its own.
- Cap: **16 points spent per character** at launch.
- Respec at a **class trainer in a major city**. The cost is 10g according to Method's beta report (final cost ?).
- 65 points can be earned at launch:
  - Classes 27: each class reaching level 25, 45 and 60.
  - Tradeskills 18: 150, 225 and 300 in each of the six **non-gathering** primaries. Gathering professions earn nothing.
  - PvP 12: Honor ranks 3, 7, 10, 13 and 14; exalted with the four PvP factions; Field of Honor weeks 4, 7 and 10.
  - Dungeons 3: one per group of dungeons cleared (groups of 6, 10 and 17, Stockade excluded).
  - Raids 3: Hyjal, Barrow Deeps and Onyxia.
  - Adventure 2.
- Hardcore points count on other rulesets, but non-Hardcore points don't count on Hardcore. The sources word this differently.
- Rewards unlock by points earned (not spent): 15 a toy, 25 a pet, 40 a tabard, 55 a mount.

## Trees (ranks: effect)

**Professions**
- Working Overtime (5): +4% chance of a skill-up per rank. AskBot models this as Overtime, spell 1225451, multiplying the chance by 1 + 0.04 per rank.
- Bountiful Harvest (5): +20% per rank to Scarce materials from Mining, Herbalism and Skinning (2x at 5/5). Frilled Lichen behaves like one.
- Luremaster (2): 25% chance of an extra fish while a Lure is active.
- Performance Bonus (3): 5% chance of double Merchant's Favor on a crate turn-in (ACA / Durotar Supply). Prerequisite: Bountiful Harvest (Wiki only).
- Bartering (2): 5% off vendor items (5/10%).
- Master Chef (5): 10% chance of an extra result per Cooking craft.
- Dedicated Study (1): +1 skill to your lowest tradeskill. With every tradeskill at 300, it gives 2-4 random Elemental Essence (daily according to Method). Prerequisites: 10 points in the tree and Bartering 2/2.
- Plus 2 hidden perks.

**Adventure**
- Well Rested (5): rested XP builds 4% faster and the rested cap is 4% higher (per rank ?).
- Thrill of Adventure (5): each killing blow on a non-trivial enemy restores 1% max HP and mana per rank over 10 sec. Doesn't work in dungeons, raids or battlegrounds.
- Field Medicine (2): Recently Bandaged is 5 sec shorter.
- Field Guide (3): -8% cooldown on camp features.
- Talented (5): talent points start earlier (level 9 at rank 1, level 5 at rank 5; full set by 55). Prerequisite: Well Rested 5/5, so its first rank costs 6 points in total (5/5 costs 10). At 5/5 you stay about 5 talent points ahead all the way to 55. Check the tooltip for any extra points-in-tree requirement.
- High Alert (2): stealth detection as if 1 level higher.
- Frequent Flier (1?): 50% off flight paths, and the flight mount is 20% faster.
- Plus 2 hidden perks.

**Resourcefulness**
- Gourmand (3): food buffs last 33% longer.
- The Quick and the Dead (2): +5% speed while dead; helpful spells are free for 1 min after a rez.
- Reinforce (5): 8% less durability loss on death.
- Diplomat (5): +2% reputation per rank. Prerequisite: 5 points in the tree.
- Permanence (2): long class buffs and camp rest last 50% longer.
- For Great Honor (5): +2% honor per rank.
- Reagent Economy (1): no vendor reagents for class abilities.
- Plus 2 hidden perks.

## Builds

- **Levelling:**
  - 5 points: Thrill of Adventure 5 (the first pick in every source).
  - 7 points: Well Rested 5 + Talented 2 (talent points from level 8, about 2 ahead to 55); or Thrill 5 + Well Rested 2 for less downtime.
  - 10 points: Well Rested 5 + Talented 5, then Thrill on top.
  - Full: Thrill 5, Well Rested 5, Talented 5, Field Medicine 1.
  - Levelling while gathering everything, at 7 points: Thrill 5 + Bountiful Harvest 2 instead of Well Rested 2.
- **Gatherer:**
  - 5 points: Bountiful Harvest 5.
  - 7 points: + Bartering 2, which Dedicated Study needs.
  - Full: Bountiful Harvest 5, Bartering 2, Dedicated Study 1, Master Chef 5, Luremaster 2.
- **Crafting levelling:** Working Overtime 5, then Bartering.
