# Quest Toggle

> **Credit:** the sorting and objective-sound features were inspired by and referenced from **Improved Forever: Quest Tracker**, the quest sorting module of [Improved Forever](https://github.com/markgravity/ImprovedForever) by markg ([Quest Tracker on CurseForge](https://www.curseforge.com/projects/1736883)).

Quest tracking tools for World of Warcraft Forever.

## Features

- **Toggle All:** one button in the map's quest log tracks or untracks every quest. A **T** button on each zone header does the same for that zone. (`/qt`)
- **Track Zone:** a **TZ** button next to **S** on the tracker, or **Toggle Zone** in the map's quest log, untracks everything except pinned quests, then tracks the quests of your current zone (under the zone's heading or with a marker in it).
- **Pin:** a pin button on each quest in the log, in the objective tracker and on an open quest card. Pinned quests stay tracked and stay at the top of the tracker.
- **Sort:** an **S** button on the tracker's Quests header sorts tracked quests by zone, level, title or distance. Completed quests can stay in place, go to the top or go to the bottom. The focused quest is always first, then pinned quests, then the rest. (`/qt sort`)
- **Objective sound:** plays a sound when a quest objective is completed.

All settings are in Game Menu > Options > AddOns > Quest Toggle (`/qt options`) and in the **S** menu. Settings are saved in `QuestToggleDB`.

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
