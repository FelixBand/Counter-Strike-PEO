-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

function onCreate()
    loadMap()
    if not BSP then return end                              -- not a converted map: onCreatePost says so
    addHaxeLibrary('FlxSpriteUtil', 'flixel.util')
    if inRoom() then
        online = true
        addHaxeLibrary('GameClient', 'online')
        runHaxeCode([[
            createCallback('sendArena', function(payload:String) {
                if (GameClient.isConnected()) {
                    GameClient.send('charPlay', [payload, false]);
                }
            });
            createCallback('arenaName', function(sid:String) {
                var p = GameClient.room.state.players.get(sid);
                return p == null ? sid : p.name;
            });
            createCallback('arenaSide', function(sid:String) {
                var p = GameClient.room.state.players.get(sid);
                return p == null ? null : p.bfSide;
            });
            createCallback('arenaHostSid', function() {
                if (!GameClient.isConnected() || GameClient.room == null || GameClient.room.state == null) return "";
                var h = GameClient.room.state.host;
                return h == null ? "" : h;
            });
            createCallback('arenaEndRoom', function() {
                GameClient.send("requestEndSong");
            });
            createCallback('arenaIsHost', function() {
                return GameClient.isConnected() && GameClient.isOwner;
            });
            createCallback('arenaAllReady', function() {
                if (!GameClient.isConnected() || GameClient.room == null || GameClient.room.state == null) return false;
                var playerCount = 0;
                for (sid => player in GameClient.room.state.players) {
                    playerCount++;
                    if (player == null || !player.hasLoaded) return false;
                }
                return playerCount > 0;
            });
            createCallback('arenaLeave', function() {
                GameClient.leaveRoom();
            });
        ]])
    end
    V.started = not online
    runHaxeCode([[
        createCallback('arenaCircle', function(tag:String, r:Int) {
            var s = game.modchartSprites.get(tag);
            if (s == null) return;
            s.makeGraphic(r * 2, r * 2, 0x00000000, true);
            FlxSpriteUtil.drawCircle(s, r, r, r, 0xFFFFFFFF);
            s.antialiasing = true;
        });
        // Raw relative mouse look: lock the pointer to the window and consume every OS movement event.
        // Unlike polling + warpMouse, this cannot run the cursor out of the window during a fast turn.
        var csLookWindow = FlxG.stage.window;
        var csLookDX:Float = 0;
        var csLookDY:Float = 0;
        var csLookLocked:Bool = false;
        csLookWindow.onMouseMoveRelative.add(function(dx:Float, dy:Float) {
            if (game.variables.get('csFree') != true) {
                csLookDX += dx;
                csLookDY += dy;
            }
        });
        createCallback('csLookX', function() {
            var free:Bool = game.variables.get('csFree') == true;
            try {
                if (free) {
                    if (csLookLocked) csLookWindow.mouseLock = false;
                    csLookLocked = false;
                    FlxG.mouse.visible = true;
                    csLookDX = 0;
                    csLookDY = 0;
                    return 0.0;
                }
                FlxG.mouse.visible = false;
                if (!csLookLocked) {
                    csLookDX = 0;
                    csLookDY = 0;
                    csLookWindow.mouseLock = true;
                    csLookLocked = true;
                }
                var dx:Float = csLookDX;
                var dy:Float = csLookDY;
                csLookDX = 0;
                csLookDY = 0;
                game.variables.set('csLY', dy);
                return dx;
            } catch (e:Dynamic) {
                // Keep the failure visible to the caller rather than silently pretending look input works.
                game.variables.set('csMouseLockError', Std.string(e));
                game.variables.set('csLY', 0);
                return 0.0;
            }
        });
        createCallback('csLookY', function() {
            var v = game.variables.get('csLY');
            return v == null ? 0 : v;
        });
        createCallback('csMouseBack', function() {
            try { csLookWindow.mouseLock = false; } catch (e:Dynamic) {}
            csLookLocked = false;
            csLookDX = 0;
            csLookDY = 0;
            FlxG.mouse.visible = true;
        });
        // mouse wheel ticks since the last frame (up is positive)
        createCallback('csWheel', function() { return FlxG.mouse.wheel; });
        // positional sound: pan is -1 (left) .. 1 (right). The CS sounds are mono, so the engine can pan them.
        createCallback('csSound', function(path:String, vol:Float, pan:Float, pitch:Float) {
            try {
                var snd = FlxG.sound.play(Paths.sound(path), vol);
                if (snd != null) { snd.pan = pan; snd.pitch = pitch; }
            } catch (e:Dynamic) {}
        });
    ]])
    setProperty('skipCountdown', true)
end

