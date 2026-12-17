#!/usr/bin/env bash
# Run from the project user's WSL session, launched by an elevated Windows terminal.
set -euo pipefail
cd "$(dirname "$0")/../.."
# Read literal settings only. Environment variables take precedence.
profile_id=
profile_helper=
config=${XDG_CONFIG_HOME:-"$HOME/.config"}/gamepadserver/wsl.conf
if [[ -f $config ]]; then
    while IFS='=' read -r key value || [[ -n $key ]]; do
        case $key in
            GAMEPAD_USB_ID) profile_id=$value ;;
            GAMEPAD_ADAPTER_HELPER) profile_helper=$value ;;
            GAMEPAD_PYTHON)
                if [[ ! -v GAMEPAD_PYTHON ]]; then GAMEPAD_PYTHON=$value; fi ;;
        esac
    done < "$config"
fi
id_usb=${GAMEPAD_USB_ID-$profile_id}
# A helper for a saved adapter must not run against a different USB device.
if [[ ${id_usb,,} != "${profile_id,,}" ]]; then profile_helper=; fi
helper=${GAMEPAD_ADAPTER_HELPER-$profile_helper}
python=${GAMEPAD_PYTHON:-"${VIRTUAL_ENV:-$PWD/.venv}/bin/python"}
unit=gamepadserver-bt
runtime=/run/gamepadserver-wsl
host=127.0.0.1
lan=
override=/run/systemd/system/bluetooth.service.d/gamepadserver-wsl.conf
fail() { echo "$*" >&2; exit 1; }
root() { wsl.exe -d "$WSL_DISTRO_NAME" -u root -- "$@"; }
device() { usbipd.exe list | tr -d '\r' | grep -iF " $id_usb " || true; }
adapter_step() {
    if [[ -n $helper ]]; then "$helper" "$1" "$id_usb"; fi
}
local_server() {
    systemd-run --user --collect --unit=gamepadserver --working-directory="$PWD" \
        --setenv=GAMEPAD_HOST=127.0.0.1 "$python" -m gamepadserver
}
lan_proxy() {
    local action=$1 address=${2:-} target=${3:-} script
    if [[ $action == remove ]]; then read -r address target < "$runtime/lan" || return 1; fi
    [[ $address =~ ^[0-9.]+$ && $target =~ ^[0-9.]+$ ]] || return 1
    script=$(cat deploy/wsl/lan.ps1) || return 1
    powershell.exe -NoProfile -NonInteractive -Command \
        "& { $script } '$action' '$address' '$target'"
}
release() {
    [[ -d $runtime ]] || return 0
    if systemctl is-active --quiet "$unit"; then root systemctl stop "$unit"; fi
    if [[ -f $runtime/lan ]]; then
        if lan_proxy remove; then root unlink "$runtime/lan"; else echo "Windows LAN cleanup failed" >&2; fi
    fi
    if [[ -e $runtime/bound ]]; then
        if [[ $(device) == *Attached* ]]; then
            # Give the driver a chance to shut down the radio before detaching.
            if [[ -e /sys/class/bluetooth/hci0 ]]; then
                root timeout 10 hciconfig hci0 down || echo "hci0 shutdown failed" >&2
            fi
            usbipd.exe detach --hardware-id "$id_usb" || return 1
        fi
        usbipd.exe unbind --hardware-id "$id_usb" || return 1
        root unlink "$runtime/bound"
    fi
    if [[ -e $runtime/helper ]]; then
        adapter_step release
        root unlink "$runtime/helper"
    fi
    root rm -f "$override"
    root systemctl daemon-reload
    root systemctl restart bluetooth
    if [[ -e $runtime/restore ]]; then local_server; root unlink "$runtime/restore"; fi
    root rm -f "$runtime/main.conf"
    [[ ! -e $runtime/lan ]] || return 1
    root rm -f "$runtime/usb-id"
    root rmdir "$runtime"
    echo "WSL Bluetooth session ended."
}
case ${1:-connect} in
    status)
        usbipd.exe list
        hciconfig -a
        curl --noproxy '*' -sf http://127.0.0.1:8080/api/v1/controllers || echo 'GamePadServer is unavailable.'
        echo
        exit 0 ;;
    stop)
        [[ $EUID != 0 ]] || fail "Run as the WSL project user."
        [[ -d $runtime ]] || exit 0
        id_usb=$(cat "$runtime/usb-id")
        [[ $id_usb =~ ^[[:xdigit:]]{4}:[[:xdigit:]]{4}$ ]] || fail "Invalid saved USB ID."
        if [[ -e $runtime/helper ]]; then helper=$(cat "$runtime/helper"); fi
        release
        exit 0 ;;
    lan)
        lan=${2:-}
        python3 -c '
import ipaddress, sys
address = ipaddress.IPv4Address(sys.argv[1])
sys.exit(not any(address in ipaddress.IPv4Network(net) for net in
                 ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))' "$lan" ||
            fail "Specify a private Windows LAN IPv4 address."
        host=0.0.0.0 ;;
    connect) ;;
    *) fail "Usage: $0 [connect|lan WINDOWS_IPV4|status|stop]" ;;
esac
[[ -n ${WSL_DISTRO_NAME:-} && $EUID != 0 ]] || fail "Run as the WSL project user."
[[ $id_usb =~ ^[[:xdigit:]]{4}:[[:xdigit:]]{4}$ ]] ||
    fail "Set GAMEPAD_USB_ID to the Bluetooth adapter VID:PID from usbipd.exe list."
