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

通常版（`AltContainer.ipa`）と SideStore内蔵版（`AltContainer+SideStore.ipa`）の2種類を配信しています。新ビルドが出ると自動で最新を指します。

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

## 開発ロードマップ

- 内蔵AltStore（リモートAltServer前提）と内蔵StikDebugの2プロセス構成化（同一コンテナ内JITのクラッシュ構造対策）
- SideStoreからの証明書・ペアリングファイルの公式URLスキーム経由の引き継ぎ、AltStore方式の自動リフレッシュ（期限表示・Refresh All）
- .deb注入の強化（依存解決、インストーラスクリプト対応範囲の拡大）
- AltStore本体の日本語化とiPad向けUI

## ビルド

GitHub Actions（`Xcode - Build`）が push のたびに未署名IPAをビルドし、nightlyリリースに公開します。

## ライセンス

AGPL-3.0（上流のLiveContainer / LiveContainerPlusを継承）
