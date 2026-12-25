#!/usr/bin/env python3
"""Builds the achievement files of the Counter-Strike mod from ONE catalog (the CATALOG below):

    Counter-Strike/data/achievements.json        what Psych Online loads (name, description, save id, maxScore)
    Counter-Strike/images/achievements/<id>.png  150x150 icons (original placeholders; see the README for the official ones)
    Counter-Strike/ACHIEVEMENTS.md               what is implemented, what is TODO and why, and what could not be verified

Run it from anywhere:   python3 dev-tools/make_achievements.py
Icons that already exist are kept, so you can drop Valve's own pictures into images/achievements/ and re-run safely
(use --force-icons to redraw the placeholders).

The Lua side is gamemodes/counter-strike/achievements.lua. It refers to the ids below; "max" is the counter an
achievement unlocks at (addAchievementScore), without one it is unlocked with unlockAchievement.
"""
import json, os, sys, hashlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
MOD = os.path.join(ROOT, 'Counter-Strike')

A = []          # the catalog: dicts with id, name, desc, group, max, glyph, status, why, verified


def add(id, name, desc, group, glyph, max=None, todo=None, verified=True):
    A.append(dict(id=id, name=name, desc=desc, group=group, glyph=glyph, max=max, todo=todo, verified=verified))


# ---- rounds ----------------------------------------------------------------------------------------------------------
add('newb_world_order', 'Newb World Order', 'Win 10 rounds', 'Rounds', 'trophy', max=10)
add('piece_initiative', 'Piece Initiative', 'Win 5 Pistol Rounds', 'Rounds', 'pistol', max=5)
add('pistol_rounds_25', 'Win 25 Pistol Rounds', 'Win 25 Pistol Rounds', 'Rounds', 'pistol', max=25, verified=False)
add('piece_treaty', 'Piece Treaty', 'Win 250 Pistol Rounds', 'Rounds', 'pistol', max=250)
add('rounds_200', 'Win 200 rounds', 'Win 200 rounds', 'Rounds', 'trophy', max=200, verified=False)
add('rounds_5000', 'Win 5000 rounds', 'Win 5000 rounds', 'Rounds', 'trophy', max=5000, verified=False)
add('the_frugal_beret', 'The Frugal Beret', 'Win 10 rounds without dying and not spending any cash', 'Rounds', 'dollar', max=10)
add('blitzkrieg', 'Blitzkrieg', 'Win a round in less than 30 seconds (against at least 5 enemy players)', 'Rounds', 'bolt')
add('cold_war', 'Cold War', 'Win a round in which no enemy players die', 'Rounds', 'snow')
add('mercy_rule', 'Mercy Rule', 'Kill the entire opposing team without any members of your team dying', 'Rounds', 'skull')
add('black_bag_operation', 'Black Bag Operation', 'Win a round while making no footstep noise and killing at least one enemy', 'Rounds', 'shoe')
add('target_hardened', 'Target-Hardened', 'Survive damage from 5 different players within a round', 'Rounds', 'shield')

# the maps of CS:S that this port has (win 100 rounds on one of them)
MAPS = [('de_dust2', 'Dust2'), ('de_dust', 'Dust'), ('de_aztec', 'Aztec'), ('de_cbble', 'Cobblestone'), ('de_chateau', 'Chateau'),
        ('de_inferno', 'Inferno'), ('de_nuke', 'Nuke'), ('de_piranesi', 'Piranesi'), ('de_prodigy', 'Prodigy'),
        ('de_train', 'Train'), ('cs_assault', 'Assault'), ('cs_havana', 'Havana'),
        ('cs_italy', 'Italy'), ('cs_militia', 'Militia'), ('cs_office', 'Office')]
for m, label in MAPS:
    add('map_' + m, label + ' Map Veteran', 'Win 100 rounds on the %s map' % m.upper(), 'Maps', 'map', max=100, verified=True)
for m, label in (('cs_compound', 'Compound'), ('de_port', 'Port'), ('de_tides', 'Tides')):
    add('map_' + m, label + ' Map Veteran', 'Win 100 rounds on the %s map' % m.upper(), 'Maps', 'map', max=100,
        todo='the map is not ported (it is a CS:S map the port does not have)', verified=True)

