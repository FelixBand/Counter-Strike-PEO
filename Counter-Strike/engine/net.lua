-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- The PEO message callback. Every message of this game starts with PREFIX; the gamemode reads the rest (hook 'net').
FUNCTION_STOP, FUNCTION_CONTINUE = _G.Function_Stop, _G.Function_Continue
-- Messages with a two letter name belong to one module: onNet('HO', function(sid, v) ... end); v = the fields, as text.
-- Never trust them: check every field, and authoritySid() for what only the host decides. The one letter ones go to the gamemode.
NETS = {}
function onNet(kind, fn) NETS[kind] = fn end
function netBody(sid, body)
    local two = string.match(body, '^(%u%u)|')
    if not two then return GM.net(sid, body) end
    if two == 'GM' then return GM.netSwitch(sid, string.sub(body, 4)) end
    local fn = NETS[two]
    if not fn then return end
    local v = {}
    for field in string.gmatch(string.sub(body, 4) .. '|', '([^|]*)|') do v[#v + 1] = field end
    fn(sid, v)
end

function onMessageCharPlay(sid, message)
    local first = type(message) == 'table' and (message[1] or message[0]) or nil
    if type(first) ~= 'string' or string.sub(first, 1, #PREFIX) ~= PREFIX then
        return FUNCTION_CONTINUE
    end
    if sid ~= meSid then
        local body = string.sub(first, #PREFIX + 1)
        if RP.rec then RP.tap(sid, body) end
        netBody(sid, body)
    end
    return FUNCTION_STOP
end
