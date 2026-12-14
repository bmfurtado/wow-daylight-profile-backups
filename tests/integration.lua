-- Runs the whole plugin against Daylight UI inside Daylight UI's own headless
-- test harness (its tests/stub.lua, a fake game client). Needs a checkout of
-- DaylightUI and LuaJIT. From the DaylightUI checkout's root:
--
--   DPB_DIR=<this addon's folder> luajit <this addon's folder>/tests/integration.lua
--
-- The plugin itself uses only Daylight UI's promised API (1.29, "Profiles");
-- these tests set profiles up and look at the result through Daylight UI's
-- own tables, so they need a checkout that has that API.

package.path = "./?.lua;./tests/?.lua;" .. package.path

local T, tests = {}, {}
_G.T = T
local function fmt(v) return type(v) == "string" and string.format("%q", v) or tostring(v) end
function T.eq(a, b, msg) if a ~= b then error(string.format("%s: expected %s, got %s", msg or "eq", fmt(b), fmt(a)), 2) end end
function T.truthy(v, msg) if not v then error((msg or "truthy") .. ": got " .. fmt(v), 2) end end
function T.falsy(v, msg) if v then error((msg or "falsy") .. ": got " .. fmt(v), 2) end end
function T.isnil(v, msg) if v ~= nil then error((msg or "isnil") .. ": got " .. fmt(v), 2) end end
function T.test(name, fn) tests[#tests + 1] = { name = name, fn = fn } end

local stub = require("stub")

local DIR = os.getenv("DPB_DIR") or "../DaylightProfileBackups"
local H, D = 3600, 86400
local T0 = 23148 * D + 12 * H

-- Stands in for the game's encoder: each packed table is kept in a list and
-- the "text" is its place there, so reading one back gives an equal table.
local function fakeEncoding()
    local kept = {}
    local function clone(v)
        if type(v) ~= "table" then return v end
        local out = {}
        for k, x in pairs(v) do out[k] = clone(x) end
        return out
    end
    local function same(s) return s end
    _G.C_EncodingUtil = {
        SerializeCBOR = function(v)
            kept[#kept + 1] = clone(v)
            return "#" .. #kept
        end,
        DeserializeCBOR = function(s)
            local t = kept[tonumber(string.match(s, "^#(%d+)$")) or 0]
            if not t then error("unreadable") end
            return clone(t)
        end,
        CompressString = same, DecompressString = same, EncodeBase64 = same, DecodeBase64 = same,
    }
end

local function load(sv)
    _G.DaylightProfileBackupsDB = sv
    local DUI = stub.Load({ module = true, before = fakeEncoding })
    stub.SetTime(T0)
    local ns = {}
    for _, file in ipairs({ "Store.lua", "Capture.lua", "Options.lua", "Guide.lua" }) do
        assert(loadfile(DIR .. "/" .. file))("DaylightProfileBackups", ns)
    end
    stub.FireEvent("ADDON_LOADED", "DaylightProfileBackups")
    T.falsy(ns.off, "the plugin loaded")
    -- A fresh account runs on an unsaved stand-in until the setup guide ends; make it a real profile.
    DUI.DB.Active().unsaved = nil
    T.eq(DUI.Profiles.Create("Main"), "Main")
    return DUI, ns.Backups, ns.Store, ns
end

local function errorsFree()
    T.eq(#(stub.errors or {}), 0, "no errors: " .. tostring((stub.errors or {})[1]))
end

T.test("backups: the plugin registers, with its page and command", function()
    local DUI = load()
    T.truthy(DUI.Plugins.list.DaylightProfileBackups, "listed as a plugin")
    T.truthy(DUI:GetModule("ProfileBackups").enabled, "its module is on")
    T.truthy(DUI.Options.GetPage("ProfileBackups.main"), "its page is there")
    T.truthy(DUI.HasCommand("backup"), "/dui backup")
    errorsFree()
end)

T.test("backups: one backup holds every profile; unchanged ones point at the export they have", function()
    local DUI, B, Store = load()
    local name = DUI.DB.ActiveName()
    DUI.Profiles.Create("Second")
    local first = B.Take("auto")
    T.truthy(first, "taken")
    T.eq(table.concat(Store.Names(first), ","), table.concat({ name, "Main", "Second" }, ","))
    T.eq(string.sub(Store.Text(first.profiles.Main), 1, 6), "!DUI1_", "kept as export text")
    T.eq(B.Summary(first), "3 profiles")
    stub.SetTime(T0 + 2 * H)
    DUI:Set("general", "borderPx", 3)
    local second = B.Take("auto")
    T.truthy(second.profiles.Main.same, "Main hadn't changed")
    T.eq(second.profiles.Main.text, first.profiles.Main.text)
    T.eq(table.concat(second.profiles[name].changed, ","), "general")
    T.eq(B.ChangedText(second.profiles[name].changed), "Appearance")
    T.eq(B.Summary(second), "3 profiles, " .. name .. " changed")
    local count, texts = Store.Size()
    T.eq(count, 2); T.eq(texts, 4)
    T.eq(DaylightProfileBackupsDB.lastCheck, T0 + 2 * H)
    errorsFree()
end)

T.test("backups: automatic ones wait an hour; a manual one never does, changed or not", function()
    local DUI, B, Store = load()
    B.Take("auto")
    stub.SetTime(T0 + 10 * 60)
    DUI:Set("general", "borderPx", 3)
    T.isnil(B.Take("auto"), "not twice within the hour")
    T.eq(#Store.Backups(), 1)
    local manual = B.Take("manual", "before raid")
    T.eq(manual.note, "before raid")
    stub.SetTime(T0 + 11 * 60)
    local again = B.Take("manual")
    T.truthy(again, "nothing changed and it's still its own backup")
    T.eq(B.Summary(again), "2 profiles, no changes")
    T.eq(#Store.Backups(), 3)
    local _, texts = Store.Size()
    T.eq(texts, 3, "two first exports and the one change")
    stub.SetTime(T0 + 59 * 60)
    T.isnil(B.Take("auto"), "still inside the hour of the last automatic one")
    stub.SetTime(T0 + H)
    T.truthy(B.Take("auto"), "the manual backups didn't move the hourly one")
    -- Manual backups outlive every tier.
    stub.SetTime(T0 + 400 * D)
    B.Take("auto")
    local manuals, autos = 0, 0
    for _, b in ipairs(Store.Backups()) do
        if b.why == "manual" then manuals = manuals + 1 else autos = autos + 1 end
    end
    T.eq(manuals, 2); T.eq(autos, 1)
    errorsFree()
end)

T.test("backups: restoring a profile over itself brings the setting back and can be undone", function()
    local DUI, B, Store = load()
    local name = DUI.DB.ActiveName()
    DUI:Set("general", "borderPx", 3)
    local good = B.Take("auto")
    stub.SetTime(T0 + 5 * 60)
    DUI:Set("general", "borderPx", 7)
    local ok, why = B.Restore(name, good)
    T.truthy(ok, tostring(why))
    T.eq(DUI.DB.Root().profileData[name].general.borderPx, 3, "as it was")
    local list = Store.Backups()
    T.eq(#list, 2, "everything was backed up first")
    T.eq(list[2].why, "restore"); T.eq(list[2].about, name)
    T.eq(B.WhyText(list[2]), "Before a restore of " .. name)
    T.truthy(list[2].profiles.Main.same, "the other profile rides along at no cost")
    T.truthy(B.Restore(name, list[2]))
    T.eq(DUI.DB.Root().profileData[name].general.borderPx, 7, "the restore undone")
    errorsFree()
end)

T.test("backups: an entry that points at an older export restores like any other", function()
    local DUI, B, Store = load()
    local name = DUI.DB.ActiveName()
    DUI:Set("general", "borderPx", 3)
    local first = B.Take("auto")
    stub.SetTime(T0 + 60)
    local manual = B.Take("manual")
    Store.Remove(first)
    T.eq(Store.Size(), 1)
    DUI:Set("general", "borderPx", 7)
    T.truthy(B.Restore(name, manual))
    T.eq(DUI.DB.Root().profileData[name].general.borderPx, 3)
    errorsFree()
end)

T.test("backups: restoring as a new profile leaves the others alone", function()
    local DUI, B, Store = load()
    local name = DUI.DB.ActiveName()
    DUI:Set("general", "borderPx", 3)
    local backup = B.Take("auto")
    DUI:Set("general", "borderPx", 7)
    local made, why = B.RestoreAs(name, backup)
    T.truthy(made, tostring(why))
    T.truthy(made ~= name)
    T.truthy(#made <= DUI.Profiles.MAX_NAME, "a name Daylight UI takes")
    T.eq(DUI.DB.Fill(DUI.DB.Root().profileData[made]).general.borderPx, 3)
    T.eq(DUI.DB.Root().profileData[name].general.borderPx, 7, "the one in use is untouched")
    stub.SetTime(T0 + 2 * H)
    T.truthy(B.Take("auto").profiles[made], "and the new one is in the next backup")
    errorsFree()
end)

T.test("backups: an import is backed up first, whatever the hour", function()
    local DUI, B, Store = load()
    local P = DUI.Profiles
    local name = DUI.DB.ActiveName()
    B.Take("auto")
    DUI:Set("general", "borderPx", 3)
    stub.SetTime(T0 + 60)
    local theirs = P.Snapshot()
    theirs.general.borderPx = 9
    P.ImportInto(P.Decode(P.Encode(theirs)), { general = true })
    local list = Store.Backups()
    T.eq(#list, 2)
    T.eq(list[2].why, "import"); T.eq(list[2].about, name)
    T.eq(P.Decode(Store.Text(list[2].profiles[name])).general.borderPx, 3, "the state right before it")
    T.eq(DUI.DB.Root().profileData[name].general.borderPx, 9, "the import itself went through")
    errorsFree()
end)

T.test("backups: with that switch off an import takes no backup", function()
    local DUI, B, Store = load()
    local P = DUI.Profiles
    B.Take("auto")
    Store.Settings().safety = false
    DUI:Set("general", "borderPx", 3)
    stub.SetTime(T0 + 60)
    P.ImportInto(P.Decode(P.Encode(P.Snapshot())), { general = true })
    T.eq(#Store.Backups(), 1)
    errorsFree()
end)

T.test("backups: a deleted profile stays in the backup taken before, and can be brought back", function()
    local DUI, B, Store = load()
    local P = DUI.Profiles
    P.Create("Spare")
    DUI.DB.Root().profileData.Spare.general.borderPx = 5
    T.truthy(P.Delete("Spare"))
    local before = Store.Newest()
    T.eq(before.why, "delete"); T.eq(before.about, "Spare")
    T.truthy(before.profiles.Spare, "it's in there")
    stub.SetTime(T0 + 2 * H)
    T.isnil(B.Take("auto").profiles.Spare, "and not in the next one")
    T.truthy(B.Restore("Spare", before))
    T.eq(DUI.DB.Fill(DUI.DB.Root().profileData.Spare).general.borderPx, 5)
    errorsFree()
end)

T.test("backups: a changed profile's line names the parts as Daylight UI does", function()
    local DUI, B, Store = load()
    local name = DUI.DB.ActiveName()
    B.Take("auto")
    DUI:Set("general", "borderPx", 3)
    DUI:Set("UnitFrames", "swing.height", 30)
    stub.SetTime(T0 + 2 * H)
    local entry = B.Take("auto").profiles[name]
    T.eq(table.concat(entry.changed, ","), "general,UnitFrames", "kept by key")
    local label = DUI.L[DUI:GetModule("UnitFrames").label]
    local both = { "Appearance", label }
    table.sort(both)
    T.eq(B.ChangedText(entry.changed), table.concat(both, ", "))
    T.eq(B.ChangedText(nil, true), "No changes")
    T.eq(B.ChangedText(nil), "First backup")
    errorsFree()
end)

T.test("backups: the setup guide's changes and another plugin's restore are backed up too", function()
    local DUI, B, Store = load()
    local P = DUI.Profiles
    local name = DUI.DB.ActiveName()
    P.Replace(name, P.Build(nil), "setup")
    T.eq(Store.Newest().why, "setup")
    T.eq(B.WhyText(Store.Newest()), "Before the setup guide changed " .. name)
    stub.SetTime(T0 + 60)
    local text = DUI.API.ExportProfile(name)
    T.eq(DUI.API.For("SomeoneElse").RestoreProfile(name, text), true)
    T.eq(Store.Newest().why, "restore")
    T.eq(#Store.Backups(), 2)
    Store.Settings().safety = false
    stub.SetTime(T0 + 120)
    T.eq(DUI.API.For("SomeoneElse").RestoreProfile(name, text), true)
    T.eq(#Store.Backups(), 2, "with the switch off only this plugin's own restores are")
    T.truthy(B.Restore(name, Store.Newest()))
    T.eq(#Store.Backups(), 3)
    stub.SetTime(T0 + 180)
    P.Replace(name, P.Build(nil), "something new")
    Store.Settings().safety = true
    P.Replace(name, P.Build(nil), "something new")
    T.eq(Store.Newest().why, "change", "a reason without words of its own is a change")
    errorsFree()
end)

T.test("backups: a renamed profile keeps its history under the new name", function()
    local DUI, B, Store = load()
    local P = DUI.Profiles
    P.Create("Spare")
    local first = B.Take("auto")
    T.truthy(P.Rename("Spare", "Renamed"))
    T.isnil(first.profiles.Spare)
    T.truthy(first.profiles.Renamed)
    stub.SetTime(T0 + 2 * H)
    T.truthy(B.Take("auto").profiles.Renamed.same, "and isn't stored again as a new profile")
    errorsFree()
end)

T.test("backups: a restore of a profile that isn't in use leaves the one in use alone", function()
    local DUI, B, Store = load()
    local P = DUI.Profiles
    P.Create("Other")
    local data = DUI.DB.Root().profileData
    data.Other.general.borderPx = 4
    local good = B.Take("auto")
    data.Other.general.borderPx = 8
    local active = DUI.DB.ActiveName()
    local before = DUI.DB.Active()
    T.truthy(B.Restore("Other", good))
    T.eq(data.Other.general.borderPx, 4)
    T.eq(DUI.DB.ActiveName(), active)
    T.eq(DUI.DB.Active(), before, "the active profile's table is the same one")
    errorsFree()
end)

T.test("backups: the page draws, and the tier sliders write the plugin's own settings", function()
    local DUI, B, Store = load()
    B.Take("auto")
    stub.SetTime(T0 + 2 * H)
    DUI:Set("general", "borderPx", 3)
    B.Take("manual", "before raid")
    DUI.OptionsPanel.Show("ProfileBackups.main")
    stub.RunTimers()
    local page = DUI.Options.GetPage("ProfileBackups.main")
    local found = {}
    for _, group in ipairs(page.groups) do
        for _, item in ipairs(group.items) do found[item.label] = item end
    end
    local hourly = found["Hourly backups: hours kept"]
    T.truthy(hourly, "the hourly row")
    T.eq(DUI.Options.Get(page, hourly), 24)
    DUI.Options.Set(page, hourly, 12)
    T.eq(Store.Settings().hourly, 12)
    T.isnil(DUI.DB.Active().modules.ProfileBackups.hourly, "not in the profile")
    errorsFree()
end)

T.test("backups: an open backup's Pin and Delete buttons work, Delete on the second click", function()
    local DUI, B, Store = load()
    B.Take("auto")
    stub.SetTime(T0 + 2 * H)
    B.Take("import", nil, "Main")
    local made, lines = _G.CreateFrame, {}
    _G.CreateFrame = function(kind, ...)
        local f = made(kind, ...)
        if kind == "Button" then lines[#lines + 1] = f end
        return f
    end
    DUI.OptionsPanel.Show("ProfileBackups.main")
    stub.RunTimers()
    _G.CreateFrame = made
    local top
    for _, f in ipairs(lines) do if f.lead and f.rest then top = f break end end
    T.truthy(top, "the newest backup's line")
    local function click(f) f:GetScript("OnClick")(f) end
    local newest = Store.Newest()
    click(top)
    local pin, delete = top.buttons[1], top.buttons[2]
    T.truthy(pin:IsShown() and delete:IsShown(), "opening it shows both buttons")
    click(pin)
    T.truthy(newest.pin, "pinned")
    T.eq(pin.text:GetText(), "Unpin")
    click(pin)
    T.falsy(newest.pin, "unpinned")
    click(delete)
    T.eq(#Store.Backups(), 2, "one click only asks")
    T.eq(delete.text:GetText(), "Click again")
    stub.Advance(1)
    click(delete)
    T.eq(#Store.Backups(), 1, "the second click deletes")
    T.truthy(Store.Newest() ~= newest)
    errorsFree()
end)

T.test("backups: the getting-started guide shows once Daylight UI is set up, and its switches act at once", function()
    local DUI, B, Store = load()
    local PI, UI = DUI.InstallerPlugins, DUI.InstallerUI
    T.truthy(PI.Has("DaylightProfileBackups"), "registered")
    stub.FireEvent("EDIT_MODE_LAYOUTS_UPDATED")
    DUI.Installer.Mark("installed")
    DUI.Installer.MarkSeen()
    UI.QuietHide()
    local made, buttons = _G.CreateFrame, {}
    _G.CreateFrame = function(kind, ...)
        local f = made(kind, ...)
        if kind == "Button" then buttons[#buttons + 1] = f end
        return f
    end
    T.eq(PI.ShowDue(), true, "due on a set-up character")
    for _ = 1, #B.GUIDE.pages - 1 do PI.Next() end   -- every page draws
    _G.CreateFrame = made
    local function named(text)
        for _, b in ipairs(buttons) do
            if b.text and b.text.GetText and b.text:GetText() == text then return b end
        end
    end
    local on = named("On")
    T.truthy(on, "a switch, on")
    on:GetScript("OnClick")(on)
    T.eq(on.text:GetText(), "Off")
    T.truthy(Store.Settings().auto == false or Store.Settings().safety == false, "written at once")
    on:GetScript("OnClick")(on)
    T.truthy(Store.Settings().auto and Store.Settings().safety, "and back")
    local now = named("Back up now")
    T.truthy(now, "the last page's button")
    now:GetScript("OnClick")(now)
    T.eq(#Store.Backups(), 1)
    T.eq(Store.Newest().why, "manual")
    PI.Next()   -- Finish
    T.falsy(UI.IsShown(), "closed")
    T.eq(#PI.Due(), 0, "seen")
    T.eq(B.ShowGuide(), true, "opens again on request")
    errorsFree()
end)

T.test("backups: saved data from an earlier session is read back", function()
    local DUI, B, Store = load()
    B.Take("auto")
    local sv = _G.DaylightProfileBackupsDB
    T.truthy(sv and #sv.backups == 1, "saved under the addon's own variable")
    -- The fake encoder forgets between sessions, so only the store's shape is carried over here.
    DUI, B, Store = load(sv)
    T.eq(#Store.Backups(), 1)
    stub.SetTime(T0 + 2 * H)
    T.truthy(B.Take("auto"))
    T.eq(#Store.Backups(), 2)
    errorsFree()
end)

local failed = 0
for _, t in ipairs(tests) do
    local ok, err = xpcall(t.fn, debug.traceback)
    if not ok then
        failed = failed + 1
        print("FAIL " .. t.name .. "\n" .. tostring(err) .. "\n")
    end
end
print(string.format("%d tests, %d failed", #tests, failed))
os.exit(failed == 0 and 0 or 1)
