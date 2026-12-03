#!/bin/sh
# AltContainerPlus terminal installer (for a-Shell)
# Downloads the latest AltContainer.ipa and shows the next steps.
# Usage (connect LocalDevVPN first, then run in a-Shell):
#   curl -fsSL https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/install.sh | sh

SOURCE_URL="https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/apps_altcontainerplus.json"
NIGHTLY_IPA_URL="https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/AltContainer.ipa"
SOURCE_FILE="apps_altcontainerplus.json"

echo "=== AltContainerPlus ターミナルインストール ==="
echo ""
echo "[1/5] 開始します。"

echo "[2/5] 最新バージョンを確認しています..."
if ! curl -fsSL "$SOURCE_URL" -o "$SOURCE_FILE"; then
  echo "エラー: ソース JSON の取得に失敗しました（[2/5] ソース取得）。"
  echo "ネットワーク（LocalDevVPN の接続）を確認して、もう一度実行してください。"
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
  exit 1
fi
echo "ダウンロード完了: AltContainer.ipa"
ls -lh AltContainer.ipa 2>/dev/null
echo ""

echo "[4/5] ペアリングファイルの確認..."
if command -v pymobiledevice3 >/dev/null 2>&1; then
  echo "pymobiledevice3 が見つかりました。ペアリングファイルを作る手順:"
  echo "  1) iPad を USB で Mac / PC に接続する"
  echo "  2) pymobiledevice3 pair を実行してペアリングする"
  echo "  3) 生成されたペアリングファイルを AltContainer に取り込む"
  echo "  （取り込んだペアリングファイルは AltContainer が保持し、内蔵ストアや StikDebug と使い回します）"
else
  echo "pymobiledevice3 が見つかりません。ペアリングファイルを作るには Mac / PC に導入してください:"
  echo "  pip install pymobiledevice3"
  echo "  導入後に pymobiledevice3 pair でペアリングし、生成されたペアリングファイルを AltContainer に取り込んでください。"
fi
echo ""

echo "[5/5] 次のステップ"
echo "  1) ダウンロードした AltContainer.ipa を E-Sign / AltStore で開いてインストールしてください。"
echo "  2) ペアリングファイルは AltContainer が保持して使い回すので、内蔵ストアや StikDebug で改めてペアリングする必要はありません。"
echo ""
echo "=== 完了 ==="
