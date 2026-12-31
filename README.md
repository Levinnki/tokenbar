# TokenBar

在 macOS 菜单栏查看 **Codex、Antigravity 和 OpenCode 火山网关** 的本机 Token 用量、账户额度与重置预告。每个人在自己的 Mac 上运行，无需部署服务器或配置 TokenBar 账号。

<p align="center">
  <img src="docs/light.png" alt="日间模式下的七日用量、未读预告和 OpenAI 字符图案" width="46%">
  <img src="docs/dark.png" alt="夜间模式下的额度、月余额和 Antigravity 字符图案" width="46%">
</p>

上图使用合成数据。公告日期、用量和金额仅作界面示例。

## 从源码安装

需要 **macOS 13 或更高版本** 和 Apple Command Line Tools（Swift 5.8 或更高版本）。已在 Apple Silicon 上验证。仓库提供源码和构建脚本，应用在本机编译并临时签名。构建无需 T3 Code、Homebrew 或额外的 Swift 包。

> 可以单独使用 Codex。需要 AGY 周额度时，再安装并登录 Antigravity CLI。仅本机模式可暂停 AGY 在线查询、X 公告和面板动画。

1. 在终端运行 `xcode-select -p`。如果没有开发工具，运行 `xcode-select --install`，等待安装完成。
2. 可选。需要 AGY 周额度时，在自己的 Mac 上安装并登录 Antigravity CLI，确认 `"$HOME/.local/bin/agy" usage --json` 能返回周额度。如果已安装在其他位置，可以在上述路径创建指向本机可信 `agy` 可执行文件的符号链接。无需把凭据放进项目。
3. 在一个还没有 `tokenbar` 子目录的目录里运行以下命令。

```zsh
git clone https://github.com/Levinnki/tokenbar.git &&
cd tokenbar &&
./build.zsh &&
mkdir -p "$HOME/Applications" &&
ditto .build/TokenBar.app "$HOME/Applications/TokenBar.app" &&
open "$HOME/Applications/TokenBar.app"
```

