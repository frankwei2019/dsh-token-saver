# dsh-token-saver · 节省 DSH token 的配套技能 + 插件

> 一个 Cordis 插件 + 配套的 DSH 技能：在每个工具结果 **写入 session 日志之前**就把它 head/tail 压缩，并把 system prompt 里臃肿的工具描述一并截短。花了多少 token 实时可读。

[![GitHub](https://img.shields.io/badge/GitHub-frankwei2019%2Fdsh--token--saver-blue)](https://github.com/frankwei2019/dsh-token-saver)
[![yaml-syntax](https://github.com/frankwei2019/dsh-token-saver/actions/workflows/yaml-syntax.yml/badge.svg)](https://github.com/frankwei2019/dsh-token-saver/actions/workflows/yaml-syntax.yml)

> 本文档是中文版。英文版请看 [README.md](README.md)。

## 这是什么、解决什么问题

DSH 跑的每个会话，每一步都要把**整个前缀**重新算进 `cacheRead`。长的工具输出（`pwsh`、`read`、大文件 `grep` …）会让这个前缀越来越长，每一步的 cache 命中账单也水涨船高。

这个项目从两个方向下手：

1. **别让长输出落到 session 里**——挂 `tools/post-execute` waterfall，每个 text 块超过 `thresholdChars` 的部分就地 head/tail。后面的 step 永远只能看到压缩后的版本，cache 也只能消费压缩后的版本。
2. **别把长描述送进 prompt**——挂 `system-prompt/assemble` waterfall，每个工具的 `description` 截到 `descriptionCharBudget` 字符。参数 schema 不动，所以模型依然清楚每个工具支持什么参数。

## 装上后会发生什么

- 实时 head/tail：`tool/result` 文本块 > 2 KB → 保留 1.1 KB 头 + 0.6 KB 尾，中间用 `[... tool result middle pruned ...]` 标记。
- 实时描述截短：system prompt 装配时，所有工具 `description` 超过 220 字符的会被截到 220 字符并附 ` [...]` 后缀。
- 模型可调工具 `token_saver_stats`：随时让模型报当前省了多少。
- 配套的 SKILL.md 让模型按需加载、主动建议省 token 的写法。

## 安装（git clone）

```pwsh
git clone https://github.com/frankwei2019/dsh-token-saver.git
cd dsh-token-saver
pwsh -File .\Install-TokenSaver.ps1
```

脚本做三件事：

| 目标 | 来源 |
|---|---|
| `~/.dsh/skills/token-saver/SKILL.md` | 配套技能 |
| `~/.dsh/profiles/<profile>/node_modules/dsh-token-saver/` | 本地 npm 风格的 plugin 包 |
| `~/.dsh/profiles/<profile>/cordis.patch.yml` | 追加一条 loader entry（纯 block YAML） |

> profile 名称默认是 `web`；如果你的 profile 叫别的，加 `-Profile <name>`：  
> `pwsh -File .\Install-TokenSaver.ps1 -Profile headless`

**重启 `dsh web`** 一次即可，DSH 会读 `cordis.patch.yml` 自动挂载 plugin。

## 安装（不用 git，从 Release 下 zip）

```pwsh
# 解压 dsh-token-saver-*.zip 到任意目录后
pwsh -File .\Install-TokenSaver.ps1
```

## 验证生效

新开会话，让模型：

> 帮我看看 dsh-token-saver 帮我省了多少 token。

模型会调用 `token_saver_stats`，返回 JSON 类似：

```json
{
  "scope": "current",
  "sessions": {
    "<session-id>": {
      "sessionId": "<session-id>",
      "droppedChars": 54217,
      "droppedResults": 14,
      "shortenedDescriptions": 7,
      "lastPruned": "pwsh (-4862 chars)",
      "lastShortened": "ask_user_question"
    },
    "description-trimmer": {
      "sessionId": "description-trimmer",
      "droppedChars": 0,
      "droppedResults": 0,
      "shortenedDescriptions": 7,
      "lastPruned": "",
      "lastShortened": "ask_user_question"
    }
  }
}
```

`droppedChars` 是工具结果实时被裁的累计字符数。`shortenedDescriptions` 是 system prompt 装配时被截短的描述计数。

## 调阈值

编辑 `cordis-patch.yml`（DSH 热重载 patch，**改完不用重启**）：

| 字段 | 默认 | 含义 |
|---|---|---|
| `disabled` | `false` | 改成 `true` 后所有行为跳过（plugin 还在挂着但不做事） |
| `thresholdChars` | `2000` | 工具结果文本块超过这个才裁 |
| `headChars` | `1100` | 保留开头多少字符 |
| `tailChars` | `600` | 保留结尾多少字符 |
| `descriptionCharBudget` | `220` | 工具描述超过这个字符数就被截 |

## 完全卸载

```pwsh
git clone https://github.com/frankwei2019/dsh-token-saver.git
cd dsh-token-saver
pwsh -File .\Uninstall-TokenSaver.ps1
```

> 注意：脚本从 patch 文件删除 entry；从 `node_modules/` 删 plugin；从 `skills/` 删 SKILL 镜像；也会清理 profile `package.json` 里之前自动加的依赖。**它不会**修改任何部署层（shipped preset / DSH 自带的 agent-presets 目录）。

## 仓库文件结构

```
dsh-token-saver/
├── README.md                       # 英文版
├── README.zh-CN.md                 # 中文版（本文）
├── LICENSE                          # MIT
├── .gitignore
├── SKILL.md                         # 用户级 DSH skill
├── cordis-patch.yml                 # 文档：patch entry 内容（脚本里 inline 一份）
├── plugin/
│   ├── package.json                 # name: dsh-token-saver
│   └── index.js                     # apply(ctx, config) — dsh-* 插件入口
├── Install-TokenSaver.ps1           # 一键安装
├── Uninstall-TokenSaver.ps1         # 一键卸载
├── tests/
│   ├── patch-sanity.ps1             # YAML patch 兼容性 sanity test
│   └── fixtures/
│       └── dsh-token-saver-entry.yml
└── .github/
    └── workflows/
        └── yaml-syntax.yml           # GitHub Actions：每个 push / PR 跑 sanity test
```

## 工作原理

DSH 用 `cordis.patch.yml` 加载 Cordis plugin。安装脚本把三个产物写进 DSH 管理的 home 目录：

| 写入位置 | 内容 |
|---|---|
| `$DSH_HOME/skills/token-saver/SKILL.md` | 模型按需加载的技能 |
| `$DSH_HOME/profiles/<profile>/node_modules/dsh-token-saver/` | npm 风格的 plugin 包 |
| `$DSH_HOME/profiles/<profile>/cordis.patch.yml` | 加一段 loader entry（纯 block） |

启动时，DSH 解析 `cordis.patch.yml`，找到 `name: dsh-token-saver` 这个 entry，定位到 `profiles/<profile>/node_modules/dsh-token-saver/`，在 profile 的 plugin tree 里挂一个 `apply(ctx, config)` 节点。它挂两个 waterfall 监听：

- `tools/post-execute`——替换超长 text 块，写入前裁好。
- `system-prompt/assemble`——截短工具描述后，再发给模型。

第三件事通过 `harness.defineTool` 注册一个 `token_saver_stats` Tool，让模型随时能问「目前省了多少」。

## 兼容性

### YAML 语法（DSH `<=2026-08-24`）

DSH 的 `cordis-plugin-loader` 用 `js-yaml@4` 的 `JSON_SCHEMA` + `!!js` 标签扩展来解析 patch 文件。该 parser **拒绝**混合 flow + block 语法——比如 `[` 起头、下一行直接 `- id:`——直接报错 `missed comma between flow collection entries`，`dsh web` 启动就崩。

老版本（v0.1.0）曾经不小心写出这种混合语法，本仓库已修：

- 检测 `[]` 或 `[\n...\n]` 的整文件 flow wrapper，剥掉再写。
- 写入的永远是**纯 block**（`顶部 `- id:`，没有 `[` / `]`）。
- 老的混合语法文件可以被新安装脚本**自动修复**——再跑一次 `Install-TokenSaver.ps1` 就行。

### Loader 路径解析

`name: dsh-token-saver` 这个 npm 名字，Node 会先在 profile 自己的 `node_modules/` 找，找不到再向上一级找。`~/.dsh/profiles/web/node_modules/dsh-token-saver/` 就够了，**不必**在 profile 的 `package.json` 里写 `dependencies`——但安装脚本会兜底补一行，确保老用户也对得上。

### DSH 兼容性

| DSH profile | 可用？ |
|---|---|
| `dsh-base` + `dsh-web-app`（默认 web） | ✅ |
| `dsh-base` only（headless） | ✅ |
| 任何基于 `dsh-base` 的自定义 profile | ✅ |

Plugin 源码是纯 CommonJS，运行时只依赖 Node 内置 `node:zlib`（DSH 本身已依赖）。

## 跑 sanity 测试

仓库自带 `tests/patch-sanity.ps1`——它合成 5 种 `cordis.patch.yml` 起始形态（空、`[]`、`[\n- id: someone\n]`、已 block list + uninstall round-trip），用 DSH 实际用的 `js-yaml@4` schema 解析每个终态。运行：

```pwsh
pwsh -File ./tests/patch-sanity.ps1 -Quiet
```

每次 push / PR 都由 `.github/workflows/yaml-syntax.yml` 在 Ubuntu runner 上跑一次，确保没人未来改坏了 patch 语法。

## License

MIT。

---

> 反馈或 bug report：[frankwei2019/dsh-token-saver/issues](https://github.com/frankwei2019/dsh-token-saver/issues)