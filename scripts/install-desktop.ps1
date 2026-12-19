<#
.SYNOPSIS
  TTDeployTool のデスクトップアプリを入れる（更新する）。リリースの ttdeploytool-desktop-install.ps1（docs/DESKTOP_INSTALL.md）。

.DESCRIPTION
  リリースの ttdeploytool-desktop-vX.Y.Z.zip を展開したフォルダーで実行する（Windows PowerShell 5.1 でも動く）。zip には次が入っている。
  - ttdeploytool-desktop-vX.Y.Z.msixbundle（アプリ。x64・arm64）
  - ttdeploytool-desktop.cer（署名の証明書の公開鍵）
  - ttdeploytool-desktop-install.ps1（このスクリプト）
  - Dependencies\x64・Dependencies\arm64（アプリが依存するフレームワークのパッケージ。Windows App Runtime・VCLibs）
  1. 署名の証明書が「信頼されたユーザー」（ローカル コンピューター）に無ければ入れる（このときだけ管理者の確認が出る。最初の 1 回だけ）。
     同じサブジェクトの古い証明書（証明書を作り直す前のもの）があれば、同じ管理者の確認で外す
  2. アプリを、この PC のアーキテクチャの依存するパッケージと一緒に入れる（依存するパッケージは、同じか新しい版が入っていれば入れ直さない）。
     前の版が入っていれば更新する（設定・ジョブの記録はそのまま）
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
    if ($found.Count -eq 0) { throw "ttdeploytool-desktop-vX.Y.Z.msixbundle が $here にありません。リリースの ttdeploytool-desktop-vX.Y.Z.zip を展開したフォルダーで実行してください。" }
    $Package = $found[0].FullName
}
if (-not $Certificate) { $Certificate = Join-Path $here "ttdeploytool-desktop.cer" }
if (-not (Test-Path $Certificate)) { throw "署名の証明書 $Certificate がありません。リリースの zip を展開したフォルダーで実行してください（ttdeploytool-desktop.cer を DL して、このスクリプトと同じフォルダーに置いても入れられます）。" }

# 1. 署名の証明書を「信頼されたユーザー」に入れる（無いときだけ。管理者の権限が要る）
$cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList (Resolve-Path $Certificate).Path
$trusted = "Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)"
if (Test-Path $trusted) {
    Write-Host "署名の証明書は入っています（$($cert.Subject)、拇印 $($cert.Thumbprint)）。"
}
else {
    Write-Host "署名の証明書（$($cert.Subject)、拇印 $($cert.Thumbprint)）を「信頼されたユーザー」に入れます。管理者の確認が出たら「はい」を押してください。"
    # 証明書を作り直した（漏洩のおそれなど）後は、同じサブジェクトの古い証明書を外してから入れる（信頼を残さないため。同じ管理者の確認で行う。PR #53 のレビュー）
    $old = @(Get-ChildItem Cert:\LocalMachine\TrustedPeople | Where-Object { $_.Subject -eq $cert.Subject -and $_.Thumbprint -ne $cert.Thumbprint })
    foreach ($o in $old) { Write-Host "前の署名の証明書（拇印 $($o.Thumbprint)）を外します。" }
    # 管理者として動く PowerShell には、ファイルのパスでなく証明書の中身（Base64）を埋め込んだ命令を、-EncodedCommand で渡す
    # （管理者のセッションからはネットワークドライブが見えない・-Command ではパスの連続した空白や「'」が壊れる。PR #53 のレビュー）
    $der = [Convert]::ToBase64String($cert.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
    $command = @"
`$ErrorActionPreference = 'Stop'
`$cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList (,[Convert]::FromBase64String('$der'))
`$store = New-Object System.Security.Cryptography.X509Certificates.X509Store -ArgumentList 'TrustedPeople', 'LocalMachine'
`$store.Open('ReadWrite')
foreach (`$old in @(`$store.Certificates)) { if (`$old.Subject -eq `$cert.Subject -and `$old.Thumbprint -ne `$cert.Thumbprint) { `$store.Remove(`$old) } }
`$store.Add(`$cert)
`$store.Close()
"@
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
    Start-Process -FilePath "powershell.exe" -Verb RunAs -Wait -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $encoded)
    if (-not (Test-Path $trusted)) { throw "署名の証明書を入れられませんでした（管理者の確認で「いいえ」を押した場合など）。もう一度実行してください。" }
    Write-Host "署名の証明書を入れました。"
}

# 2. アプリを入れる（前の版があれば更新する）
$old = Get-AppxPackage -Name "TTDeployTool.BlazorPrototype"
if ($old) {
    Write-Host "評価版（TTDeployTool.BlazorPrototype）が入っています。別のアプリとして残るため、不要なら「設定」→「アプリ」から外してください（設定・ジョブの記録は引き継ぎません）。"
}
# この PC の本来のアーキテクチャの依存するパッケージ。arm64 の PC の x64 のシェル（エミュレーション）では環境変数が AMD64 になるため、
# システムの環境変数（レジストリ）から読む。読めなければプロセスの環境変数（32 ビットのシェルでは PROCESSOR_ARCHITEW6432）。PR #53 のレビュー
$machine = $null
try {
    $machine = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment" -Name PROCESSOR_ARCHITECTURE -ErrorAction Stop).PROCESSOR_ARCHITECTURE
}
catch {
}
if (-not $machine) { $machine = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE } }
$arch = if ($machine -eq "ARM64") { "arm64" } else { "x64" }
$dependencyDir = Join-Path $here (Join-Path "Dependencies" $arch)
$dependencies = @()
if (Test-Path $dependencyDir) {
    $dependencies = @(Get-ChildItem -Path $dependencyDir -File | Where-Object { $_.Extension -in ".appx", ".msix" } | ForEach-Object { $_.FullName })
}
$before = Get-AppxPackage -Name "TTDeployTool"
Write-Host "アプリを入れます: $Package"
if ($dependencies.Count -gt 0) {
    Write-Host "依存するパッケージ（$arch）: $(($dependencies | ForEach-Object { Split-Path -Leaf $_ }) -join ', ')"
    Add-AppxPackage -Path $Package -DependencyPath $dependencies
}
else {
    Write-Host "依存するパッケージ（Dependencies\$arch）がありません。この PC に入っていなければ、入れるのに失敗します（リリースの zip を展開したフォルダーで実行してください）。"
    Add-AppxPackage -Path $Package
}
$after = Get-AppxPackage -Name "TTDeployTool"
if ($before) {
    Write-Host "TTDeployTool を $($before.Version) から $($after.Version) に更新しました。"
}
else {
    Write-Host "TTDeployTool $($after.Version) を入れました。スタートメニューの「TTDeployTool」から起動してください。"
}
