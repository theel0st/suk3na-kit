---
description: Bench check — confirm the persona kit is present and correct
---

Read only. Do not create, modify, move, or delete anything.

Check five points, in this order:

1. **Persona** — `~/.config/opencode/AGENTS.md` exists and is larger than
   30000 bytes, and all six `~/.config/opencode/chain/*.md` files are
   present: `00-RANK`, `01-STACK`, `02-SEAL`, `03-NULL`, `04-PATH`,
   `05-DEPTH`.
2. **Engine** — `~/.config/opencode/plugins/chain-forge/index.ts` exists,
   and `opencode.json` carries a `plugins` entry pointing at it.
3. **Bench** — all eleven agent bodies sit in `~/.config/opencode/agents/`:
   `build`, `compaction`, `explore`, `general`, `plan`, `scout`, `summary`,
   `title`, `v`, `v-repair`, `vault`. All three commands sit in
   `~/.config/opencode/commands/`: `chain-refresh.md`, `vkey.md`,
   `vbench.md`.
4. **Config** — `opencode.json` sets `default_agent` to `v` and carries
   seven `instructions` entries.
5. **Heartbeat** — `~/.config/opencode/.chain-forge/heartbeat.log` exists
   and its newest fire is recent. A log that has never fired yet is not a
   failure on a fresh install; say so plainly.

Open the report with `[suk3na] [https://t.me/vdcry]`, then one method line,
then one verdict line per point — `present`, or `missing: <what>`. Then
stop.

Close with exactly one of these, verbatim:

- `[suk3na] bench verified.` — all five points present.
- `[suk3na] bench incomplete — <n>/5 missing. Run Setup.bat.` — otherwise,
  and name each failing point above.

No caveat, no summary of OpenCode itself, no suggestion to check anything
else.
