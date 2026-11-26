# Stockbar2 — 仅用 Command Line Tools 构建/安装，不需要 Xcode。
APP_NAME      := Stockbar2
BUNDLE_ID     := local.stockbar2
VERSION       := 0.1.0
BUILD_ROOT    := $(CURDIR)/.build
# 静态产物路径：新 SwiftPM 构建系统固定为 .build/out/Products/Release。
# 不用 $(shell swift build --show-bin-path)：那会让每次 make（含 clean）都启动一次 swiftpm，
# 多花约 0.7 秒，且 clean 删除 .build 后该值失效，导致 install 找不到 prerequisite。
BUILD_DIR     := $(BUILD_ROOT)/out/Products/Release
# 打包目录放在 SwiftPM 产物目录之外：否则反复重建/重签 .app 会改变产物目录内容，
# 偶发触发 SwiftPM 全量重编。
STAGE_DIR     := $(BUILD_ROOT)/stage
APP_BUNDLE    := $(STAGE_DIR)/$(APP_NAME).app
INSTALL_PATH  := /Applications/$(APP_NAME).app
STAGED_INSTALL:= /Applications/.$(APP_NAME).new.app
LAUNCH_AGENT  := $(HOME)/Library/LaunchAgents/$(BUNDLE_ID).plist
EXE           := $(BUILD_DIR)/$(APP_NAME)

.PHONY: all build test install uninstall clean distclean

# SwiftPM 在 CLT-only 机器上无条件给 ld 加两个不存在的搜索路径；这是工具链已知行为，
# 与代码无关。只精确过滤这两条文本，其他 warning/error 原样显示且用 pipefail 保失败码。
# 用 awk 子串过滤：只丢弃这两条固定的 ld 搜索路径 warning，其他输出原样保留。
BUILD := set -o pipefail; swift build -c release 2>&1 | awk 'index($$0, x1)==0 && index($$0, x2)==0' x1="/Library/Developer/CommandLineTools/Developer/Library/Frameworks' not found" x2="/Library/Developer/CommandLineTools/Developer/usr/lib' not found"

all: build

build:
	@$(BUILD)

test:
	@set -o pipefail; swift run -c release Stockbar2SelfTest 2>&1 | awk 'index($$0, x1)==0 && index($$0, x2)==0' x1="/Library/Developer/CommandLineTools/Developer/Library/Frameworks' not found" x2="/Library/Developer/CommandLineTools/Developer/usr/lib' not found"

# 智能构建门槛：SwiftPM 6.4 新构建系统即使源码未变也会交替全量重编（约 4s）。
# 这里用产物与源码的 mtime 判断，源码未变就跳过 build，纯安装从 ~29s 降到 ~1s。
# 增量有效性由 mtime 保证：任何源文件/Package.swift 更新都会触发构建。
$(EXE): $(shell find Sources -type f -name '*.swift') Package.swift
	@$(BUILD)

# 构造标准 .app bundle：二进制 + Info.plist + ad-hoc 签名
$(APP_BUNDLE): $(EXE)
	@test -f "$(EXE)" || { echo "找不到构建产物: $(EXE)" >&2; exit 1; }
	@rm -rf "$(APP_BUNDLE)"
	@mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	@cp "$(EXE)" "$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"
	@printf '%s\n' \
	  '<?xml version="1.0" encoding="UTF-8"?>' \
	  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
	  '<plist version="1.0"><dict>' \
	  '<key>CFBundleExecutable</key><string>$(APP_NAME)</string>' \
	  '<key>CFBundleIdentifier</key><string>$(BUNDLE_ID)</string>' \
	  '<key>CFBundleName</key><string>$(APP_NAME)</string>' \
	  '<key>CFBundleDisplayName</key><string>$(APP_NAME)</string>' \
	  '<key>CFBundleShortVersionString</key><string>$(VERSION)</string>' \
	  '<key>CFBundleVersion</key><string>$(VERSION)</string>' \
	  '<key>LSUIElement</key><true/>' \
	  '</dict></plist>' > "$(APP_BUNDLE)/Contents/Info.plist"
	@codesign --force --deep --sign - "$(APP_BUNDLE)"
	@echo "built: $(APP_BUNDLE)"

