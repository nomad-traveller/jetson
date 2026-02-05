#!/usr/bin/env bash
# ----------------------------------------------------------------------------
# Jetson L4T R32.7.6 preparation script (non-flashing)
#
# This script prepares the Linux_for_Tegra (L4T) root filesystem by:
#   - Stopping udisks2 to avoid auto-mount interference
#   - Applying NVIDIA proprietary binaries into rootfs
#   - Installing host-side flash prerequisites
#   - Creating a default user for first boot
#
# Board selection:
#   - Supports: Jetson Nano (t210) and Jetson TX2 (t186)
#   - Select with --board nano | --board tx2 (default: nano)
#   - You may also set BOARD=nano|tx2 in the environment.
#
# Notes:
#   - Intended to run on the HOST PC (Ubuntu) that will flash the device,
#     not on the Jetson target itself.
#   - Requires sudo privileges for some steps.
#   - Flashing commands are included as references but are commented out.
#   - If your workspace already contains extracted L4T directories
#     (Linux_for_Tegra/, rootfs/, etc.), downloads/extractions can remain
#     commented.
#
#     -> https://developer.nvidia.com/embedded/linux-tegra-r3276
# ----------------------------------------------------------------------------
set -euo pipefail

# --- Cleanup and Exit Handling ---
EXIT_STATUS=0
CLEANUP_DONE=false
TEMP_FILES=()

# Register a temporary file or directory for cleanup on exit
register_temp() {
  local temp_path="$1"
  TEMP_FILES+=("$temp_path")
}