-- ===== setup (after the engine objects exist) ===================================================================================
function onCreatePost()
    if not BSP then
        debugPrint('Counter-Strike: no converted map for the song "' .. tostring(_G.songPath) .. '" (maps/<song>/world.txt is missing)')
        makeLuaText('csNoMap', 'There is no converted map for this song.\nmaps/' .. tostring(_G.songPath) .. '/world.txt is missing.', 1000, 140, 300)
        setTextSize('csNoMap', 32)
        addLuaText('csNoMap')
        return
    end
    -- hide everything FNF; the game is drawn by the 3D view of maps/bsp_world.lua
    setProperty('camHUD.visible', false)
    setProperty('camGame.visible', false)
    setProperty('boyfriend.visible', false)
    setProperty('dad.visible', false)
    setProperty('gf.visible', false)
    runHaxeCode('game.camGame.target = null; game.camGame.followLerp = 0; FlxG.mouse.visible = false;')
    setProperty('camZooming', false)
    RP.init()                                               -- watching a replay, or recording this match?
    meSid = RP.replay and 'viewer' or (online and getPlayerSelfSID() or 'me')

    -- the 3D view (maps/bsp_world.lua)
    local ok, err, info = pcall(BSP.createView)
    V.shader = ok and err == ''
    V.viewError = not V.shader and tostring(err) or nil
    V.viewInfo = info
    makeLuaSprite('csWater', '', 0, 0)                      -- the tint under water
    makeGraphic('csWater', VIEW_W, VIEW_H, 'FFFFFF')
    setObjectCamera('csWater', 'other')
    setProperty('csWater.alpha', 0)
    addLuaSprite('csWater', true)
    makeLuaSprite('csShade', '', 0, 0)
    makeGraphic('csShade', VIEW_W, VIEW_H, 'FFFFFF')
    setObjectCamera('csShade', 'other')
    setProperty('csShade.alpha', 0)
    addLuaSprite('csShade', true)
    makeLuaSprite('csScope', 'cstrike/generated/fx/scope', 0, 0)
    setObjectCamera('csScope', 'other')
    setProperty('csScope.visible', false)
    addLuaSprite('csScope', true)
    createMuzzleFlash()

    for i = 1, MAX_TRACERS do tracers[i] = { active = false, x = 0, y = 0, z = 0, endX = 0, endY = 0, endZ = 0, life = 0 } end

    -- crosshair (CS green), drawn under the HUD
    for i = 1, 4 do mkRect('csX' .. i, -20, -20, 2, 2, '32FA32', 0.9) end

    -- radar (top left): a circle that scrolls and turns with you; a fixed picture when the big radar or its shader is missing
    MMS = BSP.radarScale
    V.radarD = 210                                      -- diameter on screen, pixels
    V.radarStill, V.radarMove = 850, 1500               -- map units from the middle to the rim standing still / running
    if BSP.radarHi and initLuaShader and initLuaShader('radar') then
        makeLuaSprite('csRadar', '', MM_X, MM_Y)
        makeGraphic('csRadar', V.radarD, V.radarD, 'FFFFFF')
        setObjectCamera('csRadar', 'other')
        addLuaSprite('csRadar', true)
        setSpriteShader('csRadar', 'radar')
        setShaderSampler2D('csRadar', 'radarTex', BSP.radarHi)
        setShaderFloatArray('csRadar', 'uA', { 0.5, 0.5, 0.1, 0.1 })
        setShaderFloatArray('csRadar', 'uB', { 1, 0, 0, 0 })
        V.radar = { zoom = 0, t = nil }
        mkCircle('csMMme', 5)                           -- you, in the middle
        tint('csMMme', 'FFFFFF')
        setProperty('csMMme.x', MM_X + V.radarD / 2 - 5)
        setProperty('csMMme.y', MM_Y + V.radarD / 2 - 5)
    else
        makeLuaSprite('csRadar', BSP.radarImage, MM_X, MM_Y)
        setObjectCamera('csRadar', 'other')
        addLuaSprite('csRadar', true)
    end
    for _, name in ipairs(BSP.mode == 'bomb' and { 'A', 'B' } or {}) do
        local sx, sy = BSP.siteGoal(name)
        mkText('csMMT' .. name, name, MM_X + sx * MMS - 10, MM_Y + sy * MMS - 8, 20, 14, 'FFD060', 'center')
    end

    -- players
    local humans = online and sortedSids() or {}
    local others = online and (#humans - 1) or 0
    local spawnDefaultBots = (not RP.replay) and ((not online) or (others <= 0 and isBotAuthority()))
    local myTeam = 1
    if online then
        myTeam = sideTeam(meSid)
    else
        runHaxeCode("game.variables.set('csBF', PlayState.playsAsBF());")
        if getVar('csBF') == false then myTeam = 0 end
    end
    me = createShip(meSid, online and shipName(meSid) or 'YOU', true, false, myTeam)
    resetLocalAmmo()
    giveKit(me)
    me.x, me.y, me.jumpZ, me.ang = BSP.spawn(myTeam, 1)    -- look around the map while waiting for the round
    me.alive = true
    V.nextAttack = weapons[me.weapon].deploy
    V.anim = { action = 'draw', elapsed = 0, weapon = me.weapon, sound = 1 }
    V.blindUntil, V.blindTotal = 0, 1
    if RP.replay then
        RP.begin()
    elseif spawnDefaultBots and BSP.hasNav then
        for team = 0, 1 do
            local have = (team == myTeam) and 1 or 0
            for _ = 1, BOTS_PER_TEAM - have do createBot(team) end
        end
    end

    -- HUD
    mkText('csScore', '', 0, 10, VIEW_W, 22, 'FFFFFF', 'center')
    mkText('csTimer', '', 0, VIEW_H - 62, VIEW_W, 34, HUD_COLOR, 'center')
    mkText('csBanner', '', 0, 200, VIEW_W, 32, 'FFFFFF', 'center')
    mkText('csPlayers', '', 340, 130, 600, 20, 'FFFFFF', 'left')
    mkText('csFeed', '', VIEW_W - 520, 16, 500, 17, 'FFFFFF', 'right')
    mkText('csMy', '', 28, VIEW_H - 62, 520, 34, HUD_COLOR, 'left')
    mkText('csAmmo', '', VIEW_W - 428, VIEW_H - 62, 400, 34, HUD_COLOR, 'right')
    mkText('csMoney', '', VIEW_W - 428, VIEW_H - 100, 400, 30, 'FFD060', 'right')
    mkRect('csSpecBG', VIEW_W / 2 - 230, VIEW_H - 150, 460, 78, '050A14', 0.78)
    mkText('csSpecName', '', VIEW_W / 2 - 210, VIEW_H - 143, 420, 18, 'FFFFFF', 'left')
    mkText('csSpecInfo', '', VIEW_W / 2 - 210, VIEW_H - 116, 420, 18, 'FFD060', 'left')
    mkText('csSpecHelp', '', VIEW_W / 2 - 210, VIEW_H - 90, 420, 14, 'DDDDDD', 'center')
    setProperty('csSpecBG.visible', false)
    mkRect('csWhite', 0, 0, VIEW_W, VIEW_H, 'FFFFFF', 0)
    setProperty('csWhite.visible', false)
    -- the buy menu, in the style of the CS 1.6 text menu: a translucent panel on the left, orange entries, grey when unaffordable
    mkRect('csBuyBG', BUY.x, BUY.y, BUY.w, BUY.bgH, '000000', 0.55)
    mkText('csBuyT', '', BUY.x + 14, BUY.y + 10, BUY.w - 28, 20, 'FFFFFF', 'left')
    mkText('csBuyM', '', BUY.x + 14, BUY.y + 10, BUY.w - 28, 20, 'FFD060', 'right')
    for i = 1, BUY.rows do
        mkText('csBuyL' .. i, '', BUY.x + 14, BUY.y + 42 + (i - 1) * BUY.rowH, BUY.w - 120, 18, BUY.on, 'left')
        mkText('csBuyP' .. i, '', BUY.x + BUY.w - 114, BUY.y + 42 + (i - 1) * BUY.rowH, 100, 18, BUY.on, 'right')
    end
    mkText('csBuyNote', '', 0, VIEW_H / 2 + 90, VIEW_W, 20, 'FF5A5A', 'center')
    mkText('csBuyZone', '', 28, VIEW_H - 100, 300, 16, '40E040', 'left')
    setProperty('csBuyBG.visible', false)
    mkText('csTarget', '', 0, VIEW_H / 2 + 60, VIEW_W, 16, 'FFFFFF', 'center')
    mkText('csHint', RP.hintText or 'WASD move  SPACE jump  CTRL crouch  SHIFT walk  B buy  R reload  E plant/defuse/use  1-4 or wheel: weapons  Q last  RMB scope/stab/fire-mode  Z scores  TAB chat',
        0, VIEW_H - 20, VIEW_W, 13, 'DDDDDD', 'center')
    mkRect('csBarBG', VIEW_W / 2 - 150, 520, 300, 14, '000000', 0.6)
    mkRect('csBar', VIEW_W / 2 - 150, 520, 1, 14, 'FFA000', 1)
    mkText('csBarT', '', 0, 496, VIEW_W, 18, 'FFFFFF', 'center')
    setProperty('csBarBG.visible', false)
    setProperty('csBar.visible', false)

    if not V.shader then
        setText('csBanner', '3D VIEW FAILED TO START - please send this message:\n' .. tostring(V.viewError))
    elseif online and others > 0 then
        setText('csBanner', 'WAITING FOR PLAYERS ON BOTH SIDES\n(BF side = Counter-Terrorists, Opponent side = Terrorists)')
    end
    sendState()
    broadcastBots()
end
