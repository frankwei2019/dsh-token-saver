# dsh-token-saver

> A Cordis plugin + companion skill for DeepSeek Harness that pinches the
> bill: head/tail every oversized tool result *before* it lands in the
> durable session log, and trims bloated tool descriptions in the system
> prompt. Total cost you can read live.

[![GitHub](https://img.shields.io/badge/GitHub-frankwei2019%2Fdsh--token--saver-blue)](https://github.com/frankwei2019/dsh-token-saver)
[![yaml-syntax](https://github.com/frankwei2019/dsh-token-saver/actions/workflows/yaml-syntax.yml/badge.svg)](https://github.com/frankwei2019/dsh-token-saver/actions/workflows/yaml-syntax.yml)

The `yaml-syntax` badge is rendered from this repo's
[`.github/workflows/yaml-syntax.yml`](.github/workflows/yaml-syntax.yml),
which runs `tests/patch-sanity.ps1` on every push and PR. The test
ensures the installer never emits mixed flow + block syntax that crashes
DSH at boot.

> **[中文文档](README.zh-CN.md)** — translated by hand, kept in lockstep with the English source.

## Why this exists

DeepSeek's model prices `cacheRead` at a fraction of fresh input, but each
session still pays for the entire prefix on every step. Long tool outputs
(`pwsh`, `read`, `grep` on huge files, …) inflate the prefix and inflate the
per-step cache hit. Two levers help:

1. **Don't store the long output in the first place.** Listen on the
   `tools/post-execute` waterfall and replace the middle of any text block
   larger than `thresholdChars` while it is still in flight. The compacted
   version is what later steps feed the cache from.
2. **Don't ship the long descriptions in the prompt.** Listen on
   `system-prompt/assemble` and trim each tool's `description` to
   `descriptionCharBudget`. Parameter schemas are untouched.

## What it does

- Real-time head/tail trimming of `tool/result` text blocks (default: >2 KB
  → keep 1.1 KB head + 0.6 KB tail).
- Live shortening of tool descriptions in the system prompt (default: >220
  chars → "[...]" suffix).
- A model-callable tool `token_saver_stats` for live counters.
- A companion SKILL.md that the model can pull in for self-audit habits.

## Install (DSH user)

```pwsh
git clone https://github.com/frankwei2019/dsh-token-saver.git
cd dsh-token-saver
pwsh -File .\Install-TokenSaver.ps1
```

Restart `dsh web` once. The plugin mounts automatically from your profile's
`cordis.patch.yml`.

## Install (DSH user, no git)

```pwsh
# after downloading the .zip from Releases
cd dsh-token-saver
pwsh -File .\Install-TokenSaver.ps1
```

## Verify

Open a fresh session and ask the model:

> Show me what dsh-token-saver has saved so far.

The model calls `token_saver_stats` and returns a JSON object with
`droppedChars`, `droppedResults`, and `shortenedDescriptions` per session.

## Configure

Edit `cordis-patch.yml`:

| Field | Default | What it does |
| --- | --- | --- |
| `disabled` | `false` | Flip `true` to skip every behavior without uninstalling |
| `thresholdChars` | `2000` | Tools shorter than this pass through untouched |
| `headChars` | `1100` | Bytes kept from the start of the result |
| `tailChars` | `600` | Bytes kept from the end of the result |
| `descriptionCharBudget` | `220` | Tool descriptions longer than this are truncated |

DSH hot-reloads the patch on save; no restart needed.

## Uninstall

```pwsh
git clone https://github.com/frankwei2019/dsh-token-saver.git
cd dsh-token-saver
pwsh -File .\Uninstall-TokenSaver.ps1
```

## Files

```
dsh-token-saver/
├── README.md                       # English source of truth
├── README.zh-CN.md                 # 中文文档
├── LICENSE                          # MIT
├── .gitignore
├── SKILL.md                         # user-level DSH skill
├── cordis-patch.yml                 # one loader entry (documentation)
├── plugin/
│   ├── package.json                 # name: dsh-token-saver
│   └── index.js                     # apply(ctx, config)
├── Install-TokenSaver.ps1           # one-shot installer
├── Uninstall-TokenSaver.ps1         # one-shot uninstaller
├── tests/
│   ├── patch-sanity.ps1             # YAML patch sanity test
│   └── fixtures/
│       └── dsh-token-saver-entry.yml
└── .github/
    └── workflows/
        └── yaml-syntax.yml           # runs the test on every push/PR
```

## How it works

DSH loads Cordis plugins via `cordis.patch.yml` entries with stable `id`s.
The installer copies:

- `SKILL.md` → `$DSH_HOME/skills/token-saver/SKILL.md`
- `plugin/` → `$DSH_HOME/profiles/<profile>/node_modules/dsh-token-saver/`
- the entry block → `$DSH_HOME/profiles/<profile>/cordis.patch.yml`

On startup, DSH resolves the entry's `name:` to the npm package and mounts
the `apply(ctx, config)` plugin in the profile's plugin tree. Two event
listeners (waterfall-mode) wire up:

- `tools/post-execute` — replaces oversized `text` blocks before the durable
  log records them.
- `system-prompt/assemble` — trims long tool descriptions before the
  request leaves for the provider.

A third builtin, `harness.defineTool`, exposes the counters as the
`token_saver_stats` Tool.

## Compatibility

### YAML syntax (DSH `<=2026-08-24`)

`cordis.patch.yml` is loaded by `@deepseek-ai/cordis-plugin-loader` using
`js-yaml@4`'s `JSON_SCHEMA` extended with the `!!js` tag. That parser
**rejects** mixed YAML syntax where a flow collection `[…]` opens on one
line and a block list `- …` opens on the next:

```yaml
[
- id: dsh-token-saver
  name: dsh-token-saver
```

```text
missed comma between flow collection entries
```

`dsh web` then aborts at boot.

The installer is aware of this:

- Detects the legacy `[]` or `[\n…\n]` flow wrapper around the list and
  unwraps it before writing.
- Writes the new entry in **pure block** form (`- id: …` at the top
  level, no surrounding `[` / `]`).
- Repairs an already-mixed-syntax file on the next run instead of
  silently breaking DSH boot again.

### Loader path resolution

The plugin entry's `name: dsh-token-saver` resolves through the profile's
own `node_modules/` first, then any parent `node_modules/` up the tree.
Node finds `~/.dsh/profiles/web/node_modules/dsh-token-saver/` automatically
without needing the dependency to be recorded in `package.json`.

### Plugin DSH

| DSH | Yes? |
| --- | --- |
| `dsh-base` + `dsh-web-app` (default web profile) | ✅ |
| `dsh-base` only (headless) | ✅ |
| any custom profile built on `dsh-base` | ✅ |

> The bug where the installer emitted `[\n- id: …` (mixed flow + block)
> and crashed DSH at boot is fixed. The installer now always writes
> pure block syntax. If your `cordis.patch.yml` was left in the broken
> state by an older release, run the installer again and it will repair
> the file.

No required runtime dependencies beyond Node's built-in `node:zlib` (used by
DSH itself) — the plugin source is plain CommonJS.

## License

MIT.
