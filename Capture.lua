-- Taking backups and putting them back. This is the part that talks to
-- Daylight UI, and it does so only through the API Daylight UI promises to
-- plugins (its API.md, "Profiles", 1.29):
--
--   API.Profiles, API.ExportProfile   the saved profiles, each as export text
--   API.ProfileChanges                the parts two exports differ in
--   me.RestoreProfile, me.AddProfile  an export back over a profile, or as a new one
--   ProfileChanging, ProfileRenamed   before a profile is replaced or deleted; after a rename
--   API.CopyText                      the box an export is copied out of
--   API.RefreshOptions, API.IsOptionsShown, API.OpenOptions

local ADDON, ns = ...
local Store = ns.Store

local Backups = {}
ns.Backups = Backups

local DUI = _G.DaylightUI
local API = DUI and DUI.API
if not (API and API.major == 1 and type(DUI.RegisterPlugin) == "function") then
    ns.off = true
    return
end

local plugin = DUI:RegisterPlugin(ADDON, {
    needs = { 1, 29 },
    icon = "Interface\\AddOns\\" .. ADDON .. "\\icon.png",
    color = "ffffff", -- the icon carries its own colors; white leaves them as drawn
    short = "Backups",
    blurb = "A history of your profiles, to undo a bad import or a lost setting.",
})
if type(plugin) == "table" and plugin.off then
    ns.off = true
    return
end

local me = API.For(ADDON)
ns.me = me

Backups.FIRST_CHECK = 20  -- seconds after login before the first compare
Backups.TICK = 60         -- how often it looks whether a compare is due

local function say(text, ...)
    text = select("#", ...) > 0 and string.format(text, ...) or text
    print("|cffffb347Profile Backups:|r " .. text)
end
Backups.Say = say

local function saved()
    if not Store.sv or Store.sv ~= _G.DaylightProfileBackupsDB then
        _G.DaylightProfileBackupsDB = Store.Init(_G.DaylightProfileBackupsDB)
    end
    return Store.sv
end
Backups.Saved = saved

-- Seconds from UTC to local time, so a day's backups end at midnight here.
local function offset()
    local now = time()
    local ok, utc = pcall(function() return time(date("!*t", now)) end)
    return ok and type(utc) == "number" and (now - utc) or 0
end

local function refresh()
    if API.IsOptionsShown() then API.RefreshOptions() end
end
Backups.Refresh = refresh

-- One profile's export, ready for Store.Record, or nil when it couldn't be
-- exported. The Edit Mode layout can't always be read (another character's
-- own layout, or before the game hands its layouts over). Unreadable isn't
-- gone: Daylight UI keeps the one in the last export, passed as `like`.
local function exportOf(name)
    local last = Store.Text(Store.Head(name))
    local text = API.ExportProfile(name, last)
    if type(text) ~= "string" then return nil end
    local item = { name = name, text = text }
    local changes = last and API.ProfileChanges(last, text)
    if type(changes) == "table" then
        item.changed = {}
        for i, part in ipairs(changes) do
            item.changed[i] = part.key
            Store.Label(part.key, part.label)
        end
    end
    return item
end

-- Takes a backup: every saved profile as it is now. why: "auto", "manual",
-- or what is about to happen to the profile `about`. Returns the backup, or
-- nil (an automatic one come too early, or no profiles yet).
function Backups.Take(why, note, about)
    local sv = saved()
    why = why or "auto"
    local at = time()
    if Store.Early(why, at) then return nil end
    local items = {}
    for _, name in ipairs((API.Profiles())) do
        local item = exportOf(name)
        if item then items[#items + 1] = item end
    end
    local backup = Store.Record(why, at, items, note, about)
    if not backup then return nil end
    Store.PruneAll(at, offset())
    sv.lastCheck = at
    refresh()
    return backup
end

-- The schedule

local started = GetTime and GetTime() or 0

local function tick()
    if ns.off or not Store.sv then return end
    if not Store.Settings().auto then return end
    if InCombatLockdown and InCombatLockdown() then return end
    if GetTime and GetTime() - started < Backups.FIRST_CHECK then return end
    -- Due an hour (the finest step) after the last automatic backup; Take holds an early one back.
    Backups.Take("auto")
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == ADDON then
        saved()
    elseif event == "PLAYER_LOGIN" then
        started = GetTime()
        local function run()
            local ok, err = pcall(tick)
            if not ok and not Backups.tickError then
                Backups.tickError = true
                say("a backup check failed: %s", tostring(err))
            end
        end
        C_Timer.After(Backups.FIRST_CHECK + 1, run)
        C_Timer.NewTicker(Backups.TICK, run)
    end
end)

-- Before Daylight UI changes a profile

-- The reasons Daylight UI gives that have words of their own (Backups.WHY).
local KNOWN = { import = true, pack = true, reset = true, setup = true, delete = true, restore = true }

