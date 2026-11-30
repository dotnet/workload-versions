# This downloads the workloads using DARC.
# In CI, we need to pass PATs to this, so it runs in Azure Pipelines only (not through MSBuild).
# For local builds, some preconfiguration is necessary. Check the README.md for details.

# $workloadPath: The path to the directory as output for the workload ZIPs. This is --output-dir in the DARC command for the workload drop .zip downloads.
# - Example Value: "$(RepoRoot)artifacts\workloads"
# $gitHubPat: The GitHub credential to use for DARC (CI build only). This can be a PAT or a GitHub App installation token.
# $azDOPat: The Azure DevOps PAT to use for DARC (CI build only). See workload-build.yml for converting the PAT to SecureString.
# $workloadListJson: The JSON string of the list of workload drop names to download. If not provided, all workloads found in Version.Details.xml will be downloaded.
# - See the workloadDropNames parameter in official.yml for the list generally passed to this script.
# - Example Value: '["iOS","android","maui"]'
# $usePreComponents:
# - If $true, includes *pre.components.zip drops and excludes *components.zip drops.
# - If $false, excludes *pre.components.zip drops and includes *components.zip drops.
# $includeNonShipping:
# - If $true, includes workloads that are in the 'non-shipping' folder.
# - If $false, excludes workloads that are in the 'non-shipping' folder.
# $downloadWorkloadNupkgs:
# - If $true, includes downloading the workload .nupkg files.
# - If $false, excludes downloading the workload .nupkg files.
# $workloadNupkgExcludeListJson: The JSON string of the list of workload NuGet packages to exclude from downloading. This only applies if $downloadWorkloadNupkgs is $true.
# - See the workloadNupkgExcludeList parameter in official.yml for the list generally passed to this script.
# - Example Value: '["emsdk","mono"]'
# $workloadNupkgPath: The path to the directory for workload .nupkg downloads. This is --output-dir in the DARC command for the .nupkg downloads.
# - Example Value: "$(RepoRoot)artifacts\packages\workloadNupkgs"
# $darcChannelName: The BAR channel name (case-insensitive substring) used to select the build when downloading by --repo and --commit.
# - This is --channel in the DARC command for both the workload drop .zip and .nupkg downloads.
# - Only applies to dependencies without a BarId. DARC does not allow --channel with --id, so BarId entries are unaffected.
# - If '|default|', the channel name is calculated as '.NET {VersionMajor} Workload Release' using VersionMajor from eng/Versions.props of the source branch.
#   - If VersionMajor cannot be determined (missing file, missing property, or non-numeric value), no channel filter is applied.
# - If empty or '|empty|', no channel filter is applied.
# - If a DARC call with --channel fails (for example, the build at that commit is not assigned to the channel), the call is retried once without --channel.
# - See the darcChannelName parameter in official.yml.
# - Example Value: ".NET 10 Workload Release"

param (
  [Parameter(Mandatory=$true)] [string] $workloadPath,
  [SecureString] $gitHubPat,
  [SecureString] $azDOPat,
  [string] $workloadListJson = '[]',
  [bool] $usePreComponents = $false,
  [bool] $includeNonShipping = $false,
  [bool] $downloadWorkloadNupkgs = $false,
  [string] $workloadNupkgExcludeListJson = '[]',
  [string] $workloadNupkgPath = '',
  [string] $darcChannelName = ''
)

## Initialize ##
if (-not $workloadNupkgPath) {
  $workloadNupkgPath = "$workloadPath/packages/workloadNupkgs";
}

# Calculates the workload release channel name from VersionMajor in Versions.props.
# In CI, the eng branch files are copied over the source branch, so Versions.props here is the source branch's file.
# Returns an empty string if VersionMajor cannot be determined.
function Get-DefaultDarcChannelName {
  $versionsPropsPath = "$PSScriptRoot/Versions.props"
  if (-not (Test-Path $versionsPropsPath)) {
    Write-Host "Versions.props not found at $versionsPropsPath. No DARC channel filter will be applied."
    return ''
  }

  try {
    $versionsPropsXml = [Xml.XmlDocument](Get-Content $versionsPropsPath -Raw)
  } catch {
    Write-Host "Unable to parse $versionsPropsPath ($($_.Exception.Message)). No DARC channel filter will be applied."
    return ''
  }

  $versionMajor = [string]($versionsPropsXml.SelectNodes("//*[local-name()='VersionMajor']") | ForEach-Object { $_.InnerText.Trim() } | Where-Object { $_ } | Select-Object -First 1)
  if ($versionMajor -notmatch '^\d+$') {
    Write-Host "VersionMajor value '$versionMajor' in $versionsPropsPath is missing or not numeric. No DARC channel filter will be applied."
    return ''
  }

  ".NET $versionMajor Workload Release"
}

