-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- The PEO message callback. Every message of this game starts with PREFIX; the gamemode reads the rest (hook 'net').
FUNCTION_STOP, FUNCTION_CONTINUE = _G.Function_Stop, _G.Function_Continue
function onMessageCharPlay(sid, message)
    local first = type(message) == 'table' and (message[1] or message[0]) or nil
    if type(first) ~= 'string' or string.sub(first, 1, #PREFIX) ~= PREFIX then
        return FUNCTION_CONTINUE
    end
    if sid ~= meSid then
        local body = string.sub(first, #PREFIX + 1)
        if RP.rec then RP.tap(sid, body) end
        if string.sub(body, 1, 3) == 'GM|' then GM.netSwitch(sid, string.sub(body, 4)) else GM.net(sid, body) end
    end
    return FUNCTION_STOP
end
