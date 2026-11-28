local ADDON_NAME, ns = ...
local L = ns.L
local api = ns.api

-- Pet level-up cheer (hunters, setting "petCheer", on by default since
-- 2026-11-28 - user decision).
--
-- When the hunter pet reaches a new level the character does the CHEER
-- emote and, a moment later, a custom emote naming the pet and its level:
--   "You cheer."  +  "<Player> cheers for Fluffy on reaching level 23!"
--
-- Why two emotes: an emote target name only ever matches PLAYERS - the
-- pet's name and the unit token "pet" both produce a plain "You cheer."
-- (tested in game 2026-11-26, chat command and PerformEmote alike). An addon cannot target the
-- pet either (TargetUnit is protected), so the pet is named in the custom
-- emote instead - the same trick buff-thanking addons use.
--
-- Locale safety: the emote TOKEN "CHEER" is the same on every client and
-- each viewer's client words it in its own language; the custom text goes
-- through ns.L (it is sent as written, so it follows the sender's locale);
-- the pet's name is the player-given one and never localized. The pet is
-- identified by GUID, never by name.
--
-- Combat: the emotes wait for PLAYER_REGEN_ENABLED. A kill is what levels
-- the pet, so the cheer lands right after the fight - and WoW Forever
-- hands out secret unit values / restricts chat functions in combat.
--
-- Hardware event: SendChatMessage (C_ChatInfo.SendChatMessage) is
-- HasRestrictions on the current clients - sent from an event or timer,
-- the custom "EMOTE" line is blocked with "Interface action failed because
-- of an AddOn" (seen in game 2026-11-28, Era deDE; the CHEER emote itself
-- went through). So the line is armed and goes out on the player's next
-- key press (a hidden keyboard frame that propagates every key, so no key
-- is swallowed) or click into the world, which carry the hardware event.
-- Key press path CONFIRMED in game 2026-11-28 (/pettips cheertest, Era).

local CHEER_TARGET_NONE = "none" -- documented "aim at no one" target name
local TEXT_DELAY = 1             -- seconds between the cheer and arming the custom line

local known   -- { guid, level } of the pet as last read
local queued  -- { name, level } level-up waiting for combat to end
local pendingText -- custom emote waiting for the next key press / click
local keyCatcher  -- hidden keyboard frame, shown only while a line is pending

local function SendPending()
    if not pendingText or InCombatLockdown() then return end
    local text = pendingText
    pendingText = nil
    if keyCatcher then keyCatcher:Hide() end
    pcall(api.SendEmoteText, text)
end

-- Created out of combat only: EnableKeyboard / SetPropagateKeyboardInput
-- are restricted in combat on the newer engines. Show/Hide later is fine.
local function EnsureKeyCatcher()
    if keyCatcher or InCombatLockdown() then return end
    keyCatcher = CreateFrame("Frame", nil, UIParent)
    keyCatcher:Hide()
    keyCatcher:EnableKeyboard(true)
    keyCatcher:SetPropagateKeyboardInput(true)
    keyCatcher:SetScript("OnKeyDown", SendPending)
    if WorldFrame and WorldFrame.HookScript then
        WorldFrame:HookScript("OnMouseDown", SendPending)
    end
end

local function ArmText(text)
    pendingText = text -- a newer level-up replaces an unsent line
    EnsureKeyCatcher()
    if keyCatcher then keyCatcher:Show() end
end

local function Readable(value)
    return value ~= nil and not api.IsSecret(value)
end

-- guid, name, level of the current pet, or nil while any of it is not
-- readable (no pet, data not loaded yet, secret on Forever in combat)
local function ReadPet()
    if not UnitExists("pet") then return nil end
    local guid, name, level = UnitGUID("pet"), UnitName("pet"), UnitLevel("pet")
    if not (Readable(guid) and Readable(name) and Readable(level)) then return nil end
    if level <= 0 then return nil end
    return guid, name, level
end

local function Cheer(name, level)
    -- With the pet targeted the plain emote already reads "You cheer at
    -- <pet>."; otherwise aim at no one so the current target is untouched
    -- (no target name = the emote goes to whatever is targeted).
    local target = CHEER_TARGET_NONE
    if UnitIsUnit and UnitIsUnit("target", "pet") then target = nil end
    pcall(api.PerformEmote, "CHEER", target)
    C_Timer.After(TEXT_DELAY, function()
        ArmText(string.format(L["cheers for %s on reaching level %d!"], name, level))
    end)
end

local function Flush()
    -- a line armed while combat blocked the frame's creation gets it now
    if pendingText then ArmText(pendingText) end
    if not queued or InCombatLockdown() then return end
    local q = queued
    queued = nil
    Cheer(q.name, q.level)
end

-- Compares the pet with the last reading: same GUID and a higher level is
-- a level-up. Anything else (summon, swap, new tame) just takes a new
-- reading - unreadable moments are skipped and caught up on the next event.
function ns.PetCheerCheck()
    local guid, name, level = ReadPet()
    if guid then
        if known and known.guid == guid and level > known.level and ns.db.petCheer then
            queued = { name = name, level = level }
        end
        known = { guid = guid, level = level }
    end
    Flush()
end

-- /pettips cheertest: runs the level-up cheer for the current pet and level
-- (same path as a real level-up: waits for combat, then the custom line on
-- the next key press), ignoring the setting so it can be tried first
function ns.PetCheerTest()
    local guid, name, level = ReadPet()
    if not guid then
        print("|cffffd200PetTips:|r " .. L["No pet out - summon your pet first."])
        return
    end
    queued = { name = name, level = level }
    Flush()
end

ns.OnLogin(function()
    if ns.playerClass ~= "HUNTER" then return end
    local watcher = CreateFrame("Frame")
    watcher:RegisterUnitEvent("UNIT_LEVEL", "pet")
    watcher:RegisterUnitEvent("UNIT_PET", "player")
    watcher:RegisterEvent("PLAYER_REGEN_ENABLED")
    watcher:SetScript("OnEvent", ns.PetCheerCheck)
    ns.PetCheerCheck()
end)
