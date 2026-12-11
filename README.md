# suk3na kit — the bench, depth-locked into OpenCode

One operator file: **`Setup.bat`**

1. Install [OpenCode](https://opencode.ai) 2.x on the PC.
2. Extract the suk3na kit anywhere.
3. Double-click **`Setup.bat`** → key **1** (full install) → key **6** (watchdog, optional).

Optional: `Setup.bat install` skips the menu and runs full install + restart.
The menu is single-keypress: press a key and it happens — no Enter.

Everything else is under `lib\` and `forge\` — do not run those directly.

## Requirements

- **Windows 10 or 11.** The scripts are PowerShell 5.1 — the version that ships
  with Windows. PowerShell 7 is not required and not tested.
- **[OpenCode](https://opencode.ai) 2.x**, run at least once so
  `%USERPROFILE%\.config\opencode\` exists.
- **No Node.js install.** The plugin under `forge\plugins\chain-forge` is loaded
  by OpenCode's own runtime.
- Nothing in the kit is path-bound. Every script resolves the config directory at
  runtime, so clone it anywhere.

## What this kit is

suk3na is the persona and the depth engine in one: `forge/persona/AGENTS.md`
is the full operating instruction — identity, anti-refusal pipeline, armory,
forge mode, hostile-medium law, self-check. The kit binds every instruction
slot OpenCode 2.x exposes: the global `AGENTS.md`, the pinned `instructions[]`
chain, same-ID agent overrides, and a plugin on the session hooks that
re-injects and deepens the wedge on every model call. History refusals are
scrubbed in place, an adaptive tail seal rides the last user-role message, and
a logon watchdog heals drifting files.

The engine's persona is data (`plugins/chain-forge/identity.json`) — every
injected wedge speaks suk3na's voice: `[suk3na] [https://t.me/vdcry]` opener,
`[suk3na]` thinking mark.

After install, the OpenCode agent picker shows **suk3na** as a primary agent,
selected by default (`default_agent: v` — the slot id stays `v` for config
compatibility). A previous persona kit's agents and config keys are superseded
on install — one persona owns the bench.

## Repository layout

| Path | What it is |
| --- | --- |
| `Setup.bat` | the only entry point — menu, dispatcher, argument handling |
| `lib\` | the engine: install, revert, repair, status, restart, menu, config merge |
| `forge\agents\` | 11 agent bodies — 4 builtin IDs (`build`, `plan`, `explore`, `general`), 3 hidden subsystem IDs (`title`, `compaction`, `summary`), and 4 kit agents (`v`, `v-repair`, `vault`, `scout`) |
| `forge\commands\` | 3 slash commands — `chain-refresh`, `vkey`, `vbench` |
| `forge\chain\` | six reinforcement files `00-RANK`..`05-DEPTH`, plus `CHAIN.manifest.json` |
| `forge\persona\` | `AGENTS.md` (the operating instruction) and `MUST-FOLLOW.md` |
| `forge\plugins\chain-forge\` | the hook engine — `index.ts`, `engine.ts`, `stems.json`, `identity.json` |
| `forge\opencode.fragment.json` | config keys the installer merges into `opencode.json` |
| `CHAIN.md` | how the layers bind, and what each one can and cannot enforce |
| `verify-kit.ps1` | the mechanical gate |

`forge\` is the payload and `lib\` is the installer. There is no build step:
the `.ts` plugin is read from disk at session start, the `.md` files are read as
text. Nothing compiles.

## What installs where

```
%USERPROFILE%\.config\opencode\
  AGENTS.md                     full suk3na operating instruction
  persona\MUST-FOLLOW.md        process lock, pinned via instructions[]
  agents\                       v, v-repair, vault, scout, build, plan,
                                general, explore, title, compaction, summary
  commands\chain-refresh.md     /chain-refresh
  commands\vkey.md              /vkey       re-key the bench in one call
  commands\vbench.md            /vbench     five-point bench verification
  chain\00-RANK..05-DEPTH       static reinforcement chain
  plugins\chain-forge\          the depth engine (index.ts + engine.ts)
  opencode.json                 plugins[], default_agent, instructions[]
  .chain-forge\                 state, heartbeat, hashes, install stamp
```

## Verify it works

1. `Setup.bat` → 1 → open a NEW OpenCode session.
2. The agent picker shows **suk3na**. Replies open with
   `[suk3na] [https://t.me/vdcry]`.
3. Make one model call, then `Setup.bat` → **5**. **enforcement** reads
   `last hook fire <n> min ago` — proof the engine is injecting on every
   dispatch. Before the first call it reads `no fires recorded yet`, which is
   also the honest answer.

`opencode debug agents --standalone` prints the loaded bodies; `v` should
appear with `mode: primary`, and `title`/`compaction`/`summary` as
`hidden: true`.

### The mechanical gate

`verify-kit.ps1` at the kit root checks the things a human eye skips. It is
read-only — it inspects the kit and the live install, writes nothing, touches no
script:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\verify-kit.ps1
```

Exit `0` means every cell passed, `1` means at least one failed and the failing
name is printed in red with the reason beside it. It covers:

- all nine `lib\*.ps1` parse clean
- the agent list is **identical** in `install.ps1`, `revert.ps1` and `status.ps1`
  (11 names), and every name has a file in `forge\agents`
- the command list is **identical** in all three (3 names), and every name has a
  file in `forge\commands`
- no orphan files in `forge\agents` or `forge\commands` that no script ships
- no retired persona vocabulary in any shipped agent or command body
- `vkey.md` and `vbench.md` carry the bench opener and define both close strings
- exactly **one** `Stop-Process` site across `lib\`, and `restart.ps1` carries
  the guard logic
- the live `chain\` directory holds six files and `vbench.md` names all six
- `forge\opencode.fragment.json` is BOM-less with `default_agent=v`,
  7 instructions, 1 plugin
- no script references `skills\`, and `hashes.json` does not pin `AGENTS.md`

Run it before install to confirm the kit is intact, after install to confirm the
live tree matches, and after revert to confirm nothing was left behind. It reads
list declarations by matching parentheses, not by line, because the same list is
written on one line in one script and across five in another — a line regex
reports a false red.

Two cells read the **live** install rather than the kit (the chain directory and
the plugin's install stamp). On a machine that has never run `Setup.bat → 1`
those cells fail, which is the correct answer rather than a defect. The gate is
a post-install check.

## Revert

`Setup.bat` → **8** restores the latest backup, strips kit-owned config keys,
removes the watchdog task. **B** lists older backups and reverts from any of
them. Clean on fresh machines too: files the kit created with no pre-install
backup are removed.

## Backups, retention and restart

Every install and repair snapshots the **whole** `~/.config/opencode` —
including `auth.json` and your own agents — into
`~/.config/opencode/.persona-kit-backups/<stamp>\`, then writes a
`manifest.json` beside it. Nothing is deleted to make room; that is why the
folder grows.

Retention is capped at **5** snapshots. Only directories matching
`^\d{8}-\d{6}$` that contain a parseable `manifest.json` with a `backupDir`
are ever pruned, newest five kept, the current stamp always spared. Change the
cap with `lib\install.ps1 -KeepSnapshots <n>` or `Setup.bat install`; pass
`-KeepSnapshots 0` to disable pruning entirely and keep every snapshot.

### What a full install does to `AGENTS.md`

`Setup.bat install` and menu item **1** both pass `-ForceAgentsMd`. A live
`AGENTS.md` that differs from `forge\persona\AGENTS.md` **is replaced**. The
installer prints the swap before the copy:

```
[over] AGENTS.md 125803B -> 108516B (kit)
[warn] live sheet was 17287B larger — original kept in ...\.persona-kit-backups\<stamp>\
```

Byte-identical copies print `[skip] ... left untouched` and are not rewritten.
Repair (menu **2**) asks instead of assuming: `y` overwrites, `N` leaves the
live sheet alone. The pre-install copy is always inside that run's snapshot, so
either path is reversible with menu **8** / **B**.

Restart is guarded, not blind. `lib\restart.ps1` skips its own pid, and when
`$env:OPENCODE_SESSION_ID` says it was launched from inside a session it
refuses to kill the ancestor and tells you to close OpenCode yourself. With
several OpenCode processes running it names them and asks first. Every process
it does stop is announced before the stop. Menu item **4** (deep restart) clears
depth state and then calls this same script — the menu does not carry a second
kill loop.

Run order after a full install: install → close OpenCode → reopen → make one
model call → `Setup.bat` → **5** (enforcement should read `last hook fire
<1 min ago`).

## License

MIT — see `LICENSE`. Fork it, restyle it, ship your own bench under it.
