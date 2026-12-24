# 試作の設計: デスクトップアプリを Blazor Hybrid で作り直す場合（No.79）

- 対象ブランチ: `feature/desktop-blazor-hybrid`（`feature/desktop-app` の 6123da3 から）。既存の WinUI 3 のアプリ（`src/TTDeployTool.Controller.Desktop`）とそのテスト・CI は変えず、試作は別のプロジェクトとして足す
- 関連: [`desktop-tables.md`](desktop-tables.md)（表の仕様と、WinUI.TableView の不具合・回避策。9・10 章）・[`desktop-ui-tests.md`](desktop-ui-tests.md)（UI テスト。6.2・6.3）・[`desktop-app.md`](desktop-app.md)（サインイン・通知・MSIX）・[`desktop-app-store.md`](desktop-app-store.md)
- 状況: 論点 Q1〜Q5・Q7 はオーナーの回答で推奨どおりに決定（12 章）。試作を実装し（13 章）、CI（14 章）と、移行で機能が落ちないかを CI とオーナーの実機（15 章。通知を含めすべて OK、2026-10-31）で確かめた。比較と推奨は 10 章。移るか〔Q6〕は、オーナーの判断で Blazor Hybrid 版を採用した（2026-12-17。16.27・16.28）。v1.0.1 として公開済み（16.30）
- 一次情報の確認日: 2026-10-30（出典は 11 章）
- 記録: `docs/REVIEW_ISSUES.md` の No.79

## 1. 目的と範囲
WinUI 3 + WinUI.TableView 1.5.1 の表は、部品の不具合・制限のために回避策を重ねてきた（2 章）。画面を Blazor Hybrid（.NET の Razor コンポーネントを、アプリの中の WebView2 に描く作り）で作り直した場合に、**安定性・UX・テストのしやすさが上がるか**を、1〜2 日の試作で判断する。

| 項目 | 試作でやること | やらないこと |
|---|---|---|
| 画面 | デプロイの一覧の 1 画面と、行のダブルクリックを確かめるためのジョブの一覧（今のアプリでダブルクリックを使うのはジョブの一覧だけ。ダブルクリックで実行状況の画面を開く代わりに、試作では詳細の区画を出す）。データは Fixtures のモック（`FixtureGateway`・`FixtureSamples`。サインインなし、本物の Azure に届かない） | ウィザード・削除・予定など、ほかの画面 |
| 判断の部分 | 今の `Desktop.Core`（ViewModel・`TableFilters`・`TableLayout`・`TableRows`/`TableRules`・`TextFilterInput`）をそのまま使う | Core の作り直し |
| Windows との連携 | WAM のウィンドウのハンドル・通知領域・Windows の通知・StartupTask・MSIX を、文書と小さなコード（CI の windows ランナーでのビルド）で確かめる（8 章） | 実機・本物の Azure でのサインイン、Store への提出、評価版（Desktop Preview）、Desktop System Test |
| テスト | 画面の部品の単体テスト（bUnit）と、ブラウザーでの操作のテスト（Playwright）。新しいコードは行・分岐（C1）とも 100% | 網羅率を測れない Windows のホストの部分は、今の `Desktop` と同じく対象外（小さく保つ） |
| 結論 | WinUI 3 のまま続ける場合と移る場合の比較（10 章）と推奨 | 本番のアプリの置き換え（判断の後に別に計画する） |

## 2. 今の課題と、Blazor Hybrid で消えるもの
`desktop-tables.md` の 9・10 章の回避策の多くは、表の部品（WinUI.TableView）の中の作りが原因である。Blazor Hybrid では、表は HTML の `<table>` になり、部品の中の見えない処理（後から実行される選択・スクロール・見出しの作り直し）が無くなる。

| # | 今の課題（desktop-tables.md） | 原因 | Blazor Hybrid では |
|---|---|---|---|
| 1 | テンプレートの列が初期値で `CanSort`/`CanFilter`=false（10.5） | 部品の初期値 | 消える。見出しのボタンは自分で描く |
| 2 | 右端の列の境目をつかめない・星の幅の計算がチェックボックスの列を無視（10.6） | 部品の幅の計算 | 消える。幅は CSS（`table-layout: fixed` と最後の列の `auto`）で決まる |
| 3 | `CellsHorizontalOffset` が一時的に NaN になり、GridLength の例外でアプリが落ちた（10.7） | 部品の配置の途中の値 | 消える。余白の列（`TableRules.SpacerWidth`）も要らなくなる |
| 4 | 読み取り専用の表で、セルのダブルクリックが処理済みになる | 部品のイベントの扱い | 消える。行の `@ondblclick` |
| 5 | `Columns.Move` で `HeaderControl` が外れ、幅の変更が届かない（10.8） | 部品の見出しの作り直し | 消える。列の順序は Core の `TableLayout` の並びで描き直すだけ |
| 6 | `ScrollRowIntoView` の範囲外の例外（10.3.1。`KnownUiErrors` で握りつぶしている） | 部品の後から実行する処理 | 消える（後から実行される処理を持たない） |
| 7 | 見出しが UI Automation の木に出ず、キーボードのフォーカスも当たらない（9.1） | 部品の作り | 良くなる見込み。見出しを `<button>` にすれば Tab で届き、`aria-sort` で読み上げられる（WebView2 は Edge と同じ UI Automation の木を出す。試作で確かめる） |
| 8 | 日本語の変換の途中で絞り込まれる（10.5 #7） | 入力欄とイベント | 同じく対処が要る。`compositionstart`/`compositionend` で待つ（Core の `TextFilterInput` をそのまま使う） |
| 9 | ▽ のメニューの中・見出しのドラッグ・6 行の表示が UI テストで届きにくい（10.7） | UI Automation の木に出ない | 良くなる見込み。DOM なので Playwright でセレクターから届き、ドラッグ・キーボード・変換中の入力（CDP の `Input.imeSetComposition`）も合成できる |

新しく生まれる課題は、WebView2 の分のメモリと起動時間、WebView2 Runtime の有無、Windows との連携をホスト（WPF など）に置くことによる作り直し、HTML と CSS で Windows らしい見た目に寄せる手間である（8・10 章）。

## 3. 論点 Q1: ホスト（BlazorWebView を置くアプリの枠）
Blazor Hybrid の BlazorWebView は、.NET MAUI・WPF・Windows Forms の 3 つに用意されている（出典 1）。WinUI 3 に直接置く公式の部品は無い（MAUI の Windows 版が WinUI 3 の上で動く）。

| 案 | 内容 | メリット | デメリット |
|---|---|---|---|
| **A（推奨）** | **WPF の BlazorWebView**（`Microsoft.AspNetCore.Components.WebView.Wpf` 10.0.120。`net10.0-windows10.0.19041.0`。.NET 10 から `WebView2CompositionControl` を使う、出典 2）。窓・通知領域・WAM のハンドルは WPF、画面は Razor | WPF は成熟しており、ホストの部分が小さい（窓 1 つ）。MAUI のワークロードが要らず、CI のビルドが `dotnet build` で済む見込み。WAM のハンドルは `WindowInteropHelper` で取れる（出典 6）。Windows App SDK は WPF からも使える（通知・単一インスタンス。出典 8） | MSIX は、公式には「Windows Application Packaging Project（.wapproj）」でまとめる（単一プロジェクトの MSIX は WinUI 向け、出典 9）。今のリリースのワークフロー（単一プロジェクトの MSIX・バンドル）を作り直す。通知領域は `H.NotifyIcon.Wpf` に替える |
| B | **.NET MAUI の BlazorWebView**（Windows だけを対象にする） | Windows 版は WinUI 3 と単一プロジェクトの MSIX の上で動くため、今の MSIX・Store の流れ、`AppNotificationService`・`StartupTaskService`・`H.NotifyIcon.WinUI` をほぼそのまま使える | MAUI の層（ワークロード・ハンドラー・窓の管理）が増え、その不具合も受ける。窓を通知領域にしまう・ハンドルを取るには WinUI のネイティブの窓まで降りる。CI に MAUI のワークロードの導入が要る。WinUI 3 の上に乗るため、WinUI の起動の問題（Windows App SDK の版の組み合わせ）は残る |
| C | Windows Forms の BlazorWebView | 最も軽い | 高 DPI・見た目の扱いが WPF より手間。WPF より得るものが無い |

推奨は A。理由は、試作の目的が「安定性」であり、画面の層を WinUI 3 から外したときの効果を最も単純な形で確かめられるため。MSIX の作り（.wapproj）は試作の CI で確かめる（8 章）。B は、A の MSIX で詰まった場合の代わりとして残す。

## 4. 論点 Q2: 表の部品
どの部品でも、並べ替え・絞り込み・ページ・列の配置・コピーの**決まりは Core が持つ**（今の WinUI でも、TableView の内蔵の並べ替え・絞り込みを止めて Core を呼んでいる）。部品の内蔵の機能を止めて Core を呼ぶ形は、2 章の #1・#5 と同じ「部品の作りとのずれ」をまた生む。

| 案 | 内容・ライセンス | メリット | デメリット |
|---|---|---|---|
| **A（推奨）** | **自作の HTML の表のコンポーネント**（`<table>`・`<thead>` の `<button>`・`<input type=checkbox>`。幅のつまみと見出しのドラッグは、小さな JavaScript のモジュール〔数十行〕か HTML のドラッグのイベント） | Core がすべての決まりを持つため、表は「Core の `Rows`・`TableLayout.Current`・`Filters` を描くだけ」になる。部品の中の見えない処理が無く、2 章の不具合の種類が生まれない。依存が増えない。DOM が単純で、bUnit・Playwright で確かめやすい | 幅のつまみ・ドラッグでの順序・▽ のポップアップ・キーボードの操作を自分で書く（試作の 1 日の大半）。見た目（Windows らしさ）を CSS で整える |
| B | **FluentUI Blazor の `FluentDataGrid`**（`Microsoft.FluentUI.AspNetCore.Components` 5.0.1、MIT） | Microsoft の Fluent の見た目。列の幅（`ResizableColumns`。WCAG 2.2 のための 1 回で幅を変える UI もある）・ドラッグでの順序（`ReorderableColumns`）・行のダブルクリック（`OnRowDoubleClick`）・ページ（`Pagination`）がある（出典 4） | 幅は「保存されない」と API 文書にあり、保存と復元は自分で結ぶ。並べ替えは部品の `GridSort`（3 回目で既定の順に戻す作りは、部品の動きを止めて Core に任せる）。5.0 は出て間もない大きな版 |
| C | **MudBlazor の `MudDataGrid`**（9.12.0、MIT） | 並べ替えの 3 つ目の状態（`AllowUnsorted`）・幅（`ColumnResizeMode`）・ドラッグでの順序（`DragDropColumnReordering`）・複数選択（`MultiSelection`）・絞り込み（`FilterMode`）がそろう（出典 4） | Material Design の見た目で、Windows のアプリとして浮く。絞り込みは部品の決まり（Core の ▽ の値と件数・日付の範囲と別物）で、止めて自作の ▽ を出す |
| D | **Radzen Blazor の `RadzenDataGrid`**（12.1.8、MIT） | 幅（`AllowColumnResize`）・順序（`AllowColumnReorder`）・列の配置の保存（`Settings`/`SettingsChanged`）・行のダブルクリック（`RowDoubleClick`）・複数選択がそろい、機能が最も多い（出典 4） | 機能が多い分、部品の決まり（絞り込み・並べ替え・設定の形）と Core の決まりの二重持ちになる。テーマが独自 |
| E | **QuickGrid**（`Microsoft.AspNetCore.Components.QuickGrid` 10.0.14、MIT） | ASP.NET Core に入っている。軽い | 列の幅の変更・ドラッグでの順序・複数選択が無く、Microsoft Learn に「ドラッグでの列の順序などを足す予定は無い」とある（出典 3）。今回の仕様を満たさない |

推奨は A。今回の仕様（Q1〜Q7 で決めた表）は、決まりがすでに Core にあり、部品に求めるのは描くことと入力を Core に渡すことだけのため。B〜D は機能が多いが、どれも「内蔵の決まりを止めて Core を呼ぶ」作りになり、WinUI.TableView と同じ種類のずれ（内蔵の処理が Core の前に一瞬動く、など）を持ち込む。見た目は、FluentUI の CSS の色と文字の決まり（デザイントークン）だけを借りる形も、実装の段階で選べる。

## 5. 論点 Q3: Core の ViewModel との結び方
Core の ViewModel は `ObservableObject`（`INotifyPropertyChanged`）・`ObservableCollection`・`AsyncCommand` で、WinUI の `x:Bind` から使っている。Blazor は、状態が変わったことを `StateHasChanged` で知らせて描き直す。

| 案 | 内容 | メリット | デメリット |
|---|---|---|---|
| **A（推奨）** | 薄い基底のコンポーネント（例: `ViewModelComponent<TViewModel>`）が、`PropertyChanged`・`CollectionChanged`・`TableFilters.Changed` を購読し、`InvokeAsync(StateHasChanged)` で描き直す。ボタンは `AsyncCommand.ExecuteAsync`・`CanExecute` をそのまま呼ぶ。購読は `Dispose` で外す | Core を変えずに使え、WinUI 3 の画面と同じ ViewModel を両方から使える（移行の途中も並べて動かせる）。基底のコンポーネントは小さく、bUnit で 100% にできる | 変わるたびに画面全体を描き直すと遅くなるため、表の行は `@key` を付け、コンポーネントを行・見出しに分ける |
| B | Blazor 向けに状態を作り直す（Fluxor などの状態の管理、または Razor の中に状態を持つ） | Blazor の作法に沿う | Core（単体テストで 100%）を作り直すことになり、移行の費用が大きい。試作の目的から外れる |
| C | MVVM のライブラリ（ReactiveUI.Blazor・CommunityToolkit.Mvvm など）を足す | 結び付けの書き方が短くなる | 依存が増える。A の基底のコンポーネントで足りる |

スレッド: WPF の BlazorWebView では、コンポーネントの描き直しは WPF の UI のスレッドで行う（`Dispatcher`）。Core の `JobQueue` の 1 秒ごとの更新など、別のスレッドからの変更は `InvokeAsync` で UI のスレッドに戻す（A の基底のコンポーネントが行う）。

## 6. 論点 Q4: テストの方法
Razor のコンポーネントは Windows に依存しない（`net10.0` の Razor のクラスライブラリにできる）。そのため、画面の部品のテストを **Linux でも**動かせる。

| 案 | 内容 | メリット | デメリット |
|---|---|---|---|
| **A（推奨）** | 3 段にする。① **bUnit**（2.13.3、MIT。xUnit v3 で使う）で、コンポーネントの描画とイベント（見出しを押す・チェック・入力・変換の開始と終了・ダブルクリック）を確かめる。`TTDeployTool.sln` に入れ、今の `build` ジョブ（と Linux）で動く。行・分岐 100% をここで取る。② **Playwright**（`Microsoft.Playwright`。MIT。リポジトリの System Test と同じ 1.56.0 を使う。最新は 1.64.1）で、同じコンポーネントをテスト用の小さな ASP.NET Core のホスト（Blazor Server。モックのデータ）に載せ、Chromium で実際のマウス・キーボード・ドラッグ・変換中の入力（CDP）・CSS の効き（6 行で切れる・右端の列の幅）を確かめる。Linux の CI で動く。③ Windows のランナーで、WPF のホストを `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--remote-debugging-port=<port>` で起動し、Playwright の `ConnectOverCDPAsync` で WebView2 につなぐ少数のテスト（起動・表が出る・WAM のハンドルが取れる、出典 5・7） | 画面の判断の多くが bUnit で速く確かめられる（今は FlaUI の UI テストでしか確かめられない部分）。② は本物のブラウザーのエンジン（WebView2 と同じ Chromium 系）で、FlaUI より速く安定した操作ができる。③ で WebView2 の中でも同じに動くことを確かめる | テストの段が 3 つになる。② は Edge の WebView2 そのものではない（③ で補う）。WebView2 の CDP の接続は、Playwright の文書の例が Node.js で、.NET の手順は自分で書く |
| B | ① bUnit と、今と同じ FlaUI の UI テスト（WebView2 の中身は UI Automation の木に出る） | 今の UI テストの作りと道具を引き継げる | FlaUI からの DOM の操作は、UI Automation の木を通すため遅く、ドラッグ・変換中の入力の合成は今と同じく難しい |
| C | ① bUnit だけ | 最も簡単 | CSS（幅・6 行・ツールチップ）・ドラッグ・本物の入力を確かめられない |

## 7. 論点 Q5: 試作のプロジェクトの構成と CI
既存のプロジェクト・テスト・CI のジョブは変えず、次を足す（案。名前は実装で変えてよい）。

| プロジェクト | 中身 | 対象 | 入れる場所 |
|---|---|---|---|
| `src/TTDeployTool.Controller.Desktop.Blazor` | Razor のクラスライブラリ（`Microsoft.NET.Sdk.Razor`・`net10.0`）。デプロイの一覧の画面・表のコンポーネント・基底のコンポーネント・小さな JavaScript（幅のつまみ・クリップボードは .NET 側の `IClipboardService` を使う） | Linux・Windows | `TTDeployTool.sln` |
| `src/TTDeployTool.Controller.Desktop.Blazor.Wpf` | WPF のホスト（`net10.0-windows10.0.19041.0`・`UseWPF`）。窓・BlazorWebView・モックの組み立て（`Fixtures` を参照）・WAM のハンドルの取得の確認・通知領域の確認 | Windows | `TTDeployTool.Desktop.slnx`（試作のジョブでだけビルド） |
| `src/TTDeployTool.Controller.Desktop.Blazor.Package` | MSIX の確認用の .wapproj（8 章の確認。Q1 が A のとき） | Windows | 同上 |
| `tests/TTDeployTool.Controller.Desktop.Blazor.Tests` | bUnit のテスト（行・分岐 100%） | Linux・Windows | `TTDeployTool.sln` |
| `tests/TTDeployTool.Controller.Desktop.Blazor.BrowserTests` | Playwright のテスト（② はテスト用のホスト、③ は WPF のホストに CDP でつなぐ） | ② Linux、③ Windows | 試作のジョブ |

CI（`ci.yml`）には、試作用のジョブ `blazor-prototype`（ubuntu: ② の Playwright）と `blazor-prototype-windows`（windows: WPF のホストのビルド・.wapproj での MSIX の作成・③）を足す。既存の `build`・`desktop`・`desktop-ui` ジョブは変えない（① の bUnit は `TTDeployTool.sln` に入るため、`build` ジョブで走る）。試作をやめるときは、ジョブとプロジェクトを消すだけで元に戻る。

## 8. Windows との連携の実現性
文書での見立てと、試作で確かめる方法。実機と本物の Azure は使わない。

| 項目 | 今の実装（`src/TTDeployTool.Controller.Desktop/Services`） | WPF のホスト（Q1 の A）での見立て | 試作での確かめ方 |
|---|---|---|---|
| WAM のサインイン | `InteractiveBrowserCredentialBrokerOptions(hwnd)`（Azure.Identity.Broker 1.7.0）に WinUI の窓のハンドル | MSAL の文書は、WAM には親の窓のハンドルが必須で、WPF のハンドルの取り方（`WindowInteropHelper(window).Handle`）を案内している（出典 6）。`WamSignInService` はハンドルを受け取るだけなので、そのまま使える | ホストで `WindowInteropHelper` のハンドルを取り、`InteractiveBrowserCredentialBrokerOptions` を作るところまで（トークンは取らない）を CI のビルドと起動で確かめる |
| Windows の通知 | `AppNotificationManager`（Windows App SDK） | Windows App SDK は WPF からも使える（出典 8）。パッケージの登録（マニフェストの `toastNotificationActivation`・`comServer`）は今と同じ（出典 10） | .wapproj のマニフェストに同じ登録を入れ、ビルドが通ることを確かめる（通知を出すのは実機） |
| サインイン時の起動 | `Windows.ApplicationModel.StartupTask`（パッケージの ID が要る） | MSIX にすれば同じ API が使える（`net10.0-windows10.0.19041.0` で WinRT の API を呼べる） | .wapproj のマニフェストに `StartupTask` を入れ、ビルドで確かめる |
| 通知領域 | `H.NotifyIcon.WinUI` 2.4.1 | 同じ作者の `H.NotifyIcon.Wpf` 2.4.1（MIT） | ホストに置き、ビルドで確かめる |
| 1 つだけ起動 | `AppInstance`（Windows App SDK）。`Program.cs` | WPF からも使える（Windows App SDK）。または名前付きの Mutex | 試作では扱わない（移行の計画で決める） |
| パスワードの暗号化 | DPAPI（`ProtectedData`） | UI に依らないため、そのまま使える | 確かめる必要なし |
| MSIX・Store | 単一プロジェクトの MSIX（`EnableMsixTooling`）。x64・arm64 のバンドル | 単一プロジェクトの MSIX は、公式には WinUI 向け（出典 9）。WPF は .wapproj でまとめる。CI では `msbuild` で作る（今の `desktop` ジョブと同じ道具） | 試作のジョブで、.wapproj から未署名の MSIX（x64）を作れることを確かめる。バンドルと Store への提出は試作では行わない |
| WebView2 Runtime | 要らない | 要る。Windows 11 には OS に含まれ、Windows 10 もほとんどの PC に入っている。入っていない PC への対応（案内か、App Installer の依存の指定）が要る（出典 7） | 起動時に Runtime が無いときの案内を、ホストに置く（`CoreWebView2Environment.GetAvailableBrowserVersionString`）。CI の windows ランナーには入っている |
| メモリと起動時間 | WinUI 3 のみ | WebView2 のプロセス（ブラウザー・描画・GPU など）の分が増える | CI の windows ランナーで、起動から表が出るまでの時間と、アプリと `msedgewebview2.exe` のプロセスの合計のメモリ（Working Set）を、今の WinUI 3 のアプリ（モックのビルド）と同じ手順で測り、10 章に書く（ランナーの値は目安） |

