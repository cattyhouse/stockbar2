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
| 只在交易时段请求 | `TradingTime.swift` 统一闸门 09:30–11:30 / 13:00–15:00，周一至周五（Asia/Shanghai） |

## 架构
```
Sources/
  Stockbar2Core/           # 纯逻辑，可自检
    Model.swift            # Quote / Watch / 代码规范化
    TradingTime.swift      # 交易时段闸门（唯一判定）
    QuoteService.swift     # 腾讯行情批量拉取 + GBK 解码 + 解析
    SearchService.swift    # 腾讯 smartbox 搜索 + 解析
    Store.swift            # ~/.config/stockbar2/stocks.json
    QuoteStore.swift       # ~/.config/stockbar2/quotes.json（缓存）
    AppModel.swift         # 状态、增删、刷新调度
  Stockbar2/               # AppKit 外壳
    StatusBarController.swift  # NSStatusItem + NSMenu + 添加/删除交互
    main.swift             # AppDelegate + 10 秒刷新定时器（内部闸门二次校验）
Tests/Stockbar2SelfTest/   # 无 XCTest 依赖的自检 executable
```

## 为什么不用 XCTest
本机 Command Line Tools 的 SwiftPM 编译测试 target 时报告 `unable to resolve module dependency: 'XCTest'`，用最小独立包复现同样错误，确认是环境限制而非代码问题。因此改用自检 executable，用 `swift run -c release Stockbar2SelfTest` 运行，断言覆盖格式、代码解析、行情解析、交易时段边界。

## 数据来源
- 行情：腾讯 `https://qt.gtimg.cn/q=...`（批量，GB18030 编码，免费公开接口）
- 搜索：腾讯 smartbox `https://proxy.finance.qq.com/ifzqgtimg/appstock/smartbox/search/get`
- 仅交易时段发请求；非交易时段用本地缓存展示并标 ⚠

## 验证清单
- [x] `swift build -c release` 成功
- [x] `Stockbar2SelfTest` 全部 PASS
- [x] 交易时段启动 App，状态栏渲染，缓存写入真实行情
- [x] 清理临时进程与测试配置
