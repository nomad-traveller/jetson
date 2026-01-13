#!/usr/bin/env bash
# ----------------------------------------------------------------------------
# Wait for Jetson to transition from APX to Recovery Mode
#
# This script monitors the USB connection and waits for the device to 
# fully enter recovery mode, then identifies the exact board type.
#
# Usage:
#   ./wait_for_jetson.sh [--timeout <seconds>]
# ----------------------------------------------------------------------------
set -euo pipefail

# Colors
readonly COLOR_RESET='\033[0m'
readonly COLOR_GREEN='\033[0;32m'
readonly COLOR_YELLOW='\033[0;33m'
readonly COLOR_RED='\033[0;31m'
readonly COLOR_CYAN='\033[0;36m'
readonly COLOR_BOLD='\033[1m'

TIMEOUT=30
INTERVAL=2

# Parse arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    --timeout)
      shift
      TIMEOUT="$1"
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--timeout <seconds>]"
      echo "  --timeout <seconds>   Maximum time to wait (default: 30)"
      echo "  -h, --help           Show this help message"
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      exit 1
      ;;
  esac
done

echo -e "${COLOR_CYAN}=== Waiting for Jetson Recovery Mode ===${COLOR_RESET}\n"

# Function to get NVIDIA USB device info
get_nvidia_usb() {
  lsusb | grep "0955:" || echo ""
}

# Function to extract Product ID
get_usb_pid() {
  local usb_info="$1"
  if [[ "$usb_info" =~ 0955:([0-9a-fA-F]{4}) ]]; then
    echo "${BASH_REMATCH[1]}"
  else
    echo ""
  fi
}

# Function to identify board from USB PID
identify_board() {
  local pid="$1"
  
  case "$pid" in
    7f21)
      echo "APX_MODE|Unknown (Boot Loader)|unknown|unknown"
      return 1
      ;;
    7020)
      echo "READY|Jetson Nano|nano|t210"
      return 0
      ;;
    7721)
      echo "READY|Jetson TX1|tx1|t210"
      return 0
      ;;
    7c18)
      echo "READY|Jetson TX2|tx2|t186"
      return 0
      ;;
    7e19)
      echo "READY|Jetson Xavier (AGX/NX)|xavier|t194"
      return 0
      ;;
    7023)
      echo "READY|Jetson Orin|orin|t234"
      return 0
      ;;
    *)
      echo "UNKNOWN|Unknown Device|unknown|unknown"
      return 1
      ;;
  esac
}

# Check if device is connected
USB_INFO=$(get_nvidia_usb)
if [[ -z "$USB_INFO" ]]; then
  echo -e "${COLOR_RED}Error: No NVIDIA device detected${COLOR_RESET}"
  echo "Please ensure:"
  echo "  1. Device is powered on"
  echo "  2. Device is in recovery mode"
  echo "  3. USB cable is connected"
  exit 1
fi

CURRENT_PID=$(get_usb_pid "$USB_INFO")
echo -e "Initial USB ID: ${COLOR_YELLOW}0955:$CURRENT_PID${COLOR_RESET}"

# Try to identify immediately
BOARD_INFO=$(identify_board "$CURRENT_PID" || echo "NOT_READY")
if [[ "$BOARD_INFO" != "NOT_READY" ]]; then
  IFS='|' read -r STATUS BOARD_NAME BOARD_TYPE SOC_TYPE <<< "$BOARD_INFO"
  
  if [[ "$STATUS" == "READY" ]]; then
    echo -e "${COLOR_GREEN}✓ Device ready!${COLOR_RESET}\n"
    echo -e "${COLOR_BOLD}Board:${COLOR_RESET} $BOARD_NAME"
    echo -e "${COLOR_BOLD}Type:${COLOR_RESET}  $BOARD_TYPE"
    echo -e "${COLOR_BOLD}SoC:${COLOR_RESET}   $SOC_TYPE"
    echo -e "${COLOR_BOLD}USB:${COLOR_RESET}   0955:$CURRENT_PID"
    exit 0
  fi
