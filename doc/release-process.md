# Workload Set Release Process

## Release scope and publication

Monthly release preparation covers supported .NET releases. .NET 8 and 9 are
out of support and must not be included in the monthly matrix. Use Release
Tracker to identify the .NET 10 and 11 SDK bands shipping on the intended date;
do not assume a fixed number of builds.

Workload builds publish to **Azure DevOps only**. Direct NuGet.org publishing is
no longer permitted. Keep `publishToNuGet=false`, including stable/final builds.
NuGet.org publication happens later through a **separate ESRP-enabled pipeline**.
Confirm the Arcade-based publishing integration and the handoff requirements
with that pipeline's owner before public release; do not use the legacy direct
publishing stage as a substitute.

## 1. Confirm the release matrix

For monthly releases, use `dotnet-release-tracker` to obtain the intended release
date, staged SDK builds and release status. Inspect the staged build manifest,
not just the latest branch version. For a hotfix, obtain the release owner's
approved versions and upstream builds instead of inferring unpublished versions
from public metadata.

Record one row per SDK-band output and phase:

| Output | Source | Upstream evidence | Branding | Phase and destinations |
|---|---|---|---|---|
| Expected package ID/version and target SDK | Public mirror or internal-only repository, branch and SHA | Approved SDK/VMR build, BAR ID and component builds | SDK minor, two-digit feature, patch, prerelease label/iteration, stabilization | Validation or final; test mode; AzDO feed; package scope; VS targets if requested; later ESRP handoff |

Show the full per-run and shared pipeline parameters to the release owner and
**obtain confirmation before queuing any pipeline**. An open dependency PR is
not approved source: confirm whether it belongs in the release, obtain owner
review and merge, and verify the resulting source SHA before building.

## 2. Prepare and verify the source

Use `vs-workloads-check-mirror` and `workload-versions-check`:

1. Identify the approved workload versions and existing dependency PRs. When
   changes are needed, use `darc update-dependencies` with the approved upstream
   build and review `eng/Version.Details.xml`, `eng/Versions.props` and
   `NuGet.config` together.
2. Verify required PR checks and policies. For public sources, verify the
   approved merge has mirrored to `dnceng/internal/dotnet-workload-versions`.
   Internal-only sources do not require a GitHub mirror.
3. Read the three files at the same final SHA. Check component versions,
   upstream commits/builds, runtime/emsdk coherency, feeds and same-version
   rebuilds against the approved manifests. Resolve ambiguous BAR builds
   explicitly; matching version strings alone are insufficient.

Several SDK-band outputs may share one source without changing dependencies.
Keep upstream dependency versions distinct from output branding.

## 3. Confirm branding and pipeline settings

Use pipeline [1298](https://dev.azure.com/dnceng/internal/_build?definitionId=1298)
in `dnceng/internal`. Select `eng` for the pipeline implementation and the
approved release branch/SHA for the `source` repository. These are separate
resources; record both resolved SHAs.

Set `setVersionSdkMinor` and the two-digit `setVersionFeature` explicitly. For
example, SDK `10.0.405` uses `"4"` and `"05"`; `11.0.101` uses `"1"` and `"01"`.
Verify the source's inherited major/minor matches the output.

`setVersionPatch` is a workload-set revision, not the runtime patch:

- A monthly release normally inherits the verified source default `0`; omit
  the override when approved and record the resolved value.
- A workload-only hotfix such as `10.0.402.1` uses patch `"1"`.
- A new SDK-hotfix output such as `10.0.403` uses SDK minor `"4"`, feature
  `"03"` and workload-set patch `"0"`.

| Setting | Stable release preparation | Servicing validation |
|---|---|---|
| `stabilizePackageVersion` | `true` | `false` |
| Prerelease label/iteration | Inherit verified defaults; no prerelease suffix in stable output | `servicing` and owner-confirmed iteration |
| `createTestWorkloadSet` | `false` | `false` unless test-version identity is specifically requested |
| `publishToAzDO` | `true` | As approved |
| `azDOPublishFeed` | `public/dotnet-workloads`, unless another feed is approved | Approved test feed |
| `publishToNuGet` | `false` | `false` |
| `createVSInsertion` | `false`, unless a separate VS row is approved | As approved |

For prerelease output, set the label/iteration explicitly. RC3 uses `rc` / `3`
and `stabilizePackageVersion=false`, including packages later published by ESRP.

Confirm package scope as part of the matrix. `downloadWorkloadNupkgs=false`
produces only the workload-set packages. To gather upstream workload packages,
set it to `true` and review `workloadNupkgExcludeList` (the current default
excludes `emsdk` and `mono`). Identify packages supplied separately by their
owners for ESRP; do not assume publishing a workload set publishes its references.

Pin the approved source SHA when supported. Otherwise recheck the branch before
queuing. A resolved source-SHA mismatch blocks acceptance and publication.

## 4. Validate the build and AzDO staging

Use `vs-workloads-monitor-build` to check stage/task outcomes. Verify generated
package identities and versions for every output, then follow
[Test Workload Updates](test-workload-updates.md) using each intended SDK band.

Use an isolated test environment and add the approved feed, for example:

```powershell
dotnet new nugetconfig
dotnet nuget add source https://pkgs.dev.azure.com/dnceng/public/_packaging/dotnet-workloads/nuget/v3/index.json
dotnet workload update --version <approved-workload-set-version>
```

Before release day, referenced manifests/packs may require additional upstream
feeds. Verify the exact packages in every requested AzDO destination and record
installation results; a successful publishing task alone is insufficient.

For VS rows, follow `vs-workloads-trigger-pipeline` and
`vs-workloads-approve-pr` for human review/handoff. Do not automatically approve
or merge insertion PRs.

## 5. Hand off for ESRP publication

Preserve the source/implementation SHAs, build and artifact links, exact package
IDs/versions, AzDO feed and validation results. Confirm which upstream packages
are included versus supplied by workload owners.

The separately approved ESRP-enabled pipeline publishes to NuGet.org later.
Coordinate publication so referenced packs are available before manifests and
manifests before workload sets, verifying availability at each step. Do not
queue this pipeline as part of AzDO-only preparation or approve the legacy
"publish on NuGet.org" stage.

Report AzDO staging and NuGet.org publication separately. Until ESRP publication
and package availability are verified, report NuGet.org publication as deferred,
not complete.
