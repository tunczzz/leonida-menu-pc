![Leonida Menu: PC port for GTA VI on VODKA + VISE](docs/images/thumbnail.png)

# Leonida Menu (PC port)

A PC port of **Leonida Menu v0.7**, the PS5 mod menu by **AlexZero**, for GTA VI 1.0.2.1 running on
[VODKA](https://github.com/skuza-oss/vodka) with the [VISE](https://github.com/letilav0/VISE) script host.

The PS5 menu calls PS5 game addresses directly, so none of its code is reused. This is a rewrite in Luau
that follows the original's menu tree, row names, defaults and behaviour, using the natives VISE exposes
on PC.

Ported by Tunczzzz. Original menu and design by AlexZero (goodfeelings.cc).

## Screenshots

![The Main Menu in game](docs/images/main-menu.jpg)

<img src="docs/images/menu-closeup.png" alt="The menu panel up close" width="380">

The screenshots show the header and footer artwork (crocodile, palms, title, hearts) that was redrawn
from AlexZero's menu. That artwork is not in this repo; see "Header artwork" below.

## What works

The port covers all 15 sections of v0.7: Self, Player Model, Stats, Wanted Level, Vehicle, Teleport,
Weapon, World, Object Spooner, Bodyguard, Animations, Fun, Inspector, Community XML and Misc / Settings.

| Rows | Count |
|---|---|
| Work as on PS5 | 1,314 |
| Work in the closest way PC allows | 409 |
| PS5 only (shown greyed) | 72 |
| Not available on PC (shown greyed) | 43 |

## Requirements

- GTA VI 1.0.2.1 (Xbox Series build) running on VODKA
- VISE 0.9.0 installed in VODKA's `bin` folder, with `enable_luau_watch = true` in `vise.ini`

## Install

Copy everything inside this repo's `scripts` folder into VODKA's `bin\scripts` folder, keeping the folder
structure. Copy `lib\leonida` first and `leonida_menu.luau` last: VISE starts the menu as soon as that
file appears, and it needs the library to be there already.

The game does not need a restart. `vise.log` shows `leonida: ready: 15/15 sections` when the menu has
loaded.

### Fonts

The menu's fonts, Barlow Condensed Bold and Barlow SemiBold, are included in `lib\leonida\fonts\`
(SIL Open Font License, see `OFL.txt` there).

### Header artwork (optional)

Without artwork the header and footer are plain gradients with the title as text. To use your own
pictures, add PNG files with these names to `bin\scripts\lib\leonida\art\`:

`header_croc_mask_2x.png`, `header_palm_mask_2x.png`, `title_leonida_2x.png`,
`link_goodfeelings_2x.png`, `footer_palm_left_mask_2x.png`, `footer_palm_right_mask_2x.png`

The 86 row icons, the gradients and the footer heart in `art\` were drawn for this port and are included.

## Controls

| Action | Controller | Keyboard |
|---|---|---|
| Open / close | R3 + D-pad Right | F9 |
| Move | D-pad Up / Down | Arrow keys |
| Change a value | D-pad Left / Right | Arrow keys |
| Select | Cross | Enter |
| Back | Circle | Backspace |
| Extra option | Square | Space |
| Switch tabs | L1 / R1 | Q / E |

The open combo can be changed in Settings > Open menu. Settings also has "Circle closes the menu"
(off by default): when on, Circle closes the whole menu from any page instead of going back one page.

## Known issues

- If VISE cannot see your controller (for example a DualSense that VODKA reads directly), features
  driven by controller buttons (Flying car, No clip, Superman, car jump, hotkeys) get no input; use the
  keyboard for those (No clip: W/A/S/D, E/Q, Shift; Flying car: E, A/D, W/S). The menu itself then
  reads the buttons through the game, and in a car D-pad Up can also bring up the in-game phone.
  With a controller VISE can see, or on the keyboard, the game does not react while the menu is open:
  the phone, the HUD reveal on D-pad Down, the camera menu on a held D-pad Down and the phone-app
  shortcut on a held D-pad Up are all blocked.
- "Remove tracker (no police)" is on by default and causes a short stutter when you get into a car.
- Consumables (food, drinks, other items in Self Menu > Consumables Menu): the game accepts the request
  but does not add the item to the inventory, so the menu says it is not possible on PC yet (Ammo Pack
  and Body Armor work). No documented game call adds an item.
- Vehicle parts come from the menu's own catalogue (about 10,800 named parts) plus the parts on your
  car and on the cars around you, because the game does not hand scripts a usable list. Paints, rims and
  engine parts have no catalogue name, so those lists grow as you drive past more cars (they are kept
  between sessions). In Customize, a part your car cannot take is skipped: left / right go on to the next
  one that fits, which can take a second or two.
- Add / remove money changes the balance at once, but the game's own money display can lag until its
  next update or a save load.
- "Teleport to objective" goes to the nearest mission marker on the map, not the mission's live
  objective, which cannot be read on PC yet. Use "Teleport to waypoint" for an exact spot.
- The menu's own settings are stored in `bin\scripts\.data\leonida_menu.json`. Delete that file to reset
  them.

## Troubleshooting

**The menu does not open.** Open `bin\vise.log` and look for lines starting with `leonida:`.

- No `leonida:` lines at all: the files are not in `bin\scripts`, or `enable_luau_watch = true` is
  missing from `vise.ini`.
- `leonida: Leonida Menu ... starting` but no `leonida: ready: 15/15 sections`: the menu loads one
  section per game tick, and ticks only run once you are in the game world on GTA VI 1.0.2.1. Load a
  save first.
- `leonida: ready` is there: F9 only works while the game window has focus, and the controller combo
  is R3 held, then D-pad Right. Opening it logs `leonida: combo: menu opened`.

- `leonida: combo: menu opened` is logged but nothing shows: one user reported that VODKA's frame
  generation made the menu invisible on their setup; turning frame generation off fixed it. (DLSS frame
  generation 2x works on the setup this port is developed on.)

If it still does not open, attach your `vise.log` to an issue.

**Blur behind the menu.** Settings > Layout > Show > Blur blurs the game behind the menu (off by
default). It uses the game's own pause-menu blur, which covers the whole screen.

## Credits

- **AlexZero** and goodfeelings: the original Leonida Menu for PS5, its design, menu tree and wording.
- **letilav0/VISE** (MIT) and **ACDevkit/Kerosene** (MIT): native usage, catalogues and techniques that
  parts of this port are adapted from.
- **GTADB.ORG** and contributors: place and landmark positions (CC BY 4.0).

The full list, file by file, is in [docs/CREDITS.md](docs/CREDITS.md).

This project is not affiliated with AlexZero, Rockstar Games or Take-Two Interactive.
