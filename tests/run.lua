-- Tests for Store.lua, which needs neither the game nor Daylight UI.
-- From the addon's folder:  luajit tests/run.lua   (or lua tests/run.lua)

local Store = assert(loadfile("Store.lua"))("DaylightProfileBackups", {})

local H, D = 3600, 86400
local failed, ran = 0, 0

local function test(name, fn)
    ran = ran + 1
    Store.Init({})
    local ok, err = pcall(fn)
    if not ok then
        failed = failed + 1
        print("FAIL " .. name .. "\n     " .. tostring(err))
    end
end

local function eq(a, b, what)
    if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

local function times(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = v.t end
    return table.concat(out, ",")
end

local function profile(border, extra)
    local p = { v = 1, general = { borderPx = border }, modules = { UnitFrames = { width = 200 } },
                positions = { player = { 10, 20, at = "CENTER", ax = 10, ay = 20 } }, layout = "layout-a", screen = { 1920, 1080 } }
    for k, v in pairs(extra or {}) do p[k] = v end
    return p
end

local NOW = 23148 * D + 12 * H -- noon UTC; days and weeks are counted from 0

-- The parts two exports differ in, as Daylight UI's API.ProfileChanges
-- would key them (the game isn't here to ask).
local function equal(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not equal(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function changes(a, b)
    local out = {}
    for _, k in ipairs({ "general", "positions", "layout" }) do
        if not equal(a[k], b[k]) then out[#out + 1] = k end
    end
    for k, v in pairs(a.modules) do if not equal(v, b.modules[k]) then out[#out + 1] = k end end
    for k in pairs(b.modules) do if a.modules[k] == nil then out[#out + 1] = k end end
    table.sort(out)
    return out
end

-- One profile's item for Store.Record.
local function item(name, text, now, prev) return { name = name, text = text, changed = prev and changes(prev, now) or nil } end

test("record: a backup holds every profile; the first stores each export", function()
    local b = Store.Record("auto", NOW, { item("Main", "m1", profile(1)), item("Alt", "a1", profile(5)) })
    eq(#Store.Backups(), 1)
    eq(Store.Text(b.profiles.Main), "m1"); eq(Store.Text(b.profiles.Alt), "a1")
    eq(b.profiles.Main.changed, nil, "nothing to compare with yet")
    local all, changed, first = Store.Counts(b)
    eq(all, 2); eq(changed, 0); eq(first, 2)
    eq(table.concat(Store.Names(b), ","), "Alt,Main")
end)

test("labels: a part is called what Daylight UI last called it, a module gone since included", function()
    eq(Store.Label("general"), "Appearance", "known before Daylight UI has said")
    eq(Store.Label("Bags"), "Bags", "a module not named yet goes by its key")
    eq(Store.Label("Bags", "Bags & bank"), "Bags & bank")
    eq(Store.Label("Bags"), "Bags & bank", "remembered")
    eq(Store.Label("Bags", ""), "Bags & bank", "an empty name changes nothing")
    local sv = Store.sv
    Store.Init(sv)
    eq(Store.Label("Bags"), "Bags & bank", "and kept with the saved data")
end)

test("record: an unchanged profile points at the export it already has", function()
    local m, a = profile(1), profile(5)
    Store.Record("auto", NOW, { item("Main", "m1", m), item("Alt", "a1", a) })
    local b = Store.Record("auto", NOW + 2 * H, { item("Main", "m2", profile(2), m), item("Alt", "a1", profile(5), a) })
    eq(b.profiles.Alt.same, true)
    eq(b.profiles.Alt.text, Store.Backups()[1].profiles.Alt.text, "one export behind both")
    eq(table.concat(b.profiles.Main.changed, ","), "general")
    eq(Store.Text(b.profiles.Main), "m2")
    local count, texts, bytes = Store.Size()
    eq(count, 2); eq(texts, 3); eq(bytes, 6)
    local all, changed, first = Store.Counts(b)
    eq(all, 2); eq(changed, 1); eq(first, 0)
end)

test("record: nothing changed still makes a backup, with nothing new stored", function()
    local m = profile(1)
    Store.Record("auto", NOW, { item("Main", "m1", m) })
    local b = Store.Record("manual", NOW + 60, { item("Main", "m1", profile(1), m) }, "before raid")
    eq(#Store.Backups(), 2)
    eq(b.why, "manual"); eq(b.note, "before raid"); eq(b.profiles.Main.same, true)
    local _, texts = Store.Size()
    eq(texts, 1)
end)

test("record: automatic backups are an hour apart from each other; others are beside the schedule", function()
    local m = profile(1)
    Store.Record("auto", NOW, { item("Main", "m1", m) })
    eq(Store.Early("auto", NOW + 600), true)
    eq(Store.Record("auto", NOW + 600, { item("Main", "m2", profile(2), m) }), nil)
    eq(#Store.Backups(), 1)
    eq(Store.Early("import", NOW + 600), false)
    eq(Store.Early("manual", NOW + 600), false)
    local b = Store.Record("import", NOW + 600, { item("Main", "m1", profile(1), m) }, nil, "Main")
    eq(b.about, "Main")
    Store.Record("manual", NOW + 50 * 60, { item("Main", "m1", profile(1), m) })
    eq(Store.Early("auto", NOW + 55 * 60), true)
    eq(Store.Early("auto", NOW + H), false, "an hour from the last automatic one: the others didn't move it")
end)

test("record: with no automatic backup yet, one is due at once", function()
    Store.Record("manual", NOW, { item("Main", "m1", profile(1)) })
    eq(Store.Early("auto", NOW + 60), false)
end)

test("record: a profile that appears later is new in that backup; one that's gone is just absent", function()
    local m = profile(1)
    Store.Record("auto", NOW, { item("Main", "m1", m), item("Gone", "g1", profile(3)) })
    local b = Store.Record("auto", NOW + H, { item("Main", "m1", profile(1), m), item("New", "n1", profile(4)) })
    eq(b.profiles.Gone, nil)
    eq(b.profiles.New.changed, nil); eq(b.profiles.New.same, nil)
    local head, from = Store.Head("Gone")
    eq(Store.Text(head), "g1"); eq(from, Store.Backups()[1], "still in the older backup")
end)

test("record: an unreadable last export counts as different; no profiles means no backup", function()
    Store.Record("auto", NOW, { item("Main", "m1", profile(1)) })
    local b = Store.Record("manual", NOW + 60, { item("Main", "m1", profile(1), nil) })
    eq(b.profiles.Main.same, nil)
    eq(Store.Record("manual", NOW + 120, {}), nil)
end)

test("texts: an export goes once the last backup pointing at it does", function()
    local m = profile(1)
    local b1 = Store.Record("auto", NOW, { item("Main", "m1", m) })
    local b2 = Store.Record("manual", NOW + 60, { item("Main", "m1", profile(1), m) })
    Store.Record("manual", NOW + 120, { item("Main", "m2", profile(2), m) })
    Store.Remove(b1)
    eq(Store.Text(b2.profiles.Main), "m1", "still held by the other")
    Store.Remove(b2)
    local count, texts = Store.Size()
    eq(count, 1); eq(texts, 1)
    eq(Store.Text(Store.Newest().profiles.Main), "m2")
end)

test("texts: pruning drops the exports it leaves unused", function()
    local m = profile(1)
    Store.Record("auto", NOW - 400 * D, { item("Main", "old", m) })
    Store.Record("auto", NOW - H, { item("Main", "new", profile(2), m) })
    eq(Store.PruneAll(NOW, 0), 1)
    local count, texts = Store.Size()
    eq(count, 1); eq(texts, 1)
    eq(Store.Text(Store.Newest().profiles.Main), "new")
end)

test("policy: tiers at 0 are off; the step is the finest tier's", function()
    local pol = Store.Policy({ hourly = 24, daily = 7, weekly = 13, monthly = 0 })
    eq(#pol, 3)
    eq(pol[1].keep, 24 * H); eq(pol[2].keep, 7 * D); eq(pol[3].keep, 13 * 7 * D)
    eq(Store.Step(pol), H)
    local daily = Store.Policy({ hourly = 0, daily = 7, weekly = 0, monthly = 0 })
    eq(Store.Step(daily), D)
end)

local POLICY = Store.Policy({ hourly = 24, daily = 7, weekly = 13, monthly = 0 })

local function auto(t) return { t = t, why = "auto" } end

test("prune: one a day past the hourly window, the newest of each day", function()
    local base = NOW - 3 * D
    local v = { auto(base + 1 * H), auto(base + 5 * H), auto(base + 9 * H),   -- three days ago: keep 9h
                auto(base + D + 2 * H), auto(base + D + 3 * H),               -- two days ago: keep 3h
                auto(NOW - 2 * H), auto(NOW - 1 * H) }                        -- inside the hourly window: both
    local kept, gone = Store.Prune(v, NOW, POLICY, true, 0)
    eq(times(kept), table.concat({ base + 9 * H, base + D + 3 * H, NOW - 2 * H, NOW - 1 * H }, ","))
    eq(gone, 3)
end)

test("prune: one a week past the daily window", function()
    local W = 7 * D
    local week = math.floor((NOW - 30 * D) / W) * W
    local v = { auto(week + 1 * D), auto(week + 3 * D), auto(week + 5 * D), auto(NOW - H) }
    local kept = Store.Prune(v, NOW, POLICY, true, 0)
    eq(times(kept), table.concat({ week + 5 * D, NOW - H }, ","))
end)

test("prune: past the last window a version goes, but not the newest or a pinned one", function()
    local old = { auto(NOW - 400 * D), auto(NOW - 300 * D), auto(NOW - 200 * D) }
    old[1].pin = true
    local kept = Store.Prune(old, NOW, POLICY, true, 0)
    eq(times(kept), table.concat({ NOW - 400 * D, NOW - 200 * D }, ","), "pinned and newest")
    kept = Store.Prune(old, NOW, POLICY, false, 0)
    eq(times(kept), tostring(NOW - 400 * D), "a deleted profile keeps only what's pinned")
end)

test("prune: inside the hourly window, backups taken before a change all stay", function()
    local hour = NOW - 3 * H
    local v = { auto(hour + 60), { t = hour + 600, why = "import" }, { t = hour + 1200, why = "import" }, auto(hour + 1800) }
    local kept = Store.Prune(v, NOW, POLICY, true, 0)
    eq(times(kept), table.concat({ hour + 600, hour + 1200, hour + 1800 }, ","), "the older automatic one in that hour goes")
    -- An automatic backup followed by one before a change: both stay.
    local pair = { auto(hour + 60), { t = hour + 600, why = "restore" } }
    eq(#Store.Prune(pair, NOW, POLICY, true, 0), 2, "the hour's own backup isn't replaced by it")
    -- Two days on they are one day's backups like any other.
    kept = Store.Prune(v, NOW + 2 * D, POLICY, false, 0)
    eq(times(kept), tostring(hour + 1800))
end)

test("prune: manual backups are never removed and never stand in for a step's own", function()
    local day = NOW - 12 * H - 3 * D -- a midnight three days back
    local v = { auto(day + 2 * H), { t = day + 5 * H, why = "manual" }, { t = NOW - 400 * D, why = "manual" } }
    table.sort(v, function(a, b) return a.t < b.t end)
    local kept = Store.Prune(v, NOW, POLICY, false, 0)
    eq(times(kept), table.concat({ NOW - 400 * D, day + 2 * H, day + 5 * H }, ","),
        "the old manual one stays, and the day keeps its automatic backup beside the manual one")
    eq(#Store.Prune(v, NOW, {}, false, 0), 2, "with every tier off only the manual ones are left")
end)

test("prune: the offset moves where a day ends", function()
    local midnight = NOW - 12 * H - 3 * D
    local v = { auto(midnight - H), auto(midnight + H) } -- either side of a UTC midnight
    eq(#Store.Prune(v, NOW, POLICY, false, 0), 2, "two UTC days")
    eq(#Store.Prune(v, NOW, POLICY, false, 2 * H), 1, "one local day at UTC+2")
end)

test("prune: an empty policy keeps only the newest and pinned", function()
    local v = { auto(NOW - 3 * H), auto(NOW - 2 * H), auto(NOW - H) }
    eq(times(Store.Prune(v, NOW, {}, true, 0)), tostring(NOW - H))
end)

test("rename: the profile is renamed in the backups it's in", function()
    local m = profile(1)
    Store.Record("auto", NOW, { item("Old", "o1", m), item("Main", "m1", profile(2)) })
    Store.Record("delete", NOW + 60, { item("Old", "o1", profile(1), m) }, nil, "Old")
    Store.Rename("Old", "New")
    local list = Store.Backups()
    eq(list[1].profiles.Old, nil); eq(Store.Text(list[1].profiles.New), "o1")
    eq(list[2].about, "New")
    eq(Store.Text(Store.Head("New")), "o1")
    eq(Store.Head("Old"), nil)
end)

test("init: bad saved data is repaired and missing settings get their defaults", function()
    local sv = Store.Init({ settings = { hourly = "many", daily = 3 },
        backups = { 5, { t = NOW, profiles = { Main = { text = 1 }, Lost = { text = 9 } } }, { t = NOW + 1, profiles = { Lost = { text = 9 } } } },
        texts = { "kept", "unused" } })
    eq(sv.settings.hourly, 24); eq(sv.settings.daily, 3); eq(sv.settings.auto, true)
    eq(#sv.backups, 1, "only the backup with something readable in it")
    eq(sv.backups[1].profiles.Lost, nil)
    local count, texts = Store.Size()
    eq(count, 1); eq(texts, 1)
    eq(sv.next, 3, "new ids start past the ones there were")
end)

test("init: data from the per-profile formats becomes backups, one per check", function()
    local sv = Store.Init({ v = 2, lastCheck = NOW, profiles = {
        Main = { versions = { { t = NOW, blob = 1, why = "auto" }, { t = NOW + H, blob = 1, why = "auto", same = true },
                              { t = NOW + 2 * H, blob = 2, why = "manual", note = "raid", pin = true, changed = { "general" } } },
                 blobs = { "m1", "m2" }, next = 3 },
        Alt = { versions = { { t = NOW + 1, text = "a1", why = "auto" } } },   -- format 1: its own text
    } })
    eq(sv.v, 3); eq(sv.profiles, nil)
    eq(#sv.backups, 3)
    local first = sv.backups[1]
    eq(Store.Text(first.profiles.Main), "m1"); eq(Store.Text(first.profiles.Alt), "a1")
    eq(sv.backups[2].profiles.Main.same, true)
    eq(sv.backups[2].profiles.Main.text, first.profiles.Main.text)
    local third = sv.backups[3]
    eq(third.why, "manual"); eq(third.note, "raid"); eq(third.pin, true)
    eq(Store.Text(third.profiles.Main), "m2")
    local _, texts = Store.Size()
    eq(texts, 3)
    -- And taking it in again changes nothing.
    Store.Init(sv)
    eq(#Store.Backups(), 3)
end)

print(string.format("%d tests, %d failed", ran, failed))
os.exit(failed == 0 and 0 or 1)
