<#
  .github/scripts/check-msix.ps1 のテスト（Pester 5 以上）。
  一時ディレクトリに、マニフェストだけを入れた .msix と、それを入れた .msixbundle（どれも zip の形式）を作って確かめる。

  実行: Invoke-Pester ./tests/scripts
#>

BeforeAll {
    $repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $script:Check = Join-Path $repo ".github/scripts/check-msix.ps1"
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    function script:New-Manifest([string] $Arch, [string] $Version = "1.2.3.0", [string] $MinVersion = "10.0.17763.0",
                                 [string] $Family = "Windows.Desktop", [string[]] $Capabilities = @("internetClient", "runFullTrust"),
                                 [string] $Publisher = "CN=TTDeployTool", [string] $Dependency) {
        $caps = ($Capabilities | ForEach-Object {
            if ($_ -eq "runFullTrust") { "<rescap:Capability Name=""$_"" />" } else { "<Capability Name=""$_"" />" }
        }) -join ""
        $deps = if ($Dependency) { "<PackageDependency Name=""$Dependency"" MinVersion=""14.0.0.0"" Publisher=""CN=Microsoft"" />" } else { "" }
        return @"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
  xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities">
  <Identity Name="TTDeployTool" Publisher="$Publisher" Version="$Version" ProcessorArchitecture="$Arch" />
  <Dependencies><TargetDeviceFamily Name="$Family" MinVersion="$MinVersion" MaxVersionTested="10.0.26100.0" />$deps</Dependencies>
  <Capabilities>$caps</Capabilities>
</Package>
"@
    }

    # 言語のリソースのパッケージ（ResourceId があり、機能・対象 OS を持たない。.wapproj のバンドルに入る）
    function script:New-ResourceManifest([string] $Version = "1.2.3.0", [string] $Publisher = "CN=TTDeployTool") {
        return @"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10">
  <Identity Name="TTDeployTool" Publisher="$Publisher" Version="$Version" ResourceId="split.language-ja" />
  <Properties><ResourcePackage>true</ResourcePackage></Properties>
  <Resources><Resource Language="JA-JP" /></Resources>
</Package>
"@
    }

    # $Entries: zip の中の名前 → 内容（文字列）またはファイルのパス（FileInfo）
    function script:New-Zip([string] $Path, [hashtable] $Entries) {
        $zip = [System.IO.Compression.ZipFile]::Open($Path, "Create")
        try {
            foreach ($name in $Entries.Keys) {
                if ($Entries[$name] -is [System.IO.FileInfo]) {
                    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $Entries[$name].FullName, $name) | Out-Null
                } else {
                    $writer = [System.IO.StreamWriter]::new($zip.CreateEntry($name).Open())
                    $writer.Write($Entries[$name]); $writer.Dispose()
                }
            }
        } finally { $zip.Dispose() }
        return Get-Item $Path
    }

    # 各アーキテクチャの .msix（$Manifests: アーキテクチャ → マニフェスト）を、署名（AppxSignature.p7x）と一緒に .msixbundle に入れる。
    # $Bundles で置くバンドルの数、$Unsigned で署名なし、$Dependencies で Dependencies のフォルダーにも置くかを変える
    function script:New-Bundle([hashtable] $Manifests, [int] $Bundles = 1, [switch] $Unsigned, [switch] $Dependencies) {
        $dir = Join-Path $script:Work "AppPackages"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $entries = @{}
        foreach ($arch in $Manifests.Keys) {
            $entries["app_$arch.msix"] = New-Zip (Join-Path $script:Work "app_$arch.msix") @{ "AppxManifest.xml" = $Manifests[$arch] }
        }
        if (-not $Unsigned) { $entries["AppxSignature.p7x"] = "signature" }
        for ($i = 0; $i -lt $Bundles; $i++) { New-Zip (Join-Path $dir "app$i.msixbundle") $entries | Out-Null }
        if ($Dependencies) {
            $deps = New-Item -ItemType Directory -Force -Path (Join-Path $dir "Dependencies")
            New-Zip (Join-Path $deps "framework.msixbundle") @{ "x" = "x" } | Out-Null
        }
        return $dir
    }

    function script:Both([string] $Version = "1.2.3.0") { @{ x64 = (New-Manifest x64 -Version $Version); arm64 = (New-Manifest arm64 -Version $Version) } }
}

