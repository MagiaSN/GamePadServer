param(
    [ValidateSet("check", "add", "remove")][string]$action,
    [ipaddress]$address,
    [ipaddress]$target
)

$ErrorActionPreference = "Stop"
$name = "GamePadServer-WSL-8080"
$path = "HKLM:\SYSTEM\CurrentControlSet\Services\PortProxy\v4tov4\tcp"
$proxy = (Get-ItemProperty $path -ErrorAction SilentlyContinue)."$address/8080"
$rule = Get-NetFirewallRule -PolicyStore ActiveStore -Name $name -ErrorAction SilentlyContinue
if ($action -eq "remove") {
    if ($proxy -eq "$target/8080") {
        netsh.exe interface portproxy delete v4tov4 listenaddress=$address listenport=8080
        if ($LASTEXITCODE) {throw "Cannot remove port proxy"}
    }
    if ($rule) {Remove-NetFirewallRule -PolicyStore ActiveStore -Name $name}
    exit 0
}
if ($proxy -or $rule) {throw "Existing Windows port proxy or firewall rule"}
$nic = Get-NetIPAddress -AddressFamily IPv4 -IPAddress $address
if ($nic.Count -gt 1 -or $nic.PrefixLength -lt 8) {throw "Invalid LAN interface"}
if ($action -eq "check") {exit 0}
$prefix = $nic.PrefixLength
$bytes = $address.GetAddressBytes()
for ($i = 0; $i -lt 4; $i++) {
    $bits = [Math]::Min(8, [Math]::Max(0, [int]$prefix - 8*$i))
    $bytes[$i] = $bytes[$i] -band (255 -shl (8-$bits))
}
$subnet = ($bytes -join ".") + "/$prefix"
netsh.exe interface portproxy add v4tov4 listenaddress=$address listenport=8080 connectaddress=$target connectport=8080
if ($LASTEXITCODE) {throw "Cannot add port proxy"}
$ruleOptions = @{
    PolicyStore = "ActiveStore"
    Name = $name
    DisplayName = "GamePadServer WSL LAN (TCP 8080)"
    Direction = "Inbound"
    Action = "Allow"
    Protocol = "TCP"
    LocalAddress = $address.ToString()
    LocalPort = 8080
    RemoteAddress = $subnet
    InterfaceAlias = $nic.InterfaceAlias
    Profile = "Any"
}
New-NetFirewallRule @ruleOptions | Out-Null
