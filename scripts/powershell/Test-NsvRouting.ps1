<#
.SYNOPSIS
  Check NSv NICs (IP forwarding, IPs) and that a spoke VM routes 0.0.0.0/0 to the NSv LAN IP.

.EXAMPLE
  .\Test-NsvRouting.ps1 -ResourceGroup rg-hub-sonicwall -SpokeNicName nic-vm-app01 -SpokeResourceGroup rg-app
#>
param(
    [Parameter(Mandatory)] [string] $ResourceGroup,
    [string] $SpokeNicName,
    [string] $SpokeResourceGroup,
    [string] $NsvLanIp = '10.210.2.4'
)
'== NSv NICs =='
Get-AzNetworkInterface -ResourceGroupName $ResourceGroup | Where-Object Name -like 'nic-nsv-*' |
    Select-Object Name, EnableIPForwarding, @{n='PrivateIp';e={$_.IpConfigurations[0].PrivateIpAddress}} | Format-Table -AutoSize

if ($SpokeNicName) {
    $default = Get-AzEffectiveRouteTable -NetworkInterfaceName $SpokeNicName -ResourceGroupName $SpokeResourceGroup |
        Where-Object { $_.AddressPrefix -contains '0.0.0.0/0' -and $_.State -eq 'Active' }
    if ($default.NextHopIpAddress -contains $NsvLanIp) {
        Write-Host "OK: 0.0.0.0/0 -> $NsvLanIp on $SpokeNicName" -ForegroundColor Green
    } else {
        Write-Warning "Default route on $SpokeNicName is $($default.NextHopType) $($default.NextHopIpAddress -join ',')"
    }
}
