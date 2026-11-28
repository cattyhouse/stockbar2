# CHANGELOG

## v0.9.1 (2026-11-28)

- 股票设置面板去掉「（菜单栏隐藏）」文字提示：行尾眼睛图标已经表达该状态，文字是重复信息
- 菜单栏下拉列表的股票行也显示股票代码，列布局与设置面板完全一致
- 修复菜单栏下拉列表股票行整行发灰：无 `action` 的 NSMenuItem 会被系统自动判为 disabled，加 `menu.autoenablesItems = false` 并显式 `isEnabled = true`
- 菜单股票行改为富文本：价格与涨跌幅按涨红跌绿着色（此前只有状态栏文字有颜色）
- 两处统一为四列「名称 / 代码 / 价格 / 涨跌幅」左对齐：新增 `StockColumnLayout`（宽字符宽度、列宽取全表最大值、tab stop 位置），菜单用 `NSTextTab`，面板用四个独立 label + 等宽数字字体；都不再用空格凑对齐
- 修复平盘被染红：`+0.00%` 原先按前缀判为上涨；改为 `PriceMovement` 按数值判定，0 为平盘（中性色）
- 面板数字列改用真正等宽的字体，价格跳动时字宽不再抖动
- 自检 110 → 127 项

## v0.9.0 (2026-11-28)

- 菜单里的「添加股票…」「调整顺序…」以及每行子菜单的显示/隐藏、删除全部收进一个面板，改名「**股票设置…**」
  - 顶部输入框 + 「添加」（回车也可提交），不再弹窗输入
  - 每行行尾：眼睛图标切换菜单栏显示、删除按钮（带确认 sheet）
  - 行仍可拖动重排，顺序与显示开关互不影响
- 股票列表每行固定显示 `名称 代码`（`贵州茅台 sh600519`），避免重名混淆
- 菜单精简：不再有 per-row 子菜单，空列表提示改为「打开股票设置」
- `make test` 15.2s → 1.2s，`make install` 5s → 0.9s（详见 v0.8.1）
- 自检 110 项

## v0.8.1 (2026-11-28)

- 修复 `make test` / `make install` 每次全量编译：根因是 SwiftPM 默认构建引擎 `swiftbuild` 在 CLT-only 环境下每隔一轮把整个 Stockbar2Core 判为 dirty，全量重编 13 个文件并重链两个产物（实测 0.97s / 5.1s 交替；`--disable-build-manifest-caching` 无效）
- 改用 `--build-system native`：稳定 0.66s 不重编，并已验证仍正确响应源文件新增/修改/删除
- `make test` 直接跑已构建的自检二进制，不再经 `swift run`（后者会自己再做一次构建判定）
- `BUILD_DIR` 改用 SwiftPM 两种引擎都维护的 `.build/release` 符号链接，不写死内部布局
- 修复刷新取消要等满 10s 才返回：`URLSession` 在 `task.cancel()` 之后不会立刻回调，会挂到 `requestTimeout`；新增 `CancelSignal` 与取数任务竞争，取消时立即返回，同时仍显式 cancel 底层 task（否则 `stopLoading` 从不被调用）

## v0.8.0 (2026-11-28)

- 新增「调整顺序…」：菜单里打开一个 `NSPanel` + `NSTableView` 小面板，鼠标拖动行即可重排自选股
- 顺序的唯一真相是 `stocks.json` 数组顺序：`AppModel.move(from:to:)` 移动后立即写盘，菜单列表与菜单栏文字顺序同步生效
- 新增 `ReorderDropCalculator`（Core，纯逻辑）：负责把 NSTableView 的 DropOn 落点改写成插入边界、把「插入位」换算成最终下标，并把「拖回原位」判定为不动，避免无意义写盘与重绘
- 拖动源行从 draggingInfo 的 pasteboard 读取，并校验 `draggingSource` 必须是本表格：外部拖入一律拒绝
- 隐藏的股票同样可拖动，`showInMenuBar` 与顺序正交；单只股票、空列表、越界下标均安全
- 保留原菜单与全部交互不变（`NSMenu` 本身不支持行重排；自定义 view 只在非粘滞菜单跟踪期间收到 `mouseDragged:`，状态栏菜单是粘滞的）
- 自检 79 → 107 项；另外用一次性 harness 直接驱动真实 `ReorderWindowController` 的拖动数据源回调验证 13 项（拖动→顺序→写盘、拒绝外部拖入、DropOn 改写、空列表）

