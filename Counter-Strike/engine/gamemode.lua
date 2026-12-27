-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.

-- ===== gamemodes =====================================================================================================================
-- The engine (world, players, movement, view, weapons, chat, replays) knows nothing about rounds, money or bombs. A gamemode
-- is a folder gamemodes/<id>/ with an init.lua that registers it:
--
--     GM.register('my-mode', { title = 'My mode', modules = { 'gamemodes/my-mode/rules', 'gamemodes/my-mode/hooks' } })
--
-- `modules` are loaded (in this Lua state, in that order) once the map is known. A module adds hooks to the active gamemode:
--
--     local H = GM.cur
--     function H.afterMe(dt) ... end
--
-- and the engine calls them with GM.call('afterMe', dt) at the matching place of the frame. A hook the gamemode does not have is
-- skipped. See HOOKS below for the list. A map picks its gamemode with a section "@gamemode" followed by the id in world.txt
-- (the default is counter-strike); any mod in the global mods can bring a gamemodes/<id>/ folder.
--
-- HOOKS (all optional)
--   init -> after the gamemode is chosen and its modules are loaded (state setup)      create/createHud/createRadar -> onCreate
--   kit(s)             a player gets their starting weapons          spawnBots(myTeam)   the map has just been set up
--   notAlive()         every frame while the local player is dead or the match is over
--   input(dt)          menus; returns wasOpen, isOpen (a click that used a menu does not shoot)
--   use()              the use key: return true if it was handled (the engine then does not open a door)
--   actions(dt, live, len, holding)   hold-to-act things; return true while the player is busy (cannot move or shoot)
--   actionsPost(dt, len)   after the movement      afterMe(dt)  after the local player's frame     worldTick(dt)  before the world
--   afterWorld(dt, t)  after bodies are updated   authority(dt)  the host's rules tick            netTick(dt)  sends
--   lateFrame(dt, t)   end of frame               endCheck(dt, t)  may end the song              net(sid, body)  a message
--   drawSoldiers(cam) / drawObjects(cam)   extra 3D objects     radar(place)  extra radar marks
--   hud(dt, t) every frame / hudSlow() ten times a second       command(cmd, arg, words, ctx)  chat commands
--   resize()           the window changed: place your HUD again from CS_SCREEN_W/H and CS_SCREEN_ORIGIN_X/Y
--   teamChanging(s)    a player is about to switch sides         suicide(s)  /kill
--   weaponAdded(def, id)  a weapon was registered after the gamemode's own list (map packs)
--   shutdown()         the gamemode is being switched away from (/gamemode): put back what you changed
--   mapLoaded()        the map is loaded (BSP and game.mode are set)      help(say)  adds lines to /help
--   shot(sid, wIdx, x, y, z, ang, pitch)  somebody fired     bulletHit(target, zone, damage, x, y, z, dx, dy, slope)  and hit a player
--   knifeWall(x, y, z, dx, dy, slope, dist)     explosion(x, y, z, size)  0 flashbang, 1 grenade, 2 bomb
--   songEnding()       just before Psych reads the score          songEnded()  the room ended the song
GM = { modes = {}, cur = nil, id = nil }

function GM.register(id, def)
    def.id = id
    GM.modes[id] = def
    return def
end