cleanup() {
  if [[ "$CLEANUP_DONE" = true ]]; then return; fi
  CLEANUP_DONE=true
  
  # Clean up temporary files/directoriesls
  if [[ ${#TEMP_FILES[@]} -gt 0 ]]; then
    for temp_item in "${TEMP_FILES[@]}"; do
      if [[ -e "$temp_item" ]]; then
        rm -rf "$temp_item" 2>/dev/null || true
      fi
    done
  fi
  
  # Clean up any wget temp files in current directory
  rm -f wget-log* 2>/dev/null || true
  
  # Restore udisks2 service
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet udisks2.service 2>/dev/null; then
      : # Already running
    else
      echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [\033[0;32mINFO\033[0m] Restoring udisks2 service..." >&2
      sudo systemctl start udisks2.service 2>/dev/null || true
    fi
  fi
  
  # Show exit message
  if [[ $EXIT_STATUS -eq 0 ]]; then
    echo -e "\n${COLOR_GREEN}✓ Script completed successfully.${COLOR_RESET}"
  else
    echo -e "\n${COLOR_RED}✗ Script exited with errors (code: $EXIT_STATUS).${COLOR_RESET}"
    echo -e "${COLOR_YELLOW}  Please review the error messages above and try again.${COLOR_RESET}"
  fi
}

trap cleanup EXIT

graceful_exit() {
  local code=${1:-0}
  local msg="${2:-}"
  EXIT_STATUS=$code
  
  if [[ -n "$msg" ]]; then
    if [[ $code -eq 0 ]]; then
      log "$LOG_INFO" "$msg"
    else
      log "$LOG_ERROR" "$msg"
    fi
  fi
  
  exit $code
}


# --- Logging Setup ---
readonly LOG_INFO="INFO"
readonly LOG_WARN="WARN"
readonly LOG_ERROR="ERROR"
readonly LOG_STEP="STEP"

# Colors
readonly COLOR_RESET='\033[0m'
readonly COLOR_GREEN='\033[0;32m'
readonly COLOR_YELLOW='\033[0;33m'
readonly COLOR_RED='\033[0;31m'
readonly COLOR_CYAN='\033[0;36m'

log() {
  local level="$1"
  shift
  local msg="$*"
  local color=""

  case "$level" in
    "$LOG_INFO")
      color="$COLOR_GREEN"
      ;;
    "$LOG_WARN")
      color="$COLOR_YELLOW"
      ;;
    "$LOG_ERROR")
      color="$COLOR_RED"
      ;;
    "$LOG_STEP")
      # Special format for steps
      >&2 printf "\n%b>>> %s%b\n" "$COLOR_CYAN" "$msg" "$COLOR_RESET"
      return
      ;;
  esac

  # Print to stderr to not interfere with stdout
  >&2 printf "[%s] [%b%s%b] %s\n" \
    "$(date '+%Y-%m-%d %H:%M:%S')" \
    "$color" "$level" "$COLOR_RESET" \
    "$msg"
}
# --- End Logging Setup ---

# Flag for yq availability
YQ_AVAILABLE=false

function perform_env_checks() {
  log "$LOG_STEP" "Performing Environment Checks"

  # Verify sudo access early
  if ! sudo -v; then
    graceful_exit 1 "Sudo access is required. Please run with a user that has sudo privileges."
  fi

  # Prevent automounts that may interfere with image/rootfs operations.
  if command -v systemctl >/dev/null 2>&1; then
    log "$LOG_INFO" "Stopping udisks2 service to prevent automount interference..."
    sudo systemctl stop udisks2.service || true
  else
    log "$LOG_WARN" "Skipping udisks2 stop: systemctl not available"
  fi

  # Minimal disk-space check (4GB)
  local avail_kb
  avail_kb=$(df -P . | awk 'NR==2 {print $4}')
  if [[ "$avail_kb" -lt $((4 * 1024 * 1024)) ]]; then
    log "$LOG_WARN" "Less than 4GB available in $(pwd). Free space: ${avail_kb} KB"
  fi
}

check_dependencies() {
  log "$LOG_STEP" "Checking for required command-line tools"
  for cmd in sudo wget tar file df bzip2; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      graceful_exit 1 "Required command '$cmd' not found in PATH. Please install it."
    fi
  done

  # Check for optional but recommended tools
  if ! command -v systemctl >/dev/null 2>&1; then
    log "$LOG_WARN" "systemctl not found; automount stop may not be available"
  fi

  # Check for yq (recommended YAML parser)
  if command -v yq >/dev/null 2>&1; then
    YQ_AVAILABLE=true
    log "$LOG_INFO" "Found 'yq'. Will use it for robust YAML parsing."
  else
    log "$LOG_WARN" "'yq' (YAML parser) not found. Falling back to basic sed/grep parsing."
    log "$LOG_WARN" "For best results, please install yq: https://github.com/mikefarah/yq"
  fi
}


# Control flags
APPLY=false
MENU=false
DRY_RUN=false
FLASH=false
# Parse arguments and environment variables
BOARD_DEFAULT="nano"
BOARD="${BOARD:-$BOARD_DEFAULT}"
CONFIG_FILE="${CONFIG_FILE:-config.yaml}"
L4T_DIR_NAME="Linux_for_Tegra" # Default value, will be updated by load_config
BOARD_ARTIFACT_DIR="."         # Default to current directory
L4T_DIR=""                     # Full path, will be constructed after config load
BASE_URL=""                    # Base URL for downloads, loaded from config

# Defaults for provisioning
DEFAULT_USER="nvidia"
DEFAULT_PASS="nvidia"

# Reads a value for a given key from the config file.
# Uses yq for robust parsing if available, otherwise falls back to improved sed parser.
read_yaml_key() {
  local key="$1"
  local result=""

  if [[ "$YQ_AVAILABLE" = true ]]; then
    # Note: This syntax is for the python-based 'yq' that is a wrapper for 'jq'.
    result=$(yq -r ".$key" "$CONFIG_FILE" 2>/dev/null)
  else
    # Improved sed/awk fallback parser
    # Handles: comments, quotes, trailing whitespace, inline comments
    result=$(awk -F: -v key="^${key}:" '
      $0 ~ key {
        # Remove key and colon
        sub(key, "")
        # Trim leading whitespace
        sub(/^[[:space:]]+/, "")
        # Remove inline comments (but preserve # in quoted strings)
        if (match($0, /^["\047]/) == 0) {
          sub(/[[:space:]]*#.*$/, "")
        }
        # Remove trailing whitespace
        sub(/[[:space:]]+$/, "")
        # Remove surrounding quotes (both single and double)
        if (match($0, /^".*"$/) || match($0, /^\047.*\047$/)) {
          gsub(/^["\047]|["\047]$/, "")
        }
        print
        exit
      }
    ' "$CONFIG_FILE" 2>/dev/null)
  fi
  
  # Return empty string for null, ~, or "null" values
  if [[ "$result" == "null" || "$result" == "~" || "$result" == '""' || "$result" == "''" ]]; then
    result=""
  fi
  
  echo "$result"
}

load_config() {
  log "$LOG_STEP" "Loading configuration for board '$BOARD'"
  if [[ -f "$CONFIG_FILE" ]]; then
    # If board is set by arg, it is already set. If not, try to read from config.
    if [[ -z "${BOARD:-}" || "$BOARD" == "$BOARD_DEFAULT" ]]; then
      BOARD_FROM_CONFIG=$(read_yaml_key "board")
      if [[ -n "$BOARD_FROM_CONFIG" ]]; then BOARD="$BOARD_FROM_CONFIG"; fi
    fi
    DEFAULT_USER=$(read_yaml_key "username")
    DEFAULT_PASS=$(read_yaml_key "password")
    BASE_URL=$(read_yaml_key "base_url")

    # Load dir names
    L4T_DIR_VAR="${BOARD}_l4t_dir"
    DOWNLOAD_DIR_VAR="${BOARD}_download_dir"
    L4T_DIR_NAME_FROM_CONFIG=$(read_yaml_key "$L4T_DIR_VAR")
    if [[ -n "$L4T_DIR_NAME_FROM_CONFIG" ]]; then L4T_DIR_NAME="$L4T_DIR_NAME_FROM_CONFIG"; fi
    DOWNLOAD_DIR_FROM_CONFIG=$(read_yaml_key "$DOWNLOAD_DIR_VAR")
    if [[ -n "$DOWNLOAD_DIR_FROM_CONFIG" ]]; then BOARD_ARTIFACT_DIR="$DOWNLOAD_DIR_FROM_CONFIG"; fi

    # Load board-specific file names
    SOC_VAR="${BOARD}_soc"
    BSP_FILE_VAR="${BOARD}_bsp_file"
    FS_FILE_VAR="${BOARD}_fs_file"
    SEC_FILE_VAR="${BOARD}_sec_file"
    FLASH_EXAMPLE_VAR="${BOARD}_flash_example"
    SOC=$(read_yaml_key "$SOC_VAR"); BSP_FILE=$(read_yaml_key "$BSP_FILE_VAR"); FS_FILE=$(read_yaml_key "$FS_FILE_VAR"); SEC_FILE=$(read_yaml_key "$SEC_FILE_VAR"); FLASH_EXAMPLE=$(read_yaml_key "$FLASH_EXAMPLE_VAR")

    if [[ -z "$SOC" || -z "$BSP_FILE" ]]; then
      graceful_exit 1 "Could not load board-specific variables from $CONFIG_FILE for board '$BOARD'."
    fi
    log "$LOG_INFO" "Configuration loaded successfully."
  else
    log "$LOG_WARN" "$CONFIG_FILE not found. Using hardcoded fallback board values."
    case "$BOARD" in
      nano)
        L4T_DIR_NAME="Linux_for_Tegra"; BOARD_ARTIFACT_DIR="nano"; SOC="t210"
        BSP_FILE="jetson-210_linux_r32.7.6_aarch64.tbz2"; FS_FILE="tegra_linux_sample-root-filesystem_r32.7.6_aarch64.tbz2"; SEC_FILE="secureboot_r32.7.6_aarch64.tbz2"
        FLASH_EXAMPLE="# For Jetson Nano eMMC SKU (P3448-0002):\n# sudo \$NVIDIA/flash.sh jetson-nano-devkit-emmc mmcblk0p1\n# For SD card-based Nano devkit (P3450-0000), typically create an SD image via:\n# \$NVIDIA/tools/jetson-disk-image-creator.sh"
        ;;
      tx2)
        L4T_DIR_NAME="Linux_for_Tegra"; BOARD_ARTIFACT_DIR="tx2"; SOC="t186"
        BSP_FILE="jetson_linux_r32.7.6_aarch64.tbz2"; FS_FILE="tegra_linux_sample-root-filesystem_r32.7.6_aarch64.tbz2"; SEC_FILE="secureboot_r32.7.6_aarch64.tbz2"
        FLASH_EXAMPLE="# For Jetson TX2 devkit: \n# sudo \$NVIDIA/flash.sh jetson-tx2 mmcblk0p1"
        ;;
      *)
        if [[ -z "$BOARD" ]]; then BOARD="$BOARD_DEFAULT"; fi
        graceful_exit 2 "Unsupported board '$BOARD'. Supported boards: nano, tx2"
        ;;
    esac
  fi

  # Final construction of L4T_DIR
  L4T_DIR="$BOARD_ARTIFACT_DIR/$L4T_DIR_NAME"
}

parse_args() {
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      --board)
        shift
        BOARD="${1:-}"
        if [[ -z "$BOARD" ]]; then
          log "$LOG_ERROR" "--board requires a value (nano|tx2)"
          usage
          graceful_exit 2
        fi
        ;;
      -h|--help)
        usage
        graceful_exit 0 "Help displayed."
        ;;
      --apply)
        APPLY=true
        ;;
      --menu)
        MENU=true
        ;;
      --dry-run)
        DRY_RUN=true
        ;;
      --flash)
        FLASH=true
        ;;
      *)
        log "$LOG_ERROR" "Unknown argument: $1"
        usage
        graceful_exit 2
        ;;
    esac
    shift
  done
}

