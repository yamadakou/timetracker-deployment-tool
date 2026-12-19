<#
.SYNOPSIS
  デスクトップアプリのパッケージのマニフェスト（Package.appxmanifest）に、リリースの版（と、必要なら ID）を設定する
  （docs/design/desktop/desktop-app.md の 8.1・9.2）。

.DESCRIPTION
  - Version: タグの版 X.Y.Z と Revision から X.Y.Z.<Revision> にする（Revision はリリースの検証の番号 N。省略すると 0。
    同じ版の検証をやり直すたびに 4 つ目が上がり、前の検証を入れた PC も更新できる。docs/design/desktop/desktop-blazor-hybrid.md の 16.30）
  - Name / Publisher / PublisherDisplayName: Partner Center でアプリ名を予約したときの値（「製品 ID」の「パッケージ ID」）。
    空なら、マニフェストの今の値（仮の値）のまま。release.yml ではリポジトリの変数から渡す
  Store に出すパッケージの ID は、Partner Center の値と一致しないと受け付けられないため、ビルドの前に設定する（Store への提出は 16.29 でやめ、
  配布用のパッケージの build-desktop-msix.ps1 は版だけを設定する。ID の発行元は署名の証明書のサブジェクトと同じ CN=TTDeployTool のまま）。

.EXAMPLE
  ./.github/scripts/set-msix-identity.ps1 -Manifest src/TTDeployTool.Controller.Desktop.Blazor.Package/Package.appxmanifest -Tag v1.2.3 `
    -Name "12345Contoso.TTDeployTool" -Publisher "CN=00000000-0000-0000-0000-000000000000" -PublisherDisplayName "Contoso"
#>
#Requires -Version 7
param(
    [Parameter(Mandatory)] [string] $Manifest,
    [Parameter(Mandatory)] [string] $Tag,
    [ValidateRange(0, 65535)] [int] $Revision = 0,
    [string] $Name,
    [string] $Publisher,
    [string] $PublisherDisplayName
)
$ErrorActionPreference = "Stop"

if ($Tag -notmatch '^v(\d+)\.(\d+)\.(\d+)$') { throw "タグ '$Tag' は vX.Y.Z の形ではありません。" }
$version = "$($Matches[1]).$($Matches[2]).$($Matches[3]).$Revision"

$path = (Resolve-Path $Manifest).Path
[xml] $xml = Get-Content $path -Raw
$identity = $xml.Package.Identity
$identity.Version = $version
if ($Name) { $identity.Name = $Name }
if ($Publisher) {
    if ($Publisher -notmatch '^CN=') { throw "Publisher '$Publisher' は CN= で始まる値にしてください（Partner Center の「パッケージ/ID/発行元」）。" }
    $identity.Publisher = $Publisher
}
if ($PublisherDisplayName) { $xml.Package.Properties.PublisherDisplayName = $PublisherDisplayName }
$xml.Save($path)
Write-Host "パッケージの ID: $($identity.Name) / $($identity.Publisher) / $version / $($xml.Package.Properties.PublisherDisplayName)"