## 9. 確かめる UX と、HTML での作り
仕様は `desktop-tables.md`（Q1〜Q7、10 章）のとおり。どれも決まりは Core にあり、画面は描くことと入力を渡すことだけを行う。

| UX | 作り（Blazor） | Core | 確かめるテスト |
|---|---|---|---|
| 見出しでの並べ替え（3 回で既定の順・並べ替えない列） | 見出しの `<button>`（`aria-sort`）。並べ替えない列（「ジョブ」）はボタンにしない | `SortBy`・`ClearSort`・`CanSortBy` | bUnit・Playwright |
| 見出しの絞り込み（▽） | 見出しの右の ▽ の `<button>` から、値の一覧（チェック・検索・件数）のポップアップ | `TableFilters.ValuesOf`・`SetValues`・`ClearValues` | bUnit・Playwright |
| 含む文字（変換の途中で絞り込まない） | `compositionstart`/`compositionend`（Blazor の独自のイベント）と `input` を `TextFilterInput` に渡し、0.4 秒のタイマーは `System.Threading.Timer`・`TimeProvider` | `TextFilterInput` | bUnit（イベント）・Playwright（CDP の `Input.imeSetComposition` で変換中を合成） |
| 20 件ずつのページ | 表の下のページの切り替え・件数の選択 | `PageSize`・`PreviousPageCommand`・`NextPageCommand`・`PageText` | bUnit |
| 列の幅と順序の変更・保存・初期値に戻す | 見出しの右端のつまみ（ポインターのイベント。JavaScript）・見出しのドラッグ（HTML のドラッグのイベント）。`<colgroup>` の幅は `TableLayout.Current` から描く。チェックボックスの列は左端に固定 | `TableLayout.Current`・`Save`・`Reset` | bUnit（並び・幅の描画）・Playwright（ドラッグ） |
| 右端の列が残りの幅いっぱい | `table-layout: fixed`、最後の列だけ幅を指定せず `min-width`。表がウィンドウより広いときは表の区画だけ横にスクロール | — | Playwright（ウィンドウの幅を変えて測る） |
| 6 行で切れる表示とツールチップ | `-webkit-line-clamp: 6`。切れたとき（`scrollHeight > clientHeight`）だけ `title` を付ける（小さな JavaScript） | `TableRules` のツールチップの決まり | Playwright |
| セルのコピー・選んだ行の TSV・Markdown | 右クリックのメニュー（自作）と Ctrl+C（Shift で見出しつき）。クリップボードは .NET 側の `IClipboardService` | `TableRows.CopyText`・`CopyMarkdown`・`TableRules.Target` | bUnit（モックの `IClipboardService`） |
| 左上のチェックボックス | 見出しの左端の `<input type=checkbox>`（今のページの行を選ぶ・外す。一部を選んでいるときは `indeterminate`） | `SetSelection`・`TableSelection` | bUnit・Playwright |
| 行のダブルクリック（ジョブの一覧） | 行の `@ondblclick`（今の WinUI では、そのジョブの実行状況の画面を開く。試作では詳細の区画を出す） | `JobListViewModel` | bUnit・Playwright |
| キーボード（2 章 #7） | 見出しのボタン・▽・チェックボックスは Tab で届く。幅は見出しのボタンにフォーカスがあるときの Alt+←/→ など（試作で決める） | — | Playwright |

## 10. 比較（試作の結果から。2026-10-30）
数字は CI の windows ランナー（run 41109148255・41110302673 の 2 回）の値で、実機とは違う（目安）。WinUI 3 は今のアプリの UI テストのモックのビルド（最初の画面〔サインイン〕まで）、Blazor Hybrid は試作（モックでサインインし、デプロイの一覧を 20 行出した後）。

| 観点 | WinUI 3 のまま続ける | Blazor Hybrid（WPF のホスト）に移る | 評価 |
|---|---|---|---|
| 安定性 | WinUI.TableView の中の不具合を回避策で抑えている（2 章の 6 件。うち 1 件は例外を握りつぶして続ける）。部品の版を上げるたびに確かめ直す | 表の中の見えない処理が無く、2 章の不具合の種類が生まれない。試作では、画面の側の回避策は 0 件。WebView2 Runtime の自動更新による変化は受ける | **移る方が良い** |
| UX | 表計算に近い操作は TableView の範囲。見出しにキーボードで届かない。▽ の中・右クリックの操作は FlaUI でも届きにくい | 9 章の UX をすべて作れた。見出しに Tab で届き、Enter で並べ替え、Alt+←/→ で幅、Alt+Shift+←/→ で順序を変えられる（今の画面より良い）。見た目は CSS で Windows 11 の色と文字に寄せたが、WinUI の部品（日付の選択・ダイアログなど）と同じにはならない | 表は**移る方が良い**。ほかの画面の見た目は、作ってから判断 |
| テストのしやすさ | 画面の側は単体テストが届かず、FlaUI の UI テスト（Windows・MSIX の導入が要る・遅い・ドラッグや変換中の入力の合成が難しい） | 画面の部品の単体テスト（bUnit 31 件、約 3 秒、Linux）で行・分岐とも 100%。ブラウザーでの本物の入力のテスト（Playwright 11 件、約 40 秒、Linux）で、ドラッグ・変換中の入力・6 行の表示・ツールチップ・右クリックまで確かめた。WebView2 の中のテスト（1 件、約 10 秒）も CDP でつながった | **移る方が良い** |
| 起動 | 窓が出るまで 1.9〜2.5 秒 | 窓が出るまで 0.6〜0.7 秒（パッケージにしない）・0.5〜0.8 秒（MSIX）。起動から表が出るまで 3.6〜5.6 秒（WebView2 に CDP でつなぐ時間を含む） | 同等（窓は早いが、画面が出るまでは WebView2 の起動を待つ） |
| メモリ | 1 プロセス。Working Set 156 MB・プライベート 49 MB | 7 プロセス（アプリと msedgewebview2.exe 6 つ）。Working Set 446〜465 MB・プライベート 145〜153 MB（Working Set には Edge と共有する部分を含む） | **WinUI 3 の方が少ない**（プライベートで約 100 MB 多い） |
| Windows との連携 | 実装済み | 今のアプリが Windows に頼る機能をすべて、今の実装のファイルのまま（またはほぼそのまま）使えた（15 章）。通知は CI のランナーでは確かめられず、オーナーの実機（Windows 11）で、出す・押してウィンドウが出る・終わった後に押して起動する、まで確かめた（15.2） | **機能は落ちない** |
| 配布 | 単一プロジェクトの MSIX・x64 と arm64 のバンドル・Store への提出の流れができている | .wapproj で MSIX にまとめ、導入して動いた（x64 だけ。124 MB。.NET と Windows App SDK を含む自己完結）。arm64・バンドル・Store への提出は作り直しと確認が要る。WebView2 Runtime（Windows 11 は OS に含まれる）が要る | WinUI 3 の方が手間が無い |
| 移行の費用（見込み） | なし | 画面の書き直し（`MainWindow.xaml` 715 行・ウィザードなど 9 画面。表の部品は試作のものを使う）3〜5 日、ホスト・MSIX・リリースのワークフロー 2〜3 日、UI テストを Playwright に置き換え 2〜3 日。Core（ViewModel と単体テスト）はそのまま | 約 2 週間 |
| リスク | TableView の新しい不具合。Microsoft の TableView は実験版（desktop-tables.md の 9.2） | メモリ、通知、arm64 と Store、WAM の窓が前に出るか（実機）、WebView2 の無い Windows 10 の PC | — |

### 10.1 推奨
**Blazor Hybrid（WPF のホスト）に移る**ことを勧める。理由は、今いちばん手間がかかっている表の不具合と、画面の側を自動で確かめられないことの 2 つが、どちらも作りから無くなるため（試作で、回避策 0 件・画面の部品の網羅率 100%・本物の入力のテストが Linux で動く、を確かめた）。メモリが約 100 MB 増えることは、常駐するアプリとしては受け入れられる範囲と考える（オーナーの判断）。

移る前に確かめること（どれも移ると決めた後の最初の作業とする）:
1. 通知: ✔ オーナーの実機で、今の `AppNotificationService`（Windows App SDK）のまま、出す・押してウィンドウが出る・終わった後に押して起動する、を確かめた（15.2。代わりの OS の通知の API も動いた）
2. 実機: 日本語の変換中の入力・サインイン時の起動・2 つ目の起動は ✔（15.2）。WAM のサインインの窓がアプリの前に出ること（試作はサインインしないため未確認）と、移った後の画面の見た目は、移行の実機の確認（`desktop-app-check.md` と同じ）で確かめる
3. 配布: .wapproj での arm64 とバンドル、Store への提出の形（`desktop-app-store.md` の流れの作り直し）

WinUI 3 のまま続ける場合は、Microsoft の TableView の安定版が出たら乗り換えを検討する（desktop-tables.md の 9.2）。

## 11. 出典（2026-10-30 に確認）
1. Microsoft Learn「ASP.NET Core Blazor Hybrid」（.NET 10 版。BlazorWebView は .NET MAUI・WPF・Windows Forms。コンポーネントはアプリの中で動き、WebAssembly は使わない）https://learn.microsoft.com/aspnet/core/blazor/hybrid/
2. Microsoft Learn「Build a Windows Presentation Foundation (WPF) Blazor app」（`Microsoft.AspNetCore.Components.WebView.Wpf`、SDK は `Microsoft.NET.Sdk.Razor`、.NET 10 では `WebView2CompositionControl` に替わったため TFM に Windows 10 の版を付ける）https://learn.microsoft.com/aspnet/core/blazor/hybrid/tutorials/wpf
3. Microsoft Learn「ASP.NET Core Blazor QuickGrid component」（ドラッグでの列の順序などを足す予定は無い）https://learn.microsoft.com/aspnet/core/blazor/components/quickgrid
4. 各部品の NuGet のパッケージ（版・公開日・ライセンス）と、パッケージに入っている API 文書（XML ドキュメント）: `Microsoft.FluentUI.AspNetCore.Components` 5.0.1（2026-10-14、MIT）、`MudBlazor` 9.12.0（2026-10-29、MIT）、`Radzen.Blazor` 12.1.8（2026-10-28、MIT）、`Microsoft.AspNetCore.Components.QuickGrid` 10.0.14（2026-10-25、MIT）、`bunit` 2.13.3（2026-10-25、MIT）、`Microsoft.Playwright` 1.64.1（2026-10-22、MIT）、`H.NotifyIcon.Wpf` 2.4.1（MIT）。https://www.nuget.org/
5. Playwright「WebView2」（`--remote-debugging-port` と `connectOverCDP`。並べて動かすときは `WEBVIEW2_USER_DATA_FOLDER` を分ける）https://playwright.dev/docs/webview2
6. Microsoft Learn「Using MSAL.NET with Web Account Manager (WAM)」（親の窓のハンドルが必須。WPF などは「Retrieve a window handle (HWND)」を見る）https://learn.microsoft.com/entra/msal/dotnet/acquiring-tokens/desktop-mobile/wam
7. Microsoft Learn「Distribute your app and the WebView2 Runtime」（Windows 11 には Evergreen Runtime が含まれる。Windows 10 もほとんどに入っている。App Installer では依存として指定できる）https://learn.microsoft.com/microsoft-edge/webview2/concepts/distribution ／「Automate and test WebView2 apps with Microsoft Edge WebDriver」（`--remote-debugging-port` での接続）https://learn.microsoft.com/microsoft-edge/webview2/how-to/webdriver
8. Microsoft Learn「Use the Windows App SDK in an existing project」（WPF・WinForms・Win32 から使える）https://learn.microsoft.com/windows/apps/windows-app-sdk/use-windows-app-sdk-in-existing-project
9. Microsoft Learn「Package your app using single-project MSIX」（対象は WinUI のテンプレート。WinUI でない desktop アプリは Windows Application Packaging Project）https://learn.microsoft.com/windows/apps/windows-app-sdk/single-project-msix
10. Microsoft Learn「Quickstart: Send and Handle App Notifications」（マニフェストの `toastNotificationActivation`・`comServer`）https://learn.microsoft.com/windows/apps/develop/notifications/app-notifications/app-notifications-quickstart
11. Microsoft Learn「Use browser developer tools with ASP.NET Core Blazor Hybrid」（`AddBlazorWebViewDeveloperTools`、Ctrl+Shift+I）https://learn.microsoft.com/aspnet/core/blazor/hybrid/developer-tools

## 12. 決定事項（オーナーの回答、2026-10-30）
| No. | 論点 | 決定 |
|---|---|---|
| Q1 | ホスト（3 章） | **A: WPF の BlazorWebView**（推奨どおり） |
| Q2 | 表の部品（4 章） | **A: 自作の HTML の表**（推奨どおり） |
| Q3 | Core の ViewModel との結び方（5 章） | **A: 薄い基底のコンポーネント**（推奨どおり） |
| Q4 | テストの方法（6 章） | **A: bUnit・Playwright〔テスト用のホスト〕・WebView2 への CDP の接続**（推奨どおり） |
| Q5 | 試作のプロジェクトの構成と CI（7 章） | **7 章の案**（推奨どおり） |
| Q6 | WinUI 3 のまま続けるか、Blazor Hybrid に移るか（10 章） | Blazor Hybrid〔WPF のホスト〕に移る（推奨どおり。10.1。オーナーの判断、2026-12-17。16.27・16.28） |
| Q7 | 試作に本物の Azure でのシステムテストを作るか | **A: 今は作らない**（推奨どおり。2026-10-30）。試作の判断（表の安定性・UX・テストのしやすさ）は Azure を使わずに確かめられたため。移ると決めたら、本番の画面を作るときに `AzureUiTests`（計画・実行・状態の確認・削除。`desktop-ui-tests.md` の 6.1 の P1〜P4）を、WebView2 に CDP でつなぐ Playwright のテストに置き換え、`desktop-system-test.yml` で動かす（10.1 の移る前に確かめることの次に行う） |

## 13. 試作の作り（2026-10-30）
| プロジェクト | 中身 |
|---|---|
| `src/TTDeployTool.Controller.Desktop.Blazor`（`net10.0`。`TTDeployTool.sln`） | `Watcher`・`ViewModelComponent`（Q3）。表: `DataTable<TRow, TItem>`（見出しのボタン・▽・つまみ・ドラッグ・チェックボックス・右クリックのメニュー・Ctrl+C）・`FilterPopup`（▽ の値と件数・探す・並べ替え）・`FilterBar`・`TextFilterBox`・`Pager`。決まり: `HtmlTableRules`（3 回で既定の順・列の移動と幅・右端の列の幅・左上のチェックボックスの状態）。画面: `DeploymentsPage`・`JobsPage`・`PrototypeApp`。`PrototypeSession`（Fixtures のモックで `MainViewModel` を組み立て、サインインして一覧を読む）。JavaScript は `wwwroot/table.js`（約 70 行: つまみのドラッグ・Alt+矢印・6 行で切れたときのツールチップ・変換の始まりと終わり・入力欄への書き戻し）、見た目は `wwwroot/app.css`（Windows 11 の色と文字に寄せる。ダークモード対応） |
| `src/TTDeployTool.Controller.Desktop.Blazor.Wpf`（Windows） | 窓・BlazorWebView・通知領域（`H.NotifyIcon.Wpf`）・WPF のクリップボード。WinUI 3 のアプリの `WamSignInService`・`AppNotificationService`・`StartupTaskService`・`DpapiSecretProtector` を**ファイルを変えずにリンクして**ビルドする。`--check <ファイル>`（MSIX ではアプリのデータの `check-request`）で、Windows との連携を確かめて JSON に書く（`IntegrationCheck`。トークンは取らない） |
| `src/TTDeployTool.Controller.Desktop.Blazor.Package` | .wapproj と、試作用のマニフェスト（名前 `TTDeployTool.BlazorPrototype`。通知の起動とサインイン時の起動は本番と同じ登録） |
| `tests/TTDeployTool.Controller.Desktop.Blazor.Tests`（`TTDeployTool.sln`） | bUnit（2.13.3）のテスト 31 件。対象のプロジェクトの行・分岐とも 100%（coverlet。CI の `blazor-prototype` ジョブで、100% でなければ失敗にする） |
| `tests/TTDeployTool.Controller.Desktop.Blazor.TestHost` | テスト用のホスト（Blazor Server。プリレンダーしない。コピーした文字を `/test/clipboard` で返す） |
| `tests/TTDeployTool.Controller.Desktop.Blazor.BrowserTests` | ② `BrowserHostTests` 11 件（Linux の Chromium）・③ `WebView2Tests` 1 件（Windows。WPF のホストに CDP でつなぐ） |
| CI（`ci.yml`） | `blazor-prototype`（ubuntu: 網羅率・②）と `blazor-prototype-windows`（windows: WPF のビルド・連携の確認〔パッケージにしない・MSIX〕・③・.wapproj の MSIX の作成と導入・起動時間とメモリ〔`.github/scripts/measure-desktop-app.ps1`。WinUI 3 のアプリのモックのビルドと同じ手順〕）。既存のジョブは変えない |

### 13.1 作って分かったこと
| 項目 | 内容 |
|---|---|
| 日本語の変換中の入力 | 入力欄を Blazor の値の結び付け（`value="@text"` と `@oninput`）にすると、打つたびに描き直しで入力欄に値を入れ直すため、変換が切れるおそれがある。試作では値を結び付けず（最初の値だけ）、Core の文字が外から変わったとき（「絞り込みをすべて外す」）だけ JavaScript で入れる。変換の始まりと終わりは `compositionstart`/`compositionend` を JavaScript で受け、Core の `TextFilterInput` に渡す（WinUI の画面と同じ決まり）。Playwright で、CDP の `Input.imeSetComposition`（変換中）・`Input.insertText`（確定）で確かめた（変換中は 1.2 秒待っても絞り込まず、文字とフォーカスはそのまま。確定の 0.4 秒後に絞り込み、続けて打てる） |
| Alt+← | WebView（Chromium）では「戻る」に当たるため、見出しの Alt+矢印は JavaScript で止める（`preventDefault`） |
| つまみ | 見出しの右端からはみ出すと、隣の見出し（`position: sticky` の重なり）の下に隠れてつかめなかった（Playwright で分かった）。見出しの内側に置いた |
| 右端の列 | 幅を指定しない列に残りを配る HTML の表の決まり（`table-layout: fixed`）で、「右端の列が残りの幅いっぱい・最小の幅は初期の幅」が CSS だけでできる。右端の列を動かしたら、新しい右端の列が伸び、動かした列は最小の幅になる（WinUI の余白の列・`CellsHorizontalOffset` の扱いが要らない） |
| 見出し | すべてボタン（並べ替えない列は Tab で届く文字）で、`aria-sort` を持つ。Tab で見出しと ▽ に届き、Enter で並べ替え・▽ を開ける（WinUI.TableView では届かなかった） |
| JavaScript からの呼び出し | つまみ・Alt+矢印は `[JSInvokable]` の .NET のメソッドを呼ぶだけで、判断は .NET 側（bUnit で確かめる）。JavaScript の行は網羅率の対象にしていない（Playwright で操作として確かめる） |
| 決まりの場所 | 並べ替え・絞り込み・ページ・列の配置の保存・コピーの文字は、すべて今の Core のまま使えた（Core は 1 行も変えていない）。足した決まりは `HtmlTableRules`（3 回で既定の順・列の移動など）だけ |

