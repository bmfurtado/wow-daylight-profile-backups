-- The backup store: what is kept, when two exports count as the same, and
-- which backups a retention policy lets go. Nothing here calls the game or
-- Daylight UI, so tests/run.lua can run it with plain Lua.
--
-- Saved data (DaylightProfileBackupsDB):
--   v         the format's version
--   settings  { auto, safety, hourly, daily, weekly, monthly }
--   backups   the backups, oldest first
--   texts     [id] = a "!DUI1_" export string: one state one profile was in
--   next      the next text id
--   lastCheck when the profiles were last backed up
--
-- A backup is every saved profile at one moment:
--   t        when it was taken
--   why      "auto", "manual", or what was about to happen ("import", "reset",
--            "pack", "delete", "restore", "change")
--   about    for those: the profile it was about to happen to
--   note     a manual backup's note
--   pin      never pruned (a manual backup never is, pinned or not)
--   profiles [profile name] = its entry
--
-- A profile's entry in a backup points at an export:
--   text     the id of its export in `texts`
--   same     true when the profile hadn't changed since the backup before:
--            it points at the same export
--   changed  otherwise, the parts that differed (nil: its first backup)
--
-- The history is sparse: an export is stored only when a profile differs
-- from its last backup, and dropped once no backup points at it.

local _, ns = ...
ns = ns or {}

local Store = {}
ns.Store = Store

Store.VERSION = 3
Store.HOUR, Store.DAY = 3600, 86400

-- The tiers, finest first. `unit` is one step of the setting (hours, days,
-- weeks, months); `every` is how far apart kept backups are.
Store.TIERS = {
    { key = "hourly", every = 3600, unit = 3600 },
    { key = "daily", every = 86400, unit = 86400 },
    { key = "weekly", every = 7 * 86400, unit = 7 * 86400 },
    { key = "monthly", every = 30 * 86400, unit = 30 * 86400 },
}

Store.DEFAULTS = {
    auto = true,    -- back up at login and once an hour
    safety = true,  -- back up before an import, reset, pack update, delete or restore
    hourly = 24,    -- hours kept at one backup an hour
    daily = 7,      -- days kept at one a day
    weekly = 13,    -- weeks kept at one a week
    monthly = 0,    -- months kept at one a month (0 = off)
}

-- Top-level keys of an export that say where it was made, not what it holds.
-- A profile whose only difference is the screen it was looked at on is the
-- same profile.
Store.IGNORED = { screen = true, full = true }