usage() {
  echo -e "${COLOR_YELLOW}Usage: $0 [--board nano|tx2] [--apply] [--menu] [--flash] [--dry-run] [-h|--help]${COLOR_RESET}" >&2
}

verify_archive() {
  local target="$1"
  log "$LOG_INFO" "Verifying archive: $target"

  if [[ ! -f "$target" ]]; then
    log "$LOG_ERROR" "Verification failed: File '$target' does not exist."
    return 1
  fi

  if grep -qi "<!doctype\|<html" "$target" 2>/dev/null;
 then
    log "$LOG_ERROR" "File '$target' appears to be an HTML page."
    return 1
  fi

  if [[ "$target" == *.tbz2 ]] && ! bzip2 -t "$target" >/dev/null 2>&1; then
    log "$LOG_ERROR" "bzip2 integrity check failed for '$target'."
    return 1
  fi

  if ! tar -tf "$target" >/dev/null 2>&1; then
    log "$LOG_ERROR" "tar integrity check failed for '$target'."
    return 1
  fi

  return 0
}

mark_as_verified() {
  local key_to_update="$1"
  # Avoid writing to config if it doesn't exist
  if [[ ! -f "$CONFIG_FILE" ]]; then return; fi

  if grep -q "^${key_to_update}:" "$CONFIG_FILE"; then
    sed -i "s/^${key_to_update}:.*/${key_to_update}: true/" "$CONFIG_FILE"
  else
    echo "${key_to_update}: true" >> "$CONFIG_FILE"
  fi
  log "$LOG_INFO" "Marked '$key_to_update' as verified in $CONFIG_FILE."
}

