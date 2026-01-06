# Jetson Setup

This repository contains scripts and configuration for setting up NVIDIA Jetson devices (Nano and TX2) with Linux for Tegra (L4T) R32.7.6.

## Files

*   `config.yaml`: Configuration file for the setup.
*   `install.sh`: Installation script.

## Extensive Description of install.sh

`install.sh` is a comprehensive Bash script (557 lines) designed to prepare NVIDIA Jetson devices (Nano and TX2) for flashing with Linux for Tegra (L4T) R32.7.6. The script runs on a host Ubuntu PC and automates the complex process of setting up the L4T development environment.

### Core Purpose
The script handles the complete pre-flashing workflow including downloading NVIDIA proprietary packages, extracting root filesystem components, applying binary drivers, installing host-side prerequisites, and creating default user accounts for the target device.

### Architecture & Design

**Safety & Error Handling:**
- Uses `set -euo pipefail` for strict error handling
- Implements a trap to restore `udisks2` service on exit
- Features retry logic (3 attempts) for downloads
- Comprehensive archive verification using `bzip2 -t` and `tar -tf`
- Detects HTML error pages disguised as downloads

**Logging System:**
- Structured logging with levels: INFO, WARN, ERROR, STEP
- Color-coded output (green/yellow/red/cyan) for terminal readability
- Timestamped messages with ISO 8601 format
- All logs directed to stderr to preserve stdout purity

### Configuration Management

The script supports dual configuration modes:

1. **YAML-based Configuration** (`config.yaml`):
   - Uses `yq` (YAML parser) when available for robust parsing
   - Falls back to `sed`/`grep` regex patterns if `yq` is unavailable
   - Loads board-specific settings dynamically
   - Stores verification flags to skip validated downloads

2. **Hardcoded Fallbacks:**
   - Embedded defaults for Nano (t210) and TX2 (t186)
   - Ensures script works standalone without config file

### Key Functions

**`perform_env_checks()`**: Validates sudo privileges, stops `udisks2` to prevent automount interference, checks for minimum 4GB disk space

**`check_dependencies()`**: Verifies required tools (sudo, wget, tar, file, df, bzip2) and checks for optional yq/systemctl

**`read_yaml_key()`**: Flexible YAML parser that adapts to available tools (yq vs sed)

**`load_config()`**: Orchestrates configuration loading, setting variables for:
- Board type (nano/tx2)
- SoC identifier (t210/t186)
- File paths for BSP, filesystem, and secureboot packages
- Download URLs and directory structures
- Flash command examples

**`download_and_verify()`**: Implements fault-tolerant downloading with:
- Content validation (detects HTML error pages)
- Archive integrity checks (bzip2/tar)
- File size sanity checks (<10KB warnings)
- Automatic retry with 5-second delays

**`do_extract()`**: Intelligently extracts L4T packages:
- Skips extraction if directories already exist
- Preserves permissions with `tar -xp`
- Handles BSP renaming from generic "Linux_for_Tegra" to board-specific names
- Creates rootfs with proper structure

**`do_apply()`**: Applies NVIDIA binaries and prepares the host:
- Runs `apply_binaries.sh` to install drivers into rootfs
- Patches `l4t_flash_prerequisites.sh` for modern Ubuntu (python → python-is-python3)
- Installs host flashing tools and dependencies
- Creates default user with `l4t_create_default_user.sh`
- Configures autologin if specified

**`show_menu()`**: Interactive menu system offering:
- Individual steps (Download, Extract, Apply)
- Combined workflows (Download+Extract, All)
- Flash instruction display
- Graceful exit

### Command-Line Interface

**Arguments:**
- `--board nano|tx2`: Select target board (overrides config)
- `--apply`: Automatically apply modifications
- `--menu`: Launch interactive menu
- `-h|--help`: Display usage information

**Environment Variables:**
- `BOARD`: Alternative to --board argument
- `CONFIG_FILE`: Custom config file path (default: config.yaml)

### Workflow Modes

1. **Automatic Mode** (no --menu): Downloads → Extracts → Shows apply instructions → Displays flash commands
2. **Interactive Mode** (--menu): User selects specific operations from menu
3. **Apply Mode** (--apply): Performs full automation including binary application

### Output & Documentation

The script concludes by displaying board-specific flash commands:
- For Nano eMMC: `sudo ./flash.sh jetson-nano-devkit-emmc mmcblk0p1`
- For Nano SD: `sudo ./tools/jetson-disk-image-creator.sh`
- For TX2: `sudo ./flash.sh jetson-tx2 mmcblk0p1`

---

## Extensive Description of config.yaml

`config.yaml` is a structured YAML configuration file (91 lines) that defines parameters for the L4T setup process. It provides a centralized, human-readable way to customize the installation script's behavior without modifying code.

### Structure & Organization

**General Settings Section:**
- **board**: Target device selection ("nano" or "tx2")
- **username**: Default user account name for the device (default: "jetson")
- **password**: Default password for the account (default: "jetson-password")
- **base_url**: Root URL for downloading L4T packages from NVIDIA's servers (R32.7.6)

### Board-Specific Configurations

Each board has a namespace prefix (nano_/tx2_) with consistent keys:

**Jetson Nano (t210) Configuration:**
- `nano_soc`: "t210" - System on Chip identifier
- `nano_l4t_dir`: "Linux_for_Tegra_nano" - Local extraction directory
- `nano_download_dir`: "nano" - Download storage location
- `nano_bsp_file`: BSP package filename (jetson-210_linux_r32.7.6_aarch64.tbz2)
- `nano_fs_file`: Sample root filesystem (tegra_linux_sample-root-filesystem_r32.7.6_aarch64.tbz2)
- `nano_sec_file`: Secureboot package (secureboot_r32.7.6_aarch64.tbz2)
- `nano_flash_example`: Multi-line flash instructions using YAML literal block scalar (`|`)

**Jetson TX2 (t186) Configuration:**
- Similar structure with tx2_ prefix
- Different BSP filename: jetson_linux_r32.7.6_aarch64.tbz2 (no -210 suffix)
- Different flash command: `jetson-tx2` target

### Key Features

**Multi-line String Support:**
Uses YAML's literal block scalar style (`|`) for flash examples, preserving formatting and comments across multiple lines

**Verification Flag System:**
The script writes dynamic flags to track validated downloads:
```yaml
nano_bsp_file_verified: true
nano_fs_file_verified: true
```
This prevents redundant verification on subsequent runs

**Extensibility:**
The namespaced key structure allows easy addition of new boards by following the `{board}_*` pattern

**Fallback Strategy:**
If config.yaml is missing, the script uses hardcoded defaults embedded in `install.sh`, ensuring the script remains functional without external dependencies

### Usage Patterns

1. **Board Switching**: Change the `board` value or use `--board` argument
2. **Custom URLs**: Point `base_url` to internal file servers
3. **User Provisioning**: Customize default credentials before first boot

The configuration is read using either `yq` (preferred) or fallback sed/grep parsing, ensuring compatibility across different host environments.