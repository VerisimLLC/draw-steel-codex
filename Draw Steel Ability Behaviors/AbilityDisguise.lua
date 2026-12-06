local mod = dmhub.GetModLoading()

--- @class ActivatedAbilityDisguiseBehavior:ActivatedAbilityBehavior
--- @field new fun(o?: table): ActivatedAbilityDisguiseBehavior
--- @field mode string "target": the caster looks like the first target. "bestiary": each target looks like monsterType.
--- @field monsterType string Bestiary monster id used in "bestiary" mode.
--- @field appearanceName? string Alternate Appearance whose saved look, if the disguised creature has one, is used instead of the source's.
--- @field ongoingEffect? string Effect applied to the disguised creature; the disguise lasts while it does. Unset on older content, which applies its own effect.
ActivatedAbilityDisguiseBehavior = RegisterGameType("ActivatedAbilityDisguiseBehavior", "ActivatedAbilityBehavior")

ActivatedAbilityDisguiseBehavior.summary = 'Disguises as Another Creature'
ActivatedAbilityDisguiseBehavior.mode = 'target'
ActivatedAbilityDisguiseBehavior.monsterType = 'none'

ActivatedAbility.RegisterType
{
	id = 'disguise',
	text = 'Disguise',
	createBehavior = function()
		return ActivatedAbilityDisguiseBehavior.new{
		}
	end
}

--First app build with CharacterToken:AddDisguise (one stored look per Disguise effect).
--Older builds fall back to the single DisguiseAs slot. Once 0.0.901 is the oldest
--supported build, remove this gate and the fallback in Cast.
local KEYED_DISGUISE_MIN_VERSION = {0, 0, 901}