## 14. 試作の結果（CI、2026-10-30）
| 確かめたこと | 結果 | 出典 |
|---|---|---|
| 画面の部品の単体テスト（bUnit） | ✔ 31 件。`TTDeployTool.Controller.Desktop.Blazor` の行・分岐とも 100%（Debug・Release。CI の `blazor-prototype` で 100% 未満なら失敗） | run 41104713974 以降 |
| ブラウザーでの本物の入力（Playwright、Linux） | ✔ 11 件: 見出しの 3 回の並べ替えと並べ替えない列・▽（クリック・探す）・含む文字（変換中は絞り込まない・確定の後に絞り込みフォーカスはそのまま・外すと入力欄も空）・20 件ずつのページ・つまみのドラッグでの幅と見出しのドラッグでの順序と起動し直し・初期値に戻す・キーボード（Tab・Enter・Alt+矢印・Esc）・右端の列が残りの幅いっぱいと狭い窓での横のスクロール・6 行で切れる表示とツールチップ・セル・TSV・Markdown のコピー・左上のチェックボックス（一部の印）・行のダブルクリック | 同上 |
| WebView2 の中（Playwright を CDP でつなぐ、Windows） | ✔ 1 件: 表・並べ替え・含む文字（フォーカス）・キーボードでの幅・Ctrl+C（WPF のクリップボード）。CDP のポートは `BlazorWebViewInitializing` で渡す（環境変数 `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS` では開かなかった） | run 41107829426 |
| Windows との連携（パッケージにしない／MSIX） | 窓のハンドル ✔／✔、WAM のサインインの実装（`WamSignInService`・`InteractiveBrowserCredentialBrokerOptions(hwnd)`）✔／✔、WebView2 Runtime 155.0.4283.62、通知領域 ✔／✔、DPAPI ✔／✔、サインイン時の起動 Unavailable（パッケージが要る）／**Disabled（使える）**、通知 `IsSupported` false／**false（要確認）**、表 20 行／20 行 | run 41109148255 |
| MSIX（.wapproj） | ✔ msbuild で作成・署名・導入・起動できた（x64、124 MB）。CI の全ジョブ成功は run 41110302673。ビルドで `wwwroot` を出力に置くこと、参照のライブラリを win-x64 でも復元することが要った | run 41109148255・41110302673 |
| 起動時間とメモリ | 10 章の表 | run 41109148255・41110302673 |

### 14.1 試作で分かった Windows の部分の注意
| 項目 | 内容 |
|---|---|
| Windows App SDK と WebView2 | WPF のプロジェクトに Windows App SDK を足すと、WebView2 のパッケージが WinUI 用の参照（CsWinRT の projection）だけになり、BlazorWebView が起動時に `Microsoft.Web.WebView2.Wpf` を読めず落ちた。`WebView2EnableCsWinRTProjection=false` で直る（`Microsoft.Web.WebView2` の build/Common.targets） |
| CDP のポート | 試作のテストだけ、環境変数 `TT_BLAZOR_CDP_PORT` で `BlazorWebViewInitializing` に `--remote-debugging-port` を渡す（本番のビルドには入れない作りにする） |
| 通知 | `AppNotificationManager.IsSupported()` が MSIX でも false だった。後で、これはプッシュ通知の判定と分かった（15.1） |

## 15. 移行で機能が落ちないかの確認（オーナーの依頼、2026-10-30）
今の WinUI 3 のアプリが Windows に頼っている機能（`Program.cs`・`App.xaml.cs`・`MainWindow.xaml.cs`・`Services`）を洗い出し、WPF のホストに同じ作りで組み込んで、CI の windows ランナーで確かめた（`IntegrationCheck`。run 41143495748・41144332794・41145241322。実機の操作・本物の Azure は使わない）。

| 機能 | 今の WinUI 3 の作り | WPF のホストでの作り | 結果（パッケージにしない／MSIX） |
|---|---|---|---|
| 1 つだけ起動し、2 つ目の起動を渡す | `AppInstance.FindOrRegisterForKey`・`RedirectActivationToAsync`（Program.cs） | 同じ（Program.cs をほぼそのまま。WPF の Main を自分で書く） | MSIX: ✔ 2 つ目が 1 つ目に渡り、隠したウィンドウが出て、2 つ目は終わる |
| 閉じると隠れて通知領域に残る・通知領域のメニュー（開く・終了） | `AppWindow.Closing` で取り消して `Hide`・`H.NotifyIcon.WinUI` | `Window.Closing` で取り消して `Hide`・`H.NotifyIcon.Wpf` の `ContextMenu` | ✔／✔ |
| サインイン時の起動（登録・状態） | `StartupTaskService`（WinRT の `StartupTask`） | 同じファイル | パッケージが要る（Unavailable）／✔ 無効 → 有効 → 無効にできた |
| 起動の種類（サインイン時の起動か） | `AppInstance.GetActivatedEventArgs().Kind` | 同じ | ✔ Launch を読めた（サインイン時の起動そのものは実機） |
| WAM のサインイン | `WamSignInService`（窓のハンドル） | 同じファイル（`WindowInteropHelper`） | ✔／✔（トークンは取っていない。サインインの窓が前に出るかは実機） |
| Windows の通知を出す・許可の状態 | `AppNotificationService`（Windows App SDK の `AppNotificationManager`） | 同じファイル | CI では確かめられない（15.1）。**実機で ✔**（15.2） |
| 通知を押してウィンドウを出す | `NotificationInvoked`・`Register` を起動の種類を読む前に | 同じ順 | CI では確かめられない。**実機で ✔**（動いているとき・終わった後とも。15.2） |
| フォルダーの選択 | WinRT の `FolderPicker`（窓のハンドル） | WPF の `OpenFolderDialog`（.NET 8 以降） | ✔ 作れる（選ぶ操作は人） |
| 確認のダイアログ | WinUI の `ContentDialog` | 画面（Razor）のダイアログか WPF の `MessageBox`（作るのは移行のとき） | Windows に頼らない |
| クリップボード | WinRT の `Clipboard`（履歴に残さない） | WPF の `Clipboard`（試作）。WinRT のものも WPF から使える | ✔（WebView2 のテストの Ctrl+C） |
| 既定のアプリで開く | `Process.Start`（UseShellExecute） | 同じ | Windows の API は同じ |
| 予定のパスワードの暗号化 | `DpapiSecretProtector` | 同じファイル | ✔／✔ |
| Store の更新の確認 | `StoreContext`・`InitializeWithWindow` | 同じ呼び方 | 呼べる（Store から入れていないため、誤りで 0 件の扱い。WinUI のアプリも同じく誤りを無視する） |
| アプリのデータのフォルダー | `ApplicationData.Current.LocalFolder`（パッケージ） | 同じ | ✔ MSIX で LocalState |

### 15.1 通知の結果と見立て
| 確かめたこと | パッケージにしない | MSIX |
|---|---|---|
| Windows App SDK の `AppNotificationManager.Default.Setting` | Unsupported | Unsupported（`WindowsPackageType=MSIX` でビルドしても同じ） |
| OS の通知の API（WinRT の `ToastNotificationManager.CreateToastNotifier().Setting`） | 使えない（パッケージの ID が無い） | **Enabled** |
| 通知を出す（`AppNotificationService.Show`）・通知センターに入ったか（`GetAllAsync`） | 例外は出ない・読めない（NullReferenceException） | 同じ |
| 通知を UI Automation で押す | 通知が画面に出ない | 同じ |
| ランナー | Windows Server 2025 Datacenter。通知を出すシェルのプロセス（ShellExperienceHost など）が無い | — |

- **IsSupported の読み違い**: 14 章で見た `AppNotificationManager.IsSupported()` は、Microsoft Learn によると**プッシュ通知**の API が使えるかを返すもので（出典 12）、ローカルの通知（今のアプリが使うもの）の判定ではなかった
- ランナーには通知を画面に出す仕組みが無いため、通知を出して押す流れは CI では確かめられない（WinUI 3 のアプリでも同じで、今は UI テストで通知をモックにしている）。OS の API ではこのアプリの通知は許可されている（Enabled）ので、Windows App SDK の `Unsupported` がランナーのためか、WPF のホストの作りのためかは、ここでは分けられない
- WinUI 3 のアプリでは、同じ `AppNotificationService`（自己完結の Windows App SDK）で、オーナーの実機で通知が出て押せることを確かめている（REVIEW_ISSUES の No.61 など）
- 実機で使えなかった場合の代わり: OS の通知の API（WinRT の `ToastNotificationManager`）は MSIX の WPF のホストで Enabled だったため、`INotificationService` をこの API で作り直せる（押したときの起動は、マニフェストの `toastNotificationActivation` と COM の受け口を自分で受ける）

### 15.2 実機での確認（オーナーの判断で案 A。2026-10-31 に確認）
試作の MSIX（CI の成果物 `ttdeploytool-blazor-prototype-msix`、run 41147397707。その実行だけの証明書で署名し、公開鍵の `.cer` を添えた）をオーナーの PC（Windows 11）に入れ、通知領域の確認のメニュー（`ManualCheck`）で確かめた。手順は [`desktop-blazor-hybrid-check.md`](desktop-blazor-hybrid-check.md) の 3 章。**オーナーの回答: 1〜10 すべて OK**。

| # | 確かめたこと | 結果 |
|---|---|---|
| 1・6 | 通知の許可の状態（Windows App SDK と OS の通知の API） | ✔ |
| 2 | 閉じると隠れて通知領域に残る | ✔ |
| 3・4 | 今のアプリと同じ通知（Windows App SDK）が出て、押すとウィンドウが出て引数（`job=job-manual&page=status`）を受け取る | ✔ |
| 5 | 代わりの OS の通知の API の通知が出て、押すとウィンドウが出る | ✔ |
| 7 | アプリを終えた後に通知を押すと、アプリが起動する | ✔ |
| 8 | サインイン時の起動を有効にし、サインインし直すと起動し、起動の種類が StartupTask。無効に戻せる | ✔ |
| 9 | 2 つ目の起動が 1 つ目に渡る | ✔ |
| 10 | 日本語の変換中は絞り込まず、確定の後に絞り込み、続けて打てる | ✔ |

- 結論: WPF のホストでも、今の通知の実装（Windows App SDK）をそのまま使える。CI での `Unsupported` は、ランナー（Windows Server 2025）に通知の仕組みが無いためだった（15.1 の見立てどおり）。代わりの作りは要らない
- これで、今のアプリが Windows に頼る機能のうち、移行で落ちるものは見つからなかった。残るのは、WAM のサインインの窓が前に出ること（試作はサインインしない）と、移った後の見た目で、移行の実機の確認で確かめる

出典 12: Microsoft Learn「AppNotificationManager.IsSupported Method」（Windows App SDK 2.0。プッシュ通知の API が使えるか。自己完結のアプリでは Singleton パッケージへの依存に注意）https://learn.microsoft.com/windows/windows-app-sdk/api/winrt/microsoft.windows.appnotifications.appnotificationmanager.issupported（2026-10-30 に確認）

## 16. WinUI 3 版と同じ機能の実装（オーナーの依頼、2026-10-31）
オーナーの依頼「Blazor Hybrid 版に、今の WinUI 3 版と同じ機能を実装する」。進め方はオーナーの回答（すべて推奨どおり）:

| 論点 | 決定 |
|---|---|
| 作る場所 | 試作のプロジェクト（`Desktop.Blazor`・`Desktop.Blazor.Wpf`・`Desktop.Blazor.Package`）を育てる。WinUI 3 のアプリ・テスト・CI はそのまま並べて残す |
| モック | Fixtures のモックは、テスト用のビルド（`/p:UiTestMock=true`）・テスト用のホスト・画面の単体テストだけで使う（WinUI 3 のアプリと同じ） |
| UI テスト | WinUI 3 版の UI テスト（`CiUiTests`・`MockUiTests`・`MockInputTests`・`MockSystemTests`）を、同じ内容で Playwright に移す |
| リリース | `release.yml`・評価版（Desktop Preview）は今回は変えない（Store に出すのは WinUI 3 のアプリのまま） |

### 16.1 作り
- **画面（`Desktop.Blazor`。Razor Class Library、Linux でビルドとテスト）**: WinUI 3 のアプリの `MainWindow.xaml` の画面を、同じ Core の ViewModel（`MainViewModel` とその子。Core は変えない）で作り直した。名前（`data-id`）は WinUI の AutomationId と同じ（例: `Nav.Deployments`・`Deployments.Load`・`Delete.ConfirmAppName`・`Job.Title`）
  - `Shell/DesktopShell.razor`: 画面の根。上の帯（Store の更新・終わっていないジョブ）、左のメニュー（サインインするまでデプロイの一覧・新しくデプロイは押せない。設定は下に離す）、Core の `Pages` の名前での画面の切り替え（`NavigationRequested` で、メニューに無い実行状況・削除・まとめての削除も開く）、確かめるダイアログ
  - `Shell/DesktopSession.cs`: 画面とホストが共有する状態（`MainViewModel`・ダイアログ・クリップボード・Store の更新があるか）。始めの処理（`StartAsync`）は 1 回だけで、ホストが中身を決める（サインイン時の起動では `StartAsync(atStartup: true)`）
  - `Shell/BlazorDialogService.cs`・`ConfirmDialog.razor`: `IDialogService` の確かめるダイアログ（既定のボタンは「キャンセル」・Esc でキャンセル。WinUI の ContentDialog と同じ）。フォルダーの選択はホストの部品（WPF の `OpenFolderDialog`）
  - `Screens/`: サインイン・新しくデプロイ（① 対象〜⑤ 確認と実行、完了の表示）・デプロイの一覧（まとめての期限・グループ・削除、1 行の詳細とパスワード）・削除・まとめての削除・実行状況・ジョブの一覧（サインインするまで操作は押せない。詳細とダブルクリックで実行状況）・Dry-run・設定（同時に実行する数・Windows との連携・診断用のログ）
  - `Components/`: 入力欄（日本語の変換を切らないよう、描き直しで値を入れ直さない。13.1）・チェックボックス・一覧から選ぶ・日付と時刻・コマンドのボタン（押せるかは `CanExecute`）・処理中の表示・誤りと注意の帯・ジョブの表示（進み具合・ログ・取り消し・一時停止・再開・停止・予定の変更）
- **WPF のホスト（`Desktop.Blazor.Wpf`）**: WinUI 3 のアプリの `App.xaml.cs`・`MainWindow.xaml.cs` と同じ部品と動き
  - 診断用のログ（`DiagnosticLog`。Azure SDK のイベントと処理されなかった例外）、通知を押したときの受け口（そのジョブを開く）、単一起動と 2 つ目の起動の受け渡し（`Program.cs`）
  - `MainViewModel` の部品: WAM のサインイン・Azure・通知・サインイン時の起動・DPAPI・クリップボード（履歴とほかの PC に残さない）は WinUI 3 のアプリのファイルをそのままリンク。既定のアプリで開く（`SystemLauncher`）は同じ中身をホストに置いた（WinUI のファイルは ContentDialog と同じファイルにあるため）
  - 閉じたとき: Core の `RequestClose` で、終わっていないジョブか期限のあるデプロイがあれば隠して通知領域に残り、無ければ終了する。通知領域のアイコンは、押すと開き、メニューは「開く」「終了」（終了は `ConfirmExitAsync` で確かめる）、ツールチップはジョブの状況
  - Windows のサインイン時に起動されたら、ウィンドウを出さずに始めの処理だけ動かす（`DesktopSession.StartAsync` は 1 回だけのため、後で通知領域から開くと同じ状態の画面を描く）
  - Store の更新の確認は、上の帯に出す
  - テスト用のビルド（`/p:UiTestMock=true`）だけ `FixtureApp`（Fixtures のモックで `MainViewModel` を組み立てる。WinUI 3 のアプリの `UITEST_MOCK` と同じ部品）を使い、環境変数 `TT_BLAZOR_DATA_DIRECTORY` でアプリのデータのフォルダーを変えられる
  - 試作の確認のメニュー（`ManualCheck`）は、実機の確認が終わったため外した（15.2）。CI の連携の確認（`IntegrationCheck`）は残し、「表の行」の代わりに「画面の根が出たか」・閉じたときの判断・通知領域から出せるかを確かめる
- **テスト用のホスト（`Desktop.Blazor.TestHost`）**: WPF のホストのテスト用のビルドと同じ部品（`FixtureApp`・`DiagnosticLog`）で、`DesktopShell` を Blazor Server で出す。`/test/clipboard`（最後にコピーした文字）と `/test/close`（閉じたときの Core の判断）をテストに返す

### 16.2 テスト
| テスト | 中身 | 件数 |
|---|---|---|
| bUnit（`Desktop.Blazor.Tests`） | 画面の根・各画面・部品。モックの `MainViewModel` で、入力が Core に届くことと表示を確かめる | 67 件。`Desktop.Blazor` の行・分岐とも 100%（CI の閾値） |
| Playwright（`BrowserHostTests`） | 表の UX（9 章。▽・ドラッグ・6 行・変換中の入力・キーボード・コピー） | 11 件（ジョブのダブルクリックは、実行状況の画面を開くように変えた） |
| Playwright（`UiTests/`） | WinUI 3 版の UI テストと同じ内容（下の表）と、予定の時刻の入力（16.4） | 27 件 |
| WebView2（`WebView2Tests`） | WPF のホストのテスト用のビルドを CDP で操作（モックでサインインし、表・並べ替え・絞り込み・幅・コピー） | 1 件（Windows の CI） |
| 連携の確認（`IntegrationCheck`） | 15 章のもの（MSIX と、パッケージにしない exe） | CI |

WinUI 3 版の UI テストとの対応（名前は同じ。中身の違い）:
- `CiUiTests`（10 件）: 「ウィンドウの題とログ」はページの題とログのフォルダー、「閉じてもジョブが無ければ確かめない」は `/test/close` が Exit を返すこと（ウィンドウを閉じる動きは、WPF のホストの `OnClosing` が同じ Core の判断を使う）。「2 つ目の起動」はブラウザーでは確かめられないため移さず、WPF のホストの MSIX の連携の確認（`reactivations`）で確かめる
- `MockUiTests`（3 件）・`MockSystemTests`（4 件）: 同じ。起動し直しは、テスト用のホストを同じデータのフォルダーで起動し直す
- `MockInputTests`（4 件）: 同じ。ただし、右端の列は残りの幅いっぱいのまま、つまみで最小の幅を変える（WinUI 版は右隣の余白の列の左の端でつかむ）。左のメニューを畳む操作は無いため、ウィンドウを広くした

### 16.3 CI
- `blazor-prototype`（ubuntu）: bUnit の行・分岐 100% と、Playwright の `BrowserHostTests` と `UiTests/`（`WebView2Tests` を除くすべて）
- `blazor-prototype-windows`: 本番のビルドで連携の確認・MSIX、テスト用のビルド（`/p:UiTestMock=true`。別のフォルダー）で WebView2 のテストと計測（比べる相手の WinUI 3 のアプリもモックのビルド）
- 本物の Azure でのシステムテストは、Q7 のとおりまだ作らない（移ると決めたら `AzureUiTests` を置き換える）
- 結果（run 41202310595、2026-10-31）: 全ジョブ成功（WinUI 3 のアプリの `desktop`・`desktop-ui` を含む）。連携の確認は、パッケージにしない exe と MSIX のどちらも画面の根が出て、閉じたときの判断は Exit（ジョブが無い）、通知領域から出せる。MSIX でサインイン時の起動の登録と解除・2 つ目の起動の受け渡し（ウィンドウが出る）も可。通知はランナーに仕組みが無く Unavailable（15.1・15.2 のとおり、実機では OK）。WebView2 のテスト（テスト用のビルド）は成功し、起動から画面の根まで 6.3 秒・モックでサインインして表まで 6.8 秒（CDP の接続を含む）。計測: Blazor の窓 0.9 秒・プライベート 142 MB、WinUI 3 は 1.4 秒・50 MB（目安）