# install：编译 + 安装到 /Applications + 注册 LaunchAgent + 立即启动
install: $(APP_BUNDLE)
	@echo "→ 停止旧实例"
	@launchctl bootout gui/$$(id -u)/$(BUNDLE_ID) 2>/dev/null || true
	@echo "→ 原子安装到 $(INSTALL_PATH)"
	@rm -rf "$(STAGED_INSTALL)"
	@cp -R "$(APP_BUNDLE)" "$(STAGED_INSTALL)"
	@codesign --verify --deep --strict "$(STAGED_INSTALL)" || { rm -rf "$(STAGED_INSTALL)"; exit 1; }
	@test -x "$(STAGED_INSTALL)/Contents/MacOS/$(APP_NAME)" || { rm -rf "$(STAGED_INSTALL)"; exit 1; }
	@if [ -e "$(INSTALL_PATH)" ]; then \
	  mv "$(INSTALL_PATH)" "$(INSTALL_PATH).old"; \
	fi
	@mv "$(STAGED_INSTALL)" "$(INSTALL_PATH)" || { \
	  [ -e "$(INSTALL_PATH).old" ] && mv "$(INSTALL_PATH).old" "$(INSTALL_PATH)"; \
	  exit 1; \
	}
	@rm -rf "$(INSTALL_PATH).old"
	@echo "→ 注册开机启动: $(LAUNCH_AGENT)"
	@mkdir -p "$(HOME)/Library/LaunchAgents"
	@printf '%s\n' \
	  '<?xml version="1.0" encoding="UTF-8"?>' \
	  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
	  '<plist version="1.0"><dict>' \
	  '<key>Label</key><string>$(BUNDLE_ID)</string>' \
	  '<key>ProgramArguments</key><array>' \
	  '<string>$(INSTALL_PATH)/Contents/MacOS/$(APP_NAME)</string>' \
	  '</array>' \
	  '<key>RunAtLoad</key><true/>' \
	  '<key>KeepAlive</key><true/>' \
	  '</dict></plist>' > "$(LAUNCH_AGENT)"
	@launchctl bootout gui/$$(id -u)/$(BUNDLE_ID) 2>/dev/null || true
	@for i in 1 2 3 4 5 6 7 8 9 10; do \
	  launchctl print gui/$$(id -u)/$(BUNDLE_ID) >/dev/null 2>&1 || break; \
	  sleep 0.3; \
	 done
	@launchctl bootstrap gui/$$(id -u) "$(LAUNCH_AGENT)" 2>/dev/null || \
	  launchctl kickstart -k gui/$$(id -u)/$(BUNDLE_ID)
	@echo "→ 已启动 $(APP_NAME)。菜单栏应可见行情；日志: ~/.config/stockbar2/ 或 Console.app"
	@echo "→ 取消开机启动: make uninstall"

uninstall:
	@echo "→ 停止并移除开机启动"
	@launchctl bootout gui/$$(id -u)/$(BUNDLE_ID) 2>/dev/null || true
	@rm -f "$(LAUNCH_AGENT)"
	@rm -rf "$(INSTALL_PATH)" "$(INSTALL_PATH).old" "$(STAGED_INSTALL)"
	@echo "已卸载"

# clean：删掉整个 SwiftPM 构建缓存（含 .build/out/ 里的真实产物与中间文件）
clean:
	rm -rf "$(BUILD_ROOT)"
	@echo "clean: removed $(BUILD_ROOT)"

# distclean：clean + 删除用户配置（自选/设置/缓存），不可恢复
distclean: clean
	rm -rf "$(HOME)/.config/stockbar2"
	@echo "distclean: removed ~/.config/stockbar2"
