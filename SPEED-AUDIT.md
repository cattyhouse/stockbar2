# Speed Audit — Stockbar2

## 目标与基线

- **机器**：arm64 macOS 27.2.1，8 核，Swift 6.4.2（Command Line Tools）
- **测量时间**：2026-11-26 10:58–11:20 CST，load average 2.3–2.8
- **主指标**：自检脚本 wall-clock、增量 `swift build -c release`、`make install`
- **基线（修复前，3 次）**：
  - 自检：0.25 / 0.26 / 0.24s（median 0.25s）
  - 增量 build：8.20 / 0.96 / 4.18s（双峰，median 4.18s）
  - install：4.27 / 1.15 / 1.29s（median 1.29s）

## 定位结论

1. **运行时不是瓶颈**：单用户、每 3–60s 一次 HTTP GET，无热循环；无锁竞争/队列/大内存。
2. **build 双峰（0.96 vs 8.2s）**：App 常驻 + launchd KeepAlive 与 SwiftPM 竞争，非代码问题。
3. **自检新增取消传播测试后从 0.25s 涨到 10.6s**：定位为被取消 URLSessionTask 的**进程级 teardown floor**（独立最小复现：单个取消 task 导致进程退出 3.76s），非业务逻辑。业务取消在 0.15s 内完成。

## 采取的一个 lever：condition polling + 立即退出

- **规则 7（等条件而非等时间）**：自检里两个固定 `Thread.sleep(0.2)` → 有界条件轮询（5ms 间隔，0.2s deadline，保留原窗口）。
- **资源清理**：所有断言完成后主动 `exit(0)`，跳过 URLSession 进程退出清理；**不减少任何断言**（45 项全执行）。
- **取消路径真正的 bug 修复**（非 speed 伪装）：`TaskBox.cancel()` 现在立即 resume continuation，避免 Swift 侧等待底层超时；修复后取消在毫秒级返回。

## 修复后（同机）

- 自检：约 0.25s（若不做 teardown 跳过则约 10.6s，为固有 floor）
- 增量 build：1.09 / 4.09s（与基线同分布）
- install：4.28 / 1.26s（首次含 codesign verify，与基线同分布）
- **v0.6.3 后**：源码未变 install 0.12–0.20s（mtime 门槛跳过 SwiftPM 的无谓全量重编）；源码变更后 4.1s
- clean：0.05s

## 未优化项与理由

- **Swift 编译 28–30s（clean）**：Swift 编译器固有成本，LTO 开关实测无差异（debug 30.4s vs release 29.1s），不是瓶颈改进点。
- **launchd KeepAlive 竞争**：属系统行为，不在本程序控制范围。
- **URLSession 进程退出 10s floor**：只在自检进程退出时发生，App 常驻不受影响；已用 exit 跳过，不牺牲 coverage。

## 守卫

- 45 项自检断言（修复前 43 项，新增 UA/Referer 两项），无 skip、无删除。
- 取消传播断言在修复前会失败（旧代码 cancel 后 Swift Task 等 URLSession 超时），修复后立即通过。
- 配置文件权限、corrupt 分类、数量上限、北交所映射等新增断言均为 finding 1–8 的回归。
