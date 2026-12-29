<#
.SYNOPSIS
    Deletes the Azure VMs in a resource group, optionally filtered by name, and their associated resources.

.DESCRIPTION
    This script deletes all Azure VMs in a resource group, or those that match a name filter, whatever their
    power state, including their NICs, disks, and snapshots that carry the tag 'sourceVM' with the name of the VM.
    Public IPs and network security groups (NSGs) are kept, and the script names them.
    It lists the VMs and asks for confirmation unless -Force is set.

    Uses Remove-AzVM, Remove-AzNetworkInterface, Remove-AzDisk, Remove-AzSnapshot.

.PARAMETER ResourceGroup
    The name of the Azure Resource Group. Exact name without wildcards. Without NameFilter, all VMs of
    the group are deleted.

.PARAMETER NameFilter
    Wildcard filter for VM names (e.g., 'web*'). It needs at least one letter or digit outside of
    [...]. Empty values, * and [a-z]* are refused.

.PARAMETER Force
    Skip the confirmation prompt. Required for unattended runs.

.EXAMPLE
    .\az-ps-delete-running-vms.ps1 -ResourceGroup "myResourceGroup" -NameFilter "web*"

.EXAMPLE
    .\az-ps-delete-running-vms.ps1 -ResourceGroup "myResourceGroup"

.NOTES
    This PowerShell script was developed and optimized for the usage with the XOAP Scripted Actions module.
    The use of the scripts does not require XOAP, but it will make your life easier.
    You are allowed to pull the script from the repository and use it with XOAP or other solutions.
    The terms of use for the XOAP platform do not apply to this script. In particular, RIS AG assumes no
    liability for the function, the use and the consequences of the use of this freely available script.
    PowerShell is a product of Microsoft Corporation. XOAP is a product of RIS AG. © RIS AG

    Author: XOAP.IO
    Requires: Az PowerShell module (Install-Module Az)

.LINK
    https://learn.microsoft.com/en-us/powershell/module/az.compute/remove-azvm

.COMPONENT
    Azure PowerShell Compute
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, HelpMessage = "The name of the Azure Resource Group.")]
    [string]$ResourceGroup,

    [Parameter(Mandatory = $false, HelpMessage = "Optional wildcard filter for VM names (e.g., 'web*').")]
    [string]$NameFilter = '*',

    [Parameter(Mandatory = $false, HelpMessage = "Skip the confirmation prompt.")]
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

# Stops the script when nobody can answer a question, for example in a scheduled job
function Assert-CanPrompt {
    param([string]$Instead = 'Use -Force to run the script without questions.')
    # The ISE has no console, but can ask. A remote session does not count, because Enter-PSSession
    # and Invoke-Command look the same to a script.
    $isIse = $Host.Name -eq 'Windows PowerShell ISE Host'
    $canAsk = [Environment]::UserInteractive -and $Host.Name -ne 'ServerRemoteHost' -and ($isIse -or -not [Console]::IsInputRedirected)
    if ($Host.Name -eq 'ConsoleHost' -and ([Environment]::GetCommandLineArgs() -match '^[-/]+noni')) { $canAsk = $false }
    if (-not $canAsk) { throw "Nobody can answer a question in this session. $Instead" }
}

