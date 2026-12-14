-- The plugin's getting-started guide, in Daylight UI's setup guide window
-- (API.md, "Your own setup guide"). Shown once per account after Daylight UI
-- itself is set up; `/dui backup guide` and General > Plugins open it again.
--
-- The two switches on it are buttons, not the guide's own settings rows:
-- those rows draft a profile's settings, and this plugin's are kept outside
-- profiles (Options.lua says why). So a click here acts at once, and closing
-- the guide doesn't take it back.

local ADDON, ns = ...
if ns.off then return end

local Store, Backups, me = ns.Store, ns.Backups, ns.me
local DUI = _G.DaylightUI
local API = DUI.API

if type(me.AddInstaller) ~= "function" then return end

local ROW, GAP = 26, 6
local SWITCH = 70

local function settings() return Backups.Saved().settings end

local function ink(fs, key)
    local c = API.Colors()[key]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

local function say(button, text)
    local fs = button.text
    if fs and fs.SetText then fs:SetText(text) else button:SetText(text) end
end

-- One line: a name on the left, its value or switch on the right.
local function line(holder, i, name)
    local f = CreateFrame("Frame", nil, holder)
    f:SetHeight(ROW)
    f:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -(i - 1) * (ROW + GAP))
    f:SetPoint("RIGHT", holder, "RIGHT", 0, 0)
    f.name = API.Text(f, "body", "LEFT")
    f.name:SetPoint("LEFT", f, "LEFT", 0, 0)
    f.name:SetText(name)
    ink(f.name, "LABEL")
    return f
end

local function height(n) return n * ROW + (n - 1) * GAP end

-- The two switches of the Schedule group.
local SWITCHES = {
    { "auto", "Back up as you play" },
    { "safety", "Back up before a profile is replaced" },
}

local function buildSwitches(holder)
    local shown = {}
    for i, s in ipairs(SWITCHES) do
        local f = line(holder, i, s[2])
        local b = API.Button(f, "", 22)
        b:SetWidth(SWITCH)
        b:SetPoint("RIGHT", f, "RIGHT", 0, 0)
        b:SetScript("OnClick", function()
            settings()[s[1]] = not settings()[s[1]]
            holder.Refresh()
            Backups.Refresh()
        end)
        shown[i] = b
    end
    holder.Refresh = function()
        for i, s in ipairs(SWITCHES) do say(shown[i], settings()[s[1]] and "On" or "Off") end
    end
    holder.Refresh()
    return height(#SWITCHES)
end

-- The four tiers as they are set now.
local TIERS = {
    { "hourly", "One an hour, for", "hour" },
    { "daily", "One a day, for", "day" },
    { "weekly", "One a week, for", "week" },
    { "monthly", "One a month, for", "month" },
}

local function span(n, unit)
    if n <= 0 then return "Off" end
    return n .. " " .. unit .. (n == 1 and "" or "s")
end

local function buildTiers(holder)
    local shown = {}
    for i, t in ipairs(TIERS) do
        local f = line(holder, i, t[2])
        local v = API.Text(f, "body", "RIGHT")
        v:SetPoint("RIGHT", f, "RIGHT", 0, 0)
        shown[i] = v
    end
    holder.Refresh = function()
        for i, t in ipairs(TIERS) do
            local n = tonumber(settings()[t[1]]) or 0
            shown[i]:SetText(span(n, t[3]))
            ink(shown[i], n > 0 and "VALUE" or "OFF")
        end
    end
    holder.Refresh()
    return height(#TIERS)
end

local function backUp()
    if Backups.Take("manual", "From the guide") then return "Backed up" end
    return "Nothing to back up yet"
end

Backups.GUIDE = {
    version = 1,
    account = true, -- the backups are the account's, so is having read this
    pages = {
        { title = "Welcome",
          desc = "A history of your profiles.",
          text = "Profile Backups keeps copies of your Daylight UI profiles as you play, so a bad import, "
              .. "a reset or a setting you can't find again can be undone.\n\n"
              .. "A backup holds every profile you have, each as the same export text the Profiles page makes. "
              .. "A profile that hasn't changed since the backup before takes no room in the next one.\n\n"
              .. "Its settings are the same on every character and in every profile. "
              .. "The next pages go through them." },
        { title = "When",
          desc = "When a backup is taken.",
          text = "As you play: a little after you log in, then once an hour.\n\n"
              .. "Before a change: right before an import, a reset, a pack update, a delete or a restore "
              .. "replaces a profile, whatever the hour.\n\n"
              .. "When you ask: the page's Back up now button, or /dui backup with a note of your own. "
              .. "These are kept until you delete them.\n\n"
              .. "Backups are written to disk with your other settings, when you log out or reload. "
              .. "Nothing is taken while the game is closed.",
          build = buildSwitches },
        { title = "How long",
          desc = "How long backups are kept.",
          text = "Recent backups are kept close together, older ones further apart. "
              .. "Each of the four tiers keeps the newest backup of every hour, day, week or month, "
              .. "for as long as you set. Set a tier to 0 to switch it off.\n\n"
              .. "A backup older than every tier is removed, except the newest one, any you pinned "
              .. "and any you took yourself. Inside the hourly tier, the backups taken before a change are all kept.\n\n"
              .. "Now:",
          build = buildTiers },
        { title = "Restore",
          desc = "Getting a profile back.",
          text = "Open Daylight UI's options and pick Backups under Plugins, or type /dui backup open.\n\n"
              .. "The list has one line per backup, newest first. Click one to open it: Pin keeps it "
              .. "whatever its age, Delete removes it on a second click.\n\n"
              .. "Under it, each profile says what had changed, and its Actions menu can restore it over "
              .. "the profile of that name, restore it as a new profile beside the others, or copy its export text. "
              .. "Everything is backed up first, so a restore can itself be undone.\n\n"
              .. "Take one now if you like:",
          buttons = { { text = "Back up now", onClick = backUp, main = true } } },
    },
}

me.AddInstaller(Backups.GUIDE)

-- Opens the guide again. False when Daylight UI's window is busy.
function Backups.ShowGuide()
    if type(me.ShowInstaller) ~= "function" then return false end
    return me.ShowInstaller()
end
