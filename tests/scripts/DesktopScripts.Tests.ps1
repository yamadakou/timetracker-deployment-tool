<#
  デスクトップアプリの配布のスクリプト（scripts/install-desktop.ps1・scripts/new-desktop-signing-certificate.ps1・
  .github/scripts/build-desktop-msix.ps1・.github/scripts/verify-desktop-install.ps1）のテスト（Pester 5 以上）。
  インストールのスクリプトは、Windows だけのコマンド（Get-AppxPackage・Add-AppxPackage・Start-Process・証明書のストア）を差し替えて流れを確かめる。

  実行: Invoke-Pester ./tests/scripts
#>

BeforeAll {
    $repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $script:Install = Join-Path $repo "scripts/install-desktop.ps1"
    $script:NewCertificate = Join-Path $repo "scripts/new-desktop-signing-certificate.ps1"
    $script:Build = Join-Path $repo ".github/scripts/build-desktop-msix.ps1"
    $script:Verify = Join-Path $repo ".github/scripts/verify-desktop-install.ps1"

    # Linux には無い Windows のコマンドを、差し替えられるように用意する
    foreach ($name in "Get-AppxPackage", "Add-AppxPackage") {
        if (-not (Get-Command $name -ErrorAction SilentlyContinue)) { Set-Item "function:global:$name" { param([string] $Name, [string] $Path, [string[]] $DependencyPath) } }
    }

    # 管理者として動かす命令（-EncodedCommand の Base64 の UTF-16）を文字に戻す
    function script:Decode([string[]] $ArgumentList) {
        $i = [Array]::IndexOf($ArgumentList, "-EncodedCommand")
        if ($i -lt 0) { return "" }
        return [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($ArgumentList[$i + 1]))
    }

    # 自己署名の証明書の公開鍵（.cer）を書く
    function script:New-Cer([string] $Path) {
        $rsa = [Security.Cryptography.RSA]::Create(2048)
        $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=TTDeployTool", $rsa,
            [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $cert = $request.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddYears(1))
        [IO.File]::WriteAllBytes($Path, $cert.Export([Security.Cryptography.X509Certificates.X509ContentType]::Cert))
        return $cert.Thumbprint
    }
}

Describe "スクリプトの形" {
    It "どれも構文の誤りが無い" {
        foreach ($path in $script:Install, $script:NewCertificate, $script:Build, $script:Verify) {
            $errors = $null
            [System.Management.Automation.Language.Parser]::ParseFile($path, [ref] $null, [ref] $errors) | Out-Null
            $errors | Should -BeNullOrEmpty -Because $path
        }
    }

    It "利用者・オーナーが Windows PowerShell 5.1 で動かすスクリプトは UTF-8 の BOM 付き（無いと日本語を読み違える）" {
        foreach ($path in $script:Install, $script:NewCertificate) {
            $bytes = [IO.File]::ReadAllBytes($path)
            ($bytes[0], $bytes[1], $bytes[2]) | Should -Be @(0xEF, 0xBB, 0xBF) -Because $path
        }
    }

    It "インストールのスクリプトは PowerShell 7 を求めない" {
        Get-Content $script:Install -Raw | Should -Not -Match "#Requires -Version 7"
    }
}

