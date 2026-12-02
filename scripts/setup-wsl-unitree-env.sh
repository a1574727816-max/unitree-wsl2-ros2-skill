#!/bin/bash
set -euo pipefail

# Idempotently configure Unitree ROS 2 Humble + SDK2 environment inside WSL2 Ubuntu 22.04.
# Usage: bash setup-wsl-unitree-env.sh [optional_nic_name]

OVERRIDE_IFACE="${1:-}"
UNITREE_OPT_DIR="/opt/unitree_robotics"
UNITREE_ROS2_DIR="${HOME}/unitree_ros2"
UNITREE_KB_DIR="${HOME}/unitree_keyboard_ctrl"

run_priv() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    echo "[WARN] 需要 root 或 sudo 权限执行: $*" >&2
    return 1
  fi
}

echo "=== 1. 注册 /opt/unitree_robotics/lib 到 ldconfig ==="
if [ -d "${UNITREE_OPT_DIR}/lib" ]; then
  echo "${UNITREE_OPT_DIR}/lib" | run_priv tee /etc/ld.so.conf.d/unitree_robotics.conf >/dev/null
  run_priv ldconfig
  echo "[OK] 已更新 /etc/ld.so.conf.d/unitree_robotics.conf"
else
  echo "[SKIP] 未找到 ${UNITREE_OPT_DIR}/lib，请先安装 unitree_sdk2"
fi

echo "=== 2. 更新 ~/unitree_ros2/setup.sh (动态识别 192.168.123.* 网卡) ==="
if [ -d "${UNITREE_ROS2_DIR}" ]; then
  cat <<'EOF' > "${UNITREE_ROS2_DIR}/setup.sh"
#!/bin/bash
_had_nounset=0
case "$-" in *u*) _had_nounset=1; set +u ;; esac
[ -f /opt/ros/humble/setup.bash ] && source /opt/ros/humble/setup.bash
[ -f "$HOME/unitree_ros2/cyclonedds_ws/install/setup.bash" ] && source "$HOME/unitree_ros2/cyclonedds_ws/install/setup.bash"
[ -f "$HOME/unitree_ros2/example/install/setup.bash" ] && source "$HOME/unitree_ros2/example/install/setup.bash"
[ "$_had_nounset" -eq 1 ] && set -u
unset _had_nounset

UNITREE_IFACE="${1:-$(ip -o -4 addr show 2>/dev/null | awk '$4 ~ /^192\.168\.123\./ {print $2; exit}')}"
if [ -z "$UNITREE_IFACE" ]; then
  UNITREE_IFACE="eth0"
fi

export RMW_IMPLEMENTATION=rmw_cyclonedds_cpp
export ROS_DOMAIN_ID="${ROS_DOMAIN_ID:-0}"
export ROS_LOCALHOST_ONLY=0
export CYCLONEDDS_URI="<CycloneDDS><Domain><General><Interfaces><NetworkInterface name=\"${UNITREE_IFACE}\" priority=\"default\" multicast=\"default\" /></Interfaces></General></Domain></CycloneDDS>"

echo "Setup unitree ros2 environment (ROS 2 Humble, interface: ${UNITREE_IFACE})"
EOF
  chmod +x "${UNITREE_ROS2_DIR}/setup.sh"
  echo "[OK] 已更新 ${UNITREE_ROS2_DIR}/setup.sh"
else
  echo "[SKIP] 未找到 ${UNITREE_ROS2_DIR}"
fi

echo "=== 3. 更新 ~/.bashrc 中的 Unitree ROS 2 环境块 ==="
python3 - <<'PY'
from pathlib import Path

bashrc = Path.home() / ".bashrc"
text = bashrc.read_text(encoding="utf-8") if bashrc.exists() else ""

start_marker = "# >>> unitree ros2 humble env >>>"
end_marker = "# <<< unitree ros2 humble env <<<"

new_block = """# >>> unitree ros2 humble env >>>
[ -f /opt/ros/humble/setup.bash ] && source /opt/ros/humble/setup.bash
[ -f "$HOME/unitree_ros2/cyclonedds_ws/install/setup.bash" ] && source "$HOME/unitree_ros2/cyclonedds_ws/install/setup.bash"
[ -f "$HOME/unitree_ros2/example/install/setup.bash" ] && source "$HOME/unitree_ros2/example/install/setup.bash"
export RMW_IMPLEMENTATION=rmw_cyclonedds_cpp
export ROS_DOMAIN_ID="${ROS_DOMAIN_ID:-0}"
export ROS_LOCALHOST_ONLY=0
case ":${CMAKE_PREFIX_PATH:-}:" in
  *":/opt/unitree_robotics:"*) ;;
  *) export CMAKE_PREFIX_PATH="/opt/unitree_robotics${CMAKE_PREFIX_PATH:+:$CMAKE_PREFIX_PATH}" ;;
esac
if [ -z "${CYCLONEDDS_URI:-}" ]; then
  _unitree_iface="$(ip -o -4 addr show 2>/dev/null | awk '$4 ~ /^192\\.168\\.123\\./ {print $2; exit}')"
  if [ -n "$_unitree_iface" ]; then
    export CYCLONEDDS_URI="<CycloneDDS><Domain><General><Interfaces><NetworkInterface name=\\"${_unitree_iface}\\" priority=\\"default\\" multicast=\\"default\\" /></Interfaces></General></Domain></CycloneDDS>"
  fi
  unset _unitree_iface
fi
# <<< unitree ros2 humble env <<<"""

if start_marker in text and end_marker in text:
    s = text.index(start_marker)
    e = text.index(end_marker) + len(end_marker)
    updated = text[:s] + new_block + text[e:]
else:
    updated = text.rstrip() + "\n\n" + new_block + "\n"

bashrc.write_text(updated, encoding="utf-8", newline="\n")
PY
echo "[OK] 已更新 ~/.bashrc"

echo "=== 4. 安装 /usr/local/bin/unitree-ctrl 快捷启动命令 ==="
if [ -x "${UNITREE_KB_DIR}/run.sh" ]; then
  TMP_LAUNCHER="$(mktemp)"
  cat <<EOF > "${TMP_LAUNCHER}"
#!/bin/bash
set -e
iface="\$(ip -o -4 addr show 2>/dev/null | awk '\$4 ~ /^192\\.168\\.123\\./ {print \$2; exit}')"
[ -z "\$iface" ] && iface="${OVERRIDE_IFACE:-eth0}"
if [ "\$#" -eq 0 ]; then
  exec "${UNITREE_KB_DIR}/run.sh" "\$iface" --robot go2 --speed 0.3
else
  exec "${UNITREE_KB_DIR}/run.sh" "\$@"
fi
EOF
  run_priv install -m 0755 "${TMP_LAUNCHER}" /usr/local/bin/unitree-ctrl
  rm -f "${TMP_LAUNCHER}"
  echo "[OK] 已安装 /usr/local/bin/unitree-ctrl（可在 PowerShell 运行: wsl -e unitree-ctrl）"
else
  echo "[SKIP] 未找到 ${UNITREE_KB_DIR}/run.sh，跳过安装 /usr/local/bin/unitree-ctrl"
fi

echo "配置完成。"
