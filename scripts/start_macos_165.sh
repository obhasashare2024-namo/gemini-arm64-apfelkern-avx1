#!/bin/bash
# One-shot clean launcher for macOS 26.6.2 (25G83) on Host 165 (Ivy Bridge AVX1)
# Uses /mnt/512evo850V/ikernel_maclator/ (zero write to failing /dev/sda) + /dev/shm RAM overlayfs.
set -euo pipefail

BASE="${APFELKERN_BASE:-/mnt/512evo850V/ikernel_maclator}"
if ! mountpoint -q /mnt/512evo850V; then
  sudo mkdir -p /mnt/512evo850V
  sudo mount -L "${APFELKERN_DISK_LABEL:-512evo850V}" /mnt/512evo850V
fi
IK="$BASE/ikernel_avx1_cpufamily"

# 1. Required kernel/power settings (run as root via sudo)
sudo /sbin/sysctl -w kernel.yama.ptrace_scope=0 >/dev/null
if ! /sbin/swapon --show | grep -q zram; then
  sudo /sbin/modprobe zram 2>/dev/null || true
  sudo /sbin/zramctl /dev/zram0 -s 4G -a zstd 2>/dev/null || true
  sudo /sbin/mkswap /dev/zram0 >/dev/null
  sudo /sbin/swapon -p 100 /dev/zram0
fi
DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}" xset s off s noblank -dpms 2>/dev/null || true

# 2. Stop previous ikernel_avx1_cpufamily instances
for round in 1 2 3 4 5; do
  PIDS=""
  for p in /proc/[0-9]*; do
    [ "$(readlink "$p/exe" 2>/dev/null)" = "$IK" ] && PIDS="$PIDS ${p#/proc/}"
  done
  [ -z "$PIDS" ] && break
  kill -KILL $PIDS 2>/dev/null || true
  sleep 0.3
done

# 3. Clean & mount RAM overlayfs on local 850v (all 7009 user.idroid.* xattrs preserved!)
sudo umount -l /mnt/mac26_ov/Users/darwin/Library/Keychains /mnt/mac26_ov/Users/darwin/Library/Application\ Support/local.maclator.gemini-arm64 /mnt/mac26_ov/Users/darwin/Library/Application\ Support/Chromium /mnt/mac26_ov/Users/darwin/Library/Preferences/com.apple.LaunchServices /mnt/mac26_ov/opt/maclator /mnt/mac26_ov/opt/maclator-sysroot /mnt/mac26_ov /opt/maclator /opt/maclator-sysroot 2>/dev/null || true
sudo rm -rf /dev/shm/ov_upper /dev/shm/ov_work /dev/shm/boot_avx1 /dev/shm/mac_upper /dev/shm/mac_work
mkdir -p /dev/shm/ov_upper /dev/shm/ov_work /dev/shm/boot_avx1 /dev/shm/mac_upper /dev/shm/mac_work
sudo mkdir -p /mnt/mac26_ov /opt/maclator /opt/maclator-sysroot
sudo mount -t overlay overlay -o lowerdir="$BASE/root-intel-2662",upperdir=/dev/shm/ov_upper,workdir=/dev/shm/ov_work /mnt/mac26_ov
sudo mount -t overlay overlay -o lowerdir="$BASE/maclator",upperdir=/dev/shm/mac_upper,workdir=/dev/shm/mac_work /opt/maclator
sudo mount --bind "$BASE/maclator-sysroot" /opt/maclator-sysroot
sudo mkdir -p /mnt/mac26_ov/opt/maclator /mnt/mac26_ov/opt/maclator-sysroot
sudo mount --bind /opt/maclator /mnt/mac26_ov/opt/maclator
sudo mount --bind /opt/maclator-sysroot /mnt/mac26_ov/opt/maclator-sysroot
PD="$BASE/persist_darwin"
sudo mkdir -p /mnt/mac26_ov/Users/darwin/Library/Keychains \
  "/mnt/mac26_ov/Users/darwin/Library/Application Support/local.maclator.gemini-arm64" \
  "/mnt/mac26_ov/Users/darwin/Library/Application Support/Chromium" \
  /mnt/mac26_ov/Users/darwin/Library/Preferences/com.apple.LaunchServices
