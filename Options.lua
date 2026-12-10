local ADDON_NAME, ns = ...
local L = ns.L

-- Settings under Settings -> Options -> AddOns using the modern Settings
-- API, same pattern as ProfessionTips. Changes apply immediately.

ns.OnInit(function()
    local category, layout = Settings.RegisterVerticalLayoutCategory(ADDON_NAME)
    -- Forever builds the category inside its secure settings delegate:
    -- leave the generated id alone there instead of tainting it
    if not ns.isForever then category.ID = ADDON_NAME end
    ns.settingsCategory = category

    local function AddHeader(text)
        layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(text))
    end

    AddHeader(L["Pet Training List"])

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_EnableList",
            "enableList",
            ns.db,
            Settings.VarType.Boolean,
            L["Enable training list"],
            true
        )
        if Settings.SetOnValueChangedCallback then
            Settings.SetOnValueChangedCallback("PetTips_EnableList", function()
                if ns.UpdateTrainingTab then ns.UpdateTrainingTab() end
            end)
        end
        Settings.CreateCheckbox(category, setting,
            L["Adds a tab to the spellbook's Pet page listing everything your pet can learn - now and later. Hunters: from pet trainers or by taming wild beasts. Warlocks: from demon trainer grimoires."])
    end

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_ShowKnownByPet",
            "showKnownByPet",
            ns.db,
            Settings.VarType.Boolean,
            L["Show abilities known by pet"],
            true
        )
        if Settings.SetOnValueChangedCallback then
            Settings.SetOnValueChangedCallback("PetTips_ShowKnownByPet", function()
                if ns.RefreshTrainingList then ns.RefreshTrainingList() end
            end)
        end
        Settings.CreateCheckbox(category, setting,
            L["Also list the ranks your current pet already knows, as a gray reference section."])
    end

    AddHeader(L["Beast Training"])

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_CraftPanel",
            "craftPanel",
            ns.db,
            Settings.VarType.Boolean,
            L["Show missing-ranks panel at Beast Training"],
            false
        )
        if Settings.SetOnValueChangedCallback then
            Settings.SetOnValueChangedCallback("PetTips_CraftPanel", function()
                if ns.UpdateCraftSidePanel then ns.UpdateCraftSidePanel() end
            end)
        end
        Settings.CreateCheckbox(category, setting,
            L["Attach a panel to the right of the Beast Training window listing the ranks your current pet is still missing, with the same colors and tooltips as the training list."])
    end

    AddHeader(L["Pet Level-Up"])

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_PetCheer",
            "petCheer",
            ns.db,
            Settings.VarType.Boolean,
            L["Cheer when your pet levels up"],
            true
        )
        Settings.CreateCheckbox(category, setting,
            L["When your hunter pet reaches a new level, your character cheers (the standard emote, aimed at no one, so your target stays as it is) and then sends a custom emote naming the pet and its new level. Waits until combat has ended. The game only lets addons send chat text on a key press or click, so the custom emote goes out with your next key press."])
    end

    AddHeader(L["Pet Abilities"])

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_AbilityHints",
            "abilityHints",
            ns.db,
            Settings.VarType.Boolean,
            L["Hint at better ranks when your pet uses an ability"],
            true
        )
        Settings.CreateCheckbox(category, setting,
            L["When your hunter pet uses an ability, a chat line tells you about a higher rank its level allows: one it already knows (old rank on its bar), one you can teach it now at Beast Training, one a pet trainer sells, or one you learn by taming a beast (naming a beast to tame). At most once every 10 minutes per ability. Trainer and taming hints start after you opened Beast Training once."]
            .. "\n\n" .. L["Warlocks: when your demon uses an ability, a chat line tells you about a higher rank your level allows: one it already knows (old rank on its bar), a grimoire in your bags, or a grimoire a demon trainer sells (with its price)."])
    end

    AddHeader(L["Beast Tooltips"])

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_BeastTooltips",
            "beastTooltips",
            ns.db,
            Settings.VarType.Boolean,
            L["Show taught abilities on beast tooltips"],
            true
        )
        Settings.CreateCheckbox(category, setting,
            L["Beasts that can teach a pet ability show it in their tooltip: green if you already know how to teach it, red if it is new (worth taming)."])
    end

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_TooltipFamilyInfo",
            "tooltipFamilyInfo",
            ns.db,
            Settings.VarType.Boolean,
            L["Show family type and tier"],
            true
        )
        Settings.CreateCheckbox(category, setting,
            L["Also show the pet family's combat type (Offense, Defense or General, from its stat modifiers) and its community tier rating on beast tooltips and on hunter pets - yours and other players'."])
    end

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_MobLines",
            "mobLines",
            ns.db,
            Settings.VarType.Number,
            L["Teaching mobs listed per ability"],
            10
        )
        local options = Settings.CreateSliderOptions(3, 25, 1)
        options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right)
        Settings.CreateSlider(category, setting, options,
            L["How many tameable mobs an ability tooltip lists before summarizing the rest as '+N more'. Mobs in your current zone are always sorted to the top (in green), so they are never hidden by this cap."])
    end

    -- QuestieDB is an optional dependency (## OptionalDeps), so it has
    -- loaded before this runs if it is installed
    local questieDB = ns.SpawnMap and ns.SpawnMap.QuestieDBLoaded()
    AddHeader(L["World Map: Beast Spawns (Hunter)"] .. "  "
        .. (questieDB and ("|cff33ff33" .. L["QuestieDB found"] .. "|r")
            or ("|cffff4040" .. L["needs QuestieDB - please install it"] .. "|r")))

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_SpawnMap",
            "button",
            ns.db.spawnMap,
            Settings.VarType.Boolean,
            L["Show beast spawns on the world map"],
            true
        )
        if Settings.SetOnValueChangedCallback then
            Settings.SetOnValueChangedCallback("PetTips_SpawnMap", function()
                if ns.UpdateSpawnMap then ns.UpdateSpawnMap() end
            end)
        end
        Settings.CreateCheckbox(category, setting,
            L["Adds a button to the world map and small map buttons to the taming ranks in the training list. Track the ranks you want (right-click the map button), and the map marks where the beasts that teach them spawn. Left-click the map button to quickly show or hide the marks."]
            .. "\n\n" .. L["PetTips ships no spawn data: the positions come from the QuestieDB addon (the database of Questie, by the Questie team). Install QuestieDB to use this feature - without it the buttons stay gray."]
            .. "\n\n" .. (questieDB and ("|cff33ff33" .. L["QuestieDB found"] .. "|r")
                or ("|cffff4040" .. L["QuestieDB is not installed or not enabled."] .. "|r")))
    end

    AddHeader(L["Demon Grimoires (Warlock)"])

    do
        local setting = Settings.RegisterAddOnSetting(
            category,
            "PetTips_GrimoireTooltips",
            "grimoireTooltips",
            ns.db,
            Settings.VarType.Boolean,
            L["Show hints on grimoire tooltips"],
            true
        )
        Settings.CreateCheckbox(category, setting,
            L["Grimoire items show whether your demon already knows that rank - green when known, red when it is still worth buying, gray when a higher rank makes it obsolete."])
    end

    Settings.RegisterAddOnCategory(category)
end)

SLASH_PETTIPS1 = "/pettips"
SlashCmdList.PETTIPS = function(msg)
    local cmd = msg and strtrim(msg):lower() or ""
    if cmd == "debug" then
        if ns.TrainerScanDebug then ns.TrainerScanDebug() end
        return
    elseif cmd == "list" then
        if ns.TrainingListDebug then ns.TrainingListDebug() end
        return
    elseif cmd == "cheertest" then
        if ns.PetCheerTest then ns.PetCheerTest() end
        return
    elseif cmd == "tamelog" then
        if ns.TameLogDebug then ns.TameLogDebug() end
        return
    elseif cmd == "show" then
        -- Forever: jump to the list in the spellbook (or arm it for the next open)
        if ns.ShowTrainingList and ns.ShowTrainingList() then return end
    end
    local category = ns.settingsCategory
    Settings.OpenToCategory((category and category.GetID and category:GetID()) or ADDON_NAME)
end
