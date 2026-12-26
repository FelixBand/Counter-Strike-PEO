-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local sqrt, floor, max, min, abs, atan2, atan = sqrt, floor, max, min, abs, atan2, atan

-- ===== touch controls (phones and tablets only) and gamepads (everywhere) ====================================================
-- The layout of today's mobile shooters (Call of Duty: Mobile, Standoff 2, PUBG Mobile): the left thumb gets a stick that appears where
-- it lands (a small push walks), the rest of the screen looks around, the fire button also looks around while it is held, and there is
-- a second fire button on the left. Everything else is a virtual key: down(), tapped(), clicked() and mouseHeld() (hookInput below)
-- answer for the buttons, for a gamepad and for a real keyboard, so the rest of the game does not know the difference.
-- On a computer TOUCH stays nil; without a gamepad inputTick then only looks once a second whether one was plugged in.

local held, tap = {}, {}                                -- virtual keys: held now / went down this frame ('left' and 'right' are the mouse buttons)
local fingers = {}                                      -- touch id -> { kind = 'stick' | 'look' | 'button' | 'tile' | 'menu' | 'edit' | 'none', b = its button, x, y }
local move = { fw = 0, st = 0, x = 0, y = 0 }           -- the stick: direction, and where its middle is
local lookX, lookY, row, wheel = 0, 0, nil, 0           -- this frame's turn in mouse counts, menu row and mouse wheel step
local playing, paused, wasTyping, crouch, slow, hideIn, fast = false, false, false, false, 0, 0, 0
local LOOK_GAIN, RAD = 2.3, 0.0022                      -- look speed against the mouse (half a screen = half a turn); radians per mouse count
local SLOTS = { 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE' }
local NINE = { 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE' }
local SAVE = 'counterStrikeTouch'
local ED = { open = false, settings = false }           -- the layout editor: b = the picked button
PAD = { on = false }                                    -- id: the connected gamepad; on: it was used last (the texts name its buttons)

local function gun() local k = weapons[me.weapon].kind return k ~= 'knife' and k ~= 'c4' and k ~= 'nade' end
local function radioPage() V.radio = V.radio ~= 3 and (V.radio or 0) + 1 or nil end
local function hasCommand(name) return string.find(COMMANDS .. ' ', ' ' .. name .. ' ', 1, true) ~= nil end
local function light() if FX and FX.toggleFlashlight then FX.toggleFlashlight() end end
local function nightVision() if FX and FX.toggleNightVision then FX.toggleNightVision() end end
local function hasNightVision() return FX and FX.hasNightVision and FX.hasNightVision() end

local function never() end
local function canUse()                                 -- is there anything the use key would do something with?
    if game.mode == 'hostage' and me.team == 1 and nearestHostage and nearestHostage(me.x, me.y, me.jumpZ, 110) then return true end
    if type(bomb) == 'table' and bomb.planted and not bomb.defused and me.team == 1
        and abs(bomb.x - me.x) < 100 and abs(bomb.y - me.y) < 100 then return true end
    if not BSP.use then return false end
    if BSP.nearTrigger and BSP.nearTrigger(me.x, me.y, me.jumpZ) then return true end
    return BSP.use(me.x, me.y, me.jumpZ + me.eye, me.ang) ~= nil
end

-- x, y: from the left / top edge, or from the right / bottom one when negative. key: the key it holds down. act: what a tap does.
-- look: dragging it turns. always: also there while you are dead or watching. show: only when this says so.
local BUTTONS = {
    { id = 'Fire', text = 'FIRE', x = -170, y = -185, r = 64, key = 'left', look = true },
    { id = 'Fire2', text = 'FIRE', x = 78, y = -330, r = 44, key = 'left', look = true },
    { id = 'Alt', text = 'SCOPE', x = -165, y = -315, r = 42, key = 'right', look = true, show = function()
        local w = weapons[me.weapon]
        return w.scope or w.burst or w.silencer or w.kind == 'knife' or flagOn(me, FLAG.shield)
    end },
    { id = 'Jump', text = 'JUMP', x = -62, y = -265, r = 42, key = 'SPACE' },
    { id = 'Duck', text = 'DUCK', x = -62, y = -110, r = 42 },
    { id = 'Use', text = 'USE', x = -290, y = -190, r = 42, key = 'E', show = function() return held.E or canUse() end },
    { id = 'Reload', text = 'RELOAD', x = -270, y = -72, r = 38, key = 'R', show = gun },
    { id = 'Pause', text = 'II', x = 270, y = 34, r = 26, always = true, act = function() paused = true end },
    { id = 'Score', text = 'SCORE', x = 332, y = 34, r = 26, key = 'Z', always = true },
    { id = 'Chat', text = 'CHAT', x = 394, y = 34, r = 26, always = true, act = function() csTouchType(true) end },
    { id = 'Edit', text = 'SETUP', x = 200, y = 252, r = 26, always = true, act = function() touchEdit(true) end },
    { id = 'Radio', text = 'RADIO', x = 270, y = 94, r = 26, act = radioPage },
    { id = 'Drop', text = 'DROP', x = 332, y = 94, r = 26, key = 'G' },
    { id = 'Buy', text = 'BUY', x = 394, y = 94, r = 26, key = 'B', show = function() return V.canBuy end },
    { id = 'Light', text = 'LIGHT', x = 456, y = 94, r = 26, act = light, show = function() return FX and FX.toggleFlashlight end },
    { id = 'Night', text = 'NIGHT', x = 518, y = 94, r = 26, act = nightVision, show = hasNightVision },
    { id = 'Auto', text = 'AUTO\nBUY', x = -430, y = 160, r = 34, act = function() runCommand('autobuy') end,
        show = function() return V.buy ~= nil and hasCommand('autobuy') end },
    { id = 'Rebuy', text = 'REBUY', x = -350, y = 160, r = 34, act = function() runCommand('rebuy') end,
        show = function() return V.buy ~= nil and hasCommand('rebuy') end },
    { id = 'Cam', text = 'CAMERA', x = -290, y = -310, r = 40, key = 'SPACE', always = true, show = function() return not playing end },
}
local stick = { id = 'Stick', x = 165, y = -165, r = 75, text = 'STICK' }       -- where it rests; it comes to the thumb
-- index fingers on top (fire on the left, scope and jump on the right), so both thumbs can keep steering
local CLAW = {
    Fire2 = { 92, 325, 56 }, Alt = { -80, 330, 50 }, Jump = { -190, 330, 46 }, Fire = { -150, -170, 60 },
    Duck = { -64, -285, 42 }, Use = { -280, -200, 42 }, Reload = { -262, -72, 38 },
}
local byId, tiles, items = {}, {}, { stick }            -- items: everything the editor can move
for _, b in ipairs(BUTTONS) do byId[b.id], items[#items + 1] = b, b end
for _, b in ipairs(items) do b.std = { b.x, b.y, b.r } b.a = 0.45 end
for i = 1, 5 do tiles[i] = { a = 0.45 } end             -- the weapon slots, bottom middle
local TILE_W, TILE_H = 84, 48

-- ===== settings ==============================================================================================================
-- Phones and computers play in the same rooms, so help with aiming is a rule of the host. Offline it is up to the player.
cvar('mp_touchassist', 0, { max = 2, help = 'phones may use: 0 nothing, 1 auto fire, 2 auto fire and aim assist', changed = function(v)
    if TOUCH and online and v > 0 then
        say('The host allows ' .. (v == 2 and 'auto fire and aim assist' or 'auto fire') .. ' on phones: switch them on with SETUP > SETTINGS', 145)
    end
end })
cvar('pad_sens', 1, { own = true, float = true, min = 0.2, max = 5, help = 'gamepad look speed' })
cvar('pad_invert', 0, { own = true, help = '1: gamepad stick up looks down' })
local EXTRAS = { 'r_decals', 'cl_shells', 'cl_dlights', 'cl_weapon_sparks', 'cl_weapon_wallpuff' }      -- the settings of the costly effects, when they are there
cvar('cl_lowdetail', 0, { own = true, help = '1 switches the costly effects off (standard on phones), 0 puts them back', changed = function(v)
    if not me then return end                           -- (only when it is really changed, not when the saved value is read)
    for _, name in ipairs(EXTRAS) do
        local c = CVARS[name]
        if c then cvarSet(name, v == 1 and (c.min or 0) or c.default) end
    end
end })

-- what a text calls a control: the key on a computer, the button on a phone or gamepad (without a text of its own a gamepad gets the phone's)
function byInput(keys, touch, pad)
    if PAD.on then return pad or touch or keys end
    return TOUCH and touch or keys
end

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

-- from here on the input functions also answer for the buttons and the gamepad
local hooked = false
local function hookInput()
    if hooked then return end
    hooked = true
    local keyDown, keyTapped, click, hold, mouseX, mouseY, mouseWheel, mouseRow = down, tapped, clicked, mouseHeld, csLookX, csLookY, csWheel, buyRowAt
    -- a finger also moves the emulated mouse, so on a phone the real mouse is left out
    if TOUCH then click, hold, mouseX, mouseY, mouseWheel, mouseRow = never, never, nil, nil, nil, never end
    local function real(on) if on then PAD.on = false end return on end
    function down(key) return real(keyDown(key)) or (held[key] and not CHEATS.typing) or false end
    function tapped(key) return real(keyTapped(key)) or (tap[key] and not CHEATS.typing) or false end
    function clicked(button) return real(click(button)) or (tap[button] and not CHEATS.typing) or false end
    function mouseHeld(button) return real(hold(button)) or (held[button] and not CHEATS.typing) or false end
    function csLookX()
        local x = mouseX and mouseX() or 0
        if x ~= 0 then PAD.on = false end
        return x + lookX
    end
    function csLookY() return (mouseY and mouseY() or 0) + lookY end
    function csWheel() return wheel ~= 0 and wheel or mouseWheel and mouseWheel() or 0 end
    function buyRowAt() return (TOUCH or PAD.on) and row or mouseRow() end
end

-- ===== the layout: where every button is =====================================================================================
local function useLayout(preset)
    for _, b in ipairs(items) do
        local p = preset[b.id] or b.std
        b.x, b.y, b.r, b.a = p[1], p[2], p[3], 0.45
    end
end

local function loadLayout()                             -- "Fire:-170,-185,64,0.45;..." (a button it does not know yet keeps its place)
    useLayout({})
    local text = getDataFromSave(SAVE, 'layout', '')
    if type(text) ~= 'string' then return end
    for id, x, y, r, a in string.gmatch(text, '(%w+):(%-?%d+),(%-?%d+),(%d+),([%d.]+);') do
        local b = id == 'Stick' and stick or byId[id]
        if b and tonumber(a) then b.x, b.y, b.r, b.a = tonumber(x), tonumber(y), max(20, min(110, tonumber(r))), max(0.15, min(1, tonumber(a))) end
    end
end

local function saveLayout()
    local list = {}
    for i, b in ipairs(items) do list[i] = string.format('%s:%d,%d,%d,%.2f;', b.id, b.x, b.y, b.r, b.a) end
    setDataFromSave(SAVE, 'layout', table.concat(list))
    flushSaveData(SAVE)
end

local function put(tag, x, y)
    setProperty(tag .. '.x', x + CS_SCREEN_ORIGIN_X)
    setProperty(tag .. '.y', y + CS_SCREEN_ORIGIN_Y)
end

-- a long phone has a camera cut-out or round corners at the sides (the row at the top left stands next to the radar, clear of it)
local function notch() return CS_SCREEN_W / CS_SCREEN_H > 1.9 and 44 or 0 end
local function inside(b, x, y)                          -- the nearest place where all of the button is on the screen
    local W, H, pad = CS_SCREEN_W, CS_SCREEN_H, notch()
    y = max(b.r, min(H - b.r, y))
    return max(b.r + (y > H / 2 and pad or 0), min(W - b.r - pad, x)), y
end

local function place(b)                                 -- puts a button (or the resting stick) where its x and y say, in its size
    local W, H, pad = CS_SCREEN_W, CS_SCREEN_H, notch()
    local y = b.y < 0 and H + b.y or b.y
    b.sx, b.sy = inside(b, b.x < 0 and W + b.x - pad or b.x + (b.y < 0 and pad or 0), y)
    if b.drawn ~= b.r then
        b.drawn = b.r
        csTouchDisc(b.tag, b.r)
        if b.label then
            b.size = b.r > 50 and 24 or b.r > 30 and 17 or 13
            setTextSize(b.label, b.size)
            setProperty(b.label .. '.fieldWidth', b.r * 2 + 8)
        end
    end
    if b == stick then TOUCH.shown = nil return end     -- (readStick draws it)
    put(b.tag, b.sx - b.r, b.sy - b.r)
    put(b.label, b.sx - b.r - 4, b.sy - b.size / 2 * (b.two and 2.2 or 1) - 1)
    b.lit = nil
end

local function dragTo(b, x, y)                          -- the editor: keeps clear of the panel in the middle and remembers the nearest edges
    local W, H = CS_SCREEN_W, CS_SCREEN_H
    x, y = inside(b, x, y)
    local l, t, r, d = ED.x - b.r, ED.y - b.r, ED.x + ED.w + b.r, ED.y + ED.h + b.r
    if x > l and x < r and y > t and y < d then
        local out = min(x - l, r - x, y - t, d - y)
        if out == x - l then x = l elseif out == r - x then x = r elseif out == y - t then y = t else y = d end
        x, y = inside(b, x, y)
    end
    b.y = floor(y > H / 2 and y - H or y)
    b.x = floor(x > W / 2 and x - W + notch() or x - (b.y < 0 and notch() or 0))
    place(b)
end

-- before the HUD is made: is this a phone? Then take over the input functions.
function touchInit()
    runHaxeCode([[
        createCallback('csPadId', function() {
            var g = FlxG.gamepads.lastActive;
            if (g == null || !g.connected) g = FlxG.gamepads.firstActive;
            return g == null || !g.connected ? -1 : g.id;
        });
    ]])
    if not isMobileGame() then return end
    TOUCH = {}
    touchBuy()
    initSaveData(SAVE)
    loadLayout()
    addHaxeLibrary('GameClient', 'online')
    addHaxeLibrary('ChatBox', 'online.objects')
    addHaxeLibrary('Haptic', 'lime.ui')
    addHaxeLibrary('MobileUtil', 'backend.mobile')
    addHaxeLibrary('Sensor', 'lime.system')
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
            if (csSensor != null) csSensor.onUpdate.remove(csTiltGot);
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
        var csHaptic:Dynamic = null;                        // whichever of these this build has
        var csPulse:Dynamic = null;
        var csSensor:Dynamic = null;
        try { csPulse = MobileUtil.vibrate; } catch (e:Dynamic) {}
        try { csHaptic = Haptic.vibrate; } catch (e:Dynamic) {}
        try { csSensor = Sensor.getSensors(0)[0]; } catch (e:Dynamic) {}        // 0: the accelerometer
        createCallback('csBuzz', function(ms:Int) {         // MobileUtil knows long, short and faint, and follows the player's Psych settings
            try {
                if (csPulse != null) csPulse(ms >= 40 ? 0 : (ms >= 15 ? 1 : 2));
                else if (csHaptic != null) csHaptic(0, ms);
                else return false;
                return true;
            } catch (e:Dynamic) { return false; }
        });
        var csTiltNow = [0.0, 0.0, 0.0];
        var csTiltGot = function(x:Float, y:Float, z:Float):Void { csTiltNow[0] = x; csTiltNow[1] = y; csTiltNow[2] = z; };
        createCallback('csTiltOn', function(on:Bool) {
            if (csSensor == null) return false;
            csSensor.onUpdate.remove(csTiltGot);
            if (on) csSensor.onUpdate.add(csTiltGot);
            return true;
        });
        createCallback('csTilt', function(i:Int) { return csTiltNow[i]; });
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
    local mouseBack = csMouseBack
    function csMouseBack() mouseBack() csTouchOff() end
    hookInput()

    local own = function(name, default, opts) opts.own = true cvar(name, default, opts) end
    own('touch_sens', tonumber(getDataFromSave(SAVE, 'sens', 1)) or 1, { float = true, min = 0.2, max = 5, help = 'how fast dragging turns you' })
    own('touch_scope_sens', 1, { float = true, min = 0.2, max = 3, help = 'the same through a scope, times this' })
    own('touch_accel', 0, { float = true, max = 2, help = 'a fast swipe turns further: 0 off, 1 up to twice as far' })
    own('touch_fire_look', 1, { help = '1: dragging a fire button aims' })
    own('touch_scope_hold', 0, { help = '0: tap the scope button, 1: hold it' })
    own('touch_autofire', 0, { help = '1: shoots by itself while the crosshair is on an enemy (when the host allows it)' })
    own('touch_aimassist', 1, { help = '1: aiming slows down near an enemy (when the host allows it)' })
    own('touch_vibrate', 1, { help = '1: vibrate' })
    own('touch_tilt', 0, { float = true, min = -5, max = 5, help = 'tilting the phone aims: 0 off, 1 as far as you tilt, below 0 the other way round', changed = function(v)
        TOUCH.tilt = csTiltOn(v ~= 0) == true and v ~= 0
    end })
    COMMANDS = COMMANDS .. ' touch_edit'
    TOUCH.canTilt = csTiltOn(CV.touch_tilt ~= 0) == true
    if tonumber(getDataFromSave(SAVE, 'lowdetail', 0)) ~= 1 then              -- a phone starts with the costly effects off, once
        setDataFromSave(SAVE, 'lowdetail', 1)
        flushSaveData(SAVE)
        cvarSet('cl_lowdetail', 1)
    end
end

GM.on('command', function(cmd)
    if cmd ~= 'touch_edit' or not TOUCH then return end
    touchEdit(not ED.open)
    return true
end, true)

local function show(b, on)
    on = on and true or false
    if b.on == on then return end
    b.on = on
    setProperty(b.tag .. '.visible', on)
    setProperty(b.label .. '.visible', on)
end
local function lit(b, on)                               -- pressed or picked
    if b.lit == on then return end
    b.lit = on
    setProperty(b.tag .. '.alpha', on and min(1, b.a + 0.45) or b.a)
    setProperty(b.label .. '.alpha', on and 1 or min(1, b.a + 0.5))
end

-- after the HUD is made: the buttons, on top of everything (also of a flashbang and the scope)
function touchHud()
    mkCircle('csTouchBase', stick.r)
    mkCircle('csTouchKnob', 34)
    csTouchDisc('csTouchKnob', 34)
    setProperty('csTouchKnob.alpha', 0.6)
    stick.tag = 'csTouchBase'
    for _, b in ipairs(BUTTONS) do
        b.tag, b.label, b.two = 'csTouch' .. b.id, 'csTouchT' .. b.id, string.find(b.text, '\n') ~= nil
        mkCircle(b.tag, b.r)
        mkText(b.label, b.text, 0, 0, b.r * 2 + 8, 13, 'FFFFFF', 'center')
    end
    for i, b in ipairs(tiles) do
        b.tag, b.label = 'csTouchSlot' .. i, 'csTouchSlotT' .. i
        mkRect(b.tag, 0, 0, TILE_W, TILE_H, '30343A', 0.45)
        mkText(b.label, '', 0, 0, TILE_W, 14, 'FFFFFF', 'center')
    end
    for i = 1, BUY.rows do setTextSize('csBuyL' .. i, 20) setTextSize('csBuyP' .. i, 20) end
    setText('csHint', RP.replay and 'REPLAY     TAP RIGHT / LEFT: other player' or '')
end

-- the end of onCounterStrikeResize: everything back in its place
function touchLayout()
    if not (MADE and MADE.csTouchFire) then return end
    local W, H = CS_SCREEN_W, CS_SCREEN_H
    for _, b in ipairs(items) do place(b) end
    for i, b in ipairs(tiles) do
        b.sx, b.sy = W / 2 - 2.5 * (TILE_W + 4) + (i - 1) * (TILE_W + 4) + 2, H - TILE_H - 8
        put(b.tag, b.sx, b.sy)
        put(b.label, b.sx, b.sy + 8)
    end
    if ED.x then ED.place() end
    for i = 1, 4 do                                     -- (gamemodes without the radio do not have these)
        if MADE['csVoiceBG' .. i] then
            local y = 130 + i * 30
            put('csVoiceBG' .. i, W - 250, y)
            put('csVoiceBar' .. i, W - 250, y)
            put('csVoice' .. i, W - 238, y + 3)
        end
    end
end

-- ===== SETUP: move the buttons, and the settings =============================================================================
-- One panel of 4 x 3 big keys in the middle of the screen, where no button can be put. It is asked first about every touch, so SAVE and
-- CANCEL always work; the game goes on behind it.
local CELL_W, CELL_H, GAP = 134, 54, 8
local LAYOUT_KEYS, SETTING_KEYS

local function resize(by)
    return function()
        if not ED.b then return end
        ED.b.r = max(20, min(110, ED.b.r + by))
        dragTo(ED.b, ED.b.sx, ED.b.sy)
    end
end
local function fade(by) return function() if ED.b then ED.b.a, ED.b.lit = max(0.15, min(1, ED.b.a + by)), nil end end end
local function preset(p) return function() useLayout(p) touchLayout() end end
LAYOUT_KEYS = {
    { 'STANDARD', preset({}) }, { 'CLAW', preset(CLAW) },
    { 'MIRROR\n(left-handed)', function()                -- the thumbs change sides; what is at the top stays
        for _, b in ipairs(items) do if b.std[2] < 0 then b.x = -b.x end end
        touchLayout()
    end },
    { 'SETTINGS', function() ED.settings, ED.b = true, nil end },
    { 'SMALLER', resize(-5) }, { 'BIGGER', resize(5) }, { 'FAINTER', fade(-0.1) }, { 'STRONGER', fade(0.1) },
    { 'RESET\nTHIS ONE', function()
        local b = ED.b
        if b then b.x, b.y, b.r, b.a = b.std[1], b.std[2], b.std[3], 0.45 place(b) end
    end },
    { 'RESET ALL', preset({}) },
    { 'CANCEL', function() loadLayout() touchLayout() touchEdit(false, true) end },
    { 'SAVE', function() touchEdit(false) end },
}
SETTING_KEYS = {                                        -- a number: the left half of the key takes a step down, the right half one up
    { 'LOOK SPEED', cv = 'touch_sens', step = 0.1 }, { 'IN SCOPE', cv = 'touch_scope_sens', step = 0.1 },
    { 'SWIPE BOOST', cv = 'touch_accel', step = 0.25 }, { 'TILT TO AIM', cv = 'touch_tilt', step = 0.25 },
    { 'FIRE BUTTON', cv = 'touch_fire_look', names = { 'SHOOTS', 'SHOOTS + AIMS' } }, { 'SCOPE BUTTON', cv = 'touch_scope_hold', names = { 'TAP', 'HOLD' } },
    { 'AUTO FIRE', cv = 'touch_autofire', level = 1 }, { 'AIM ASSIST', cv = 'touch_aimassist', level = 2 },
    { 'VIBRATION', cv = 'touch_vibrate' }, { 'LOW DETAIL', cv = 'cl_lowdetail' },
    { 'BACK', function() ED.settings = false end }, { 'DONE', function() touchEdit(false) end },
}

local function assistLevel() return online and CV.mp_touchassist or 2 end

local function drawEditor()
    for i, c in ipairs(ED.settings and SETTING_KEYS or LAYOUT_KEYS) do
        local text = c[1]
        if c.cv then
            local v = CV[c.cv]
            if c.cv == 'touch_tilt' and not TOUCH.canTilt or c.cv == 'touch_vibrate' and TOUCH.buzz == false then v = 'NOT HERE'
            elseif c.step then v = string.format('-    %s    +', v == 0 and 'OFF' or string.format('%.2f', v))
            else v = (c.names or { 'OFF', 'ON' })[v + 1] end
            if c.level and assistLevel() < c.level then v = 'off (host)' end
            text = text .. '\n' .. v
        end
        setText('csTouchEdT' .. i, text)
        setProperty('csTouchEdT' .. i .. '.offset.y', string.find(text, '\n') and 0 or -9)
    end
    setText('csTouchEdTitle', ED.settings and 'SETTINGS' or ED.b and 'PICKED:  ' .. string.gsub(ED.b.text, '\n', ' ') or 'DRAG A BUTTON TO MOVE IT')
end

function ED.place()
    ED.w, ED.h = 4 * CELL_W + 5 * GAP, 3 * CELL_H + 4 * GAP + 30
    ED.x, ED.y = (CS_SCREEN_W - ED.w) / 2, (CS_SCREEN_H - ED.h) / 2
    put('csTouchEdBG', ED.x, ED.y)
    put('csTouchEdTitle', ED.x, ED.y + 9)
    for i = 1, 12 do
        local x, y = ED.x + GAP + (i - 1) % 4 * (CELL_W + GAP), ED.y + 30 + GAP + floor((i - 1) / 4) * (CELL_H + GAP)
        put('csTouchEdB' .. i, x, y)
        put('csTouchEdT' .. i, x, y + 9)
    end
end

function touchEdit(on, cancelled)
    if ED.open == on then return end
    release()
    if not ED.x then                                    -- first time: make the panel
        mkRect('csTouchEdBG', 0, 0, 4 * CELL_W + 5 * GAP, 3 * CELL_H + 4 * GAP + 30, '10141A', 0.85)
        mkText('csTouchEdTitle', '', 0, 0, 4 * CELL_W + 5 * GAP, 16, 'FFA000', 'center')
        for i = 1, 12 do
            mkRect('csTouchEdB' .. i, 0, 0, CELL_W, CELL_H, '30343A', 1)
            mkText('csTouchEdT' .. i, '', 0, 0, CELL_W, 15, 'FFFFFF', 'center')
        end
        ED.place()
    end
    if not on and not cancelled then saveLayout() end
    ED.open, ED.settings, ED.b, slow, TOUCH.shown = on, false, nil, 0, nil
    for _, tag in ipairs({ 'csTouchEdBG', 'csTouchEdTitle' }) do setProperty(tag .. '.visible', on) end
    for i = 1, 12 do setProperty('csTouchEdB' .. i .. '.visible', on) setProperty('csTouchEdT' .. i .. '.visible', on) end
    V.buy, V.radio = nil, nil
    if on then drawEditor() end
end

local function editBegin(f, x, y)
    f.kind = 'none'
    if x >= ED.x and x <= ED.x + ED.w and y >= ED.y and y <= ED.y + ED.h then
        local cx, cy = floor((x - ED.x - GAP / 2) / (CELL_W + GAP)), floor((y - ED.y - 30 - GAP / 2) / (CELL_H + GAP))
        if cx < 0 or cx > 3 or cy < 0 or cy > 2 then return end
        local c = (ED.settings and SETTING_KEYS or LAYOUT_KEYS)[cy * 4 + cx + 1]
        if c[2] then c[2]()
        elseif c.step then cvarSet(c.cv, floor((CV[c.cv] + (x - ED.x - GAP - cx * (CELL_W + GAP) > CELL_W / 2 and c.step or -c.step)) * 100 + 0.5) / 100)
        else cvarSet(c.cv, 1 - CV[c.cv]) end
        if ED.open then drawEditor() end
        return
    end
    if ED.settings then return end
    local best, bestD
    for _, b in ipairs(items) do
        local d = sqrt((x - b.sx) ^ 2 + (y - b.sy) ^ 2) / (b.r + 10)
        if d <= 1 and (not best or d < bestD) then best, bestD = b, d end
    end
    ED.b = best
    if best then f.kind, f.b, f.dx, f.dy = 'edit', best, best.sx - x, best.sy - y end
    drawEditor()
end

-- ===== fingers ===============================================================================================================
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

local function pickRow(n)                               -- line n of the open buy or radio menu
    if V.buy ~= nil then row, tap.left = n, true        -- H.input reads it as a click on that row
    elseif n <= #RADIO[V.radio] then tap[NINE[n]] = true
    elseif n == #RADIO[V.radio] + 2 then V.radio = nil end
end

local function openMenuTap(x, y)                        -- a tap while the buy or radio menu is open; true when it was on the panel
    x, y = x + CS_SCREEN_ORIGIN_X - BUY.x, y + CS_SCREEN_ORIGIN_Y - BUY.y
    if x < 0 or x > BUY.w or y < 0 or y > BUY.bgH then return false end
    local n = floor((y - 42 + 10) / BUY.rowH) + 1       -- (+ 10: the text stands at the top of its row)
    if n >= 1 and n <= BUY.rows then pickRow(n) end
    return true
end

local function begin(id, x, y)
    local f = { kind = 'none', x = x, y = y }
    fingers[id] = f
    PAD.on = false
    local b = buttonAt(x, y)
    if CHEATS.typing then
        if b == byId.Chat then csTouchType(false) end
        return
    end
    if ED.open then editBegin(f, x, y) return end
    if (V.buy ~= nil or V.radio) and openMenuTap(x, y) then f.kind = 'menu' return end
    if b then
        f.kind, f.b = 'button', b
        if b.key then tap[b.key] = true
        elseif b.id == 'Duck' then crouch, f.at = not crouch, clock
        else b.act() end
        return
    end
    if not playing then                                 -- dead or watching: next / previous player
        tap[x > CS_SCREEN_W / 2 and 'left' or 'right'] = true
        return
    end
    for i, t in ipairs(tiles) do
        if t.on and x >= t.sx and x < t.sx + TILE_W and y >= t.sy - 6 then f.kind, f.slot, f.from = 'tile', i, x return end
    end
    local left = stick.sx < CS_SCREEN_W / 2             -- the stick has the side it rests on, the rest of the screen looks around
    if y > 240 and (left and x < CS_SCREEN_W * 0.42 or not left and x > CS_SCREEN_W * 0.58) then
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
    if kind == 'm' then
        if f.kind == 'look' or f.kind == 'button' and f.b.look and (f.b.key ~= 'left' or CV.touch_fire_look == 1) then lookX, lookY = lookX + x - f.x, lookY + y - f.y
        elseif f.kind == 'edit' then dragTo(f.b, x + f.dx, y + f.dy)
        elseif f.kind == 'tile' and abs(x - f.from) > TILE_W * 0.6 then          -- swiping over the weapons goes through them
            wheel, f.from, f.slot = x > f.from and -1 or 1, x, nil
        end
    end
    f.x, f.y = x, y
    if kind == 'e' then
        fingers[id] = nil
        if f.at and clock - f.at > 0.3 then crouch = false end      -- a tap keeps you down, holding it is for as long as you hold it
        if f.slot then
            V.buy, V.radio = nil, nil                   -- (or the number would pick a line there)
            tap[SLOTS[f.slot]] = true
        end
        if f.b == byId.Alt and CV.touch_scope_hold == 1 and weapons[me.weapon].scope then V.zoom, V.resumeZoom = 0, 0 end
    end
end

local function readStick()
    local f
    for _, o in pairs(fingers) do if o.kind == 'stick' then f = o end end
    if f then
        local R = stick.r
        local dx, dy = f.x - move.x, f.y - move.y
        local d = sqrt(dx * dx + dy * dy)
        if d > R then                                   -- the stick follows a thumb that slides away
            move.x, move.y = f.x - dx / d * R, f.y - dy / d * R
        end
        if d > R * 0.14 then
            move.fw, move.st = -dy / d, dx / d
            held.SHIFT = d < R * 0.55 or nil
        end
    end
    local x, y = f and move.x or stick.sx, f and move.y or stick.sy
    local kx, ky = f and f.x or x, f and f.y or y
    local on = playing and not PAD.on or ED.open
    if TOUCH.shown ~= on then
        TOUCH.shown, move.kx = on, nil
        setProperty('csTouchBase.visible', on)
        setProperty('csTouchKnob.visible', on)
    end
    if on and (kx ~= move.kx or ky ~= move.ky or x ~= move.bx or y ~= move.by) then
        move.kx, move.ky, move.bx, move.by = kx, ky, x, y
        put('csTouchBase', x - stick.r, y - stick.r)
        put('csTouchKnob', kx - 34, ky - 34)
    end
    if on then setProperty('csTouchBase.alpha', min(1, stick.a + (f and 0 or ED.b == stick and 0.45 or -0.2))) end
end

local function showButtons()                            -- which buttons there are now: changes rarely, so ten times a second
    local using = playing and not PAD.on                -- (with a gamepad in your hands the screen stays clear)
    for _, b in ipairs(BUTTONS) do
        show(b, ED.open or (b.always or using) and (not b.show or b.show()))
    end
    local w = weapons[me.weapon]
    setText('csTouchTAlt', flagOn(me, FLAG.shield) and 'SHIELD' or w.silencer and 'SILENCER' or w.kind == 'knife' and 'STAB' or w.burst and 'MODE' or 'SCOPE')
    for i, t in ipairs(tiles) do
        local id = using and w.slot == i and me.weapon or nil
        if using and not id then
            for n, o in ipairs(weapons) do if o.slot == i and ownsWeapon(me, n) then id = n break end end
        end
        show(t, id ~= nil)
        if id then setText(t.label, weapons[id].name) lit(t, id == me.weapon) end
    end
end

-- ===== auto fire and aim assist ==============================================================================================
-- Only for touch, only as far as the host allows it. The nearest enemy to the crosshair is looked for 20 times a second, and must be seen
-- (sees: not through walls or smoke). Near one, dragging turns slower and the view drifts to the body a little while you move.
local aim = { wait = 0, onFor = 0 }

local function offBy(s)                                 -- angles from the crosshair to the edge of the body (0, 0: on it), and the distance
    local dx, dy = s.x - me.x, s.y - me.y
    local d = max(1, sqrt(dx * dx + dy * dy))
    local yaw = angDiff(me.ang, atan2(dy, dx))
    local up = atan((s.jumpZ + (s.duck and 22 or 34) - me.jumpZ - me.eye) / d) - V.pitch
    local w, h = 13 / d, (s.duck and 18 or 30) / d
    return yaw > w and yaw - w or yaw < -w and yaw + w or 0, up > h and up - h or up < -h and up + h or 0, d
end

local function findTarget()
    local best, bestE
    for _, s in ipairs(order) do
        if s ~= me and s.alive and s.team ~= me.team and s.x > -400 then
            local a, b, d = offBy(s)
            local e = a * a + b * b
            if d < 3000 and e < 0.0064 and (not best or e < bestE) then best, bestE = s, e end      -- (0.08 rad: 4.6 degrees)
        end
    end
    return best and sees(me, best) and best or nil
end

local function assist(dt)
    aim.slow = false
    local level = assistLevel()
    local fire = level >= 1 and CV.touch_autofire == 1
    local help = level >= 2 and CV.touch_aimassist == 1
    if not (fire or help) or not playing or not gun() or V.buy ~= nil or game.phase == PH_FREEZE or V.whiteUntil - clock > 0.7 then
        aim.s, aim.onFor = nil, 0
        return
    end
    aim.wait = aim.wait - dt
    if aim.wait <= 0 then aim.wait, aim.s = 0.05, findTarget() end
    local s = aim.s
    if not s or not s.alive then aim.onFor = 0 return end
    local a, b, d = offBy(s)
    if help then
        aim.slow = true
        if lookX ~= 0 or lookY ~= 0 or move.fw ~= 0 or move.st ~= 0 then      -- (it never moves the view of someone who does nothing)
            local most = 0.3 * dt                       -- 17 degrees a second
            me.ang, V.pitch = me.ang + max(-most, min(most, a)), V.pitch + max(-most, min(most, b))
        end
    end
    local w = weapons[me.weapon]
    aim.onFor = a == 0 and b == 0 and aim.onFor + dt or 0
    if fire and aim.onFor > 0.1 and d < (w.sp == 'shotgun' and 700 or 2500) and (V.zoom > 0 or w.sp ~= 'sniper') then
        held.left = true
        if not w.auto and clock >= V.nextAttack and clock >= (aim.next or 0) then       -- one pull of the trigger at a time
            tap.left, aim.next = true, clock + max(w.cycle, 0.2)
        end
    end
end

-- ===== vibration and tilting =================================================================================================
local felt = { hp = 100, clip = 0 }
local function buzz(ms) if CV.touch_vibrate == 1 and TOUCH.buzz ~= false then TOUCH.buzz = csBuzz(ms) == true end end

local function feel()                                   -- hit: long; own shot: short; the bomb's beep nearby: in between
    local a = ammo[me.weapon]
    if me.alive and me.hp < felt.hp then buzz(min(150, 40 + floor((felt.hp - me.hp) * 2)))
    elseif playing and felt.weapon == me.weapon and a.clip < felt.clip and clock >= (felt.next or 0) then
        felt.next = clock + 0.09
        buzz(12)
    elseif playing and type(bomb) == 'table' and bomb.planted and not bomb.defused and bomb.nextBeep ~= felt.beep then
        felt.beep = bomb.nextBeep
        if (bomb.x - me.x) ^ 2 + (bomb.y - me.y) ^ 2 < 800 * 800 then buzz(25) end
    end
    felt.hp, felt.clip, felt.weapon = me.hp, a.clip, me.weapon
end

-- The accelerometer says which way is down: tilting the phone back and forth looks up and down, turning it like a steering wheel looks
-- aside. (Turning around on the spot does not change it: that needs a gyroscope, which the engine does not have.)
local tilt = { x = 0, y = 0, z = 0 }
local function readTilt(dt)
    local k = min(1, dt / 0.08)                         -- a hand trembles
    tilt.x, tilt.y, tilt.z = tilt.x + (csTilt(0) - tilt.x) * k, tilt.y + (csTilt(1) - tilt.y) * k, tilt.z + (csTilt(2) - tilt.z) * k
    local flat = sqrt(tilt.x * tilt.x + tilt.y * tilt.y)
    local up, turn = atan2(tilt.z, flat), atan2(tilt.y, tilt.x)
    if tilt.up and playing and not ED.open and dt > 0 then
        local gain = CV.touch_tilt / RAD
        lookY = lookY + (up - tilt.up) * gain * (buildTarget == 'ios' and -1 or 1)       -- (Apple's axes point the other way)
        if flat > abs(tilt.z) * 0.3 then lookX = lookX + angDiff(tilt.turn, turn) * gain end      -- (lying flat it has no left or right)
    end
    tilt.up, tilt.turn = up, turn
end

-- ===== gamepad ===============================================================================================================
-- The layout of console shooters. Everything is one of the virtual keys; act: something else.
local function menuKey() return V.buy or V.radio and -V.radio end
local function padStep(by)                              -- the d-pad in a menu
    local n = V.radio and #RADIO[V.radio] or V.buy == 0 and #BUY_TREE or #buyOptions(me, V.buy)
    PAD.row = PAD.row + by
    if PAD.row == n + 1 and not (V.buy == 0 and BUY_TREE.presets) then PAD.row = PAD.row + by end     -- the empty line above Back / Exit / Close
    if PAD.row > n + 2 then PAD.row = 1 elseif PAD.row < 1 then PAD.row = n + 2 end
end
local PADS = {
    { 'RIGHT_TRIGGER', key = 'left' }, { 'LEFT_TRIGGER', key = 'right' }, { 'LEFT_SHOULDER', key = 'Q' }, { 'RIGHT_SHOULDER', key = 'FOUR' },
    { 'BACK', key = 'Z' }, { 'RIGHT_STICK_CLICK', key = 'THREE' }, { 'LEFT_STICK_CLICK', act = nightVision },
    { 'A', key = 'SPACE', menu = function() pickRow(PAD.row) end },
    { 'B', act = function(p) crouch, p.at = not crouch, clock end, menu = function() if V.buy ~= nil then tap.BACKSPACE = true else V.radio = nil end end,
        up = function(p) if p.at and clock - p.at > 0.3 then crouch = false end p.at = nil end },
    { 'X', act = function(p) p.key = canUse() and 'E' or 'R' tap[p.key] = true end, up = function(p) p.key = nil end },
    { 'Y', act = function() wheel = -1 end },
    { 'DPAD_UP', key = 'B', menu = function() padStep(-1) end }, { 'DPAD_DOWN', key = 'G', menu = function() padStep(1) end },
    { 'DPAD_LEFT', act = radioPage, menu = function() if V.radio then radioPage() end end }, { 'DPAD_RIGHT', act = light, menu = function() end },
}
local PAD_HINT = 'RT fire  LT scope/mode  A jump  B crouch  X reload/use  Y weapon  LB last  RB grenade  D-PAD buy/drop/radio/light  BACK scores  START menu'

local function readPad(dt)
    local id = PAD.id
    local used = false
    if menuKey() ~= PAD.menu then PAD.menu, PAD.row = menuKey(), 1 end
    for _, p in ipairs(PADS) do
        local on = gamepadPressed(id, p[1]) == true
        if on and not p.was then
            used = true
            p.inMenu = p.menu and PAD.menu
            if p.inMenu then p.menu()
            elseif p.act then p.act(p)
            else tap[p.key] = true end
        end
        if on and p.key and not p.inMenu then held[p.key] = true end
        if p.was and not on and p.up then p.up(p) end
        p.was = on
    end
    local x, y = gamepadAnalogX(id, true), gamepadAnalogY(id, true)
    local d = sqrt(x * x + y * y)
    if d > 0.2 then
        used = true
        move.fw, move.st = -y / d, x / d
        held.SHIFT = d < 0.65 or nil
    end
    x, y = gamepadAnalogX(id, false), gamepadAnalogY(id, false)
    d = sqrt(x * x + y * y)
    if d > 0.12 then                                    -- the middle is slow and precise, the edge turns 200 degrees a second
        used = true
        local k = min(1, (d - 0.12) / 0.85) ^ 2 / d * 1600 * CV.pad_sens * dt
        lookX, lookY = lookX + x * k, lookY + y * k * (CV.pad_invert == 1 and -0.6 or 0.6)
    end
    if used and not PAD.on then
        PAD.on, slow = true, 0
        if not PAD.told then
            PAD.told = true
            setText('csHint', PAD_HINT)
            setProperty('csHint.visible', true)
            V.hintUntil = clock + 12
        end
    end
    if PAD.on and PAD.menu then row = PAD.row end
end

local function findPad(dt)
    PAD.wait = (PAD.wait or 0) - dt
    if PAD.wait > 0 then return end
    PAD.wait = 1
    local id = type(gamepadPressed) == 'function' and csPadId() or -1
    PAD.id = id and id >= 0 and id or nil
    if PAD.id then hookInput() else PAD.on = false end
end

-- the start of every frame
function inputTick(dt)
    findPad(dt)
    if not hooked then return end
    for k in pairs(tap) do tap[k] = nil end
    for k in pairs(held) do held[k] = nil end
    move.fw, move.st, lookX, lookY, row, wheel = 0, 0, 0, 0, nil, 0
    playing = me.alive and game.phase ~= PH_MATCH and not RP.replay
    if not playing then crouch = false end
    if TOUCH then
        local all = csTouchRead()
        if all ~= '' then
            for kind, id, x, y in string.gmatch(all, '(%a)(%-?%d+),(%-?[%d.]+),(%-?[%d.]+);') do
                finger(kind, id, tonumber(x), tonumber(y))
            end
        end
        readStick()
        for _, f in pairs(fingers) do if f.kind == 'button' and f.b.key and f.b.on then held[f.b.key] = true end end
        assist(dt)
        if lookX ~= 0 or lookY ~= 0 then
            local k = LOOK_GAIN * CV.touch_sens * (V.zoom > 0 and CV.touch_scope_sens or 1) * (aim.slow and 0.6 or 1)
            if CV.touch_accel > 0 and dt > 0 then       -- by the speed of the finger, not by the length of the frame
                fast = fast + (sqrt(lookX * lookX + lookY * lookY) / dt - fast) * min(1, dt * 20)
                k = k * (1 + CV.touch_accel * min(1, fast / 2500))
            end
            lookX, lookY = lookX * k, lookY * k
        else fast = 0 end
        if TOUCH.tilt then readTilt(dt) end
        feel()
        -- holding the scope button: also when the gun was not ready yet at the first touch
        if held.right and CV.touch_scope_hold == 1 and weapons[me.weapon].scope and V.zoom == 0 and V.resumeZoom == 0 then tap.right = true end
    end
    if PAD.id then readPad(dt) end
    if abs(move.fw) < 0.15 then move.fw = 0 end         -- straight is straight (a ladder grabs you at the slightest push)
    if abs(move.st) < 0.15 then move.st = 0 end
    if crouch then held.CONTROL = true end
    if not TOUCH then return end
    for _, b in ipairs(BUTTONS) do
        lit(b, (ED.open and b == ED.b or not ED.open and (b.key and held[b.key] or b.id == 'Duck' and crouch)) and true or false)
    end
    if wasTyping and not CHEATS.typing then csTouchType(false) end      -- sent or closed: the keyboard goes away too
    wasTyping = CHEATS.typing
    slow, hideIn = slow - dt, hideIn - dt
    if slow <= 0 then slow = 0.1 showButtons() end
    if hideIn <= 0 then hideIn = 1 pcall(csTouchHidePads) end
    if paused then paused = false pauseGame() end
end

-- updateMe asks for the direction to walk in: a stick, or the keys of the keyboard
function inputMove(fw, st)
    if move.fw ~= 0 or move.st ~= 0 then return move.fw, move.st end
    return fw, st
end