fi

# Device is in APX mode, wait for transition
echo -e "${COLOR_YELLOW}Device is in APX mode (boot loader)${COLOR_RESET}"
echo -e "Waiting for transition to recovery mode... (timeout: ${TIMEOUT}s)\n"

ELAPSED=0
LAST_PID="$CURRENT_PID"

while [[ $ELAPSED -lt $TIMEOUT ]]; do
  sleep $INTERVAL
  ELAPSED=$((ELAPSED + INTERVAL))
  
  USB_INFO=$(get_nvidia_usb)
  if [[ -z "$USB_INFO" ]]; then
    echo -e "\r${COLOR_RED}✗ Device disconnected${COLOR_RESET}                    "
    exit 1
  fi
  
  CURRENT_PID=$(get_usb_pid "$USB_INFO")
  
  # Check if PID changed
  if [[ "$CURRENT_PID" != "$LAST_PID" ]]; then
    echo -e "\r${COLOR_CYAN}→ USB ID changed to: 0955:$CURRENT_PID${COLOR_RESET}               "
    LAST_PID="$CURRENT_PID"
    
    # Try to identify
    BOARD_INFO=$(identify_board "$CURRENT_PID" || echo "NOT_READY")
    if [[ "$BOARD_INFO" != "NOT_READY" ]]; then
      IFS='|' read -r STATUS BOARD_NAME BOARD_TYPE SOC_TYPE <<< "$BOARD_INFO"
      
      if [[ "$STATUS" == "READY" ]]; then
        echo -e "${COLOR_GREEN}✓ Device ready!${COLOR_RESET}\n"
        echo -e "${COLOR_BOLD}Board:${COLOR_RESET} $BOARD_NAME"
        echo -e "${COLOR_BOLD}Type:${COLOR_RESET}  $BOARD_TYPE"
        echo -e "${COLOR_BOLD}SoC:${COLOR_RESET}   $SOC_TYPE"
        echo -e "${COLOR_BOLD}USB:${COLOR_RESET}   0955:$CURRENT_PID\n"
        
        # Show flash command
        echo -e "${COLOR_CYAN}=== Next Steps ===${COLOR_RESET}"
        echo "The device is now in recovery mode and ready to flash."
        echo ""
        
        case "$BOARD_TYPE" in
          nano)
            echo -e "${COLOR_GREEN}Recommended flash command:${COLOR_RESET}"
            echo "  cd nano/Linux_for_Tegra"
            echo "  sudo ./flash.sh jetson-nano-devkit mmcblk0p1"
            ;;
          tx1)
            echo -e "${COLOR_GREEN}Recommended flash command:${COLOR_RESET}"
            echo "  cd nano/Linux_for_Tegra"
            echo "  sudo ./flash.sh jetson-tx1-devkit mmcblk0p1"
            ;;
          tx2)
            echo -e "${COLOR_GREEN}Recommended flash command:${COLOR_RESET}"
            echo "  cd tx2/Linux_for_Tegra"
            echo "  sudo ./flash.sh jetson-tx2 mmcblk0p1"
            ;;
        esac
        
        exit 0
      fi
    fi
  else
    # Show progress
    echo -ne "\r${COLOR_YELLOW}Waiting...${COLOR_RESET} (${ELAPSED}s / ${TIMEOUT}s) USB: 0955:$CURRENT_PID  "
  fi
done

echo -e "\n\n${COLOR_RED}Timeout: Device did not transition to recovery mode${COLOR_RESET}"
echo ""
echo "Troubleshooting:"
echo "  1. Try power cycling: Hold Recovery button, press Reset, release Recovery"
echo "  2. Check USB cable connection"
echo "  3. Verify the device is in recovery mode (green LED should be on)"
echo "  4. Some devices may stay in APX mode - proceed with flashing anyway"

exit 1
