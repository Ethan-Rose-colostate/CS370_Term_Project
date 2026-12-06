#!/bin/sh
# One-time setup of a fresh Raspberry Pi OS Lite on a Pi 4. Run from anywhere
# inside the repository as your normal user (it uses sudo where needed):
#
#   sh tools/setup_pi.sh
#
# First run: installs packages and enables SPI, then asks you to reboot.
# Run it again after the reboot: it checks the devices, the date and time
# zone (must be America/Denver), runs make and make test, and creates data/.
# It stops with a message at the first failure.
set -u

TZ_WANTED=America/Denver

ROOT=$(cd "$(dirname "$0")/.." && pwd) || { echo "setup: cannot find repo root" >&2; exit 1; }
cd "$ROOT" || { echo "setup: cd $ROOT failed" >&2; exit 1; }

die() {
	echo "" >&2
	echo "SETUP FAILED: $*" >&2
	exit 1
}

step() {
	echo ""
	echo "== $*"
}

step "Installing gcc make python3 valgrind git"
sudo apt-get update || die "apt-get update failed (check the network connection)"
sudo apt-get install -y gcc make python3 valgrind git ||
	die "apt-get install failed"

step "Checking SPI"
command -v raspi-config >/dev/null 2>&1 ||
	die "raspi-config not found; this script is for Raspberry Pi OS"
SPI=$(sudo raspi-config nonint get_spi) || die "raspi-config nonint get_spi failed"
if [ "$SPI" != 0 ]; then
	sudo raspi-config nonint do_spi 0 || die "raspi-config nonint do_spi 0 failed"
	echo ""
	echo "SPI was just enabled. Reboot now, then run this script again:"
	echo "  sudo reboot"
	echo "  sh tools/setup_pi.sh"
	exit 0
fi
echo "SPI is enabled"

step "Checking devices"
[ -e /dev/gpiochip0 ] || die "/dev/gpiochip0 missing (GPIO character device)"
[ -e /dev/spidev0.0 ] || die "/dev/spidev0.0 missing; SPI is on but not loaded, reboot and run again"
ls -l /dev/gpiochip0 /dev/spidev0.0

step "Checking date and time zone"
date || die "date failed"
TZ_NOW=$(timedatectl show -p Timezone --value 2>/dev/null) ||
	die "timedatectl failed; cannot read the time zone"
echo "time zone: $TZ_NOW"
[ "$TZ_NOW" = "$TZ_WANTED" ] ||
	die "time zone is $TZ_NOW, must be $TZ_WANTED. Fix with: sudo timedatectl set-timezone $TZ_WANTED, then run this script again"

step "Building (make)"
make || die "make failed"

step "Testing (make test)"
make test || die "make test failed"

step "Creating data/"
mkdir -p data || die "mkdir data failed"

echo ""
echo "Setup complete. Start the system from $ROOT as described in README.md."
