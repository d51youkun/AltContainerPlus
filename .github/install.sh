#!/bin/sh
# AltContainerPlus terminal installer v2 (for a-Shell)
# Downloads the latest AltContainer.ipa, pairs this device from
# Developer Mode (RemotePairing host, the same flow as E-Sign), and
# shows the sign-in / signing / install steps.
# Usage (connect LocalDevVPN first, then run in a-Shell):
#   curl -fsSL https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/install.sh | sh

SOURCE_URL="https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/apps_altcontainerplus.json"
NIGHTLY_IPA_URL="https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/AltContainer.ipa"
SOURCE_FILE="apps_altcontainerplus.json"
PAIRING_FILE="AltContainer-pairing.plist"
DOCS_DIR="$HOME/Documents"
if [ ! -d "$DOCS_DIR" ]; then
  DOCS_DIR="."
fi

# Print the newest file matching the given globs (empty if none).
newest_file() {
  ls -t "$@" 2>/dev/null | head -n 1
}

echo "=== AltContainerPlus ターミナルインストール ==="
echo ""
echo "[1/5] 開始します。"
echo "LocalDevVPN に接続してから実行してください（ペアリングとダウンロードに使います）。"

echo "[2/5] 最新バージョンを確認しています..."
if ! curl -fsSL "$SOURCE_URL" -o "$SOURCE_FILE"; then
  echo "エラー: ソース JSON の取得に失敗しました（[2/5] ソース取得）。"
  echo "ネットワーク（LocalDevVPN の接続）を確認して、もう一度実行してください。"
  echo "また、a-Shell では curl は同時に1つだけ実行できます。他の curl や E-Sign のセットアップが動いている場合は、終わってから再実行してください。"
  exit 1
fi
echo "ソース JSON を取得しました。"

IPA_URL="$NIGHTLY_IPA_URL"
VERSION=""
if command -v python3 >/dev/null 2>&1; then
  VERSION=$(python3 -c "import json; d=json.load(open('$SOURCE_FILE')); print(d['apps'][0].get('version',''))" 2>/dev/null)
  PARSED_URL=$(python3 -c "import json; d=json.load(open('$SOURCE_FILE')); print(d['apps'][0].get('downloadURL',''))" 2>/dev/null)
  if [ -n "$PARSED_URL" ]; then
    IPA_URL="$PARSED_URL"
  fi
fi
if [ -n "$VERSION" ]; then
  echo "最新バージョン: $VERSION"
fi
echo "ダウンロードURL: $IPA_URL"
echo ""

echo "[3/5] AltContainer.ipa をダウンロードしています..."
if ! curl -fSL "$IPA_URL" -o "AltContainer.ipa"; then
  echo "エラー: AltContainer.ipa のダウンロードに失敗しました（[3/5] IPA ダウンロード）。"
  echo "ネットワークを確認して、もう一度実行してください。"
  echo "また、a-Shell では curl は同時に1つだけ実行できます。他の curl や E-Sign のセットアップが動いている場合は、終わってから再実行してください。"
  exit 1
fi
echo "ダウンロード完了: AltContainer.ipa"
ls -lh AltContainer.ipa 2>/dev/null
echo ""

echo "[4/5] ペアリングファイルの用意（デベロッパモード）..."
echo "ペアリングファイルは、iOS のデベロッパモードのペアリングでこの端末上から取得します（Mac / PC は不要です）。"
echo ""

