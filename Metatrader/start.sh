
#!/bin/bash

# Configuration variables
mt5file='/config/.wine/drive_c/Program Files/MetaTrader 5/terminal64.exe'
WINEPREFIX='/config/.wine'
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

# Function to display a graphical message
show_message() {
    echo "$1"
}

# Function to check if a dependency is installed
check_dependency() {
    if ! command -v "$1" &> /dev/null; then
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
    $wine_executable python -c "import pkg_resources; exit(not pkg_resources.require('$1'))" 2>/dev/null
    return $?
}

# ============================================================
# INSTALL VIETNAMESE FONTS
# ============================================================

install_vietnamese_fonts() {
    show_message "[FONT] Checking Vietnamese font support..."

    local wine_fonts="$WINEPREFIX/drive_c/windows/Fonts"
    local missing_packages=()

    mkdir -p "$wine_fonts"

    # Install Linux font packages if using Debian/Ubuntu
    if command -v apt-get >/dev/null 2>&1; then

        local packages=(
            fontconfig
            fonts-noto-core
            fonts-liberation
            fonts-dejavu-core
        )

        for package in "${packages[@]}"; do
            if ! dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep -q "install ok installed"; then
                missing_packages+=("$package")
            fi
        done

        if [ ${#missing_packages[@]} -gt 0 ]; then
            if [ "$(id -u)" -eq 0 ]; then
                show_message "[FONT] Installing: ${missing_packages[*]}"

                apt-get update &&
                apt-get install -y --no-install-recommends "${missing_packages[@]}" || {
                    show_message "[FONT] WARNING: Failed to install some font packages."
                }
            else
                show_message "[FONT] WARNING: Root permission required to install font packages."
            fi
        fi
    else
        show_message "[FONT] WARNING: apt-get not found. Skipping package installation."
    fi

    # Copy Linux fonts into Wine Windows Fonts directory
    show_message "[FONT] Syncing fonts into Wine Prefix..."

    local font_dirs=(
        /usr/share/fonts/truetype/noto
        /usr/share/fonts/truetype/liberation
        /usr/share/fonts/truetype/liberation2
        /usr/share/fonts/truetype/dejavu
    )

    local copied=0

    for font_dir in "${font_dirs[@]}"; do
        if [ -d "$font_dir" ]; then
            while IFS= read -r -d '' font_file; do
                cp -f "$font_file" "$wine_fonts/"
                ((copied++))
            done < <(
                find "$font_dir" -type f \
                    \( -iname '*.ttf' -o -iname '*.otf' -o -iname '*.ttc' \) \
                    -print0
            )
        fi
    done

    # Update Linux font cache
    if command -v fc-cache >/dev/null 2>&1; then
        fc-cache -f -v >/dev/null 2>&1
    fi

    # Update Wine font cache
    if command -v wineboot >/dev/null 2>&1; then
        wineboot -u >/dev/null 2>&1 || true
    fi

    show_message "[FONT] Copied $copied font files to Wine."

    # Configure common Windows font substitutions
    $wine_executable reg add \
        "HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion\\FontSubstitutes" \
        /v "Tahoma" /t REG_SZ /d "Noto Sans" /f >/dev/null 2>&1 || true

    $wine_executable reg add \
        "HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion\\FontSubstitutes" \
        /v "Arial" /t REG_SZ /d "Liberation Sans" /f >/dev/null 2>&1 || true

    $wine_executable reg add \
        "HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion\\FontSubstitutes" \
        /v "Times New Roman" /t REG_SZ /d "Liberation Serif" /f >/dev/null 2>&1 || true

    show_message "[FONT] Vietnamese font support initialized."
}

# Check for necessary dependencies
check_dependency "curl"
check_dependency "$wine_executable"

# Initialize Vietnamese fonts
install_vietnamese_fonts

# Install Mono if not present
if [ ! -e "$WINEPREFIX/drive_c/windows/mono" ]; then
    show_message "[1/7] Downloading and installing Mono..."
    curl -o "$WINEPREFIX/drive_c/mono.msi" "$mono_url"
    WINEDLLOVERRIDES=mscoree=d $wine_executable msiexec /i "$WINEPREFIX/drive_c/mono.msi" /qn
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
    $wine_executable reg add "HKEY_CURRENT_USER\\Software\\Wine" /v Version /t REG_SZ /d "win10" /f

    show_message "[3/7] Downloading MT5 installer..."
    curl -o "$WINEPREFIX/drive_c/mt5setup.exe" "$mt5setup_url"

    show_message "[3/7] Installing MetaTrader 5..."
    $wine_executable "$WINEPREFIX/drive_c/mt5setup.exe" "/auto" &
    wait

    rm -f "$WINEPREFIX/drive_c/mt5setup.exe"
fi

# Recheck if MetaTrader 5 is installed
if [ -e "$mt5file" ]; then
    show_message "[4/7] File $mt5file is installed. Running MT5..."
    $wine_executable "$mt5file" $MT5_CMD_OPTIONS &
else
    show_message "[4/7] File $mt5file is not installed. MT5 cannot be run."
fi

# Install Python in Wine if not present
if ! $wine_executable python --version 2>/dev/null; then
    show_message "[5/7] Installing Python in Wine..."
    curl -L "$python_url" -o /tmp/python-installer.exe
    $wine_executable /tmp/python-installer.exe /quiet InstallAllUsers=1 PrependPath=1
    rm -f /tmp/python-installer.exe
    show_message "[5/7] Python installed in Wine."
else
    show_message "[5/7] Python is already installed in Wine."
fi

# Upgrade pip and install required packages
show_message "[6/7] Installing Python libraries"
$wine_executable python -m pip install --upgrade --no-cache-dir pip

# Install MetaTrader5 library in Windows if not installed
show_message "[6/7] Installing MetaTrader5 library in Windows"
if ! is_wine_python_package_installed "MetaTrader5==$metatrader_version"; then
    $wine_executable python -m pip install --no-cache-dir "MetaTrader5==$metatrader_version"
fi

# Install mt5linux library in Windows if not installed
show_message "[6/7] Checking and installing mt5linux library in Windows if necessary"
if ! is_wine_python_package_installed "mt5linux"; then
    $wine_executable python -m pip install --no-cache-dir "mt5linux==1.0.2"
fi

# Install python-dateutil if needed
if ! is_wine_python_package_installed "python-dateutil"; then
    show_message "[6/7] Installing python-dateutil library in Windows"
    $wine_executable python -m pip install --no-cache-dir python-dateutil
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
$wine_executable python -m mt5linux --host 0.0.0.0 -p "$mt5server_port" &

# Give the server some time to start
sleep 5

# Check if the server is running
if ss -tuln | grep -q ":$mt5server_port"; then
    show_message "[7/7] The mt5linux server is running on port $mt5server_port."
else
    show_message "[7/7] Failed to start the mt5linux server on port $mt5server_port."
fi