### 16.4 オーナーの確認で見つかった不具合（2026-10-31）
| 不具合 | 原因 | 直し方 |
|---|---|---|
| ジョブの一覧で予定を変えると、指定した時刻にならない（前の時刻のまま。削除・まとめての削除・新しくデプロイの予定の時刻も同じ） | Blazor の JavaScript（`blazor.web.js`・`blazor.webview.js`）は、時刻の欄の change の値に秒を付けて渡す（"23:35" → "23:35:00"）。`DateTimeInput` は "HH:mm" だけを読んでいたため、選んだ時刻を無視していた。bUnit は JavaScript を通らないため、テストで分からなかった | "HH:mm:ss" と "HH:mm" を読む |
| キーボードで分を打つと、2 桁目を捨てることがある（「34」と打つと「03」） | 1 桁目の change で Core の値が変わり、描き直しで欄に値を入れ直すと、ブラウザーの欄が打っている途中の桁を捨てる（入力欄の日本語の変換と同じ種類の問題。13.1） | 日付と時刻の欄も、描き直しで値を入れ直さず、Core の値が外から変わったときだけ JavaScript で入れる |

- テスト: Playwright の `UiTests/ScheduleInputTests`（ジョブの予定の変更と、削除の予定で、キーボードで打った時刻になる。今の時刻・今日の 00:00 は断る。6 件。直す前の読み方に戻すと 6 件とも失敗する）。bUnit は、ブラウザーと同じく秒の付いた値を渡し、打った値を書き戻さないことと、外からの変更を入れることを確かめる
- オーナーの質問（今の時刻・過去の時刻でもエラーにならない）: 仕様では、今と同じ時刻・今より前は「今より後にしてください」で断る（`ScheduleInput.Error`）。エラーにならなかったのは上の不具合で、選んだ時刻が届かず、前の（未来の）時刻で確かめていたため
- 境界値の単体テスト（オーナーの依頼）: 予定の時刻は分まで（秒は 0）で、今より後だけを受け付ける。今の 1 分前・今と同じ分・1 分後を、今が分の始め・途中・終わりの場合で、時刻を止めて確かめる
  - Core の `ScheduleBoundaryTests`（22 件）: `ScheduleInput`、日をまたぐ場合、ジョブの一覧の「選んだジョブの予定を変える」、デプロイの「予定に追加」（押す前の理由の表示と、押しても登録しないこと）
  - bUnit の `ScheduleBoundaryScreenTests`（10 件）: ジョブの一覧と削除の画面の欄から、ブラウザーと同じ秒の付いた値で入れる（bUnit は 67 件、行・分岐とも 100%）
- 見つかった食い違いと対応（オーナーの判断で案 A。2026-10-31）: 実行状況の画面のジョブ 1 件の「予定を変える」（`JobViewModel.RescheduleCommand`）は、今より前の時刻も受け付け、予定はすぐ実行になっていた（ジョブの一覧のまとめての変更や「予定に追加」と違う）。他と同じく断るようにした
  - Core は WinUI 3 版（`feature/desktop-app` のコミット 7028972、No.80）に揃えた（オーナーの判断で案 A。WinUI 3 版のセッションと行き違いで別の形に直していたため、元のブランチの形にした）: 今以前の判断と文は `ScheduleInput.ErrorOf`、`JobQueue.Reschedule` が断って理由を返し（変えたら null。予定・状態・変更日時を変えない）、理由は `JobViewModel.RescheduleMessage`。Core とそのテストは `feature/desktop-app` と同じ（違うのは Blazor 版で足した `FixtureApp.cs` だけ）
  - 画面: Blazor 版はジョブの表示（`JobView`）の「予定を変える」の下に理由を出す（`Job.RescheduleMessage`。WinUI 3 版の AutomationId と同じ）
  - テスト: Core の `ScheduleBoundaryTests` は WinUI 3 版のもの（ジョブ 1 件の変更の境界・削除とまとめての削除の理由の表示を含む）。bUnit の `ScheduleBoundaryScreenTests` にジョブの表示の境界（5 件）を足した（15 件。bUnit は 72 件、行・分岐とも 100%）。Playwright の `MockSystemTests` に、WinUI 3 版に足された「どの画面でも今の時刻を断る」を移した（削除の画面・ジョブの一覧・実行状況の画面）
  - 注意: 削除の画面の予定の時刻は Core に 1 つだけあり、別のデプロイの削除を開いても前の値が残る（今までの動き）。そのため、上のテストは、別のデプロイを予定に追加する前に時刻を入れ直す（WinUI 3 版の同じテストはこのために CI で失敗しており〔run 41213571067〕、WinUI 3 版のセッションに伝えた）

### 16.5 残り
- Q6（移るか）は、この時点ではオーナーの判断待ち（その後、2026-12-17 に採用が決まり、16.27・16.28 で対応した）。移ると決めたら、リリース（`release.yml`）・評価版（Desktop Preview）を WPF のホストの MSIX に替え、パッケージの名前（今は `TTDeployTool.BlazorPrototype`）とアプリのデータのフォルダーを本番のものにし、`AzureUiTests` を WebView2 への CDP のテストに置き換える
- 実機での確認（WAM のサインインの窓が前に出ること・見た目）は、移ると決めた後の評価版で行う

### 16.6 実機での確認（オーナーの PC。手順は `desktop-blazor-hybrid-check.md`、MSIX は run 41305776294）
| 項目 | # | 結果 | 日付 |
|---|---|---|---|
| サインイン: 最初の起動で WAM の窓が TTDeployTool の前に出る。通知領域から終了し、次の起動でサインインした状態に戻る | 1〜2 | ✔ | 2026-11-01 |
| デプロイの一覧: 表の並べ替え・絞り込み・幅と順序（起動し直しても残る・初期値に戻す）、パスワードの表示とコピー（クリップボードの履歴に残らない）、状態を確認、URL を開く | 3〜7 | ✔ | 2026-11-01 |

実機の確認で見つかったこと（2026-11-01）:
- 利用可能期限が 11/1 のデプロイで、11/1 に「利用可能期限は明日までです」と通知した。「前日」の通知を期限まで 24 時間を切ってから出しており、期限が 23:59:59 のため実質当日の通知で、題も食い違っていた（設計書 `desktop-jobs.md` の「3 日前と前日に通知」〔D7〕とも違う）。Core の `ExpiryWatcher` を直した（オーナーの判断で案 B）: 「前日」は期限日（PC の時刻帯）の前の日の 0:00 から出し、題は期限日と今日の日付の差で「今日までです」「明日までです」「近づいています」にする。次の確認の時刻も前日の 0:00 に合わせる。前日に動いていなければ、当日の起動で「今日まで」を出す
- テスト: Core の `ExpiryWatcherTests` に境界値（3 日前の直前と直後・前日の 0:00 と 23:59:59・当日の 0:00 と期限の直前・期限の時刻ちょうど・期限が 23:59:59 でない場合・前日の 0:00 に合わせた次の確認と、当日に出し直さないこと）を足した。直す前の作りでは 5 件が失敗する
- Core を揃えるため、直すのはこのブランチだけにし（オーナーの判断で案 1）、WinUI 3 版のセッションに同じコミットの Core の部分を取り込むよう頼んだ
- 見出しで Alt+Shift+→ を 2 回続けて押すと、2 回目は元の列でなく、移動前に右隣にあった列が動き、元の順序に戻った。表を描き直すとき、見出し・列・セルを位置で描き直していたため、フォーカスが同じ位置（右隣にあった列）に残っていた。列の名前で描き分け（`@key`）、動かした列の見出しにフォーカスを戻すようにした（Playwright の `BrowserHostTests` に続けて押す場合を足した。直す前の作りでは失敗する）。Alt+→（幅）と Alt+Shift+←/→（1 回）は実機で動いた
- 見出しのドラッグで列の順序を変えられない（ジョブの一覧・デプロイの一覧）。ブラウザーの標準のドラッグ（HTML5 のドラッグ＆ドロップ）が、WPF のホストの WebView2 では働いていないと見ている（同じ見出しのつまみ〔ポインターのイベント〕の幅の変更は動く。CI の Playwright は OS を通さずにドラッグを送るため、通っていた）。オーナーの判断で案 A（2026-11-02）: 見出しのドラッグを、つまみと同じポインターのイベントで作り直した（table.js。6 ピクセル動かしてからドラッグとみなし、ただの押下は並べ替えのまま。途中は動かす列を薄くし、入る位置に線を出す。離した後の click で並べ替えない）。あわせて ▽ のメニューに「左へ移動」「右へ移動」を足した（▽ は開いたまま続けて押せる）。テスト: bUnit・Playwright（線・並べ替えないこと・少しの押下は並べ替え・表の外で離すと動かさない・メニュー）・WebView2 への CDP のテストに、ドラッグとメニューを足した。CI の Playwright は OS を通さない入力のため、実機の確認は手順書の 4a〜4c

### 16.7 網羅率（C1）と境界値（オーナーの依頼、2026-11-02。オーナーの判断で案 A）
オーナーの質問「C1 観点や境界値観点でのテスト不足はないか」で測ると、CI で網羅率を確かめていたのは Blazor の画面の部品（.NET）だけだった。Core は分岐 98.28%（`desktop-jobs.md` の「分岐網羅率 100%」は作った当時の値のまま）、画面の JavaScript（`table.js`）は測っていなかった。

| 対象 | 前 | 今 | CI の確かめ |
|---|---|---|---|
| Blazor の画面の部品（`Desktop.Blazor`。bUnit） | 行・分岐 100% | 行・分岐 100%（103 件） | coverlet、100% を下回ると失敗（前から） |
| Core（`Desktop.Core`。WinUI 3 版と共有） | 行 99.97%・分岐 98.28% | 行・分岐 100%（460 件。分岐 1,576 か所） | coverlet、100% を下回ると失敗（`blazor-prototype` ジョブに足した） |
| 画面の JavaScript（`table.js`。Playwright） | 測っていない | 100%（V8 のブロック網羅） | `BrowserHost` が環境変数 `TT_JS_COVERAGE_DIR` のときに Chromium の CDP の Profiler（`Profiler.takePreciseCoverage`）で取り、`.github/scripts/js-coverage.py` がまとめて、100% を下回ると失敗 |

- Core: 通っていなかった側の場面のテストを足した（`CoverageTests`。同じ値を入れ直したとき・値が無いとき・テナント名が無いとき・削除で一部が残ったとき・デプロイ日の列のコピーなど）。どう入力しても通らない側の 2 か所は、動きを変えずに書き直した（`JobListViewModel.CountText` の内訳の文は null にならないため null の判定をやめた。`TableLayout.Current` のラムダの中のラムダは、コンパイラが通らない分岐〔デリゲートの使い回し〕を作るため、ループにした）。Core のコードの変更のため、WinUI 3 版のセッションに取り込みを頼んだ
- 測り方の注意: 行ごとの表示（cobertura の condition-coverage）では、同じ行の別のラムダの分岐に隠れて、通っていない分岐が見えないことがあった（2 か所を見落とした）。分岐ごとの値（coverlet の JSON の Branches の Hits）で確かめる。JavaScript の V8 のブロック網羅は、コードのある側だけを数える（else の無い if の通らない側など、コードの無い側は数えない）ため、C1 に近いが同じではない
- 境界値のテストを足した
  - Core（`PageBoundaryTests`）: 20 件ずつのページの 0・1・20・21・40・41 件と、50・100 件ずつの境目
  - 画面の部品（`BoundaryTests`）: 列の幅の最小（59・59.9・60・60.4・60.6・61）、キーボードで縮めたときに最小で止まる、左上のチェックボックス（1 行・全部・一部）、保存した幅 0 と 1、日付（うるう年の 2/29・13 月・0 日）、時刻（00:00・23:59・24:00・12:60・1 桁の時）
  - JavaScript（`BrowserHostTests`）: ドラッグとみなす距離（横・縦の 5 と 6 ピクセル）、つまみで最小より狭く引いたとき、ドラッグの途中の取り消し（pointercancel）
- 既にあった境界値: 予定の時刻（`ScheduleBoundaryTests`）、期限の通知（`ExpiryWatcherTests`）、含む文字の待ち時間（399・400 ミリ秒）
- 気づいたこと（オーナーの依頼で直した、2026-11-02）: デプロイが終わったときの一覧の処理（`DeploymentListViewModel.OnJobFinished`）は、結果に期限があること（`r.Expiry!`）を前提にしている。今の作りでは必ず記録されるが、型の上では無いこともあり、無ければ例外になる。結果に期限が無ければ、一覧の期限をそのまま残す（URL とデプロイ日は結果で変える）ようにした（`CoverageTests` に 1 件。Core の変更のため WinUI 3 版のセッションに取り込みを頼んだ）
- 日付に依るテストを直した: `FixtureTests` のデプロイを実行中にして止めるテストは、本物の時刻で動かすのに、モックのデータの期限を決まった日（2026-10-30）を基に作っていたため、日が経つと期限での削除のジョブが同時に実行できる数を埋め、手で始めた削除が待ちのまま失敗した（2026-11-02 から）。このテストだけ、データを今を基に作る
- テストの揺れを直した: bUnit の `TestApp` の後片付けで、今すぐ実行したジョブがまだ記録を書いていると、フォルダーを消せずに失敗することがあった（網羅率を測りながら流すと遅くなり、起きやすい）。消せなければ少し待って消し直す（ジョブの終わりは待たない。予定のジョブは終わらないため、待つとテストごとに上限まで待った）
- CI の結果（run 41379677098、2026-11-02）: 全ジョブ成功。Blazor の画面の部品・Core・`table.js` とも網羅率 100%。WebView2 のテストでは、見出しのドラッグと ▽ の「左へ移動」が効くことを確かめた。前の run 41366301526 では、このテストの期待が誤っていた（左へ移動の後も同じ位置を期待）のに通っており、そのときは WebView2 の中で左へ移動が効いていなかったことになる。理由は分かっていない。テストを直し、メニューが開いたことと押す前と押した後の位置を確かめるようにした。実機の確認（手順書の 4b）でも確かめる

### 16.8 予定の時刻の初期値（オーナーの依頼、2026-11-02。オーナーの判断で案 A）
オーナーの依頼「予定の変更の時刻の初期値が現在時刻となるように」で、予定を登録・変更する欄の初期値を変えた。今の分は「今より後」の決まりで断るため、受け付ける最も早い時刻の「今の次の分」にする（10:23:40 なら 10:24。23:59 台なら次の日の 00:00）。

| 欄 | 前 | 今 |
|---|---|---|
| 新しくデプロイ・削除・まとめての削除の「予定に追加」、ジョブの一覧の「選んだジョブの予定を変える」 | アプリを起動したときの 1 時間後（画面を開き直しても前の値のまま） | 画面を開くたびに、今の次の分（`MainViewModel.PageShownAsync` が `ScheduleInput.ResetToNextMinute` を呼ぶ。新しくデプロイは、予定の欄のある ⑤ 確認と実行に進んだときにも入れ直す） |
| 実行状況の画面のジョブ 1 件の「予定を変える」 | そのジョブの予定 | 変えない（予定を少しずらす使い方が多いため） |

- 案 B（実行状況の 1 件も次の分）・案 C（1 時間後のまま、開くたびに入れ直すだけ）は採らなかった。押すのが遅れて分が変わると「今より後にしてください」で断る（登録はしない）
- Core の変更のため、WinUI 3 版も同じ動きになる（WinUI 3 版のセッションに取り込みを頼んだ。WinUI 3 版の UI テストで、既定の予定〔1 時間後〕のまま予定に追加しているものは、テストの間に実行にならないよう時刻を入れ直す必要がある）
- テスト: Core の `ScheduleBoundaryTests` に、初期値（分の始め・途中・終わり、日と年をまたぐ）・入れ直し・画面を開いたとき（4 つの画面と、実行状況の 1 件は変えないこと）・⑤ に進んだときを足した。Playwright の `ScheduleInputTests` に、削除の画面とジョブの一覧を開くたびに次の分になることを足し、既定の予定のまま予定に追加していたテスト（`Ui.DeleteAsync` など）は 1 時間後を入れるようにした。Core・画面の部品とも行・分岐 100% のまま
- 実機の確認: 手順書の 8 と 12a
- CI（run 41384489041）: このブランチにある WinUI 3 版の UI テスト（`feature/desktop-app` より古い版）の `MockSystemTests.Schedules_And_Deleted_Records_Should_Survive_A_Restart` が、既定の予定（次の分）のまま予定に追加して起動し直したため、予定の時刻を過ぎて「一時停止」で戻り、失敗した。オーナーの判断（案 A）で、WinUI 3 版のセッションの直し方（`feature/desktop-app` の 91e8ffd: 予定に追加する前に `AppSession.ScheduleLater` で後の時刻にする）の `AppSession.cs`・`MockUiTests.cs`・`AzureUiTests.cs` を取り込んだ。91e8ffd の `MockSystemTests.cs` の新しいテスト（どの画面でも今の時刻を断る）は、WinUI 3 のアプリの画面（`MainWindow.xaml` の `Job.RescheduleMessage`）の追加が要るため、このブランチでは WinUI 3 のアプリを変えない決まりにより取り込んでいない
- CI の結果（run 41438641083、2026-11-02）: 1 回目は WinUI 3 版の UI テスト `MockInputTests.The_Last_Column_Should_Fill_The_Width_And_Stay_Left_Of_The_Scroll_Bar` が、左のメニューを畳んだ直後に最後の列の幅を 0 と読んで失敗した（予定の時刻とは関係なく、前の run では成功。並べ直しの前に読んだ揺れとみている）。失敗したジョブだけを流し直すと成功し、全ジョブ成功

### 16.9 この設定で新しくデプロイ（オーナーの依頼、2026-11-03。オーナーの判断で案 A・案 1・案 a）
オーナーの実機の確認で、予定より遅れて（PC のスリープなどで 2263 分）実行したデプロイが、利用可能期限日（2026-11-02）を過ぎていて失敗した。失敗したデプロイの設定を変えて出し直せるよう、デプロイのジョブの設定を「新しくデプロイ」に読み込めるようにした。

- 前の作り: 終わったジョブの記録（`JobRecord`）には対象と結果だけで、設定は残っていなかった（予定のまま残すデプロイの設定〔パスワードは暗号化〕は、ジョブが終わると消える）
- 設定の写し: デプロイのジョブに、入力の写し（`DeploymentTemplate`。設定のテンプレートと同じ形で、パスワードは含めない）を持たせ、記録（`JobRecord.Settings`）にも残す。`DeploymentTemplate.From(DeployOptions)` で作る（イメージタグが DB の種類の既定なら空〔既定〕、期限は日付・期限なし・既定のまま）。前回のアプリの予定を戻したデプロイにも持たせる
- 入口（案 A）: ジョブの一覧（1 行だけ選んだとき）の「この設定で新しくデプロイ」、実行状況の画面（終わったデプロイのジョブ）の「この設定で新しくデプロイ」、デプロイの一覧の行の詳細の「最後のデプロイの設定で新しくデプロイ」（その対象の、設定のある終わったデプロイのジョブのうち最後に終わったもの。同じ対象の終わっていないジョブがある間は押せない）。サインインするまで押せない
- パスワード（案 1）: 記録に残さない。読み込んでも今の入力のパスワードは変えない（入力済みならそのまま、無ければ ③ で入れる）
- 使えるジョブ（案 a）: 終わったデプロイのジョブすべて（完了・失敗・停止・取り消し）。終わっていないジョブと削除のジョブは使えない。この機能より前の記録（設定が無い）は押せず、「このジョブの記録には設定が残っていないため…」と理由を出す
- 読み込んだ後: 入力に入れて（テンプレートの「テンプレートから入力」と同じ処理。サブスクリプションが一覧に無ければ変えずにその旨を出す）、「新しくデプロイ」を ① から開く。① から順に確かめ、⑤ で計画を作り直してから実行する。過ぎた期限日は、今まで通り ④ で「今日以降の日付を指定してください」と出る
- テスト: Core の `RedeployTests`（写しの作り方・期限・タグ・ウィザードへの読み込み・記録と再起動・設定の無い記録・終わる前・デプロイの一覧の行）と `ScheduledJobTests` に 1 か所。bUnit の `RedeployScreenTests`（3 つの入口・押せない場合・理由）。Playwright の `RedeployUiTests`（失敗したデプロイをジョブの一覧と実行状況の画面から読み込む）。Core・画面の部品とも行・分岐 100%
- Core の変更のため、WinUI 3 版のセッションに同じ仕様の反映を頼む（画面のボタンは WinUI 3 版のセッションが置く）
- 実機の確認: 手順書の 12b
- CI の結果（run 41669248222、2026-11-03）: 全ジョブ成功。オーナーの依頼で、WinUI 3 版のセッションに同じ仕様の反映（Core の取り込みと、WinUI 3 の画面の 3 つのボタンと理由の表示）を頼んだ
- WinUI 3 版のセッションが取り込んだ（`feature/desktop-app` の cce8b19・16a9cb8。Core と Core.Tests は同じ。CI run 41675892333 は全ジョブ成功）。WinUI 3 の画面では、2 行を選んで `JobList.Current` が null になったとき、x:Bind が前の行の理由の文を残していた（FallbackValue で直した）と知らせを受けた。Blazor 版は描き直しで消えることを bUnit（`RedeployScreenTests`）で確かめた

