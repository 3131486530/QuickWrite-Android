# Linux 端 WebDAV 手动同步脚本

`scripts/linux/quickwrite-sync.sh` 用于在没有 Flutter 环境的 Linux 机器上，把本地书稿目录镜像备份到 WebDAV（坚果云）。

App 的云同步仍然是安卓端唯一的数据通道，本脚本定位是**应急备份与远端检查**，不是第二个同步客户端。

## 为什么默认写入 QuickWrite-CLI 而不是 QuickWrite

App 的双向同步依赖设备本地的同步基线（`sync/state.json`）与远端 `contentId` 比对。脚本在 Linux 上：

- 读不到安卓设备上的基线文件
- 读不到系统安全存储里的 WebDAV 密码

因此若直接写 App 的 `QuickWrite/` 目录，App 下次同步会把脚本上传的文件视为「远端新增/被改动」，基线失效后退化为全量重传；坚果云按 30 分钟窗口限制请求数，全量重传会直接打满配额，导致同步持续失败。

脚本因此默认写入独立目录 `QuickWrite-CLI`，并拒绝写入 `QuickWrite`（需 `--force-shared` 才放行，且应先停用 App 云同步）。

## 用法

```bash
# 预览（默认 dry-run，只列举远端、打印计划，不写任何数据）
QN_USER=you@example.com QN_PASS='应用密码' \
  bash scripts/linux/quickwrite-sync.sh --local ~/QuickWrite

# 真正上传
QN_USER=you@example.com QN_PASS='应用密码' \
  bash scripts/linux/quickwrite-sync.sh --local ~/QuickWrite --apply

# 补齐本地缺失的文件（不会覆盖本地已有内容）
bash scripts/linux/quickwrite-sync.sh --local ~/QuickWrite --download --apply

# 删除远端多余文件（本地已不存在）
bash scripts/linux/quickwrite-sync.sh --local ~/QuickWrite --prune --apply
```

密码也可写入文件后使用 `--password-file`，避免密码进入 shell 历史；脚本本身用 Basic 认证头直连，不把密码放进命令行参数，`ps` 里看不到。

## 行为约定

| 项 | 说明 |
| --- | --- |
| 传输方向 | 默认本地 → 远端单向；`--download` 仅补齐本地缺失文件 |
| 变更判定 | 基线 `manifest.tsv`（路径 / 大小 / SHA1）+ 远端大小比对 |
| 删除 | 本地文件永不删除；远端删除必须 `--prune` 且 `--apply` |
| 目录列举 | 逐层 `PROPFIND Depth: 1`，坚果云不接受 `Depth: infinity` |
| 请求节流 | 默认每次请求间隔 0.8s，结束时打印本轮请求次数 |
| 跳过项 | 隐藏文件、`.qwsync-tmp`、`.tmp`、`.swp`、`Thumbs.db` 等 |
| 落盘 | 下载先写 `.qwsync-tmp` 再 rename，中断不会留下半截正文 |

基线文件默认位于 `~/.local/state/quickwrite-sync/manifest.tsv`，删除它等价于重建基线，下次运行会重新比对大小与 SHA1。

## 依赖

`bash` 与 `python3`（仅标准库，不需要 Flutter、dart 或第三方包）。

脚本以 `bash script.sh` 方式运行即可，不需要可执行位。