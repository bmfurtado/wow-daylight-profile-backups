-- The plugin's page in Daylight UI's options window (its own section, under
-- Plugins), and the /dui backup command.
--
-- The settings here are kept in this addon's own saved data, not in a
-- Daylight UI profile: the backup policy must not change with the profile it
-- protects, or be rolled back by a restore. Rows read and write them through
-- `get` and `set`, which Daylight UI's rows take (Options/Registry.lua) though
-- API.md doesn't list them for plugins.

local ADDON, ns = ...
if ns.off then return end

local Store, Backups, me = ns.Store, ns.Backups, ns.me
local DUI = _G.DaylightUI
local API = DUI.API

local MODULE = "ProfileBackups"
local PAGE = MODULE .. ".main"
local HEAD, LINE, FOOT = 26, 26, 26
local INDENT = 22       -- how far a backup's profiles sit in from it
-- The second click a delete or a restore asks for, as Daylight UI's own
-- buttons do it (W.Confirm): "Click again" in the warning color for 3
-- seconds, and a double-click's second half doesn't count.
local CONFIRM = 3
local CONFIRM_GAP = 0.25

local function settings() return Backups.Saved().settings end

-- The list: one line per backup, newest first. A click opens a backup: its
-- own actions (pin, delete) show on its line, and its profiles are listed
-- under it, each with an Actions menu (restore, restore as new, copy as text).

local open = setmetatable({}, { __mode = "k" }) -- the backups opened

local function ink(fs, key)
    local c = API.Colors()[key]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

-- A button's words, in its own color again (an armed one is in the warning color).
local function label(button, text)
    local fs = button.text
    if not (fs and fs.SetText) then button:SetText(text) return end
    fs:SetText(text)
    if button.ink then fs:SetTextColor(button.ink[1], button.ink[2], button.ink[3]) end
end

local function warn(button)
    local fs, c = button.text, API.Colors().WARN
    if not (fs and fs.SetText) then button:SetText("Click again") return end
    if not button.ink then button.ink = { fs:GetTextColor() } end
    fs:SetText("Click again")
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

local function said(ok, why)
    if ok == false or ok == nil then Backups.Say("that didn't work: %s.", tostring(why or "no reason given")) end
end

-- What a profile's line says: what changed in it since the backup before.
local function entryText(entry)
    return Backups.ChangedText(entry.changed, entry.same)
end

-- A button that asks for a second click before it acts.
local armed -- { button, backup, name, at }
local WIDTHS = { 76, 104 }
local PIN, LAST = 1, 2

local function confirmed(button, backup, name)
    local now = GetTime()
    if armed and armed.button == button and armed.backup == backup and armed.name == name and now - armed.at <= CONFIRM then
        if now - armed.at < CONFIRM_GAP then return false end
        armed = nil
        return true
    end
    local mine = { button = button, backup = backup, name = name, at = now }
    armed = mine
    warn(button)
    C_Timer.After(CONFIRM, function()
        if armed == mine then
            armed = nil
            Backups.Refresh()
        end
    end)
    return false
end

