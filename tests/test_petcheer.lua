-- PetCheer.lua: cheer + custom emote when the hunter pet levels up.
local T = _G.PT_TEST
local test, assertEqual, assertTrue = T.test, T.assertEqual, T.assertTrue

local PET_GUID = "Pet-0-4410-0-1234-3619-0100000001"

-- boot a hunter with "Fluffy" (level 10) out; records every emote call.
-- opts: enabled (setting on, default true), flavor, chatInfo (give the
-- 1.15.9+ C_ChatInfo API instead of the legacy globals), class, locale
local function bootPet(opts)
    opts = opts or {}
    local calls = { emotes = {}, texts = {} }
    local B = T.boot(opts.class or "HUNTER", function(m)
        m.state.petFamily = "Cat"
        m.state.petGUID = PET_GUID
        m.state.petLevel = 10
        m.state.petName = "Fluffy"
        local baseUnitName = m.UnitName
        m.UnitName = function(u)
            if u == "pet" then return m.state.petName end
            return baseUnitName(u)
        end
        m.UnitIsUnit = function(a, b) return a == "target" and b == "pet" and m.state.targetIsPet or false end
        local function emote(token, target)
            calls.emotes[#calls.emotes + 1] = { token = token, target = target }
        end
        local function chat(text, chatType)
            calls.texts[#calls.texts + 1] = { text = text, chatType = chatType }
        end
        if opts.chatInfo then
            m.C_ChatInfo = { PerformEmote = emote, SendChatMessage = chat }
        else
            m.DoEmote = emote
            m.SendChatMessage = chat
        end
        if opts.locale then m.GetLocale = function() return opts.locale end end
        -- enabled: true = saved on, false = saved off, "default" = fresh install
        if opts.enabled == false then
            m.PetTipsDB = { petCheer = false }
        elseif opts.enabled ~= "default" then
            m.PetTipsDB = { petCheer = true }
        end
    end, opts.flavor)
    B.calls = calls
    return B
end

local function levelUp(B, level)
    B.m.state.petLevel = level
    B.m.Fire("UNIT_LEVEL", "pet")
end

-- a key press: every shown keyboard frame's OnKeyDown (the hardware event
-- SendChatMessage needs on the live clients)
local function pressKey(B)
    local snapshot = {}
    for i, f in ipairs(B.m.__frames) do snapshot[i] = f end
    for _, f in ipairs(snapshot) do
        if f.__shown and f.__scripts.OnKeyDown then f.__scripts.OnKeyDown(f, "W") end
    end
end

test("pet cheer: on by default on a fresh install", function()
    local B = bootPet({ enabled = "default" })
    assertEqual(B.ns.db.petCheer, true, "default is on")
    levelUp(B, 11)
    assertEqual(#B.calls.emotes, 1)
end)

test("pet cheer: switched off - a level-up stays silent", function()
    local B = bootPet({ enabled = false })
    assertEqual(B.ns.db.petCheer, false, "saved choice wins over the default")
    levelUp(B, 11)
    B.m.FlushTimers()
    pressKey(B)
    assertEqual(#B.calls.emotes, 0)
    assertEqual(#B.calls.texts, 0)
end)

test("pet cheer: level-up -> untargeted CHEER, then the custom emote naming the pet", function()
    local B = bootPet()
    levelUp(B, 11)
    assertEqual(#B.calls.emotes, 1, "one cheer")
    assertEqual(B.calls.emotes[1].token, "CHEER")
    assertEqual(B.calls.emotes[1].target, "none", "aimed at no one - current target untouched")
    assertEqual(#B.calls.texts, 0, "custom line comes a moment later")
    B.m.FlushTimers()
    assertEqual(#B.calls.texts, 0, "chat text waits for a hardware event (blocked from a timer)")
    pressKey(B)
    assertEqual(#B.calls.texts, 1)
    assertEqual(B.calls.texts[1].text, "cheers for Fluffy on reaching level 11!")
    assertEqual(B.calls.texts[1].chatType, "EMOTE")
end)

test("pet cheer: the same level again, a summon or a different pet do not cheer", function()
    local B = bootPet()
    B.m.Fire("UNIT_LEVEL", "pet") -- still 10
    B.m.Fire("UNIT_PET", "player")
    assertEqual(#B.calls.emotes, 0, "no level change")
    -- swap to another (higher) pet: new GUID = new reading, no cheer
    B.m.state.petGUID = "Pet-0-4410-0-1234-3619-0100000002"
    B.m.state.petName = "Rex"
    B.m.state.petLevel = 30
    B.m.Fire("UNIT_PET", "player")
    B.m.Fire("UNIT_LEVEL", "pet")
    assertEqual(#B.calls.emotes, 0, "pet swap is not a level-up")
    -- that pet levelling up does cheer
    levelUp(B, 31)
    assertEqual(#B.calls.emotes, 1)
    B.m.FlushTimers()
    pressKey(B)
    assertEqual(B.calls.texts[1].text, "cheers for Rex on reaching level 31!")
end)

test("pet cheer: waits for combat to end", function()
    local B = bootPet()
    B.m.state.combat = true
    levelUp(B, 11)
    assertEqual(#B.calls.emotes, 0, "nothing in combat")
    B.m.state.combat = false
    B.m.Fire("PLAYER_REGEN_ENABLED")
    assertEqual(#B.calls.emotes, 1, "cheer once combat is over")
    B.m.FlushTimers()
    pressKey(B)
    assertEqual(B.calls.texts[1].text, "cheers for Fluffy on reaching level 11!")
    B.m.Fire("PLAYER_REGEN_ENABLED")
    assertEqual(#B.calls.emotes, 1, "only once")
end)

test("pet cheer: custom line goes out once, on the next key press or world click", function()
    local B = bootPet()
    levelUp(B, 11)
    B.m.FlushTimers()
    pressKey(B)
    pressKey(B)
    assertEqual(#B.calls.texts, 1, "only once")
    levelUp(B, 12)
    B.m.FlushTimers()
    B.m.FireHooks(B.m.WorldFrame, "OnMouseDown", B.m.WorldFrame, "LeftButton")
    assertEqual(#B.calls.texts, 2, "a click into the world sends it too")
    assertEqual(B.calls.texts[2].text, "cheers for Fluffy on reaching level 12!")
end)

test("pet cheer: a key press in combat keeps the line for after the fight", function()
    local B = bootPet()
    levelUp(B, 11)
    B.m.FlushTimers()
    B.m.state.combat = true
    pressKey(B)
    assertEqual(#B.calls.texts, 0, "held in combat")
    B.m.state.combat = false
    B.m.Fire("PLAYER_REGEN_ENABLED")
    pressKey(B)
    assertEqual(#B.calls.texts, 1)
end)

test("pet cheer: line armed while combat blocks the key frame still goes out", function()
    local B = bootPet()
    levelUp(B, 11)
    B.m.state.combat = true -- the fight restarts within the cheer delay
    B.m.FlushTimers()
    pressKey(B)
    assertEqual(#B.calls.texts, 0)
    B.m.state.combat = false
    B.m.Fire("PLAYER_REGEN_ENABLED")
    pressKey(B)
    assertEqual(#B.calls.texts, 1)
end)

test("pet cheer: /pettips cheertest runs it for the current pet, setting off or not", function()
    local B = bootPet({ enabled = false })
    B.m.SlashCmdList.PETTIPS("cheertest")
    assertEqual(#B.calls.emotes, 1, "cheer")
    B.m.FlushTimers()
    pressKey(B)
    assertEqual(#B.calls.texts, 1)
    assertEqual(B.calls.texts[1].text, "cheers for Fluffy on reaching level 10!")
end)

test("pet cheer: pet targeted -> the plain emote goes to it", function()
    local B = bootPet()
    B.m.state.targetIsPet = true
    levelUp(B, 11)
    assertEqual(B.calls.emotes[1].target, nil, "no target name = 'You cheer at <pet>.'")
end)

test("pet cheer: uses C_ChatInfo when the client has it (1.15.9+, 2.5.6, Forever)", function()
    local B = bootPet({ chatInfo = true })
    levelUp(B, 11)
    B.m.FlushTimers()
    pressKey(B)
    assertEqual(#B.calls.emotes, 1)
    assertEqual(#B.calls.texts, 1)
end)

test("pet cheer: Forever - secret level in combat is caught up afterwards", function()
    local B = bootPet({ chatInfo = true, flavor = "Forever" })
    B.m.state.combat = true
    B.m.state.petLevel = 11
    B.m.state.secrets[11] = true
    B.m.Fire("UNIT_LEVEL", "pet")
    assertEqual(#B.calls.emotes, 0)
    B.m.state.secrets[11] = nil
    B.m.state.combat = false
    B.m.Fire("PLAYER_REGEN_ENABLED")
    assertEqual(#B.calls.emotes, 1, "level read after combat still counts")
end)

test("pet cheer: custom line follows the client language", function()
    local B = bootPet({ locale = "deDE" })
    levelUp(B, 11)
    B.m.FlushTimers()
    pressKey(B)
    assertEqual(B.calls.texts[1].text, "jubelt Fluffy zu: Stufe 11 erreicht!")
end)

test("pet cheer: warlocks are left alone", function()
    local B = bootPet({ class = "WARLOCK" })
    levelUp(B, 11)
    assertEqual(#B.calls.emotes, 0)
    assertTrue(B.ns.PetCheerCheck ~= nil, "module loaded")
end)
