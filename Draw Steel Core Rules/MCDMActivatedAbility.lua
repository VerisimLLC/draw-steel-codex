local mod = dmhub.GetModLoading()

--Player-facing ability card text lives in UIText so it can be reworded without code changes.
local g_text = UIText.Define("MCDMActivatedAbility")
g_text("ability.oppositeSquareOccupied", [[The opposite adjacent square is occupied, so you cannot push the target.]])

--Set in the ability's data (there is no editor field). When true, the ability card warns
--if another creature stands in the square on the far side of the caster from a target.
ActivatedAbility.warnOppositeSquareOccupied = false

--effectImplemented is deprecated. Use the 'implementation' field instead.
--kept as a default so old serialized data doesn't error on access.
ActivatedAbility.effectImplemented = true

--the bold word before the description on the card ("Effect:", "Special:"), without the colon.
ActivatedAbility.effectLabel = "Effect"

--- The bold word to show before an ability's effect, without the colon: the saved
--- label trimmed, or "Effect" when there is none. Every card that draws the label uses this.
--- @param value any the saved effectLabel
--- @return string
function ActivatedAbility.CardEffectLabel(value)
    local label = type(value) == "string" and trim(value) or ""
    if label == "" then
        return "Effect"
    end
    return label
end

--hideSightlines: while this ability waits at its cast confirmation prompt, the
--action bar draws red sight-line arrows from every enemy with a clear view of
--the caster -- the same arrows the Hide maneuver's cover-or-concealment gate
--shows on hover. Set it on "you may hide" prompt abilities (e.g. the one Black
--Ash Teleport invokes after the teleport) so the player can see who would spot
--them before deciding to hide.
ActivatedAbility.hideSightlines = false

--The targeting-mode slider on the ability card. Its positions, in slider order:
--  "enemies" -- enemy creatures only; the caster's own side is never offered
--  false     -- any creature, friend or foe
--  true      -- objects only
--  "all"     -- creatures and objects
--
--"enemies" is the default, and it is a convenience for the player doing the
--clicking rather than a rule: while attacking, don't make them pick their way
--around their own party. It therefore only applies to a strike aimed at a
--chosen target. An area ability affects whoever is in its area per the rules,
--and everything else (heals, buffs, grabs) has to be able to name an ally, so
--both of those read "enemies" as plain false -- any creature -- and the slider
--shows that position instead.

local g_settingTargetObjects = setting {
    id = "targetobjects",
    default = "enemies",
    storage = "preference",
}

--Which ability a stored "Objects" was chosen on. objectTarget is set on nearly
--every strike, so letting that position persist preference-wide leaves them all
--with no creature to click, for good. Nil at load, so a restart clears it.
--Reports NZZ7QH5W / 5FFRQ2DF / 9TYWTXFB.
local g_targetModeAbilityKey = nil

--Which ability the player deliberately clicked "Enemies" on while another
--creature was directing the cast. Such a cast does not open on "Enemies" (see
--GetTargetMode), but the position stays on the slider, and this is what makes
--one click on it stick instead of being overridden straight back. Mirrors
--g_targetModeAbilityKey above, including being nil at load.
local g_targetModeEnemiesAbilityKey = nil

--- @param ability ActivatedAbility
--- @return string Not every ability carries a guid, so fall back to the name.
local function TargetModeKey(ability)
    return ability:try_get("guid") or ability:try_get("name") or ""
end

local g_targetModeText = {
    ["enemies"] = "Enemies",
    [false]     = "Creatures",
    [true]      = "Objects",
    ["all"]     = "All",
}

--- True for an ability the "Enemies" slider position applies to: a strike the
--- player aims at chosen targets rather than one that fills an area.
--- @return boolean
function ActivatedAbility:IsNonAreaStrike()
    return self:HasKeyword("Strike") and (not self:HasKeyword("Area"))
end

--- The positions to show on this ability's targeting slider, in order, or nil
--- if the ability offers no meaningful choice and the slider should be hidden.
--- @return nil|{id: any, text: string}[]
function ActivatedAbility:TargetModeOptions()
    --an object-only ability has no creatures to choose between.
    if self.targetAllegiance == "none" then
        return nil
    end

    local canTargetObjects = (self.objectTarget and true) or false
    local canTargetFriends = self.targetAllegiance ~= "enemy"

    ---@type (string|boolean)[]
    local ids
    if self:IsNonAreaStrike() then
        --"Creatures" (friend or foe) is only a distinct choice if the ability
        --is allowed to name a friend in the first place; an enemy-allegiance
        --ability already excludes them, so that position is dropped.
        ids = {"enemies"}
        --An ability overridden to target allies has no enemies to pick,
        --so leave out the "Enemies" option.
        if self:try_get("_tmp_targetingOverride") == "ally" and self.targetAllegiance == "ally" then
            if not canTargetObjects then
                return nil
            end
            ids = {}
        end
        if canTargetFriends then ids[#ids+1] = false end
        if canTargetObjects then
            ids[#ids+1] = true
            --"All" only says something once there are objects to add to the
            --creatures; without them it is just "Creatures" under another name.
            ids[#ids+1] = "all"
        end

        --with no friends to withhold and no objects to offer, "Enemies" and
        --"All" would pick out the same targets. Show nothing rather than a
        --slider that does nothing.
        if (not canTargetFriends) and (not canTargetObjects) then
            return nil
        end
    elseif canTargetObjects then
        --unchanged for everything that is not a single-target strike.
        ids = {false, true, "all"}
    else
        return nil
    end

    local result = {}
    for _,id in ipairs(ids) do
        result[#result+1] = { id = id, text = g_targetModeText[id] }
    end

    return result
end

--- The slider position this ability is currently using: the player's stored
--- preference, clamped to a position this ability actually offers, so the bar
--- and the target list can never disagree.
--- @return false|true|'all'|'enemies'
function ActivatedAbility:GetTargetMode()
    local value = g_settingTargetObjects:Get()
    local options = self:TargetModeOptions()

    --"Enemies" is evaluated against the creature making the strike, so on a
    --cast another creature is directing (a monster forcing its victim to strike
    --"a creature of the attacker's choice") it withholds the victim's own
    --allies -- precisely the creatures the attacker may name -- and reads as a
    --prohibition. Such a cast opens on "Creatures" instead. The position itself
    --is left on the slider, since a deliberate click on it is still a choice
    --the player is entitled to make. Report 2P99A7MU.
    if value == "enemies" and self:try_get("_tmp_aimedByOpposingCreature", false)
        and g_targetModeEnemiesAbilityKey ~= TargetModeKey(self) then
        value = false
    end

    --another ability's "Objects" says nothing about this one: use our default.
    if value == true and g_targetModeAbilityKey ~= TargetModeKey(self) then
        if options == nil then
            return false
        end
        return options[1].id
    end

    if options == nil then
        --no slider: "enemies" has no meaning here, so it reads as any creature.
        if value == "enemies" then
            return false
        end
        return value
    end

    for _,option in ipairs(options) do
        if option.id == value then
            return value
        end
    end

    --a stored "all" on an ability with no objects to target means the same
    --thing as "Creatures", so land there rather than falling back to
    --"Enemies", which would silently withhold the caster's own side.
    if value == "all" then
        for _,option in ipairs(options) do
            if option.id == false then
                return false
            end
        end
    end

    return options[1].id
end

--- Resolve this ability's slider position into the two things the target list
--- actually needs.
--- @return false|true|'all' objectMode Whether to offer creatures, objects or both.
--- @return boolean enemiesOnly Whether the caster's own side is withheld.
function ActivatedAbility:GetTargetingMode()
    local mode = self:GetTargetMode()
    if mode == "enemies" then
        return false, true
    end
    --"enemies" returned above.
    ---@cast mode false|true|'all'

    return mode, false
end

--- Why the player can't pick targetToken with this ability because it is an
--- object, or nil. Only objects a strike could hit count (attackable objects and
--- creatures treated as objects), so the action bar can show them as invalid with
--- this reason instead of leaving them unlit and the player guessing.
--- @param casterToken CharacterToken
--- @param targetToken CharacterToken
--- @param symbols nil|table
--- @return nil|string
function ActivatedAbility:ObjectTargetingReason(casterToken, targetToken, symbols)
    --A hidden object (a concealed trap) gets no reason: an "invalid" marker on it
    --would show players where it is. TargetPassesFilter then refuses it silently.
    if ActivatedAbility.ObjectHiddenFromLocalPlayer(targetToken) then
        return nil
    end

    local treatAsObject = (not targetToken.isObject) and targetToken.properties ~= nil
        and targetToken.properties:try_get("treatAsObject", false)
    local attackableObject = targetToken.isObject and targetToken.isAttackableObject
    if not (treatAsObject or attackableObject) then
        return nil
    end

    --abilities set to "conditional" already list every object and decide with their own filter.
    if self.objectTarget == "conditional" then
        return nil
    end

    if self.objectTarget ~= true then
        --some objects let any strike target them (a setting on the object); those are fine.
        if attackableObject and self:ObjectGrantsTargeting(casterToken, targetToken, symbols or {}) then
            return nil
        end
        --a mundane object (a barrel) gets no marker at all, so a strike doesn't light up every prop.
        if attackableObject and ActivatedAbility.IsMundaneTarget(targetToken) then
            return nil
        end
        return "This ability cannot target objects"
    end

    --With the slider off "Objects", the action bar drops mundane objects without a marker.
    return nil
end

--- True for an object flagged "Mundane Target" on its Targetable component (a
--- barrel, a door). Abilities offer it only with the targeting slider on "Objects"
--- or "All"; an object without the flag is offered alongside creatures.
--- It changes no rules: an ability that cannot target objects still cannot.
--- @param targetToken CharacterToken
--- @return boolean
function ActivatedAbility.IsMundaneTarget(targetToken)
    if not (targetToken.isObject and targetToken.isAttackableObject) then
        return false
    end
    local props = targetToken.properties
    return props ~= nil and props:try_get("mundaneTarget", false) == true
end

-- Custom rules for the spellInfo / roll-dialog panel. Plain rule tables (NOT
-- gui.Style objects) because they are routed through ThemeEngine.MergeStyles,
-- which iterates each rule with pairs() to resolve @tokens. All colors use
-- scheme @tokens so the panel tracks the active color scheme.
SpellRenderStyles = {
    -- The ability card itself: simple rounded card, matching the monster
    -- sheet's ms-card grammar.
    {
        selectors = "#spellInfo",
        width = "100%",
        height = 'auto',
        flow = 'vertical',
        halign = 'left',
        valign = 'center',
        bgcolor = "@bgAlt",
        border = 1,
        borderColor = "@border",
        cornerRadius = 6,
        vmargin = 4,
    },
    {
        selectors = { "hoverable", "#spellInfo" },
        bgcolor = "@bgAlt",
    },
    {
        selectors = { "hoverable", "hovered", "#spellInfo" },
        brightness = 1.5,
        transitionTime = 0.2,
    },

    {
        selectors = { "heading", "hovered" },
        brightness = 3,
    },

    {
        classes = { "label" },
        fontSize = 14,
        color = '@fg',
        width = '100%',
        height = 'auto',
        halign = 'left',
        textAlignment = 'left',
    },

    {
        classes = { "label", "#spellName" },
        color = '@fg',
        bgimage = "panels/square.png",
        bgcolor = "clear",
        fontSize = 14,
        fontFace = "Newzald",
        width = '100%',
        height = 'auto',
        halign = 'left',
        valign = 'top',
        wrap = true,
        fontWeight = "black",
    },

    {
        classes = { "subheading" },
        color = '@danger',
        fontSize = 24,
        bold = true,
    },

    {
        classes = { "label", "#spellSummary" },

        italics = true,
        color = '@fgMuted',
        fontSize = 12,
        width = 'auto',
        height = 'auto',
        halign = 'left',
        valign = 'top',
    },

    {
        classes = { "divider" },

        bgimage = 'panels/square.png',
        bgcolor = '@border',
        width = '100%',
        height = 1,
        halign = 'center',
        valign = 'top',
        vmargin = 4,
    },
    {
        classes = { "description" },
        color = '@fg',
        width = '96%',
    },
    {
        classes = { "label", "highlight" },
        color = '@fgInverse',
    },
    {
        classes = { "abilitySection" },
        bgimage = true,
        bgcolor = "clear",
    },
    {
        classes = { "abilitySection", "highlight" },
        bgcolor = "@accent",
        color = "@fgInverse",
    },


    -- MCDM tab graphics: tab background tinted to the scheme accent. NOTE the
    -- tab art (TabBGImage) is a gold-baked PNG, so the accent tint multiplies
    -- rather than cleanly recolors; a white-silhouette asset would tint cleanly.
    {
        selectors = { "goldTab" },
        bgcolor = "@accent",
    },
    {
        selectors = { "goldTabLabel" },
        color = "@fgInverse",
    },

    -- Implementation chip styles
    {
        classes = { "implementationChip" },
        height = "auto",
        width = "auto",
        lmargin = 3,
        fontSize = 14,
        bgimage = "panels/square.png",
        bgcolor = "clear",
        bold = false,
        color = "@fg",
        valign = "top",
    },
    {
        classes = { "implementationChip", "wontimplement" },
        color = "@implStatus0",
    },
    {
        classes = { "implementationChip", "unimplemented" },
        color = "@implStatus1",
    },
    {
        classes = { "implementationChip", "bronze" },
        color = "@implStatus2",
    },
    {
        classes = { "implementationChip", "silver" },
        color = "@implStatus3",
    },
    {
        classes = { "implementationChip", "gold" },
        color = "@implStatus4",
    },
    {
        classes = { "implementationDiamond", "wontimplemented" },
        bgcolor = "@implStatus0",
    },
    {
        classes = { "implementationDiamond", "unimplemented" },
        bgcolor = "@implStatus1",
    },
    {
        classes = { "implementationDiamond", "bronze" },
        bgcolor = "@implStatus2",
    },
    {
        classes = { "implementationDiamond", "silver" },
        bgcolor = "@implStatus3",
    },
    {
        classes = { "implementationDiamond", "gold" },
        bgcolor = "@implStatus4",
    },

}

-- The action color key used to color-code ability title bands across the app
-- (the monster sheet cards and the ability card header). Deliberately
-- scheme-independent literals rather than theme tokens: the key is a fixed
-- semantic code (Main Action = red, Maneuver = blue, Triggered = green,
-- Move = orange, No Action = black, Traits/Other = purple) and must not
-- drift when a theme remaps its status colors.
ActivatedAbility.actionColorKey = {
    ["ms-action-main"] = "#8E2B2B",
    ["ms-action-maneuver"] = "#2C5F8A",
    ["ms-action-triggered"] = "#2E7048",
    ["ms-action-move"] = "#B97A24",
    ["ms-action-none"] = "#1C1C1C",
    ["ms-action-other"] = "#5E3A78",
    --The malice cost diamond's inner-diamond red (see RichResource.lua /
    --the action bar costDiamond), so malice features match the icon.
    ["ms-action-malice"] = "#DE1E47",
}

--- Which color-key class this ability's title band gets, from its action
--- economy. Villain actions count as main actions. A real action economy
--- (main/maneuver/triggered) wins over a malice cost -- a malice-costing
--- maneuver is still a maneuver -- so malice red is reserved for malice
--- features with no action of their own.
--- @return string
function ActivatedAbility:ActionColorKeyClass()
    if self:has_key("villainAction") or self.categorization == "Villain Action" then
        return "ms-action-main"
    end

    local rid = self:ActionResource()
    if rid == CharacterResource.actionResourceId then
        return "ms-action-main"
    elseif rid == CharacterResource.maneuverResourceId then
        return "ms-action-maneuver"
    elseif rid == CharacterResource.triggerResourceId then
        return "ms-action-triggered"
    end

    if self.categorization == "Malice" then
        return "ms-action-malice"
    end

    if self.categorization == "Move" then
        return "ms-action-move"
    end

    --Free actions: no action resource at all, or the free-maneuver pseudo
    --resource.
    if rid == nil or rid == CharacterResource.freeManeuverResourceId then
        return "ms-action-none"
    end

    return "ms-action-other"
end

--- The key color rendered as TEXT rather than as a band behind white text.
---
--- Each key color is picked to sit BEHIND white, so as text it is far too dark:
--- the traits purple (#5E3A78) scores about 2.2:1 on the near-black panel
--- surface, under the 3:1 floor even at 15pt bold. This rescales every channel
--- by the same factor until the brightest one reaches 200 -- a value lift in
--- HSV terms, so hue and saturation survive and it still reads as the same
--- color. (Mixing toward white instead washes the purple out to grey-lavender.)
--- A color already that bright, and a light color scheme, are both left alone.
--- @param color string "#RRGGBB"
--- @return string
function ActivatedAbility.ActionColorKeyAsText(color)
    local r, g, b = color:match("^#(%x%x)(%x%x)(%x%x)")
    if r == nil then return color end
    local bg = tostring(ThemeEngine.ResolveTokens("@bg"))
    local br, bg2, bb = bg:match("^#(%x%x)(%x%x)(%x%x)")
    if br ~= nil then
        --Perceived brightness; exact luminance is more than this needs.
        local brightness = 0.299 * tonumber(br, 16) + 0.587 * tonumber(bg2, 16)
            + 0.114 * tonumber(bb, 16)
        --Light scheme: the key colors are dark, which is what reads there.
        if brightness >= 128 then return color end
    end
    --the pattern only captures hex digits, so these always parse.
    local rn, gn, bn = tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
    ---@cast rn -nil
    ---@cast gn -nil
    ---@cast bn -nil
    local mx = math.max(rn, gn, bn)
    if mx <= 0 or mx >= 200 then return color end
    local k = 200 / mx
    local function scale(c) return math.max(0, math.min(255, math.floor(c * k + 0.5))) end
    return string.format("#%02X%02X%02X", scale(rn), scale(gn), scale(bn))
end

--- One NAME-color rule per color-key class: on a quiet header the key that
--- used to paint the band paints the ability name instead. priority beats the
--- plain "name on a band" rule.
---
--- `scope` says where the key class sits. "parent" (the default) is for a band
--- that carries the class itself, as the tac panel cards do. "self" is for a
--- card whose band is class-less when quiet and puts the key on the label --
--- which is what keeps the LOUD ability card unaffected by these rules.
--- @param nameClass string The label class carrying the ability name
--- @param scope? string "parent" (default) or "self"
--- @return table[]
function ActivatedAbility.ActionColorKeyTextStyles(nameClass, scope)
    local result = {}
    for class, color in pairs(ActivatedAbility.actionColorKey) do
        result[#result+1] = {
            selectors = cond(scope == "self",
                {"label", nameClass, class},
                {"label", nameClass, "parent:" .. class}),
            color = ActivatedAbility.ActionColorKeyAsText(color),
            priority = 5,
        }
    end
    return result
end

--- One bgcolor rule per color-key class, for panels carrying the given band
--- class. Append to a style list routed through ThemeEngine.
--- @param bandClass string
--- @return table[]
function ActivatedAbility.ActionColorKeyStyles(bandClass)
    local result = {}
    for class, color in pairs(ActivatedAbility.actionColorKey) do
        result[#result+1] = {
            selectors = {"panel", bandClass, class},
            bgcolor = color,
        }
    end
    return result
end

-- Color-keyed title band on the ability card. The band colors are fixed dark
-- literals, so the name on it is fixed light rather than a theme token.
SpellRenderStyles[#SpellRenderStyles+1] = {
    selectors = {"panel", "abilityHeadBand"},
    --Inset by 1px on the left, right and top: the card's own 1px border is drawn
    --inside its rect, so a full-bleed band paints straight over the outline.
    width = "100%-2",
    height = "auto",
    flow = "horizontal",
    halign = "center",
    valign = "top",
    tmargin = 1,
    bgimage = "panels/square.png",
    bgcolor = "clear",
    hpad = 14,
    vpad = 8,
    --Top corners only, tucked just inside the card's radius-6 border.
    cornerRadius = {x1 = 5, y1 = 5, x2 = 0, y2 = 0},
    --Hairline dividing the header from the body. In this framework y1 is the
    --BOTTOM edge and y2 the top (x1 left, x2 right); always give all four, and
    --never add a blanket borderWidth -- that overrides the per-edge widths.
    border = {x1 = 0, x2 = 0, y1 = 1, y2 = 0},
    borderColor = "@border",
    borderBox = true,
}
for _, rule in ipairs(ActivatedAbility.ActionColorKeyStyles("abilityHeadBand")) do
    SpellRenderStyles[#SpellRenderStyles+1] = rule
end
SpellRenderStyles[#SpellRenderStyles+1] = {
    selectors = {"label", "abilityName", "parent:abilityHeadBand"},
    color = "#FFFFFF",
}

--The quiet band: same geometry, no color key behind it. Hosts that embed the
--card in a panel rather than floating it over the map (the tac panel sections)
--pass params.quietTitleBand, which drops the band to a palette surface and
--moves the key color onto the name -- where it is applied via the key class on
--the LABEL, so the loud card above keeps its white-on-color header untouched.
SpellRenderStyles[#SpellRenderStyles+1] = {
    selectors = {"panel", "abilityHeadBand", "quietBand"},
    bgcolor = "@bg",
    priority = 5,
}
for _, rule in ipairs(ActivatedAbility.ActionColorKeyTextStyles("abilityName", "self")) do
    SpellRenderStyles[#SpellRenderStyles+1] = rule
end

-- Themed style rules for the ability-improvement pills (routed through
-- ThemeEngine.MergeStyles at render time so they track the active scheme).
local g_improvementPillStyles = {
    {
        selectors = { "improvementPill" },
        borderColor = "@border",
        borderWidth = 2,
        cornerRadius = 5,
        width = "auto",
        height = "auto",
        pad = 4,
        flow = "horizontal",
        bgimage = true,
        bgcolor = "@bgAlt",
        tmargin = 4,
    },
    {
        selectors = { "improvementPill", "~selected" },
        borderColor = "@borderInverse",
    },
    {
        selectors = { "improvementLabel" },
        opacity = 0.95,
        color = "@fg",
        fontSize = 16,
        width = "auto",
        height = "auto",
        valign = "center",
    },
    {
        selectors = { "improvementLabel", "~selected" },
        color = "@fgMuted",
    },
    {
        selectors = { "improvementLabel", "unaffordable", "selected" },
        color = "@danger",
    },
    {
        selectors = { "improvementLabel", "parent:hover" },
        brightness = 1.5,
    },
    {
        selectors = { "improvementPill", "hover" },
        brightness = 1.5,
    },
}

-- Semantic damage-type tints, resolved through ThemeEngine.ResolveTokens at the
-- markup site so they follow the active color scheme.
local g_damageTypeColors = {
    sonic = "@info",
    fire = "@danger",
    lightning = "@warning",
}

ActivatedAbility.KeywordRemappings = {
    Attack = "Strike",
}

-- Returns the canonical display name for a keyword, applying any alias remapping.
-- Use this whenever showing a keyword string to the user.
function ActivatedAbility.CanonicalKeyword(keyword)
    return ActivatedAbility.KeywordRemappings[keyword] or keyword
end

function ActivatedAbility.OnDeserialize(self)
    if not self:has_key("behaviors") then
        self.behaviors = {}
    end

    for k, v in pairs(ActivatedAbility.KeywordRemappings) do
        if self.keywords[k] then
            self.keywords[v] = true
            self.keywords[k] = nil
        end
    end
end

function ActivatedAbility:AddKeyword(keyword)
    keyword = ActivatedAbility.KeywordRemappings[keyword] or keyword
    self.keywords = DeepCopy(self.keywords)
    self.keywords[keyword] = true
end

function ActivatedAbility:HasKeyword(keyword)
    keyword = ActivatedAbility.KeywordRemappings[keyword] or keyword
    return self.keywords[keyword] == true
end

function ActivatedAbility:RemoveKeyword(keyword)
    self.keywords = DeepCopy(self.keywords)
    keyword = ActivatedAbility.KeywordRemappings[keyword] or keyword
    self.keywords[keyword] = nil
end

--- Whether this ability is the Knockback maneuver (or a variant of it, such as
--- the Elementalist's Practical Magic knockback). Knockback abilities are
--- identified by firing the BeginKnockback custom trigger. The "Knockback
--- Caster Size" / "Knockback Target Size" attributes apply only to these
--- abilities, not to other forced movement.
--- @return boolean
function ActivatedAbility:IsKnockbackManeuver()
    for _, behavior in ipairs(self:try_get("behaviors", {})) do
        if behavior.typeName == "ActivatedAbilityCustomTriggerBehavior" and behavior:try_get("triggerName") == "BeginKnockback" then
            return true
        end
    end

    return false
end

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "Keywords",
    type = "set",
    desc = "The keywords this ability has.",
    examples = { "Ability.Keywords has 'Ranged'", "Ability.Keywords has 'Attack'" },
    calculate = function(c)
        local strings = {}
        for k, v in pairs(c.keywords) do
            strings[#strings + 1] = string.lower(k)
        end

        return StringSet.new {
            strings = strings,
        }
    end,
})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "doesdamage",
    type = "boolean",
    desc = "Whether this ability does rolled damage.",
    calculate = function(c)
        for _, behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                local tiers = behavior.tiers
                for _, entry in ipairs(tiers) do
                    local damageMatch = regex.MatchGroups(entry, " damage")
                    if damageMatch ~= nil then
                        return true
                    end
                end
            end
        end
    end,
})


RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "haspotency",
    type = "boolean",
    desc = "Whether this ability has potency.",
    calculate = function(c)
        for _, behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                local tiers = behavior.tiers
                for _, entry in ipairs(tiers) do
                    if string.find(entry, "<", 1, true) then
                        return true
                    end
                end
            end
        end

        return false
    end,
})

--Counts the end-of-turn condition clauses in the power table, e.g. the "(eot)" in
--"M<2 slowed (eot)". Drives both the surge cost and the display condition of effects
--that upgrade those durations (Shadow Elf's Manifold Piercer).
--
--The count is the LARGEST SINGLE TIER's, not the sum across tiers: exactly one tier
--resolves per power roll, so summing would charge for conditions that never land.
--A clause covering several conditions ("dazed and slowed (eot)") carries one "(eot)"
--and so counts once.
RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "eotconditions",
    type = "number",
    desc = "The number of end-of-turn condition clauses in this ability's power table.",
    calculate = function(c)
        local pattern = "^(?<prefix>.*?)\\((?:eot|EoT)\\)(?<postfix>.*)$"
        local most = 0
        for _, behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                for _, entry in ipairs(behavior:try_get("tiers", {})) do
                    local count = 0
                    local rest = entry
                    local match = regex.MatchGroups(rest, pattern)
                    while match ~= nil do
                        count = count + 1
                        rest = match.postfix
                        match = regex.MatchGroups(rest, pattern)
                    end
                    if count > most then
                        most = count
                    end
                end
            end
        end

        return most
    end,
})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "hasforcedmovement",
    type = "boolean",
    desc = "Whether this ability has forced movement.",
    calculate = function(c)
        for _, behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityForcedMovementBehavior" then
                return true
            else
                local tiers = behavior:try_get("tiers", {})
                for _, entry in ipairs(tiers) do
                    if regex.MatchGroups(entry, "(push|pull|slide)") ~= nil then
                        return true
                    end
                end
            end
        end

        return false
    end,
})

--The damage types an ability's power roll deals ("untyped" for plain damage).
--Shared by the Ability.DamageTypes symbol and TestRiders, so a rider's "you
--can deal holy damage" agrees with the conditions modifiers check at roll time.
--- @param ability ActivatedAbility
--- @return string[]
function ActivatedAbility.PowerRollDamageTypes(ability)
    local strings = {}

    for _, behavior in ipairs(ability.behaviors) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            local powerRollBehavior = behavior --[[@as ActivatedAbilityPowerRollBehavior]]
            for _, entry in ipairs(powerRollBehavior.tiers) do
                local damageMatch = regex.MatchGroups(entry, "(?<damage>[0-9 maripd+-]+) +(?<type>[a-z]+)? ?damage")
                if damageMatch ~= nil then
                    local damageType = damageMatch.type or "untyped"
                    if not table.contains(strings, damageType) then
                        strings[#strings + 1] = string.lower(damageType)
                    end
                end
            end
        end
    end

    return strings
end

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "damagetypes",
    type = "set",
    desc = "The damage types this ability does.",
    calculate = function(c)
        return StringSet.new {
            strings = ActivatedAbility.PowerRollDamageTypes(c),
        }
    end,


})

