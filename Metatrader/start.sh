#!/bin/sh

# Configuration variables
WINEPREFIX="${WINEPREFIX:-/config/.wine}"
mt5file="$WINEPREFIX/drive_c/Program Files/MetaTrader 5/terminal64.exe"
WINEDEBUG='-all'
wine_executable="wine"
metatrader_version="5.0.36"
mt5server_port="8001"
MT5_CMD_OPTIONS="${MT5_CMD_OPTIONS:-}"
mono_url="https://dl.winehq.org/wine/wine-mono/10.3.0/wine-mono-10.3.0-x86.msi"
python_url="https://www.python.org/ftp/python/3.9.13/python-3.9.13.exe"
mt5setup_url="https://download.mql5.com/cdn/web/metaquotes.software.corp/mt5/mt5setup.exe"

# Export Wine environment variables
export WINEPREFIX
export WINEDEBUG

# ============================================================
# RUN AS THE WINE PREFIX OWNER (UID/GID AGNOSTIC)
# ============================================================
# Wine must never be run as root against a prefix owned by another user.
# Detect the prefix owner and re-execute this script as that UID/GID.
if [ ! -d "$WINEPREFIX" ]; then
    echo "[USER] ERROR: Wine Prefix does not exist: $WINEPREFIX"
    exit 1
fi

WINE_UID=$(stat -c '%u' "$WINEPREFIX" 2>/dev/null) || {
    echo "[USER] ERROR: Cannot determine Wine Prefix owner."
    exit 1
}
WINE_GID=$(stat -c '%g' "$WINEPREFIX" 2>/dev/null) || {
    echo "[USER] ERROR: Cannot determine Wine Prefix group."
    exit 1
}
CURRENT_UID=$(id -u)

if [ "$CURRENT_UID" -eq 0 ] && [ "$WINE_UID" -ne 0 ]; then
    OWNER_HOME=$(getent passwd "$WINE_UID" 2>/dev/null | cut -d: -f6)
    [ -n "$OWNER_HOME" ] || OWNER_HOME="$(dirname "$WINEPREFIX")"
    echo "[USER] Wine Prefix belongs to UID=$WINE_UID GID=$WINE_GID. Re-running as its owner..."

    if command -v setpriv >/dev/null 2>&1; then
        exec setpriv --reuid="$WINE_UID" --regid="$WINE_GID" --clear-groups \
            env HOME="$OWNER_HOME" WINEPREFIX="$WINEPREFIX" WINEDEBUG="$WINEDEBUG" \
            /bin/sh "$0" "$@"
    elif command -v runuser >/dev/null 2>&1; then
        OWNER_NAME=$(getent passwd "$WINE_UID" 2>/dev/null | cut -d: -f1)
        if [ -n "$OWNER_NAME" ]; then
            exec runuser -u "$OWNER_NAME" -- env HOME="$OWNER_HOME" \
                WINEPREFIX="$WINEPREFIX" WINEDEBUG="$WINEDEBUG" /bin/sh "$0" "$@"
        fi
    fi

    echo "[USER] ERROR: Cannot switch to Wine Prefix owner UID=$WINE_UID. Install util-linux (setpriv) or provide runuser and a passwd entry."
    exit 1
fi

if [ "$CURRENT_UID" -ne "$WINE_UID" ]; then
    echo "[USER] ERROR: Current UID=$CURRENT_UID does not own Wine Prefix (UID=$WINE_UID). Run as the prefix owner or start this script as root so it can switch users."
    exit 1
fi

export HOME="${HOME:-$(getent passwd "$WINE_UID" 2>/dev/null | cut -d: -f6)}"
[ -n "$HOME" ] || HOME="$(dirname "$WINEPREFIX")"
export HOME

echo "[USER] Running as UID=$(id -u) GID=$(id -g), Wine Prefix=$WINEPREFIX"

# Function to display a graphical message
show_message() {
    echo "$1"
}

# Function to check if a dependency is installed
check_dependency() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "$1 is not installed. Please install it to continue."
        exit 1
    fi
}

# Function to check if a Python package is installed
is_python_package_installed() {
    python3 -c "import pkg_resources; exit(not pkg_resources.require('$1'))" 2>/dev/null
    return $?
}

