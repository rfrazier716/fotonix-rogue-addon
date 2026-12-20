# FotonixRogue

rfrazier716's custom Combat Rogue addon for WoW Forever. Two alerts:

1. **Interrupt window** - when your target (or focus) casts, a bar shows the
   cast with a tick at the late-interrupt window (last 0.6s, capped at 30% of
   cast time). Amber "KICK? hold..." before the tick so you don't get
   fake-cast baited; flashing red past it. Recommends Kick, Gouge, Kidney
   Shot, or Blind from cooldowns, energy, range, and combo points.
   Uninterruptible casts are labeled instead of wasting a Kick.
2. **Riposte** - flashes green when Riposte becomes usable after a parry.
   Dim version if it procced but you're short the 10 energy.
   Note: Riposte is off the GCD, so macroing it above Sinister Strike fires
   it automatically:
   ```
   #showtooltip Sinister Strike
   /cast Riposte
   /cast Sinister Strike
   ```
   The alert is the backup / learning aid.

The addon only displays information. It never casts for you (protected
actions require your keypress anyway).

## Install on Steam Deck

1. Switch to Desktop Mode, open Konsole.
2. Clone or copy this repo somewhere in your home folder, e.g.
   `git clone <repo-url> ~/fotonix-rogue-addon`
3. `cd ~/fotonix-rogue-addon && ./install.sh`
   The script searches Steam Proton prefixes, Lutris, Heroic, and Bottles
   for a `World of Warcraft/.../Interface/AddOns` folder. If it finds
   several, you pick once; the choice is remembered in
   `~/.config/fotonix-rogue/addons-path`.
   If it finds none, locate the folder manually (usually
   `~/.steam/steam/steamapps/compatdata/<id>/pfx/drive_c/Program Files (x86)/World of Warcraft/`)
   and run `ADDONS_PATH='/path/to/Interface/AddOns' ./install.sh`.
4. Restart WoW or log out to character select, enable **FotonixRogue** in
   the AddOns list. If it shows out of date, tick "Load out of date AddOns"
   or copy the `## Interface:` number from a working addon's .toc.
5. In game: `/fr test` shows both alerts so you can drag them into place,
   then `/fr lock`.

## Update

`./update.sh` - git-pulls (if cloned) and reinstalls. Code edits also apply
in game with `/reload` after reinstalling; a full restart is only needed
when the addon is first added.

Optional: add `update.sh` as a non-Steam game / desktop shortcut so updating
is one tap from Desktop Mode.

## Commands

- `/fr test` - fake cast + fake Riposte for positioning
- `/fr lock` - lock/unlock dragging (both frames)
- `/fr scale 1.2` - size, 0.5 to 3
- `/fr sound` - toggle warning sounds
- `/fr window 0.6` - seconds before cast end when the flash starts

## FotonixGather (herbalism spawn pins)

Separate addon in this repo, installed alongside FotonixRogue by
`install.sh` and the manager (each can be installed/uninstalled on its
own in the manager). It pins herb spawn points on the world map and
minimap, colored by skill band for your Herbalism skill
(red/orange/yellow/green/grey), with a draggable nearest-herb readout.

**Pins are possible spawn points, not live nodes.** A pin means a herb
can spawn there; it may have been picked or not be up. Addons cannot
ask the game where live nodes are.

Spawn data comes from the [TrepDB](https://www.curseforge.com/wow/addons/trepdb)
addon (optional dependency, GPL-3.0): install and enable TrepDB or
FotonixGather shows no pins and says so in chat. No TrepDB data is
bundled here; see `FotonixGather/NOTICE.md` for attribution. The
manager surfaces the dependency and links to CurseForge; it does not
download third-party addons.

Spots where you actually gather a known herb are remembered and nearby
pins dim for 15 minutes (configurable), so you can see where you have
already swept.

Commands:

- `/fg on` / `/fg off` - all pins
- `/fg world` / `/fg minimap` / `/fg nearest` - toggle each display
- `/fg grey` - toggle hiding grey (no skill-up) herbs
- `/fg red` - toggle hiding red (too high skill) herbs; hidden by default
- `/fg herb <name>` / `/fg herb all` - filter to one herb in this zone
- `/fg dim <minutes>` - how long gathered spots stay dimmed
- `/fg mark` - mark this spot as gathered; `/fg clear` forgets records
- `/fg status` - TrepDB state, skill, node count, current filters

The minimap button toggles pins (left-click), cycles the herb filter
for the current zone (right-click), and drags to reposition.

Not yet tested in game. Logic (skill bands, TrepDB route decoding,
filters, nearest, dimming) is unit-tested outside the game:
`lua5.1 tests/test_logic.lua`.

## Performance

Event-driven: no per-frame work while idle or out of combat. During a cast
it polls per frame (flash timing is the point); Riposte checks run at 20Hz
in combat only.

## Tuning

Energy costs and spell IDs live in the `COUNTERS` table and `RIPOSTE_ID`
at the top of `FotonixRogue/FotonixRogue.lua`. Classic values: Kick 25,
Gouge 45, Kidney 25, Blind 30, Riposte 10. Edit if Forever differs.
