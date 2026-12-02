#!/bin/bash

# Read-only diagnostic check for Unitree WSL 2 + ROS 2 Humble + CycloneDDS connectivity.
# Usage: bash diagnose-unitree-dds.sh [robot_ip]

ROBOT_IP="${1:-192.168.123.161}"

echo "=== 1. 系统与 WSL 发行版 ==="
grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release 2>/dev/null || echo "[WARN] 无法读取 /etc/os-release"

echo ""
echo "=== 2. ROS 2 Humble 与 Unitree 包 ==="
if [ -f /opt/ros/humble/setup.bash ]; then
  # shellcheck disable=SC1091
  source /opt/ros/humble/setup.bash
fi
[ -f "${HOME}/unitree_ros2/setup.sh" ] && source "${HOME}/unitree_ros2/setup.sh" || true
if command -v ros2 >/dev/null 2>&1; then
  ros2 pkg list 2>/dev/null | grep -E '^(rmw_cyclonedds_cpp|unitree_)' || echo "[WARN] 未发现 unitree_* 或 rmw_cyclonedds_cpp 包"
else
  echo "[FAIL] 未找到 ros2 命令"
fi

echo ""
echo "=== 3. C++ SDK2 与动态库链接 ==="
if ldconfig -p 2>/dev/null | grep -q '/opt/unitree_robotics/lib/libddsc'; then
  ldconfig -p | grep -E 'libddsc(xx)?\.so'
else
  echo "[WARN] /opt/unitree_robotics/lib 尚未注册到 ldconfig"
fi

echo ""
echo "=== 4. Python SDK2 (从 /tmp 验证导入) ==="
(
  cd /tmp && python3 -c "import unitree_sdk2py, cyclonedds; from unitree_sdk2py.core.channel import ChannelFactoryInitialize; print('[OK] unitree_sdk2py:', unitree_sdk2py.__file__); print('[OK] cyclonedds:', cyclonedds.__file__)"
) 2>&1 || echo "[WARN] unitree_sdk2py 导入失败"

echo ""
echo "=== 5. WSL 网卡与机器人连通性 ==="
ip -br addr
UNITREE_IFACE="$(ip -o -4 addr show 2>/dev/null | awk '$4 ~ /^192\.168\.123\./ {print $2; exit}')"
if [ -n "${UNITREE_IFACE}" ]; then
  echo "[OK] 检测到 192.168.123.* 接口: ${UNITREE_IFACE}"
else
  echo "[WARN] 未检测到 192.168.123.* 接口，请检查 Windows .wslconfig 是否启用 networkingMode=mirrored"
fi

if ping -c 2 -W 2 "${ROBOT_IP}" >/dev/null 2>&1; then
  echo "[OK] ping ${ROBOT_IP} 成功"
else
  echo "[FAIL] ping ${ROBOT_IP} 失败，请检查物理/Wi-Fi 连接或镜像网络配置"
fi

echo ""
echo "=== 6. ROS 2 实机话题发现 (等待 5 秒) ==="
if command -v ros2 >/dev/null 2>&1; then
  TOPICS="$(timeout 5 ros2 topic list 2>/dev/null || true)"
  TOPIC_COUNT="$(printf '%s\n' "${TOPICS}" | grep -c . || true)"
  echo "发现话题总数: ${TOPIC_COUNT}"
  printf '%s\n' "${TOPICS}" | grep -E '^/(lowstate|sportmodestate|api/|utlidar/|wirelesscontroller)' | head -n 15 || true
  if [ "${TOPIC_COUNT}" -le 2 ]; then
    echo "[WARN] 仅发现默认话题，疑似 Windows Hyper-V 防火墙拦截入站 DDS UDP (7400-7500) 或 Wi-Fi 隔离组播"
    if [ -n "${UNITREE_IFACE}" ] && command -v tcpdump >/dev/null 2>&1; then
      echo "建议以 root 抓包确认入站:"
      echo "  sudo timeout 3 tcpdump -lni ${UNITREE_IFACE} -c 8 'udp portrange 7400-7500'"
    fi
  fi
fi
