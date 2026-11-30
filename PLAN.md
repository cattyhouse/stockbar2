# Stockbar2 实施计划

## 目标
用纯 Swift + AppKit 写一个极简 macOS 菜单栏 A 股行情程序，只用 Command Line Tools（不装 Xcode）即可构建。

## 需求映射
| 需求 | 实现 |
|---|---|
| 状态栏显示 `名称首字+价格+涨跌幅` | `NSStatusItem.button.attributedTitle`，首字紧贴价格、同色，涨红跌绿，与背景反色 |
| 显示全部自选 | 点击菜单栏弹 `NSMenu`，每行显示名称/代码/价格/涨跌幅 |
| 不装 Xcode 可编译 | 直接调用 `swiftc`（Makefile 两阶段：Core 出 `core.o`+`.swiftmodule`，再静态链接），只用 Foundation/AppKit |
| 纯 Swift 原生 | 无 SwiftUI、无第三方依赖、无内嵌脚本 |
| 只显示，无持仓 | 模型中不含成本/数量/盈亏字段 |
| 自动轮询限交易时段 | `TradingTime.swift` 闸门 09:15–09:25 / 09:30–11:30 / 13:00–15:00，周一至周五；`refresh(force: false)` 走闸门 |
| 手动刷新不限时段 | 菜单「立即刷新」调用 `refresh(force: true)` 绕过闸门；添加股票、切换数据源同样 force |
| 自动刷新间隔可设置 | 菜单「自动刷新」选 3/5/10/30/60 秒（默认 10，最小 3）；`SettingsStore` 白名单校验 + 持久化；AppDelegate 按间隔重建定时器 |
| 行情接口手动选择 | `QuoteSource` 枚举（腾讯/新浪），保存设置面板下拉选择到 `settings.json`，不自动切换 |
| 增删自选 | 「股票设置」面板顶部输入代码/名称添加；行尾删除，立即持久化 |
| 股票设置面板 | 菜单「股票设置…」打开 `NSWindow` + `NSTableView`：顶部输入框添加、行尾眼睛切换显示、行尾删除、拖动重排；全部立即落盘 |
| 列对齐与着色 | `StockColumnLayout` 统一算列宽（名称/代码/价格/涨跌幅），菜单用 tab stop、面板用四列 label，均左对齐不靠空格；涨跌色由 `PriceMovement` 判定，平盘中性 |
| 一键安装+开机启动 | Makefile：`make install` 打包 .app + ad-hoc 签名 + LaunchAgent + 启动 |

## 架构
```
Sources/
  Stockbar2Core/           # 纯逻辑，可自检
    Model.swift            # Quote / Watch / QuoteSource / 代码规范化 / 菜单栏首字
    StatusBarText.swift    # 菜单栏单段文字拼接（首字 + 价格或 代码 --），纯逻辑可自检
    TradingTime.swift      # 交易时段闸门（唯一判定）
    QuoteService.swift     # 两数据源拉取+解析（腾讯/新浪）+ GBK 解码 + 完整性校验
    SearchService.swift    # 腾讯 smartbox 搜索 + 解析
    Store.swift            # ~/.config/stockbar2/stocks.json
    QuoteStore.swift       # ~/.config/stockbar2/quotes.json（缓存）
    SettingsStore.swift    # ~/.config/stockbar2/settings.json（数据源）
    AppModel.swift         # 状态、增删、数据源切换、刷新调度
  Stockbar2/               # AppKit 外壳
    StatusBarController.swift  # NSStatusItem + NSMenu + 菜单更新/面板入口
    StockSettingsWindowController.swift # 「股票设置」面板：添加/删除/显示开关/拖动重排
    main.swift             # AppDelegate + 自动刷新定时器（加到 .common，菜单展开也刷新）
Tests/Stockbar2SelfTest/   # 无 XCTest 依赖的自检 executable
```

## swiftc 构建必须显式指定 SDK 版本
链接时 `ld` 会把 `-target arm64-apple-macosx12.0` 的部署版本当作 SDK 版本，写进 `LC_BUILD_VERSION.sdk`。
系统据此判定 App 面向旧 SDK，套用旧窗口渲染路径（标题栏 28pt 而非 32、窗口按钮约束 12 而非 14、圆角放大）。
该差异对 AppKit API 完全不可见，只能读 Mach-O 发现。因此 Makefile 用 `PLATFORM_ARGS`
显式传 `-platform_version macos <部署版本> <SDK版本>`。

## 为什么不用 XCTest，也不用 SwiftPM

本机 Command Line Tools 编译 XCTest 测试 target 时报 `unable to resolve module dependency: 'XCTest'`（最小独立包也可复现，属环境限制），因此改用自检 executable。

构建方式从 SwiftPM 换成直接调用 `swiftc`：
- SwiftPM 把约 198 MB 的系统框架模块缓存（`AppKit.pcm` 等）放进 `.build/`，项目目录因此膨胀到 209 MB；`swiftc` 用系统缓存目录，项目内只剩自己的产物（约 1.6 MB）
- 本项目只有两个可执行产物、无第三方依赖，SwiftPM 的依赖管理用不上
- 代价：失去文件级增量编译。改任何源文件都要整模块编译（实测约 1.8 s，全量约 7 s）

