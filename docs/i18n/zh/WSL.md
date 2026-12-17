# 在 WSL 2 中通过蓝牙连接 Switch

[English](../../../deploy/wsl/README.md)

这个实验性启动脚本在 WSL 2 中运行 Linux 蓝牙后端。会话期间，Linux 独占一块支持经典蓝牙的 USB 适配器。归还适配器前，Windows 上依赖它的蓝牙设备会断开连接。

## 准备环境

- 在 WSL 启用 systemd 和 Windows 互操作功能。在 Windows 安装 usbipd-win，确保 WSL 可以直接运行 `usbipd.exe`。
- WSL 内核需要支持 USB/IP 和 USB 蓝牙。安装与适配器匹配的固件。启动脚本默认使用系统驱动。
- 安装带 `hciconfig` 的 BlueZ、Python 3、D-Bus 和 GObject 的 Python 绑定、curl 和 iproute2。按照[项目安装说明](README.md#安装)创建能访问系统包的虚拟环境。脚本会临时配置 BlueZ，可跳过永久主机配置。
- 以管理员权限打开 Windows 终端并进入 WSL。以下命令均在项目根目录用普通 Linux 用户运行。

## 选择适配器

运行 `usbipd.exe list`，找到未共享的蓝牙适配器。其厂商和产品编号组合必须唯一。后端使用 Linux 的第一块蓝牙适配器，请先断开 WSL 中的其他蓝牙适配器。

```bash
read -rp 'Bluetooth USB ID (VID:PID): ' GAMEPAD_USB_ID
export GAMEPAD_USB_ID
```

## 连接和停止

首次配对时，在 Switch 上打开「手柄 → 更改握法／顺序」。已有配对记录时，让主机保持亮屏并停留在 HOME 菜单。

```bash
bash deploy/wsl/switch.sh
```

脚本启动仅供本机访问的服务，临时配置 BlueZ，接入指定适配器并请求创建手柄。握手完成后，脚本发送摇杆回中指令，十秒后再次确认连接。打开终端输出的链接即可复用已连接的手柄。使用期间请保持 WSL 会话开启。

使用 `bash deploy/wsl/switch.sh status` 查看状态。关闭 WSL 前运行以下命令，停止服务、归还适配器并恢复 BlueZ 服务配置。

```bash
bash deploy/wsl/switch.sh stop
```

## 可选的局域网访问

如果 WSL 使用 NAT，可改用以下命令启动，按提示输入 Windows 局域网网卡的私有 IPv4 地址。所有能访问服务的设备都可以直接控制 Switch，无需身份验证。请仅在可信网络中启用。

```bash
read -rp 'Windows LAN IPv4 address: ' LAN_ADDRESS
bash deploy/wsl/switch.sh lan "$LAN_ADDRESS"
```

此模式监听 WSL 的所有 IPv4 接口，将 Windows 局域网端口转发至 WSL，并添加限定网卡和子网的临时防火墙规则。停止时脚本会清理转发和规则。意外关机后，可在管理员 Windows 终端中使用 `netsh interface portproxy show v4tov4` 检查残留的转发。

## 可选配置

可在启动前设置环境变量，也可在 XDG 用户配置目录的 `gamepadserver` 子目录下创建私有配置文件 `wsl.conf`。每行采用 `KEY=value` 格式。环境变量优先，脚本不会执行文件里的 Shell 表达式。指定不同的 USB 编号时，脚本会跳过原设备的辅助程序，除非你在环境变量中明确指定辅助程序。

| 变量 | 用途 |
| --- | --- |
| `GAMEPAD_USB_ID` | 必填，指定 USB 厂商和产品编号组合。 |
| `GAMEPAD_PYTHON` | 指定 Python 解释器。默认使用已激活的虚拟环境或项目虚拟环境。 |
| `GAMEPAD_ADAPTER_HELPER` | 可选，指定可信的适配器辅助程序的绝对路径。脚本以启动用户的身份调用它，依次传入阶段名称和 USB 编号。 |

辅助程序可在共享前执行 `prepare`，在适配器就绪后执行 `ready`，在清理时执行 `release`。清理操作应允许重复执行，并能处理初始化中途失败的情况。请将设备专用的驱动、固件和辅助程序保存在仓库外。

## 排查问题

用 `usbipd.exe list` 检查 USB 共享状态，用 `hciconfig -a` 检查适配器状态，用 `journalctl -k -b` 查看驱动或固件错误。通过 `journalctl -u gamepadserver-bt -b` 查看手柄握手过程。如果重连失败后服务转入配对模式，请重新进入「更改握法／顺序」。
