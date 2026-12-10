local ADDON_NAME, ns = ...
local L = ns.L
local api = ns.api

-- Pet ability rank hints (hunters and warlocks, setting "abilityHints";
-- the pet version of RankTips' cast warnings). When the PET uses a ranked
-- ability, a chat line points at a better rank of it, highest first.
-- Hunters:
--   * the pet already knows a higher rank (an old rank on its action bar)
--   * the hunter can teach a higher rank right now (Beast Training)
--   * a pet trainer sells a higher rank
--   * a higher rank is learned by taming a beast (with the beast to tame)
-- Only ranks the pet's level allows are mentioned. Passive abilities
-- (Great Stamina, Natural Armor, resistances) are never cast, so they
-- never trigger a hint.
--
-- Warlocks (demons learn every rank above 1 from a grimoire item, gated
-- by the WARLOCK's level):
--   * the demon already knows a higher rank (an old rank on its bar)
--   * the grimoire of a higher rank is in the bags (use it now)
--   * a demon trainer sells the grimoire of a higher rank (with price)
-- The casting demon is summoned, so IsPetSpellKnown is the full truth
-- here - no sync gate like the hunter's Beast Training scan.
--
-- What the hunter can teach comes from PetTipsCharDB.knownTeach; until
-- Beast Training was opened once (chardb.scannedBeastTraining) that list
-- is incomplete, so trainer/taming hints wait for that sync - otherwise
-- they would send the player off to learn ranks they already have.
--
-- Pets cast often (autocast Bite/Claw every few seconds): each ability
-- hints at most once per THROTTLE seconds, and only again sooner when the
-- hint itself changed (another rank / another way to get it).
--
-- Locale safety: the cast is matched by spell ID (ns.ABILITY_BY_SPELL),
-- the beast by npc ID and zone IDs; names are only used for display.

local THROTTLE = 600 -- seconds per ability
local PREFIX = "|cff33ff99PetTips|r: "

local lastHint = {} -- ability key -> { text, time }

local function RankName(entry)
    return api.GetSpellName(entry.spell) or "?"
end

local function InZoneTest()
    local zoneKeys = ns.GetPlayerZoneKeys()
    return function(m)
        if m.zoneIds then
            for _, id in ipairs(m.zoneIds) do
                if zoneKeys[id] then return true end
            end
        end
        return false
    end
end

-- best beast to tame for this rank: tameable at the hunter's level,
-- confirmed before unconfirmed, in the current zone first, then the
-- highest level (closest to the hunter). Returns mob, number of others.
local function BestBeast(entry)
    local mobs = ns.MOBS_BY_SPELL and ns.MOBS_BY_SPELL[entry.spell]
    if not mobs then return nil, 0 end
    local playerLevel = UnitLevel("player") or 0
    local inZone = InZoneTest()
    local candidates = {}
    for _, m in ipairs(mobs) do
        if (m.minLevel or 0) <= playerLevel then candidates[#candidates + 1] = m end
    end
    if #candidates == 0 then return nil, 0 end
    table.sort(candidates, function(a, b)
        local au, bu = ns.IsRankUnverified(a, entry.spell), ns.IsRankUnverified(b, entry.spell)
        if au ~= bu then return bu end
        local az, bz = inZone(a), inZone(b)
        if az ~= bz then return az end
        if a.minLevel ~= b.minLevel then return a.minLevel > b.minLevel end
        return a.npc < b.npc
    end)
    return candidates[1], #candidates - 1
end

local function LevelText(m)
    if m.minLevel == m.maxLevel then return tostring(m.minLevel) end
    return m.minLevel .. "-" .. m.maxLevel
end

-- The hunter hint for a cast of `entry` (nil = nothing to say).
local function BuildHunterHint(entry)
    local ability = entry.ability
    if ns.db.hiddenAbilities[ability.key] then return nil end
    local name = RankName(entry)
    local petLevel = UnitLevel("pet") or 0
    local knownTeach = ns.chardb.knownTeach
    local synced = ns.chardb.scannedBeastTraining

    -- ranks ascend, so each slot ends up with the highest rank of its kind
    local petKnows, teachable, trainer, taming, mob, others
    for _, r in ipairs(ability.ranks) do
        if r.rank > entry.rank and r.level <= petLevel then
            if api.IsPetSpellKnown(r.spell) then
                petKnows = r
            elseif knownTeach[r.spell] then
                teachable = r
            elseif synced and (r.src == "t" or r.src == "tw") then
                trainer = r
            elseif synced and r.src == "w" then
                -- only a rank with a beast the hunter can tame counts
                local m, n = BestBeast(r)
                if m then taming, mob, others = r, m, n end
            end
        end
    end

    -- the pet itself knows better: its action bar holds an old rank
    if petKnows then
        return string.format(L["Your pet used %s (Rank %d) - it already knows Rank %d!"],
            name, entry.rank, petKnows.rank)
    end
    -- the highest rank wins; on a tie the easiest way (teach now, then
    -- trainer, then taming)
    local best = teachable
    if trainer and (not best or trainer.rank > best.rank) then best = trainer end
    if taming and (not best or taming.rank > best.rank) then best = taming end
    if not best then return nil end

    if best == teachable then
        local total, spent = api.GetPetTrainingPoints()
        local free = (total or 0) - (spent or 0)
        if free >= teachable.tp then
            return string.format(L["%s Rank %d: you can teach it to your pet now (Beast Training, %d TP)."],
                name, teachable.rank, teachable.tp)
        end
        return string.format(L["%s Rank %d: you can teach it at Beast Training once your pet has %d training points (%d free)."],
            name, teachable.rank, teachable.tp, free)
    end
    if best == trainer then
        return string.format(L["%s Rank %d is available at a pet trainer."], name, trainer.rank)
    end
    local mark = ns.IsRankUnverified(mob, taming.spell) and " (?)" or ""
    if others > 0 then
        return string.format(L["%s Rank %d: tame %s (level %s, %s)%s to learn it - %d more beasts in the training list."],
            name, taming.rank, ns.GetMobName(mob), LevelText(mob), ns.GetMobZoneText(mob), mark, others)
    end
    return string.format(L["%s Rank %d: tame %s (level %s, %s)%s to learn it."],
        name, taming.rank, ns.GetMobName(mob), LevelText(mob), ns.GetMobZoneText(mob), mark)
end

-- The warlock hint for a cast of `entry` (nil = nothing to say).
local function BuildDemonHint(entry)
    local ability = entry.ability
    if ns.db.hiddenAbilities[ability.key] then return nil end
    local name = RankName(entry)
    local playerLevel = UnitLevel("player") or 0
    local knownCache = ns.chardb.knownTeach

    -- ranks ascend, so each slot ends up with the highest rank of its kind
    local demonKnows, inBags, buyable
    for _, r in ipairs(ability.ranks) do
        if r.rank > entry.rank and r.level <= playerLevel then
            if api.IsPetSpellKnown(r.spell) or knownCache[r.spell] then
                demonKnows = r
            elseif r.item and api.GetItemCount(r.item) > 0 then
                inBags = r
            elseif r.src == "g" then
                buyable = r
            end
        end
    end

    if demonKnows then
        return string.format(L["Your demon used %s (Rank %d) - it already knows Rank %d!"],
            name, entry.rank, demonKnows.rank)
    end
    -- the highest rank wins; on a tie the grimoire already in the bags
    local best = inBags
    if buyable and (not best or buyable.rank > best.rank) then best = buyable end
    if not best then return nil end
    if best == inBags then
        return string.format(L["%s Rank %d: the grimoire is in your bags - use it now."],
            name, inBags.rank)
    end
    return string.format(L["%s Rank %d: buy the grimoire from a demon trainer (%s)."],
        name, buyable.rank, api.GetCoinTextureString(buyable.money))
end

local function Throttled(key, text)
    local now = GetTime()
    local last = lastHint[key]
    if last and last.text == text and now - last.time < THROTTLE then return true end
    lastHint[key] = { text = text, time = now }
    return false
end

function ns.OnPetAbilityCast(spellId)
    if not ns.db.abilityHints then return end
    if spellId == nil or api.IsSecret(spellId) then return end
    local entry = ns.ABILITY_BY_SPELL[spellId]
    if not entry then return end -- not a pet ability rank we know
    local text
    if ns.isWarlock then text = BuildDemonHint(entry) else text = BuildHunterHint(entry) end
    if not text or Throttled(entry.ability.key, text) then return end
    print(PREFIX .. text)
end

ns.OnLogin(function()
    if ns.playerClass ~= "HUNTER" and ns.playerClass ~= "WARLOCK" then return end
    local watcher = CreateFrame("Frame")
    -- args: unit, castGUID, spellID
    local ok = pcall(watcher.RegisterUnitEvent, watcher, "UNIT_SPELLCAST_SUCCEEDED", "pet")
    if not ok then pcall(watcher.RegisterEvent, watcher, "UNIT_SPELLCAST_SUCCEEDED") end
    watcher:SetScript("OnEvent", function(_, _, unit, _, spellId)
        if unit ~= "pet" then return end
        local fine, err = pcall(ns.OnPetAbilityCast, spellId)
        if not fine and CallErrorHandler then CallErrorHandler(err) end
    end)
end)
