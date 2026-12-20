# 协作开发

1. 先读 [README](README.md)、[版本管理](docs/GIT.md) 与 [隐私规范](SECURITY.md)。已有测试用户的两个 1.0.6 标签保持不变。
2. 从干净的 `feature/flutter-desktop` 新建工作分支。Windows 和 Linux 分别从 [Windows 提示词](prompts/windows.md) 与 [Linux 提示词](prompts/linux.md) 开始，保留其他平台的入口。
3. 桌面功能在 `clients/flutter/` 内共享。引擎与消息隐私规则放在 `engine/`。协议变更同步更新 [接口说明](docs/PROTOCOL.md) 与回归测试。测试样本只使用虚构数据。
4. 按 [测试说明](docs/TESTING.md) 运行相关测试。提交说明记录平台、命令、结果和未覆盖项。编译成功、离线测试通过和真机验收分别记录。

以修改 README 为例，在仓库根目录按顺序执行。Windows 可用 `py -3` 替换 `python3`。

```sh
git status --short --branch
git checkout feature/flutter-desktop
git checkout -b docs/build-notes
```

修改后只暂存需要的文件。检查输出和差异，确认没有凭据或个人信息后再提交。

```sh
python3 -I -B scripts/check-repo.py
git add -- README.md
git diff --cached --check
git diff --cached
python3 -I -B scripts/check-repo.py --staged
git commit -m "docs: 补充本机构建步骤"
git status --short --branch
```

发现误暂存时，使用 `git reset HEAD -- 文件路径` 取消该文件的暂存并保留本机编辑。检查通过后再交接，未经许可不对外推送、发布安装包或更改既有标签。
