-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local sqrt, floor, max, min, abs = sqrt, floor, max, min, abs

-- ===== touch controls (phones and tablets only) ==============================================================================
-- The layout of today's mobile shooters (Call of Duty: Mobile, Standoff 2, PUBG Mobile): the left thumb gets a stick that appears where
-- it lands (a small push walks), the rest of the screen looks around, the fire button also looks around while it is held, and there is
-- a second fire button on the left. Everything else is a virtual key: down(), tapped(), clicked() and mouseHeld() below answer
-- for the buttons and for a real keyboard, so the rest of the game does not know the difference.
-- On a computer TOUCH stays nil and nothing in this file runs.

local held, tap = {}, {}                                -- virtual keys: held now / went down this frame ('left' and 'right' are the mouse buttons)
local fingers = {}                                      -- touch id -> { kind = 'stick' | 'look' | 'button' | 'menu' | 'none', b = its button, x, y }
local move = { fw = 0, st = 0, x = 0, y = 0 }           -- the stick: direction, and where its middle is
local lookX, lookY, row = 0, 0, nil
local paused, wasTyping, crouch, slow, hideIn = false, false, false, 0, 0
local STICK, LOOK_GAIN = 75, 2.3                        -- how far the stick goes; look speed against the mouse (half a screen = half a turn)
local SLOTS = { 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE' }
local NINE = { 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE' }

local function gun() local k = weapons[me.weapon].kind return k ~= 'knife' and k ~= 'c4' and k ~= 'nade' end
-- x, y: from the left / top edge, or from the right / bottom one when negative. key: the key it holds down. look: dragging it turns.
-- always: also there while you are dead or watching. show: only when this says so.
local BUTTONS = {
    { id = 'Fire', text = 'FIRE', x = -170, y = -185, r = 64, key = 'left', look = true },
    { id = 'Fire2', text = 'FIRE', x = 78, y = -330, r = 44, key = 'left', look = true },
    { id = 'Alt', text = 'SCOPE', x = -165, y = -315, r = 42, key = 'right', look = true, show = function()
        local w = weapons[me.weapon]
        return w.scope or w.burst or w.kind == 'knife'
    end },
    { id = 'Jump', text = 'JUMP', x = -62, y = -265, r = 42, key = 'SPACE' },
    { id = 'Duck', text = 'DUCK', x = -62, y = -110, r = 42 },
    { id = 'Use', text = 'USE', x = -290, y = -190, r = 42, key = 'E' },
    { id = 'Reload', text = 'RELOAD', x = -270, y = -72, r = 38, key = 'R', show = gun },
    { id = 'Pause', text = 'II', x = 270, y = 34, r = 26, always = true },
    { id = 'Score', text = 'SCORE', x = 332, y = 34, r = 26, key = 'Z', always = true },
    { id = 'Chat', text = 'CHAT', x = 394, y = 34, r = 26, always = true },
    { id = 'Radio', text = 'RADIO', x = 270, y = 94, r = 26 },
    { id = 'Drop', text = 'DROP', x = 332, y = 94, r = 26, key = 'G' },
    { id = 'Buy', text = 'BUY', x = 394, y = 94, r = 26, key = 'B', show = function() return V.canBuy end },
}
local byId, tiles = {}, {}
for _, b in ipairs(BUTTONS) do byId[b.id] = b end
for i = 1, 5 do tiles[i] = {} end                       -- the weapon slots, bottom middle
local TILE_W, TILE_H = 84, 48

-- what a text calls a control: the key on a computer, the button on a phone
function byInput(keys, touch) return TOUCH and touch or keys end

-- FlxG.onMobile is decided when the game is built (true in every Android and iOS build, false on Windows, Mac and Linux), so a laptop
-- with a touch screen keeps its mouse and keyboard.
function isMobileGame()
    runHaxeCode("game.variables.set('csMobile', FlxG.onMobile == true);")
    return getVar('csMobile') == true or buildTarget == 'android'
end

local function release()                                 -- let go of everything
    for id in pairs(fingers) do fingers[id] = nil end
    for k in pairs(held) do held[k] = nil end
    for k in pairs(tap) do tap[k] = nil end
    move.fw, move.st, lookX, lookY = 0, 0, 0, 0
end

function touchBuy()                                     -- rows a finger can hit, clear of the radar (again when /gamemode loads the rules again)
    BUY.x, BUY.y, BUY.w, BUY.rowH = 240, 124, 560, 42
    BUY.bgH = 42 + BUY.rows * BUY.rowH + 14
end

-- before the HUD is made: is this a phone? Then take over the input functions.
function touchInit()
    if not isMobileGame() then return end
    TOUCH = { sens = 1 }
    touchBuy()
    pcall(function()
        initSaveData('counterStrikeTouch')
        TOUCH.sens = tonumber(getDataFromSave('counterStrikeTouch', 'sens', 1)) or 1
    end)
    addHaxeLibrary('GameClient', 'online')
    addHaxeLibrary('ChatBox', 'online.objects')
    runHaxeCode([[
        var csTouches:String = '';
        var csTouchAdd = function(kind:String, e:Dynamic):Void {
            var s = FlxG.scaleMode.scale;
            csTouches += kind + e.touchPointID + ',' + Math.round(e.stageX / s.x * 10) / 10 + ',' + Math.round(e.stageY / s.y * 10) / 10 + ';';
        };
        var csTouchBegin = function(e:Dynamic):Void { csTouchAdd('b', e); };
        var csTouchMove = function(e:Dynamic):Void { csTouchAdd('m', e); };
        var csTouchEnd = function(e:Dynamic):Void { csTouchAdd('e', e); };
        var csTouchLost = function(e:Dynamic):Void { csTouches = 'c0,0,0;'; };       // another app came up: the ends never arrive
        FlxG.stage.addEventListener('touchBegin', csTouchBegin);
        FlxG.stage.addEventListener('touchMove', csTouchMove);
        FlxG.stage.addEventListener('touchEnd', csTouchEnd);
        FlxG.stage.addEventListener('deactivate', csTouchLost);
        // the touches since the last frame: b(egin) m(ove) e(nd) id,x,y; - or c, let go of everything, while a menu is open
        createCallback('csTouchRead', function() {
            var all = csTouches;
            csTouches = '';
            return game.subState != null ? 'c0,0,0;' : all;
        });
        createCallback('csTouchOff', function() {
            FlxG.stage.removeEventListener('touchBegin', csTouchBegin);
            FlxG.stage.removeEventListener('touchMove', csTouchMove);
            FlxG.stage.removeEventListener('touchEnd', csTouchEnd);
            FlxG.stage.removeEventListener('deactivate', csTouchLost);
            FlxG.stage.window.textInputEnabled = false;
            FlxG.mouse.visible = false;
        });
        createCallback('csTouchDisc', function(tag:String, r:Int) {
            var s = game.modchartSprites.get(tag);
            if (s == null) return;
            s.makeGraphic(r * 2, r * 2, 0x00000000, true);
            FlxSpriteUtil.drawCircle(s, r, r, r - 1, 0xFFFFFFFF);
            FlxSpriteUtil.drawCircle(s, r, r, r - 4, 0xFF30343A);
            s.antialiasing = true;
        });
        createCallback('csTouchPause', function() { game.openPauseMenu(); });
        createCallback('csTouchCanPause', function() {
            return game.canPause && (GameClient.isConnected() ? game.isReady : game.startedCountdown);
        });
        createCallback('csTouchType', function(on:Bool) {
            var box = ChatBox.instance;
            if (box != null && box.focused != on) box.focused = on;
            FlxG.stage.window.textInputEnabled = on;       // the keyboard on the screen
        });
        // The mobile builds of Psych Online lay their own note buttons over the screen: useless here, and in the way.
        createCallback('csTouchHidePads', function() {
            for (owner in [game, Reflect.getProperty(game, 'mobileManager')]) {
                if (owner == null) continue;
                for (name in ['hitbox', 'mobilePause', 'mobilePad']) {
                    var pad:Dynamic = Reflect.getProperty(owner, name);
                    if (pad != null) pad.visible = false;
                }
            }
        });
    ]])
    local keyDown, keyTapped, mouseBack = down, tapped, csMouseBack
    -- a finger also moves the emulated mouse, so the real mouse buttons are left out
    function down(key) return keyDown(key) or (held[key] and not CHEATS.typing) or false end
    function tapped(key) return keyTapped(key) or (tap[key] and not CHEATS.typing) or false end
    function clicked(button) return tap[button] and not CHEATS.typing or false end
    function mouseHeld(button) return held[button] and not CHEATS.typing or false end
    function csLookX() return lookX * LOOK_GAIN * TOUCH.sens end
    function csLookY() return lookY * LOOK_GAIN * TOUCH.sens end
    function csWheel() return 0 end
    function buyRowAt() return row end
    function csMouseBack() mouseBack() csTouchOff() end
end

local function show(b, on)
    on = on and true or false
    if b.on == on then return end
    b.on = on
    setProperty(b.tag .. '.visible', on)
    setProperty(b.label .. '.visible', on)
end
local function light(b, on)                             -- pressed or picked
    if b.lit == on then return end
    b.lit = on
    setProperty(b.tag .. '.alpha', on and 0.9 or 0.45)
end

-- after the HUD is made: the buttons, on top of everything (also of a flashbang and the scope)
function touchHud()
    for _, tag in ipairs({ 'csTouchBase', 'csTouchKnob' }) do
        local r = tag == 'csTouchBase' and STICK or 34
        mkCircle(tag, r)
        csTouchDisc(tag, r)
    end
    setProperty('csTouchKnob.alpha', 0.6)
    for _, b in ipairs(BUTTONS) do
        b.tag, b.label = 'csTouch' .. b.id, 'csTouchT' .. b.id
        mkCircle(b.tag, b.r)
        csTouchDisc(b.tag, b.r)
        b.size = b.r > 50 and 24 or b.r > 30 and 17 or 13
        mkText(b.label, b.text, 0, 0, b.r * 2 + 8, b.size, 'FFFFFF', 'center')
    end
    for i, b in ipairs(tiles) do
        b.tag, b.label = 'csTouchSlot' .. i, 'csTouchSlotT' .. i
        mkRect(b.tag, 0, 0, TILE_W, TILE_H, '30343A', 0.45)
        mkText(b.label, '', 0, 0, TILE_W, 14, 'FFFFFF', 'center')
    end
    for _, tag in ipairs({ 'csMy', 'csAmmo' }) do setTextSize(tag, 24) end
    setTextAlignment('csMy', 'right')
    setTextAlignment('csAmmo', 'left')
    setTextAlignment('csMoney', 'left')
    setTextSize('csMoney', 24)
    for i = 1, BUY.rows do setTextSize('csBuyL' .. i, 20) setTextSize('csBuyP' .. i, 20) end
    setText('csHint', RP.replay and 'REPLAY     TAP RIGHT / LEFT: other player' or '')
end

-- the end of onCounterStrikeResize: everything back in its place
function touchLayout()
    if not (MADE and MADE.csTouchFire) then return end
    local W, H, ox, oy = CS_SCREEN_W, CS_SCREEN_H, CS_SCREEN_ORIGIN_X, CS_SCREEN_ORIGIN_Y
    local pad = W / H > 1.9 and 44 or 0                 -- a long phone has a camera cut-out or round corners at the sides
    local function put(tag, x, y)
        setProperty(tag .. '.x', x + ox)
        setProperty(tag .. '.y', y + oy)
    end
    for _, b in ipairs(BUTTONS) do
        b.sx = b.x < 0 and W + b.x - pad or b.x + (b.y < 0 and pad or 0)       -- (the top left ones stand next to the radar)
        b.sy = b.y < 0 and H + b.y or b.y
        put(b.tag, b.sx - b.r, b.sy - b.r)
        put(b.label, b.sx - b.r - 4, b.sy - b.size / 2 - 1)
    end
    for i, b in ipairs(tiles) do
        b.sx, b.sy = W / 2 - 2.5 * (TILE_W + 4) + (i - 1) * (TILE_W + 4) + 2, H - TILE_H - 8
        put(b.tag, b.sx, b.sy)
        put(b.label, b.sx, b.sy + 8)
    end
    TOUCH.restX, TOUCH.restY = 165 + pad, H - 165
    TOUCH.shown = nil
    -- both thumbs cover the lower corners: the numbers go to the middle, the rest to the top
    put('csMy', W / 2 - 80 - 520, H - 96)
    put('csAmmo', W / 2 - 30, H - 96)
    put('csTimer', (W - VIEW_W) / 2, 36)
    put('csMoney', 20, 232)
    for i = 1, 4 do                                     -- (gamemodes without the radio do not have these)
        if MADE['csVoiceBG' .. i] then
            local y = 130 + i * 30
            put('csVoiceBG' .. i, W - 250, y)
            put('csVoiceBar' .. i, W - 250, y)
            put('csVoice' .. i, W - 238, y + 3)
        end
    end
end

local function pauseGame()
    if not csTouchCanPause() or onPause() == FUNCTION_STOP then return end
    release()
    csTouchPause()
end

local function buttonAt(x, y)                           -- the nearest one in reach; fingers are wider than the picture
    local best, bestD
    for _, b in ipairs(BUTTONS) do
        if b.on then
            local d = sqrt((x - b.sx) ^ 2 + (y - b.sy) ^ 2) / (b.r * 1.15 + 5)
            if d <= 1 and (not best or d < bestD) then best, bestD = b, d end
        end
    end
    return best
end

local function openMenuTap(x, y)                        -- a tap while the buy or radio menu is open; true when it was on the panel
    x, y = x + CS_SCREEN_ORIGIN_X - BUY.x, y + CS_SCREEN_ORIGIN_Y - BUY.y
    if x < 0 or x > BUY.w or y < 0 or y > BUY.bgH then return false end
    local n = floor((y - 42 + 10) / BUY.rowH) + 1       -- (+ 10: the text stands at the top of its row)
    if n < 1 or n > BUY.rows then return true end
    if V.buy ~= nil then row, tap.left = n, true        -- H.input reads it as a click on that row
    elseif n <= #RADIO[V.radio] then tap[NINE[n]] = true
    elseif n == #RADIO[V.radio] + 2 then V.radio = nil end
    return true
end

local function begin(id, x, y)
    local f = { kind = 'none', x = x, y = y }
    fingers[id] = f
    local b = buttonAt(x, y)
    if CHEATS.typing then
        if b == byId.Chat then csTouchType(false) end
        return
    end
    if (V.buy ~= nil or V.radio) and openMenuTap(x, y) then f.kind = 'menu' return end
    if b then
        f.kind, f.b = 'button', b
        if b.key then tap[b.key] = true
        elseif b.id == 'Duck' then crouch, f.at = not crouch, clock
        elseif b.id == 'Radio' then V.radio = V.radio ~= 3 and (V.radio or 0) + 1 or nil
        elseif b.id == 'Chat' then csTouchType(true)
        elseif b.id == 'Pause' then paused = true end
        return
    end
    if not TOUCH.playing then                           -- dead or watching: next / previous player
        tap[x > CS_SCREEN_W / 2 and 'left' or 'right'] = true
        return
    end
    for i, t in ipairs(tiles) do
        if t.on and x >= t.sx and x < t.sx + TILE_W and y >= t.sy - 6 then
            V.buy, V.radio = nil, nil                   -- (or the number would pick a line there)
            tap[SLOTS[i]] = true
            return
        end
    end
    if x < CS_SCREEN_W * 0.42 and y > 240 then
        for _, o in pairs(fingers) do if o.kind == 'stick' then return end end
        f.kind = 'stick'
        move.x, move.y = x, y
    else f.kind = 'look' end
end

local function finger(kind, id, x, y)
    if kind == 'c' then release() return end
    if kind == 'b' then begin(id, x, y) return end
    local f = fingers[id]
    if not f then return end
    if kind == 'm' and (f.kind == 'look' or (f.b and f.b.look)) then lookX, lookY = lookX + x - f.x, lookY + y - f.y end
    f.x, f.y = x, y
    if kind == 'e' then
        fingers[id] = nil
        if f.at and clock - f.at > 0.3 then crouch = false end      -- a tap keeps you down, holding it is for as long as you hold it
    end
end

local function readStick()
    move.fw, move.st = 0, 0
    local f
    for _, o in pairs(fingers) do if o.kind == 'stick' then f = o end end
    if f then
        local dx, dy = f.x - move.x, f.y - move.y
        local d = sqrt(dx * dx + dy * dy)
        if d > STICK then                               -- the stick follows a thumb that slides away
            move.x, move.y = f.x - dx / d * STICK, f.y - dy / d * STICK
        end
        if d > STICK * 0.14 then
            move.fw, move.st = -dy / d, dx / d
            if abs(move.fw) < 0.15 then move.fw = 0 end     -- straight is straight (a ladder grabs you at the slightest push)
            if abs(move.st) < 0.15 then move.st = 0 end
            held.SHIFT = d < STICK * 0.55 or nil
        end
    end
    local x, y = f and move.x or TOUCH.restX, f and move.y or TOUCH.restY
    local kx, ky = f and f.x or x, f and f.y or y
    local on = TOUCH.playing
    if TOUCH.shown ~= on then
        TOUCH.shown = on
        setProperty('csTouchBase.visible', on)
        setProperty('csTouchKnob.visible', on)
    end
    if on and (kx ~= move.kx or ky ~= move.ky or x ~= move.bx or y ~= move.by) then
        move.kx, move.ky, move.bx, move.by = kx, ky, x, y
        local ox, oy = CS_SCREEN_ORIGIN_X, CS_SCREEN_ORIGIN_Y
        setProperty('csTouchBase.x', x + ox - STICK)
        setProperty('csTouchBase.y', y + oy - STICK)
        setProperty('csTouchBase.alpha', f and 0.45 or 0.25)
        setProperty('csTouchKnob.x', kx + ox - 34)
        setProperty('csTouchKnob.y', ky + oy - 34)
    end
end

local function showButtons()                            -- which buttons there are now: changes rarely, so ten times a second
    for _, b in ipairs(BUTTONS) do
        show(b, b.always or (TOUCH.playing and (not b.show or b.show())))
    end
    local w = weapons[me.weapon]
    setText('csTouchTAlt', w.kind == 'knife' and 'STAB' or w.burst and 'MODE' or 'SCOPE')
    for i, t in ipairs(tiles) do
        local id = TOUCH.playing and w.slot == i and me.weapon or nil
        if TOUCH.playing and not id then
            for n, o in ipairs(weapons) do if o.slot == i and ownsWeapon(me, n) then id = n break end end
        end
        show(t, id ~= nil)
        if id then setText(t.label, weapons[id].name) light(t, id == me.weapon) end
    end
end

-- the start of every frame
function touchTick(dt)
    for k in pairs(tap) do tap[k] = nil end
    for k in pairs(held) do held[k] = nil end
    lookX, lookY, row = 0, 0, nil
    TOUCH.playing = me.alive and game.phase ~= PH_MATCH and not RP.replay
    if not TOUCH.playing then crouch = false end
    local all = csTouchRead()
    if all ~= '' then
        for kind, id, x, y in string.gmatch(all, '(%a)(%-?%d+),(%-?[%d.]+),(%-?[%d.]+);') do
            finger(kind, id, tonumber(x), tonumber(y))
        end
    end
    readStick()
    for _, f in pairs(fingers) do if f.b and f.b.key and f.b.on then held[f.b.key] = true end end
    if crouch then held.CONTROL = true end
    for _, b in ipairs(BUTTONS) do
        light(b, (b.key and held[b.key] or b.id == 'Duck' and crouch) and true or false)
    end
    if wasTyping and not CHEATS.typing then csTouchType(false) end      -- sent or closed: the keyboard goes away too
    wasTyping = CHEATS.typing
    slow, hideIn = slow - dt, hideIn - dt
    if slow <= 0 then slow = 0.1 showButtons() end
    if hideIn <= 0 then hideIn = 1 pcall(csTouchHidePads) end
    if paused then paused = false pauseGame() end
end

-- updateMe asks for the direction to walk in: the stick, or the keys of a connected keyboard
function touchMove(fw, st)
    if move.fw ~= 0 or move.st ~= 0 then return move.fw, move.st end
    return fw, st
end

function touchSens(value)                               -- /touch_sens
    TOUCH.sens = max(0.2, min(5, value))
    pcall(function()
        setDataFromSave('counterStrikeTouch', 'sens', TOUCH.sens)
        flushSaveData('counterStrikeTouch')
    end)
end
