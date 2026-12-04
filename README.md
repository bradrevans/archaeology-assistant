# Archaeology Assistant (RS3 Client Plugin)

**Author:** Brad Evans  
**Required Dependency:** `PrettyUI` (`6398181`)

An official **RuneScape 3 Client API** plugin (Lua 5.4.8) that scans your inventory for damaged and restored Archaeology artefacts, calculates the restoration materials required, tracks your owned materials and artefacts across your **Backpack**, **Workbench Storage**, **Material Storage**, **Bank**, and **Waterfiend BoB**, and provides live `Owned / Required` (`x/x`) progress, exact material deficits, 3D world excavation spot indicators, and step-by-step **Locate** navigation across every dig site and material cache.

---

## Plugin Features
- **Dynamic Client `DBTable` Data + Minimal Wiki Extras**:
  - At startup, [`core/db_extractor.lua`](core/db_extractor.lua) dynamically extracts all 72 materials, 250 artefacts, 79 permanent collections (filtering out seasonal event collections), and 102 excavation hotspots directly from RS3's `DBTable` / `DBRow` APIs so new dig sites and collections stay current automatically.
  - Only fields not exposed on `DBRow`s (artefact chronote values in `Artefacts.CHRONOTES` and collection reward/repeatability metadata in `Collections.EXTRAS`) are maintained in `data/*.lua` via `scripts/update_wiki_data.py`.
