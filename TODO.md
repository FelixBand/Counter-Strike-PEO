# Todo

Things that are still missing or not true to the original. The first two lists were left out on purpose: they are big, or they could
cost frames. References: CSSDK and ReGameDLL_CS (s1lentq) for the game rules, xash3d-fwgs for the engine. CSSDK and xash3d are GPL v3: read them
for behaviour and numbers, do not paste their code into this mod.

## Needs new data first (converter or baked assets)

- **Surface materials.** `bsp2port.py` does not write them (`materials.txt`: metal, wood, tile, grate, glass, dirt ...). They are needed
  for footsteps per floor type, impact sounds, and wall penetration that depends on what the wall is made of. Until then every wall
  counts as plain concrete.
- **Silencers for the USP and the M4A1.** The baked M4A1 view model uses the SILENCED sequences (`dev-tools/bake_assets.py`), so it has to
  be baked again from the unsilenced ones, with both sets kept.
- **Tactical shield** with the pistols that go with it: no view or player models yet.
- **Shell ejection** and view model muzzle events.

## Could cost frames: measure before and after

- Bullet holes and blood decals. Needs a fixed pool (the original keeps a few hundred at most) and one shared mesh.
- Flashlight and night vision.
- Room sound (`env_sound` reverb).
- More than four hostages at once.
- Dynamic lights for explosions and muzzle flashes on the map itself.
- Route planning for all Counter-Terrorist bots happens in one tick right after a plant: spread it over a few frames.
- `RP.save` packs a replay of up to 9 MB in one frame. It runs after the match, but it is one long frame.
- Sounds are decoded the first time they play. The common ones could be loaded with the map.

## Rules and features

- VIP / assassination (`as_`) and escape (`es_`) rules. as_oilrig loads, but plays as plain elimination.
- Hitting or killing a hostage: damage, the money penalty, and the kick after too many.
- `mp_friendlyfire`, `mp_tkpunish`, `mp_autoteambalance`, `mp_limitteams` and `mp_forcecamera` outside sandbox.
- Bots get full spare ammo for free, so the gun of a dead bot always has all of it.
- Bots answering the radio menu ("Cover me", "Follow me").
- Spectator: chase cam and free look. While watching a bot, a client that is not the host sees the wrong ammo count.
- The view roll on a hard landing, and the silent wading step (one in four).
- Smoke: a cloud puff that drifts into a wall stops there (the original bounces it), and only one of the four small smoke pictures is used.
- Doors with the "toggle" flag should also close when they are touched again.
- A lift that starts in its open position (as_oilrig) stands at the wrong end until its first trip.
- `func_breakable` opened by "touch" uses the speed after the collision, so a fast body sometimes does not break it.

## Mobile controls

- Try them on a real phone: does the mod load there at all, are the buttons in the right place, how long are the frames?
- Moving and resizing the buttons yourself, as in most mobile shooters.
- Auto fire and aim assist. Left out on purpose: phones and computers play in the same rooms.
- Vibration and tilting the phone to aim.

## Loose ends in the code

- `spotCache` is never emptied, and meshes of a map that is gone are not disposed (careful: some geometry is shared).
- `dev-tools/map_pack_loader.lua`: the fallback for a renamed Counter-Strike folder reads the result of `runHaxeCode("return ...")`, which
  comes back as nil in 0.14.9. Use `game.variables.set` and `getVar`, as the game scripts do.

## The Source hybrid, for later

- Buy presets, radar with bomb site letters, the CS: Source scoreboard and death notices with weapon icons.
- Physics props (barrels, bottles). Only with a hard limit on how many can move at once.
- A switch per rule (`GoldSrc` / `Source`) instead of a mix: movement (`sv_airaccelerate`, stamina), spread and economy differ between them.