# Where pymobiledevice3 stores RemotePairing records (best effort).
RECORDS_DIR="$HOME/.local/share/pymobiledevice3"
if command -v python3 >/dev/null 2>&1; then
  PYDIR=$(python3 -c "
try:
    from pymobiledevice3.pair_records import create_pairing_records_cache_folder as f
except Exception:
    try:
        from pymobiledevice3.remote.tunnel_service import create_pairing_records_cache_folder as f
    except Exception:
        f = None
print(f() if f else '')
" 2>/dev/null)
  if [ -n "$PYDIR" ]; then
    RECORDS_DIR="$PYDIR"
  fi
fi

PAIRING_PATH=""
EXISTING=$(newest_file "$DOCS_DIR"/*[Pp]airing*.plist "$DOCS_DIR"/remote_*.plist)
if [ -n "$EXISTING" ]; then
  PAIRING_PATH="$EXISTING"
  echo "既存のペアリングファイルが見つかりました: $PAIRING_PATH"
  echo "このファイルをそのまま使い回せます（再ペアリングは不要です）。"
else
  STORED=$(newest_file "$RECORDS_DIR"/remote_*.plist)
  if [ -n "$STORED" ]; then
    if cp "$STORED" "$DOCS_DIR/$PAIRING_FILE" 2>/dev/null; then
      PAIRING_PATH="$DOCS_DIR/$PAIRING_FILE"
      echo "保存済みのペアリングファイルを Documents にコピーしました: $PAIRING_PATH"
      echo "このファイルをそのまま使い回せます（再ペアリングは不要です）。"
    fi
  fi
fi

if [ -z "$PAIRING_PATH" ]; then
  if ! command -v pymobiledevice3 >/dev/null 2>&1; then
    echo "pymobiledevice3 が見つかりません。導入を試みます..."
    PIP=""
    if command -v pip3 >/dev/null 2>&1; then
      PIP="pip3"
    elif command -v pip >/dev/null 2>&1; then
      PIP="pip"
    fi
    if [ -n "$PIP" ]; then
      $PIP install pymobiledevice3 </dev/null
    fi
  fi

  if command -v pymobiledevice3 >/dev/null 2>&1; then
    echo "ペアリングを開始します。この端末（a-Shell）がペアリングホストとして表示されます。"
    echo "  1) LocalDevVPN に接続したままにする"
    echo "  2) 設定 → プライバシーとセキュリティ → デベロッパモード を開く"
    echo "  3) 「Pair with AltContainer」（開発者 → その他のデバイス に表示される AltContainer）をタップする"
    echo "  4) この画面に表示される6桁のペアリングコードを入力する"
    echo "（中断するときは Ctrl+C を押してください）"
    echo ""
    pymobiledevice3 remote pair-host --name "AltContainer" </dev/null
    echo ""
    STORED=$(newest_file "$RECORDS_DIR"/remote_*.plist)
    if [ -n "$STORED" ]; then
      if cp "$STORED" "$DOCS_DIR/$PAIRING_FILE" 2>/dev/null; then
        PAIRING_PATH="$DOCS_DIR/$PAIRING_FILE"
        echo "ペアリングファイルを保存しました: $PAIRING_PATH"
      else
        PAIRING_PATH="$STORED"
        echo "ペアリングファイル: $PAIRING_PATH"
      fi
    else
      echo "注意: ペアリングファイルが見つかりませんでした。ペアリングが完了しなかった可能性があります。"
      echo "LocalDevVPN の接続とデベロッパモードの設定を確認して、もう一度実行してください。"
    fi
  else
    echo "pymobiledevice3 を用意できませんでした。次の手順でもペアリングできます:"
    echo "  1) LocalDevVPN に接続する"
    echo "  2) StikDebug、または E-Sign のセットアップを開始し、ペアリングコードを表示させる"
    echo "  3) 設定 → プライバシーとセキュリティ → デベロッパモード → 「Pair with ...」でコードを入力する"
    echo "  4) 取得したペアリングファイルを AltContainer に取り込む（次のステップ参照）"
  fi
fi
echo ""

echo "[5/5] インストール（ペアリング → サインイン → 署名 → インストール）"
if [ -n "$PAIRING_PATH" ]; then
  echo "  ペアリング: $PAIRING_PATH をファイル App から AltContainer に取り込んでください。"
else
  echo "  ペアリング: [4/5] で取得したペアリングファイルを、ファイル App から AltContainer に取り込んでください。"
fi
echo "    取り込んだペアリングファイルは AltContainer が保持し、内蔵ストア・StikDebug と使い回すので、毎回ペアリングし直す必要はありません。"
echo "  サインイン → 署名 → インストール: ダウンロードした AltContainer.ipa を E-Sign / AltStore で開き、Apple ID でサインインすると、署名とインストールが行われます。"
echo "  ※ ターミナル内での署名・インストールの自動化は、AltContainer 本体のターミナル機能として別途開発中です。"
echo ""
echo "=== 完了 ==="