download_and_verify() {
  local target="$1"
  local url="$2"
  local retries=3
  local success=false

  while (( retries > 0 )); do
    log "$LOG_INFO" "Downloading: $target (attempt $((4 - retries)))"
    rm -f "$target"
    if ! wget --content-disposition --trust-server-names -O "$target" "$url" --show-progress; then
      log "$LOG_ERROR" "Download command failed for $url."
      ((retries--))
      log "$LOG_INFO" "Retrying in 5 seconds..."
      sleep 5
      continue
    fi

    if ! verify_archive "$target"; then
        log "$LOG_ERROR" "Downloaded file is corrupt. Retrying..."
        ((retries--))
        rm -f "$target"
        log "$LOG_INFO" "Retrying in 5 seconds..."
        sleep 5
        continue
    fi

    local size
    size=$(stat -c%s "$target")
    if [ "$size" -lt 10240 ]; then
      log "$LOG_WARN" "$target is unexpectedly small (<10KB)"
    fi

    success=true
    break
  done

  if [[ "$success" = false ]]; then
    log "$LOG_ERROR" "FATAL: Failed to download a valid file for $url after multiple attempts."
    return 1
  fi

  log "$LOG_INFO" "Download successful and verified: $target"
  return 0
}

do_download() {
  log "$LOG_STEP" "Downloading and Verifying L4T Packages"
  local archives_to_process=("$SEC_FILE" "$BSP_FILE" "$FS_FILE")
  local file_keys=("sec_file" "bsp_file" "fs_file")

  for i in "${!archives_to_process[@]}"; do
    local archive_name="${archives_to_process[$i]}"
    local file_key_base="${file_keys[$i]}"
    local archive_path="$BOARD_ARTIFACT_DIR/$archive_name"
    local archive_url="$BASE_URL/$SOC/$archive_name"
    local verified_flag_key="${BOARD}_${file_key_base}_verified"

    # Don't attempt download if base URL isn't set (e.g. no config)
    if [[ -z "$BASE_URL" ]]; then
        log "$LOG_WARN" "BASE_URL is not set. Cannot download files. Please ensure archives exist locally or provide a config.yaml."
        if [[ ! -f "$archive_path" ]]; then
            log "$LOG_ERROR" "Archive $archive_name not found locally. Aborting."
            return 1
        fi
    fi

    local is_verified
    is_verified=$(read_yaml_key "$verified_flag_key")

    if [[ -f "$archive_path" && "$is_verified" == "true" ]]; then
      log "$LOG_INFO" "Found existing and pre-verified: $archive_path (skipping download)"
      continue
    fi

    if [[ -f "$archive_path" ]]; then
      if ! verify_archive "$archive_path"; then
        log "$LOG_WARN" "Existing file '$archive_path' is corrupt. Deleting and re-downloading."
        rm -f "$archive_path"
        download_and_verify "$archive_path" "$archive_url" || return 1
      else
        log "$LOG_INFO" "Found existing and successfully verified: $archive_path"
      fi
    else
      download_and_verify "$archive_path" "$archive_url" || return 1
    fi

    mark_as_verified "$verified_flag_key"
  done
}

