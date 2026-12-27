addHaxeLibrary("IntMap", "haxe.ds") addHaxeLibrary("StringMap", "haxe.ds")
-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

function onCreate()
    GM.boot()                                               -- pick the gamemode (the map can ask for one) and load it
    loadMap()
    if not BSP then return end                              -- no map: onCreatePost says so
    addHaxeLibrary('FlxSpriteUtil', 'flixel.util')
    addHaxeLibrary('FlxTextFormat', 'flixel.text')           -- the coloured names in the kill feed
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
                var it = GameClient.room.state.players.keyValueIterator();      // (not "for (k => v in ...)": the older script engines can't parse that)
                while (it.hasNext()) {
                    var player = it.next().value;
                    playerCount++;
                    if (player == null || !player.hasLoaded) return false;
                }
                return playerCount > 0;
            });
            createCallback('arenaLeave', function() {
                GameClient.leaveRoom();
            });
            // Return players who have not finished loading, with their live ping.
            createCallback('arenaWaitingPlayers', function() {
                if (!GameClient.isConnected() || GameClient.room == null || GameClient.room.state == null) return "";
                var rows:Array<String> = [];
                var terrorists = 0;
                var counterTerrorists = 0;
                var it = GameClient.room.state.players.keyValueIterator();
                while (it.hasNext()) {
                    var kv = it.next();
                    var sid = kv.key;
                    var player = kv.value;
                    if (player == null) continue;
                    if (player.bfSide) counterTerrorists++; else terrorists++;
                    if (player.hasLoaded) continue;
                    var name = player.name == null || player.name == "" ? sid : player.name;
                    var ping = player.ping == null ? 0 : Std.int(player.ping);
                    var pingText = ping > 0 ? Std.string(ping) + " ms" : "-- ms";
                    rows.push((player.bfSide ? "CT" : "T") + "  " + name + "  LOADING  " + pingText);
                }
                if (rows.length == 0 && terrorists == 0) rows.push("WAITING FOR TERRORISTS");
                if (rows.length == 0 && counterTerrorists == 0) rows.push("WAITING FOR COUNTER-TERRORISTS");
                return rows.join("\n");
            });
            createCallback('arenaPings', function() {        // "sid=ms;sid=ms", for the scoreboard
                if (!GameClient.isConnected() || GameClient.room == null || GameClient.room.state == null) return "";
                var list:Array<String> = [];
                var it = GameClient.room.state.players.keyValueIterator();
                while (it.hasNext()) {
                    var kv = it.next();
                    var player = kv.value;
                    if (player != null && player.ping != null) list.push(kv.key + "=" + Std.int(player.ping));
                }
                return list.join(";");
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
        var csLookMove = function(dx:Float, dy:Float) {
            if (game.variables.get('csFree') != true) {
                csLookDX += dx;
                csLookDY += dy;
            }
        };
        csLookWindow.onMouseMoveRelative.add(csLookMove);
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
            try { csLookWindow.mouseLock = false; csLookWindow.onMouseMoveRelative.remove(csLookMove); } catch (e:Dynamic) {}
            csLookLocked = false;
            csLookDX = 0;
            csLookDY = 0;
            FlxG.mouse.visible = true;
        });
        // mouse wheel ticks since the last frame (up is positive)
        createCallback('csWheel', function() { return FlxG.mouse.wheel; });
    ]])
    runHaxeCode([[
        var csDirectionalSounds:Array<Dynamic> = [];
        var csDirectionalById = new IntMap();        // (not "new Map()": these scripts do not know Map, and the whole block would be skipped without a word)
        var csRememberDirectionalSound = function(id:Int, snd:Dynamic, loop:Bool):Void {
            for (old in csDirectionalSounds.copy()) if (old.sound == snd) {
                csDirectionalSounds.remove(old);
                csDirectionalById.remove(old.id);
            }
            var record:Dynamic = { id: id, sound: snd, loop: loop };
            csDirectionalSounds.push(record);
            csDirectionalById.set(id, record);
        };
        createCallback('csSound', function(id:Int, path:String, vol:Float, pan:Float, pitch:Float) {
            try {
                var snd = FlxG.sound.play(game.variables.get('csRaw').sound(path), vol);
                if (snd != null) {
                    snd.pan = pan;
                    snd.pitch = pitch;
                    csRememberDirectionalSound(id, snd, false);
                    var route = game.variables.get('csRoute');       // the room's echo (engine/reverb.lua)
                    if (route != null) route(snd);
                }
            } catch (e:Dynamic) {}
        });
        game.variables.set('csAudioLastStatus', 'no ambient loop has been attempted');
        game.variables.set('csAudioLastError', '');
        createCallback('csLoop', function(id:Int, path:String, vol:Float, pan:Float, pitch:Float, from:Float) {
            try {
                var asset = game.variables.get('csRaw').sound(path);
                if (asset == null) {
                    game.variables.set('csAudioLastError', 'csLoop: Paths.sound returned null for ' + path);
                    game.variables.set('csAudioLastStatus', 'FAILED');
                    return false;
                }
                var snd = FlxG.sound.play(asset, vol, true);
                if (snd == null) {
                    game.variables.set('csAudioLastError', 'csLoop: FlxG.sound.play returned null for ' + path);
                    game.variables.set('csAudioLastStatus', 'FAILED');
                    return false;
                }
                snd.autoDestroy = false;
                snd.loopTime = from;                             // (a .wav with an intro: it is played once)
                snd.pan = pan;
                snd.pitch = pitch;
                csRememberDirectionalSound(id, snd, true);
                game.variables.set('csAudioLastError', '');
                game.variables.set('csAudioLastStatus', 'started ' + path + ' (volume ' + Std.string(vol) + ')');
                return true;
            } catch (e:Dynamic) {
                game.variables.set('csAudioLastError', 'csLoop exception for ' + path + ': ' + Std.string(e));
                game.variables.set('csAudioLastStatus', 'FAILED');
                return false;
            }
        });
        createCallback('csSoundStop', function(id:Int) {
            var record = csDirectionalById.get(id);
            if (record == null) return;
            csDirectionalById.remove(id);
            csDirectionalSounds.remove(record);
            try { record.sound.stop(); } catch (e:Dynamic) {}
        });
        createCallback('csLoopStop', function(id:Int) {
            var record = csDirectionalById.get(id);
            if (record != null && record.loop == true) {
                try { if (record.sound != null) record.sound.stop(); } catch (e:Dynamic) {}
                csDirectionalById.remove(id);
                csDirectionalSounds.remove(record);
            }
        });
        createCallback('csLoopStopAll', function() {
            for (record in csDirectionalSounds.copy()) if (record.loop == true) {
                try { if (record.sound != null) record.sound.stop(); } catch (e:Dynamic) {}
                csDirectionalById.remove(record.id);
                csDirectionalSounds.remove(record);
            }
        });
        // "id,volume,pan;..." for the voices that changed; answers ",id,id," of the ones that still play
        createCallback('csSoundFrame', function(updates:String) {
            if (updates.length > 0) for (entry in updates.split(";")) {
                var fields = entry.split(",");
                var record = csDirectionalById.get(Std.parseInt(fields[0]));
                if (record == null) continue;
                record.sound.volume = Std.parseFloat(fields[1]);
                record.sound.pan = Std.parseFloat(fields[2]);
            }
            var alive = ",";
            for (record in csDirectionalSounds.copy()) {
                if (record.sound != null && record.sound.playing) alive += record.id + ",";
                else {
                    csDirectionalById.remove(record.id);
                    csDirectionalSounds.remove(record);
                }
            }
            return alive;
        });
    ]])
    setProperty('skipCountdown', true)