Describe "install-desktop.ps1" {
    BeforeEach {
        $script:Work = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $script:Work | Out-Null
        Copy-Item $script:Install (Join-Path $script:Work "ttdeploytool-desktop-install.ps1")
        $script:Script = Join-Path $script:Work "ttdeploytool-desktop-install.ps1"
        $script:Thumbprint = New-Cer (Join-Path $script:Work "ttdeploytool-desktop.cer")
        foreach ($v in "1.0.2", "1.0.10", "1.0.9") { Set-Content (Join-Path $script:Work "ttdeploytool-desktop-v$v.msixbundle") "x" }
        $script:Architecture = $env:PROCESSOR_ARCHITECTURE
        $script:Architecture6432 = $env:PROCESSOR_ARCHITEW6432
        $env:PROCESSOR_ARCHITEW6432 = $null
        # 証明書が入っているか（差し替えたコマンドの中から読み書きするため、スコープによらない環境変数に持つ）
        $env:TT_TEST_TRUSTED = ""
        # 証明書のストアだけ差し替え、ファイルは本物の Test-Path で確かめる
        Mock Test-Path { Microsoft.PowerShell.Management\Test-Path -Path $Path }
        Mock Test-Path { $env:TT_TEST_TRUSTED -eq "1" } -ParameterFilter { $Path -like "Cert:\LocalMachine\TrustedPeople\*" }
        Mock Start-Process { $env:TT_TEST_TRUSTED = "1" }
        # 証明書のストアの一覧（Linux には Cert: のドライブが無い。古い証明書は無いものとする）。ほかは本物の Get-ChildItem に渡す
        # （元の呼び出しの引数は $PesterBoundParameters。$PSBoundParameters は空で、引数なしの一覧になる）
        Mock Get-ChildItem { Microsoft.PowerShell.Management\Get-ChildItem @PesterBoundParameters }
        Mock Get-ChildItem { @() } -ParameterFilter { "$Path" -like "Cert:*" }
        # 本来のアーキテクチャ（レジストリ）は、テストでは環境変数 PROCESSOR_ARCHITECTURE の値にする
        Mock Get-ItemProperty { [pscustomobject] @{ PROCESSOR_ARCHITECTURE = $env:PROCESSOR_ARCHITECTURE } }
        # 万一の誤りでもリポジトリに触れないよう、テストの間はカレントフォルダーを一時フォルダーにする
        Push-Location $script:Work
        Mock Add-AppxPackage { }
        Mock Get-AppxPackage { $null }
    }

    AfterEach {
        Pop-Location
        # 一時フォルダーの中のときだけ消す
        if ($script:Work -and $script:Work.StartsWith([IO.Path]::GetTempPath())) { Remove-Item -Recurse -Force $script:Work }
        Remove-Item Env:TT_TEST_TRUSTED -ErrorAction SilentlyContinue
        $env:PROCESSOR_ARCHITECTURE = $script:Architecture
        $env:PROCESSOR_ARCHITEW6432 = $script:Architecture6432
    }

    It "証明書が入っていれば管理者の確認を出さず、版の大きいバンドルを入れる" {
        $env:TT_TEST_TRUSTED = "1"
        & $script:Script *> $null
        Should -Invoke Start-Process -Times 0
        Should -Invoke Add-AppxPackage -Times 1 -ParameterFilter { $Path -like "*ttdeploytool-desktop-v1.0.10.msixbundle" }
    }

    It "証明書が無ければ、管理者として「信頼されたユーザー」に入れてから、アプリを入れる" {
        & $script:Script *> $null
        Should -Invoke Start-Process -Times 1 -ParameterFilter { $Verb -eq "RunAs" -and (Decode $ArgumentList) -like "*'TrustedPeople', 'LocalMachine'*" }
        Should -Invoke Test-Path -ParameterFilter { $Path -eq "Cert:\LocalMachine\TrustedPeople\$($script:Thumbprint)" }
        Should -Invoke Add-AppxPackage -Times 1
    }

    It "zip の Dependencies があれば、この PC のアーキテクチャの依存するパッケージを一緒に入れる" {
        $env:TT_TEST_TRUSTED = "1"
        foreach ($f in "x64/Microsoft.WindowsAppRuntime.2.msix", "x64/Microsoft.VCLibs.x64.14.00.appx", "x64/readme.txt", "arm64/Microsoft.WindowsAppRuntime.2.msix") {
            $path = Join-Path $script:Work "Dependencies/$f"
            New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
            Set-Content $path "x"
        }
        $env:PROCESSOR_ARCHITECTURE = "AMD64"
        & $script:Script *> $null
        Should -Invoke Add-AppxPackage -Times 1 -ParameterFilter {
            $DependencyPath.Count -eq 2 -and ($DependencyPath | Where-Object { $_ -like "*x64*" }).Count -eq 2 }
        $env:PROCESSOR_ARCHITECTURE = "ARM64"
        & $script:Script *> $null
        Should -Invoke Add-AppxPackage -Times 1 -ParameterFilter {
            $DependencyPath.Count -eq 1 -and $DependencyPath[0] -like "*arm64*Microsoft.WindowsAppRuntime.2.msix" }
    }

    It "同じか新しい版が入っている依存するパッケージは渡さず、入っていないか古いものだけを渡す（使用中のフレームワークを入れ直さない）" {
        $env:TT_TEST_TRUSTED = "1"
        $env:PROCESSOR_ARCHITECTURE = "AMD64"
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $deps = Join-Path $script:Work "Dependencies/x64"
        New-Item -ItemType Directory -Force -Path $deps | Out-Null
        foreach ($p in @(@("Microsoft.VCLibs.140.00", "14.0.33519.0"), @("Microsoft.VCLibs.140.00.UWPDesktop", "14.0.33728.0"), @("Microsoft.WindowsAppRuntime.2", "2.5.1.0"))) {
            $zip = [System.IO.Compression.ZipFile]::Open((Join-Path $deps "$($p[0]).appx"), "Create")
            $writer = New-Object System.IO.StreamWriter -ArgumentList $zip.CreateEntry("AppxManifest.xml").Open()
            $writer.Write("<Package xmlns=""http://schemas.microsoft.com/appx/manifest/foundation/windows10""><Identity Name=""$($p[0])"" Version=""$($p[1])"" ProcessorArchitecture=""x64"" Publisher=""CN=Microsoft"" /></Package>")
            $writer.Dispose(); $zip.Dispose()
        }
        # VCLibs は同じ版、Windows App Runtime は新しい版が入っている。UWPDesktop は古い版（と x86 の新しい版）だけ
        Mock Get-AppxPackage { [pscustomobject] @{ Version = "14.0.33519.0"; Architecture = "X64" } } -ParameterFilter { $Name -eq "Microsoft.VCLibs.140.00" }
        Mock Get-AppxPackage { @([pscustomobject] @{ Version = "14.0.30000.0"; Architecture = "X64" }, [pscustomobject] @{ Version = "14.0.40000.0"; Architecture = "X86" }) } -ParameterFilter { $Name -eq "Microsoft.VCLibs.140.00.UWPDesktop" }
        Mock Get-AppxPackage { [pscustomobject] @{ Version = "2.7.2.0"; Architecture = "X64" } } -ParameterFilter { $Name -eq "Microsoft.WindowsAppRuntime.2" }
        $output = & $script:Script 6>&1 | Out-String
        $output | Should -Match "Microsoft.VCLibs.140.00 14.0.33519.0（x64）は、14.0.33519.0 が入っているため入れません"
        $output | Should -Match "Microsoft.WindowsAppRuntime.2 2.5.1.0（x64）は、2.7.2.0 が入っているため入れません"
        Should -Invoke Add-AppxPackage -Times 1 -ParameterFilter { $DependencyPath.Count -eq 1 -and $DependencyPath[0] -like "*Microsoft.VCLibs.140.00.UWPDesktop.appx" }
    }

    It "依存するパッケージがすべて入っていれば、依存するパッケージなしで入れる" {
        $env:TT_TEST_TRUSTED = "1"
        $env:PROCESSOR_ARCHITECTURE = "AMD64"
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $deps = Join-Path $script:Work "Dependencies/x64"
        New-Item -ItemType Directory -Force -Path $deps | Out-Null
        $zip = [System.IO.Compression.ZipFile]::Open((Join-Path $deps "Microsoft.WindowsAppRuntime.2.msix"), "Create")
        $writer = New-Object System.IO.StreamWriter -ArgumentList $zip.CreateEntry("AppxManifest.xml").Open()
        $writer.Write("<Package xmlns=""http://schemas.microsoft.com/appx/manifest/foundation/windows10""><Identity Name=""Microsoft.WindowsAppRuntime.2"" Version=""2.5.1.0"" ProcessorArchitecture=""x64"" Publisher=""CN=Microsoft"" /></Package>")
        $writer.Dispose(); $zip.Dispose()
        Mock Get-AppxPackage { [pscustomobject] @{ Version = "2.5.1.0"; Architecture = "X64" } } -ParameterFilter { $Name -eq "Microsoft.WindowsAppRuntime.2" }
        $output = & $script:Script 6>&1 | Out-String
        $output | Should -Not -Match "Dependencies.x64）がありません"
        Should -Invoke Add-AppxPackage -Times 1 -ParameterFilter { -not $DependencyPath }
    }

    It "Dependencies が無ければ、依存するパッケージなしで入れて、失敗しうることを伝える" {
        $env:TT_TEST_TRUSTED = "1"
        # arm64 の Windows で流しても、x64 として確かめる（PR #53 のレビュー）
        $env:PROCESSOR_ARCHITECTURE = "AMD64"
        $output = & $script:Script 6>&1 | Out-String
        $output | Should -Match "依存するパッケージ（Dependencies.x64）がありません"
        Should -Invoke Add-AppxPackage -Times 1 -ParameterFilter { -not $DependencyPath }
    }

    It "フォルダーの名前に「'」や連続した空白があっても、管理者として動かす命令はパスを使わず壊れない" {
        $dir = Join-Path $script:Work "O'Brien  dl"
        New-Item -ItemType Directory -Path $dir | Out-Null
        Get-ChildItem $script:Work -File | Move-Item -Destination $dir
        & (Join-Path $dir "ttdeploytool-desktop-install.ps1") *> $null
        Should -Invoke Start-Process -Times 1 -ParameterFilter {
            $command = Decode $ArgumentList
            $errors = $null
            [System.Management.Automation.Language.Parser]::ParseInput($command, [ref] $null, [ref] $errors) | Out-Null
            $errors.Count -eq 0 -and $command -notlike "*O'Brien*" -and $ArgumentList -notcontains "-Command"
        }
    }

    # Windows では CurrentUser のストアが本物の利用者のストアになり、開発者の PC の証明書を書き換えるため、HOME で一時的なストアにできる Linux・macOS だけで動かす
    # （Windows での管理者の命令は、CI の blazor-prototype-windows がインストールのスクリプトを実際に動かして確かめる。CI の e41ca2f で、Windows の scripts で失敗した）
    It "管理者として動かす命令は、同じサブジェクトの古い証明書を外して新しい証明書を入れる（ストアで確かめる）" -Skip:$IsWindows {
        # 管理者の命令を、LocalMachine の代わりに一時的な HOME の CurrentUser の TrustedPeople に向けて、別の pwsh で動かす
        # 差し替えたコマンドの中からはスコープによらない環境変数に書く
        Mock Start-Process { $env:TT_TEST_CAPTURED = Decode $ArgumentList; $env:TT_TEST_TRUSTED = "1" }
        & $script:Script *> $null
        $captured = $env:TT_TEST_CAPTURED
        Remove-Item Env:TT_TEST_CAPTURED
        $captured | Should -Not -BeNullOrEmpty
        $home2 = Join-Path $script:Work "home"
        New-Item -ItemType Directory -Path $home2 | Out-Null
        $seed = @'
$rsa = [Security.Cryptography.RSA]::Create(2048)
$req = [Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=TTDeployTool", $rsa, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
$old = $req.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddYears(1))
$rsa2 = [Security.Cryptography.RSA]::Create(2048)
$req2 = [Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=Other", $rsa2, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
$other = $req2.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddYears(1))
$s = [Security.Cryptography.X509Certificates.X509Store]::new("TrustedPeople", "CurrentUser"); $s.Open("ReadWrite")
$s.Add([Security.Cryptography.X509Certificates.X509Certificate2]::new($old.Export("Cert"))); $s.Add([Security.Cryptography.X509Certificates.X509Certificate2]::new($other.Export("Cert"))); $s.Close()
'@
        $list = '$s = [Security.Cryptography.X509Certificates.X509Store]::new("TrustedPeople", "CurrentUser"); $s.Open("ReadOnly"); $s.Certificates | ForEach-Object { "$($_.Subject)|$($_.Thumbprint)" }'
        # （このプロセスの実行ファイルは、.NET のツールとして入れた pwsh では dotnet になるため、PATH の pwsh を使う）
        $pwsh = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
        $savedHome = $env:HOME
        try {
            $env:HOME = $home2
            & $pwsh -NoProfile -Command $seed
            $before = @(& $pwsh -NoProfile -Command $list)
            $command = $captured -replace "'LocalMachine'", "'CurrentUser'"
            & $pwsh -NoProfile -EncodedCommand ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command)))
            $after = @(& $pwsh -NoProfile -Command $list)
        }
        finally {
            $env:HOME = $savedHome
        }
        $before.Count | Should -Be 2
        $after | Should -Contain "CN=TTDeployTool|$($script:Thumbprint)"
        @($after | Where-Object { $_ -like "CN=Other|*" }).Count | Should -Be 1
        @($after | Where-Object { $_ -like "CN=TTDeployTool|*" }).Count | Should -Be 1
    }

    It "証明書を作り直した後は、外す古い証明書を伝える" {
        Mock Get-ChildItem { @([pscustomobject] @{ Subject = "CN=TTDeployTool"; Thumbprint = "OLD0000000000000000000000000000000000000" }) } -ParameterFilter { "$Path" -like "Cert:*" }
        $output = & $script:Script 6>&1 | Out-String
        $output | Should -Match "前の署名の証明書（拇印 OLD0000000000000000000000000000000000000）を外します"
    }

    It "arm64 の PC では、x64 のシェル（環境変数が AMD64）から動かしても arm64 の依存するパッケージを選ぶ" {
        $env:TT_TEST_TRUSTED = "1"
        foreach ($f in "x64/Microsoft.WindowsAppRuntime.2.msix", "arm64/Microsoft.WindowsAppRuntime.2.msix") {
            $path = Join-Path $script:Work "Dependencies/$f"
            New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
            Set-Content $path "x"
        }
        $env:PROCESSOR_ARCHITECTURE = "AMD64"
        Mock Get-ItemProperty { [pscustomobject] @{ PROCESSOR_ARCHITECTURE = "ARM64" } }
        & $script:Script *> $null
        Should -Invoke Add-AppxPackage -Times 1 -ParameterFilter { $DependencyPath.Count -eq 1 -and $DependencyPath[0] -like "*arm64*" }
    }

    It "管理者の確認で断られれば、アプリを入れずに止まる" {
        Mock Start-Process { }
        { & $script:Script *> $null } | Should -Throw "*署名の証明書を入れられませんでした*"
        Should -Invoke Add-AppxPackage -Times 0
    }

    It "バンドルが無ければ止まる" {
        Remove-Item (Join-Path $script:Work "*.msixbundle")
        { & $script:Script *> $null } | Should -Throw "*msixbundle が*ありません*"
    }

    It "証明書のファイルが無ければ止まる" {
        Remove-Item (Join-Path $script:Work "ttdeploytool-desktop.cer")
        { & $script:Script *> $null } | Should -Throw "*zip を展開したフォルダーで実行してください*"
    }

    It "前の版があれば更新したと伝え、評価版があれば外し方を伝える" {
        $env:TT_TEST_TRUSTED = "1"
        Mock Get-AppxPackage { [pscustomobject] @{ Version = "1.0.1.0" } } -ParameterFilter { $Name -eq "TTDeployTool.BlazorPrototype" }
        # 入れる前は 1.0.0.0、入れた後は 1.0.10.0（Add-AppxPackage が呼ばれたかで変える）
        Mock Add-AppxPackage { $env:TT_TEST_ADDED = "1" }
        Mock Get-AppxPackage { [pscustomobject] @{ Version = $(if ($env:TT_TEST_ADDED -eq "1") { "1.0.10.0" } else { "1.0.0.0" }) } } -ParameterFilter { $Name -eq "TTDeployTool" }
        $output = & $script:Script 6>&1 | Out-String
        $output | Should -Match "評価版（TTDeployTool.BlazorPrototype）"
        Remove-Item Env:TT_TEST_ADDED
        $output | Should -Match "1.0.0.0 から 1.0.10.0 に更新しました"
    }
}