sudo mount --bind "$PD/Keychains" /mnt/mac26_ov/Users/darwin/Library/Keychains
sudo mount --bind "$PD/AppSupport_Gemini" "/mnt/mac26_ov/Users/darwin/Library/Application Support/local.maclator.gemini-arm64"
sudo mount --bind "$PD/AppSupport_Chromium" "/mnt/mac26_ov/Users/darwin/Library/Application Support/Chromium"
sudo mount --bind "$PD/LaunchServices" /mnt/mac26_ov/Users/darwin/Library/Preferences/com.apple.LaunchServices
if [ -f "$PD/com.apple.universalaccess.plist" ]; then
  sudo cp -f "$PD/com.apple.universalaccess.plist" /mnt/mac26_ov/Users/darwin/Library/Preferences/com.apple.universalaccess.plist
fi
ln -sfn "/opt/maclator/apps/Gemini (ARM64).app" "/mnt/mac26_ov/Applications/Gemini (ARM64).app"
ln -sfn /opt/maclator/apps/Chromium.app /mnt/mac26_ov/Applications/Chromium.app
ln -sfn /opt/maclator/apps/MaclatorCalc.app /mnt/mac26_ov/Applications/MaclatorCalc.app

sudo mkdir -p /mnt/mac26_ov/opt && sudo cp -f "$BASE/scripts/"* /mnt/mac26_ov/opt/ 2>/dev/null || true
sudo chmod 755 /mnt/mac26_ov/opt/* 2>/dev/null || true

# Stub ThumbnailsAgent in RAM overlay to prevent 9.6GB leak
sudo rm -f /mnt/mac26_ov/System/Library/LaunchAgents/com.apple.quicklook.ThumbnailsAgent.plist /mnt/mac26_ov/System/Library/Frameworks/QuickLookThumbnailing.framework/Support/com.apple.quicklook.ThumbnailsAgent
printf "#!/bin/sh\nexec sleep 86400\n" | sudo tee /mnt/mac26_ov/System/Library/Frameworks/QuickLookThumbnailing.framework/Support/com.apple.quicklook.ThumbnailsAgent >/dev/null
sudo chmod 755 /mnt/mac26_ov/System/Library/Frameworks/QuickLookThumbnailing.framework/Support/com.apple.quicklook.ThumbnailsAgent

# 4. Ensure host DNS resolver & proxy are running
ss -tln | grep -q ":18053 " || setsid nohup python3 "$BASE/maclator/bin/host_resolver.py" > /dev/shm/host_resolver.log 2>&1 < /dev/null &
ss -tln | grep -q ":18080 " || setsid nohup python3 "$BASE/maclator/bin/host_dns_proxy.py" > /dev/shm/host_dns_proxy.log 2>&1 < /dev/null &

# 5. Boot macOS 26.6.2 (25G83)
DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}" setsid nohup "$IK" --refresh "${APFELKERN_REFRESH:-24}" --root /mnt/mac26_ov --scratch /dev/shm/boot_avx1 /sbin/launchd > /dev/shm/boot_avx1/boot.log 2>&1 < /dev/null &
echo "BOOTED ikernel_avx1_cpufamily (log: /dev/shm/boot_avx1/boot.log)"

# Stub Chromium crashpad handler to exit 0 in RAM overlay (avoids SIGILL storm & startup wait)
CHR_CP="/opt/maclator/apps/Chromium.app/Contents/Frameworks/Chromium Framework.framework/Versions/156.0.8067.0/Helpers/chrome_crashpad_handler"
if [ -e "$CHR_CP" ]; then
  printf "#!/bin/sh\nexit 0\n" | sudo tee "$CHR_CP" >/dev/null
  sudo chmod 755 "$CHR_CP"
fi