do_extract() {
  log "$LOG_STEP" "Extracting L4T Packages"
  local bsp_archive_path="$BOARD_ARTIFACT_DIR/$BSP_FILE"
  local fs_archive_path="$BOARD_ARTIFACT_DIR/$FS_FILE"
  local sec_archive_path="$BOARD_ARTIFACT_DIR/$SEC_FILE"

  if [[ ! -d "$L4T_DIR" ]]; then
    log "$LOG_INFO" "Extracting BSP: $bsp_archive_path"
    tar -xvf "$bsp_archive_path" -C "$BOARD_ARTIFACT_DIR/"
  else
    log "$LOG_INFO" "Found existing $L4T_DIR/ (skipping BSP extraction)"
  fi

  if [[ ! -d "$L4T_DIR/rootfs/usr" ]]; then
    log "$LOG_INFO" "Extracting sample rootfs: $fs_archive_path"
    sudo mkdir -p "$L4T_DIR/rootfs"
    sudo tar -xpf "$fs_archive_path" -C "$L4T_DIR/rootfs"
  else
    log "$LOG_INFO" "Found populated rootfs/ (skipping sample rootfs extraction)"
  fi

  if [[ ! -f "$L4T_DIR/bootloader/odmsign.func" ]]; then
    log "$LOG_INFO" "Extracting secureboot package: $sec_archive_path"
    tar -xpf "$sec_archive_path" -C "$L4T_DIR"
  else
    log "$LOG_INFO" "Found secureboot files (skipping secureboot extraction)"
  fi
}

