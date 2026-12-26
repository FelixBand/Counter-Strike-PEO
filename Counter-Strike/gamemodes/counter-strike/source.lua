-- the Source rules: /sv_ruleset 1 plays by the numbers of Counter-Strike: Source where they differ from the original's
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI
-- (Prices, rewards, the loser bonus, the HE grenade, air acceleration and the stamina of jumps are the same in both games.)
local OLD_JUMP, OLD_HOP = 268.33, 1.2
local function rule(name) return (CV['sv_rules_' .. name] < 0 and CV.sv_ruleset or CV['sv_rules_' .. name]) == 1 end
local function apply()
    if not CV.sv_rules_movement then return end             -- (the settings are still being made)
    local on = rule('movement')
    PHYS.jump = on and 301.99 or OLD_JUMP                   -- sqrt(2 * 800 * 57): 57 units high, the original 45
    PHYS.hopCap = on and 1.1 or OLD_HOP                     -- bunny hopping: top speed in the air, times your running speed
end
cvar('sv_ruleset', 0, { changed = apply, help = '0 = Counter-Strike 1.6, 1 = Counter-Strike: Source' })
cvar('sv_rules_movement', -1, { min = -1, changed = apply, help = 'jumps: -1 = as sv_ruleset, 0 = 1.6, 1 = Source' })
cvar('sv_rules_spread', -1, { min = -1, help = 'accuracy while moving: -1 = as sv_ruleset, 0 = 1.6, 1 = Source' })
cvar('sv_rules_flash', -1, { min = -1, help = 'flashbangs: -1 = as sv_ruleset, 0 = 1.6, 1 = Source' })
GM.on('help', function(say) say('RULES (host): /sv_ruleset 0|1 (1.6 or Source), or one part: /sv_rules_movement  /sv_rules_spread  /sv_rules_flash', 4) end)
apply()
GM.on('shutdown', function() PHYS.jump, PHYS.hopCap = OLD_JUMP, OLD_HOP end)

-- Source has no speed at which a gun suddenly gets worse: it does so little by little between 34 % and 95 % of your top speed
local spread = weaponSpread
function weaponSpread(w, accuracy, air, speed, ...)
    if air or speed <= 5 or not rule('spread') then return spread(w, accuracy, air, speed, ...) end
    local k = max(0, min(1, (speed / (w.speed or 250) - 0.34) / 0.61))
    return spread(w, accuracy, air, 0, ...) * (1 - k) + spread(w, accuracy, air, 1000, ...) * k
end

-- CS: Source's RadiusFlash looks at three cases: the flash in front of you, beside you, behind you
local blind = blindFrom
function blindFrom(x, y, z, s, eyeZ)
    local secs, fade, hold, alpha = blind(x, y, z, s, eyeZ)
    if secs <= 0 or not rule('flash') then return secs, fade, hold, alpha end
    local d = sqrt((s.x - x) ^ 2 + (s.y - y) ^ 2 + (s.jumpZ + eyeZ - z) ^ 2)
    local strength = 4 - d * 4 / 1500
    local dot = (cos(s.ang) * (x - s.x) + sin(s.ang) * (y - s.y)) / max(d, 1)
    if dot >= 0.5 then fade, hold, alpha = strength * 2.5, strength * 1.25, 1
    elseif dot >= -0.5 then fade, hold, alpha = strength * 1.75, strength * 0.8, 200 / 255
    else fade, hold, alpha = strength, strength * 0.75, 200 / 255 end
    return max(hold, fade * 0.33), fade, hold, alpha
end
