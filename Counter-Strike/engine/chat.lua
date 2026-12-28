-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- The in-game chat: make it exist (also offline), keep it above the game view, and catch our own /commands.
COMMANDS = 'help model noclip god pos kill restart bot_add bot_kick bot_stop bot_status endround lobby leave sv_cheats sky mouse lightmap exposure ambients bot_difficulty bot_info bot_chatter mp_maxrounds mp_winlimit mp_timelimit mp_roundtime mp_freezetime mp_startmoney mp_buytime mp_c4timer money give endmatch'
    -- the sandbox gamemode's own
    .. ' gamemode gm cvarlist sb_defaults echo impulse ammo armor helmet health sethealth heal respawn setpos tp savepos loadpos notarget'
    .. ' status cleanup bot_kill sv_gravity sv_friction sv_accelerate sv_airaccelerate sv_stopspeed sb_aircap sb_jump sv_maxspeed'
    .. ' sb_speed host_timescale mp_friendlyfire sv_infinite_ammo sb_money sb_buyanywhere sb_respawn mp_forcerespawn sb_armor'
    .. ' bot_dont_shoot bot_knives_only bot_pistols_only fov cl_showpos'
function setupChat()
    addHaxeLibrary('ChatBox', 'online.objects')
    addHaxeLibrary('SideUI', 'online.gui.sidebar')
    runHaxeCode([[
        try {
            var c = ChatBox.instance;
            if (c == null) {
                c = new ChatBox(game.camOther, 100);
                game.add(c);
                game.chatBox = c;
            }
            game.remove(c, true);
            game.add(c);
            c.cameras = [game.camOther];
            c.y -= ]] .. byInput(66, 104) .. [[;
            var input = c.typeText;
            var original = input.callback;
            input.callback = function(text, action) {
                if (action == 'enter' && text.charAt(0) == '/') {
                    var name = text.substr(1).split(' ')[0].toLowerCase();
                    if (']] .. COMMANDS .. [['.split(' ').indexOf(name) >= 0) {
                        game.variables.set('csCommand', text.substr(1));
                        input.text = '';
                        input.hasFocus = false;
                        c.nextFocused = false;
                        return;
                    }
                }
                original(text, action);
            };
            createCallback('csChatOpen', function() {
                var box = ChatBox.instance;
                return (box != null && box.focused) || (SideUI.instance != null && SideUI.instance.active);
            });
            createCallback('csSay', function(line:String, hue:Dynamic) {
                ChatBox.addMessage({content: line, hue: hue, date: null}, true);
            });
            game.variables.set('csChatStatus', 'ok');
        } catch (e:Dynamic) {
            game.variables.set('csChatStatus', Std.string(e));
        }
    ]])
    local status = getVar('csChatStatus')
    debugPrint('chat commands: ' .. tostring(status))
end

function say(line, hue)
    if type(_G.csSay) == 'function' then csSay(line, hue) else pushFeed(line) end
end