[[ -z $helper || ( $helper = /* && -f $helper && -x $helper ) ]] ||
    fail "GAMEPAD_ADAPTER_HELPER must identify an executable by absolute path."
[[ ! -d $runtime ]] || fail "Session exists. Use $0 status or $0 stop."
command -v usbipd.exe >/dev/null || fail "Add usbipd.exe to PATH."
[[ ! -e $override ]] || fail "Bluetooth override already exists."
[[ -x $python ]] || fail "Missing Python environment: $python"
adapter=$(device)
[[ $adapter != *$'\n'* && $adapter == *"Not shared" ]] || fail "Expected an unshared $id_usb Bluetooth adapter."
"$python" -c 'import dbus, gi, gamepadserver.app'
if systemctl --user is-active --quiet gamepadserver; then
    [[ $(systemctl --user show gamepadserver -p WorkingDirectory --value) == "$PWD" ]] ||
        fail "Another project owns gamepadserver."
    curl --noproxy '*' -fsS http://127.0.0.1:8080/api/v1/controllers | \
        python3 -c 'import json,sys; sys.exit(any(c["state"] in ("connected","connecting") for c in json.load(sys.stdin)))' ||
        fail "Existing controllers or server unavailable."
elif ss -H -ltn 'sport = :8080' | grep -q .; then
    fail "Port 8080 already in use."
fi
root modprobe vhci_hcd
root modprobe btusb
if compgen -G '/sys/class/bluetooth/hci*' >/dev/null; then fail "Another adapter is in use."; fi
root mkdir "$runtime"
trap 'release' EXIT
printf '%s\n' "$id_usb" | root tee "$runtime/usb-id" >/dev/null
root bash -e <<'SETUP'
dir=/run/gamepadserver-wsl
daemon=$(command -v bluetoothd || systemctl show bluetooth.service -p ExecStart --value |
    sed -n 's/.*path=\([^ ;]*\).*/\1/p')
[[ -x $daemon ]]
# Override only the pairing options in the General section.
python3 -I - "$dir/main.conf" <<'PYTHON'
from configparser import ConfigParser
from pathlib import Path
import sys

config = ConfigParser(interpolation=None, strict=False)
config.optionxform = str
config.read("/etc/bluetooth/main.conf")
if not config.has_section("General"):
    config.add_section("General")
config["General"]["ReverseServiceDiscovery"] = "false"
config["General"]["JustWorksRepairing"] = "always"
with Path(sys.argv[1]).open("w") as output:
    config.write(output)
PYTHON
mkdir -p /run/systemd/system/bluetooth.service.d
cat >/run/systemd/system/bluetooth.service.d/gamepadserver-wsl.conf <<UNIT
[Service]
ExecStart=
ExecStart=$daemon --compat --noplugin=input -f /run/gamepadserver-wsl/main.conf
UNIT
systemctl daemon-reload
systemctl restart bluetooth
SETUP
if systemctl --user is-active --quiet gamepadserver; then
    systemctl --user stop gamepadserver
    root touch "$runtime/restore"
fi
root systemd-run --collect --unit="$unit" --property="User=$(id -un)" \
    --property='AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE' \
    --working-directory="$PWD" --setenv=GAMEPAD_HOST="$host" "$python" -m gamepadserver
for _ in {1..60}; do
    systemctl is-active --quiet "$unit" || fail "Check journalctl -u $unit"
    if curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:8080/health >/dev/null; then break; fi
    sleep 1
done
curl --noproxy '*' -fsS --max-time 3 http://127.0.0.1:8080/health >/dev/null || fail "Server startup timed out."
if [[ -n $lan ]]; then
    target=$(ip -4 route get "$lan" | awk '{for(i=1;i<=NF;i++) if ($i=="src") print $(i+1)}')
    lan_proxy check "$lan" "$target" || fail "Check Windows LAN settings."
    printf '%s %s\n' "$lan" "$target" | root tee "$runtime/lan" >/dev/null
    lan_proxy add "$lan" "$target"
    curl.exe --noproxy '*' -fsS --retry 4 --retry-connrefused --max-time 5 "http://$lan:8080/health" >/dev/null
fi
if [[ -n $helper ]]; then
    printf '%s\n' "$helper" | root tee "$runtime/helper" >/dev/null
    adapter_step prepare
fi
usbipd.exe bind --hardware-id "$id_usb"
root touch "$runtime/bound"
# The USB radio can disappear briefly while its Windows driver unloads.
# Only retry the requested hardware ID, never a new device on the same port.
deadline=$((SECONDS + 135))
ready=0
while (( SECONDS < deadline )); do
    state=$(device)
    [[ $state != *$'\n'* ]] || fail "Multiple adapters have the selected USB ID."
    if [[ $state == *Shared* ]]; then
        (cd /tmp && usbipd.exe attach --wsl --hardware-id "$id_usb") || true
        sleep 2
    elif [[ $state == *Attached* ]]; then
        if hciconfig hci0 2>/dev/null | grep -q 'UP RUNNING'; then
            # Recheck after the driver transition before starting pairing.
            sleep 10
            if hciconfig hci0 2>/dev/null | grep -q 'UP RUNNING'; then
                ready=1
                break
            fi
        fi
    fi
    sleep 1
done
(( ready )) || fail "USB/IP or Bluetooth initialization failed. Check journalctl -k."
adapter_step ready
"$python" deploy/wsl/connect.py "$lan" || { journalctl -u "$unit" -n 35 --no-pager; exit 1; }
trap - EXIT
echo "Run $0 stop to return the adapter to Windows."
