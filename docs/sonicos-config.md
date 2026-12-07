# SonicOS 7.x configuration for NSv in Azure

## Interfaces (Network → System → Interfaces)
| Interface | Zone | Mode | IP | Gateway |
|---|---|---|---|---|
| WAN (first NIC) | WAN | Static | 10.210.1.4/24 | 10.210.1.1 |
| LAN (second NIC) | LAN | Static | 10.210.2.4/24 | none |

Management: enable HTTPS on WAN only if the NSG restricts it to admin IPs; otherwise manage from the LAN.

## Address objects (Object → Match Objects → Addresses)
- `Spoke-App` 10.211.0.0/16, `Spoke-Data` 10.212.0.0/16 → group `Azure-Spokes`
- `OnPrem-LAN` 10.10.0.0/16

## Routes (Network → System → Dynamic Routing → Route Policies)
| Source | Destination | Service | Interface | Gateway |
|---|---|---|---|---|
| Any | Azure-Spokes | Any | LAN | 10.210.2.1 |
| Any | OnPrem-LAN | Any | VPN tunnel interface | (tunnel) |

## NAT (Policy → Rules and Policies → NAT Rules)
| Name | Original source | Translated source | Outbound interface |
|---|---|---|---|
| Spokes-to-Internet | Azure-Spokes | WAN interface IP | WAN |
| Publish-Web (inbound) | Any → WAN IP:443 | translated destination 10.211.1.10:443 | |

## Access rules (Policy → Rules and Policies → Security Policy)
| From → To | Source | Destination | Service | Action | Security services |
|---|---|---|---|---|---|
| LAN → WAN | Azure-Spokes | Any | HTTP, HTTPS, DNS | Allow | GAV, IPS, App Control, CFS |
| LAN → LAN | Spoke-App | Spoke-Data | MS-SQL | Allow | IPS |
| WAN → LAN | Any | Web server | HTTPS | Allow | IPS, GAV |
| VPN → LAN / LAN → VPN | OnPrem-LAN / Azure-Spokes | Azure-Spokes / OnPrem-LAN | as required | Allow | IPS |

## Site-to-site VPN to on-prem SonicWall (Network → IPSec VPN → Rules and Settings)
- Policy type **Tunnel Interface**, IKEv2, Primary gateway = on-prem public IP, shared secret from the vault.
- Proposals (both sides identical): IKE DH 14 / AES-256 / SHA256 / 28800 s; IPsec ESP AES-256 / SHA256, PFS DH 14 / 27000 s.
- Add a VPN tunnel interface, then route policies for OnPrem-LAN ↔ Azure-Spokes via the tunnel.

## Backups
**Device → Settings → Firmware and Settings → Export Settings** after every change; store with the repo (outside git if it contains secrets).
