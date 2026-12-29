-- (engine/gamemode split) shared-state module: its top-level names are real globals, loaded by scripts/counter-strike.lua.
local atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI = atan2, sqrt, cos, sin, tan, atan, floor, ceil, max, min, abs, PI

-- ===== results screen ======================================================================================================
-- Psych Online's results screen shows score, misses, accuracy, max combo and the judgements, so we feed it with the match:
--   score        = your kills (an enemy; a teammate does not count)
--   judgements   = where your bullets landed:  Sick = head, Good = chest, Bad = stomach, Shit = legs
--   misses       = bullets that hit nothing (knives and grenades do not count; every shotgun pellet is a bullet)
--   accuracy     = worked out by Psych from those (head 100%, chest 67%, stomach 34%, legs and misses 0%, like Sick/Good/Bad/Shit)
--   max combo    = most bullets in a row that hit somebody
-- It is done the way the game itself does it for a note: the same fields, plus the same messages ("addHitJudge", "addMiss",
-- "addScore") that tell the other players in the room. (A global table, not a local: the script is out of local variables.)
ST = { hits = 0, shots = 0, wins = 0, kills = 0, counted = -1, dirty = false, nextSync = 0, prints = 0, combo = 0, maxCombo = 0,
    pend = { 0, 0, 0, 0 }, pendMiss = 0, pendScore = 0,
    zone = { head = 0, chest = 0, stomach = 0, legs = 0 }, index = { head = 1, chest = 2, stomach = 3, legs = 4 } }

-- Psych Online averages the accuracy of every match you play, and in a shooter that figure says very little: off by default, every
-- bullet counts as a perfect hit (100 %) so a match cannot pull the average down. /cl_track_accuracy 1 brings back the real numbers.
cvar('cl_track_accuracy', 0, { own = true, help = '1 = the results screen counts where your bullets landed (accuracy), 0 = always 100 %' })
GM.on('help', function(say) say('RESULTS: /cl_track_accuracy 0|1  (0: accuracy always 100 %, so it cannot ruin your average)', 42) end)

-- one of my bullets was fired; zoneName is where it hit a player (nil = it hit nothing)
function ST.bullet(zoneName)
    if RP.replay then return end
    if CV.cl_track_accuracy == 0 then zoneName = 'head' end          -- accuracy is not counted: a perfect hit
    if zoneName == 'arms' then zoneName = 'chest' end                  -- (an arm counts as the body in the judgements)
    ST.shots = ST.shots + 1
    local i = zoneName and ST.index[zoneName]
    if i then
        ST.hits = ST.hits + 1
        ST.zone[zoneName] = ST.zone[zoneName] + 1
        ST.pend[i] = ST.pend[i] + 1
        ST.combo = ST.combo + 1
        if ST.combo > ST.maxCombo then ST.maxCombo = ST.combo end
    else
        ST.pendMiss = ST.pendMiss + 1
        ST.combo = 0
    end
    ST.dirty = true
end

-- I killed somebody (called wherever my kill count goes up)
function ST.kill(victim)
    if RP.replay or not me then return end
    if victim and victim.team == me.team then return end     -- friendly fire is not a point
    ST.kills = ST.kills + 1
    ST.pendScore = ST.pendScore + 1
    ST.dirty = true
    ST.flush()
end

-- a round ended (every client sees this exactly once per round)
function ST.round(round, winner)
    if RP.replay then return end
    if ST.counted == round then return end
    ST.counted = round
    if me and winner == me.team then ST.wins = ST.wins + 1 end
    ST.flush(true)
end

-- hand what happened since the last time to PlayState and to the room
function ST.flush(force)
    if RP.replay then return end
    if not ST.dirty then return end
    if not force and clock < ST.nextSync then return end
    local p = ST.pend
    local code = string.format([[
        var ps = PlayState.instance;
        var errs = [];
        var GC = Type.resolveClass('online.GameClient');
        var send = function(kind:String, msg:Dynamic) {
            if (GC != null) Reflect.callMethod(GC, Reflect.field(GC, 'send'), [kind, msg]);
        };
        var add = function(field:String, v:Float) {
            try { Reflect.setProperty(ps, field, Reflect.getProperty(ps, field) + v); } catch (e:Dynamic) { errs.push(field); }
        };
        try {
            var names = ['sick', 'good', 'bad', 'shit'];
            var fields = ['songSicks', 'songGoods', 'songBads', 'songShits'];
            var n = [%d, %d, %d, %d];
            for (i in 0...4) {
                var c = n[i];
                if (c <= 0) continue;
                var r = ps.ratingsData[i];
                r.hits += c;
                add('totalNotesHit', c * r.ratingMod);
                add('totalPlayed', c);
                add('songHits', c);
                add(fields[i], c);
                for (k in 0...c) send('addHitJudge', names[i]);
            }
            var miss = %d;
            if (miss > 0) {
                add('songMisses', miss);
                add('totalPlayed', miss);
                for (k in 0...miss) send('addMiss', null);
            }
            var dScore = %d;
            if (dScore != 0) {
                add('songScore', dScore);
                send('addScore', dScore);
            }
            try { ps.combo = %d; ps.combo = %d; } catch (e:Dynamic) { errs.push('combo'); }   // the first one raises the max combo
            ps.updateScoreSelf(miss > 0);
        } catch (e:Dynamic) { errs.push('' + e); }
        return errs.length == 0 ? 'ok' : 'failed: ' + errs.join(', ');
    ]], p[1], p[2], p[3], p[4], ST.pendMiss, ST.pendScore, ST.maxCombo, ST.combo)
    local r = runHaxeCode(code)
    if r ~= 'ok' and ST.prints < 4 then ST.prints = ST.prints + 1 debugPrint('results stats: ' .. tostring(r)) end
    ST.pend, ST.pendMiss, ST.pendScore = { 0, 0, 0, 0 }, 0, 0
    ST.dirty, ST.nextSync = false, clock + 1
end

-- the song is about to end for real. Psych only saves the high score and the points when finishSong() ended it, and a script that
-- calls endSong() skips that (this is why scores were not saved), so mark it as finished.
function ST.finish()
    if RP.replay then return end
    local ok, err = pcall(RP.save)                           -- the replay goes into Psych's replay file before it is written
    if not ok then debugPrint('replay: could not save: ' .. tostring(err)) end
    if CV.cl_track_accuracy == 0 and ST.hits == 0 then ST.bullet('head') end      -- (no shot fired at all: 0 of 0 would be 0 %, not 100 %)
    ST.dirty = true
    ST.flush(true)
    local r = runHaxeCode([[
        try { Reflect.setProperty(PlayState.instance, 'finishingSong', true); return 'ok'; } catch (e:Dynamic) { return 'failed: ' + e; }
    ]])
    if r ~= 'ok' then debugPrint('results stats: could not mark the song as finished: ' .. tostring(r)) end
end
