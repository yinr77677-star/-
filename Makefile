# The default target is informative and never downloads or builds anything.
.DEFAULT_GOAL := help
.NOTPARALLEL:
.PHONY: help check doctor setup test test-engine build dmg guide release macos trial clean windows linux
PYTHON ?= python3

help:
	@echo "消息桥 · macOS 构建（首次需要联网）"
	@echo "  make doctor       检查 Apple Silicon、Rosetta、Swift、Python 和打包工具"
	@echo "  make setup        在 build/macos 准备隔离环境"
	@echo "  make test         运行 arm64 和 x86_64 的 Python 与 Swift 离线测试"
	@echo "  make build        构建双架构 App 并验证两个内置引擎"
	@echo "  make dmg          重建 App 和本机版 DMG"
	@echo "  make guide        生成离线使用指南"
	@echo "  make release      检查、测试、构建本机 App、DMG 和指南（同 make macos）"
	@echo "  make trial        测试并在终端询问授权凭据，生成朋友试用包"
	@echo "  make clean        仅清理 build/macos，保留 dist"
	@echo "  make check        检查源码中的敏感文件和配置"
	@echo "  make test-engine  用当前 Python 环境运行共用引擎测试"
	@echo "Windows / Linux 尚未实现。请在相应系统打开 prompts/windows.md 或 prompts/linux.md。"

check:
	@"$(PYTHON)" -I -B scripts/check-repo.py

test-engine:
	@"$(PYTHON)" -I -B scripts/test-engine.py

doctor guide clean:
	@bash scripts/macos/run.sh $@

setup: doctor
	@bash scripts/macos/run.sh setup

test build: setup
	@bash scripts/macos/run.sh $@

dmg: build
	@bash scripts/macos/run.sh dmg

release: check test dmg guide
	@echo "本机版构建成功。请查看 dist/macos/，未内置应用凭据。"

macos: release

trial: check test build
	@bash scripts/macos/run.sh trial

windows linux:
	@echo "$@ 客户端尚未实现。请在目标系统使用 prompts/$@.md。" >&2
	@exit 2
