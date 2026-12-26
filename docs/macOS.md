# MMViewer for Mac

macOS向けの閲覧専用Markdown・Mermaidビューアーです。macOS 12以降を対象に、Apple SiliconとIntelの両方を含むUniversalアプリとしてビルドします。実行時にNode.jsや追加のWebViewランタイムを入れる必要はありません。

## 起動とファイルの開き方

`dist/MMViewer.app`をダブルクリックしてください。アプリをApplicationsフォルダへコピーして使うこともできます。

Command+OでMarkdownファイルを、Command+Shift+Oでフォルダを開きます。ファイルやフォルダを画面へドラッグ＆ドロップして開くこともできます。Finderの「このアプリケーションで開く」からMMViewerを選ぶと、起動中のウインドウへ文書を追加します。

ターミナルから開く場合は、次のように指定してください。

```sh
open -a /path/to/MMViewer.app /path/to/document.md
```

ファイルを直接開いた場合は、その親フォルダも一覧へ登録します。フォルダ一覧には`.md`と、それを含む階層だけを表示します。`.markdown`はファイルを指定して開けます。フォルダの右クリックから展開、折りたたみ、登録順の変更、一覧からの削除ができます。

一覧のファイルを右クリックすると、「開く」「Finderで表示」「ファイルパスをコピー」を使えます。フォルダもFinderで表示し、パスをコピーできます。コピーするのは右クリックした項目の絶対パスです。表示中の文書のパスは、「ファイル」メニューの「ファイルパスをコピー」から取得できます。

「リストから削除」は登録だけを解除します。元の文書と開いているタブは残り、その配下のタブは自動更新を停止します。「フォルダを開く」で登録し直すと、自動更新を再開します。

## 操作

| 操作 | ショートカット |
| --- | --- |
| ファイルを開く | Command+O |
| フォルダを開く | Command+Shift+O |
| 新しいタブ | Command+T |
| タブを閉じる | Command+W |
| 閉じたタブを復元 | Command+Shift+T |
| 次／前のタブ | Control+Tab／Control+Shift+Tab |
| サイドバーの表示切り替え | Command+B |
| 本文検索 | Command+F |
| 次／前を検索 | Command+G／Command+Shift+G |
| 検索欄で次／前を検索 | Enter／Shift+Enter |
| 検索欄を閉じる | Esc |
| 拡大／縮小 | Command+＋／Command+－、Command+ホイール |
| 100%に戻す | Command+0 |
| ソース表示 | Command+U |
| 再読み込み | Command+R、F5 |
| ライト／ダーク切り替え | Command+Shift+D |

タブの並べ替えは「ウインドウ」メニューの「タブを左へ移動」「タブを右へ移動」を使います。全幅表示と自動更新停止は「表示」メニューから切り替えます。本文は選択・コピーできます。

## 読み込みと保存

UTF-8、BOM付きUTF-8、BOM付きUTF-16に対応します。不正なUTF-8はエラーを表示し、「ファイル」メニューの「CP932で開き直す」で再読み込みできます。1文書の上限は10 MiBです。

本文の読み込みとMarkdown解析、フォルダ走査はバックグラウンドで行います。シンボリックリンクは一覧の走査対象から除外し、128階層より深いフォルダは省略します。ファイルは2秒間隔で変更を確認し、フォルダはFSEventsの通知と30秒間隔の再確認で更新します。選択していないタブは、変更を検知した後の選択時に本文を読み直します。削除された文書は、表示中の本文を残して状態を表示します。

タブ順、選択タブ、拡大率、ソース表示、読書位置、自動更新停止、登録フォルダ、除外フォルダ、展開状態、テーマ、サイドバー幅をmacOSの環境設定へ保存します。設定のドメインは`jp.hiroyukitsunoda.MMViewer`です。本文は保存しません。自動更新を停止したタブは、再起動時に本文を読み込まず、タブの選択や手動更新で読み込みます。

## 描画とWindows版との差

Markdownは既存版と同じmd4cを使います。Mermaidは同梱済みの公式エンジン11.17.2とELK、ZenUML、KaTeXをWebKit上で動かし、オフラインで描画します。`securityLevel: strict`、図ソース1 MB、辺5,000本の上限を維持しています。1図の描画を30秒で打ち切り、エラーとソースを表示します。

Mac版では本文と図をWebKitで表示します。Windows版のGDI+描画や画像キャッシュ、画素数制限とは実装が異なります。図はSVGなので拡大しても文字がぼやけません。コードブロックは等幅で表示し、構文の色分けは行いません。タブと登録フォルダの並べ替えはメニューで操作します。

ローカル画像は文書と同じフォルダか、その配下のPNG、JPEG、GIF、BMP、WebPを表示します。1画像は32 MiBまでです。フォルダ外の画像、SVG画像、リモート画像は代替テキストになります。HTTP(S)リンクはクリックしたときだけ既定ブラウザーで開きます。Markdown内の生HTMLはテキストとして扱い、埋め込みスクリプトは実行しません。

## ビルドと検証

XcodeのCommand Line ToolsとCMake 3.24以降が必要です。通常のビルドでは、同梱済みのMermaid資産とアイコンをそのまま使います。

```sh
./scripts/build-macos.sh --test
open dist/MMViewer.app
```

このスクリプトはUniversalアプリをビルドし、CTestの3件を実行してから`dist/MMViewer.app`へ配置します。最後にローカル実行用のアドホック署名を付けます。Developer ID署名とAppleの公証は含みません。

Apple Siliconだけをビルドする場合は、次のように指定できます。

```sh
MMVIEWER_ARCHS=arm64 ./scripts/build-macos.sh --test
```

| CTest名 | 確認する内容 |
| --- | --- |
| mac_core | 日本語・文字コード、Markdown解析、サイズ上限、パス、走査、除外、シンボリックリンク |
| mac_web | 実際のWebKitと公式Mermaid、ELK、構文エラー、ローカル画像、外部画像の拒否、検索、ソース表示 |
| mac_app | タブ、設定復元、自動更新、停止・手動更新、フォルダ除外、ファイル削除、単一起動と引数転送 |

WebKitとAppKitのテストはmacOSのログイン済みGUIセッションで実行します。テスト用の文書と環境設定は専用の一時領域を使います。利用者の文書やセッションは変更しません。

## 実装の入口

`src/macos/App.mm`がウインドウ、タブ、フォルダ一覧、監視、セッションを管理します。`Core.mm`は文書読み込み・文字コード・フォルダ走査、`Web.mm`はローカル資産の配信とWebKit、`Instance.mm`は単一起動と引数転送を担当します。

WebKitのローカル資産配信にはAppleの[WKURLSchemeHandler](https://developer.apple.com/documentation/webkit/wkurlschemehandler)を使います。CMakeはmacOSの場合だけMac用ターゲットを選択し、Windows用ソースと既存のMermaid資産は変更しません。