try {
    $deletedVMs = @()
    $failedVMs = @()

    # Get-AzVM reads wildcards in the name of the resource group
    if ([string]::IsNullOrWhiteSpace($ResourceGroup) -or $ResourceGroup -match '[*?\[\]]') {
        throw "ResourceGroup must be the exact name of one resource group."
    }
    # An empty variable must never select the whole group
    if ($PSBoundParameters.ContainsKey('NameFilter')) {
        # Without escaped characters and [...] groups, a letter or digit must be left. Invisible characters
        # do not count, because PowerShell 7 ignores them.
        $literal = $NameFilter -replace '`.' -replace '\[.[^\]]*\]' -replace '[^\p{L}\p{N}]'
        if ([string]::Compare($literal, '', [StringComparison]::InvariantCulture) -eq 0) {
            throw "-NameFilter '$NameFilter' can select every VM, because it contains no letter or digit outside of [...]. To delete all VMs of the resource group, leave it out."
        }
    }

    $vms = @(Get-AzVM -ResourceGroupName $ResourceGroup | Where-Object { $_ -and $_.Name -like $NameFilter })
    if ($vms.Count -eq 0) {
        Write-Host "No VMs found in resource group '$ResourceGroup' for the filter '$NameFilter'." -ForegroundColor Yellow
        exit 0
    }

    # Show what will be deleted
    $subscription = (Get-AzContext).Subscription
    Write-Host "Subscription: $($subscription.Name) ($($subscription.Id))" -ForegroundColor Cyan
    Write-Host "[WARNING] $($vms.Count) VM(s) in resource group '$ResourceGroup' will be deleted:" -ForegroundColor Yellow
    $vms | ForEach-Object { Write-Host "   - $($_.Name)" -ForegroundColor White }
    Write-Host "   Also deleted: OS disks, data disks and network interfaces of these VMs, and snapshots with" -ForegroundColor Yellow
    Write-Host "   the tag 'sourceVM' set to the name of one of these VMs. Public IPs and NSGs are kept." -ForegroundColor Yellow
    if (-not $Force) {
        Assert-CanPrompt
        $confirmation = Read-Host "Type 'YES' to confirm"
        if ($confirmation -ne 'YES') {
            Write-Host "Operation cancelled by user." -ForegroundColor Yellow
            exit 0
        }
    }

    foreach ($vm in $vms) {
        $vmName = $vm.Name
        $rgName = $vm.ResourceGroupName
        Write-Host "Processing VM: $vmName in RG: $rgName" -ForegroundColor Cyan
        try {
            $nicIds = $vm.NetworkProfile.NetworkInterfaces.Id
            $nics = $nicIds | ForEach-Object { Get-AzNetworkInterface -ResourceId $_ }
            # Disks and NICs can be in another resource group than the VM. The group is the fifth part of the ID.
            $osDisk = $vm.StorageProfile.OsDisk | ForEach-Object { Get-AzDisk -ResourceGroupName $_.ManagedDisk.Id.Split('/')[4] -DiskName $_.Name }
            $dataDisks = $vm.StorageProfile.DataDisks | Where-Object { $_ } | ForEach-Object { Get-AzDisk -ResourceGroupName $_.ManagedDisk.Id.Split('/')[4] -DiskName $_.Name }
            Write-Host "Deleting VM: $vmName" -ForegroundColor Yellow
            Remove-AzVM -Name $vmName -ResourceGroupName $rgName -Force
            foreach ($nic in $nics) {
                Write-Host "Deleting NIC: $($nic.Name)" -ForegroundColor Yellow
                Remove-AzNetworkInterface -Name $nic.Name -ResourceGroupName $nic.ResourceGroupName -Force
                foreach ($keptId in @($nic.IpConfigurations.PublicIpAddress.Id; $nic.NetworkSecurityGroup.Id)) {
                    if ($keptId) { Write-Host "[INFO] Kept: $keptId" -ForegroundColor Yellow }
                }
            }
            Write-Host "Deleting OS Disk: $($osDisk.Name)" -ForegroundColor Yellow
            Remove-AzDisk -ResourceGroupName $osDisk.ResourceGroupName -DiskName $osDisk.Name -Force
            foreach ($disk in $dataDisks) {
                Write-Host "Deleting Data Disk: $($disk.Name)" -ForegroundColor Yellow
                Remove-AzDisk -ResourceGroupName $disk.ResourceGroupName -DiskName $disk.Name -Force
            }
            $snapshots = Get-AzSnapshot -ResourceGroupName $rgName | Where-Object { $_.Tags -and $_.Tags.ContainsKey("sourceVM") -and $($_.Tags["sourceVM"]) -eq $vmName }
            foreach ($snapshot in $snapshots) {
                Write-Host "Deleting Snapshot: $($snapshot.Name)" -ForegroundColor Yellow
                Remove-AzSnapshot -ResourceGroupName $rgName -SnapshotName $snapshot.Name -Force
            }
            $deletedVMs += $vmName
        }
        catch {
            $failedVMs += $vmName
            Write-Warning "Error processing $($vmName): $($_.Exception.Message)"
        }
    }

    Write-Host "`n✅ Deleted VMs:" -ForegroundColor Green
    $deletedVMs | ForEach-Object { Write-Host "- $_" -ForegroundColor Green }

    if ($failedVMs.Count -gt 0) {
        throw "Not completely deleted: $($failedVMs -join ', '). See the messages above."
    }
}
catch {
    Write-Host "`n❌ Script failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Write-Host "`n🏁 Script execution completed" -ForegroundColor Green
}
