<# 
.SYNOPSIS
    Deletes managed images that no VM and no VM scale set of the subscription uses.

.DESCRIPTION
    This script deletes the managed images in a resource group, or in the whole subscription with -AllImages,
    that no VM and no scale set of the current subscription refers to. It lists the images and asks for
    confirmation unless -Force is set. If the VMs or scale sets cannot be read, nothing is deleted.

    The script cannot see everything. Before you confirm, make sure that
    - your account can read all VMs and scale sets of the subscription. Azure leaves out the others without an error.
    - no other subscription, pipeline or template uses the images.
    - no scale set still has instances with an older image than its current model.
    An image that was only built for later use counts as unused, too.

    Uses Get-AzImage, Get-AzVM, Get-AzVmss, Remove-AzImage.

.PARAMETER DryRun
    Only shows which images would be deleted.

.PARAMETER ResourceGroup
    The resource group whose unused images are deleted. Exact name without wildcards.

.PARAMETER AllImages
    Deletes the unused images in all resource groups of the current subscription.

.PARAMETER Force
    Skip the confirmation prompt. Required for unattended runs.

.EXAMPLE
    .\Remove-UnusedImages.ps1 -ResourceGroup "myResourceGroup" -DryRun

.EXAMPLE
    .\Remove-UnusedImages.ps1 -ResourceGroup "myResourceGroup"

.LINK
    https://github.com/xoap-io/scripted-actions

.COMPONENT
    Azure PowerShell

#>

[CmdletBinding()]
param (
    [switch]$DryRun,
    [string]$ResourceGroup,
    [switch]$AllImages,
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
    # An empty variable must never select the whole subscription, and Get-AzImage reads wildcards
    $hasGroup = $PSBoundParameters.ContainsKey('ResourceGroup')
    if ($hasGroup -and ([string]::IsNullOrWhiteSpace($ResourceGroup) -or $ResourceGroup -match '[*?\[\]]')) {
        throw "ResourceGroup must be the exact name of one resource group."
    }
    if ($hasGroup -and $AllImages) { throw "Use either -ResourceGroup or -AllImages." }
    if (-not ($hasGroup -or $AllImages -or $DryRun)) {
        throw "Specify -ResourceGroup, or -AllImages for all resource groups of the subscription."
    }

    $subscription = (Get-AzContext).Subscription
    Write-Host "Subscription: $($subscription.Name) ($($subscription.Id))"

    # An error here stops the script, so that no image counts as unused by mistake
    $usedIds = @(Get-AzVM | ForEach-Object { $_.StorageProfile.ImageReference.Id }) +
        @(Get-AzVmss | ForEach-Object { $_.VirtualMachineProfile.StorageProfile.ImageReference.Id })

    if ($hasGroup) { $images = @(Get-AzImage -ResourceGroupName $ResourceGroup) } else { $images = @(Get-AzImage) }
    $unused = @()
    foreach ($image in $images) {
        if (-not $image.Id) { throw "Azure returned an image without an ID." }
        if ($usedIds -contains $image.Id) {
            Write-Host "Image $($image.Name) is in use."
        } else {
            $unused += $image
        }
    }
    if ($unused.Count -eq 0) {
        Write-Host "No unused images found."
        exit 0
    }

    Write-Host "$($unused.Count) image(s) not used by a VM or scale set of this subscription:"
    $unused | ForEach-Object { Write-Host "   - $($_.Name) (resource group: $($_.ResourceGroupName))" }
    if ($DryRun) {
        Write-Host "Dry Run: nothing was deleted."
        exit 0
    }
    if (-not $Force) {
        Assert-CanPrompt
        $confirmation = Read-Host "Type 'YES' to delete these images"
        if ($confirmation -ne 'YES') {
            Write-Host "Operation cancelled by user."
            exit 0
        }
    }

    $failedImages = @()
    foreach ($image in $unused) {
        try {
            Write-Host "Deleting image: $($image.Name)"
            $null = Remove-AzImage -ResourceGroupName $image.ResourceGroupName -Name $image.Name -Force
        } catch {
            $failedImages += $image.Name
            Write-Warning "Could not delete image $($image.Name): $($_.Exception.Message)"
        }
    }
    if ($failedImages.Count -gt 0) { throw "Not deleted: $($failedImages -join ', ')." }

    Write-Host "Image cleanup completed."
} catch {
    Write-Host "Script failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