## v0.7.2 (2026-11-26)

- LaunchAgent 去掉 `KeepAlive`，只保留 `RunAtLoad`：登录时启动一次，用户退出后不再被 launchd 强行拉起
- 实测：SIGTERM 结束进程后 launchd 状态为 not running，未自动重启

## v0.7.1 (2026-11-26)

- 修复菜单展开期间价格静止：Timer 原注册在默认 run loop mode，NSMenu 打开时 run loop 进入 eventTracking mode 导致定时器停摆；现改为 `RunLoop.main.add(timer, forMode: .common)`
- 菜单改为结构/内容分离：仅在自选或设置变化时重建 NSMenu，行情更新只改每行标题，使已展开菜单也能实时刷新

## v0.7.0 (2026-11-26)

- 菜单栏显示选择：每只股票子菜单「删除」上方新增「显示/隐藏」开关，只显示勾选的股票；默认全部显示、新股票默认显示；状态持久化到 stocks.json（旧配置缺字段默认显示）
- 自检 79 项

## v0.6.9 (2026-11-26)

- 去掉过期内置节假日表：TradingCalendar 只使用运行时表（手动更新或首次自动拉取的结果）
- 首次启动自动兜底：AppDelegate 发现无当年日历时后台自动拉取一次，失败静默降级为工作日判断
- 实测删除 calendar.json 后重启，自动生成 19 个休市日；自检 73 项

## v0.6.8 (2026-11-26)

- 交易日历改为 App 内一键更新：菜单「更新交易日历…」拉取当年+下一年，存到 `~/.config/stockbar2/calendar.json` 并立即生效，无需重编译/重启
- 新增 CalendarService（API 拉取+解析，兼容 JSON 信封）、CalendarStore（持久化），运行时表优先于内置表，失败保留旧表并弹窗报错
- 自检补日历解析/持久化/运行时覆盖断言，共 71 项；真实 API 拉取验证得到 19 个休市日（与内置表一致）

## v0.6.7 (2026-11-26)

- 内置 2026 年 A 股工作日休市表（19 天，法定节假日/调休休市），`isTradingTime` 先查表，节假日不再误判为交易时段
- 数据源：api.ashareapi.com 全年交易日历 + fund.2morning.com 逐日交叉核对；README 写明每年手动更新方法
- README 新增「如何观察它是否真的在发请求」：用 `stat -f '%Sm' ~/.config/stockbar2/quotes.json` 看缓存更新时间
- 自检补节假日断言，共 64 项

## v0.6.6 (2026-11-26)

- 交易时段纳入 A 股集合竞价：09:15–09:25 开盘集合竞价开始刷新；13:00–15:00 已含 14:57–15:00 收盘集合竞价；09:25–09:30 不交易
- 自检补充集合竞价边界断言（09:15/09:25 内、09:26 外、14:58/15:00 内、15:01 外），共 60 项

## v0.6.5 (2026-11-26)

- 重写 README：功能逐项写具体（菜单栏格式/符号/菜单操作/刷新策略/数据源/持久化/自检覆盖）
- 修复文档错误：原"非交易时段显示 ⚠"改为正确的 ⏸；补齐可选刷新间隔中的 10 秒；修正裸二进制运行说明，改用 make install；统一产物路径描述

## v0.6.4 (2026-11-26)

