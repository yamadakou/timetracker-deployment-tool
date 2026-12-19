<#
.SYNOPSIS
  デスクトップアプリの配布用のパッケージ（署名した .msixbundle）の中身を確かめる
  （docs/design/desktop/desktop-blazor-hybrid.md の 16.29）。

.DESCRIPTION
  .msixbundle を展開して署名（AppxSignature.p7x）があることを確かめ、中の各 .msix の AppxManifest.xml で次を確かめる。
  - 版が ExpectedVersion と同じ（タグの X.Y.Z と検証の番号 N の X.Y.Z.N）
  - 発行元が ExpectedPublisher と同じ（署名の証明書のサブジェクトと一致しないと、Windows が入れない）
  - 対象 OS が Windows.Desktop の 10.0.17763.0（Windows 10 1809）以降
  - 機能が internetClient と runFullTrust だけ
  - x64 と arm64 の両方があり、リソースのパッケージ（language-ja など）が無い
  リリースする前に、パッケージの設定の誤りを見つけるため。

.EXAMPLE
  ./.github/scripts/check-msix.ps1 -PackageDir AppPackages -ExpectedVersion 1.2.3.0
#>
#Requires -Version 7
param(
    [Parameter(Mandatory)] [string] $PackageDir,
    [Parameter(Mandatory)] [string] $ExpectedVersion,
    [string] $ExpectedPublisher = "CN=TTDeployTool"
)
$ErrorActionPreference = "Stop"

# MSIX とバンドルは zip の形式（Expand-Archive は拡張子 .zip を求めるため、複製してから展開する）
function Expand-Package([string] $Path, [string] $Destination) {
    $zip = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName() + ".zip")
    Copy-Item $Path $zip
    Expand-Archive $zip -DestinationPath $Destination -Force
    Remove-Item $zip
}

# .wapproj の出力の Dependencies（依存するフレームワークのパッケージの置き場）は数えない
$bundles = @(Get-ChildItem $PackageDir -Recurse -Filter *.msixbundle | Where-Object { $_.FullName -notmatch '[\\/]Dependencies[\\/]' })
if ($bundles.Count -ne 1) { throw ".msixbundle が 1 つではありません（$($bundles.Count) 個）。" }
$work = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
Expand-Package $bundles[0].FullName (Join-Path $work "bundle")
if (-not (Test-Path (Join-Path $work "bundle" "AppxSignature.p7x"))) { throw "$($bundles[0].Name): 署名されていません（AppxSignature.p7x がありません）。" }

$packages = @(Get-ChildItem (Join-Path $work "bundle") -Filter *.msix)
$architectures = @()
foreach ($package in $packages) {
    $dir = Join-Path $work $package.BaseName
    Expand-Package $package.FullName $dir
    [xml] $manifest = Get-Content (Join-Path $dir "AppxManifest.xml")
    $identity = $manifest.Package.Identity
    if ($identity.Version -ne $ExpectedVersion) { throw "$($package.Name): 版が $($identity.Version) です（期待: $ExpectedVersion）。" }
    if ($identity.Publisher -ne $ExpectedPublisher) { throw "$($package.Name): 発行元が $($identity.Publisher) です（期待: $ExpectedPublisher）。" }
    # 言語などのリソースのパッケージ（ResourceId がある）は作らない。日本語の Windows で、language-ja の resources.pri の結合に失敗して
    # 入れられなかった（0x80073CF6。オーナーの実機、v1.0.1-verify.1）ため、.wapproj で分けないようにした（AppxBundleAutoResourcePackageQualifiers）
    if ($identity.GetAttribute("ResourceId")) {
        throw "$($package.Name): リソースのパッケージ（$($identity.GetAttribute("ResourceId"))）があります。言語でリソースを分けると、日本語の Windows で入れられません。"
    }
    $family = $manifest.Package.Dependencies.TargetDeviceFamily
    if ($family.Name -ne "Windows.Desktop" -or [version] $family.MinVersion -lt [version] "10.0.17763.0") {
        throw "$($package.Name): 対象 OS が $($family.Name) $($family.MinVersion) です（期待: Windows.Desktop 10.0.17763.0 以降）。"
    }
    # 要素だけを読む（パッケージによっては、コメントなどの要素でないノードが入る。2026-12-17）
    $capabilities = @($manifest.Package.Capabilities.ChildNodes | Where-Object { $_.NodeType -eq [System.Xml.XmlNodeType]::Element } |
        ForEach-Object { $_.GetAttribute("Name") } | Sort-Object)
    if (($capabilities -join ",") -ne "internetClient,runFullTrust") { throw "$($package.Name): 機能が $($capabilities -join ', ') です（期待: internetClient, runFullTrust）。" }
    # 依存するフレームワークのパッケージがあれば、入れる PC にも要るため、記録に出す
    $dependencies = @($manifest.Package.Dependencies.ChildNodes | Where-Object { $_.LocalName -eq "PackageDependency" } | ForEach-Object { $_.GetAttribute("Name") })
    $architectures += $identity.ProcessorArchitecture
    Write-Host ("$($package.Name): $($identity.Name) $($identity.Version) $($identity.ProcessorArchitecture) / $($identity.Publisher) / $($family.MinVersion) / $($capabilities -join ', ')" +
        $(if ($dependencies.Count -gt 0) { " / 依存: $($dependencies -join ', ')" } else { "" }))
}
if ((($architectures | Sort-Object) -join ",") -ne "arm64,x64") { throw "アーキテクチャが $($architectures -join ', ') です（期待: arm64, x64）。" }
Write-Host "パッケージ（$($bundles[0].Name)）の署名とマニフェストを確かめました。"
