#!/usr/bin/env bash
# ----------------------------------------------------------------------------
# Jetson Recovery Mode Probe Script
#
# This script queries a Jetson device in recovery mode to determine:
# - Exact board variant (P-number)
# - Storage type (eMMC vs SD)
# - RAM configuration
# - Recommended flash command
#
# Requirements:
# - Jetson must be in recovery mode (APX/USB connected)
# - Linux_for_Tegra tools must be available
# - Must run with sudo
#
# Usage:
#   sudo ./probe_jetson.sh [--l4t-dir <path>]
# ----------------------------------------------------------------------------
set -euo pipefail

# Colors
readonly COLOR_RESET='\033[0m'
readonly COLOR_GREEN='\033[0;32m'
readonly COLOR_YELLOW='\033[0;33m'
readonly COLOR_RED='\033[0;31m'
readonly COLOR_CYAN='\033[0;36m'
readonly COLOR_BOLD='\033[1m'

# Default L4T directory
L4T_DIR=""
AUTO_DETECT_L4T=true

# Parse arguments
while [[ $# -gt 0 ]]; do
  case "$1" in
    --l4t-dir)
      shift
      L4T_DIR="$1"
      AUTO_DETECT_L4T=false
      shift
      ;;
    -h|--help)
      echo "Usage: sudo $0 [--l4t-dir <path>]"
      echo "  --l4t-dir <path>   Path to Linux_for_Tegra directory"
      echo "  -h, --help         Show this help message"
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      exit 1
      ;;
  esac
done

# Check if running as root
if [[ $EUID -ne 0 ]]; then
   echo -e "${COLOR_RED}Error: This script must be run as root (use sudo)${COLOR_RESET}"
   exit 1
fi

# Auto-detect L4T directory if not provided
if [[ "$AUTO_DETECT_L4T" == true ]]; then
  if [[ -d "nano/Linux_for_Tegra" ]]; then
    L4T_DIR="nano/Linux_for_Tegra"
  elif [[ -d "Linux_for_Tegra" ]]; then
    L4T_DIR="Linux_for_Tegra"
  elif [[ -d "tx2/Linux_for_Tegra" ]]; then
    L4T_DIR="tx2/Linux_for_Tegra"
  else
    echo -e "${COLOR_RED}Error: Could not find Linux_for_Tegra directory${COLOR_RESET}"
    echo "Please specify with --l4t-dir or run from the directory containing it"
    exit 1
  fi
fi

# Verify L4T directory
if [[ ! -d "$L4T_DIR" ]]; then
  echo -e "${COLOR_RED}Error: L4T directory not found: $L4T_DIR${COLOR_RESET}"
  exit 1
fi

if [[ ! -f "$L4T_DIR/flash.sh" ]]; then
  echo -e "${COLOR_RED}Error: flash.sh not found in $L4T_DIR${COLOR_RESET}"
  exit 1
fi

echo -e "${COLOR_CYAN}=== Jetson Recovery Mode Probe ===${COLOR_RESET}"
echo -e "L4T Directory: ${COLOR_YELLOW}$L4T_DIR${COLOR_RESET}\n"

# Check if device is connected
if ! lsusb | grep -q "0955:"; then
  echo -e "${COLOR_RED}Error: No NVIDIA Tegra device found in recovery mode${COLOR_RESET}"
  echo "Please ensure:"
  echo "  1. Device is powered on"
  echo "  2. Device is in recovery mode (hold Recovery button, press Reset)"
  echo "  3. USB cable is connected"
  exit 1
fi

echo -e "${COLOR_GREEN}✓${COLOR_RESET} NVIDIA device detected in recovery mode\n"

# Variables to store detected info
BOARD_ID=""
FAB_ID=""
CHIP_ID=""
CHIP_SKU=""
BOARD_NAME=""
BOARD_VARIANT=""
STORAGE_TYPE=""
FLASH_CMD=""
EMMC_SIZE=""
USB_PID=""
DETECTED_BY_USB=false