-- More than one listener for a hook: GM.on('afterMe', fn). They run before the gamemode's own hook of that name; one that returns true
-- has handled it (the rest is skipped). A gamemode's listeners go when the gamemode changes; engine modules pass keep = true.
GM.extra = {}
function GM.on(name, fn, keep)
    local list = GM.extra[name]
    if not list then list = {} GM.extra[name] = list end
    list[#list + 1] = fn
    if keep then GM.kept = GM.kept or {} GM.kept[fn] = true end
end
local function dropExtras()
    for name, list in pairs(GM.extra) do
        local left = {}
        for _, fn in ipairs(list) do if GM.kept and GM.kept[fn] then left[#left + 1] = fn end end
        GM.extra[name] = left
    end
end

function GM.call(name, ...)
    local list = GM.extra[name]
    if list then for i = 1, #list do if list[i](...) == true then return true end end end
    local cur = GM.cur
    local fn = cur and cur[name]
    if fn then return fn(...) end
end

function GM.net(sid, body) return GM.call('net', sid, body) end

-- reads a file of this mod (or a global mod) and runs it in this state
function GM.load(name)
    local path = name .. '.lua'
    local src = getTextFromFile(path)
    if type(src) ~= 'string' or src == '' then
        debugPrint('Counter-Strike: cannot read ' .. path)
        error('missing module ' .. path)
    end
    local chunk, err = loadstring(src, '@' .. path)
    if not chunk then
        debugPrint('Counter-Strike: ' .. tostring(err))
        error(err)
    end
    return chunk()
end

local DEFAULT = 'counter-strike'

-- maps/<song>/world.txt is read once: "@name" starts a section, its lines follow until the next "@"
local worldText
local function readWorld()
    if worldText ~= nil then return worldText end
    worldText = false
    local name = _G.songPath
    if type(name) == 'string' and checkFileExists('maps/' .. name .. '/world.txt') then
        local text = getTextFromFile('maps/' .. name .. '/world.txt')
        if type(text) == 'string' then worldText = text end
    end
    return worldText
end

-- the lines of one section ({} when the map has none); only meant for the small ones (@gamemode, @weapons)
local sections = {}                                         -- (a gamemode switched in play asks again: the original map is not read twice)
function GM.section(name)
    if sections[name] then return sections[name] end
    local text, out = nil, {}
    local world = type(_G.songPath) == 'string' and RAW.world(_G.songPath)
    if world then
        for i, row in ipairs(world[name] or {}) do out[i] = table.concat(row, ' ') end
        sections[name] = out
        return out
    end
    text = readWorld()
    if not text then return out end
    local at = string.find(text, '\n@' .. name, 1, true)
    if not at then return out end
    local from = string.find(text, '\n', at + 1, true)
    while from do
        local to = string.find(text, '\n', from + 1, true) or (#text + 1)
        local line = string.gsub(string.sub(text, from + 1, to - 1), '%s+$', '')
        if string.sub(line, 1, 1) == '@' then break end
        if line ~= '' then out[#out + 1] = line end
        from = to <= #text and to or nil
    end
    return out
end

-- the gamemode the map asks for
function GM.pick()
    local id = GM.section('gamemode')[1]
    return id and string.match(id, '^[%w_%-]+$') or DEFAULT
end

-- loads a gamemode: its init.lua, then its modules (all of them, in this Lua state)
local function loadMode(id)
    dropExtras()
    if cvarsDropGamemode then cvarsDropGamemode() end
    GM.loading = id
    GM.load('gamemodes/' .. id .. '/init')
    GM.cur = GM.modes[id]
    if not GM.cur then error('gamemodes/' .. id .. '/init.lua did not register a gamemode') end
    GM.id = id
    for _, module in ipairs(GM.cur.modules or {}) do GM.load(module) end
    Weapons.loadMapPacks()                                  -- weapons the map brings along (after the gamemode's own)
    GM.call('init')
end

function GM.boot()
    if GM.cur then return end
    local id = GM.pick()
    local have = checkFileExists('gamemodes/' .. id .. '/init.lua')
    if not have then
        debugPrint('Counter-Strike: gamemode "' .. id .. '" not found, using ' .. DEFAULT)
        id = DEFAULT
    end
    loadMode(id)
end

-- ===== switching gamemode while playing (/gamemode <id>) ==============================================================================
-- Everything of the new gamemode is loaded fresh (so state like scores, the bomb or the bots' plans starts over) and the match starts again:
-- everybody is put back, the bots are replaced by the new gamemode's (spawnBots), the rounds start from the beginning. The map stays.
-- A gamemode that wants to clean up after itself has a 'shutdown' hook. What it left in global names stays until the new one redefines it:
-- gamemodes that share modules (counter-strike, sandbox) do not notice, and one that does not can reset what it changed in 'shutdown'.
GM.builtin = { 'counter-strike', 'sandbox' }
GM.switching = false

local function restartMatch()
    BSP.mode = BSP.mapMode or BSP.mode
    game.mode = BSP.mode
    game.phase, game.round, game.phaseMs = PH_WAIT, 0, nowMs()
    game.scoreT, game.scoreCT, game.winner, game.reason = 0, 0, -1, ''
    for i = #order, 1, -1 do
        if order[i].isBot then removeShip(order[i]) end     -- (the new gamemode brings its own)
    end
    resetLocalAmmo()
    GM.call('kit', me)
    resetBody(me)
    me.x, me.y, me.jumpZ, me.ang = BSP.spawn(me.team, 1)
    V.pitch, V.punchUp, V.punchSide, V.zoom, V.buy, V.specSid = 0, 0, 0, 0, nil, nil
    V.nextAttack = weapons[me.weapon].deploy
    V.anim = { action = 'draw', elapsed = 0, weapon = me.weapon, sound = 1 }
    GM.call('mapLoaded')
    GM.call('createRadar')
    GM.call('createHud')
    local others = 0
    if online then for _, sid in ipairs(sortedSids()) do if sid ~= meSid then others = others + 1 end end end
    if (not online) or (others <= 0 and isBotAuthority()) then GM.call('spawnBots', me.team) end
    setText('csBanner', '')
    sendState()
    broadcastBots()
end

-- returns true, or false and the reason
function GM.switch(id, announce)
    id = type(id) == 'string' and string.match(string.lower(id), '^[%w_%-]+$') or nil
    if not id then return false, 'usage: /gamemode <id>   (' .. table.concat(GM.builtin, ', ') .. ')' end
    if not BSP or not me then return false, 'no map is loaded' end
    if RP and RP.replay then return false, 'not while watching a replay' end
    if not checkFileExists('gamemodes/' .. id .. '/init.lua') then return false, 'there is no gamemode called "' .. id .. '"' end
    local before = GM.id
    if announce and online then net('GM|' .. id) end
    GM.switching = true
    GM.call('shutdown')
    local oldWeapons = Weapons.byKey
    Weapons.byKey = {}                                      -- (the new gamemode's list starts over)
    local ok, err = pcall(loadMode, id)
    if not ok then
        debugPrint('Counter-Strike: could not switch to "' .. id .. '": ' .. tostring(err))
        Weapons.byKey = {}
        local back = pcall(loadMode, before)                -- (try to get the old one back)
        if not back then Weapons.byKey = oldWeapons end
        GM.switching = false
        return false, 'could not load "' .. id .. '" (' .. tostring(err) .. ')' .. (back and '; staying in ' .. before or '')
    end
    restartMatch()
    GM.switching = false
    GM.switched = true
    if announce then pushFeed('gamemode: ' .. tostring(GM.cur.title or id)) end
    return true
end

-- the host reminds everybody (a player who joined later) which gamemode is on, once it has been switched
local beatT = 0
function GM.beat(dt)
    if not (GM.switched and online) then return end
    beatT = beatT + dt
    if beatT >= 4 then beatT = 0 net('GM|' .. GM.id) end
end

-- a message from another player
function GM.netSwitch(sid, id)
    if id == GM.id then return end
    if type(authoritySid) == 'function' and sid ~= authoritySid() then return end    -- only the host decides
    GM.switch(id, false)
end