- **Three Dedicated Views (Tabs) with Sticky Header**:
  - Navigation tabs, search/level filters, and sync status badges (`Collectors`, `Workbench`, `Storage`, `Bank`) remain pinned above the scroll area while scrolling.
  - **Collections Tab (First)**:
    - Lists all 79 RS3 Archaeology collections with required levels, collector NPCs, and required artefacts.
    - **Account Benefits & Relic Powers Highlighted**: Highlights critical unlocks with visual tags and distinct styling under the **Reward** column:
      - **Relic / Monolith Powers** in Cyan (e.g. `Font of Life (+500 Max LP)`, `Pouch Protector`, `Death Ward`, `Inspire Genius`, `Inspire Love`, `Inspire Effort`, `Inspire Awe`, `Nexus Mod`).
      - **T97 Weapon Components** in Gold (e.g. `Inquisitor staff piece`).
      - **Mystery & Blueprint Unlocks** in Amber (e.g. `Howl's Thinking Cap`, `Koschei's needle`).
      - **Repeatable Tetracompass Farming** in Cream (e.g. Green Gobbo Goodies, Red Rum Relics, Zarosian, Guthixian).
    - **Automatic VarPlayer Collector Sync**: Syncs all 13 collectors, completed collections (`_COMPLETE`), and partially submitted artefacts in one pass via `var.VarPlayer.COLLECTION_*` and `config.Achievement.FromID` whenever you carry/equip your Archaeology Journal or walk within 32 tiles of the Archaeology Guild noticeboard. Live hand-ins to collectors in dialogue also update collection progress immediately.
    - **Per-Collector Sync Tracking (`Collectors: X/13`)**: Dedicated toolbar badge on the Collections tab showing live sync status across all 13 collectors, with colour-coded checklist tooltips.
    - **Proportional Collection & Reward Resizing**: Window resize width is shared proportionally between **Collection** and **Reward** so both remain legible.
    - **Progress Column & Artefact Distinction**: Shows live completion progress as `X / Y` (handed in + restored + damaged out of total required). Previously submitted items are displayed in distinct **Cyan** in the collection tooltip alongside exact Bag, Bench, and Bank locations for restored and damaged pieces.
    - **Multi-Collection Tracking ("Collection-Level Pinning")**:
      - Click `Track` on any collection to track it; track multiple collections simultaneously.
      - Automatically sets required artefact targets and scales required restoration materials and deficits in the Materials tab (excluding any artefacts already submitted to collectors).
      - Excavating duplicate damaged artefacts for a tracked collection does not inflate your target repair count beyond what the collection needs.
      - Displays tracked collection tags on artefacts in the Artefacts tab.
    - **Clean Tooltip Inspection**: Hovering any collection shows the collector's exact hand-in location across Gielinor, account benefits, recurring rewards, chronotes, level readiness (`Can gather X/Y`), and a concise checklist of every required artefact with its live status (`Handed in to collector`, `Restored (in Bag/Bank)`, `Damaged (in Bag/Bank)`, `Missing`) plus `[Locked - Need Lv N]` tags for artefacts above your Archaeology level.
    - **Dropdown Toolbar & Bulk Target Controls**: Toolbar dropdown menus with per-option hover tooltips, including collection view filtering (`Show: All`, `Incomplete`, `Targeted`, `Powers/Relics`, `Tetra Pieces`), a **`Targets` dropdown** (`Target Max`, `Target Min`, and `Reset` across all tracked collections), `Clear`, and `Collectors: X/13`, plus Ribbon Bar Plugin Hub controls with delayed unclipped tooltips (**Collections Level Filter** dropdown: `Can Start` [default], `Can Complete`, and `Show All`; `3D Excavation Spots`; `Locate Mats: Caches Only / Caches + Hotspots`; and independent `Backpack`, `Material Storage`, `Bank`, `Workbench Storage`, and `Beast of Burden` source toggles).
    - **Targeted Collections Total Chronotes Bounty**: Displays the combined total Chronote payout across all currently targeted collections in the summary tiles.
  - **Artefacts Tab (Second)**:
    - Scans damaged and restored artefacts across your **Backpack**, **Workbench Storage**, **Bank**, and **Waterfiend BoB**, including uncollected artefacts targeted by collections.
    - **`Dmg / Rst` Column & Location Tags**: Displays `Damaged / Restored` counts with `(Bag)`, `(BoB)`, `(Bench)`, `(Bank)`, or `(Multi)` tags (prioritising `(Bag)` when restored copies are in your backpack), with full breakdowns in the hover tooltip.
    - **Artefact Ownership & Readiness Status (`X/Y Ready`)**: Displays exact repair readiness (`X/Y Ready`) with colour-coded status text (**Green** when ready, **Orange** when only materials are short, and **Red** when damaged artefacts are short, materials are short, or you lack the Archaeology level to gather it yet, showing `Need Lv N` / `X/Y (Need Lv N)`), with full material deficits and level requirements in the hover tooltip.
    - **Uncollected Artefact Display & Recipe Deficits**: When collections are tracked, uncollected artefacts are displayed alongside owned artefacts, and their complete restoration materials are added to the Materials tab deficit calculations.
    - **Proportional Artefact & Location Columns + Locate Button**: Displays a clickable **Locate** button alongside the excavation hotspot and dig site for every artefact (e.g. `Venator remains (Kharid-et)`), with **Artefact** and **Location** sharing resize width proportionally.
    - **Source, Status & Duplicate Dropdown Filters**: Dedicated toolbar dropdowns with hover tooltips for source (`Show: All`, `Tracked`, `Owned`), repair readiness **Status** (`Status: All`, `Ready`, `Missing Mats`, `Missing Artefact`, `Excluded`), and duplicate handling (`Dupes: All`, `Dupes: 1x`, `Include: 0`).
    - Displays in-game item icons alongside artefact names.
    - Hovering any row displays a rich floating tooltip with an enlarged (32x32) in-game item sprite, location, workbench category, restoration XP, Chronotes, targeted collection sources, and the complete materials recipe with live `owned / required` quantities scaled to your target count.
    - Direct **Include** quantity controls (**`+` / `-`** steppers and click-to-edit numeric input, with `0` cleanly excluding an artefact from material calculations).
    - Summary tiles showing total included artefacts, immediately restorable count, total potential Archaeology XP, and Chronotes.
  - **Materials Tab (Third)**:
    - Calculates exact restoration materials required based on tracked artefacts and targeted collections.
    - Displays in-game item icons alongside material names.
    - Hovering any row displays a rich floating tooltip with an enlarged (32x32) in-game item sprite, exact container breakdown (`Bag`, `BoB`, `Storage`, `Bank`), total deficit, and all known excavation cache / dig site locations.
    - Displays required excavation `Lvl`, clickable **Locate** button + material cache / dig site `Location`, `Owned / Req` progress, and `Short` deficit.
    - **Show Filter Dropdown & Withdrawal Status** (`Show: All`, `Short Only`, `Short / Bank / BoB`) to focus on missing items or materials you need to withdraw from your Bank / Waterfiend BoB.
