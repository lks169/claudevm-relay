# claudevm-relay

一次性私有中继仓库：用 GitHub Actions（美国出口）从 downloads.claude.ai 下载 Claude Desktop 的 VM bundle，切块推回 relay 分支，由国内机器经 SSH 拉回。

- `relay` 分支：工作分支。`urls.txt` 为空时自动发现最新版；填 URL 时按清单下载。
- `parts/`：切块结果 + `MANIFEST.sha256`（逐文件 sha256）+ `STATUS.txt`（运行状态）。
- 用完可整个删除本仓库。
