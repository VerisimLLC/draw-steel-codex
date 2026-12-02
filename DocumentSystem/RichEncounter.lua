local mod = dmhub.GetModLoading()


---@class RichEncounter: RichTag
--- @field new fun(o?: table): RichEncounter
--- @field encounter Encounter The encounter this tag shows and places; set by RichEncounter.Create.
--- @field spawns? string[] Charids of the monsters this tag placed on the map; absent until placed.
RichEncounter = RegisterGameType("RichEncounter", "RichTag")
RichEncounter.tag = "encounter"


--The journal folder of the document holding this tag, or nil when unknown.
--The builder files a new custom objective document there.
--- @param tag RichEncounter
--- @return string|nil
local function HostFolder(tag)
    local doc = tag:GetDocument()
    if doc == nil then
        return nil
    end
    return doc:try_get("parentFolder")
end

function RichEncounter.Create()
    return RichEncounter.new{
        encounter = Encounter.new(),
    }
end

--Copy a saved encounter for use in a journal tag. Editing either one later
--does not change the other.
--- @param encounter Encounter
--- @return Encounter
function RichEncounter.CopyEncounter(encounter)
    local copy = DeepCopy(encounter)
    --drop the id so the copy can never be saved over the original.
    rawset(copy, "id", nil)
    return copy
end

--Make a journal encounter tag from a saved encounter. Used when an encounter
--card is dropped onto a document.
--- @param encounter Encounter
--- @return RichEncounter
function RichEncounter.FromEncounter(encounter)
    return RichEncounter.new{
        encounter = RichEncounter.CopyEncounter(encounter),
    }
end

