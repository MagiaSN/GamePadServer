# Switch Bluetooth on WSL 2

[中文](../../docs/i18n/zh/WSL.md)

This experimental launcher runs the Linux Bluetooth backend in WSL 2. It transfers one USB Bluetooth Classic adapter to Linux for the session. Windows devices paired with that adapter will disconnect until you return it.

## Prerequisites

- Enable systemd and Windows interoperability in WSL. Install usbipd-win on Windows and make `usbipd.exe` available on the WSL command search path.
- Use a WSL kernel with USB/IP and Bluetooth USB support. Install firmware appropriate for your adapter. The launcher uses the system drivers by default.
- Install BlueZ with `hciconfig`, Python 3, the D-Bus and GObject bindings, curl and iproute2. Follow the [project installation instructions](../../README.md#installation) to create a virtual environment with system packages. The launcher manages BlueZ for the session, so skip the permanent host setup.
- Start WSL from an elevated Windows terminal. Run the commands below as your regular Linux user in the project root.

## Select an adapter

Run `usbipd.exe list` and identify the Bluetooth adapter. Choose an unshared device whose vendor and product ID pair is unique. The backend expects the first Linux Bluetooth adapter, so disconnect other WSL Bluetooth adapters before starting.

```bash
read -rp 'Bluetooth USB ID (VID:PID): ' GAMEPAD_USB_ID
export GAMEPAD_USB_ID
```

## Connect and stop

For first pairing, open **Controllers → Change Grip/Order** on the Switch. For a paired console, keep it awake on the HOME screen.

```bash
bash deploy/wsl/switch.sh
```

The launcher starts a loopback-only server, temporarily configures BlueZ, attaches the selected adapter and requests a controller. It checks the handshake, sends neutral input and verifies the connection again after ten seconds. Open the printed controller link to reuse that controller. Keep the WSL session running.

Use `bash deploy/wsl/switch.sh status` to inspect the session. Run the following command before closing WSL to stop the server, return the adapter and restore the BlueZ service configuration.

```bash
bash deploy/wsl/switch.sh stop
```

## Optional LAN access

With WSL NAT, use the following command **instead of** the default start command. Enter the private IPv4 address of the Windows LAN interface. Any device that can reach the service can control the Switch without authentication. Use this mode only on a trusted network.

```bash
read -rp 'Windows LAN IPv4 address: ' LAN_ADDRESS
bash deploy/wsl/switch.sh lan "$LAN_ADDRESS"
```

This mode listens on all WSL IPv4 interfaces. It forwards the Windows LAN port to WSL and adds a temporary firewall rule scoped to the selected interface and subnet. The stop command removes both. After an unexpected shutdown, check `netsh interface portproxy show v4tov4` in an elevated Windows terminal for stale forwarding entries.

## Optional settings

Set these environment variables before launch. To reuse settings privately, store literal `KEY=value` lines in the GamePadServer user configuration file named `wsl.conf` under the `gamepadserver` directory of the XDG configuration home. Environment variables take precedence. Selecting a different USB ID skips the saved helper unless you explicitly set a helper in the environment. The launcher does not evaluate shell expressions in the file.

| Variable | Purpose |
| --- | --- |
| `GAMEPAD_USB_ID` | Required USB vendor and product ID pair. |
| `GAMEPAD_PYTHON` | Interpreter override. By default the launcher uses the active virtual environment or the project's virtual environment. |
| `GAMEPAD_ADAPTER_HELPER` | Optional absolute path to a trusted executable for host-specific adapter setup. It runs as the launching user with the phase and USB ID as arguments. |

The optional helper receives `prepare` before USB sharing, `ready` once the adapter is online and `release` during cleanup. Make cleanup safe to repeat after partial setup. Keep hardware-specific drivers, firmware and helper scripts outside the repository.

## Troubleshooting

Check `usbipd.exe list` for the USB state, `hciconfig -a` for the adapter state and `journalctl -k -b` for driver or firmware errors. Use `journalctl -u gamepadserver-bt -b` to inspect the controller handshake. If a reconnect falls back to pairing, open **Change Grip/Order** again.