do_apply() {
  local force=${1:-false}
  if [ "$force" = true ] || [ "$APPLY" = true ]; then
    log "$LOG_STEP" "Applying NVIDIA Binaries and Host Prerequisites"
    local NVIDIA
    NVIDIA="$(pwd)/$L4T_DIR"
    export NVIDIA
    if [[ ! -d "$NVIDIA" ]]; then
      log "$LOG_ERROR" "$L4T_DIR directory not found at $NVIDIA. Extract packages first."
      return 1
    fi
    cd "$NVIDIA"

    if [ "$DRY_RUN" = true ]; then
      log "$LOG_INFO" "[DRY RUN] Checking apply_binaries.sh..."
      if [[ -f "apply_binaries.sh" ]]; then
        log "$LOG_INFO" "[DRY RUN] Found apply_binaries.sh. Would execute: sudo ./apply_binaries.sh"
      else
        log "$LOG_ERROR" "[DRY RUN] apply_binaries.sh not found in $NVIDIA"
      fi
    else
      log "$LOG_INFO" "Running: apply_binaries.sh"
      sudo ./apply_binaries.sh
    fi

    if [ "$DRY_RUN" = true ]; then
      log "$LOG_INFO" "[DRY RUN] Checking tools/l4t_flash_prerequisites.sh..."
      if [[ -f "tools/l4t_flash_prerequisites.sh" ]]; then
        log "$LOG_INFO" "[DRY RUN] Found tools/l4t_flash_prerequisites.sh. Would patch and execute."
      else
        log "$LOG_ERROR" "[DRY RUN] tools/l4t_flash_prerequisites.sh not found in $NVIDIA"
      fi
    else
      log "$LOG_INFO" "Patching l4t_flash_prerequisites.sh for modern Ubuntu..."
      if [[ -f "tools/l4t_flash_prerequisites.sh" ]]; then
        sed -i 's/\<python\>/python-is-python3/g' "tools/l4t_flash_prerequisites.sh"
      fi

      log "$LOG_INFO" "Installing host-side flashing prerequisites..."
      sudo tools/l4t_flash_prerequisites.sh
    fi

    local ROOTFS_DIR="rootfs"
    if [ "$DRY_RUN" = true ]; then
      log "$LOG_INFO" "[DRY RUN] Checking tools/l4t_create_default_user.sh..."
      if [[ -f "tools/l4t_create_default_user.sh" ]]; then
        log "$LOG_INFO" "[DRY RUN] Found tools/l4t_create_default_user.sh."
        log "$LOG_INFO" "[DRY RUN] Would check $ROOTFS_DIR/etc/passwd for user '$DEFAULT_USER' and create if missing."
      else
        log "$LOG_ERROR" "[DRY RUN] tools/l4t_create_default_user.sh not found in $NVIDIA"
      fi
    else
      if grep -q "^${DEFAULT_USER}:" "$ROOTFS_DIR/etc/passwd" 2>/dev/null; then
        log "$LOG_INFO" "User '${DEFAULT_USER}' already present in rootfs; skipping default user creation."
      else
        log "$LOG_INFO" "Creating default user '${DEFAULT_USER}' in rootfs..."
        sudo tools/l4t_create_default_user.sh -u "$DEFAULT_USER" -p "$DEFAULT_PASS" -n "${DEFAULT_USER}-host" --accept-license --autologin
      fi
    fi
    cd - >/dev/null # Go back to original directory
  else
    log "$LOG_INFO" "Skipping apply step. Use --apply or run Apply Mods from the menu to perform these actions."
  fi
}