--A villain action's "Villain Action" action type is a label, not something the monster
--holds: monsters have 0 of that resource, so counting it made every such ability
--unaffordable. The encounter's villain action budget (VillainActionState and the
--villain action strip) is what limits them, so the label costs 0 actions.
local g_baseGetNumberOfActionsCost = ActivatedAbility.GetNumberOfActionsCost
function ActivatedAbility:GetNumberOfActionsCost(caster, symbols)
    if self:ActionResource() == CharacterResource.villainActionId then
        return 0
    end
    return g_baseGetNumberOfActionsCost(self, caster, symbols)
end

--An ability invoked with suppressInvokedActionCost has its own cost cleared, but it is
--still made as part of the invoker's action (e.g. Panther's Devastating Rush), so answer
--with the invoker's action type. Critical Hit depends on this.
local function IsMainActionAbility(c)
    local actionid = c:try_get("invokerActionResourceId") or c:ActionResource()
    if actionid ~= CharacterResource.actionResourceId then
        return false
    end
    --A maneuver made with the main action (Use Maneuver) pays the main action but is
    --still a maneuver, so it must not set off "uses a main action" effects like Bleeding.
    return c:try_get("baseActionResourceId") ~= CharacterResource.maneuverResourceId
end

--- True if this is a maneuver, including one made with the main action through
--- Use Maneuver (it then costs the main action but is still a maneuver).
--- @param c ActivatedAbility
--- @return boolean
local function IsManeuverAbility(c)
    return c:ActionResource() == CharacterResource.maneuverResourceId
        or c:try_get("baseActionResourceId") == CharacterResource.maneuverResourceId
end

--- True for the maneuver and free maneuver resources.
--- @param resourceid string|nil
--- @return boolean
local function IsManeuverResource(resourceid)
    return resourceid ~= nil and (resourceid == CharacterResource.maneuverResourceId
        or resourceid == CharacterResource.freeManeuverResourceId)
end

--- True if a natural roll at or above the Critical Threshold on this ability is a Critical Hit.
--- Only main actions crit. Nothing made as, or inside, one of the striker's own maneuvers
--- can (Black Ash Dart, Psi Blade, Use Maneuver). A main-action strike used without
--- spending one of the striker's own main actions still can: an ally's granted free strike,
--- an opportunity attack, a triggered action's free strike, Gunshot through Make Free Strike.
--- A free strike inside the striker's own main action crits only while that main action
--- has made no power roll of its own (invokerCanCriticalHit): one action, one crit.
--- @return boolean
function ActivatedAbility:CanCriticalHit()
    local partOf = self:try_get("partOfActionResourceId")
    if IsManeuverResource(self:ActionResource()) or IsManeuverResource(partOf)
        or IsManeuverResource(self:try_get("baseActionResourceId")) then
        return false
    end
    if IsMainActionAbility(self) or self:try_get("invokerCanCriticalHit", false) then
        return true
    end
    return self:try_get("baseActionResourceId") == CharacterResource.actionResourceId
        and partOf ~= CharacterResource.actionResourceId
end

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "action",
    type = "boolean",
    desc = "Is this ability an action?",
    calculate = function(c)
        return IsMainActionAbility(c)
    end,

})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "main action",
    type = "boolean",
    desc = "Returns true if this ability is a main action.",
    seealso = { "action" },
    calculate = function(c)
        return IsMainActionAbility(c)
    end,

})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "can critical hit",
    type = "boolean",
    desc = "Returns true if this ability can score a Critical Hit: a main action, or a main action strike used without spending one of your own actions. Never for maneuvers.",
    seealso = { "main action" },
    calculate = function(ability)
        return ability:CanCriticalHit()
    end,

})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "maneuver",
    type = "boolean",
    desc = "Returns true if this ability is a maneuver.",
    seealso = { "action" },
    calculate = function(c)
        return IsManeuverAbility(c)
    end,

})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "Allegiance",
    type = "string",
    desc = "Alligance of Targets for Ability. Possible values are 'ally', 'enemy', 'dead', and 'all'.",
    calculate = function(c)
        if not c.targetAllegiance then
            if c:try_get("targetFilter") ~= nil then
                if string.lower(c.targetFilter) == "not enemy" then
                    return "ally"
                elseif string.lower(c.targetFilter) == "enemy" then
                    return "enemy"
                end
            end
            return "all"
        else
            return c.targetAllegiance
        end
    end,
})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "Strain",
    type = "boolean",
    desc = "Returns true if this ability can cause strain.",
    calculate = function(c)
        return c:try_get("strain", {}).enabled
    end,

})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "Strain Damage",
    type = "number",
    desc = "Returns the amount of damage this ability causes to the caster when strained.",
    calculate = function(c)
        local behaviors = c:try_get("behaviors", {})
        for _, behavior in ipairs(behaviors) do
            if behavior.typeName == "ActivatedAbilityDamageBehavior" and behavior:try_get("strainSelection", "") == "strained" then
                return behavior:try_get("roll", 0)
            end
        end
        return 0
    end,

})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "Strain Damage Type",
    type = "string",
    desc = "Returns the type of damage this ability causes to the caster when strained.",
    calculate = function(c)
        local behaviors = c:try_get("behaviors", {})
        for _, behavior in ipairs(behaviors) do
            if behavior.typeName == "ActivatedAbilityDamageBehavior" and behavior:try_get("strainSelection", "") == "strained" then
                return behavior:try_get("damageType", "untyped")
            end
        end
        return "untyped"
    end,

})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "Has Rolled Damage",
    type = "boolean",
    desc = "Returns true if this ability has rolled damage.",
    examples = { "Ability.HasRolledDamage" },
    calculate = function(c)
        for _, behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                local tiers = behavior.tiers
                for _, entry in ipairs(tiers) do
                    if regex.MatchGroups(entry, " damage") ~= nil then
                        return true
                    end
                end
            end
        end

        return false
    end,
})