# ---- kills -----------------------------------------------------------------------------------------------------------
add('body_bagger', 'Body Bagger', 'Kill 25 enemies', 'Kills', 'skull', max=25)
add('corpseman', 'Corpseman', 'Kill 500 enemies', 'Kills', 'skull', max=500, verified=False)
add('god_of_war', 'God of War', 'Kill 10,000 enemies', 'Kills', 'skull', max=10000)
add('battle_sight_zero', 'Battle Sight Zero', 'Kill 250 enemy players with headshots', 'Kills', 'head', max=250)
add('unstoppable_force', 'The Unstoppable Force', 'Kill 10 enemy players in a single round', 'Kills', 'bolt')
add('cleaner', 'The Cleaner', 'Kill the entire enemy team (with at least 5 players) in a single round', 'Kills', 'broom')
add('head_shred_redemption', 'Head Shred Redemption', 'Kill 5 enemy players with headshots in a single round', 'Kills', 'head')
add('ballistic', 'Ballistic', 'Kill 5 enemy players within 15 seconds', 'Kills', 'clock')
add('bunny_hunt', 'Bunny Hunt', 'Kill an airborne enemy', 'Kills', 'bunny')
add('aerial_necrobatics', 'Aerial Necrobatics', 'Kill an airborne enemy while you are also airborne', 'Kills', 'bunny')
add('akimbo_king', 'Akimbo King', 'Use Dual Elites to kill an enemy who also has Dual Elites', 'Kills', 'pistol')
add('blind_fury', 'Blind Fury', 'Kill an enemy player while you are blinded from a flashbang', 'Kills', 'eye')
add('dead_man_stalking', 'Dead Man Stalking', 'Kill an enemy while at 1 health', 'Kills', 'cross')
add('shot_with_their_pants_down', 'Shot With Their Pants Down', 'Kill an enemy player while they are reloading', 'Kills', 'reload')
add('magic_bullet', 'Magic Bullet', 'Kill an enemy with the last bullet in your magazine (excluding sniper rifles)', 'Kills', 'bullet')
add('hip_shot', 'Hip Shot', 'Kill an enemy with an un-zoomed sniper rifle', 'Kills', 'scope')
add('eye_to_eye', 'Eye to Eye', 'Kill a zoomed-in enemy sniper with a sniper rifle of your own', 'Kills', 'scope')
add('happy_camper', 'Happy Camper', 'Get two kills standing in the same spot with a zoomed sniper rifle', 'Kills', 'tent')
add('street_fighter', 'Street Fighter', 'Kill an enemy player with a knife during the pistol round', 'Kills', 'knife')
add('premature_burial', 'Premature Burial', "Kill an enemy with a grenade after you've died", 'Kills', 'grenade')
add('primer', 'Primer', 'Do at least 95% damage to an enemy who is then killed by a another player', 'Kills', 'drop')
add('finishing_schooled', 'Finishing Schooled', 'Kill an enemy player who has been reduced to less than 5% health by other players', 'Kills', 'drop')
add('safety_first', 'Safety First', 'Survive a shot to the head because you had the good sense to wear a helmet', 'Kills', 'helmet')
add('immovable_object', 'The Immovable Object', 'Kill an enemy player who has just killed 10 of your teammates in a single round', 'Kills', 'shield')
add('kill_one_get_one', 'Kill One, Get One Spree', 'Kill an enemy player who is on a killing spree', 'Kills', 'skull')
add('repeat_offender', 'Repeat Offender', 'Dominate an enemy player', 'Kills', 'crown')
add('decimator', 'Decimator', 'Dominate a total of 10 enemy players', 'Kills', 'crown', max=10)
add('insurgent', 'Insurgent', 'Kill an enemy player that is dominating you', 'Kills', 'crown')
add('overkill', 'Overkill', 'Kill an opponent you are already dominating', 'Kills', 'crown')
add('excessive_brutality', 'Excessive Brutality', 'Kill an enemy player 4 additional times while you are dominating them', 'Kills', 'crown')
add('cant_keep_a_good_man_down', "Can't Keep a Good Man Down", 'Kill a total of 20 enemy players that are dominating you', 'Kills', 'crown', max=20)

