-- (gamemode counter-strike) Numbers that the original game keeps in its files, taken from there when the cstrike folder is in the mod
-- (engine/original.lua): the prices of the buy menu (resource/cstrike_english.txt: "CStrike_AK47Price" ": $2500"). What the folder does not
-- have stays as weapons.lua / economy.lua have it.
local PRICE = { glock18 = 'Glock', usp = 'USP45', p228 = 'P228', deagle = 'DesertEagle', fiveseven = 'FiveSeven', elite = 'Elites', m3 = 'M3',
    xm1014 = 'XM1014', tmp = 'TMP', mp5 = 'MP5', mac10 = 'Mac10', ump45 = 'UMP45', p90 = 'P90', famas = 'Famas', scout = 'Scout', ak47 = 'AK47',
    galil = 'Galil', m4a1 = 'M4A1', aug = 'Aug', sg550 = 'SG550', sg552 = 'SG552', awp = 'AWP', g3sg1 = 'G3SG1', m249 = 'M249',
    hegrenade = 'HEGrenade', flashbang = 'Flashbang', smokegrenade = 'SmokeGrenade' }
local EQUIP_PRICE = { kevlar = 'Cstrike_KevlarPrice', helmet = 'Cstrike_KevlarHelmetPrice', nvg = 'Cstrike_NightvisionPrice',
    shield = 'Cstrike_ShieldPrice', defuser = 'Cstrike_DefuserPrice' }
OGPRICES = {}                                               -- what changed: key -> { was, now }
for _, w in ipairs(weapons) do
    local label = PRICE[w.key]
    local price = label and OG.price('CStrike_' .. label .. 'Price')
    if price and price > 0 and price ~= w.price and (w.price or 0) > 0 then OGPRICES[w.key] = { w.price, price } w.price = price end
end
for key, label in pairs(EQUIP_PRICE) do
    local price = OG.price(label)
    if price and price > 0 and EQUIP[key] and price ~= EQUIP[key].price then OGPRICES[key] = { EQUIP[key].price, price } EQUIP[key].price = price end
end

-- bots: who they are comes from BotProfile.db (names, skill, aggression, reaction time, the guns they like to buy). 0 = the old random bots.
cvar('bot_profiles', 1, { help = '1 = bots are the profiles of BotProfile.db (skill, aggression, weapon preferences), 0 = random bots (host)' })
