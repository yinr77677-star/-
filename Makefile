.DEFAULT_GOAL := help
.NOTPARALLEL:
.PHONY: help build release run preview test macos windows linux check test-engine setup doctor clean guide trial dmg legacy-macos legacy-test
PYTHON ?= python3

help:
	@echo "消息桥 · Flutter Desktop"
	@echo "  make build            测试并打包含应用凭据的 Flutter 客户端"
	@echo "  make run              用发布者本地配置启动 Flutter 调试"
	@echo "  make preview          构建无凭据开发预览包"
	@echo "  make test             运行 Python 测试、Dart 分析及 Flutter 测试"
	@echo "  make macos/windows/linux 在相应系统打包（Windows 也可用 py -3.13 scripts/flutter/desktop.py）"
	@echo "  make check            检查源码中的敏感文件与配置"
	@echo "  make legacy-macos     按原 Swift 1.0.6 流程构建 Mac 版"
	@echo "  make legacy-test      运行原 Mac 版回归测试"
	@echo "详见 docs/FLUTTER.md"

build release:
	@"$(PYTHON)" scripts/flutter/desktop.py build

test run preview:
	@"$(PYTHON)" scripts/flutter/desktop.py $@

macos windows linux:
	@"$(PYTHON)" scripts/flutter/desktop.py build --target $@

check:
	@"$(PYTHON)" -X utf8 -I -B scripts/check-repo.py

test-engine:
	@"$(PYTHON)" -I -B scripts/test-engine.py

# Historical Swift targets. setup also prepares the Mac workers used by Flutter.
setup doctor guide clean trial dmg:
	@$(MAKE) -f scripts/macos/legacy.mk $@

legacy-macos:
	@$(MAKE) -f scripts/macos/legacy.mk release

legacy-test:
	@$(MAKE) -f scripts/macos/legacy.mk test
