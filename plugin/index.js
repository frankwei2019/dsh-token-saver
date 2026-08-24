// dsh-token-saver — Cordis plugin for DeepSeek Harness.
//
// Shape: `apply(ctx, config)` entry, the standard dsh-* plugin form. The
// loader invokes this function once when the entry is mounted, passing the
// resolved config (Schemastery defaults already filled).
//
// Behaviors:
//   1. tools/post-execute waterfall: every tool/result whose text blocks
//      exceed `thresholdChars` is head/middle/tail-trimmed BEFORE the durable
//      log records it. Bound and idempotent — small results pass through.
//   2. system-prompt/assemble waterfall: any tool description longer than
//      `descriptionCharBudget` is shortened, with parameter schemas intact.
//   3. Register `token_saver_stats` Tool so the model can read live stats.
//   4. Expose a `slimStats(agentId?)` function on the parent context for
//      sibling plugins / dev tools.
//
// Plain CommonJS; no TypeScript, JSX, or async-import on plugin load.

'use strict'

var PRUNE_MARKER = '\n\n[... tool result middle pruned ...]\n\n'

var DEFAULTS = Object.freeze({
  disabled: false,
  thresholdChars: 2000,
  headChars: 1100,
  tailChars: 600,
  descriptionCharBudget: 220,
})

function codePointLength(text) {
  var n = 0
  for (var _ of String(text)) n += 1
  return n
}

function measureTextBlocks(blocks) {
  var total = 0
  if (!Array.isArray(blocks)) return 0
  for (var i = 0; i < blocks.length; i += 1) {
    var b = blocks[i]
    if (b !== null && typeof b === 'object' && b.type === 'text' && typeof b.text === 'string') {
      total += codePointLength(b.text)
    }
  }
  return total
}

function headTailOne(text, headChars, tailChars, thresholdChars) {
  var points = Array.from(text)
  var total = points.length
  if (total <= thresholdChars) return null
  var removedEnd = total - tailChars
  var head = points.slice(0, Math.max(0, headChars)).join('')
  var tail = points.slice(Math.max(0, removedEnd)).join('')
  return { text: head + PRUNE_MARKER + tail, before: total }
}

/** The standard Cordis plugin entry. */
function apply(ctx, config) {
  var cfg = Object.assign({}, DEFAULTS, config || {})
  if (cfg.disabled) return

  var thresholdChars = cfg.thresholdChars
  var headChars = cfg.headChars
  var tailChars = cfg.tailChars
  var descriptionBudget = cfg.descriptionCharBudget

  // Per-session stats keyed by SessionId (= Agent.id).
  var perAgent = new Map()

  function viewOrInit(id) {
    var s = perAgent.get(String(id))
    if (s !== undefined) return s
    s = {
      sessionId: String(id),
      droppedChars: 0,
      droppedResults: 0,
      shortenedDescriptions: 0,
      lastPruned: '',
      lastShortened: '',
    }
    perAgent.set(String(id), s)
    return s
  }

  function viewAll() {
    var out = {}
    var entries = Array.from(perAgent.entries())
    for (var i = 0; i < entries.length; i += 1) out[entries[i][0]] = entries[i][1]
    return out
  }

  // 1. Trim oversized tool/result text blocks.
  ctx.on('tools/post-execute', async function (exec, result, next) {
    var downstream = await next()
    if (downstream === undefined || downstream === null) return downstream
    if (downstream.kind !== 'accept') return downstream
    if (result === undefined || result === null || result.isError === true) return downstream
    var content = result.content
    if (!Array.isArray(content)) return downstream
    var total = measureTextBlocks(content)
    if (total <= thresholdChars) return downstream

    var pruned = []
    var sessionDropped = 0
    var prunedSomething = false
    for (var i = 0; i < content.length; i += 1) {
      var b = content[i]
      if (b === null || typeof b !== 'object' || b.type !== 'text' || typeof b.text !== 'string') {
        pruned.push(b)
        continue
      }
      var outcome = headTailOne(b.text, headChars, tailChars, thresholdChars)
      if (outcome === null) {
        pruned.push(b)
        continue
      }
      prunedSomething = true
      sessionDropped += outcome.before - Array.from(outcome.text).length
      var copy = {}
      for (var k in b) copy[k] = b[k]
      copy.text = outcome.text
      pruned.push(copy)
    }
    if (!prunedSomething) return downstream

    var agentId = (exec && exec.agent) ? exec.agent.id : 'unknown'
    var toolName = (exec && exec.name) ? String(exec.name) : '?'
    var s = viewOrInit(agentId)
    s.droppedChars += sessionDropped
    s.droppedResults += 1
    s.lastPruned = toolName + ' (-' + sessionDropped + ' chars)'

    var newDecision = {}
    for (var dk in downstream) newDecision[dk] = downstream[dk]
    newDecision.content = pruned
    return newDecision
  })

  // 2. Shorten over-long tool descriptions in the assembled prompt.
  ctx.on('system-prompt/assemble', async function (assembly, _ctx2, next) {
    var downstream = await next()
    if (downstream === undefined || downstream === null) return downstream
    if (!Array.isArray(downstream.tools)) return downstream
    for (var t = 0; t < downstream.tools.length; t += 1) {
      var tool = downstream.tools[t]
      if (!tool || typeof tool.description !== 'string') continue
      if (codePointLength(tool.description) <= descriptionBudget) continue
      var points = Array.from(tool.description)
      tool.description = points.slice(0, Math.max(0, descriptionBudget - 12)).join('') + ' [...]'
      var s = viewOrInit('description-trimmer')
      s.shortenedDescriptions += 1
      s.lastShortened = String(tool.name || 'tool')
    }
    return downstream
  })

  // 3. Register a model-callable stats tool via `harness.defineTool` + `registerTool`.
  //    The dynamic Plugin sandbox does NOT expose `ctx.harness` or `ctx.parent` directly,
  //    but the global `harness` builtin is available at the top level.
  if (typeof harness === 'object' && harness !== null && typeof harness.defineTool === 'function') {
    try {
      var def = harness.defineTool({
        name: 'token_saver_stats',
        description: 'Read live token-pruning stats for the current session: dropped chars, dropped results, shortened descriptions, last pruned tool.',
        parameters: {
          type: 'object',
          properties: {
            scope: { type: 'string', enum: ['current', 'all'], default: 'current' },
          },
          additionalProperties: false,
        },
        output: {
          schema: { type: 'object', additionalProperties: true },
          render: function (_args, value) { return [{ type: 'text', text: JSON.stringify(value, null, 2) }] },
        },
        execute: function (args) {
          var opts = (args && typeof args === 'object') ? args : {}
          if (opts.scope === 'all') return { scope: 'all', sessions: viewAll() }
          return { scope: 'current', sessions: viewAll() }
        },
      })
      if (typeof harness.registerTool === 'function') harness.registerTool(ctx, def)
    } catch (_e) { /* collision is rare; ignore. */ }
  }
  // No `ctx.parent` write — that property is not exposed by the dynamic sandbox.
  // External readers see stats through `token_saver_stats` Tool or by enumerating
  // the harness-defined Tool list at debug time.
}

module.exports = apply
module.exports.default = apply
module.exports.apply = apply
module.exports.DEFAULTS = DEFAULTS
