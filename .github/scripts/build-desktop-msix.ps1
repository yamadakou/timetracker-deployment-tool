<#
.SYNOPSIS
  デスクトップアプリ（Blazor Hybrid の WPF のホスト）の配布用のパッケージ（x64・arm64 の .msixbundle）を作って署名し、中身を確かめる
  （docs/design/desktop/desktop-blazor-hybrid.md の 16.29）。

.DESCRIPTION
  release.yml の desktop ジョブと、CI（ci.yml の blazor-prototype-windows）が同じ作り方で使う。
  1. マニフェストの版をタグの X.Y.Z.0 にする（set-msix-identity.ps1。ID の名前と発行元はマニフェストの TTDeployTool / CN=TTDeployTool のまま）
  2. マニフェストの発行元が、署名の証明書のサブジェクトと同じかを確かめる（違うと Windows が入れない）
  3. .wapproj（Windows Application Packaging Project）で、x64 と arm64 のバンドル（.msixbundle）を作って署名する
     （パスの長さの上限を避けるため、subst の短いドライブ名で）
  4. バンドルの署名と中のマニフェストを確かめる（check-msix.ps1）
  5. 署名の証明書の公開鍵（.cer）を OutputDir に書く（利用者が「信頼されたユーザー」に入れる。秘密鍵は書かない）
  署名の証明書は、リリースではリポジトリのシークレットの PFX（-CertificatePfxBase64・-CertificatePassword）、
  CI ではジョブの中で作った一時的な証明書（-CertificateThumbprint。CurrentUser\My）を使う。
  マニフェストは書き換えたままにする（CI では、後の手順のために呼び出し側で戻す）。

.EXAMPLE
  ./.github/scripts/build-desktop-msix.ps1 -Tag v1.0.1 -OutputDir AppPackages -CertificateThumbprint 0123...
#>
#Requires -Version 7
param(
    [Parameter(Mandatory)] [string] $Tag,
    [Parameter(Mandatory)] [string] $OutputDir,
    [string] $ClientId,
    [string] $CertificateThumbprint,
    [string] $CertificatePfxBase64,
    [string] $CertificatePassword,
    [string] $TimestampUrl
)
$ErrorActionPreference = "Stop"

if ($Tag -notmatch '^v(\d+\.\d+\.\d+)$') { throw "タグ '$Tag' は vX.Y.Z の形ではありません。" }
$version = "$($Matches[1]).0"

# 署名の証明書（公開鍵）と、msbuild に渡す署名の指定
$pfx = $null
if ($CertificatePfxBase64) {
    $pfx = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName() + ".pfx")
    [IO.File]::WriteAllBytes($pfx, [Convert]::FromBase64String($CertificatePfxBase64))
    $certificate = [Security.Cryptography.X509Certificates.X509Certificate2]::new($pfx, $CertificatePassword)
    $signing = @("/p:PackageCertificateKeyFile=$pfx", "/p:PackageCertificatePassword=$CertificatePassword")
}
elseif ($CertificateThumbprint) {
    $certificate = Get-Item "Cert:\CurrentUser\My\$CertificateThumbprint"
    $signing = @("/p:PackageCertificateThumbprint=$CertificateThumbprint")
}
else {
    throw "署名の証明書がありません。-CertificatePfxBase64（リリースではシークレットの TT_DESKTOP_SIGNING_PFX）か -CertificateThumbprint を渡してください。"
}
if ($TimestampUrl) { $signing += "/p:AppxPackageSigningTimestampServerUrl=$TimestampUrl" }

try {
    $manifest = "src/TTDeployTool.Controller.Desktop.Blazor.Package/Package.appxmanifest"
    & "$PSScriptRoot/set-msix-identity.ps1" -Manifest $manifest -Tag $Tag
    [xml] $xml = Get-Content $manifest -Raw
    $publisher = $xml.Package.Identity.Publisher
    if ($certificate.Subject -ne $publisher) {
        throw "署名の証明書のサブジェクト（$($certificate.Subject)）が、マニフェストの発行元（$publisher）と違います。発行元と同じサブジェクトの証明書にしてください（scripts/new-desktop-signing-certificate.ps1）。"
    }

    $out = [IO.Path]::GetFullPath($OutputDir) + [IO.Path]::DirectorySeparatorChar
    # arm64 のレイアウト（obj\arm64\Release\...\wwwroot\_content\...）が 260 文字を超えて
    # コピーできなかった（MSB3021。CI、2026-12-17）ため、リポジトリを短いドライブ名（subst）に割り当てて、そこでビルドする
    $root = (Resolve-Path "$PSScriptRoot/../..").Path
    $used = @(Get-PSDrive -PSProvider FileSystem | ForEach-Object Name)
    $letter = @("T", "S", "R", "Q", "P") | Where-Object { $used -notcontains $_ } | Select-Object -First 1
    if (-not $letter) { throw "subst に使える空きのドライブ名がありません。" }
    subst "${letter}:" $root
    if ($LASTEXITCODE -ne 0) { throw "subst ${letter}: に失敗しました（終了コード $LASTEXITCODE）。" }
    Push-Location "${letter}:\"
    try {
        # .wapproj は参照のライブラリにも RID で問い合わせるため、両方のアーキテクチャの RID で復元する（無いと NETSDK1047。src/Directory.Build.props の DesktopBundleBuild）
        # SideloadOnly: Store に出さず、署名したバンドルをそのまま配る（Store への提出はやめた。16.29）
        msbuild src/TTDeployTool.Controller.Desktop.Blazor.Package/TTDeployTool.Controller.Desktop.Blazor.Package.wapproj /restore `
            /p:Configuration=Release /p:Platform=x64 /p:DesktopBundleBuild=true /p:WindowsPackageType=MSIX `
            "/p:AppxBundlePlatforms=x64|arm64" /p:AppxBundle=Always /p:UapAppxPackageBuildMode=SideloadOnly `
            /p:AppxPackageSigningEnabled=true @signing "/p:AppxPackageDir=$out" "/p:DesktopClientId=$ClientId"
        $code = $LASTEXITCODE
    }
    finally {
        Pop-Location
        subst "${letter}:" /D
    }
    if ($code -ne 0) { throw "配布用のパッケージを作れませんでした（msbuild の終了コード $code）。" }

    & "$PSScriptRoot/check-msix.ps1" -PackageDir $OutputDir -ExpectedVersion $version -ExpectedPublisher $publisher
    $cer = Join-Path $OutputDir "ttdeploytool-desktop.cer"
    [IO.File]::WriteAllBytes($cer, $certificate.Export([Security.Cryptography.X509Certificates.X509ContentType]::Cert))
    Write-Host "署名の証明書（公開鍵）: $cer（$($certificate.Subject)、拇印 $($certificate.Thumbprint)、期限 $($certificate.NotAfter.ToString('yyyy-MM-dd'))）"
}
finally {
    if ($pfx) { Remove-Item $pfx -Force -ErrorAction SilentlyContinue }
}
