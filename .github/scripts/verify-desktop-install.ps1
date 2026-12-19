<#
.SYNOPSIS
  デスクトップアプリの配布用の zip を、利用者と同じ手順でランナーに入れ、起動して確かめる（Windows のランナー。管理者で動く前提）
  （docs/design/desktop/desktop-blazor-hybrid.md の 16.29・16.30）。

.DESCRIPTION
  CI（ci.yml の blazor-prototype-windows）と、リリースの検証（release-build.yml の desktop）が同じ手順で使う。
  1. 前の手順で起動したアプリを止め、アプリ（TTDeployTool）・署名の証明書（「信頼されたユーザー」の CN=TTDeployTool）・Windows App Runtime 2 を外す
     （初めて入れる PC に近い状態にする。Windows App Runtime は、ほかのアプリが使っていて外せなければ、記録に残して続ける）
  2. zip を展開し、中のインストールのスクリプトを Windows PowerShell 5.1 で動かす（証明書を管理者として入れ、依存するパッケージも一緒に入れる）
  3. 証明書・版・Windows App Runtime が入ったことを確かめる
  4. 入れたアプリを起動して連携の確認をし（check-request）、パッケージのアプリとして動き、画面が描かれ、WebView2 が使えることを確かめる
  結果（確認の JSON など）は ResultsDir に書く。

.EXAMPLE
  ./.github/scripts/verify-desktop-install.ps1 -Zip AppPackages/ttdeploytool-desktop-v1.0.1.zip -ExpectedVersion 1.0.1.0 -ResultsDir TestResults
#>
#Requires -Version 7
param(
    [Parameter(Mandatory)] [string] $Zip,
    [Parameter(Mandatory)] [string] $ExpectedVersion,
    [Parameter(Mandatory)] [string] $ResultsDir
)
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path $ResultsDir | Out-Null

# 1. 初めて入れる PC に近い状態にする（前の手順で起動したアプリが残っていると、Windows App Runtime が「使用中」で外せなかった。CI の 4488bd5）
Get-Process -Name ttdeploytool-blazor -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2
Get-AppxPackage -Name TTDeployTool | Remove-AppxPackage
Get-ChildItem Cert:\LocalMachine\TrustedPeople | Where-Object Subject -eq "CN=TTDeployTool" | Remove-Item
$runtime = @(Get-AppxPackage -Name "Microsoft.WindowsAppRuntime.2*")
Write-Host "外す前の Windows App Runtime 2: $(($runtime | ForEach-Object { "$($_.Name) $($_.Version) $($_.Architecture)" }) -join ' / ')"
foreach ($package in $runtime) {
    try { Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop; Write-Host "外しました: $($package.PackageFullName)" }
    catch { Write-Host "外せませんでした（ほかのアプリが使っているなど）: $($package.PackageFullName): $($_.Exception.Message)" }
}
$left = @(Get-AppxPackage -Name "Microsoft.WindowsAppRuntime.2*")
"runtimeRemoved=$($left.Count -eq 0)" | Set-Content (Join-Path $ResultsDir "bundle-runtime-removed.txt")
Write-Host "外した後の Windows App Runtime 2: $(if ($left.Count -eq 0) { 'なし' } else { ($left | ForEach-Object { $_.PackageFullName }) -join ' / ' })"
if (Get-AppxPackage -Name TTDeployTool) { throw "TTDeployTool を外せませんでした。" }
if (Get-ChildItem Cert:\LocalMachine\TrustedPeople | Where-Object Subject -eq "CN=TTDeployTool") { throw "証明書を外せませんでした。" }

# 2. 利用者と同じく、zip を展開してインストールのスクリプトを動かす
$dist = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
Expand-Archive $Zip -DestinationPath $dist
Get-ChildItem $dist -Recurse -File | ForEach-Object { "{0} ({1} MB)" -f $_.FullName.Substring($dist.Length + 1), [math]::Round($_.Length / 1MB, 1) }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dist "ttdeploytool-desktop-install.ps1")
if ($LASTEXITCODE -ne 0) { throw "インストールのスクリプトが失敗しました（終了コード $LASTEXITCODE）。" }

# 3. 入ったものを確かめる
$cert = [Security.Cryptography.X509Certificates.X509Certificate2]::new((Join-Path $dist "ttdeploytool-desktop.cer"))
if (-not (Test-Path "Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)")) { throw "証明書が「信頼されたユーザー」に入っていません。" }
$installed = Get-AppxPackage -Name TTDeployTool
Write-Host "入った版: $($installed.Version)（$($installed.Architecture)）/ 依存: $(($installed.Dependencies | ForEach-Object { "$($_.Name) $($_.Version)" }) -join ', ')"
if ($installed.Version -ne $ExpectedVersion) { throw "入った版が $($installed.Version) です（期待: $ExpectedVersion）。" }
$runtime = @(Get-AppxPackage -Name "Microsoft.WindowsAppRuntime.2*")
if ($runtime.Count -eq 0) { throw "Windows App Runtime 2 が入っていません。" }
Write-Host "Windows App Runtime 2: $(($runtime | ForEach-Object { "$($_.Name) $($_.Version)" }) -join ' / ')"

# 4. 入れたアプリを起動して確かめる（check-request があると、確認をして結果を書き、終了する）
$data = Join-Path $env:LOCALAPPDATA "Packages\$($installed.PackageFamilyName)\LocalState"
New-Item -ItemType Directory -Force -Path $data | Out-Null
$report = Join-Path $data "check-report.json"
Remove-Item $report -ErrorAction SilentlyContinue
Set-Content -Path (Join-Path $data "check-request") -Value "check"
Start-Process "shell:AppsFolder\$($installed.PackageFamilyName)!App"
for ($i = 0; $i -lt 180 -and -not (Test-Path $report); $i++) { Start-Sleep -Seconds 1 }
if (-not (Test-Path $report)) { throw "入れたアプリが確認の結果を書きませんでした（起動しなかったおそれ）。" }
Start-Sleep -Seconds 2
Get-Content $report
Copy-Item $report (Join-Path $ResultsDir "integration-bundle.json")
$result = Get-Content $report -Raw | ConvertFrom-Json
# 確認に失敗した項目は「error: ...」の文字が入り、文字は真とみなされるため、真偽値の true かを型まで確かめる
# （「-ne $true」だけでは、文字の "true" も通る。PR #53 のレビュー）
function Test-True($value) { return ($value -is [bool]) -and $value }
if (-not (Test-True $result.packaged)) { throw "パッケージのアプリとして動いていません: $($result.packaged)" }
if (-not (Test-True $result.shellRendered)) { throw "画面が描かれませんでした: $($result.shellRendered)" }
if ($result.webView2Runtime -notmatch '^\d') { throw "WebView2 のランタイムを読めませんでした: $($result.webView2Runtime)" }
Write-Host "配布用の zip を入れて起動し、確かめました（$ExpectedVersion）。"
