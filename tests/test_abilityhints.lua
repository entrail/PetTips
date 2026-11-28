-- AbilityHints.lua: better-rank hints when the hunter pet uses an ability.
-- Real Vanilla data: Bite (taming) 17253 r1 L1 1TP, 17255 r2 L8 4TP,
-- 17256 r3 L16 7TP; Growl (trainer) 2649 r1 L1, 14916 r2 L10, 14917 r3 L20.
-- Spell names in the mock are "Spell<id>".
local T = _G.PT_TEST
local test, assertEqual, assertTrue = T.test, T.assertEqual, T.assertTrue

-- level-10 hunter in Dun Morogh with a level-10 cat; Beast Training synced
local function bootHunter(opts)
    opts = opts or {}
    local B = T.boot(opts.class or "HUNTER", function(m)
        m.state.petFamily = "Cat"
        m.state.petLevel = opts.petLevel or 10
        m.state.playerLevel = 10
        m.state.tpTotal = opts.tp or 20
        m.state.mapId = 1426
        m.state.mapInfo[1426] = { name = "Dun Morogh", mapType = 3 }
        m.state.mapInfo[1429] = { name = "Elwynn Forest", mapType = 3 }
        m.state.mapInfo[1432] = { name = "Loch Modan", mapType = 3 }
        m.state.mapInfo[1436] = { name = "Westfall", mapType = 3 }
        m.PetTipsCharDB = { scannedBeastTraining = not opts.unsynced, knownTeach = {} }
        if opts.off then m.PetTipsDB = { abilityHints = false } end
    end)
    return B
end

local function cast(B, spellId, unit)
    B.m.Fire("UNIT_SPELLCAST_SUCCEEDED", unit or "pet", "Cast-guid", spellId)
end

-- the PetTips chat lines printed so far
local function hints(B)
    local out = {}
    for _, line in ipairs(B.m.__prints) do
        if line:find("PetTips|r: ", 1, true) then out[#out + 1] = line end
    end
    return out
end

test("ability hints: on by default", function()
    local B = T.boot("HUNTER")
    assertEqual(B.ns.db.abilityHints, true)
end)

test("ability hints: taming rank -> names a beast to tame, the one in the current zone first", function()
    local B = bootHunter()
    cast(B, 17253) -- Bite 1
    local h = hints(B)
    assertEqual(#h, 1, "one hint")
    assertTrue(h[1]:find("Spell17253 Rank 2: tame Timber (level 10, Dun Morogh) to learn it", 1, true) ~= nil, h[1])
    assertTrue(h[1]:find("more beasts in the training list", 1, true) ~= nil, "mentions the others")
end)

test("ability hints: a rank the hunter can teach -> Beast Training now, with TP", function()
    local B = bootHunter()
    B.ns.chardb.knownTeach[17255] = true
    cast(B, 17253)
    local h = hints(B)
    assertEqual(#h, 1)
    assertTrue(h[1]:find("Spell17253 Rank 2: you can teach it to your pet now (Beast Training, 4 TP).", 1, true) ~= nil, h[1])
end)

test("ability hints: teachable but not enough training points says so", function()
    local B = bootHunter({ tp = 2 })
    B.ns.chardb.knownTeach[17255] = true
    cast(B, 17253)
    local h = hints(B)
    assertTrue(h[1]:find("once your pet has 4 training points (2 free)", 1, true) ~= nil, h[1])
end)

test("ability hints: the pet already knows a higher rank -> old rank on its bar", function()
    local B = bootHunter()
    B.m.state.petKnown[17253] = true
    B.m.state.petKnown[17255] = true
    cast(B, 17253)
    local h = hints(B)
    assertTrue(h[1]:find("Your pet used Spell17253 (Rank 1) - it already knows Rank 2!", 1, true) ~= nil, h[1])
end)

test("ability hints: trainer rank -> pet trainer, highest rank the pet level allows", function()
    local B = bootHunter({ petLevel = 20 })
    B.m.state.playerLevel = 20
    cast(B, 2649) -- Growl 1
    local h = hints(B)
    assertEqual(#h, 1)
    assertTrue(h[1]:find("Spell2649 Rank 3 is available at a pet trainer.", 1, true) ~= nil, h[1])
end)

test("ability hints: a higher trainer rank beats a lower teachable one", function()
    local B = bootHunter({ petLevel = 20 })
    B.m.state.playerLevel = 20
    B.ns.chardb.knownTeach[14916] = true -- Growl 2 known, Growl 3 not
    cast(B, 2649)
    assertTrue(hints(B)[1]:find("Rank 3 is available at a pet trainer", 1, true) ~= nil)
end)

test("ability hints: nothing above the pet's level, nothing at the top rank", function()
    local B = bootHunter({ petLevel = 7 })
    cast(B, 17253) -- Bite 2 needs pet level 8
    assertEqual(#hints(B), 0, "pet level too low")
    local B2 = bootHunter({ petLevel = 20 })
    B2.m.state.playerLevel = 20
    cast(B2, 17256) -- Bite 3 is the highest rank in reach
    assertEqual(#hints(B2), 0, "already the best rank")
end)

test("ability hints: trainer/taming hints wait for the Beast Training sync", function()
    local B = bootHunter({ unsynced = true })
    cast(B, 17253)
    assertEqual(#hints(B), 0, "known list incomplete - no 'go and learn it' hint")
    B.ns.chardb.knownTeach[17255] = true
    cast(B, 17253)
    assertEqual(#hints(B), 1, "a known teach rank still hints")
end)

test("ability hints: throttled per ability, a changed hint comes through", function()
    local B = bootHunter()
    cast(B, 17253)
    cast(B, 17253)
    assertEqual(#hints(B), 1, "autocast does not spam")
    B.ns.chardb.knownTeach[17255] = true -- learned it meanwhile: new hint
    cast(B, 17253)
    assertEqual(#hints(B), 2)
    cast(B, 17253)
    assertEqual(#hints(B), 2)
    B.m.state.now = 601
    cast(B, 17253)
    assertEqual(#hints(B), 3, "again after 10 minutes")
end)

test("ability hints: setting off, player casts, unknown spells and warlocks stay silent", function()
    local B = bootHunter({ off = true })
    cast(B, 17253)
    assertEqual(#hints(B), 0, "setting off")
    local B2 = bootHunter()
    cast(B2, 17253, "player")
    cast(B2, 12345)
    assertEqual(#hints(B2), 0, "not a pet ability cast")
    local B3 = bootHunter({ class = "WARLOCK" })
    cast(B3, 17253)
    assertEqual(#hints(B3), 0, "warlocks")
end)

test("ability hints: Forever - secret spell id in combat is skipped", function()
    local B = T.boot("HUNTER", function(m)
        m.state.petFamily = "Cat"
        m.state.petLevel = 10
        m.PetTipsCharDB = { scannedBeastTraining = true, knownTeach = {} }
    end, "Forever")
    B.m.state.secrets[17253] = true
    cast(B, 17253)
    assertEqual(#hints(B), 0)
end)
