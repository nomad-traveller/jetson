#!/usr/bin/env bash
# ----------------------------------------------------------------------------
# Jetson Board and CPU Detection Script
#
# This script detects NVIDIA Jetson board type and CPU information.
# Useful for determining hardware capabilities and configuration.
#
# Usage:
#   ./detect_board.sh           # Display all information
#   ./detect_board.sh --board   # Display board type only
#   ./detect_board.sh --cpu     # Display CPU info only
#   ./detect_board.sh --json    # Output as JSON
# ----------------------------------------------------------------------------
set -euo pipefail

# Output format flag
OUTPUT_JSON=false
SHOW_BOARD=true
SHOW_CPU=true

# Parse arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    --board)
      SHOW_CPU=false
      shift
      ;;
    --cpu)
      SHOW_BOARD=false
      shift
      ;;
    --json)
      OUTPUT_JSON=true
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--board] [--cpu] [--json] [-h|--help]"
      echo "  --board    Show only board information"
      echo "  --cpu      Show only CPU information"
      echo "  --json     Output in JSON format"
      echo "  -h, --help Show this help message"
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      exit 1
      ;;
  esac
done

# Initialize variables
BOARD_NAME="Unknown"
BOARD_MODEL=""
BOARD_TYPE=""
SOC_TYPE=""
JETPACK_VERSION=""
L4T_VERSION=""
CPU_MODEL=""
CPU_ARCH=""
CPU_CORES=""
CPU_FREQ=""

# Function to detect Jetson connected via USB (recovery mode)
detect_board_from_usb() {
  if ! command -v lsusb >/dev/null 2>&1; then
    return 1
  fi
  
  local usb_devices
  usb_devices=$(lsusb 2>/dev/null || echo "")
  
  # NVIDIA USB vendor ID: 0955
  # Common Jetson recovery mode product IDs:
  # 7020 - Jetson Nano / TX1 (recovery mode)
  # 7721 - Jetson TX1 (recovery mode)
  # 7c18 - Jetson TX2 (recovery mode)
  # 7e19 - Jetson AGX Xavier / Xavier NX (recovery mode)
  # 7023 - Jetson Orin (recovery mode)
  # 7f21 - APX mode (initial boot loader, could be any Tegra device)
  
  if echo "$usb_devices" | grep -q "0955:7f21"; then
    # APX mode - try to infer board from available L4T directories
    local inferred_board=""
    
    if [[ -d "nano/Linux_for_Tegra" ]] || [[ -d "Linux_for_Tegra" && -f "Linux_for_Tegra/jetson-nano-devkit.conf" ]]; then
      inferred_board="nano"
      BOARD_NAME="Jetson Nano (inferred from L4T setup)"
      BOARD_TYPE="nano"
      SOC_TYPE="t210"
      BOARD_MODEL="NVIDIA Tegra in APX mode - likely Jetson Nano based on available L4T package"
    elif [[ -d "tx2/Linux_for_Tegra" ]] || [[ -f "Linux_for_Tegra/jetson-tx2.conf" ]]; then
      inferred_board="tx2"
      BOARD_NAME="Jetson TX2 (inferred from L4T setup)"
      BOARD_TYPE="tx2"
      SOC_TYPE="t186"
      BOARD_MODEL="NVIDIA Tegra in APX mode - likely Jetson TX2 based on available L4T package"
    else
      BOARD_NAME="NVIDIA Tegra Device (APX/Recovery Mode)"
      BOARD_TYPE="unknown"
      SOC_TYPE="unknown"
      BOARD_MODEL="NVIDIA Tegra in APX mode (boot loader) - wait for full recovery mode or check L4T package"
    fi
    return 0
  elif echo "$usb_devices" | grep -q "0955:7020"; then
    BOARD_NAME="Jetson Nano/TX1 (USB Recovery Mode)"
    BOARD_TYPE="nano"
    SOC_TYPE="t210"
    BOARD_MODEL="Jetson Nano or TX1 in Recovery Mode"
    return 0
  elif echo "$usb_devices" | grep -q "0955:7721"; then
    BOARD_NAME="Jetson TX1 (USB Recovery Mode)"
    BOARD_TYPE="tx1"
    SOC_TYPE="t210"
    BOARD_MODEL="Jetson TX1 in Recovery Mode"
    return 0
  elif echo "$usb_devices" | grep -q "0955:7c18"; then
    BOARD_NAME="Jetson TX2 (USB Recovery Mode)"
    BOARD_TYPE="tx2"
    SOC_TYPE="t186"
    BOARD_MODEL="Jetson TX2 in Recovery Mode"
    return 0
  elif echo "$usb_devices" | grep -q "0955:7e19"; then
    BOARD_NAME="Jetson Xavier (USB Recovery Mode)"
    BOARD_TYPE="xavier"
    SOC_TYPE="t194"
    BOARD_MODEL="Jetson AGX Xavier or Xavier NX in Recovery Mode"
    return 0
  elif echo "$usb_devices" | grep -q "0955:7023"; then
    BOARD_NAME="Jetson Orin (USB Recovery Mode)"
    BOARD_TYPE="orin"
    SOC_TYPE="t234"
    BOARD_MODEL="Jetson Orin in Recovery Mode"
    return 0
  fi
  
  return 1
}

