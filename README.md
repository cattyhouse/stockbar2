# Stockbar2

一个极简的 macOS 菜单栏 A 股行情查看器：**只显示价格和涨跌幅**，没有持仓、盈亏、图表、提醒或自动更新。

原生 Swift + AppKit 编写，不依赖 SwiftUI 或任何第三方库。只需要 Apple Command Line Tools 即可编译，不需要安装 Xcode。

## 编译与运行

前置条件：安装 Command Line Tools（`xcode-select --install`）。

```bash
cd ~/make/stockbar2
make build        # 编译 release 版本
make test         # 运行自检（可注入时段、可模拟网络，验证全部行为）
make install      # 安装到 /Applications + 注册开机启动 + 立即运行
```

产物路径：`.build/out/Products/Release/Stockbar2`（`.build/release` 是它的符号链接）。

推荐用 `make install` 运行。它会生成标准的 `Stockbar2.app`（`LSUIElement`，无 Dock 图标）、做 ad-hoc 签名、安装到 `/Applications`，并通过 LaunchAgent 开机自动启动。直接使用裸二进制不在支持范围内。

其他维护命令：

```bash
make uninstall    # 停止服务、删除 LaunchAgent 和 /Applications/Stockbar2.app
make clean        # 删除 .build/ 构建缓存（约 130 MB）
make distclean    # clean + 删除 ~/.config/stockbar2（自选、设置、缓存，不可恢复）
```

## 菜单栏显示

- 直接显示每只自选股的 `价格 涨跌幅`，例如：`1463.10 -0.80% | 12.45 +0.40%`
- 涨为红、跌为绿（A 股习惯），颜色与菜单栏背景反色
- 涨跌幅固定两位小数（如 `+2.10%`、`-3.20%`）；价格按品种精度显示（股票/指数 2 位，ETF/LOF 3 位）
- 多只股票用 ` | ` 分隔

**状态栏尾部符号（自动更新）：**

| 符号 | 含义 |
|---|---|
| 无符号 | 交易时段内，行情正常 |
| ⏸ | 非交易时段，自动刷新已暂停（正常，不是故障）；显示的是最后一次缓存价格 |
| ⚠ | 交易时段内获取数据失败或行情陈旧（异常） |

⏸ 会在午休（11:30）、收盘（15:00）后自动出现，开盘集合竞价（09:15）或午盘（13:00）时自动消失，由独立的 2 秒时段检查定时器驱动，不依赖行情刷新间隔。

## 菜单功能

点击菜单栏文字展开菜单：

- **股票列表**：每行显示 `名称 价格 涨跌幅`
- **删除股票**：每只股票行的子菜单里点「删除」，立即从列表、状态栏和配置文件中移除
- **添加股票…**：输入六位代码或中文名搜索，多个结果时弹出选择框；支持沪市、深市、北交所 A 股（含 ETF/LOF）
- **立即刷新**：手动拉取一次。不受交易时段限制，盘前/盘后/周末也能用
- **行情接口**：手动选择腾讯财经或新浪财经（默认腾讯）。不做自动故障切换，选择保存到 `settings.json`
- **自动刷新**：可选 3 / 5 / 10 / 30 / 60 秒，默认 10 秒；改完立即生效
- **退出**：停止程序

添加股票会立即刷新；切换数据源也会立即刷新（都不受交易时段闸门约束）。

## 交易时段与刷新行为

- 自动轮询只在北京时间 **周一至周五 09:15–09:25（开盘集合竞价）、09:30–11:30、13:00–15:00（含 14:57–15:00 收盘集合竞价）** 发送行情请求（边界包含）；09:25–09:30 不交易，不请求
- 非交易时段不自动发任何请求，只显示缓存价格并加 ⏸；手动刷新是唯一例外
- 3 秒是最小可选间隔：实测腾讯行情时间戳每 3 秒更新一次，再快只会拿到相同快照；3 秒也远低于腾讯建议的 ≥100ms 请求间隔
- 请求带 10 秒总超时；取消（退出、并发刷新）会传播到底层网络任务
- 数据不完整（接口返回的股票数量少于请求数）、字段异常、HTTP 错误都会报错并显示 ⚠，不会静默用错误数据覆盖缓存

