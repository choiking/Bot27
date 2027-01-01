<p align="center"><img src="Resources/AppIcon.png" alt="Bot27 标志" width="128" height="128"></p>

# Bot27

[English](README.md)

**一个免费、开源的个人 bot。使用你自己的模型，部署在你自己的电脑上。**

<p align="center"><img src="demo.gif" alt="Bot27 演示" width="360"></p>

<p align="center"><a href="demo.mp4">看完整视频</a></p>

## 为什么选 Bot27

- **免费**：用你已有的 Claude 或 ChatGPT 登录，或你自己的 xAI key。
- **在你自己的电脑上操作浏览器和电脑**：GrokBot 和 Muse 都不支持。
- **数据归你**：无需账号，聊天和记忆只存在你的电脑上。
- **自托管**：不需要服务器。

## 功能

- **多个 bot**：各自有名字、头像、指令和模型。
- **三种模型来源**：Claude（Claude Code CLI）、GPT（Codex CLI）、Grok（xAI API）。
- **可编辑的记忆**：每个 bot 有 `AGENTS.md`、`SOUL.md`、`USER.md`、`MEMORY.md`，以及每日笔记 `memory/YYYY-MM-DD.md`。
- **夜间整理**：每天凌晨 3 点把每日笔记中的长期信息整理进 `MEMORY.md`。
- **一个 bot 一个会话**：聊天太长会自动总结，不会截断。
- **任务和定时任务**：单次或定时运行，支持间隔、运行时段和时区。
- **连接**（Claude 和 GPT）：Gmail、Google 日历等。只读，唯一例外是写邮件草稿。
- **电脑和浏览器操作**（Claude 和 GPT）：默认关闭，可为每个 bot 单独开启。
- **文件附件**：支持选择或拖入图片、PDF、Word（`.doc`/`.docx`）、Excel（`.xlsx`）、PowerPoint（`.pptx`）和 UTF-8 文本文件。文档会提取文字，每个文件最多 60,000 个字符、文件大小上限 100 MB，不包含原排版和内嵌图片。扫描 PDF 需要先识别为可搜索文本；旧版 `.xls`/`.ppt` 请先转换格式。

## 运行要求

