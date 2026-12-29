<#
.SYNOPSIS
    Set an S3 lifecycle policy on an existing bucket using the AWS CLI.

.DESCRIPTION
    Configures an Amazon S3 lifecycle policy that transitions objects through
    Standard-IA and Glacier storage classes before expiring them. Uses the
    AWS CLI command: aws s3api put-bucket-lifecycle-configuration.
    The rule applies to the object keys that begin with Prefix, or to all objects with AllObjects.

    Amazon S3 deletes these objects after ExpirationDays, so the script shows the change and asks
    first. The other lifecycle rules of the bucket stay. The script replaces only the rule that it
    created in an earlier run (XOAP-LifecycleRule-<date>), also if that rule has another prefix.
    The script needs the permission s3:GetLifecycleConfiguration to read the existing rules. If the
    bucket has other rules, it needs a current version of the AWS CLI, because an older one does not
    return all settings. In that case, the script stops and changes nothing.

.PARAMETER Region
    The AWS region where the bucket resides.

.PARAMETER BucketName
    The name of the S3 bucket to apply the lifecycle policy to.

.PARAMETER TransitionToIaDays
    Number of days after creation to transition objects to Standard-IA (30-365). Default is 30.

.PARAMETER TransitionToGlacierDays
    Number of days after creation to transition objects to Glacier (60-730). Default is 90.

.PARAMETER ExpirationDays
    Number of days after creation to permanently delete objects (90-3650). Default is 365.

.PARAMETER Prefix
    Apply the lifecycle rule only to objects whose key begins with this prefix. Required unless
    AllObjects is set. Only ASCII characters.

.PARAMETER AllObjects
    Apply the lifecycle rule to all objects in the bucket. Amazon S3 then deletes every object after
    ExpirationDays.

.PARAMETER Force
    Skip the question before the change. Required for unattended runs.

.EXAMPLE
    .\aws-cli-set-s3-lifecycle-policy.ps1 -Region "us-east-1" -BucketName "my-archive-bucket" -AllObjects

.EXAMPLE
    .\aws-cli-set-s3-lifecycle-policy.ps1 -Region "eu-west-1" -BucketName "my-logs-bucket" -Prefix "logs/" -TransitionToIaDays 60 -TransitionToGlacierDays 180 -ExpirationDays 730

.NOTES
    This PowerShell script was developed and optimized for the usage with the XOAP Scripted Actions module.
    The use of the scripts does not require XOAP, but it will make your life easier.
    You are allowed to pull the script from the repository and use it with XOAP or other solutions.
    The terms of use for the XOAP platform do not apply to this script. In particular, RIS AG assumes no
    liability for the function, the use and the consequences of the use of this freely available script.
    PowerShell is a product of Microsoft Corporation. XOAP is a product of RIS AG. © RIS AG

    Author: XOAP.IO
    Requires: AWS CLI v2 (https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html)

.LINK
    https://docs.aws.amazon.com/cli/latest/reference/s3api/put-bucket-lifecycle-configuration.html

.COMPONENT
    AWS CLI S3
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, HelpMessage = "The AWS region where the bucket resides.")]
    [ValidatePattern('^[a-z]{2}-[a-z]+-\d$')]
    [string]$Region,

    [Parameter(Mandatory = $true, HelpMessage = "The name of the S3 bucket.")]
    [ValidateNotNullOrEmpty()]
    [string]$BucketName,

    [Parameter(Mandatory = $false, HelpMessage = "Days before transitioning to Standard-IA (30-365). Default is 30.")]
    [ValidateRange(30, 365)]
    [int]$TransitionToIaDays = 30,

    [Parameter(Mandatory = $false, HelpMessage = "Days before transitioning to Glacier (60-730). Default is 90.")]
    [ValidateRange(60, 730)]
    [int]$TransitionToGlacierDays = 90,

    [Parameter(Mandatory = $false, HelpMessage = "Days before expiring (deleting) objects (90-3650). Default is 365.")]
    [ValidateRange(90, 3650)]
    [int]$ExpirationDays = 365,

    [Parameter(Mandatory = $false, HelpMessage = "Apply lifecycle rule only to objects with this key prefix.")]
    [string]$Prefix,

    [Parameter(Mandatory = $false, HelpMessage = "Apply the lifecycle rule to all objects in the bucket.")]
    [switch]$AllObjects,

    [Parameter(Mandatory = $false, HelpMessage = "Skip the question before the change.")]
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