end

-- Keep CS HUD anchors aligned to the expanded camOther viewport. The text
-- helper above makes FlxText use the same camera scroll coordinates as sprites.
CS_SCREEN_W, CS_SCREEN_H = VIEW_W, VIEW_H
local RADAR_BASE_X, RADAR_BASE_Y
CS_SCREEN_ORIGIN_X, CS_SCREEN_ORIGIN_Y = 0, 0
function positionCounterStrikeBanner()
    if not MADE or not MADE.csBanner then return end
    local x = (CS_SCREEN_W - VIEW_W) / 2 + CS_SCREEN_ORIGIN_X
    local y = (game and game.phase == PH_MATCH) and (CS_SCREEN_H - 135) or 200
    setProperty('csBanner.x', x)
    setProperty('csBanner.y', y + CS_SCREEN_ORIGIN_Y)
end

function onCounterStrikeResize(width, height, viewOriginX, viewOriginY)
    propCacheClear()                                        -- the host moved and scaled things itself: nothing cached is safe now
    CS_SCREEN_W = tonumber(width) or VIEW_W
    CS_SCREEN_H = tonumber(height) or VIEW_H

    -- The expanded viewport can start before the original 16:9 canvas.
    -- Convert viewport-relative HUD positions into camOther world coordinates.
    local originX = tonumber(viewOriginX) or 0
    local originY = tonumber(viewOriginY) or 0
    CS_SCREEN_ORIGIN_X, CS_SCREEN_ORIGIN_Y = originX, originY

    -- Keep the radar pinned to the expanded viewport's top-left, not the
    -- original 1280x720 play area. Remember the unshifted margin so repeated
    -- resize events never accumulate offsets.
    if RADAR_BASE_X == nil then
        RADAR_BASE_X, RADAR_BASE_Y = MM_X, MM_Y
    end
    MM_X = RADAR_BASE_X + originX
    MM_Y = RADAR_BASE_Y + originY
    setProperty('csRadar.x', MM_X)
    setProperty('csRadar.y', MM_Y)
    if V and V.radar then
        setProperty('csMMme.x', MM_X + V.radarD / 2 - 5)
        setProperty('csMMme.y', MM_Y + V.radarD / 2 - 5)
    end

    local centerX = (CS_SCREEN_W - VIEW_W) / 2
    local centerY = CS_SCREEN_H / 2
    local function move(tag, x, y)
        if MADE and MADE[tag] then
            setProperty(tag .. '.x', x + originX)
            setProperty(tag .. '.y', y + originY)
        end
    end

    -- Centered fields retain their original logical width.
    move('csScore', centerX, 10)
    positionCounterStrikeBanner()
    move('csTarget', centerX, centerY + 60)
    move('csHint', centerX, CS_SCREEN_H - 20)
    move('csBuyNote', centerX, centerY + 90)
    move('csBarT', centerX, CS_SCREEN_H - 224)

    -- Right-anchored fields keep their existing right-side inset.
    move('csFeed', CS_SCREEN_W - 520, 16)
    move('sbInfo', CS_SCREEN_W - 360, 10)

    -- Spectator panel and progress bar remain centred and bottom-anchored.
    move('csSpecBG', CS_SCREEN_W / 2 - 230, CS_SCREEN_H - 174)
    move('csSpecName', CS_SCREEN_W / 2 - 210, CS_SCREEN_H - 167)
    move('csSpecInfo', CS_SCREEN_W / 2 - 210, CS_SCREEN_H - 140)
    move('csSpecHelp', CS_SCREEN_W / 2 - 210, CS_SCREEN_H - 114)
    move('csBarBG', CS_SCREEN_W / 2 - 150, CS_SCREEN_H - 200)
    move('csBar', CS_SCREEN_W / 2 - 150, CS_SCREEN_H - 200)
    if TOUCH then touchLayout() end
    GM.call('resize')