Describe "check-msix.ps1" {
    BeforeEach {
        $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $script:Work | Out-Null
    }

    AfterEach {
        Remove-Item -Recurse -Force $script:Work
    }

    It "署名した x64 と arm64 のバンドルが正しければ成功する（Dependencies のフォルダーは数えない）" {
        $dir = New-Bundle (Both) -Dependencies
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" *> $null } | Should -Not -Throw
    }

    It "依存するフレームワークのパッケージは記録に出す" {
        $dir = New-Bundle @{ x64 = (New-Manifest x64 -Dependency "Microsoft.VCLibs.140.00"); arm64 = (New-Manifest arm64) }
        $output = & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" 6>&1 | Out-String
        $output | Should -Match "依存: Microsoft.VCLibs.140.00"
    }

    It "言語のリソースのパッケージは版と発行元だけ確かめる" {
        $manifests = Both; $manifests["language-ja"] = New-ResourceManifest
        $dir = New-Bundle $manifests
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" *> $null } | Should -Not -Throw
        Remove-Item -Recurse -Force (Join-Path $script:Work "*")
        $manifests = Both; $manifests["language-ja"] = New-ResourceManifest -Version "1.2.3.4"
        $dir = New-Bundle $manifests
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*版が 1.2.3.4 です（期待: 1.2.3.0）*"
        Remove-Item -Recurse -Force (Join-Path $script:Work "*")
        $manifests = Both; $manifests["language-ja"] = New-ResourceManifest -Publisher "CN=Other"
        $dir = New-Bundle $manifests
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*発行元が CN=Other です*"
    }

    It ".msixbundle が 1 つでなければ失敗する" {
        $dir = New-Bundle (Both) -Bundles 2
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*.msixbundle が 1 つではありません（2 個）*"
        $empty = Join-Path $script:Work "empty"; New-Item -ItemType Directory $empty | Out-Null
        { & $script:Check -PackageDir $empty -ExpectedVersion "1.2.3.0" } | Should -Throw "*（0 個）*"
    }

    It "署名されていなければ失敗する" {
        $dir = New-Bundle (Both) -Unsigned
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*署名されていません*"
    }

    It "版が違えば失敗する" {
        $dir = New-Bundle (Both -Version "1.2.3.4")
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*版が 1.2.3.4 です（期待: 1.2.3.0）*"
    }

    It "発行元が違えば失敗する（指定もできる）" {
        $dir = New-Bundle @{ x64 = (New-Manifest x64 -Publisher "CN=Other"); arm64 = (New-Manifest arm64 -Publisher "CN=Other") }
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*発行元が CN=Other です（期待: CN=TTDeployTool）*"
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" -ExpectedPublisher "CN=Other" *> $null } | Should -Not -Throw
    }

    It "対象 OS が古い、または Desktop でなければ失敗する" {
        $dir = New-Bundle @{ x64 = (New-Manifest x64 -MinVersion "10.0.17134.0"); arm64 = (New-Manifest arm64) }
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*対象 OS が Windows.Desktop 10.0.17134.0 です*"
        Remove-Item -Recurse -Force (Join-Path $script:Work "*")
        $dir = New-Bundle @{ x64 = (New-Manifest x64 -Family "Windows.Universal"); arm64 = (New-Manifest arm64) }
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*対象 OS が Windows.Universal*"
    }

    It "機能が違えば失敗する" {
        $dir = New-Bundle @{ x64 = (New-Manifest x64 -Capabilities @("internetClient", "runFullTrust", "broadFileSystemAccess")); arm64 = (New-Manifest arm64) }
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*機能が broadFileSystemAccess, internetClient, runFullTrust です*"
    }

    It "x64 と arm64 がそろっていなければ失敗する" {
        $dir = New-Bundle @{ x64 = (New-Manifest x64) }
        { & $script:Check -PackageDir $dir -ExpectedVersion "1.2.3.0" } | Should -Throw "*アーキテクチャが x64 です（期待: arm64, x64）*"
    }
}
