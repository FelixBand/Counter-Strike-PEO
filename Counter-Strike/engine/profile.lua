-- r_profile 1: finds out what a slow frame is spent on. Every 2 seconds it prints how long the calls into the Haxe side took (the 3D view,
-- the effects, the sounds, setProperty / getProperty ...) and how much of the frame that was. Off by default; costs nothing while off.
--   [prof] 2.0 s, 31 fps (worst frame 96 ms), calls into Haxe: 71% of the time
--   [prof]   w3Body        14.2 ms/frame   (9.0 calls/frame, slowest 6.1 ms)
-- The report goes to the terminal the game was started from (a Haxe trace, like the other debug output), as one block to copy.
-- Only functions that are globals when it looks are timed (a module that copied one into a local before this ran is not seen).
local cpu = (type(os) == 'table' and os.clock) or nil

cvar('r_profile', 0, { own = true, min = 0, max = 1, help = 'every 2 s, print which calls into the Haxe side take the frame time (to find what makes it slow)' })

local WATCH = {
    -- the 3D view (engine/bsp_world.lua)
    'w3Body', 'w3BodyHide', 'w3Quad', 'w3Hide', 'w3Smoke', 'w3SmokeDraw', 'w3Camera', 'w3VM', 'w3VMHide', 'w3Door', 'w3Show', 'w3Gibs',
    'w3Prop', 'w3PropHide', 'w3DropWeapon', 'w3DropWeaponHide', 'w3Near', 'w3Invalidate', 'w3Exposure', 'w3Lightmap', 'w3Sky', 'w3SkyBoxShow',
    -- the effects (engine/fx.lua)
    'fxQuads', 'fxDecals', 'fxShells', 'fxClip', 'fxSprites',
    -- sound (engine/setup.lua, engine/map.lua, engine/reverb.lua)
    'csSound', 'csLoop', 'csSoundStop', 'csLoopStop', 'csSoundFrame', 'csAmbientFrame', 'csRoom', 'csPreload',
    -- input and the network
    'csLookX', 'csLookY', 'csWheel', 'sendArena', 'arenaPings', 'arenaAllReady', 'arenaCircle',
    -- Psych Online's own functions the HUD calls every frame
    'setProperty', 'getProperty', 'setText', 'setTextString', 'setTextColor', 'setObjectOrder', 'playSound', 'runHaxeCode',
}

local orig, wrapper, acc, calls, worst = {}, {}, {}, {}, {}
local frames, wall, worstFrame, since = 0, 0, 0, 0
local was = false
local session, reportNo = 0, 0
local function stamp() return (type(os) == 'table' and os.date) and os.date('%H:%M:%S') or '?' end

local function wrap(name)
    local f = _G[name]
    if type(f) ~= 'function' or wrapper[name] == f then return end
    orig[name] = f
    local function timed(...)
        local t = cpu()
        local a, b = f(...)
        local d = cpu() - t
        acc[name] = (acc[name] or 0) + d
        calls[name] = (calls[name] or 0) + 1
        if d > (worst[name] or 0) then worst[name] = d end
        return a, b
    end
    wrapper[name] = timed
    _G[name] = timed
end

local function unwrap()
    for name, w in pairs(wrapper) do
        if _G[name] == w then _G[name] = orig[name] end
    end
    wrapper, orig = {}, {}
end

-- to the terminal: one trace per report, so the lines stay together (debugPrint only reaches the in-game console)
local function toTerminal(text)
    if type(csTerm) ~= 'function' then
        runHaxeCode("createCallback('csTerm', function(text:String) { trace(text); });")
    end
    if type(csTerm) == 'function' then csTerm(text) else print(text) end
end

local function report()
    local rows, total = {}, 0
    for name, t in pairs(acc) do rows[#rows + 1] = { name = name, t = t } total = total + t end
    table.sort(rows, function(a, b) return a.t > b.t end)
    local fps = frames / math.max(wall, 0.001)
    local out = {}
    reportNo = reportNo + 1
    out[1] = string.format('[prof #%d.%d %s] %.1f s, %.0f fps (worst frame %.0f ms), calls into Haxe: %.0f%% of the time',
        session, reportNo, stamp(), wall, fps, worstFrame * 1000, total / math.max(wall, 0.001) * 100)
    for i = 1, math.min(8, #rows) do
        local r = rows[i]
        out[#out + 1] = string.format('[prof]   %-16s %6.2f ms/frame   (%.1f calls/frame, slowest %.1f ms)',
            r.name, r.t / math.max(frames, 1) * 1000, (calls[r.name] or 0) / math.max(frames, 1), (worst[r.name] or 0) * 1000)
    end
    if type(fxStats) == 'function' then out[#out + 1] = '[prof]   fxQuads: ' .. tostring(fxStats()) end
    toTerminal(table.concat(out, '\n'))
    acc, calls, worst = {}, {}, {}
    frames, wall, worstFrame = 0, 0, 0
end

GM.on('lateFrame', function(dt)
    if CV.r_profile ~= 1 then
        if was then
            unwrap() was = false
            runHaxeCode("game.variables.set('csProf', false);")
            toTerminal('[prof] ===== PROFILING STOPPED ' .. stamp() .. ' =====')
        end
        return
    end
    if not cpu then
        if not was then debugPrint('[prof] os.clock is not available here: cannot time anything') was = true end
        return
    end
    if not was then
        was = true
        acc, calls, worst = {}, {}, {}
        frames, wall, worstFrame = 0, 0, 0
        runHaxeCode("game.variables.set('csProf', true);")         -- (the Haxe side times slow pose builds and fxQuads then)
        session, reportNo = session + 1, 0
        debugPrint('[prof] on: a report every 2 s in the terminal')
        toTerminal('[prof] ===== PROFILING STARTED #' .. session .. ' at ' .. stamp() .. ' - everything above this line is older; copy from here down =====')
    end
    -- (callbacks made later, or made again after a reload, replace the wrapper: wrap again)
    for i = 1, #WATCH do wrap(WATCH[i]) end
    frames, wall = frames + 1, wall + dt
    if dt > worstFrame then worstFrame = dt end
    if wall >= 2 then report() end
end, true)
