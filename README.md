# AgentTimeline

在 macOS 菜单栏或 Windows 系统托盘旁查看 Codex、Qoder 和 Claude Code 的长任务进度。一个浮窗汇总多个会话，点击卡片看步骤，拖动标题栏可换屏，右滑可隐藏卡片。

## 安装

在桌面系统的终端运行以下命令。

```sh
npx -y https://codeload.github.com/SecondToNull/AgentTimeline/tar.gz/refs/heads/main
```

需要 Node.js 18 或更高版本（含 npx）。macOS 14+ 需要 Xcode Command Line Tools，可用 `xcode-select --install` 安装。Windows 10/11 需要 .NET Framework 4.8 和 Windows PowerShell 5.1。安装器在当前用户目录编译原生程序，注册登录启动，并为三个工具写入个人技能。项目本身没有第三方 npm 运行依赖。

安装后新开一个会话。例如「帮我实现 CSV 导出，补上边界测试并验证结果，使用 agent-timeline 跟踪」。平时照常发任务，工具会根据技能描述自主判断是否跟踪长任务。简短问答和单步修改默认跳过。显式提到 `agent-timeline` 可以要求跟踪。

## 工作方式

- AI 通过技能调用本地命令，按真实进展写入简短状态。触发和更新取决于宿主的技能选择、命令执行权限和可访问的本地目录。桌面端每两秒检查一次任务目录。
- 有计划时按已完成步骤计算进度。缺少计划时显示当前动作和耗时。所有运行任务都有计划时，汇总百分比按总步骤数计算。
- 需要用户回答时悬浮提醒约 10 秒，正常完成时提醒约 6 秒。最后一项结束后自动收起。空闲时点击菜单栏或托盘图标可查看最近四项。
- 右滑只隐藏或归档卡片，原任务继续由 AI 工具控制。可在「隐藏与归档」恢复。若会话被强制中止，最后一次上报的状态可能保留。
- 任务保存在本机 `~/.agent-timeline/tasks`，包含标题、来源、步骤、状态、时间和摘要。请使用脱敏摘要。应用通过本地文件交换数据，桌面端无需联网。

| 工具 | 用户级技能位置 |
| --- | --- |
| Codex | `~/.agents/skills/agent-timeline/SKILL.md` |
| Qoder | `~/.qoder/skills/agent-timeline/SKILL.md` |
| Claude Code | `~/.claude/skills/agent-timeline/SKILL.md` |

Windows 的 `~` 指当前用户主目录。使用 Windows 本机的 AI 工具和终端安装。远程容器、WSL 和云端会话需要单独的文件与命令环境。现有同名技能或用户编辑过的技能会触发冲突提示。

## 更新与卸载

再次执行安装命令可更新。卸载会移除应用、登录启动项和由安装器管理的技能，保留本地任务和手动修改过的技能。

```sh
npx -y https://codeload.github.com/SecondToNull/AgentTimeline/tar.gz/refs/heads/main uninstall
```

## 本地开发

克隆仓库后运行 `node install.cjs`，卸载用 `node install.cjs uninstall`。运行 `node --test` 会在临时目录安装、编译和测试，覆盖并发写入、技能生成、提醒状态、重复安装和卸载。macOS 使用 SwiftUI 和 AppKit，Windows 使用 WinForms。

[MIT License](LICENSE)