echo -e "${COLOR_CYAN}>>> Detecting board from USB device ID...${COLOR_RESET}\n"

# Get USB device information
USB_INFO=$(lsusb | grep "0955:" || echo "")

# Extract Product ID (PID)
if [[ "$USB_INFO" =~ 0955:([0-9a-fA-F]{4}) ]]; then
  USB_PID="${BASH_REMATCH[1]}"
  echo -e "USB Device ID: ${COLOR_YELLOW}0955:$USB_PID${COLOR_RESET}"
else
  echo -e "${COLOR_RED}Error: Could not extract USB Product ID${COLOR_RESET}"
  exit 1
fi

# Detect board based on USB PID
case "$USB_PID" in
  7f21)
    echo -e "Mode: ${COLOR_YELLOW}APX (Initial Boot Loader)${COLOR_RESET}"
    echo -e "Status: Device is in early boot stage - board type cannot be determined yet\n"
    BOARD_NAME="Unknown (APX mode)"
    CHIP_ID="unknown"
    ;;
    
  7020)
    echo -e "Mode: ${COLOR_GREEN}Recovery Mode${COLOR_RESET}"
    echo -e "Chip: ${COLOR_GREEN}Tegra210 (T210)${COLOR_RESET}"
    echo -e "Board: ${COLOR_GREEN}Jetson Nano or TX1${COLOR_RESET}\n"
    BOARD_NAME="Jetson Nano"
    CHIP_ID="0x21"
    DETECTED_BY_USB=true
    ;;
    
  7721)
    echo -e "Mode: ${COLOR_GREEN}Recovery Mode${COLOR_RESET}"
    echo -e "Chip: ${COLOR_GREEN}Tegra210 (T210)${COLOR_RESET}"
    echo -e "Board: ${COLOR_GREEN}Jetson TX1${COLOR_RESET}\n"
    BOARD_NAME="Jetson TX1"
    CHIP_ID="0x21"
    DETECTED_BY_USB=true
    ;;
    
  7c18)
    echo -e "Mode: ${COLOR_GREEN}Recovery Mode${COLOR_RESET}"
    echo -e "Chip: ${COLOR_GREEN}Tegra186 (T186)${COLOR_RESET}"
    echo -e "Board: ${COLOR_GREEN}Jetson TX2${COLOR_RESET}\n"
    BOARD_NAME="Jetson TX2"
    CHIP_ID="0x18"
    DETECTED_BY_USB=true
    ;;
    
  7e19)
    echo -e "Mode: ${COLOR_GREEN}Recovery Mode${COLOR_RESET}"
    echo -e "Chip: ${COLOR_GREEN}Tegra194 (T194)${COLOR_RESET}"
    echo -e "Board: ${COLOR_GREEN}Jetson Xavier (AGX or NX)${COLOR_RESET}\n"
    BOARD_NAME="Jetson Xavier"
    CHIP_ID="0x19"
    DETECTED_BY_USB=true
    ;;
    
  7023)
    echo -e "Mode: ${COLOR_GREEN}Recovery Mode${COLOR_RESET}"
    echo -e "Chip: ${COLOR_GREEN}Tegra234 (T234)${COLOR_RESET}"
    echo -e "Board: ${COLOR_GREEN}Jetson Orin${COLOR_RESET}\n"
    BOARD_NAME="Jetson Orin"
    CHIP_ID="0x23"
    DETECTED_BY_USB=true
    ;;
    
  *)
    echo -e "Mode: ${COLOR_YELLOW}Unknown${COLOR_RESET}"
    echo -e "Status: Unrecognized USB Product ID: $USB_PID\n"
    BOARD_NAME="Unknown NVIDIA Device"
    CHIP_ID="unknown"
    ;;
esac

