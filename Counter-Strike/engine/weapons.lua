-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== weapons are data =====================================================================================================
-- `weapons` is a list: the position in it is the weapon's id (sent over the network, so every player needs the same list in the
-- same order). The gamemode defines its own weapons (gamemodes/counter-strike/weapons.lua) and calls Weapons.adopt(weapons); a map
-- can add more with a "@weapons" section in data/<map>/map.txt (one path per line, e.g. weapons/ak_rapid), each file returning one weapon
-- table or a list of them:
--
--     return { key = 'ak_rapid', name = 'AK-47 Rapid', base = 'ak47', cycle = 0.05, damage = 24, price = 3000, buy = 'Rifles' }
--
-- `base` copies every field you leave out from an existing weapon (and uses its models and animations); `view` borrows only the
-- models. Without either, the weapon looks like the default one of its `cls`. Fields: see gamemodes/counter-strike/weapons.lua.
--   key, name       unique short name (lowercase, digits, _) and the name shown        cycle   seconds between shots
--   damage, range, rangeMod   damage of one bullet/pellet, how far it flies, falloff per 500 units (damage * rangeMod ^ (d / 500))
--   armorMod        how well it goes through armor (CS 1.6: 0.95 .. 1.95)               pellets  bullets per shot
--   mag, reserve    clip and spare ammo     reload, deploy   seconds      speed   movement speed while holding it
--   bullet, ammo    calibre; guns with the same one share their spare ammo, `ammo` gives a gun a stock of its own
--   auto            holding the trigger keeps firing        slot   1 primary, 2 pistol, 3 knife, 4 grenades
--   cls             pose of the third person model: 0 pistol 1 rifle 2 shotgun 3 sniper 4 knife 5 grenade
--   ext             (optional) how the soldier holds it, 0 onehanded 1 ak47 2 shotgun 3 rifle 4 carbine 5 mp5 6 m249 7 dualpistols 8 c4; the weapons of the
--                   game have theirs (ANIM_EXT in engine/constants.lua), a weapon that borrows a model is held like it, otherwise `cls` decides
--   sp              how the spread is worked out: 'pistol' 'rifle' 'shotgun' 'sniper' 'none'
--   price, team, buy   buy menu price, 0 = T only / 1 = CT only, and the menu page it appears on ('Rifles', 'Handguns'...)
--   sound           the shot sound      noise   how far bots hear it (default 2000)
Weapons = { byKey = {} }

local VIEW_OF_CLS = { [0] = 'usp', [1] = 'ak47', [2] = 'm3', [3] = 'awp', [4] = 'knife', [5] = 'hegrenade' }
local DEFAULTS = {
    damage = 20, rangeMod = 0.85, range = 4096, speed = 250, armorMod = 1.0, deploy = 0.75, reload = 2.5, auto = false, mag = 30,
    reserve = 90, pellets = 1, accuracy = 0.2, cross = { 5, 4 }, flash = 110, slot = 1, cls = 1, price = 0, sp = 'rifle', cycle = 0.1,
}
local SP_DEFAULTS = {
    pistol = { pf = { 1.2, 0.225, 0.08, 0.1 }, kick = 2, dry = 'dryfire_pistol' },
    rifle = { rf = { 0.04, 0.4, 0.04, 0.07, 0, 0.0275 }, acc = { 3, 200, 0.35, 1.25 }, dry = 'dryfire_rifle' },
    sniper = { sn = { 0.85, 140, 0.25, 0.001, 0, 0.08, 0.1 }, kick = 5, dry = 'dryfire_rifle' },
    shotgun = { dry = 'dryfire_rifle' },
    none = {},
}

local function problem(def, text)
    debugPrint('Counter-Strike weapons: ' .. tostring(def and (def.key or def.name) or '?') .. ': ' .. text)
end

-- fills in everything a weapon table may leave out; the gamemode's own list goes through here too
local function finish(def, id)
    if def.kind == nil then                                    -- grenades and knives have no spread, ammo or recoil to speak of
        for k, v in pairs(DEFAULTS) do if def[k] == nil then def[k] = v end end
        for k, v in pairs(SP_DEFAULTS[def.sp] or {}) do if def[k] == nil then def[k] = v end end
        if def.sp == 'rifle' and not def.kicks then def.kicks = weapons[Weapons.byKey.ak47 or 1].kicks end
    end
    def.name = def.name or def.key
    def.id = id
    return def
end

function Weapons.adopt(list)
    for id, def in ipairs(list) do
        if def.key and not def.hidden then Weapons.byKey[def.key] = id end
    end
    for id, def in ipairs(list) do
        def.viewId = def.viewId or id                          -- the gamemode's own weapons are used exactly as written
        def.id = id
        def.name = def.name or def.key
    end
end

-- the weapon whose models and animations this one uses (a weapon of a map pack borrows those of a stock weapon)
function viewOf(id)
    local w = weapons[id]
    return w and w.viewId or id
end

-- adds a weapon; returns its id, or nil and a text when the table is not usable
function Weapons.add(def)
    if type(def) ~= 'table' then problem(nil, 'not a table') return nil end
    local key = def.key
    if type(key) ~= 'string' or not string.match(key, '^[a-z0-9_]+$') then problem(def, 'needs a key (lowercase letters, digits and _)') return nil end
    if Weapons.byKey[key] then problem(def, 'key already used') return nil end
    local base = def.base and weapons[Weapons.byKey[def.base] or 0]
    if def.base and not base then problem(def, 'unknown base "' .. tostring(def.base) .. '"') return nil end
    local look = def.view and weapons[Weapons.byKey[def.view] or 0]
    if def.view and not look then problem(def, 'unknown view "' .. tostring(def.view) .. '"') return nil end
    if base then
        for k, v in pairs(base) do
            if def[k] == nil and k ~= 'key' and k ~= 'id' and k ~= 'viewId' and k ~= 'hidden' and k ~= 'buy' and k ~= 'name' then def[k] = v end
        end
        def.name = def.name or (base.name .. ' *')
    end
    local id = #weapons + 1
    def.viewId = (look or base) and (look or base).viewId or nil
    finish(def, id)
    if not def.viewId then def.viewId = Weapons.byKey[VIEW_OF_CLS[def.cls] or 'ak47'] or 1 end
    if def.kind == 'nade' then problem(def, 'grenades cannot be added yet') return nil end
    weapons[id] = def
    Weapons.byKey[key] = id
    _G['W_' .. string.upper(key)] = id
    GM.call('weaponAdded', def, id)
    return id
end

-- runs a weapon file of a mod (weapons/<name>.lua); it returns one weapon or a list of weapons
function Weapons.load(path)
    local ok, result = pcall(GM.load, path)
    if not ok then problem({ key = path }, tostring(result)) return end
    if type(result) ~= 'table' then problem({ key = path }, 'the file must return a weapon table') return end
    if result.key then result = { result } end
    for _, def in ipairs(result) do Weapons.add(def) end
end

-- the weapon files the map lists in its "@weapons" section
function Weapons.loadMapPacks()
    for _, path in ipairs(GM.section('weapons')) do Weapons.load(path) end
end