# ---- damage and money ------------------------------------------------------------------------------------------------
add('points_in_your_favor', 'Points in Your Favor', 'Inflict 2,500 total points of damage to enemy players', 'Damage', 'drop', max=2500)
add('youve_made_your_points', "You've Made Your Points", 'Inflict 50,000 total points of damage to enemy players', 'Damage', 'drop', max=50000)
add('a_million_points_of_blight', 'A Million Points of Blight', 'Inflict 1,000,000 total points of damage to enemy players', 'Damage', 'drop', max=1000000)
add('war_bonds', 'War Bonds', 'Earn $125,000 total cash', 'Money', 'dollar', max=125000)
add('spoils_of_war', 'Spoils of War', 'Earn $2,500,000 total cash', 'Money', 'dollar', max=2500000)
add('blood_money', 'Blood Money', 'Earn $50,000,000 total cash', 'Money', 'dollar', max=50000000)

# ---- bomb ------------------------------------------------------------------------------------------------------------
add('someone_set_up_us_the_bomb', 'Someone Set Up Us The Bomb', 'Win a round by planting a bomb', 'Bomb', 'bomb')
add('boomala_boomala', 'Boomala Boomala', 'Plant 100 bombs', 'Bomb', 'bomb', max=100)
add('the_hurt_blocker', 'The Hurt Blocker', 'Defuse 100 bombs', 'Bomb', 'wire', max=100)
add('short_fuse', 'Short Fuse', 'As a Terrorist, plant the bomb within 25 seconds of the round starting', 'Bomb', 'clock', verified=False)
add('second_to_none', 'Second to None', 'Defuse the bomb with less than 1 second remaining', 'Bomb', 'wire', verified=False)
add('combat_ready', 'Combat Ready', 'As a Counter-Terrorist, defuse the bomb with a kit when it would have failed without one', 'Bomb', 'kit', verified=False)
add('defusus_interruptus', 'Defusus Interruptus', 'Stop defusing the bomb to kill a Terrorist, then finish defusing it', 'Bomb', 'wire', verified=False)
add('participation_award', 'Participation Award', 'Kill an enemy player within 3 seconds of them recovering a dropped bomb', 'Bomb', 'bomb')
add('blast_will_and_testament', 'Blast Will and Testament', "As a Terrorist, win a round after picking up a dead teammate's C4 and planting it", 'Bomb', 'bomb', verified=False)

# ---- hostages --------------------------------------------------------------------------------------------------------
add('good_shepherd', 'Good Shepherd', 'Rescue all hostages in a single round', 'Hostages', 'hostage')
add('freed_with_speed', 'Freed With Speed', 'Rescue all hostages within 90 seconds', 'Hostages', 'clock')
add('cowboy_diplomacy', 'Cowboy Diplomacy', 'Rescue 100 hostages', 'Hostages', 'hostage', max=100)
add('sar_czar', 'SAR Czar', 'Rescue 500 hostages', 'Hostages', 'hostage', max=500)
add('dead_shepherd', 'Dead Shepherd', 'Kill an enemy player who is leading the hostages without injuring any hostages', 'Hostages', 'hostage')

# ---- weapon experts and masters (the names and counts, except those four, are from memory: see ACHIEVEMENTS.md) -------
EXPERT = [  # (weapon key, achievement name, kills, verified)
    ('deagle', 'Night Hawk .50c Expert', 200, True), ('usp', 'KM .45 Tactical Expert', 200, False),
    ('glock18', '9x19mm Sidearm Expert', 200, False), ('p228', '228 Compact Expert', 200, False),
    ('fiveseven', 'ES Five-Seven Expert', 200, False), ('elite', 'Dual Elites Expert', 200, False),
    ('mp5', 'KM Sub-Machine Gun Expert', 500, False), ('ump45', 'KM UMP45 Expert', 1000, True),
    ('tmp', 'Schmidt Machine Pistol Expert', 500, False), ('mac10', 'Ingram MAC-10 Expert', 500, False),
    ('p90', 'ES C90 Expert', 500, False),
    ('m3', 'Leone 12 Gauge Super Expert', 500, False), ('xm1014', 'Leone YG1265 Auto Shotgun Expert', 500, False),
    ('ak47', 'CV-47 Expert', 1000, True), ('m4a1', 'Maverick M4A1 Carbine Expert', 1000, True),
    ('galil', 'IDF Defender Expert', 1000, False), ('famas', 'Clarion 5.56 Expert', 1000, False),
    ('sg552', 'Krieg 552 Expert', 500, True), ('aug', 'Bullpup Expert', 1000, False),
    ('scout', 'Schmidt Scout Expert', 1000, True), ('awp', 'Magnum Sniper Rifle Expert', 1000, True),
    ('sg550', 'Krieg 550 Commando Expert', 1000, False), ('g3sg1', 'D3/AU-1 Expert', 1000, False),
    ('m249', 'M249 Expert', 1000, False), ('hegrenade', 'HE Grenade Expert', 500, True),
]
for key, name, n, ok in EXPERT:
    add('expert_' + key, name, 'Kill %s enemies with the %s' % (format(n, ','), name.replace(' Expert', '')), 'Experts', 'gun', max=n, verified=ok)