-- Data from formats 1 and 2 (a history per profile; each version carrying its
-- own text, or pointing at one of the history's blobs) as backups: versions
-- taken within the same few seconds were one check, so they become one backup.
Store.JOIN = 5
local function fromHistories(sv)
    local found = {}
    for name, h in pairs(sv.profiles) do
        if type(h) == "table" and type(h.versions) == "table" then
            for _, v in ipairs(h.versions) do
                local text = type(v) == "table" and (v.text or (type(h.blobs) == "table" and h.blobs[v.blob]))
                if type(text) == "string" and type(v.t) == "number" then
                    found[#found + 1] = { name = name, v = v, text = text }
                end
            end
        end
    end
    table.sort(found, function(a, b) return a.v.t < b.v.t end)
    local ids, last = {}, nil
    for _, f in ipairs(found) do
        local v = f.v
        if not (last and v.t - last.t <= Store.JOIN and last.why == (v.why or "auto") and not last.profiles[f.name]) then
            last = { t = v.t, why = v.why or "auto", note = v.note, pin = v.pin, profiles = {} }
            sv.backups[#sv.backups + 1] = last
        end
        if v.pin then last.pin = true end
        local key = f.name .. "\0" .. f.text
        if not ids[key] then
            ids[key] = sv.next
            sv.texts[sv.next] = f.text
            sv.next = sv.next + 1
        end
        last.profiles[f.name] = { text = ids[key], same = v.same, changed = v.changed }
    end
    sv.profiles = nil
end

function Store.Init(sv)
    if type(sv) ~= "table" then sv = {} end
    if type(sv.settings) ~= "table" then sv.settings = {} end
    for k, d in pairs(Store.DEFAULTS) do
        if type(sv.settings[k]) ~= type(d) then sv.settings[k] = d end
    end
    if type(sv.backups) ~= "table" then sv.backups = {} end
    if type(sv.texts) ~= "table" then sv.texts = {} end
    sv.next = math.max(tonumber(sv.next) or 1, 1)
    for id in pairs(sv.texts) do
        if type(id) == "number" and id >= sv.next then sv.next = id + 1 end
    end
    if type(sv.profiles) == "table" then fromHistories(sv) end
    -- Only what can be read back stays.
    local kept = {}
    for _, b in ipairs(sv.backups) do
        if type(b) == "table" and type(b.t) == "number" and type(b.profiles) == "table" then
            for name, e in pairs(b.profiles) do
                if type(e) ~= "table" or type(sv.texts[e.text]) ~= "string" then b.profiles[name] = nil end
            end
            if next(b.profiles) then kept[#kept + 1] = b end
        end
    end
    table.sort(kept, function(a, b) return a.t < b.t end)
    sv.backups = kept
    sv.v = Store.VERSION
    Store.sv = sv
    Store.Sweep()
    return sv
end

function Store.Settings() return Store.sv.settings end

function Store.Backups() return Store.sv.backups end

function Store.Newest() return Store.sv.backups[#Store.sv.backups] end

-- A profile's entry in the newest backup that holds it, and that backup.
function Store.Head(name)
    local list = Store.sv.backups
    for i = #list, 1, -1 do
        local e = list[i].profiles[name]
        if e then return e, list[i] end
    end
end

-- An entry's export text.
function Store.Text(entry)
    return entry and Store.sv.texts[entry.text] or nil
end

-- Drops the exports no backup points at.
function Store.Sweep()
    local used = {}
    for _, b in ipairs(Store.sv.backups) do
        for _, e in pairs(b.profiles) do used[e.text] = true end
    end
    for id in pairs(Store.sv.texts) do
        if not used[id] then Store.sv.texts[id] = nil end
    end
end

-- The policy as Prune takes it: the tiers switched on, finest first, each
-- { every, keep } in seconds.
function Store.Policy(settings)
    settings = settings or Store.sv.settings
    local out = {}
    for _, tier in ipairs(Store.TIERS) do
        local n = tonumber(settings[tier.key]) or 0
        if n > 0 then out[#out + 1] = { every = tier.every, keep = n * tier.unit } end
    end
    return out
end

-- How far apart automatic backups are at the least: the finest tier's step.
function Store.Step(policy)
    return policy[1] and policy[1].every or Store.HOUR
end

-- Comparing

local function equal(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do
        if not equal(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end
Store.Equal = equal

-- The parts of a profile that differ between two exports, as a sorted list
-- of keys: "general", "positions", "layout", or a module's name. Empty when
-- they hold the same profile.
function Store.Changed(a, b)
    local out, seen = {}, {}
    local function add(k)
        if not seen[k] then seen[k] = true; out[#out + 1] = k end
    end
    for _, k in ipairs({ "general", "positions", "layout" }) do
        if not equal(a[k], b[k]) then add(k) end
    end
    local am, bm = type(a.modules) == "table" and a.modules or {}, type(b.modules) == "table" and b.modules or {}
    for k, v in pairs(am) do
        if not equal(v, bm[k]) then add(k) end
    end
    for k in pairs(bm) do
        if am[k] == nil then add(k) end
    end
    -- Anything else an export may carry one day.
    for k, v in pairs(a) do
        if k ~= "modules" and not Store.IGNORED[k] and not equal(v, b[k]) then add(k) end
    end
    for k in pairs(b) do
        if k ~= "modules" and not Store.IGNORED[k] and a[k] == nil then add(k) end
    end
    table.sort(out)
    return out
end

-- Pruning

-- Which backups a policy keeps. backups is oldest first; returns the kept
-- ones, oldest first, and how many were let go.
--
-- A backup's age picks its tier: the finest one whose window still covers
-- it. Within a tier one backup is kept per step (an hour, a day...), the
-- newest in it, which is the state the profiles ended that step in. Past the
-- last window a backup goes.
--
-- Kept whatever their age: manual backups (there's no rule to thin them by:
-- each was asked for, so only the player deletes one), pinned backups, and
-- the newest one when keepNewest is set, so a long break never empties the
-- list. A manual backup never stands in for a step's own backup either.
-- Inside the finest window, backups taken before a change are all kept,
-- beside that step's automatic one: two imports in one hour leave both
-- states and the hour's own backup.
--
-- offset moves the steps from UTC to local time, so a day ends at midnight.
function Store.Prune(backups, now, policy, keepNewest, offset)
    offset = offset or 0
    local keep, taken = {}, {}
    for i = #backups, 1, -1 do
        local b = backups[i]
        local age = now - b.t
        local tier, index
        for j, p in ipairs(policy) do
            if age <= p.keep then tier, index = p, j; break end
        end
        local yes = b.pin == true or b.why == "manual" or (keepNewest and i == #backups)
        if tier and b.why ~= "manual" then
            local slot = index .. ":" .. math.floor((b.t + offset) / tier.every)
            if index == 1 and b.why ~= "auto" then
                -- Kept beside the step's automatic one, which it doesn't stand in for:
                -- the backup taken before an import mustn't cost the hour's own.
                yes = true
            elseif not taken[slot] then
                taken[slot] = true
                yes = true
            end
        end
        keep[i] = yes or nil
    end
    local out = {}
    for i, b in ipairs(backups) do
        if keep[i] then out[#out + 1] = b end
    end
    return out, #backups - #out
end

function Store.PruneAll(now, offset)
    local kept, gone = Store.Prune(Store.sv.backups, now, Store.Policy(), true, offset)
    Store.sv.backups = kept
    Store.Sweep()
    return gone
end

-- Recording

-- An automatic backup is held back while the newest automatic one is younger
-- than the finest step. Manual backups and the ones before a change are
-- beside the schedule: they neither wait for it nor move it.
function Store.Early(why, time)
    if why ~= "auto" then return false end
    local list = Store.sv.backups
    for i = #list, 1, -1 do
        if list[i].why == "auto" then return time - list[i].t < Store.Step(Store.Policy()) end
    end
    return false
end

-- Adds a backup of the profiles in items, each
--   { name, text = its export string, now = that export as a table,
--     prev = the export of its last backup as a table (nil: none, or unreadable) }.
-- A profile equal to its last backup points at that export; another has its
-- own stored. Returns the backup, or nil when there's nothing to back up or
-- it's an automatic one come too early.
function Store.Record(why, time, items, note, about)
    local sv = Store.sv
    if #items == 0 or Store.Early(why, time) then return nil end
    local backup = { t = time, why = why, note = note, about = about, profiles = {} }
    for _, item in ipairs(items) do
        local head = Store.Head(item.name)
        local changed
        if head and item.prev then changed = Store.Changed(item.prev, item.now) end
        if changed and #changed == 0 then
            backup.profiles[item.name] = { text = head.text, same = true }
        else
            sv.texts[sv.next] = item.text
            backup.profiles[item.name] = { text = sv.next, changed = changed }
            sv.next = sv.next + 1
        end
    end
    sv.backups[#sv.backups + 1] = backup
    return backup
end

-- How many profiles a backup holds, how many of them had changed since the
-- backup before, and how many it was the first backup of.
function Store.Counts(backup)
    local all, changed, first = 0, 0, 0
    for _, e in pairs(backup.profiles) do
        all = all + 1
        if not e.same then
            if e.changed then changed = changed + 1 else first = first + 1 end
        end
    end
    return all, changed, first
end

-- A backup's profile names, A to Z.
function Store.Names(backup)
    local out = {}
    for name in pairs(backup.profiles) do out[#out + 1] = name end
    table.sort(out, function(a, b) return string.lower(a) < string.lower(b) end)
    return out
end

-- A renamed profile is renamed in the backups it's in, so its history stays
-- one line. A backup that already holds the new name (an earlier profile of
-- that name) keeps both: the old one stays under its old name there.
function Store.Rename(old, new)
    if old == new then return end
    for _, b in ipairs(Store.sv.backups) do
        if b.profiles[old] and not b.profiles[new] then
            b.profiles[new], b.profiles[old] = b.profiles[old], nil
        end
        if b.about == old then b.about = new end
    end
end

function Store.Remove(backup)
    local list = Store.sv.backups
    for i, b in ipairs(list) do
        if b == backup then
            table.remove(list, i)
            Store.Sweep()
            return true
        end
    end
    return false
end

-- How many backups there are, how many exports are stored behind them, and
-- those exports' size in bytes.
function Store.Size()
    local texts, bytes = 0, 0
    for _, text in pairs(Store.sv.texts) do
        texts = texts + 1
        bytes = bytes + #text
    end
    return #Store.sv.backups, texts, bytes
end

return Store
