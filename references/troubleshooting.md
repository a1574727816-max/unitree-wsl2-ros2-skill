# WSL 2 + ROS 2 Humble 宇树机器狗开发环境踩坑与排障指南

本文档记录在 **Windows + WSL 2 (Ubuntu 22.04) + ROS 2 Humble** 下打通宇树机器狗（以 Go2 为例，IP `192.168.123.161`）`unitree_sdk2` / `unitree_ros2` / `unitree_sdk2_python` 及键盘控制程序过程中遇到的 **8 个真实问题** 与可复现解法。

---

## 1. 系统版本与 ROS 2 不匹配 + 镜像分发隐私风险

- **现象**：本机初始 WSL 为 Ubuntu 26.04，与宇树官方支持的 Ubuntu 22.04 + ROS 2 Humble 不匹配；另在评估导出当前 WSL 镜像给他人时，发现虚拟盘高达 ~14 GB 且含敏感数据。
- **根因**：
  - 宇树 `unitree_ros2` 官方推荐组合为 Ubuntu 20.04 (Foxy) / Ubuntu 22.04 (Humble)。
  - 个人日常使用的 WSL 内常包含 CLI 工具凭证（如 `~/.codex/auth.json`）、历史记录（`.bash_history`）、指向 Windows 用户目录的死链（`~/.docker/contexts`）及 GB 级 `/var/log`、`/var/cache/apt`。
- **解决方案**：
  - 迁移系统采用**「先导入验证、再卸载旧版」**原则：
    ```powershell
    wsl --import Ubuntu-22.04 <InstallDir> <Ubuntu-22.04.tar.gz> --version 2
    wsl -d Ubuntu-22.04 -e grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release
    wsl --unregister <OldDistro>
    wsl --set-default Ubuntu-22.04
    ```
  - 若需向他人分发镜像，优先提供官方纯净 rootfs 或做脱敏打包（排除凭证、日志、缓存和死链）。

---

## 2. WSL 2 默认 NAT 模式隔离机器人网段 `192.168.123.x`

- **现象**：Windows 主机 `WLAN` 已连上 `192.168.123.x/24` 且能 `ping` 通 `192.168.123.161`，但 WSL 内 `ip -br addr` 只有 `172.27.x.x` NAT 地址，无法直接接收机器人二层/组播发现包。
- **根因**：WSL 2 默认 `networkingMode=nat`，与宿主机物理网卡不在同一二层网段。
- **解决方案**：在 `%USERPROFILE%\.wslconfig`（UTF-8 无 BOM）启用镜像网络模式并重启 WSL：
  ```ini
  [wsl2]
  networkingMode=mirrored
  ```
  ```powershell
  wsl --shutdown
  ```

---

## 3. 镜像模式下 Linux 网卡名动态变化（`eth4` 变成 `eth0`）

- **现象**：第一次重启 WSL 时 `192.168.123.x/24` 在 `eth4`，再次执行 `wsl --shutdown` 重启后同一个 IP 漂移到了 `eth0`。若在 `setup.sh` 或启动脚本中写死网卡名，重启后立即断连。
- **根因**：WSL 2 镜像网络按宿主机当前活跃适配器顺序映射 `eth0..ethN`。
- **解决方案**：所有脚本按目标网段动态获取网卡名，不写死接口名：
  ```bash
  UNITREE_IFACE="$(ip -o -4 addr show 2>/dev/null | awk '$4 ~ /^192\.168\.123\./ {print $2; exit}')"
  ```

---

## 4. `ping` 得通但收不到机器人数据（`[未连机]` / `RPC=3104` / `ros2 topic list` 为空）

- **现象**：
  - WSL 内 `ping 192.168.123.161` 正常（0% 丢包）；
  - 控制程序状态栏显示 `[未连机] ... | RPC=3104`（RPC 超时）；
  - `ros2 topic list` 仅显示 `/parameter_events` 和 `/rosout`；
  - `tcpdump -lni <iface> "udp portrange 7400-7500"` 能看到本机发出的 `> 239.255.0.1.7400` 发现包，但 **0 个来自 `192.168.123.161` 的回包**。
- **根因**：
  1. Windows Hyper-V 防火墙对 WSL 2 默认策略为 `DefaultInboundAction = Block`，拦截了机器狗发回 WSL 的 UDP 7400–7500 / 组播包；
  2. 宿主机无线网卡网络配置文件若为 `Public`（公用网络），Windows 防火墙也会收紧局域网入站。
- **诊断命令**：
  ```powershell
  Get-NetFirewallHyperVVMSetting -PolicyStore ActiveStore | Select-Object Name, Enabled, DefaultInboundAction
  Get-NetConnectionProfile -InterfaceAlias WLAN | Select-Object Name, NetworkCategory
  ```
  ```bash
  sudo timeout 3 tcpdump -lni "$UNITREE_IFACE" -c 8 "udp portrange 7400-7500"
  ```