MASTERS = [('pistol_master', 'Pistol Master', 'Unlock all 6 Pistol kill achievements', ['deagle', 'usp', 'glock18', 'p228', 'fiveseven', 'elite'], True),
           ('smg_master', 'Sub-Machine Gun Master', 'Unlock all Sub-Machine Gun kill achievements', ['mp5', 'ump45', 'tmp', 'mac10', 'p90'], False),
           ('shotgun_master', 'Shotgun Master', 'Unlock both shotgun kill achievements', ['m3', 'xm1014'], True),
           ('rifle_master', 'Rifle Master', 'Unlock all Rifle kill achievements', ['galil', 'famas', 'ak47', 'm4a1', 'sg552', 'aug', 'scout', 'awp', 'sg550', 'g3sg1', 'm249'], False),
           ('master_at_arms', 'Master At Arms', 'Unlock every weapon kill achievement', [k for k, _, _, _ in EXPERT], True)]
for id, name, desc, _, ok in MASTERS:
    add(id, name, desc, 'Experts', 'star', verified=ok)

# ---- things the port cannot do yet (each is a TODO, with the reason) -------------------------------------------------
TODO = [
    ('ammo_conservation', 'Ammo Conservation', 'Kill two enemy players with a single bullet', 'bullet', 'needs wall penetration / a bullet that goes through a player (every bullet stops at its first hit today)'),
    ('lost_and_f0wnd', 'Lost and F0wnd', 'Kill an enemy player with a gun they dropped that round', 'gun', 'needs dropping and picking up weapons (G drops only the bomb today)'),
    ('counter_counter_terrorist', 'Counter-Counter-Terrorist', 'Kill a Counter-Terrorist while he is defusing the bomb', 'wire', 'the defusing state of other players is not shared over the network yet'),
    ('wild_gooseman_chase', 'Wild Gooseman Chase', 'As the last Terrorist, distract the defuser until the bomb explodes', 'bomb', 'needs the defusing state of other players (same as above)'),
    ('clusterstruck', 'Clusterstruck', 'Kill 5 players in a single C4 blast', 'bomb', 'the C4 explosion does not hurt players yet'),
    ('avenging_angel', 'Avenging Angel', 'Kill an enemy player in the same round as they kill a player on your friends list', 'crown', 'needs a friends list (Psych Online has none the script can read)'),
    ('gift_grab', 'Gift Grab', 'Collect three gifts dropped by opponents', 'gift', 'a holiday event item: the port has no dropped gifts'),
    ('glass_cannon', 'Glass Cannon', 'Break 14 windows on cs_office (as written on the Steam page; exact text not verified)', 'glass', 'breakables do not know who broke them yet'),
    ('clan_match', 'Clan match', 'Win a match of at least 10 players where the entirety of each team is composed of a single clan', 'trophy', 'no clans in Psych Online'),
    ('the_bleeding_edge', 'The Bleeding Edge', 'Win 100 knife fights', 'knife', 'what counts as a "knife fight" is not known (and the Win 25/100 knife-fight tiers share one icon pair)'),
    ('killanthropist', 'Killanthropist', 'Donate 100 weapons to your teammates', 'gift', 'needs dropping weapons for teammates (and the game has no donate feature yet)'),
    ('spray_decals', 'Spray 100 decals', 'Spray 100 decals', 'drop', 'no spray (impulse 201) yet; name not found'),
    ('defuse_this', 'Defuse This!', 'Kill the defuser with an HE grenade', 'grenade', 'needs the defusing state of other players'),
    ('friendly_firearms', 'Friendly Firearms', 'Kill 100 enemies with enemy weapons (name/description from a CS:GO-era page, not verified for CS:S)', 'gun', 'needs picking up weapons dropped by others'),
    ('friendly_attire', 'Friendly Attire', 'name known from the CS:S icon list, description not retrieved', 'star', 'description could not be retrieved'),
    ('clean_sweep', 'Clean Sweep', 'name known from the CS:S icon list, description not retrieved', 'star', 'description could not be retrieved'),
    ('blind_ambition', 'Blind Ambition', 'name known from the CS:S icon list, description not retrieved', 'star', 'description could not be retrieved'),
]
for id, name, desc, glyph, why in TODO:
    add(id, name, desc, 'TODO', glyph, todo=why, verified=False)


