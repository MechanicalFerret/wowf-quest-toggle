# Quest Toggle

> **Credit:** the sorting and objective-sound features were inspired by and referenced from **Improved Forever: Quest Tracker**, the quest sorting module of [Improved Forever](https://github.com/markgravity/ImprovedForever) by markg ([Quest Tracker on CurseForge](https://www.curseforge.com/projects/1736883)). The sound is the game's own (`UI_QUEST_ROLLING_FORWARD_01`), which Improved Forever also plays. No code was copied; Quest Toggle is written from scratch and works standalone. Thank you to markg for the original idea.

Quest Toggle is made for World of Warcraft Forever. It does four things.

## Pin

A small **P** button sits on every quest in the map's quest log and in the upper right corner of an open quest card. A pinned quest (gold P) is:

- always tracked, even after you change zone (Only Show Current Zone never hides it, and Toggle All and the zone T buttons leave it tracked),
- shown at the top of the tracker, below the focused quest.

Pinned quests also show a gold P left of their focus button in the objective tracker (click it to unpin). Click P again to unpin, or use **Unpin all quests** in the sort menu. Pins are saved and dropped when the quest leaves your log.

## Track / untrack

A **Toggle All** button sits at the bottom right of the map's quest log. One click tracks or untracks every quest at once. Each zone header in the quest log also gets a small **T** button that does the same for only that zone's quests.

- If any quest is tracked, all quests are untracked.
- If no quests are tracked, every quest in your log is tracked, up to the game's tracking limit.
- `/qt` or `/questtoggle` does the same as the button.

## Sort the tracker

A small **S** button on the Quests header of the objective tracker opens the sort menu (also `/qt sort`). Nothing of the tracker is replaced: the addon only reorders the quest watch list, which the tracker follows.

- **Sort:** Off, by Zone, by Level, by Level (reversed), by Title, by Distance.
- **Completed quests:** keep in place, at the top, or at the bottom.
- **Current zone first** (zone sort).
- The order is always: your focused quest, then pinned quests, then the other tracked quests. Completed quests and the sort apply within the pinned and the other group.
- **Only Show Current Zone:** untracks quests from other zones and tracks them again when you enter their zone or turn the option off. While it is on, any quest tracked outside its zone is hidden the same way.
- Every setting is also in the addon's options panel (Game Menu > Options > AddOns > Quest Toggle, or `/qt options`), kept in sync with the menu.
- Shortcuts: `/qt zone|level|levelreversed|title|distance|off`, and `/qt now` to re-sort immediately.
- Not done during combat, or while the world map is open (re-sorted afterwards). A quest never seen under a zone header sorts last in a zone sort.

## Objective sound

Plays the game's own quest sound when an objective of a tracked quest is finished. On by default; toggle it in the sort menu.

## Performance

While no quest is tracked (or only one is and the sound is off), the quest log, zone and focus events and the distance timer are all unregistered or stopped. Nothing runs until a quest is tracked again. Only Show Current Zone adds a zone-change listener, and only while it is on.

Settings are saved in `QuestToggleDB`.

## Installation

### WoWUp
1. Open WoWUp and select the World of Warcraft Forever client.
2. Go to **Get Addons** and click **Install from URL**.
3. Paste `https://github.com/MechanicalFerret/wowf-quest-toggle` and click **Install**.

WoWUp will then update the addon for you when a new release is published.

### Manual
1. Download the latest zip from the [Releases](https://github.com/MechanicalFerret/wowf-quest-toggle/releases) page.
2. Extract it so the folder is named `QuestToggle` and sits inside `World of Warcraft/_forever_/Interface/AddOns`.
3. Restart the game, or run `/reload` if it is already open.
