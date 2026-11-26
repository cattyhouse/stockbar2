# Stockbar2 — 仅用 Command Line Tools 构建/安装，不需要 Xcode。
APP_NAME      := Stockbar2
BUNDLE_ID     := local.stockbar2
VERSION       := 0.1.0
# SwiftPM 的产物路径在不同版本/构建系统下不同（.build/release 或 .build/out/Products/Release），
# 用 show-bin-path 动态获取，避免硬编码导致 clean/install 路径错位。
BUILD_ROOT    := $(CURDIR)/.build
BUILD_DIR     := $(shell swift build -c release --show-bin-path 2>/dev/null)
# 打包目录放在 SwiftPM 产物目录之外：否则反复重建/重签 .app 会改变产物目录内容，
# 偶发触发 SwiftPM 全量重编。
STAGE_DIR     := $(BUILD_ROOT)/stage
APP_BUNDLE    := $(STAGE_DIR)/$(APP_NAME).app
INSTALL_PATH  := /Applications/$(APP_NAME).app
LAUNCH_AGENT  := $(HOME)/Library/LaunchAgents/$(BUNDLE_ID).plist
EXE           := $(BUILD_DIR)/$(APP_NAME)

.PHONY: all build test install uninstall clean distclean

all: build

build:
	swift build -c release

test:
	swift run -c release Stockbar2SelfTest

# 构造标准 .app bundle：二进制 + Info.plist + ad-hoc 签名
$(APP_BUNDLE): $(EXE)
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
	@pkill -x "$(APP_NAME)" 2>/dev/null || true
	@echo "→ 安装到 $(INSTALL_PATH)"
	@if [ -e "$(INSTALL_PATH)" ]; then \
	  rm -rf "$(INSTALL_PATH)"; \
	fi
	@cp -R "$(APP_BUNDLE)" "$(INSTALL_PATH)"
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
	@launchctl bootstrap gui/$$(id -u) "$(LAUNCH_AGENT)"
	@echo "→ 已启动 $(APP_NAME)。菜单栏应可见行情；日志: ~/.config/stockbar2/ 或 Console.app"
	@echo "→ 取消开机启动: make uninstall"

uninstall:
	@echo "→ 停止并移除开机启动"
	@launchctl bootout gui/$$(id -u)/$(BUNDLE_ID) 2>/dev/null || true
	@rm -f "$(LAUNCH_AGENT)"
	@pkill -x "$(APP_NAME)" 2>/dev/null || true
	@rm -rf "$(INSTALL_PATH)"
	@echo "已卸载"

# clean：删掉整个 SwiftPM 构建缓存（含 .build/out/ 里的真实产物与中间文件）
clean:
	rm -rf "$(BUILD_ROOT)"
	@echo "clean: removed $(BUILD_ROOT)"

# distclean：clean + 删除用户配置（自选/设置/缓存），不可恢复
distclean: clean
	rm -rf "$(HOME)/.config/stockbar2"
	@echo "distclean: removed ~/.config/stockbar2"