# ---- the official icons: id -> the Valve achievement id of the icon file (css_icons/<ID>_unlocked.jpg) --------------------
ICON_OF = {
    'newb_world_order': 'WIN_ROUNDS_LOW', 'rounds_200': 'WIN_ROUNDS_MED', 'rounds_5000': 'WIN_ROUNDS_HIGH',
    'piece_initiative': 'WIN_PISTOLROUNDS_LOW', 'pistol_rounds_25': 'WIN_PISTOLROUNDS_MED', 'piece_treaty': 'WIN_PISTOLROUNDS_HIGH',
    'blitzkrieg': 'FAST_ROUND_WIN', 'cold_war': 'BLOODLESS_VICTORY', 'mercy_rule': 'LOSSLESS_EXTERMINATION', 'black_bag_operation': 'SILENT_WIN',
    'target_hardened': 'SURVIVE_MANY_ATTACKS', 'the_frugal_beret': 'WIN_ROUNDS_WITHOUT_BUYING',
    'body_bagger': 'KILL_ENEMY_LOW', 'corpseman': 'KILL_ENEMY_MED', 'god_of_war': 'KILL_ENEMY_HIGH', 'battle_sight_zero': 'HEADSHOTS',
    'unstoppable_force': 'UNSTOPPABLE_FORCE', 'cleaner': 'KILL_ENEMY_TEAM', 'head_shred_redemption': 'HEADSHOTS_IN_ROUND',
    'ballistic': 'KILLING_SPREE', 'kill_one_get_one': 'KILLING_SPREE_ENDER', 'bunny_hunt': 'KILL_ENEMY_IN_AIR',
    'aerial_necrobatics': 'KILLER_AND_ENEMY_IN_AIR', 'akimbo_king': 'WIN_DUAL_DUEL', 'blind_fury': 'KILL_ENEMIES_WHILE_BLIND',
    'blind_ambition': 'KILL_ENEMIES_WHILE_BLIND_HARD', 'dead_man_stalking': 'KILL_WHEN_AT_LOW_HEALTH',
    'shot_with_their_pants_down': 'KILL_ENEMY_RELOADING', 'magic_bullet': 'KILL_ENEMY_LAST_BULLET', 'hip_shot': 'HIP_SHOT',
    'eye_to_eye': 'KILL_SNIPER_WITH_SNIPER', 'happy_camper': 'SNIPE_TWO_FROM_SAME_SPOT', 'street_fighter': 'PISTOL_ROUND_KNIFE_KILL',
    'premature_burial': 'DEAD_GRENADE_KILL', 'primer': 'DAMAGE_NO_KILL', 'finishing_schooled': 'KILL_LOW_DAMAGE',
    'safety_first': 'SURVIVED_HEADSHOT_DUE_TO_HELMET', 'immovable_object': 'IMMOVABLE_OBJECT', 'repeat_offender': 'DOMINATIONS_LOW',
    'decimator': 'DOMINATIONS_HIGH', 'insurgent': 'REVENGES_LOW', 'cant_keep_a_good_man_down': 'REVENGES_HIGH',
    'overkill': 'DOMINATION_OVERKILLS_LOW', 'excessive_brutality': 'EXTENDED_DOMINATION',
    'points_in_your_favor': 'GIVE_DAMAGE_LOW', 'youve_made_your_points': 'GIVE_DAMAGE_MED', 'a_million_points_of_blight': 'GIVE_DAMAGE_HIGH',
    'war_bonds': 'EARN_MONEY_LOW', 'spoils_of_war': 'EARN_MONEY_MED', 'blood_money': 'EARN_MONEY_HIGH',
    'someone_set_up_us_the_bomb': 'WIN_BOMB_PLANT', 'boomala_boomala': 'BOMB_PLANT_LOW', 'the_hurt_blocker': 'BOMB_DEFUSE_LOW',
    'short_fuse': 'BOMB_PLANT_IN_25_SECONDS', 'second_to_none': 'BOMB_DEFUSE_CLOSE_CALL', 'combat_ready': 'BOMB_DEFUSE_NEEDED_KIT',
    'defusus_interruptus': 'DEFUSE_DEFENSE', 'participation_award': 'KILL_BOMB_PICKUP', 'blast_will_and_testament': 'WIN_BOMB_PLANT_AFTER_RECOVERY',
    'good_shepherd': 'RESCUE_ALL_HOSTAGES', 'freed_with_speed': 'FAST_HOSTAGE_RESCUE', 'cowboy_diplomacy': 'RESCUE_HOSTAGES_LOW',
    'sar_czar': 'RESCUE_HOSTAGES_MED', 'dead_shepherd': 'KILL_HOSTAGE_RESCUER',
    'pistol_master': 'META_PISTOL', 'smg_master': 'META_SMG', 'shotgun_master': 'META_SHOTGUN', 'rifle_master': 'META_RIFLE',
    'master_at_arms': 'META_WEAPONMASTER',
    'ammo_conservation': 'KILL_TWO_WITH_ONE_SHOT', 'counter_counter_terrorist': 'KILL_BOMB_DEFUSER', 'wild_gooseman_chase': 'GOOSE_CHASE',
    'clusterstruck': 'BOMB_MULTIKILL', 'avenging_angel': 'AVENGE_FRIEND', 'gift_grab': 'COLLECT_GIFTS', 'glass_cannon': 'BREAK_WINDOWS',
    'clan_match': 'WIN_CLAN_MATCH', 'the_bleeding_edge': 'WIN_KNIFE_FIGHTS_HIGH', 'killanthropist': 'DONATE_WEAPONS',
    'spray_decals': 'DECAL_SPRAYS', 'defuse_this': 'KILLED_DEFUSER_WITH_GRENADE', 'friendly_firearms': 'KILLS_ENEMY_WEAPON',
}
for _m, _l in MAPS + [('cs_compound', 0), ('de_port', 0), ('de_tides', 0)]:
    ICON_OF['map_' + _m] = 'WIN_MAP_' + _m.upper()