### 16.10 Playwright の版を上げる（オーナーの依頼、2026-11-13）
- 起きたこと: CI（run 43226998343、2026-11-12）で、Linux の `blazor-prototype`・`e2e-local (sqlserver / postgresql)` が、Playwright のブラウザーを入れる手順で「Playwright does not support chromium on ubuntu26.04-x64」で失敗した。`runs-on: ubuntu-latest` が Ubuntu 26.04 になり、使っていた Playwright 1.56 が 26.04 に対応していなかった（コードの変更とは関係ない）
- オーナーの判断: 古い版を使い続けるのはデメリットがあるため、リリースノート（https://playwright.dev/docs/release-notes ）を確かめて最新にする（`runs-on` を 24.04 に固定する案は採らない）
- リリースノートの確認: Ubuntu 26.04 には 1.61 から対応。最新は 1.65 だが、.NET の `Microsoft.Playwright` の最新は 1.64.1（NuGet）のため、1.64.1 にした。1.57〜1.64 の破壊的変更のうち、使っている API に当たるものは無かった
  - 1.57: Chromium は Chrome for Testing のビルドになり、ヘッドレスは `chrome-headless-shell`（CI は `playwright.ps1 install --with-deps chromium` で入れるため、そのまま）
  - 1.60: 長く非推奨だった API の削除（`videosPath`・`videoSize`・`connectOverCDP` の `logger` など。使っていない。WebView2 のテストの `ConnectOverCDPAsync` は URL だけ渡す）
  - 1.62: ヘッドレスではクリップボードが OS から切り離される（テストのクリップボードは、テスト用のホストの記録〔`/test/clipboard`〕で見るため、影響なし）
  - 1.64: 見えない iframe の中の要素は見えないものとして扱う（iframe は使っていない）
- 変えたもの: `TTDeployTool.Controller.Desktop.Blazor.BrowserTests` と `TTDeployTool.SystemTests` の `Microsoft.Playwright` を 1.56.0 から 1.64.1 に。手元（Linux の Chromium）で Playwright の 49 件が成功。`TTDeployTool.SystemTests` は `e2e-local`（CI）と Desktop System Test・`system-test.yml` が使う。main・`feature/desktop-app` の CI の `e2e-local` も同じ理由で失敗するはずのため、WinUI 3 版のセッションに伝えた
- CI の結果（run 43453244760、2026-11-13）: 全ジョブ成功（Ubuntu 26.04 の `blazor-prototype`〔Playwright・`table.js` の網羅率〕と `e2e-local`、Windows の WebView2 のテストを含む）

### 16.11 画面のデザイン案（オーナーの依頼、2026-11-13）
オーナーの依頼「全体的に UX を考慮したモダンなデザインにして欲しい。デザイン案として画面イメージの画像を複数案」で、3 案の画面イメージ（デプロイの一覧・新しくデプロイ）を作った（`ui-redesign/`。HTML から Playwright の Chromium で PNG にした。データはモック）。案 A は Fluent（Windows 11 の流儀）、案 B はダッシュボード、案 C はコンパクト・ダーク。推奨（案 A を基本に、案 B の件数のカードと期限の残りのバーを取り入れる）の画面イメージも、オーナーの依頼で作った（デプロイの一覧・ジョブの一覧・新しくデプロイ。`D-*.png`）。オーナーの依頼で、新しくデプロイのスペックは 3 つ（TimeTracker・DB・Redis）ともスライダーにし、期限までの料金の目安（単位は切り替え、既定は円）を右に出す形に直した。料金は Azure の公開の価格表（Retail Prices API。東日本・従量課金。円の価格もある）の値で描いた（2026-11-13 の値: vCPU 0.0038 円/秒、メモリ 0.0005 円/GiB 秒）。表記は「TimeTracker」（2 つ目の T も大文字）が正しい（オーナーの指摘）。オーナーの判断待ち

### 16.12 推奨のデザインで作り直す（オーナーの判断、2026-11-13）
オーナーの判断: デザインは推奨（案 A〔Windows 11 の Fluent〕を基本に、案 B の件数のカードと期限の残りのバー）、スペックは 3 つともスライダー、料金の目安を出す（単価は案 1: Azure の公開の価格表をその場で読み、読めなければアプリに入れた価格。単位は切り替え、既定は円）、表記は「TimeTracker」に（すべて）、ダークモードも用意する、リソースグループの件（1・2）は案 A で、新しいデザインと一緒に作る。

| 項目 | 内容 | 主な場所 |
|---|---|---|
| リソースグループだけの行（1） | Resource Graph で管理タグの付いたリソースグループも読み（`resourcecontainers`）、本ツールのアプリのリソースが無いものを「リソースグループだけ」の行にする（アプリ名は空）。削除の画面は、アプリ名が空ならリソースグループだけを計画する（本ツールで作った〔管理タグの〕空のリソースグループだけを削除。確かめはリソースグループ名）。今すぐ・予定・まとめての削除で使える。期限での自動の削除の対象にはしない | `ResourceGraphDeploymentDirectory.ResourceGroupQuery`・`DeploymentCatalog.Build`・`DeletionPlanner`（アプリ名が空）・`DeletionViewModel.IsResourceGroupOnly` |
| 削除の設定の変更（2） | 予定・待機中・一時停止の削除のジョブ（このアプリで登録したもの）で、「リソースグループも削除する」を切り替えて「削除の設定を変える」。登録したときと同じ選択とアプリ名で計画し直し、実行できなければ理由を出す。広げるときは確かめる。ジョブの始め方と、アプリを終了しても残す予定を入れ替える | `JobViewModel.ChangeDeletionCommand`・`DeletionViewModel.ChangeResourceGroupAsync`・`JobQueue.ReplaceDeletion` |
| 料金の目安 | 期限まで（既定の期限・指定の日付。期限なしは、オーナーの依頼で目安として 1 か月〔30 日〕分と 1 日分）の、TimeTracker・DB・Redis（3 つとも 24 時間動き続けた場合の上限）と永続化（Azure Files、DB のデータ 1 GB の想定）。無料枠で安くなる額の上限も出す。円の価格は 4 桁目で丸められているため、USD の価格を読み、同じ価格表の最も高い項目の比で換算する | `Pricing/PriceCatalog.cs`（`AzureRetailPriceCatalog`・`BuiltInPriceCatalog`）・`Pricing/CostEstimateViewModel.cs` |
| スペックのスライダー | CPU 0.25〜2.0（0.25 刻み。ワークロード プロファイルを使わない Container Apps の環境で選べる値）、メモリは CPU の 2 倍。数値で入れる欄も「数値で入れる」の中に残す | `SpecSlider`・`SpecSliderView.razor` |
| 件数のカード・期限の残り | デプロイの一覧（すべて・期限が 7 日以内・実行中・予定のジョブ・要確認）、ジョブの一覧（実行中・予定・失敗と完了〔7 日以内〕）。押すと絞り込み、もう一度押すと外す。期限の列に残りのバーと「あと n 日」（CSS で描き、セルの文字〔コピー・テスト〕には入れない）。右の詳細に「+7 日」「+30 日」 | `DeploymentListViewModel.QuickFilter`・`JobListViewModel.QuickFilter`・`DeploymentRowViewModel.DaysLeft`・`StatCard.razor` |
| 画面 | 左のメニューにアイコンとアカウント、ページの見出し、面（カード）、操作の帯、1 行を選んだときの右の詳細、新しくデプロイの手順の帯と料金の目安。明るい画面と濃い色の画面は、Windows の設定に合わせて切り替える（`prefers-color-scheme`。WebView2 は Windows のアプリのモードに従う）。右クリックのメニューは画面の端で内側に寄せる（行が高くなり、下の端で外にはみ出していた） | `wwwroot/app.css`・`Shell/DesktopShell.razor`・各画面 |
| 表記 | 画面・メッセージ・ログ・MCP のツールの説明・CLI のヘルプ・文書の「Timetracker」を「TimeTracker」に。C# の名前・Azure のリソース名・タグの値・以前の名前（`Timetracker MCP …` のアプリ登録を探すスクリプトなど）は変えない。このブランチの WinUI 3 のアプリの画面（XAML）も変えない | 全体 |

- テスト: Core（`ResourceGroupOnlyTests`・`DeletionSettingsTests`・`ModernDesignTests`）、Application（リソースグループだけの計画・一覧）、Infrastructure（リソースグループの問い合わせ）、bUnit（`RedesignScreenTests`）、Playwright（`DesignTests`: 明暗の画面で件数のカード・期限のバー・スライダー・料金の目安。CI では画面の画像を成果物 `blazor-prototype-results` の `screenshots` に残す）。Core 520 件・画面の部品 115 件とも行・分岐 100%、Playwright 51 件
- Core の変更のため、WinUI 3 版のセッションに同じ仕様の反映を頼む（WinUI 3 の画面は WinUI 3 版のセッションが作る）
- 実機の確認: 手順書の 31〜37
- CI の結果（run 43471073694、2026-11-13）: 全ジョブ成功（1 回目は WPF のホストの build が `HttpClient` を見つけられずに失敗〔WPF の既定の using に System.Net.Http が無い〕し、名前を完全に書いて直した。2 回目の 1 回目は MCP の HTTP のテスト 1 件が SDK のプロトコルの版の食い違いで失敗し、失敗したジョブだけを流し直して成功。今回の変更とは関係ない揺れとみている）。WinUI 3 版のセッションに 1〜7 の仕様の反映を頼んだ

### 16.13 実機の確認で気付いた点（オーナーの指摘、2026-11-14）
オーナーが 31〜37 を実機で確かめ、すべて OK。気付いた点 3 つを直した（3 はオーナーの判断: スペックからの目安、列は期限まで・今月分は月末まで）。

| 項目 | 内容 | 主な場所 |
|---|---|---|
| 手順の番号（1） | 「①」「③」などの番号では何のことか分からないため、手順の名前にする（手順の名前: 対象・DB・パスワード・スペックと利用可能期限・確認と実行）。完了の表示の「続けてデプロイ（今の設定で、手順「対象」から）」、この設定で新しくデプロイしたときの「手順「パスワード」で入れてください」、見出しの「対象（1 / 5）」 | `DeployWizardViewModel.Titles`・`MainViewModel`・`WizardPage.razor` |
| まとめての削除のリソースグループだけの行（2） | 行の名前を「rg（リソースグループだけ）」に、計画の要約を「リソースグループ rg を削除します（中にほかのリソースがあれば削除しません。元に戻せません）。」にする。選んだのがすべてリソースグループだけなら、「DB のデータを残す」「リソースグループも削除する」を出さず、その旨を出す。ほかの行と混ざっていれば、リソースグループだけの行は指定にかかわらずリソースグループを削除すると出す | `BatchDeletionViewModel`・`BatchDeletePage.razor` |
| 一覧の料金の目安（3） | 列「料金の目安」: デプロイから期限まで（期限なし・記録なしは 1 か月〔30 日〕分）と、その下に 1 日あたり。上部に「料金の目安（全体）」（読んだすべての行の合計。期限なしの行の数を添える）と「n 月の見込み」（今月の 1 日〔デプロイがその後ならデプロイの日時〕から月末〔期限が先なら期限〕まで）。単位は円・USD（既定は円）。計算は「新しくデプロイ」の料金の目安と同じ（3 つとも 24 時間動き続けた場合の上限、永続化は 1 GB、無料枠は引かない）。CPU・メモリの読めないアプリは既定のスペック、無いアプリは数えない。期限を過ぎても残っているものは、今の時刻までを数える。リソースグループだけの行は「見積もれません」。単価はリージョンごとに読む。列で並べ替えられる（見積もれない行は最後） | `Pricing/DeploymentCostBook.cs`・`DeploymentListViewModel`・`DeploymentsPage.razor`・`TableSource.cs` |

- テスト: Core（`DeploymentCostTests`）、bUnit（`RedesignScreenTests` の料金の目安とまとめての削除）。網羅率は Core・Blazor とも 100%
- Core の変更のため、WinUI 3 版のセッションに同じ仕様の反映を頼む（手順の名前は WinUI 3 の画面の「続けてデプロイ（今の設定で ① から）」と UI テストの「②」「④」にも関わる）
- 実機の確認: 手順書の 38〜40

### 16.14 サンプル DB の作成に要るスペックの調査（オーナーの依頼、2026-11-14）
オーナーの報告: TimeTracker 1 vCPU / 2Gi・DB 1.5 / 3Gi・Redis 0.5 / 1Gi でサンプル DB の作成が `System.OutOfMemoryException`（`PostgreSqlDatabase.Restore` の `StreamReader.ReadToEndAsync`。TimeTracker が復元の SQL〔約 155MB〕を文字列に読み込むところ）で失敗した。TimeTracker 1.25 / 2.5Gi・DB 1.25 / 2.5Gi・Redis 0.5 / 1Gi と、Redis を 0.25 / 0.5Gi にした構成では成功した。オーナーの判断で、ローカルで絞り、Azure で確かめる。

- 方法: `ci.yml` を手動で実行するときの `spec_probe`（JSON の配列）で、組ごとにジョブを分け、ローカルの docker compose（PostgreSQL）で、コンテナに CPU とメモリの上限（`cpus`・`mem_limit`。スワップなし）を付けて、セットアップウィザードでサンプル DB を作ってログインする（`LocalComposeSetupTests` に `TT_E2E_LIMITS`）。成否・かかった時間・コンテナごとのメモリの最大の使用量（cgroup v2 の `memory.peak`）を残す。Azure は使わない
- 1 回目（run 43586367451）: 失敗は TimeTracker 1.0 / 2Gi だけ（OutOfMemory。TimeTracker の最大の使用量 1.11 GiB、DB 89 MiB、Redis 8 MiB）。TimeTracker 1.25 / 2.5Gi では、DB 0.25 / 0.5Gi〜1.25 / 2.5Gi、Redis 0.25 / 0.5Gi〜0.5 / 1Gi のすべての組で成功。TimeTracker 2.0 / 4Gi・DB 0.25 / 0.5Gi・Redis 0.25 / 0.5Gi も成功。DB 0.25 vCPU では、テストの時間が約 3 分 40 秒（0.5 vCPU 以上は約 1 分 50 秒）と 2 倍になった
- 2 回目（run 43587522355。結果・時間・メモリの最大の使用量をファイルに残すようにした）: TimeTracker 1.25 / 2.5Gi・DB 0.5 / 1Gi・Redis 0.25 / 0.5Gi は 2 回とも成功（1 分 47 秒・2 分 00 秒。TimeTracker の最大 1.87 GiB）。DB 0.25 / 0.5Gi は成功（3 分 14 秒）。今の既定（1.5 / 3.0Gi・1.0 / 2Gi・0.5 / 1Gi）は成功（1 分 35 秒。TimeTracker の最大 1.79 GiB）。TimeTracker 1.0 / 2Gi は、DB 0.5 / 1Gi でも OutOfMemory で失敗（TimeTracker の最大 1.55 GiB）。DB の最大の使用量は上限いっぱいになるが、読んだファイルのキャッシュを含む値
- Azure（オーナーの依頼・承認。`system-test.yml` の `spec_probe`、`SpecProbeTests`。run 43587918814、japaneast）: 構成ごとに専用のリソースグループにデプロイし、サンプル DB の作成とログインを確かめ、リソースグループを削除した。TimeTracker 1.25 / 2.5Gi・DB 0.5 / 1Gi・Redis 0.25 / 0.5Gi は成功（デプロイ 3 分 36 秒、サンプル DB 1 分 57 秒）。DB 0.25 / 0.5Gi も成功（サンプル DB 3 分 06 秒）
- 結論: サンプル DB を作れる最低構成は TimeTracker 1.25 vCPU / 2.5Gi・DB 0.25 / 0.5Gi・Redis 0.25 / 0.5Gi。DB は 0.5 / 1Gi にすると作成の時間が約 6 割になるため、実用の最低は TimeTracker 1.25 / 2.5Gi・DB 0.5 / 1Gi・Redis 0.25 / 0.5Gi。既定のスペックと警告（2Gi 以下）を変えるかは、オーナーの判断待ち
- オーナーの判断（2026-11-14）: 案 1（既定のスペックは変えない）。警告は、実用上の最低スペック（TimeTracker 1.25 / 2.5Gi、DB 0.5 / 1Gi、Redis 0.25 / 0.5Gi）を下回るとサンプル DB の作成ができない場合があることを伝える。スライダーで、最低スペックを下回る範囲を赤にする
- 対応:
  - 警告（Domain の `DeploymentAdvisor`。CLI・MCP・デスクトップアプリで共通）: アプリごとに、CPU かメモリが最低を下回れば「tt-cpu / tt-memory（TimeTracker）が 1 vCPU / 2Gi です。サンプル DB を作れる実用上の最低スペック（…）を下回るため、サンプル DB の作成ができない場合があります。」と出す（頭のオプション名で、ウィザードは「スペックと利用可能期限」の手順に出す）。最低ちょうどは警告しない。スペックは Azure でだけ使う（docker-compose には上限を書かない）ため、ローカル（Dry-run）では出さない（前は TimeTracker のメモリ 2Gi 以下を、ローカルでも警告していた）。最低スペックは `DeploymentAdvisor.SampleDbMinimums`。MCP の制約の説明と README も直した
  - スライダー（`SpecSlider`・`SpecSliderView.razor`）: 最低スペックを下回る範囲に赤の帯を引き、その目盛りの文字を赤にする（TimeTracker は 0.25〜1.0、DB は 0.25。Redis は最低がいちばん左のため帯なし）。下に「サンプル DB を作れる実用上の最低スペック: 1.25 vCPU / 2.5Gi」と出し、下回ったら、つまみと値を赤にして、この文を注意に変える。最低ちょうどは赤にしない
  - テスト: Domain（`DeploymentAdvisorTests`）、Core（`ModernDesignTests`）、bUnit（`RedesignScreenTests`）。網羅率は Domain・Core・Blazor とも 100%
  - Core と Domain の変更のため、WinUI 3 版のセッションに同じ仕様の反映を頼む
- 分かったこと: 失敗の原因は TimeTracker のメモリで、DB・Redis のスペックではない（オーナーの報告の失敗も TimeTracker 1 / 2Gi）。.NET は既定でコンテナのメモリの 75% を上限に使うため、2Gi では 1.5 GiB の中で大きな文字列を確保できずに失敗する

### 16.15 件数のカードの「絞り込む」（オーナーの指摘、2026-11-14）
ジョブの一覧の件数のカードで、「絞り込む」の表記が「失敗」のカードにしか無く、押すと同じく絞り込むデプロイの一覧のカードと違っていた。ジョブの一覧の 4 枚すべてに「絞り込む」を出す（`JobsPage.razor`）。
あわせて、カードの「絞り込む」「開く」を、右ではなく説明の下に出す（`StatCard.razor`）。幅 1110px ほどのウィンドウで、説明が「予定・待 / 機中・一 / 時停止」のように数文字ずつ折り返していたため（WinUI 3 版と同じ置き方）。bUnit で、押すと絞り込むカードに「絞り込む」が出ることを確かめる。

