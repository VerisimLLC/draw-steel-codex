local mod = dmhub.GetModLoading()

--- @class CharacterSkillChoice:CharacterChoice
--- @field new fun(o?: table): CharacterSkillChoice
--- @field name string Display name ("Skill").
--- @field description string Prompt shown to the player.
--- @field categories string[] Skill category ids to filter available skills; empty means all categories.
--- @field individualSkills string[] Specific skill ids available for selection (overrides categories if non-empty).
--- @field numChoices number|string|table Number of skills the player may choose.
CharacterSkillChoice = RegisterGameType("CharacterSkillChoice", "CharacterChoice")

CharacterSkillChoice.name = "Skill"
CharacterSkillChoice.description = "Choose a Skill"
CharacterSkillChoice.categories = {}
CharacterSkillChoice.individualSkills = {}
CharacterSkillChoice.numChoices = 1

function CharacterSkillChoice.Create(options)
	local result = CharacterSkillChoice.new{
		guid = dmhub.GenerateGuid(),
	}

    for k,v in pairs(options or {}) do
        result[k] = v
    end

    return result
end

local g_allCache = {}
local g_tagCache = {}
local g_optCache = {}
--Bumped on every table refresh so GetSkillFeatures rebuilds: a skill added after a
--choice first built its list (homebrew, or a module merged after load) is otherwise never granted.
local g_skillsVersion = 0

dmhub.RegisterEventHandler("refreshTables", function(keys)
    g_allCache = {}
	g_tagCache = {}
    g_optCache = {}
    g_skillsVersion = g_skillsVersion + 1
    --Creature.lua's handler cleared heroes' cached modifiers before this one ran; clear
    --them again in case a hero was rebuilt in between from the old skill list.
    local creatureCache = rawget(_G, "CreatureCache")
    if creatureCache ~= nil then
        creatureCache.Reset()
    end
end)

function CharacterSkillChoice:HasFilters()
    local cats = self:try_get("categories")
    local ind = self:try_get("individualSkills")
    return (cats ~= nil and next(cats) ~= nil) or (ind ~= nil and next(ind) ~= nil)
end

function CharacterSkillChoice:_cache()
	if self:HasFilters() then
		if g_tagCache[self] ~= nil and g_optCache[self] ~= nil then return end
	else
		if #g_allCache > 0 then return end
	end

    local all = {}
    local tags = {}
    local options = {}

	local skillsTable = dmhub.GetTableVisible(Skill.tableName)
	for k,skill in pairs(skillsTable) do
        all[#all+1] = {
            id = k,
            text = skill.name,
            description = skill:try_get("description"),
            unique = true, --this means there will be checking in the builder so if we already have this id selected somewhere it won't be shown here.
        }
		if (not skill:try_get("hidden", false)) and (self.categories[skill.category] or self.individualSkills[k]) then
			tags[#tags+1] = {
				id = k,
				text = skill.name,
                description = skill:try_get("description"),
				unique = true, --this means there will be checking in the builder so if we already have this id selected somewhere it won't be shown here.
			}
            options[#options+1] = {
                guid = k,
                name = skill.name,
                description = skill:try_get("description"),
                unique = true,
            }
		end
	end

    g_allCache = all
	g_tagCache[self] = tags
    g_optCache[self] = options
end

function CharacterSkillChoice:Choices(numOption, existingChoices, creature)
    if not self:HasFilters() then
        if #g_allCache == 0 then self:_cache() end
        return g_allCache
    end
	if g_tagCache[self] == nil then self:_cache() end
	return g_tagCache[self]
end

function CharacterSkillChoice:GetOptions(choices)
    if not self:HasFilters() then
        if #g_allCache == 0 then self:_cache() end
        return g_allCache
    end
    if g_optCache[self] == nil then self:_cache() end
    return g_optCache[self]
end

