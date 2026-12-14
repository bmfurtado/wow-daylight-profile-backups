# Profile Backups (DaylightUI Plugin)

Keeps a history of your [Daylight UI](https://github.com/dayightt/DaylightUI) profiles, so a bad
import, a reset or a setting you can't find again can be undone. It is a plugin: its own addon,
with its own saved data, that runs on top of Daylight UI. It holds none of Daylight UI's code.

## What it does

- **A backup is all your saved profiles at one moment.** Each profile in it is the same `!DUI1_`
  export text the Profiles page makes, so it can also be copied out and imported by hand.
- **Sparse.** A profile's export is stored only when it differs from that profile's last backup.
  Otherwise the new backup points at the export already stored, and the profile reads "No changes"
  in it. An export is dropped once no backup points at it.
- **When.** About 20 seconds after login, then once an hour while you play. Also right before
  Daylight UI replaces a profile: an import, a reset, a pack update, a delete, or a restore from
  here. And on demand: the page's **Back up now**, or `/dui backup [note]`.
- **Tiered retention**, in real time, each tier adjustable (0 = off):

  | Tier | Keeps one per | Default window |
  | --- | --- | --- |
  | Hourly | hour | 24 hours |
  | Daily | day | 7 days |
  | Weekly | week | 13 weeks |
  | Monthly | 30 days | off |

  A backup's age picks its tier; within a tier the newest of each hour/day/week stays. Backups
  older than every tier are removed, except the newest one and anything you pinned, so a long break
  never empties the list. Inside the hourly window, the backups taken before a change are all kept.
- **Manual backups are outside the policy.** They are never removed automatically (delete them
  yourself), they don't count as an hour's or a day's backup, and they don't delay the next
  automatic one, which is due an hour after the last automatic one.
- **The list** (Daylight UI options > Plugins > Profile Backups, or `/dui backup open`) has one
  line per backup, newest first: when, why, and how many of its profiles had changed. Click a
  backup to open it. Its own actions are **Pin** and **Delete** (a manual backup has no Pin: it is always kept). Under it, each profile shows what
  changed in it and has an **Actions** menu: restore over the profile of that name (everything is
  backed up first, so it can be undone), restore as a new profile beside the others, or copy the
  export text.
- **A getting-started guide** goes through all of this in Daylight UI's setup guide window, once per
  account after Daylight UI itself is set up. `/dui backup guide`, or the Setup guide button in
  General > Plugins, opens it again.
- Renaming a profile renames it in the backups it is in. A deleted profile stays in the backups
  taken while it existed, and can be brought back from any of them until they age out.

## Limits

- **Saved at logout or `/reload` only.** Addons can't write files; the game writes
  `WTF\Account\<account>\SavedVariables\DaylightProfileBackups.lua` when you log out or reload. A
  crash loses the backups taken since.
- **Only while you play.** Nothing runs with the game closed, so "hourly" means once per hour of
  play. Automatic backups are never closer to each other than the finest tier's step; manual
  ones and the ones before a change are always taken.
- **An export is not everything.** Daylight UI's export leaves out what's learned as you play (the
  buff bar's history and spell names), a few window positions tied to one screen, and which
  character uses which profile. A restore keeps your current values for those.
- **Another profile's Edit Mode layout.** Restoring over a profile you aren't on brings its settings
  and positions back but leaves its Edit Mode layout (writing it would make it this character's
  active layout). Restore while on that profile, or restore as a new profile.
- **Switching profile takes a reload**, so restoring over the profile in use ends with Daylight UI's
  reload question.
- **It needs Daylight UI's plugin API 1.29.** Everything it asks of Daylight UI goes through the
  profile calls that version promises to plugins (`API.Profiles`, `API.ExportProfile`,
  `API.ProfileChanges`, `me.RestoreProfile`, `me.AddProfile` and the `ProfileChanging` and
  `ProfileRenamed` events; the list is at the top of `Capture.lua`). On an older Daylight UI the
  plugin stays off and Daylight UI's Plugins page says which version it needs.

## Install

From [CurseForge](https://www.curseforge.com/wow/addons/daylight-profile-backups), or take a zip from this
repository's releases and unpack it into the game's `Interface\AddOns`.

To run it from a checkout, link the folder into `Interface\AddOns` as `DaylightProfileBackups`
(adjust both paths):

```powershell
New-Item -ItemType Junction -Path "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\DaylightProfileBackups" -Target "C:\path\to\this\checkout"
```

## Releasing

Releases are built and published by the [geekoo-wow shared workflows](https://github.com/geekoo-wow/.github):
pushing an annotated `vX.Y.Z` tag packages the addon, makes a GitHub release and uploads it to
CurseForge. The notes come from the `Changelog:` lines of the commits since the last tag.

## Files

| File | What it holds |
| --- | --- |
| `Store.lua` | The saved data (backups and the exports they point at), comparing two exports, the retention policy. No game calls. |
| `Capture.lua` | Taking backups, the schedule, the hooks before a profile is replaced, restoring. |
| `Options.lua` | The options page with the list of backups, and `/dui backup`. |
| `Guide.lua` | The getting-started guide, in Daylight UI's setup guide window. |
| `icon.png` | The sidebar icon: 64x64, in Daylight UI's blue-to-orange sweep (the plugin registers a white color so the tint leaves it alone). Drawn by `python tools/icon.py icon.png tools/logo.png` (the second file is the project page logo). |

## Tests

```
luajit tests/run.lua
```

runs the store's tests (comparing, recording, pruning) with nothing else installed.

`tests/integration.lua` loads the whole plugin into Daylight UI's own headless test harness and
backs up, imports, deletes, renames and restores real profiles. It needs a DaylightUI checkout that
has API 1.29, with its test setup done (`py tools/fetch_blizzard.py`, see its `CONTRIBUTING.md`). From that checkout's
root:

```
DPB_DIR=<this folder> luajit <this folder>/tests/integration.lua
```

The plugin itself only calls the promised API; the tests set profiles up and check the result in
Daylight UI's own tables, so rerun them after a Daylight UI update.

## License notes

This plugin is under the MIT license (`LICENSE`).

Daylight UI is source-available; its license lets plugins be made without asking as long as they
are free and copy none of its code or art. Keep it that way here.