$darcChannelName = $darcChannelName.Trim()
if ($darcChannelName -eq '|default|') {
  $darcChannelName = Get-DefaultDarcChannelName
} elseif ($darcChannelName -eq '|empty|') {
  $darcChannelName = ''
}
Write-Host "darcChannelName: $darcChannelName"

# Formats arguments for logging. Arguments containing whitespace are quoted to show they are passed as a single argument.
function Format-Arguments($arguments) {
  ($arguments | ForEach-Object { if ("$_" -match '\s') { "`"$_`"" } else { $_ } }) -join ' '
}

# Builds the DARC arguments that identify which build to gather the drop from.
function Get-DarcBuildArguments($versionDetail, [bool] $skipChannel = $false) {
  if ($versionDetail.BarId) {
    return @(
      '--id'
      $versionDetail.BarId
    )
  }

  @(
    '--repo'
    $versionDetail.Uri
    '--commit'
    $versionDetail.Sha
    if ($darcChannelName -and -not $skipChannel) {
      '--channel'
      $darcChannelName
    }
  )
}

# Runs DARC gather-drop for the version detail.
# If the call with --channel fails, it is retried without --channel. This covers builds not assigned to the channel and DARC versions that do not support --channel with --commit.
function Invoke-DarcGatherDrop($darcArguments, $versionDetail) {
  $darcBuildArguments = Get-DarcBuildArguments $versionDetail
  Write-Host "darcArguments: $(Format-Arguments $darcArguments)"
  Write-Host "darcBuildArguments: $(Format-Arguments $darcBuildArguments)"
  & $darc ($darcArguments + $darcBuildArguments + $ciArguments)

  if ($LASTEXITCODE -ne 0 -and $darcBuildArguments -contains '--channel') {
    Write-Host "##vso[task.logissue type=warning]DARC gather-drop with --channel '$darcChannelName' failed for $($versionDetail.Uri)@$($versionDetail.Sha). Retrying without --channel."
    $darcBuildArguments = Get-DarcBuildArguments $versionDetail -skipChannel $true
    Write-Host "darcBuildArguments: $(Format-Arguments $darcBuildArguments)"
    & $darc ($darcArguments + $darcBuildArguments + $ciArguments)
  }
}

### Local Build ###
# Local build requires the installation of DARC. See: https://github.com/dotnet/arcade/blob/main/Documentation/Darc.md#setting-up-your-darc-client
$darc = 'darc'
$ciArguments = @()
$ci = $gitHubPat -and $azDOPat

### CI Build ###
if ($ci) {
  # Darc access copied from: eng/common/post-build/publish-using-darc.ps1
  $disableConfigureToolsetImport = $true
  . $PSScriptRoot\common\tools.ps1

  $darc = Get-Darc
  $gitHubPatPlain = ConvertFrom-SecureString -SecureString $gitHubPat -AsPlainText
  $azDOPatPlain = ConvertFrom-SecureString -SecureString $azDOPat -AsPlainText
  $ciArguments = @(
    '--ci'
    '--github-pat'
    $gitHubPatPlain
    '--azdev-pat'
    $azDOPatPlain
  )
}

# Reads the Version.Details.xml file to get the workload builds.
$versionDetailsPath = (Get-Item "$PSScriptRoot/Version.Details.xml").FullName
$versionDetailsXml = [Xml.XmlDocument](Get-Content $versionDetailsPath)
# DropNames is not a value in the Version.Details.xml. We end up adding the drop name(s) after downloading the drops.
$versionDetailsUnfiltered = $versionDetailsXml.Dependencies.ProductDependencies.Dependency | Select-Object -Property Name, Version, Uri, Sha, BarId, DropNames
# Only unique entries are needed (based on Sha). If BarId is present, those entries are kept instead of BarId-less entries.
$versionDetails = $versionDetailsUnfiltered | Group-Object -Property Sha | ForEach-Object {
  $entries = $_.Group | Where-Object { $_.BarId }
  if (-not $entries) {
    $entries = $_.Group | Select-Object -First 1
  }
  $entries
}

# Construct the asset filter to only download the required workload drops.
$workloadFilter = ''
$workloadList = ConvertFrom-Json -InputObject $workloadListJson
# Using Length accounts for arrays (multiple workloads provided) and strings (single workload provided).
if ($workloadList.Length -ne 0) {
  $workloadFilter = "($($workloadList | Join-String -Separator '|'))"
}

# Note: The $ at the end of these filters are required for the positive/negative lookbehinds to function in DARC.
# Exclude pre.components.zip.
$componentFilter = '(?<!pre\.components\.zip)$'
if ($usePreComponents) {
  # Exclude .components.zip but include pre.components.zip.
  $componentFilter = '((?<!\.components\.zip)|(?<=pre\.components\.zip))$'
}
$assetFilter = "Workload\.VSDrop\.$workloadFilter.*$componentFilter"
Write-Host "assetFilter: $assetFilter"

# Runs DARC against each workload build to download the drops (if applicable based on the filter).
$versionDetails | ForEach-Object {
  Write-Host "Dependency name: $($_.Name)"
  Write-Host "Dependency version: $($_.Version)"

  # Prior to running, we want to compare the contents of the output folder to see if the drop was acquired.
  $workloadDropsBefore = Get-ChildItem $workloadPath -File -Recurse
  if (-not $workloadDropsBefore) {
    $workloadDropsBefore = @()
  }

  $darcArguments = @(
    'gather-drop'
    '--asset-filter'
    $assetFilter
    '--output-dir'
    $workloadPath
    '--include-released'
    '--skip-existing'
    '--continue-on-error'
    '--use-azure-credential-for-blobs'
    if ($includeNonShipping) {
      '--non-shipping'
    }
  )

  Invoke-DarcGatherDrop $darcArguments $_

  # Check if a workload drop was downloaded.
  $workloadDropsAfter = Get-ChildItem $workloadPath -File -Recurse
  if (-not $workloadDropsAfter) {
    $workloadDropsAfter = @()
  }

  $fileDelta = Compare-Object -ReferenceObject $workloadDropsBefore -DifferenceObject $workloadDropsAfter
  if ($fileDelta) {
    $workloadDropFileNames = $fileDelta.InputObject.Name
    # Get the drop name(s) by extracting the name out of the downloaded files.
    # DropNames are needed for the workload .nupkg download process below.
    $_.DropNames = $workloadDropFileNames | ForEach-Object { if ($_ -match 'Workload\.VSDrop\.([^.]+)\.') { $Matches[1] } } | Select-Object -Unique
    Write-Host "DropNames: $($_.DropNames -join ', ')"
  }
}

Write-Host 'Workload drops downloaded:'
# https://stackoverflow.com/a/9570030/294804
Get-ChildItem $workloadPath -File -Include 'Workload.VSDrop.*.zip' -Recurse -ErrorAction SilentlyContinue | Select-Object -Expand FullName

# Download workload .nupkg files if enabled.
if ($downloadWorkloadNupkgs) {
  # Build the list of workloads to download nupkgs for, excluding items in the exclude list.
  $nupkgExcludeList = ConvertFrom-Json -InputObject $workloadNupkgExcludeListJson
  $filteredWorkloadDropNames = ConvertFrom-Json -InputObject $workloadListJson | Where-Object { $nupkgExcludeList -notcontains $_ }

  # Asset filter to exclude any asset with a '/' in the name (nested assets).
  # All root-level packages have an asset name that does NOT include the file extension. These root-level packages ARE the workload .nupkgs we want to download.
  $nupkgAssetFilter = '^[^/]+$'

  $filteredWorkloadDropNames | ForEach-Object {
    $dropName = $_
    $versionDetail = $versionDetails | Where-Object { $_.DropNames -contains $dropName } | Select-Object -First 1
    if (-not $versionDetail) {
      Write-Host "No version detail found for drop name: $dropName. Skipping .nupkg download for this workload."
      return
    }

    Write-Host "Downloading .nupkgs for workload: $dropName"
    $nupkgDarcArguments = @(
      'gather-drop'
      '--asset-filter'
      $nupkgAssetFilter
      '--output-dir'
      $workloadNupkgPath
      '--include-released'
      '--skip-existing'
      '--continue-on-error'
      '--use-azure-credential-for-blobs'
      if ($includeNonShipping) {
        '--non-shipping'
      }
    )

    Invoke-DarcGatherDrop $nupkgDarcArguments $versionDetail
  }

  Write-Host 'Workload .nupkgs downloaded:'
  Get-ChildItem $workloadNupkgPath -File -Include '*.nupkg' -Recurse -ErrorAction SilentlyContinue | Select-Object -Expand FullName
}