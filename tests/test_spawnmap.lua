-- SpawnMap.lua: world map beast spawns from QuestieDB (mocked here - the
-- real library is never part of the test run, PetTips ships no spawn data).
local T = _G.PT_TEST
local test, assertEqual, assertTrue, assertFalse = T.test, T.assertEqual, T.assertTrue, T.assertFalse

-- a mocked world map canvas: just enough of MapCanvasMixin for a data
-- provider and our own pin pools (AcquirePin / RemoveAllPinsByTemplate)
local function installWorldMap(m)
    m.CreateFromMixins = function(...)
        local t = {}
        for i = 1, select("#", ...) do
            for k, v in pairs(select(i, ...)) do t[k] = v end
        end
        return t
    end
    m.Mixin = function(obj, ...)
        for i = 1, select("#", ...) do
            for k, v in pairs(select(i, ...)) do obj[k] = v end
        end
        return obj
    end
    m.CreateFramePool = function() return {} end
    m.MapCanvasDataProviderMixin = {
        GetMap = function(self) return self.owningMap end,
    }
    m.MapCanvasPinMixin = {
        GetMap = function(self) return self.owningMap end,
        SetPosition = function(self, x, y) self.__x, self.__y = x, y end,
    }
    local canvas = m.CreateFrame("Frame")
    canvas:SetSize(1000, 667)
    local container = m.CreateFrame("Frame")
    local map = m.CreateFrame("Frame", "WorldMapFrame")
    m.WorldMapFrame = map
    map.ScrollContainer = container
    map.pinPools, map.pins, map.providers, map.overlayFrames = {}, {}, {}, {}
    map.mapId = 1429
    map.GetCanvas = function() return canvas end
    map.GetCanvasContainer = function() return container end
    map.GetMapID = function(self) return self.mapId end
    map.AddDataProvider = function(self, provider)
        provider.owningMap = self
        self.providers[#self.providers + 1] = provider
    end
    map.AcquirePin = function(self, template, ...)
        local pool = self.pinPools[template]
        local pin = pool.createFunc()
        pin.pinTemplate, pin.owningMap = template, self
        pin:OnAcquired(...)
        self.pins[template] = self.pins[template] or {}
        table.insert(self.pins[template], pin)
        return pin
    end
    map.RemoveAllPinsByTemplate = function(self, template)
        for _, pin in ipairs(self.pins[template] or {}) do self.pinPools[template].resetFunc(nil, pin) end
        self.pins[template] = {}
    end
    map.PinCount = function(self, template) return #(self.pins[template] or {}) end
    return map
end

-- QuestieDB's consumer API as SpawnMap reads it: Npc.spawns + the ZoneDB
-- support tables (Lua source strings; the override wins)
local function installQuestieDB(m, spawnsByNpc)
    local calls = { contract = nil, name = nil }
    local lib = {
        Npc = { spawns = function(id) return spawnsByNpc[id] end },
        Support = {
            Get = function(name)
                if name ~= "ZoneDB" then return nil end
                return { private = {
                    areaIdToUiMapId = "return { [12] = 1429, [40] = 1436, [99] = 0 }",
                    areaIdToUiMapIdOverride = "return { [40] = 1437 }",
                } }
            end,
        },
    }
    m.GetLibQuestieDB = function(contract, name)
        calls.contract, calls.name = contract, name
        return lib
    end
    return calls
end

-- first taming rank that has beasts, plus its beasts
local function tamingRank(ns, skip)
    for _, ability in ipairs(ns.PET_ABILITIES) do
        for _, r in ipairs(ability.ranks) do
            local mobs = ns.MOBS_BY_SPELL[r.spell]
            if (r.src == "w" or r.src == "tw") and mobs and #mobs > 0 and ability.key ~= skip then
                return r, mobs
            end
        end
    end
end

local function bootMap(spawns, class, noQuestie)
    local calls
    local B = T.boot(class or "HUNTER", function(m)
        installWorldMap(m)
        if not noQuestie then calls = installQuestieDB(m, spawns or {}) end
    end)
    B.calls = calls
    B.map = B.m.WorldMapFrame
    return B
end

test("spawnmap: defaults track nothing and keep the map button on", function()
    local B = bootMap()
    local db = B.ns.db.spawnMap
    assertTrue(db.button, "button default on")
    assertTrue(db.shown, "shown default on")
    assertEqual(db.style, "both", "style default: markers and areas")
    assertEqual(next(db.spells), nil, "no ranks tracked")
    assertEqual(next(db.abilities), nil, "no abilities tracked")
    assertEqual(B.ns.SpawnMap.TrackedCount(), 0, "count")
end)

test("spawnmap: QuestieDB asked with the contract and our addon name", function()
    local B = bootMap()
    assertTrue(B.ns.SpawnMap.Available(), "available")
    assertEqual(B.calls.contract, 6, "contract")
    assertEqual(B.calls.name, "PetTips", "addon name")
end)

test("spawnmap: spawns mapped through ZoneDB, percent -> 0..1, instances and unknown zones skipped", function()
    local B
    B = bootMap(setmetatable({}, { __index = function()
        return {
            [12] = { { 50, 25 }, { -1, -1 } }, -- second = instance spawn
            [40] = { { 10, 20, 3 } },          -- override: 1436 -> 1437
            [99] = { { 1, 1 } },               -- maps to 0: skipped
            [77] = { { 5, 5 } },               -- unknown area: skipped
        }
    end }))
    local list = B.ns.SpawnMap._Spawns(123)
    assertEqual(#list, 2, "two usable spawns")
    local byMap = {}
    for _, s in ipairs(list) do byMap[s.map] = s end
    assertEqual(byMap[1429].x, 0.5, "x")
    assertEqual(byMap[1429].y, 0.25, "y")
    assertTrue(byMap[1437] ~= nil, "override wins")
    assertEqual(byMap[1436], nil, "base value replaced")
end)

test("spawnmap: toggling a rank tracks it and draws a marker per spawn of its beasts", function()
    local spawns = {}
    local B = T.boot("HUNTER", function(m)
        installWorldMap(m)
        installQuestieDB(m, spawns)
    end)
    local ns, map = B.ns, B.m.WorldMapFrame
    local r, mobs = tamingRank(ns)
    -- spread out: no two spawns close enough to merge into one marker
    for i, mob in ipairs(mobs) do
        local x, y = 5 + ((i - 1) % 6) * 15, 5 + math.floor((i - 1) / 6) * 30
        spawns[mob.npc] = { [12] = { { x, y }, { x, y + 12 } } }
    end
    map:Show()
    ns.SpawnMap.ToggleSpell(r.spell)
    assertTrue(ns.SpawnMap.IsTracked(r.spell), "tracked")
    assertEqual(ns.db.spawnMap.spells[r.spell], true, "stored")
    assertEqual(map:PinCount("PetTipsSpawnMarkerPin"), 2 * #mobs, "markers")
    local xs = {}
    for _, pin in ipairs(map.pins.PetTipsSpawnMarkerPin) do xs[pin.__x] = true end
    assertTrue(xs[0.05], "pin x")
    -- areas style swaps the pin type
    ns.db.spawnMap.style = "areas"
    ns.SpawnMap.Refresh()
    assertEqual(map:PinCount("PetTipsSpawnMarkerPin"), 0, "markers gone")
    assertEqual(map:PinCount("PetTipsSpawnAreaPin"), 2 * #mobs, "areas")
    -- hide all with the quick toggle
    ns.db.spawnMap.shown = false
    ns.SpawnMap.Refresh()
    assertEqual(map:PinCount("PetTipsSpawnAreaPin"), 0, "hidden")
    -- untrack
    ns.db.spawnMap.shown = true
    ns.SpawnMap.ToggleSpell(r.spell)
    assertFalse(ns.SpawnMap.IsTracked(r.spell), "untracked")
    assertEqual(ns.db.spawnMap.spells[r.spell], nil, "nothing stored")
    assertEqual(map:PinCount("PetTipsSpawnAreaPin"), 0, "no pins")
end)

test("spawnmap: other zones' spawns are not drawn, parent maps project through the zone rect", function()
    local spawns = {}
    local B = T.boot("HUNTER", function(m)
        installWorldMap(m)
        installQuestieDB(m, spawns)
        m.state.mapInfo[1429] = { parentMapID = 1415 }
        m.state.mapInfo[1415] = { parentMapID = 947 }
        m.C_Map.GetMapRectOnMap = function(mapId, onMap)
            if mapId == 1429 and onMap == 1415 then return 0.4, 0.6, 0.5, 0.7 end
        end
    end)
    local ns, map = B.ns, B.m.WorldMapFrame
    local r, mobs = tamingRank(ns)
    spawns[mobs[1].npc] = { [12] = { { 50, 50 } } }
    map:Show()
    map.mapId = 1437 -- a different zone
    ns.SpawnMap.ToggleSpell(r.spell)
    assertEqual(map:PinCount("PetTipsSpawnMarkerPin"), 0, "not on another zone")
    map.mapId = 1415 -- the continent
    ns.SpawnMap.Refresh()
    assertEqual(map:PinCount("PetTipsSpawnMarkerPin"), 1, "on the continent")
    local pin = map.pins.PetTipsSpawnMarkerPin[1]
    assertTrue(math.abs(pin.__x - 0.5) < 1e-9, "projected x")
    assertTrue(math.abs(pin.__y - 0.6) < 1e-9, "projected y")
end)

test("spawnmap: all ranks of an ability = the unlearned ones; a single rank can be excluded", function()
    local B = bootMap()
    local ns, SM = B.ns, B.ns.SpawnMap
    -- an ability with at least two taming ranks that have beasts
    local ability
    for _, a in ipairs(ns.PET_ABILITIES) do
        local n = 0
        for _, r in ipairs(a.ranks) do if SM.Trackable(r) then n = n + 1 end end
        if n >= 2 then ability = a break end
    end
    assertTrue(ability ~= nil, "fixture ability")
    local ranks = {}
    for _, r in ipairs(ability.ranks) do if SM.Trackable(r) then ranks[#ranks + 1] = r end end
    ns.chardb.knownTeach[ranks[1].spell] = true -- learned already
    SM.ToggleAbility(ability.key)
    assertTrue(SM.IsAbilityTracked(ability.key), "ability tracked")
    assertFalse(SM.IsTracked(ranks[1].spell), "learned rank not tracked")
    assertTrue(SM.IsTracked(ranks[2].spell), "unlearned rank tracked")
    SM.ToggleSpell(ranks[2].spell) -- exclude
    assertFalse(SM.IsTracked(ranks[2].spell), "excluded")
    assertEqual(ns.db.spawnMap.spells[ranks[2].spell], false, "stored as exclusion")
    SM.ToggleSpell(ranks[2].spell) -- back to the ability rule
    assertTrue(SM.IsTracked(ranks[2].spell), "re-included")
    assertEqual(ns.db.spawnMap.spells[ranks[2].spell], nil, "no explicit entry")
    -- the learned rank from the archive: explicit
    SM.ToggleSpell(ranks[1].spell)
    assertTrue(SM.IsTracked(ranks[1].spell), "learned rank tracked explicitly")
    SM.ToggleAbility(ability.key)
    assertFalse(SM.IsAbilityTracked(ability.key), "ability off")
    assertFalse(SM.IsTracked(ranks[1].spell), "single ranks reset with the ability")
    SM.ToggleSpell(ranks[2].spell)
    SM.ClearAll()
    assertEqual(SM.TrackedCount(), 0, "cleared")
end)

test("spawnmap: tooltip shows name, level range red when too low, taught ranks", function()
    local B = bootMap()
    local ns, m = B.ns, B.m
    local mob = { npc = 1, name = "Test Wolf", family = 1, minLevel = 20, maxLevel = 22, teaches = {} }
    local r = tamingRank(ns)
    mob.teaches = { r.spell }
    local owner = m.CreateFrame("Frame")
    -- capture the colors of the level line
    local levelColor
    m.GameTooltip.AddDoubleLine = function(_, left, _, r1, g1) levelColor = { left, r1, g1 } end
    -- too low for the whole range -> red
    m.state.playerLevel = 10
    ns.SpawnMap.ShowMobTooltip(owner, { mob = mob, spells = { r.spell } })
    assertEqual(m.GameTooltip.__lines[1], "Test Wolf", "name first")
    assertEqual(levelColor[1], "Level 20-22", "range")
    assertEqual(levelColor[3], 0.25, "red")
    -- inside the range -> orange, above it -> gold
    m.state.playerLevel = 21
    ns.SpawnMap.ShowMobTooltip(owner, { mob = mob, spells = { r.spell } })
    assertEqual(levelColor[3], 0.6, "orange")
    m.state.playerLevel = 60
    ns.SpawnMap.ShowMobTooltip(owner, { mob = mob, spells = { r.spell } })
    assertEqual(levelColor[3], 0.82, "gold")
    local taught = false
    for _, line in ipairs(m.GameTooltip.__lines) do
        if line:find("Spell" .. r.spell, 1, true) then taught = true end
    end
    assertTrue(taught, "taught rank listed")
end)

test("spawnmap: without QuestieDB the button stays, grayed, and draws nothing", function()
    local spawns = {}
    local B = bootMap(spawns, "HUNTER", true)
    local ns, map = B.ns, B.map
    assertFalse(ns.SpawnMap.Available(), "not available")
    local button = ns.SpawnMap._test.Button()
    assertTrue(button ~= nil and button:IsShown(), "button shown")
    local r = tamingRank(ns)
    map:Show()
    ns.SpawnMap.ToggleSpell(r.spell)
    assertEqual(map:PinCount("PetTipsSpawnMarkerPin"), 0, "no pins")
    -- left click prints the install hint instead of toggling
    local before = #B.m.__prints
    button:GetScript("OnClick")(button, "LeftButton")
    assertTrue(#B.m.__prints > before, "hint printed")
    assertTrue(B.m.__prints[#B.m.__prints]:find("QuestieDB", 1, true) ~= nil, "hint names QuestieDB")
    assertTrue(ns.db.spawnMap.shown, "shown untouched")
end)

test("spawnmap: left click toggles shown, option off hides the button", function()
    local B = bootMap()
    local ns = B.ns
    local button = ns.SpawnMap._test.Button()
    button:GetScript("OnClick")(button, "LeftButton")
    assertFalse(ns.db.spawnMap.shown, "hidden by click")
    button:GetScript("OnClick")(button, "LeftButton")
    assertTrue(ns.db.spawnMap.shown, "shown by click")
    ns.db.spawnMap.button = false
    ns.UpdateSpawnMap()
    assertFalse(button:IsShown(), "button hidden by the option")
end)

test("spawnmap: button sits below the overlay buttons at the map's top-right", function()
    local B = T.boot("HUNTER", function(m)
        local map = installWorldMap(m)
        installQuestieDB(m, {})
        local container = map.ScrollContainer
        for i, y in ipairs({ -2, -34 }) do
            local f = m.CreateFrame("Frame")
            f:SetSize(32, 32)
            f.GetPoint = function() return "TOPRIGHT", container, "TOPRIGHT", -4, y end
            map.overlayFrames[i] = f
        end
    end)
    local button = B.ns.SpawnMap._test.Button()
    local placed
    button.SetPoint = function(_, ...) placed = { ... } end
    B.m.WorldMapFrame:Hide()
    B.m.WorldMapFrame:Show()
    assertEqual(placed[5], -66, "below both buttons")
end)

test("spawnmap: warlocks get no map button and no tracking", function()
    local B = bootMap({}, "WARLOCK")
    assertEqual(B.ns.SpawnMap._test.Button(), nil, "no button")
    assertEqual(#B.map.providers, 0, "no provider")
    for _, a in ipairs(B.ns.PET_ABILITIES) do
        for _, r in ipairs(a.ranks) do
            assertFalse(B.ns.SpawnMap.Trackable(r), "not trackable")
        end
    end
end)

test("spawnmap: other classes get no map button and no pins", function()
    local B = bootMap(nil, "MAGE")
    assertEqual(B.ns.SpawnMap._test.Button(), nil, "no button")
    assertEqual(#B.map.providers, 0, "no provider")
    for _, a in ipairs(B.ns.PET_ABILITIES) do
        for _, r in ipairs(a.ranks) do
            assertFalse(B.ns.SpawnMap.Trackable(r), "not trackable")
        end
    end
end)

test("spawnmap: Era list rows show the track button on taming ranks only", function()
    local B = bootMap()
    local ns = B.ns
    local r = tamingRank(ns)
    local frames = B.m.__frames
    local before = #frames
    local parent = B.m.CreateFrame("Frame")
    local button = ns.CreateSpawnTrackButton(parent, 14)
    assertTrue(#frames > before, "created")
    button:SetEntry(r)
    assertTrue(button:IsShown(), "taming rank: shown")
    -- a trainer rank has no button
    for _, a in ipairs(ns.PET_ABILITIES) do
        for _, t in ipairs(a.ranks) do
            if t.src == "t" then
                button:SetEntry(t)
                assertFalse(button:IsShown(), "trainer rank: hidden")
                break
            end
        end
    end
    button:SetEntry(r)
    button:GetScript("OnClick")(button)
    assertTrue(ns.SpawnMap.IsTracked(r.spell), "click tracks")
    button:SetEntry(nil)
    assertFalse(button:IsShown(), "no entry: hidden")
end)

-- menu description mock: records every element, submenus nest
local function menuRecorder()
    local function node(label)
        local n = { label = label, children = {} }
        local function add(kind, text, isSelected)
            local child = node(text)
            child.kind, child.isSelected = kind, isSelected
            n.children[#n.children + 1] = child
            return child
        end
        function n:CreateTitle(t) return add("title", t) end
        function n:CreateCheckbox(t, sel) return add("checkbox", t, sel) end
        function n:CreateRadio(t, sel) return add("radio", t, sel) end
        function n:CreateButton(t) return add("button", t) end
        function n:CreateDivider() return add("divider") end
        function n:SetEnabled() end
        function n:Find(text)
            for _, c in ipairs(self.children) do if c.label == text then return c end end
        end
        return n
    end
    return node("root")
end

test("spawnmap: a known rank supersedes the lower ones - not tracked by all ranks, marked in the menu", function()
    local B = bootMap()
    local ns, SM = B.ns, B.ns.SpawnMap
    -- an ability with at least four trackable taming ranks
    local ability, ranks
    for _, a in ipairs(ns.PET_ABILITIES) do
        local list = {}
        for _, r in ipairs(a.ranks) do if SM.Trackable(r) then list[#list + 1] = r end end
        if #list >= 4 then ability, ranks = a, list break end
    end
    assertTrue(ability ~= nil, "fixture ability")
    -- the screenshot case: ranks 3 and 4 known, 1 and 2 not reported
    ns.chardb.knownTeach[ranks[3].spell] = true
    ns.chardb.knownTeach[ranks[4].spell] = true
    SM.ToggleAbility(ability.key)
    assertFalse(SM.IsTracked(ranks[1].spell), "rank below a known one: not tracked")
    assertFalse(SM.IsTracked(ranks[2].spell), "rank below a known one: not tracked")
    assertFalse(SM.IsTracked(ranks[3].spell), "known: not tracked")
    assertFalse(SM.IsTracked(ranks[4].spell), "known: not tracked")
    for i = 5, #ranks do assertTrue(SM.IsTracked(ranks[i].spell), "higher rank tracked") end

    local root = menuRecorder()
    SM.Menu(nil, root)
    local name = B.ns.api.GetSpellName(ability.ranks[1].spell)
    local sub
    for _, c in ipairs(root.children) do
        if c.kind == "button" and c.label:sub(-#name - 1) == " " .. name then sub = c end
    end
    assertTrue(sub ~= nil, "ability submenu")
    -- the ability's icon in front of its name
    local icon = B.ns.api.GetSpellIcon(ability.ranks[1].spell)
    assertEqual(sub.label:sub(1, 2 + #tostring(icon)), "|T" .. tostring(icon), "icon first")
    local labels = {}
    for _, c in ipairs(sub.children) do
        if c.kind == "checkbox" then labels[#labels + 1] = c.label end
    end
    -- "all ranks" + every taming rank, learned ones included
    assertTrue(#labels >= #ranks + 1, "every rank listed")
    local function labelOf(r)
        for _, l in ipairs(labels) do
            if l:find(string.format("Rank %d ", r.rank), 1, true) then return l end
        end
    end
    assertTrue(labelOf(ranks[3]):find("(known)", 1, true) ~= nil, "known marked")
    assertTrue(labelOf(ranks[1]):find("(superseded)", 1, true) ~= nil, "superseded marked")
    assertEqual(labelOf(ranks[5]):find("(known)", 1, true), nil, "open rank not marked known")
    assertEqual(labelOf(ranks[5]):find("(superseded)", 1, true), nil, "open rank not marked superseded")
end)

test("spawnmap: a newly learned rank leaves all-ranks tracking and the map redraws", function()
    local spawns = {}
    local B = T.boot("HUNTER", function(m)
        installWorldMap(m)
        installQuestieDB(m, spawns)
    end)
    local ns, map, SM = B.ns, B.m.WorldMapFrame, B.ns.SpawnMap
    local r, mobs = tamingRank(ns)
    for _, mob in ipairs(mobs) do spawns[mob.npc] = { [12] = { { 30, 40 } } } end
    -- only this rank's beasts get spawns; track the whole ability
    map:Show()
    SM.ToggleAbility(r.ability.key)
    assertTrue(SM.IsTracked(r.spell), "tracked before")
    assertTrue(map:PinCount("PetTipsSpawnMarkerPin") > 0, "pins before")
    -- the game reports the rank as learned (LEARNED_SPELL_IN_SKILL_LINE path)
    local event = (B.m.WOW_PROJECT_ID == 5) and "LEARNED_SPELL_IN_SKILL_LINE" or "LEARNED_SPELL_IN_TAB"
    B.m.Fire(event, r.spell)
    B.m.FlushTimers()
    assertTrue(ns.chardb.knownTeach[r.spell], "recorded as known")
    assertFalse(SM.IsTracked(r.spell), "no longer tracked")
    -- other tracked ranks may share beasts; none of the pins may be for this rank alone
    for _, pin in ipairs(map.pins.PetTipsSpawnMarkerPin or {}) do
        local onlyThis = #pin.track.spells == 1 and pin.track.spells[1] == r.spell
        assertFalse(onlyThis, "pin of the learned rank removed")
    end
end)

test("spawnmap: close markers of one ability merge, the tooltip lists every beast; both style draws both", function()
    local spawns = {}
    local B = T.boot("HUNTER", function(m)
        installWorldMap(m)
        installQuestieDB(m, spawns)
    end)
    local ns, map, SM = B.ns, B.m.WorldMapFrame, B.ns.SpawnMap
    local r, mobs = tamingRank(ns)
    assertTrue(#mobs >= 2, "fixture: two beasts")
    -- canvas 1000 wide, scale 1 -> merge radius 32 / 1000 = 3.2 % of the width
    spawns[mobs[1].npc] = { [12] = { { 50, 50 }, { 51, 50 }, { 80, 80 } } }
    spawns[mobs[2].npc] = { [12] = { { 50, 52 } } }
    map:Show()
    SM.ToggleSpell(r.spell)
    assertEqual(map:PinCount("PetTipsSpawnMarkerPin"), 2, "three close spawns -> one marker, + the far one")
    local cluster
    for _, pin in ipairs(map.pins.PetTipsSpawnMarkerPin) do
        if pin.track.members and #pin.track.members == 2 then cluster = pin end
    end
    assertTrue(cluster ~= nil, "merged marker holds both beasts")
    assertTrue(math.abs(cluster.__x - (0.50 + 0.51 + 0.50) / 3) < 1e-9, "marker in the middle")
    -- tooltip: both names
    cluster:OnMouseEnter()
    local names = {}
    for _, line in ipairs(B.m.GameTooltip.__lines) do names[line] = true end
    assertTrue(names[mobs[1].name] and names[mobs[2].name], "both beasts in the tooltip")
    -- zoomed in 4x: the radius shrinks, the close neighbours split
    map.GetCanvasScale = function() return 4 end
    SM.Refresh()
    assertEqual(map:PinCount("PetTipsSpawnMarkerPin"), 4, "split when zoomed in")
    map.GetCanvasScale = function() return 1 end
    -- both: one area per spawn under the clustered markers
    ns.db.spawnMap.style = "both"
    SM.Refresh()
    assertEqual(map:PinCount("PetTipsSpawnAreaPin"), 4, "areas unmerged")
    assertEqual(map:PinCount("PetTipsSpawnMarkerPin"), 2, "markers merged")
end)
