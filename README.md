# SonicWall NSv firewall in Azure

> **Use this when:** an SMB client already runs SonicWall on-prem (same management, Capture Security Center, licensing and VPN skills) and wants a SonicWall NSv as the security gateway for its Azure workloads.
> **Platforms:** SonicWall NSv (SonicOS 7.x) from Azure Marketplace (PAYG or BYOL), Azure VNets/UDRs, Terraform / Azure CLI / PowerShell  ·  **Effort:** 4–8 h  ·  **Risk:** Medium–High (traffic path change)

> [!NOTE]
> **In plain words:** Small businesses that already know SonicWall can run the same firewall as a virtual machine in Azure. This guide sets it up as the gatekeeper for the Azure servers and links it back to the office SonicWall, so the team manages everything the way it already does.
>
> **Who it helps:** SonicWall-based small and mid-size businesses moving servers to Azure.  
> **What you end up with:** A SonicWall NSv protecting the Azure servers, with a VPN back to the office.  
> **Real-world size:** 4–8 hours.

**At a glance**

```mermaid
flowchart LR
  NET["Internet"] --> PIP["Public IP"]
  PIP --> NSV["SonicWall NSv<br/>in Azure"]
  NSV --> SP["Workload subnets<br/>via UDRs"]
  NSV <-- "S2S VPN" --> OP["On-prem SonicWall"]
  NSV -.-> CSC["Capture Security<br/>Center"]
```

| What | Path |
|---|---|
| Terraform (VNet, NICs, NSv VM, routes) | [`terraform/`](terraform/) |
| Azure CLI (image discovery, terms, deploy, routes) | [`scripts/cli/deploy-nsv.sh`](scripts/cli/deploy-nsv.sh) |
| PowerShell checks | [`scripts/powershell/Test-NsvRouting.ps1`](scripts/powershell/Test-NsvRouting.ps1) |
| SonicOS configuration (zones, NAT, rules, VPN to on-prem) | [`docs/sonicos-config.md`](docs/sonicos-config.md) |
| Troubleshooting: default route to the NVA, ping works but internet stops | [`docs/troubleshooting-udr-internet-loss.md`](docs/troubleshooting-udr-internet-loss.md) |

---