for _k, _n, _c, _v in EXPERT:
    ICON_OF['expert_' + _k] = 'KILL_ENEMY_' + {'mp5': 'MP5NAVY', 'glock18': 'GLOCK'}.get(_k, _k.upper())


def official_icon(icons_dir, a):
    """the 150x150 version of Valve's icon (the 64x64 jpg of the unlocked achievement), or None"""
    name = ICON_OF.get(a['id'])
    if not (icons_dir and name):
        return None
    p = os.path.join(icons_dir, name + '_unlocked.jpg')
    if not os.path.exists(p):
        return None
    from PIL import Image
    return Image.open(p).convert('RGBA').resize((150, 150), Image.LANCZOS)


# ---- icons ------------------------------------------------------------------------------------------------------------
def draw_icon(path, a):
    from PIL import Image, ImageDraw, ImageFont
    S = 150
    h = int(hashlib.md5(a['group'].encode()).hexdigest()[:6], 16)
    pal = {'Rounds': (214, 163, 44), 'Maps': (96, 140, 96), 'Kills': (190, 64, 54), 'Damage': (180, 90, 60), 'Money': (80, 150, 80),
           'Bomb': (200, 120, 40), 'Hostages': (70, 120, 190), 'Experts': (110, 110, 130), 'TODO': (90, 90, 90)}
    col = pal.get(a['group'], ((h >> 16) & 255, (h >> 8) & 255, h & 255))
    im = Image.new('RGBA', (S, S), (24, 26, 30, 255))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((4, 4, S - 5, S - 5), 18, outline=col + (255,), width=5, fill=(34, 37, 42, 255))
    c = col + (255,)
    g = a['glyph']
    cx, cy = S // 2, 66
    if g in ('skull',):
        d.ellipse((cx - 26, cy - 30, cx + 26, cy + 22), fill=c); d.rectangle((cx - 14, cy + 12, cx + 14, cy + 34), fill=c)
        d.ellipse((cx - 17, cy - 8, cx - 5, cy + 6), fill=(34, 37, 42, 255)); d.ellipse((cx + 5, cy - 8, cx + 17, cy + 6), fill=(34, 37, 42, 255))
    elif g in ('trophy',):
        d.polygon([(cx - 26, cy - 28), (cx + 26, cy - 28), (cx + 18, cy + 10), (cx - 18, cy + 10)], fill=c); d.rectangle((cx - 4, cy + 10, cx + 4, cy + 28), fill=c); d.rectangle((cx - 20, cy + 28, cx + 20, cy + 36), fill=c)
    elif g in ('pistol', 'gun'):
        d.rectangle((cx - 34, cy - 14, cx + 30, cy + 2), fill=c); d.rectangle((cx - 4, cy, cx + 12, cy + 30), fill=c); d.rectangle((cx + 30, cy - 10, cx + 38, cy - 2), fill=c)
    elif g in ('bomb',):
        d.ellipse((cx - 28, cy - 18, cx + 28, cy + 38), fill=c); d.line((cx + 14, cy - 14, cx + 30, cy - 34), fill=c, width=6); d.ellipse((cx + 26, cy - 42, cx + 38, cy - 30), fill=(255, 220, 90, 255))
    elif g in ('hostage',):
        d.ellipse((cx - 14, cy - 34, cx + 14, cy - 6), fill=c); d.rectangle((cx - 22, cy - 4, cx + 22, cy + 34), fill=c)
        d.line((cx - 30, cy + 6, cx + 30, cy + 6), fill=(34, 37, 42, 255), width=5)
    elif g in ('dollar',):
        d.ellipse((cx - 32, cy - 32, cx + 32, cy + 32), fill=c)
    elif g in ('clock',):
        d.ellipse((cx - 32, cy - 32, cx + 32, cy + 32), outline=c, width=7); d.line((cx, cy, cx, cy - 22), fill=c, width=6); d.line((cx, cy, cx + 16, cy + 6), fill=c, width=6)
    elif g in ('crown',):
        d.polygon([(cx - 32, cy + 26), (cx - 32, cy - 20), (cx - 14, cy), (cx, cy - 28), (cx + 14, cy), (cx + 32, cy - 20), (cx + 32, cy + 26)], fill=c)
    elif g in ('shield', 'helmet'):
        d.polygon([(cx - 28, cy - 28), (cx + 28, cy - 28), (cx + 28, cy + 6), (cx, cy + 36), (cx - 28, cy + 6)], fill=c)
    elif g in ('scope',):
        d.ellipse((cx - 30, cy - 30, cx + 30, cy + 30), outline=c, width=6); d.line((cx - 38, cy, cx + 38, cy), fill=c, width=3); d.line((cx, cy - 38, cx, cy + 38), fill=c, width=3)
    elif g in ('drop',):
        d.polygon([(cx, cy - 34), (cx + 24, cy + 6), (cx - 24, cy + 6)], fill=c); d.ellipse((cx - 24, cy - 8, cx + 24, cy + 34), fill=c)
    elif g in ('star',):
        import math
        pts = [(cx + (34 if i % 2 == 0 else 14) * math.sin(i * math.pi / 5), cy - (34 if i % 2 == 0 else 14) * math.cos(i * math.pi / 5)) for i in range(10)]
        d.polygon(pts, fill=c)
    else:
        d.ellipse((cx - 28, cy - 28, cx + 28, cy + 28), fill=c)
    try:
        font = ImageFont.truetype('DejaVuSans-Bold.ttf', 13)
    except Exception:
        font = ImageFont.load_default()
    words, lines, cur = a['name'].split(), [], ''
    for w in words:
        if len(cur) + len(w) + 1 > 17 and cur:
            lines.append(cur); cur = w
        else:
            cur = (cur + ' ' + w).strip()
    lines.append(cur)
    y = 108
    for ln in lines[:3]:
        tw = d.textlength(ln, font=font)
        d.text(((S - tw) / 2, y), ln, fill=(235, 235, 235, 255), font=font)
        y += 14
    im.save(path)


