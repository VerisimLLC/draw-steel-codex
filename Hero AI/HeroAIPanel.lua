local mod = dmhub.GetModLoading()

--The Hero AI panel: pick which heroes the AI plays, and start or stop the AI.
--The AI itself is the Monster AI's background process; Hero AI only adds the
--heroes' side to it (see HeroAI.lua).

local HeroAIPanel

DockablePanel.Register{
    name = "Hero AI",
    icon = "phosphor/cpu-light.png",
    minHeight = 60,
    dmonly = true,
    content = function()
        return HeroAIPanel()
    end,
}

--Heroes on the current map, sorted by name.
--- @return CharacterToken[]
local function HeroesOnMap()
    local result = {}
    for _,token in ipairs(dmhub.allTokens) do
        if HeroAI.IsHeroToken(token) then
            result[#result+1] = token
        end
    end
    table.sort(result, function(a, b)
        return tostring(a.name or a.charid) < tostring(b.name or b.charid)
    end)
    return result
end

local function AIRunning()
    return MonsterAI.active == true and MonsterAI.IsAIRunning() == true
end

HeroAIPanel = function()
    local heroList
    local statusLabel
    local startButton

    --One row per hero; rebuilt when the set of heroes changes.
    local rowsKey = nil
    local function RefreshRows()
        local heroes = HeroesOnMap()
        local ids = {}
        for _,token in ipairs(heroes) do
            ids[#ids+1] = token.charid
        end
        local key = table.concat(ids, ",")
        if key ~= rowsKey then
            rowsKey = key
            local children = {}
            for _,token in ipairs(heroes) do
                local charid = token.charid
                children[#children+1] = gui.Check{
                    text = token.name or "Hero",
                    width = "100%",
                    height = 22,
                    fontSize = 16,
                    value = HeroAI.IsControlled(charid),
                    data = {charid = charid},
                    change = function(element)
                        HeroAI.SetControlled(charid, element.value)
                    end,
                }
            end
            if #children == 0 then
                children[1] = gui.Label{
                    text = "No heroes on this map.",
                    width = "100%",
                    height = "auto",
                    fontSize = 14,
                }
            end
            heroList.children = children
        else
            for _,child in ipairs(heroList.children) do
                if child.data.charid ~= nil then
                    child.value = HeroAI.IsControlled(child.data.charid)
                end
            end
        end
        local running = AIRunning()
        statusLabel.text = running and "AI is running." or "AI is stopped."
        startButton.text = running and "Stop AI" or "Start AI"
    end

    heroList = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
    }

    statusLabel = gui.Label{
        text = "",
        width = "auto",
        height = "auto",
        fontSize = 14,
        valign = "center",
    }

    startButton = gui.Button{
        text = "Start AI",
        width = 100,
        height = 24,
        fontSize = 14,
        hmargin = 8,
        click = function(element)
            if AIRunning() then
                MonsterAI.StopAI()
            else
                MonsterAI.StartAI()
            end
            RefreshRows()
        end,
    }

    --Play all also covers heroes created later (see HeroAI.SetPlayAll).
    local function SetAll(on)
        HeroAI.SetPlayAll(on)
        RefreshRows()
    end

    local resultPanel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
        pad = 6,
        borderBox = true,
        monitorGame = mod:GetDocumentPath(HeroAI.controlDocId),
        refreshGame = function(element)
            RefreshRows()
        end,
        create = function(element)
            RefreshRows()
        end,
        thinkTime = 1,
        think = function(element)
            RefreshRows()
        end,

        gui.Panel{
            flow = "horizontal",
            width = "100%",
            height = "auto",
            vmargin = 4,
            statusLabel,
            startButton,
        },
        gui.Panel{
            flow = "horizontal",
            width = "100%",
            height = "auto",
            vmargin = 4,
            gui.Button{
                text = "Play all",
                width = 90,
                height = 22,
                fontSize = 14,
                click = function(element)
                    SetAll(true)
                end,
            },
            gui.Button{
                text = "Play none",
                width = 90,
                height = 22,
                fontSize = 14,
                hmargin = 8,
                click = function(element)
                    SetAll(false)
                end,
            },
        },
        heroList,
    }

    return resultPanel
end
