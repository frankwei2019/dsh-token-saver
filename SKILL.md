---
name: token-saver
description: Use when auditing token usage in a DSH session — proactively inspect cacheRead, output, and per-step prefix cost, recommend head/tail thresholds, and verify the trim plugin is doing its job.
---

# Token Saver (DSH)

You work inside DeepSeek Harness sessions where every step pays for both fresh
**input** tokens and `cacheRead` prefixes. This skill gives you the language
and habits to spot waste, propose fixes, and verify them.

## When to engage

- The user asks about token cost, billing, or cacheRead specifically.
- You suspect a long tool result, a sprawling skill catalog, or repeated tool
  listings might be inflating the prefix cache.
- Before starting a long task: estimate how many steps it will take and
  whether the prefix cost dominates over output cost.
- After every ~10 turns of heavy tool use, run an audit if the user has it on.

## What you can do

1. **Read live token usage** by calling `cordis_inspect_query` against the
   `session/created` resource — or, if a `slim_stats` Tool is registered
   (after the trim plugin is mounted), call it directly.
2. **Audit a past session** by walking `session.jsonl.zstd` events; for each
   `assistant/chunk` whose `chunk.type === "usage"`, sum
   `inputTokens + cacheReadTokens + outputTokens` and label the turn
   "cache-dominant", "output-dominant", or "balanced".
3. **Recommend thresholds**: tell the user about `toolResultPruner`'s
   `thresholdChars`, `headChars`, and `tailChars`. Defaults are 8192/4096/1024;
   recommend 2000/1100/600 for low-token sessions.
4. **Recommend preset**: when the user's toolset is the same across sessions,
   suggest they switch to a `slim`-style preset that disables rarely-used
   tools (`tool-subagent`, `tool-web`, `tool-workflow`, `tool-ralph`,
   `tool-cordis`).

## Talking points for the user

Always frame advice in the **3-bucket cost** vocabulary:

- **fresh input** = `uncached inputTokens` (full price per provider)
- **cacheRead** = `cacheReadTokens` (usually ~7% of input price; dominant in
  long sessions)
- **output + reasoning** = paid per token at output rate

If cacheRead is rising across many steps while output stays low, the
**prefix is bloated**. Trim the prefix first, not the model.

## What you must NOT do

- Do not invoke dynamic Plugins that turn off `sandbox/mode` or `approval/policy`
  on the user's behalf. Asking the user is fine; flipping for them is not.
- Do not promise a specific token saving — providers and plans vary. Quote the
  observable ratio and let the user decide.