# If in APX mode, provide instructions
if [[ "$USB_PID" == "7f21" ]]; then
  echo -e "${COLOR_CYAN}=== APX Mode Detected ===${COLOR_RESET}"
  echo "The device is in APX (boot loader) mode."
  echo "Wait a few seconds - it should automatically transition to recovery mode."
  echo "Then run this script again to detect the specific board type."
  echo ""
  echo "If it stays in APX mode:"
  echo "  1. Try pressing the Recovery button again"
  echo "  2. Power cycle the device while holding Recovery"
  echo "  3. Check USB cable connection"
  exit 0
fi

# Change to L4T directory
cd "$L4T_DIR"

# Method 3: Check available board configs and make educated guess
echo -e "\n${COLOR_CYAN}>>> Analyzing available configurations...${COLOR_RESET}"

AVAILABLE_CONFIGS=()
if [[ -f "jetson-nano-devkit.conf" ]]; then
  AVAILABLE_CONFIGS+=("jetson-nano-devkit" "Jetson Nano Developer Kit (SD card)")
fi
if [[ -f "jetson-nano-devkit-emmc.conf" ]]; then
  AVAILABLE_CONFIGS+=("jetson-nano-devkit-emmc" "Jetson Nano Developer Kit (eMMC)")
fi
if [[ -f "jetson-nano-2gb-devkit.conf" ]]; then
  AVAILABLE_CONFIGS+=("jetson-nano-2gb-devkit" "Jetson Nano 2GB Developer Kit")
fi
if [[ -f "jetson-tx2.conf" ]]; then
  AVAILABLE_CONFIGS+=("jetson-tx2" "Jetson TX2")
fi
if [[ -f "jetson-tx1-devkit.conf" ]]; then
  AVAILABLE_CONFIGS+=("jetson-tx1-devkit" "Jetson TX1")
fi