function RichEncounter.CreateDisplay(self)

    local resultPanel

    local m_balancedEncounter = self.encounter:CloneForNumberOfHeroes()
    local m_open = false
    local m_palSignature = nil --page-skin palette applied to the chrome (nil = app theme)

    --True when every non-reinforcement group has a recorded spawn location for
    --each of its monsters, i.e. the encounter has a saved setup that "Place on
    --Map" can drop straight onto the map. Reinforcement (wave) groups arrive
    --later and are not placed up front, so they do not gate this. When false,
    --"Place on Map" instead enters interactive placement mode.
    local function EncounterHasRecordedSetup()
        for _,group in ipairs(self.encounter:CloneForNumberOfHeroes().groups) do
            if group.wave == nil then
                local nmonsters = 0
                for monsterid,quantity in pairs(group.monsters) do
                    nmonsters = nmonsters + quantity
                end

                if nmonsters > 0 and (group.spawnlocs == nil or #group.spawnlocs < nmonsters) then
                    return false
                end
            end
        end
        return true
    end

    --party strength for the difficulty pill and EV/budget readout. This must
    --agree with the encounter builder: the hero COUNT comes from the numheroes
    --setting (the same count the roster is balanced for via
    --CloneForNumberOfHeroes), while level and victories are the builder's own
    --(Encounter.CurrentParty: the player party, or the Director's override).
    local function CurrentPartyStrength()
        local party = Encounter.CurrentParty()
        return Encounter.PartyStrength{
            level = party.level,
            victories = party.victories,
        }
    end

    --EV contributed by one group of the balanced encounter, using the same
    --minion math as Encounter.CountEDS.
    local function GroupEV(group)
        local ev = 0
        for monsterid, quantity in pairs(group.monsters) do
            local monsterAsset = assets.monsters[monsterid]
            if monsterAsset ~= nil then
                local entryEV = monsterAsset.properties:EV() * quantity
                if monsterAsset.properties.minion then
                    entryEV = round(entryEV / 4)
                end
                ev = ev + entryEV
            end
        end
        return ev
    end

    local function TotalCounts()
        local creatures = 0
        local ev = 0
        for _, group in ipairs(m_balancedEncounter.groups) do
            ev = ev + GroupEV(group)
            for _, quantity in pairs(group.monsters) do
                creatures = creatures + quantity
            end
        end
        return creatures, ev
    end

    local function VictoryConditionText()
        --An attached encounter script that declares a victory condition
        --replaces the stored dropdown value. This reads the CACHED text
        --(resolved at edit time), so journal displays on player clients never
        --execute encounter-script code.
        local scriptText = nil
        pcall(function() scriptText = self.encounter:ScriptVictoryText() end)
        if scriptText ~= nil then
            return string.format("%s (set by script)", scriptText)
        end

        local chosen = self.encounter:try_get("victoryCondition", "all_defeated")
        for _, option in ipairs(Encounter.GetVictoryConditions(self.encounter)) do
            if option.id == chosen then
                return option.text
            end
        end
        return "All Monsters Defeated"
    end

    local tierClasses = {
        Trivial = "tierTrivial",
        Easy = "tierEasy",
        Standard = "tierStandard",
        Hard = "tierHard",
        Extreme = "tierExtreme",
    }
    local function SetTierClass(element, tier)
        for _, cls in pairs(tierClasses) do
            element:SetClass(cls, cls == tierClasses[tier])
        end
    end

    -- ============== header ==============

    local titleLabel = gui.Label{
        width = "100%",
        height = "auto",
        halign = "left",
        bold = true,
        fontSize = 16,
        minFontSize = 8,
        refreshTag = function(element)
            element.text = self.encounter:try_get("name", "Encounter")
        end,
    }

    local metaLabel = gui.Label{
        classes = {"encounterWidgetCaption"},
        width = "100%",
        height = "auto",
        halign = "left",
        fontSize = 11,
        refreshTag = function(element)
            local creatures = TotalCounts()
            element.text = string.format("%d creatures - %d groups - %s", creatures, #m_balancedEncounter.groups, VictoryConditionText())
        end,
    }

    local diffPill = gui.Label{
        classes = {"encounterWidgetPill"},
        width = "auto",
        height = "auto",
        hpad = 8,
        vpad = 3,
        valign = "center",
        fontSize = 11,
        bold = true,
        bgimage = true,
        refreshTag = function(element)
            local _, ev = TotalCounts()
            local tier = Encounter.DifficultyTier(ev, CurrentPartyStrength())
            element.text = tier
            SetTierClass(element, tier)
        end,
    }

    local evLabel = gui.Label{
        classes = {"encounterWidgetEV"},
        width = "auto",
        height = "auto",
        halign = "right",
        fontSize = 16,
        bold = true,
        refreshTag = function(element)
            local _, ev = TotalCounts()
            local strength = CurrentPartyStrength()
            element.text = string.format("%d / %d", ev, strength.total)
        end,
    }

    local chevronLabel = gui.Label{
        width = "auto",
        height = "auto",
        valign = "center",
        lmargin = 10,
        fontSize = 13,
        text = ">",
    }

    local headerPanel
    local bodyPanel

    local function SetOpen(open)
        m_open = open
        bodyPanel:SetClass("collapsed", not open)
        headerPanel:SetClass("open", open)
        chevronLabel.selfStyle.rotate = cond(open, -90, 0)
    end

    headerPanel = gui.Panel{
        classes = {"encounterWidgetHead"},
        width = "100%",
        height = "auto",
        flow = "horizontal",
        hpad = 12,
        vpad = 10,
        borderBox = true,
        bgimage = true,

        press = function(element)
            SetOpen(not m_open)
            resultPanel.data.encounter = nil
            gui.SetFocus(resultPanel)
        end,

        gui.Panel{
            classes = {"image"},
            bgimage = "icons/standard/Icon_App_EncounterCreator.png",
            width = 20,
            height = 20,
            valign = "center",
            rmargin = 10,
        },

        gui.Panel{
            flow = "vertical",
            width = "100%-200",
            height = "auto",
            valign = "center",
            titleLabel,
            metaLabel,
        },

        diffPill,

        gui.Panel{
            flow = "vertical",
            width = "auto",
            height = "auto",
            valign = "center",
            lmargin = 10,

            evLabel,

            gui.Label{
                classes = {"encounterWidgetCaption"},
                width = "auto",
                height = "auto",
                halign = "right",
                fontSize = 9,
                text = "EV / budget",
            },
        },

        chevronLabel,
    }

    -- ============== expanded body ==============

    local bodyGroupsPanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",

        refreshTag = function(element)
            local wavesById = {}
            for _, wave in ipairs(self.encounter:try_get("waves", {})) do
                wavesById[wave.id] = wave
            end

            local children = {}
            for gi, group in ipairs(m_balancedEncounter.groups) do
                local groupEV = GroupEV(group)

                local wave = nil
                if group.wave ~= nil then
                    wave = wavesById[group.wave]
                end

                --the DM-given group name when set; otherwise wave groups
                --default to their wave's name and start groups to the
                --positional default ("Group A").
                local caption = group.name
                if caption == nil or caption == "" then
                    if wave ~= nil then
                        caption = wave.name or "Reinforcements"
                    elseif gi <= 26 then
                        caption = string.format("Group %s", string.char(64 + gi))
                    else
                        caption = string.format("Group %d", gi)
                    end
                end
                if wave ~= nil then
                    if caption == wave.name then
                        caption = string.format("%s (%s)", caption, Encounter.WaveRoundText(wave))
                    else
                        caption = string.format("%s (%s, %s)", caption, wave.name, Encounter.WaveRoundText(wave))
                    end
                end

                children[#children + 1] = gui.Panel{
                    width = "100%",
                    height = "auto",
                    flow = "horizontal",
                    tmargin = cond(gi == 1, 0, 12),
                    bmargin = 6,

                    gui.Label{
                        classes = {"encounterWidgetCaption"},
                        width = "auto",
                        height = "auto",
                        valign = "center",
                        bold = true,
                        fontSize = 11,
                        text = caption,
                    },

                    gui.Label{
                        classes = {"encounterWidgetEV"},
                        width = "auto",
                        height = "auto",
                        valign = "center",
                        halign = "right",
                        fontSize = 11,
                        text = string.format("%d EV", groupEV),
                    },
                }

                --one chip per monster type in the group.
                local entryList = {}
                for monsterid, quantity in pairs(group.monsters) do
                    local monsterAsset = assets.monsters[monsterid]
                    if monsterAsset ~= nil then
                        entryList[#entryList + 1] = {
                            quantity = quantity,
                            asset = monsterAsset,
                            name = creature.GetTokenDescription(monsterAsset),
                        }
                    end
                end
                table.sort(entryList, function(a, b)
                    return a.name < b.name
                end)

                local chips = {}
                for _, entry in ipairs(entryList) do
                    local props = entry.asset.properties
                    local level = 0
                    if props ~= nil and props:IsMonster() then
                        level = props:Level()
                    end

                    local kind = string.format("Lvl %d", level)
                    if props ~= nil and props.minion then
                        kind = string.format("Minions - Lvl %d", level)
                    elseif props ~= nil then
                        local m = regex.MatchGroups(props:try_get("role", ""), "^(?<org>[a-zA-Z]+).*$")
                        if m ~= nil then
                            local org = string.lower(m.org)
                            if org == "leader" then
                                kind = string.format("Leader - Lvl %d", level)
                            elseif org == "solo" then
                                kind = string.format("Solo - Lvl %d", level)
                            end
                        end
                    end

                    local chipChildren = {}
                    if entry.asset.info ~= nil then
                        chipChildren[#chipChildren + 1] = gui.CreateTokenImage(entry.asset.info, {
                            width = 18,
                            height = 18,
                            valign = "center",
                            rmargin = 6,
                        })
                    end
                    chipChildren[#chipChildren + 1] = gui.Label{
                        width = "auto",
                        height = "auto",
                        valign = "center",
                        fontSize = 13,
                        text = string.format("%dx %s", entry.quantity, entry.name),
                    }
                    chipChildren[#chipChildren + 1] = gui.Label{
                        classes = {"encounterWidgetCaption"},
                        width = "auto",
                        height = "auto",
                        valign = "center",
                        lmargin = 6,
                        fontSize = 9,
                        text = kind,
                    }

                    chips[#chips + 1] = gui.Panel{
                        classes = {"encounterWidgetChip"},
                        flow = "horizontal",
                        width = "auto",
                        height = "auto",
                        hpad = 8,
                        vpad = 4,
                        borderBox = true,
                        rmargin = 6,
                        bmargin = 6,
                        bgimage = true,
                        children = chipChildren,
                    }
                end

                children[#children + 1] = gui.Panel{
                    width = "100%",
                    height = "auto",
                    flow = "horizontal",
                    wrap = true,
                    children = chips,
                }
            end

            element.children = children
        end,
    }

    -- ============== actions ==============

    --"Run Encounter" shows when this encounter's monsters are placed on the
    --map and combat has not started yet. Pressing it starts combat.
    local drawSteelButton = gui.Button{
        classes = {"collapsed"},
        width = 140,
        height = 30,
        fontSize = 13,
        bold = true,
        text = "Run Encounter",
        halign = "left",
        valign = "center",
        swallowPress = true,

        thinkTime = 1,
        think = function(element)
            element:FireEvent("refreshTag")
        end,
        refreshTag = function(element)
            local show = false
            local q = dmhub.initiativeQueue
            local inCombat = q ~= nil and not q.hidden
            if dmhub.isDM and not inCombat then
                --only show once we have monsters from this encounter on the map.
                for _,spawn in ipairs(self:try_get("spawns", {})) do
                    if dmhub.GetTokenById(spawn) ~= nil then
                        show = true
                        break
                    end
                end
            end
            element:SetClass("collapsed", not show)
        end,

        press = function(element)
            Encounter.DrawSteelWithEncounter(self.encounter, self:try_get("spawns", {}))
        end,
        hover = function(element)
            gui.Tooltip("Start combat with this encounter.")(element)
        end,
    }

    local footerPanel = gui.Panel{
        width = "auto",
        height = "auto",
        flow = "horizontal",
        valign = "center",

        thinkTime = 1,
        think = function(element)
            element:FireEvent("refreshTag")
        end,
        refreshTag = function(element)
            --drawSteelButton starts collapsed, and collapsed panels never
            --think, so drive its visibility from here.
            drawSteelButton:FireEvent("refreshTag")

            local canspawn = EncounterHasRecordedSetup()

            local children = element.children

            for _,spawn in ipairs(self:try_get("spawns", {})) do
                local token = dmhub.GetTokenById(spawn)
                if token ~= nil then
                    --we have some spawns on the map, so offer to despawn.
                    children[1]:SetClass("collapsed", true)
                    children[2]:SetClass("collapsed", false)
                    children[3]:SetClass("collapsed", not canspawn)
                    return
                end
            end

            --No monsters from this encounter are on the map. Always offer
            --"Place on Map": with a recorded setup it batch-places the monsters
            --at their saved positions; without one, its press handler enters
            --interactive placement mode instead. Reset re-spawns at recorded
            --positions, so it is only meaningful once a setup exists.
            children[1]:SetClass("collapsed", false)
            children[2]:SetClass("collapsed", true)
            children[3]:SetClass("collapsed", true)
        end,

        gui.Button{
            width = 130,
            height = 30,
            fontSize = 13,
            text = "Place on Map",
            valign = "center",
            lmargin = 8,
            swallowPress = true,

            press = function(element)
                if EncounterHasRecordedSetup() then
                    resultPanel:FireEventTree("spawn")
                    return
                end

                --No recorded positions, so we cannot batch-place. Enter the
                --engine's native encounter placement mode: focus the widget
                --(the engine reads data.encounter off the focused panel and
                --spawns the monsters on the next map click) and show a prompt.
                --The widget's create handler catches the resulting
                --spawnFromBestiary and records the spawns. watch = resultPanel
                --keeps the banner passive since the widget, not the banner, is
                --the placement focus target.
                resultPanel.data.encounter = self.encounter
                gui.SetFocus(resultPanel)
                gui.ShowPlacementBanner{name = "the encounter", watch = resultPanel}
            end,
        },
        gui.Button{
            width = 150,
            height = 30,
            fontSize = 13,
            text = "Save and Remove",
            valign = "center",
            lmargin = 8,
            swallowPress = true,

            press = function(element)
                resultPanel:FireEventTree("despawn")
            end,
            hover = function(element)
                gui.Tooltip("Saves the current positions of the monsters in the encounter, then removes them from the map.")(element)
            end,
        },
        gui.Button{
            width = 90,
            height = 30,
            fontSize = 13,
            text = "Reset",
            valign = "center",
            lmargin = 8,
            swallowPress = true,

            press = function(element)
                resultPanel:FireEventTree("reset")
            end,
            hover = function(element)
                gui.Tooltip("Resets the monsters to their original positions and status.")(element)
            end,
        },
    }

    local editLink = gui.Label{
        classes = {"encounterWidgetLink"},
        width = "auto",
        height = "auto",
        halign = "right",
        valign = "center",
        fontSize = 12,
        text = "Edit in builder",
        press = function(element)
            self.encounter:CreateEditorDialog{
                mode = "Save",
                journal = true,
                folder = HostFolder(self),
                save = function()
                    if resultPanel ~= nil and resultPanel.valid then
                        resultPanel:FireEventTree("refreshTag")
                    end
                end,
            }
        end,
    }

    bodyPanel = gui.Panel{
        classes = {"collapsed"},
        width = "100%",
        height = "auto",
        flow = "vertical",
        hpad = 12,
        vpad = 10,
        borderBox = true,

        bodyGroupsPanel,

        gui.Panel{
            width = "100%",
            height = "auto",
            flow = "horizontal",
            tmargin = 12,

            drawSteelButton,
            footerPanel,
            editLink,
        },
    }

    --the widget's chrome. With no palette this is the app-theme look;
    --with a page palette (from the host sheet, see PageSkinPalette) the
    --neutral chrome is overridden to sit on the page while the semantic
    --difficulty-tier colors stay as authored. Overrides are appended so
    --they win over the base entries; the tier rules keep winning over
    --the plain pill override by selector count.
    local function WidgetStyles(pal)
        local styles = {
            {
                selectors = {"encounterWidget"},
                bgcolor = "@bg",
                borderColor = "@border",
                borderWidth = 1,
                cornerRadius = 8,
            },
            {
                selectors = {"encounterWidget", "focus"},
                borderColor = "@accent",
            },
            {
                selectors = {"encounterWidgetHead"},
                bgcolor = "clear",
            },
            {
                selectors = {"encounterWidgetHead", "hover"},
                bgcolor = "@bgAlt",
            },
            {
                selectors = {"encounterWidgetHead", "open"},
                bgcolor = "@bgAlt",
            },
            {
                selectors = {"encounterWidgetDivider"},
                bgcolor = "@border",
            },
            {
                selectors = {"encounterWidgetCaption"},
                color = "@fgMuted",
            },
            {
                selectors = {"encounterWidgetEV"},
                color = "@accent",
            },
            {
                selectors = {"encounterWidgetLink"},
                color = "@accent",
            },
            {
                selectors = {"encounterWidgetLink", "hover"},
                color = "@accentHover",
            },
            {
                selectors = {"encounterWidgetPill"},
                borderWidth = 1,
                cornerRadius = 6,
                borderColor = "@border",
                color = "@fg",
            },
            {
                selectors = {"encounterWidgetPill", "tierTrivial"},
                color = "@fgMuted",
                borderColor = "@fgMuted",
            },
            {
                selectors = {"encounterWidgetPill", "tierEasy"},
                color = "@success",
                borderColor = "@success",
            },
            {
                selectors = {"encounterWidgetPill", "tierStandard"},
                color = "@info",
                borderColor = "@info",
            },
            {
                selectors = {"encounterWidgetPill", "tierHard"},
                color = "@warning",
                borderColor = "@warning",
            },
            {
                selectors = {"encounterWidgetPill", "tierExtreme"},
                color = "@danger",
                borderColor = "@danger",
            },
            {
                selectors = {"encounterWidgetChip"},
                bgcolor = "@bgAlt",
                borderColor = "@border",
                borderWidth = 1,
                --must stay under half the chip's ~26px height: larger radii
                --make the engine's rounded-rect pinch the pill ends into
                --points (the radius exceeds the geometry's semicircle cap).
                cornerRadius = 10,
            },
        }

        if pal ~= nil then
            --broad ink rule first so the specific rules below still win;
            --~button: action buttons keep their themed label color.
            styles[#styles + 1] = { selectors = {"label", "~button"}, color = pal.ink }
            styles[#styles + 1] = { selectors = {"encounterWidget"}, bgcolor = pal.page, borderColor = pal.border }
            styles[#styles + 1] = { selectors = {"encounterWidget", "focus"}, borderColor = pal.accent }
            styles[#styles + 1] = { selectors = {"encounterWidgetHead", "hover"}, bgcolor = pal.wash }
            styles[#styles + 1] = { selectors = {"encounterWidgetHead", "open"}, bgcolor = pal.wash }
            styles[#styles + 1] = { selectors = {"encounterWidgetDivider"}, bgcolor = pal.hairline }
            styles[#styles + 1] = { selectors = {"encounterWidgetCaption"}, color = pal.muted }
            styles[#styles + 1] = { selectors = {"encounterWidgetEV"}, color = pal.link }
            styles[#styles + 1] = { selectors = {"encounterWidgetLink"}, color = pal.link }
            styles[#styles + 1] = { selectors = {"encounterWidgetLink", "hover"}, color = pal.accent }
            styles[#styles + 1] = { selectors = {"encounterWidgetPill"}, color = pal.ink, borderColor = pal.border }
            styles[#styles + 1] = { selectors = {"encounterWidgetChip"}, bgcolor = pal.wash, borderColor = pal.hairline }
        end

        return ThemeEngine.MergeTokens(styles)
    end

    resultPanel = gui.Panel{
        classes = {"encounterWidget"},
        styles = WidgetStyles(nil),
        flow = "vertical",
        width = "98%",
        maxWidth = 720,
        height = "auto",
        halign = "left",
        bgimage = true,

        spawn = function(element)
            print("FLOOR:: SPAWNING")
            --Remember this as the readied encounter so the combat-setup dialog can
            --default its dropdown to it. Cleared when combat actually starts.
            Encounter.SetReadiedEncounter(self.encounter)
            local initiativeQueue = dmhub.initiativeQueue
            if initiativeQueue ~= nil and initiativeQueue.hidden then
                initiativeQueue = nil
            end
            --the heroes' start zone shows until combat starts.
            if initiativeQueue == nil then
                Encounter.ShowStartZone(self.encounter)
            end
            self.spawns = {}

            --CloneForNumberOfHeroes drops groups gated off at this party size, so
            --the clone's group indexes are not the authored ones. Saved mounts name
            --authored (group, slot) pairs, so map each clone group back to the group
            --it came from as we walk. Same numHeroes for both or they disagree.
            local numHeroes = dmhub.GetSettingValue("numheroes")
            local authoredIndexes = {}
            for i,group in ipairs(self.encounter.groups) do
                if group.minHeroes == nil or group.minHeroes <= numHeroes then
                    authoredIndexes[#authoredIndexes+1] = i
                end
            end

            --every token we place, tagged with the slot it went into, so the saved
            --mount relationships can be re-seated once the whole encounter is down.
            local mountEntries = {}

            for cloneIndex,group in ipairs(self.encounter:CloneForNumberOfHeroes(numHeroes).groups) do
                --Reinforcement groups (assigned to a wave) are not placed up front;
                --they arrive when their wave triggers, so skip them here.
                if group.wave ~= nil then
                    goto continue
                end

                local minionName = nil
                local nsquads = 1
                for monsterid,quantity in pairs(group.monsters) do
                    local monster = assets.monsters[monsterid]
                    if monster ~= nil and monster.properties:IsMonster() and monster.properties.minion then
                        minionName = monster.properties.monster_type
                        nsquads = Encounter.MinionSquadCount(quantity, group.squadSize)
                        break
                    end
                end

                local squadNames = nil
                local nminions = 0

                if minionName ~= nil then
                    --find a name for the squad.
                    squadNames = {}
                    for i=1,nsquads do
                        squadNames[#squadNames+1] = monster.FindFreshSquadName(minionName)
                    end
                end

                local groupid = dmhub.GenerateGuid()
                local index = 1
                local nsquad = 1
                for monsterid,quantity in pairs(group.monsters) do

                    for i=1,quantity do
                        local loc = (group.spawnlocs or {})[index] or (group.spawnlocs or {})[1]
                        local appearanceInfo = (group.appearances or {})[index]
                        local invisibleToPlayers = group.invisibleToPlayers or {}
                        --this monster's slot in the group's flat spawn order; saved
                        --positions and saved mounts are both keyed by it.
                        local slot = index
                        index = index+1

                        if loc ~= nil then
                            --back onto the floor it was saved on, if the map's floors changed.
                            loc = Encounter.LocOnSavedFloor(loc, (group.spawnfloors or {})[slot])
                            print("SPAWN:: ", loc.floor, loc.isValidFloor)
                            if not loc.isValidFloor then
                                loc = loc.withCurrentFloor
                                print("SPAWN:: adjusted to", loc.floor, loc.isValidFloor)
                            end
                            local token = game.SpawnTokenFromBestiaryLocally(monsterid, loc, {
                                fitLocation = true
                            })
                            if token == nil then
                                --the encounter names a monster this game's bestiary does not have.
                                print("SPAWN:: no bestiary entry for monster", monsterid)
                                goto nextspawn
                            end

                            token.properties.initiativeGrouping = groupid
                            token.properties:OnCreateFromBestiary(token, groupid)


                            print("SPAWN:: SPAWNED TOKEN:", token.name ~= nil, "invisible = ", invisibleToPlayers[i] or false, "has appearance =", appearanceInfo)
                            if invisibleToPlayers[i] then
                                token.invisibleToPlayers = true
                            end

                            if type(appearanceInfo) == "string" then
                                token:SerializeAppearanceFromString(appearanceInfo)
                            end

                            token.properties.minHeroes = (group.monsterMinHeroes or {})[monsterid] or group.minHeroes

                            local balancing = group.balancing
                            if balancing ~= nil then
                                local numHeroes = dmhub.GetSettingValue("numheroes")
                                local info = balancing[numHeroes]
                                if info ~= nil then
                                    if type(info.stamina) == "number" then
                                        token.properties.max_hitpoints = info.stamina
                                    end
                                end
                            end

                            if squadNames~= nil then

                                token.properties.minionSquad = squadNames[nsquad]
                                nsquad = nsquad + 1
                                if nsquad > #squadNames then
                                    nsquad = 1
                                end
                            end

                            token:UploadToken()
                            game.UpdateCharacterTokens()

                            self.spawns[#self.spawns+1] = token.charid

                            if authoredIndexes[cloneIndex] ~= nil then
                                mountEntries[#mountEntries+1] = {
                                    group = authoredIndexes[cloneIndex],
                                    slot = slot,
                                    token = token,
                                }
                            end
                        end
                        ::nextspawn::
                    end

                    if initiativeQueue ~= nil then
                        initiativeQueue:SetInitiative(groupid, 0, 0)
                    end
                end

                ::continue::
            end

            --Put any monster that was saved riding another monster in this encounter
            --back in its saddle. Runs after every group is placed so a rider's mount
            --is already on the map.
            self.encounter:RestoreMounts(mountEntries)

            self:UploadDocument()
            if initiativeQueue ~= nil then
			    dmhub:UploadInitiativeQueue()
            end
        end,

        despawn = function(element)
            local charids = self:try_get("spawns", {})
            self.spawns = nil
            local index = 1
            local numHeroes = dmhub.GetSettingValue("numheroes")
            --every token we bank, tagged with the slot it is banked into, so the
            --mounts among them can be recorded once we know every token's slot.
            local mountEntries = {}
            print("SPAWN:: DESPAWNING MONSTERS:", #self.encounter.groups)
            for groupIndex,group in ipairs(self.encounter.groups) do
                group.appearances = {}
                group.invisibleToPlayers = {}
                group.mounts = {}
                --reinforcement (wave) groups are not placed up front, so they have no
                --tokens to despawn; skip them to keep the charid index aligned with spawn.
                if group.wave == nil and (group.minHeroes == nil or numHeroes >= group.minHeroes) then
                    local spawnIndex = 1
                    for monsterid,quantity in pairs(group.monsters or {}) do
                        --match the adjusted count used at spawn time so token ids stay aligned.
                        quantity = Encounter.AdjustedMonsterQuantity(group, monsterid, quantity, numHeroes)
            print("SPAWN:: DESPAWNING monsterid =", monsterid, quantity)
                        for i=1,quantity do
                            local tokenid = charids[index]
                            local token = dmhub.GetTokenById(tokenid or "")
                            index = index + 1
                            if token ~= nil then
                                group.spawnlocs = group.spawnlocs or {}
                                group.spawnlocs[spawnIndex] = token.loc
                                --the floor's id too: the floor number alone goes stale when floors change.
                                group.spawnfloors = group.spawnfloors or {}
                                group.spawnfloors[spawnIndex] = Encounter.StampSavedFloor(token.loc)
                                group.invisibleToPlayers[spawnIndex] = token.invisibleToPlayers or false
                                print("SPAWN:: INVISIBLE", spawnIndex, " =", group.invisibleToPlayers[spawnIndex])
                                if self.encounter.saveAppearances and token.appearanceChangedFromBestiary then
                                    group.appearances[#group.appearances+1] = token:SerializeAppearanceToString()
                                else
                                    group.appearances[#group.appearances+1] = false
                                end

                                mountEntries[#mountEntries+1] = {
                                    group = groupIndex,
                                    slot = spawnIndex,
                                    token = token,
                                }

                                spawnIndex = spawnIndex + 1
                            end
                        end
                    end
                end
            end

            --Also save the positions of any deployed reinforcements (wave groups).
            --These were not placed by the start-of-encounter spawn above; they were
            --spawned at runtime by LiveEncounter:DeployWave, which TAGGED each token
            --with its wave id, group index, and flat spawn slot. We scan the map for
            --those tags and bank each token's current position into the matching
            --authored wave group's spawnlocs. Scanning the map (rather than reading the
            --live encounter) means this works whether or not combat is still active and
            --regardless of which live encounter is current. Banking into the authored
            --encounter means the next time the wave deploys it comes up where the DM
            --left them.
            local waveCharids = {}
            local myWaveIds = {}
            for _,wave in ipairs(self.encounter:try_get("waves", {})) do
                myWaveIds[wave.id] = true
            end

            local groupsReset = {}
            for _,token in ipairs(dmhub.allTokens) do
                local waveid = token.properties:try_get("encounterWaveId")
                local gidx = token.properties:try_get("encounterGroupIndex")
                local slot = token.properties:try_get("encounterSpawnSlot")
                if waveid ~= nil and gidx ~= nil and slot ~= nil and myWaveIds[waveid] then
                    local group = self.encounter.groups[gidx]
                    if group ~= nil and group.wave == waveid then
                        --clear the group's slots once, the first time we touch it, so
                        --stale entries from a previous save don't linger.
                        if not groupsReset[gidx] then
                            groupsReset[gidx] = true
                            group.spawnlocs = {}
                            group.spawnfloors = {}
                            group.appearances = {}
                            group.invisibleToPlayers = {}
                        end
                        group.spawnlocs[slot] = token.loc
                        group.spawnfloors[slot] = Encounter.StampSavedFloor(token.loc)
                        group.invisibleToPlayers[slot] = token.invisibleToPlayers or false
                        if self.encounter.saveAppearances and token.appearanceChangedFromBestiary then
                            group.appearances[slot] = token:SerializeAppearanceToString()
                        else
                            group.appearances[slot] = false
                        end
                        mountEntries[#mountEntries+1] = {
                            group = gidx,
                            slot = slot,
                            token = token,
                        }
                        waveCharids[#waveCharids+1] = token.charid
                    end
                end
            end

            --Bank which monsters were riding which, before the tokens go away. It has
            --to be one pass over everything: a mount is saved as the slot it occupies,
            --so a rider in one group riding a monster in another can only be resolved
            --once every token's slot is known.
            self.encounter:RecordMounts(mountEntries)

            game.DeleteCharacters(charids)
            if #waveCharids > 0 then
                game.DeleteCharacters(waveCharids)
            end

            --UploadDocument (rather than _tmp_document:Upload directly) so a
            --missing _tmp_document is resolved via the documents table and any
            --failure is reported instead of silently losing the banked positions.
            self:UploadDocument()
        end,

        reset = function(element)
            local charids = self:try_get("spawns", {})
            game.DeleteCharacters(charids)
            game.Refresh{}
            element:ScheduleEvent("spawn", 0.1)
        end,

        create = function(element)
            if element.data.monitorid == nil then
                element.data.monitorid = dmhub.RegisterEventHandler("spawnFromBestiary", function(charids)
                    if not element:HasClass("focus") then
                        return
                    end

                    gui.SetFocus(nil)
                    element.data.encounter = nil

                    self.spawns = charids

                    --The engine places ALL of the encounter's monsters here, including
                    --reinforcement (wave) groups, as plain tokens. Tag the wave-group
                    --tokens so "Save and Remove" can bank their positions (mirrors the
                    --tags LiveEncounter:DeployWave applies for the in-combat path).
                    --The tokens are not always queryable the instant this fires, so
                    --(like the initiative-queue spawnFromBestiary handler) wait until
                    --they resolve before tagging.
                    local attempts = 20
                    local function tagWhenReady()
                        if mod.unloaded then return end
                        local allReady = true
                        for _,cid in ipairs(charids) do
                            if dmhub.GetTokenById(cid or "") == nil then
                                allReady = false
                                break
                            end
                        end
                        if not allReady and attempts > 0 then
                            attempts = attempts - 1
                            dmhub.Schedule(0.1, tagWhenReady)
                            return
                        end
                        self.encounter:TagWaveTokensFromSpawn(charids)
                        --UploadDocument for the missing-_tmp_document fallback
                        --and failure reporting (see RichTag:UploadDocument).
                        self:UploadDocument()
                    end
                    tagWhenReady()

                end)

            end
        end,
        destroy = function(element)
            if element.data.monitorid ~= nil then
                dmhub.DeregisterEventHandler(element.data.monitorid)
            end
        end,
        --Focus plus data.encounter arms the engine's click-to-place, so only
        --"Place on Map" sets data.encounter; any other click on the widget
        --disarms rather than sticking the roster to the cursor.
        press = function(element)
            element.data.encounter = nil
            gui.SetFocus(element)
        end,
        refreshTag = function(element, tag)
            self = tag or self
            m_balancedEncounter = self.encounter:CloneForNumberOfHeroes()

            --match the host sheet's page (opt-in; nil palette = app theme).
            --Only reassign styles when the palette actually changes so the
            --default case and steady-state renders stay no-ops.
            local pal = MarkdownDocument.PageSkinPalette(self:GetDocument())
            local sig = pal ~= nil and (pal.page .. "/" .. pal.ink .. "/" .. pal.accent) or nil
            if sig ~= m_palSignature then
                m_palSignature = sig
                element.styles = WidgetStyles(pal)
            end
        end,

        multimonitor = {"numheroes", "encounterpartymanual", "encounterpartylevel", "encounterpartyvictories"},
        monitor = function(element)
            element:FireEventTree("refreshTag")
        end,

        --sent when this tag's encounter is changed from its editor card, so
        --the page shows the change straight away.
        richEncounterChanged = function(element, tag)
            if rawequal(tag, self) then
                element:FireEventTree("refreshTag")
            end
        end,

        headerPanel,

        gui.Panel{
            classes = {"encounterWidgetDivider"},
            width = "100%",
            height = 1,
            bgimage = true,
        },

        bodyPanel,
    }

    return resultPanel
end

function RichEncounter.CreateEditor(self)
    local resultPanel

    --Call after changing this tag's encounter. Autosave only notices typing,
    --so we tell the document it was edited.
    local function EncounterChanged()
        resultPanel:FireEventTree("refreshEditor")
        local documentPanel = resultPanel:FindParentWithClass("documentPanel")
        if documentPanel ~= nil then
            documentPanel:FireEventTree("richEncounterChanged", self)
        end
        CustomDocument.NotifyEdited(resultPanel)
    end

    --Dropdown entries for the saved encounters, sorted by name. Players get
    --none: saved encounters are for the Director only.
    local function SavedEncounterOptions()
        local options = {}
        if dmhub.isDM then
            for id, encounter in unhidden_pairs(dmhub.GetTable(Encounter.tableName) or {}) do
                options[#options + 1] = { id = id, text = encounter.name }
            end
            table.sort(options, function(a, b) return string.lower(a.text) < string.lower(b.text) end)
        end
        table.insert(options, 1, { id = "", text = "Load saved..." })
        return options
    end

    local loadDropdown = gui.Dropdown{
        classes = cond(dmhub.isDM, {}, {"collapsed"}),
        width = "100%",
        height = 18,
        fontSize = 12,
        vmargin = 2,
        idChosen = "",
        hasSearch = true,
        --wider than the card so long encounter names fit.
        menuWidth = 260,
        menuAlign = "left",
        options = SavedEncounterOptions(),
        hover = gui.Tooltip("Replace this encounter with a copy of one saved in the Encounters panel."),
        monitorAssets = true,
        refreshAssets = function(element)
            element.options = SavedEncounterOptions()
        end,
        change = function(element)
            local chosen = element.idChosen
            element.idChosen = ""
            local saved = (dmhub.GetTable(Encounter.tableName) or {})[chosen]
            if chosen == "" or saved == nil then
                return
            end
            self.encounter = RichEncounter.CopyEncounter(saved)
            EncounterChanged()
        end,
    }

    local titleLabel = gui.Label{
        width = "100%-54",
        height = 18,
        lmargin = 2,
        halign = "left",
        bold = true,
        fontSize = 14,
        minFontSize = 8,
        refreshEditor = function(element)
            element.text = self.encounter.name
        end,
    }

    local headerPanel = gui.Panel{
        classes = {"encounterEditorHeader"},
        width = "100%",
        flow = "horizontal",
        height = 18,
        bgimage = true,
        borderWidth = 1,

        titleLabel,

        gui.Label{
            width = 40,
            height = "auto",
            fontSize = 12,
            minFontSize = 8,
            halign = "right",
            valign = "center",
            refreshEditor = function(element)
                local ev = self.encounter:CountEDS()
                element.text = string.format("EV: %d", ev)
            end,
        },

        gui.Button{
            classes = {"settingsButton"},
            width = 12,
            height = 12,
            valign = "center",
            halign = "right",
            click = function(element)
                self.encounter:CreateEditorDialog{
                    mode = "Save",
                    journal = true,
                    folder = HostFolder(self),
                    save = function()
                        EncounterChanged()
                    end
                }
            end,
        },
    }

    local textPanel = gui.Label{
        classes = {"encounterEditorText"},
        width = "100%",
        height = "100% available",
        fontSize = 12,
        minFontSize = 8,
        pad = 4,
        textAlignment = "topleft",
        bgimage = true,
        bgcolor = "clear",
        borderWidth = 1,
        refreshEditor = function(element)
            element.text = self.encounter:Describe()
        end,
    }

    resultPanel = gui.Panel{
        styles = ThemeEngine.MergeTokens({
            {
                selectors = {"encounterEditorHeader"},
                bgcolor = "@bg",
                borderColor = "@fgStrong",
            },
            {
                selectors = {"encounterEditorText"},
                borderColor = "@border",
            },
        }),
        flow = "vertical",
        width = 160,
        height = "100%",
        refreshEditor = function(element, tag)
            self = tag or self
        end,
        headerPanel,
        loadDropdown,
        textPanel,
    }

    return resultPanel
end


MarkdownDocument.RegisterRichTag(RichEncounter)


--The encounter builder's party bar as a journal widget: the Heroes / Level /
--Victories every encounter in the game is balanced against (see
--Encounter.CurrentParty), and the way back to the player party once overridden.
---@class RichEncounterParty: RichTag
--- @field new fun(o?: table): RichEncounterParty
RichEncounterParty = RegisterGameType("RichEncounterParty", "RichTag")
RichEncounterParty.tag = "encounterparty"
RichEncounterParty.pattern = "^encounterparty$"
RichEncounterParty.hasEdit = false

local function PartyStyles(pal)
    local styles = {}

    if pal ~= nil then
        styles[#styles + 1] = { selectors = {"label", "~button"}, color = pal.ink }
        styles = table.append_arrays(styles, MarkdownDocument.PageSkinDropdownStyles(pal))
    end

    return ThemeEngine.MergeTokens(styles)
end

function RichEncounterParty.CreateDisplay(self)
    local resultPanel
    local m_palSignature = nil

    local function Field(caption, key, min, max)
        local options = {}
        for n = min, max do
            options[#options + 1] = { id = tostring(n), text = tostring(n) }
        end

        return gui.Panel{
            flow = "vertical",
            width = "auto",
            height = "auto",
            rmargin = 12,

            gui.Label{
                width = "auto",
                height = "auto",
                fontSize = 11,
                bold = true,
                bmargin = 2,
                text = caption,
            },

            gui.Dropdown{
                width = 80,
                height = 24,
                fontSize = 13,
                options = options,
                idChosen = tostring(Encounter.CurrentParty()[key]),
                refreshParty = function(element)
                    ---@cast element Dropdown
                    element.idChosen = tostring(Encounter.CurrentParty()[key])
                end,
                change = function(element)
                    ---@cast element Dropdown
                    local party = Encounter.CurrentParty()
                    party[key] = tonumber(element.idChosen)
                    Encounter.SetManualParty(party)
                    resultPanel:FireEventTree("refreshParty")
                end,
            },
        }
    end

    --only the Director can write the game settings behind this.
    resultPanel = gui.Panel{
        classes = cond(dmhub.isDM, {}, {"collapsed"}),
        width = "auto",
        height = "auto",
        halign = "left",
        flow = "vertical",
        styles = PartyStyles(nil),

        refreshTag = function(element, tag)
            local pal = MarkdownDocument.PageSkinPalette((tag or self):GetDocument())
            local sig = pal ~= nil and (pal.page .. "/" .. pal.ink .. "/" .. pal.accent) or nil
            if sig ~= m_palSignature then
                m_palSignature = sig
                element.styles = PartyStyles(pal)
            end
            element:FireEventTree("refreshParty")
        end,

        multimonitor = {"numheroes", "encounterpartymanual", "encounterpartylevel", "encounterpartyvictories"},
        monitor = function(element)
            element:FireEventTree("refreshParty")
        end,

        gui.Panel{
            flow = "horizontal",
            width = "auto",
            height = "auto",

            Field("Heroes", "numHeroes", Encounter.RebalanceHeroCounts[1], Encounter.RebalanceHeroCounts[#Encounter.RebalanceHeroCounts]),
            Field("Level", "level", 1, 10),
            Field("Victories", "victories", 0, 15),
        },

        gui.Label{
            width = "auto",
            height = "auto",
            halign = "left",
            fontSize = 11,
            tmargin = 6,
            text = "From the player party",
            refreshParty = function(element)
                element:SetClass("collapsed", Encounter.CurrentParty().manual)
            end,
            create = function(element)
                element:FireEvent("refreshParty")
            end,
        },

        gui.Button{
            width = 160,
            height = 24,
            fontSize = 12,
            halign = "left",
            tmargin = 6,
            text = "",
            hover = gui.Tooltip("Go back to the Heroes / Level / Victories worked out from the heroes in the player party, and keep them up to date with it."),
            refreshParty = function(element)
                local manual = Encounter.CurrentParty().manual
                element:SetClass("collapsed", not manual)
                if manual then
                    local auto = Encounter.AutoParty()
                    element.text = string.format("Use party: %d / %d / %d", auto.numHeroes, auto.level, auto.victories)
                end
            end,
            create = function(element)
                element:FireEvent("refreshParty")
            end,
            press = function(element)
                Encounter.ClearManualParty()
                resultPanel:FireEventTree("refreshParty")
            end,
        },
    }

    return resultPanel
end

MarkdownDocument.RegisterRichTag(RichEncounterParty)