RegisterGoblinScriptSymbol(ActivatedAbility, {
    name = "Characteristics",
    type = "set",
    desc = "Returns the characteristics of this ability.",
    examples = { 'Ability.Characteristics has "Might"', 'Ability.Characteristics has "Highest"' },
    calculate = function(c)
        local result = {}
        for _, behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                local roll = behavior:try_get("roll", "")
                if roll ~= "" then
                    local rollLower = string.lower(roll)
                    for desc, id in pairs(creature.descriptionToAttribute) do
                        if string.find(rollLower, string.lower(desc)) then
                            result[#result+1] = desc
                        end
                    end
                    if string.find(rollLower, "highest characteristic") then
                        result[#result+1] = "Highest"
                    end
                end
            end
        end

        return StringSet.new{
            strings = result,
        }
    end,
})

function ActivatedAbility:HasAttack()
    return self:HasKeyword("Strike")
end

function ActivatedAbility:IsAction()
    local resourceTable = dmhub.GetTable(CharacterResource.tableName)
    local resourceInfo = resourceTable[self:ActionResource()]
    return resourceInfo ~= nil and resourceInfo.name == "Action"
end

function ActivatedAbility:IsManeuver()
    local resourceTable = dmhub.GetTable(CharacterResource.tableName)
    local resourceInfo = resourceTable[self:ActionResource()]
    return resourceInfo ~= nil and resourceInfo.name == "Maneuver"
end

--- @return boolean Whether this ability's tooltip render changes depending on the mode.
function ActivatedAbility:RenderVariesWithDifferentModes()
    --a mode that carries a full variation ability replaces the whole render
    --(name, tiers, description) when switched to, not just a behavior subset.
    for _, mode in ipairs(self:try_get("modeList", {})) do
        if mode.variation ~= nil then
            return true
        end
    end

    for _, behavior in ipairs(self.behaviors) do
        if behavior.typeName == "ActivatedAbilityPowerRollBehavior" and #behavior:try_get("modesSelected", {}) > 0 then
            return true
        elseif self.resourceCost ~= nil and self.resourceCost ~= "" and #behavior:try_get("modesSelected", {}) > 0 then
            return true
        end
    end

    return false
end

--- The author's own wording for one line of the ability card, typed over in the
--- ability editor (keys: category, keywords, action, roll, tier1-3). It changes
--- only the words: players see this text on the card in play, but rolls and
--- effects still use the ability's real settings and tiers, so the two can
--- disagree. nil when the line shows the generated words.
--- @param key string
--- @return string|nil
function ActivatedAbility:CardTextOverride(key)
    local overrides = self:try_get("cardText")
    local text = type(overrides) == "table" and overrides[key] or nil
    if type(text) == "string" and string.find(text, "%S") ~= nil then
        return text
    end
    return nil
end

function ActivatedAbility:AbilityTypeDescription()
    if self.categorization == "Signature Ability" or self.categorization == "Heroic Ability" then
        return self.categorization
    end

    local actionResource = self:ActionResource()
    local resourceTable = dmhub.GetTable(CharacterResource.tableName)
    local resourceInfo = resourceTable[actionResource or ""]
    local adjacent = self.operatedByAdjacentCreature or self.grantedToAdjacentCreatures
    if resourceInfo == nil then
        if adjacent then
            return "Adjacent creature"
        end
        return "Ability"
    end

    if adjacent then
        return string.format("%s (Adjacent creature)", resourceInfo.name)
    end

    return resourceInfo.name
end

----------------------------------------------------------------------
-- Adjacent-creature abilities (dynamic terrain objects)
----------------------------------------------------------------------
--Dynamic terrain objects (Field Ballista, Arrow Launcher...) have abilities
--that a creature ADJACENT to them uses. There are two kinds:
--  * Operated ("Main action (Adjacent creature)", e.g. Release Bolt): the
--    object is the caster -- range, power roll and usage limits are its own --
--    and the adjacent creature (the operator) spends the action. Used through
--    the action bar's operate mode (DrawSteelActionBar.BeginOperating).
--  * Granted (e.g. Deactivate): the adjacent creature gets the ability as its
--    own -- it is the caster and pays -- and can only use it on the object.
--    Shows up in the creature's own drawers, and in the operate bar.
ActivatedAbility.operatedByAdjacentCreature = false
ActivatedAbility.grantedToAdjacentCreatures = false

--When the caster is an object (a Field Ballista), it turns to face its target
--while the ability is aimed and keeps that facing once cast. The turn speed and
--which way the art points are set on the object's Targetable component.
ActivatedAbility.aimCasterAtTarget = false

--Same floor test AdjacentToTargetableObject uses (MCDMCreature.lua).
local function OperateActualFloor(token)
    if game.currentMap == nil or token.loc == nil then
        return nil
    end
    local floor = game.currentMap:GetFloorFromLoc(token.loc)
    if floor == nil or not floor.valid then
        return nil
    end
    return floor.actualFloor
end

--Does the token have an ability with this flag authored on it? Only looks at
--the token's own abilities (not ones granted by features), which keeps it
--cheap enough to call for every token on the map.
local function HasAbilityWithFlag(token, flag)
    if token == nil or not token.valid or token.properties == nil then
        return false
    end
    local found = false
    pcall(function()
        for _, ability in ipairs(token.properties.innateActivatedAbilities) do
            if ability[flag] then
                found = true
                return
            end
        end
    end)
    return found
end

--Is creatureToken placed to use objectToken's adjacent-creature abilities:
--within 1 square of it on the same floor, and neither of them down.
local function IsAdjacentUser(creatureToken, objectToken)
    if creatureToken == nil or objectToken == nil or not creatureToken.valid or not objectToken.valid then
        return false
    end
    if creatureToken.charid == objectToken.charid or creatureToken.isObject or creatureToken.properties == nil then
        return false
    end

    local down = false
    pcall(function()
        down = creatureToken.properties:IsDown() or objectToken.properties:IsDown()
    end)
    if down then
        return false
    end

    local floor = OperateActualFloor(creatureToken)
    if floor == nil or floor ~= OperateActualFloor(objectToken) then
        return false
    end

    return creatureToken:Distance(objectToken) <= 1
end

--- Does this token have abilities an adjacent creature can operate?
--- @param token nil|CharacterToken
--- @return boolean
function ActivatedAbility.HasOperatedAbilities(token)
    return HasAbilityWithFlag(token, "operatedByAdjacentCreature")
end

--- Does this token have abilities it grants to adjacent creatures (a
--- Candelabra's Throw)?
--- @param token nil|CharacterToken
--- @return boolean
function ActivatedAbility.HasGrantedAbilities(token)
    return HasAbilityWithFlag(token, "grantedToAdjacentCreatures")
end

--- Can operatorToken use objectToken's adjacent-creature abilities right now?
--- Either kind counts, so clicking an object that only grants abilities still
--- opens its operate bar.
--- @param operatorToken nil|CharacterToken
--- @param objectToken nil|CharacterToken
--- @return boolean
function ActivatedAbility.CanOperate(operatorToken, objectToken)
    return (ActivatedAbility.HasOperatedAbilities(objectToken) or ActivatedAbility.HasGrantedAbilities(objectToken)) and IsAdjacentUser(operatorToken, objectToken)
end

--Map-object tokens report hasTokenOnThisMap = false even when they are on this
--map; the flag only means something for creature tokens.
local function OnThisMap(tok)
    return tok.isObject or tok.hasTokenOnThisMap
end

--- Every token operatorToken could operate right now, nearest first.
--- @param operatorToken nil|CharacterToken
--- @return CharacterToken[]
function ActivatedAbility.GetOperableTokens(operatorToken)
    local result = {}
    if operatorToken == nil or not operatorToken.valid then
        return result
    end
    for _, tok in ipairs(dmhub.allTokensIncludingObjects or {}) do
        if OnThisMap(tok) and ActivatedAbility.CanOperate(operatorToken, tok) then
            result[#result+1] = tok
        end
    end
    table.sort(result, function(a, b)
        return operatorToken:Distance(a) < operatorToken:Distance(b)
    end)
    return result
end

--- objectToken's operated abilities as temporary clones stamped with the
--- operator, so casting them charges the operator's action (see
--- ActivatedAbility:GetOperatorToken).
--- @param objectToken CharacterToken
--- @param operatorToken nil|CharacterToken
--- @return ActivatedAbility[]
function ActivatedAbility.GetOperatedAbilities(objectToken, operatorToken)
    local result = {}
    if objectToken == nil or not objectToken.valid or objectToken.properties == nil then
        return result
    end

    local abilities = objectToken.properties:GetActivatedAbilities{ bindCaster = true }
    for _, ability in ipairs(abilities) do
        if ability.operatedByAdjacentCreature then
            local clone = ability:MakeTemporaryClone()
            if operatorToken ~= nil then
                clone.operatorTokenId = operatorToken.charid
                --Melee-and-ranged abilities are cast as one of their variations.
                if clone:try_get("meleeAndRanged") then
                    clone.meleeVariation.operatorTokenId = operatorToken.charid
                    clone.rangedVariation.operatorTokenId = operatorToken.charid
                end
            end
            result[#result+1] = clone
        end
    end
    return result
end

--- objectToken's granted abilities as creatureToken's own: temporary clones
--- cast by the creature and able to target only the object (see
--- grantingObjectTokenId in ActivatedAbility:TargetPassesFilter).
--- @param objectToken CharacterToken
--- @param creatureToken CharacterToken
--- @return ActivatedAbility[]
function ActivatedAbility.GetGrantedAbilitiesFrom(objectToken, creatureToken)
    local result = {}
    if objectToken == nil or not objectToken.valid or objectToken.properties == nil or creatureToken == nil or creatureToken.properties == nil then
        return result
    end

    for _, ability in ipairs(objectToken.properties.innateActivatedAbilities) do
        if ability.grantedToAdjacentCreatures then
            local clone = ability:MakeTemporaryClone()
            clone._tmp_boundCaster = creatureToken.properties
            clone.grantingObjectTokenId = objectToken.charid
            clone.grantedToTokenId = creatureToken.charid
            result[#result+1] = clone
        end
    end
    return result
end

--- The one ability creatureToken can use on objectToken, when the object has
--- exactly one (a Candelabra's Throw); nil when it has none or several.
--- Clicking such an object casts it straight away instead of opening the
--- operate bar (TargetableObject:Operate).
--- @param objectToken CharacterToken
--- @param creatureToken CharacterToken
--- @return nil|ActivatedAbility
function ActivatedAbility.GetSingleAdjacentAbility(objectToken, creatureToken)
    local list = ActivatedAbility.GetOperatedAbilities(objectToken, creatureToken)
    for _, ability in ipairs(ActivatedAbility.GetGrantedAbilitiesFrom(objectToken, creatureToken)) do
        list[#list+1] = ability
    end
    if #list == 1 then
        return list[1]
    end
    return nil
end

--- Why a player may not use an adjacent-creature ability right now, or nil.
--- Mirrors the action bar's greyed-chip rule: it only binds players under
--- Strictly Enforce Action Economy and Resource Costs (strict:resources).
--- @param ability ActivatedAbility from GetSingleAdjacentAbility
--- @param creatureToken CharacterToken the creature using it (and paying)
--- @param objectToken CharacterToken the object it comes from
--- @return nil|string
function ActivatedAbility.AdjacentAbilityBlockedReason(ability, creatureToken, objectToken)
    if dmhub.isDM or not dmhub.GetSettingValue("strict:resources") then
        return nil
    end

    --a granted ability is cast by the creature; an operated one by the object.
    local caster = cond(ability.grantedToAdjacentCreatures, creatureToken, objectToken)

    local filterMessage = ability:AbilityFilterFailureMessage(caster.properties)
    if filterMessage ~= nil then
        return filterMessage
    end

    local rid = ability:try_get("actionResourceId")
    local turnBound = rid == CharacterResource.actionResourceId or rid == CharacterResource.maneuverResourceId or rid == CharacterResource.freeManeuverResourceId
    local q = dmhub.initiativeQueue
    if turnBound and q ~= nil and not q.hidden and not creatureToken.properties:IsOurTurn()
        and creatureToken.properties:GetImmediateActionGrant(rid) == nil then --an off-turn critical hit lets it act now.
        return "Not your turn"
    end

    if not ability:GetCost(caster).canAfford then
        return "Can't afford it"
    end
    return nil
end

--Under Strictly Enforce Action Economy, a player cannot fire a trigger by
--hand from the action bar: triggers only happen when the game prompts for
--them. Pressed at the wrong moment, a manual copy skips the trigger entirely
--(Hesitation is Weakness grabbed the turn mid-monster-turn, 6TTFJWFP), and a
--manual trigger with no prompt could be fired at will (a Conduit's Storm
--Domain Effect cleared a whole EotW run, ZHWSYTC5). Failing the ability
--filter greys the chip, shows the reason in its tooltip, and refuses the
--press for players (the action bar's strict:resources gate). A trigger offered
--as a choice inside an already-running invoked cast (a prayer's Conduit Domain
--Effect) is marked _tmp_invokedChoice by the action bar and stays usable.

--Does the creature have an automatic trigger by this name (case-insensitive)?
local function HasAutomaticTrigger(creatureProps, name)
    local key = string.lower(name or "")
    for _,entry in ipairs(creatureProps:GetTriggeredAbilities()) do
        if entry.ability.typeName == "TriggeredAbility" and string.lower(entry.ability.name or "") == key then
            return true
        end
    end
    return false
end

--Manual trigger copies taken off a player's action bar entirely under Strictly
--Enforce Action Economy, not just greyed. Hesitation Is Weakness by hand claims
--the turn whenever it is pressed, so even its greyed chip invites trouble, and
--its prompt already offers it at the one moment it is legal (6TTFJWFP). Lower
--case ability names; only hidden while the creature has the automatic trigger.
local g_manualTriggersHiddenUnderStrict = {
    ["hesitation is weakness"] = true,
}

--- Should the action bar leave this ability out for this caster? True only for a
--- player-controlled caster's manual copy of a listed trigger, under strict rules.
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken|nil
--- @return boolean
function ActivatedAbility.HiddenUnderStrictActionEconomy(ability, casterToken)
    if not g_manualTriggersHiddenUnderStrict[string.lower(ability.name or "")] then
        return false
    end
    if not (ability:try_get("manualVersionOfTrigger", false) or ability.categorization == "Trigger") then
        return false
    end
    if casterToken == nil or not casterToken.playerControlled or casterToken.properties == nil then
        return false
    end
    if not StrictActionEconomyEnforced() then
        return false
    end
    return HasAutomaticTrigger(casterToken.properties, ability.name)
end

--Cast gates: rules a game mode adds to stop players' creatures using
--abilities by hand for a while (Encounter of the Week's "Arrange Your
--Heroes" allows only Catch Breath and Null Field). A gate is
--fn(ability, casterCreature, casterToken) returning a reason string to
--refuse, or nil to allow. Gates bind only player-controlled casters, only
--under Strictly Enforce Action Economy, and never a TriggeredAbility or a
--test, so the Director, the Monster AI, trigger prompts and test rolls are
--never refused. The action bar greys a refused chip, shows the reason and
--ignores the press. A clone with _tmp_ignoreCastGates is not gated: a game
--mode sets it on a use its own rules allow (an item in an EotW montage).
--- @type table<string, fun(ability: ActivatedAbility, casterCreature: creature, casterToken: CharacterToken): string|nil>
local g_castGates = {}

--- Adds (or, with the same id, replaces) a cast gate; pass nil to remove it.
--- @param id string unique per gate, so a Lua reload replaces rather than adds
--- @param fn nil|fun(ability: ActivatedAbility, casterCreature: creature, casterToken: CharacterToken): string|nil
function ActivatedAbility.RegisterCastGate(id, fn)
    g_castGates[id] = fn
end

local g_baseAbilityFilterFailureMessage = ActivatedAbility.AbilityFilterFailureMessage
function ActivatedAbility:AbilityFilterFailureMessage(casterCreature)
    local message, filter = g_baseAbilityFilterFailureMessage(self, casterCreature)
    if message ~= nil then
        return message, filter
    end

    --the prompt's own cast is the TriggeredAbility itself; never refuse that.
    if self.typeName == "TriggeredAbility" or casterCreature == nil then
        return nil
    end

    --a synthetic test (isTest on the ability itself, not on a behavior) only
    --carries a roll's card; it is not something a player casts.
    if self:try_get("isTest", false) then
        return nil
    end

    if next(g_castGates) ~= nil and not self:try_get("_tmp_ignoreCastGates", false) and StrictActionEconomyEnforced() then
        local casterToken = dmhub.LookupToken(casterCreature)
        if casterToken ~= nil and casterToken.playerControlled then
            for _,gate in pairs(g_castGates) do
                --a broken gate must not break every ability filter in the game.
                local ok, reason = pcall(gate, self, casterCreature, casterToken)
                if ok and reason ~= nil then
                    return reason
                end
            end
        end
    end
    local manualCopy = self:try_get("manualVersionOfTrigger", false)
    if not (manualCopy or self.categorization == "Trigger") then
        return nil
    end
    if not StrictActionEconomyEnforced() then
        return nil
    end

    --monsters the AI or the Director runs are not bound by this.
    local token = dmhub.LookupToken(casterCreature)
    if token == nil or not token.playerControlled then
        return nil
    end

    if self:try_get("_tmp_invokedChoice", false) then
        return nil
    end

    --a generated manual copy always has its trigger; an authored one may not.
    if manualCopy or HasAutomaticTrigger(casterCreature, self.name) then
        return "Use this from its prompt when it triggers."
    end
    return "Strict rules: triggers can't be used by hand."
end

--A player's flying creature can stop flying and drop to the ground below,
--taking falling damage as normal. Offered in the Move drawer only while it
--flies: a hero pushed off a ledge starts flying and had no obvious way down.
local g_dropToGroundAbility = nil

--- The Drop to Ground ability for creatureToken, or nil when it is not flying or may only fly horizontally.
--- @param creatureToken nil|CharacterToken
--- @return nil|ActivatedAbility
function ActivatedAbility.GetDropToGroundAbility(creatureToken)
    if creatureToken == nil or not creatureToken.valid or creatureToken.properties == nil or not creatureToken.playerControlled then
        return nil
    end
    if creatureToken.properties:CurrentMoveType() ~= "fly" then
        return nil
    end
    --A horizontal-only flier (Spirited Away's levitation) can't choose to come down.
    if creatureToken.properties:CanFly() and not creatureToken.properties:CanFlyVertically() then
        return nil
    end
    if g_dropToGroundAbility == nil then
        g_dropToGroundAbility = ActivatedAbility.Create{
            name = "Drop to Ground",
            description = "Stop flying and fall to the ground below. You take falling damage as normal.",
            categorization = "Move",
            actionResourceId = "none",
            targetType = "self",
            selfTarget = true,
            castImmediately = true,
            behaviors = { ActivatedAbilityFallBehavior.new{ stopFlying = true } },
        }
        g_dropToGroundAbility._tmp_isNewAbility = false
    end
    return g_dropToGroundAbility
end

--Tokens on the map with granted abilities, worked out once per frame:
--GetActivatedAbilities runs many times a frame and would otherwise scan
--every token on each call.
local g_grantingTokensFrame = nil
local g_grantingTokens = {}

local function RefreshGrantingTokens()
    local frame = dmhub.FrameCount()
    if g_grantingTokensFrame == frame then
        return
    end
    g_grantingTokensFrame = frame
    g_grantingTokens = {}
    local function Scan()
        for _, tok in ipairs(dmhub.allTokensIncludingObjects or {}) do
            if OnThisMap(tok) and HasAbilityWithFlag(tok, "grantedToAdjacentCreatures") then
                g_grantingTokens[#g_grantingTokens+1] = tok
            end
        end
    end
    --The scan reads every token, which would make any cached result built on it (the
    --action bar's ability list) depend on every token. Those caches key on
    --GrantingTokensSignature instead, so the scan runs untracked -- except inside a
    --creature's modifier build, which has no such key.
    local top = CreatureCache.stack[#CreatureCache.stack]
    if top ~= nil and top.creature ~= false then
        Scan()
    else
        CreatureCache.Untracked(Scan)
    end
end

--- Identifies the set of tokens on this map that grant abilities to adjacent creatures, for
--- caches of ability lists: GetGrantedAbilities' answer can only change when this does, a
--- granting token moves, or the creature moves.
--- @return string
function ActivatedAbility.GrantingTokensSignature()
    RefreshGrantingTokens()
    local ids = {}
    for _, tok in ipairs(g_grantingTokens) do
        ids[#ids+1] = tostring(tok.charid)
    end
    return table.concat(ids, ",")
end

--- Every ability granted to creatureToken by the objects it is adjacent to.
--- @param creatureToken nil|CharacterToken
--- @return ActivatedAbility[]
function ActivatedAbility.GetGrantedAbilities(creatureToken)
    local result = {}
    if creatureToken == nil or not creatureToken.valid or creatureToken.isObject or not creatureToken.hasTokenOnThisMap then
        return result
    end

    RefreshGrantingTokens()

    for _, tok in ipairs(g_grantingTokens) do
        if IsAdjacentUser(creatureToken, tok) then
            for _, ability in ipairs(ActivatedAbility.GetGrantedAbilitiesFrom(tok, creatureToken)) do
                result[#result+1] = ability
            end
        end
    end
    return result
end

function ActivatedAbility.TabBGImage()
    return "drawsteel/power_roll_tab.png"
end

--How far the scrolling ability card's clip rect is allowed to bleed past the
--card's LEFT edge. The card and the embedded roll dialog hang decorative
--bookmark "tabs" off that edge as floating panels at negative x (-26 on the
--card's own gold tab, -39 on the roll dialog's Roll Dice / Results tabs, -46 on
--the Effect tab), so they live entirely outside the card's rect. A scrolling
--panel is a Unity stencil mask that erases everything drawn outside its own
--rect, so without this bleed every one of those tabs vanishes the moment the
--card becomes scrollable. Worst case reach is about -46 + the body's left
--inset; 60 clears it with room to spare.
local g_abilityScrollBleedLeft = 60

--Wrap the ability card's body in the panel that actually scrolls, when (and
--only when) a caller supplied a maxHeight. Kept separate from the body so the
--clip rect can be WIDER than the body: the frame overhangs to the left by
--g_abilityScrollBleedLeft and is right-aligned to the card, while the body
--inside keeps the card's true bounds. That way the tabs fall inside the mask
--but nothing else shifts. Returns the body unchanged when not scrolling, so
--the non-scrolling tooltip path keeps its original single-panel shape.
---
--- bleedLeft is 0 for a card rendered without tabs (params.hideTabs): with
--- nothing hanging off the left edge the overhang has nothing to protect, and
--- an invisible raycast target reaching 60px past the card would sit over
--- whatever the host has drawn there.
--- @param maxHeight number|nil
--- @param bleedLeft number
--- @param bodyPanel Panel
--- @return Panel
local function WrapAbilityBodyInScrollFrame(maxHeight, bleedLeft, bodyPanel)
    if maxHeight == nil then
        return bodyPanel
    end

    return gui.Panel {
        id = "abilityScrollFrame",
        flow = "vertical",
        width = cond(bleedLeft > 0, string.format("100%%+%d", bleedLeft), "100%"),
        height = "auto",
        halign = "right",
        valign = "top",

        --Present-but-invisible graphic: this panel is the scroller now, and the
        --wheel only reaches a panel that is a raycast target.
        bgimage = true,
        bgcolor = "clear",

        maxHeight = maxHeight,
        vscroll = true,

        --Hosts make the whole card non-interactive so the map behind it stays
        --clickable, but a non-interactive scroll body lets the wheel through to
        --the map as well: scrolling a long ability also zooms the map. Claim the
        --wheel back, but only once we know the body really did overflow -- an
        --ability that fits must stay click-through exactly as before.
        --renderedHeight is not known until a frame has been laid out, hence the
        --deferred check.
        create = function(element)
            element:ScheduleEvent("checkScrollOverflow", 0.05)
        end,

        checkScrollOverflow = function(element)
            element.interactable = (element.renderedHeight or 0) >= maxHeight - 1
        end,

        bodyPanel,
    }
end

--- A copy of a style rule list with every size multiplied.
---
--- The card's sizes are a fixed pixel ladder tuned for the card floating over
--- the map; params.cardScale shrinks the whole thing for hosts that embed it in
--- a narrow panel. The rule lists are shared module state, so this copies rather
--- than mutating -- the map card and an embedded card render in the same frame.
--- @param styles table list of plain style rule tables
--- @param scale number 1 leaves the list untouched
--- @return table
local function ScaleStyleSizes(styles, scale)
    if scale == 1 then
        return styles
    end
    local result = {}
    for i, rule in ipairs(styles) do
        local copy = {}
        for k, v in pairs(rule) do
            copy[k] = v
        end
        --Type and the padding around it, so a shrunk card does not sit in
        --full-size margins. Margins and borders are deliberately left alone:
        --they are card chrome, not a function of the text size.
        for _, key in ipairs({"fontSize", "minFontSize", "pad", "hpad", "vpad",
                             "lpad", "rpad", "tpad", "bpad"}) do
            if type(copy[key]) == "number" then
                copy[key] = copy[key] * scale
            end
        end
        result[i] = copy
    end
    return result
end

--Cost reducers: a way for a class feature to lower the heroic resource cost of an
--ability while it is being cast, at a price paid when the ability resolves, or earlier
--for a summon that needs the room (the Summoner's Sacrifice Minions is the first).
--The ability card shows a pill for each reducer that applies; pressing it runs a map
--targeting step with the reducer's own ability, then reopens the cast with the cost lowered. The action bar drives the flow
--(DrawSteelActionBar._costReducers); a reducer only answers the questions below.
--- @class CostReducer
--- @field id string unique id.
--- @field Offer fun(casterToken: CharacterToken, ability: ActivatedAbility): nil|table Starts a state table for this cast, or nil when the reducer does not apply. CostReducerOffers then adds reducer, casterToken and ability to it.
--- @field MaxDiscount fun(state: table): number The most it could take off with the best choices available now. Used to let a player start an ability they can only afford with it.
--- @field Discount fun(state: table): number What the current choices take off.
--- @field Describe fun(state: table): {title: string, detail: string, tokens: CharacterToken[], tooltip: string} What the card's pill shows.
--- @field ChooserAbility fun(state: table): nil|ActivatedAbility A temporary ability whose targeting step makes the choices.
--- @field Preset fun(state: table): AbilityTarget[] Targets the step starts with (the current choices).
--- @field SetChoices fun(state: table, targets: AbilityTarget[]) Records the targets picked in the step.
--- @field Resolve fun(state: table) Pays the price, once the ability has resolved and paid its cost. A summon pays it earlier, before it counts minions (the cast's resolveCostReducers option).
--- @field MinionsRemoved nil|fun(state: table): number How many of the caster's minions the price removes, so minion-limit warnings can leave them out.
--- @field Resolved nil|fun(state: table): boolean True once the price has taken effect (e.g. the sacrificed minions are gone). A summon that pays early waits for this before counting minions.
--- @field needsText string|nil Shown on an ability card the caster can only afford with this reducer.

--- The reducer states for one cast, as CostReducerOffers returns them.
--- @class CostReducerStates
--- @field forced boolean|nil true when a strict-rules player could only start the ability through a reducer.
--- @field mode integer|nil the cast's mode when a reducer's step put it on hold.
--- @field charges number|nil the cast's channeled amount when a reducer's step put it on hold.
--- @field [integer] table

--- @type CostReducer[]
ActivatedAbility.CostReducers = {}

--- Adds a cost reducer, replacing one with the same id (so a reload doesn't add it twice).
--- @param reducer CostReducer
function ActivatedAbility.RegisterCostReducer(reducer)
    for i, existing in ipairs(ActivatedAbility.CostReducers) do
        if existing.id == reducer.id then
            ActivatedAbility.CostReducers[i] = reducer
            return
        end
    end
    ActivatedAbility.CostReducers[#ActivatedAbility.CostReducers+1] = reducer
end

--- The reducers that apply to this cast, each as a fresh state table.
--- @param casterToken CharacterToken
--- @param ability ActivatedAbility
--- @return CostReducerStates
function ActivatedAbility.CostReducerOffers(casterToken, ability)
    --- @type CostReducerStates
    local result = {}
    if casterToken == nil or not casterToken.valid or casterToken.properties == nil then
        return result
    end
    for _, reducer in ipairs(ActivatedAbility.CostReducers) do
        local ok, state = pcall(reducer.Offer, casterToken, ability)
        if not ok then
            print("CostReducer:: offer failed:", reducer.id, state)
        elseif state ~= nil then
            state.reducer = reducer
            state.casterToken = casterToken
            state.ability = ability
            result[#result+1] = state
        end
    end
    return result
end

--- Total of each state's current discount (useMax: the most each could take off).
--- @param states CostReducerStates from CostReducerOffers
--- @param useMax? boolean
--- @return number
function ActivatedAbility.CostReducerDiscount(states, useMax)
    local total = 0
    for _, state in ipairs(states) do
        if useMax then
            total = total + state.reducer.MaxDiscount(state)
        else
            total = total + state.reducer.Discount(state)
        end
    end
    return total
end

--Cost reducers lower the heroic resource cost of a cast. The action bar passes the
--discount in the cost options as costdiscount. The cost never drops below 1.
local g_baseReducerGetCost = ActivatedAbility.GetCost
--- @return table
function ActivatedAbility:GetCost(casterToken, options)
    local result = g_baseReducerGetCost(self, casterToken, options)
    local discount = options ~= nil and tonumber(options.costdiscount) or 0
    if mod.unloaded or discount <= 0 or result.details == nil
        or casterToken == nil or casterToken.properties == nil then
        return result
    end

    local heroic = CharacterResource.heroicResourceId
    local total = 0
    for _, detail in ipairs(result.details) do
        if detail.cost == heroic then
            total = total + (tonumber(detail.quantity) or 0)
        end
    end

    local reduction = math.min(discount, total - 1)
    if reduction <= 0 then
        return result
    end

    local canAffordHeroic = casterToken.properties:GetHeroicOrMaliceResourcesAvailableToSpend() >= total - reduction

    --Take the reduction off the last heroic entries first (the base cost comes after
    --channeled charges), then re-price each entry against the new total.
    local remaining = reduction
    for i = #result.details, 1, -1 do
        local detail = result.details[i]
        if detail.cost == heroic then
            local quantity = tonumber(detail.quantity) or 0
            local cut = math.min(quantity, remaining)
            remaining = remaining - cut
            quantity = quantity - cut
            detail.quantity = quantity
            detail.canAfford = canAffordHeroic
            if quantity <= 0 or not canAffordHeroic then
                detail.paymentOptions = {}
            else
                detail.paymentOptions = {{resourceid = heroic, quantity = quantity}}
            end
            if canAffordHeroic or quantity <= 0 then
                detail.expendedOptions = {}
            else
                detail.expendedOptions = {{resourceid = heroic, quantity = quantity}}
            end
        end
    end

    local canAfford = not result.cannotMove and not result.outOfAmmo
    for _, detail in ipairs(result.details) do
        canAfford = canAfford and detail.canAfford
    end
    result.canAfford = canAfford
    return result
end

--- A cost reducer's pill for the ability card, styled like the ability improvement
--- pills. Pressing it starts the reducer's map targeting step
--- (DrawSteelActionBar._costReducers.StartChoosing).
--- @param state table one of the cast's reducer states.
--- @param states CostReducerStates all of the cast's reducer states.
--- @param cardScale number the card's size scale.
--- @return Panel
function ActivatedAbility:CostReducerPill(state, states, cardScale)
    local styles = ThemeEngine.MergeStyles(ScaleStyleSizes(g_improvementPillStyles, cardScale))
    local shown = state.reducer.Describe(state)

    --Portraits of what the choice spends (e.g. the minions to sacrifice).
    local portraits = {}
    for _, tok in ipairs(shown.tokens or {}) do
        portraits[#portraits+1] = gui.CreateTokenImage(tok, {
            width = 22 * cardScale,
            height = 22 * cardScale,
            valign = "center",
            lmargin = 4,
            interactable = false,
        })
    end

    local pill = gui.Panel{
        styles = styles,
        classes = {"improvementPill"},
        gui.Label{
            classes = {"improvementLabel"},
            text = shown.title,
        },
        gui.Label{
            classes = {"improvementLabel"},
            lmargin = 4,
            text = shown.detail,
        },
        gui.Panel{
            width = "auto",
            height = "auto",
            flow = "horizontal",
            valign = "center",
            children = portraits,
        },
        linger = gui.Tooltip{
            text = shown.tooltip,
            maxWidth = 600,
        },
        press = function(el)
            DrawSteelActionBar._costReducers.StartChoosing(state, states)
        end,
    }
    pill:SetClassTree("selected", state.reducer.Discount(state) > 0 or #portraits > 0)
    return pill
end

--- One of the card's gold bookmark tabs, or an inert stand-in.
---
--- The tabs float OUTSIDE the card's left edge (x = -26 to -46), which only
--- works for a card floating over the map. Embedded in a panel they hang over
--- whatever sits to the card's left, so those hosts pass params.hideTabs.
---
--- A stand-in rather than nil: these are positional children, and a nil in the
--- middle of a table constructor makes the list length ambiguous, which can
--- silently drop the siblings after it.
--- @param hide boolean
--- @param buildArgs fun(): table builds the gui.Panel args for the real tab. A
--- function, not a table: a table constructor is evaluated before the call, so
--- it would build the tab's child panels even when hidden, leaving them
--- orphaned (the engine warns about panels created with no parent).
--- @return Panel
local function CardBookmarkTab(hide, buildArgs)
    if hide then
        return gui.Panel{ width = 0, height = 0, floating = true }
    end
    return gui.Panel(buildArgs())
end

--The card's labels that hold rules text (tiers, Effect, distance, target)
--carry this class, so a host can read what the card says: the Hero Builder
--explains the glossary terms it mentions (ActivatedAbility.GlossaryTermsOnCard).
ActivatedAbility.RulesTextClass = "abilityRulesText"

--- The curated glossary terms (GlossaryTerm:IsAbilityTerm) that the rules text
--- on a rendered ability card mentions, in reading order, each once. A potency
--- gate ("M < 2", or "M<strong" on a card with no caster) mentions Potency.
--- @param card Panel a card from ActivatedAbility:Render, or a panel holding one
--- @return GlossaryTerm[]
function ActivatedAbility.GlossaryTermsOnCard(card)
    local markdownDocument = rawget(_G, "MarkdownDocument")
    if markdownDocument == nil or markdownDocument.FindGlossaryTerms == nil then
        return {}
    end
    --- @param text string
    --- @return string
    local function PotencyAsWord(text)
        text = string.gsub(text, "</?[Uu][Pp][Pp][Ee][Rr][Cc][Aa][Ss][Ee]>", "")
        text = string.gsub(text, "%f[%a][MARIPmarip]%s*<%s*%-?%d+", "Potency")
        for _, word in ipairs({"weak", "average", "strong"}) do
            local anyCase = string.gsub(word, "%a", function(c) return "[" .. string.upper(c) .. c .. "]" end)
            text = string.gsub(text, "%f[%a][MARIPmarip]%s*<%s*%[?" .. anyCase .. "%]?", "Potency")
        end
        return text
    end
    local texts = {}
    --- @param panel Panel
    local function Walk(panel)
        if panel:HasClass(ActivatedAbility.RulesTextClass) then
            local text = panel.text
            if (not panel:HasClass("collapsed")) and type(text) == "string" and text ~= "" then
                texts[#texts + 1] = PotencyAsWord(text)
            end
            return
        end
        for _, child in ipairs(panel.children) do
            Walk(child)
        end
    end
    Walk(card)
    return markdownDocument.FindGlossaryTerms(texts, "ability")
end

--- The power roll whose tier table the ability card shows. A top-level roll wins;
--- otherwise it is a roll inside an invoked custom ability or a module invoke type's
--- preview, or inside a trigger of an aura the ability places (e.g. Noxious Bubble's
--- Might test when it bursts).
--- @param ability ActivatedAbility
--- @param token CharacterToken|nil
--- @param params table
--- @return ActivatedAbilityPowerRollBehavior|nil
local function FindCardPowerTableBehavior(ability, token, params)
    local result = nil
    for _, behavior in ipairs(ability.behaviors) do
        if behavior:IsFiltered(ability, token, params) then
            --the modes didn't match, so just pass on this one.
        elseif behavior.typeName == "ActivatedAbilityPowerRollBehavior" then
            return behavior --[[@as ActivatedAbilityPowerRollBehavior]]
        elseif behavior.typeName == "ActivatedAbilityInvokeAbilityBehavior" then
            --if we invoke a power roll ability try to pull that out: a custom
            --ability, or what a module's registered invoke type previews.
            local invokeBehavior = behavior --[[@as ActivatedAbilityInvokeAbilityBehavior]]
            local customAbility = invokeBehavior:HeldAbility(token ~= nil and token.properties or nil)
            for _, subbehavior in ipairs(customAbility ~= nil and customAbility.behaviors or {}) do
                if subbehavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                    result = subbehavior --[[@as ActivatedAbilityPowerRollBehavior]]
                end
            end
        elseif behavior.typeName == "ActivatedAbilityAuraBehavior" then
            local aura = behavior:try_get("aura")
            for _, trigger in ipairs(aura ~= nil and aura:try_get("triggers") or {}) do
                local triggered = trigger.ability
                for _, subbehavior in ipairs(triggered ~= nil and triggered.behaviors or {}) do
                    if subbehavior.typeName == "ActivatedAbilityPowerRollBehavior" then
                        result = subbehavior
                    end
                end
            end
        end
    end
    return result
end
--Shared so other readers of an ability (the Encounter of the Week replay's stat blocks) find
--the same power roll the card shows.
ActivatedAbility.FindCardPowerTableBehavior = FindCardPowerTableBehavior

function ActivatedAbility:Render(options, params)
    params = params or {}
    options = options or {}

    options.noninteractive = nil

    params.symbols = params.symbols or {}
    params.symbols.mode = params.symbols.mode or 1

    local paramMaxHeight = params.maxHeight
    params.maxHeight = nil

    --Stripped like maxHeight: params is handed down to the behaviors, and a
    --presentation flag has no business reaching them.
    local quietTitleBand = params.quietTitleBand
    params.quietTitleBand = nil

    local hideTabs = params.hideTabs
    params.hideTabs = nil

    --Stripped like the flags above. One knob for the card's whole size ladder:
    --the floating map card leaves it at 1, a host embedding the card in a narrow
    --panel passes something smaller so the card stops dwarfing its neighbours.
    local cardScale = params.cardScale or 1
    params.cardScale = nil

    --Scale a size from the card's ladder. Rounded, and never below 1px.
    local function sc(n)
        if cardScale == 1 then
            return n
        end
        return math.max(1, math.floor(n * cardScale + 0.5))
    end

    --The clip-rect overhang exists only to keep the bookmark tabs visible.
    local scrollBleedLeft = cond(hideTabs, 0, g_abilityScrollBleedLeft)

    local summary = options.summary
    options.summary = nil

    local selectable = options.selectable
    options.selectable = nil

    local creatureProperties = nil
    local token = nil
    if params.token ~= nil then
        creatureProperties = params.token.properties
        token = params.token
    end

    local attackBehavior = nil
    for _, behavior in ipairs(self.behaviors) do
        if behavior.typeName == "ActivatedAbilityAttackBehavior" then
            attackBehavior = behavior
            break
        end
    end

    local powerTableBehavior = FindCardPowerTableBehavior(self, params.token, params)

    -- Apply active Modify Power Roll modifiers to a deep copy of the power-table
    -- tiers for display purposes. Each tier is fully pre-evaluated first
    -- (damage expressions, potency markers, GoblinScript) so that the regexes
    -- inside modifyRollProperties can match plain numeric values. Characteristic
    -- and potency notes plus one note per applicable modifier are appended to the
    -- optional `notes` table. Resistance rolls and cases with no token are
    -- returned unmodified. The second result marks, by tier number, each tier
    -- whose text the creature's tier damage bonuses or a modifier changed.
    --- @return string[] tiers, table<integer, boolean> changed
    local function applyModsToTiers(ptBehavior, notes)
        if creatureProperties == nil or ptBehavior:try_get("resistanceRoll", false) then
            return ptBehavior.tiers, {}
        end
        -- Fully evaluate each tier (damage expressions, potency markers, GoblinScript)
        -- so that modifyRollProperties regexes can match plain numeric values.
        -- Characteristic and potency notes are collected into the notes table here;
        -- the caller's subsequent DisplayRuleTextForCreature pass is then a no-op.
        local normalizedTiers = {}
        for i, t in ipairs(ptBehavior.tiers) do
            normalizedTiers[i] = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(creatureProperties, t, notes, true)
        end
        local rollProperties = RollPropertiesPowerTable.new{
            tiers = normalizedTiers,
        }
        local tiersBeforeBonuses = {}
        for i, tierText in ipairs(normalizedTiers) do
            tiersBeforeBonuses[i] = tierText
        end
        -- Bake in this creature's monster level-scaling tier-damage bonuses
        -- (rollProperties.tiers is the same table as normalizedTiers). Done
        -- BEFORE the snapshot so the scaled numbers are the baseline and only
        -- situational Modify Power Roll changes get diff-highlighted below.
        rollProperties:ApplyCreatureTierDamage(creatureProperties, self)
        -- Snapshot pre-modifier tier text for diff highlighting later.
        local originalTiers = {}
        local changed = {}
        for i, t in ipairs(normalizedTiers) do
            originalTiers[i] = t
            if t ~= tiersBeforeBonuses[i] then
                changed[i] = true
            end
        end
        -- Pre-compute what the ability's tiers contain so note parts can be
        -- filtered to only show information relevant to this ability.
        -- hasDamage: any normalized tier contains the word "damage".
        -- hasPotency: any raw tier contains a potency gate (" < ").
        -- tiersDamageTypes: set of specific damage type words present in tiers.
        local tiersAllText = table.concat(normalizedTiers, " "):lower()
        local hasDamage = tiersAllText:find("damage") ~= nil
        local hasPotency = false
        for _, t in ipairs(ptBehavior.tiers) do
            --"M < strong" or "M<strong": the data spaces it both ways.
            if t:find(" < ") or t:find("%f[%a][MARIPmarip]<%s*%[?%a") then hasPotency = true break end
        end
        local tiersDamageTypes = {}
        for damageType in tiersAllText:gmatch("(%a+)%s+damage") do
            tiersDamageTypes[damageType] = true
        end

        -- A minimal "null target" object: GenerateSymbols returns a non-nil
        -- function from it, which prevents AppendSymbols from substituting any
        -- stale target left in _tmp_symbols from a previous real roll.
        local nullTarget = {lookupSymbols = {}}
        local function tryApply(modifier, modContext)
            -- Skip modifiers whose activation condition references the target.
            -- Without a real target we cannot evaluate target-relative conditions
            -- (e.g. High Ground, Hidden, Flanking) and the null-target defaults
            -- produce false positives.
            local ac = modifier:try_get("activationCondition", false)
            if type(ac) == "string" and ac:lower():find("target") then
                return
            end
            -- Skip modifiers with a Roll Requirement (edge, bane, surges, etc.)
            -- since we have no roll info at display time.
            if modifier:try_get("rollRequirement", "none") ~= "none" then
                return
            end
            -- Check displayCondition first (cheaper gate, avoids evaluating
            -- activationCondition when the modifier should not be shown at all).
            local rollOptions = {
                ability = self,
                caster = creatureProperties,
                target = nullTarget,
            }
            if not modifier:ShouldShowInPowerRollDialog(modContext, creatureProperties, "ability_power_roll", rollOptions) then
                return
            end
            local hint = modifier:HintModifyPowerRolls(modContext, creatureProperties, "ability_power_roll", rollOptions)
            if hint == nil or not hint.result then
                return
            end
            modifier:ModifyRollProperties(modContext, creatureProperties, rollProperties, nil)
            -- Build a note describing what this modifier does.
            if notes ~= nil then
                local noteParts = {}
                local lookupFn = creatureProperties:LookupSymbol(modifier:AppendSymbols{
                    triggerer = nil,
                    target = GenerateSymbols(nullTarget),
                })
                local damageModifier = modifier:try_get("damageModifier", "")
                if damageModifier ~= "" and hasDamage then
                    local dmgVal = safe_toint(dmhub.EvalGoblinScript(damageModifier, lookupFn, "Power Roll Damage display"))
                    if dmgVal ~= nil and dmgVal ~= 0 then
                        dmgVal = round(dmgVal)
                        local damageModifierType = modifier:try_get("damageModifierType", "none")
                        if damageModifierType ~= "none" then
                            noteParts[#noteParts+1] = string.format("%s%d %s damage", dmgVal > 0 and "+" or "", dmgVal, damageModifierType)
                        else
                            noteParts[#noteParts+1] = string.format("%s%d damage", dmgVal > 0 and "+" or "", dmgVal)
                        end
                    end
                end
                if hasPotency then
                    local potencymod = tonumber(modifier:try_get("potencymod", "none"))
                    if potencymod ~= nil and potencymod ~= 0 then
                        noteParts[#noteParts+1] = string.format("%s%d potency", potencymod > 0 and "+" or "", potencymod)
                    end
                end
                local damageTypeMappings = modifier:try_get("damageTypeMappings")
                if damageTypeMappings ~= nil and hasDamage then
                    --A mapping value may be a list of candidate destination types
                    --the user chooses from at roll time.
                    local describeDests = function(v)
                        return table.concat(CharacterModifier.DamageMappingDestinations(v), " or ")
                    end
                    if damageTypeMappings["all"] ~= nil then
                        noteParts[#noteParts+1] = string.format("all damage becomes %s", describeDests(damageTypeMappings["all"]))
                    else
                        for k, v in sorted_pairs(damageTypeMappings) do
                            if tiersDamageTypes[k:lower()] then
                                noteParts[#noteParts+1] = string.format("%s damage becomes %s", k, describeDests(v))
                            end
                        end
                    end
                end
                local replacePattern = trim(modifier:try_get("replacePattern", ""))
                local replaceWith = trim(modifier:try_get("replaceText", ""))
                if replacePattern ~= "" and replaceWith ~= "" then
                    -- Use tiersAllText (a pre-modification string snapshot) so the
                    -- search is not defeated by the replacement having already run.
                    if tiersAllText:find(replacePattern:lower(), 1, true) then
                        local dest = StringInterpolateGoblinScript(replaceWith, lookupFn)
                        --StringInterpolateGoblinScript returns nil only for a nil string.
                        ---@cast dest -nil
                        local t1, t2, t3 = dest:match("^(.-)%s*//%s*(.-)%s*//%s*(.-)%s*$")
                        local destStr
                        if t1 ~= nil then
                            local function ts(t) return trim(t) ~= "" and ('"' .. trim(t) .. '"') or "-" end
                            destStr = string.format("%s/%s/%s", ts(t1), ts(t2), ts(t3))
                        else
                            destStr = '"' .. dest .. '"'
                        end
                        noteParts[#noteParts+1] = string.format('"%s" -> %s', replacePattern, destStr)
                    end
                end
                local addText = trim(modifier:try_get("addText", ""))
                if addText ~= "" then
                    local interpolated = StringInterpolateGoblinScript(addText, lookupFn)
                    --StringInterpolateGoblinScript returns nil only for a nil string.
                    ---@cast interpolated -nil
                    -- Split "A // B // C" tier notation; fall back to the raw text for N/N/N numeric format.
                    local t1, t2, t3 = interpolated:match("^(.-)%s*//%s*(.-)%s*//%s*(.-)%s*$")
                    local tierNote
                    if t1 ~= nil then
                        local function tierStr(t) return trim(t) ~= "" and ('"' .. trim(t) .. '"') or "-" end
                        tierNote = string.format("adds: %s/%s/%s", tierStr(t1), tierStr(t2), tierStr(t3))
                    else
                        tierNote = "adds: " .. interpolated
                    end
                    noteParts[#noteParts+1] = tierNote
                end
                for _, adjustment in ipairs(modifier:try_get("adjustments", {})) do
                    local adjType = adjustment.type or ""
                    if adjType ~= "" and tiersAllText:find(adjType, 1, true) then
                        local adjVal = safe_toint(dmhub.EvalGoblinScript(tostring(adjustment.value or 1), lookupFn, "Adjustment display"))
                        if adjVal ~= nil and adjVal ~= 0 then
                            noteParts[#noteParts+1] = string.format("%s%d %s", adjVal > 0 and "+" or "", adjVal, adjType)
                        end
                    end
                end
                local rfm = modifier:try_get("replaceForcedMovement")
                if rfm ~= nil and rfm.from ~= nil and rfm.to ~= nil then
                    if rfm.from == "any" then
                        local presentTypes = {}
                        for _, mt in ipairs({"push", "pull", "slide"}) do
                            if tiersAllText:find(mt, 1, true) then
                                presentTypes[#presentTypes+1] = mt
                            end
                        end
                        if #presentTypes > 0 then
                            noteParts[#noteParts+1] = string.format("%s -> %s", table.concat(presentTypes, "/"), rfm.to)
                        end
                    elseif tiersAllText:find(rfm.from, 1, true) then
                        noteParts[#noteParts+1] = string.format("%s -> %s", rfm.from, rfm.to)
                    end
                end
                local modtype = modifier:try_get("modtype", "none")
                if modtype ~= "none" then
                    local modTypeInfo = ActivatedAbilityPowerRollBehavior.s_modificationTypesById[modtype]
                    if modTypeInfo ~= nil and not modTypeInfo.hideText then
                        local rollModText
                        if modTypeInfo.mod:match("^[+-]%d+$") then
                            rollModText = modTypeInfo.mod .. " to roll"
                        elseif modTypeInfo.mod:match("edge") or modTypeInfo.mod:match("bane") then
                            rollModText = modTypeInfo.text .. " on roll"
                        else
                            rollModText = modTypeInfo.text
                        end
                        noteParts[#noteParts+1] = rollModText
                    end
                end
                if #noteParts > 0 then
                    --An optional activationNote explains WHY the modifier applies, e.g.
                    --"Ruthless Rage +3 damage: another wyvern is within 10 squares".
                    local activationNote = modifier:try_get("activationNote", "")
                    if activationNote ~= "" then
                        notes[#notes+1] = string.format("%s %s: %s", modifier.name, table.concat(noteParts, ", "), activationNote)
                    else
                        notes[#notes+1] = string.format("%s: %s", modifier.name, table.concat(noteParts, ", "))
                    end
                end
            end
        end
        -- Modifiers from features, ongoing effects, auras, etc.
        for _, mod in ipairs(creatureProperties:GetActiveModifiers()) do
            tryApply(mod.mod, mod)
        end
        -- Modifiers embedded directly in this ability's own behaviors.
        for _, behavior in ipairs(self.behaviors) do
            if behavior.typeName == "ActivatedAbilityModifyPowerRollBehavior"
                    and behavior:IsFiltered(self, params.token, params) == false then
                ---@cast behavior ActivatedAbilityModifyPowerRollBehavior
                local filterCond = trim(behavior.modifier:try_get("filterCondition", ""))
                --Same test as the roll dialog (MCDMAbilityRollBehavior): numeric, failing open.
                if filterCond == "" or ExecuteGoblinScript(filterCond, creatureProperties:LookupSymbol(), 1, "Filter condition for power roll display") ~= 0 then
                    tryApply(behavior.modifier, {mod = behavior.modifier})
                end
            end
        end
        -- Colorize changed portions of each tier using a character-level diff
        -- with word-boundary snapping.
        local accentHex = nil
        local function isAlnum(b)
            return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
        end
        for i = 1, #normalizedTiers do
            local orig = originalTiers[i]
            local modified = normalizedTiers[i]
            if orig ~= modified then
                changed[i] = true
                if accentHex == nil then
                    accentHex = ThemeEngine.ResolveTokens("@accent")
                end
                -- Find first differing character, then snap back to the start
                -- of the current word so tokens are never split mid-character.
                -- e.g. "1 damage" -> "11 damage": firstDiff=2, but "1" is
                -- alphanumeric so we snap back to 1, highlighting the full "11".
                local firstDiff = 1
                local minLen = math.min(#orig, #modified)
                while firstDiff <= minLen and orig:byte(firstDiff) == modified:byte(firstDiff) do
                    firstDiff = firstDiff + 1
                end
                while firstDiff > 1 and isAlnum(modified:byte(firstDiff - 1)) do
                    firstDiff = firstDiff - 1
                end
                -- Only trim a common suffix when there is a substantial shared
                -- prefix (firstDiff >= 4). Without this, strings that diverge
                -- early (e.g. "Push 1" -> "slide 2; Shift 1") would have their
                -- trailing coincidental suffix ("1") excluded from the highlight.
                local modEnd = #modified
                if firstDiff >= 4 then
                    local origEnd = #orig
                    while origEnd >= firstDiff and modEnd >= firstDiff
                          and orig:byte(origEnd) == modified:byte(modEnd) do
                        origEnd = origEnd - 1
                        modEnd = modEnd - 1
                    end
                    -- Snap modEnd forward to end of current word.
                    while modEnd < #modified and isAlnum(modified:byte(modEnd + 1)) do
                        modEnd = modEnd + 1
                    end
                end
                normalizedTiers[i] = modified:sub(1, firstDiff - 1)
                    .. string.format("<color=%s>", accentHex)
                    .. modified:sub(firstDiff, modEnd)
                    .. "</color>"
                    .. modified:sub(modEnd + 1)
            end
        end
        return rollProperties.tiers, changed
    end

    local powerRollLabel = nil
    local powerRollTable = nil

    local rulesNotes = {}
    local displayTiers = nil
    local tiersChanged = {}
    if powerTableBehavior ~= nil then
        displayTiers, tiersChanged = applyModsToTiers(powerTableBehavior, rulesNotes)
    end
    --tiers the author typed over on the card show their words (a copy: the roll keeps the real tiers),
    --except a tier this creature's bonuses changed: the typed words would hide what the roll adds.
    if displayTiers ~= nil and self:try_get("cardText") ~= nil then
        local shown = {}
        for i, tier in ipairs(displayTiers) do
            shown[i] = (not tiersChanged[i] and self:CardTextOverride("tier" .. i)) or tier
        end
        displayTiers = shown
    end

    if powerTableBehavior ~= nil then
        --built from powerTableBehavior just above.
        ---@cast displayTiers -nil
        local c = nil
        if params.token ~= nil then
            c = params.token.properties
        end

        --DescribeRoll turns table rolls into text, so this is always printable.
        local roll = tostring(powerTableBehavior:DescribeRoll(c, self))

        local triangleBlack = nil
        if not string.find(roll, "2d6") then
            triangleBlack = gui.Panel {
                floating = true,
                rotate = 90,
                width = 6,
                height = 6,
                valign = "center",
                halign = "center",
                bgimage = "panels/triangle.png",
                bgcolor = "black",
            }
        end

        powerRollLabel = gui.Label {
            text = string.format("<b>Roll <u>%s</u></b>:", roll),
            create = function(element)
                if powerTableBehavior:try_get("resistanceRoll", false) then
                    element.text = string.format("<b>Target makes a %s resistance roll:</b>",
                        creature.attributesInfo[powerTableBehavior:ResistanceAttr()].description)
                else
                    element.text = string.format("<b>Roll <u>%s</u></b>:", roll)
                end
            end,
            tmargin = 16,

            gui.Panel {
                floating = true,
                rotate = 90,
                width = 8,
                height = 8,
                halign = "left",
                valign = "center",
                x = -10,
                bgimage = "panels/triangle.png",
                bgcolor = "white",
                triangleBlack,
            }
        }

        local rows = {}

        for i, entry in ipairs(displayTiers) do
            rows[#rows + 1] = gui.TableRow {
                width = "100%",
                height = "auto",
                gui.Label {
                    text = powerTableBehavior.tierNames[i],
                    width = 80,
                    valign = "top",
                },

                gui.Label {
                    classes = { ActivatedAbility.RulesTextClass },
                    text = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(creatureProperties, entry, rulesNotes, self:try_get("implementation", 1) >= gui.ImplementationStatus.Bronze),
                    markdown = true,
                    bold = true,
                    hpad = 4,
                    height = "auto",
                    width = (tonumber(options.width) or 600) - 100,
                    valign = "top",
                }
            }
        end

        powerRollTable = gui.Table {
            width = "100%",
            height = "auto",
            flow = "vertical",
            children = rows,
        }
    end

    local damageLabel = nil

    --TODO: Remove this?
    if attackBehavior ~= nil then
        local c = nil
        if params.token ~= nil then
            c = params.token.properties
        end
        local roll = attackBehavior:DescribeRoll(c, self)
        if attackBehavior.damageType ~= "untyped" then
            roll = string.format("%s %s", roll, attackBehavior.damageType)
        end

        local damageColor = ThemeEngine.ResolveTokens(g_damageTypeColors[attackBehavior.damageType] or "@fg")

        local triangleBlack = nil
        if not string.find(roll, "2d6") then
            triangleBlack = gui.Panel {
                floating = true,
                rotate = 90,
                width = 6,
                height = 6,
                valign = "center",
                halign = "center",
                bgimage = "panels/triangle.png",
                bgcolor = "black",
            }
        end

        damageLabel = gui.Label {
            text = string.format("<b>Damage:</b> <i><color=%s><u>%s</u></color></i>", damageColor, roll),

            gui.Panel {
                floating = true,
                rotate = 90,
                width = 8,
                height = 8,
                halign = "left",
                valign = "center",
                x = -10,
                bgimage = "panels/triangle.png",
                bgcolor = "white",
                triangleBlack,
            }
        }
    end

    --if we have a specific token and there is an aura associated with this ability, add some information about the aura.
    local tokenDependentInfoPanel = nil
    local oppositeWarningPanel = nil
    if params.token ~= nil and params.token.properties ~= nil then
        local tokenDependentChildren = {}

        local cost = self:GetCost(params.token)
        if cost.outOfAmmo then
            tokenDependentChildren[#tokenDependentChildren + 1] = gui.Label {
                classes = { "danger" },
                text = "Out of Ammo",
            }
        end

        if cost.moveCost ~= nil then
            local text = string.format("Consumes %s %s of movement",
                MeasurementSystem.NativeToDisplayString(cost.moveCost), MeasurementSystem.Abbrev())
            if params.token.properties:CurrentMovementSpeed() <= 0 then
                text = "Cannot Move"
            end

            tokenDependentChildren[#tokenDependentChildren + 1] = gui.Label {
                classes = { cond(cost.cannotMove, "danger", nil) },
                text = text,
            }
        end

        if self:try_get("auraid") ~= nil then
            local aura = params.token.properties:GetAura(self.auraid)
            if aura ~= nil then
                tokenDependentChildren[#tokenDependentChildren + 1] = gui.Label {
                    id = "auraInfo",
                    create = function(element)
                        local concentrationText = ""
                        --creatures keep a concentrationList; there is no creature.concentration field to read.
                        local mostRecentConcentration = params.token.properties:MostRecentConcentration()
                        if mostRecentConcentration ~= nil and mostRecentConcentration:try_get("auraid") == self.auraid then
                            concentrationText = "\nConcentrating on this spell"
                        end

                        local roundsSince = aura.time:RoundsSince()
                        local castTimeText = "this round"
                        if roundsSince == 1 then
                            castTimeText = "last round"
                        elseif roundsSince > 1 then
                            castTimeText = string.format("%d rounds ago", roundsSince)
                        end
                        if aura:try_get("duration") ~= "none" then
                            local duration = aura.duration
                            local expiresText = nil
                            if type(duration) == "string" then
                                if duration == "eoe" then
                                    expiresText = "End of Encounter"
                                elseif duration == "eot" then
                                    expiresText = "End of Turn"
                                end
                            else
                                local remainingRounds = aura.duration - roundsSince
                                expiresText = "this round"
                                if remainingRounds == 1 then
                                    expiresText = "next round"
                                elseif remainingRounds > 1 then
                                    expiresText = string.format("in %d rounds", remainingRounds)
                                end
                            end

                            if expiresText ~= nil then
                                element.text = string.format("Effect cast %s, expires %s%s", castTimeText, expiresText,
                                    concentrationText)
                            end
                        else
                            element.text = string.format("Effect cast %s, lasts indefinitely%s", castTimeText,
                                concentrationText)
                        end
                    end,
                }
            end
        end

        local hasDamageDisplay = displayTiers ~= nil and table.concat(displayTiers, " "):lower():find("damage") ~= nil
        for _, entry in ipairs(self:try_get("modificationLog", {})) do
            -- Skip kit damage notes on abilities that have no rolled damage.
            if not entry:lower():find("damage") or hasDamageDisplay then
                tokenDependentChildren[#tokenDependentChildren + 1] = gui.Label {
                    text = entry,
                    color = ThemeEngine.ResolveTokens("@accent"),
                }
            end
        end

        local seenRules = {}
        for _, entry in ipairs(rulesNotes) do
            if seenRules[entry] == nil then
                seenRules[entry] = true
                tokenDependentChildren[#tokenDependentChildren + 1] = gui.Label {
                    text = entry,
                    color = ThemeEngine.ResolveTokens("@accent"),
                }
            end
        end

        --Abilities flagged warnOppositeSquareOccupied (Phase Inversion Strike) warn when the
        --square opposite the caster is taken, since the target then can't be teleported or
        --pushed. Kept out of tokenDependentInfoPanel because that collapses in the roll dialog.
        if self.warnOppositeSquareOccupied then
            local cast = params.symbols ~= nil and params.symbols.cast or nil
            local castTargets = cast ~= nil and cast:try_get("targets") or nil
            for _, target in ipairs(castTargets or {}) do
                if target.token ~= nil and ActivatedAbility.OppositeSquareOccupied(params.token, target.token) then
                    oppositeWarningPanel = gui.Panel {
                        classes = { "bgDanger" },
                        width = "100%-16",
                        height = "auto",
                        flow = "vertical",
                        halign = "center",
                        tmargin = 6,
                        borderBox = true,
                        hpad = 6,
                        vpad = 4,
                        gui.Label {
                            classes = { "sizeS", "fgStrong" },
                            width = "100%",
                            height = "auto",
                            textWrap = true,
                            text = UIText.T("ability.oppositeSquareOccupied"),
                        },
                    }
                    break
                end
            end
        end

        self:RenderTokenDependent(params.token, tokenDependentChildren)

        if #tokenDependentChildren > 0 then
            tokenDependentInfoPanel = gui.Panel {
                embedRollDialog = function(element, dialog)
                    element:SetClass("collapsed", true)
                end,
                width = "100%",
                height = "auto",
                flow = "vertical",
                tmargin = 6,
                hmargin = 8,
                children = tokenDependentChildren,
            }
        end
    end

    --One panel holding the token info and the warning, so the card gets a single entry.
    local infoAndWarningPanel = nil
    if tokenDependentInfoPanel ~= nil or oppositeWarningPanel ~= nil then
        local extras = {}
        if tokenDependentInfoPanel ~= nil then extras[#extras + 1] = tokenDependentInfoPanel end
        if oppositeWarningPanel ~= nil then extras[#extras + 1] = oppositeWarningPanel end
        infoAndWarningPanel = gui.Panel {
            width = "100%",
            height = "auto",
            flow = "vertical",
            children = extras,
        }
    end

    local description = self.description
    --Display twin of the tier-append gate in MCDMAbilityRollBehavior: below
    --Silver, a description that does NOT parse as a rule is dimmed to signal it
    --will not execute. At Silver and above the effect is implemented with
    --explicit behaviors, so the description is normal prose -- never dimmed.
    if description ~= "" and self:try_get("implementation", 3) < gui.ImplementationStatus.Silver and ActivatedAbilityDrawSteelCommandBehavior.ValidateRule(description) ~= true then
        description = string.format("<alpha=#55>%s<alpha=#ff>", description)
    end

    if self:try_get("modifyDescriptions") ~= nil then
        local infoHex = ThemeEngine.ResolveTokens("@info")
        for _, desc in ipairs(self.modifyDescriptions) do
            description = string.format("%s\n<color=%s>%s</color>", description, infoHex, desc)
        end
    end

    local costText = ""

    local resourceTable = dmhub.GetTable(CharacterResource.tableName)

    if self:has_key("resourceCost") then
        local resourceInfo = resourceTable[self.resourceCost]
        if resourceInfo ~= nil then
            local name = resourceInfo.name
            if self.resourceCost == CharacterResource.heroicResourceId and creatureProperties ~= nil then
                name = creatureProperties:GetHeroicResourceName()
            end

            local symbols = table.shallow_copy(params.symbols)
            local resourceNumberValue = rawget(self, "resourceNumber") or "1"
            ---@type number
            local resourceNumber = 0
            local literalResourceNumber = tonumber(resourceNumberValue)
            if literalResourceNumber ~= nil then
                resourceNumber = literalResourceNumber
            elseif creatureProperties ~= nil then
                resourceNumber = ExecuteGoblinScript(resourceNumberValue, creatureProperties:LookupSymbol(symbols), 0,
                    "Determine resource number for " .. self.name)
            end
            if resourceNumber == 0 then
                costText = ""
            else
                costText = string.format(" %d %s", resourceNumber, name)
            end
        end
    end



    local actionText = ""
    local resourceInfo = resourceTable[self:ActionResource()]
    if self:has_key("villainAction") then
        actionText = self.villainAction
    elseif resourceInfo == nil then
        actionText = "Free"
    else
        actionText = resourceInfo.name
    end
    local actionOverride = self:CardTextOverride("action")
    if actionOverride ~= nil then
        actionText = actionOverride
    end


    local keywords = {}

    for keyword, _ in pairs(self.keywords) do
        keywords[#keywords + 1] = ActivatedAbility.CanonicalKeyword(keyword)
    end

    table.sort(keywords, function(a, b) return a < b end)

    local keywordText = "-"
    if #keywords > 0 then
        keywordText = table.concat(keywords, ", ")
    end
    keywordText = self:CardTextOverride("keywords") or keywordText


    local descriptionLabel = nil

    if trim(description) ~= "" then
        descriptionLabel = gui.Label {
            markdown = true,
            --A description that already opens with "Special:" is its own label, not an Effect.
            text = cond(string.starts_with(string.lower(trim(description)), "special:"), description, string.format("<b>%s: </b> %s", ActivatedAbility.CardEffectLabel(self:try_get("effectLabel")), description)),
        }
    end

    local labels = {
        gui.Label {
            text = string.format("<i>%s</i>", self:try_get("flavor", "")),
            width = "100%-80",
        },
        gui.Label {
            text = string.format("<b>Keywords:</b> <i>%s</i>", keywordText),
        },

        gui.Label {
            text = string.format("<b>Distance:</b> <i>%s</i>", self:DescribeRange(creatureProperties)),
        },

        gui.Label {
            text = string.format("<b>Target:</b> <i>%s</i>", self:DescribeTarget(token)),
        },

        damageLabel,

        powerRollLabel,
        powerRollTable,

        descriptionLabel,
    }

    local rechargeText = ""
    if tonumber(self.recharge) ~= nil then
        rechargeText = string.format("%d/Encounter: ", round(self.recharge))
    elseif self.recharge then
        rechargeText = "Recharge: "
    end

    local meleeOrRangedVariantText = ""
    if self:try_get("isMeleeVariation") then
        meleeOrRangedVariantText = " (Melee)"
    elseif self:try_get("isRangedVariation") then
        meleeOrRangedVariantText = " (Ranged)"
    end

    --Keywords calculation

    local keywords = {}

    for keyword, _ in pairs(self.keywords) do
        keywords[#keywords + 1] = ActivatedAbility.CanonicalKeyword(keyword)
    end

    table.sort(keywords, function(a, b) return a < b end)

    local keywordText = "-"
    if #keywords > 0 then
        keywordText = table.concat(keywords, ", ")
    end
    keywordText = self:CardTextOverride("keywords") or keywordText

    --Action name calculation

    local actionText = ""
    local resourceInfo = resourceTable[self:ActionResource()]
    if self:has_key("villainAction") then
        actionText = self.villainAction
    elseif resourceInfo == nil then
        actionText = "Free"
    else
        actionText = resourceInfo.name
    end
    local actionOverride = self:CardTextOverride("action")
    if actionOverride ~= nil then
        actionText = actionOverride
    end

    --Malice abilities collapse the action label and the target/range section:
    --they are effects bought with malice, so "Free" and the default targeting
    --info carry no information. The keyword row survives only if the ability
    --actually has keywords.
    local isMaliceAbility = self.categorization == "Malice"

    local preDescription = self:try_get("preDescription", "")
    local description = self.description

    powerTableBehavior = FindCardPowerTableBehavior(self, params.token, params)

    local powerRollQueenPanel

    if powerTableBehavior ~= nil then
        --this search repeats the one displayTiers was built from, so it is set here too.
        ---@cast displayTiers -nil
        powerRollQueenPanel = gui.Panel {

            bgimage = true,
            width = "100%",
            height = "auto",
            tmargin = 5,
            flow = "vertical",
            bgcolor = "clear",

            --tier 1 roll
            gui.Panel {

                bgimage = true,
                bgcolor = "clear",
                flow = "horizontal",
                width = "100%",
                height = "auto",


                gui.Label {

                    bgimage = true,
                    bgcolor = "clear",
                    width = "auto",
                    height = "auto",
                    maxHeight = 22,
                    text = "!",
                    fontFace = "DrawSteelGlyphs",
                    fontSize = sc(34),
                    halign = "left",
                    valign = "center",

                },

                gui.Label {

                    classes = { ActivatedAbility.RulesTextClass },
                    width = "80%",
                    height = "auto",
                    text = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(creatureProperties, displayTiers[1], {}, self:try_get("implementation", 1) >= gui.ImplementationStatus.Bronze),
                    fontSize = sc(16),
                    halign = "left",
                    valign = "center",
                    lmargin = 6,
                    textAlignment = "left",
                    markdown = true,

                },



            },

            --tier 2 roll
            gui.Panel {

                bgimage = true,
                bgcolor = "clear",
                flow = "horizontal",
                width = "100%",
                height = "auto",


                gui.Label {

                    bgimage = true,
                    bgcolor = "clear",
                    width = "auto",
                    height = "auto",
                    maxHeight = 22,
                    text = "@",
                    fontFace = "DrawSteelGlyphs",
                    fontSize = sc(34),
                    halign = "left",
                    valign = "center",

                },

                gui.Label {

                    classes = { ActivatedAbility.RulesTextClass },
                    width = "80%",
                    height = "auto",
                    text = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(creatureProperties, displayTiers[2], {}, self:try_get("implementation", 1) >= gui.ImplementationStatus.Bronze),
                    fontSize = sc(16),
                    halign = "left",
                    valign = "center",
                    lmargin = 6,
                    textAlignment = "left",
                    markdown = true,

                },
            },

            --tier 3 roll
            gui.Panel {

                bgimage = true,
                bgcolor = "clear",
                flow = "horizontal",
                width = "100%",
                height = "auto",


                gui.Label {

                    bgimage = true,
                    bgcolor = "clear",
                    width = "auto",
                    height = "auto",
                    maxHeight = 22,
                    text = "#",
                    fontFace = "DrawSteelGlyphs",
                    fontSize = sc(34),
                    halign = "left",
                    valign = "center",

                },

                gui.Label {

                    classes = { ActivatedAbility.RulesTextClass },
                    width = "80%",
                    height = "auto",
                    text = ActivatedAbilityDrawSteelCommandBehavior.DisplayRuleTextForCreature(creatureProperties, displayTiers[3], {}, self:try_get("implementation", 1) >= gui.ImplementationStatus.Bronze),
                    fontSize = sc(16),
                    halign = "left",
                    valign = "center",
                    lmargin = 6,
                    textAlignment = "left",
                    markdown = true,

                },



            },


        }
    end


    local costString
    if costText == "" then
        costString = ""
    else
        costString = "(" .. string.trim(costText) .. ")"
    end

    preDescription = string.trim(preDescription)
    description = string.trim(description)
    --the author can relabel the effect paragraph ("Special:"); blank falls back to "Effect".
    local effectPrefix = "<b>" .. ActivatedAbility.CardEffectLabel(self:try_get("effectLabel")) .. ": </b>"

    local preDescriptionString
    if preDescription == "" then
        preDescriptionString = ""
    else
        preDescriptionString = effectPrefix .. preDescription .. "\n"
    end

    local descriptionString
    if description == "" then
        descriptionString = ""
    elseif isMaliceAbility then
        --Malice abilities are all effect; the "Effect:" prefix is noise.
        descriptionString = description
    elseif string.starts_with(string.lower(description), "special:") then
        --A description that already opens with "Special:" is its own label, not an Effect.
        descriptionString = description
    else
        descriptionString = effectPrefix .. description
    end

    if self:has_key("modifyDescriptions") then
        local infoHex = ThemeEngine.ResolveTokens("@info")
        for _, desc in ipairs(self.modifyDescriptions) do
            descriptionString = string.format("%s\n<color=%s>%s</color>", descriptionString, infoHex, desc)
        end
    end

    if token ~= nil then
        descriptionString = StringInterpolateGoblinScript(descriptionString, token.properties)
    end

    local suppressMessage = self:try_get("suppressExplanation")
    if suppressMessage == nil and creatureProperties ~= nil then
        suppressMessage = self:AbilityFilterFailureMessage(creatureProperties)
    end

    local suppressPanel = nil
    if suppressMessage ~= nil then
        suppressPanel = gui.Label {
            bgimage = true,
            classes = { "bgDanger" },
            width = "100%",
            height = "auto",
            fontSize = sc(14),
            hpad = 16,
            vpad = 4,
            text = suppressMessage,
        }
    end

    --Display only: the ability would shift the caster, but difficult terrain stops it
    --shifting. Worded like Disengage's suppressed banner ("Cannot shift: slowed").
    if suppressPanel == nil and creatureProperties ~= nil then
        local terrainBlocksShift = false
        pcall(function()
            terrainBlocksShift = ActivatedAbility.ShiftsCaster(self, creatureProperties)
                and creatureProperties:CannotShiftBecauseOfDifficultTerrain()
        end)
        if terrainBlocksShift then
            suppressPanel = gui.Label {
                bgimage = true,
                classes = { "bgDanger" },
                width = "100%",
                height = "auto",
                fontSize = sc(14),
                hpad = 16,
                vpad = 4,
                text = "Cannot shift: difficult terrain",
            }
        end
    end

    --Conditional reminders: non-blocking notes shown in the ability tooltip only
    --when their GoblinScript condition is currently true for the caster (e.g. the
    --Dig maneuver warns a burrowing creature that is grabbing a conscious creature
    --that it can't dig deeper, or confirms a creature with a special modifier CAN
    --dig while grabbing). Unlike abilityFilters these never suppress or block the
    --ability -- they are purely informational. Set a reminder's `positive` flag
    --for a green note instead of the default red warning.
    local reminderPanel = nil
    local conditionalReminders = self:try_get("conditionalReminders")
    if conditionalReminders ~= nil and creatureProperties ~= nil then
        local reminderLabels = {}
        for _, reminder in ipairs(conditionalReminders) do
            local formula = reminder.formula
            local show = formula == nil or formula == "" or GoblinScriptTrue(ExecuteGoblinScript(formula, creatureProperties:LookupSymbol{}, 0, "Ability reminder condition"))
            if show then
                reminderLabels[#reminderLabels+1] = gui.Label {
                    bgimage = true,
                    classes = { cond(reminder.positive, "bgSuccess", "bgDanger") },
                    width = "100%",
                    height = "auto",
                    fontSize = sc(14),
                    hpad = 16,
                    vpad = 4,
                    text = StringInterpolateGoblinScript(reminder.text or "", creatureProperties),
                }
            end
        end
        if #reminderLabels > 0 then
            reminderPanel = gui.Panel {
                width = "100%",
                height = "auto",
                flow = "vertical",
                children = reminderLabels,
            }
        end
    end

    -- Optional caller-supplied danger-tinted footer note, appended at the very
    -- bottom of the card. Reuses the suppressPanel styling. Used by the Villain
    -- Action strip to explain a gated drawer ("already used this round/encounter")
    -- while still showing the full ability preview above it.
    local footerPanel = nil
    local footerNote = params.footerNote
    if footerNote ~= nil and footerNote ~= "" then
        footerPanel = gui.Label {
            bgimage = true,
            classes = { "bgDanger" },
            width = "100%",
            height = "auto",
            fontSize = sc(14),
            hpad = 16,
            vpad = 4,
            text = footerNote,
        }
    end

    --king panel
    local args = {
        id = 'spellInfo',
        styles = ThemeEngine.MergeStyles(ScaleStyleSizes(SpellRenderStyles, cardScale)),
        bgimage = "panels/square.png",
        hpad = 0,
        vpad = 0,

        --Color-keyed title band, full bleed across the top of the card. Sits
        --outside the padded body (and outside the scroll frame, so a
        --scrolling card keeps its title visible).
        gui.Panel {
            classes = cond(quietTitleBand,
                {"abilityHeadBand", "quietBand"},
                {"abilityHeadBand", self:ActionColorKeyClass()}),

            --name of the ability
            gui.Label {

                width = "auto",
                id = "spellName",
                --Quiet band: the key rides on the label instead (see above).
                classes = cond(quietTitleBand,
                    {"abilityName", self:ActionColorKeyClass()},
                    {"abilityName"}),
                fontSize = sc(24),
                fontFace = "Newzald",
                minFontSize = 14,
                fontWeight = "Light",
                maxWidth = "100%",
                text = string.format("<b>%s</b>%s <size=18>%s</size>", self.name, meleeOrRangedVariantText, costString),
                height = "auto",
                markdown = true,
            },

            --Header controls: one floating right-anchored row rather than a
            --hand-tuned offset per control, so everything in it centres on the
            --band's real height and keeps doing so as the band grows with
            --cardScale. AbilitySidebar's pin (movable cards only) inserts
            --itself at the head of this row -- see AttachMovableAbilityCard.
            --Mirrors the document-window header (DocumentSystem).
            gui.Panel{
                classes = {"abilityHeadControls"},
                width = "auto",
                height = "auto",
                flow = "horizontal",
                floating = true,
                halign = "right",
                valign = "center",

                --Cancel (X). Only revealed while the real interactive roll dialog
                --is embedded (it carries data.Cancel); read-only remote roll mirrors
                --pass a plain panel with no Cancel, so spectators never get a cancel
                --affordance. Clicking it cancels the embedded roll -- this replaces
                --the old in-dialog "Cancel" button (see Timeline/EmbeddedRollDialog).
                --ESC still cancels via the roll dialog's own captureEscape handler.
                gui.CloseButton{
                    --In flow inside the controls row, centred against the band's
                    --real height. Set inline because the shared close-button class
                    --rule anchors top-right at 24px, and inline style is the only
                    --layer that outranks a class rule. 18 is the document window's
                    --close size (DocumentSystem panelDocumentCloseButton): 24 was
                    --oversized against a ~45px band, and holding the pair to it
                    --keeps the control row's total width where the old
                    --x-plus-floating-pin pair sat, so a long ability name runs
                    --under the controls no sooner than it did before.
                    width = 18,
                    height = 18,
                    valign = "center",
                    escapeActivates = false,
                    classes = { "collapsed" },
                    data = { rollDialog = nil, aiDriven = false },

                    --The single place that decides whether the cancel affordance is on
                    --offer. Three reasons it is not: no interactive dialog is embedded,
                    --the Monster AI is driving the roll, or "Strictly Enforce Rolls" is
                    --on and the cast has already committed to paying its cost
                    --(RollDialogCancelOffered -- see DMHub Utils/Utils.lua).
                    refreshCancel = function(element)
                        local dialog = element.data.rollDialog
                        local offer = dialog ~= nil and dialog.valid and dialog.data ~= nil
                            and dialog.data.Cancel ~= nil
                            and (not element.data.aiDriven)
                            and RollDialogCancelOffered(dialog)
                        element:SetClass("collapsed", not offer)
                        if offer then
                            --The ability tooltip is made non-interactive as a whole
                            --(AbilitySidebar MakeNonInteractiveRecursive). interactable is
                            --per-element and does not cascade to descendants, so re-enable
                            --this button on its own to make the click register.
                            element.interactable = true
                        end
                    end,

                    embedRollDialog = function(element, dialog)
                        if dialog ~= nil and dialog.data ~= nil and dialog.data.Cancel ~= nil then
                            element.data.rollDialog = dialog
                        else
                            element.data.rollDialog = nil
                        end
                        element:FireEvent("refreshCancel")
                    end,
                    --The Monster AI drives its own roll and completes it, so the card
                    --offers no cancel affordance while it does. Fired by
                    --CharacterPanel.EmbedDialogInAbility straight after embedRollDialog
                    --above, so this re-collapse lands on the freshly revealed button.
                    rollDialogAIDriven = function(element, aiDriven)
                        element.data.aiDriven = aiDriven == true
                        element:FireEvent("refreshCancel")
                    end,

                    --options.pay is set deep inside the cast coroutine, which offers the
                    --card no hook to listen to, so poll for it. Cheap (a few table
                    --reads) and self-terminating: the button starts collapsed, is
                    --revealed by embedRollDialog, and think stops the moment this
                    --collapses it again -- and `pay` is never unset.
                    thinkTime = 0.25,
                    think = function(element)
                        element:FireEvent("refreshCancel")
                    end,

                    click = function(element)
                        --Belt and braces: the button is collapsed (and so unclickable)
                        --whenever cancelling is withdrawn, but re-check rather than
                        --trust the last poll.
                        local dialog = element.data.rollDialog
                        if dialog ~= nil and dialog.valid and dialog.data ~= nil
                            and dialog.data.Cancel ~= nil and dialog.data.IsShown ~= nil
                            and dialog.data.IsShown() and RollDialogCancelOffered(dialog) then
                            dialog.data.Cancel()
                        end
                    end,
                },
            },
        },

        --King panel for inside info.
        --A caller that knows how much room the card actually has (the ability
        --sidebar, which is bounded by the screen) passes maxHeight; the body
        --then scrolls instead of growing off the top and bottom of the screen.
        --The scrolling/clipping is done by the frame wrapped around this panel,
        --NOT by this panel -- see WrapAbilityBodyInScrollFrame for why the clip
        --rect has to be wider than the body.
        WrapAbilityBodyInScrollFrame(paramMaxHeight, scrollBleedLeft, gui.Panel {

            id = "headerPanel",
            flow = "vertical",
            valign = "top",

            --In scroll mode this body sits inside that wider frame and must
            --occupy exactly the card's own bounds: full card width (which is
            --also what stops the fixed-340-wide embedded roll dialog from being
            --cropped), right-aligned so every bit of the frame's extra width
            --bleeds off to the LEFT where the tabs live. The scroll-mode hpad
            --is bigger to inset the text clear of the scrollbar drawn at the
            --frame's right edge; the left never needed it, and a blanket hpad
            --was pushing the body text well inside the title above it.
            --borderBox because bare padding is additive to the width.
            width = cond(paramMaxHeight ~= nil and scrollBleedLeft > 0,
                string.format("100%%-%d", scrollBleedLeft), "100%"),
            halign = cond(paramMaxHeight ~= nil, "right", nil),
            height = "auto",
            bgimage = true,
            bgcolor = "clear",
            tmargin = 8,
            bmargin = 8,
            lpad = sc(14),
            rpad = sc(cond(paramMaxHeight ~= nil, 20, 14)),
            borderBox = true,

            --titel and ability and icon type king panel
            gui.Panel {

                width = "100%",
                height = "auto",
                valign = "top",
                bgcolor = "clear",
                bgimage = true,

                flow = "vertical",


                --name and icon and type
                gui.Panel {

                    width = "100%",
                    height = "auto",
                    valign = "top",
                    bmargin = 10,
                    bgcolor = "clear",
                    bgimage = true,

                    flow = "horizontal",


                    --name and type
                    gui.Panel {

                        width = "100%",
                        height = "auto",
                        valign = "top",
                        bgcolor = "clear",
                        bgimage = true,

                        flow = "vertical",

                        --Type of ability
                        --Full width so the implementation chip can pack to the
                        --right edge while the type name stays on the left.
                        gui.Panel {

                            flow = "horizontal",
                            width = "100%",
                            height = "auto",
                            halign = "left",
                            tmargin = 4,

                            gui.Label {

                                text = string.format("<b>%s</b>", self:CardTextOverride("category") or self:AbilityTypeDescription()),
                                classes = { "danger" },
                                textAlignment = "left",
                                width = "auto",
                                height = "auto",
                                halign = "left",
                                markdown = true,

                            },

                            --Implementation chip.
                            --Synthetic abilities minted purely to carry a roll
                            --surface (characteristic tests, target tests -- all
                            --flagged isTest) are not compendium content, so an
                            --automation status on them is meaningless noise.
                            --Collapsed rather than omitted: the children here
                            --are a positional list and a nil entry would
                            --truncate it.

                            gui.Panel {

                                classes = {cond(self:try_get("isTest", false), "collapsed")},

                                width = "auto",
                                height = "auto",

                                flow = "horizontal",
                                halign = "right",
                                lmargin = 10,
                                bgimage = true,
                                bgcolor = "clear",

                                create = function(element)
                                    element.interactable = true
                                end,

                                hover = function(element)
                                    local text = [[<b>Fully Automated:</b> Everything is handled by the app.

<b>Mostly Automated:</b> Automated, with some table adjudication necessary.

<b>Partly Automated:</b> Some of it is handled; the rest needs adjudication.

<b>Not Automated:</b> Requires manual adjudication.

<b>Narrative:</b> Role play only, no automation.
]]
                                    if self:try_get("implementationDetails") ~= nil and self:try_get("implementationDetails") ~= "" then
                                        text = text .. "\n\n" .. "<b>Notes:</b> " .. self:try_get("implementationDetails")
                                    end

                                    element.tooltip = gui.TooltipFrame(gui.Label {
                                        text = text,
                                        width = 300,
                                        height = "auto",
                                        wrap = true,
                                        fontSize = 14,
                                    }, {})
                                end,

                                gui.Panel {

                                    classes = { "implementationDiamond" },
                                    rotate = 45,

                                    width = sc(10),
                                    height = sc(10),
                                    bgimage = true,
                                    valign = "center",

                                    create = function(element)
                                        local impl = self:try_get("implementation", 1)
                                        -- Set the appropriate class based on implementation status
                                        if impl == 0 then
                                            element:SetClass("wontimplement", true)
                                        elseif impl == 1 then
                                            element:SetClass("unimplemented", true)
                                        elseif impl == 2 then
                                            element:SetClass("bronze", true)
                                        elseif impl == 3 then
                                            element:SetClass("silver", true)
                                        elseif impl == 4 then
                                            element:SetClass("gold", true)
                                        else
                                            element:SetClass("unimplemented", true)
                                        end
                                    end,

                                },

                                gui.Label {
                                    classes = { "implementationChip" },
                                    text = gui.ImplementationStatusValues[self:try_get("implementation", 1)] or "Not Automated",
                                    create = function(element)
                                        local impl = self:try_get("implementation", 1)
                                        -- Set the appropriate class based on implementation status
                                        if impl == 0 then
                                            element:SetClass("wontimplement", true)
                                        elseif impl == 1 then
                                            element:SetClass("unimplemented", true)
                                        elseif impl == 2 then
                                            element:SetClass("bronze", true)
                                        elseif impl == 3 then
                                            element:SetClass("silver", true)
                                        elseif impl == 4 then
                                            element:SetClass("gold", true)
                                        else
                                            element:SetClass("unimplemented", true)
                                        end
                                    end
                                },

                            },


                        },



                    },
                },
            },



            gui.Label {

                text = string.format("<i>%s</i>", self:try_get("flavor", "")),
                textAlignment = "left",
                width = "100%",
                height = "auto",
                bgimage = true,
                bgcolor = "clear",
                markdown = true,

            },

            --divider line between top and bottom info
            gui.Panel {

                classes = { "divider" },
                tmargin = 8,
                bgimage = true,
                opacity = 1,
                width = "100%",
                height = 1.5,
                halign = "left",
            },

            --king panel for keywords and action type
            gui.Panel {

                bgimage = true,
                bgcolor = "clear",
                width = "100%",
                height = 25,
                tmargin = 6,
                flow = "horizontal",
                collapsed = cond(isMaliceAbility and #keywords == 0, 1, 0),

                --keywords
                gui.Label {

                    text = string.format("%s", keywordText),
                    fontSize = sc(20),
                    minFontSize = 8,
                    fontFace = "Newzald",
                    fontWeight = "Light",
                    width = "auto",
                    height = "auto",
                    maxWidth = 200,
                    textWrap = false,
                    halign = "left",
                    markdown = true,


                },

                --acttion type
                gui.Label {

                    text = string.format("%s", actionText),
                    fontSize = sc(20),
                    fontFace = "Newzald",
                    fontWeight = "Light",
                    width = "auto",
                    halign = "right",
                    markdown = true,
                    collapsed = cond(isMaliceAbility, 1, 0),


                },



            },

            --king panel for ranged and target
            gui.Panel {
                classes = { "abilitySection" },

                width = "100%",
                height = "auto",
                tmargin = 2,
                flow = "vertical",
                collapsed = cond(isMaliceAbility, 1, 0),

                showAbilitySection = function(element, options)
                    if options.ability.name ~= self.name then
                        element:SetClassTree("highlight", false)
                        return
                    end

                    if options.section == "target" then
                        element:SetClassTree("highlight", true)
                    else
                        element:SetClassTree("highlight", false)
                    end
                end,

                --tab panel
                CardBookmarkTab(hideTabs, function() return {
                    styles = {
                        {
                            selectors = { "tab" },
                            collapsed = 1,
                        },
                        {
                            selectors = { "tab", "parent:highlight" },
                            collapsed = 0,
                        }
                    },

                    classes = { "tab", "goldTab" },
                    x = -46,
                    floating = true,
                    valign = "top",
                    halign = "left",
                    height = 136 * 0.8,
                    width = 33 * 0.8,
                    bgimage = ActivatedAbility.TabBGImage(),

                    gui.Label {
                        classes = { "goldTabLabel" },
                        width = "auto",
                        height = "auto",
                        fontSize = sc(22),
                        bold = true,
                        text = "Target",
                        y = -18,
                        rotate = 90,
                        halign = "center",
                        valign = "center",
                    },
                } end),


                --Same geometry as the target row below: a fixed 24px glyph
                --column then the text, so the two icon rows share a left edge.
                --A width="auto" row with no halign centres itself in the card.
                gui.Panel {
                    width = "100%",
                    height = "auto",
                    flow = "horizontal",
                    halign = "left",
                    gui.Label {

                        create = function(element)
                            if self:has_key("villainAction") then
                                element.text = "d"
                            elseif self.targetType == "all" then
                                element.text = "b"
                            elseif self.targetType == "self" then
                                element.text = "f"
                            elseif self.targetType == "map" then
                                element.text = "c"
                            elseif self.targetType == "cube" or self.targetType == "line" or self:HasKeyword("Area") then
                                element.text = "e"
                            elseif self:HasKeyword("Melee") then
                                if self:HasKeyword("Ranged") then
                                    element.text = "l"
                                end
                                element.text = "t"
                            elseif self:HasKeyword("Ranged") then
                                element.text = "g"
                            else
                                element.text = "*"
                            end
                        end,
                        fontFace = "DrawSteelGlyphs",
                        fontSize = sc(20),
                        width = sc(24),
                        height = "auto",
                        halign = "right",
                        valign = "center",
                        lmargin = sc(5),
                    },


                    gui.Label {

                        classes = { ActivatedAbility.RulesTextClass },
                        text = self:DescribeRange(creatureProperties),
                        fontSize = sc(18),
                        fontFace = "Newzald",
                        fontWeight = "Light",
                        width = string.format("100%%-%d", sc(33)),
                        height = "auto",
                        halign = "left",
                        lmargin = sc(4),
                        valign = "center",
                        markdown = true,

                    },
                },


                gui.Panel {
                    width = "100%",
                    height = "auto",
                    flow = "horizontal",
                    halign = "left",
                    gui.Label {

                        text = "x",
                        fontFace = "DrawSteelGlyphs",
                        fontSize = sc(20),
                        width = sc(24),
                        height = "auto",
                        halign = "right",
                        valign = "top",
                        lmargin = sc(5),

                    },

                    gui.Label {

                        classes = { ActivatedAbility.RulesTextClass },
                        text = string.format("<b></b> <i>%s</i>", self:DescribeTarget(token)),
                        fontSize = sc(18),
                        fontFace = "Newzald",
                        fontWeight = "Light",
                        width = string.format("100%%-%d", sc(33)),
                        halign = "left",
                        lmargin = sc(4),
                        valign = "top",
                        markdown = true,
                        textWrap = true,
                        height = "auto",
                    },

                },
            },

            --ability improvement checkboxes panel
            gui.Panel {
                width = "100%",
                height = "auto",
                flow = "vertical",
                bmargin = 6,
                showAbilitySection = function(element, options)
                    if options.ability.name ~= self.name or options.section ~= "target" then
                        element.children = {}
                        return
                    end
                    local improvements = options.improvements or {}
                    local reducers = options.reducers or {}
                    if #improvements == 0 and #reducers == 0 then
                        element.children = {}
                        return
                    end
                    local children = {}
                    for _, state in ipairs(reducers) do
                        children[#children+1] = self:CostReducerPill(state, reducers, cardScale)
                    end
                    for _, entry in ipairs(improvements) do
                        local capturedEntry = entry
                        local m_value = capturedEntry.checked
                        local pillPanel
                        pillPanel = gui.Panel{
                            styles = ThemeEngine.MergeStyles(ScaleStyleSizes(g_improvementPillStyles, cardScale)),
                            classes = {"improvementPill"},
                            press = function(el)
                                m_value = not m_value
                                capturedEntry.checked = m_value
                                el:SetClassTree("selected", m_value)
                                local controller = el:Get("abilityController")
                                if controller ~= nil then
                                    controller:FireEvent("applyImprovements")
                                end
                            end,
                            linger = (function()
                                local rulesText = capturedEntry.mod:try_get("rules", "")
                                if rulesText ~= "" then
                                    return gui.Tooltip{
                                        text = rulesText,
                                        maxWidth = 600,
                                    }
                                end
                            end)(),
                            gui.Label{
                                classes = {"improvementLabel"},
                                text = capturedEntry.mod:try_get("name", "Ability Improvement"),
                            },
                            (function()
                                local costType = capturedEntry.mod:try_get("resourceCostType", "none")
                                if costType == "none" then return nil end
                                local casterProps = options.caster.properties
                                local costAmt = ExecuteGoblinScript(capturedEntry.mod:try_get("resourceCostAmount", "1"), casterProps:LookupSymbol{}, 1)
                                costAmt = math.floor(costAmt + 0.5)
                                local available, resourceName
                                if costType == "epic" then
                                    available = casterProps:GetEpicResources()
                                    resourceName = casterProps:GetEpicResourceName()
                                else
                                    available = casterProps:GetHeroicOrMaliceResources()
                                    resourceName = casterProps:GetHeroicResourceName()
                                end
                                available = math.floor(available or 0)
                                return gui.Label{
                                    classes = {"improvementLabel", cond(available < costAmt, "unaffordable", nil)},
                                    lmargin = 4,
                                    text = string.format("(%d / %d %s)", costAmt, available, resourceName),
                                }
                            end)(),
                        }
                        pillPanel:SetClassTree("selected", m_value)
                        children[#children+1] = pillPanel
                    end
                    element.children = children
                end,
            },

            --targeting mode: which creatures/objects the player is offered as
            --targets. See TargetModeOptions for what the positions mean.
            gui.Panel {
                width = "100%",
                height = "auto",
                showAbilitySection = function(element, options)
                    local modeOptions = nil
                    if options.ability.name == self.name and options.section == "target" then
                        modeOptions = self:TargetModeOptions()
                    end

                    if modeOptions == nil then
                        element.children = {}
                        return
                    end

                    element.children = {
                        gui.EnumeratedSliderControl {
                            styles = ThemeEngine.GetStyles("default", "default"),
                            --fixed footprint: the bar occupies the same space
                            --whether it is showing two positions or four, so the
                            --card does not reflow as the player cycles abilities.
                            width = "100%",
                            height = 24,
                            options = modeOptions,
                            value = self:GetTargetMode(),
                            change = function(element)
                                --see g_targetModeAbilityKey.
                                if element.value == true then
                                    g_targetModeAbilityKey = TargetModeKey(self)
                                end
                                --see g_targetModeEnemiesAbilityKey.
                                if element.value == "enemies" then
                                    g_targetModeEnemiesAbilityKey = TargetModeKey(self)
                                end
                                g_settingTargetObjects:Set(element.value)
                            end,
                        },
                    }
                end,

            },

            --modes panel -- collapsed for now?
            gui.Panel {
                classes = {"collapsed"},
                width = "auto",
                height = "auto",
                showAbilitySection = function(element, options)
                    if self.objectTarget and self.targetAllegiance ~= "none" and options.ability.name == self.name and options.section == "target" and
                       self ~= nil and self.multipleModes and self:try_get("modeList") and options.caster ~= nil then
                        local modeOptions = {}
                        for i, mode in ipairs(self.modeList) do
                            local available = true
                            if mode.condition ~= nil and mode.condition ~= "" then
                                local conditionValue = ExecuteGoblinScript(mode.condition, options.caster.properties:LookupSymbol(), 1, "Mode condition")
                                available = type(conditionValue) == "number" and conditionValue > 0
                            end

                            if available then
                                modeOptions[#modeOptions + 1] = {
                                    id = i,
                                    text = mode.text,
                                }
                            end
                        end


                        element.children = {
                            gui.EnumeratedSliderControl {
                                options = modeOptions,
                                value = 1,
                                wrap = true,
                                optionWidth = cond(#modeOptions <= 2, "50%", "33.3333%"),
                                tmargin = 4,
                                change = function(element)
                                end,
                            },
                        }
                    else
                        element.children = {}
                    end
                end,

            },


            gui.Label {
                classes = { ActivatedAbility.RulesTextClass, cond(preDescriptionString == "", "collapsed", nil) },
                text = string.format("%s", preDescriptionString),
                fontSize = sc(18),
                fontFace = "Newzald",
                fontWeight = "Light",
                width = "100%",
                height = "auto",
                halign = "left",
                tmargin = 10,
                markdown = true,
            },

            gui.Panel {
                width = "100%",
                height = "auto",
                vmargin = 2,
                embedRollDialog = function(element, dialog)
                    element.children = { dialog }
                end,
            },

            --main Power Roll name + rolls king panel
            gui.Panel {
                embedRollDialog = function(element, dialog)
                    element:SetClass("collapsed", true)
                end,

                classes = { "abilitySection", cond(self:GetPowerRollDisplay(creatureProperties) == "", "collapsed", nil) },
                width = "100%",
                height = "auto",
                tmargin = 2,
                flow = "vertical",
                bmargin = 2,

                showAbilitySection = function(element, options)
                    if options.ability.name ~= self.name then
                        element:SetClassTree("highlight", false)
                        return
                    end

                    if options.section == "main" then
                        element:SetClassTree("highlight", true)
                    else
                        element:SetClassTree("highlight", false)
                    end
                end,

                gui.Label {

                    text = self:CardTextOverride("roll") ~= nil and ("<b>Power Roll</b> " .. self:CardTextOverride("roll")) or self:GetPowerRollDisplay(creatureProperties),
                    fontSize = sc(18),
                    fontFace = "Newzald",
                    fontWeight = "Light",
                    width = "auto",
                    halign = "left",
                    markdown = true,

                    create = function(element)
                        --Tests shouldn't display power roll information in the tooltip?
                        for _, behavior in ipairs(self.behaviors or {}) do
                            if behavior:try_get("resistanceRoll", false) or behavior:try_get("isTest", false) then
                                element:SetClass("collapsed", true)
                            end
                        end
                    end,

                },

                powerRollQueenPanel,
            },

            gui.Panel {
                classes = { "abilitySection" },
                width = "100%",
                height = "auto",

                showAbilitySection = function(element, options)
                    if options.ability.name ~= self.name then
                        element:SetClassTree("highlight", false)
                        return
                    end

                    if options.section == "effects" then
                        element:SetClassTree("highlight", true)
                    else
                        element:SetClassTree("highlight", false)
                    end
                end,

                --tab panel
                CardBookmarkTab(hideTabs, function() return {
                    styles = {
                        {
                            selectors = { "tab" },
                            collapsed = 1,
                        },
                        {
                            selectors = { "tab", "parent:highlight" },
                            collapsed = 0,
                        }
                    },

                    classes = { "tab", "goldTab" },
                    x = -46,
                    floating = true,
                    valign = "top",
                    halign = "left",
                    height = 136 * 0.8,
                    width = 33 * 0.8,
                    bgimage = ActivatedAbility.TabBGImage(),

                    gui.Label {
                        classes = { "goldTabLabel" },
                        width = "auto",
                        height = "auto",
                        fontSize = sc(22),
                        bold = true,
                        text = "Effect",
                        y = -18,
                        rotate = 90,
                        halign = "center",
                        valign = "center",
                    },
                } end),

                gui.Label {
                    classes = { ActivatedAbility.RulesTextClass },
                    text = descriptionString,
                    markdown = true,
                    width = "100%",
                    height = "auto",
                    halign = "left",
                    bmargin = 4,
                    fontSize = sc(14),
                },
            },

            infoAndWarningPanel,


            gui.Panel {

                collapsed = 1,
                flow = "horizontal",
                valign = "top",
                width = "100%",
                height = "auto",
                bgcolor = "clear",
                bgimage = true,

                gui.Panel {
                    flow = "vertical",
                    width = "100%-16",
                    height = "auto",
                    lmargin = 16,

                    children = labels,
                },





            },
        }),

        --[[gui.Label{
            smallcaps = true,
            bold = true,
            fontSize = 12,
            width = "auto",
            height = "auto",
            valign = "top",
            halign = "right",
            text = actionText,
        },]]

        --tab panel
        CardBookmarkTab(hideTabs, function() return {

            classes = { "goldTab" },
            floating = true,
            valign = "top",
            halign = "left",
            lmargin = -26,
            tmargin = -1,
            height = 106 * 0.8,
            width = 33 * 0.8,
            bgimage = mod.images.tabbg,
            embedRollDialog = function(element)
                element:SetClass("collapsed", true)
            end,
            showAbilitySection = function(element, options)
                element:SetClass("collapsed", true)
            end,
        } end),

        suppressPanel,
        reminderPanel,

        footerPanel,
    }




    if selectable then
        args.bgimage = "panels/square.png"
        args.hover = function(element)
            element:SetClassTree("hovered", true)
        end
        args.dehover = function(element)
            element:SetClassTree("hovered", false)
        end
    end

    for k, op in pairs(options) do
        args[k] = op
    end

    local result = gui.Panel(args)
    if selectable then
        result:SetClassTree("hoverable", true)
        for _, child in ipairs(result.children) do
            --child:MakeNonInteractiveRecursive()
        end
    else
        --result:MakeNonInteractiveRecursive()
    end
    return result
end

--- @param castingCreature nil|creature
--- @param sys nil|MeasurementSystem Units to show distances in. Defaults to the viewer's chosen units.
function ActivatedAbility:DescribeRange(castingCreature, sys)
    if self:try_get("rangeTextOverride", "") ~= "" then
        --With no caster (builder, compendium) {formula|fallback} shows its
        --fallback; a {formula} with no fallback shows the formula without braces.
        return StringInterpolateGoblinScript(self.rangeTextOverride, castingCreature)
    end

    if self.targetType == 'self' then
        return 'Self'
    end

    local range = self:GetRange(castingCreature)
    local radius = self:GetRadius(castingCreature)

    if self.targetType == "cube" then
        return string.format("%s cube within %s", MeasurementSystem.NativeToDisplayString(radius, sys),
            MeasurementSystem.NativeToDisplayStringWithUnits(range, sys))
    elseif self.targetType == "line" then
        local distance = self:GetLineDistance(castingCreature)
        return string.format("%s x %s line within %d square%s", MeasurementSystem.NativeToDisplayString(range, sys),
            MeasurementSystem.NativeToDisplayString(radius, sys), MeasurementSystem.NativeToDisplayString(distance, sys),
            cond(distance ~= 1, "s", ""))
    elseif self.targetType == "all" then
        return string.format("%s burst", MeasurementSystem.NativeToDisplayString(range, sys))
    end

    local result = MeasurementSystem.NativeToDisplayString(range, sys)

    --With nobody casting it (compendium, editor) only a plain number (or "touch")
    --has a value; anything else ("Reach + 1", "1 + Reach") shows as written, as the
    --override text does, rather than a number guessed from it.
    local formula = self.range
    if castingCreature == nil and self:try_get("_tmp_boundCaster") == nil and type(formula) == "string"
        and string.find(formula, "%S") ~= nil and tonumber(formula) == nil
        and string.lower(formula) ~= "touch" then
        result = formula
    end

    if self:HasKeyword("Melee") and self:HasKeyword("Ranged") then
        local melee = self:try_get("meleeRange", 1)
        result = string.format("Melee %d or ranged %s", tonumber(melee) or 1, result)
    elseif self:HasKeyword("Ranged") then
        result = string.format("Ranged %s", result)
    elseif self:HasKeyword("Melee") then
        result = string.format("Melee %s", result)
    end

    return result
end

function ActivatedAbility:DescribeTarget(casterToken)
    if self:try_get("targetTextOverride", "") ~= "" then
        if casterToken == nil then
            return self.targetTextOverride
        end
        return StringInterpolateGoblinScript(self.targetTextOverride, casterToken.properties)
    end

    local result
    if self:IsTargetTypeAOE() then
        if self.targetAllegiance == "enemy" or string.lower(self:try_get("targetFilter", "")) == "enemy" then
            result = "Each enemy"
        elseif self.targetAllegiance == "ally" or string.lower(self:try_get("targetFilter", "")) == "not enemy" then
            if self:try_get("selfTarget") then
                result = "Self and each ally"
            else
                result = "Each ally"
            end
        elseif self.objectTarget then
            result = "Each creature or object"
        else
            result = "Each creature"
        end
    elseif self.targetType == "target" then
        ---@type number?
        local count = self:GetNumTargets(casterToken, {})
        if count == nil and type(self.numTargets) ~= "table" then
            local m = regex.MatchGroups(tostring(self.numTargets), "^\\s*(?<targets>[0-9]+)")
            if m ~= nil then
                count = tonumber(m.targets)
            end
        end
        count = count or 1
        if count <= 1 then
            result = "1 creature"
        else
            result = string.format("%d creatures", round(count))
        end

        if self.objectTarget then
            if self.targetAllegiance == "none" then
                result = string.format("%s", cond(count <= 1, "object", "objects"))
            else
                result = string.format("%s or %s", result, cond(count <= 1, "object", "objects"))
            end
        end

        if self.forceCasterTarget then
            result = "Self and " .. result
        end
    elseif self.targetType == "self" then
        result = "None/self"
    elseif self.targetType == "emptyspace" then
        local count = tonumber(self.numTargets) or 1
        if count <= 1 then
            return "1 unoccupied space"
        else
            return string.format("%d unoccupied spaces", count)
        end
    else
        result = "1 square"
    end

    if self:has_key("targetAdditionalCriteria") then
        local mutedHex = ThemeEngine.ResolveTokens("@fgMuted")
        result = string.format("%s <color=%s>%s</color>", result, mutedHex, self.targetAdditionalCriteria)
    end

    return result
end

function ActivatedAbility:IsForcedMovement()
    if self:try_get("invoker") == nil then
        --forced movement is always invoked by another creature.
        return false
    end

    if #self.behaviors == 0 or self.behaviors[1].typeName ~= "ActivatedAbilityRelocateCreatureBehavior" then
        return false
    end

    return true
end

--Minion Individual Maneuver rule
function ActivatedAbility:UsesIndividualManeuver(casterToken)
    --casterToken.properties can be nil if the caster was destroyed/despawned mid-cast
    --(token reference survives but .valid is false). A non-minion -- and likewise a
    --gone caster -- never uses squad coordination / individual maneuver rules.
    if casterToken == nil or casterToken.properties == nil or not casterToken.properties.minion then
        return false
    end
    if not casterToken.properties:has_key("_tmp_minionSquad") then
        return false
    end
    if not casterToken.properties:HasManeuverOrActionRule() then
        return false
    end
    if not self:IsManeuver() then
        return false
    end
    return self.selfTarget or self.targetType == 'self'
end

--Minions we have already logged about, so we print once each instead of every refresh.
local g_reportedSquadSuppression = {}

--True while an invoke is holding this minion's squad coordination off. A flag stamped
--on an earlier turn is left over from an invoke that never finished, so drop it --
--otherwise the squad is stuck attacking with one member for the rest of the session.
local function SquadCoordinationSuppressed(casterToken)
    if casterToken == nil or casterToken.properties == nil then
        return false
    end

    local depth = casterToken.properties:try_get("_tmp_disableSquadCoordinationDepth", 0) or 0
    if depth <= 0 then
        return false
    end

    --Never throw here: this runs while the player is picking targets.
    local invokeBehavior = rawget(_G, "ActivatedAbilityInvokeAbilityBehavior")
    local turnKeyFunction = invokeBehavior ~= nil and invokeBehavior.SquadSuppressionTurnKey or nil

    local stampedTurn = casterToken.properties:try_get("_tmp_disableSquadCoordinationTurn")
    local currentTurn = turnKeyFunction ~= nil and turnKeyFunction() or nil
    if stampedTurn ~= nil and currentTurn ~= nil and stampedTurn ~= currentTurn then
        print(string.format("SQUADDIAG:: clearing leaked squad-coordination suppression on %s (depth=%d stamped=%s now=%s)",
            tostring(casterToken.name or casterToken.charid), depth, tostring(stampedTurn), tostring(currentTurn)))
        casterToken.properties._tmp_disableSquadCoordinationDepth = nil
        casterToken.properties._tmp_disableSquadCoordinationTurn = nil
        return false
    end

    if not g_reportedSquadSuppression[casterToken.charid] then
        g_reportedSquadSuppression[casterToken.charid] = true
        print(string.format("SQUADDIAG:: squad coordination suppressed on %s by an active invoke (depth=%d turn=%s)",
            tostring(casterToken.name or casterToken.charid), depth, tostring(stampedTurn)))
    end

    return true
end

--Returns true if this ability, when cast by a minion in a squad, should be coordinated across the squad
function ActivatedAbility:UsesSquadCoordination(casterToken)
    --An invoke that opted out of squad coordination forces this off regardless of the
    --usual signature/free-strike/keyword rules. See ActivatedAbilityInvokeAbilityBehavior.
    --The caster-side depth counter catches the case where the abilityClone gets cloned,
    --bifurcated, or synthesized into a fresh ability that wouldn't carry the field.
    if self:try_get("disableSquadCoordination", false) then
        return false
    end
    if SquadCoordinationSuppressed(casterToken) then
        return false
    end
    --casterToken.properties can be nil if the caster was destroyed/despawned mid-cast
    --(token reference survives but .valid is false). A non-minion -- and likewise a
    --gone caster -- never uses squad coordination / individual maneuver rules.
    if casterToken == nil or casterToken.properties == nil or not casterToken.properties.minion then
        return false
    end
    if not casterToken.properties:has_key("_tmp_minionSquad") then
        return false
    end

    local cat = self.categorization
    if cat == "Signature Ability" then
        return true
    end

    --Free strikes
    if self.name == "Melee Free Strike" or self.name == "Ranged Free Strike" then
        return true
    end

    --Any other strike-keyworded ability counts as a squad strike.
    if self:HasKeyword("Strike") then
        return true
    end

    --Maneuvers used as a squad action (single-target collapsed to one shared roll).
    --For creatures with the Maneuver-or-Action rule, self-targeted maneuvers are
    --instead routed through the individual-maneuver path (see UsesIndividualManeuver).
    if self:IsManeuver() and not self:UsesIndividualManeuver(casterToken) then
        return true
    end

    return false
end

--- An invoke can narrow a squad-coordinated cast to the minions it selected,
--- so ask this before counting a member in. With nothing stamped the whole
--- squad takes part, as an ordinary squad cast always has.
--- @param casterToken CharacterToken the minion leading the cast
--- @param memberToken CharacterToken the squad member being considered
--- @return boolean
function ActivatedAbility.SquadMemberParticipates(casterToken, memberToken)
    if casterToken == nil or casterToken.properties == nil or memberToken == nil then
        return true
    end

    local selected = casterToken.properties:try_get("_tmp_squadParticipants")
    if selected == nil then
        return true
    end

    --A selection stamped on an earlier turn is left over from an invoke that
    --errored before it could clear up. Drop it, or that minion's squad stays
    --narrowed for the rest of the session.
    local invokeBehavior = rawget(_G, "ActivatedAbilityInvokeAbilityBehavior")
    local turnKeyFunction = invokeBehavior ~= nil and invokeBehavior.SquadSuppressionTurnKey or nil
    local stampedTurn = casterToken.properties:try_get("_tmp_squadParticipantsTurn")
    local currentTurn = turnKeyFunction ~= nil and turnKeyFunction() or nil
    if stampedTurn ~= nil and currentTurn ~= nil and stampedTurn ~= currentTurn then
        casterToken.properties._tmp_squadParticipants = nil
        casterToken.properties._tmp_squadParticipantsTurn = nil
        return true
    end

    return selected[memberToken.charid] == true
end

--- The running cast of this ability by this caster, if the current code is
--- inside one.
--- @param casterToken CharacterToken
--- @return table|nil
function ActivatedAbility:RunningSquadCast(casterToken)
    local info = ActivatedAbility.CurrentCastInfo()
    if info == nil or info.casterToken == nil or info.ability == nil then
        return nil
    end
    if info.casterToken.charid ~= casterToken.charid or info.ability.name ~= self.name then
        return nil
    end
    return info
end

--- True when a cost includes the action or the maneuver.
--- @param cost table a cost as GetCost returns it
--- @return boolean
local function CostUsesActionOrManeuver(cost)
    for _,entry in ipairs(cost.details or {}) do
        for _,payment in ipairs(entry.paymentOptions or {}) do
            if payment.resourceid == CharacterResource.actionResourceId
                or payment.resourceid == CharacterResource.maneuverResourceId then
                return true
            end
        end
    end
    return false
end

--- True when a squad member can still pay for this ability, so it joins the
--- squad cast. A member that already spent its action this turn sits out.
--- The lead minion always counts: the normal cast check covers what it can pay.
--- @param casterToken CharacterToken the minion leading the cast
--- @param memberToken CharacterToken the squad member being considered
--- @param castOptions? table the cast's options; found from the running cast when left out
--- @return boolean
function ActivatedAbility:SquadMemberCanPay(casterToken, memberToken, castOptions)
    if casterToken == nil or memberToken == nil or memberToken.properties == nil then
        return true
    end
    if memberToken.charid == casterToken.charid then
        return true
    end

    if castOptions == nil then
        local castInfo = self:RunningSquadCast(casterToken)
        castOptions = castInfo ~= nil and castInfo.options or nil
    end

    --Once the cast has paid, every member looks spent. Use the list of
    --members who could pay, saved just before paying.
    local joiners = castOptions ~= nil and castOptions.squadJoiners or nil
    if joiners ~= nil then
        return joiners[memberToken.charid] == true
    end

    --Targeting refreshes often, so skip the full cost check for a member
    --that has used neither its action nor its maneuver.
    local properties = memberToken.properties
    if (properties:GetResourceUsage(CharacterResource.actionResourceId, "turn") or 0) == 0
        and (properties:GetResourceUsage(CharacterResource.maneuverResourceId, "turn") or 0) == 0 then
        return true
    end

    --A cast can pay a different cost than the ability lists, such as a
    --triggered free strike. If that cost needs no action or maneuver, a
    --member who spent them can still join.
    local costOverride = castOptions ~= nil and castOptions.costOverride or nil
    if costOverride ~= nil and not CostUsesActionOrManeuver(costOverride) then
        return true
    end

    return self:CanAfford(memberToken)
end

--- A squad member joins this cast when no invoke left it out and it can
--- still pay for the ability.
--- @param casterToken CharacterToken the minion leading the cast
--- @param memberToken CharacterToken the squad member being considered
--- @return boolean
function ActivatedAbility:SquadMemberJoins(casterToken, memberToken)
    return ActivatedAbility.SquadMemberParticipates(casterToken, memberToken)
        and self:SquadMemberCanPay(casterToken, memberToken)
end

--True for squad-coordinated strikes (signature abilities and free strikes). Excludes
--maneuvers because their target-stacking and target-multiplicity differs.
function ActivatedAbility:UsesSquadStrike(casterToken)
    return self:UsesSquadCoordination(casterToken) and not self:IsManeuver()
end

--True for squad-coordinated maneuvers. The squad uses one maneuver as a unit and the
--power roll is replaced with `8 + highest characteristic + in-range squad members`.
function ActivatedAbility:UsesSquadManeuver(casterToken)
    return self:UsesSquadCoordination(casterToken) and self:IsManeuver()
end

--function wrapper for Summoner Minion Main Action and Maneuver usage support
local g_consumeResources_base = ActivatedAbility.ConsumeResources
function ActivatedAbility:ConsumeResources(casterToken, options)
    --Note who can pay before anyone does, so later squad counts in this cast
    --(like the squad maneuver roll) still include them. Some casts pay with
    --their own options table, so the running cast keeps a copy too.
    if casterToken ~= nil and casterToken.valid and options.squadJoiners == nil
        and self:UsesSquadCoordination(casterToken) then
        local castInfo = self:RunningSquadCast(casterToken)
        local joiners = castInfo ~= nil and castInfo.options.squadJoiners or nil
        if joiners == nil then
            local squad = casterToken.properties:try_get("_tmp_minionSquad")
            joiners = {}
            for _,tok in ipairs(squad and squad.tokens or {}) do
                if tok ~= nil and tok.valid and tok.properties ~= nil
                    and self:SquadMemberCanPay(casterToken, tok, options) then
                    joiners[tok.charid] = true
                end
            end
        end
        options.squadJoiners = joiners
        if castInfo ~= nil and castInfo.options.squadJoiners == nil then
            castInfo.options.squadJoiners = joiners
        end
    end

    g_consumeResources_base(self, casterToken, options)

    if casterToken == nil or not casterToken.valid then
        return
    end

    if self:UsesIndividualManeuver(casterToken) then
        --An individual maneuver expends the caster's action AND maneuver
        local actionId = CharacterResource.actionResourceId
        local needAction = (casterToken.properties:GetResourceUsage(actionId, "turn") or 0) < 1
        casterToken:ModifyProperties{
            description = "Individual Maneuver",
            undoable = false,
            combine = true,
            execute = function()
                if needAction then
                    casterToken.properties:ConsumeResource(actionId, "turn", 1, self.name)
                end
                casterToken.properties:MarkIndividualManeuverUsed()
            end,
        }
        return
    end

    if not self:UsesSquadCoordination(casterToken) then
        return
    end

    --The squad spends its action together, even when some members cannot attack.
    --Only pay the action component here; attacking members already paid above.
    --This runs before the roll, so critical-hit actions remain available afterward.
    local squad = casterToken.properties:try_get("_tmp_minionSquad")
    local participants = {[casterToken.charid] = true}
    for _,pair in ipairs((options.symbols or {}).targetPairs or {}) do
        participants[pair.a] = true
    end
    for _,tok in ipairs(squad and squad.tokens or {}) do
        if tok ~= nil and tok.valid and not tok.properties:IsDead()
            and tok.properties:IsActiveInSquad() and not participants[tok.charid]
            and ActivatedAbility.SquadMemberParticipates(casterToken, tok) then
            local cost = options.costOverride or self:GetCost(tok)
            for _,entry in ipairs(cost.details) do
                for _,payment in ipairs(entry.paymentOptions) do
                    if payment.resourceid == CharacterResource.actionResourceId
                        and (tok.properties:GetResourceUsage(payment.resourceid, "turn") or 0) < 1 then
                        tok:ModifyProperties{
                            description = "Squad Expends Action",
                            execute = function()
                                tok.properties:ConsumeResource(payment.resourceid, "turn", payment.quantity or 1, self.name)
                            end,
                        }
                    end
                end
            end
        end
    end

    if not casterToken.properties:HasManeuverOrActionRule() then
        return
    end

    --Any squad-coordinated ability expends both action
    --and maneuver for every active squad member.

    local squad = casterToken.properties:try_get("_tmp_minionSquad")
    if squad == nil or squad.tokens == nil then
        return
    end

    local actionId = CharacterResource.actionResourceId
    local maneuverId = CharacterResource.maneuverResourceId

    for _,tok in ipairs(squad.tokens) do
        if tok ~= nil and tok.valid
            and (not tok.properties:IsDead())
            and tok.properties:IsActiveInSquad()
            and ActivatedAbility.SquadMemberParticipates(casterToken, tok) then

            local consumeAction = (tok.properties:GetResourceUsage(actionId, "turn") or 0) < 1
            local consumeManeuver = (tok.properties:GetResourceUsage(maneuverId, "turn") or 0) < 1

            if consumeAction or consumeManeuver then
                tok:ModifyProperties{
                    description = "Squad Expends Both Resources",
                    undoable = false,
                    combine = true,
                    execute = function()
                        if consumeAction then
                            tok.properties:ConsumeResource(actionId, "turn", 1, self.name)
                        end
                        if consumeManeuver then
                            tok.properties:ConsumeResource(maneuverId, "turn", 1, self.name)
                        end
                    end,
                }
            end
        end
    end
end

function ActivatedAbility:CanTargetAdditionalTimes(casterToken, symbols, targets, targetToken)
    if self.repeatTargets then
        return true
    end

    --A creature with extra free strikes (Sprite Dandeknight) can pick the same
    --creature once per free strike. The picks combine into one hit when cast.
    local freeStrikeCount = 1
    if self.categorization == "Basic Attack" and casterToken ~= nil and casterToken.properties ~= nil then
        freeStrikeCount = casterToken.properties:FreeStrikeCount()
    end

    local currentTimes = 0
    for _, target in ipairs(targets) do
        if target == targetToken.id then
            currentTimes = currentTimes + 1
        end
    end

    if self:UsesSquadStrike(casterToken) then
        local stackLimit = ActivatedAbility.SquadStackLimit(casterToken, freeStrikeCount)
        return stackLimit == nil or currentTimes < stackLimit
    end

    return freeStrikeCount > 1 and currentTimes < freeStrikeCount
end

--- The most strikes a squad may stack on one creature: three, or three per free
--- strike for minions that make extra free strikes (six for two). Returns nil for
--- squads with the "Ignore Minion Target Limit" attribute (summoner minions),
--- where any number of minions may hit the same creature.
--- @param casterToken CharacterToken a minion in the squad
--- @param strikeCount integer strikes each minion makes with this ability
--- @return integer|nil
function ActivatedAbility.SquadStackLimit(casterToken, strikeCount)
    if casterToken.properties:CalculateNamedCustomAttribute("Ignore Minion Target Limit") > 0 then
        return nil
    end
    return 3 * strikeCount
end

--A minion squad's critical hit gives every participating minion another main
--action, not only the minion whose token made the power roll. The Critical Hit
--global rule mod is a rollpower trigger whose action replenish applies to the
--caster; when that roll came from a squad strike, MCDMAbilityRollBehavior stamps
--the participants' ids on the trigger info, which becomes the triggered cast's
--symbols. Widen the replenish to those minions. Spent nonparticipants stay spent.
local g_replenishCast_base = ActivatedAbilityReplenishBehavior.Cast
function ActivatedAbilityReplenishBehavior:Cast(ability, casterToken, targets, options)
    local participantIds = options ~= nil and options.symbols ~= nil
        and options.symbols.squadparticipantids or nil
    if type(participantIds) == "table" and self.applyto == "caster"
        and self:try_get("resourceid") == CharacterResource.actionResourceId
        and casterToken ~= nil and casterToken.valid then
        local present = {}
        for _,target in ipairs(targets) do
            if target.token ~= nil then
                present[target.token.charid] = true
            end
        end
        local widened = table.shallow_copy(targets)
        for _,charid in ipairs(participantIds) do
            if not present[charid] then
                local tok = dmhub.GetCharacterById(charid)
                if tok ~= nil and tok.valid and tok.properties ~= nil
                    and tok.properties.minion and not tok.properties:IsDead() then
                    present[charid] = true
                    widened[#widened+1] = {token = tok}
                end
            end
        end
        targets = widened
    end
    local unspent = ActivatedAbility.UnspentCriticalHitRecipients(self, ability, targets)
    local result = g_replenishCast_base(self, ability, casterToken, targets, options)
    for _,tok in ipairs(unspent) do
        tok:ModifyProperties{
            description = "Critical Hit: extra main action",
            execute = function()
                ActivatedAbility.GrantExtraTurnAction(tok.properties, CharacterResource.actionResourceId, ability.name)
            end,
        }
    end
    ActivatedAbility.GrantImmediateActionForCriticalHit(self, ability, casterToken)
    return result
end

--A critical hit on a creature's own turn refills its main action. When that
--main action is still unspent (a granted free strike that crits before it acts),
--a refill gives nothing, so the creature's usage goes below 0 instead: -1 means
--two main actions left this turn. The usage is stamped with this turn, so the
--next turn starts from 0 again. Off turn, GrantImmediateActionForCriticalHit
--gives the action instead.

--- The Critical Hit! refill's recipients on their own turn whose main action is
--- unspent (usage 0, or already below 0 from an earlier critical hit). Read
--- before the refill runs, since afterwards a refilled action looks the same.
--- @param behavior ActivatedAbilityReplenishBehavior
--- @param ability ActivatedAbility
--- @param targets table[] the replenish's targets ({token = CharacterToken})
--- @return CharacterToken[]
function ActivatedAbility.UnspentCriticalHitRecipients(behavior, ability, targets)
    local result = {}
    if behavior.applyto ~= "caster" or behavior:try_get("resourceid") ~= CharacterResource.actionResourceId
        or behavior:try_get("chatonly", false) then
        return result
    end
    if ability == nil or ability:try_get("guid") ~= ActivatedAbility.criticalHitTriggerGuid then
        return result
    end
    local info = dmhub.GetTable(CharacterResource.tableName)[CharacterResource.actionResourceId]
    if info == nil then
        return result
    end
    for _,target in ipairs(targets) do
        local tok = target.token
        if tok ~= nil and tok.valid and tok.properties ~= nil and not tok.properties:IsDead()
            and tok.properties:IsOurTurn()
            and (tok.properties:GetResourceUsage(CharacterResource.actionResourceId, info.usageLimit) or 0) <= 0 then
            result[#result+1] = tok
        end
    end
    return result
end

--- Gives the creature one more use of a per-turn resource than it holds, by
--- lowering its usage below 0 for the current refresh period. Must run inside
--- ModifyProperties. Used for the Critical Hit! extra main action.
--- @param props creature
--- @param resourceid string
--- @param note string|nil shown in the resource's history
function ActivatedAbility.GrantExtraTurnAction(props, resourceid, note)
    local info = dmhub.GetTable(CharacterResource.tableName)[resourceid]
    if info == nil then
        return
    end
    local refreshType = info.usageLimit
    local resources = props:get_or_add("resources", {})
    local entry = resources[resourceid]
    if entry == nil then
        entry = CharacterResource.new{refreshid = "", used = 0}
        resources[resourceid] = entry
    end
    if not props:IsResourceUsageCurrent(refreshType, entry.refreshid) then
        entry.refreshid = props:GetResourceRefreshId(refreshType)
        entry.used = 0
    end
    entry.used = entry.used - 1

    local anim = props:GetOrAddAnimation{
        animType = "refreshResource",
        resources = {},
    }
    anim.resources[resourceid] = (anim.resources[resourceid] or 0) + 1

    local total = props:GetResources()[resourceid] or 0
    props:GetStatHistory(resourceid):Append{
        set = string.format("%d/%d", total - entry.used, total),
        note = note or "Critical Hit!",
        refreshid = entry.refreshid,
    }
end

local function GetTargetsWithTokens(targets)
    local result = {}
    for _, target in ipairs(targets) do
        if target.token ~= nil then
            result[#result + 1] = target
        end
    end

    return result
end

--Immediate actions: "take a main action now, even if it isn't your turn".
--
--A critical hit gives the creature an additional main action it may use right
--away, even off its own turn. The Critical Hit global rule refills the main
--action resource (the replenish above), which is all it takes on the
--creature's own turn. Off turn that refill means nothing: the "turn" refresh
--id belongs to whoever is acting, and under strict:resources the action bar
--refuses turn-bound abilities off turn. So an off-turn critical hit also
--records an immediate action grant on the creature:
--  * creature.immediateActionGrants[resourceid] = ImmediateActionGrant.
--  * A grant is live only during the turn it was given in (q:GetTurnId()), so
--    it lapses by itself when that turn ends.
--  * While one is live, the action bar treats abilities paying that resource
--    as usable off turn, and shows a prompt (choose an action / decline).
--  * The first cast off turn that would pay that resource uses the grant: it
--    is marked inUse (so it can't be used twice), the cast does not pay the
--    resource (the grant is the action, so a critical hit on it can grant
--    another), and the grant is removed when the cast finishes, or put back if
--    the cast is cancelled before paying.
--  * The Monster AI waits for a hero's pending grant after its own cast, as it
--    does for a hero's running cast (MonsterAI.WaitForHeroCasts).
--Minions never get one: a squad acts together on its own turn.
--Anything else that grants "take a main action (or maneuver) now" can call
--creature:GrantImmediateAction inside a ModifyProperties.

--- @class ImmediateActionGrant
--- @field id string
--- @field resourceid string
--- @field turnid string the InitiativeQueue:GetTurnId() it was granted in
--- @field source string what granted it, for the prompt ("Critical Hit!")
--- @field inUse boolean a cast is using it right now

--The Critical Hit! global rule's triggered ability (globalrulemods/critical-hit.yaml).
ActivatedAbility.criticalHitTriggerGuid = "2f3eafd8-bb90-4714-9f14-d2f2cd1e9fb9"

--- The creature's live grant for this resource, or nil.
--- @param resourceid string
--- @param includeInUse? boolean also return a grant a cast is using right now
--- @return ImmediateActionGrant|nil
function creature:GetImmediateActionGrant(resourceid, includeInUse)
    local grants = self:try_get("immediateActionGrants")
    if grants == nil or resourceid == nil then
        return nil
    end
    local grant = grants[resourceid]
    if grant == nil or (grant.inUse and not includeInUse) then
        return nil
    end
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden or grant.turnid == nil or q:GetTurnId() ~= grant.turnid then
        return nil
    end
    return grant
end

--- Every live grant the creature has.
--- @param includeInUse? boolean
--- @return ImmediateActionGrant[]
function creature:GetImmediateActionGrants(includeInUse)
    local result = {}
    for resourceid,_ in pairs(self:try_get("immediateActionGrants") or {}) do
        local grant = self:GetImmediateActionGrant(resourceid, includeInUse)
        if grant ~= nil then
            result[#result+1] = grant
        end
    end
    table.sort(result, function(a, b) return a.resourceid < b.resourceid end)
    return result
end

--- Lets the creature take an action paying this resource right now, even off
--- its turn, until the current turn ends. Call inside ModifyProperties.
--- @param resourceid string e.g. CharacterResource.actionResourceId
--- @param source string shown on the prompt
--- @return boolean granted false outside of combat
function creature:GrantImmediateAction(resourceid, source)
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden then
        return false
    end
    local turnid = q:GetTurnId()
    if turnid == nil then
        return false
    end
    --drop grants from earlier turns while we are here.
    local grants = {}
    for key,grant in pairs(self:try_get("immediateActionGrants") or {}) do
        if grant.turnid == turnid then
            grants[key] = grant
        end
    end
    grants[resourceid] = {
        id = dmhub.GenerateGuid(),
        resourceid = resourceid,
        turnid = turnid,
        source = source or "",
        inUse = false,
    }
    self.immediateActionGrants = grants
    return true
end

--- Removes the grant for this resource. Call inside ModifyProperties.
--- @param resourceid string
--- @param grantid? string only if it is still this grant
function creature:ClearImmediateActionGrant(resourceid, grantid)
    local grants = self:try_get("immediateActionGrants")
    if grants == nil or grants[resourceid] == nil then
        return
    end
    if grantid ~= nil and grants[resourceid].id ~= grantid then
        return
    end
    grants[resourceid] = nil
    if next(grants) == nil then
        self.immediateActionGrants = nil
    end
end

--- True while any creature holds a live grant, being used or not.
--- @return boolean
function ActivatedAbility.AnyImmediateActionPending()
    for _,token in ipairs(dmhub.allTokens) do
        if token.valid and token.properties ~= nil and token.properties:try_get("immediateActionGrants") ~= nil
            and #token.properties:GetImmediateActionGrants(true) > 0 then
            return true
        end
    end
    return false
end

--A crit that kills the last creature of the turn's entry must not end the turn
--(and the grant with it) before the hero takes the action (EQ8KSCYK).
ActivatedAbilityRemoveCreatureBehavior.HoldTurnEnd = ActivatedAbility.AnyImmediateActionPending

--- Declines a live grant (the prompt's Decline button).
--- @param token CharacterToken
--- @param resourceid string
function ActivatedAbility.DeclineImmediateAction(token, resourceid)
    if token == nil or not token.valid or token.properties == nil then
        return
    end
    token:ModifyProperties{
        description = "Decline Immediate Action",
        undoable = false,
        execute = function()
            token.properties:ClearImmediateActionGrant(resourceid)
        end,
    }
end

--- Called after every replenish behavior: gives the off-turn grant when this
--- is the Critical Hit! rule refilling the caster's main action.
--- @param behavior ActivatedAbilityReplenishBehavior
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
function ActivatedAbility.GrantImmediateActionForCriticalHit(behavior, ability, casterToken)
    if behavior.applyto ~= "caster" or behavior:try_get("resourceid") ~= CharacterResource.actionResourceId then
        return
    end
    if ability == nil or ability:try_get("guid") ~= ActivatedAbility.criticalHitTriggerGuid then
        return
    end
    if casterToken == nil or not casterToken.valid or casterToken.properties == nil then
        return
    end
    local props = casterToken.properties
    local q = dmhub.initiativeQueue
    if q == nil or q.hidden or props.minion or props:IsDead() or props:IsOurTurn() then
        return
    end
    casterToken:ModifyProperties{
        description = "Critical Hit: take a main action now",
        undoable = false,
        execute = function()
            casterToken.properties:GrantImmediateAction(CharacterResource.actionResourceId, "Critical Hit!")
        end,
    }
end

--Does paying this cost spend the resource?
local function CostPaysResource(cost, resourceid)
    for _,entry in ipairs(cost.details or {}) do
        for _,payment in ipairs(entry.paymentOptions or {}) do
            if payment.resourceid == resourceid then
                return true
            end
        end
    end
    return false
end

--A cast off turn that would pay a granted resource uses the grant instead.
--Positive priority: Turn Rewind's checkpoint (priority 0) runs first.
ActivatedAbility.RegisterCastStartHandler(function(ability, casterToken, options)
    if options == nil or casterToken == nil or not casterToken.valid or casterToken.properties == nil then
        return
    end
    local props = casterToken.properties
    if props:try_get("immediateActionGrants") == nil or ability.typeName == "TriggeredAbility" or props:IsOurTurn() then
        return
    end
    local grants = props:GetImmediateActionGrants()
    if #grants == 0 then
        return
    end
    local cost = options.costOverride or ability:GetCost(casterToken)
    for _,grant in ipairs(grants) do
        local resourceid = grant.resourceid
        if CostPaysResource(cost, resourceid) then
            local grantid = grant.id
            casterToken:ModifyProperties{
                description = "Use Immediate Action",
                undoable = false,
                execute = function()
                    local live = casterToken.properties:GetImmediateActionGrant(resourceid)
                    if live ~= nil and live.id == grantid then
                        live.inUse = true
                    end
                end,
            }

            --the grant is the action: the cast does not pay for it.
            local details = {}
            for _,entry in ipairs(cost.details or {}) do
                if not CostPaysResource({details = {entry}}, resourceid) then
                    details[#details+1] = entry
                end
            end
            local override = table.shallow_copy(cost)
            override.details = details
            options.costOverride = override

            options.OnFinishCastHandlers = options.OnFinishCastHandlers or {}
            options.OnFinishCastHandlers[#options.OnFinishCastHandlers+1] = function(_finishAbility, _finishCaster, finishOptions)
                if not casterToken.valid or casterToken.properties == nil then
                    return
                end
                casterToken:ModifyProperties{
                    description = "Used Immediate Action",
                    undoable = false,
                    execute = function()
                        local live = casterToken.properties:GetImmediateActionGrant(resourceid, true)
                        if live == nil or live.id ~= grantid then
                            return
                        end
                        if finishOptions ~= nil and finishOptions.abort and not finishOptions.alreadyPaid then
                            live.inUse = false
                        else
                            casterToken.properties:ClearImmediateActionGrant(resourceid, grantid)
                        end
                    end,
                }
            end
            return
        end
    end
end, 10)

-- Build a minion-to-target adjacency table. adjacency[minionIdx] is a list of
-- target indices that minion can reach (range overlap + line of effect).
local function BuildSquadAdjacency(squadTokens, squadTargetsPerToken, targets, targetLocsOccupying, ability)
    local adjacency = {}
    for i, tok in ipairs(squadTokens) do
        adjacency[i] = {}
        for j, target in ipairs(targets) do
            local canReach = false
            for key, _ in pairs(targetLocsOccupying[j]) do
                if squadTargetsPerToken[i][key] then
                    canReach = true
                    break
                end
            end
            if canReach and RuleUtils.HasLineOfEffect(tok, target.token, ability) then
                adjacency[i][#adjacency[i] + 1] = j
            end
        end
    end
    return adjacency
end

-- Augmenting-path bipartite matching with per-minion capacity. Finds a
-- maximum matching of target slots to minions where each minion may claim
-- up to capacityPerMinion slots. Runs in O(n^2 * m * capacity) time.
-- Minions are processed in order so earlier indices (the caster) get priority.
-- committedTargets is an optional table of targetIdx -> minionIdx for
-- assignments that should be preserved. Commitments lock the specific
-- (target, minion) pairing -- a minion can still gain or lose its OTHER
-- (uncommitted) slots during augmentation.
-- capacityPerMinion defaults to 1 for backwards compatibility.
-- Returns matchOfTarget[targetIdx] = minionIdx for each matched target.
local function BipartiteMatch(adjacency, nMinions, nTargets, committedTargets, capacityPerMinion)
    capacityPerMinion = capacityPerMinion or 1
    local matchOfTarget = {} -- matchOfTarget[targetIdx] = minionIdx or nil
    local assignmentCount = {} -- assignmentCount[minionIdx] = number of slots held
    local committedTargetSet = {} -- set of target indices whose pairing must not be displaced

    -- Seed with committed assignments.
    if committedTargets ~= nil then
        for targetIdx, minionIdx in pairs(committedTargets) do
            matchOfTarget[targetIdx] = minionIdx
            assignmentCount[minionIdx] = (assignmentCount[minionIdx] or 0) + 1
            committedTargetSet[targetIdx] = true
        end
    end

    local function augment(minionIdx, visited)
        for _, targetIdx in ipairs(adjacency[minionIdx]) do
            if not visited[targetIdx] then
                visited[targetIdx] = true
                local holder = matchOfTarget[targetIdx]
                if holder == nil then
                    matchOfTarget[targetIdx] = minionIdx
                    assignmentCount[minionIdx] = (assignmentCount[minionIdx] or 0) + 1
                    return true
                elseif holder ~= minionIdx and (not committedTargetSet[targetIdx])
                    and augment(holder, visited) then
                    -- holder gained a new slot via the recursive augment; now
                    -- release this slot to minionIdx so holder's net count is
                    -- unchanged.
                    assignmentCount[holder] = assignmentCount[holder] - 1
                    matchOfTarget[targetIdx] = minionIdx
                    assignmentCount[minionIdx] = (assignmentCount[minionIdx] or 0) + 1
                    return true
                end
            end
        end
        return false
    end

    -- Fill each minion up to its capacity.
    for minionIdx = 1, nMinions do
        while (assignmentCount[minionIdx] or 0) < capacityPerMinion do
            if not augment(minionIdx, {}) then break end
        end
    end

    return matchOfTarget
end

-- Previous targeting result, used to stabilize assignments when new targets
-- are added so that existing minion-to-target pairings are preserved.
local g_prevTargetingRays = nil

-- Explicit player locks: minion->target hard commitments set by the action
-- bar (click a squad minion, then a target). Entries are {a = minionTokenId,
-- b = targetTokenId}, oldest first, so the FIRST minion locked onto a
-- creature claims its first slot and becomes its main attacker (see
-- ActivatedAbilityCast:MainAttackerForTarget) -- the one that makes the
-- power roll and receives caster-side effects. Later locks on the same
-- creature gang up as extra attackers. One lock per minion; re-locking a
-- minion moves its entry to the end (its new choice is the newest).
-- Cleared by the action bar at targeting start and cancel.
--- @type {a: string, b: string}[]
local g_squadLocks = {}

-- Lock minionToken to attack targetToken, replacing any prior lock for that
-- minion. Returns the number of locks now aimed at targetToken so the UI can
-- make sure the target has a slot per lock.
function ActivatedAbility.LockSquadTargetingPair(minionToken, targetToken)
    local newLocks = {}
    for _, lock in ipairs(g_squadLocks) do
        if lock.a ~= minionToken.id then
            newLocks[#newLocks + 1] = lock
        end
    end
    newLocks[#newLocks + 1] = { a = minionToken.id, b = targetToken.id }
    g_squadLocks = newLocks

    local count = 0
    for _, lock in ipairs(g_squadLocks) do
        if lock.b == targetToken.id then
            count = count + 1
        end
    end
    return count
end

-- Clear all squad targeting state: explicit locks AND the soft previous-result
-- commitments, so a new cast starts from a clean auto-assignment.
function ActivatedAbility.ClearSquadTargetingState()
    g_squadLocks = {}
    g_prevTargetingRays = nil
end

-- Captured here (before the GetNumTargets wrapper below) so squad coordination
-- can read the per-minion (un-multiplied) target count.
local g_baseNumTargetsFunction = ActivatedAbility.GetNumTargets

---@param casterToken CharacterToken The token that is casting the ability.
---@param range number The range of the ability.
---@param symbols table<string, any> The symbols for the ability.
---@param targets table<{target: CharacterToken}>[] The targets of the ability.
---@return {a: CharacterToken, b: CharacterToken, locked: boolean|nil}[]|nil The possible targeting combinations of minions to targets.
function ActivatedAbility:GetTargetingRays(casterToken, range, symbols, targets)
    if self:UsesSquadCoordination(casterToken) then
        -- Per-minion target count from the un-wrapped GetNumTargets, so we get
        -- the raw ability value rather than the squad-multiplied total.
        local perMinion = g_baseNumTargetsFunction(self, casterToken, symbols)
        if perMinion == nil or perMinion < 1 then perMinion = 1 end

        local locations = {}
        local squad = casterToken.properties._tmp_minionSquad
        local squadTokens = {}
        for _, tok in ipairs(squad.tokens) do
            if tok ~= nil and tok.valid and tok.properties:IsActiveInSquad()
                and self:SquadMemberJoins(casterToken, tok) then
                squadTokens[#squadTokens + 1] = tok
            end
        end

        --put the caster token at the front so they'll get priority.
        for i, tok in ipairs(squadTokens) do
            if tok.charid == casterToken.charid then
                table.remove(squadTokens, i)
                table.insert(squadTokens, 1, tok)
                break
            end
        end

        targets = GetTargetsWithTokens(targets)

        local targetLocsOccupying = {}
        for _, target in ipairs(targets) do
            local locs = {}
            for _, loc in ipairs(target.token.locsOccupying) do
                locs[loc.xyfloorOnly.str] = true
            end

            targetLocsOccupying[#targetLocsOccupying + 1] = locs
        end

        local possibleTargetsForEachToken = {}
        for _, tok in ipairs(squadTokens) do
            if tok ~= nil and tok.valid then
                local shape = dmhub.CalculateShape {
                    shape = "radiusfromcreature",
                    token = tok,
                    radius = range,
                }

                local locs = {}
                for _, loc in ipairs(shape.locations) do
                    locs[loc.xyfloorOnly.str] = true
                end

                possibleTargetsForEachToken[#possibleTargetsForEachToken + 1] = locs
            else
                possibleTargetsForEachToken[#possibleTargetsForEachToken + 1] = {}
            end
        end

        local adjacency = BuildSquadAdjacency(squadTokens, possibleTargetsForEachToken, targets, targetLocsOccupying, self)

        -- Build committed assignments. Player locks (g_squadLocks) are hard
        -- commitments: each claims its target creature's earliest free slot so
        -- the locked minion becomes that creature's MAIN attacker (the first
        -- targetPairs entry -- see MainAttackerForTarget). The previous result
        -- is then layered in as soft commitments to keep unlocked pairings
        -- stable across recomputes.
        local minionIdToIdx = {}
        for i, tok in ipairs(squadTokens) do
            minionIdToIdx[tok.id] = i
        end

        -- targetCharid -> ordered list of slot indices (gang-up = the same
        -- creature has several slots, one per attacker).
        local targetSlotsByCharid = {}
        for j, target in ipairs(targets) do
            local cid = target.token.charid
            targetSlotsByCharid[cid] = targetSlotsByCharid[cid] or {}
            targetSlotsByCharid[cid][#targetSlotsByCharid[cid] + 1] = j
        end

        local committedTargets = nil
        local commitsPerMinion = {}
        local usedSlots = {}

        local function minionReachesSlot(mIdx, j)
            for _, adjTarget in ipairs(adjacency[mIdx]) do
                if adjTarget == j then
                    return true
                end
            end
            return false
        end

        -- Commit a minion to the earliest free slot of the given creature.
        -- Soft (previous-result) commitments require the minion to be in
        -- reach; explicit player locks pass ignoreReach because the Codex
        -- informs rather than enforces -- the ray's out-of-range styling
        -- warns the player, but their chosen pairing sticks.
        -- Returns the slot index committed, or nil.
        local function commitMinionToTarget(mIdx, charid, ignoreReach)
            if mIdx == nil or (commitsPerMinion[mIdx] or 0) >= perMinion then
                return nil
            end
            local slots = targetSlotsByCharid[charid]
            if slots == nil then
                return nil
            end
            for _, j in ipairs(slots) do
                if (not usedSlots[j]) and (ignoreReach or minionReachesSlot(mIdx, j)) then
                    usedSlots[j] = true
                    commitsPerMinion[mIdx] = (commitsPerMinion[mIdx] or 0) + 1
                    committedTargets = committedTargets or {}
                    committedTargets[j] = mIdx
                    return j
                end
            end
            return nil
        end

        -- 1) Locks first, so they take each creature's earliest slots. Locks
        -- commit even when the minion is out of range (inform, not enforce).
        local lockCommitted = nil
        local lockedSlots = {}
        local lockedMinions = {}
        for _, lock in ipairs(g_squadLocks) do
            local mIdx = minionIdToIdx[lock.a]
            local j = commitMinionToTarget(mIdx, lock.b, true)
            if j ~= nil then
                lockCommitted = lockCommitted or {}
                lockCommitted[j] = mIdx
                lockedSlots[j] = true
                lockedMinions[mIdx] = true
            end
        end

        -- 2) Previous result keeps unlocked assignments stable. A locked
        -- minion's old soft assignments are dropped (its lock replaces them).
        if g_prevTargetingRays ~= nil then
            for _, prev in ipairs(g_prevTargetingRays) do
                local mIdx = minionIdToIdx[prev.a.id]
                if mIdx ~= nil and not lockedMinions[mIdx] then
                    commitMinionToTarget(mIdx, prev.b.charid)
                end
            end
        end

        -- Try with locked commitments first to keep assignments stable.
        local matchOfTarget = BipartiteMatch(adjacency, #squadTokens, #targets, committedTargets, perMinion)

        -- Count how many targets got a minion under the constrained match.
        local constrainedCount = 0
        for j = 1, #targets do
            if matchOfTarget[j] ~= nil then
                constrainedCount = constrainedCount + 1
            end
        end

        -- If commitments prevented a full match, relax the previous-result
        -- soft commitments for coverage, but keep the explicit player locks
        -- so they are never displaced. Keep the relaxed result only when it
        -- covers strictly more targets, so stable pairings survive.
        if constrainedCount < #targets then
            local unconstrained = BipartiteMatch(adjacency, #squadTokens, #targets, lockCommitted, perMinion)
            local unconstrainedCount = 0
            for j = 1, #targets do
                if unconstrained[j] ~= nil then
                    unconstrainedCount = unconstrainedCount + 1
                end
            end

            if unconstrainedCount > constrainedCount then
                matchOfTarget = unconstrained
            end
        end

        -- The player chose how many minions to commit per target via repeated clicks.
        -- Fill any unmatched target slots, allowing a minion to be picked again
        -- while it still has remaining capacity (assignments < perMinion).
        local minionAssignmentCount = {}
        for j = 1, #targets do
            if matchOfTarget[j] ~= nil then
                local m = matchOfTarget[j]
                minionAssignmentCount[m] = (minionAssignmentCount[m] or 0) + 1
            end
        end
        for j = 1, #targets do
            if matchOfTarget[j] == nil then
                for i = 1, #squadTokens do
                    local tok = squadTokens[i]
                    if (minionAssignmentCount[i] or 0) < perMinion
                        and tok ~= nil and tok.valid
                        and (not tok.properties:IsDead()) then
                        matchOfTarget[j] = i
                        minionAssignmentCount[i] = (minionAssignmentCount[i] or 0) + 1
                        break
                    end
                end
            end
        end

        -- Distance-optimization swap pass: for any two assigned slots
        -- where swapping the minions would reduce total distance, swap.
        local function squadDistance(minionIdx, targetIdx)
            local tok = squadTokens[minionIdx]
            local target = targets[targetIdx]
            if tok == nil or not tok.valid or target == nil or target.token == nil then
                return math.huge
            end
            return tok:Distance(target.token)
        end

        local improved = true
        local maxIterations = #targets * #squadTokens
        local iterations = 0
        while improved and iterations < maxIterations do
            improved = false
            iterations = iterations + 1
            -- (a) Slot-slot swap: re-order minions between assigned
            -- slots if doing so reduces total distance.
            for j1 = 1, #targets do
                for j2 = j1 + 1, #targets do
                    local m1 = matchOfTarget[j1]
                    local m2 = matchOfTarget[j2]
                    if m1 ~= nil and m2 ~= nil and m1 ~= m2
                        and not lockedSlots[j1] and not lockedSlots[j2] then
                        local currentCost = squadDistance(m1, j1) + squadDistance(m2, j2)
                        local swappedCost = squadDistance(m1, j2) + squadDistance(m2, j1)
                        if swappedCost < currentCost then
                            matchOfTarget[j1] = m2
                            matchOfTarget[j2] = m1
                            improved = true
                        end
                    end
                end
            end
            -- Pull in a minion that has spare capacity: for each slot, if a
            -- squad member with assignments < perMinion is closer to that
            -- slot's target than the assigned minion, swap them in.
            for j = 1, #targets do
                local current = matchOfTarget[j]
                if current ~= nil and not lockedSlots[j] then
                    local currentDist = squadDistance(current, j)
                    for i = 1, #squadTokens do
                        if i ~= current then
                            local iAssignmentCount = 0
                            for jj = 1, #targets do
                                if matchOfTarget[jj] == i then
                                    iAssignmentCount = iAssignmentCount + 1
                                end
                            end
                            if iAssignmentCount < perMinion then
                                local tok = squadTokens[i]
                                if tok ~= nil and tok.valid
                                    and (not tok.properties:IsDead()) then
                                    local d = squadDistance(i, j)
                                    if d < currentDist then
                                        matchOfTarget[j] = i
                                        currentDist = d
                                        improved = true
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        -- Build rays from whichever targets got matched. Targets without a
        -- match are omitted; callers fall back to drawing from the caster.
        -- Locked slots are tagged so the UI can label them; the field is
        -- derived state, rebuilt every call, and inert to all other readers.
        local result = {}
        for j = 1, #targets do
            if matchOfTarget[j] ~= nil then
                result[#result + 1] = { a = squadTokens[matchOfTarget[j]], b = targets[j].token, locked = lockedSlots[j] or nil }
            end
        end

        if #result > 0 then
            g_prevTargetingRays = result
            return result
        end

        g_prevTargetingRays = nil
    end

    return nil
end

--A creature with this modifier who aims a single-target ability at a creature
--carrying the named effect it applied, while at least minCount creatures carry
--that effect from it, targets every one of them instead. Added in PrepareTargets,
--so the extra targets need neither range nor line of effect.
CharacterModifier.RegisterType("expandsingletarget", "Expand Single Target")

CharacterModifier.TypeInfo.expandsingletarget = {
    init = function(modifier)
        modifier.effectName = ""
        modifier.minCount = 3
    end,

    createEditor = function(modifier, element)
        element.children = {
            gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Effect Name:",
                },
                gui.Input{
                    classes = {"formInput"},
                    text = modifier:try_get("effectName", ""),
                    change = function(input)
                        modifier.effectName = input.text
                    end,
                },
            },
            gui.Panel{
                classes = {"formPanel"},
                gui.Label{
                    classes = {"formLabel"},
                    text = "Minimum Carrying:",
                },
                gui.Input{
                    classes = {"formInput"},
                    text = tostring(modifier:try_get("minCount", 3)),
                    change = function(input)
                        modifier.minCount = tonumber(input.text) or 3
                        input.text = tostring(modifier.minCount)
                    end,
                },
            },
        }
    end,
}

--- Does token carry the named ongoing effect, applied by casterToken? Names match the way ConditionCaster matches them.
--- @param token CharacterToken
--- @param effectName string lowercased
--- @param casterToken CharacterToken
--- @return boolean
local function CarriesEffectFrom(token, effectName, casterToken)
    if token == nil or not token.valid or token.properties == nil then
        return false
    end

    local effectsTable = GetTableCached("characterOngoingEffects")
    for _, instance in ipairs(token.properties:ActiveOngoingEffects()) do
        local casterInfo = instance:try_get("casterInfo")
        if casterInfo ~= nil and casterInfo.tokenid == casterToken.charid then
            local effect = effectsTable[instance.ongoingEffectid]
            if effect ~= nil and string.lower(effect.name) == effectName then
                return true
            end
        end
    end
    return false
end

--- Applies the caster's Expand Single Target modifiers to a chosen target list.
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @param symbols table
--- @param targets table[]
--- @return table[]
local function ExpandSingleTarget(ability, casterToken, symbols, targets)
    if casterToken == nil or casterToken.properties == nil or ability.targetType ~= "target" or #targets ~= 1 then
        return targets
    end

    local sole = targets[1].token
    if sole == nil or not sole.valid or sole.properties == nil then
        return targets
    end

    for _, entry in ipairs(casterToken.properties:GetActiveModifiers()) do
        local modifier = entry.mod
        if modifier.behavior == "expandsingletarget" then
            local effectName = string.lower(modifier:try_get("effectName", ""))
            if effectName ~= "" and ability:GetNumTargets(casterToken, symbols) == 1
                    and CarriesEffectFrom(sole, effectName, casterToken) then
                local carriers = {}
                for _, token in ipairs(dmhub.allTokens) do
                    if CarriesEffectFrom(token, effectName, casterToken) then
                        carriers[#carriers + 1] = { loc = token.loc, token = token }
                    end
                end
                if #carriers >= (tonumber(modifier:try_get("minCount", 3)) or 3) then
                    return carriers
                end
            end
        end
    end

    return targets
end

function ActivatedAbility:PrepareTargets(casterToken, symbols, targets)
    if self:UsesSquadStrike(casterToken) then
        --minion squad signature abilities collapse multiple strikes against the
        --same target into a single target entry, tracking how many minions hit
        --it via 'numAttackers' (1 for a solo strike, N for N minions).
        local result = {}

        for _, target in ipairs(targets) do
            local found = false
            for _, existing in ipairs(result) do
                if target.token ~= nil and existing.token ~= nil and target.token.id == existing.token.id then
                    existing.numAttackers = (existing.numAttackers or 1) + 1
                    found = true
                    break
                end
            end

            if not found then
                target.numAttackers = target.numAttackers or 1
                result[#result + 1] = target
            end
        end

        return result
    end

    return ExpandSingleTarget(self, casterToken, symbols, targets)
end

local g_customTargetShapeFunction = ActivatedAbility.CustomTargetShape

function ActivatedAbility:CustomTargetShape(casterToken, range, symbols, targets)
    if (not mod.unloaded) and self:UsesSquadCoordination(casterToken) then
        local locations = {}
        local squad = casterToken.properties._tmp_minionSquad
        local squadTokens = {}
        for _, tok in ipairs(squad.tokens) do
            if tok ~= nil and tok.valid and tok.properties:IsActiveInSquad()
                and self:SquadMemberJoins(casterToken, tok) then
                squadTokens[#squadTokens + 1] = tok
            end
        end

        targets = GetTargetsWithTokens(targets)

        local targetLocsOccupying = {}
        for _, target in ipairs(targets) do
            local locs = {}
            for _, loc in ipairs(target.token.locsOccupying) do
                locs[loc.xyfloorOnly.str] = true
            end

            targetLocsOccupying[#targetLocsOccupying + 1] = locs
        end

        local possibleTargetsForEachToken = {}
        for _, tok in ipairs(squadTokens) do
            if tok ~= nil and tok.valid then
                local shape = dmhub.CalculateShape {
                    shape = "radiusfromcreature",
                    token = tok,
                    radius = range,
                }

                local locs = {}
                for _, loc in ipairs(shape.locations) do
                    locs[loc.xyfloorOnly.str] = true
                end

                possibleTargetsForEachToken[#possibleTargetsForEachToken + 1] = locs
            else
                possibleTargetsForEachToken[#possibleTargetsForEachToken + 1] = {}
            end
        end

        -- A squad member is "usable" if removing it from the squad doesn't
        -- shrink the maximum target coverage. This means the squad's inherent
        -- inability to reach some target doesn't disqualify members that
        -- weren't going to reach that target anyway.
        -- When no targets are selected yet, all members are usable.
        local usableSquadMembers = {}
        if #targets == 0 then
            usableSquadMembers = squadTokens
        else
            local adjacency = BuildSquadAdjacency(squadTokens, possibleTargetsForEachToken, targets, targetLocsOccupying, self)

            -- Baseline: how many targets can the full squad cover at most.
            local baselineMatch = BipartiteMatch(adjacency, #squadTokens, #targets)
            local baselineMatched = 0
            for j = 1, #targets do
                if baselineMatch[j] ~= nil then
                    baselineMatched = baselineMatched + 1
                end
            end

            for i, tok in ipairs(squadTokens) do
                -- Build adjacency with member i removed (shift indices).
                local reducedAdj = {}
                local ri = 0
                for k = 1, #squadTokens do
                    if k ~= i then
                        ri = ri + 1
                        reducedAdj[ri] = adjacency[k]
                    end
                end

                local matchOfTarget = BipartiteMatch(reducedAdj, #squadTokens - 1, #targets)

                local reducedMatched = 0
                for j = 1, #targets do
                    if matchOfTarget[j] ~= nil then
                        reducedMatched = reducedMatched + 1
                    end
                end

                if reducedMatched == baselineMatched then
                    usableSquadMembers[#usableSquadMembers + 1] = tok
                end
            end
        end

        for _, tok in ipairs(usableSquadMembers) do
            if tok ~= nil and tok.valid then
                local shape = dmhub.CalculateShape {
                    shape = "radiusfromcreature",
                    token = tok,
                    radius = range,
                }

                local locs = shape.locations
                for _, loc in ipairs(locs) do
                    locations[#locations + 1] = loc
                end
            end
        end

        return locations
    end

    return g_customTargetShapeFunction(self, casterToken, range, symbols)
end

local g_numTargetsFunction = ActivatedAbility.GetNumTargets

--GetNumTargets re-runs on every targeting recompute, so throttle its diagnostic
--below to one line per caster/squad/game update instead of flooding the log.
local g_lastNoSquadAttackerDiag = nil

--- Counts the squad members that join this cast: alive, not skipping their
--- turn, not broken off for an individual maneuver, able to pay, and, when an
--- invoke picked only some minions, one of those.
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @param squad SquadInfo
--- @return number
local function JoiningSquadMemberCount(ability, casterToken, squad)
    local count = 0
    local rejectInvalid, rejectDead, rejectSkipped, rejectInactive = 0, 0, 0, 0
    local rejectNotSelected, rejectSpent = 0, 0
    for _, tok in ipairs(squad.tokens) do
        if tok == nil or not tok.valid or tok.properties == nil then
            rejectInvalid = rejectInvalid + 1
        elseif tok.properties:IsDead() then
            rejectDead = rejectDead + 1
        elseif tok.properties:IsTurnSkipped(tok) then
            rejectSkipped = rejectSkipped + 1
        elseif not tok.properties:IsActiveInSquad() then
            rejectInactive = rejectInactive + 1
        elseif not ActivatedAbility.SquadMemberParticipates(casterToken, tok) then
            rejectNotSelected = rejectNotSelected + 1
        elseif not ability:SquadMemberCanPay(casterToken, tok) then
            rejectSpent = rejectSpent + 1
        else
            count = count + 1
        end
    end

    if count < 1 then
        --An empty squad here strikes as one minion while ConsumeResources still
        --charges all of them, which on screen looks like a normal solo strike.
        --Fall back to 1 so the cast works, but log what emptied the squad.
        local diagKey = string.format("%s/%s/%s", tostring(casterToken.charid),
            tostring(squad.name), tostring(dmhub.gameupdateid))
        if g_lastNoSquadAttackerDiag ~= diagKey then
            g_lastNoSquadAttackerDiag = diagKey
            print(string.format(
                "SQUADDIAG:: no squad attackers for %s ability=%s squad=%s tokens=%d invalid=%d dead=%d turnskipped=%d inactive=%d notselected=%d spent=%d; falling back to 1 attacker",
                tostring(casterToken.name or casterToken.charid),
                tostring(ability.name),
                tostring(squad.name),
                #squad.tokens, rejectInvalid, rejectDead, rejectSkipped, rejectInactive, rejectNotSelected, rejectSpent))
        end
        count = 1
    end

    return count
end

function ActivatedAbility:GetNumTargets(casterToken, symbols)
    local result = g_numTargetsFunction(self, casterToken, symbols) or 0

    if (not mod.unloaded) and casterToken ~= nil and result >= 1 and self:UsesSquadStrike(casterToken) then
        --minion signature abilities and free strikes can target one enemy per
        --squad member that joins, multiplied by the ability's own per-minion
        --target count.
        local squad = casterToken.properties._tmp_minionSquad
        if squad == nil then
            return result
        end
        if squad.tokens == nil then
            return ((squad.activeMinions or squad.liveMinions) or 1) * result
        end
        return JoiningSquadMemberCount(self, casterToken, squad) * result
    end

    return result
end

local g_moreTargetsFunction = ActivatedAbility.CanSelectMoreTargets

function ActivatedAbility:CanSelectMoreTargets(casterToken, targets, symbols)
    if not mod.unloaded then
        if self:UsesSquadStrike(casterToken) then

        end
    end

    return g_moreTargetsFunction(self, casterToken, targets, symbols)
end

--for contiguous square placement (e.g. "wall N" abilities), a "(4/20)" counter
--of squares placed so far, appended to the casting prompt. Empty string for
--other targeting types.
local function ContiguousPlacementCounter(ability, casterToken, targets, symbols)
    local targeting = ability:try_get("targeting", "direct")
    if targeting ~= "contiguous_wall" and targeting ~= "contiguous" then
        return ""
    end

    local numTargets = ability:GetNumTargets(casterToken, symbols or {})
    if type(numTargets) ~= "number" or numTargets < 2 or numTargets >= 99 then
        return ""
    end

    return string.format(" (%d/%d)", #targets, numTargets)
end

function ActivatedAbility:PromptText(casterToken, targets, symbols, synthesizedSpells)
    if self:try_get("promptOverride") ~= nil then
        local reboundHint = ""
        --A rebounding push bounces with whatever distance is left past the obstacle, so tell
        --the player where to point.
        if self:try_get("targeting", "direct") == "straightline" and casterToken ~= nil and casterToken.properties ~= nil
            and casterToken.properties:GetForcedPushOptions().rebound then
            reboundHint = ". Click a space behind the collision target to rebound."
        end
        return self.promptOverride .. reboundHint .. ContiguousPlacementCounter(self, casterToken, targets, symbols)
    end

    if synthesizedSpells ~= nil then
        if #synthesizedSpells == 0 then
            return "No valid abilities"
        else
            if self.meleeAndRanged then
                return "Choose Melee or Ranged"
            end
            return "Choose an ability"
        end
    end

    if self:try_get("attackOverride") ~= nil and self.attackOverride:try_get("ammoType") ~= nil then
        return ""
    end

    if self.targetType == 'all' then
        return ""
    end

    local counter = ContiguousPlacementCounter(self, casterToken, targets, symbols)
    if counter ~= "" then
        return "Choose Squares" .. counter
    end

    local numTargets = self:GetNumTargets(casterToken, symbols)
    if numTargets == 0 then
        return ""
    end

    --Square-targeted abilities that PLACE something (a summon) rather than move
    --a creature: "Choose Target 1/2" says nothing about what is being placed, so
    --name it -- "Choose where Goblin Runner 2 appears". GetPlacementName is nil
    --for every other ability, and for a summon whose creature the caster has yet
    --to pick, so the generic wording below still covers those.
    if self.targetType == "emptyspace" or self.targetType == "anyspace" then
        local placementName = self:GetPlacementName(casterToken, symbols)
        if placementName ~= nil then
            local index = #targets + 1
            if self.sequentialTargeting and symbols ~= nil and symbols.targetnumber ~= nil then
                index = symbols.targetnumber
            end

            if numTargets == 1 then
                return string.format("Choose where %s appears", placementName)
            end

            return string.format("Choose where %s %d appears", placementName, index)
        end
    end

    --Every target is already picked. Only a held invoke (e.g. waiting on a mode
    --choice) shows this state; "Choose Target 2/1" would ask for one too many.
    if (numTargets == 1 and #targets == 0) or #targets >= numTargets then
        return nil
    end

    if numTargets >= 99 then
        return "Choose Targets"
    end

    if self.sequentialTargeting and symbols.targetnumber ~= nil and symbols.targetcount ~= nil then
        return string.format("Choose Target %d/%d", symbols.targetnumber, symbols.targetcount)
    end

    return string.format("Choose Target %d/%d", #targets + 1, numTargets)
end

function ActivatedAbility:AffectedByCover(caster)
    if self.keywords["Ranged"] then
        return true
    end

    local behaviors = self:try_get("behaviors", {})
    for _, behavior in ipairs(behaviors) do
        if behavior:AffectedByCover(caster, self) then
            return true
        end
    end

    return false
end

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Maneuver",
    type = "boolean",
    desc = "True if this ability is a maneuver.",
    seealso = {},
    examples = {},
    calculate = function(c)
        return c:IsManeuver()
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Trigger",
    type = "boolean",
    desc = "True if this ability is a triggered action or a free triggered action.",
    seealso = {},
    examples = {},
    calculate = function(c)
        return c:IsTriggeredAction()
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "HeroicResourceCost",
    type = "number",
    desc = "The number of heroic resources this ability costs.",
    seealso = {},
    examples = {},
    calculate = function(c)
        if c.resourceCost ~= CharacterResource.heroicResourceId then
            return 0
        end

        return round(tonumber(c.resourceNumber) or 0)
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "MaliceCost",
    type = "number",
    desc = "The number of malice resources this ability costs.",
    seealso = {},
    examples = {},
    calculate = function(c)
        if c.resourceCost ~= CharacterResource.maliceResourceId then
            return 0
        end

        return tonumber(c.resourceNumber) or 0
    end,
}

--Burst size and line length are stored in range; cube size and line width in radius.
local g_areaTypeNames = { cube = "Cube", line = "Line", all = "Burst" }

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Area Type",
    type = "text",
    desc = "The shape of this ability's area: Cube, Line or Burst. Other for an area ability with a different shape. Empty if it is not an area ability.",
    seealso = {"Area Size", "Distance"},
    examples = {'Ability.Area Type is "Cube"'},
    calculate = function(c)
        local name = g_areaTypeNames[c.targetType]
        if name ~= nil then
            return name
        end
        if c.targetType == "map" or c:HasKeyword("Area") then
            return "Other"
        end
        return ""
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Area Size",
    type = "number",
    desc = "The size of this ability's area in squares: the cube size, the burst size or the line length. 0 for other shapes and for abilities that are not area abilities. Bonuses chosen while casting are not included.",
    seealso = {"Area Type", "Range"},
    examples = {"Ability.Area Size >= 3"},
    calculate = function(c)
        local caster = c:try_get("_tmp_boundCaster")
        if c.targetType == "cube" then
            return c:GetRadius(caster)
        elseif c.targetType == "line" or c.targetType == "all" then
            return c:GetRange(caster)
        end
        return 0
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Distance",
    type = "text",
    desc = "The ability's distance as shown on its card, such as \"Melee 1\", \"Ranged 10\" or \"3 cube within 10 squares\". Always in squares, whatever units the viewer has chosen.",
    seealso = {"Range", "Area Size"},
    examples = {'Ability.Distance is "Melee 1"'},
    calculate = function(c)
        --Use the game's own units so every player gets the same text.
        return c:DescribeRange(c:try_get("_tmp_boundCaster"), MeasurementSystem.NativeSystem())
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Heroic",
    type = "boolean",
    desc = "Is this ability a heroic ability?",
    seealso = {},
    examples = {},
    calculate = function(c)
        return c.categorization == "Heroic Ability" and c.resourceCost == CharacterResource.heroicResourceId
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Categorization",
    type = "text",
    desc = "The categorization of this ability.",
    seealso = {},
    examples = {},
    calculate = function(c)
        return c.categorization
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Keywords",
    type = "set",
    desc = "The keywords this ability has.",
    seealso = {},
    examples = {},
    calculate = function(c)
        local strings = {}

        for keyword, _ in pairs(c.keywords) do
            strings[#strings + 1] = keyword
        end

        return StringSet.new {
            strings = strings,
        }
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Stolen",
    type = "boolean",
    desc = "True if this ability was stolen from another creature.",
    seealso = {},
    examples = {"Ability.Stolen"},
    calculate = function(c)
        return c:has_key("stolenFrom") and c.stolenFrom ~= nil and c.stolenFrom ~= ""
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "Test",
    type = "boolean",
    desc = "True if this ability contains a power roll that is a test.",
    seealso = {},
    examples = {"Ability.Test"},
    calculate = function(c)
        if c:try_get("isTest", false) then
            return true
        end
        for _, behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" and behavior:try_get("isTest", false) then
                return true
            end
        end
        return false
    end,
}

GameSystem.RegisterGoblinScriptField {
    target = ActivatedAbility,
    name = "TestSkills",
    type = "set",
    desc = "The skills applied to any test power rolls in this ability.",
    seealso = {},
    examples = {"Ability.TestSkills has 'Intimidate'"},
    calculate = function(c)
        local strings = {}
        local seen = {}
        local function addSkill(skillid)
            if skillid ~= nil and skillid ~= "none" and not seen[skillid] then
                seen[skillid] = true
                local skill = dmhub.GetTable(Skill.tableName)[skillid]
                if skill ~= nil then
                    strings[#strings + 1] = skill.name
                end
            end
        end
        if c:try_get("isTest", false) then
            addSkill(c:try_get("skillid"))
        end
        for _, behavior in ipairs(c.behaviors) do
            if behavior.typeName == "ActivatedAbilityPowerRollBehavior" and behavior:try_get("isTest", false) then
                addSkill(behavior:try_get("skillid"))
            end
        end
        return StringSet.new {
            strings = strings,
        }
    end,
}

ActivatedAbility.meleeAndRanged = false

function ActivatedAbility:GetTypeIconForActionBar()
    if self:try_get("isMeleeVariation") then
        return "ui-icons/skills/melee-attack-icon.png"
    elseif self:try_get("isRangedVariation") then
        return "ui-icons/skills/ranged-attack-icon.png"
    end
    return nil
end

ActivatedAbility.disableSplitIntoMeleeAndRanged = false

--if this ability is both melee and ranged we create a temporary clone
--which has each variation and return it.
function ActivatedAbility:BifurcateIntoMeleeAndRanged(creature)
    if (not self:HasKeyword("Melee")) or (not self:HasKeyword("Ranged")) or self.disableSplitIntoMeleeAndRanged then
        return self
    end

    if self.meleeAndRanged then
        --already done.
        return self
    end

    local result = self:MakeTemporaryClone()

    local melee = DeepCopy(result)
    local ranged = DeepCopy(result)
    melee.keywords["Ranged"] = nil
    ranged.keywords["Melee"] = nil
    ranged.keywords["Charge"] = nil
    melee.range = self:try_get("meleeRange", 1)

    melee.isMeleeVariation = true
    melee.isRangedVariation = false
    ranged.isMeleeVariation = false
    ranged.isRangedVariation = true

    result.meleeAndRanged = true

    result.meleeVariation = melee
    result.rangedVariation = ranged

    return result
end

--we synthesize melee/ranged abilities into different abilities for each.
function ActivatedAbility:SynthesizeAbilities(creature)
    if #self.behaviors > 0 then
        local result = self.behaviors[1]:SynthesizeAbilities(self, creature)
        if result ~= nil then
            return result
        end
    end

    return nil
end

creature.preferRanged = false

function ActivatedAbility:GetVariations(token)
    if self.meleeAndRanged then
        return { self.meleeVariation, self.rangedVariation }
    end

    return nil
end

function ActivatedAbility:GetActiveVariation(token)
    if self.meleeAndRanged then
        if token.properties.preferRanged then
            return self.rangedVariation
        else
            return self.meleeVariation
        end
    end

    return self
end

function ActivatedAbility:SetActiveVariation(token, variation)
    if self.meleeAndRanged then
        token:ModifyProperties {
            description = "Change stance",
            execute = function()
                if variation == self.meleeVariation then
                    token.properties.preferRanged = false
                elseif variation == self.rangedVariation then
                    token.properties.preferRanged = true
                end
            end,
        }
    end
end

function ActivatedAbility:DisplayOrder()
    return self:try_get("villainAction", "") .. self.name
end

ActivatedAbility.rangeBonusFromReach = 0

function ActivatedAbility:GetRange(casterCreature, castingSymbols, selfRange)
    if selfRange == nil or selfRange == "" then
        selfRange = self.range
    end

    local result = nil
    if type(selfRange) == "string" and string.lower(selfRange) == "touch" then
        result = dmhub.unitsPerSquare
    elseif type(selfRange) == "number" then
        result = selfRange
    elseif type(selfRange) == "string" then
        local n = tonumber(selfRange)
        if n ~= nil then
            result = n
        end
    end

    if result == nil then
        local caster = casterCreature or self:try_get("_tmp_boundCaster")
        if caster == nil then
            if type(selfRange) == "string" then
                local _, _, range = string.find(selfRange, "^(%d+)")
                if range ~= nil then
                    result = tonumber(range)
                end
            end

            --this means we really couldn't work out the range.
            if result == nil then
                result = dmhub.unitsPerSquare
            end
        else
            castingSymbols = castingSymbols or {}
            local symbols = {
                ability = self,
                mode = castingSymbols.mode or 1,
                charges = castingSymbols.charges or 0,
                upcast = castingSymbols.upcast or 0,
                invoker = castingSymbols.invoker,
            }
            result = ExecuteGoblinScript(selfRange, caster:LookupSymbol(symbols))
        end
    end

    if result == nil then
        result = dmhub.unitsPerSquare
    end

    --we get a ranged bonus, but not if we're invoking from a different ability because this
    --e.g. applies the bonus to forced movement.
    if casterCreature ~= nil and self:HasKeyword("Ranged") and self:try_get("invoker") == nil then
        local bonusRange = casterCreature:BonusRange()
        if bonusRange ~= nil then
            result = result + bonusRange
        end
    else
        result = result + self.rangeBonusFromReach
    end

    if castingSymbols ~= nil and castingSymbols.abilityRangeBonus ~= nil then
        result = result + castingSymbols.abilityRangeBonus
    end

    return result
end

function ActivatedAbility:GetLineDistance(castingCreature, castingSymbols)
    local distance = self.lineDistance
    local result
    if tonumber(distance) ~= nil then
        result = tonumber(distance)
    else
        castingSymbols = castingSymbols or {}
        local symbols = {
            ability = self,
            mode = castingSymbols.mode or 1,
            charges = castingSymbols.charges or 0,
            upcast = castingSymbols.upcast or 0,
            invoker = castingSymbols.invoker,
        }

        if castingCreature == nil then
            local _, _, range = string.find(distance, "^(%d+)")
            result = tonumber(range) or 1
        else
            result = ExecuteGoblinScript(self.lineDistance, castingCreature:LookupSymbol(symbols))
        end
    end

    return result
end

local g_baseGetRadius = ActivatedAbility.GetRadius
function ActivatedAbility:GetRadius(casterCreature, castingSymbols)
    local result = g_baseGetRadius(self, casterCreature, castingSymbols)
    if castingSymbols ~= nil and castingSymbols.abilityRadiusBonus ~= nil then
        result = result + castingSymbols.abilityRadiusBonus
    end
    return result
end

ActivatedAbility.registeredProperties = {}

local g_registeredPropertyToIndex = {}

--activated abilities can have boolean 'properties' that can be registered and
--control how they behave.
--- @param args {id: string, name: string, description: string, text?: string} text is filled in from name.
function ActivatedAbility.RegisterProperty(args)
    local index = g_registeredPropertyToIndex[args.id] or #ActivatedAbility.registeredProperties + 1
    g_registeredPropertyToIndex[args.id] = index
    ActivatedAbility.registeredProperties[index] = args
    args.text = args.name

    GameSystem.RegisterGoblinScriptField {
        target = ActivatedAbility,
        name = args.name,
        type = "boolean",
        desc = args.description,
        examples = { "Ability has '" .. args.name .. "'" },
        calculate = function(c)
            --HasProperty, so a type can grant a property by default (MaliceAbility: Remain Hidden).
            if c.HasProperty ~= nil then
                return c:HasProperty(args.id)
            end
            local properties = c:try_get("properties")
            if properties == nil then
                return false
            end

            return properties[args.id] ~= nil
        end,
    }
end

function ActivatedAbility:HasProperty(id)
    return self:try_get("properties", {})[id] ~= nil
end

ActivatedAbility.RegisterProperty {
    id = "useasstrike",
    name = "Use as Free Strike",
    description = "If true, this ability can be used where a Free Strike can be used.",
}

ActivatedAbility.RegisterProperty {
    id = "useassignature",
    name = "Use as Signature Ability",
    description = "If true, this ability can be used where a Signature Ability can be used.",
}

ActivatedAbility.RegisterProperty {
    id = "remainhidden",
    name = "Remain Hidden",
    description = "If true, this ability will not cause hidden to be lost.",
}

ActivatedAbility.RegisterProperty {
    id = "searchforhidden",
    name = "Search for Hidden",
    description = "If true, this ability searches for hidden creatures rather than being an area effect, so it still reaches creatures that are Unaffected By Area (such as a polder in Shadowmeld). Modifiers can test it with Ability.SearchForHidden.",
}

ActivatedAbility.RegisterProperty {
    id = "forcemovefrominvoker",
    name = "All Force Move From Caster",
    description = "If true, push/pull/slide effects from this ability use the original caster as the source for size-difference calculations (Big Versus Little), rather than this ability's caster. Generally only used within Invoked Abilities",
}

--Line-of-effect gates on targeting: an effect denying the caster line of effect to a set of
--creatures, and an enemy in the way with its body or its aura. Each returns a reason, so
--the action bar greys the target out with a tooltip instead of hiding it.
local g_baseTargetPassesFilter = ActivatedAbility.TargetPassesFilter

--Which creatures the last area included. The action bar checks every creature in an area,
--so this works the answer out once per area, not once per creature. It is redone every
--frame, because creatures can move while the area stays where it is.
local g_includedInAreaCache = {}

--- The charids an ability already targets, for line-of-effect auras that only block
--- abilities leaving their owner out (the Doomthief's Doom Magnet). An area includes
--- every creature in it the ability can target; a pick-your-targets ability includes the
--- ones picked so far (the action bar puts them in symbols.targetsChosen).
--- Returns nil, skipping the work, unless an enemy of the caster has such an aura.
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @param symbols nil|table
--- @param floorIndex nil|number the floor line of effect is measured on (the area's, for an area)
--- @return nil|table<string, boolean>
local function IncludedTargetCharids(ability, casterToken, symbols, floorIndex)
    if symbols == nil or not RuleUtils.HostileLineOfEffectAura(casterToken, floorIndex) then
        return nil
    end

    local included = nil

    local targetArea = symbols.targetArea
    if targetArea ~= nil then
        local cache = g_includedInAreaCache
        local frame = dmhub.FrameCount()
        if cache.frame ~= frame or cache.area ~= targetArea or cache.ability ~= ability or cache.caster ~= casterToken then
            --Fill the cache entry before the loop, not after: for an ability with custom target
            --filters the base filter calls back into TargetPassesFilter and so into this
            --function for the same area, which would otherwise miss the cache and recurse
            --until the stack overflows. The nested call sees the set as filled so far.
            local charids = {}
            cache.frame, cache.area, cache.ability, cache.caster, cache.charids = frame, targetArea, ability, casterToken, charids
            for _, tok in pairs(dmhub.tokenInfo.TokensInShape(targetArea) or {}) do
                if tok.valid and tok.properties ~= nil and g_baseTargetPassesFilter(ability, casterToken, tok, symbols) then
                    charids[tok.charid] = true
                end
            end
        end
        included = cache.charids
    end

    local chosen = symbols.targetsChosen
    if type(chosen) == "table" and #chosen > 0 then
        local merged = table.shallow_copy(included or {})
        for _, charid in ipairs(chosen) do
            merged[charid] = true
        end
        included = merged
    end

    return included
end

function ActivatedAbility:TargetPassesFilter(casterToken, targetToken, symbols, filterOverride, rankReasons)
    local result, reason, warningKind = g_baseTargetPassesFilter(self, casterToken, targetToken, symbols, filterOverride, rankReasons)
    --When the reason will be shown, a Hidden target still gets the line-of-effect checks
    --below: "no line of effect" matters more than "hidden", so it is the reason the player sees.
    if not result and (warningKind ~= "hidden" or not rankReasons) then
        return result, reason, warningKind
    end

    if casterToken == nil or targetToken == nil or targetToken.isObject then
        return result, reason, warningKind
    end

    --Area abilities are exempt from the caster's own line-of-effect denial: they need line
    --of effect to where the area lands, not to each creature caught in it, which the base
    --filter already checks against the area's origin.
    local isAreaAbility = self:HasKeyword("Area") or self.targetType == "map"

    --"Unaffected By Area" (Shadowmeld): area abilities from anyone, allies included, skip this
    --creature. Area shapes missing the Area keyword count too. A Search for Hidden ability is
    --a search, not an area effect, so it still reaches the creature.
    if (isAreaAbility or self:IsTargetTypeAOE())
        and (not self:HasProperty("searchforhidden"))
        and targetToken.properties:CalculateNamedCustomAttribute("Unaffected By Area") > 0 then
        return false, "Unaffected by area abilities."
    end

    if not isAreaAbility then
        local denialReason = RuleUtils.LineOfEffectDenialReason(casterToken, targetToken)
        if denialReason ~= nil then
            return false, denialReason
        end
    end

    --An area ability's line of effect runs from wherever the area is centred, not from the
    --caster; this matches the line-of-sight check the base filter makes just above.
    local originLoc = nil
    local targetArea = (symbols ~= nil) and symbols.targetArea or nil
    if targetArea ~= nil then
        originLoc = targetArea.origin
    end

    local floorIndex = (originLoc ~= nil and originLoc.valid) and originLoc.floor or nil
    local blocker = RuleUtils.LineOfEffectBlocker(casterToken, targetToken, originLoc,
        IncludedTargetCharids(self, casterToken, symbols, floorIndex))
    if blocker == nil then
        return result, reason, warningKind
    end

    return false, string.format("%s blocks line of effect to this creature.", RuleUtils.LineOfEffectBlockerName(blocker))
end

--------------------------------------------------------------------------------
-- Finish targets later (Dual Wielder's Double Strike).
--
-- An ability flagged finishTargetsLater that is used on your turn, in combat,
-- against fewer targets than it allows does not lose the rest. The power roll
-- records its dice on the caster (creature.pendingFinishLater), and until that
-- turn ends GetActivatedAbilities adds a clone for the remaining targets: free
-- (actionNumber 0, so it sits in its own drawer but spends nothing), unable to
-- target the creatures already hit, and landing on the same dice. Each new
-- target's own edges and banes still apply to those dice.
--------------------------------------------------------------------------------

--- @class FinishLaterRecord
--- @field turnid string The turn (creature:GetTurnId) the first use happened on; the record is dead after it.
--- @field dice {numFaces: number, result: number}[] The die faces the first power roll landed on.
--- @field naturalRoll number The first roll's natural result, for display.
--- @field targetIds table<string, boolean> Charids the first use already hit.
--- @field remaining number How many targets are left.

--- Called by the power roll once it resolves. Records the dice when this was the
--- first use of a finishTargetsLater ability and targets are left over.
--- @param ability ActivatedAbility
--- @param casterToken CharacterToken
--- @param targets table[] The cast's targets ({token = CharacterToken}).
--- @param rollInfo table The completed roll (its rolls list carries the dice).
function ActivatedAbility.SaveTargetsForLater(ability, casterToken, targets, rollInfo)
    if (not ability:try_get("finishTargetsLater", false)) or ability:try_get("followUpOf") ~= nil then
        return
    end

    local caster = casterToken.properties
    if caster == nil or rollInfo == nil or not caster:IsOurTurn() then
        return
    end

    local turnid = caster:GetTurnId()
    if turnid == nil then
        return
    end

    local hit = {}
    local hitCount = 0
    for _,target in ipairs(targets or {}) do
        if target.token ~= nil and not hit[target.token.charid] then
            hit[target.token.charid] = true
            hitCount = hitCount + 1
        end
    end

    local remaining = ability:GetNumTargets(casterToken, {}) - hitCount
    if hitCount == 0 or remaining <= 0 then
        return
    end

    local dice = {}
    for _,roll in ipairs(rollInfo.rolls or {}) do
        if (not roll.dropped) and roll.numFaces ~= nil and roll.result ~= nil then
            dice[#dice+1] = { numFaces = roll.numFaces, result = roll.result }
        end
    end

    if #dice == 0 then
        return
    end

    casterToken:ModifyProperties{
        description = string.format("Save %s for later", ability.name),
        execute = function()
            local pending = caster:try_get("pendingFinishLater") or {}

            --records from earlier turns can never be used again.
            for guid,entry in pairs(pending) do
                if entry.turnid ~= turnid then
                    pending[guid] = nil
                end
            end

            pending[ability.guid] = {
                turnid = turnid,
                dice = dice,
                naturalRoll = rollInfo.naturalRoll or 0,
                targetIds = hit,
                remaining = remaining,
            }
            caster.pendingFinishLater = pending
        end,
    }
end

--- Called by the power roll when the follow-up clone resolves: the saved targets are used up.
--- @param ability ActivatedAbility The follow-up clone.
--- @param casterToken CharacterToken
function ActivatedAbility.ConsumeTargetsForLater(ability, casterToken)
    local sourceGuid = ability:try_get("followUpOf")
    local caster = casterToken.properties
    if sourceGuid == nil or caster == nil or caster:try_get("pendingFinishLater") == nil then
        return
    end

    casterToken:ModifyProperties{
        description = string.format("Finish %s", ability.name),
        execute = function()
            caster.pendingFinishLater[sourceGuid] = nil
        end,
    }
end

--- The free clone that finishes a saved ability.
--- @param ability ActivatedAbility The ability as the caster has it now (kit bonuses applied).
--- @param entry FinishLaterRecord
--- @return ActivatedAbility
function ActivatedAbility.MakeFinishLaterClone(ability, entry)
    local clone = DeepCopy(ability)
    clone._tmp_temporaryClone = true

    --its own guid, so the action bar flags it as a newly available ability.
    clone.guid = ability.guid .. "-finish"
    clone.followUpOf = ability.guid
    clone.followUpDice = DeepCopy(entry.dice)
    clone.excludedTargetTokenIds = DeepCopy(entry.targetIds)
    clone.numTargets = entry.remaining
    clone.actionNumber = 0
    clone.finishTargetsLater = false

    local hitCount = 0
    for _,_ in pairs(entry.targetIds) do
        hitCount = hitCount + 1
    end

    if hitCount == 1 and entry.remaining == 1 then
        clone.name = string.format("%s (Second Target)", ability.name)
    else
        clone.name = string.format("%s (Remaining Targets)", ability.name)
    end

    return clone
end

--- Appends the follow-up clones for this turn's saved abilities. Called at the
--- end of creature:GetActivatedAbilities, once kit and modifier changes are in.
--- @param result ActivatedAbility[]
function creature:AddFinishLaterAbilities(result)
    local pending = self:try_get("pendingFinishLater")
    if pending == nil or next(pending) == nil then
        return
    end

    local turnid = self:GetTurnId()
    if turnid == nil then
        return
    end

    for guid,entry in pairs(pending) do
        if entry.turnid == turnid then
            for _,ability in ipairs(result) do
                if ability.guid == guid and ability:try_get("followUpOf") == nil then
                    result[#result+1] = ActivatedAbility.MakeFinishLaterClone(ability, entry)
                    break
                end
            end
        end
    end
end
