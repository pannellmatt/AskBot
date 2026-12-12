# AskBot 1.9.0

Your settings don't change: if junk selling or the login sales tips are on for you now, they stay on.

**New**
- `/ab help` lists topics you can click (levelling, quests, items, gear, professions, auction house and more), each with example questions; `/ab help gear` types one. `/ab version` says which AskBot you have, and `/ab status` shows it too, with AHDB.
- Junk selling names what it sold: "Sold 5 junk items for 1g 2s: [Linen Cloth] x12, ..."
- Junk selling is split into kinds you tick in `/ab options`: grey items, outgrown food and drink, and gear you can't use or have outgrown. Gear with a use (a Use: line, fishing, riding or speed effects, no stats at all) is never sold, and the merchant line lists what was kept.
- New settings: login sales tips, and recording your auction history. The Settings panel has sections.
- For new installs, junk selling and the login sales tips start off, and AskBot says hello once with where to start.
- Recipe data updated to ForeverRecipes 2.12.0: 27 recipes Forever removed are gone, and 281 have new reagents, skill levels, costs or specialisations. `/ab status` says if you have a newer ForeverRecipes than AskBot was built with.

**Fixed**
- Typed names with an apostrophe are found: `/ab who gives Gryan's Medal`, `/ab price of Corsair's Overshirt`.
- `!ask` no longer answers your sales, your sales tips or your quest log for someone else, and they can't turn your tips off.
- Two alike "Auction won" mails (10 + 10 Kingsblood) are both recorded, so crafts from them are costed right.
- Make tips can't be fooled by a price spike.
- Answers to someone outside your group (a whisper) no longer say "nearest you"; "where can I get X" says "anything called" when nothing matches.

**Planner (in the GitHub repository)**
- Profession Planner: the cost counts only the products left at the end; products a later step used up were counted as if sold.
- My sales: each sale is costed from what you bought or made before it, oldest first; the Profit card says how much of it is from items with no recorded cost; income, profit and cash profit per day, click a day to see only it; "All time" starts at your first entry.

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).
