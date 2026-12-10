local ADDON_NAME, ns = ...
local L = ns.L
local api = ns.api

-- World map: where the beasts that teach the tracked taming ranks spawn
-- (hunters only, all clients). Requested 2026-12-10.
--
-- DATA: spawn positions come from the QuestieDB addon AT RUNTIME, through
-- its public consumer API (GetLibQuestieDB(contract, addonName) ->
-- lib.Npc.spawns(npcId) = { [AreaID] = { {x, y, phase?}, ... } }, x/y in
-- percent; AreaID -> uiMapID from lib.Support.Get("ZoneDB").private
-- .areaIdToUiMapId (+ ...Override), both stored as Lua source strings -
-- the way Questie's own ZoneDB reads them). PetTips ships NO spawn data:
-- QuestieDB's LICENSE.md treats its content as "all rights reserved" when
-- in doubt, so never copy it into this addon. Forever data is already in
-- Forever map coordinates (Questie never applies lib.EraToForever).
-- Without QuestieDB the feature is inert: the map button shows grayed out
-- with a hint, the list's track buttons too.
--
-- MAP: pins through the world map's own canvas (MapCanvasDataProviderMixin
-- + MapCanvasPinMixin, own pin pools registered in WorldMapFrame.pinPools
-- - the HereBeDragons-Pins pattern Questie uses on every client incl.
-- Forever). Markers = the ability icon, constant size; areas = a soft
-- circle per spawn sized in map units (overlapping circles merge into the
-- Blizzard-like quest-area look). Zone maps show their spawns, parent maps
-- (continent) the spawns of their child zones via C_Map.GetMapRectOnMap.
-- Instance spawns (-1, -1) are skipped.
--
-- TRACKING (PetTipsDB.spawnMap, account-wide): spells[spellId] = true
-- (tracked) / false (excluded from its ability's "all ranks"); abilities
-- [key] = true tracks every rank of that ability the hunter has not
-- learned yet (knownTeach). Nothing is tracked by default.

local SM = {}
ns.SpawnMap = SM

local QUESTIEDB_CONTRACT = 6
local PIN_MARKER, PIN_AREA = "PetTipsSpawnMarkerPin", "PetTipsSpawnAreaPin"
local AREA_TEXTURE = "Interface\\AddOns\\PetTips\\Textures\\spawn-area"
local AREA_SIZE = 0.04 -- circle diameter as a fraction of its zone map's width
-- marker pin size in px at map scale 1 (scaling limits stretch it to 1.2x);
-- drawn like the map button: round icon in the minimap tracking rim
local MARKER_SIZE = 20
-- icon diameter in the button's 31px units: 17 = the button's full rim,
-- larger covers more of the rim's inside (thinner rim; ~25 = hairline)
local MARKER_ICON = 23
-- centre of the ring in MiniMap-TrackingBorder, as a fraction of the
-- texture's size (LibDBIcon: 50px rim centred on a 31px button = 15.5/50)
local RIM_CENTER = 0.31
-- markers of one ability closer than this on screen merge into one (pin
-- size 20-24 px): the map stays readable, zooming in splits them again
local CLUSTER_PX = 32
local MAX_TOOLTIP_MOBS = 6
local TRACK_ICON = "Interface\\Icons\\INV_Misc_Map_01"
local BUTTON_ICON = "Interface\\Icons\\Ability_Hunter_BeastTaming"
local QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"
-- area tints, one per tracked ability (in tracking order)
local AREA_COLORS = {
    { 1.00, 0.45, 0.10 }, { 0.20, 0.75, 1.00 }, { 0.55, 1.00, 0.25 }, { 1.00, 0.30, 0.70 },
    { 1.00, 0.90, 0.20 }, { 0.70, 0.45, 1.00 }, { 0.20, 1.00, 0.80 }, { 1.00, 0.55, 0.55 },
}

local function DB() return ns.db.spawnMap end

-- ---------------------------------------------------------------- QuestieDB

local qdb, qdbTried, zoneToUiMap
local spawnCache = {}

local function DecodeTable(src)
    if type(src) == "table" then return src end
    if type(src) ~= "string" then return nil end
    local chunk = loadstring(src)
    if not chunk then return nil end
    local ok, t = pcall(chunk)
    if ok and type(t) == "table" then return t end
end

local function LoadZoneMap(lib)
    local support = lib.Support and lib.Support.Get and lib.Support.Get("ZoneDB")
    local private = type(support) == "table" and support.private
    if type(private) ~= "table" then return nil end
    local base = DecodeTable(private.areaIdToUiMapId)
    if not base then return nil end
    local map = {}
    for areaId, uiMapId in pairs(base) do map[areaId] = uiMapId end
    local override = DecodeTable(private.areaIdToUiMapIdOverride)
    if override then
        for areaId, uiMapId in pairs(override) do map[areaId] = uiMapId end
    end
    return map
end

-- the library, or nil (not installed / unusable); resolved once
function SM.QuestieDB()
    if qdbTried then return qdb end
    qdbTried = true
    local ok, lib = pcall(function()
        if type(GetLibQuestieDB) == "function" then
            return GetLibQuestieDB(QUESTIEDB_CONTRACT, ADDON_NAME)
        end
        return _G.LibQuestieDB -- releases before the contract API
    end)
    if not ok or type(lib) ~= "table" or type(lib.Npc) ~= "table" or type(lib.Npc.spawns) ~= "function" then
        return nil
    end
    local zoneOk, map = pcall(LoadZoneMap, lib)
    if not zoneOk or not map then return nil end
    zoneToUiMap, qdb = map, lib
    return qdb
end

function SM.Available() return SM.QuestieDB() ~= nil end

-- cheap presence check for the options text (no zone map decode)
function SM.QuestieDBLoaded()
    return type(GetLibQuestieDB) == "function" or type(_G.LibQuestieDB) == "table"
end

-- { { map = uiMapID, x = 0..1, y = 0..1 }, ... } or nil
local function Spawns(npcId)
    local cached = spawnCache[npcId]
    if cached ~= nil then return cached or nil end
    local list = false
    local lib = SM.QuestieDB()
    if lib then
        local ok, spawns = pcall(lib.Npc.spawns, npcId)
        if ok and type(spawns) == "table" then
            list = {}
            for areaId, coords in pairs(spawns) do
                local uiMapId = zoneToUiMap[areaId]
                if type(uiMapId) == "number" and uiMapId > 0 and type(coords) == "table" then
                    for _, c in ipairs(coords) do
                        local x, y = c[1], c[2]
                        if type(x) == "number" and type(y) == "number" and x >= 0 and y >= 0 then
                            list[#list + 1] = { map = uiMapId, x = x / 100, y = y / 100 }
                        end
                    end
                end
            end
        end
    end
    spawnCache[npcId] = list
    return list or nil
end
SM._Spawns = Spawns

-- ---------------------------------------------------------------- tracking

local function IsTamingRank(entry)
    return entry.src == "w" or entry.src == "tw"
end

local function HasBeasts(spellId)
    local mobs = ns.MOBS_BY_SPELL and ns.MOBS_BY_SPELL[spellId]
    return mobs ~= nil and #mobs > 0
end

local function Known(spellId)
    return ns.chardb and ns.chardb.knownTeach[spellId] and true or false
end

-- nothing left to learn from this rank: known, or below a known rank of
-- the same ability (Bite 1 is worthless once Bite 4 is known - and the
-- Forever sync may not even report the lower ranks)
local function Superseded(entry)
    for _, r in ipairs(entry.ability.ranks) do
        if r.rank > entry.rank and Known(r.spell) then return true end
    end
    return false
end

local function Done(entry)
    return Known(entry.spell) or Superseded(entry)
end
SM._Done = Done

-- the whole feature is hunter-only: no button, pins or list buttons on
-- any other class (class token, locale-safe)
local function IsHunter() return ns.playerClass == "HUNTER" end

-- can this rank be tracked at all (hunter, taming rank, a beast known)?
function SM.Trackable(entry)
    return IsHunter() and entry ~= nil and IsTamingRank(entry) and HasBeasts(entry.spell)
end

function SM.IsTracked(spellId)
    local db = DB()
    local explicit = db.spells[spellId]
    if explicit ~= nil then return explicit end
    local entry = ns.ABILITY_BY_SPELL and ns.ABILITY_BY_SPELL[spellId]
    return entry ~= nil and db.abilities[entry.ability.key] == true and not Done(entry)
        and SM.Trackable(entry) or false
end

function SM.IsAbilityTracked(key) return DB().abilities[key] == true end

-- the map follows every list refresh (hook at login) - that is also how
-- it learns about newly known ranks: every knownTeach change in
-- KnownTraining.lua ends in ns.RefreshTrainingList()
local followsList = false
local function Changed()
    if not followsList and SM.Refresh then SM.Refresh() end
    if ns.RefreshTrainingList then ns.RefreshTrainingList() end
end

-- one rank on/off; a rank of an "all ranks" ability is excluded, not dropped
function SM.ToggleSpell(spellId)
    local db = DB()
    local entry = ns.ABILITY_BY_SPELL[spellId]
    local viaAbility = entry and db.abilities[entry.ability.key] and not Done(entry)
    -- (no "x and false or nil": that is always nil)
    if SM.IsTracked(spellId) then
        if viaAbility then db.spells[spellId] = false else db.spells[spellId] = nil end
    else
        if viaAbility then db.spells[spellId] = nil else db.spells[spellId] = true end
    end
    Changed()
end

-- "all ranks" of an ability on/off; both directions reset its single ranks
function SM.ToggleAbility(key)
    local db = DB()
    db.abilities[key] = (not db.abilities[key]) or nil
    for _, ability in ipairs(ns.PET_ABILITIES) do
        if ability.key == key then
            for _, r in ipairs(ability.ranks) do db.spells[r.spell] = nil end
        end
    end
    Changed()
end

function SM.ClearAll()
    local db = DB()
    db.spells, db.abilities = {}, {}
    Changed()
end

function SM.TrackedCount()
    local n = 0
    for _, ability in ipairs(ns.PET_ABILITIES or {}) do
        for _, r in ipairs(ability.ranks) do
            if SM.IsTracked(r.spell) then n = n + 1 end
        end
    end
    return n
end

-- npcId -> { mob = m, spells = { tracked spellIds it teaches }, color = {r,g,b} }
function SM.TrackedMobs()
    local mobs, colorIndex = {}, 0
    for _, ability in ipairs(ns.PET_ABILITIES or {}) do
        local color
        for _, r in ipairs(ability.ranks) do
            if SM.IsTracked(r.spell) then
                if not color then
                    colorIndex = colorIndex + 1
                    color = AREA_COLORS[(colorIndex - 1) % #AREA_COLORS + 1]
                end
                for _, m in ipairs(ns.MOBS_BY_SPELL[r.spell] or {}) do
                    local t = mobs[m.npc]
                    if not t then
                        t = { mob = m, spells = {}, color = color }
                        mobs[m.npc] = t
                    end
                    t.spells[#t.spells + 1] = r.spell
                end
            end
        end
    end
    return mobs
end

-- ---------------------------------------------------------------- tooltips

local function RankLabel(entry)
    local name = api.GetSpellName(entry.spell) or ("spell " .. entry.spell)
    if #entry.ability.ranks > 1 then name = name .. " " .. string.format(L["Rank %d"], entry.rank) end
    return name
end

-- name, level range (red when the hunter is too low to tame it, orange
-- when only part of the range is), family, every rank it teaches
local function AddMobLines(tip, t)
    local m = t.mob
    tip:AddLine(ns.GetMobName(m) or m.name, 1, 1, 1)
    local minLevel, maxLevel = m.minLevel or m.maxLevel or 0, m.maxLevel or m.minLevel or 0
    local range = (minLevel == maxLevel) and tostring(minLevel) or (minLevel .. "-" .. maxLevel)
    local playerLevel = UnitLevel("player") or 0
    local r, g, b = 1, 0.82, 0
    if playerLevel < (m.minLevel or 0) then
        r, g, b = 1, 0.25, 0.25
    elseif playerLevel < (m.maxLevel or 0) then
        r, g, b = 1, 0.6, 0.2
    end
    local family = ns.PET_FAMILIES and ns.PET_FAMILIES[m.family]
    tip:AddDoubleLine(string.format(L["Level %s"], range), family or "", r, g, b, 0.8, 0.8, 0.8)
    for _, spellId in ipairs(m.teaches or {}) do
        local entry = ns.ABILITY_BY_SPELL[spellId]
        if entry then
            local text = RankLabel(entry)
            if ns.IsRankUnverified(m, spellId) then text = text .. " |cff909090?|r" end
            if SM.IsTracked(spellId) then text = "|T" .. TRACK_ICON .. ":0|t " .. text end
            if Known(spellId) then
                tip:AddLine(text, 0.2, 1, 0.2)
            else
                tip:AddLine(text, 1, 0.3, 0.3)
            end
        end
    end
end

-- t = one tracked mob, or a marker cluster ({ members = { t, ... } })
function SM.ShowMobTooltip(owner, t)
    local tip = GameTooltip
    tip:SetOwner(owner, "ANCHOR_RIGHT")
    local members = t.members or { t }
    for i, member in ipairs(members) do
        if i > MAX_TOOLTIP_MOBS then
            tip:AddLine(string.format(L["+%d more"], #members - MAX_TOOLTIP_MOBS), 0.6, 0.6, 0.6)
            break
        end
        if i > 1 then tip:AddLine(" ") end
        AddMobLines(tip, member)
    end
    tip:Show()
end

-- ---------------------------------------------------------------- list buttons

-- the small map button on a taming rank row (Era list + Forever book);
-- tipFn returns the tooltip frame to use (Forever's gamepad overlay has
-- its own)
function ns.CreateSpawnTrackButton(parent, size, tipFn)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(size, size)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetAllPoints()
    button.icon:SetTexture(TRACK_ICON)
    button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local function Tip() return (tipFn and tipFn()) or GameTooltip end
    function button:SetEntry(entry)
        self.entry = entry
        local show = DB().button and SM.Trackable(entry)
        self:SetShown(show and true or false)
        if not show then return end
        local tracked = SM.IsTracked(entry.spell)
        self.icon:SetDesaturated(not SM.Available())
        self:SetAlpha(tracked and 1 or 0.35)
    end
    button:SetScript("OnClick", function(self)
        if not self.entry then return end
        SM.ToggleSpell(self.entry.spell)
        self:SetEntry(self.entry)
        if self:IsMouseOver() then self:GetScript("OnEnter")(self) end
    end)
    button:SetScript("OnEnter", function(self)
        if not self.entry then return end
        local tip = Tip()
        tip:SetOwner(self, "ANCHOR_RIGHT")
        tip:SetText(SM.IsTracked(self.entry.spell) and L["Tracked on the world map - click to stop"]
            or L["Track on the world map: where the beasts that teach it spawn"], 1, 1, 1, 1, true)
        if not SM.Available() then
            tip:AddLine(L["Needs the QuestieDB addon - install it to see where beasts spawn."], 1, 0.3, 0.3, true)
        end
        tip:Show()
    end)
    button:SetScript("OnLeave", function(self)
        local tip = Tip()
        if tip:IsOwned(self) then tip:Hide() end
    end)
    button:Hide()
    return button
end

-- ---------------------------------------------------------------- map pins

local provider, button

local function IsAncestor(ancestor, mapId)
    local info = C_Map.GetMapInfo(mapId)
    for _ = 1, 10 do
        local parent = info and info.parentMapID
        if not parent or parent == 0 then return false end
        if parent == ancestor then return true end
        info = C_Map.GetMapInfo(parent)
    end
    return false
end

-- a spawn's position on the shown map: its own zone map, or a parent map
-- (continent) via the zone's rectangle on it; + the zone's width there
local rectCache = {}
local function Project(spawn, mapId)
    if spawn.map == mapId then return spawn.x, spawn.y, 1 end
    local key = spawn.map * 100000 + mapId
    local rect = rectCache[key]
    if rect == nil then
        rect = false
        if C_Map.GetMapRectOnMap and IsAncestor(mapId, spawn.map) then
            local ok, left, right, top, bottom = pcall(C_Map.GetMapRectOnMap, spawn.map, mapId)
            if ok and left and right and top and bottom and right > left and bottom > top then
                rect = { left, right, top, bottom }
            end
        end
        rectCache[key] = rect
    end
    if not rect then return nil end
    return rect[1] + spawn.x * (rect[2] - rect[1]), rect[3] + spawn.y * (rect[4] - rect[3]), rect[2] - rect[1]
end
SM._Project = Project

local function AllUnverified(t)
    if t.members then
        for _, member in ipairs(t.members) do
            if not AllUnverified(member) then return false end
        end
        return true
    end
    for _, spellId in ipairs(t.spells) do
        if not ns.IsRankUnverified(t.mob, spellId) then return false end
    end
    return true
end

-- pin mixins: built at Setup (the MapCanvas mixins may load after us);
-- OnLoad is called by our pool's createFunc - Blizzard's AcquirePin does
-- not call it for a non-template pool (HereBeDragons calls it nowhere)
local MarkerPin, AreaPin
-- areas one level below the markers ("both" style) where the client has
-- that level (Retail engine; WhatsTraining draws its spawn areas there)
local areaLevel = "PIN_FRAME_LEVEL_AREA_POI"
local function PickAreaLevel()
    local manager = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
    if type(manager) ~= "table" or not manager.GetValidFrameLevel then return end
    local ok1, low = pcall(manager.GetValidFrameLevel, manager, "PIN_FRAME_LEVEL_MAP_HIGHLIGHT")
    local ok2, poi = pcall(manager.GetValidFrameLevel, manager, "PIN_FRAME_LEVEL_AREA_POI")
    if ok1 and ok2 and type(low) == "number" and type(poi) == "number" and low < poi then
        areaLevel = "PIN_FRAME_LEVEL_MAP_HIGHLIGHT"
    end
end

local function BuildMixins()
    MarkerPin = CreateFromMixins(MapCanvasPinMixin)
    function MarkerPin:OnLoad()
        if self.loaded then return end -- in case a client's AcquirePin calls it too
        self.loaded = true
        self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI")
        self:SetScalingLimits(1, 1.0, 1.2)
        -- the map button's minimap-button look (round, gold rim), its
        -- 31px geometry scaled down to MARKER_SIZE
        local s = MARKER_SIZE / 31
        self:SetSize(MARKER_SIZE, MARKER_SIZE)
        local border = self:CreateTexture(nil, "OVERLAY", nil, 0)
        border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
        border:SetSize(53 * s, 53 * s)
        border:SetPoint("TOPLEFT")
        -- the ring's centre sits at RIM_CENTER of the rim texture on both
        -- axes (LibDBIcon geometry); the button's old 7,-6 icon offset is
        -- ~1px off it (seen in game 2026-12-10: icon too high and left)
        local c = RIM_CENTER * 53 * s
        local background = self:CreateTexture(nil, "BACKGROUND")
        background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
        background:SetSize(20 * s, 20 * s)
        background:SetPoint("CENTER", border, "TOPLEFT", c, -c)
        -- slimmer rim than the button's: the icon is round-masked, drawn
        -- ABOVE the rim and wider than its hole, so it covers the rim's
        -- inner part (MARKER_ICON = icon diameter on the 31px button scale,
        -- the button's own is 17)
        local masked = self.CreateMaskTexture ~= nil
        local d = (masked and MARKER_ICON or 17) * s
        self.icon = self:CreateTexture(nil, "OVERLAY", nil, 1)
        self.icon:SetSize(d, d)
        self.icon:SetPoint("CENTER", border, "TOPLEFT", c, -c)
        self.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        if masked then
            local mask = self:CreateMaskTexture()
            mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask",
                "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            mask:SetAllPoints(self.icon)
            self.icon:AddMaskTexture(mask)
        end
    end
    function MarkerPin:OnAcquired(t, x, y)
        self.track = t
        self.icon:SetTexture(api.GetSpellIcon(t.spells[1]) or QUESTION_MARK)
        self:SetAlpha(AllUnverified(t) and 0.6 or 1)
        self:SetPosition(x, y)
    end
    function MarkerPin:OnMouseEnter() if self.track then SM.ShowMobTooltip(self, self.track) end end
    function MarkerPin:OnMouseLeave() GameTooltip:Hide() end
    -- protected in combat on the Retail engine (HereBeDragons does the same)
    MarkerPin.SetPassThroughButtons = function() end

    -- area: no scaling limits = canvas units, it zooms with the map
    AreaPin = CreateFromMixins(MapCanvasPinMixin)
    function AreaPin:OnLoad()
        if self.loaded then return end -- in case a client's AcquirePin calls it too
        self.loaded = true
        self:UseFrameLevelType(areaLevel)
        self.texture = self:CreateTexture(nil, "BACKGROUND")
        self.texture:SetAllPoints()
        self.texture:SetTexture(AREA_TEXTURE)
    end
    function AreaPin:OnAcquired(t, x, y, width)
        self.track = t
        local canvasWidth = self:GetMap():GetCanvas():GetWidth() or 0
        local size = math.max(8, canvasWidth * AREA_SIZE * (width or 1))
        self:SetSize(size, size)
        -- hover only on the circle's core
        local inset = size * 0.3
        self:SetHitRectInsets(inset, inset, inset, inset)
        local c = t.color or AREA_COLORS[1]
        self.texture:SetVertexColor(c[1], c[2], c[3], AllUnverified(t) and 0.25 or 0.4)
        self:SetPosition(x, y)
    end
    AreaPin.OnMouseEnter = MarkerPin.OnMouseEnter
    AreaPin.OnMouseLeave = MarkerPin.OnMouseLeave
    AreaPin.SetPassThroughButtons = MarkerPin.SetPassThroughButtons
end

local function RegisterPool(template, mixin)
    local canvas = WorldMapFrame:GetCanvas()
    local pool
    if CreateUnsecuredRegionPoolInstance then
        pool = CreateUnsecuredRegionPoolInstance(template)
    else
        pool = CreateFramePool("FRAME")
    end
    pool.parent = canvas
    pool.createFunc = function()
        local frame = CreateFrame("Frame", nil, canvas)
        frame:SetSize(1, 1)
        Mixin(frame, mixin)
        frame:OnLoad()
        -- hover only: clicks fall through to the map
        if frame.SetMouseClickEnabled then
            frame:SetMouseClickEnabled(false)
            frame:SetMouseMotionEnabled(true)
        else
            frame:EnableMouse(true)
        end
        return frame
    end
    pool.resetFunc = function(_, pin)
        pin:Hide()
        pin:ClearAllPoints()
        pin.track = nil
        pin.pinTemplate = nil
        pin.owningMap = nil
    end
    pool.creationFunc, pool.resetterFunc = pool.createFunc, pool.resetFunc
    WorldMapFrame.pinPools[template] = pool
end

local function Active()
    local db = DB()
    return IsHunter() and db.button and db.shown and SM.Available()
end

local function CreateProvider()
    provider = CreateFromMixins(MapCanvasDataProviderMixin)
    function provider:RemoveAllData()
        local map = self:GetMap()
        map:RemoveAllPinsByTemplate(PIN_MARKER)
        map:RemoveAllPinsByTemplate(PIN_AREA)
    end
    function provider:RefreshAllData()
        self:RemoveAllData()
        if not Active() then return end
        local map = self:GetMap()
        local mapId = map:GetMapID()
        if not mapId then return end
        local style = DB().style
        local areas, markers = style ~= "markers", style ~= "areas"
        -- marker clusters: greedy, per ability (= per icon), distances in
        -- map-width units; the radius follows the zoom
        local canvas = map:GetCanvas()
        local width, height = canvas:GetWidth() or 0, canvas:GetHeight() or 0
        local scale = map.GetCanvasScale and map:GetCanvasScale()
        if type(scale) ~= "number" or scale <= 0 then scale = 1 end
        self.clusterScale = scale
        local radius = (width > 0) and CLUSTER_PX / (width * scale) or 0.03
        local aspect = (width > 0 and height > 0) and height / width or 1
        local clusters = {}
        for npcId, t in pairs(SM.TrackedMobs()) do
            local key = t.spells[1]
            local entry = ns.ABILITY_BY_SPELL[key]
            if entry then key = entry.ability.key end
            for _, spawn in ipairs(Spawns(npcId) or {}) do
                local x, y, zoneWidth = Project(spawn, mapId)
                if x then
                    if areas then map:AcquirePin(PIN_AREA, t, x, y, zoneWidth) end
                    if markers then
                        local hit
                        for _, c in ipairs(clusters) do
                            if c.key == key then
                                local dx, dy = c.sx / c.n - x, (c.sy / c.n - y) * aspect
                                if dx * dx + dy * dy < radius * radius then hit = c break end
                            end
                        end
                        if not hit then
                            hit = { key = key, spells = t.spells, members = {}, seen = {}, sx = 0, sy = 0, n = 0 }
                            clusters[#clusters + 1] = hit
                        end
                        hit.sx, hit.sy, hit.n = hit.sx + x, hit.sy + y, hit.n + 1
                        if not hit.seen[t] then
                            hit.seen[t] = true
                            hit.members[#hit.members + 1] = t
                        end
                    end
                end
            end
        end
        for _, c in ipairs(clusters) do
            table.sort(c.members, function(a, b) return (a.mob.name or "") < (b.mob.name or "") end)
            map:AcquirePin(PIN_MARKER, c, c.sx / c.n, c.sy / c.n)
        end
    end
    -- zooming: re-cluster once the scale moved far enough
    function provider:OnCanvasScaleChanged()
        if DB().style == "areas" or not self.clusterScale then return end
        local scale = self:GetMap().GetCanvasScale and self:GetMap():GetCanvasScale()
        if type(scale) == "number" and scale > 0 and math.abs(scale / self.clusterScale - 1) > 0.25 then
            self:RefreshAllData()
        end
    end
    PickAreaLevel()
    BuildMixins()
    RegisterPool(PIN_MARKER, MarkerPin)
    RegisterPool(PIN_AREA, AreaPin)
    WorldMapFrame:AddDataProvider(provider)
end

-- ---------------------------------------------------------------- map button + menu

local function SortedTamingAbilities()
    local list = {}
    for _, ability in ipairs(ns.PET_ABILITIES or {}) do
        for _, r in ipairs(ability.ranks) do
            if IsTamingRank(r) then
                list[#list + 1] = ability
                break
            end
        end
    end
    local function Name(a) return api.GetSpellName(a.ranks[1].spell) or a.key end
    table.sort(list, function(a, b) return Name(a) < Name(b) end)
    return list, Name
end

-- "|T<icon>|t Bite": the ability's icon in front of its menu entry (inline
-- texture - works with every client's menu, no element initializer)
local function IconLabel(ability, name)
    local icon = api.GetSpellIcon(ability.ranks[1].spell)
    if not icon then return name end
    return "|T" .. icon .. ":16:16:0:0:64:64:5:59:5:59|t " .. name
end

local function AddRankCheckbox(menu, r)
    local label = #r.ability.ranks > 1
        and string.format(L["Rank %d (pet level %d)"], r.rank, r.level)
        or string.format(L["Pet level %d"], r.level)
    if not HasBeasts(r.spell) then label = label .. " - " .. L["no beast known"] end
    -- learned / superseded ranks stay listed (taming with a friend), gray
    if Known(r.spell) then
        label = "|cff9d9d9d" .. label .. " " .. L["(known)"] .. "|r"
    elseif Superseded(r) then
        label = "|cff9d9d9d" .. label .. " " .. L["(superseded)"] .. "|r"
    end
    local box = menu:CreateCheckbox(label, function() return SM.IsTracked(r.spell) end,
        function() SM.ToggleSpell(r.spell) end)
    if not HasBeasts(r.spell) and box.SetEnabled then box:SetEnabled(false) end
end

-- on/off + style; then one submenu per taming ability with something left
-- to learn ("all ranks not learned yet" + every taming rank, learned ones
-- marked), abilities with nothing left in the "Learned ranks" archive
function SM.Menu(_, root)
    local db = DB()
    root:CreateTitle(L["Beast spawns"])
    root:CreateCheckbox(L["Show beast spawns"], function() return db.shown end,
        function() db.shown = not db.shown; Changed() end)
    root:CreateRadio(L["Markers"], function() return db.style == "markers" end,
        function() db.style = "markers"; Changed() end)
    root:CreateRadio(L["Areas"], function() return db.style == "areas" end,
        function() db.style = "areas"; Changed() end)
    root:CreateRadio(L["Markers and areas"], function() return db.style == "both" end,
        function() db.style = "both"; Changed() end)
    root:CreateDivider()
    root:CreateTitle(L["Track taming ranks"])
    local abilities, Name = SortedTamingAbilities()
    local learned = {}
    for _, ability in ipairs(abilities) do
        local ranks, open = {}, 0
        for _, r in ipairs(ability.ranks) do
            if IsTamingRank(r) then
                ranks[#ranks + 1] = r
                if not Done(r) then open = open + 1 end
            end
        end
        if open > 0 then
            local sub = root:CreateButton(IconLabel(ability, Name(ability)))
            sub:CreateCheckbox(L["All ranks not learned yet"], function() return SM.IsAbilityTracked(ability.key) end,
                function() SM.ToggleAbility(ability.key) end)
            sub:CreateDivider()
            for _, r in ipairs(ranks) do AddRankCheckbox(sub, r) end
        else
            learned[#learned + 1] = { ability = ability, ranks = ranks }
        end
    end
    if #learned > 0 then
        local archive = root:CreateButton(L["Learned ranks"])
        for _, item in ipairs(learned) do
            local sub = archive:CreateButton(IconLabel(item.ability, Name(item.ability)))
            for _, r in ipairs(item.ranks) do AddRankCheckbox(sub, r) end
        end
    end
    root:CreateDivider()
    root:CreateButton(L["Stop tracking all"], function() SM.ClearAll() end)
end

local function MissingHint()
    print("|cff33ff99PetTips|r: " .. L["Needs the QuestieDB addon - install it to see where beasts spawn."])
end

local function UpdateButton()
    if not button then return end
    local db = DB()
    button:SetShown(db.button and IsHunter())
    local available = SM.Available()
    button.icon:SetDesaturated(not available)
    button.icon:SetAlpha((available and db.shown) and 1 or 0.5)
end

-- below the buttons stacked at the map's top-right corner (Retail engine:
-- tracking filter + map pin at -4,-2 / -4,-34, AddOverlayFrame); read from
-- WorldMapFrame.overlayFrames at every map open (other addons add theirs)
local function PlaceButton(container)
    local y = -2
    for _, frame in ipairs(WorldMapFrame.overlayFrames or {}) do
        if frame ~= button and frame.GetPoint and frame:IsShown() then
            local point, relative, relativePoint, _, offsetY = frame:GetPoint(1)
            if point == "TOPRIGHT" and relative == container and relativePoint == "TOPRIGHT"
                and type(offsetY) == "number" then
                y = math.min(y, offsetY - (frame:GetHeight() or 0))
            end
        end
    end
    button:ClearAllPoints()
    button:SetPoint("TOPRIGHT", container, "TOPRIGHT", -4, y)
end

local function CreateButton()
    local container = (WorldMapFrame.GetCanvasContainer and WorldMapFrame:GetCanvasContainer())
        or WorldMapFrame.ScrollContainer
    button = CreateFrame("Button", "PetTipsWorldMapButton", WorldMapFrame)
    button:SetSize(31, 31)
    button:SetFrameLevel((container:GetFrameLevel() or 1) + 500)
    PlaceButton(container)
    WorldMapFrame:HookScript("OnShow", function() PlaceButton(container) end)
    -- minimap-button look (round, gold rim)
    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetSize(20, 20)
    background:SetPoint("TOPLEFT", 7, -5)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetTexture(BUTTON_ICON)
    button.icon:SetSize(17, 17)
    button.icon:SetPoint("TOPLEFT", 7, -6)
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:SetScript("OnClick", function(self, mouseButton)
        if not SM.Available() then return MissingHint() end
        if mouseButton == "RightButton" then
            if MenuUtil and MenuUtil.CreateContextMenu then MenuUtil.CreateContextMenu(self, SM.Menu) end
            return
        end
        local db = DB()
        db.shown = not db.shown
        Changed()
        self:GetScript("OnEnter")(self)
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(L["PetTips: Beast spawns"], 1, 1, 1)
        if not SM.Available() then
            GameTooltip:AddLine(L["Needs the QuestieDB addon - install it to see where beasts spawn."], 1, 0.3, 0.3, true)
        else
            local count = SM.TrackedCount()
            if count == 0 then
                GameTooltip:AddLine(L["Nothing tracked yet - right-click to choose taming ranks."], 0.8, 0.8, 0.8, true)
            else
                GameTooltip:AddLine(string.format(L["Tracking %d ranks"], count), 0.8, 0.8, 0.8)
            end
            GameTooltip:AddLine(DB().shown and L["Left-click: hide the spawns"] or L["Left-click: show the spawns"],
                0.6, 0.9, 0.6)
            GameTooltip:AddLine(L["Right-click: choose ranks to track"], 0.6, 0.9, 0.6)
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    UpdateButton()
end

function SM.Refresh()
    UpdateButton()
    if provider and WorldMapFrame:IsShown() then provider:RefreshAllData() end
end

-- options toggle
function ns.UpdateSpawnMap() Changed() end

local function Setup()
    if button or not IsHunter() then return end
    if not (WorldMapFrame and WorldMapFrame.GetCanvas and WorldMapFrame.AddDataProvider
        and MapCanvasDataProviderMixin and MapCanvasPinMixin) then return end
    CreateProvider()
    CreateButton()
end

ns.OnLogin(function()
    if not IsHunter() then return end
    if WorldMapFrame then
        Setup()
    elseif EventUtil and EventUtil.ContinueOnAddOnLoaded then
        EventUtil.ContinueOnAddOnLoaded("Blizzard_WorldMap", Setup)
    end
    -- newly learned ranks (learned spell, Beast Training scan, Forever
    -- teach-spell sync) leave "all ranks" tracking: redraw with the list
    if ns.RefreshTrainingList then
        hooksecurefunc(ns, "RefreshTrainingList", function() SM.Refresh() end)
        followsList = true
    end
end)

SM._test = {
    Provider = function() return provider end,
    Button = function() return button end,
    Reset = function() qdb, qdbTried, zoneToUiMap, spawnCache, rectCache = nil, false, nil, {}, {} end,
}
