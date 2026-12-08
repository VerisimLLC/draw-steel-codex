local mod = dmhub.GetModLoading()

--[[
    BERoundTrip: the Block Editor's round-trip check (/blockroundtrip). It
    opens every record a host lists as blocks and saves it back without an
    edit; each must come back identical. "/blockroundtrip forced" saves every
    piece through its writer as if edited, to test that writers keep the
    fields they do not show.

    The report also counts how many records open with every step read by a
    real block (no Advanced block).
]]

--- @class BERoundTrip
BERoundTrip = {}

--- What /blockroundtrip found, totalled over every record it checked.
--- @class BERoundTripReport
--- @field total integer records checked
--- @field identical integer records that saved back identical
--- @field allBlocks integer records that opened with no Advanced block
--- @field allRead integer of those, records with nothing a block left unread (BlockDecl.unread)
--- @field blocks table<string, integer> how many of each block were opened
--- @field locked table<string, integer> how many records had each header slot locked
--- @field failures {name: string, where: string, diff: string}[]
--- @field groups table<string, {total: integer, identical: integer, allBlocks: integer}>

--how many differences the report spells out.
local REPORT_DIFFS = 5

--- The hosts the check covers: those that list their records.
--- @return BlockHost[]
local function Hosts()
    local result = {}
    for _, host in ipairs(Block.All("host")) do
        --- @cast host BlockHost
        if host.records ~= nil and host.fields ~= nil then
            result[#result + 1] = host
        end
    end
    return result
end

--- The first record of any host with this name (any case), and its host.
--- @param name string
--- @return table|nil record, BlockHost|nil host
function BERoundTrip.Find(name)
    local wanted = string.lower(name)
    for _, host in ipairs(Hosts()) do
        local ok, records = pcall(host.records)
        for _, entry in ipairs(ok and records or {}) do
            local recordName = rawget(entry.record, "name")
            if type(recordName) == "string" and string.lower(recordName) == wanted then
                return entry.record, host
            end
        end
    end
    return nil, nil
end

--- Whether a list (or anything inside it) holds an Advanced block, and
--- whether it holds saved text no block reads (BlockDecl.unread).
--- @param list BlockInstance[]|nil
--- @param advancedBlock string|nil
--- @return boolean advanced, boolean unread
local function Scan(list, advancedBlock)
    local advanced, unread = false, false
    Block.EachInstance(list, function(instance)
        local decl = Block.GetBlock(instance.block)
        if instance.block == advancedBlock then
            advanced = true
        elseif decl ~= nil and decl.unread then
            unread = true
        end
    end)
    return advanced, unread
end

--- How many of each block a list holds, inside other blocks too.
--- @param list BlockInstance[]|nil
--- @return table<string, integer>
local function Counts(list)
    local counts = {}
    Block.EachInstance(list, function(instance)
        counts[instance.block] = (counts[instance.block] or 0) + 1
    end)
    return counts
end

--- Checks one record and adds it to the report.
--- @param host BlockHost
--- @param entry {record: table, where: string, group?: string}
--- @param forced? boolean
--- @param report BERoundTripReport
local function CheckRecord(host, entry, forced, report)
    local ability = entry.record
    report.total = report.total + 1
    local groupId = entry.group or string.match(entry.where or "", "^([^/]+)") or "other"
    local group = report.groups[groupId]
    if group == nil then
        group = { total = 0, identical = 0, allBlocks = 0 }
        report.groups[groupId] = group
    end
    group.total = group.total + 1
    local ok, model = pcall(BERecordCache.Open, ability, host, BERecordCache.FindPartner(ability, host))
    local same, diff = false, nil
    if ok then
        local saveOk, result, resultDiff = pcall(BERecordCache.SavesUnchanged, model, ability, host, forced)
        if saveOk then
            same, diff = result, resultDiff
        else
            diff = { error = tostring(result) }
        end
        local advanced, unread = Scan(model.blocks, host.advancedBlock)
        if not advanced then
            report.allBlocks = report.allBlocks + 1
            group.allBlocks = group.allBlocks + 1
            if not unread then
                report.allRead = report.allRead + 1
            end
        end
        for blockId, count in pairs(Counts(model.blocks)) do
            report.blocks[blockId] = (report.blocks[blockId] or 0) + count
        end
        for slotId, _ in pairs(model.locked or {}) do
            report.locked[slotId] = (report.locked[slotId] or 0) + 1
        end
    else
        diff = { error = tostring(model) }
    end
    if same then
        report.identical = report.identical + 1
        group.identical = group.identical + 1
    else
        report.failures[#report.failures + 1] = {
            name = tostring(rawget(ability, "name")),
            where = entry.where,
            diff = string.sub(json(diff), 1, 400),
        }
    end
end

--- Runs the check over every host that lists its records.
--- @param forced? boolean save every piece through its writer
--- @return BERoundTripReport
function BERoundTrip.Run(forced)
    --- @type BERoundTripReport
    local report = { total = 0, identical = 0, allBlocks = 0, allRead = 0, blocks = {}, locked = {}, failures = {}, groups = {} }
    local hosts = Hosts()
    if #hosts == 0 then
        dmhub.Error("BlockEditor: no host lists its records for the round trip.")
        return report
    end
    for _, host in ipairs(hosts) do
        local listed, records = pcall(host.records)
        for _, entry in ipairs(listed and records or {}) do
            CheckRecord(host, entry, forced, report)
        end
    end
    return report
end

--- The report as lines of text.
--- @param report BERoundTripReport from BERoundTrip.Run
--- @param forced boolean
--- @return string
function BERoundTrip.Describe(report, forced)
    local lines = {
        string.format("Block Editor round trip%s: %d of %d records save back identical; %d open with every step as a block (%d of them with all their saved text read too).",
            forced and " (forced through the writers)" or "", report.identical, report.total, report.allBlocks, report.allRead),
    }
    --one line per group (a data table, or another source of records), largest first.
    local groups = {}
    for groupId, group in pairs(report.groups or {}) do
        groups[#groups + 1] = { id = groupId, group = group }
    end
    table.sort(groups, function(first, second) return first.group.total > second.group.total end)
    for _, entry in ipairs(groups) do
        local group = entry.group
        lines[#lines + 1] = string.format("  %s: %d of %d identical, %d fully as blocks", entry.id, group.identical, group.total, group.allBlocks)
    end
    local used = {}
    for blockId, count in pairs(report.blocks or {}) do
        used[#used + 1] = { id = blockId, count = count }
    end
    table.sort(used, function(first, second) return first.count > second.count end)
    local usedText = {}
    for i, entry in ipairs(used) do
        usedText[i] = string.format("%s %d", entry.id, entry.count)
    end
    if #usedText > 0 then
        lines[#lines + 1] = "Blocks opened: " .. table.concat(usedText, ", ")
    end
    local locked = {}
    for slotId, count in pairs(report.locked) do
        locked[#locked + 1] = string.format("%s %d", slotId, count)
    end
    if #locked > 0 then
        table.sort(locked)
        lines[#lines + 1] = "Header slots shown but not written (their writer failed, or what it wrote did not read back the same): " .. table.concat(locked, ", ")
    end
    for i, failure in ipairs(report.failures) do
        if i > REPORT_DIFFS then
            lines[#lines + 1] = string.format("... and %d more.", #report.failures - REPORT_DIFFS)
            break
        end
        lines[#lines + 1] = string.format("Changed: %s (%s): %s", failure.name, failure.where, failure.diff)
    end
    return table.concat(lines, "\n")
end

Commands.RegisterMacro{
    name = "blockroundtrip",
    summary = "check every record the Block Editor lists saves back unchanged (developers)",
    doc = "Usage: /blockroundtrip [forced]\nOpens every record the Block Editor's hosts list as blocks and saves it back without an edit, and reports how many come back identical and how many open with every step as a block. \"forced\" saves every piece through its writer as if edited. Developer mode only.",
    command = function(str)
        if not BlockEditor.SimpleEnabled() then
            dmhub.Log("The Block Editor is in development: turn on developer mode and the Block Editor setting (Settings > General) to run its checks.")
            return
        end
        local forced = trim(str or "") == "forced"
        local text = BERoundTrip.Describe(BERoundTrip.Run(forced), forced)
        dmhub.Log(text)
    end,
}