- **Step-by-Step Locate & Multi-Stage Navigation (Artefacts & Materials)**:
  - **Per-Row Locate Toggle**: Click the **Locate** button next to any artefact or Archaeology material location to start guided navigation (disabled for Tetracompass artefacts).
  - **Companion `Locating` Window (`ui/locate_window.lua`)**: Opens in its own movable, resizable, scrollable `PrettyUI` window displaying the item icon, colour-coded item title (**Cyan** for artefacts, **Gold** for materials), light-yellow location/source subtitle, and live step instructions with tile distance. Your active target persists across sessions in `PersistentDB`, auto-clears once your needed count reaches `0`, and stops when you close the `Locating` window or click **Locate** again (toggleable via the Plugin Hub or hotkey).
  - **UI Highlights (`ui/item_highlight.lua`)**: Pulsing cyan highlights on travel items (such as the Archaeology journal, Master archaeologist's outfit, Archaeology teleports, Ring of kinship, and Slayer cape) in both your **Backpack** and **Worn Equipment**, target dig sites on the **Dig Sites map** (`667:11`), target destinations on the **Orthen teleportation device** (`71:9`), and full-width matching options in choice dialogs.
  - **Multi-Stage Sub-Zone Routing & 3D World Route (`data/locations.lua`, `core/nav_memory.lua`)**: Routes through multi-room, multi-island, and multi-floor dig site transitions (doors, lifts, stairs, portals, Infernal Source Chaos/Dagon portal rings, gravitational cores, and Orthen teleportation devices — automatically falling back to surface doors/stairs when an Orthen node isn't unlocked yet via `ARCH_ORTHEN_MQ_PORTALS` / `ARCH_MYSTERY_ORTHEN_PORTALS_COMPLETED`) across all dig sites and overworld caches using a camera-aligned directional chevron arrow + tile distance at long range (`> 30` tiles or off-screen), a 3D world line within `6–30` tiles, and colour-coded overhead indicators right at the spot (`<= 5` tiles), while remembering live spot coordinates via `NavMemory` (toggleable via **Route** in the Plugin Hub, with an adjustable **Route Opacity** slider).
  - **Material Cache Priority Setting**: Use the **Locate Mats** dropdown in the Ribbon Bar Plugin Hub to choose between **Caches Only** and **Caches + Hotspots**.
- **Custom Hotkeys & Toast Alerts (`ui/hotkeys.lua`)**:
  - Customizable keybinds in the Plugin Hub for toggling the **Window**, **Overheads**, **Route**, and **Locate Window**, with top-of-screen toast notifications rendered above all UI windows.
- **In-Game Excavation Spot Highlighting & Overhead Deficit Indicators (Artefacts & Materials)**:
  - Scans nearby active world objects (`LocList`) for **Material Caches** (`Material cache (...)`) and **Excavation Hotspots** (including **covered** excavation spots via `parentConfig` fallback) yielding materials or artefacts you currently need, with **Compact Overheads** mode and customizable size, background opacity, and text opacity sliders in the Plugin Hub.
  - **Shows Needed Artefacts Overhead by Name**: If an excavation hotspot yields an artefact required for your tracked collections or inclusion plan, and you do not already have enough damaged or repaired copies, the artefact appears directly on the overhead badge with its in-game item icon and cyan label displaying the artefact name (e.g. `x1 Venator dagger`).
  - **Visually Unique Styling**: Hotspots yielding needed artefacts feature a distinct, vibrant **Cyan** border and downward pointer chevron so you can identify needed artefact spots across the dig site at a glance.
  - Overhead indicators display each obtainable needed material with its in-game item sprite, live deficit quantity, and percentage likelihood based on the spot's material pool (e.g. `100%` for material caches, `25%` for 4-material hotspots).
  - **Active & Proximity Priority**: Currently excavated hotspots are prioritised on top (`MoveToFront()`), followed by nearest spots (`distSq`), with raised zoom-scaled offsets to keep time sprites clear.
  - **Dynamic Real-Time Dismissal ("until they're gone")**: As you collect materials (via inventory updates or Sign of the Porter cart transfers) or excavate damaged artefacts, required counts decrease in real time; once all needed items from a spot are satisfied, the indicator and highlight vanish automatically.
  - **Zero-Stutter Performance Architecture**: Fast-path stationary caching bypasses world object searches when standing still excavating, slot text/layout is cached during `Event.Draw`, projection calls avoid per-frame closure allocations, and `LocType`/cursor config scoring filters out non-excavation decorative scenery sharing a hotspot name.
  - Fully click-through: does not block interaction with the world or the excavation spot.
- **Porter, Cart & Area Loot Handling**:
  - Automatically retains gathered material progress when depositing via **Material Carts**, Bank Deposit Boxes, or bank chests without requiring a manual Material Storage resync.
  - Automatically credits Sign of the Porter, Grace of the Elves, Boon of Crondis, and Imp-Souled material/artefact gains and transfers (to Material Storage or Bank) via client chat event handling (`chatAccess` permission), and reconciles Waterfiend BoB Straight Flush transfers into your Bank.
  - Correctly distinguishes material deposits from dropping items (MiniMenu `Drop` action decreases owned counts naturally) and artefact restoration (where required materials are consumed).
  - Area Loot, dialogue containers, and restoration recipe inspection windows are strictly isolated and never overwrite storage cache or reset tracker state.

---

## Architecture & Project Structure

The codebase follows **SOLID** and **DRY** principles with small, single-responsibility modules organized into `core/`, `data/`, and `ui/`.

### Runtime Plugin Files (Bundled into `dist/archaeology-assistant`)
- [`plugin.json`](plugin.json) — RS3 plugin manifest (declares `prettyui: 6398181` dependency, `chatAccess` permission, and ribbon bar icon)
- [`main.lua`](main.lua) — Plugin entrypoint, event subscriptions, and `PluginShutdown()` persistence hook
- [`tracker.lua`](tracker.lua) — State coordinator for source modes, filters, collection progress, and material/artefact deficit calculations
- **`core/` — Single-Responsibility Domain & Infrastructure Modules**:
  - [`core/utils.lua`](core/utils.lua) — Shared string normalization, HTML/colour tag stripping, number formatting, and table helpers
  - [`core/db.lua`](core/db.lua) — Account-scoped `PersistentDB` wrapper (with legacy key migration) and deterministic map/set/submission serializers
  - [`core/db_extractor.lua`](core/db_extractor.lua) — Runtime `DBTable` / `DBRow` extractor populating materials, artefacts, collections, and hotspots directly from the RS3 client
  - [`core/inventory_scanner.lua`](core/inventory_scanner.lua) — Backpack, Workbench Storage, Bank, Material Storage, and Waterfiend BoB scanner with Area Loot and recipe preview isolation
  - [`core/noticeboard_scanner.lua`](core/noticeboard_scanner.lua) — `VarPlayer.COLLECTION_*` and `config.Achievement` collector sync engine (gated on Archaeology Journal or Guild noticeboard proximity)
  - [`core/chat_parser.lua`](core/chat_parser.lua) — Sign of the Porter, Grace of the Elves, Imp-Souled, Boon of Crondis, Straight Flush, collector hand-in, and excavation discovery chat parser
  - [`core/nav_memory.lua`](core/nav_memory.lua) — Account-scoped runtime coordinate cache persisting discovered hotspot and material cache locations in `PersistentDB`
  - [`core/collection_tracker.lua`](core/collection_tracker.lua) — Collection tracking targets, submission state, and collector completion helpers
  - [`core/deficit_calculator.lua`](core/deficit_calculator.lua) — Artefact inclusion, readiness, and material deficit calculation engine
  - [`core/spot_scanner.lua`](core/spot_scanner.lua) — World `LocList` excavation hotspot and material cache scanner and filter logic
- **`data/` — Slimmed Runtime Shells, Navigation Graph & Wiki Extras**:
  - [`data/materials.lua`](data/materials.lua) — Runtime shell populated by `DBExtractor.syncAll()`
  - [`data/artefacts.lua`](data/artefacts.lua) — Runtime shell + `Artefacts.CHRONOTES` lookup (45 entries not exposed on `DBRow`s)
  - [`data/hotspots.lua`](data/hotspots.lua) — Runtime shell populated by `DBExtractor.syncAll()`
  - [`data/collections.lua`](data/collections.lua) — Runtime shell + `Collections.EXTRAS` metadata (79 entries for rewards/repeatability)
  - [`data/locations.lua`](data/locations.lua) — Dig site arrival zones, sub-zone transition graph, verified hotspot/cache coordinates, and multi-stage guidance resolver
- **`ui/` — Modular PrettyUI Components**:
  - [`ui/theme.lua`](ui/theme.lua) — Shared colour palette, layout constants, font resolution, and text wrapping height measurement
  - [`ui/tooltip.lua`](ui/tooltip.lua) — Floating tooltip component and tooltip content builders for collections, artefacts, materials, and sync badges
  - [`ui/widgets.lua`](ui/widgets.lua) — Reusable UI component factories (toolbar buttons, locate buttons, sync badges, collector sync pill, table rows, resize handles)
  - [`ui/window.lua`](ui/window.lua) — Main `PrettyUI` movable, resizable, scrollable 3-tab window, dropdown menus, and lifecycle coordinator
  - [`ui/hub.lua`](ui/hub.lua) — Ribbon Bar Plugin Hub settings panel, sliders, hotkey capture buttons, and delayed tooltips
  - [`ui/tables.lua`](ui/tables.lua) — Virtualized table builders, row pools, and inline numeric inputs for Collections, Artefacts, and Materials
  - [`ui/hotkeys.lua`](ui/hotkeys.lua) — Custom keybind registry, capture flow, and `Event.KeyDown` dispatcher
  - [`ui/locate_controller.lua`](ui/locate_controller.lua) — Active Locate target state, persistence, and `Locating` window synchronization
  - [`ui/locate_window.lua`](ui/locate_window.lua) — Movable, resizable, scrollable `PrettyUI` companion window for active Locate navigation
  - [`ui/item_highlight.lua`](ui/item_highlight.lua) — Two-phase Backpack, Worn Equipment, Dig Sites map (`667:11`), and choice-dialog highlighter
  - [`ui/overlay.lua`](ui/overlay.lua) — In-game 3D world spot highlighter and overhead deficit/focus indicator manager
  - [`ui/guidance_renderer.lua`](ui/guidance_renderer.lua) — 3D world route line, directional chevron arrow, and top-layer toast renderer

### Cross-Platform Python Toolchain (Excluded from Plugin Bundle)
All build, Wiki data scraping, validation, deployment, and Mod.io packaging tasks are written in standard-library **Python 3.10+** (`manage.py` and `scripts/*.py`) so they run identically on **Windows, macOS, and Linux** without external pip dependencies:
- [`manage.py`](manage.py) — Unified cross-platform CLI entrypoint (`update-data`, `build`, `deploy`, `package`, `launch-beta`)
- [`scripts/update_wiki_data.py`](scripts/update_wiki_data.py) — Scrapes supplemental Wiki metadata not exposed on game `DBRow`s (artefact chronotes and collection rewards/benefits) from `https://runescape.wiki` and regenerates the slim `data/*.lua` files
- [`scripts/generate_locations.py`](scripts/generate_locations.py) — Extracts and validates dig site sub-zone bounding boxes, multi-stage transition coordinates/dialog options, and hotspot/cache world coordinates into `data/locations.lua`
- [`scripts/build_plugin.py`](scripts/build_plugin.py) — Validates `plugin.json`, Lua syntax/brace balance, local `require(...)` graph, and data integrity, then stages the runtime bundle in `dist/archaeology-assistant/` (and optionally deploys to the local RS3 plugin directory)
- [`scripts/package_submission.py`](scripts/package_submission.py) — Runs the full build validation and packages `dist/archaeology-assistant-v<version>.zip` with root-level `main.lua` and `plugin.json` for Mod.io
- [`scripts/launch_beta.py`](scripts/launch_beta.py) — Builds, deploys, and opens the `rs-launch://` URI via the OS URL handler
- [`deploy.cmd`](deploy.cmd), [`package.cmd`](package.cmd), [`launch-beta.cmd`](launch-beta.cmd) — Convenience Windows batch wrappers that invoke `manage.py`

---

## Developer Workflow: Updating Data, Building & Packaging

### Prerequisites
- **Python 3.10+** (no third-party packages required; uses only Python's standard library).

### 1. Refresh Supplemental Wiki Metadata (Chronotes & Collection Rewards)
Core materials, artefacts, collections, collector locations, and hotspots are loaded dynamically from the RuneScape client's `DBTable`s at runtime. To refresh the supplemental metadata not exposed on `DBRow`s (artefact chronote values and collection rewards/benefits), run:
```bash
python manage.py update-data
```
*(Pass `--dry-run` to fetch and validate Wiki data without writing files.)*

### 2. Validate & Build the Runtime Plugin Bundle
To validate `plugin.json`, Lua module imports, and data cross-references and stage the clean bundle in `dist/archaeology-assistant/`:
```bash
python manage.py build
```

### 3. Deploy Locally to the RS3 Client
To build and copy the staged files directly into your local RS3 `dev_plugins/archaeology-assistant` directories (`RuneScape-BETA\dev_plugins` and `RuneScape\dev_plugins`):
```bash
python manage.py deploy
```
*(On Windows, you can also double-click `deploy.cmd`, or run `python manage.py deploy --update-data` to refresh Wiki data and deploy in one command.)*

### 4. Package for Mod.io Submission
To generate a clean, validated submission archive ready for upload to [Mod.io](https://mod.io/g/runescape):
```bash
python manage.py package
```
*(On Windows, you can also double-click `package.cmd`.)*  
This command:
1. Validates `plugin.json` fields, manifest dependencies, Lua brace balance, `require(...)` resolution, and Wiki data cross-references.
2. Stages a clean production bundle in `dist/archaeology-assistant/` excluding all build scripts and documentation.
3. Compresses the bundle into `dist/archaeology-assistant-v1.1.1.zip` with forward-slash relative paths and verifies that `main.lua` and `plugin.json` sit strictly at the root of the ZIP archive.

### 5. Enable, Permissions & Reload in the RS3 Client
1. In the Beta lobby, click **Import Save** to copy your live character into the Beta world, then enter the game.
2. Open the RS3 Developer Console (`Alt` + `` ` ``) and run:
   - `prf` — Refresh the plugin list
   - `pon prettyui` — Enable the `PrettyUI` dependency
   - `ppr archaeology-assistant` — Unlock the permissions checkbox for `archaeology-assistant` in Dev Mode
3. Open the in-game **Plugin Hub** menu, select **Archaeology Assistant**, and manually tick the **`chatAccess`** permission checkbox (required for Sign of the Porter & Grace of the Elves excavation tracking).
4. Enable or reload the plugin from the Developer Console (`Alt` + `` ` ``):
   - `pon archaeology-assistant` — Enable the plugin
   - `prl archaeology-assistant` — Reload the plugin after running `python manage.py deploy`

> **Note on `requiredPermissions` in Dev Mode:**
> For store-installed plugins, the client prompts players to accept required permissions during installation. For local `dev_plugins`, required permissions start locked in the Plugin Hub UI. Running `ppr archaeology-assistant` in the developer console unlocks the checkbox so you can manually tick `chatAccess` in the in-game Plugin Hub settings.