--- True if this app build has CharacterToken:AddDisguise.
--- @return boolean
local function EngineHasKeyedDisguises()
    local have = {}
    for versionPart in string.gmatch(tostring(dmhub.version or ""), "%d+") do
        have[#have+1] = tonumber(versionPart)
    end
    for i, want in ipairs(KEYED_DISGUISE_MIN_VERSION) do
        local part = have[i] or 0
        if part ~= want then
            return part > want
        end
    end
    return true
end

--The disguise only copies the source's token art, so also record the body traits
--(footprints, blood) of the creature being imitated: while the disguise shows, the
--disguised creature walks and bleeds like it (creature:GetFormBodyTrait).
--- @param sourceProps Creature the creature being imitated
--- @return table<string, string>
local function CaptureDisguiseTraits(sourceProps)
    local traits = sourceProps:CaptureBodyTraits()
    --never empty (all-default traits must still count as a form), and handy when debugging.
    traits.source = sourceProps:try_get("monster_type") or "creature"
    return traits
end

--- Legacy disguise: traits stored on the creature itself, used while Disguised is above 0.
--- @param tok CharacterToken the creature taking the disguise
--- @param sourceProps Creature the creature it now looks like
local function RecordDisguiseTraits(tok, sourceProps)
    if tok.properties == nil or sourceProps == nil then
        return
    end

    local traits = CaptureDisguiseTraits(sourceProps)

    tok:ModifyProperties{
        description = "Disguise",
        combine = true,
        execute = function()
            tok.properties.disguiseTraits = traits
        end,
    }
end

--- Applies this behavior's ongoing effect to the disguised creature.
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @param tok CharacterToken the creature taking the disguise
--- @param effectOptions table passed to creature:ApplyOngoingEffect (disguiseKey, disguiseTraits)
function ActivatedAbilityDisguiseBehavior:ApplyDisguiseEffect(ability, casterToken, tok, effectOptions)
    local casterInfo = {
        tokenid = casterToken.charid,
    }
    if ability:RequiresConcentration() and casterToken.properties:HasConcentration() then
        casterInfo.concentrationid = casterToken.properties:MostRecentConcentration().id
    end

    effectOptions.untilEndOfTurn = self.durationUntilEndOfTurn

    tok:ModifyProperties{
        description = "Disguise",
        combine = true,
        execute = function()
            tok.properties:ApplyOngoingEffect(self.ongoingEffect, self:try_get("duration"), casterInfo, effectOptions)
        end,
    }
end

--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @param targets {loc: Loc, token: CharacterToken}[]
--- @param options table
function ActivatedAbilityDisguiseBehavior:Cast(ability, casterToken, targets, options)
    --Who takes a disguise and whose look it copies: the caster copies the first target,
    --or in "bestiary" mode every target copies the chosen monster.
    local disguises = {}
    if self.mode == "bestiary" then
        local monster = assets.monsters[self.monsterType]
        if monster ~= nil then
            for _,target in ipairs(targets) do
                local tok = target.token
                if tok ~= nil and tok.valid then
                    disguises[#disguises+1] = {tok = tok, source = monster.info, sourceProps = monster.properties}
                end
            end
        end
    else
        for _,target in ipairs(targets) do
            local tok = target.token
            if tok ~= nil and tok.valid then
                disguises[#disguises+1] = {tok = casterToken, source = tok, sourceProps = tok.properties}
                break
            end
        end
    end

    local appearanceName = self:try_get("appearanceName", nil)
    local hasEffect = self:try_get("ongoingEffect") ~= nil
    local keyed = hasEffect and EngineHasKeyedDisguises()

    for _,entry in ipairs(disguises) do
        local tok = entry.tok
        if keyed and tok.properties ~= nil and entry.sourceProps ~= nil then
            --The look is stored on the token under a new key and the effect carries the key,
            --so the look lasts exactly as long as the effect. Looks of ended effects are
            --dropped here: liveKeys lists the ones still in use.
            local key = dmhub.GenerateGuid()
            local liveKeys = {}
            for _,cond in ipairs(tok.properties:ActiveOngoingEffects(true)) do
                local liveKey = cond:try_get("disguiseKey")
                if liveKey ~= nil then
                    liveKeys[#liveKeys+1] = liveKey
                end
            end
            liveKeys[#liveKeys+1] = key

            tok:AddDisguise(key, entry.source, appearanceName, liveKeys)
            self:ApplyDisguiseEffect(ability, casterToken, tok, {
                disguiseKey = key,
                disguiseTraits = CaptureDisguiseTraits(entry.sourceProps),
            })
        else
            tok:DisguiseAs(entry.source, appearanceName)
            RecordDisguiseTraits(tok, entry.sourceProps)
            if hasEffect then
                --No stored look for this effect (older app build or no creature data): the
                --effect's Disguised modifier is what makes the disguise show.
                self:ApplyDisguiseEffect(ability, casterToken, tok, {})
            end
        end
    end
end

function ActivatedAbilityDisguiseBehavior:EditorItems(parentPanel)
    local panel = gui.Panel{
        width = "100%",
        height = "auto",
        flow = "vertical",
    }

    local Refresh
    Refresh = function()
        local children = {}

        children[#children+1] = gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Mode",
            },
            gui.Dropdown{
                classes = {"formDropdown"},
                options = {
                    {text = "Target Creature", id = "target"},
                    {text = "From Monster Book", id = "bestiary"},
                },

                idChosen = self.mode,
                change = function(element)
                    ---@cast element Dropdown
                    self.mode = element.idChosen --[[@as string]]
                    Refresh()
                end,
            }
        }

        if self.mode == "bestiary" then
            local monsterOptions = {}
            for key,monster in pairs(assets.monsters) do
                if not monster.hidden and monster.name ~= nil then
                    monsterOptions[#monsterOptions+1] = {
                        id = key,
                        text = monster.name,
                    }
                end
            end

            children[#children+1] = gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Monster",
                },
                gui.Dropdown{
                    classes = {"formDropdown"},
                    options = monsterOptions,
                    idChosen = self.monsterType,
                    sort = true,
                    hasSearch = true,
                    change = function(element)
                        ---@cast element Dropdown
                        self.monsterType = element.idChosen --[[@as string]]
                    end,
                }
            }
        end

        children[#children+1] = gui.Panel{
            classes = {"formPanel"},
            gui.Label{
                classes = {"formLabel"},
                text = "Appearance Name:",
                hover = gui.Tooltip("The appearance name used for this. If given, and the creature has an Alternative Appearance Modifier it will allow the user to customize the appearance on their character sheet."),
            },
            gui.Input{
                classes = {"formInput"},
                text = self:try_get("appearanceName", ""),
                change = function(element)
                    self.appearanceName = element.text
                end,
            }
        }

        --The disguise lasts while this effect does. "Edit Effect" on a new effect starts it
        --with a Disguised modifier so GoblinScript sees the creature as disguised.
        local effectItems = {}
        self:OngoingEffectEditor(parentPanel, effectItems, {disguise = true})
        for _,item in ipairs(effectItems) do
            children[#children+1] = item
        end

        panel.children = children
    end

    Refresh()

    return {panel}
end