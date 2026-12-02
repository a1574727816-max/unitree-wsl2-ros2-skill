---
name: unitree-wsl2-ros2-dev
description: >-
  Configure, diagnose, and operate Unitree Robotics (Go2/B2/G1/H1) ROS 2 Humble,
  unitree_sdk2 (C++), unitree_ros2, and unitree_sdk2_python development environments
  inside Windows WSL 2 (Ubuntu 22.04). Use when setting up WSL 2 for Unitree robots,
  migrating WSL Ubuntu versions, fixing mirrored networking or Hyper-V firewall DDS
  discovery issues (e.g. RPC=3104 timeout, empty ros2 topic list), or launching
  interactive keyboard control on Windows + WSL 2.
---

# Unitree WSL 2 + ROS 2 Humble Development & Troubleshooting

Standardized runbook for setting up, diagnosing, and operating Unitree Robotics (`Go2` / `B2` / `G1` / `H1`) development environments inside **Windows WSL 2 (Ubuntu 22.04.5 LTS + ROS 2 Humble)**, including C++ (`unitree_sdk2`), ROS 2 (`unitree_ros2` + `rmw_cyclonedds_cpp`), Python (`unitree_sdk2_python`), and Windows host networking.

## Safety Guardrails

1. **NEVER run actuation/control binaries automatically** (`go2_sport_client`, `stand_example`, `unitree_keyboard_ctrl` keystrokes, etc.) against a live robot. Use passive, read-only verification only (`ping`, `ros2 topic list`, `ros2 interface show`, `tcpdump`, Python `import` checks).
2. **Never disable Windows or Hyper-V firewalls silently.** Ask the user first or explain both options (granular Hyper-V rule vs. `firewall=false` in `%USERPROFILE%\.wslconfig`).
3. **Always audit before reinstalling.** Check whether ROS 2 Humble, `/opt/unitree_robotics`, `~/unitree_sdk2`, or `~/unitree_ros2` already exist inside a custom WSL image before reinstalling packages.
4. **Never write files containing host credentials or private tokens** when exporting or sharing a WSL image.

---

## Phase 1: WSL 2 & Ubuntu 22.04 Alignment

Unitree's official ROS 2 Humble stack targets **Ubuntu 22.04 (Jammy)**.

1. Check current WSL status and Ubuntu release:
   ```powershell
   $env:WSL_UTF8 = '1'
   wsl --list --verbose
   wsl -e grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release
   ```
2. **Safe distro migration (if replacing another Ubuntu version, e.g. 26.04 -> 22.04)**:
   - Always `wsl --import Ubuntu-22.04 <InstallDir> <Archive.tar.gz> --version 2` and verify `/etc/os-release` + default user **before** running `wsl --unregister <OldDistro>`.
   - Verify no Microsoft Store Appx package remains (`Get-AppxPackage *Ubuntu*`).
3. **Before exporting/sharing a WSL image**:
   - Inspect `/home/<wsl-user>` for credentials (e.g. `~/.codex/auth.json`, `~/.ssh`, `.bash_history`), dead Windows symlinks (e.g. `~/.docker/contexts -> /mnt/c/Users/...`), and multi-GB logs/caches (`/var/log`, `/var/cache/apt`, `~/.cache`). Scrub or use a clean rootfs before distributing.

---

## Phase 2: Windows Host Mirrored Networking & Firewall for DDS

By default, WSL 2 uses NAT (`172.x.x.x`), which isolates it from the robot subnet (`192.168.123.x`) and breaks CycloneDDS multicast (`239.255.0.1:7400`).

1. **Enable WSL 2 mirrored networking** in `%USERPROFILE%\.wslconfig` (UTF-8 without BOM):
   ```ini
   [wsl2]
   networkingMode=mirrored
   ```
   Then restart WSL (`wsl --shutdown`) and confirm an interface inside WSL holds the host's `192.168.123.x/24` IP and can ping the robot (`192.168.123.161`):
   ```bash
   ip -br addr
   ping -c 2 -W 2 192.168.123.161
   ```
   > **Important:** In mirrored mode, Linux interface names (`eth0`, `eth4`, etc.) can shift across `wsl --shutdown` restarts. Always detect the interface dynamically by subnet `192.168.123.*` rather than hardcoding `eth0` or `eth4`.

2. **Resolve inbound DDS blocking (`RPC=3104` / `[未连机]` / empty `ros2 topic list`)**:
   - Even when `ping 192.168.123.161` succeeds and outbound `239.255.0.1:7400` leaves WSL, Windows Hyper-V Firewall (`DefaultInboundAction = Block`) or a `Public` Wi-Fi profile drops inbound DDS UDP packets (`7400-7500`).
   - Present the user with two explicit choices:
     - **Option A (Recommended, least privilege)** in elevated PowerShell:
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
     - **Option B (Disable WSL firewall, if user explicitly approves)**: Add `firewall=false` under `[wsl2]` in `%USERPROFILE%\.wslconfig`, then run `wsl --shutdown`.
   - If using Wi-Fi and inbound DDS traffic is still missing after firewall approval, check router AP isolation / multicast filtering or switch to wired Ethernet.