Core 是独立模块（App 与自检都 `import Stockbar2Core`），必须两阶段编译；且必须 `-wmo` 整模块编译，逐文件 `-c` 会因跨文件类型不可见而报 `cannot find type`。

## 数据来源
- 行情（手动选择，不自动切换）：
  - 腾讯 `https://qt.gtimg.cn/q=...`（GB18030，涨跌幅在字段 32）
  - 新浪 `https://hq.sinajs.cn/list=...`（需 Referer，涨跌幅由现价/昨收计算）
  - 任一接口返回不完整即报错，不静默降级
- 搜索：腾讯 smartbox `https://proxy.finance.qq.com/ifzqgtimg/appstock/smartbox/search/get`
- 仅交易时段发请求；非交易时段用本地缓存展示并标 ⏸

## 为什么这些操作放在独立面板，而不是直接在下拉菜单里
`NSMenu` 不支持行重排；只有给菜单项设置自定义 `view` 时，且仅在「非粘滞」菜单跟踪（按住鼠标不放）期间，该 view 才会收到 `mouseDragged:`（Apple 归档文档《Views in Menu Items》）。状态栏菜单是粘滞的（松手后仍展开），在其中拖行没有可靠 API 支持。因此保留现有菜单与全部交互不动，另开一个小面板做拖动排序。

## 顺序语义
自选顺序的唯一真相是 `stocks.json` 的数组顺序。`AppModel.move(from:to:)` 只移动数组元素并立即持久化，`menuQuotes()`/`statusBarQuotes()` 都按该顺序输出，所以菜单列表与菜单栏文字天然一致。

## 菜单栏股票名称首字（v0.12.0）

需求：菜单栏里每只股票的**价格左侧**显示该股名称的首个字，用于在多只股票时快速分辨。

### 规则
| 项 | 决定 |
|---|---|
| 取字来源 | `Watch.name`（即 `stocks.json` 里的名称）的第一个**字素簇** |
| 名称为空 / 全空白 | **不加首字**，不退回代码首字母（否则会出现 `s144.00`） |
| 拼接方式 | 首字与价格**直接相连**，不加空格：`茅144.00 +2.10%`（最省菜单栏宽度） |
| 着色 | 首字与价格同色（涨红跌绿，平盘中性），一行不出现两种颜色 |
| 缺行情时 | 沿用现有 `代码 --`，前缀首字：`药sh603259 --`，用中性色 |
| 影响范围 | **仅菜单栏文字**；下拉菜单四列、设置面板、`stocks.json` 格式均不变 |

### 实现位置
- `Watch.menuBarBadge`（Core，纯逻辑、可自检）：名称去首尾空白后取第一个 `Character`；空则返回 `""`
- `StatusBarText.segment(watch:quote:)`（Core）：把「首字 + 正文」拼成一段纯文本，正文为 `compactText()` 或 `代码 --`
- `StatusBarController.statusTitle`（AppKit）：只负责按段着色与插入 ` | ` 分隔符

这样「取哪个字」「怎么拼」都在 Core 里，可由 `make test` 覆盖；AppKit 层仅剩颜色映射。

## 下拉菜单的实时更新（v0.12.1 修复）

### 问题
下拉菜单展开期间，行情每 3 秒变化，但菜单里的价格/涨跌幅固定不动；菜单关闭再打开才看到新值。

### 根因
`StatusBarController.render()` 的 `menuStructureKey` 错误地包含了 `quote.price` 与 `quote.changePercent`。
列宽虽然依赖价格位数，但菜单行的 tab stop/富文本可以在同一个 `NSMenuItem` 对象上更新；
真正需要 `rebuildMenu()`（替换 `item.menu`）的只有自选/顺序/显示开关/数据源/刷新间隔这些结构性变化。
把价格放进 key 后，每次行情更新都会 `rebuildMenu()`，而 AppKit 对**已经展开**的 `NSMenu` 不会显示新对象，
于是用户看到“下拉列表不更新”。

### 设计原则
- 结构 key 只描述“菜单项集合/顺序是否变化”，不含行情数值
- 行情数值变化只走 `updateRowTitles()`，就地更新现有 `NSMenuItem.attributedTitle`
- `updateRowTitles()` 按最新全部行重算列宽，因此价格位数变化（如 99→100）也能正确对齐
- 宽字符/Kern/tab stop 逻辑保持不动，避免破坏此前对齐修复
- 回归测试放在 Core 自检中：用纯字符串计算同一 key 的等价逻辑，断言行情变化不触发重建

## 验证清单
- [x] `make build`（swiftc）成功，产物无自定义 dylib 依赖
- [x] `Stockbar2SelfTest` 全部 PASS
- [x] 交易时段启动 App，状态栏渲染，缓存写入真实行情
- [x] `make install` 成功：App 装入 `/Applications`，LaunchAgent state=running，缓存写入真实行情
- [x] 手动切换数据源（设置持久化）、增删自选（删除持久化）均通过自检
- [x] 拖动排序：自检覆盖 move 语义（上移/下移/首尾/越界/持久化）与菜单栏顺序联动
- [x] 实测「股票设置」面板可拖动重排，重排后菜单与菜单栏顺序同步
- [x] 面板内添加/删除/显示开关均可用且立即落盘
- [x] 下拉菜单展开期间价格实时更新（修复 menuStructureKey 回归）
- [x] 清理临时进程与测试配置