也可以[下载源码 ZIP](https://github.com/Levinnki/tokenbar/archive/refs/heads/main.zip)，解压后在终端进入 `tokenbar-main` 目录，从 `./build.zsh` 那一行开始执行。首次安装前如果目标位置已有同名应用，请先核对并备份。

首次启动时如需完全跳过在线查询，将最后一行换成 `open "$HOME/Applications/TokenBar.app" --args --local-only`。此选项会保留到下次启动。已经运行的实例请直接使用右键菜单切换。

4. 单击菜单栏 `[=]`，打开设置，按自己的合同修改火山预算和单价，按需开启「登录 Mac 时自动启动」。应用没有 Dock 图标。

**更新**时先在菜单栏右键退出 TokenBar。用 Git 安装的用户可在项目目录执行 `git pull --ff-only`，然后从 `./build.zsh` 开始重新构建、复制并打开。卸载时先关闭登录启动，再退出并移除 `~/Applications/TokenBar.app`。无需删除任何模型工具的会话目录。

## 本机数据与排查

TokenBar 读取当前 macOS 用户目录下的记录，不会把本机用量或对话内容发送到 GitHub 或公告镜像。每台 Mac 独立统计，AGY 与 Codex 周额度对应各自登录的账号。公告镜像会收到获取公开帖子的网络请求。

| 数据源 | 默认读取位置 |
| --- | --- |
| Codex | `~/.codex/sessions/` 和 `~/.codex/archived_sessions/` |
| Antigravity | `~/.gemini/antigravity-cli/conversations/` 和 `~/.t3/userdata/providers/antigravity/*/antigravity-acp/conversations/` |
| OpenCode 火山网关 | `~/.local/share/opencode/opencode.db` 中提供商标识为 `volcengine` 的记录 |

缺少对应会话文件时该项显示不可用。若工具使用了自定义目录，当前版本不会自动发现它。只想查看本机汇总或排查面板故障，可运行下面的命令。它会读取本机记录和已缓存的额度与公告，无需在线查询。

```zsh
"$HOME/Applications/TokenBar.app/Contents/MacOS/TokenBar" --report
```

## 使用

菜单栏默认显示 `[=]` 和今天三项的合计。设置中可单独开关今日合计和 Codex 剩余额度。单击打开面板。右键可刷新、切换「仅本机模式」或退出。点顶部「Txray ›」或右键菜单「Txray · 协议、配置与测试…」打开内置诊断页。面板顶部的外观按钮可在跟随系统、白天、黑夜之间循环，设置中也可以直接选择。

把指针放在柱状图上，用触控板双指左右滑动，或按住鼠标左右拖动。柱子和日期会一起平移，每屏显示七天。向右拖出更早的记录，向左拖回最近几天。触控板方向跟随 macOS 的自然滚动设置。浏览历史时，上方统计保持当前选择。

单击柱子或日期查看当天统计，反色日期表示当前选择。悬停可查看完整日期和精确用量。用日期箭头逐日切换，点「今天」返回最近七天并恢复今日统计。

在设置或右键菜单中开启「仅本机模式」后，自动更新、手动刷新和唤醒都只读取本机数据。面板使用静态标志，保留 AGY 额度与公告缓存，仍可查看历史、标记公告已读。切换前已发起的 AGY 命令可能仍会执行完毕。点击原帖链接会打开浏览器。关闭该模式会立即恢复在线查询。

在线模式下展开面板后，OpenAI 和 Antigravity 的立体 ASCII 标志在同一位置轮流出现。每枚标志从正面开始，沿竖轴匀速转满一圈（20 秒），回到正面后才散成鸟群，再聚成下一枚。鸟群过渡持续 3.78 秒，目标 60 帧/秒。收起面板会停止绘制，开启「减弱动态效果」后标志保持静止。斜线 [/]、井号 [#] 和加号 [+] 分别代表 AGY、GPT 和火山，矩形条填充越长表示剩余额度越多。余额条用深浅灰色区分剩余与已用，不显示边框。每日用量柱状图保留密集的 ASCII 字符，图表和余额条均跟随日夜模式切换。设置中还能隐藏合计、更改火山单价和预算，或管理登录启动。

## Txray 协议、配置与测试

使用 [Txray](https://github.com/lsjfy-open-com/Txray-macos) 时，先在其控制中心准备好内核和工作配置。TokenBar 无需单独安装代理内核。没有使用 Txray 的用户可以直接跳过此页。

- **协议与监听**。进入页面或手动刷新时读取 `~/Library/Application Support/Txray/config.json`。优先选择 Mixed 入站，其次为 HTTP、SOCKS。显示本机地址、入站和已保存的出站协议、传输与安全设置、路由规则和 DNS 服务数量。当前监听进程可能仍在使用旧配置，多进程共用端口时无法判断具体出口。
- **查看配置**。默认仅显示摘要。点击「查看配置 → 显示完整配置」才在本地显示 JSON 原文。原文可能含密钥，请避免共享屏幕。原文不写入 TokenBar 偏好设置、诊断报告或公告请求。
- **校验与修改**。「校验配置」调用 Txray 目录下的 `Core/xray run -test`。只导入可信的 Xray JSON。确认导入或改端口后，先用内核校验，再将旧文件分别备份到 `config.backup.json` 或 `config.port-backup.json`，同名备份会更新。修改端口还会检查本机端口占用。保存后需在 Txray 控制中心重启内核，并按需同步系统或应用代理。TokenBar 不更改系统代理。
- **测试链路**。手动通过所选本机代理请求 `https://www.gstatic.com/generate_204`，Mixed 入站分别测试 HTTP 和 SOCKS5。只接受 HTTP 204，耗时包含代理连接和 HTTPS 请求。仅测试无需认证的本机回环地址，测试成功无法证明其他应用的流量走了同一路由。「仅本机模式」下需单独确认本次联网，AGY 和公告继续暂停。

从未运行状态启动应用可追加 `--args --txray` 直接打开该页。使用 `--args --txray-test` 会同时执行配置校验和链路测试。仅本机模式下该参数只触发配置校验。

## Codex 常规重置提醒

面板同时显示周额度和 5 小时额度的剩余比例、倒计时及本地重置时间。悬停可查看快照时间。超过 1 小时的快照标为「旧」，菜单栏用 `≈` 标记旧余量。已过重置时间的窗口显示「待更新」，并从菜单栏和提醒中移除。多个账号共用同一会话目录时，显示的是最新有效记录所属账号的快照。

在「设置 → Codex 重置提醒」中选择「不限」或最低剩余比例，首次启用时允许 macOS 通知。默认关闭。提醒沿用 TiboWatch 的本地规则。

- 所有有效窗口均达到所选比例才提醒。例如选择 30%，周额度余 80%、5 小时额度余 29% 时不提醒。
- 周额度进入重置前 24、6、1 小时，5 小时额度进入最后 1 小时时各提醒一次。每分钟刷新和唤醒时都会检查。错过多个节点只提醒最近一个，两个窗口同时满足时合并通知。
- 退出期间不发送通知。仅本机模式下照常提醒，无需额外的在线服务。旧快照可能与当前余额不同，请在 Codex 核对。仅关闭常规提醒不会影响 X 公告。

## X 额外重置公告

点「X 重置公告」进入公告页，可打开 **GPT-6-Luna 识别重置公告**。默认使用本地规则。开启后，TokenBar 复用已登录的 Codex CLI，使用 `gpt-6-luna` 分析候选帖，消耗该账号的 Codex 额度。首次启动也可传入 `--args --enable-luna`。仅本机模式暂停 RSS 和 Luna，关闭 Luna 开关可恢复本地规则。

- 需要支持隔离临时会话的 Codex CLI（本机用 0.180.0 验证），以及有该模型权限的账号。程序查找 `~/.local/bin/codex`、`/opt/homebrew/bin/codex`、`/usr/local/bin/codex`。如需登录，在终端用 `codex login` 完成。
- 先在本地筛选最近 14 天的帖子，每次最多分析 8 条。TokenBar 通过标准输入向本地 Codex 传递候选帖的公开正文、作者、编号、发布时间和对应服务，交给 OpenAI 判读。不附带本机用量、聊天记录或密钥。发送前检查模型名、临时会话和工具隔离，不允许改用其他模型。没有新候选时不会为刷新启动模型。
- 仅对明确面向全体用户、日期在太平洋时间今天至未来 45 天内、判定为高置信的额外重置显示未读提示。范围受限、日期不清或分析失败时，帖子会列在「待核对」下，不触发提醒。明确指向原日期的较新撤回可移除同产品同日期的预告。常规周额度及 5 小时额度的提醒独立运行。
- 候选帖及判定缓存在本机，刷新和重启会复用相同帖子。单批分析最长等待约 45 秒，失败后至少间隔 15 分钟再自动尝试，同一版本的帖子失败 3 次后只在手动刷新时重试。模型可能漏判或误判，以原帖和账户实际额度为准。

### 来源与时间

- 菜单栏的 ! 和灰色预告卡片里的 [!] 代表有未读公告。点今日合计下方的预告卡片进入公告页，日期、发布者、原文节选与 X 原帖链接会显示在一起，查看后清除未读标记。关闭面板、重启和普通刷新都不会把未查看的公告标为已读。仅保留今天和接下来安排的日期。
- 运行期间每 5 分钟通过公开 RSS 镜像检查 [Tibo](https://x.com/thsottiaux)、[Google Antigravity](https://x.com/antigravity) 和 [Varun Mohan](https://x.com/_mohansolo) 的帖子和回复。也可手动刷新。使用 www.nitter.cf，失败时轮换 www.xitter.cf。镜像可能延迟或不可用，既不需要 X 登录，也不会把用量记录发给镜像。
- 识别英文明确预告和常见简写，按美国太平洋时间（PT）计算发帖日、明天及到期边界。按服务和日期去重。公告页显示该日期覆盖的本地时间范围，不能据此推断具体执行时刻。图片、玩笑、评论、撤回、未给日期或表述模糊的消息可能误判或漏报，请核对原帖。
- AGY 还会临时刷新额度。最近 30 天内识别到的最新即时公告单独显示，不触发未来日期提醒。所有额外公告都不更改服务商返回的周重置时间。火山仅显示本地用量和预算。
- 各账号和 AGY 额度查询分别计算失败次数，前两次失败后约 15 秒重试。连续 3 次失败后，面板底部显示受影响的来源和重试按钮，之后约每分钟重试。此时菜单栏显示 `?`（有未读公告时优先显示 `!`），本地合计和面板仍可用。未安装 AGY 会跳过其查询和重试。有正常响应但没有新消息视为成功。

## 统计范围

使用 Mac 当前时区和公历。每天从 00:00 开始，每周从周一开始，每月从 1 日开始。历史视图中的周、月用量截至所选日末。服务商账户额度始终为最近取得的账户快照，重置时间使用本地时间。过期快照显示「待更新」。周额度与本机自然周用量的起止时间可能不同。

| 来源 | 本机用量 | 余额 |
| --- | --- | --- |
| AGY | 按 Antigravity CLI 和 T3 Antigravity ACP 的会话库中步骤元数据估算。含新输入、读取缓存和输出。缺少计数的回复按存储长度每 3 字节约 1 token 估算，可能漏掉上下文。 | 通过本机 `agy usage --json` 获取各模型组返回的周剩余比例。 |
| GPT · Codex | 读取 Codex 本地会话和归档的 JSONL 及 Zstandard 压缩文件，包含使用同一目录的 T3。跳过重复累计值，优先计本次调用的总数。 | 从同一次用量事件提取周窗口（10080 分钟）和 5 小时窗口（300 分钟），不跨快照拼接。 |
| 火山网关 | 从 OpenCode v2 的 SQLite 库按 `volcengine` 和消息类型过滤，含回复及压缩调用。累加输入、输出、推理和缓存读写。 | 按本地记录和统一单价估算。历史视图也使用当前设置。 |

默认月预算 3000 元，每亿 token 15 元，共 200 亿 token。火山仅计算自然月余额，每月 1 日按本地时间重新起算。剩余 token 按月初额度减去本月用量计算，剩余金额按月预算减去本月花费计算，两者最低显示 0。本周用量仍按周一统计，跨月时只扣当月部分。金额和余额为本机估算，以服务商账单为准。其他设备、ChatGPT 网页和未写入本机日志的请求不在统计中。

本机每分钟检查更新，只重新解析变化的文件。AGY 每 15 分钟查询一次，手动刷新会重新查询。程序以只读方式打开用量库，不读取密钥文件，不另存会话内容。设置、提醒去重所需的重置时间、AGY 最近一次周额度快照、匹配到的公开公告、Luna 候选与判定及已读状态保存在本机偏好设置中。相关工具的本地格式发生变化时可能需要更新解析器。

## 开发

在安装 Apple Command Line Tools 的 Mac 上，以下命令都可离线执行。

```zsh
/usr/bin/python3 -B -m unittest discover -v
./build.zsh
.build/TokenBar.app/Contents/MacOS/TokenBar --report
```

测试使用临时合成数据。`--report` 只打印汇总、已缓存的限额、重置预告和警告，Codex 的 `limits` 条目用 `windowMinutes` 区分窗口。显式追加 `--live-quota` 会通过 AGY 命令刷新查询，同时传入 `--local-only` 时跳过该查询。运行应用可用 `open .build/TokenBar.app`，同一时间仅保留一个实例。用已安装的可执行程序加 `--login-status` 检查 macOS 登录项，首次运行可加 `--enable-login` 注册。

配置保存和子进程管理复用 [Txray v3.2.0](Vendor/Txray/README.md) 的 Swift 源码，保留 [MIT 许可](Vendor/Txray/LICENSE)。应用不分发 Xray-core 或节点配置。

其余依赖为系统框架、SQLite 与 [Zstandard 1.5.7](https://github.com/facebook/zstd/tree/v1.5.7/build/single_file_libs) 的只解压源码。Vendor/zstd 中包含上游脚本生成的 zstddeclib.c、配套头文件和 BSD 许可证。

标志按 [OpenAI](https://openai.com/favicon.svg) 与 [Google Antigravity](https://antigravity.google/favicon.svg) 的轮廓转写为字符，仅用于标识数据来源。TokenBar 是本机独立工具。
