# Stockbar2

极简 macOS 菜单栏 A 股行情显示工具。只显示价格和涨跌幅，没有持仓、盈亏、图表、提醒。

## 编译（不需要 Xcode）

只需要安装 macOS Command Line Tools（`xcode-select --install`），然后：

```bash
cd ~/make/stockbar2
swift build -c release
```

产物：`.build/release/Stockbar2`

运行自检：

```bash
swift run -c release Stockbar2SelfTest
```

## 使用

直接运行 `.build/release/Stockbar2`（无 Dock 图标，只在菜单栏显示奶牛以外的文字行情）。

为了让 macOS 正确识别为后台 App，建议包成 `.app`：

一键安装到 `/Applications` 并开机运行：

```bash
make install     # 按需编译（源码未变则跳过）+ 签名 + 注册 LaunchAgent + 启动
make uninstall   # 停止 + 移除 LaunchAgent + 删除 /Applications/Stockbar2.app
make test        # 运行自检
make clean       # 删除整个 SwiftPM 构建缓存（.build/，约 130MB）
make distclean   # clean + 删除用户配置（自选/设置/行情缓存，不可恢复）
```

- 菜单栏直接显示 `价格 涨跌幅`，例如 `1463.10 -0.80% | 12.45 +0.40%`
- 状态栏尾部符号：**⏸** = 非交易时段，自动刷新已停止（正常）；**⚠** = 交易时段行情陈旧/请求失败；无符号 = 行情正常
- 涨为红、跌为绿（红涨绿跌，A 股习惯），与菜单栏背景反色
- 点击菜单栏图标展开完整列表；每行显示 `名称 价格 涨跌幅`
- 菜单里可「添加股票…」（输入六位代码或中文名搜索）、「立即刷新」、「退出」
- 每只股票行的子菜单里有「删除」；删除后立即从列表、状态栏和配置文件中移除
- 菜单里的「行情接口」子菜单可手动选择：腾讯财经 / 新浪财经，选择保存到 `settings.json`，不做自动切换
- 菜单里的「自动刷新」子菜单可设置间隔：**3 / 5 / 10 / 30 / 60 秒**，默认 10 秒；保存到 `settings.json`，改完立即生效
  - 3 秒是行情数据的最小有意义间隔：实测腾讯行情时间戳严格每 3 秒更新一次，再快只会拿到同一快照；3 秒也远低于腾讯接口建议的 ≥100ms 请求间隔

## 交易时段限制

**自动轮询**间隔默认 10 秒，可设为 3/5/30/60 秒，且只在 A 股交易时段（北京时间 09:30–11:30、13:00–15:00，周一至周五）发送行情请求。其他时间不自动刷新，只显示最后一次成功获取的缓存价格，并加 `⚠` 标识陈旧。

**手动刷新（菜单「立即刷新」）不受交易时段限制**——任何时候点击都会发请求，方便你盘前/盘后/周末查价。用户主动操作（添加股票、切换数据源）也立即刷新，不受闸门约束。

## 数据

- 行情（手动选择其一）：腾讯 `qt.gtimg.cn` / 新浪 `hq.sinajs.cn`
- 搜索：腾讯财经 smartbox（与行情源无关）
- 配置文件：`~/.config/stockbar2/stocks.json`（自选列表）、`quotes.json`（行情缓存）、`settings.json`（数据源选择）

仅供个人参考，不构成投资建议。
