-- buy presets
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
-- Autobuy, rebuy and three sets of your own. A set is a line of names, bought from left to right: "ak47 primammo helmet hegrenade".
local SAVE = 'counterStrikeSettings'                        -- the file of the player's own settings (engine/cvars.lua)
-- the original's autobuy.txt
local AUTOBUY = 'm4a1 ak47 famas galil p90 mp5 primammo secammo defuser helmet'
local ORDER = { [1] = 1, nade = 2, [2] = 3 }                -- rebuy: the big gun first, then grenades, then the pistol
local AMMO_OF = { primammo = 1, secammo = 2 }
local busy = false

-- what I carry, as a set
local function loadout()
    local guns, out = { {}, {}, {} }, {}
    for id, w in ipairs(weapons) do
        local at = me.inv[id] and not w.hidden and ORDER[w.kind == 'nade' and 'nade' or w.slot]
        if at then for _ = 1, at == 2 and ammo[id].clip or 1 do table.insert(guns[at], w.key) end end
    end
    local function add(list) for _, name in ipairs(list) do out[#out + 1] = name end end
    add(guns[1])
    if guns[1][1] then out[#out + 1] = 'primammo' end
    if flagOn(me, FLAG.shield) then out[#out + 1] = 'shield' end
    if me.kit then out[#out + 1] = 'defuser' end
    if me.armor > 0 then out[#out + 1] = me.helmet and 'helmet' or 'kevlar' end
    add(guns[2])
    add(guns[3])
    if guns[3][1] then out[#out + 1] = 'secammo' end
    if me.nvg and EQUIP.nvg then out[#out + 1] = 'nvg' end
    return table.concat(out, ' ')
end

local function weaponByKey(key)
    for id, w in ipairs(weapons) do if w.key == key and not w.hidden then return id, w end end
end

-- buys a set as far as the money goes; returns a line for the menu. auto: only the first big gun of the list that you can pay for.
local function buySet(set, auto)
    local inZone, inTime = buyAllowed()
    if not inZone then return 'You are not in a buy zone.' end
    if not inTime then return 'The buy time has expired.' end
    if set == '' then return 'Nothing saved yet' end
    local before, got, nades = me.money, false, {}
    busy = true
    for name in string.gmatch(set, '%S+') do
        local id, w = weaponByKey(name)
        if AMMO_OF[name] then got = buyAmmo(AMMO_OF[name], true) or got
        elseif EQUIP[name] then
            local ok = buyItem(me, name)
            if not ok and name == 'helmet' then ok = buyItem(me, 'kevlar') end      -- (no money for both)
            got = ok or got
        elseif w and w.kind == 'nade' then
            nades[id] = (nades[id] or 0) + 1
            if ammo[id].clip < nades[id] then got = buyItem(me, id) or got end
        elseif w and not (auto and (botHasSlot(me, w.slot) or w.slot == 1 and flagOn(me, FLAG.shield))) and buyItem(me, id) then
            got = true
            deploy(bestWeapon(me))
        end
    end
    busy = false
    return got and 'Bought for $' .. floor(before - me.money) or 'Nothing to buy, or not enough money'
end

local presets = {}
for i = 1, 3 do presets[i] = tostring(getDataFromSave(SAVE, 'preset' .. i, '') or '') end
local rebuySet = ''                                         -- what I had after the last thing I bought myself

-- the page in the buy menu (the entry under the last page, or P): entries that do something instead of costing money
local options, ACTIONS = { { id = 'autobuy' }, { id = 'rebuy' } }, {}
function ACTIONS.autobuy() return buySet(AUTOBUY, true) end
function ACTIONS.rebuy() return buySet(rebuySet) end
for i = 1, 3 do
    options[2 + i] = { id = 'preset' .. i }
    options[5 + i] = { id = 'savepreset' .. i, name = 'Save what you have as preset ' .. i }
    ACTIONS['preset' .. i] = function() return buySet(presets[i]) end
    ACTIONS['savepreset' .. i] = function()
        presets[i] = loadout()
        setDataFromSave(SAVE, 'preset' .. i, presets[i])
        flushSaveData(SAVE)
        return 'Saved: ' .. (presets[i] ~= '' and presets[i] or 'nothing')
    end
end
BUY_TREE.presets = { label = 'Autobuy, rebuy, presets', items = {} }
local function guns(set)                                    -- only the guns: a line of the menu has room for 40 characters
    local out = {}
    for name in string.gmatch(set, '%S+') do
        local _, w = weaponByKey(name)
        if w and w.kind ~= 'nade' then out[#out + 1] = w.name end
    end
    return set == '' and '(empty)' or out[1] and table.concat(out, ', ') or '(equipment only)'
end
local pageOptions, buyOne = buyOptions, buyItem
function buyOptions(s, page)
    if page ~= 'presets' then return pageOptions(s, page) end
    options[1].name, options[2].name = 'Autobuy' .. byInput('  (F1)', ''), 'Rebuy' .. byInput('  (F2)  ', '  ') .. guns(rebuySet)
    for i = 1, 3 do options[2 + i].name = 'Preset ' .. i .. '  ' .. guns(presets[i]) end
    return options
end
function buyItem(s, id)
    if ACTIONS[id] then return false, ACTIONS[id]() end     -- (what the menu shows as the answer)
    local ok, why = buyOne(s, id)
    if ok and s == me and not busy then rebuySet = loadout() end
    return ok, why
end

local function act(id) V.buyNote, V.buyNoteUntil = ACTIONS[id](), clock + 2 end
GM.on('input', function()
    if tapped('F1') then act('autobuy') end
    if tapped('F2') then act('rebuy') end
    if V.buy == 0 and tapped('P') then V.buy, V.buyMsg = 'presets', '' end
end)
COMMANDS = COMMANDS .. ' autobuy rebuy preset savepreset'
GM.on('command', function(cmd, arg, words, ctx)
    local id = (cmd == 'preset' or cmd == 'savepreset') and cmd .. tostring(arg) or cmd
    if ACTIONS[id] then ctx.say(ACTIONS[id]()) return true end
    if id ~= cmd then ctx.say('Usage: /' .. cmd .. ' 1, 2 or 3') return true end
end)
GM.on('help', function(say) say('BUYING: /autobuy (F1)  /rebuy (F2)  /savepreset 1-3  /preset 1-3   (or B, then P)', 42) end)
