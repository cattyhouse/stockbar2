# Stockbar2 — 仅用 Command Line Tools 构建/安装，不需要 Xcode。
#
# 直接用 swiftc 而不是 SwiftPM：
# - SwiftPM 会在 .build/ 里放约 198MB 的系统框架模块缓存（AppKit.pcm 等），
#   项目目录因此显得很大；swiftc 把同样的缓存放在系统缓存目录，项目里只剩自己的产物。
# - 本项目只有两个可执行产物、无第三方依赖，SwiftPM 的依赖管理派不上用场。
# 代价：SwiftPM 的文件级增量编译没有了，改任何源文件都要整模块重编（实测约 1.8s）。
APP_NAME      := Stockbar2
BUNDLE_ID     := local.stockbar2
VERSION       := 0.11.1

SWIFTC        := $(shell xcrun --find swiftc)
SDK           := $(shell xcrun --sdk macosx --show-sdk-path)
DEPLOY_MIN    := 12.0
TARGET        := $(shell uname -m)-apple-macosx$(DEPLOY_MIN)

BUILD_ROOT    := $(CURDIR)/.build
OBJ_DIR       := $(BUILD_ROOT)/obj
STAGE_DIR     := $(BUILD_ROOT)/stage
APP_BUNDLE    := $(STAGE_DIR)/$(APP_NAME).app
INSTALL_PATH  := /Applications/$(APP_NAME).app
STAGED_INSTALL:= /Applications/.$(APP_NAME).new.app
LAUNCH_AGENT  := $(HOME)/Library/LaunchAgents/$(BUNDLE_ID).plist

EXE           := $(BUILD_ROOT)/$(APP_NAME)
SELFTEST_EXE  := $(BUILD_ROOT)/$(APP_NAME)SelfTest
CORE_OBJ      := $(OBJ_DIR)/$(APP_NAME)Core.o
CORE_MODULE   := $(OBJ_DIR)/$(APP_NAME)Core.swiftmodule

# 用 wildcard 而不是 find：源文件增删由 make 自动感知，不需要手改清单。
CORE_SOURCES  := $(wildcard Sources/$(APP_NAME)Core/*.swift)
APP_SOURCES   := $(wildcard Sources/$(APP_NAME)/*.swift)
TEST_SOURCES  := $(wildcard Tests/$(APP_NAME)SelfTest/*.swift)

# -warnings-as-errors：本项目要求零警告（历史遗留的 CLT-only ld 搜索路径警告已不再出现）。
# -wmo：Swift 必须整模块一起编译才能跨文件解析类型，逐文件 -c 会报 cannot find type。
SWIFT_FLAGS   := -swift-version 5 -O -sdk "$(SDK)" -target $(TARGET)

# 链接时必须显式给出 SDK 版本（LC_BUILD_VERSION.sdk）。
# 否则 ld 会把 -target 里的部署版本（12.0）当作 SDK 版本写进产物，
# 系统据此认为 App 面向旧 SDK 构建，从而套用旧的窗口渲染路径：
# 标题栏 28pt（而非 32）、交通灯按钮约束 12（而非 14）、圆角异常放大。
# 这个差异无法通过任何 AppKit API 观测（API 报告的都是逻辑值），只有读 Mach-O 才看得到。
SDK_VERSION   := $(shell xcrun --sdk macosx --show-sdk-version)
PLATFORM_ARGS := -Xlinker -platform_version -Xlinker macos -Xlinker $(DEPLOY_MIN) -Xlinker $(SDK_VERSION)

.PHONY: all build test install uninstall clean distclean

all: build

# build 只构建 App；自检二进制交给 `make test` 按需构建，
# 这样日常 make build / make install 不必为自检多付约 1.8s 的编译+链接。
build: $(EXE)

# Core 是一个独立模块（App 与自检都 import 它），必须两阶段：
#   1) 整模块编译成 core.o 并导出 .swiftmodule
#   2) 把 core.o 静态链接进可执行文件
# 注意不能写成 -emit-library：那样产物会依赖 dylib，删掉 dylib 就起不来（实测 dyld 报错）。
$(CORE_OBJ) $(CORE_MODULE): $(CORE_SOURCES)
	@mkdir -p "$(OBJ_DIR)"
	@$(SWIFTC) $(SWIFT_FLAGS) -warnings-as-errors -parse-as-library -wmo \
	  -module-name $(APP_NAME)Core \
	  -emit-module -emit-module-path "$(CORE_MODULE)" \
	  -c $(CORE_SOURCES) -o "$(CORE_OBJ)"

$(EXE): $(APP_SOURCES) $(CORE_OBJ) $(CORE_MODULE)
	@mkdir -p "$(BUILD_ROOT)"
	@$(SWIFTC) $(SWIFT_FLAGS) -warnings-as-errors -framework AppKit $(PLATFORM_ARGS) \
	  -I "$(OBJ_DIR)" $(APP_SOURCES) "$(CORE_OBJ)" -o "$(EXE)"

# 自检只需要 Core，不链接 AppKit。
$(SELFTEST_EXE): $(TEST_SOURCES) $(CORE_OBJ) $(CORE_MODULE)
	@mkdir -p "$(BUILD_ROOT)"
	@$(SWIFTC) $(SWIFT_FLAGS) -warnings-as-errors $(PLATFORM_ARGS) \
	  -I "$(OBJ_DIR)" $(TEST_SOURCES) "$(CORE_OBJ)" -o "$(SELFTEST_EXE)"

test: $(SELFTEST_EXE)
	@set -o pipefail; "$(SELFTEST_EXE)"

# 构造标准 .app bundle：二进制 + Info.plist + ad-hoc 签名
#
# 安装包里的二进制要完整 strip 掉符号：实测 644K -> 353K（-45%）。
# strip 不会改变 LC_UUID，所以 build 目录下的 .dSYM 仍能对应上、崩溃栈仍可符号化。
# 只 strip 拷贝进 bundle 的那一份，不动构建产物本身。
$(APP_BUNDLE): $(EXE)
	@test -f "$(EXE)" || { echo "找不到构建产物: $(EXE)" >&2; exit 1; }
	@rm -rf "$(APP_BUNDLE)"
	@mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	@cp "$(EXE)" "$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"
	@strip "$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"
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

# clean：只删构建产物（本目录已经很小，模块缓存不在项目内）
clean:
	rm -rf "$(BUILD_ROOT)"
	@echo "clean: removed $(BUILD_ROOT)"

# distclean：clean + 删除用户配置（自选/设置/缓存），不可恢复
distclean: clean
	rm -rf "$(HOME)/.config/stockbar2"
	@echo "distclean: removed ~/.config/stockbar2"
