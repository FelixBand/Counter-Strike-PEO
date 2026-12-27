-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- GoldSrc ambient_generic emitters. The map converter writes @ambients rows; only loop-point WAVs are played.
AMB = { started = false }
function AMB.start()
    if AMB.started then return end
    if not BSP or BSP.ambientsPresent ~= true then
        debugPrint('ambient sounds: missing @ambients section; run python3 dev-tools/bake_ambients.py')
        AMB.started = true
        return
    end
    if type(BSP.ambients) ~= 'table' or #BSP.ambients == 0 then
        debugPrint('ambient sounds: no ambient_generic emitters in this map')
        AMB.started = true
        return
    end
    local file = 'sounds/cstrike/loops.txt'
    if not checkFileExists(file) then
        debugPrint('ambient sounds: missing ' .. file .. '; run dev-tools/bake_sounds.py')
        return
    end
    local loops = {}
    for line in string.gmatch(getTextFromFile(file), '[^\r\n]+') do
        line = string.lower(string.gsub(line, '^%s*(.-)%s*$', '%1'))
        if line ~= '' then loops[line] = true end
    end
    local n, skipped = 0, 0
    local ambientPaths = {}
    for _, r in ipairs(BSP.ambients) do
        local x, y, z = tonumber(r[1]) or 0, tonumber(r[2]) or 0, tonumber(r[3]) or 0
        local health, pitch, flags = tonumber(r[4]) or 10, tonumber(r[5]) or 100, tonumber(r[6]) or 0
        local wav = tostring(r[7] or '')
        wav = string.gsub(wav, '\\', '/')
        wav = string.gsub(wav, '^cstrike/sound/', '')
        wav = string.gsub(wav, '^sound/', '')
        wav = string.gsub(wav, '^cstrike/', '')
        wav = string.gsub(wav, '^/', '')
        wav = string.gsub(wav, '%.wav$', '')
        local lower = string.lower(wav)
        -- (a wav that is not in the list, of a map that was dropped in: its original says whether it loops)
        local loop = loops[lower] or RAW.get('sound', 'cstrike/' .. wav) and RAW.loops['cstrike/' .. wav]
        if wav ~= '' and loop and health > 0 and flags % 32 < 16 then
            local path = 'cstrike/' .. wav
            if not checkFileExists('sounds/' .. path .. '.ogg') then path = 'cstrike/' .. lower end
            if checkFileExists('sounds/' .. path .. '.ogg') then
                local volume = math.max(0, math.min(1, health / 10))
                local reach
                if flags % 2 == 1 then reach = nil
                elseif flags % 4 >= 2 then reach = 1000 / 2.0
                elseif flags % 8 >= 4 then reach = 1000 / 1.25
                elseif flags % 16 >= 8 then reach = 1000 / 0.8
                else reach = 1000 / 1.25 end
                RAW.get('sound', path)
                playLoop(path, x, y, reach, volume, (pitch > 0 and pitch or 100) / 100, z)
                ambientPaths[#ambientPaths + 1] = { path = path, volume = volume, pitch = (pitch > 0 and pitch or 100) / 100, from = RAW.loops[path] or 0 }
                n = n + 1
            else
                skipped = skipped + 1
            end
        else
            skipped = skipped + 1
        end
    end
    if n > 0 and type(_G.runHaxeCode) == 'function' then
        local haxeLines = { 'var csAmbientVoices:Array<Dynamic> = [];' }
        for i = 1, #ambientPaths do
            local a = ambientPaths[i]
            local path = tostring(a.path):gsub('\\', '\\\\'):gsub('"', '\\\"')
            haxeLines[#haxeLines + 1] = string.format(
                'var csAmbient%d = FlxG.sound.play(game.variables.get("csRaw").sound("%s"), 0.0, true); if (csAmbient%d != null) { csAmbient%d.autoDestroy = false; csAmbient%d.pitch = %.4f; csAmbient%d.loopTime = %.3f; csAmbient%d.pause(); csAmbientVoices.push({ id: %d, sound: csAmbient%d }); }',
                i, path, i, i, i, a.pitch, i, a.from, i, i, i
            )
        end
        haxeLines[#haxeLines + 1] = "createCallback('csLoopStopAll', function() { for (record in csAmbientVoices.copy()) try { record.sound.stop(); } catch (e:Dynamic) {} csAmbientVoices = []; });"
        haxeLines[#haxeLines + 1] = "createCallback('csAmbientFrame', function(updates:String) { for (entry in updates.split(';')) { var fields = entry.split(','); if (fields.length < 3) continue; var id = Std.parseInt(fields[0]); var record = csAmbientVoices[id - 1]; if (record != null && record.sound != null) { var v = Std.parseFloat(fields[1]); if (v <= 0.001) { if (record.sound.playing) record.sound.pause(); } else { if (!record.sound.playing) { record.sound.resume(); var route = game.variables.get('csRoute'); if (route != null) route(record.sound); } record.sound.volume = v; record.sound.pan = Std.parseFloat(fields[2]); } } } });"
        haxeLines[#haxeLines + 1] = "game.variables.set('csAmbientStarted', csAmbientVoices.length);"
        runHaxeCode(table.concat(haxeLines, '\n'))
    end
    AMB.started = true
    debugPrint('ambient sounds: ' .. n .. ' emitters (' .. skipped .. ' skipped) from ' .. #BSP.ambients)
    if n == 0 then debugPrint('ambient sounds: no matching loop assets; re-run dev-tools/bake_sounds.py on cstrike/sound') end
end

function loadMap()
    local name = _G.songPath
    if type(resetAmbientEmitters) == 'function' then resetAmbientEmitters() end
    AMB.started = false
    if type(name) ~= 'string' or not checkFileExists('maps/' .. name .. '/world.txt') then return end
    local chunk, err = loadstring(getTextFromFile('maps/bsp_world.lua'), 'bsp_world')
    if not chunk then debugPrint(tostring(err)) return end
    BSP = chunk({ PHYS = PHYS, map = name })
    if BSP then
        BSP.sound = WTR.sound
        local have = {}
        BSP.playAt = function(path, x, y, dist, volume, pitch)         -- break debris sounds (dev-tools/bake_gibs.py imports them)
            if have[path] == nil then have[path] = checkFileExists('sounds/' .. path .. '.ogg') and true or false end
            if have[path] then playAt(path, x, y, dist, volume, pitch) end
        end
        BSP.onBreak = function(x, y, z)
            aiNoise(x, y, z, 1100, -1, 'break')                        -- EVENT_BREAK_*: every bot within 1100 units hears it
            local function loose(d)                                     -- what lay on it falls
                if d and abs(d.x - x) < 200 and abs(d.y - y) < 200 and abs(d.z - z) < 200 then d.ground, d.age = false, 0 end
            end
            for _, d in ipairs(_G.droppedWeapons or {}) do loose(d) end
            if _G.bomb then loose(bomb.dropped) end
        end
        BSP.onExplode = worldExplosion
        BSP.onLand = function(s, v)                                    -- PM_CheckFalling and CHalfLifeMultiplay::FlPlayerFallDamage
            if v > 580 then WTR.play('cstrike/player/pl_fallpain3', s, 1) end
            MAT.step(s, v > 580 and 1 or 0.85)
            if s == me then V.punchRoll = v * 0.013 end                    -- (v.punchangle[2])
            if v > 500 and s.sid then hurt(s, (v - 500) * 100 / 600 * 1.25, 1, 'legs', s.sid, 0) end      -- 'legs': no armour
            if v > 500 and s == me then V.punchUp = 0 end
        end
        BSP.onTouchHurt = function(s, amount, zone) hurt(s, amount, 1, zone or 'chest', s.sid, 0) end      -- ('legs': no armour)
        BSP.onSound = function(r, on)                                  -- a map sound that something set off (@logic): name x y z volume pitch flags wav
            local path, x, y, volume, pitch, flags = 'cstrike/' .. r[9], r[3], r[4], min(1, r[6] / 10), r[7] % 256 / 100, r[8]      -- (the pitch travels as a byte: as_oilrig's -35 is 221)
            if flags % 64 < 32 and toggleLoop(path, x, y, on) or on then return end
            if not checkFileExists('sounds/' .. path .. '.ogg') then path = string.lower(path) end
            if not checkFileExists('sounds/' .. path .. '.ogg') then return end
            if flags % 2 == 1 then playFlat(path, volume, pitch)       -- heard everywhere; else by its size (attenuation 2, 1.25, 0.8)
            else playAt(path, x, y, flags % 4 >= 2 and 500 or flags % 8 >= 4 and 800 or flags % 16 >= 8 and 1250 or 800, volume, pitch, r[5]) end
        end
        BSP.onMessage = function(text, who) if who == me then V.mapText, V.mapTextAt = text, clock end end
        BSP.onView = function(r, who)                       -- a security camera on a monitor (trigger_camera), see SPEC.camera
            if who == me then V.mapView = { x = r[3], y = r[4], z = r[5], yaw = r[6], pitch = r[7], untilT = clock + r[8] } end
        end
    end
    if BSP and not BSP.mapMode then BSP.mapMode = BSP.mode end   -- (what the map file says; a gamemode may change BSP.mode)
    game.mode = BSP and BSP.mode or 'bomb'
    GM.call('mapLoaded')                                    -- (a gamemode may take over the map's mode, spawns, ...)
end