### 16.16 行の右クリックのメニュー・行のダブルクリック・詳細のコピー（オーナーの依頼、2026-11-14）
| 項目 | 内容 | 主な場所 |
|---|---|---|
| 右クリックのメニュー | コピーの 3 項目の後に、区切りの線を引いて行の操作を並べる。対象は、選んだ行（選んでいなければ、右クリックした行）。押せない操作は薄く出す。元に戻せない操作は赤。項目は Core が作り（`RowMenuItem`）、WinUI 3 版も同じ項目を出せる | `RowMenu.cs`・`DeploymentListViewModel.MenuFor`・`JobListViewModel.MenuFor`・`DataTable` の `RowMenu` |
| デプロイの一覧（1 行） | 詳細を開く・TimeTracker をブラウザーで開く／対象に入れる（新しくデプロイ）・最後のデプロイの設定で新しくデプロイ・状態を確認・パスワードを表示（その行を選んで、右の詳細に出す）／期限を 7 日延ばす・30 日延ばす・期限・グループを変える…（その行を選んで、上の操作の帯の期限日に移る）／Azure から削除… | 同上 |
| デプロイの一覧（2 行以上） | 選んだ n 件の期限を 7 日・30 日延ばす（ジョブのある行・リソースグループだけの行は飛ばし、結果をまとめて出す）・期限・グループを変える…／Azure から削除…（まとめての削除の画面） | 同上 |
| ジョブの一覧 | 1 行なら、詳細（実行状況・ログ）を開く・この設定で新しくデプロイ・削除の設定を変える…（削除のジョブ。詳細で変える）。続けて、取り消し・一時停止・再開・予定を変える…（予定の日付に移る）／記録から削除。サインインしていなければ、詳細だけ押せる | 同上 |
| ダブルクリック | デプロイの一覧は、その行だけを選んで右に詳細を出す（ジョブの一覧は、前から詳細〔実行状況〕を開く） | `DeploymentsPage.razor` |
| 詳細の範囲選択とコピー | 右の詳細の文字を範囲選択できる（パスワードは除く）。右クリックで「選んだ文字をコピー」（詳細の中で選んだ文字。選んでいなければ押せない）と「詳細をコピー」（アプリ名・リソースグループ・サブスクリプション・状態・期限・URL・DB・スペック・グループ・デプロイ日・料金の目安。パスワードは含めない）。ブラウザーの右クリックのメニューは出さない | `DeploymentDetail.razor`・`DeploymentRowViewModel.DetailText`・`table.js` の `selectionIn` |

- メニューが長くなったため、下の端で内側に寄せる高さを項目の数から決め、画面より長ければスクロールする
- テスト: Core（`RowMenuTests`）、bUnit（`RedesignScreenTests`）、Playwright（`RowMenuUiTests`）。網羅率は Core・Blazor とも 100%
- あわせて、CI で時々失敗した「同時に実行する数を保存する」の Playwright のテストを、保存を待ってから起動し直すように直した（選んだ直後に起動し直すと、画面の変更がアプリに届く前に止めることがあった。WinUI 3 版の UI テストも同じ失敗をした）
- Core の変更のため、WinUI 3 版のセッションに同じ仕様の反映を頼む

### 16.17 実機での確認を減らす（オーナーの依頼、2026-11-14。オーナーの判断で案 A・案 B の両方）
オーナーの問い「実機での確認項目が少なくなる設計になっているか」に対し、確認の多くは自動テスト（Core・bUnit・Playwright・Windows の WebView2）で確かめられる作りになっていたが、手順書には自動テストで確かめ済みのものも実機の確認として並べていた。

- 案 A（手順書）: 実機で確かめるのを、CI では確かめられないものだけにした（WAM・本物の Azure と会社のネットワーク・通知領域と通知・サインイン時の起動・ファイルの選択の窓・IME と時計の部品・Windows のフォントと拡大率と明暗）。49 行あった確認は、必須 15・任意 3 の 18 項目になった。自動テストで確かめている内容は、前の番号と自動テストの名前を並べて 3.6 に残した。設計書のこれまでの「手順書の n」は、前の番号（3.6 の表）を指す
- 案 B（Windows の CI）: WPF のアプリを動かす `WebView2Tests` に、右クリックのメニュー（WebView2 の標準のメニューを出さないこと）・メニューからの移動・行のダブルクリック・詳細の範囲選択とコピー・ジョブの一覧のメニューを足した。コピーは、PowerShell の `Get-Clipboard` で Windows のクリップボードを読んで確かめる（ほかのアプリに貼り付けられることの代わり）

### 16.18 アプリのアイコン（オーナーの依頼、2026-11-14）
オーナーが用意したアイコン（雲と上向きの矢印と「TT」。`TTDeployTool.ico`〔16〜256 ピクセル〕・`TTDeployTool_icon.svg`・線を太くした小さい版の `TTDeployTool_icon_small.svg`）を組み込んだ。元のファイルは `docs/design/desktop/icon/` に置く。

| 使う所 | ファイル |
|---|---|
| exe のアイコン・ウィンドウの題の左とタスク バー・通知領域のアイコン | `Blazor.Wpf/Assets/TTDeployTool.ico`（出力では `TrayIcon.ico`） |
| MSIX の画像（Square44x44Logo・StoreLogo は小さい版、Square150x150Logo・Wide310x150Logo・SplashScreen は元の版。横長の画像は真ん中に置き、まわりは透明。16.31 で 1 つの SVG から作るようにした） | `Blazor.Package/Images/*.png`（`docs/design/desktop/icon/render.js` で SVG から作る。WPF のプロジェクトに置くと、MSIX を作るときにアプリの出力からも探して止まった） |
| 左のメニューの上の印 | `Blazor/wwwroot/icon.svg`（小さい版） |

- 前は WinUI 3 版のフォルダー（`src/TTDeployTool.Controller.Desktop/Assets`）の画像を借りていた。WinUI 3 版のファイルは、このブランチでは変えないため、Blazor 版のフォルダーに分けた
- WinUI 3 版のセッションに、同じアイコンの反映を頼む

### 16.19 まとめての削除の 2 件目以降の失敗・メッセージ・入力欄の貼り付け（オーナーの指摘、2026-11-16）
| 項目 | 内容 | 主な場所 |
|---|---|---|
| まとめての削除で 2 件目以降が失敗する | 複数のリソースグループをまとめて削除すると、1 件が「計画が見つかりません（使用済みか、アプリを再起動しました）」で失敗した。計画はアプリの中に 15 分だけ置き、期限の切れた計画は、ほかの計画を保存したときに片付ける。待っている間に期限が切れ、1 件目が計画し直して保存すると、2 件目以降の計画が片付けられて「期限切れ」ではなく「見つからない」になり、計画し直しの対象から外れていた。予定の削除・予定のデプロイでも起こり得た。「見つからない」も「期限切れ」と同じく計画し直し、確かめた計画と同じものを削除（デプロイ）する場合だけ始める | `DeletionViewModel.StartPlannedAsync`・`DeploymentViewModel.StartPlannedAsync` |
| やり直し方の案内 | 「「計画」からやり直してください」では、メニューにも画面にも無い名前で、何をすればよいか分からなかった。画面にある名前で書く: 計画の画面では「「計画し直す」を押し、内容を確かめてから実行してください。」、削除のジョブでは「デプロイの一覧で、その行を右クリック →「Azure から削除…」で削除し直してください。」、デプロイのジョブでは「ジョブの一覧で、このジョブを右クリック →「この設定で新しくデプロイ」でデプロイし直してください。」。同じ対象のジョブがある旨は、リソースグループだけの対象を「rg（リソースグループだけ）」と書く | `DesktopMessages`（`RetryHint`）・`JobQueue` |
| 実行状況の画面のアプリ名の誤り | リソースグループだけの削除のジョブの詳細で、関係の無い「アプリ名が空です…」が出ていた。リソースグループだけの対象では、アプリの状態を読まず、「リソースグループ rg だけの対象のため（本ツールのアプリのリソースはありません）、アプリの状態はありません。」と出す | `StatusViewModel` |
| 入力欄の貼り付け | 削除の確かめの欄（アプリ名・リソースグループ名）で、右クリックの「貼り付け」が出なかった（BlazorWebView は、開発者ツールを使わないビルドで WebView2 の標準の右クリックのメニューを出さない）。入力欄でだけ標準のメニューを出し、項目を「切り取り・コピー・貼り付け・すべて選択」に絞る。入力欄でない所では出さない（表と右の詳細は、アプリのメニュー）。アプリのすべての入力欄で使える。Windows の確認（`--check`）で設定を確かめる | `Blazor.Wpf/EditMenu.cs` |

- テスト: Core（`BatchDeletionLateTests`: 3 件のまとめての削除を予定し、計画の期限が切れた後に 1 件ずつ実行。直す前は 2 件目と 3 件目が「計画が見つかりません」で失敗し、直した後は 3 件とも削除できる。`JobRegistrationTests` の予定の削除・デプロイで、ほかの計画が期限の切れた計画を片付けた場合。`DesktopMessagesTests`・`StatusViewModelTests`）。網羅率は Core 100%
- 料金の列: 単価を読む前は「見積もれません」と出て、読んだ後に 2 行目（1 日あたり）が加わって行が高くなり、下の行がずれていた（CI の Playwright で、押した行が選ばれずに失敗した）。読む前は「計算しています」「1 日 —」の 2 行で出す。Playwright のテストは、一覧を読んだ後に料金が出るまで待ち、行を押したら選ばれたことを確かめる（届かなければ押し直す。すべてのテストを続けて流すと、まれに押したことが届かなかった）
- 入力欄の右クリックのメニューは WebView2 が出す Windows の部品のため、自動テストでは出したメニューまでは確かめられない（手順書の 3.2 に足した）
- Core の変更のため、WinUI 3 版のセッションに同じ仕様の反映を頼む（WinUI 3 の入力欄は、もともと標準のメニューで貼り付けられる）

### 16.20 手順の帯から手順を開く（オーナーの依頼、2026-11-16。オーナーの判断: 誤りのある手順で止める・完了の表示では押せない）
「新しくデプロイ」の上の手順の帯（対象・DB・パスワード・スペックと期限・確認と実行）の手順の名前とアイコンを押すと、その手順を開く。

- 前の手順へは、いつでも移る。先の手順へは、途中の手順に誤り（未入力など）があれば、その手順で止めて誤りを出す（「次へ」を続けて押したのと同じ。誤りのあるまま「確認と実行」には入らない）。「確認と実行」を開くと、これまでどおり計画を作る
- 実行した後の完了の表示では押せない（「続けてデプロイ」「新規デプロイ」で始める）
- Core: `DeployWizardViewModel.GoToStepAsync(step)`・`CanGoToStep`。Blazor: `Stepper.razor`（手順をボタンにし、`OnSelect`）
- テスト: Core（`WizardTests`）、bUnit（`RedesignScreenTests`）、Playwright（`RedeployUiTests`: ジョブの設定を読み込んだ後に「確認と実行」を押すと、パスワードが未入力のため手順「パスワード」で止まり、「対象」を押すと戻る）。網羅率は Core・Blazor・table.js とも 100%
- WinUI 3 版のセッションに同じ仕様の反映を頼む

### 16.21 実機での確認の結果（2026-11-16）
オーナーが、CI（run 43803982105、feaeb9b）の MSIX を実機（Windows 11）で確かめ、すべて OK。確かめたもの: 16.18 のアイコン、16.19（まとめての削除で複数のリソースグループを削除できる・削除のジョブの詳細にアプリ名の誤りが出ない・入力欄の右クリックで貼り付けられる・料金の列が「計算しています」から金額に変わる）、16.20（手順の帯から手順を開く）と、手順書の実機での確認。

### 16.22 UX の見直し A〜E（オーナーの依頼、2026-11-16。ピーター・モービルのハニカムでの評価から、オーナーの判断で A〜E のすべて）
画面・メニューに無い名前を使った文を洗い出し、ハニカム（役に立つ・使いやすい・見つけやすい・信頼できる・利用しやすい〔アクセシブル〕・望ましい・価値がある）で評価した改善を入れた。

| 案 | 内容 | 主な場所 |
|---|---|---|
| A 用語を画面の名前に | CLI・MCP と共通の誤り・警告（Domain・Application の文。`subscription は必須です。`・`tt-cpu には正の数値を…`・`--persist-db`・`--keep-db-data`・`location に … を指定するか、別の app_name を…` など）を、デスクトップアプリでだけ画面の名前で書き直す（「サブスクリプションを選んでください。」「TimeTracker の CPU には、0 より大きい数値を…」「手順「DB」の「DB のデータ」で「Azure Files に永続化する」を…」「手順「対象」のリージョンを …」）。CLI・MCP の文は変えない。設定の確かめ・デプロイと削除の計画の止める理由と警告・一覧のグループ・行の誤りに通す。ウィザードの手順の誤りの頭も、手順の名前（「対象」「DB」など）にした | `Core/DesktopTerms.cs`（`ForScreen`）・`SettingsViewModel`・`DeploymentViewModel`・`DeletionViewModel`・`DesktopMessages`・`DeployWizardViewModel` |
| B 名前をそろえる | 同じ操作に別の名前を使っていた所をそろえた: 行の操作は「この対象で新しくデプロイ」「この設定で新しくデプロイ」（右の詳細のボタンにも、何が引き継がれるかの説明〔title〕）、状態の確かめは「状態を確認」、読み直しは「サブスクリプションを読み直す」「状態を読み直す」、タグの欄は「TimeTracker のイメージのタグ（空なら既定のタグ）」。「サインインと対象」「状態の確認」など、画面に無い名前を書いていた文を直した | `DeploymentRowViewModel`・`JobViewModel`・`TargetViewModel`・`WizardPage`・`DryRunPage`・`StatusPage`・`DeploymentDetail`・`CommandButton`（`Title`） |
| C 一覧の上を軽く | デプロイの一覧・ジョブの一覧の上の説明を 1 行にし、詳しくは「詳しく」で畳む。デプロイの一覧の操作の帯（期限・グループ・削除）は行を選んだときだけ出し、選ぶ前は「行を選ぶと、期限・グループの変更や Azure からの削除ができます（行の右クリックでも操作できます。ダブルクリックで詳細）。」の 1 行だけにする。右クリックの「期限・グループを変える…」は、帯を描いてから期限日に移る | `DeploymentsPage`・`JobsPage`・`DeploymentListViewModel.NoSelectionText` |
| D キーボードとアクセシビリティ | 表で Shift+F10・メニューキーを押すと、行のメニューを開く（行のチェックボックスにフォーカスがあればその行、表にフォーカスがあれば選んだ行。選んだ行が無ければ選び方を伝える）。開いたメニューは最初の押せる項目にフォーカスを置き、↑/↓ で前後（端で回る）、Home/End で最初・最後、Esc で閉じて表に戻る。右の詳細も、フォーカスを置いて Shift+F10 でメニューを開け、Esc で詳細に戻る。Playwright に axe-core（`Deque.AxeCore.Playwright`、WCAG 2.1 A・AA）の確かめを足し、主な画面（サインインと対象・デプロイの一覧と詳細・右クリックのメニュー・新しくデプロイ・ドライラン・ジョブの一覧・アプリの設定）で影響が serious・critical の違反が無いことを確かめる（入れた時点で違反は 0 件） | `DataTable`（`KeyboardMenu`・`FirstMenuItem`）・`DeploymentDetail`・`wwwroot/table.js`（`focusIn`・メニューのキー）・`AccessibilityUiTests` |
| E 権限の不足の案内 | 「README の「必要な RBAC ロールと権限」を参照し…」だけでは何をすればよいか分からなかった。必要なロール（共同作成者か所有者）と、管理者に頼むことをその場で書き、資料の URL を添える。メッセージ・一覧の文の中の URL はリンクにし、既定のブラウザーで開く | `DesktopTerms.RbacGuide`・`Components/LinkedText.razor`（`Message`・`Lines`） |

- テスト: Core（`DesktopTermsTests` ほか、文を変えたテスト）、bUnit（`UxReviewScreenTests`: 上の説明と「詳しく」、行を選ぶまで帯を出さない、キーボードのメニューのフォーカス、詳細のメニューのフォーカス、URL のリンク）、Playwright（`RowMenuUiTests.The_Row_Menu_Should_Work_With_The_Keyboard_Only`・`AccessibilityUiTests`）、WebView2（`WebView2Tests`: Shift+F10 でメニュー・↓・Esc で表に戻る）。網羅率は Core・Blazor・table.js とも 100%
- URL のリンクのテストで、全角の「（」が URL に含まれる誤りが見つかり、直した（「（」「「」も URL の終わりとみなす）
- Core の変更（A・B・C の文）のため、WinUI 3 版のセッションに同じ仕様の反映を頼む（WinUI 3 の画面の文字〔XAML〕も同じ名前にそろえる）


### 16.23 リソースグループだけの行のメッセージの名前（オーナーの実機の確認、2026-11-16）
削除の予定のある、リソースグループだけのデプロイを選んで「Azure から削除…」を押すと、「 にはジョブがあるため、削除できません。…」と名前が抜けていた（アプリ名で書いており、リソースグループだけの行にはアプリ名が無い）。

- 行のメッセージに出す名前を `DeploymentRowViewModel.DisplayName` にまとめ、リソースグループだけの行は「rg（リソースグループだけ）」と書く（ジョブの一覧・まとめての削除と同じ書き方）。削除のジョブがある旨、期限・グループをまとめて変えたときの「変えたもの・変えなかったもの・変えられなかったもの」、期限を延ばしたものに使う
- 削除の計画の Markdown の見出しも、リソースグループだけの対象は「rg / 」ではなく「rg（リソースグループだけ）」にする
- テスト: Core（`ResourceGroupOnlyTests.Messages_Should_Name_A_Resource_Group_Only_Row_By_Its_Resource_Group`）。網羅率は Core 100%
- Core の変更のため、WinUI 3 版のセッションに反映を頼む

### 16.24 左のメニューの幅・畳む・アカウントのメニュー（オーナーの依頼、2026-11-16。オーナーの判断: 名前の表示は A・B・C のすべて、メニューは Azure Portal・コピー・切り替え・サインアウト）
左のメニューの幅を変えられず、長いアカウント名が読めなかった。また、アカウントの欄を使って UX を良くする操作が無かった。

| 項目 | 内容 | 主な場所 |
|---|---|---|
| A 名前の表示 | アカウントの欄は 2 行（ユーザー名・@ドメイン）。収まらなければ「…」で切り、マウスを置くと全文。アカウントのメニューの頭にも全文 | `SignInViewModel.UserLine`・`DomainLine`、`DesktopShell` |
| B 幅の変更 | 左のメニューの右端のつまみをドラッグして幅を変える（180〜420 px。既定は 240 px）。つまみにフォーカスを置いて ←/→ で 10 px ずつ、ダブルクリックで既定の幅。幅はアプリの設定（preferences.json）に保存し、起動し直しても残る | `NavigationPaneViewModel`・`IAppPreferences.NavigationPane`、`wwwroot/table.js`（`attachNavGrip`） |
| C 畳む | 上のボタンで、アイコンだけ（60 px）に畳む・広げる。畳んでいる間はつまみを出さず、メニューの名前はマウスを置くと出る。広げると前の幅に戻る | 同上 |
| アカウントのメニュー | アカウントの欄のクリック・右クリックで開く（ダブルクリックは気付きにくいため使わない）。「Azure Portal を開く」（サインインしたテナントの Portal を既定のブラウザーで）、「アカウント名をコピー」、区切りの後に「アカウントを切り替える…」（サインアウトしてから、アカウントを選んでサインインし直す）・「サインアウト…」。サインインしていなければ「サインインする」だけ。開くと最初の項目にフォーカスを置き、↑/↓・Home/End で動き、Esc で閉じてアカウントの欄に戻る | `MainViewModel.AccountMenu`・`SignInViewModel.SwitchAccountCommand`、`DesktopShell` |
| ジョブがあるときの確かめ | 終わっていないジョブ（実行中・予定）があるときにサインアウト・切り替えをすると、ジョブが Azure を操作できずに失敗することがあるため、先に尋ねる（「サインイン」の画面の「サインアウト」も同じ） | `SignInViewModel.ConfirmSignOut`・`MainViewModel.ConfirmSignOutAsync` |

- テスト: Core（`AccountAndNavigationTests`。前からある `TableTests` のサインアウトは、ジョブがあるため「はい」で答えるようにした）、bUnit（`NavigationShellTests`）、Playwright（`NavigationPaneUiTests`: ドラッグ・←/→・ダブルクリック・畳む・起動し直した後も残る、アカウントの 2 行・メニュー・Azure Portal・コピー・サインアウト）、WebView2（`WebView2Tests`: つまみのドラッグ・畳む・アカウントの右クリック）。網羅率は Core・Blazor・table.js とも 100%
- 既定の幅は、今までの見た目（幅 220 px と左右の余白で 236 px）に近い 240 px にした（幅は余白を含めて数える）
- Core の変更のため、WinUI 3 版のセッションに反映を頼む（WinUI 3 の NavigationView は標準で畳めるため、幅の変更とアカウントのメニューを中心に）