# Function to check if a Python package is installed in Wine
is_wine_python_package_installed() {
    "$wine_executable" python -c "import pkg_resources; exit(not pkg_resources.require('$1'))" 2>/dev/null
    return $?
}

# ============================================================
# INSTALL VIETNAMESE FONTS
# ============================================================

install_vietnamese_fonts() {
    show_message "[FONT] Checking Vietnamese font support..."

    wine_fonts="$WINEPREFIX/drive_c/windows/Fonts"

    # The script has already re-executed as the Wine Prefix owner.
    prefix_uid=$(stat -c '%u' "$WINEPREFIX" 2>/dev/null || echo "")
    if [ -z "$prefix_uid" ] || [ "$(id -u)" != "$prefix_uid" ]; then
        show_message "[FONT] ERROR: Current user does not own $WINEPREFIX."
        return 1
    fi

    # Do not assume a particular username or UID (for example abc/911).
    # Font packages should be installed in the image at build time; do not
    # run apt-get during startup, where repository access can stall the app.
    if ! mkdir -p "$wine_fonts"; then
        show_message "[FONT] WARNING: Cannot write to $wine_fonts; skipping font sync."
        return 0
    fi

    show_message "[FONT] Syncing fonts into Wine Prefix..."

    for font_dir in \
        /usr/share/fonts/truetype/noto \
        /usr/share/fonts/truetype/liberation \
        /usr/share/fonts/truetype/liberation2 \
        /usr/share/fonts/truetype/dejavu
    do
        if [ -d "$font_dir" ]; then
            show_message "[FONT] Reading $font_dir"
            # Copy only supported font files. Do not use Bash arrays or
            # process substitution; this script is also compatible with sh.
            find "$font_dir" -type f \
                \( -iname '*.ttf' -o -iname '*.otf' -o -iname '*.ttc' \) \
                -exec cp -f '{}' "$wine_fonts/" \; 2>/dev/null || true
        fi
    done

    if command -v fc-cache >/dev/null 2>&1; then
        show_message "[FONT] Refreshing Fontconfig cache..."
        fc-cache -f >/dev/null 2>&1 || true
    else
        show_message "[FONT] WARNING: fc-cache not installed. Install fontconfig in the Docker image."
    fi

    # Configure Wine font substitutions as the Linux user that owns
    # WINEPREFIX. The Segoe UI and Microsoft Sans Serif mappings are required
    # for Vietnamese text in this MT5/Wine environment.
    show_message "[FONT] Configuring Wine font replacements..."
    for font_name in \
        Tahoma \
        Arial \
        "MS Shell Dlg" \
        "MS Shell Dlg 2" \
        "Segoe UI" \
        "Microsoft Sans Serif" \
        "MS Sans Serif"
    do
        if "$wine_executable" reg add "HKCU\Software\Wine\Fonts\Replacements" \
            /v "$font_name" /t REG_SZ /d "Noto Sans" /f >/dev/null 2>&1; then
            show_message "[FONT] $font_name -> Noto Sans"
        else
            show_message "[FONT] ERROR: Could not map $font_name. Check that this script runs as the Wine Prefix owner."
            return 1
        fi
    done

    # Verify the three mappings confirmed by the user to fix Vietnamese text.
    for font_name in "Segoe UI" "Microsoft Sans Serif" "MS Sans Serif"; do
        if ! "$wine_executable" reg query "HKCU\Software\Wine\Fonts\Replacements" /v "$font_name" >/dev/null 2>&1; then
            show_message "[FONT] ERROR: Registry verification failed for $font_name."
            return 1
        fi
    done

    show_message "[FONT] Font sync and Wine font replacements finished."
}

# Check for necessary dependencies
check_dependency "curl"
check_dependency "$wine_executable"

# Initialize Vietnamese fonts. Stop rather than silently continue with a
# Wine Prefix that cannot be updated due to incorrect Linux ownership.
install_vietnamese_fonts || exit 1

