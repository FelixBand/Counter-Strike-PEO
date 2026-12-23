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
--   teamChanging(s)    a player is about to switch sides         suicide(s)  /kill
--   songEnding()       just before Psych reads the score          songEnded()  the room ended the song
GM = { modes = {}, cur = nil, id = nil }

function GM.register(id, def)
    def.id = id
    GM.modes[id] = def
    return def
end

function GM.call(name, ...)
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

-- the gamemode the map asks for: "@gamemode" then its id, anywhere in maps/<song>/world.txt
function GM.pick()
    local name = _G.songPath
    if type(name) ~= 'string' then return DEFAULT end
    if not checkFileExists('maps/' .. name .. '/world.txt') then return DEFAULT end
    local text = getTextFromFile('maps/' .. name .. '/world.txt')
    if type(text) ~= 'string' then return DEFAULT end
    local at = string.find(text, '\n@gamemode', 1, true)
    if not at then return DEFAULT end
    return string.match(text, '^@gamemode%s+([%w_%-]+)', at + 1) or DEFAULT
end

function GM.boot()
    if GM.cur then return end
    local id = GM.pick()
    local have = checkFileExists('gamemodes/' .. id .. '/init.lua')
    if not have then
        debugPrint('Counter-Strike: gamemode "' .. id .. '" not found, using ' .. DEFAULT)
        id = DEFAULT
    end
    GM.load('gamemodes/' .. id .. '/init')
    GM.cur = GM.modes[id]
    if not GM.cur then error('gamemodes/' .. id .. '/init.lua did not register a gamemode') end
    GM.id = id
    for _, module in ipairs(GM.cur.modules or {}) do GM.load(module) end
    GM.call('init')
end