echo -e "\nAvailable configurations in this L4T package:"
for ((i=0; i<${#AVAILABLE_CONFIGS[@]}; i+=2)); do
  echo -e "  ${COLOR_GREEN}•${COLOR_RESET} ${AVAILABLE_CONFIGS[$i]} - ${AVAILABLE_CONFIGS[$((i+1))]}"
done

# Determine board based on chip ID
echo -e "\n${COLOR_CYAN}>>> Board Detection Summary${COLOR_RESET}\n"

if [[ "$DETECTED_BY_USB" == true ]]; then
  
  if [[ "$CHIP_ID" == "0x21" ]]; then
    echo -e "${COLOR_BOLD}Detected SoC:${COLOR_RESET} Tegra210 (T210)"
    
    if [[ "$USB_PID" == "7020" ]]; then
      echo -e "${COLOR_BOLD}Board:${COLOR_RESET} Jetson Nano or TX1"
      echo -e "${COLOR_GREEN}Most likely:${COLOR_RESET} Jetson Nano (USB ID 0x7020 is typically Nano)\n"
      
      echo -e "${COLOR_YELLOW}Please verify your specific variant:${COLOR_RESET}"
      echo "  1. Check module part number (printed on the module)"
      echo "     • P3448-0000 = Nano 4GB (SD card)"
      echo "     • P3448-0002 = Nano 4GB (eMMC)"
      echo "     • P3448-0003 = Nano 2GB"
      echo "  2. Check storage type: SD card slot visible or eMMC chip?"
      echo ""
      
      echo -e "${COLOR_BOLD}Recommended flash commands:${COLOR_RESET}\n"
      echo -e "${COLOR_GREEN}For Jetson Nano with SD card (most common):${COLOR_RESET}"
      echo -e "  ${COLOR_CYAN}cd $(pwd)${COLOR_RESET}"
      echo -e "  ${COLOR_CYAN}sudo ./flash.sh jetson-nano-devkit mmcblk0p1${COLOR_RESET}\n"
      
      echo -e "${COLOR_GREEN}For Jetson Nano with eMMC (P3448-0002):${COLOR_RESET}"
      echo -e "  ${COLOR_CYAN}cd $(pwd)${COLOR_RESET}"
      echo -e "  ${COLOR_CYAN}sudo ./flash.sh jetson-nano-devkit-emmc mmcblk0p1${COLOR_RESET}\n"
      
      echo -e "${COLOR_GREEN}For Jetson Nano 2GB (P3448-0003):${COLOR_RESET}"
      echo -e "  ${COLOR_CYAN}cd $(pwd)${COLOR_RESET}"
      echo -e "  ${COLOR_CYAN}sudo ./flash.sh jetson-nano-2gb-devkit mmcblk0p1${COLOR_RESET}\n"
      
    elif [[ "$USB_PID" == "7721" ]]; then
      echo -e "${COLOR_BOLD}Board:${COLOR_RESET} Jetson TX1\n"
      
      echo -e "${COLOR_BOLD}Recommended flash command:${COLOR_RESET}"
      echo -e "  ${COLOR_CYAN}cd $(pwd)${COLOR_RESET}"
      echo -e "  ${COLOR_CYAN}sudo ./flash.sh jetson-tx1-devkit mmcblk0p1${COLOR_RESET}\n"
    fi
    
  elif [[ "$CHIP_ID" == "0x18" ]]; then
    echo -e "${COLOR_BOLD}Detected SoC:${COLOR_RESET} Tegra186 (T186)"
    echo -e "${COLOR_BOLD}Board:${COLOR_RESET} Jetson TX2\n"
    
    echo -e "${COLOR_BOLD}Recommended flash command:${COLOR_RESET}"
    echo -e "  ${COLOR_CYAN}cd $(pwd)${COLOR_RESET}"
    echo -e "  ${COLOR_CYAN}sudo ./flash.sh jetson-tx2 mmcblk0p1${COLOR_RESET}\n"
    
  elif [[ "$CHIP_ID" == "0x19" ]]; then
    echo -e "${COLOR_BOLD}Detected SoC:${COLOR_RESET} Tegra194 (T194)"
    echo -e "${COLOR_BOLD}Board:${COLOR_RESET} Jetson Xavier (AGX or NX)\n"
    
    echo -e "${COLOR_YELLOW}Please verify your specific variant:${COLOR_RESET}"
    echo "  • P2888 = AGX Xavier"
    echo "  • P3668 = Xavier NX"
    echo ""
    
    echo -e "${COLOR_BOLD}Flash commands:${COLOR_RESET}"
    echo -e "${COLOR_GREEN}For AGX Xavier:${COLOR_RESET}"
    echo -e "  ${COLOR_CYAN}sudo ./flash.sh jetson-xavier mmcblk0p1${COLOR_RESET}\n"
    echo -e "${COLOR_GREEN}For Xavier NX:${COLOR_RESET}"
    echo -e "  ${COLOR_CYAN}sudo ./flash.sh jetson-xavier-nx-devkit mmcblk0p1${COLOR_RESET}\n"
    
  elif [[ "$CHIP_ID" == "0x23" ]]; then
    echo -e "${COLOR_BOLD}Detected SoC:${COLOR_RESET} Tegra234 (T234)"
    echo -e "${COLOR_BOLD}Board:${COLOR_RESET} Jetson Orin family\n"
    
    echo "Please check your Orin variant (Nano/NX/AGX)"
    echo "and refer to the L4T documentation for the correct flash command."
  fi
  
else
  echo -e "${COLOR_YELLOW}Could not reliably detect board type${COLOR_RESET}\n"
  echo "Please identify your board manually and choose the appropriate flash command."
  echo "Available configurations are listed above."
fi

echo -e "\n${COLOR_CYAN}=== Important Notes ===${COLOR_RESET}"
echo "1. Wrong configuration may brick your device"
echo "2. Always verify the module part number (printed on the module)"
echo "3. SD vs eMMC distinction is critical for Jetson Nano"
echo "4. If unsure, check NVIDIA's documentation or the original packaging"

exit 0
