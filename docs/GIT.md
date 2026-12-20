# Git 版本与恢复

## 先选入口

| 拿到的材料 | 怎么用 |
| --- | --- |
| [GitHub 仓库](https://github.com/yinr77677-star/MessageBridge) | 在新电脑上克隆代码和标签，在独立分支开发。 |
| `MessageBridge/` 里有 `.git` | 在该目录执行 `git status -sb` 与 `git remote -v`，确认当前分支和远程地址。 |
| `MessageBridge-1.0.6.bundle` | 包含交付时的提交和标签。换电脑、恢复历史或协作开发时建议使用。 |
| `MessageBridge-1.0.6-完整工程.zip` | 解压进入项目目录即可按 [构建说明](BUILD.md) 操作。ZIP 没有 `.git`、提交或标签，不能运行 `--staged`。如需保留版本关系，先克隆 bundle，再逐项移入自己的改动。 |

使用 Git 2.15 或更新版本。请在仓库根目录运行以下命令，克隆步骤除外。

## 从 GitHub 开始开发

首次在 Mac、Windows PowerShell 或 Linux 终端执行以下命令。本页协作示例基于 Flutter 分支。历史归档只包含当时的项目。

```sh
git clone --branch feature/flutter-desktop https://github.com/yinr77677-star/MessageBridge.git MessageBridge
cd MessageBridge
git status -sb
git tag --list
```

已克隆过时，在项目根目录确认 `git status --short` 无输出，先保存自己的改动。确认 `git remote get-url origin` 指向上述 GitHub 仓库，再执行以下命令。

```sh
git fetch origin --tags
git checkout feature/flutter-desktop
git pull --ff-only origin feature/flutter-desktop
```

第一次开发时只执行对应平台的一条命令。已存在的本地分支去掉 `-b`。如果远程分支已有进度，先用 `git fetch origin`，再用 `git checkout --track origin/feature/windows` 或相应的 Linux 分支接着做。

| 目标 | 新建本地分支 | Codex 任务 |
| --- | --- | --- |
| Windows | `git checkout -b feature/windows` | [Windows 开发提示词](../prompts/windows.md) |
| Linux | `git checkout -b feature/linux` | [Linux 开发提示词](../prompts/linux.md) |

按[协作说明](../CONTRIBUTING.md)完成检查和提交。有写权限并确认可以公开提交内容后，使用 `git push -u origin feature/windows` 或 `git push -u origin feature/linux` 上传自己的分支，再通过 Pull Request 合并。不要把应用凭据、会话、Webhook、个人日志或带凭据的安装包上传到公开仓库。

## 从 bundle 恢复

在 bundle 所在目录选一个尚不存在的目标目录。已有同名工作区时，请先换一个目标目录名。

```sh
git bundle list-heads MessageBridge-1.0.6.bundle
git clone -b main MessageBridge-1.0.6.bundle MessageBridge-restored
cd MessageBridge-restored
git bundle verify ../MessageBridge-1.0.6.bundle
git status --short --branch
git tag --list
```

克隆后 `origin` 指向本地归档，归档不会自动更新。需要在线协作时优先从 GitHub 克隆，并保留本地已有的工作分支。需要在 Windows 或 Linux 接着开发时，用 Codex 打开克隆后的根目录，按 [Windows](../prompts/windows.md) 或 [Linux](../prompts/linux.md) 提示词继续。

## 查看版本与改动

```sh
git log --oneline --decorate --graph --all -15
git show --stat v1.0.6
git diff --stat v1.0.6 repo-1.0.6
git diff --stat repo-1.0.6 HEAD
git status --short
```

- `v1.0.6` 保存本次整理前入库的 Mac 源码基线。构建脚本和路径以该提交的 README 为准。
- `repo-1.0.6` 标记整理好的工程。两个标签对应同一产品版本。今后 `main` 可以继续前进。
- `git diff` 比较两次提交时不包含本机未提交的编辑。可用 `git diff --stat` 和 `git diff --cached --stat` 分别查看未暂存与已暂存的变动。

## 从旧版继续开发

先确认 `git status --short` 无输出。如仍有改动，先按 [协作说明](../CONTRIBUTING.md) 检查并保存。以下命令从整理版新建分支，保留原 `main`。

```sh
git checkout -b fix/from-repo-106 repo-1.0.6
```

如需比对原始源码，可在独立目录打开旧版。此命令不会覆盖当前工作区或已安装的 App。

```sh
git worktree add -b review/original-106 ../MessageBridge-original v1.0.6
```

## 备份后续进度

在目标分支完成提交、确认历史可交接后，用新文件名导出。下例只导出 `main` 和它的可达历史，另包含两个基线标签。尚未并入 `main` 的工作分支如需备份，需在命令末尾追加相应分支的完整引用。

```sh
git bundle create ../MessageBridge-next.bundle refs/heads/main refs/tags/v1.0.6 refs/tags/repo-1.0.6
git bundle verify ../MessageBridge-next.bundle
```

bundle 不包含未提交文件、被忽略的本地凭据或安装环境。历史中的误提交仍可能随归档外发，导出前应检查历史。

## 不用远程仓库，怎样把两台电脑的进度合回来

1. 在两台目标电脑分别克隆同一个交付 bundle。用 `git config user.name` 和 `git config user.email` 确认提交身份。归档中的初始提交使用项目署名。若要设置自己的署名，请仅在对应仓库使用 `git config --local` 配置。
2. 在 Windows 副本执行 `git checkout -b feature/windows`，Linux 副本执行 `git checkout -b feature/linux`。已有分支时去掉 `-b`。各自按[协作说明](../CONTRIBUTING.md)检查并提交改动。
3. 在 Windows 仓库根目录执行下方命令，生成可单独交接的分支归档。Linux 将 `windows` 换成 `linux`。归档名已存在时换一个新文件名。

```sh
git bundle create ../windows-work.bundle refs/heads/feature/windows
git bundle verify ../windows-work.bundle
```

4. 把归档放在 Mac 主仓库的上一级。以下命令导入到一个新分支并比较改动，保留主分支原样。只接收来源可信的归档。

```sh
git bundle verify ../windows-work.bundle
git fetch ../windows-work.bundle refs/heads/feature/windows:refs/heads/review/windows
git log --oneline main..review/windows
git diff --stat main...review/windows
git diff main...review/windows -- engine scripts README.md Makefile
```

同样导入 Linux 分支。检查所有文件、确认两边的测试记录后，可在干净的 `main` 上新建 `integration/desktop`，依次合并 `review/windows`、`review/linux`。共享引擎、协议和构建入口如有冲突，需要同时保留三端行为。合并后在各原生平台重测，通过后再合入 `main`。

## 只导出当前源码

提交并核对 `git status --short` 后执行以下命令。Git 仅导出当前提交的文件，不会包含工作目录里的构建缓存。已提交的敏感信息仍会进入 ZIP，导出前需复核。

```sh
python3 -I -B scripts/check-repo.py --staged
git archive --format=zip --prefix=MessageBridge/ --output=../MessageBridge-next.zip HEAD
```