- macOS 14+
- Swift 5.9（Xcode 或 Command Line Tools）
- 至少满足一项：
  - [Claude Code](https://claude.com/claude-code)，已登录（`claude`）
  - Codex CLI 0.147.0+，已登录（`codex login`）
  - 一个 xAI API key

**可选设置**

- **电脑操作**：授予 Bot27「辅助功能」和「屏幕录制」权限。
- **GPT 浏览器操作**：安装 ChatGPT 桌面应用，并在其中开启 Computer Use。
- **GPT 数据源**：在 ChatGPT 中用与 `codex login` 相同的账号连接 Gmail 或 Google Calendar，再在 Bot 的 **Settings → Proactivity → Data sources** 中开启。
- **Claude 浏览器操作**：安装 [Claude in Chrome](https://code.claude.com/docs/en/chrome#prerequisites)，并登录与 Claude Code 相同的账号。

## 主动思考

在 Bot 的 **Settings → Proactivity → Proactive check-ins** 中单独开关。升级时，已开启 Gmail 或 Google 日历后台检查的 Bot 默认开启。新建 Bot 和原来只用聊天的 Bot 默认关闭。之后开关数据源不会改变这项设置。

Bot27 运行期间，Bot 会在当地时间 08:00–22:00 使用所选 GPT 或 Claude 模型，结合近 7 天最多 16 条普通聊天消息、对话摘要、用户偏好、未完成的任务和已有提醒，判断现在是否值得跟进。每次评估会占用模型额度。无需连接邮箱或日历，也不会额外查询它们。后台只用 `USER.md` 的偏好条目，不读取私有 `MEMORY.md` 和附件。建议只发到该 Bot 的聊天，不执行任务或修改记录。

| 主动程度 | 评估间隔 | 每天最多主动发言 |
| --- | --- | --- |
| Low | 4 小时 | 1 条 |
| Balanced | 2 小时 | 2 条 |
| High | 1 小时 | 4 条 |

数据源检查频率单独生效。聊天结束后至少等 10 分钟，同一条依据 72 小时内不重复提醒。没有合适的建议时保持安静。如需桌面横幅，请在应用的 **Settings → Notifications** 打开 **Notify me about new replies**。

## 自动跟踪待办

每个 Bot 默认开启 **Settings → Proactivity → Automatically track tasks**。在新对话中提到“周五前要交报销单”，Bot 可以在 **Tasks** 创建待办。之后说“已经交了”，或已启用的 Gmail 检查收到对应的完成确认，Bot 可以更新原条目并归入 **Completed**。只完成部分步骤时，摘要会显示剩余事项。识别由当前模型在回复和邮件检查时完成，不额外发起模型请求，也不批量扫描旧聊天。

点击任务可修改标题、进度、状态或可选的运行说明，也可以重新打开或删除条目。自动识别的任务不会在后台定时自动执行，点击右侧 ▶ 即可让 Bot 在聊天中主动核实进展或继续推进；定时任务仍按原方式运行。关闭自动跟踪会保留已有条目。邮件识别仅适用于已在 **Data sources** 中开启 Gmail 的 Bot，沿用原来的检查时段和频率。

## Google 日历

在 **Settings → Proactivity → Data sources** 中打开 **Google Calendar** 并保存。它和 Gmail 可以分别开关。在聊天中同意新的日历连接也会开启提醒。原有的聊天连接仍然只供聊天使用，直到你在数据源中打开日历。

Bot27 运行时会在当地时间 08:00–22:00 检查主日历。**Automatic** 默认每 5 分钟检查一次，**Low、Balanced、High** 分别查看未来 10、30、60 分钟的日程。如果选择的检查间隔更长，会至少查看到下一次检查。全天、已取消和已拒绝的日程会跳过。会议改期后可以按新时间再次提醒。后台检查只读，不调用模型。

## 邮箱

先在 Claude 或 ChatGPT 中连接 Gmail。在 **Settings → Proactivity → Data sources** 打开 **Gmail** 并保存。这个 Bot 就能查阅邮件、按要求写草稿并主动提醒重要事项，无法发送邮件。在聊天中同意新的 Gmail 连接也会启用这些功能。

- **Data check frequency（检查频率）**默认为自动。支持轻量查询时，紧急跟进每分钟查一次，普通跟进每 3 分钟查一次，收件箱每 5 分钟查一次。选择固定间隔后，收件箱和跟进使用相同频率。分钟级选项需要轻量查询支持。
- **Proactivity level（主动程度）**默认选中 Balanced，提醒重要邮件和截止事项。Low 只提醒紧急邮件，High 还会提醒无需回复的有用进展。三档都会提醒你明确要求跟进的回复。

直接告诉 Bot “我在等 Alex 回复报价邮件”即可跟进。在回复下方点击 **Stop** 可停止这条跟进。应用运行时，自动检查仍遵守静默时段和每日上限。后台检查只读，模型分析会使用订阅额度。

主动程度和检查频率按 Bot 保存。关闭 Gmail 并保存会断开该 Bot 在当前服务商下的 Gmail 连接，清除跟进和检查状态，保留这两项偏好和聊天中的摘要。标注 **Chat only** 的旧连接仍只允许在聊天中使用。要启用主动提醒，请在 **Data sources** 中打开 Gmail。

## 构建

```bash
./build.sh
open build/Bot27.app
```

重新构建后请先退出 Bot27 再打开。如果钥匙串里有 "Bot27 Local Signing" 证书，重新构建后权限会保留。

## 数据

所有数据保存在 `~/Library/Application Support/Bot27/`，xAI key 保存在 macOS 钥匙串中。
