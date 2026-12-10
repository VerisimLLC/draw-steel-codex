local mod = dmhub.GetModLoading()

--How long the "removal pending" skull state may persist before we assume the
--removal is never coming and hand the player back a live, clickable skull.
--Slightly longer than the 120s backstop in
--ActivatedAbilityRemoveCreatureBehavior:Cast, so in the normal case the token
--despawns (destroying this panel outright) long before the timeout matters.
--Without it, a removal that gets filtered out after the wait would strand the
--skull purple and unclickable forever.
local g_minionDeathPendingTimeout = 125

--True once this creature's death has been confirmed by clicking the skull but
--the Monster Death rule has not finished removing it yet.
local function MinionDeathPending(creatureProps)
    local confirmedAt = creatureProps:try_get("_tmp_minionDeathPending")
    return confirmedAt ~= nil and dmhub.Time() - confirmedAt < g_minionDeathPendingTimeout
end

--The creature that last damaged this minion, or nil. Also accepts an
--ability-symbols function stored in its place, as a safety net.
local function MinionLastAttacker(creatureProps)
    return Utils.ResolveGoblinScriptObject(creatureProps:try_get("_tmp_lastattacker"))
end

--Kill a minion whose death skull is showing: what clicking the skull does.
--Pass attacker to credit a specific creature (stamped onto the minion so kill
--triggers and the corpse match it); nil uses whoever last damaged the minion.
local function ConfirmMinionDeath(token, attacker)
    local props = token.properties
    if MinionDeathPending(props) then
        return false
    end

    props._tmp_minionDeathPending = dmhub.Time()

    if attacker ~= nil then
        props._tmp_lastattacker = attacker
    else
        attacker = MinionLastAttacker(props)
    end
    if attacker ~= nil then
        attacker:TriggerEvent("kill", {
            victim = props,
            hasattacker = true,
            attacker = attacker,
        })
    end

    props:TriggerEvent("creaturedeath", {hasattacker = attacker ~= nil,
            attacker = attacker,})
    props:MinionDeath()
    return true
end

--How many deaths the squad's damage owes (capped at its live minions), and how
--many of those are already confirmed and waiting on removal.
--- @return integer owed
--- @return integer pending
local function SquadDeathsOwed(squad)
    local healthSingle = squad.health_single or 0
    if healthSingle <= 0 then
        return 0, 0
    end

    local liveTokens = 0
    local pending = 0
    for _, tok in ipairs(squad.tokens or {}) do
        if tok.valid and not tok.properties.minionDead then
            liveTokens = liveTokens + 1
            if MinionDeathPending(tok.properties) then
                pending = pending + 1
            end
        end
    end
    return math.min(liveTokens, math.floor((squad.damage_taken or 0) / healthSingle)), pending
end

--Whether this minion should show a red death skull: its squad's damage owes a
--death it may take. Returns eligible, isDirectTarget, squadHasDirectTargets.
--Shared by the token HUD (which only runs for tokens this client can see) and
--the choose-deaths notice (which must also cover minions out of sight).
--ignoreTriggers counts a minion whose skull is hidden only by an offered trigger.
--- @param ignoreTriggers? boolean
--- @return boolean eligible
--- @return boolean isDirectTarget
--- @return boolean squadHasDirectTargets
local function MinionSkullState(token, ignoreTriggers)
    local props = token.properties
    if props == nil or not props.minion or not props:has_key("_tmp_minionSquad") then
        return false, false, false
    end
    local squad = props._tmp_minionSquad
    if squad.damage_time_pending or squad.damage_taken < squad.health_single then
        return false, false, false
    end

    --Traits like Group Appetite: minions never die to ordinary band
    --damage, and their real deaths (acid/fire pool-zeroing, ending
    --their turn at 0) are fully automated by triggers - never offer
    --the manual death-confirmation skull, it reads to players as a
    --death being owed.
    if (props:CalculateNamedCustomAttribute("Gated Minion Deaths") or 0) > 0 then
        return false, false, false
    end

    local deathOverflows = squad.damage_taken >= (squad.num_recently_damaged+1) * squad.health_single
    local isDirectTarget = props.minionDamageTime == squad.damage_time
    if not (isDirectTarget or deathOverflows) then
        return false, false, false
    end

    --suppress the skull while a death trigger is being offered so it does not cover the trigger icon.
    if not ignoreTriggers and props:GetAvailableTriggers(true) ~= nil then
        return false, false, false
    end

    --Clicking a skull doesn't remove the minion right away (its death trigger or
    --an open prompt can hold it), so the squad still counts that death as owed.
    --Once enough skulls are clicked to cover it, hide the rest; clicked ones stay.
    if not MinionDeathPending(props) then
        local owed, pending = SquadDeathsOwed(squad)
        if owed - pending <= 0 then
            return false, false, false
        end
    end

    return true, isDirectTarget, squad.num_recently_damaged > 0
end

--- True if the squad's damage owes this minion a death it may take: it shows the red death
--- skull, or would but for an offered trigger. Loyalty collars (ModifierLoyaltyCollar.lua) use it.
--- @param token CharacterToken
--- @return boolean
function TokenHud.MinionDeathOwed(token)
    return (MinionSkullState(token, true))
end

--Minions showing a clickable (not yet confirmed) death skull on this client:
--charid -> {token, panel}. Only used to give a skull its pending look at once
--when "Choose for me" kills its minion; the notice finds owed deaths itself.
local g_clickableSkulls = {}

