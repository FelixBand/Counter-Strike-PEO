# Todo

Things that are still missing or not true to the original. The first two lists were left out on purpose: they are big, or they could
cost frames. References: CSSDK and ReGameDLL_CS (s1lentq) for the game rules, xash3d-fwgs for the engine. CSSDK and xash3d are GPL v3: read them
for behaviour and numbers, do not paste their code into this mod.

## Needs new data first (converter or baked assets)

- **Tactical shield for Terrorists** (they may pick one up in the original): only the Counter-Terrorist upper bodies with it are baked.

## Could cost frames: measure before and after

- Dynamic lights (`engine/fx.lua`) light up the map, not the players or the gun in your hands.

## Rules and features

- VIP rounds: the bots who guard the VIP lose nearly every round on as_oilrig (2 wins in 25). as_oilrig also misses the helicopter above its safety zone.
- Bots rarely plant the bomb (2 plants in 14 rounds), and the team that wins the first round keeps its rifles and often wins the rest.
- Bots get stuck on cs_militia now and then, at a fence nobody can see (about 5 % of the time).
- `bot_join_after_player` is missing.
- Somebody who joins during a round doesn't see the shields and guns that already lie on the ground.
- Escape mode (`es_` maps) has its rules, but the mod has no such map yet: only tried on another map.
- Brushes that still stand still: the swinging sign of de_torn (`func_pendulum`), fans about another axis than the vertical one, trains you
  can ride (`func_tracktrain` with a solid body).
- Map sprites that a trigger switches on (cs_747, de_survivor, the bomb effects of de_chateau and de_torn) and the `env_beam`s of de_cbble
  are not drawn.
- A pushed crate (cs_estate) carries nobody: who stands on it stays behind when it slides away. Bots don't push it on purpose.

## The original files (`cstrike/`, `valve/`, see `engine/raw/`)

- Still converted, also with the folders there: `hud.png`, `scope.png`, the round glows, `cliprelease1` and nine stereo sounds.
- Skies are read from `.tga` only, not from the `.bmp` files next to them.
- A map without a `.nav` file has no bots: they could learn the map by walking around in it, as the original bots do.
- Light on ordinary walls stops at full brightness, so very bright spots lose some of their colour (in converted maps too).
- Try it on a phone (is the folder readable there, how long does a map take?) and with player models from the internet.

## Mobile controls

- Try them on a real phone: does the mod load there at all, are the buttons in the right place, how long are the frames?
- Vibration and tilting are written against what the known phone builds offer (`lime.ui.Haptic`, `backend.mobile.MobileUtil`, the
  accelerometer of `lime.system.Sensor`), and tried with a pretend sensor only. Does tilting go the right way on Android and on an iPhone?
- Tilting has no gyroscope behind it (the engine offers none), so turning around on the spot does nothing.
- Memory: the maps with the biggest lightmap/texture sheets (de_torn 124 MB, de_airstrip 96, cs_havana 92 uncompressed, plus 2 for the map sprites; one sheet of
  de_torn is 4096x3948) may be too much for older phones. Smaller sheets for phones would halve that.
- A gamepad was tried with a pretend Xbox pad only.

## Loose ends in the code

- A bot's voice line is read from disk when it is first heard (9 to 11 ms, once per line).
- `new Map()` does not work in `runHaxeCode`, and an error there skips the whole block without a message. Use `new haxe.ds.IntMap()`.
- When a frame stops on a Lua error, the walls are missing in that one picture. A flash of sky therefore means: look for an error.
- A few frames of 15 to 30 ms per 10 seconds are left with 11 bots. They are not the bots' thinking; the cause was not found.

## The Source hybrid, for later

- At 4:3 the chat box of the engine covers the bottom of the buy menu.
- Props (`/prop`) that come with a map (`@props`), bottles, props that break, riding on a moving one.
- `/sv_ruleset 1` (`gamemodes/counter-strike/source.lua`) covers jumps, bunny hopping, moving accuracy and flashbangs. The spread and damage of
  each weapon in Source are not in it: its weapon scripts are encrypted.
