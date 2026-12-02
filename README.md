# unitree-wsl2-ros2-skill

在 **Windows + WSL 2 (Ubuntu 22.04) + ROS 2 Humble** 下配置、排障并运行宇树机器狗（Go2 / B2 / G1 / H1）开发环境（`unitree_sdk2`、`unitree_ros2`、`unitree_sdk2_python`）的 Agent Skill 与实战排障指南。

---

## 核心解决的 8 个问题一览

| # | 问题现象 | 根本原因 | 关键解法 |
| --- | --- | --- | --- |
| 1 | Ubuntu 版本与 ROS 2 不匹配 / 镜像体积大且含敏感信息 | 26.04 非 Humble 目标系统；日常环境含凭证与缓存 | 先导入验证 Ubuntu 22.04 再卸载旧版；分发前做脱敏 |
| 2 | 宿主机能 ping 机器人，WSL 内看不到 `192.168.123.x` | WSL 2 默认 NAT (`172.x`) 隔离物理网段与组播 | `.wslconfig` 启用 `networkingMode=mirrored` |
| 3 | 重启 WSL 后 `eth4` 变成 `eth0` 导致连接失效 | 镜像模式下 Linux 网卡名随启动次序动态变化 | 按 `192.168.123.*` 自动探测网卡并注入 `CYCLONEDDS_URI` |
| 4 | `ping` 通且有出站包，但 `[未连机]` / `RPC=3104` / 话题为空 | Windows Hyper-V 防火墙默认入站 `Block` 或 `Public` 网络拦截 | 改为专用网络 + Hyper-V 放行 UDP `7400-7500`（或内网设 `firewall=false`） |
| 5 | 非交互式 `cmake` 找不到 `unitree_sdk2` / 运行缺 `libddsc.so.0` | 未加载 `~/.bashrc`；ROS 2 与宇树自带 CycloneDDS 冲突 | 注册 `/etc/ld.so.conf.d/unitree_robotics.conf` + 传 `-DCMAKE_PREFIX_PATH=/opt/unitree_robotics` |
| 6 | `unitree_sdk2_python` 安装卡顿或报错仅当前目录可导入 | PyPI 慢 + 旧版 `setup.py develop` 写系统目录权限不足 | 清华镜像 + `CYCLONEDDS_HOME=/opt/unitree_robotics` + `pip3 install --no-deps --user .` |
| 7 | 后台 `tmux` 启动控制程序几秒后 `no sessions` | WSL 2 空闲约 8 秒自动 `Stopped` 关闭后台进程 | 安装 `/usr/local/bin/unitree-ctrl`，在 PowerShell 前台运行 `wsl -e unitree-ctrl` |
| 8 | PowerShell 管道向 WSL 传脚本出现 BOM / `\r` 报错 | PowerShell 默认管道编码含 UTF-8 BOM 与 CRLF | 统一使用 LF `.sh` 脚本或无 BOM LF 的 Base64 传输 |

详细根因分析与诊断命令见 [references/troubleshooting.md](./references/troubleshooting.md)。

---

## 目录结构

```text
unitree-wsl2-ros2-skill/
├── SKILL.md                          # Agent Skill 主指令文件
├── README.md                         # 说明文档
├── LICENSE                           # MIT License
├── references/
│   └── troubleshooting.md            # 8 个实战问题的详细现象、根因与排障手册
└── scripts/
    ├── setup-wsl-unitree-env.sh      # 幂等配置 ldconfig / setup.sh / .bashrc / unitree-ctrl
    └── diagnose-unitree-dds.sh       # 只读检查 ROS 2 / SDK2 / 网卡 / ping / 实机话题发现
```

---

## 使用方式

### 1. 作为 Agent Skill 安装

- **Antigravity**：放到工作区 `.agents/skills/unitree-wsl2-ros2-dev/` 或全局 `~/.gemini/config/skills/unitree-wsl2-ros2-dev/`
- **Claude Code / Codex / Cursor**：克隆或复制到对应工具的 `skills/` 目录即可自动识别 `SKILL.md`

### 2. 直接在 WSL 2 (Ubuntu 22.04) 中运行脚本

```bash
# 一键幂等配置 ldconfig、动态网卡 setup.sh、.bashrc 与 unitree-ctrl 快捷启动器
bash scripts/setup-wsl-unitree-env.sh

# 只读诊断当前 WSL 宇树开发环境与机器狗 (默认 192.168.123.161) DDS 连通性
bash scripts/diagnose-unitree-dds.sh 192.168.123.161
```

---

## 参考链接

- [宇树科技开发者文档中心](https://support.unitree.com/home/zh/developer/Quick_start)
- [unitreerobotics/unitree_sdk2](https://github.com/unitreerobotics/unitree_sdk2)
- [unitreerobotics/unitree_ros2](https://github.com/unitreerobotics/unitree_ros2)
- [unitreerobotics/unitree_sdk2_python](https://github.com/unitreerobotics/unitree_sdk2_python)