end
-- ===== setup (after the engine objects exist) ===================================================================================
function onCreatePost()
    if not BSP then
        local map = tostring(_G.songPath)
        local why = not RAW.on and 'The game files are missing.\nPut the cstrike and valve folders of Counter-Strike 1.6 in ' .. RAW.dir
            or RAW.find('maps/' .. map .. '.bsp') and 'cstrike/maps/' .. map .. '.bsp could not be read.' or 'There is no cstrike/maps/' .. map .. '.bsp'
        debugPrint(why)
        makeLuaText('csNoMap', why, 1000, 140, 300)
        setTextSize('csNoMap', 32)
        addLuaText('csNoMap')
        return
    end
    -- hide everything FNF; the game is drawn by the 3D view of engine/bsp_world.lua
    setProperty('camHUD.visible', false)
    setProperty('camGame.visible', false)
    setProperty('boyfriend.visible', false)
    setProperty('dad.visible', false)
    setProperty('gf.visible', false)
    runHaxeCode('game.camGame.target = null; game.camGame.followLerp = 0; FlxG.mouse.visible = false;')
    -- Keep camOther expanded to the physical display whenever Flixel reports a window resize.
    -- gameResized fires after FlxG's scale mode and camera sizes have been recalculated.
    runHaxeCode([==[
        // Remove a stale listener first (for example after a script reload).
        var csOldOverlayResizeHandler = game.variables.get('csOverlayResizeHandler');
        if (csOldOverlayResizeHandler != null)
            FlxG.signals.gameResized.remove(csOldOverlayResizeHandler);
        game.variables.set('csHudReady', false);

        // The overlay graphics are created just below at the initial dimensions. Keep those as
        // the scale baseline so later resize events do not generate new BitmapData every time.
        var csOverlayBaseW = 0;
        var csOverlayBaseH = 0;
        var csOverlayResizeHandler = function(w:Int, h:Int):Void {
            var csScaleX = FlxG.scaleMode.scale.x;
            var csScaleY = FlxG.scaleMode.scale.y;
            if (csScaleX <= 0) csScaleX = 1;
            if (csScaleY <= 0) csScaleY = 1;

            var csViewW = Std.int(Math.ceil(w / csScaleX));
            var csViewH = Std.int(Math.ceil(h / csScaleY));
            if (csViewW <= 0 || csViewH <= 0) return;

            var csOffsetX = FlxG.scaleMode.offset.x / csScaleX;
            var csOffsetY = FlxG.scaleMode.offset.y / csScaleY;
            var csOverlayX = -csOffsetX;
            var csOverlayY = -csOffsetY;

            // FlxGroup3D resizes its View3D, but the shared Stage3DProxy backbuffer
            // is not resized by Away3D when shareContext is enabled.
            var csW3 = game.variables.get('w3');
            if (csW3 != null && csW3.view != null && csW3.view.stage3DProxy != null) {
                csW3.view.width = w;
                csW3.view.height = h;
                csW3.view.stage3DProxy.width = Std.int(csW3.view.width);
                csW3.view.stage3DProxy.height = Std.int(csW3.view.height);
            }

            game.camOther.setSize(csViewW, csViewH);
            game.camOther.setPosition(csOverlayX, csOverlayY);
            game.camOther.scroll.set(csOverlayX, csOverlayY);

            if (csOverlayBaseW <= 0 || csOverlayBaseH <= 0) {
                csOverlayBaseW = csViewW;
                csOverlayBaseH = csViewH;
            }
            var csOverlayScaleX = csViewW / csOverlayBaseW;
            var csOverlayScaleY = csViewH / csOverlayBaseH;

            // Scale the plain-color overlays instead of recreating their bitmaps on each resize.
            var csWaterSprite = game.modchartSprites.get('csWater');
            if (csWaterSprite != null) {
                csWaterSprite.scale.set(csOverlayScaleX, csOverlayScaleY);
                csWaterSprite.updateHitbox();
                csWaterSprite.setPosition(csOverlayX, csOverlayY);
            }
            var csShadeSprite = game.modchartSprites.get('csShade');
            if (csShadeSprite != null) {
                csShadeSprite.scale.set(csOverlayScaleX, csOverlayScaleY);
                csShadeSprite.updateHitbox();
                csShadeSprite.setPosition(csOverlayX, csOverlayY);
            }
            var csWhiteSprite = game.modchartSprites.get('csWhite');
            if (csWhiteSprite != null) {
                csWhiteSprite.scale.set(csOverlayScaleX, csOverlayScaleY);
                csWhiteSprite.updateHitbox();
                csWhiteSprite.setPosition(csOverlayX, csOverlayY);
            }
            var csScopeSprite = game.modchartSprites.get('csScope');
            if (csScopeSprite != null) {
                // The circle is as tall as the screen, in the middle of it (rounded so the bars meet it on whole pixels).
                csScopeSprite.scale.set(csViewH / csScopeSprite.frameHeight, csViewH / csScopeSprite.frameHeight);
                csScopeSprite.updateHitbox();
                var csSX = Math.round(csOverlayX + (csViewW - csScopeSprite.width) * 0.5);
                var csSY = Math.round(csOverlayY + (csViewH - csScopeSprite.height) * 0.5);
                var csSW = csScopeSprite.width;
                var csSH = csScopeSprite.height;
                csScopeSprite.setPosition(csSX, csSY);

                // Stretch a 1x1 black sprite to the rectangle (bx, by, bw, bh).
                var csPlaceBar = function(name:String, bx:Float, by:Float, bw:Float, bh:Float):Void {
                    var bar = game.modchartSprites.get(name);
                    if (bar == null) return;
                    bar.scale.set(Math.max(bw, 0), Math.max(bh, 0));
                    bar.updateHitbox();
                    bar.setPosition(bx, by);
                };

                var csLeft = csOverlayX - 1;
                var csTop = csOverlayY - 1;
                var csRight = csOverlayX + csViewW + 1;
                var csBottom = csOverlayY + csViewH + 1;

                // Bars overlap the scope image by 1px so there are no hairline seams.
                // Top/bottom span the full width; left/right only span the scope's height.
                csPlaceBar('csScopeBarT', csLeft, csTop, csRight - csLeft, (csSY + 1) - csTop);
                csPlaceBar('csScopeBarB', csLeft, csSY + csSH - 1, csRight - csLeft, csBottom - (csSY + csSH - 1));
                csPlaceBar('csScopeBarL', csLeft, csSY, (csSX + 1) - csLeft, csSH);
                csPlaceBar('csScopeBarR', csSX + csSW - 1, csSY, csRight - (csSX + csSW - 1), csSH);
            }

            game.variables.set('csOverlayW', csViewW);
            game.variables.set('csOverlayH', csViewH);
            game.variables.set('csOverlayX', csOverlayX);
            game.variables.set('csOverlayY', csOverlayY);
            if (game.variables.get('csHudReady') == true)
                game.callOnLuas('onCounterStrikeResize', [csViewW, csViewH, csOverlayX, csOverlayY], true);
        };

        game.variables.set('csOverlayResizeHandler', csOverlayResizeHandler);
        FlxG.signals.gameResized.add(csOverlayResizeHandler);
        // Run once immediately; the actual overlay sprites are made after this Haxe block.
        csOverlayResizeHandler(FlxG.stage.stageWidth, FlxG.stage.stageHeight);
    ]==])
    local OVERLAY_W = tonumber(getVar('csOverlayW')) or VIEW_W
    local OVERLAY_H = tonumber(getVar('csOverlayH')) or VIEW_H
    local OVERLAY_X = tonumber(getVar('csOverlayX')) or 0
    local OVERLAY_Y = tonumber(getVar('csOverlayY')) or 0
    debugPrint('Counter-Strike overlay viewport: ' .. OVERLAY_W .. 'x' .. OVERLAY_H .. ' (live resize enabled)')
    setProperty('camZooming', false)
    RP.init()                                               -- watching a replay, or recording this match?
    meSid = RP.replay and 'viewer' or (online and getPlayerSelfSID() or 'me')

    -- the 3D view (engine/bsp_world.lua)
    local ok, err, info = pcall(BSP.createView)
    RV.start()
    if AMB then AMB.start() end
    V.shader = ok and err == ''
    V.viewError = not V.shader and tostring(err) or nil
    V.viewInfo = info
    -- The resize callback ran before the 3D view existed; synchronize it now.
    runHaxeCode([==[
        var csResize = game.variables.get('csOverlayResizeHandler');
        if (csResize != null) csResize(FlxG.stage.stageWidth, FlxG.stage.stageHeight);
    ]==])
    makeLuaSprite('csWater', '', OVERLAY_X, OVERLAY_Y)      -- the tint under water; cover the full display
    makeGraphic('csWater', OVERLAY_W, OVERLAY_H, 'FFFFFF')
    setObjectCamera('csWater', 'other')
    setProperty('csWater.alpha', 0)
    addLuaSprite('csWater', true)
    makeLuaSprite('csShade', '', OVERLAY_X, OVERLAY_Y)
    makeGraphic('csShade', OVERLAY_W, OVERLAY_H, 'FFFFFF')
    setObjectCamera('csShade', 'other')
    setProperty('csShade.alpha', 0)
    addLuaSprite('csShade', true)
    -- Black beyond the original 16:9 scope artwork fills the wider/taller display.
    -- Four 1x1 black bars that get stretched around the centered scope image (see the resize handler).
    -- They must NOT cover the scope's lens, so there is no single full-screen black rectangle.
    for _, csBar in ipairs({'csScopeBarT', 'csScopeBarB', 'csScopeBarL', 'csScopeBarR'}) do
        makeLuaSprite(csBar, '', OVERLAY_X, OVERLAY_Y)
        makeGraphic(csBar, 1, 1, '000000')
        setObjectCamera(csBar, 'other')
        setProperty(csBar .. '.visible', false)
        addLuaSprite(csBar, true)
    end
    RAW.share('cstrike/generated/fx/scope')
    makeLuaSprite('csScope', 'cstrike/generated/fx/scope', 0, 0)
    -- Lay the bars out now that the scope image size is known.
    runHaxeCode([==[
        var csLayoutHandler = game.variables.get('csOverlayResizeHandler');
        if (csLayoutHandler != null) csLayoutHandler(FlxG.stage.stageWidth, FlxG.stage.stageHeight);
    ]==])
    setObjectCamera('csScope', 'other')
    setProperty('csScope.visible', false)
    addLuaSprite('csScope', true)
    createMuzzleFlash()

    for i = 1, MAX_TRACERS do tracers[i] = { active = false, x = 0, y = 0, z = 0, endX = 0, endY = 0, endZ = 0, life = 0 } end

    -- crosshair (CS green), drawn under the HUD
    for i = 1, 4 do mkRect('csX' .. i, -20, -20, 2, 2, 'FFFFFF') end
    paintCrosshair()

    -- radar (top left): a circle that scrolls and turns with you; a fixed picture when the big radar or its shader is missing
    MMS = BSP.radarScale
    V.radarD = 210                                      -- diameter on screen, pixels
    V.radarStill, V.radarMove = 850, 1500               -- map units from the middle to the rim standing still / running
    if initLuaShader and initLuaShader('radar') then
        makeLuaSprite('csRadar', '', MM_X, MM_Y)
        makeGraphic('csRadar', V.radarD, V.radarD, 'FFFFFF')
        setObjectCamera('csRadar', 'other')
        addLuaSprite('csRadar', true)
        setSpriteShader('csRadar', 'radar')
        RAW.share(BSP.radarHi)
        setShaderSampler2D('csRadar', 'radarTex', BSP.radarHi)
        setShaderFloatArray('csRadar', 'uA', { 0.5, 0.5, 0.1, 0.1 })
        setShaderFloatArray('csRadar', 'uB', { 1, 0, 0, 0 })
        V.radar = { zoom = 0, t = nil }
        mkCircle('csMMme', 5)                           -- you, in the middle
        tint('csMMme', 'FFFFFF')
        setProperty('csMMme.x', MM_X + V.radarD / 2 - 5)
        setProperty('csMMme.y', MM_Y + V.radarD / 2 - 5)
    else
        RAW.share(BSP.radarImage)
        makeLuaSprite('csRadar', BSP.radarImage, MM_X, MM_Y)
        setObjectCamera('csRadar', 'other')
        addLuaSprite('csRadar', true)
    end
    GM.call('createRadar')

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
    GM.call('kit', me)
    me.x, me.y, me.jumpZ, me.ang = BSP.spawn(myTeam, 1)    -- look around the map while waiting for the round
    me.alive = true
    V.nextAttack = weapons[me.weapon].deploy
    V.anim = { action = 'draw', elapsed = 0, weapon = me.weapon, sound = 1 }
    V.blindUntil, V.whiteUntil = 0, 0
    if RP.replay then
        RP.begin()
    elseif spawnDefaultBots then
        GM.call('spawnBots', myTeam)
    end

    touchInit()                                             -- on a phone: touch controls (engine/touch.lua)

    -- HUD
    mkText('csFeed', '', VIEW_W - 520, 16, 500, 17, 'FFFFFF', 'right')
    mkRect('csSpecBG', VIEW_W / 2 - 230, VIEW_H - 174, 460, 78, '050A14', 0.78)
    mkRect('csSpecTop', 0, 0, 4, 4, '050A14', 0.78)
    setProperty('csSpecTop.visible', false)
    mkText('csSpecName', '', VIEW_W / 2 - 210, VIEW_H - 167, 420, 18, 'FFFFFF', 'left')
    mkText('csSpecInfo', '', VIEW_W / 2 - 210, VIEW_H - 140, 420, 18, 'FFD060', 'left')
    mkText('csSpecHelp', '', VIEW_W / 2 - 210, VIEW_H - 114, 420, 14, 'DDDDDD', 'center')
    setProperty('csSpecBG.visible', false)
    mkRect('csWhite', OVERLAY_X, OVERLAY_Y, OVERLAY_W, OVERLAY_H, 'FFFFFF', 0)
    setProperty('csWhite.visible', false)
    mkText('csTarget', '', 0, VIEW_H / 2 + 60, VIEW_W, 16, 'FFFFFF', 'center')
    mkText('csHint', RP.hintText or 'CTRL crouch  SHIFT walk  B buy  F1 F2 autobuy/rebuy  , . ammo  R reload  E use  1-4 Q weapons  RMB scope/mode  F light  N night vision  X C V radio  Z scores',
        0, VIEW_H - 20, VIEW_W, 13, 'DDDDDD', 'center')
    GM.call('createHud')
    if TOUCH then touchHud() end
    if not V.shader then
        setText('csBanner', '3D VIEW FAILED TO START - please send this message:\n' .. tostring(V.viewError))
    elseif online and others > 0 then
        setText('csBanner', 'WAITING FOR PLAYERS ON BOTH SIDES\n(BF side = Counter-Terrorists, Opponent side = Terrorists)')
    end
    sendState()
    broadcastBots()
    onCounterStrikeResize(
        tonumber(getVar('csOverlayW')) or VIEW_W,
        tonumber(getVar('csOverlayH')) or VIEW_H,
        tonumber(getVar('csOverlayX')) or 0,
        tonumber(getVar('csOverlayY')) or 0
    )
    if V.shader then BSP.preload() end
    if RAW.on then RAW.finish() end                         -- (engine/raw.lua: a file that is still needed later opens again)
    runHaxeCode("game.variables.set('csHudReady', true);")
end