- **解决方案（二选一）**：
  - **方案 A（推荐，精细放行）**：在管理员 PowerShell 中将网络改为专用网络并仅放行 `192.168.123.0/24` 的 UDP `7400-7500`：
    ```powershell
    Set-NetConnectionProfile -InterfaceAlias WLAN -NetworkCategory Private
    New-NetFirewallHyperVRule -Name "WSL-Unitree-DDS-In" `
      -DisplayName "Allow Unitree DDS Inbound to WSL" `
      -Direction Inbound `
      -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' `
      -Protocol UDP `
      -LocalPorts 7400-7500 `
      -RemoteAddresses 192.168.123.0/24 `
      -Action Allow
    ```
  - **方案 B（仅限可信内网）**：在 `%USERPROFILE%\.wslconfig` 的 `[wsl2]` 下追加 `firewall=false` 并执行 `wsl --shutdown` 重启 WSL。
  - 放行后，实测 `tcpdump` 立即可抓到 `192.168.123.161 -> 239.255.0.1:7400/7401` 报文，`ros2 topic list` 完整显示 `/lowstate`、`/sportmodestate`、`/utlidar/cloud` 等百余个实机话题。

---

## 5. CMake 找不到 `unitree_sdk2` 与 CycloneDDS 动态库冲突

- **现象**：
  - 非交互式脚本编译 C++ 工程时报错：`By not providing "Findunitree_sdk2.cmake"...`；
  - 或运行二进制时缺少 `libddsc.so.0` / 误加载 `/opt/ros/humble/lib/.../libddsc.so.0` 导致 ABI 冲突。
- **根因**：
  - 非交互式 Shell 不加载 `~/.bashrc` 中的 `CMAKE_PREFIX_PATH`；
  - ROS 2 Humble 自带 `cyclonedds 0.10.5`，而 `unitree_sdk2` 安装在 `/opt/unitree_robotics/lib`。
- **解决方案**：
  1. 向系统注册 `/opt/unitree_robotics/lib`：
     ```bash
     echo "/opt/unitree_robotics/lib" | sudo tee /etc/ld.so.conf.d/unitree_robotics.conf >/dev/null
     sudo ldconfig
     ```
  2. 非交互式编译显式传入前缀：
     ```bash
     cmake .. -DCMAKE_PREFIX_PATH=/opt/unitree_robotics
     ```
  3. 工程 `CMakeLists.txt` 链接参数使用 `-Wl,--disable-new-dtags -Wl,-rpath,/opt/unitree_robotics/lib` 或启动脚本设置 `LD_LIBRARY_PATH=/opt/unitree_robotics/lib`。

---

## 6. `unitree_sdk2_python` 安装卡顿及旧版 `pip` 可编辑安装失败

- **现象**：
  - 默认 PyPI 下载 `opencv-python`（~79 MB）超时；
  - 安装依赖成功后，`pip3 install -e .` 触发旧版 `setup.py develop` 报错：`[Errno 13] Permission denied: '/usr/local/lib/python3.10/dist-packages/...'`；
  - 在仓库根目录测试 `python3 -c "import unitree_sdk2py"` 看似成功，但换到其他目录后报 `ModuleNotFoundError`。
- **解决方案**：
  1. 使用国内镜像 + 指定 `CYCLONEDDS_HOME=/opt/unitree_robotics` 安装依赖：
     ```bash
     cd ~/unitree_sdk2_python
     CYCLONEDDS_HOME=/opt/unitree_robotics pip3 install -e . -i https://pypi.tuna.tsinghua.edu.cn/simple
     ```
  2. 若 `develop` 步骤报系统目录无权限，补充标准用户安装：
     ```bash
     CYCLONEDDS_HOME=/opt/unitree_robotics pip3 install --no-deps --user .
     ```
  3. 切换到 `/tmp` 验证导入，确保不依赖当前目录：
     ```bash
     cd /tmp && python3 -c "import unitree_sdk2py, cyclonedds; print(unitree_sdk2py.__file__)"
     ```

---

## 7. WSL 后台 `tmux` 会话几秒后自动消失（`no sessions`）

- **现象**：在工具或脚本中以 `tmux new-session -d -s unitree ...` 启动控制程序后，几秒后在 PowerShell 执行 `wsl -e tmux attach -t unitree` 提示 `no sessions`。
- **根因**：WSL 2 在最后一个前台 `wsl.exe` 连接退出约 8 秒后会自动休眠关闭整个发行版（`STATE: Stopped`），连带结束后台 `tmux` 进程。
- **解决方案**：在 WSL 内创建 `/usr/local/bin/unitree-ctrl` 快捷启动脚本（自动识别 `192.168.123.*` 网卡并 `exec run.sh`），由用户在自己的 PowerShell / Windows Terminal **前台直接运行**：
  ```powershell
  wsl -e unitree-ctrl
  ```
  这样既保持 WSL 持续在线，又具备完整交互式 TTY（可启用无回车即时按键控制）。

---

## 8. PowerShell 管道传脚本到 WSL 出现 BOM 与 `\r` 语法错误

- **现象**：在 PowerShell 中直接将 `@'...'@` 通过管道传给 `wsl -- bash -s` 时，偶发 `bash: line 1: \ufeff: command not found` 或 `head: invalid number of lines: '5\r'`。
- **根因**：Windows PowerShell 管道编码默认附带 UTF-8 BOM 和 CRLF 换行。
- **解决方案**：
  - 将复杂逻辑固化为仓库内 LF 换行的 `.sh` 脚本文件直接执行；
  - 临时单次传参使用无 BOM LF 的 Base64 编码：
    ```powershell
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($script -replace "`r`n", "`n") + "`n"))
    wsl -d Ubuntu-22.04 -e bash -c "echo $b64 | base64 -d | bash"
    ```