### 16.25 料金の目安の、削除したデプロイの分（オーナーの指摘、2026-11-16。オーナーの判断: 案 1 と案 2）
デプロイの一覧の料金の目安は、今 Azure にあるデプロイだけを数えていた。削除すると、そのデプロイの分が「全体」「今月分」から消え、削除した日までの料金が無かったことになると勘違いしやすかった。
案 3（Azure Cost Management の実績を読む）は、ロール（Cost Management 閲覧者など）が要り、反映が 8〜24 時間遅れ、サブスクリプションの種類によっては読めないため、見送った。

| 案 | 内容 | 主な場所 |
|---|---|---|
| 1 数える範囲を書く | 見出しを「料金の目安（今あるデプロイの全体）」、説明を「今ある n 件のデプロイの、デプロイから期限まで」にする。その下に「「全体」は今あるデプロイだけを数えます。削除したデプロイも、削除した日時までの料金はかかっています。このアプリで削除したものは「削除したデプロイ」と「今月分」に含めますが、CLI・MCP サーバー・別の PC で削除したものは含みません。実際の請求は、Azure Portal の Cost Management で確かめてください。」と、「Cost Management を開く」（サインインしたテナントの Cost Management を既定のブラウザーで） | `DeploymentCostBook.ScopeNote`・`TotalNote`、`MainViewModel.OpenCostManagement`、`DeploymentsPage` |
| 2 削除したデプロイを記録して数える | このアプリの削除のジョブ（期限での自動の削除を含む）が終わったら、削除した部分（消した Container App と、DB のデータを消したか。アプリ名・リージョン・デプロイの日時・スペック）と削除した時刻を、アプリの設定（preferences.json）に記録する（180 日・500 件まで。パスワードなどは含めない）。上部に「削除したデプロイ（今月）」（今月に削除したものの、今月の 1 日〔デプロイがその後ならデプロイ〕から削除までの分と件数）を出し、「今月分」に含める。今サインインして読めるサブスクリプションのものだけを数える。デプロイの日時が分からないものは数えない | `DeletedDeployment`・`IAppPreferences.DeletedDeployments`、`DeploymentListViewModel.RecordDeleted`・`DeletedDeployments`・`CostDeletedText`、`DeploymentCostBook.ForDeleted`・`DeletedText`・`ThisMonthText` |

- テスト: Core（`DeletedDeploymentCostTests`: 今月の中・先月から・先月に削除・デプロイの日時なし・単価を読んでいない、このアプリでの削除で記録し今月分に含める、180 日を過ぎた記録・読めないサブスクリプション、DB のデータを残した削除・リソースグループごとの削除、上限の件数、ファイルへの保存、Cost Management の URL）、bUnit（`UxReviewScreenTests`）、Playwright（`DeletedCostUiTests`: 削除すると「削除したデプロイ（今月）」が出て、起動し直しても残る。「Cost Management を開く」）。網羅率は Core・Blazor・table.js とも 100%
- Core の変更のため、WinUI 3 版のセッションに反映を頼む

### 16.26 ロックから戻ると画面が真っ白で「応答なし」・× で閉じると異常終了（オーナーの実機の確認、2026-11-17・18）
長い時間起動したまま PC をロックし、ロックから戻ると、画面が真っ白で「応答なし」になり、操作できなかった。オーナーのログ（11/17・11/18）を読んだ結果:

- 真っ白になった間（11/17 22:39 から 11/18 00:41）に、アプリ（.NET）の例外・警告は無い。00:41 に × を押した操作はウィンドウに届いて処理されており、UI スレッドは動いていた。
  画面を描く WebView2 のプロセス（msedgewebview2.exe）がロックからの復帰で止まった・落ちたとみられる（別のプロセスの子のウィンドウが止まると、親のウィンドウも「応答なし」になる）。
  アプリは WebView2 の `ProcessFailed` を受けておらず、ログにも残らず、真っ白のままだった
- 00:41:53 に × を押すと、`InvalidOperationException`（Window が閉じている場合、… Close … を呼び出せない）で異常終了していた。ジョブも期限のあるデプロイも無いときは
  閉じて終了するが、閉じている途中の `OnClosing` で `Exit`（`Close`）を呼んでいた。ジョブも期限のあるデプロイも無いときに × で閉じると、いつも異常終了していた
  （確認〔`--check`〕は `Exit` を直接呼んでおり、× の道筋を通していなかった）

| 対策 | 内容 | 主な場所 |
|---|---|---|
| ① × で閉じたときの異常終了 | 閉じて終了するときは、閉じている途中でもう一度閉じず、そのまま閉じる（`ShutdownMode` が `OnMainWindowClose` のため、アプリも終わる） | `MainWindow.OnClosing` |
| ② WebView2 の異常を受けて戻す | `ProcessFailed` を受けて、種類・理由・終了コードをログに残す。画面を描くプロセスが落ちた・応えないときは画面を読み直し、WebView2 の全体が落ちたときは WebView を作り直す（GPU などのほかのプロセスは、WebView2 が作り直すため、ログに残すだけ） | `MainWindow.OnProcessFailed`・`ReloadPage`・`RecreateWebView` |
| ③ ロックの解除・復帰で確かめる | Windows のロック・ロックの解除・スリープ・スリープからの復帰をログに残す。解除・復帰の 2 秒後に、画面が 5 秒以内に応えるかを確かめ、応えなければ WebView を作り直し、描かれていなければ読み直す（結果もログに残す） | `MainWindow.OnSessionSwitch`・`OnPowerModeChanged`・`CheckResponsiveAsync` |

- 画面を読み直す・作り直しても、ジョブ・一覧・設定は .NET の側（MainViewModel）にあるため消えない。始めの処理（前回のサインインの復元など）は 1 回だけ（`DesktopSession.StartAsync`）
- 確かめ: Windows の確認（`--check`）に、画面が応えるか（`responsiveCheck`）、CDP の `Page.crash` で画面を描くプロセスを落とした後に読み直して描き直すか（`rendererCrashRecovered`）、
  WebView を作り直して描き直し、入力欄の右クリックのメニューの設定も入るか（`webViewRecreated`）を足し、最後は × と同じ道筋で閉じて、正常に終了したか（`<報告>.closed`）を CI で確かめる
- 実機での確認: ロックから戻った後に画面が使えること。止まった場合は、ログに「画面（WebView2）のプロセスが止まりました」「画面の確かめ: …」が残る（手順書の 3.2 の 8b）

#### 16.26.1 応えるのに真っ白（オーナーの実機の確認、2026-11-18 の 2 回目）
16.26 の版でも、6 時間ほどのロック（01:22 から 08:37）から戻ると、画面が真っ白になった。今度は「応答なし」にならず、ログには「Windows のロックを解除しました」「画面の確かめ: 応えました」が残った。
タスク マネージャーでは、WebView2 のプロセス（GPU・マネージャー・画面）はすべて残り、CPU は 0%。画面のページは生きてスクリプトに応えるのに、描いたものがウィンドウに映っていない。

- BlazorWebView（10.0）の WPF 版は、WebView2 を `WebView2CompositionControl`（WebView2 が描いたものを取り込み、WPF の画面に映す）で使う（切り替える設定は無い）。
  ロック・スリープで WPF の描画（GPU）がいったん切れると、取り込みが途切れて戻らないことがある。また、Chromium はロックの間にウィンドウが隠れたとみなして描くのを止め（CalculateNativeWinOcclusion）、戻っても描き直さないことがある

| 対策 | 内容 | 主な場所 |
|---|---|---|
| 隠れ具合の判定を止める | WebView2 の起動の引数に `--disable-features=CalculateNativeWinOcclusion` を入れる（テストの CDP のポートの引数と合わせる） | `MainWindow.BrowserArguments` |
| 長いロック・スリープの後は作り直す | ロック・スリープの時刻を覚え、1 分以上たってから戻ったら（スリープからの復帰はいつも）画面を作り直す。短ければ、画面をいったん隠して出し直して描き直させる。その後、画面が応えるかとページから見た見え方（visible・hidden）をログに残す | `MainWindow.CheckAfterAsync`・`Repaint` |
| 開いていた画面に戻す | 今の画面を `DesktopSession.Page` に置き、作り直した後も同じ画面から描く（サインインの画面に戻らない） | `DesktopSession`・`DesktopShell` |
| 手で作り直す | 通知領域のアイコンのメニューに「画面を作り直す」（それでも真っ白のとき） | `MainWindow.CreateTray` |

- 確かめ: Windows の確認（`--check`）に、描き直しの後も画面が描かれて見えていること（`repainted`）、長いロックの後に作り直して、開いていたジョブの一覧から描くこと（`recoveredAfterLongLock`）を足し、CI で確かめる。bUnit（`NavigationShellTests`: 作り直した画面が、前の画面から描く）
- 実機での確認（2026-11-18、CI run 44203348759 の MSIX）: 6.1 分のロックから戻ると、白い画面の後、1 秒ほどで画面が出た。ログ: 09:47:23 ロックの解除 → 09:47:25 画面を作り直す → 09:47:28 「画面の確かめ: 応えました（ページの見え方: visible）」
- 読み直しの表示（オーナーの判断、2026-11-18: 白い画面の代わりに表示を出す）: 画面を作り直す・読み直す間（ロックの解除・スリープからの復帰の直後から、画面を描き終えるまで。画面のプロセスが落ちたとき・
  通知領域の「画面を作り直す」・画面の確かめで応えなかったときも）、WPF の側で画面の上に「画面を読み直しています…」「ジョブと一覧はそのまま残っています。数秒で元の画面に戻ります。」を重ねる
  （BlazorWebView は WebView2 の描いたものを WPF の画面の中に映すため、上に重ねられる）。色は Windows のアプリのモード（明るい・濃い）に合わせる。
  Windows の確認（`recoveredAfterLongLock`）で、作り直す間に 1 回出て、終わったら外れることを確かめる（`MainWindow.ShowOverlay`・`RecoverAsync`）
- 実機での確認（2026-11-19、CI run 44463835697 の MSIX）: ロックから戻ったときの「画面を読み直しています…」の表示と、元の画面に戻ることを、オーナーが確かめて OK

### 16.27 リリースの自動化・アプリ名・版の番号（オーナーの依頼、2026-12-17。オーナーの判断で Blazor Hybrid 版を採用した）
| 項目 | 内容 | 主な場所 |
|---|---|---|
| デスクトップのジョブ | `release.yml` の `desktop` ジョブを、WinUI 3 版（`src/TTDeployTool.Controller.Desktop`）から Blazor Hybrid 版（`.wapproj`）に切り替えた。x64・arm64 のバンドルの `.msixupload`（Store 用。署名なし）を作り、中身を確かめて Release に載せる。CI（`blazor-prototype-windows`）でも同じ作り方で作って確かめる（リリースのときに初めて失敗しないように） | `.github/scripts/build-desktop-store.ps1`・`release.yml`・`ci.yml` |
| タグ付けのワークフロー | 「Create Release」（`tag-release.yml`）: 版（X.Y.Z）を入れて実行すると、形・まだ無いタグか・今までの最新の版より大きいかを確かめ、実行したブランチ（ふつうは main）の最新のコミットにタグ `vX.Y.Z` を付けて push し、`release.yml` を呼ぶ（既定のトークンで push したタグでは、ほかのワークフローが動かないため。`release.yml` に `workflow_call` を足した）。タグを手で push しても、今までどおりリリースできる | `tag-release.yml`・`release.yml` |
| アプリ名 | スタート メニューなどの表示の名前から「Blazor Hybrid の試作」を消し、「TTDeployTool」にした（説明・サインイン時の起動の名前も）。ログの「起動しました（版 …・Blazor Hybrid）」も「起動しました（版 …）」に。パッケージの ID（Identity の Name）も、16.28 で `TTDeployTool` にした。リリースでは Partner Center で予約した名前（リポジトリの変数 `TT_DESKTOP_IDENTITY_NAME`） | `Package.appxmanifest`・`build-desktop-store.ps1` |
| 版の番号 | 0.8.x は、既に v0.9.0 まで出しているため使えない（版を戻すと、Release の並びと、Store・MSIX の更新〔版を上げないと更新できない〕が崩れる）。v0.10.0（試作の扱いを続ける）と v1.0.0（デスクトップアプリを入れた最初の正式版）を比べ、オーナーの判断で 1.0.x にした。Store の版は X.Y.Z.0 になる（評価用の Desktop Preview の 0.1.N より大きい） | — |

- Store への提出の自動化（msstore・Partner Center の提出の API）は、初回の提出を手作業で行った後に検討する
- `release.yml` と Desktop Preview は変えない決まりだったが、この項目はオーナーの依頼で `release.yml` を変えた（Desktop Preview は変えていない）

### 16.28 WinUI 3 版を消す・パッケージの ID・Azure の UI テストを移す（オーナーの判断、2026-12-17）
Blazor Hybrid 版を採用し、WinUI 3 版のブランチ（`feature/desktop-app`）は記録として PR（#51）を作って閉じた。WinUI 3 版を使う人はいない（評価版も外した）。

| 項目 | 内容 |
|---|---|
| 消したもの | WinUI 3 版のアプリ（`src/TTDeployTool.Controller.Desktop`）、FlaUI の UI テスト（`tests/TTDeployTool.Controller.Desktop.UITests`）、評価版のワークフロー（Desktop Preview。`.github/workflows/desktop-preview.yml`）、CI の `desktop`（WinUI 3 版の Store 用のパッケージ）・`desktop-ui`（FlaUI の UI テスト）のジョブと、`blazor-prototype-windows` の WinUI 3 版との比べ（ビルド・導入・計測）、WinUI 3 版の XAML を確かめる Core のテスト（`XamlContractTests`） |
| 移したもの | WinUI 3 版の Windows の実装（WAM のサインイン・通知・サインイン時の起動・DPAPI・クリップボード・Azure CLI のサインイン）を、WPF のホストの `Services` に移した（前はリンクで使っていた） |
| パッケージの ID | `TTDeployTool.BlazorPrototype`（CI の同じランナーに WinUI 3 版〔`TTDeployTool`〕も入れて比べるための名前）から `TTDeployTool` にした。直接起動したときのデータのフォルダーも `%LOCALAPPDATA%\TTDeployTool`。前の ID の版は別のアプリとして扱われるため、外してから入れ直す（設定・ジョブの記録は引き継がない） |
| arm64 | WPF のホストを x64・ARM64 でビルドできるようにした（`Platforms`、`RuntimeIdentifier` を Platform で選ぶ。`.wapproj` に ARM64 の構成）。Store 用のパッケージは x64・arm64 のバンドル |
| Azure の UI テスト | WinUI 3 版の `AzureUiTests`（FlaUI）を、Playwright の `AzureUiTests`（`tests/TTDeployTool.Controller.Desktop.Blazor.BrowserTests`）に移した。WPF のホストの UI テスト用のビルド（`/p:UiTestSignIn=true`: WAM の代わりに Azure CLI のサインイン）を起動し、WebView2 に CDP でつないで、サインイン → 新しくデプロイ（計画・今すぐ実行・完了と実行状況）→ デプロイの一覧（絞り込み・パスワードの表示・期限の変更）→ Azure から削除（リソースグループも）→ 同じ対象のジョブがあれば計画できない → 別の対象の予定と取り消し → 削除が終わり一覧から消える、を確かめる。Desktop System Test（`desktop-system-test.yml`）と手元での実行（`scripts/run-desktop-ui-tests.ps1`。先に `az login`）を切り替えた。WinUI 3 版にあった「閉じても通知領域に残り、もう一度起動すると出る」と「削除の実行中に別の対象のデプロイを同時に始めて止める」は、CI の `--check`・モックの UI テスト（`MockSystemTests` など）で確かめているため移していない |
| CDP のポート | 環境変数で WebView2 の CDP（リモートデバッグ）のポートを開く処理と、テスト用のデータのフォルダーを、テスト用のビルド（`UiTestMock`・`UiTestSignIn`）だけにした（リリースのビルドでは開けない） |
| ソリューション | `TTDeployTool.Desktop.slnx` を、Blazor Hybrid 版のプロジェクト（画面・WPF のホスト・`.wapproj`）とそのテストにした |
| ドキュメント | README のデスクトップアプリの節、`desktop-app-store.md`、`desktop-ui-tests.md`（冒頭に切り替えの注記）、Desktop Preview の文書（`desktop-preview.md`・`DESKTOP_PREVIEW_INSTALL.md`。冒頭に廃止の注記を入れ、記録として残す） |

- Azure の UI テストは料金がかかり、承認（systemtest の環境）が要るため、CI では動かさない（Linux の CI では、環境変数が無いのでスキップする）。最初の実行は、オーナーの承認を得て手動で行う
- Store 用のパッケージ（x64・arm64）を CI で作ると、arm64 のアップロード用のレイアウト（`obj\arm64\Release\PackageUploadLayout\…\wwwroot\_content\…`）のパスが 260 文字を超え、コピーできずに失敗した（MSB3021。b1dd9a1 の CI）。`build-desktop-store.ps1` で、リポジトリを短いドライブ名（`subst`）に割り当て、そこでビルドするようにした（release.yml と CI が同じスクリプトを使う）
- その次の CI で、バンドルに言語のリソースのパッケージ（`language-ja.msix`。機能を持たない）が入っていて、`check-msix.ps1` が機能の不足として失敗した。リソースのパッケージ（`ResourceId` がある）は版だけ確かめるようにした
- Desktop System Test の Blazor 版での最初の実行（run 50047515133、`feature/desktop-blazor-hybrid`、オーナーの承認）: サインインとサブスクリプションの一覧・読み直しは成功し、手順「パスワード」で失敗した（Azure には何も作っていない。リソースグループの後片付けも成功）。WinUI 3 版から移したテストが「次へ」を押して誤りを出す前提のままで、Blazor 版は「次へ」を押せなくして誤りを先に出すため、押せずに止まった。テストを、「次へ」が押せないことと誤り（`Wizard.Errors`）・理由（`Wizard.Blocked`）を確かめる形に直した
- 2 回目（run 50048993664、9eba224）: 本物の Azure へのデプロイ（計画・今すぐ実行・完了・実行状況）は成功し、デプロイの一覧のパスワードの表示で失敗した（リソースグループは後片付けで削除）。アプリのログでは、パスワードは読めていた。テストが「読み込む」を押した直後に、まだ読み込みが始まっていない「読み込む」が押せることを見て終わったとみなし、読み込みの途中で行を選んでパスワードを読んだため、読み込みが終わって行が作り直され、パスワードが前の行に残った（テストの待ち方の誤り。アプリは読み直しで行を作り直す設計）。読み込みが始まる（処理中の表示が出るか「読み込む」が押せなくなる）のを待ってから、終わるのを待つようにした
- 3 回目（run 50060471547、7f28be9）: パスワードの表示と期限の変更まで成功し、「Azure から削除…」で失敗した（リソースグループは後片付けで削除）。表の行を押すと選択が切り替わる（Blazor 版の表の動き）のに、テストの `SelectDeploymentAsync` が期限の変更の後も選んだままの行を押して選択を外し、選んだ行の操作の帯（「Azure から削除…」）が消えた。選んであれば押さないようにした（モックの UI テストの `MockUiTests`・`ScheduleInputTests`・`AccessibilityUiTests` 11 件は手元の Chromium で成功）
- 4 回目（run 50067816804、5bef1e5、2026-12-17）: **成功**（テスト 27 分 20 秒）。本物の Azure で、サインイン → 新しくデプロイ（計画・今すぐ実行・完了・実行状況）→ デプロイの一覧（絞り込み・パスワードの表示・期限の変更）→ Azure から削除（リソースグループも）→ 同じ対象のジョブがあれば計画できない → 別の対象の予定と取り消し → 削除が終わり一覧から消える、を Blazor Hybrid 版（WPF のホスト・WebView2・Playwright の CDP）で確かめた。1〜3 回目の失敗は、どれも WinUI 3 版から移したテストの書き方の誤りで、アプリの変更は要らなかった

