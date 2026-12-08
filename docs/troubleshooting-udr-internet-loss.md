# Troubleshooting: default route to the NVA, ping works but internet stops

**Seen in a build:** after setting the spoke route table's `0.0.0.0/0` next hop to the NSv's internal (LAN) IP, VMs could still ping internal addresses (and the NSv), but **outbound internet stopped**.

That pattern means routing **to** the firewall works; something on the way **out** or **back** doesn't. Check in this order.

## 1. Effective routes on the VM NIC
~~~powershell
Get-AzEffectiveRouteTable -ResourceGroupName rg-spoke -NetworkInterfaceName vm01-nic | Format-Table AddressPrefix, NextHopType, NextHopIpAddress, Source
~~~
Expected: `0.0.0.0/0 → VirtualAppliance → <NSv LAN IP>` (Source *User*). If you see *Internet* still winning, the route table isn't attached to that subnet.

## 2. IP forwarding (both places)
- **Azure NIC:** NSv's LAN **and** WAN NICs → *IP configurations* → **IP forwarding: Enabled**. Without it Azure drops packets not addressed to the NIC itself.
- Re-check after any NIC re-creation.

## 3. NAT on the NSv
Traffic from spoke subnets to the internet must be **source-NATed to the WAN interface IP** (X1). SonicOS: **Policy → NAT rules**: Original source = spoke address objects, Translated source = X1 IP, Outbound interface = X1. Without it, return traffic goes to the VM's private IP via the internet, which can't work.

## 4. Access rules on the NSv
**Policy → Security policy / Access rules**: LAN → WAN allow for the spoke address objects (HTTP/HTTPS/DNS at least). Check the NSv's **packet monitor** for drops.

## 5. The NSv's own routes
- Default route on the NSv points to the **Azure gateway of the WAN subnet** (first usable IP, e.g. `10.0.0.1` for `10.0.0.0/24`), out X1.
- Routes **back to the spokes** via the LAN subnet's Azure gateway (first IP of the LAN subnet), out X0. Missing these makes replies leave the wrong interface.

## 6. Route table on the NSv subnets
The NSv's **WAN subnet must not** have a `0.0.0.0/0 → VirtualAppliance` route pointing at itself (loop). Keep the default (Internet) there. The LAN subnet usually needs no UDR.

## 7. Public IP and NSG on the WAN NIC
- WAN NIC has a **Standard public IP** (or the NSv sits behind a load balancer with outbound rules).
- NSG on the WAN NIC/subnet allows **outbound** to Internet (default allows) and doesn't block return traffic (stateful, fine unless overridden).

## 8. DNS vs raw IP
Test `Test-NetConnection 1.1.1.1 -Port 443` **and** `Resolve-DnsName www.microsoft.com`. If raw IP works but names fail, it's DNS (VM DNS servers reachable through the NVA? rule for UDP/TCP 53?), not routing.

## 9. Asymmetry with VPN / peering
- Peered hub/spoke: on the peering, *Allow forwarded traffic* = On (spoke → hub direction).
- If on-prem routes come via a VPN gateway in the hub, the **GatewaySubnet** route table needs routes for spoke prefixes → NSv, and spokes need on-prem prefixes → NSv, so both directions pass the firewall.

## Quick test from a spoke VM
~~~powershell
Test-NetConnection 1.1.1.1 -Port 443
Invoke-RestMethod https://ifconfig.me      # should return the NSv public IP
tracert -d 1.1.1.1                          # first hop = NSv LAN IP
~~~
Also run [`scripts/powershell/Test-NsvRouting.ps1`](../scripts/powershell/Test-NsvRouting.ps1).

## Fix that applied most often
Missing **outbound NAT on X1** or **IP forwarding off on the Azure NIC**. Check those two first.
