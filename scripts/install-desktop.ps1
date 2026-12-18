<#
.SYNOPSIS
  TTDeployTool のデスクトップアプリを入れる（更新する）。リリースの ttdeploytool-desktop-install.ps1（docs/DESKTOP_INSTALL.md）。

.DESCRIPTION
  リリースから DL した次の 3 つを同じフォルダーに置いて実行する（Windows PowerShell 5.1 でも動く）。
  - ttdeploytool-desktop-vX.Y.Z.msixbundle（アプリ。x64・arm64）
  - ttdeploytool-desktop.cer（署名の証明書の公開鍵）
  - ttdeploytool-desktop-install.ps1（このスクリプト）
  1. 署名の証明書が「信頼されたユーザー」（ローカル コンピューター）に無ければ入れる（このときだけ管理者の確認が出る。最初の 1 回だけ）
  2. アプリを入れる。前の版が入っていれば更新する（設定・ジョブの記録はそのまま）
  Windows PowerShell 5.1 でも日本語を読めるよう、UTF-8 の BOM 付きで保存する（tests/scripts/DesktopScripts.Tests.ps1 で確かめる）。

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\ttdeploytool-desktop-install.ps1
#>
param(
    [string] $Package,
    [string] $Certificate
)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

if (-not $Package) {
    # フォルダーに複数の版があれば、版の大きいものを入れる
    $found = @(Get-ChildItem -Path $here -Filter "ttdeploytool-desktop-v*.msixbundle" |
        Sort-Object { [version] ($_.BaseName -replace '^ttdeploytool-desktop-v', '') } -Descending)
    if ($found.Count -eq 0) { throw "ttdeploytool-desktop-vX.Y.Z.msixbundle が $here にありません。リリースから DL して、このスクリプトと同じフォルダーに置いてください。" }
    $Package = $found[0].FullName
}
if (-not $Certificate) { $Certificate = Join-Path $here "ttdeploytool-desktop.cer" }
if (-not (Test-Path $Certificate)) { throw "署名の証明書 $Certificate がありません。リリースから ttdeploytool-desktop.cer を DL して、このスクリプトと同じフォルダーに置いてください。" }

# 1. 署名の証明書を「信頼されたユーザー」に入れる（無いときだけ。管理者の権限が要る）
$cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList (Resolve-Path $Certificate).Path
$trusted = "Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)"
if (Test-Path $trusted) {
    Write-Host "署名の証明書は入っています（$($cert.Subject)、拇印 $($cert.Thumbprint)）。"
}
else {
    Write-Host "署名の証明書（$($cert.Subject)、拇印 $($cert.Thumbprint)）を「信頼されたユーザー」に入れます。管理者の確認が出たら「はい」を押してください。"
    $command = "Import-Certificate -FilePath '$((Resolve-Path $Certificate).Path)' -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null"
    Start-Process -FilePath "powershell.exe" -Verb RunAs -Wait -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", $command)
    if (-not (Test-Path $trusted)) { throw "署名の証明書を入れられませんでした（管理者の確認で「いいえ」を押した場合など）。もう一度実行してください。" }
    Write-Host "署名の証明書を入れました。"
}

# 2. アプリを入れる（前の版があれば更新する）
$old = Get-AppxPackage -Name "TTDeployTool.BlazorPrototype"
if ($old) {
    Write-Host "評価版（TTDeployTool.BlazorPrototype）が入っています。別のアプリとして残るため、不要なら「設定」→「アプリ」から外してください（設定・ジョブの記録は引き継ぎません）。"
}
$before = Get-AppxPackage -Name "TTDeployTool"
Write-Host "アプリを入れます: $Package"
Add-AppxPackage -Path $Package
$after = Get-AppxPackage -Name "TTDeployTool"
if ($before) {
    Write-Host "TTDeployTool を $($before.Version) から $($after.Version) に更新しました。"
}
else {
    Write-Host "TTDeployTool $($after.Version) を入れました。スタートメニューの「TTDeployTool」から起動してください。"
}