## Contents
- [1. Overview & scope](#1-overview--scope)
- [2. Review / discovery](#2-review--discovery)
- [3. Planning](#3-planning)
- [4. Deployment / configuration](#4-deployment--configuration)
- [5. Validation & testing](#5-validation--testing)
- [6. Rollback](#6-rollback)
- [7. Common pitfalls (from SonicWall and Microsoft documentation)](#7-common-pitfalls-from-sonicwall-and-microsoft-documentation)
- [8. Lessons learned (apply on every build)](#8-lessons-learned-apply-on-every-build)
- [References](#references)

## 1. Overview & scope

~~~mermaid
flowchart LR
  INET((Internet)) <--> PIP["Public IP<br/>(on WAN NIC)"]
  subgraph HUB["Hub VNet 10.210.0.0/16"]
    PIP --- WAN["NSv WAN interface<br/>snet-wan 10.210.1.0/24<br/>10.210.1.4"]
    WAN --- NSV["SonicWall NSv"]
    NSV --- LAN["NSv LAN interface<br/>snet-lan 10.210.2.0/24<br/>10.210.2.4"]
  end
  SPOKE["Spoke VNets<br/>UDR 0.0.0.0/0 → 10.210.2.4"] --> LAN
  OP["On-prem SonicWall"] <-->|"IPsec VPN"| PIP
~~~

**In scope:** marketplace image and terms, hub network, two-NIC NSv VM with IP forwarding, public IP, UDRs for spokes, SonicOS zones/NAT/access rules, site-to-site VPN to the on-prem SonicWall, validation.
**Out of scope:** NSv HA designs (check the current SonicWall NSv Azure guide for supported HA options in your version), Capture Client, NSM deployment.

> **Interface mapping:** in Azure the NSv maps the VM's NICs to SonicOS interfaces in order. Confirm in the SonicWall NSv for Azure guide which NIC becomes WAN (X1) and which becomes LAN (X0) for your version, and build the NIC order to match. This guide assumes **NIC 1 = WAN, NIC 2 = LAN**.

---

## 2. Review / discovery
| Item | Why |
|---|---|
| NSv model/licence (PAYG vs BYOL, NSv 270/470/870…) | VM size, throughput and licence registration in MySonicWall |
| Services needed: Gateway AV, IPS, App Control, CFS, SSL VPN | Licence bundle, CPU sizing |
| On-prem SonicWall model/firmware | VPN compatibility (IKEv2, crypto) |
| Inbound services to publish | Public IPs and NAT policies |
| Spoke VNets and on-prem prefixes | Address objects, UDRs, VPN networks |

---

## 3. Planning

| Decision | Recommendation | Reason |
|---|---|---|
| NIC layout | 2 NICs: WAN (public IP) and LAN (spoke next hop) | Standard NSv Azure pattern |
| IP forwarding | **On for both NICs** | Azure drops forwarded traffic otherwise |
| Public IP | Standard, static, on the WAN NIC | Stable VPN peer and NAT address |
| Management | HTTPS on WAN restricted by NSG to admin IPs, or via the LAN from a jump host | Never open management to the internet |
| Spoke routing | Route table `0.0.0.0/0 → LAN IP` with gateway propagation off | All spoke egress and east-west via NSv |
| VPN to on-prem | Route-based tunnel interface, IKEv2, AES-256/SHA-256, DH 14 | Matches the on-prem SonicWall |

### Address plan (example)
| Item | Value |
|---|---|
| Hub VNet | 10.210.0.0/16 |
| snet-wan | 10.210.1.0/24 (NSv WAN 10.210.1.4) |
| snet-lan | 10.210.2.0/24 (NSv LAN 10.210.2.4) |
| Spokes | 10.211.0.0/16, 10.212.0.0/16 |
| On-prem | 10.10.0.0/16 |

---

## 4. Deployment / configuration
### Run it
**Option A – Azure CLI** with [`deploy-nsv.sh`](scripts/cli/deploy-nsv.sh) (Cloud Shell, bash). It finds the image, accepts the terms, builds the VNet, NICs (IP forwarding on), NSv VM and the spoke route table. Edit the variables at the top first:
```bash
bash scripts/cli/deploy-nsv.sh
```
**Option B – Terraform** in [`terraform/`](terraform/): copy [`terraform.tfvars.example`](terraform/terraform.tfvars.example) to `terraform.tfvars` (`subscription_id`, `location`, `vm_size`, `admin_username`, `admin_source_cidr`, `image_publisher`, `image_offer`…), keep the password out of the file:
```bash
export TF_VAR_admin_password='<strong password>'
cd terraform && terraform init && terraform plan -out nsv.tfplan && terraform apply nsv.tfplan
```
**Check** with [`Test-NsvRouting.ps1`](scripts/powershell/Test-NsvRouting.ps1) (IP forwarding, NIC IPs, spoke effective routes):
```powershell
Connect-AzAccount
.\scripts\powershell\Test-NsvRouting.ps1
```
Then do Phases 3–6 in SonicOS using [`docs/sonicos-config.md`](docs/sonicos-config.md). If spokes can ping but lose internet after the default route moves to the NSv, follow [`docs/troubleshooting-udr-internet-loss.md`](docs/troubleshooting-udr-internet-loss.md).

### Phase 1: Marketplace
1. Find the image: `az vm image list --publisher sonicwall --all -o table` (publisher and offer names change; use the output, not a remembered URN).
2. Accept terms: `az vm image terms accept --urn <publisher:offer:sku:version>`.

### Phase 2: Network and VM
3. Hub VNet with snet-wan and snet-lan; NSG on snet-wan allowing UDP 500/4500 (VPN), the published service ports, and HTTPS/SSH from admin IPs only.
4. Standard static public IP on the WAN NIC.
5. Two NICs with static IPs and **IP forwarding enabled**; NIC order WAN, LAN.
6. NSv VM from the marketplace image with the plan block, on a size the SonicWall guide supports for your model.

### Phase 3: First login and licensing
7. Browse to `https://<public IP>` (allowed from admin IPs), sign in with the admin credentials set at deployment.
8. Register the NSv in **MySonicWall** (BYOL serial or PAYG registration) and enable the security services.
9. Upgrade SonicOS to the target 7.x release.

### Phase 4: SonicOS baseline
10. Interfaces: WAN in the **WAN zone** (static 10.210.1.4/24, gateway 10.210.1.1); LAN in the **LAN zone** (static 10.210.2.4/24).
11. Address objects and groups for spokes and on-prem.
12. Static routes: spokes via LAN gateway 10.210.2.1.
13. NAT: outbound many-to-one for spokes to the WAN interface IP. Azure then maps it to the public IP.
14. Access rules: LAN→WAN (internet, with security services), LAN→LAN east-west per need, WAN→LAN only for published services.
See [`docs/sonicos-config.md`](docs/sonicos-config.md) for step-by-step paths.

### Phase 5: Azure routing
15. Route table `rt-spokes-via-nsv`: `0.0.0.0/0 → 10.210.2.4`, propagation off. Associate to **one** spoke subnet, test, then the rest.
16. Hub ↔ spoke peering with *Allow forwarded traffic* on both sides.

### Phase 6: Site-to-site VPN to on-prem
17. Tunnel-interface VPN on both SonicWalls (identical IKEv2 proposals); route policies for on-prem ↔ spokes over the tunnel; access rules VPN ↔ LAN.

---

## 5. Validation & testing
| # | Test | Expected |
|---|---|---|
| 1 | Spoke VM → internet | Works; **Monitor → Connections** shows the flow; source IP = NSv public IP |
| 2 | Effective routes on a spoke NIC | 0.0.0.0/0 → VirtualAppliance 10.210.2.4 |
| 3 | Spoke ↔ spoke | Only allowed flows pass |
| 4 | On-prem ↔ spoke over VPN | Works; VPN status shows both SAs |
| 5 | Published service | Reachable on the public IP; WAN→LAN rule hit counter increments |
| 6 | Security services | Test EICAR download is blocked by Gateway AV |

[`Test-NsvRouting.ps1`](scripts/powershell/Test-NsvRouting.ps1) checks IP forwarding, NIC IPs and spoke effective routes.

---

## 6. Rollback
Dissociate `rt-spokes-via-nsv` from spoke subnets. Traffic immediately returns to system routes (or the previous firewall). The NSv can then be stopped without workload impact.

---

## 7. Common pitfalls (from SonicWall and Microsoft documentation)
| # | Pitfall | Effect | Prevention |
|---|---|---|---|
| P1 | IP forwarding off on the NSv NICs | Traffic dropped | Enable on both NICs |
| P2 | NIC order doesn't match the expected X0/X1 mapping | WAN/LAN swapped, no connectivity | Confirm mapping in the NSv Azure guide; create NICs in that order |
| P3 | Management HTTPS open to the internet | Exposure | NSG restricts admin ports to admin IPs |
| P4 | Spoke route table with gateway propagation on | Traffic bypasses the NSv | Disable propagation |
| P5 | Marketplace terms not accepted | Deployment fails | Accept terms for the exact URN first |
| P6 | Single NSv without an HA plan | Outage if the VM fails | Document RTO; check supported HA options and keep config backups |
| P7 | Licence not registered before production | Security services inactive | Register in MySonicWall during Phase 3 |

## 8. Lessons learned (apply on every build)
1. Confirm the interface mapping before creating NICs; it's the most common NSv-in-Azure mistake.
2. Export the SonicOS settings after every change and keep them with the Terraform.
3. Move spoke subnets one at a time; route table dissociation is the instant rollback.

## Symptoms and error messages this guide helps with

If you searched for one of these, you're in the right place:

- **Deploy SonicWall NSv firewall in Azure from the Marketplace**: Step-by-step deployment.
- **SonicWall NSv in Azure: no traffic passes through the firewall**: IP forwarding and user-defined routes.
- **Map SonicWall X0/X1 interfaces to Azure subnets**: Interface and subnet design.
- **Site-to-site VPN from SonicWall NSv in Azure to on-prem**: VPN configuration.

## References
**SonicWall**
- [SonicOS 7 NSv Getting Started Guide for Azure: installing NSv](https://www.sonicwall.com/support/technical-documentation/docs/sonicosx-7-0-0-0-gsg_nsv_azure/Content/nsv-gsg-installing-on-azure.htm)
- [SonicOS 8 NSv Getting Started Guide for Azure](https://www.sonicwall.com/support/technical-documentation/docs/sonicos8-nsv_gsg_azure/Content/nsv-gsg-installing-on-azure.htm)
- [SonicWall NSv Azure templates (GitHub)](https://github.com/sonicwall/sonicwall-nsv-azure-templates)

**Microsoft Learn**
- [Deploy highly available NVAs](https://learn.microsoft.com/azure/architecture/networking/guide/network-virtual-appliance-high-availability)
- [Virtual network traffic routing (UDRs)](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview)
- [Diagnose a VM routing problem (effective routes)](https://learn.microsoft.com/azure/virtual-network/diagnose-network-routing-problem)
- [Network interfaces: enable IP forwarding](https://learn.microsoft.com/azure/virtual-network/virtual-network-network-interface)
- [Find Marketplace images](https://learn.microsoft.com/azure/virtual-machines/linux/cli-ps-findimage)
- [az vm image terms](https://learn.microsoft.com/cli/azure/vm/image/terms)
- [Network Watcher next hop](https://learn.microsoft.com/azure/network-watcher/next-hop-overview)
- [Virtual network peering](https://learn.microsoft.com/azure/virtual-network/virtual-network-peering-overview)

**Terraform (azurerm)**
- [azurerm_linux_virtual_machine](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/linux_virtual_machine)
- [azurerm_network_interface](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/network_interface)
- [azurerm_route_table](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/route_table)
