#!/usr/bin/env bash
# SonicWall NSv in Azure with Azure CLI.
#   ./deploy-nsv.sh images                      # discover current images
#   URN=<publisher:offer:sku:version> RG=rg-hub-sonicwall LOC=eastus ADMIN_CIDR=198.51.100.0/24 ./deploy-nsv.sh deploy
set -eo pipefail

case "$1" in
  images)
    az vm image list --publisher sonicwall --all --query "[].{publisher:publisher, offer:offer, sku:sku, version:version, urn:urn}" -o table
    ;;
  deploy)
    for v in URN RG LOC ADMIN_CIDR; do
      if [ -z "$(printenv $v)" ]; then echo "Set $v first"; exit 1; fi
    done
    read -rsp "NSv admin password: " PW; echo
    az vm image terms accept --urn "$URN" -o none

    az group create -n "$RG" -l "$LOC" -o none
    az network vnet create -g "$RG" -n vnet-hub-nsv --address-prefixes 10.210.0.0/16 \
      --subnet-name snet-wan --subnet-prefixes 10.210.1.0/24 -o none
    az network vnet subnet create -g "$RG" --vnet-name vnet-hub-nsv -n snet-lan --address-prefixes 10.210.2.0/24 -o none

    az network nsg create -g "$RG" -n nsg-nsv-wan -o none
    az network nsg rule create -g "$RG" --nsg-name nsg-nsv-wan -n allow-ipsec --priority 100 \
      --protocol Udp --destination-port-ranges 500 4500 --access Allow -o none
    az network nsg rule create -g "$RG" --nsg-name nsg-nsv-wan -n allow-admin --priority 110 \
      --protocol Tcp --destination-port-ranges 443 22 --source-address-prefixes "$ADMIN_CIDR" --access Allow -o none
    az network vnet subnet update -g "$RG" --vnet-name vnet-hub-nsv -n snet-wan --network-security-group nsg-nsv-wan -o none

    az network public-ip create -g "$RG" -n pip-nsv --sku Standard --allocation-method Static -o none
    az network nic create -g "$RG" -n nic-nsv-wan --vnet-name vnet-hub-nsv --subnet snet-wan \
      --private-ip-address 10.210.1.4 --public-ip-address pip-nsv --ip-forwarding true -o none
    az network nic create -g "$RG" -n nic-nsv-lan --vnet-name vnet-hub-nsv --subnet snet-lan \
      --private-ip-address 10.210.2.4 --ip-forwarding true -o none

    az vm create -g "$RG" -n vm-nsv-01 --image "$URN" --size Standard_D4s_v5 \
      --nics nic-nsv-wan nic-nsv-lan --admin-username nsvadmin --admin-password "$PW" \
      --authentication-type password -o none

    az network route-table create -g "$RG" -n rt-spokes-via-nsv --disable-bgp-route-propagation true -o none
    az network route-table route create -g "$RG" --route-table-name rt-spokes-via-nsv -n default-to-nsv \
      --address-prefix 0.0.0.0/0 --next-hop-type VirtualAppliance --next-hop-ip-address 10.210.2.4 -o none

    echo "NSv management: https://$(az network public-ip show -g "$RG" -n pip-nsv --query ipAddress -o tsv)"
    ;;
  *)
    echo "Usage: $0 images | deploy"; exit 1 ;;
esac
