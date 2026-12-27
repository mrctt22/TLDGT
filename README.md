# The Long Drive Godot Traffic Mod

Unofficial traffic mod for **The Long Drive** (Godot build, engine 4.8.0,
project version `2026/12/25`).

The mod adds moving cars to the main road in both directions of travel, using
the base game's real car scenes. The traffic cars can also be taken by the
player: when the player is on foot, nearby cars can be stopped, opened and
entered; once occupied, a traffic car becomes an ordinary, saveable player
vehicle.

> This repository contains the mod source code and documentation, including
> screenshots. It does not contain the game executable, game project, extracted
> assets or prebuilt packs. The base game is required to use the mod.

## Download and loader

Prebuilt packages are published on the
[Releases](https://github.com/mrctt22/TLDGT/releases) page: the compiled
`tld_traffic.pck` and a ready-to-install zip. The separate mod loader is
published in [TLDGML](https://github.com/mrctt22/TLDGML).

## Screenshots

![Traffic cars on the main road](docs/screenshots/traffic_road_pair.jpg)

*Traffic cars sharing the main road.*

![Traffic cars approaching along the main road](docs/screenshots/traffic_road_single.jpg)

*Traffic approaching along a curve.*

![The Traffic settings page in the main menu](docs/screenshots/traffic_menu.png)

*The Traffic settings page in the main menu.*

![The end of the traffic](docs/screenshots/20261227190329_1.jpg)

*The end of the traffic.*


## Repository contents

| File | Purpose |
| --- | --- |
| `mod.json` | Mod manifest |
| `main.gd` | Entry point; creates the traffic manager and registers the Traffic settings page |
| `traffic_manager.gd` | Road following, spawning and recycling, vehicle control, collisions, player interaction and handoff |
| `docs/screenshots/` | Documentation screenshots of the mod in game |
| `README.md` | This file |

The mod expects to be loaded from `res://mods/tld_traffic/` inside a mounted
PCK. It requires a compatible mod manager that reads `mod.json`, mounts the
PCK and loads the entry script; the loader is published separately in
[TLDGML](https://github.com/mrctt22/TLDGML), not in this repository. Prebuilt
packages can be downloaded from
[Releases](https://github.com/mrctt22/TLDGT/releases).

## Features

- Traffic on the **main road** in both directions, in the correct lane.
- Uses the base game's **20 road car scenes** (Car01 and Car02–Car12,
  including van, station wagon, soft-top and off-road variants).
- Random selection without immediate repetitions. When a traffic car is
  recycled, a fresh random car is created instead of reusing the same model,
  color and wear; this also applies when only one car is configured.
- Cars follow the road through curves and slopes and keep a safe distance from
  cars travelling in the same direction.
- Realistic randomized paint and condition from the base game's vehicles.
- Real collision bodies remain active while traffic is moving, for both
  player vehicles and the on-foot character.
- **Stop traffic on foot** toggle: when on, nearby cars brake and stop so the
  player can open and take them. When off, traffic keeps flowing; collisions
  remain active.
- Traffic cars can be used by the player: after sitting in one, it leaves the
  traffic manager, is unfrozen, joins the normal vehicle groups and becomes a
  regular saveable vehicle. A replacement traffic car is spawned to maintain
  the configured count.
- In-game configuration page with live changes. Settings persist.
- Single-player only; traffic is disabled while the game reports an online
  session.

## Building and installing

This repository is source-only. To produce an installable mod, pack the source
files with a Godot PCK builder using the prefix `res://mods/tld_traffic/`. The
resulting `tld_traffic.pck` and `mod.json` are installed together:

```text
<The Long Drive>/
  mods/
    tld_traffic/
      mod.json
      tld_traffic.pck
```

The game must already have a compatible mod manager configured (the
[TLDGML loader](https://github.com/mrctt22/TLDGML) or an equivalent one, for
example an `override.cfg` with an `[autoload_prepend]` entry that loads the
manager). A mod manager, PCK builder, game files and game assets are not
included in this repository.

The manifest is pinned to game version `2026/12/25` and Godot `4.8`. A future
game update may require changes to the internal road/vehicle calls.

## Configuration

The **Traffic** page appears in both the main menu and the pause menu.

| Setting | Values | Default |
| --- | --- | --- |
| Traffic enabled | on/off | on |
| Stop traffic on foot | on/off | on |
| Number of cars | 0–20 | 6 |
| Speed range | 5–200 km/h, 1 km/h steps | 35–60 km/h |
| Direction | Both directions / Road forward only / Road backward only | Both directions |

- **Number of cars** is the total number of traffic vehicles, not per lane.
- Each car's target speed is chosen from the configured range.
- **Both directions** splits cars between the two lanes.
- **Road forward only** follows increasing road chainage; **Road backward
  only** follows decreasing chainage.
- Changes are applied live while a world is running. Changing direction
  recreates the traffic in the selected direction.
- The speed fields accept any whole value from 5 to 200 km/h. Confirm a typed
  value with Enter or by moving focus to another field; the arrow buttons step
  by 1 km/h.
- **Stop traffic on foot** is saved with the other settings. It can be changed
  live; turning it off releases any cars currently stopped for the player.

The configuration file is `user://tld_traffic.cfg` (on Windows, normally
`%APPDATA%\TLD\tld_traffic.cfg`). A typical file is:

```ini
[traffic]

enabled=true
stop_on_foot=true
count=6
speed_min_kmh=35.0
speed_max_kmh=60.0
direction="both"
```

Existing files without `stop_on_foot` use the default value `true`.

## Using traffic cars

1. Make sure **Stop traffic on foot** is on and that you are on foot. While
   driving another vehicle, traffic does not stop for you.
2. Approach the road. Cars that are heading toward you start braking earlier
   based on their speed; other cars are stopped when they come close. A stopped
   car remains stopped until you move away (about 70 m) or take it.
3. Open a door and sit down using the normal game interaction. While the car
   is stopped near you, its vehicle scripts are active so doors, seats, engine
   bay and parts can be used.
4. Once occupied, the car leaves traffic, is unfrozen, restored to the normal
   vehicle groups and moved under the game world. It becomes an ordinary car:
   the engine, battery, fuel, lights, parts and saving work normally.
5. A replacement traffic car is created to keep the configured number of
   traffic vehicles.

If you open a door or remove a part without getting in, the car stays in
traffic; when you move away, its scripts are disabled again and it drives on.
The handbrake is engaged as on the base game's cars.

## How it works

- `main.gd` creates a `traffic_manager.gd` node and waits for the game's
  `Menu` singleton before adding the settings page.
- The manager finds the active world's main road through its `road` node and
  uses `road._line()` and `road._nearest()` to sample the road centerline and
  tangent.
- Cars are instantiated from the base game's `PackedScene`s, allowed to settle
  on the road, then frozen in kinematic mode. The manager moves them with
  `global_transform`; wheel transforms are updated manually while the vehicle
  scripts are disabled.
- The original groups (`saveable`, `vehicle`, `tld_cars`, `origin_shift`) are
  recorded and removed while the car is pure traffic. Its collision objects
  are kept active with `DISABLE_MODE_KEEP_ACTIVE`, and the `Ghost` and `Cargo`
  bodies are moved with the car.
- When the player is on foot and the stop behavior is enabled, nearby cars are
  held and their scripts are enabled while the car is still frozen. When an
  occupant is detected, the original groups are restored, the car is unfrozen
  and taken out of the traffic container.
- Cars farther than about 620 m from the player are removed and replaced by a
  newly spawned random car.
- The manager follows the game's floating origin (`FloatingOrigin`) by
  computing positions in road space and converting them to world-local
  space.

### Known limitations

- Traffic exists only on the main road; there are no cars on side roads or in
  parking areas.
- Traffic cars do not change lanes or avoid obstacles. They only keep distance
  from other traffic and stop for the on-foot player when enabled.
- The pool contains only `car*` road cars from the base game. There are no
  buses, bikes, trailers, tractors, pedestrians, or vehicles added by other
  mods.
- While a car is pure traffic it is kinematic and not drivable; it becomes a
  normal vehicle only after the player gets in.
- Cars stopped for the player can block a lane. They resume when the player
  leaves or takes one.
- The mod uses internal road and vehicle APIs from the pinned game version.
  An updated game may need adaptations.
- This is an unofficial mod and is not affiliated with or endorsed by the
  game's developer. It does not redistribute game files or assets.

## Version

Current source version: **0.3.0**.

- 0.3.0 — added the Stop traffic on foot toggle; traffic recycling now
  respawns a new random car, fixing the single-car case.
- 0.2.1 — 1 km/h speed input steps; active collisions for frozen traffic cars.
- 0.2.0 — traffic cars became usable by the player.
- 0.1.0 — initial road traffic.