function CharacterSkillChoice:GetDescription()
    local function formatProperList(items)
        local count = #items
        table.sort(items)

        if count == 0 then
            return ""
        elseif count == 1 then
            return items[1]
        elseif count == 2 then
            return items[1] .. " or " .. items[2]
        else
            -- 3 or more - use Oxford comma
            local allButLast = {}
            for i = 1, count - 1 do
                allButLast[i] = items[i]
            end
            return table.concat(allButLast, ", ") .. ", or " .. items[count]
        end
    end

    local numChoices = self.numChoices or 1
    local cats = {}
    for k,_ in pairs(self:try_get("categories", {})) do
        cats[#cats+1] = k:sub(1,1):upper() .. k:sub(2)
    end
    local skillsTable = dmhub.GetTableVisible(Skill.tableName)
    local ind = {}
    for k,_ in pairs(self:try_get("individualSkills", {})) do
        local s = skillsTable[k]
        if s then
            ind[#ind+1] = s.name
        end
    end

    local desc = string.format("Choose %d skill%s from", numChoices, numChoices > 1 and "s" or "")
    if #cats > 0 then
        desc = string.format("%s the %s skill group%s", desc, formatProperList(cats), #cats > 1 and "s" or "")
    end
    if #ind > 0 then
        if #cats > 0 then desc = desc .. " or" end
        desc = string.format("%s the skill%s %s", desc, #ind > 1 and "s" or "", formatProperList(ind))
    end

	return desc .. "." --self.description
end

function CharacterSkillChoice:NumChoices(creature)
	return self.numChoices
end

function CharacterSkillChoice:CanRepeat()
	return false
end

local g_hit = 0
local g_miss = 0

function CharacterSkillChoice:GetSkillFeatures()
    --One feature per skill this choice allows, each granting that skill. Cached until the
    --skills table refreshes or the choice's categories or individual skills change.
    if self:try_get("_tmp_skillFeatures") ~= nil
        and self:try_get("_tmp_skillFeaturesVersion") == g_skillsVersion
        and dmhub.DeepEqual(self:try_get("_tmp_skillFeaturesKey"), self.categories)
        and dmhub.DeepEqual(self:try_get("_tmp_skillFeaturesIndividualKey"), self.individualSkills) then
        g_hit = g_hit + 1
        return self._tmp_skillFeatures
    end

    self._tmp_skillFeaturesVersion = g_skillsVersion
    self._tmp_skillFeaturesKey = table.shallow_copy(self.categories)
    self._tmp_skillFeaturesIndividualKey = table.shallow_copy(self.individualSkills)

    --a new list of new features, never reusing the old ones: heroes' cached modifiers
    --hold these objects, so rewriting one in place could grant a hero the wrong skill.
    local skillFeatures = {}
    local hasFilters = self:HasFilters()
    local skillsTable = dmhub.GetTable(Skill.tableName)
    for k,skill in pairs(skillsTable) do
        if (not skill:try_get("hidden", false)) and (not hasFilters or self.categories[skill.category] or self.individualSkills[k]) then
            local feature = DeepCopy(MCDMImporter.GetStandardFeature("Skill"))
            feature.id = k
            feature.guid = k
            feature.name = skill.name
            feature.modifiers[1].name = skill.name
            feature.modifiers[1].skills = {[k] = true}
            feature.modifiers[1].sourceguid = self.guid

            skillFeatures[#skillFeatures+1] = feature
        end
    end

    self._tmp_skillFeatures = skillFeatures
    return skillFeatures
end

function CharacterSkillChoice:FillChoice(choices, result)
	local choiceidList = choices[self.guid]
	if choiceidList == nil then
		return
	end

    local skillFeatures = self:GetSkillFeatures()
    for _,choiceid in ipairs(choiceidList) do
        for _,f in ipairs(skillFeatures) do
            if f.guid == choiceid then
                f:FillChoice(choices, result)
            end
        end
    end
end

function CharacterSkillChoice:FillFeaturesRecursive(choices, result)
	result[#result+1] = self

	local choiceidList = choices[self.guid]
	if choiceidList == nil then
		return
	end
    
    local skillFeatures = self:GetSkillFeatures()
    for _,choiceid in ipairs(choiceidList) do
        for _,f in ipairs(skillFeatures) do
            if f.guid == choiceid then
                f:FillFeaturesRecursive(choices, result)
            end
        end
    end
end

function CharacterSkillChoice:VisitRecursive(fn)
	fn(self)
end

function CharacterSkillChoice:CreateEditor(classOrRace, params)
	params = params or {}

    local resultPanel

    resultPanel = {
        width = "100%",
        height = "auto",
        flow = "vertical",

        gui.Panel{
            classes = {"formStackedRow"},
            gui.Label{
                classes = {"formStacked"},
                text = "# Skills:",
            },
            gui.Input{
                classes = {"formStacked"},
                text = tostring(self.numChoices),
                characterLimit = 2,

                change = function(element)
                    local n = math.max(1, round(tonumber(element.text) or self.numChoices))
                    self.numChoices = n
                    resultPanel:FireEvent("change")
                end,
            }
        },

        gui.Panel{
            classes = {"formStackedRow"},
            gui.Label{
                classes = {"formStacked"},
                text = "Skills:",
            },
            gui.Multiselect{
                classes = {"formStacked"},
                width = "98%",
                addItemText = "Add Skills...",
                options = (function()
                    local result = {}
                    for _,v in pairs(Skill.categoriesById) do
                        local entry = DeepCopy(v)
                        entry.text = string.format("%s Skill Group", entry.text)
                        entry.ord = "A-" .. entry.text
                        result[#result+1] = entry
                    end
                    local skillTable = dmhub.GetTable(Skill.tableName)
                    for k,v in pairs(skillTable) do
                        if not v:try_get("hidden", false) then
                            result[#result+1] = {
                                id = k,
                                text = v.name,
                                ord = "B-" .. v.name,
                            }
                        end
                    end
                    table.sort(result, function(a,b) return a.ord < b.ord end)
                    return result
                end)(),
                value = (function()
                    local v = {}
                    for k in pairs(self.categories) do v[k] = true end
                    for k in pairs(self.individualSkills) do v[k] = true end
                    return v
                end)(),
                change = function(element, value)
                    local newCats, newSkills = {}, {}
                    for id,_ in pairs(value) do
                        if Skill.categoriesById[id] then
                            newCats[id] = true
                        else
                            newSkills[id] = true
                        end
                    end
                    self.categories = newCats
                    self.individualSkills = newSkills
                    resultPanel:FireEvent("change")
                end,
            },
        },
    }

    for k,v in pairs(params) do
        resultPanel[k] = v
    end

    resultPanel = gui.Panel(resultPanel)

    return resultPanel
end

CharacterChoice.RegisterChoice{
    id = "skill",
    text = "Choice of a Skill",
    type = CharacterSkillChoice,
}