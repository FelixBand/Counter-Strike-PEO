-- Sandbox commands: the ones GoldSrc, Counter-Strike and Garry's Mod players know, plus a console variable for every rule.
-- Type /help in the chat. Online, a command that changes the room is for the host, and the rest need sv_cheats 1.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
local H = GM.cur
local CS = {}
for k, v in pairs(H) do CS[k] = v end

function H.help(say)
    say('SANDBOX: /give <weapon|all>  /impulse 101  /ammo  /armor N  /health N  /heal  /respawn  /setpos X Y Z [YAW]  /savepos  /loadpos', 190)
    say('PLAYER: /notarget  /fov N  /cl_showpos 0|1  /status  /cleanup  /bot_kill  /bot_dont_shoot  /echo TEXT  /cvarlist  /sb_defaults', 205)
    say('RULES  (host): /sv_gravity  /sv_friction  /sv_accelerate  /sv_airaccelerate  /sv_maxspeed  /sb_speed  /sb_jump  /host_timescale', 42)
    say('MATCH: /mp_friendlyfire  /sv_infinite_ammo 0-2  /sb_money  /sb_buyanywhere  /sb_respawn SEC  /sb_armor  /bot_knives_only  /bot_pistols_only', 145)
end

local function availableWeaponNames()
    local names = {}
    for _, w in ipairs(weapons) do
        if not w.hidden and w.kind ~= 'c4' then names[#names + 1] = w.name end
    end
    return table.concat(names, ', ')
end

local function weaponNamed(arg)                            -- 'ak47', 'AK-47', 'ak' (the first one that starts with it)
    local found
    for id, w in ipairs(weapons) do
        if not w.hidden and w.kind ~= 'c4' then
            local name = string.lower(w.name)
            if w.key == arg or name == arg then return id end
            if not found and (string.sub(w.key, 1, #arg) == arg or string.sub(name, 1, #arg) == arg) then found = id end
        end
    end
    return found
end

local function giveAll()
    for id, w in ipairs(weapons) do
        if not w.hidden and w.kind ~= 'c4' then
            if w.kind == 'nade' then
                for _ = 1, (w.max or 1) do giveWeapon(me, id) end
            else
                me.inv[id] = true                          -- (all of them, not one per slot)
                local a = ammo[id]
                a.clip, a.reserve = w.mag, w.reserve
            end
        end
    end
end

local function respawnAll()
    if online and authoritySid() ~= meSid then return end
    for _, s in ipairs(order) do if s.isBot or s == me then sbRespawn(s) end end
end

local function number(v, name, say)
    local n = tonumber(v)
    if not n then say('Usage: /' .. name .. ' <number>') end
    return n
end

-- returns true when handled
local function sandboxCommand(cmd, arg, words, say, needCheats)
    local function hostOnly()
        if online and authoritySid() ~= meSid then say('Only the host can do that') return true end
        return false
    end

    -- console variables: no value shows it, a value sets it
    local c = SBCV[cmd]
    if c then
        if not arg then say(string.format('%s = %.5g   (default %.5g)  %s', cmd, c.get(), c.def, c.help)) return true end
        local v = tonumber(arg)
        if not v or v ~= v then say('Usage: /' .. cmd .. ' <number>') return true end
        if c.server and hostOnly() then return true end
        c.set(v)
        say(string.format('%s set to %.5g', cmd, c.get()))
        if c.server then net('V|' .. cvarServerList()) end
        return true
    end

    if cmd == 'cvarlist' then
        for _, name in ipairs(SBCV_ORDER) do say(string.format('%s = %.5g  %s', name, SBCV[name].get(), SBCV[name].help)) end
    elseif cmd == 'sb_defaults' then
        if hostOnly() then return true end
        cvarDefaults()
        net('V|' .. cvarServerList())
        say('all sandbox settings are back to their defaults')
    elseif cmd == 'echo' then
        say(string.sub(table.concat(words, ' ', 2), 1, 200))
    elseif cmd == 'give' then
        if needCheats() then return true end
        if not arg then
            say('Usage: /give <weapon|all>')
            say('Available weapons: ' .. availableWeaponNames(), 190)
            return true
        end
        if arg == 'all' then giveAll() deploy(bestWeapon(me)) say('gave everything') return true end
        local want = weaponNamed(arg)
        if not want then
            say('No weapon called ' .. arg .. '.')
            say('Available weapons: ' .. availableWeaponNames(), 190)
            return true
        end
        if giveWeapon(me, want) then deploy(want) say('gave ' .. weapons[want].name) else say('cannot carry more') end
    elseif cmd == 'impulse' then                           -- impulse 101: every weapon, full ammo, full armor
        if needCheats() then return true end
        if arg == '101' then
            giveAll()
            me.armor, me.helmet, me.kit = 100, true, true
            say('impulse 101')
        else
            say('impulse ' .. tostring(arg) .. ' is not used here (101 gives everything)')
        end
    elseif cmd == 'ammo' then
        if needCheats() then return true end
        resetLocalAmmo(true)
        for id, w in ipairs(weapons) do if w.kind == 'nade' and me.inv[id] then ammo[id].clip = w.max or 1 end end
        say('ammo refilled')
    elseif cmd == 'armor' or cmd == 'helmet' then
        if needCheats() then return true end
        local n = number(arg or (cmd == 'armor' and '100' or '1'), cmd, say)
        if not n then return true end
        if cmd == 'armor' then me.armor = max(0, min(1000, n)) else me.helmet = n ~= 0 end
        say(cmd .. ' ' .. (cmd == 'armor' and floor(me.armor) or (me.helmet and 1 or 0)))
    elseif cmd == 'health' or cmd == 'sethealth' then
        if needCheats() then return true end
        local n = number(arg, cmd, say)
        if not n then return true end
        if not me.alive then say('you are dead (/respawn)') return true end
        me.hp = max(1, min(9999, n))
        say('health ' .. floor(me.hp))
    elseif cmd == 'heal' then
        if needCheats() then return true end
        if me.alive then me.hp, me.armor, me.helmet = MAX_HP, 100, true say('healed') end
    elseif cmd == 'respawn' then                           -- you (even when you are alive: back to a spawn point), or 'all' (host)
        if arg == 'all' then
            if hostOnly() then return true end
            respawnAll()
            say('everybody respawned')
        else
            if needCheats() then return true end
            sbRespawn(me)
        end
    elseif cmd == 'restart' then                           -- (a new round of the sandbox: everyone on a spawn point, doors shut)
        if hostOnly() then return true end
        setPhase(PH_FREEZE, game.round + 1)
    elseif cmd == 'setpos' or cmd == 'tp' then
        if needCheats() then return true end
        local x, y, z, yaw = tonumber(words[2]), tonumber(words[3]), tonumber(words[4]), tonumber(words[5])
        if not (x and y and z and abs(x) < 1e5 and abs(y) < 1e5 and abs(z) < 1e5) then say('Usage: /setpos X Y Z [YAW degrees]   (/pos shows where you are)') return true end
        me.x, me.y, me.jumpZ = x, y, z
        me.tx, me.ty, me.px, me.py = x, y, x, y
        me.vx, me.vy, me.jumpVZ, me.onGround = 0, 0, 0, false
        if yaw then me.ang = math.rad(yaw) me.tAng = me.ang end
        say('teleported')
    elseif cmd == 'savepos' then
        SB.saved = { x = me.x, y = me.y, z = me.jumpZ, ang = me.ang, pitch = V.pitch }
        say(string.format('saved %d %d %d', floor(me.x), floor(me.y), floor(me.jumpZ)))
    elseif cmd == 'loadpos' then
        if needCheats() then return true end
        local p = SB.saved
        if not p then say('nothing saved (/savepos)') return true end
        me.x, me.y, me.jumpZ, me.ang, V.pitch = p.x, p.y, p.z, p.ang, p.pitch
        me.tx, me.ty, me.px, me.py, me.tAng = p.x, p.y, p.x, p.y, p.ang
        me.vx, me.vy, me.jumpVZ, me.onGround = 0, 0, 0, false
        say('teleported back')
    elseif cmd == 'notarget' then
        if needCheats() then return true end
        CHEATS.notarget = not CHEATS.notarget or nil
        say('notarget ' .. (CHEATS.notarget and 'ON (bots do not see you)' or 'OFF'))
    elseif cmd == 'status' then
        say(string.format('map %s   players %d   bots %d', tostring(_G.songPath or '?'), #order, botCount()))
        for _, s in ipairs(order) do
            say(string.format('%s%s  %s  hp %d  kills %d  deaths %d', s.name, s == me and ' (you)' or '', s.team == 1 and 'CT' or 'T',
                s.alive and floor(s.hp) or 0, s.kills or 0, s.deaths or 0))
        end
    elseif cmd == 'cleanup' then
        if hostOnly() then return true end
        sbCleanup()
        net('V|!cleanup')
        say('cleaned up')
    elseif cmd == 'bot_kill' then
        if hostOnly() then return true end
        local n = 0
        for _, s in ipairs(order) do
            if s.isBot and s.alive and (arg == nil or arg == 'all' or (arg == 'ct' and s.team == 1) or (arg == 't' and s.team == 0)) then
                die(s, me.sid, 0, false)
                n = n + 1
            end
        end
        say(n .. ' bots killed')
    else
        return false
    end
    return true
end

function H.command(cmd, arg, words, ctx)
    if sandboxCommand(cmd, arg, words, ctx.say, ctx.needCheats) then return true end
    return CS.command(cmd, arg, words, ctx)
end