-- Sent while the profile still holds what it held. A restore made from here
-- is always backed up first, so it can itself be undone; anything else only
-- with that switch on.
me.On("ProfileChanging", function(name, why, by)
    if not Store.sv then return end
    if not (by == ADDON and why == "restore") and not Store.Settings().safety then return end
    Backups.Take(KNOWN[why] and why or "change", nil, name)
end)

-- A renamed profile keeps its history.
me.On("ProfileRenamed", function(old, new)
    if not Store.sv then return end
    Store.Rename(old, new)
    refresh()
end)

-- Putting a backup back

-- One profile of a backup, over the profile of that name. Everything as it
-- is now is backed up first (ProfileChanging, above), so a restore can itself
-- be undone. A profile that's gone is made again. Returns true, or false and
-- a reason.
function Backups.Restore(name, backup)
    local text = Store.Text(backup.profiles[name])
    if not text then return false, "the backup can't be read" end
    local ok, what = me.RestoreProfile(name, text)
    if not ok then return false, what end
    local when = Backups.When(backup.t)
    if what == "new" then
        say("the profile %s is back, as it was on %s. Choose it on the Profiles page.", name, when)
    elseif what == "layout" then
        -- Daylight UI only writes the Edit Mode layout of the profile in use.
        say("%s is back as it was on %s, except its Edit Mode layout: restore it while using that profile to bring the layout back too.",
            name, when)
    elseif what ~= "reload" then
        say("%s is back as it was on %s.", name, when)
    end
    refresh()
    return true
end

-- One profile of a backup, as a new profile beside the others. Returns its
-- name, or nil and a reason.
function Backups.RestoreAs(name, backup)
    local text = Store.Text(backup.profiles[name])
    if not text then return nil, "the backup can't be read" end
    local max = API.PROFILE_NAME_MAX
    local stamp = date("%d %b %H:%M", backup.t)
    local made, whyNot
    for i = 1, 20 do
        local tail = " " .. stamp .. (i > 1 and (" " .. i) or "")
        made, whyNot = me.AddProfile(string.sub(name, 1, math.max(1, max - #tail)) .. tail, text)
        if made then break end
    end
    if not made then return nil, whyNot end
    say("made the profile %s. Choose it on the Profiles page.", made)
    refresh()
    return made
end

-- One profile of a backup as export text, in Daylight UI's copy box (in chat when that can't open).
function Backups.ShowText(name, backup)
    local title = "Backup of " .. name
    local hint = string.format("The profile %s as it was on %s. Ctrl+C to copy; import it on the Profiles page.", name, Backups.When(backup.t))
    local export = Store.Text(backup.profiles[name]) or ""
    if not API.CopyText(title, hint, export) then say("%s: %s", title, export) end
end

-- Words

Backups.WHY = {
    auto = "Automatic", manual = "Manual", import = "Before an import into %s", pack = "Before a pack update of %s",
    reset = "Before a reset of %s", setup = "Before the setup guide changed %s", delete = "Before %s was deleted", restore = "Before a restore of %s",
    change = "Before a change to %s",
}

-- Why a backup was taken.
function Backups.WhyText(backup)
    local text = Backups.WHY[backup.why] or tostring(backup.why)
    return (string.gsub(text, "%%s", function() return backup.about or "a profile" end))
end

-- What a backup holds next to the one before it, in a few words.
function Backups.Summary(backup)
    local all, changed, first = Store.Counts(backup)
    local profiles = all == 1 and "1 profile" or (all .. " profiles")
    if first == all then return profiles end
    local moved = changed + first
    if moved == 0 then return profiles .. ", no changes" end
    if moved == 1 then
        for name, e in pairs(backup.profiles) do
            if not e.same then return string.format("%s, %s %s", profiles, name, e.changed and "changed" or "is new") end
        end
    end
    return string.format("%s, %d changed", profiles, moved)
end

function Backups.When(t) return date("%d %b %Y %H:%M", t) end

function Backups.Ago(t)
    local s = math.max(0, time() - t)
    if s < 90 then return "just now" end
    if s < 5400 then return string.format("%d min ago", math.floor(s / 60 + 0.5)) end
    if s < 2 * Store.DAY then return string.format("%d h ago", math.floor(s / 3600 + 0.5)) end
    return string.format("%d days ago", math.floor(s / Store.DAY + 0.5))
end

-- What a backup holds next to the one before it: nothing new, or the parts
-- that changed, under the names Daylight UI gave them.
function Backups.ChangedText(changed, same)
    if same then return "No changes" end
    if type(changed) ~= "table" then return "First backup" end
    local out = {}
    for i, key in ipairs(changed) do out[i] = Store.Label(key) end
    table.sort(out)
    if #out > 4 then
        return string.format("%s, %s, %s and %d more", out[1], out[2], out[3], #out - 3)
    end
    return table.concat(out, ", ")
end