# Function to detect board from device tree
detect_board_from_dt() {
  local dt_model=""
  local dt_compatible=""
  
  if [[ -f /proc/device-tree/model ]]; then
    dt_model=$(tr -d '\0' < /proc/device-tree/model 2>/dev/null || echo "")
  fi
  
  if [[ -f /proc/device-tree/compatible ]]; then
    dt_compatible=$(tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null || echo "")
  fi
  
  # Parse model string
  case "$dt_model" in
    *"Jetson Nano"*)
      BOARD_NAME="Jetson Nano"
      BOARD_TYPE="nano"
      SOC_TYPE="t210"
      if [[ "$dt_model" == *"2GB"* ]]; then
        BOARD_MODEL="Jetson Nano 2GB"
      else
        BOARD_MODEL="Jetson Nano"
      fi
      ;;
    *"Jetson TX2"*)
      BOARD_NAME="Jetson TX2"
      BOARD_TYPE="tx2"
      SOC_TYPE="t186"
      BOARD_MODEL="Jetson TX2"
      ;;
    *"Jetson TX1"*)
      BOARD_NAME="Jetson TX1"
      BOARD_TYPE="tx1"
      SOC_TYPE="t210"
      BOARD_MODEL="Jetson TX1"
      ;;
    *"Jetson Xavier NX"*)
      BOARD_NAME="Jetson Xavier NX"
      BOARD_TYPE="xavier-nx"
      SOC_TYPE="t194"
      BOARD_MODEL="Jetson Xavier NX"
      ;;
    *"Jetson AGX Xavier"*)
      BOARD_NAME="Jetson AGX Xavier"
      BOARD_TYPE="xavier"
      SOC_TYPE="t194"
      BOARD_MODEL="Jetson AGX Xavier"
      ;;
    *"Jetson Orin"*)
      BOARD_NAME="Jetson Orin"
      BOARD_TYPE="orin"
      SOC_TYPE="t234"
      if [[ "$dt_model" == *"Nano"* ]]; then
        BOARD_MODEL="Jetson Orin Nano"
      elif [[ "$dt_model" == *"NX"* ]]; then
        BOARD_MODEL="Jetson Orin NX"
      else
        BOARD_MODEL="Jetson AGX Orin"
      fi
      ;;
  esac
  
  # Fallback: check compatible string
  if [[ "$BOARD_NAME" == "Unknown" && -n "$dt_compatible" ]]; then
    case "$dt_compatible" in
      *"nvidia,p3450"*)
        BOARD_NAME="Jetson Nano"
        BOARD_TYPE="nano"
        SOC_TYPE="t210"
        ;;
      *"nvidia,p2771"*)
        BOARD_NAME="Jetson TX2"
        BOARD_TYPE="tx2"
        SOC_TYPE="t186"
        ;;
      *"nvidia,p3509"*)
        BOARD_NAME="Jetson Xavier NX"
        BOARD_TYPE="xavier-nx"
        SOC_TYPE="t194"
        ;;
      *"nvidia,p2972"*)
        BOARD_NAME="Jetson AGX Xavier"
        BOARD_TYPE="xavier"
        SOC_TYPE="t194"
        ;;
    esac
  fi
}

