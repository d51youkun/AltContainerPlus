# AltContainerPlus

iOSアプリを実際にインストールせずに実行できるコンテナアプリです。
[SideloadLabs/LiveContainerPlus](https://github.com/SideloadLabs/LiveContainerPlus)（LiveContainerのフォーク）を土台に、**iPad最適化・完全日本語・高速起動**を目指して開発しています。

## AltStore用ソース

**[AltStoreにソースを追加する](altstore://source?url=https://raw.githubusercontent.com/d51youkun/AltContainerPlus/main/.github/apps_altcontainerplus.json)**（iPhone / iPadでタップするとAltStoreが開いてそのまま追加できます）

**[SideStoreにソースを追加する](sidestore://source?url=https://raw.githubusercontent.com/d51youkun/AltContainerPlus/main/.github/apps_altcontainerplus.json)**

手動で追加する場合はこのURLをコピーしてください：

```
https://raw.githubusercontent.com/d51youkun/AltContainerPlus/main/.github/apps_altcontainerplus.json
```

このソースで配布するのは **AltStore内蔵版（`AltContainer.ipa`、beta/nightly）のみ** です。内蔵ストアなしの軽量版（`AltContainer-Lite.ipa`）もリリースから直接ダウンロードできます。新ビルドが出ると自動で最新を指します。

## AltContainerPlusの独自変更（土台との差分）

- **完全日本語化**：未訳だった135キーをすべて翻訳（アップデートタブ、アプリアイコン変更、開発者設定、ストレージ管理など）。全461キー日本語対応
- **iPad最適化**：初回起動時の既定レイアウトをグリッドに。アプリ一覧・アップデート画面のカード列数が画面幅に適応
- **起動高速化**：起動時の一時ファイル掃除をバックグラウンド化し、ショートカットのブックマーク／WebClipからの起動で初回表示を優先
- **アイコン変更エラーの修正**：ゲストアプリのアイコン定義と実ファイルが食い違うとアイコン生成が失敗しエラーになっていた問題を修正（生成失敗時はキャッシュ保存をスキップして継続）
- **アイコン書き出し**：アプリ設定のアイコン変更画面から、表示中のアイコン画像（カスタムアイコン含む）をPNGで共有・保存可能に
- **上流追従の自動化**：LiveContainer / LiveContainerPlus / AltStore / SideStore / StikDebug の新リリースを毎日自動チェックし、検出したら取り込み用PRを自動作成（`.github/workflows/sync_upstream.yml`）
- **AltStore / StikDebug のクイック起動**（4.5.0）：アプリ一覧の左上に AltStore と StikDebug のアイコンを配置。未導入の場合は初回タップで公式IPAを自動インストールします。AltStoreがAltServerを発見できるよう Bonjour（`_altserver._tcp`）にも対応
- **ショートカット起動の高速化**（4.5.0）：ショートカットアプリの「Launch App」から起動した場合も、対象アプリだけを先読みする高速起動が効くようになりました
- **ペアリングファイルの自動同期**（4.5.0）：StikDebugでペアリングすると、AltContainerに戻った時点でペアリングファイルを自動で取り込み、StikDebug側にも配置し直します（設定タブのJIT欄から手動取り込みも可能）
- **内蔵ストアをAltStoreに置き換え**（5.0.0）：これまで内蔵していたSideStoreを、最新版 **AltStore Classic 2.3.3** に丸ごと置き換え。コンテナを作らずAltContainerの中でそのまま実行され、「AltContainerに戻る」ボタンと証明書の吸い出しも従来どおり使えます。AltStore本体の新バージョンが出たらビルド時に自動で最新を取り込みます
- **StikDebugの同梱**（5.0.0）：StikDebugのIPAをアプリに同梱し、初回起動時に自動でインストールされます（自分で入れる必要はありません）。同梱版もビルド時に最新リリースへ自動更新されます

## 開発ロードマップ

- StikDebugの2プロセス構成化（同一コンテナ内JITのクラッシュ構造対策）
- AltStore本体の日本語化（現行のAltStoreには文字列テーブル自体が存在しないため、ソースレベルでの対応を検討中。ホスト側の案内文は日本語化済み）
- .deb注入の強化（依存解決、インストーラスクリプト対応範囲の拡大）
- AltStore本体の日本語化とiPad向けUI

## ビルド

GitHub Actions（`Xcode - Build`）が push のたびに未署名IPAをビルドし、nightlyリリースに公開します。

## ライセンス

AGPL-3.0（上流のLiveContainer / LiveContainerPlusを継承）
