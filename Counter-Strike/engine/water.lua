-- (engine) water: sounds, drowning. The movement itself is in maps/bsp_world.lua (from pm_shared.c). Loaded by scripts/counter-strike.lua.
-- The player sounds need pl_wade1-4, pl_swim1-4 and pl_slosh1-4 in sounds/cstrike/player (dev-tools/bake_assets.py converts them from
-- your cstrike/sound/player); without them the water is silent.
local floor, min = floor, min

WTR = { have = {}, AIRTIME = 12 }

function WTR.play(path, s, volume)
    if WTR.have[path] == nil then WTR.have[path] = checkFileExists('sounds/' .. path .. '.ogg') and true or false end
    if not WTR.have[path] then return end
    if s == me then playCsSound(path, volume) else playAt(path, s.x, s.y, 1250, volume, nil, s.jumpZ) end
end

function WTR.sound(s, kind)                                 -- BSP.sound: entering or leaving the water, and a stroke while swimming up
    WTR.play('cstrike/player/pl_wade' .. getRandomInt(1, 4), s)
end

-- CBasePlayer::WaterMove: air lasts AIRTIME seconds, then drowning hurts 3, 4, then 5 a second; it is given back slowly once you breathe
function WTR.tick(s, dt)
    if not (BSP and BSP.hasWater) then return end
    local lvl = s.waterlevel or 0
    if not s.alive then s.inWater, s.airUntil = false, nil return end
    if not s.airUntil then s.airUntil, s.drownBase = clock + WTR.AIRTIME, 2 end
    if lvl ~= 3 then
        if s.inWater then                                    -- up for air
            if s.airUntil < clock then WTR.play('cstrike/player/pl_wade1', s)
            elseif s.airUntil < clock + 9 then WTR.play('cstrike/player/pl_wade2', s) end
        end
        s.airUntil, s.drownBase = clock + WTR.AIRTIME, 2
        if (s.drownDmg or 0) > (s.drownBack or 0) then
            s.drownHeal = (s.drownHeal or 2) - dt
            if s.drownHeal <= 0 then
                s.drownHeal = 2
                local give = min(s.drownDmg - (s.drownBack or 0), 10)
                s.drownBack = (s.drownBack or 0) + give
                s.hp = min(100, s.hp + give)
                if s == me then sendState() end
            end
        end
    else
        s.drownHeal = nil
        if clock > s.airUntil and clock > (s.painUntil or 0) and (s == me or not online or (s.isBot and isBotAuthority())) then
            s.drownBase = min(5, s.drownBase + 1)
            s.drownDmg = (s.drownDmg or 0) + s.drownBase
            s.painUntil = clock + 1
            hurt(s, s.drownBase, 1, 'legs', s.sid, 0)         -- 'legs': no armour, no headshot (DMG_DROWN ignores both)
        end
    end
    if lvl > 0 then                                          -- bubbles
        local air = floor(s.airUntil - clock)
        if math.random() < dt * 100 / 32 and getRandomInt(0, WTR.AIRTIME - 1) >= air then
            WTR.play('cstrike/player/pl_swim' .. getRandomInt(1, 4), s, 0.8)
        end
    end
    s.inWater = lvl > 0
end