do_flash() {
  log "$LOG_STEP" "Flashing Jetson Device"
  
  # Check for TLP which causes USB issues
  if command -v tlp-stat >/dev/null 2>&1; then
    log "$LOG_WARN" "TLP detected. This often causes USB disconnects (Return value 8)."
    log "$LOG_WARN" "Consider stopping it with: sudo systemctl stop tlp"
  fi

  local NVIDIA
  NVIDIA="$(pwd)/$L4T_DIR"
  if [[ ! -d "$NVIDIA" ]]; then
    log "$LOG_ERROR" "$L4T_DIR directory not found. Please extract first."
    return 1
  fi
  cd "$NVIDIA"

  # Check if binaries were applied
  if [[ ! -f "rootfs/boot/extlinux/extlinux.conf" ]]; then
    log "$LOG_WARN" "rootfs/boot/extlinux/extlinux.conf not found. You may need to run --apply first."
  fi

  local cmd=""
  if [[ "$BOARD" == "nano" ]]; then
    cmd="sudo ./flash.sh jetson-nano-devkit mmcblk0p1"
  elif [[ "$BOARD" == "tx2" ]]; then
    cmd="sudo ./flash.sh jetson-tx2 mmcblk0p1"
  fi

  log "$LOG_INFO" "Executing flash command: $cmd"
  if [ "$DRY_RUN" = true ]; then
    log "$LOG_INFO" "[DRY RUN] Would execute: $cmd"
  else
    $cmd
  fi
  cd - >/dev/null
}

show_menu() {
  PS3="Select action: "
  options=("Download" "Extract" "Apply Mods" "Show Flash Instructions" "Flash Device" "Exit")
  select opt in "${options[@]}"; do
    case $opt in
      "Download")
        do_download || log "$LOG_ERROR" "Download failed";
        break
        ;;
      "Extract")
        do_extract || log "$LOG_ERROR" "Extract failed";
        break
        ;;
      "Apply Mods")
        do_apply true || log "$LOG_ERROR" "Apply failed";
        break
        ;;
      "Show Flash Instructions")
        show_flash_instructions
        break
        ;;
      "Flash Device")
        do_flash
        break
        ;;
      "Exit")
        break
        ;;
      *) echo "Invalid option." ;;
    esac
  done
}

show_flash_instructions() {
  # -----------------------------------------------------------------------------
  # All preparation steps are complete.
  # To flash the board, connect it in recovery mode and run the appropriate
  # command below from the '$L4T_DIR' directory.
  #
  # Board-specific examples:
  # -----------------------------------------------------------------------------
  echo -e "\n\n${COLOR_CYAN}=== Flash Command for '$BOARD' ===${COLOR_RESET}"
  echo -e "Navigate to the L4T directory:"
  echo -e "${COLOR_YELLOW}  cd \"$L4T_DIR\"${COLOR_RESET}\n"
  echo -e "Then run the flash command. Example:"
  echo -e "${COLOR_GREEN}${FLASH_EXAMPLE}${COLOR_RESET}"
  echo -e "${COLOR_CYAN}====================================${COLOR_RESET}\n"
  # -----------------------------------------------------------------------------
}

main() {
  parse_args "$@"
  check_dependencies
  load_config # Depends on BOARD being parsed
  perform_env_checks

  # Construct the full path for the L4T directory and create artifact dir
  log "$LOG_INFO" "L4T source directory set to: $L4T_DIR"
  mkdir -p "$BOARD_ARTIFACT_DIR"

  log "$LOG_INFO" "Board: $BOARD ($SOC)"

  if [ "$MENU" = true ]; then
    show_menu
  else
    if ! do_download; then
      graceful_exit 1 "Download failed. Please check your network connection and config.yaml settings."
    fi
    
    if ! do_extract; then
      graceful_exit 1 "Extraction failed. Please verify archive integrity."
    fi
    
    do_apply
    show_flash_instructions

    if [ "$FLASH" = true ]; then
      do_flash
    fi
    
    log "$LOG_INFO" "All preparation steps completed successfully!"
  fi
}


# --- Main Execution ---
main "$@"