# Install Mono if not present
if [ ! -e "$WINEPREFIX/drive_c/windows/mono" ]; then
    show_message "[1/7] Downloading and installing Mono..."
    curl -o "$WINEPREFIX/drive_c/mono.msi" "$mono_url"
    WINEDLLOVERRIDES=mscoree=d "$wine_executable" msiexec /i "$WINEPREFIX/drive_c/mono.msi" /qn
    rm -f "$WINEPREFIX/drive_c/mono.msi"
    show_message "[1/7] Mono installed."
else
    show_message "[1/7] Mono is already installed."
fi

# Check if MetaTrader 5 is already installed
if [ -e "$mt5file" ]; then
    show_message "[2/7] File $mt5file already exists."
else
    show_message "[2/7] File $mt5file is not installed. Installing..."

    # Set Windows 10 mode in Wine and download and install MT5
    "$wine_executable" reg add "HKEY_CURRENT_USER\\Software\\Wine" /v Version /t REG_SZ /d "win10" /f

    show_message "[3/7] Downloading MT5 installer..."
    curl -o "$WINEPREFIX/drive_c/mt5setup.exe" "$mt5setup_url"

    show_message "[3/7] Installing MetaTrader 5..."
    "$wine_executable" "$WINEPREFIX/drive_c/mt5setup.exe" "/auto" &
    wait

    rm -f "$WINEPREFIX/drive_c/mt5setup.exe"
fi

# Recheck if MetaTrader 5 is installed
if [ -e "$mt5file" ]; then
    show_message "[4/7] File $mt5file is installed. Running MT5..."
    "$wine_executable" "$mt5file" $MT5_CMD_OPTIONS &
else
    show_message "[4/7] File $mt5file is not installed. MT5 cannot be run."
fi

# Install Python in Wine if not present
if ! "$wine_executable" python --version 2>/dev/null; then
    show_message "[5/7] Installing Python in Wine..."
    curl -L "$python_url" -o /tmp/python-installer.exe
    "$wine_executable" /tmp/python-installer.exe /quiet InstallAllUsers=1 PrependPath=1
    rm -f /tmp/python-installer.exe
    show_message "[5/7] Python installed in Wine."
else
    show_message "[5/7] Python is already installed in Wine."
fi

# Upgrade pip and install required packages
show_message "[6/7] Installing Python libraries"
"$wine_executable" python -m pip install --upgrade --no-cache-dir pip

# Install MetaTrader5 library in Windows if not installed
show_message "[6/7] Installing MetaTrader5 library in Windows"
if ! is_wine_python_package_installed "MetaTrader5==$metatrader_version"; then
    "$wine_executable" python -m pip install --no-cache-dir "MetaTrader5==$metatrader_version"
fi

# Install mt5linux library in Windows if not installed
show_message "[6/7] Checking and installing mt5linux library in Windows if necessary"
if ! is_wine_python_package_installed "mt5linux"; then
    "$wine_executable" python -m pip install --no-cache-dir "mt5linux==1.0.2"
fi

# Install python-dateutil if needed
if ! is_wine_python_package_installed "python-dateutil"; then
    show_message "[6/7] Installing python-dateutil library in Windows"
    "$wine_executable" python -m pip install --no-cache-dir python-dateutil
fi

# Install mt5linux library in Linux if not installed
show_message "[6/7] Checking and installing mt5linux library in Linux if necessary"
if ! is_python_package_installed "mt5linux"; then
    pip install --break-system-packages --no-cache-dir --no-deps "mt5linux==1.0.2" && \
    pip install --break-system-packages --no-cache-dir rpyc plumbum numpy
fi

# Install pyxdg library in Linux if not installed
show_message "[6/7] Checking and installing pyxdg library in Linux if necessary"
if ! is_python_package_installed "pyxdg"; then
    pip install --break-system-packages --no-cache-dir pyxdg
fi

# Start the MT5 server on Linux
show_message "[7/7] Starting the mt5linux server..."
"$wine_executable" python -m mt5linux --host 0.0.0.0 -p "$mt5server_port" &

# Give the server some time to start
sleep 5

# Check if the server is running
if ss -tuln | grep -q ":$mt5server_port"; then
    show_message "[7/7] The mt5linux server is running on port $mt5server_port."
else
    show_message "[7/7] Failed to start the mt5linux server on port $mt5server_port."
fi