function runCommand(text)
    local words = {}
    for w in string.gmatch(text, '%S+') do table.insert(words, string.lower(w)) end
    local cmd, arg = words[1], words[2]
    local allowed = not online or CHEATS.on
    local function needCheats()
        if not allowed then say('Cheats are off. The host can type /sv_cheats 1') end
        return not allowed
    end
    if cmd == 'help' then
        say('BOTS  (host): /bot_add [count] [ct|t]  /bot_kick [ct|t|all]  /bot_stop [0|1]  /bot_status  /bot_difficulty 0-3  /bot_info  /bot_chatter normal|minimal|off  /bot_quota N (-1: off)  /bot_defer_to_human 0|1', 190)
        say('PLAYER: /noclip  /god  /kill  /pos  /restart  /sv_cheats 0|1  /money N  /give <weapon>', 205)
        say('MATCH  (host): /mp_maxrounds N  /mp_winlimit N  /mp_timelimit MIN  /mp_roundtime SEC  /mp_freezetime SEC  /mp_startmoney N  /mp_buytime SEC  /mp_c4timer SEC  /endmatch  (0 = no limit)', 42)
        say('GAMEMODE: /gamemode [id]   switch while playing (host): counter-strike, sandbox', 145)
        say('GRAPHICS: /lightmap 0|1  /exposure TEXTURE_GAIN LIGHTMAP_GAIN (default 1.00 1.75)', 145)
        say('PHONE (host): /mp_touchassist 0-2   phones may use: 0 nothing, 1 auto fire, 2 auto fire and aim assist', 145)
        if TOUCH then say('TOUCH: the SETUP button or /touch_edit moves the buttons and has the settings (/touch_sens, /touch_tilt ...)   /cl_lowdetail 0|1', 145) end
        if PAD.id then say('GAMEPAD: /pad_sens 0.2 - 5   how fast the stick turns you   /pad_invert 0|1', 145) end
        GM.call('help', say)
    elseif cmd == 'ambients' then
        if arg == 'retry' then
            say('retrying ' .. tostring(retryAmbientAudio()) .. ' failed ambient loop(s)')
            updateDirectionalAudio()
        end
        say(ambientAudioReport(), 145)
        local audioError = getVar('csAudioLastError')
        local audioStatus = getVar('csAudioLastStatus')
        if type(audioError) == 'string' and audioError ~= '' then
            say(audioError, 196)
        elseif type(audioStatus) == 'string' and audioStatus ~= '' then
            say(audioStatus, 145)
        end
    elseif cmd == 'sky' then
        if BSP then BSP.sky(arg == '1') say('sky polygons ' .. (arg == '1' and 'ON' or 'OFF')) end
    elseif cmd == 'mouse' then                              -- debugging: give the pointer back (arrow keys still turn)
        CHEATS.freeMouse = arg ~= '0' and not CHEATS.freeMouse
        if arg == '1' then CHEATS.freeMouse = true end
        runHaxeCode("game.variables.set('csFree', " .. (CHEATS.freeMouse and 'true' or 'false') .. "); FlxG.mouse.visible = " .. (CHEATS.freeMouse and 'true' or 'false') .. ";")
        say('mouse capture ' .. (CHEATS.freeMouse and 'OFF (pointer free)' or 'ON'))
    elseif cmd == 'lightmap' then                           -- debugging: the lightmap layer of the map (on by default)
        if BSP and BSP.lightmap then BSP.lightmap(arg ~= '0') say('lightmaps ' .. (arg ~= '0' and 'ON' or 'OFF')) end
    elseif cmd == 'exposure' then                          -- independently tune texture and lightmap gains
        local tex, light = tonumber(words[2]), tonumber(words[3])
        if not tex or not light or tex < 0 or tex > 4 or light < 0 or light > 4 then
            say('Usage: /exposure TEXTURE_GAIN LIGHTMAP_GAIN (each 0-4)')
            return
        end
        if BSP and BSP.exposure and BSP.exposure(tex, light) then
            say(string.format('exposure: texture %.2f, lightmap %.2f', tex, light))
        else
            say('This map has no lightmap material')
        end
    elseif cmd == 'pos' then
        say(string.format('position %d %d %d   facing %d', floor(me.x), floor(me.y), floor(me.jumpZ), floor(math.deg(me.ang))))
    elseif cmd == 'gamemode' or cmd == 'gm' then
        if not arg then
            say('gamemode: ' .. tostring(GM.cur and GM.cur.title or GM.id) .. ' (' .. tostring(GM.id) .. ')   available: ' .. table.concat(GM.builtin, ', ')
                .. '   (an addon can bring more: /gamemode <id>)')
            return
        end
        if online and authoritySid() ~= meSid then say('Only the host can change the gamemode') return end
        local ok, err = GM.switch(arg, true)
        if not ok then say(err) end
    elseif cmd == 'kill' then
        if me.alive then GM.call('suicide', me) end
    elseif cmd == 'sv_cheats' then
        if online and authoritySid() ~= meSid then say('Only the host can change sv_cheats') return end
        CHEATS.on = arg == '1'
        if not CHEATS.on then CHEATS.noclip, CHEATS.god = false, false end
        net('C|' .. (CHEATS.on and 1 or 0))
        say('sv_cheats ' .. (CHEATS.on and 1 or 0))
    elseif cmd == 'noclip' then
        if needCheats() then return end
        CHEATS.noclip = not CHEATS.noclip
        say('noclip ' .. (CHEATS.noclip and 'ON (SPACE up, CTRL down, SHIFT slow)' or 'OFF'))
    elseif cmd == 'god' then
        if needCheats() then return end
        CHEATS.god = not CHEATS.god
        say('godmode ' .. (CHEATS.god and 'ON' or 'OFF'))
    elseif cmd == 'lobby' or cmd == 'leave' then
        if not online then
            say('You are not in an online room')
            return
        end
        say('Leaving match...')
        if type(_G.arenaLeave) == 'function' then
            arenaLeave()
        end

    elseif GM.call('command', cmd, arg, words, { say = say, needCheats = needCheats }) then
        -- handled by the gamemode
    end
end

ENDING = false
-- BEGIN SILENT PLACEHOLDER MUSIC
-- Psych calls onSongStart immediately after PlayState.startSong() creates/starts
-- FlxG.sound.music. Muting this global channel silences a stale menu track when
-- the song's Inst asset is absent; weapon/UI sound effects use separate channels.
--
-- That stale track also has a length, and PlayState.update() ends the song for good the moment the song position passes
-- FlxG.sound.music.length (finishSong -> endCallback -> endSong). Online, endSong sends "playerEnded", and once everybody's
-- stale track has run out (a few minutes, and a different time for everyone) the room ends the match and returns to the lobby.
-- onComplete and looped do not stop that check, so two things are done:
--   1. the length of the music is made practically endless (FlxSound.get_length reads the private _length), and
--   2. PlayState.endCallback, which only finishSong ever calls, does nothing. The mod ends the match itself with endSong()
--      (hooks.endCheck / the replay), which does not go through it, and the server's "endSong" message does not either.
local KEEP_MUSIC_ENDLESS = [[
    var m = FlxG.sound.music;
    if (m != null) {
        m.volume = 0;
        m.looped = true;
        m.onComplete = null;
        try { Reflect.setField(m, '_length', 86400000.0 * 365); } catch (e:Dynamic) {}
    }
    game.endCallback = function() {};
]]
function onSongStart()
    runHaxeCode(KEEP_MUSIC_ENDLESS)
end
-- END SILENT PLACEHOLDER MUSIC

function keepMusicGoing(dt)
    timers.music = (timers.music or 0) + dt
    if timers.music < 5 then return end                      -- (each run parses a script in the host engine: no need for it every second)
    timers.music = 0
    if ENDING then return end
    runHaxeCode(KEEP_MUSIC_ENDLESS)
end

function updateChat()
    if not CHEATS.chatReady then
        CHEATS.chatReady = true                              -- done on the first frame, after our HUD exists
        setupChat()
    end
    local open = type(_G.csChatOpen) == 'function' and csChatOpen() == true
    if CHEATS.typing and not open then runHaxeCode("game.variables.remove('csLX'); game.variables.remove('csWait');") end
    CHEATS.typing = open
    local cmd = getVar('csCommand')
    if type(cmd) == 'string' and cmd ~= '' then
        setVar('csCommand', '')
        runCommand(cmd)
    end
end