--Group every minion owing an unconfirmed death by squad, including minions
--this client cannot see (fog of war) or whose skull is hidden while it is
--offered a trigger: neither shows a skull to click. Each entry: {squad,
--tokens, attacker, hidden, held}, where attacker is the creature that
--damaged the squad (nil if unknown), hidden counts tokens out of sight and
--held counts visible tokens whose skull a trigger hides (QNT42FK4).
local function OwedDeathSquads()
    local result = {}
    for _, token in ipairs(dmhub.GetTokens{haveProperties = true}) do
        local props = token.valid and token.properties or nil
        if props ~= nil and props.minion and not props.minionDead
            and not MinionDeathPending(props) and MinionSkullState(token, true) then
            local squad = props._tmp_minionSquad
            local group = result[squad]
            if group == nil then
                group = {squad = squad, tokens = {}, attacker = nil, hidden = 0, held = 0}
                result[squad] = group
            end
            group.tokens[#group.tokens+1] = token
            if not token.canSee then
                group.hidden = group.hidden + 1
            elseif props:GetAvailableTriggers(true) ~= nil then
                group.held = group.held + 1
            end
            local isDirect = props.minionDamageTime == squad.damage_time
            if group.attacker == nil or isDirect then
                group.attacker = MinionLastAttacker(props) or group.attacker
            end
        end
    end
    return result
end

--Seconds the Monster AI may wait on minion deaths alone before the client
--running it is offered "Choose for me" for its own kills.
local g_aiDeathWaitGrace = 3

--True if this client is the one that should choose the squad's deaths: the
--attacker's controller, or everyone when the attacker is unknown. AI attackers
--are skipped: the Monster AI picks their kills itself, unless it is stuck.
local function ShouldChooseSquadDeaths(attacker)
    if attacker == nil then
        return true
    end
    if attacker:IsAIControlled() then
        --Only when the Monster AI on this client is stuck waiting on deaths it
        --could not choose itself, e.g. minions held by a trigger.
        local monsterAI = rawget(_G, "MonsterAI")
        local since = monsterAI ~= nil and monsterAI.minionDeathWaitSince or nil
        return since ~= nil and dmhub.Time() - since >= g_aiDeathWaitGrace
    end
    local attackerToken = dmhub.LookupToken(attacker)
    if attackerToken == nil or not attackerToken.valid then
        return true
    end
    return TokenPromptControllerId(attackerToken) == nil
end

--"Choose for me": kill as many of the squad's skull minions as its damage owes,
--direct targets first, then nearest to the attacker (the Monster AI's order).
local function ChooseSquadDeaths(group)
    local squad = group.squad
    if squad.damage_time_pending then
        return
    end

    local owedTotal, pending = SquadDeathsOwed(squad)
    local owed = owedTotal - pending
    if owed <= 0 then
        return
    end

    local attackerToken = group.attacker ~= nil and dmhub.LookupToken(group.attacker) or nil
    local candidates = {}
    for _, tok in ipairs(group.tokens) do
        local distance = 999999
        if attackerToken ~= nil and attackerToken.valid then
            distance = attackerToken:Distance(tok)
        end
        candidates[#candidates+1] = {
            token = tok,
            direct = tok.properties.minionDamageTime == squad.damage_time,
            distance = distance,
        }
    end
    table.sort(candidates, function(a, b)
        if a.direct ~= b.direct then
            return a.direct
        end
        if a.distance ~= b.distance then
            return a.distance < b.distance
        end
        return a.token.charid < b.token.charid
    end)

    for i = 1, math.min(owed, #candidates) do
        local tok = candidates[i].token
        local entry = g_clickableSkulls[tok.charid]
        if entry ~= nil and entry.panel.valid then
            entry.panel:SetClass("pending", true)
            entry.panel.interactable = false
        end
        ConfirmMinionDeath(tok, group.attacker)
    end
end

--Tip banner notice while this client has minion deaths to choose. Outranks
--the Monster AI's "Waiting for..." notice (1000), which may be waiting on these.
Tip = rawget(_G, "Tip") or {}
Tip.notices = Tip.notices or {}
Tip.notices["choose-minion-deaths"] = {
    id = "choose-minion-deaths",
    priority = 1100,
    text = function()
        local function MySquads()
            local mine = {}
            for _, group in pairs(OwedDeathSquads()) do
                if ShouldChooseSquadDeaths(group.attacker) then
                    mine[#mine+1] = group
                end
            end
            return mine
        end
        local squads = MySquads()
        if #squads == 0 then
            return nil
        end

        --Minions in fog of war, or held by a trigger nobody has answered, show
        --no skull here, so "Choose for me" is the only way to resolve them
        --(there may be no Director to click them).
        local total, hidden, held = 0, 0, 0
        for _, group in ipairs(squads) do
            total = total + #group.tokens
            hidden = hidden + group.hidden
            held = held + group.held
        end
        local text = "Choose which minions should die by clicking the skulls"
        if hidden == total then
            text = "Minions you can't see must die"
        elseif hidden + held == total then
            text = "Minions must die (a trigger is hiding their skulls)"
        elseif hidden + held > 0 then
            text = text .. " (some have no skull)"
        end

        return text, {
            action = {
                text = "Choose for me",
                press = function()
                    --Re-read: skulls may have been clicked since this tick.
                    for _, group in ipairs(MySquads()) do
                        ChooseSquadDeaths(group)
                    end
                end,
            },
        }
    end,
}

--How long a turn's end waits for squad damage to finish applying before
--choosing the deaths owed so far.
local g_turnEndDeathWaitSeconds = 3

--- Between-turn handler body: when a turn ends with minion deaths still owed,
--- choose them as "Choose for me" would, so nobody is left waiting on a skull
--- the ending player never clicked (SUGSV6JZ). Covers squads this client would
--- be asked to choose for, and squads a creature whose turn ended hit. The
--- Monster AI's own kills are left to it. Yields; call from a coroutine.
--- @param context table between-turn context ({endedTokens = CharacterToken[]})
--- @return integer chosen number of squads deaths were chosen for
function TokenHud.ChooseOwedMinionDeathsAtTurnEnd(context)
    local ended = {}
    for _, tok in ipairs(context ~= nil and context.endedTokens or {}) do
        if tok ~= nil and tok.valid then
            ended[tok.charid] = true
        end
    end

    local function SquadsToChoose()
        local result = {}
        for _, group in pairs(OwedDeathSquads()) do
            local attacker = group.attacker
            local attackerToken = attacker ~= nil and dmhub.LookupToken(attacker) or nil
            local endedAttacker = attackerToken ~= nil and attackerToken.valid and ended[attackerToken.charid] == true
            if endedAttacker or ((attacker == nil or not attacker:IsAIControlled()) and ShouldChooseSquadDeaths(attacker)) then
                result[#result+1] = group
            end
        end
        return result
    end

    --A squad whose damage is still applying shows no owed deaths yet (see
    --MinionSkullState); give it a moment to settle.
    local function AnySquadDamageApplying()
        for _, token in ipairs(dmhub.GetTokens{haveProperties = true}) do
            local props = token.valid and token.properties or nil
            if props ~= nil and props.minion and not props.minionDead and props:has_key("_tmp_minionSquad")
                and props._tmp_minionSquad.damage_time_pending then
                return true
            end
        end
        return false
    end
    local deadline = dmhub.Time() + g_turnEndDeathWaitSeconds
    while AnySquadDamageApplying() and dmhub.Time() < deadline do
        coroutine.yield(0.1)
    end

    local chosen = 0
    for _, group in ipairs(SquadsToChoose()) do
        if not group.squad.damage_time_pending then
            printf("MINIONDEATH:: turn %s ended with %d owed minion death(s) unchosen; choosing them",
                tostring(context ~= nil and context.endedInitiativeId or "?"), #group.tokens)
            ChooseSquadDeaths(group)
            chosen = chosen + 1
        end
    end
    return chosen
end

--True while some targeting prompt is offering this token as a pick: the action
--bar (chooseTarget, ability targeting) stamps token.sheet.data.targetInfo on
--every candidate and TokenUI's tokenClick executes it. While that is set, a
--click on the token means "pick this token" -- never "claim its turn". The
--claim-turn swords and the nameplate sit above the token and would otherwise
--swallow the click and SelectTurn the creature (e.g. the Goblin Monarch's
--villain action asks the Director to click each ally; every unmoved ally is
--ActiveAndReady, so each pick claimed that ally's turn and they showed as
--already moved).
local function TokenIsTargetCandidate(token)
    if token == nil or not token.valid then
        return false
    end
    local sheet = token.sheet
    if sheet == nil or not sheet.valid or sheet.data == nil then
        return false
    end
    return sheet.data.targetInfo ~= nil
end

--Route a press to the same path a direct token click takes (TokenUI tokenClick
--executes the pending targetInfo). Returns true if it was routed.
local function RoutePressToTargetPick(token)
    if not TokenIsTargetCandidate(token) then
        return false
    end
    token.sheet:FireEvent("tokenClick", false)
    return true
end

local g_deadMinionPulseSpeed = 0.5
local g_deadMinionIconStyles = {
    gui.Style{
        width = 48,
        height = 48,
        bgimage = "ui-icons/Pin_Boss.png",
        bgcolor = "red",
        opacity = 0.8,
    },
    gui.Style{
        selectors = {"nondirect"},
        bgcolor = "orange",
    },
    --Death confirmed, removal pending: the click has fired creaturedeath and the
    --Monster Death rule is now waiting (see ActivatedAbilityRemoveCreatureBehavior
    --:Cast -- a minion that is itself the caster of a live cast, e.g. the Censor's
    --"Your Allies Cannot Save You!" push, is held on the map until that cast
    --finishes). priority 5 (the DefaultStyles convention for state overrides) so
    --it beats both the base red and the single-selector "nondirect" orange rather
    --than relying on declaration order. The panel is also made non-interactable
    --while pending, so hover/press never apply here.
    gui.Style{
        selectors = {"pending"},
        priority = 5,
        bgcolor = "#7a3a8c",
        opacity = 0.7,
    },
    gui.Style{
        selectors = {"big", "~nondirect", "~pending"},
        scale = 1.2,
        transitionTime = g_deadMinionPulseSpeed,
    },
    gui.Style{
        selectors = {"hover"},
        scale = 1.2,
        opacity = 1,
        transitionTime = 0.2,
    },
    gui.Style{
        selectors = {"press"},
        brightness = 2,
    }
}

--the wounded icon configuration.
TokenUI.RegisterIcon{
    id = "wounded",
    icon = "drawsteel/Icon_STA_Winded.png",
    Filter = function(creature)
        --this controls if the icon should display.
        local maxhp = creature:MaxHitpoints()
	    return (not creature.minion) and creature.damage_taken >= maxhp/2 and creature.damage_taken < maxhp and dmhub.GetSettingValue("showwoundedicon")
    end,

    --Computed live on hover. Appends any active *conditional* Damage Immunity
    --modifiers (those with a filter condition, e.g. "while winded"). This lets
    --traits like Defiant Anger surface in the winded tooltip without needing
    --their own token icon, keeping the token uncluttered. Permanent/always-on
    --immunities (no filter) are excluded so they don't spam this tooltip.
    --GetActiveModifiers only returns modifiers whose filter currently passes,
    --so anything listed here is genuinely active right now.
    hoverText = function(creature)
        local hoverText = "Winded"
        local extra = {}
        for _,modInfo in ipairs(creature:GetActiveModifiers()) do
            local m = modInfo.mod
            if m.behavior == "resistance" and m:HasFilter() then
                local desc = m:try_get("description", "")
                if desc ~= "" then
                    extra[#extra+1] = string.format("<b>%s</b>\n%s", m.name, desc)
                else
                    extra[#extra+1] = string.format("<b>%s</b>", m.name)
                end
            end
        end

        if #extra > 0 then
            hoverText = hoverText .. "\n\n" .. table.concat(extra, "\n\n")
        end

        return hoverText
    end,

    --Only show to those who can't see the health bar.
    showToAll = true,
    showToGM = true,
    showToController = true,
    showToFriends = true,
    showToEnemies = true,
}

--Red boot: the creature can't shift right now. Worked out when the HUD draws,
--so it follows the creature in and out of difficult terrain at once. No boot
--when a condition such as Slowed is the cause: its own icon already says so.
TokenUI.RegisterIcon{
    id = "cannotshift",
    Calculate = function(creature)
        local reason = creature:ShiftBlockedIconReason()
        if reason == nil then
            return nil
        end
        return {
            id = "cannotshift",
            icon = "panels/character-sheet/walking-boot.png",
            style = {
                bgcolor = "#ff3030",
            },
            hoverText = string.format("This creature can not shift currently.\n<i>Reason: %s.</i>", reason),
        }
    end,

    showToAll = true,
    showToGM = true,
    showToController = true,
    showToFriends = true,
    showToEnemies = true,
}

--the dying icon configuration.
TokenUI.RegisterIcon{
    id = "dying",
    icon = "drawsteel/Icon_STA_Dying.png",
    Filter = function(creature)
        --this controls if the icon should display.
        local maxhp = creature:MaxHitpoints()
	    return (not creature.minion) and creature.damage_taken >= maxhp and dmhub.GetSettingValue("showwoundedicon")
    end,

    hoverText = "Dying",

    --Only show to those who can't see the health bar.
    showToAll = true,
    showToGM = true,
    showToController = true,
    showToFriends = true,
    showToEnemies = true,
}

TokenUI.RegisterIcon{
    id = "captain",
    Calculate = function(creature)
        if (not creature:has_key("minionSquad")) or creature.minion then
            return nil
        end

        return {
            id = "captain",
            icon = "panels/hud/crown.png",
            style = {
                bgcolor = DrawSteelMinion.GetSquadColor(creature.minionSquad)
            }
        }
    end,

    showToAll = true,
    showToGM = true,
    showToController = true,
    showToFriends = true,
    showToEnemies = true,
}

local g_triggeredResource = ""
local g_triggeredResourceRefreshType = ""
local g_triggeredStyles = {
    gui.Style{
        selectors = {"depleted"},
        transitionTime = 0.4,
        hidden = 1,
        scale = 2,
        opacity = 0,
    },
}

TokenHud.RegisterPanel{
    id = "drawsteel",
    ord = 1,
    layer = "top",
	create = function(token, sharedInfo)
        if token.isObject then
            return nil
        end
        if g_triggeredResource == "" then
            g_triggeredResource = CharacterResource.nameToId["Trigger"] or ""
            g_triggeredResourceRefreshType = CharacterResource.resourceToRefreshType[g_triggeredResource] or ""
        end
       
        local m_haveTrigger = nil
        local m_triggerActivePanel = gui.TriggerPanel{
            classes = {"hidden"},
            text = "!",
            interactable = false,
            styles = Styles.TriggerStyles,
            bgimage = true,
            halign = "center",
            valign = "center",

            updateInitiative = function(element)
                local triggers = token.properties:GetAvailableTriggers(true)
                local notrigger = triggers == nil
                if notrigger ~= element:HasClass("hidden") then
                    element:SetClass("hidden", notrigger)
                end

                if triggers ~= nil then
                    local allfree = true
                    local anyHostile = false
                    for key,value in pairs(triggers) do
                        if value.hostile then
                            anyHostile = true
                        elseif not value:IsFreeTriggeredAbility() then
                            allfree = false
                        end
                    end

                    --Any pending hostile prompt turns the icon red; otherwise
                    --blue when the (non-hostile) triggers are all free.
                    element:SetClass("hostile", anyHostile)
                    element:SetClass("free", (not anyHostile) and allfree)
                end

                if m_haveTrigger == false and notrigger == false and token.canControl and TokenPromptControllerId(token) == nil then
                    audio.FireSoundEvent("Notify.Trigger", { tokenid = token.charid })
                end
                
                m_haveTrigger = not notrigger
            end,
        }

        local namebglabel = gui.Label{
                x = 2,
                y = 2,
				text = 'TEXT',
                fontFace = "Newzald",
				interactable = false,
				fontSize = 14,
				minFontSize = 8,
				maxWidth = "80%",
				wrap = false,
				textWrap = false,
				width = "auto",
				height = "auto",
				color = 'white',
				halign = 'center',
				valign = 'center',
				textAlignment = 'center',
				brightness = 1,
			}


        local namelabel = gui.Label{
				text = 'TEXT',
                fontFace = "Newzald",
				interactable = false,
				fontSize = 14,
				minFontSize = 8,
				maxWidth = "80%",
				wrap = false,
				textWrap = false,
				width = "auto",
				height = "auto",
				color = 'white',
				halign = 'center',
				valign = 'center',
				textAlignment = 'center',
				brightness = 1,
				events = {
					refresh = function(element)
						if token.properties ~= nil then
                            local textColor = nil
                            local squad = token.properties:MinionSquad()
                            if squad ~= nil then
							   textColor = DrawSteelMinion.GetSquadColor(squad)
                            else
							    textColor = token.playerColor
                            end

                            local text = token:GetNameMaxLength(30)
                            if (text == nil or text == "") then
                                if token.properties:IsMonster() then
                                    text = token.properties:try_get("monster_type")
                                    if text == "" then
                                        text = "Monster"
                                    end
                                elseif token.properties:IsHero() then
                                    text = "Hero"
                                else
                                    text = "Creature"
                                end
                            end

                            if text ~= nil then
                                local offsetScale = 0.85 ^ math.max(0, #text - 10)
                                namebglabel.x = 1.5 * offsetScale
                                namebglabel.y = 4 - 1.5 * offsetScale
                            end

							element.selfStyle.brightness = cond(token.namePrivate, 0.8, 1)
							element.text = text

							namebglabel.selfStyle.brightness = cond(token.namePrivate, 0.8, 1)
							namebglabel.text = text

                            local lightbg = TokenHud.UseLightBackgroundColor(core.Color(textColor))
                            if lightbg then
                                namebglabel.selfStyle.color = textColor
                                element.selfStyle.color = "white"
                            else
                                namebglabel.selfStyle.color = "black"
                                element.selfStyle.color = textColor
                            end
						end
					end,
				},
			}



        local m_minionDeathPanel = nil

        return gui.Panel{
            interactable = false,

            width = 96,
            height = 96,
            halign = "center",
            valign = "center",
            flow = "none",

            thinkTime = 0.2,
            think = function(element)
                element:FireEventTree("updateInitiative")

                if token.properties.minion and token.properties:has_key("_tmp_minionSquad") then
                    local showSkull, is_direct_target, has_direct_targets = MinionSkullState(token)

                    if showSkull then
                        if m_minionDeathPanel == nil then
                            m_minionDeathPanel = gui.Panel{
                                styles = g_deadMinionIconStyles,
                                click = function(element)
                                    --Guard against a second confirmation while the first is
                                    --still resolving: TriggerEvent has no alive->dead guard,
                                    --so re-firing creaturedeath starts a second Monster Death
                                    --cast and leaves a second corpse object. The panel is
                                    --also made non-interactable while pending (below); this
                                    --is the belt to that pair of braces.
                                    if MinionDeathPending(token.properties) then
                                        return
                                    end

                                    --Apply the pending look here rather than waiting on the
                                    --parent's 0.2s think tick, so the click feels acknowledged
                                    --immediately. The parent re-asserts both every tick.
                                    element:SetClass("pending", true)
                                    element.interactable = false

                                    ConfirmMinionDeath(token)
                                end,

                                destroy = function(element)
                                    local entry = g_clickableSkulls[token.charid]
                                    if entry ~= nil and entry.panel == element then
                                        g_clickableSkulls[token.charid] = nil
                                    end
                                end,

                                thinkTime = g_deadMinionPulseSpeed,
                                think = function(element)
                                    --A pending skull is inert: stop pulsing so it
                                    --reads as "resolving" rather than as something
                                    --still asking to be clicked. The "big" style is
                                    --also gated on ~pending, so any class left set
                                    --from before the click stops applying at once
                                    --instead of on the next tick.
                                    if element:HasClass("pending") then
                                        return
                                    end
                                    element:SetClass("big", not element:HasClass("big"))
                                end,
                            }

                            element:AddChild(m_minionDeathPanel)
                        end

                        local pending = MinionDeathPending(token.properties)
                        m_minionDeathPanel:SetClass("nondirect", has_direct_targets and not is_direct_target)
                        m_minionDeathPanel:SetClass("pending", pending)
                        m_minionDeathPanel.interactable = not pending
                        if pending then
                            g_clickableSkulls[token.charid] = nil
                        else
                            local entry = g_clickableSkulls[token.charid]
                            if entry == nil or entry.panel ~= m_minionDeathPanel then
                                g_clickableSkulls[token.charid] = {token = token, panel = m_minionDeathPanel}
                            end
                        end
                    else
                        if m_minionDeathPanel ~= nil then
                            m_minionDeathPanel:DestroySelf()
                            m_minionDeathPanel = nil
                        end
                    end


                    
                end
            end,

            m_triggerActivePanel,

            gui.Panel{
                classes = {"swords", "hidden"},
                floating = true,
                interactable = false,
                halign = "center",
                valign = "center",
                width = 48,
                height = 48,
                bgimage = "panels/initiative/initiative-icon2.png",
                bgcolor = "white",

                selfStyle = {},

                styles = {
                    gui.Style{
                        opacity = 0.7,
                    },
                },

                gui.Panel{
                    --[[
                        IMPORTANT: This is the hit area for clicking a token to
                        claim the turn. It is purposefully small so that the
                        player can click the token's edge without claiming the
                        turn.
                        That is an expected and desired use case - players like
                        to see what a token can do before deciding whether to
                        claim the turn.
                        If we make it bigger or if we enable the health bar as
                        claim turn again, then we will make the user experience
                        worse as a result.
                        TL;DR: Please do not expand this hit box or make the
                        health bar claim the turn.
                    ]]
                    width = 28,
                    height = 28,
                    bgimage = true,
                    bgcolor = "clear",
                    cornerRadius = 14,
                    halign = "center",
                    valign = "center",
                    interactable = true,
					refresh = function(element)
                        element.interactable = token.canControl
                    end,
                    press = function(element)
                        if RoutePressToTargetPick(token) then
                            return
                        end
                        element.parent.parent:GetChildrenWithClassRecursive("nameplate")[1]:FireEvent("press")
                    end,
                    hover = function(element)
                        element.parent:SetClass("childHover", true)
                    end,
                    dehover = function(element)
                        element.parent:SetClass("childHover", false)
                    end,
                },

                think = function(element)
                    if element.data.activeTime ~= nil then
                        local elapsed = dmhub.Time() - element.data.activeTime
                        if elapsed > 0.5 then
                            element.thinkTime = nil
                            element:SetClass("hidden", true)
                            element.data.activeTime = nil
                            return
                        end

                        local t = elapsed / 0.5
                        element.selfStyle.scale = element.data.startScale + (1.5 - element.data.startScale) * t
                        element.selfStyle.opacity = element.data.startOpacity*(1-t)
                        return
                    end
                    local r = math.sin(dmhub.Time()*2*math.pi)
                    if element:HasClass("highlight") or element:HasClass("childHover") then
                        r = 1
                        element.selfStyle.opacity = 1
                        element.selfStyle.brightness = 2
                    elseif element:HasClass("highlightActive") then
                        element.selfStyle.opacity = 0.2
                        element.selfStyle.brightness = 0.8
                        r = -1
                    else
                        element.selfStyle.opacity = 0.3
                        element.selfStyle.brightness = 1
                    end
                    element.selfStyle.scale = 1.1 + (r * 0.1)
                end,

                updateInitiative = function(element)
                    if element.data.activeTime ~= nil then
                        return
                    end
                    local status = token.initiativeStatus

                    if status == "OurTurn" and element.data.prevStatus == "ActiveAndReady" and element:HasClass("hidden") == false then
                        element.data.startScale = 1 --element.selfStyle.scale
                        element.data.startOpacity = 1 --element.selfStyle.opacity
                        element.data.prevStatus = status
                        element.data.activeTime = dmhub.Time()
                        return
                    end

                    element.data.activeTime = nil

                    local show = status == "ActiveAndReady"
                    if dmhub.Time() < (element.data.clickTime or 0) + 1 then
                        show = false
                    end

                    --Step aside while the token is a target candidate: the pick
                    --click must reach the token, and showing a claim affordance
                    --over a "click this ally" prompt invites the wrong action.
                    --This belongs here and not in think(): the hidden class has
                    --exactly one owner, and the parent panel refires
                    --updateInitiative every 0.2s, so a think() that fought it
                    --flashed the swords back on five times a second.
                    if TokenIsTargetCandidate(token) then
                        show = false
                    end

                    element:SetClass("hidden", not show)
                    element.thinkTime = cond(show, 0.01)

                    element.data.prevStatus = status
                end,
            },

            --The name bar. It is NOT a button, and must not become one again.
            --It still owns the claim in its press handler, because the swords'
            --hit area fires that event at it - but it is not interactable, so
            --the only way in is that 24x24 box on the swords themselves.
            --Making this clickable puts a 100x26 catchment 40px below the
            --token, so the claim fires from a band the player reads as a
            --health bar, nowhere near the thing that looks like the button.
            --Leave interactable false.
            gui.Panel{
                classes = {"actionBarDrawer", "hidden", "nameplate"},
                interactable = false,
                halign = "center",
                valign = "center",
                width = 100,
                height = 26,
                y = 40,
                flow = "none",

                data = {
                    prevStatus = nil,
                },

                namebglabel,
                namelabel,


                styles = {
                    Styles.ActionBar,
                },

                --No refresh setting interactable from token.canControl here.
                --It used to, and that is what quietly undid every attempt to
                --stop this bar taking clicks. The claim is gated on canControl
                --in the press handler below, which is where it belongs.

                think = function(element)
                    local r = math.sin(dmhub.Time()*2*math.pi)
                    if element:HasClass("hover") then
                        r = 1
                    end
                    element.selfStyle.scale = 0.9 + (r * 0.04)
                    element.selfStyle.brightness = 1.1 + (r * 0.1)

                end,

                updateInitiative = function(element)
                    local status = token.initiativeStatus

                    if status == "OurTurn" and element.data.prevStatus == "ActiveAndReady" and element:HasClass("hidden") == false then
                        element:FireEvent("spawnChild")
                    end

                    local show = status == "ActiveAndReady"
                    if dmhub.Time() < (element.data.clickTime or 0) + 1 then
                        show = false
                    end
                    element:SetClass("hidden", not show)
                    element.thinkTime = cond(show, 0.01)

                    element.data.prevStatus = status
                end,

                --The hover/dehover that lit the swords from this bar are gone
                --with the interactivity. They were the tell: hovering the name
                --bar made the swords glow, so the swords looked like a button
                --whose real catchment was somewhere else entirely. The swords
                --now light from their own hit area, via childHover.

                press = function(element)
                    if RoutePressToTargetPick(token) then
                        return
                    end
                    if token.canControl then
                        --The initiative bubble's Claim Turn also fires this press, for
                        --whichever token is selected or primary. Never re-open the turn
                        --of an entry that has already gone this round (QM6XE5YN); only
                        --the Director may do that deliberately.
                        local initiativeid = dmhub.initiativeQueue.GetInitiativeId(token)
                        if dmhub.initiativeQueue:HasHadTurn(initiativeid) and not dmhub.isDM then
                            return
                        end

                        --A second press while the swords fade out (URCDUY77) must not start the
                        --same turn again: that re-runs BeginTurn and every start-of-turn trigger.
                        --HasHadTurn can't catch it, since the round only advances at turn end.
                        if dmhub.initiativeQueue.currentTurn == initiativeid then
                            return
                        end

                        element.data.clickTime = dmhub.Time()
                        audio.FireSoundEvent("Mouse.Click")
                        element:SetClass("hidden", true)
                        dmhub.initiativeQueue:SelectTurn(initiativeid)
                        dmhub:UploadInitiativeQueue()

                        --Claiming the turn from the swords also selects the
                        --token, so the action bar shows the creature whose
                        --turn just started. Only select if it is not already
                        --part of the selection: SelectToken clears the rest of
                        --the selection, which we don't want to disturb when the
                        --token is already selected.
                        local alreadySelected = false
                        for _,tok in ipairs(dmhub.selectedTokens) do
                            if tok.charid == token.charid then
                                alreadySelected = true
                                break
                            end
                        end
                        if not alreadySelected then
                            dmhub.SelectToken(token.charid)
                        end

                        local tokens = GameHud.GetTokensForInitiativeId(GameHud.instance, GameHud.instance.initiativeInterface, initiativeid)
                        for i,tok in ipairs(tokens) do
                            if tok.properties ~= nil then
                                tok.properties:BeginTurn()
                            end
                        end

                        element:FireEvent("spawnChild")
                    end
                end,

                spawnChild = function(element)

                end,
            },
        }
    end,
}

-- Function to calculate relative luminance
local function luminance(r, g, b)
    local function transform(component)
        if component <= 0.03928 then
            return component / 12.92
        else
            return ((component + 0.055) / 1.055) ^ 2.4
        end
    end
    return 0.2126 * transform(r) + 0.7152 * transform(g) + 0.0722 * transform(b)
end

-- Function to calculate contrast ratio
local function contrast_ratio(l1, l2)
    return (l1 + 0.05) / (l2 + 0.05)
end

local luminance_bg_black = luminance(0,0,0)

function TokenHud.UseLightBackgroundColor(color)
    if type(color) == "string" then
        color = core.Color(color)
    end

    local lum = luminance(color.r, color.g, color.b)
    if contrast_ratio(lum, luminance_bg_black) < 3.0 then
        return true
    else
        return false
    end
end

TokenHud.RegisterPanel{
	id = "nameLabel",
	---@param token CharacterToken
	create = function(token, sharedInfo)
        if token.isObject then
            return nil
        end

        local bglabel = gui.Label{
                x = 2,
                y = 2,
				hpad = 16,
				vpad = 8,
				text = '',
                fontFace = "Newzald",
				interactable = false,
				fontSize = 14,
				minFontSize = 8,
				maxWidth = 120,
				wrap = false,
				textWrap = false,
				width = "auto",
				height = "auto",
				color = 'white',
				halign = 'center',
				valign = 'bottom',
				textAlignment = 'center',
				brightness = 1,
				italics = false,
			}


        local label = gui.Label{
				hpad = 16,
				vpad = 8,
				text = '',
                fontFace = "Newzald",
				interactable = false,
				fontSize = 14,
				minFontSize = 8,
				maxWidth = 120,
				wrap = false,
				textWrap = false,
				width = "auto",
				height = "auto",
				y = 4,
				color = 'white',
				halign = 'center',
				valign = 'bottom',
				textAlignment = 'center',
				brightness = 1,
				italics = false,
				events = {
					refresh = function(element)
						if token.properties ~= nil and (token.canControl or not token.namePrivate) and token.initiativeStatus ~= "ActiveAndReady" then
                            local textColor = nil
                            local squad = token.properties:MinionSquad()
                            if squad ~= nil then
							   textColor = DrawSteelMinion.GetSquadColor(squad)
                            else
							    textColor = token.playerColor
                            end

                            --nil for an unnamed token; the labels then show blank.
                            local text = token:GetNameMaxLength(30)

                            if text ~= nil then
                                local offsetScale = 0.5 * (0.85 ^ math.max(0, #text - 10))
                                bglabel.x = 1.5 * offsetScale
                                bglabel.y = 4 - 1.5 * offsetScale
                            end

							element.selfStyle.italics = token.namePrivate
							element.selfStyle.brightness = cond(token.namePrivate, 0.8, 1)
							element.text = text or ""

							bglabel.selfStyle.italics = token.namePrivate
							bglabel.selfStyle.brightness = cond(token.namePrivate, 0.8, 1)
							bglabel.text = text or ""

                            local lightbg = TokenHud.UseLightBackgroundColor(core.Color(textColor))
                            if lightbg then
                                bglabel.selfStyle.color = textColor
                                element.selfStyle.color = "white"
                            else
                                bglabel.selfStyle.color = "black"
                                element.selfStyle.color = textColor
                            end
						else
							element.text = ''
                            bglabel.text = ''
						end
					end,
				},
			}

	
		return gui.Panel{
			interactable = false,

			valign = "bottom",
			halign = "center",
			width = 120,
			height = 40,

            bglabel,
            label,

		}

	end,
}

dmhub.RegisterRemoteEvent("opportunityAttack", function(info)

    if info == nil then
        print("No info given to opportunity attack")
        return
    end

	local token = dmhub.GetTokenById(info.tokenid)
	if token == nil or token.sheet == nil then
		return
	end

    if info.clear then
        token.sheet:FireEventTree("clearOpportunityAttack", info.displayid)
    else
        token.sheet:FireEventTree("displayOpportunityAttack", info)
    end
end)


TokenHud.RegisterPanel{
    id = "triggers",
    create = function(token)
        if token.isObject then
            return nil
        end
        local m_cache = nil
        local m_calculationCache = nil
        local m_guid = dmhub.GenerateGuid() --used for all broadcast sends.
        return gui.Panel{
            interactable = false,
            width = 1,
            height = 1,
            halign = "center",
            valign = "center",
            bgimage = false,

            data = {
                displayid = nil,
                localid = nil,
                broadcastMessage = nil,
                currentlyDisplayed = nil,
            },

            think = function(element)
                dmhub.BroadcastRemoteEvent("opportunityAttack", element.data.localid, element.data.broadcastMessage)
            end,

            startBroadcasting = function(element, message)
                element.data.broadcastMessage = message
                element.thinkTime = 1
                element:FireEvent("think")
            end,

            stopBroadcasting = function(element)
                element.data.broadcastMessage = nil
                element.thinkTime = nil
            end,

            clearOpportunityAttackLocal = function(element)
                if element.data.localid ~= nil then
                    dmhub.BroadcastRemoteEvent("opportunityAttack", element.data.localid, {
                        tokenid = token.charid,
                        displayid = element.data.localid,
                        clear = true,
                    })
                    element:FireEvent("stopBroadcasting")
                end
                element:FireEvent("clearOpportunityAttack", element.data.localid)
                element.data.localid = nil
            end,

            clearOpportunityAttack = function(element, displayid)
                if element.data.displayid ~= displayid then
                    return
                end

                element.data.currentlyDisplayed = nil
                element.children = {}
            end,

            displayOpportunityAttack = function(element, info, islocal)
                if element.data.localid ~= nil and element.data.localid ~= info.displayid then
                    return
                end

                if element.data.currentlyDisplayed ~= nil and dmhub.DeepEqual(element.data.currentlyDisplayed, info) then
                    element:FireEvent("refreshDisplay")
                    return
                end

                local m_parentElement = element
                local m_local = islocal

                if element.data.currentlyDisplayed == nil then
                    audio.FireSoundEvent("Notify.OpportunityAttackWarn", { tokenid = token.charid })
                end

                element.data.currentlyDisplayed = DeepCopy(info)
                element.data.displayid = info.displayid
                local angle = 90 + math.atan(info.ydiff, info.xdiff) * (180/math.pi)
                element.children = {
                    gui.Panel{
                        data = {
                            refreshTime = dmhub.Time(),
                        },
                        width = 32,
                        height = 32,
                        rotate = 180 - angle,
                        x = info.xdiff*30,
                        y = info.ydiff*30,
                        bgimage = "panels/triangle.png",
                        bgcolor = "red",
                        refreshTime = function(element)
                            element.data.refreshTime = dmhub.Time()
                        end,
                        thinkTime = 0.3,
                        think = function(element)
                            if (not m_local) and dmhub.Time() > element.data.refreshTime + 3 then
                                m_parentElement:FireEvent("clearOpportunityAttack", m_parentElement.data.displayid)
                                return
                            end
                            local child = gui.Panel{
                                width = 32,
                                height = 32,
                                rotate = element.selfStyle.rotate,
                                x = info.xdiff*30,
                                y = info.ydiff*30,
                                bgimage = "panels/triangle.png",
                                thinkTime = 0.01,

                                --- @param element Panel
                                think = function(element)
                                    element.x = info.xdiff*30*(1+element.aliveTime*5)
                                    element.y = info.ydiff*30*(1+element.aliveTime*5)
                                    if element.aliveTime > 0.5 then
                                        element:DestroySelf()
                                    end
                                end,
                                styles = {
                                    {
                                        bgcolor = "clear",
                                        scale = 1.2,
                                    },
                                    {
                                        selectors = {"create"},
                                        bgcolor = "red",
                                        transitionTime = 0.5,
                                        scale = 1,
                                    },
                                }
                            }

                            element.parent:AddChild(child)
                        end,
                    }
                }
            end,

            --- @param element Panel
            --- @param token CharacterToken
            --- @param movingToken CharacterToken|nil
            --- @param path LuaPath|nil
            --- @param movementType "walk"|"move"|"jump"|"teleport"|"forced"|"shift"|nil
            movementplan = function(element, token, movingToken, path, movementType)
                --"walk" is the drag-flow tag from CharacterToken.cs; "move"/"jump" come from
                --DrawSteelActionBar's pathfind targeting (AbilityRelocate). teleport/shift/forced
                --do not provoke OAs so they fall through to the clear branch.
                local provokes = (movementType == "walk" or movementType == "move" or movementType == "jump")
                if movingToken == nil or path == nil or not provokes or (not IsEnemyOf(token, movingToken)) or dmhub.initiativeQueue == nil or dmhub.initiativeQueue.hidden then
                    m_cache = nil
                    m_calculationCache = nil
                    element:FireEvent("clearOpportunityAttackLocal")
                    return
                end

                --see if we'll calculate exactly like we did last time, in which case
                --we just return early and avoid all the recalculation.
                local ngameupdate = dmhub.gameupdateid
                m_calculationCache = m_calculationCache or {updateid = ngameupdate, charid = token.charid}
                if m_calculationCache.updateid ~= ngameupdate or m_calculationCache.charid ~= token.charid then
                    --print("CACHE:: CHANGED STATE", m_calculationCache.updateid, ngameupdate, m_calculationCache.charid, token.charid)
                    m_calculationCache = {updateid = ngameupdate, charid = token.charid}
                end

                if m_calculationCache.path ~= nil and not m_calculationCache.path:Equals(path) then
                    m_calculationCache.path = nil
                end

                element.data.x = (element.data.x or 0) + 1
                if m_calculationCache.path ~= nil then
                    --no changes since last time.
                    --print("CACHE:: ELIDE", element.data.x)
                    return
                end

                    --print("CACHE:: HOMERUN")
                m_calculationCache.path = path

                m_calculationCache.immunity = m_calculationCache.immunity or movingToken.properties:CalculateNamedCustomAttribute("Immunity from Opportunity Attack")
                if m_calculationCache.immunity > 0 then
                    return
                end

                if m_calculationCache.CanUseTriggeredAbilities == nil then
                    m_calculationCache.CanUseTriggeredAbilities = token.properties:CanUseTriggeredAbilities()
                end
                if not m_calculationCache.CanUseTriggeredAbilities then
                    return
                end

                if m_calculationCache.CanMakeOpportunityAttacks == nil then
                    m_calculationCache.CanMakeOpportunityAttacks = token.properties:CanMakeOpportunityAttacks()
                end
                if not m_calculationCache.CanMakeOpportunityAttacks then
                    return
                end

                if token.properties._tmp_grabbedby == movingToken.charid then
                    --grabbed tokens will be brought with the grabber.
                    return
                end

                if m_calculationCache.hasBanes == nil then
                    m_calculationCache.hasBanes = token.properties:HasBanesOnGenericFreeStrike(movingToken)
                end

                if m_calculationCache.hasBanes then
                    return
                end

                if m_calculationCache.passesFilter == nil then
                    m_calculationCache.passesFilter = token.properties:CanOpportunityAttack(token, movingToken)
                end
                if m_calculationCache.passesFilter == false then
                    return
                end

                local adjacent = {}
                if token:Distance(path) <= movingToken.tileSize then
                    --Vertical reach: the altitude spans must overlap or touch, mirroring the
                    --leaveadjacent dispatch in creature:OnMove (Creature.lua). The old one-sided
                    --(mover <= observer + 1) test flagged any mover below the observer, however
                    --far down, so an elevated enemy showed a threat that never provoked.
                    local moverTileSize = movingToken.tileSize
                    local observerTileSize = token.tileSize
                    local locsOccupying = token.locsOccupying
                    local steps = path.steps
                    local adjacentLocs = token.properties:AdjacentLocations()
                    for i,step in ipairs(steps) do
                        local locs = movingToken:LocsOccupyingWhenAt(step)

                        local isadjacent = false

                        for _,loc in ipairs(locs) do
                            for _,adj in ipairs(adjacentLocs) do
                                if loc.x == adj.x and loc.y == adj.y and loc.floor == adj.floor and ((loc.altitude + moverTileSize) >= adj.altitude and loc.altitude <= (adj.altitude + observerTileSize)) then
                                    isadjacent = true
                                    break
                                end
                            end
                        end

                        --locations directly occupied are also considered 'adjacent'
                        for _,loc in ipairs(locs) do
                            for _,adj in ipairs(locsOccupying) do
                                if loc.x == adj.x and loc.y == adj.y and loc.floor == adj.floor and ((loc.altitude + moverTileSize) >= adj.altitude and loc.altitude <= (adj.altitude + observerTileSize)) then
                                    isadjacent = true
                                    break
                                end
                            end
                        end

                        adjacent[#adjacent+1] = isadjacent
                    end

                    for i=1,#adjacent-1 do
                        if adjacent[i] and not adjacent[i+1] then
                            local targetLoc = steps[i]
                            local xdiff = targetLoc.point2.x - token.pos.x
                            local ydiff = -(targetLoc.point2.y - token.pos.y)
                            local magnitude = math.sqrt(xdiff*xdiff + ydiff*ydiff)
                            xdiff = xdiff/magnitude
                            ydiff = ydiff/magnitude

                            local cache = {
                                xdiff = xdiff,
                                ydiff = ydiff,
                            }

                            if m_cache ~= nil then
                                local different = false
                                for k,v in pairs(cache) do
                                    if m_cache[k] ~= v then
                                        different = true
                                        break
                                    end
                                end

                                if not different then
                                    return
                                end
                            end

                            m_cache = cache

                            local moveid = m_guid
                            element.data.localid = moveid

                            local info = {
                                displayid = moveid,
                                tokenid = token.charid,
                                xdiff = xdiff,
                                ydiff = ydiff,
                            }

                            element:FireEvent("displayOpportunityAttack", info, true)

                            element:FireEvent("startBroadcasting", info)

                            return
                        end
                    end
                end

                element:FireEvent("clearOpportunityAttackLocal")
                m_cache = nil
                element.children = {}
            end,
        }
    end,
}

--The flanking indicator depends on where other creatures stand, so who flanks this token
--joins the token hud's refresh key (see RefreshHud in TokenUI.lua).
TokenUI.RegisterHudKeyPart("flanking", function(c, token)
    if token.isObject then
        return ""
    end
    local ids = {}
    for _, tok in ipairs(c:GetFlankingTokens()) do
        ids[#ids+1] = tok.charid
    end
    return table.concat(ids, ",")
end)

TokenHud.RegisterPanel{
	id = "flankingPanel",
	create = function(token, sharedInfo)
        if token.isObject then
            return nil
        end
        local m_indicators = {}
		return gui.Panel{
			interactable = false,
            width = 1,
            height = 1,
            valign = "center",
            halign = "center",
            monitorGame = "/characters",
            refreshGame = function(element)
                element:FireEvent("refresh")
            end,
			refresh = function(element)
                if token == nil or (not token.valid) then
                    return
                end
                local flankingTokens = token.properties:GetFlankingTokens()
                if #flankingTokens == 0 then
                    m_indicators = {}
                    element.children = {}
                    element:SetClass("collapsed", true)
                    return
                end

                if #m_indicators == #flankingTokens then
                    local match = true
                    for i=1,#flankingTokens do
                        if flankingTokens[i] ~= m_indicators[i].data.token then
                            match = false
                            break
                        end
                    end

                    if match then
                        return
                    end
                end

                element:SetClass("collapsed", false)

                for i,tok in ipairs(flankingTokens) do
                    m_indicators[i] = m_indicators[i] or gui.Panel{
                        width = 1,
                        height = 80,
                        halign = "center",
                        valign = "center",
                        interactable = false,
                        data = {
                            otherToken = tok,
                        },

                        gui.Panel{
                            halign = "center",
                            valign = "top",
                            interactable = false,
                            bgimage = mod.images.flankarrow,
                            bgcolor = cond(tok.properties:try_get("_tmp_grantsFlanking", "") == token.charid, "#FFFFFF", "#CF1414"),
                            width = 71*0.45,
                            height = 36*0.45,
                            rotate = 180,
                            think = function(element)
                                local otherToken = element.parent.data.otherToken
                                if otherToken == nil or not otherToken.valid then
                                    return
                                end
                                element.selfStyle.bgcolor = cond(otherToken.properties:try_get("_tmp_grantsFlanking", "") == token.charid, "#FFFFFF", "#CF1414")
                            end,
                        },                        

                        thinkTime = 0.1,
                        think = function(element)
                            local tok = element.data.otherToken
                            if tok.valid then
                                local a = tok.pos
                                local b = token.pos
                                local deltax = a.x - b.x
                                local deltay = -(a.y - b.y)

                                local angle = math.atan(deltay, deltax)
                                local degrees = angle * (180/math.pi)
                                element.selfStyle.rotate = -degrees-90
                            end
                        end,

                        create = function(element)
                            element:FireEvent("think")
                        end,
                    }

                    m_indicators[i].data.token = tok
                    m_indicators[i]:FireEventTree("think")
                end

                while #m_indicators > #flankingTokens do
                    m_indicators[#m_indicators] = nil
                end

                element.children = m_indicators

            end,
        }
    end
}

--Hovering a token you control shows a small character icon in the token's
--bottom-right corner; clicking it toggles that character's panel window, or
--with dev:tokenlaunchercard on, its card on the table beside the token
--(Tabletop.ToggleLauncherCard; with no table, such as the lobby, it is the
--window either way). The Party Member Controls game setting can extend the
--icon to party members a player doesn't control
--(CharacterPanel.CanViewToken).

--Dev switch, no editor so it is in no settings menu: flip with
--/toggle dev:tokenlaunchercard.
local g_launcherCardSetting = setting{
    id = "dev:tokenlaunchercard",
    description = "Token icon opens the character's card instead of the character panel.",
    default = false,
    storage = "preference",
}

local g_characterPanelLauncherStyles = {
    gui.Style{
        selectors = {"characterPanelLauncher"},
        bgcolor = "#000000cc",
        borderWidth = 1,
        borderColor = "#ffffff77",
        hidden = 1,
        opacity = 0,
        scale = 0.7,
    },
    gui.Style{
        selectors = {"characterPanelLauncher", "shown"},
        hidden = 0,
        opacity = 0.9,
        scale = 1,
        transitionTime = 0.15,
    },
    gui.Style{
        selectors = {"characterPanelLauncher", "shown", "hover"},
        opacity = 1,
        scale = 1.15,
        transitionTime = 0.1,
    },
    gui.Style{
        selectors = {"characterPanelLauncher", "shown", "press"},
        scale = 1.05,
        brightness = 0.7,
    },
}

--Opens the launcher's card for a character just beside the mouse (the
--launcher sits on the token, so the card lands next to it), on whichever
--side has room, or closes it when it is already open (Tabletop.
--ToggleLauncherCard). A card dragged off onto the table is the table's own
--and is left alone. Returns false when there is no table to put it on.
--- @param charid string
--- @return boolean
local function OpenCardBesideLauncher(charid)
    local tabletop = rawget(_G, "Tabletop")
    if tabletop == nil or not tabletop.IsActive() then
        return false
    end
    local gap = 24
    local mouse = dmhub.mouseScreenPosition
    local mx, my = tabletop.ScreenToTable(mouse.x, mouse.y)
    local cw, ch = tabletop.CardSize()
    local lw, lh = tabletop.LayerSize()
    local x = mx + gap
    if x + cw > lw then
        x = mx - gap - cw
    end
    local y = math.max(0, math.min(my - ch / 2, lh - ch))
    return tabletop.ToggleLauncherCard(charid, math.floor(x), math.floor(y))
end

TokenHud.RegisterPanel{
    id = "characterPanelLauncher",
    ord = 100, --late in sibling order so it draws over other hud chrome.
    create = function(token, sharedInfo)
        if token.isObject then
            return nil
        end

        local HideLauncher = function(element)
            element:SetClass("shown", false)
            element.interactable = false
        end

        return gui.Panel{
            classes = {"characterPanelLauncher"},
            floating = true,
            interactable = false, --interactable only while shown.
            halign = "right",
            valign = "bottom",
            hmargin = 4,
            vmargin = 4,
            width = 30,
            height = 30,
            bgimage = "panels/square.png",
            cornerRadius = 15,

            styles = g_characterPanelLauncherStyles,

            gui.Panel{
                --the glyph; hit-testing stays on the backing panel.
                interactable = false,
                bgimage = "icons/standard/Icon_App_Character.png",
                bgcolor = "white",
                width = "72%",
                height = "72%",
                halign = "center",
                valign = "center",
            },

            tokenHoverTree = function(element, targeting)
                --while the token is a targeting candidate the corner click
                --belongs to targeting, not to us.
                if targeting or (not CharacterPanel.CanViewToken(token)) then
                    return
                end
                element:SetClass("shown", true)
                element.interactable = true
            end,

            tokenDehoverTree = function(element)
                element:ScheduleEvent("checkHide", 0.2)
            end,

            --the icon sits over the token so the world raycast usually keeps
            --the token hovered while mousing to it, but its corner can poke
            --past the collider: keep it alive while the icon itself is
            --hovered, and re-check shortly rather than hiding instantly.
            checkHide = function(element)
                if element:HasClass("hover") then
                    element:ScheduleEvent("checkHide", 0.2)
                    return
                end
                if dmhub.tokenHovered == token then
                    return
                end
                HideLauncher(element)
            end,

            refresh = function(element)
                --hide if access to the token has been taken away.
                if element:HasClass("shown") and ((not token.valid) or (not CharacterPanel.CanViewToken(token))) then
                    HideLauncher(element)
                end
            end,

            press = function(element)
                if not CharacterPanel.CanViewToken(token) then
                    return
                end
                if g_launcherCardSetting:Get() == true and OpenCardBesideLauncher(token.charid) then
                    audio.FireSoundEvent("Mouse.Click")
                    return
                end
                --toggles: a second click while the window is open closes it.
                local toggle = rawget(_G, "ToggleCharacterPanelDocument")
                if toggle == nil then
                    return
                end
                audio.FireSoundEvent("Mouse.Click")
                --the token anchors the window beside itself on screen.
                toggle(token.charid, token)
            end,
        }
    end,
}

--=== Command creation mode: token command bolt ===
--
--While the CommandBuilder macro recorder is active (the journal-button
--"Create Command" flow), every creature token shows a lightning bolt beside
--the character-panel launcher's corner spot. Its menu records token commands
--into the command being built: focus the camera on the token, walk to a
--clicked map location (via CommandBuilder.SelectLocation), hide/show the
--token from players, play an emote, or say a line of speech.
--
--The recorded steps use the charid-addressed macros below rather than the
--older name-addressed ones (/move, /hidetoken, /emote): a charid uniquely
--identifies the token even when names collide or change.

--Resolve a recorded charid back to a token, logging when it is gone. Uses
--GetCharacterById so tokens on other maps still resolve where the action
--allows it (visibility, emotes, speech).
local function TokenForCommand(commandName, charid)
    local token = dmhub.GetCharacterById(charid)
    if token == nil or not token.valid then
        dmhub.Log(string.format("%s: token not found: %s", commandName, tostring(charid)))
        return nil
    end
    return token
end

Commands.RegisterMacro{
    name = "focustoken",
    summary = "focus the camera on a token",
    doc = "Usage: /focustoken <tokenid>. Smoothly centers the camera on the given token. The command builder's token lightning menu records this for you.",
    command = function(str)
        local charid = string.match(str or "", "^%s*(%S+)%s*$")
        if charid == nil then
            dmhub.Log("focustoken: usage: /focustoken <tokenid>")
            return
        end
        dmhub.CenterOnToken(charid, { smooth = true })
    end,
}

Commands.RegisterMacro{
    name = "walktoken",
    summary = "walk a token to a location",
    doc = "Usage: /walktoken <tokenid> <x> <y> <floor>. Makes the token walk to the given tile. The command builder's token lightning menu records this for you.",
    command = function(str)
        local charid, x, y, floor = string.match(str or "", "^%s*(%S+)%s+(-?%d+)%s+(-?%d+)%s+(-?%d+)%s*$")
        if charid == nil then
            dmhub.Log("walktoken: usage: /walktoken <tokenid> <x> <y> <floor>")
            return
        end

        --GetTokenById: walking needs the token spawned on the current map.
        local token = dmhub.GetTokenById(charid)
        if token == nil or not token.valid then
            dmhub.Log(string.format("walktoken: token not on this map: %s", charid))
            return
        end

        --the pattern above only captures integers, so tonumber cannot fail.
        local loc = core.Loc{ x = tonumber(x) --[[@as number]], y = tonumber(y) --[[@as number]], floorIndex = tonumber(floor) --[[@as number]] }:WithGroundLevelAltitude()
        token:Move(loc, { maxCost = 10000, findVacantSpace = true })
    end,
}

Commands.RegisterMacro{
    name = "tokenvisibility",
    summary = "show or hide a token from players",
    doc = "Usage: /tokenvisibility <tokenid> <show|hide>. Makes the token visible to or invisible from players. The command builder's token lightning menu records this for you.",
    command = function(str)
        local charid, vismode = string.match(str or "", "^%s*(%S+)%s+(%S+)%s*$")
        if charid == nil or (vismode ~= "show" and vismode ~= "hide") then
            dmhub.Log("tokenvisibility: usage: /tokenvisibility <tokenid> <show|hide>")
            return
        end

        local token = TokenForCommand("tokenvisibility", charid)
        if token == nil then
            return
        end
        token.invisibleToPlayers = (vismode == "hide")
    end,
}

Commands.RegisterMacro{
    name = "tokenemote",
    summary = "play an emote on a token",
    doc = "Usage: /tokenemote <tokenid> <emoteid>. Plays the given emote on the token. The command builder's token lightning menu records this for you.",
    command = function(str)
        local charid, emoteid = string.match(str or "", "^%s*(%S+)%s+(%S+)%s*$")
        if charid == nil or emoteid == nil then
            dmhub.Log("tokenemote: usage: /tokenemote <tokenid> <emoteid>")
            return
        end

        local token = TokenForCommand("tokenemote", charid)
        if token == nil or token.properties == nil then
            return
        end
        token.properties:Emote(emoteid, { deleteOthers = true })
    end,
}

Commands.RegisterMacro{
    name = "tokensay",
    summary = "make a token speak",
    doc = "Usage: /tokensay <tokenid> <text>. The token says the text in a speech bubble, in its currently spoken language (creatures with no language say '...'). The command builder's token lightning menu records this for you.",
    command = function(str)
        local charid, text = string.match(str or "", "^%s*(%S+)%s+(.-)%s*$")
        if charid == nil or text == nil or text == "" then
            dmhub.Log("tokensay: usage: /tokensay <tokenid> <text>")
            return
        end

        local token = TokenForCommand("tokensay", charid)
        if token == nil or token.properties == nil then
            return
        end

        --mirror ActivatedAbilityCharacterSpeechBehavior:Cast: the speech is
        --tagged with the creature's currently spoken language so listeners
        --who do not share it see it garbled; a creature with no language at
        --all just gets "...".
        local language = nil
        pcall(function()
            language = token.properties:CurrentlySpokenLanguage()
        end)
        if language == nil then
            text = "..."
        end

        token:ModifyProperties{
            description = "Speech",
            undoable = false,
            execute = function()
                token.properties:CharacterSpeech{
                    text = text,
                    langid = language,
                }
            end,
        }
    end,
}

--Free text going into a recorded step must not contain ';' (the engine's
--command pipe separator) or '{'/'}' (the step annotation braces); matches
--CommandBuilder's own text sanitization.
local function SanitizeStepText(text)
    return (string.gsub(text or "", "[;{}]", ""))
end

local function TokenCommandDisplayName(token)
    local name = token.name
    if name == nil or name == "" then
        return "Token"
    end
    return SanitizeStepText(name)
end

--Styles for the token bolt's picker popups. The token hud is NOT downstream
--of a themed cascade root (unlike the settings dialog or title bar hosts),
--so these popups must carry the full theme themselves: MergeStyles, not
--MergeTokens -- the same reason gui.ContextMenu bundles MergeStyles. Cached
--because the rules are identical for every popup; the cost is only paid on
--the first bolt click.
local g_tokenCommandPopupStyles = nil
local function TokenCommandPopupStyles()
    if g_tokenCommandPopupStyles == nil then
        g_tokenCommandPopupStyles = ThemeEngine.MergeStyles{
            {
                selectors = {"tokenCommandRow"},
                bgimage = true,
                bgcolor = "clear",
            },
            {
                selectors = {"tokenCommandRow", "hover"},
                bgcolor = "@bgAlt",
            },
            {
                selectors = {"tokenCommandLabel"},
                color = "@fg",
            },
        }
    end
    return g_tokenCommandPopupStyles
end

ThemeEngine.OnThemeChanged(mod, function()
    g_tokenCommandPopupStyles = nil
end)

--Popup opened by the bolt menu's "Emote...": a filterable list of every
--emote; picking one records a /tokenemote step and closes the popup.
local function CreateTokenEmotePopup(iconElement, token)
    local displayName = TokenCommandDisplayName(token)

    local emotes = {}
    local dataTable = assets.emojiTable
    for k,emoji in pairs(dataTable) do
        if emoji.emojiType == "Emoji" then
            emotes[#emotes+1] = { id = k, text = emoji.description }
        end
    end
    table.sort(emotes, function(a, b) return a.text < b.text end)

    local resultPanel

    local rows = {}
    for _,entry in ipairs(emotes) do
        local captured = entry
        rows[#rows+1] = gui.Panel{
            classes = {"tokenCommandRow"},
            flow = "horizontal",
            width = "100%",
            height = 26,
            pad = 2,
            borderBox = true,

            refreshCommandFilter = function(element, filterText)
                local filter = string.lower(filterText or "")
                local visible = #filter == 0 or string.find(string.lower(captured.text), filter, 1, true) ~= nil
                element:SetClass("collapsed", not visible)
            end,

            press = function(element)
                CommandBuilder.RecordStep{
                    command = string.format("tokenemote %s %s", token.charid, captured.id),
                    text = string.format("%s: %s", displayName, SanitizeStepText(captured.text)),
                }
                iconElement.popup = nil
            end,

            gui.Panel{
                bgimage = captured.id,
                bgcolor = "white",
                width = 20,
                height = 20,
                valign = "center",
                interactable = false,
            },
            gui.Label{
                classes = {"tokenCommandLabel"},
                text = captured.text,
                fontSize = 12,
                width = "auto",
                height = "auto",
                maxWidth = 190,
                valign = "center",
                lmargin = 6,
                textWrap = false,
                textOverflow = "ellipsis",
                interactable = false,
            },
        }
    end

    resultPanel = gui.Panel{
        classes = {"bordered", "bg"},
        styles = TokenCommandPopupStyles(),
        flow = "vertical",
        width = 260,
        height = "auto",
        pad = 8,
        borderBox = true,

        gui.Label{
            classes = {"tokenCommandLabel"},
            text = "Record an Emote",
            bold = true,
            fontSize = 13,
            width = "auto",
            height = "auto",
            bmargin = 4,
        },

        gui.Input{
            placeholderText = "Filter emotes...",
            fontSize = 12,
            width = "100%",
            height = 22,
            borderBox = true,
            bmargin = 4,
            editlag = 0.25,
            edit = function(element)
                if resultPanel ~= nil and resultPanel.valid then
                    resultPanel:FireEventTree("refreshCommandFilter", element.text)
                end
            end,
        },

        gui.Panel{
            flow = "vertical",
            width = "100%",
            height = "auto",
            maxHeight = 240,
            vscroll = true,
            children = rows,
        },
    }

    return resultPanel
end

--Popup opened by the bolt menu's "Speak...": a text input; Add Step records
--a /tokensay step with the entered line.
local function CreateTokenSpeechPopup(iconElement, token)
    local displayName = TokenCommandDisplayName(token)

    local m_text = ""
    local m_addButton

    local function CleanText()
        return string.trim(SanitizeStepText(m_text))
    end

    local function RefreshAddButton()
        if m_addButton ~= nil and m_addButton.valid then
            m_addButton:SetClass("disabled", CleanText() == "")
        end
    end

    m_addButton = gui.Button{
        text = "Add Step",
        classes = {"disabled"},
        fontSize = 12,
        width = "auto",
        height = 24,
        hpad = 10,
        borderBox = true,
        halign = "right",
        tmargin = 6,
        click = function(element)
            local text = CleanText()
            if element:HasClass("disabled") or text == "" then
                return
            end
            CommandBuilder.RecordStep{
                command = string.format("tokensay %s %s", token.charid, text),
                text = string.format("%s: %s", displayName, text),
            }
            iconElement.popup = nil
        end,
    }

    return gui.Panel{
        classes = {"bordered", "bg"},
        styles = TokenCommandPopupStyles(),
        flow = "vertical",
        width = 300,
        height = "auto",
        pad = 8,
        borderBox = true,

        gui.Label{
            classes = {"tokenCommandLabel"},
            text = string.format("What should %s say?", displayName),
            bold = true,
            fontSize = 13,
            width = "100%",
            height = "auto",
            bmargin = 4,
        },

        gui.Input{
            placeholderText = "Enter speech...",
            fontSize = 12,
            width = "100%",
            height = 22,
            borderBox = true,
            hasFocus = true,
            editlag = 0.25,
            edit = function(element)
                m_text = element.text
                RefreshAddButton()
            end,
            change = function(element)
                m_text = element.text
                RefreshAddButton()
            end,
        },

        m_addButton,
    }
end

--Open a follow-up popup for a bolt menu entry. The entry's click runs inside
--the context menu item's press event, and assigning the replacement popup
--right there -- while the menu popup that hosts the pressed panel is being
--torn down mid-event -- makes the new popup die immediately (it flashes for
--a frame and vanishes). No other popup in the codebase is opened by that
--swap-in-place pattern; menu entries that lead to a picker close the menu
--and open the picker on a clean frame instead, which is what this does.
local function OpenTokenCommandPopup(iconElement, createPopup)
    iconElement.popup = nil
    dmhub.Schedule(0.1, function()
        if mod.unloaded or iconElement == nil or (not iconElement.valid) then
            return
        end
        if not CommandBuilder.IsActive() then
            return
        end
        iconElement.popup = createPopup()
    end)
end

--The bolt menu's entries for one token.
local function TokenCommandEntries(token)
    local displayName = TokenCommandDisplayName(token)
    local charid = token.charid

    local entries = {
        {
            text = "Focus Token",
            command = string.format("focustoken %s", charid),
            stepText = string.format("Focus %s", displayName),
        },
        {
            text = "Move To...",
            click = function(iconElement)
                iconElement.popup = nil
                CommandBuilder.SelectLocation{
                    prompt = string.format("Click where %s should move to.", displayName),
                    complete = function(loc)
                        CommandBuilder.RecordStep{
                            command = string.format("walktoken %s %d %d %d", charid, loc.x, loc.y, loc.floor),
                            text = string.format("Move %s", displayName),
                        }
                    end,
                }
            end,
        },
    }

    --visibility is a director-side concept; players never toggle it.
    if dmhub.isDM then
        entries[#entries+1] = {
            text = "Make Invisible to Players",
            command = string.format("tokenvisibility %s hide", charid),
            stepText = string.format("Hide %s", displayName),
        }
        entries[#entries+1] = {
            text = "Make Visible to Players",
            command = string.format("tokenvisibility %s show", charid),
            stepText = string.format("Show %s", displayName),
        }
    end

    entries[#entries+1] = {
        text = "Emote...",
        click = function(iconElement)
            OpenTokenCommandPopup(iconElement, function()
                return CreateTokenEmotePopup(iconElement, token)
            end)
        end,
    }
    entries[#entries+1] = {
        text = "Speak...",
        click = function(iconElement)
            OpenTokenCommandPopup(iconElement, function()
                return CreateTokenSpeechPopup(iconElement, token)
            end)
        end,
    }

    return entries
end

TokenHud.RegisterPanel{
    id = "commandBuilderBolt",
    ord = 101, --just after the character panel launcher it sits beside.
    create = function(token, sharedInfo)
        if token.isObject then
            return nil
        end

        --the bolt itself is built lazily on the first activation of command
        --creation mode (CommandBuilder.EnsureLightningIcon); until then this
        --host is a single collapsed panel per token.
        local iconOptions = {
            width = 22,
            height = 22,
            halign = "center",
            valign = "center",
            entries = function(iconElement)
                return TokenCommandEntries(token)
            end,
        }

        local function Sync(element)
            element:SetClass("collapsed", not CommandBuilder.IsActive())
            CommandBuilder.EnsureLightningIcon(element, iconOptions)
        end

        return gui.Panel{
            floating = true,
            halign = "right",
            valign = "bottom",
            --beside the character-panel launcher's corner spot (launcher is
            --hmargin 4 + 30 wide).
            hmargin = 38,
            vmargin = 4,
            width = 30,
            height = 30,
            bgimage = "panels/square.png",
            cornerRadius = 15,
            bgcolor = "#000000cc",
            borderWidth = 1,
            borderColor = "#ffffff77",
            classes = {cond(CommandBuilder.IsActive(), nil, "collapsed")},

            multimonitor = {"commandcreationmode"},
            monitor = function(element)
                Sync(element)
            end,
            create = function(element)
                Sync(element)
            end,
        }
    end,
}

--The shared table of creature hooks other mods register. This file can load before the
--file that documents it, so it creates the table if it does not exist yet.
CreatureHooks = rawget(_G, "CreatureHooks") or {}

--- True when this creature's Stamina is shown somewhere else, so its token gets no Stamina
--- bar of its own. Minions are handled separately; any other case is reported by a mod
--- through a sharesStaminaBar creature hook.
--- @return boolean
function creature:SharesStaminaBar()
    for _, hookSet in pairs(CreatureHooks) do
        if hookSet.sharesStaminaBar ~= nil and hookSet.sharesStaminaBar(self) then
            return true
        end
    end
    return false
end

--Draw Steel version of lifebars.
TokenUI.RegisterStatusBar{
    id = "lifebar",

    --showToAll = true,
    showToGM = function() return dmhub.GetSettingValue("hpbarfordm") end,
    showToController = function() return dmhub.GetSettingValue("hpbarforownplayer") end,
    showToFriends = function() return dmhub.GetSettingValue("hpbarforparty") end,
    showToEnemies = function()
        local display =  dmhub.GetSettingValue("enemystambardisplay") or "none"
        return display ~= "none"
    end,

    height = 9,
    width = 1,
    seek = 10, --bar goes up or down 10 hp /second

    --refresh when the players' monster knowledge changes, so a stamina
    --reveal (Monster Info: third kill, Director reveal, or an Encounter of
    --the Week montage outcome) puts the number on the bar at once.
    monitorGame = function()
        local knowledge = rawget(_G, "MonsterKnowledge")
        if knowledge ~= nil and knowledge.DocumentPath ~= nil then
            return knowledge.DocumentPath()
        end
        return nil
    end,

    tempColor = {
        {
            color = "white",
            gradient = Styles.tempGradient,
        }

    },
    --make the fill color change according to current number of hitpoints.
    fillColor = {
        {
            value = 0.5,
            color = "white",
            gradient = Styles.healthGradient,
        },
        {
            color = "white",
            gradient = Styles.damagedGradient,
        },
    },
    Calculate = function(creature, token)
        if dmhub.GetSettingValue("hpbarsonlyincombat") then
            local q = dmhub.initiativeQueue
            if q == nil or q.hidden then
                return nil
            end
        end

        if creature.minion or creature:SharesStaminaBar() then
            return nil
        end

        local showAs = "val"
        if dmhub.isDM == false then
            local settingVal = dmhub.GetSettingValue("enemystambardisplay")
            if settingVal and #settingVal then showAs = settingVal end
            --Monster Info: once the players know this monster's stamina
            --exactly (third kill, a Director reveal, or a montage outcome
            --such as "You know the Stamina of Goblins"), the bar shows the
            --number whatever the game setting says. rawget: the Draw Steel
            --Core Rules mod may not be loaded.
            local knowledge = rawget(_G, "MonsterKnowledge")
            if showAs ~= "val" and knowledge ~= nil and knowledge.PlayersKnowStaminaExactly(creature, token) then
                showAs = "val"
            end
        end

        return {
            value = creature:CurrentHitpoints(),
            max = creature:MaxHitpoints(),
            temp = creature:TemporaryHitpoints(),
            showAs = showAs,
            width = 1, --math.min(1, math.max(0.25, (max_hp*0.1)/creature:GetCalculatedCreatureSizeAsNumber())),
        }
    end
}


--force a rebuild of token UI.
dmhub.InvalidateTokenUI()