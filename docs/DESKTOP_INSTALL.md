# デスクトップアプリのインストール

TTDeployTool のデスクトップアプリ（Windows）は、GitHub の [Releases](https://github.com/yamadakou/timetracker-deployment-tool/releases) から DL して入れます（Microsoft Store では配布しません）。アプリは TTDeployTool の自己署名の証明書で署名してあるため、最初の 1 回だけ、その証明書を Windows に「信頼されたユーザー」として入れます。

## 1. 必要なもの

| 項目 | 内容 |
|---|---|
| OS | Windows 10（1809 以降）、Windows 11。x64・arm64 |
| 権限 | 最初のインストールで証明書を入れるときだけ、管理者の確認（UAC）が出ます。アプリの追加・更新には管理者の権限は要りません |
| Microsoft Edge WebView2 ランタイム | Windows 11 と、更新している Windows 10 には入っています。無い場合は [WebView2 ランタイム](https://developer.microsoft.com/microsoft-edge/webview2/)（Evergreen）を入れてください |
| アプリの追加（サイドロード） | Windows 10 2004 以降・Windows 11 では既定で使えます。会社の PC で、管理者がアプリの追加を制限している場合は入れられません（情報システムの担当者に確認してください） |

## 2. インストール

1. [Releases](https://github.com/yamadakou/timetracker-deployment-tool/releases) の最新の版から `ttdeploytool-desktop-vX.Y.Z.zip` を DL し、右クリック →「すべて展開」で展開します。中身は次のとおりです。
   - `ttdeploytool-desktop-vX.Y.Z.msixbundle`（アプリ。x64・arm64 の両方が入っています）
   - `ttdeploytool-desktop.cer`（署名の証明書の公開鍵）
   - `ttdeploytool-desktop-install.ps1`（インストールのスクリプト）
   - `Dependencies\x64`・`Dependencies\arm64`（アプリが使う Windows App Runtime と VCLibs。PC に入っていなければ、スクリプトがアプリと一緒に入れます）
2. 展開したフォルダーで PowerShell を開き（エクスプローラーのアドレス欄に `powershell` と入れて Enter）、次を実行します。
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\ttdeploytool-desktop-install.ps1
   ```
3. 最初の 1 回だけ、「このアプリがデバイスに変更を加えることを許可しますか？」（管理者の確認）が出ます。証明書を入れるためなので「はい」を押します。
4. 「TTDeployTool X.Y.Z.0 を入れました」と出たら、スタートメニューの「**TTDeployTool**」から起動します。

スクリプトを使わずに入れる場合は、次のとおりです。
1. `ttdeploytool-desktop.cer` を右クリック →「証明書のインストール」→ 保存場所に「**ローカル コンピューター**」→「証明書をすべて次のストアに配置する」で「**信頼されたユーザー**」を選んで完了します（管理者の確認が出ます）。
2. PowerShell で、依存するパッケージと一緒にアプリを入れます（arm64 の PC では `x64` を `arm64` に）。
   ```powershell
   Add-AppxPackage -Path .\ttdeploytool-desktop-vX.Y.Z.msixbundle -DependencyPath (Get-ChildItem .\Dependencies\x64).FullName
   ```
   `.msixbundle` をダブルクリックして「インストール」でも入れられますが、Windows App Runtime が PC に無い場合は、Microsoft Store から取ってくるか失敗します（Store が使えない PC では失敗します）。

> [!NOTE]
> 証明書は「信頼されたユーザー」だけに入れてください。「信頼されたルート証明機関」に入れる必要はありません。証明書の拇印は、Releases の各版で同じです（作り直した場合は、リリースノートでお知らせします）。

## 3. 更新

新しい版の `ttdeploytool-desktop-vX.Y.Z.zip` を DL して展開し、2 と同じようにスクリプトを実行します。証明書はすでに入っているので、管理者の確認は出ません。設定・テンプレート・ジョブの記録・予定はそのまま残ります。アプリが動いている場合は、終了してから更新してください（通知領域のアイコンを右クリック →「終了」）。

## 4. 署名の証明書の準備（リポジトリの管理者。最初に 1 回だけ）

リリース（GitHub Actions の「Create Release」の検証と公開）は、リポジトリのシークレットの証明書でアプリに署名します。シークレットが無いと、検証のデスクトップアプリの手順で止まります（Release は作られません）。

1. Windows の PowerShell で、リポジトリの `scripts/new-desktop-signing-certificate.ps1` を実行します（Windows PowerShell 5.1 でも PowerShell 7 でも動きます）。
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\new-desktop-signing-certificate.ps1 -OutputDir $HOME\ttdeploytool-signing
   ```
   サブジェクトが `CN=TTDeployTool`（パッケージの発行元と同じ）で、期限が 10 年のコード署名用の証明書を作り、PFX（秘密鍵とパスワード付き）・その Base64・パスワード・公開鍵（.cer）を書き出します。
2. GitHub のリポジトリの Settings → Secrets and variables → Actions → **Secrets** に、次の 2 つを登録します。
   - `TT_DESKTOP_SIGNING_PFX`: `ttdeploytool-desktop-signing.pfx.base64.txt` の中身
   - `TT_DESKTOP_SIGNING_PASSWORD`: `ttdeploytool-desktop-signing.password.txt` の中身
3. 登録したら、`.base64.txt` と `.password.txt` を消し、PFX は安全な場所に保管します（リポジトリにコミットしない）。

署名には時刻印を付けるため、証明書の期限が切れた後も、それまでに作った版は入れられます。期限が近づいたら、または秘密鍵が漏れたおそれがあれば、証明書を作り直してシークレットを入れ替えます。そのときは、利用者が新しい `ttdeploytool-desktop.cer` を入れ直す必要があります（インストールのスクリプトが入れます）。

サインインに使うアプリ登録のクライアント ID は、リポジトリの変数（Variables）`TT_DESKTOP_CLIENT_ID` で渡します。未設定なら、既定のクライアントでサインインします。

## 5. アンインストール

「設定」→「アプリ」→「インストールされているアプリ」で「TTDeployTool」を選び、「アンインストール」を押します（PowerShell なら `Get-AppxPackage -Name TTDeployTool | Remove-AppxPackage`）。設定・ジョブの記録・診断用のログ（`%LOCALAPPDATA%\Packages\TTDeployTool_<発行元のハッシュ>\LocalState`）も消えます。Azure 上のデプロイは消えないため、不要なものは先にアプリの「デプロイの一覧」から削除してください。

証明書も外す場合は、管理者の PowerShell で次を実行します（サブジェクトが `CN=TTDeployTool` の証明書を「信頼されたユーザー」から外します）。
```powershell
Get-ChildItem Cert:\LocalMachine\TrustedPeople | Where-Object Subject -eq "CN=TTDeployTool" | Remove-Item
```

評価用に CI の成果物から入れたアプリ（ID が `TTDeployTool.BlazorPrototype` のもの）は別のアプリとして残るため、同じように「設定」→「アプリ」から外してください。

## 6. 公開の前に試す（リポジトリの管理者）

Create Release の検証（`mode=verify`）が通ると、その実行の Artifacts の `release-desktop` に、公開するものと同じ `ttdeploytool-desktop-vX.Y.Z.zip` が入ります（30 日）。DL して展開し、2 と同じ手順で入れると、公開の前に実機で確かめられます。公開（`mode=publish`）は同じ zip を Release に載せるため、検証の版を入れた PC は、公開の後に入れ直す必要はありません。