### 16.29 Store をやめ、GitHub Release から DL して入れる（オーナーの判断、2026-12-18）
オーナーの依頼「Store 経由ではなく、DL してインストールできるようにしてください」で、案（固定の自己署名の証明書の MSIX〔推奨〕・信頼された証明書〔Azure Artifact Signing〕の MSIX・zip〔パッケージなし〕）を示し、オーナーの回答で **固定の自己署名の証明書の MSIX** にし、**Store 用のパッケージ（`.msixupload`）はやめた**。

| 項目 | 内容 |
|---|---|
| 配布物 | リリースに `ttdeploytool-desktop-vX.Y.Z.zip` と `ttdeploytool-desktop.cer`（署名の証明書の公開鍵。どの版でも同じ）を載せる。zip には `ttdeploytool-desktop-vX.Y.Z.msixbundle`（x64・arm64。.wapproj の SideloadOnly のバンドル）・`.cer`・`ttdeploytool-desktop-install.ps1`（`scripts/install-desktop.ps1`）・`Dependencies\x64`・`Dependencies\arm64`（依存するフレームワークのパッケージ）が入る |
| 署名 | サブジェクトがパッケージの発行元と同じ `CN=TTDeployTool` の、固定の自己署名の証明書（コード署名用、RSA 3072、10 年）。オーナーが `scripts/new-desktop-signing-certificate.ps1` で作り、リポジトリのシークレット `TT_DESKTOP_SIGNING_PFX`（PFX の Base64）・`TT_DESKTOP_SIGNING_PASSWORD` に登録する。証明書の期限の後も入れられるよう、署名に時刻印（`http://timestamp.digicert.com`）を付ける。シークレットが無ければ、リリースは最初の手順で止まる（CLI・MCP だけの Release を作らない） |
| 利用者の手順 | zip を展開し、`powershell -ExecutionPolicy Bypass -File .\ttdeploytool-desktop-install.ps1`。証明書が「信頼されたユーザー」（ローカル コンピューター）に無ければ、そのときだけ管理者の確認を出して入れ、`Add-AppxPackage -DependencyPath`（この PC のアーキテクチャの依存するパッケージ）で入れる（前の版があれば更新）。Windows PowerShell 5.1 でも動くよう、UTF-8 の BOM 付き・PowerShell 7 の構文なし。手順書は `docs/DESKTOP_INSTALL.md` |
| 作り方 | `.github/scripts/build-desktop-msix.ps1`（`build-desktop-store.ps1` から改めた）: 版を X.Y.Z.0 に → マニフェストの発行元と証明書のサブジェクトが同じかを確かめる → subst の短いドライブ名で .wapproj（SideloadOnly・AppxBundle=Always・x64\|arm64）→ `check-msix.ps1`（.msixbundle の署名〔AppxSignature.p7x〕・版・発行元・対象 OS・機能・アーキテクチャ。依存するフレームワークのパッケージは記録に出す）→ 公開鍵（.cer）と配布用の zip を書き出す。`Directory.Build.props` のプロパティは `DesktopBundleBuild` に改めた |
| CI | `blazor-prototype-windows` で、リリースと利用者の手順を通して確かめる: ① オーナーと同じく `new-desktop-signing-certificate.ps1` を Windows PowerShell 5.1 で動かして証明書を作る（4 つのファイルができ、「個人」のストアに残らない）→ ② リリースと同じく PFX と時刻印で v1.0.1 のバンドルと zip を作る（リリースに付く .cer が作った証明書と同じ）→ ③ アプリ・証明書・Windows App Runtime 2 を外す（Windows App Runtime は外せなければ記録に残す）→ ④ zip を展開し、インストールのスクリプトを Windows PowerShell 5.1 で動かして入れる（証明書を管理者として入れる・依存するパッケージも入れる・版 1.0.1.0）→ ⑤ 入れたアプリを起動して連携の確認（パッケージのアプリ・画面の描画・WebView2）。オーナーの質問「Actions などで実機確認できることは行いましたか？」で、①②③⑤を足した |
| テスト | `tests/scripts/CheckMsix.Tests.ps1`（10 件）を .msixbundle に合わせて書き直し、`tests/scripts/DesktopScripts.Tests.ps1`（15 件〔PR #53 のレビューの後〕: 構文・BOM・インストールのスクリプトの流れ〔証明書あり・なし・断られた・ファイルなし・依存するパッケージ〔x64・arm64・無い場合・arm64 の PC の x64 のシェル〕・パスの「'」と空白・古い証明書を外す〔一時的なストアで実際に動かす〕・更新と評価版の案内〕）を足した。スクリプトのテストは計 78 件 |
| ID と変数 | パッケージの ID は `TTDeployTool` / `CN=TTDeployTool` のまま（発行元のハッシュも同じため、CI の成果物から入れたものとデータのフォルダーが同じ）。リポジトリの変数 `TT_DESKTOP_IDENTITY_NAME`・`TT_DESKTOP_PUBLISHER`・`TT_DESKTOP_PUBLISHER_DISPLAY_NAME` は使わない。`TT_DESKTOP_CLIENT_ID` は使う（未設定なら既定のクライアント） |
| 文書 | `docs/DESKTOP_INSTALL.md`（新規）、README のデスクトップアプリの節、`desktop-app-store.md`・`desktop-app.md` の 8 章に、Store をやめた注記 |

- アプリの「Store の更新」の確認（`StoreContext`）は、Store 以外から入れたパッケージでは例外になり、「更新があります」を出さないだけで害は無いため残した。GitHub Release の新しい版を知らせる機能は、必要ならオーナーの判断で足す
- v1.0.0 の Release には Store 用の `.msixupload` が付いている（この変更の前に作ったため）。DL して入れられる最初の版は、この変更の後のリリース（例: v1.0.1）
- 最初の CI（a18a348）で、アプリが Windows App Runtime 2・VCLibs（Desktop を含む）のフレームワークのパッケージに依存していることが `check-msix.ps1` の記録で分かった（ランナーには入っていたため、入れるのは成功した）。入っていない PC では `Add-AppxPackage` が失敗するため、.wapproj が出力する Dependencies の x64・arm64 を zip に同梱し、インストールのスクリプトが `-DependencyPath` で一緒に入れるようにした
- 足した確認の最初の CI（4488bd5）で、リリースの経路（PFX と時刻印）の署名が、SignTool の「No file timestamp algorithm specified」で失敗した（時刻印のハッシュの方式〔/td〕が要る）。`AppxPackageSigningTimestampDigestAlgorithm=SHA256` を足した。リリースでだけ通る経路のため、CI で確かめていなければ、次のリリースで初めて失敗していた。あわせて、Windows App Runtime 2（ランナーには 2.7.2）が「使用中」で外せなかったため、外す前に前の手順で起動したアプリを止めるようにした
- 足した確認の 2 回目の CI（5020e16）は成功した。オーナーの証明書の作成（Windows PowerShell 5.1）、リリースと同じ PFX と時刻印での署名、外した状態からの初めてのインストール（管理者として証明書を入れる・版 1.0.1.0）、入れたアプリの起動（パッケージのアプリ・画面の描画・WebView2）を確かめた。Windows App Runtime 2（ランナーの 2.7.2）は、アプリを止めても「使用中」で外せず、zip の依存するパッケージを実際に入れる流れは確かめられていない（入っている版が新しいため、入れ直さない）。管理者の確認（UAC）が出る流れと、VCLibs の無い PC は、ランナーでは確かめられない

### 16.30 リリースの前の検証（検証のタグ vX.Y.Z-verify.N。オーナーの依頼、2026-12-18）
オーナーの質問「Create Release のワークフローに事前検証として組み込むのはいかがでしょうか？」に、案 A（Release を作る前にデスクトップアプリを検証）・案 B（タグを付ける前に検証）を示した。オーナーの提案「版＋"-"＋検証用を示す文字列＋連番のタグで事前検証を行い、検証 OK の場合のみ版のタグを付けてリリース」で、検証用の文字列は `verify`（rc は「そのまま正式版にできる候補」の意味で、検証に落ちたものに合わないため。オーナーの指摘）、検証の成果物は Actions の成果物だけ（GitHub のプレリリースにはしない）、イメージは検証の名前で push する（いずれもオーナーの回答）。

| 項目 | 内容 |
|---|---|
| Create Release（`tag-release.yml`） | 入力に `mode`（`verify` / `publish`）と `verify_number`（公開する検証の番号。省略すると最新）を足した。`verify`: 次の連番の検証のタグ `vX.Y.Z-verify.N` を付け（注記に実行の ID）、`release-build.yml` を呼ぶ。`publish`: 公開する検証のタグの実行が成功し、その実行が同じコミットの Create Release の実行で（`head_sha`・`path`）、成果物（`release-cli`・`release-desktop`・`release-image`）が残っていれば、`release-publish.yml` を呼ぶ（正式のタグはここでは付けない）。今までの最新の版は、正式のタグ（`vX.Y.Z`）だけから読む。続けて 3 回以上起動すると、GitHub の concurrency の仕様で待っている実行が取り消されるため、1 回ずつ実行する |
| `release-build.yml`（新規） | `cli`（テスト・CLI と MCP サーバーの EXE の zip）・`desktop`（本物の証明書と時刻印で署名・配布用の zip・`verify-desktop-install.ps1` でランナーに入れて起動）・`image`（正式の版の名前を付けずに `:X.Y.Z-verify.N` などで push し、digest を `release-image` に残す）。成果物は Actions の成果物（30 日）。版は検証のタグでなく X.Y.Z にし、ファイル名も正式版の名前にする（公開で作り直さずに載せ替えるため）。チェックアウトは `refs/tags/` で指定する |
| `release-publish.yml`（新規） | 指定の実行の成果物（CLI・MCP・デスクトップアプリ・イメージの digest）を取り、そろっていること・デスクトップアプリの証明書が今のシークレットの証明書と同じことを確かめてから、`gh release create --target <コミット>` で Release と正式のタグ（注記の無いタグ）を同時に作る（`--generate-notes`。先頭に検証のタグと実行を書く）。イメージは作り直さずに `docker buildx imagetools create` で digest のイメージに `:X.Y.Z` と（最新の版のときだけ）`:latest` を付け足す。最新の版でなければ（古い版の保守）、Release も Latest にしない |
| `release.yml` | タグ `vX.Y.Z` の手での push だけで動く（`-` の付くタグでは動かない）。`release-build.yml` と `release-publish.yml`（同じ実行の成果物）を続けて呼ぶ。`workflow_call` はやめた |
| 確認のスクリプト | `.github/scripts/verify-desktop-install.ps1`（新規）: アプリを止めてアプリ・証明書・Windows App Runtime 2 を外し、zip のインストールのスクリプトで入れて、証明書・版・Windows App Runtime を確かめ、起動して連携の確認をする。CI と `release-build.yml` が同じものを使う |
| 確かめたこと | タグの付け方のスクリプトを、仮のリポジトリと `gh` の代わりで動かした（検証の前の公開は止まる・連番が増える・検証の実行の失敗・成果物の期限切れで止まる・公開で同じコミットに正式のタグ・公開済み・古い版・形の違う版は止まる）。actionlint。ワークフローとしての動きは、次の実際のリリース（v1.0.1 の検証）で確かめる |

- 検証のタグは消さずに残る（どの実行で確かめたかの記録。不要なら消してよい）。GHCR にも `:X.Y.Z-verify.N` のイメージが残る
- 成果物の保存期間（30 日）を過ぎると公開できないため、検証からやり直す
- PR #53 の CodeRabbit のレビュー（インラインの 5 件は直した: 起動の確認は型まで真偽値の true を求める・チェックアウトは `refs/tags/`・証明書のパスの「'」・テストのアーキテクチャ・表の「|」）の、設計についての 6 件（いずれも Minor）を、オーナーの判断で提案どおり直した。
  - A1: タグの手での push では、確かめる前に正式の版の名前のイメージを push していた。ビルドの間は `:X.Y.Z-build.<実行 ID>` で push し、公開で名前を付ける
  - A2: 公開で、検証のイメージを名前（付け替えられる）で探していた。検証で push したイメージの digest を成果物（`release-image`）に残し、公開は `image@digest` に `:X.Y.Z` と `:latest` を付ける
  - A3: 公開で、成果物を取る前に正式のタグを付けていた（失敗するとタグだけ残り、同じ版でやり直せない）。Create Release の公開ではタグを付けず、`release-publish.yml` が成果物と証明書を確かめてから `gh release create --target <コミット>` で Release とタグを同時に作る。Release の後のイメージの名前付けの失敗は、その実行の「Re-run failed jobs」でやり直す（手順書の 6）
  - A4: 検証の後に証明書を入れ替えても、古い証明書の検証を公開できた。公開の前に、成果物の .cer が今のシークレットの証明書（PFX）と同じ拇印かを確かめる（Linux のランナーでも開けるよう、証明書を作るスクリプトの PFX は AES256 で暗号化する）
  - A5: 証明書を作り直した後、利用者の PC の古い証明書を外す仕組みが無く、手順書の外し方は新しい証明書も外していた。インストールのスクリプトが、新しい証明書を入れるときに同じサブジェクトの古い証明書を同じ管理者の確認で外す。手順書の外し方は拇印を指定する
  - A6: 公開は常に最新の検証を選んでいた。Create Release に `verify_number` を足し、実機で試した検証を指定して公開できるようにした（省略すると最新。試したものと違う検証を公開した場合の入れ直しを手順書に書いた）
  - テストを流したとき、Pester の差し替えで元の引数に `$PSBoundParameters`（差し替えの中では空）を使ったため、Get-ChildItem が引数なしでカレントフォルダー（リポジトリ）を一覧し、作業ツリーのファイルをテストの一時フォルダーに移して消した（コミット前の変更以外は git から戻した）。`$PesterBoundParameters` に直し、テストの間はカレントフォルダーを一時フォルダーにし、後始末は一時フォルダーの中だけ消すようにした
- レビュー用のサブエージェントのレビュー（CodeRabbit の再レビューが上限で行われなかったため。オーナーの依頼）で、次を直した。
  - タグ `vX.Y.Z` の手での push で古い版を公開すると、`:latest` と Release の Latest が古い版に戻っていた。正式のタグの中で最大の版のときだけ latest にする（`release-publish.yml` の `latest`。Create Release は常に最大）
  - インストールのスクリプトが、管理者の PowerShell に証明書のパスを `-Command` で渡していた（ネットワークドライブは管理者のセッションから見えない・連続した空白が壊れる）。証明書の中身（Base64）を埋め込んだ命令を `-EncodedCommand` で渡し、`X509Store` で古い証明書を外して入れる
  - 証明書を作るスクリプトが、「個人」のストアから証明書だけを消し、秘密鍵を PC に残していた。`Remove-Item -DeleteKey`
  - 公開で、検証のタグの注記の実行が、そのタグのコミットの Create Release の実行かを確かめていなかった。`head_sha` と `path` を確かめる
  - Create Release を続けて 3 回以上起動すると、待っている実行が取り消される（GitHub の concurrency の仕様）。手順書に 1 回ずつ実行すると書いた
  - arm64 の PC の x64 のシェル（エミュレーション）では環境変数が AMD64 になり、x64 の依存するパッケージを選んでいた。システムの環境変数（レジストリ）から本来のアーキテクチャを読む
  - 16.30 の表が A3〜A6 の前のままだった。今のコードに合わせた
- レビュー（指摘 7）とオーナーの判断で、デスクトップアプリのパッケージの版の 4 つ目を、リリースの検証の番号にした（`vX.Y.Z-verify.N` なら X.Y.Z.N。Store をやめたため、4 つ目を 0 にする決まりは要らない）。検証をやり直すと版が上がるため、前の検証を入れた PC もそのまま更新できる。次の版の X.Y.(Z+1).1 は、前の版のどの検証より大きい。タグの手での push（検証なし）と CI のバンドルの確認は、引数で渡す（手での push は 0、CI は 3 で 1.0.1.3 を確かめる）。`set-msix-identity.ps1`・`build-desktop-msix.ps1` に `-Revision`、`release-build.yml` に `revision` を足した。CLI・MCP の版は X.Y.Z のまま

- 最初の検証（`v1.0.1-verify.1`、run 50518859329）は成功した（本物の証明書で署名・ランナーで 1.0.1.1 を入れて起動）。オーナーの実機で zip のインストールのスクリプトを動かすと、証明書（前の CI の評価版の一時的な証明書 16 件を外して）は入ったが、`Add-AppxPackage -DependencyPath` が 0x80073D02（使用中）で失敗した。同梱の依存するパッケージ（VCLibs・Windows App Runtime）を、PC に入っているかに関係なく渡していたため、入っているフレームワークを入れ直そうとし、それを使うアプリ（iCloud・ウィジェットなど）が動いていて止まった（ランナーでは使うアプリが動いていない）。依存するパッケージの AppxManifest.xml の ID を読み、同じアーキテクチャで同じか新しい版が入っているものは渡さないようにした（テスト 2 件。計 81 件）。公開は検証の成果物を載せるため、この直しを含む検証（`v1.0.1-verify.2`、パッケージの版 1.0.1.2）をやり直してから公開する
- 依存するパッケージを渡さずに入れても、0x80073CF6（`language-ja` の resources.pri の結合で 0x80070490）で入れられなかった（オーナーの実機、日本語の Windows）。バンドルで言語のリソースが別のパッケージ（`language-ja`）に分けられ、日本語の Windows でだけそれが使われて結合に失敗していた（英語のランナーでは使われず、CI では通っていた）。.wapproj に `AppxBundleAutoResourcePackageQualifiers=DXFeatureLevel` を足して言語で分けないようにし、`check-msix.ps1` はリソースのパッケージがあれば失敗にした
- 2 回目の検証（`v1.0.1-verify.2`、run 50599564452、7151eac、パッケージの版 1.0.1.2）は成功した。オーナーの実機（日本語の Windows）で、依存するパッケージを入れずに（入っているため）アプリを入れられ、起動・サインイン・通知まで OK だった。前の版のスクリプトが残ったフォルダーで動かすと前と同じに失敗するため、新しいフォルダーに展開し、スクリプトのハッシュ（SHA-256）で確かめる
- オーナーの依頼でアイコンを新しくしたため（16.31）、v1.0.1 に入れるために 3 回目の検証（`v1.0.1-verify.3`、run 51289184858、47cfab2、パッケージの版 1.0.1.3）を実行し、成功した。成果物の `.msixbundle` の画像・`.ico`・左のメニューの印がリポジトリの新しいアイコンと同じことを確かめ、オーナーの実機でも OK だった
- オーナーの承認で、公開（`mode=publish`、`verify_number=3`、run 51299358057）を実行し、`v1.0.1`（47cfab2）を作り直さずに公開した（2026-12-23）。Release は latest になり、CLI・MCP サーバー・デスクトップアプリの zip と証明書を載せた。タイトルと説明は、オーナーが GitHub の画面で直した（この環境からは Release を編集できない）

### 16.31 アイコンを新しくする（オーナーの依頼、2026-12-23。オーナーの判断: 案 D）
「モダンでおしゃれなものに」との依頼で、案を作り、大きさ別の一覧と、タイトルバー・タスクバー・トレイ・通知・スタートメニュー・左のメニュー・スプラッシュに置いた見本で見比べた（検討の画像はリポジトリに残さない）。オーナーの判断: 「TT」を残す、雲を残す（無いとクラウド感が無くなる）、シンプルでおしゃれな方向。案 D（青 `#2B88F0` から紫 `#4F46E5` のグラデーションの角丸の四角に、白い雲とオレンジ `#FF6B00`〜`#FFB547` の「TT」）にした。

- 元の SVG は `docs/design/desktop/icon/TTDeployTool_icon.svg` の 1 つだけにした（小さいサイズでも形がつぶれないため、小さい版 `TTDeployTool_icon_small.svg` は消した）
- `docs/design/desktop/icon/render.js` で、SVG から MSIX の画像（`Blazor.Package/Images/*.png`）・exe と通知領域の `.ico`（`Blazor.Wpf/Assets/TTDeployTool.ico` と `docs/design/desktop/icon/TTDeployTool.ico`。前と同じ、PNG を詰めた 16・24・32・48・64・128・256 ピクセル）・左のメニューの印（`Blazor/wwwroot/icon.svg`）をまとめて作る（リポジトリのルートで `node docs/design/desktop/icon/render.js`）
- ファイルの名前・置き場所は変えていないため、プロジェクト・MSIX の設定は変えていない
- 3 回目の検証（`v1.0.1-verify.3`）でオーナーの実機で見た目を確かめ、v1.0.1 として公開した（16.30）

