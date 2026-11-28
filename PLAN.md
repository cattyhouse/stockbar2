# Stockbar2 实施计划

## 目标
用纯 Swift + AppKit 写一个极简 macOS 菜单栏 A 股行情程序，只用 Command Line Tools（不装 Xcode）即可构建。

## 需求映射
| 需求 | 实现 |
|---|---|
| 状态栏显示 `价格+涨跌幅` | `NSStatusItem.button.attributedTitle`，涨红跌绿，与背景反色 |
| 显示全部自选 | 点击菜单栏弹 `NSMenu`，每行显示名称/现价/涨跌幅 |
| 不装 Xcode 可编译 | SwiftPM + `swift build -c release`，只用 Foundation/AppKit |
| 纯 Swift 原生 | 无 SwiftUI、无第三方依赖、无内嵌脚本 |
| 只显示，无持仓 | 模型中不含成本/数量/盈亏字段 |
| 自动轮询限交易时段 | `TradingTime.swift` 闸门 09:30–11:30 / 13:00–15:00，周一至周五；`refresh(force: false)` 走闸门 |
| 手动刷新不限时段 | 菜单「立即刷新」调用 `refresh(force: true)` 绕过闸门；添加股票、切换数据源同样 force |
| 自动刷新间隔可设置 | 菜单「自动刷新」选 3/5/10/30/60 秒（默认 10，最小 3）；3 秒来自实测行情更新时间戳；`SettingsStore` 白名单校验 + 持久化；AppDelegate 按间隔重建定时器 |
| 行情接口手动选择 | `QuoteSource` 枚举（腾讯/新浪），菜单子菜单切换，保存到 `settings.json`，不自动切换 |
| 增删自选 | 菜单「添加股票…」；每只股票行的子菜单「删除」，立即持久化 |
| 股票设置面板 | 菜单「股票设置…」打开 `NSPanel` + `NSTableView`：顶部输入框添加、行尾眼睛切换显示、行尾删除、拖动重排；全部立即落盘 |
| 列对齐与着色 | `StockColumnLayout` 统一算列宽（名称/代码/价格/涨跌幅），菜单用 tab stop、面板用四列 label，均左对齐不靠空格；涨跌色由 `PriceMovement` 判定，平盘中性 |
| 一键安装+开机启动 | Makefile：`make install` 打包 .app + ad-hoc 签名 + LaunchAgent + 启动 |

## 架构
```
Sources/
  Stockbar2Core/           # 纯逻辑，可自检
    Model.swift            # Quote / Watch / QuoteSource / 代码规范化
    TradingTime.swift      # 交易时段闸门（唯一判定）
    QuoteService.swift     # 两数据源拉取+解析（腾讯/新浪）+ GBK 解码 + 完整性校验
    SearchService.swift    # 腾讯 smartbox 搜索 + 解析
    Store.swift            # ~/.config/stockbar2/stocks.json
    QuoteStore.swift       # ~/.config/stockbar2/quotes.json（缓存）
    SettingsStore.swift    # ~/.config/stockbar2/settings.json（数据源）
    AppModel.swift         # 状态、增删、数据源切换、刷新调度
  Stockbar2/               # AppKit 外壳
    StatusBarController.swift  # NSStatusItem + NSMenu + 添加/删除交互
    StockSettingsWindowController.swift # 「股票设置」面板：添加/删除/显示开关/拖动重排
    main.swift             # AppDelegate + 10 秒刷新定时器（内部闸门二次校验）
Tests/Stockbar2SelfTest/   # 无 XCTest 依赖的自检 executable
```

## 为什么不用 XCTest
本机 Command Line Tools 的 SwiftPM 编译测试 target 时报告 `unable to resolve module dependency: 'XCTest'`，用最小独立包复现同样错误，确认是环境限制而非代码问题。因此改用自检 executable，用 `swift run -c release Stockbar2SelfTest` 运行，断言覆盖格式、代码解析、行情解析、交易时段边界。

## 数据来源
- 行情（手动选择，不自动切换）：
  - 腾讯 `https://qt.gtimg.cn/q=...`（GB18030，涨跌幅在字段 32）
  - 新浪 `https://hq.sinajs.cn/list=...`（需 Referer，涨跌幅由现价/昨收计算）
  - 任一接口返回不完整即报错，不静默降级
- 搜索：腾讯 smartbox `https://proxy.finance.qq.com/ifzqgtimg/appstock/smartbox/search/get`
- 仅交易时段发请求；非交易时段用本地缓存展示并标 ⚠

## 为什么这些操作放在独立面板，而不是直接在下拉菜单里
`NSMenu` 不支持行重排；只有给菜单项设置自定义 `view` 时，且仅在「非粘滞」菜单跟踪（按住鼠标不放）期间，该 view 才会收到 `mouseDragged:`（Apple 归档文档《Views in Menu Items》）。状态栏菜单是粘滞的（松手后仍展开），在其中拖行没有可靠 API 支持。因此保留现有菜单与全部交互不动，另开一个小面板做拖动排序。

## 顺序语义
自选顺序的唯一真相是 `stocks.json` 的数组顺序。`AppModel.move(from:to:)` 只移动数组元素并立即持久化，`menuQuotes()`/`statusBarQuotes()` 都按该顺序输出，所以菜单列表与菜单栏文字天然一致。

## 验证清单
- [x] `swift build -c release` 成功
- [x] `Stockbar2SelfTest` 全部 PASS
- [x] 交易时段启动 App，状态栏渲染，缓存写入真实行情
- [x] `make install` 成功：App 装入 `/Applications`，LaunchAgent state=running，缓存写入真实行情
- [x] 手动切换数据源（设置持久化）、增删自选（删除持久化）均通过自检
- [x] 拖动排序：自检覆盖 move 语义（上移/下移/首尾/越界/持久化）与菜单栏顺序联动
- [x] 实测「股票设置」面板可拖动重排，重排后菜单与菜单栏顺序同步
- [x] 面板内添加/删除/显示开关均可用且立即落盘
- [x] 清理临时进程与测试配置