# Returns the lifecycle configuration of the bucket as JSON text, or nothing if it has none
function Get-LifecycleJson {
    # Windows PowerShell 5.1 would stop on the error output before the reason is known
    $ErrorActionPreference = 'Continue'
    $output = @(aws s3api get-bucket-lifecycle-configuration --region $Region --bucket $BucketName --output json 2>&1)
    $exitCode = $LASTEXITCODE
    $errorText = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join ' '
    $json = @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"

    if ($exitCode -ne 0) {
        # Only this answer means that the bucket has no rules
        if ($errorText -cmatch 'NoSuchLifecycleConfiguration') { return }
        throw "Could not read the existing lifecycle rules, so nothing was changed: $errorText"
    }
    if ([string]::IsNullOrWhiteSpace($json)) {
        throw "The AWS CLI returned no lifecycle rules and no error, so nothing was changed."
    }
    $json
}

# Check for AWS CLI
if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    Write-Host "❌ AWS CLI is not installed or not in PATH." -ForegroundColor Red
    exit 127
}

# An empty prefix would delete all objects in the bucket after the expiration
if ([string]::IsNullOrWhiteSpace($Prefix) -ne $AllObjects.IsPresent) {
    Write-Host "[ERROR] Specify either -Prefix with a value or -AllObjects." -ForegroundColor Red
    exit 1
}
if ($Prefix -match '[^\x00-\x7F]') {
    Write-Host "[ERROR] -Prefix can contain only ASCII characters, because a later run could not read the rule back safely." -ForegroundColor Red
    exit 1
}

# Validate day ordering
if ($TransitionToGlacierDays -le $TransitionToIaDays) {
    Write-Host "❌ TransitionToGlacierDays ($TransitionToGlacierDays) must be greater than TransitionToIaDays ($TransitionToIaDays)." -ForegroundColor Red
    exit 1
}
if ($ExpirationDays -le $TransitionToGlacierDays) {
    Write-Host "❌ ExpirationDays ($ExpirationDays) must be greater than TransitionToGlacierDays ($TransitionToGlacierDays)." -ForegroundColor Red
    exit 1
}

