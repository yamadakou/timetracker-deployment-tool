<#
.SYNOPSIS
  デスクトップアプリの配布用のパッケージ（.msixbundle）に署名する、固定の自己署名の証明書を作る（Windows。最初に 1 回だけ）
  （docs/design/desktop/desktop-blazor-hybrid.md の 16.29、docs/DESKTOP_INSTALL.md）。

.DESCRIPTION
  サブジェクトがパッケージの発行元（CN=TTDeployTool）と同じ、コード署名用の証明書を作り、次のファイルを OutputDir に書く。
  - ttdeploytool-desktop-signing.pfx: 秘密鍵を含む（パスワード付き）。リポジトリにコミットしない。安全な場所に保管する
  - ttdeploytool-desktop-signing.pfx.base64.txt: 上の PFX を Base64 にしたもの。リポジトリのシークレット TT_DESKTOP_SIGNING_PFX に貼る
  - ttdeploytool-desktop-signing.password.txt: PFX のパスワード。シークレット TT_DESKTOP_SIGNING_PASSWORD に貼る
  - ttdeploytool-desktop.cer: 公開鍵だけ（リリースにも同じものが付く）
  シークレットに貼った後は、base64.txt と password.txt を消す。同じ証明書で署名し続ける限り、利用者は版を上げても証明書を入れ直さなくてよい。
  証明書を作り直すと、利用者は新しい .cer を入れ直す必要がある。
  作った証明書は、書き出した後に「個人」の証明書ストアから秘密鍵ごと消す（秘密鍵は PFX にだけ残る）。
  Windows PowerShell 5.1 でも日本語を読めるよう、UTF-8 の BOM 付きで保存する（tests/scripts/DesktopScripts.Tests.ps1 で確かめる）。

.EXAMPLE
  ./scripts/new-desktop-signing-certificate.ps1 -OutputDir $HOME\ttdeploytool-signing
#>
param(
    [Parameter(Mandatory)] [string] $OutputDir,
    [string] $Subject = "CN=TTDeployTool",
    [int] $Years = 10
)
$ErrorActionPreference = "Stop"

New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
# パスワードは英数字だけにする（msbuild のプロパティとして渡すため、「;」などを含めない）
$chars = [char[]] "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789"
$bytes = New-Object byte[] 32
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$password = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })

# 拡張キー使用法はコード署名（1.3.6.1.5.5.7.3.3）、基本制約は CA ではない
$cert = New-SelfSignedCertificate -Type Custom -Subject $Subject -KeyUsage DigitalSignature -KeyAlgorithm RSA -KeyLength 3072 `
    -FriendlyName "TTDeployTool desktop signing" -CertStoreLocation "Cert:\CurrentUser\My" -NotAfter (Get-Date).AddYears($Years) `
    -TextExtension @("2.5.29.37={text}1.3.6.1.5.5.7.3.3", "2.5.29.19={text}")
try {
    $pfx = Join-Path $OutputDir "ttdeploytool-desktop-signing.pfx"
    # AES256 で暗号化する（公開のときに Linux のランナーでも開き、今の証明書かを確かめるため）
    Export-PfxCertificate -Cert $cert -FilePath $pfx -Password (ConvertTo-SecureString $password -AsPlainText -Force) -CryptoAlgorithmOption AES256_SHA256 | Out-Null
    Export-Certificate -Cert $cert -FilePath (Join-Path $OutputDir "ttdeploytool-desktop.cer") | Out-Null
    [Convert]::ToBase64String([IO.File]::ReadAllBytes($pfx)) | Set-Content -NoNewline -Path (Join-Path $OutputDir "ttdeploytool-desktop-signing.pfx.base64.txt")
    $password | Set-Content -NoNewline -Path (Join-Path $OutputDir "ttdeploytool-desktop-signing.password.txt")
}
finally {
    # 証明書と一緒に秘密鍵（鍵のコンテナ）も消す（-DeleteKey が無いと、秘密鍵がパスワード無しでこの PC に残る。PR #53 のレビュー）
    Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)" -DeleteKey
}

Write-Host "証明書を作りました: $Subject（拇印 $($cert.Thumbprint)、期限 $($cert.NotAfter.ToString('yyyy-MM-dd'))）"
Write-Host "次に、GitHub のリポジトリの Settings → Secrets and variables → Actions → Secrets に登録してください:"
Write-Host "  TT_DESKTOP_SIGNING_PFX      = $(Join-Path $OutputDir 'ttdeploytool-desktop-signing.pfx.base64.txt') の中身"
Write-Host "  TT_DESKTOP_SIGNING_PASSWORD = $(Join-Path $OutputDir 'ttdeploytool-desktop-signing.password.txt') の中身"
Write-Host "登録したら、base64.txt と password.txt は消してください。PFX は安全な場所に保管してください（リポジトリにコミットしない）。"
