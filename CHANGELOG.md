# CHANGELOG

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