try {
    Write-Host "🚀 Starting S3 Lifecycle Policy Configuration" -ForegroundColor Green
    Write-Host "🔍 Validating AWS CLI configuration..." -ForegroundColor Cyan
    aws sts get-caller-identity --region $Region --output json 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "AWS CLI authentication failed. Run 'aws configure'." }
    Write-Host "✅ AWS CLI authenticated." -ForegroundColor Green

    Write-Host "🔍 Verifying bucket '$BucketName' exists..." -ForegroundColor Cyan
    aws s3api head-bucket --bucket $BucketName --region $Region 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Bucket '$BucketName' does not exist or is not accessible." }
    Write-Host "✅ Bucket verified." -ForegroundColor Green

    # Read the existing rules, because the new configuration replaces all of them
    $ruleId = 'XOAP-LifecycleRule'
    # PowerShell 7 would change the format of dates, so hide them from ConvertFrom-Json
    $dateMark = 'XOAP-KEEP-DATE:'
    $keptRules = @()
    $ownRules = @()
    $sizeArgs = @()
    $existingJson = Get-LifecycleJson
    if ($existingJson) {
        if ($existingJson -match '[^\x00-\x7F]') {
            throw "The existing lifecycle rules contain characters that this script cannot keep safely. Nothing was changed."
        }
        $existing = $existingJson -replace '(?<!\\)"(?=\d{4}-\d{2}-\d{2}T)', "`"$dateMark" | ConvertFrom-Json
        $unknown = @($existing.PSObject.Properties.Name | Where-Object { $_ -notin 'Rules', 'TransitionDefaultMinimumObjectSize' })
        if ($unknown.Count -gt 0 -or @($existing.Rules).Count -eq 0 -or $null -eq $existing.Rules) {
            throw "The answer of the AWS CLI has an unknown format ($($unknown -join ', ')). Nothing was changed."
        }

        foreach ($rule in $existing.Rules) {
            if ($rule.ID -cmatch "^$ruleId(-\d{8})?$") { $ownRules += $rule } else { $keptRules += $rule }
        }

        # This setting applies to all rules and would go back to its default
        if ($existing.TransitionDefaultMinimumObjectSize) {
            $sizeArgs = @('--transition-default-minimum-object-size', $existing.TransitionDefaultMinimumObjectSize)
        }
        elseif ($keptRules.Count -gt 0) {
            # An older AWS CLI also leaves out filters that it does not know, so a kept rule could apply to more objects
            throw "The AWS CLI does not report TransitionDefaultMinimumObjectSize, so it may not report all settings of the existing rules. Nothing was changed. Update the AWS CLI and try again."
        }
    }

    # Build lifecycle configuration JSON
    $newRule = [ordered]@{
        ID     = "$ruleId-$(Get-Date -Format 'yyyyMMdd')"
        Status = 'Enabled'
        Filter = @{ Prefix = if ($AllObjects) { '' } else { $Prefix } }
        Transitions = @(
            @{ Days = $TransitionToIaDays;     StorageClass = 'STANDARD_IA' }
            @{ Days = $TransitionToGlacierDays; StorageClass = 'GLACIER' }
        )
        Expiration = @{ Days = $ExpirationDays }
    }
    $lifecycleJson = @{ Rules = @($keptRules) + @($newRule) } | ConvertTo-Json -Depth 20 -Compress
    $lifecycleJson = $lifecycleJson.Replace($dateMark, '')

    # Show the change
    Write-Host "`nChange of bucket '$BucketName':" -ForegroundColor Blue
    foreach ($rule in $keptRules) { Write-Host "  Keep:    $(($rule | ConvertTo-Json -Depth 20 -Compress).Replace($dateMark, ''))" -ForegroundColor Cyan }
    foreach ($rule in $ownRules) { Write-Host "  Replace: $(($rule | ConvertTo-Json -Depth 20 -Compress).Replace($dateMark, ''))" -ForegroundColor Yellow }
    Write-Host "  New:     $($newRule | ConvertTo-Json -Depth 20 -Compress)" -ForegroundColor Yellow
    $target = if ($AllObjects) { 'ALL objects in the bucket' } else { "all objects whose key begins with '$Prefix'" }
    Write-Host "[WARNING] Amazon S3 deletes $target $ExpirationDays days after their creation. This includes existing objects that are older." -ForegroundColor Yellow

    if (-not $Force) {
        Assert-CanPrompt
        $confirmation = Read-Host "Type 'YES' to confirm"
        if ($confirmation -ne 'YES') {
            Write-Host "Operation cancelled by user." -ForegroundColor Yellow
            exit 0
        }
    }

    # No emoji here and before the summary: Windows PowerShell 5.1 read the code between them as text,
    # so it reported success without calling the AWS CLI
    Write-Host "Applying lifecycle policy to bucket '$BucketName'..." -ForegroundColor Cyan
    $result = aws s3api put-bucket-lifecycle-configuration `
        --region $Region `
        --bucket $BucketName `
        --lifecycle-configuration $lifecycleJson @sizeArgs 2>&1

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to set lifecycle policy: $result"
    }

    Write-Host "✅ Lifecycle policy applied successfully." -ForegroundColor Green

    Write-Host "`nSummary:" -ForegroundColor Blue
    Write-Host "  Bucket:             $BucketName" -ForegroundColor Cyan
    Write-Host "  Prefix filter:      $(if ($AllObjects) { '(all objects)' } else { $Prefix })" -ForegroundColor Cyan
    Write-Host "  → Standard-IA:      after $TransitionToIaDays days" -ForegroundColor Cyan
    Write-Host "  → Glacier:          after $TransitionToGlacierDays days" -ForegroundColor Cyan
    Write-Host "  → Expire/Delete:    after $ExpirationDays days" -ForegroundColor Cyan
}
catch {
    Write-Host "`n❌ Script failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Write-Host "`n🏁 Script execution completed" -ForegroundColor Green
}
