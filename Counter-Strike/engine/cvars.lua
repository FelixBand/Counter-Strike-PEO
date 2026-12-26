-- settings with a /command each: cvar('mp_tkpunish', 0, { min = 0, max = 1, help = 'team killers sit out a round' }), read as CV.mp_tkpunish
-- Default: a rule of the match. Only the host changes it, everybody gets it ('HC' message). opts.own = true: this player's own setting,
-- kept in their save file. opts.changed(v) runs after every change. Numbers only. Settings of a gamemode go when the gamemode changes.
local floor, max, min = floor, max, min

CV, CVARS = {}, {}
local names = {}
local SAVE = 'counterStrikeSettings'
local saveReady = false

function cvar(name, default, opts)
    opts = opts or {}
    if not CVARS[name] then names[#names + 1] = name COMMANDS = COMMANDS .. ' ' .. name end
    CVARS[name] = opts
    opts.default, opts.mode = default, GM.loading
    CV[name] = default
    if opts.own then
        if not saveReady then initSaveData(SAVE) saveReady = true end
        CV[name] = tonumber(getDataFromSave(SAVE, name, default)) or default
    end
    if opts.changed and CV[name] ~= default then opts.changed(CV[name]) end
end

-- true when the value is new (kept inside min..max)
function cvarSet(name, value)
    local c, v = CVARS[name], tonumber(value)
    if not c or not v or v ~= v then return false end
    v = max(c.min or 0, min(c.max or 1, v))
    if not c.float then v = floor(v) end
    if CV[name] == v then return false end
    CV[name] = v
    if c.own then setDataFromSave(SAVE, name, v) flushSaveData(SAVE) end
    if c.changed then c.changed(v) end
    return true
end

local function broadcast()
    local list = {}
    for _, name in ipairs(names) do
        if CVARS[name] and not CVARS[name].own then list[#list + 1] = name .. '=' .. CV[name] end
    end
    if #list > 0 then net('HC|' .. table.concat(list, ',')) end
end

onNet('HC', function(sid, v)
    if sid ~= authoritySid() then return end
    for name, value in string.gmatch(v[1] or '', '([%w_]+)=(%-?[%d%.]+)') do
        if CVARS[name] and not CVARS[name].own then cvarSet(name, value) end
    end
end)

GM.on('command', function(cmd, arg, words, ctx)
    local c = CVARS[cmd]
    if not c then return end
    if arg and not c.own and online and authoritySid() ~= meSid then ctx.say('Only the host can change ' .. cmd) return true end
    if arg and not tonumber(arg) then ctx.say('Usage: /' .. cmd .. ' NUMBER') return true end
    if arg and cvarSet(cmd, arg) and not c.own then broadcast() end
    ctx.say(cmd .. ' = ' .. CV[cmd] .. (c.help and '   ' .. c.help or ''))
    return true
end, true)

local wait = 0
GM.on('netTick', function(dt)                               -- (again now and then: for who joins late, and for a new host)
    wait = wait + dt
    if wait < 5 then return end
    wait = 0
    if online and authoritySid() == meSid then broadcast() end
end, true)

-- a gamemode is about to load: the settings of the last one go
function cvarsDropGamemode()
    for i = #names, 1, -1 do
        local c = CVARS[names[i]]
        if c and c.mode then CVARS[names[i]], CV[names[i]] = nil, nil table.remove(names, i) end
    end
end