- 修复"到点不自动显示 ⏸"：原来 badge 只在行情 refresh 回调里被动更新，时段翻转后可能长时间不刷新；新增可注入的 `isTrading` 与独立的 2 秒时段检查定时器，交易状态翻转时主动触发 UI 重绘
- 端到端自检（可注入时段开关）验证：到点自动显示 ⏸ + 自动重绘 + `refresh(force:false)` 不发请求；恢复交易时 ⏸ 自动消失 + 重绘 + 请求恢复
- 实测午休时段缓存 12 秒未变化（真的暂停刷新）
- 自检 53 项全过

## v0.6.3 (2026-11-26)

- 修复"源码未变 make install 仍全量重编 29s"：SwiftPM 6.4 新构建系统即使无变更也会交替全量重编；Makefile 改为用产物/源码 mtime 门槛，源码未变直接跳过 build
- 实测：源码未变 install 0.12–0.20s；touch 源码后 4.1s 重建；随后又跳过
- 保留 `make build` 为强制构建入口

## v0.6.2 (2026-11-26)

- 消除全部编译 warning：TaskBox/SearchTaskBox 标注 `@unchecked Sendable`（内部 NSLock 保护全部状态）；Makefile 精确过滤 CLT-only 环境的 2 条固定 ld 搜索路径 warning，其他输出与失败码不受影响
- 状态栏新增状态符号：⏸ 表示非交易时段自动刷新已停止（正常），⚠ 表示交易时段行情陈旧/请求失败；逻辑抽到 Core 的 `StatusBadge`，自检 45 项覆盖

## v0.6.1 (2026-11-26)

- 去掉东方财富数据源：实测该接口对本机 IP 触发风控（curl/URLSession 连续空回复，HTTP=000），导致菜单持续显示 stale ⚠；保留腾讯/新浪两个稳定源
- 删除 `QuoteSource.eastmoney`、东财请求/解析代码与专用 UA；菜单数据源子菜单只显示腾讯/新浪
- 自检 41 项（含"只有两种数据源"回归断言），全部通过

## v0.6.0 (2026-11-26)

依据 software-production 标准做完整审查 + speed 审查，修复全部 8 项 finding：
- F1 北交所：裸 9/8 开头归 `bj`，东财 `0.920002` 正确解析为 `bj920002`，双向 secid 映射
- F2 网络请求 deadline 10s + Task 取消传播到 URLSessionTask（含 continuation 立即 resume）
- F3 持久化错误可见化、配置目录 0700/文件 0600、corrupt/missing/tooLarge 分类
- F4 行情解析字段身份/时间戳/isFinite/涨跌幅上限校验；东财 rc!=0 报错；集合完整性校验
- F5 拆分 onQuotesChanged/onSettingsChanged 回调，定时器不再被行情刷新重建
- F6 搜索 HTTP 状态检查、错误分类与超时；UI 显示具体错误
- F7 自选上限 100、配置 64KiB、请求分批 50
- F8 Makefile 原子安装：先装临时目录 + codesign verify，成功后 mv 替换；去掉 pkill
- 东财风控修复：push2 裸请求被断开（实测连续 5 次空回复），加浏览器 UA + Referer 后正常
- 自检扩展到 45 项（含全部 finding 回归）；新增 SPEED-AUDIT.md

## v0.5.4 (2026-11-26)

- 修复 `make clean` 约 0.7 秒的明显延迟：Makefile 顶部 `$(shell swift build --show-bin-path)` 在每次解析时都启动 swiftpm；改为静态产物路径 `.build/out/Products/Release`，clean 实测降到 0.01–0.03 秒
- install 不再依赖动态路径：clean 后直接 `make install` 可正常工作

## v0.5.3 (2026-11-26)

