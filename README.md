# Recipe Scout

A World of Warcraft: Forever addon. When you come near a vendor who sells recipes for your professions that you
haven't learned and don't already own, a small window shows the vendor, the way there, the recipes and their prices.

- `/rs`: settings (or the gear on the window)
- `/rs zone`: vendors in this zone with something you still need
- `/rs test`: preview the closest vendors

The addon is the `RecipeScout` folder: copy it into `_forever_/Interface/AddOns`.

Run the offline tests from this folder with `lua5.1 RecipeScout/tools/test.lua`. How it works and how to rebuild the
vendor data: [NOTES.md](RecipeScout/NOTES.md).

License: [GPL-3.0-or-later](LICENSE). Data sources and credits: [CREDITS.txt](RecipeScout/CREDITS.txt).
