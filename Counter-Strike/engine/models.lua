-- (engine) The character model of a player, as in GoldSrc: `model leet` (/model leet in the chat). The game has eight classes, four a side:
-- terror, leet, arctic and guerilla (terrorists); urban, gsg9, sas and gign (counter-terrorists). Any more that are found work the same way: a
-- folder models/player/<name>/ with <name>.mdl, in cstrike or valve, or in the cstrike/valve folder of an addon pack (see RAW.models in engine/raw.lua).
-- Everybody picks one for each side (the side changes when the teams swap) and the choice is kept between games, in the save `counterStrikeModel`
-- (t, ct: the names): the menu that takes the place of the skins screen (lumod/SkinsState.lua) writes the same save. Without a choice it is guerilla (T) or gign (CT); the bots
-- take any model of Counter-Strike of their side, by their name. Everybody sends theirs (MD|<terrorist model>|<counter-terrorist model>) when it changes and
-- now and then, for those who join late; the picture is made by engine/bsp_world.lua (BSP.soldier) when somebody first wears the class.
-- data/models.txt (name|side|title, in this mod and in any other) is what the menu lists, data/models_found.txt what this game found in the files.
local SAVE = 'counterStrikeModel'
local mine = {}                                              -- my choices: [0] and [1] -> a name
local others = {}                                            -- sid -> { [0] = name, [1] = name }
do
    initSaveData(SAVE)
    for team, key in pairs({ [0] = 't', [1] = 'ct' }) do
        local name = tostring(getDataFromSave(SAVE, key, '') or '')
        if string.find(name, '^[%w_%-]+$') then mine[team] = name end      -- (checked against the files when it is worn)
    end
end

-- a bot's model: one of the models of Counter-Strike of its side, the same on every machine (it comes from the name of the bot)
local botPick = {}
local function botModel(s)
    local id = tostring(s.sid or s.name or s.n) .. '/' .. tostring(s.team)
    if botPick[id] then return botPick[id] end
    modelsScan()
    local pool = {}
    for _, name in ipairs(MODELS[s.team] or {}) do
        if MODEL_STOCK[name] and BSP and BSP.hasModel and BSP.hasModel(name) then pool[#pool + 1] = name end
    end
    if #pool == 0 then return nil end
    local key, sum = tostring(s.sid or s.name or s.n), 7
    for i = 1, #key do sum = (sum * 31 + string.byte(key, i)) % 1000003 end
    local spread = (sum * 2654435761) % 4294967296 / 4294967296      -- (Knuth: the names of bots are alike, the picks should not be)
    botPick[id] = pool[math.floor(spread * #pool) + 1]
    return botPick[id]
end

-- the model somebody wears now (a name); without a choice the default of the side (guerilla, gign), a bot's own random one
function playerModel(s)
    if not s then return nil end
    if s.isBot then return botModel(s) end
    local list = (s == me or s.sid == meSid) and mine or others[s.sid]
    local function ok(name)
        return name and modelUsable(name) and (not modelSide(name) or modelAllowed(name, s.team)) and BSP and BSP.hasModel and BSP.hasModel(name)
    end
    local name = list and list[s.team]
    if ok(name) then return name end
    name = MODEL_DEFAULT[s.team]
    if ok(name) then return name end
    return nil
end
-- which legs go under the body: those of a counter-terrorist, whatever the side, for a class (they all have the skeleton of player.mdl)
function legTeam(s) return (s.team == 0 and playerModel(s)) and 1 or s.team end

local function send()
    if online then net('MD|' .. (mine[0] or '') .. '|' .. (mine[1] or '')) end
end

local function keep()
    setDataFromSave(SAVE, 't', mine[0] or '')
    setDataFromSave(SAVE, 'ct', mine[1] or '')
    flushSaveData(SAVE)
end

-- name: a class, or nil to go back to the default body of `team`. A class of both sides goes to `team`
function setModel(name, team)
    modelsScan()
    if name then
        if not modelAllowed(name, team) then team = MODEL_TEAM[modelSide(name)] or team end
    end
    team = team or (me and me.team) or 0
    mine[team] = name
    keep()
    send()
end
function myModel(team) return mine[team] end

onNet('MD', function(sid, v)
    if sid == meSid then return end
    local list = {}
    for team = 0, 1 do
        local name = v[team + 1]
        if name and name ~= '' and string.find(name, '^[%w_%-]+$') then list[team] = name end
    end
    others[sid] = list
end)

local wait = 0
GM.on('netTick', function(dt)                               -- (again now and then: for who joins late)
    wait = wait + dt
    if wait < 5 then return end
    wait = 0
    send()
end, true)

local function listFor(team)
    modelsScan()
    local out = {}
    for _, name in ipairs(MODELS[team]) do if modelUsable(name) then out[#out + 1] = name end end
    return table.concat(out, ', ')
end

GM.on('command', function(cmd, arg, words, ctx)
    if cmd ~= 'model' then return end
    modelsScan()
    local team = me and me.team or 0
    if not arg or arg == '' then
        ctx.say('model: ' .. (mine[team] or ('default, ' .. MODEL_DEFAULT[team])) .. '.  Yours: ' .. listFor(team) .. '.  /model NAME, or /model default.  (The menu: Skins, in the lobby)')
        return true
    end
    local word = string.lower(arg)
    if word == 'default' or word == 'none' or word == 'reset' then
        setModel(nil, team)
        ctx.say('model: the default one of your side (' .. MODEL_DEFAULT[team] .. ')')
        return true
    end
    if word == 'random' then
        local list = {}
        for _, name in ipairs(MODELS[team]) do if modelUsable(name) then list[#list + 1] = name end end
        word = list[getRandomInt(1, #list)]
    end
    local name = modelByName(word)
    if not name then
        ctx.say('There is no model "' .. arg .. '". Terrorists: ' .. listFor(0) .. '.  Counter-terrorists: ' .. listFor(1))
        return true
    end
    if not modelUsable(name) then
        ctx.say('model: ' .. name .. ' is for the sandbox only (/gamemode sandbox); here: ' .. listFor(0) .. ' / ' .. listFor(1))
        return true
    end
    setModel(name, team)
    local wears = modelSide(name) == 'any' and team or MODEL_TEAM[modelSide(name)]
    local side = wears == team and '' or ' (for when you play the ' .. (wears == 0 and 'terrorists' or 'counter-terrorists') .. ')'
    ctx.say('model: ' .. name .. '  ' .. MODEL_TITLE[name] .. side)
    return true
end, true)
GM.on('help', function(say) say('MODEL: /model leet   /model (the list)   /model default   /model random', 145) end, true)

-- a model without a turning picture for the model menu gets one now (every model; the pictures are kept, so it is done once)
pcall(function() if RAW and RAW.on and RAW.bakePreviews then RAW.bakePreviews(40) end end)
