# StickContainer 統合ストアアプリ（StoreApp）

StickContainer 8.2.0 の内蔵アプリ。StikStore を参考に、AltStore と
StikDebug の公開資産から自前で構築した統合アプリで、1つで
「ストア（署名・インストール・リフレッシュ）」と「JIT 有効化」を担う。

## 構成

- 署名・アカウント: AltSign（rileytestut/AltSign @1c44cfd、CI で取得）
  - サインインは AltStore Classic と同じ方式：リモート anisette
    サーバー（v3 プロトコル）から anisette データを取得し、GSA SRP
    認証する。端末内 PKM プロビジョニングは行わない
    （`Sources/AnisetteClient.swift` にレシピを明記）。
- デバイス接続: StikDebug 同梱の idevice Rust FFI
  （`libidevice_ffi.a` + `idevice.h`、StikDebug @63713ea から CI で取得）
  - RemotePairing トンネル → lockdownd / AFC /
    installation_proxy / debugserver。AltServer プロトコルは不使用。
- UI: SwiftUI、全部日本語、アクセントカラーは青がデフォルト。

## ビルド（CI: build-rebuild.yml）

1. StikDebug のソースアーカイブから `Vendor/idevice/` へ FFI 資産を配置
2. AltSign を clone（submodule 込み）し、`MACH_O_TYPE=staticlib` で
   AltSign.framework をビルドして `Vendor/AltSignBuild/` へ配置
   （動的になった場合はパッケージング前に .app へ埋め込むフォールバックあり）
3. XcodeGen でプロジェクト生成 → xcodebuild で StoreApp.app をビルド
4. パッケージングで dylibify 変換し、ホストの
   `Frameworks/StoreApp.framework` として内蔵

`Vendor/` の中身は .gitignore 済み（リポジトリには入れない）。

## ホストとの接続

- 起動 ID は `builtinStore`、HOME は `Documents/Store`
  （ホスト側パッチの LCBootstrap / BuiltInStoreAppInfo が担当）。
- ペアリングファイルはホストが `Documents/Store/Documents/` に
  `pairingFile.plist` / `rp_pairing_file.plist` として種まきする
  （LCPairingFileSync.placeIntoBuiltinStoreApp）。アプリ内設定から
  直接読み込むこともできる。
- LCDataUUID: 8FA183E8-82F0-46D2-AF7B-247E9C1A3459
  （packaging/LCAppInfo-Store.plist）
