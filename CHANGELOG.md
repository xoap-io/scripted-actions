# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).
Releases follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Full release history is available at the
[GitHub Releases](https://github.com/xoap-io/scripted-actions/releases) page.

---

## [Unreleased]

### Please check

If you used earlier versions of these scripts:

- **Azure images:** check that the images of your VM scale sets still exist.
  `Remove-UnusedImages.ps1` did not check scale sets, and deleted their images,
  too. Without its image, a scale set cannot create new instances
- **Azure VMs:** look for disks and network interfaces that belong to no VM.
  `az-ps-delete-running-vms.ps1` left them behind when a VM had a public IP or
  another step failed, and still ended without an error. They can cost money
- **S3 lifecycle rules:** check every bucket for which
  `aws-cli-set-s3-lifecycle-policy.ps1` ran, with
  `aws s3api get-bucket-lifecycle-configuration --bucket <name>`. A rule
  `XOAP-LifecycleRule-<date>` with an empty prefix deletes all objects of the
  bucket after the given days. Other lifecycle rules that the bucket had before
  are missing and need to be created again. Make both corrections in the AWS
  console, or write all rules of the bucket back together:
  `put-bucket-lifecycle-configuration` replaces all existing rules
- **vSphere certificate check:** every script in `vsphere-cli/` that connects to
  a vCenter turned the certificate check of PowerCLI off permanently for the
  Windows user. This also applies to other PowerCLI scripts. To undo it, run once
  as the same user:
  `Set-PowerCLIConfiguration -InvalidCertificateAction Unset -Scope User -Confirm:$false`
- **DNS security policies:** check the diagnostic settings of every policy for
  which `az-ps-create-dns-security-policy.ps1` ran. Settings that existed before
  can be missing, and the log of the policy may not be stored anywhere. Run the
  new version of the script, and create your other settings again
- **Scheduled jobs with `az-ps-terminate-vms.ps1`:** jobs that select all VMs of
  a subscription need the new switch `-AllVMs`, see below

### Breaking changes

- `az-ps-delete-running-vms.ps1`: `-ResourceGroup` is required and takes one exact
  name. `-NameFilter` needs a letter or digit outside of `[...]`; leave it out to
  delete all VMs of the group. The script asks before it deletes, and needs the
  new switch `-Force` when nobody can answer, for example in a scheduled job. It
  keeps public IPs and network security groups, and ends with an error when a VM
  could not be deleted completely
- `Remove-UnusedImages.ps1` needs `-ResourceGroup` with one exact name, or the new
  switch `-AllImages` for the whole subscription. Only `-DryRun` works without
  them. The script asks before it deletes, and needs the new switch `-Force` when
  nobody can answer. The account must be able to read VMs and VM scale sets. It
  now refuses unknown parameters. Before, `-WhatIf` was ignored without a message
  and the images were deleted
- `aws-ps-workspaces-bulk-delete.ps1`: `-DirectoryId` needs `-UserNamePattern` or
  the new switch `-AllWorkSpaces`. The pattern needs a letter or digit outside of
  `[...]`, so an empty value, `*` and `[a-z]*` are refused
- `aws-cli-set-s3-lifecycle-policy.ps1`: `-Prefix` with a value or the new switch
  `-AllObjects` is required. The script asks before the change, and needs the new
  switch `-Force` when nobody can answer, for example in a scheduled job. It also
  needs the permission `s3:GetLifecycleConfiguration`
- The scripts in `vsphere-cli/` check the certificate of the vCenter. They do not
  connect when it is not valid, for example self-signed. Trust the certificate on
  the computer, or use the new switch `-SkipCertificateCheck` in a lab
- `az-ps-create-dns-security-policy.ps1` ends with an error when it cannot set up
  the diagnostic settings. Before, it only showed a warning
- `az-ps-terminate-vms.ps1` needs `-ResourceGroupName`, `-VMNamePattern` or the
  new switch `-AllVMs`, to stop and to delete VMs. The pattern needs a letter or
  digit outside of `[...]`, so an empty value, `*` and `[a-z]*` are refused, also
  together with a resource group

### Fixed

- `az-ps-delete-running-vms.ps1`: without parameters, or with an empty variable,
  the script deleted every VM of the subscription, also stopped ones, with disks,
  network interfaces and tagged snapshots, without a question. When a disk or
  network interface was in another resource group than its VM, the script could
  delete a different one with the same name
- `Remove-UnusedImages.ps1`: without parameters, or with an empty variable, the
  script deleted every managed image of the subscription that no VM used, without
  a question. When it could not read the VMs, it treated all images as unused. It
  also deleted images that VM scale sets use
- `aws-ps-workspaces-bulk-delete.ps1`: an empty `-UserNamePattern`, for example
  from an empty variable, selected every WorkSpace of the directory for deletion.
  The script lists them, and AWS Tools for PowerShell asks for each one, unless
  these questions are turned off
- `az-ps-terminate-vms.ps1`: without a resource group and a name pattern, or with
  an empty variable in the pattern, the script selected all running VMs of the
  subscription. With `-DeleteVMs -Force`, it deleted them without a question
- `aws-cli-set-s3-lifecycle-policy.ps1`: without `-Prefix`, the rule deleted all
  objects of the bucket after the given days. The script also removed all other
  lifecycle rules of the bucket. It now keeps them, and stops when it cannot read
  them completely or when they contain characters other than ASCII. For the same
  reason, it refuses such a prefix. In Windows PowerShell 5.1, it no longer
  reports success without setting the rule. Use PowerShell 7.3 or later
- `az-ps-create-dns-security-policy.ps1` deleted an existing diagnostic setting
  of the policy and then failed to create its own. It now never deletes a setting
- The scripts in `vsphere-cli/` no longer change the certificate setting of the
  Windows user. They change it only for the session, and set it back at the end

### Added

- `azure-cli/aks/` — AKS scripts: create cluster, scale node pool, get
  credentials
- `aws-cli/eks/` — EKS scripts: create cluster, create managed node group
- `gce-cli/gke/` — GKE scripts: create cluster, resize node pool
- `aws-cli/rds/` — RDS scripts: create DB instance, create manual snapshot
- `azure-cli/sql/` — Azure SQL scripts: create logical server, create database
- `gce-cli/sql/` — Cloud SQL scripts: create instance
- `aws-cli/lambda/` — Lambda scripts: create function, invoke function
- `azure-cli/functions/` — Azure Functions scripts: create Function App
- `gce-cli/functions/` — Cloud Functions scripts: deploy Cloud Function (gen2)
- `.github/workflows/powershell-lint.yml` — CI workflow for PSScriptAnalyzer
  and syntax checks on every PR touching `.ps1` files
- `.github/CODEOWNERS` — proper CODEOWNERS file (replaces CODEOWNERS.md)
- `.github/ISSUE_TEMPLATE/bug_report.yml` — script-repo-specific bug report
  template
- `.github/ISSUE_TEMPLATE/script_request.yml` — new script proposal template
- `CONTRIBUTING.md` — full contribution guide (pre-commit setup, naming
  conventions, script structure, PR checklist)

### Changed

- `azure-ps/avd/stack/` — all 35 scripts renamed from PascalCase
  (`New-AzWvdHostPool.ps1`) to kebab-case (`az-ps-create-avd-hostpool.ps1`)
  to match repository convention
- `azure-ps/avd/README.md` — updated script table to reflect new filenames
- `.github/dependabot.yml` — removed stale Terraform ecosystem entry
- `.github/ISSUE_TEMPLATE/config.yml` — updated contact link to XOAP platform
- `README.md` — added `msgraph/` to Repository Structure; updated `gce-cli/`,
  `aws-cli/`, `azure-cli/`, `powershell/` entries; expanded April 2026
  changelog section

### Removed

- `CODEOWNERS.md` — replaced by `.github/CODEOWNERS`
- `.github/ISSUE_TEMPLATE/Problem_with_resource.yml` — DSC-specific template
  not applicable to this repo
- `.github/ISSUE_TEMPLATE/Resource_proposal.yml` — DSC-specific template
- `.github/ISSUE_TEMPLATE/General.md` — replaced by structured templates
- `azure-cli/avd/az-cli-avd-hostpool-create-optimized.ps1` — empty stub
- `azure-cli/avd/az-cli-avd-hostpool-update-optimized.ps1` — empty stub
- `azure-cli/avd/az-cli-avd-workspace-update-optimized.ps1` — empty stub

---

## [1.0.0] — 2026-01-01

### Added

- Initial release of Scripted Actions repository
- Scripts for AWS (CLI and PowerShell), Azure (CLI, PowerShell, Bicep),
  Google Cloud (CLI and PowerShell), Microsoft 365 / Entra ID / Intune
  (MS Graph), Nutanix, VMware vSphere, and Citrix XenServer
- Pre-commit hooks for conventional commits, PSScriptAnalyzer,
  PowerShell syntax checking, UTF-8 BOM detection, and README enforcement
- GitHub Actions workflows for PR labelling, reviewer assignment,
  commit message validation, and semantic release tagging
- README.md files for all script directories