- 修复连续 `make install` 偶发全量重编：临时 `.app` 原打包在 SwiftPM 产物目录内，反复重建/重签会改变产物目录内容，偶发触发 SwiftPM 全量重编；现改到 `.build/stage/`，与产物目录隔离
- 实测连续 5 次 + 删除 stage 后重装，均稳定约 0.8 秒（纯增量），产物目录不再出现 `.app`

## v0.5.2 (2026-11-26)

- 涨跌幅显示改为两位小数：状态栏与下拉菜单均用 `%+.2f%%`（如 `+2.10%`、`-3.20%`）

## v0.5.1 (2026-11-26)

- 修复 `make clean` 未删干净：BUILD_DIR 原硬编码 `.build/release/`，但当前 SwiftPM 实际产物在 `.build/out/Products/Release/`，导致约 132MB 缓存残留；改为 `swift build --show-bin-path` 动态取路径，clean 删整个 `.build/`
- 新增 `make distclean`：clean + 删除 `~/.config/stockbar2`（自选/设置/缓存）
- 实测：clean 后 `.build` 完全消失；重新 install 打包路径正确，App 正常运行

## v0.5.0 (2026-11-26)

- 调查行情接口最小刷新时间：实测腾讯行情时间戳严格每 3 秒更新一次（10:11:57→10:12:00→10:12:03→…），低于 3 秒只会拿到同一快照；资料佐证「约 3 秒一次」，且 3 秒远低于各接口防封阈值
- 刷新间隔选项扩展为 3 / 5 / 10 / 30 / 60 秒，**默认仍为 10 秒**；3 秒为最小可选值，低于 3 秒或非法值回落到 10

## v0.4.0 (2026-11-26)

- 自动刷新间隔可设置：菜单「自动刷新」子菜单选 5 / 30 / 60 秒（默认 10 秒，最低 5 秒），保存到 `settings.json`
- 改动立即生效：AppDelegate 按 `model.refreshInterval` 重建定时器，仅间隔变化时重建
- 设置读写带白名单校验，非法值回落到默认 10 秒；自检覆盖间隔持久化与回落

## v0.3.0 (2026-11-26)

- 手动刷新（菜单「立即刷新」）不再受交易时段限制：盘前/盘后/周末点击也会发请求
- 用户主动操作（添加股票、切换数据源）同样立即刷新，绕过闸门；自动轮询仍严格限交易时段
- `AppModel.refresh(force:)` + 可注入 `now`/`URLSession`，自检用 mock 验证：非交易时段自动刷新 0 请求、手动刷新 1 请求且更新行情

## v0.2.0 (2026-11-26)

- 新增 Makefile：`make install` 一键打包 ad-hoc 签名的 .app、安装到 `/Applications`、注册 LaunchAgent 开机启动并立即运行；`make uninstall` 清理
- 行情接口改为手动选择：腾讯 / 新浪 / 东方财富，菜单「行情接口」子菜单切换，保存到 `~/.config/stockbar2/settings.json`；不做自动切换
- 新浪接口解析：现价由 `现价/昨收` 计算涨跌幅，GB18030 解码（名称中文正常）
- 数据完整性校验：任一接口解析数量不足或为空时报错（不再静默显示半套数据），错误显示在菜单提示
- 每只股票行增加子菜单「删除」，可删除自选并立即持久化
- 自检扩展到 29 项断言（含三数据源解析、设置持久化、增删持久化、交易时段边界）

## v0.1.0 (2026-11-26)

- 初始版本：Swift + AppKit 原生菜单栏 A 股行情显示
- 状态栏显示 `价格 涨跌幅`（涨红跌绿，多只用 `|` 分隔）
- 菜单显示全部自选，支持按六位代码或中文名搜索添加、删除
- 腾讯公开行情接口批量拉取，本地缓存 + 陈旧标识
- 交易时段闸门：只在北京时间周一至周五 09:30–11:30 / 13:00–15:00 发请求
- 无 Xcode 构建：SwiftPM + `swift build -c release`
- 自检程序 `Stockbar2SelfTest`，17 项断言全部通过
