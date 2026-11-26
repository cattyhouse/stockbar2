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

```bash
mkdir -p /tmp/Stockbar2.app/Contents/MacOS
cp .build/release/Stockbar2 /tmp/Stockbar2.app/Contents/MacOS/
cat > /tmp/Stockbar2.app/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Stockbar2</string>
<key>CFBundleIdentifier</key><string>local.stockbar2</string>
<key>LSUIElement</key><true/>
</dict></plist>
EOF
open /tmp/Stockbar2.app
```

- 菜单栏直接显示 `价格 涨跌幅`，例如 `1463.10 -0.80% | 12.45 +0.40%`
- 涨为红、跌为绿（红涨绿跌，A 股习惯），与菜单栏背景反色
- 点击菜单栏图标展开完整列表；每行显示 `名称 价格 涨跌幅`
- 菜单里可「添加股票…」（输入六位代码或中文名搜索）、「立即刷新」、「退出」

## 交易时段限制

**只在 A 股交易时段（北京时间 09:30–11:30、13:00–15:00，周一至周五）发送行情请求。** 其他时间不刷新，只显示最后一次成功获取的缓存价格，并加 `⚠` 标识陈旧。这是硬性约束：定时器、`AppModel.refresh()`、手动刷新、添加股票后的刷新全部经过同一个闸门。

## 数据

- 行情：腾讯财经公开接口 `qt.gtimg.cn`
- 搜索：腾讯财经 smartbox
- 配置文件：`~/.config/stockbar2/stocks.json`（自选列表）、`quotes.json`（行情缓存）

仅供个人参考，不构成投资建议。