def main():
    force = '--force-icons' in sys.argv
    icons_dir = None
    if '--icons' in sys.argv:
        icons_dir = sys.argv[sys.argv.index('--icons') + 1]
        force = True
    ids = [a['id'] for a in A]
    assert len(ids) == len(set(ids)), 'duplicate ids'
    done = [a for a in A if not a['todo']]
    todo = [a for a in A if a['todo']]
    out = []
    for a in done:
        e = {'name': a['name'], 'description': a['desc'], 'save': a['id']}
        if a['max']:
            e['maxScore'] = a['max']; e['maxDecimals'] = 0
        out.append(e)
    os.makedirs(os.path.join(MOD, 'data'), exist_ok=True)
    with open(os.path.join(MOD, 'data', 'achievements.json'), 'w') as f:
        json.dump(out, f, indent=2); f.write('\n')
    idir = os.path.join(MOD, 'images', 'achievements')
    os.makedirs(idir, exist_ok=True)
    made = official = 0
    try:
        import PIL  # noqa
        for a in done:
            p = os.path.join(idir, a['id'] + '.png')
            if force or not os.path.exists(p):
                im = official_icon(icons_dir, a)
                if im:
                    im.save(p); official += 1
                else:
                    draw_icon(p, a); made += 1
    except ImportError:
        print('Pillow is missing: no icons drawn (pip install pillow)')
    lines = ['# Achievements', '',
             'Generated by `dev-tools/make_achievements.py` (edit the catalog there, not this file). The code that earns them is',
             '`gamemodes/counter-strike/achievements.lua`.', '',
             '%d achievements are implemented, %d are TODO.' % (len(done), len(todo)), '',
             'Achievements are only earned in the Counter-Strike gamemode, never in a replay and never while `sv_cheats` is on.', '']
    lines += ['## Implemented', '', '| Id | Name | Description | Needs |', '|---|---|---|---|']
    for a in done:
        lines.append('| `%s` | %s%s | %s | %s |' % (a['id'], a['name'], '' if a['verified'] else ' *', a['desc'], ('counter to %s' % format(a['max'], ',')) if a['max'] else ''))
    lines += ['', '\\* = the name and/or the number could not be checked against a source I could read; see "Not verified" below.', '',
              '## TODO (not possible yet)', '', '| Name | Description | Why not |', '|---|---|---|']
    for a in todo:
        lines.append('| %s | %s | %s |' % (a['name'], a['desc'], a['todo']))
    lines += ['', '## Not verified', '',
              'CS:Source has 147 achievements (144 in older lists). I could read the name and description of about 90 of them from the Steam',
              'stats page, the Counter-Strike wiki and StrategyWiki snippets. The rest of the original list (and the exact numbers of the weapon',
              'expert achievements other than the Night Hawk .50c, UMP45, Krieg 552 and the Bullpup/AWP/HE ones) could not be fetched, so:', '',
              '* every achievement marked * above has a name or count written from memory and should be checked against the real list;',
              '* map veterans other than Dust2 follow the "<Map> Map Veteran" pattern of the confirmed Dust2 one;',
              '* some CS:S achievements are probably missing completely. When you find the real list, add them to the CATALOG in',
              '  `dev-tools/make_achievements.py` and run it again.', '',
              '## Interpretations (where the description leaves room)', '',
              '* a **domination** is 4 kills in a row on the same player without being killed by him in between (as in CS:S);',
              '* a **killing spree** is 3 kills in a row without dying;',
              '* **Mercy Rule**: every enemy died, nobody of your team died, and you got at least one of the kills;',
              '* **Finishing Schooled / Primer** are worked out from what your own client sees of the enemy\'s health and of your own hits;',
              '* **Shot With Their Pants Down** only works against bots (other players\' reloading is not shared over the network);',
              '* **Eye to Eye** needs a human enemy sniper (bots do not zoom);',
              '* **A pistol round** is the first round of a match.', '',
              '## Icons', '',
              'Run `python3 dev-tools/make_achievements.py --icons <folder with the CS:S *_unlocked.jpg files>` to turn the official 64x64',
              'jpgs into the 150x150 `<id>.png` files (an achievement without an official icon gets a drawn placeholder; without `--icons`',
              'existing pngs are never overwritten). The mapping from our ids to the Valve ids is `ICON_OF` in the script.', '']
    if icons_dir:
        used = set(ICON_OF.values())
        have = sorted({f.rsplit('_', 1)[0] for f in os.listdir(icons_dir) if f.endswith('_unlocked.jpg')})
        extra = [h for h in have if h not in used]
        lines += ['## Real CS:S achievements whose name and description I could not find', '',
                  'The icon folder has these Valve ids, so they exist in the game, but no source I could read gave their text. Add them to',
                  'the CATALOG (and an ICON_OF line) when you know them:', ''] + ['* `%s`' % h for h in extra] + ['']
    with open(os.path.join(MOD, 'ACHIEVEMENTS.md'), 'w') as f:
        f.write('\n'.join(lines))
    print('%d achievements (%d TODO), %d official icons, %d placeholders drawn' % (len(done), len(todo), official, made))


if __name__ == '__main__':
    main()