## 数据来源

- **行情**（手动选择其一）：
  - 腾讯财经 `qt.gtimg.cn`（默认，免 Referer，批量查询）
  - 新浪财经 `hq.sinajs.cn`（需 Referer）
- **搜索**：腾讯 smartbox `proxy.finance.qq.com`（与行情源选择无关）

均为免费公开接口、无 API Key、无 SLA；仅供个人参考，不构成投资建议。

## 更新交易日历（每年一次）

程序内置了一份 A 股休市日表（`Sources/Stockbar2Core/TradingCalendar.swift` 的 `closedDays2026`），用于避开法定节假日。每年更新一次即可，运行时不请求任何日历服务。

**数据源**：
- 主源：`https://api.ashareapi.com/v1/trade-calendar?year=2027&trading_only=true`（返回全年交易日列表，免费无 Key）
- 交叉核对：`https://fund.2morning.com/api/v1/calendar/is-trading?date=2027-10-01`（逐日判断，免费额度 10 次/分）

**更新步骤**（以 2027 年为例，通常 10–11 月官方公布次年安排后才有数据）：

1. 拉取次年交易日列表：
   ```bash
   curl -sS 'https://api.ashareapi.com/v1/trade-calendar?year=2027&trading_only=true' \
     | python3 -c 'import sys,json,re; print(re.findall(r"\|\s*(\d{4}-\d{2}-\d{2})\s*\|\s*是\s*\|", json.load(sys.stdin)["data"]))'
   ```
2. 用「次年所有周一至周五 − 上一步的交易日」得到工作日休市日列表（约 19 天）。
3. 抽查几个休市日，用交叉核对接口确认（`is_trading: false, reason: holiday`）。
4. 编辑 `Sources/Stockbar2Core/TradingCalendar.swift`：把 `closedDays2026` 改名为 `closedDays2027`，替换数组内容，并同步修改 `isClosed()` 里的年份前缀判断（`"2027-"`）。
5. 在 `Tests/Stockbar2SelfTest/main.swift` 的交易时段断言中补上几个 2027 年节假日。
6. `make test` 全过 → `make install` 重新安装。

未内置表的年份，程序退化为「只按周一至周五 + 时段判断」，不会误判为休市。

## 如何观察它是否真的在发请求

最简单的方法是看行情缓存文件的修改时间——App 每次**成功**请求后都会重写该文件：

```bash
stat -f '%Sm' ~/.config/stockbar2/quotes.json
```

交易时段每轮刷新后时间戳会变化；非交易时段（⏸）或刷新失败时保持不变。想连续观察可以：

```bash
while true; do date '+%H:%M:%S'; stat -f '  缓存更新: %Sm' ~/.config/stockbar2/quotes.json; sleep 5; done
```

更底层的方法（请求瞬间连接很短命，容易漏抓）：

```bash
lsof -nP -p $(pgrep -x Stockbar2 | head -1) -iTCP | grep -E 'gtimg|sinajs'
nettop -p $(pgrep -x Stockbar2 | head -1) -l 1
```

## 配置与持久化

配置目录：`~/.config/stockbar2/`，目录权限 `0700`，文件权限 `0600`：

| 文件 | 内容 |
|---|---|
| `stocks.json` | 自选股列表（代码 + 名称） |
| `settings.json` | 数据源选择、自动刷新间隔 |
| `quotes.json` | 最近一次成功获取的行情缓存 |

自选上限 100 只，配置文件上限 64 KiB。启动时从这些文件恢复；损坏文件会报错而不是被静默当成空配置。需要重置时执行 `make distclean`。

## 自检覆盖

`make test` 运行 64 项断言，包括：状态栏格式与两位小数、沪深北代码规范化、三种市场的数据源映射、行情解析的边界情况（时间戳缺失、NaN、字段不足、非法状态码）、搜索过滤与错误分类、交易时段边界、持久化与权限、数量上限、手动刷新与取消传播、以及**交易时段翻转时 ⏸ 的自动显示/消失与请求的真实暂停/恢复**。