-- The lines to draw: { backup } for a backup, { backup, name } for a profile in an opened one.
local function rows()
    local out = {}
    local list = Backups.Saved().backups
    for i = #list, 1, -1 do
        local b = list[i]
        out[#out + 1] = { backup = b }
        if open[b] then
            for _, name in ipairs(Store.Names(b)) do out[#out + 1] = { backup = b, name = name } end
        end
    end
    return out
end

local function act(line, index)
    local item = line.item
    if not item then return end
    local b, name, button = item.backup, item.name, line.buttons[index]
    if not name then
        if index == PIN and b.why ~= "manual" then
            b.pin = not b.pin or nil
            Backups.Refresh()
        elseif index == LAST and confirmed(button, b, nil) then
            Store.Remove(b)
            Backups.Refresh()
        end
    else
        -- A profile's actions, in a menu under its button. Restoring over a
        -- profile asks for a second click on its row, as Daylight UI's own
        -- menus do for a delete (the menu's `confirm`).
        local gone = type(DUI.DB) == "table" and type(DUI.DB.Root) == "function"
            and type((DUI.DB.Root().profileData or {})[name]) ~= "table"
        local keys = { "restore", "new", "copy" }
        local values = {
            restore = gone and ("Bring " .. name .. " back") or ("Restore over " .. name),
            new = "Restore as a new profile",
            copy = "Copy as export text",
        }
        API.Menu(button, keys, values, nil, function(key)
            if key == "restore" then
                said(Backups.Restore(name, b))
            elseif key == "new" then
                said(Backups.RestoreAs(name, b))
            elseif key == "copy" then
                Backups.ShowText(name, b)
            end
        end, 220, { confirm = { restore = true } })
    end
end

-- A backup's Pin and Delete, right to left; a profile has one Actions button
-- in Delete's place. Delete turns into "Click again", so that place is as wide
-- as Daylight UI makes a button for those words (the text and 32).

local function makeLine(row, i)
    local line = CreateFrame("Button", nil, row)
    line:SetHeight(LINE)
    line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -HEAD - (i - 1) * LINE)
    line:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    line.glow = line:CreateTexture(nil, "BACKGROUND")
    line.glow:SetAllPoints()
    line.glow:SetColorTexture(1, 1, 1, 0.06)
    line.glow:Hide()
    line.mark = API.Text(line, "body", "LEFT")
    line.mark:SetWidth(14)
    line.lead = API.Text(line, "body", "LEFT")
    line.buttons = {}
    local at = line
    for n = #WIDTHS, 1, -1 do
        local b = API.Button(line, "", 20)
        b:SetWidth(WIDTHS[n])
        if at == line then b:SetPoint("RIGHT", line, "RIGHT", -4, 0) else b:SetPoint("RIGHT", at, "LEFT", -6, 0) end
        b:SetScript("OnClick", function() act(line, n) end)
        line.buttons[n] = b
        at = b
    end
    line.rest = API.Text(line, "small", "LEFT")
    line.rest:SetPoint("LEFT", line.lead, "RIGHT", 10, 0)
    line.rest:SetWordWrap(false)
    line:SetScript("OnEnter", function() if line.item and not line.item.name then line.glow:Show() end end)
    line:SetScript("OnLeave", function() line.glow:Hide() end)
    line:SetScript("OnClick", function()
        local item = line.item
        if not item or item.name then return end
        open[item.backup] = not open[item.backup] or nil
        armed = nil
        Backups.Refresh()
    end)
    return line
end

local function fill(line, item)
    local b, name = item.backup, item.name
    line.item = item
    line.mark:ClearAllPoints()
    line.lead:ClearAllPoints()
    if name then
        -- A profile in an opened backup.
        local entry = b.profiles[name]
        line.mark:Hide()
        line.lead:SetPoint("LEFT", line, "LEFT", 4 + INDENT, 0)
        line.lead:SetText(name)
        ink(line.lead, "VALUE")
        line.rest:SetText(entryText(entry))
        ink(line.rest, entry.same and "LABEL" or "TEXT")
        label(line.buttons[LAST], "Actions")
        line.buttons[PIN]:Hide()
        line.buttons[LAST]:Show()
    else
        line.mark:Show()
        line.mark:SetPoint("LEFT", line, "LEFT", 4, 0)
        line.mark:SetText(open[b] and "-" or "+")
        ink(line.mark, "LABEL")
        line.lead:SetPoint("LEFT", line.mark, "RIGHT", 4, 0)
        line.lead:SetText(Backups.When(b.t))
        ink(line.lead, "VALUE")
        local what = Backups.WhyText(b) .. ": " .. Backups.Summary(b)
        if b.note and b.note ~= "" then what = b.note .. " (" .. what .. ")" end
        -- A manual backup is kept until it's deleted by hand, so it has no pin.
        local manual = b.why == "manual"
        if b.pin and not manual then what = "Pinned. " .. what end
        line.rest:SetText(what)
        local _, changed, first = Store.Counts(b)
        ink(line.rest, (b.pin or manual) and "GOOD" or (changed + first == 0) and "LABEL" or "TEXT")
        -- Its own actions, once it's open.
        label(line.buttons[PIN], b.pin and "Unpin" or "Pin")
        label(line.buttons[LAST], "Delete")
        line.buttons[PIN]:SetShown(open[b] == true and not manual)
        line.buttons[LAST]:SetShown(open[b] == true)
    end
    local edge
    for n = 1, #WIDTHS do
        if line.buttons[n]:IsShown() then edge = line.buttons[n]; break end
    end
    line.rest:ClearAllPoints()
    line.rest:SetPoint("LEFT", line.lead, "RIGHT", 10, 0)
    if edge then line.rest:SetPoint("RIGHT", edge, "LEFT", -8, 0) else line.rest:SetPoint("RIGHT", line, "RIGHT", -4, 0) end
    line:Show()
end

local function build(row)
    local ui = { lines = {} }
    row.backups = ui
    ui.status = API.Text(row, "small", "LEFT")
    ui.status:SetPoint("TOPLEFT", 4, -6)
    ui.status:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    ui.status:SetWordWrap(false)
    ui.empty = API.Text(row, "body", "LEFT")
    ui.empty:SetPoint("TOPLEFT", 4, -HEAD - 4)
    ui.empty:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    ui.foot = API.Text(row, "small", "LEFT")
    ui.foot:SetPoint("BOTTOMLEFT", 4, 4)
    ui.foot:SetPoint("RIGHT", row, "RIGHT", -4, 0)
end

local function update(row)
    local ui = row.backups
    if not ui then return end
    local items = rows()
    ink(ui.status, "LABEL")
    ink(ui.empty, "TEXT")
    ink(ui.foot, "LABEL")
    if not Backups.Working() then
        ui.status:SetText("Daylight UI changed: no new backups are taken.")
        ink(ui.status, "WARN")
    elseif Store.sv.lastCheck then
        ui.status:SetText("Last backup " .. Backups.Ago(Store.sv.lastCheck) .. ". Click a backup to open it.")
    else
        ui.status:SetText("")
    end
    ui.empty:SetShown(#items == 0)
    ui.empty:SetText("Nothing is kept yet. The first backup is taken a little after you log in, or press Back up now.")
    for i, item in ipairs(items) do
        local line = ui.lines[i] or makeLine(row, i)
        ui.lines[i] = line
        fill(line, item)
    end
    for i = #items + 1, #ui.lines do
        ui.lines[i].item = nil
        ui.lines[i]:Hide()
    end
    -- A button waiting for its second click keeps saying so through a redraw.
    -- Only while its line still shows what was clicked: lines are reused as the list changes.
    if armed then
        local item = armed.button:GetParent().item
        if item and item.backup == armed.backup and item.name == armed.name and armed.button:IsShown() then
            warn(armed.button)
        else
            armed = nil
        end
    end
    local count, texts, bytes = Store.Size()
    ui.foot:SetText(string.format("%d backups, holding %d different profile states, %.0f KB.", count, texts, bytes / 1024))
end

local function height()
    return HEAD + math.max(1, #rows()) * LINE + FOOT
end

-- Back up now, from the page's button or /dui backup [note].
local function backUpNow(note)
    local backup = Backups.Take("manual", note ~= "" and note or nil)
    if not backup then
        Backups.Say("nothing to back up yet.")
        return
    end
    Backups.Say("backed up: %s.", Backups.Summary(backup))
end

local function keepRow(key, title, unit, max)
    return {
        type = "slider", label = title, min = 0, max = max, step = 1,
        desc = string.format("How many %s of backups are kept at one per %s. 0 switches this tier off. "
            .. "Backups older than every tier are removed when the next one is taken, except the newest, pinned and manual ones.",
            unit .. "s", key == "hourly" and "hour" or key == "daily" and "day" or key == "weekly" and "week" or "month"),
        get = function() return settings()[key] end,
        set = function(v) settings()[key] = math.floor((tonumber(v) or 0) + 0.5) end,
        default = function() return Store.DEFAULTS[key] end,
    }
end

DUI:RegisterModule(MODULE, {
    plugin = ADDON,
    label = "Profile Backups",
    defaults = {},
    options = { pages = { {
        id = "main", label = "Profile Backups",
        desc = "Backups of all your profiles, taken as you play. A profile that hasn't changed since the last backup takes no room in the next.",
        groups = {
            { label = "Schedule", items = {
                { type = "toggle", label = "Back up as you play",
                  desc = "Backs up every profile a little after you log in and once an hour. "
                      .. "Backups are saved with your other settings when you log out or reload.",
                  get = function() return settings().auto end,
                  set = function(v) settings().auto = v == true end,
                  default = function() return Store.DEFAULTS.auto end },
                { type = "toggle", label = "Back up before a profile is replaced",
                  desc = "Takes a backup of every profile right before an import, a reset, a pack update, a delete or a restore changes one.",
                  get = function() return settings().safety end,
                  set = function(v) settings().safety = v == true end,
                  default = function() return Store.DEFAULTS.safety end },
                keepRow("hourly", "Hourly backups: hours kept", "hour", 72),
                keepRow("daily", "Daily backups: days kept", "day", 60),
                keepRow("weekly", "Weekly backups: weeks kept", "week", 52),
                keepRow("monthly", "Monthly backups: months kept", "month", 36),
            } },
            { label = "Backups", items = {
                { type = "button", label = "Back up now",
                  desc = "Backs up every profile now. A manual backup is kept until you delete it, and doesn't change when the next hourly one is taken.",
                  func = function() backUpNow() end },
                { type = "custom", label = "Backups", build = build, update = update, height = height },
            } },
        },
    } } },
})

me.RegisterCommand("backup", function(rest)
    rest = strtrim(rest or "")
    if rest == "open" then
        local P = DUI.OptionsPanel
        if type(P) == "table" and type(P.Show) == "function" then P.Show(PAGE) end
        return
    end
    if rest == "guide" then
        if not (Backups.ShowGuide and Backups.ShowGuide()) then Backups.Say("the guide can't open right now.") end
        return
    end
    backUpNow(rest)
end, "backup [note]: back up every profile. backup open: the backups page. backup guide: the getting-started guide.")