---

## Phase 3: ROS 2 Humble, `unitree_sdk2`, `unitree_ros2`, and `unitree_sdk2_python`

Run [setup-wsl-unitree-env.sh](./scripts/setup-wsl-unitree-env.sh) inside WSL Ubuntu 22.04 to configure `ldconfig`, `~/unitree_ros2/setup.sh`, `~/.bashrc`, and `/usr/local/bin/unitree-ctrl` idempotently.

Key manual details and pitfalls:

1. **Dynamic library & CMake resolution for C++ (`unitree_sdk2`)**:
   - Register `/opt/unitree_robotics/lib` with `ldconfig`:
     ```bash
     echo "/opt/unitree_robotics/lib" | sudo tee /etc/ld.so.conf.d/unitree_robotics.conf >/dev/null
     sudo ldconfig
     ```
   - In non-interactive shells (`bash -c` / CI), `~/.bashrc` is not sourced, so `find_package(unitree_sdk2)` needs explicit prefix:
     ```bash
     cmake .. -DCMAKE_PREFIX_PATH=/opt/unitree_robotics
     ```
   - Ensure binaries prefer Unitree's CycloneDDS (`0.10.x`) over ROS 2 Humble's (`0.10.5`) via `-Wl,--disable-new-dtags -Wl,-rpath,/opt/unitree_robotics/lib` or `LD_LIBRARY_PATH=/opt/unitree_robotics/lib`.

2. **Dynamic `CYCLONEDDS_URI` in `setup.sh` and `~/.bashrc`**:
   - Auto-detect the `192.168.123.*` NIC with:
     ```bash
     ip -o -4 addr show 2>/dev/null | awk '$4 ~ /^192\.168\.123\./ {print $2; exit}'
     ```
   - Export `RMW_IMPLEMENTATION=rmw_cyclonedds_cpp`, `ROS_DOMAIN_ID=${ROS_DOMAIN_ID:-0}`, `ROS_LOCALHOST_ONLY=0`, and `CYCLONEDDS_URI` bound to that NIC.

3. **Installing `unitree_sdk2_python` cleanly**:
   - Set `CYCLONEDDS_HOME=/opt/unitree_robotics` and use a fast PyPI mirror if needed:
     ```bash
     cd ~/unitree_sdk2_python
     CYCLONEDDS_HOME=/opt/unitree_robotics pip3 install -e . -i https://pypi.tuna.tsinghua.edu.cn/simple
     ```
   - If old `setuptools` / `pip` fails on `setup.py develop` with `[Errno 13] Permission denied: '/usr/local/lib/python3.10/dist-packages/...'` after installing dependencies to `~/.local`, install the package itself with:
     ```bash
     CYCLONEDDS_HOME=/opt/unitree_robotics pip3 install --no-deps --user .
     ```
   - Always test import from `/tmp` (outside the repo root) so `sys.path` is genuinely verified:
     ```bash
     cd /tmp && python3 -c "import unitree_sdk2py, cyclonedds; print(unitree_sdk2py.__file__)"
     ```

---

## Phase 4: Launching Interactive Controllers Safely

- **Pitfall:** WSL 2 automatically stops a distribution (~8 seconds) after the last foreground `wsl.exe` client disconnects. A background `tmux` session inside WSL dies as soon as WSL idles down (`no sessions`).
- **Solution:** Install `/usr/local/bin/unitree-ctrl` (created by [setup-wsl-unitree-env.sh](./scripts/setup-wsl-unitree-env.sh)) and have the user launch it directly in the foreground from PowerShell or Windows Terminal:
  ```powershell
  wsl -e unitree-ctrl
  ```
- **PowerShell-to-WSL scripting pitfall:** Piping multi-line here-strings in Windows PowerShell to `wsl -- bash -s` prepends a UTF-8 BOM (`\xEF\xBB\xBF`) and CRLF (`\r\n`). Always encode scripts as LF-only Base64 (`bash -c "echo <b64> | base64 -d | bash"`) or execute standalone LF `.sh` files.

---

## Phase 5: Verification & Reference

Run the read-only diagnostic script inside WSL Ubuntu 22.04:
```bash
bash ./scripts/diagnose-unitree-dds.sh
```
For detailed root causes and exact diagnostic commands for all 8 issues covered by this skill, read [troubleshooting.md](./references/troubleshooting.md).