# Function to detect L4T/JetPack version
detect_l4t_version() {
  if [[ -f /etc/nv_tegra_release ]]; then
    local nv_release
    nv_release=$(cat /etc/nv_tegra_release)
    
    # Extract L4T version (e.g., R32.7.6)
    if [[ "$nv_release" =~ R([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
      L4T_VERSION="R${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
    fi
    
    # Map L4T to JetPack version (approximate)
    case "$L4T_VERSION" in
      R32.7*)
        JETPACK_VERSION="4.6.x"
        ;;
      R32.6*)
        JETPACK_VERSION="4.6"
        ;;
      R32.5*)
        JETPACK_VERSION="4.5"
        ;;
      R35.*)
        JETPACK_VERSION="5.x"
        ;;
      R36.*)
        JETPACK_VERSION="6.x"
        ;;
    esac
  fi
}

# Function to get CPU information
get_cpu_info() {
  # CPU Architecture
  CPU_ARCH=$(uname -m 2>/dev/null || echo "unknown")
  
  # CPU Model from /proc/cpuinfo
  if [[ -f /proc/cpuinfo ]]; then
    CPU_MODEL=$(grep -m1 "model name" /proc/cpuinfo | cut -d: -f2 | xargs 2>/dev/null || echo "ARM")
    
    # If model name not found, try Hardware field
    if [[ "$CPU_MODEL" == "ARM" || -z "$CPU_MODEL" ]]; then
      CPU_MODEL=$(grep -m1 "Hardware" /proc/cpuinfo | cut -d: -f2 | xargs 2>/dev/null || echo "ARM Processor")
    fi
    
    # Count CPU cores
    CPU_CORES=$(grep -c "^processor" /proc/cpuinfo 2>/dev/null || echo "unknown")
  fi
  
  # Get current CPU frequency
  if [[ -f /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq ]]; then
    local freq_khz
    freq_khz=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq)
    CPU_FREQ="$((freq_khz / 1000)) MHz"
  else
    CPU_FREQ="unknown"
  fi
}

# Main detection
if [[ "$SHOW_BOARD" == true ]]; then
  # Try device tree first (for native Jetson or when running on the device)
  detect_board_from_dt
  
  # If not found, try USB detection (for recovery mode on host PC)
  if [[ "$BOARD_NAME" == "Unknown" ]]; then
    detect_board_from_usb
  fi
  
  detect_l4t_version
fi

if [[ "$SHOW_CPU" == true ]]; then
  get_cpu_info
fi

# Output results
if [[ "$OUTPUT_JSON" == true ]]; then
  # JSON output
  echo "{"
  if [[ "$SHOW_BOARD" == true ]]; then
    echo "  \"board\": {"
    echo "    \"name\": \"$BOARD_NAME\","
    echo "    \"model\": \"$BOARD_MODEL\","
    echo "    \"type\": \"$BOARD_TYPE\","
    echo "    \"soc\": \"$SOC_TYPE\","
    echo "    \"l4t_version\": \"$L4T_VERSION\","
    echo "    \"jetpack_version\": \"$JETPACK_VERSION\""
    echo "  }"
    if [[ "$SHOW_CPU" == true ]]; then
      echo "  ,"
    fi
  fi
  if [[ "$SHOW_CPU" == true ]]; then
    echo "  \"cpu\": {"
    echo "    \"model\": \"$CPU_MODEL\","
    echo "    \"architecture\": \"$CPU_ARCH\","
    echo "    \"cores\": \"$CPU_CORES\","
    echo "    \"frequency\": \"$CPU_FREQ\""
    echo "  }"
  fi
  echo "}"
else
  # Human-readable output
  if [[ "$SHOW_BOARD" == true ]]; then
    echo "=== NVIDIA Jetson Board Information ==="
    echo "Board Name:       $BOARD_NAME"
    [[ -n "$BOARD_MODEL" ]] && echo "Board Model:      $BOARD_MODEL"
    echo "Board Type:       $BOARD_TYPE"
    echo "SoC Type:         $SOC_TYPE"
    [[ -n "$L4T_VERSION" ]] && echo "L4T Version:      $L4T_VERSION"
    [[ -n "$JETPACK_VERSION" ]] && echo "JetPack Version:  $JETPACK_VERSION"
    echo ""
  fi
  
  if [[ "$SHOW_CPU" == true ]]; then
    echo "=== CPU Information ==="
    echo "CPU Model:        $CPU_MODEL"
    echo "Architecture:     $CPU_ARCH"
    echo "CPU Cores:        $CPU_CORES"
    echo "Current Freq:     $CPU_FREQ"
  fi
fi

# Exit with appropriate code
if [[ "$BOARD_NAME" == "Unknown" && "$SHOW_BOARD" == true ]]; then
  exit 1
fi

exit 0
