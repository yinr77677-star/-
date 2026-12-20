# Git 版本与恢复

## 先选入口

| 拿到的材料 | 怎么用 |
| --- | --- |
| `MessageBridge/` 里有 `.git` | 直接从该目录运行命令。当前分支为 `main`，仓库只在本地管理。 |
| `MessageBridge-1.0.6.bundle` | 包含交付时的提交和标签。换电脑、恢复历史或协作开发时建议使用。 |
| `MessageBridge-1.0.6-完整工程.zip` | 解压进入项目目录即可按 [构建说明](BUILD.md) 操作。ZIP 没有 `.git`、提交或标签，不能运行 `--staged`。如需保留版本关系，先克隆 bundle，再逐项移入自己的改动。 |

使用 Git 2.15 或更新版本。请在仓库根目录运行以下命令，克隆步骤除外。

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

克隆后 `origin` 指向本地归档，归档不会自动更新。请勿推送到外部仓库。需要在 Windows 或 Linux 接着开发时，用 Codex 打开克隆后的根目录，按 [Windows](../prompts/windows.md) 或 [Linux](../prompts/linux.md) 提示词继续。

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
