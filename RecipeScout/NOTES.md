# Recipe Scout

Small window that appears when a vendor selling recipes for the character's professions is within range
(default 150 yd), with arrow, distance, recipes and prices. Alliance/Horde aware. `/rs` or `/recipescout`; the old `/radar` still works
(settings, also the gear in the window), `/rs zone` (chat list for this zone), `test` (closest vendors at any distance), `toggle`, `debug`.

## Rules
- User's requirement: only recipes not owned: not learned (`C_SpellBook.IsSpellKnown`, then
  `C_TradeSkillUI.GetRecipeInfo().learned`) and none in bags/bank/account bank (`C_Item.GetItemCount`). Mail and alts are not checked.
- Above current skill: shown last with required skill in red (option, default on). Locked by reputation,
  specialization, quest or renown: hidden (option, default off). Renown always counts as locked (level isn't read).
- Same vendor alerts at most every 10 min. Closing the window dismisses those vendors until you leave range.
- Limited-stock recipes always stay listed, marked "limited", or "sold out" for 30 min after a visit without them (user's wish).
  Limited comes only from real Forever shops: own visits (`numAvailable >= 0`) and What's It For?'s saved `WhatsItForVendors.Forever`.
- Holiday vendors only count while their event is on (user): calendar event IDs, or known dates (`FAIRE_DATES` ends February 2028).
- Opening a vendor hides unlimited recipes it does not list for a week (`absent`) and learns vendors the data lacks.
- Merchant's Favor (currency 3402) standing is guessed from price, as What's It For? does: 60+ Friendly, 90+ Honored.

## Data
`Data.lua` is generated: `lua5.1 tools/build.lua <AddOns folder> Data.lua` (run in this folder; needs WhatsItFor_Data_Forever and
WhatsTraining_RecipeSources installed). Rerun after those addons update. No runtime dependency on them.
`Extra.lua` is kept by hand and loads after it: vendors, recipes and corrections the sources lack, `raisesCap` (skill books), `classOnly`.
Contains GPL-3.0 / CC BY 4.0 data (credits in its header): keep the credits and GPL-3.0 if ever published.
Dungeon vendors have no position: shown when the zone name matches. 2 vendors have no usable location.
`tools/test.lua` = offline test with a mocked client (run from the parent folder of RecipeScout: `lua5.1 RecipeScout/tools/test.lua`).

## Releasing
Set the version in `RecipeScout.toc`, commit, then push a tag with that version (`0.6.0`; `0.6.0-beta1` marks a beta).
`.github/workflows/release.yml` tests, packages and uploads it to CurseForge. Running it by hand on GitHub only builds the zip.

## Status
- 2026-12-22 v0.1: written, offline tests pass. NOT yet confirmed in game: arrow direction, `UnitPosition`,
  bank counts, waypoints, sound.
- 2026-12-22 v0.2: user saw Qia (Everlook) listed with Runecloth Bag + Enchant Chest - Major Stamina, which her shop doesn't
  have. v0.1 only trusted a visit when `GetMerchantFilter()` was "all" (likely cause, value not confirmed). Now any visit counts: not listed = not
  sold here (hidden for good, until seen on a later visit), sold out = 30 min, none of the vendor's recipes listed = 1 day.
  Stored in `RecipeScoutDB.absent[npc][item]` (0 = for good). `/rs debug` prints the count and filter per shop.
  Window, distance and prices confirmed working in game by the same screenshot.
- 2026-12-22 v0.3: Qia's two recipes are limited (stock 1) in Classic data, so v0.2's "not listed = not sold" was wrong for
  them: sold-out limited recipes probably vanish from the shop list. Limited ones are never hidden now (`gone` = seen missing at).
- 2026-12-22 v0.4: Classic stock data removed (user: use Forever data). Of the user's visited shops (What's It For? records), 45 recipe
  offers Classic calls limited are unlimited on Forever; only 2 are limited (Kalldan Felmoon 6474, 6475). Qia sells just 14481, 14526,
  15740, 250173, unlimited (records + Wowhead's Forever page), so v0.3's reasoning was wrong. Shops recorded by What's It For? now
  also hide recipes not sold there, until our own visit (`visited`) takes over. The baked list was right for 190 of 206 offers in visited shops.
- 2026-12-24 v0.5: alert sound picker in settings (`soundID`, 16 sounds from the client's SOUNDKIT, IDs from Rolly's dump); picking plays
  it, "Play" repeats it. Labels are guesses from the SOUNDKIT names; sounds not yet heard in game.
  Window restyled: Blizzard frame (`BasicFrameTemplateWithInset`), gold vendor band, bigger icons with quality border, profession and
  skill under each name ("Pattern: " prefix dropped), fade-in. Max 8 recipes for one vendor, 4 each when several. Look confirmed in game 2026-12-24.
- 2026-12-24 v0.5.1: close button 18px inside the title bar (the template's default was too big, user; Rolly has the same). Size not yet confirmed.
- 2026-12-24 v0.5.2: default sound is Discovery (45142, user). A saved Epic loot (old default) is switched once (`discoveryDefault`).
- 2026-12-24 v0.5.3: gear in the title bar opens the settings (user). In combat it only says why it can't. Not yet confirmed in game.
- 2026-12-24 v0.6.0: renamed from Recipe Radar (name taken on CurseForge) to Recipe Scout: folder, `RecipeScoutDB`, `/rs`. Older entries here use the new names.
- 2026-12-28 v0.7.0: 3 recipes per vendor, then a clickable "+x more" (user); one list open at a time, capped to the screen and scrolled with
  the wheel; a 4th recipe is shown instead of "+1 more". Vendors past the third are named on a last line. Clicking a recipe sets the waypoint.
  Clicking a vendor also targets and stars it (option `mark`, on): secure macro `/cleartarget`, `/targetexact`, `/tm` on `markBtn`, which is NOT a
  child of or anchored to the window (that would protect the window in combat). Offline tests only: marking not yet confirmed in game.
- 2026-12-28 v0.8.0: the same vendor click also pings it (user; option `ping`, on, separate from `mark`): `/ping [@target,exists] 5` in the macro.
  5 = AlertNotThreat, from Blizzard's SlashCommandsOverrides.lua; with no target it sends nothing. Not yet confirmed in game, nor whether solo pings show.
- 2026-12-28 v0.8.1: holiday vendors hidden outside their event (user). Winter Veil and the Faire are found by calendar event ID (141; 263 Elwynn,
  264 Mulgore since 0.8.2, from the client's Holiday table) or by known dates; the Faire vendor only counts where the Faire is. The event IDs are not yet confirmed in game.
  A recipe missing from an opened shop is hidden for a week, not for good (user): it may have been sold out. Old saved entries and shops
  known from What's It For? wear off the same way. Downside: wrong entries in the baked data come back after a week, until the shop is opened again.
  A vendor the data lacks is saved with its own faction (`UnitFactionGroup("npc")`, nil = sells to both), not the finder's; revisiting fixes old ones.
- 2026-12-28 v0.8.2: `Extra.lua` (user): Expert books for Cooking, Fishing and First Aid (hidden once the skill cap is 225), Craig Nollward's sagefish
  recipes, Thistle Tea for rogues only. Thistle Tea and Warbear Harness were already in the data under another item ID
  (7678, 15742) than the vendor sells (18160, 20253, which needs Timbermaw Friendly). Left out: Invoker's Cord and Mantle
  at Borya and Elynna (only AllTheThings says so, as in Season of Discovery; other Forever sources call them drops).
  0.8.1 had the wrong Faire event IDs (374, 375 are Classic's); its dates covered for it.
- 2026-12-28 v0.8.3: new logo, the radar as a block print (user's pick; the owl drafts were turned down). `assets/icon.html` draws both sizes: `assets/icon.png`
  (512px) and a simpler cut for small sizes, `Icon.tga` (64x64, uncompressed, 32-bit), used in the in-game addon list. Not yet confirmed in game.
- 2026-12-28 v0.9.0: window restyled after the game's quest tracker (user: addons should look blizzlike; picked the frameless mockup). No
  frame: tracker header art, tracker fonts (12 and 14, fixed: they don't follow the tracker's text size setting), its gold for vendors and its
  soft dark background (`common-opacity-background`, 60%). Art names and colours come from Blizzard_ObjectiveTracker in the Forever client files.
  One line per recipe: icon, name, profession and skill, price. When that doesn't fit, only the skill number stays, then the
  name is cut off. Offline tests only: the look is not yet confirmed in game.
- 2026-12-28 v0.9.1: 0.9.0 seen in game (screenshot): art, fonts and layout load right. Text was hard to read over bright sand, so the background
  went from 60% to 85%, recipes you can't use yet are less faded and the red is lighter. This change is not yet confirmed in game.
- 2026-12-28 v0.9.2: 0.9.0's tracker art looked "very unlike" the mockup (user), so the window now follows the mockup itself: soft black background
  fading out at the edges (`Fade.tga`, drawn by `assets/fade.py`, 80%), gold line under the title, flat gold gear, X and arrow, bright gold
  (`NORMAL_FONT_COLOR`), larger text (18, 16, 14, 12, still the tracker's fonts) and more room between rows. The tracker's header bar and box are gone.
  A new texture file needs a full game restart, not just /reload. Not yet confirmed in game.
- 2026-12-28 v0.9.3: 0.9.2 seen in game, look approved (user), with the gear dimmer than the X. Skill text raised 1px onto the recipe
  name's baseline; arrow 5px closer to the vendor's name (user). These touches are not yet confirmed in game.
