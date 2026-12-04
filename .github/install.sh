#!/bin/sh
# AltContainer セットアップ v3 (a-Shell)
# AppleJr (E-Sign) のインストーラと同じ進め方に揃えた1本道バージョン:
# 準備 → ペアリング → ダウンロード → インストール案内。
# 使い方: LocalDevVPN に接続してから a-Shell で
#   curl -fsSL https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/install.sh | sh
# 初回実行時に短いコマンド「altcontainer」が登録され、次回からは
# a-Shell で altcontainer と打つだけで実行できます。

INSTALL_URL="https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/install.sh"
SOURCE_URL="https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/apps_altcontainerplus.json"
NIGHTLY_IPA_URL="https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/AltContainer.ipa"
PAIRING_FILE="AltContainer-pairing.plist"
DOCS_DIR="$HOME/Documents"
if [ ! -d "$DOCS_DIR" ]; then
  DOCS_DIR="."
fi
RECORDS_DIR="$HOME/.local/share/pymobiledevice3"
WORK="${TMPDIR:-/tmp}"
CURL_HINT="※ a-Shell では curl は同時に1つだけ実行できます。他の curl や E-Sign のセットアップが動いている場合は、終わってから再実行してください。"

# Print the newest file matching the given globs (empty if none).
newest_file() {
  ls -t "$@" 2>/dev/null | head -n 1
}

echo ""
echo "=== AltContainer セットアップ ==="
echo ""

# ---------------- [1/4] 準備 ----------------
echo "[1/4] 準備"
echo "LocalDevVPN に接続してください（接続済みならそのまま進みます）。"

# 短いコマンド「altcontainer」を登録する（a-Shell は ~/Documents/bin を
# PATH に含み、拡張子のないシェルスクリプトをコマンドとして実行する）。
BIN_DIR="$DOCS_DIR/bin"
mkdir -p "$BIN_DIR" 2>/dev/null
LAUNCHER="$BIN_DIR/altcontainer"
if ! grep -q "install.sh" "$LAUNCHER" 2>/dev/null; then
  {
    echo '#!/bin/sh'
    echo "curl -fsSL $INSTALL_URL | sh"
  } > "$LAUNCHER" 2>/dev/null
fi
chmod +x "$LAUNCHER" 2>/dev/null
rehash >/dev/null 2>&1 || true
if [ -x "$LAUNCHER" ]; then
  echo "次回からは「altcontainer」と打つだけで実行できます。"
else
  echo "次回も同じコマンドで実行できます:"
  echo "  curl -fsSL $INSTALL_URL | sh"
fi
echo "✓ 準備ができました"
echo ""

# ---------------- [2/4] ペアリング ----------------
echo "[2/4] ペアリング"

PAIRED=""
if [ -f "$DOCS_DIR/$PAIRING_FILE" ]; then
  PAIRED=1
else
  STORED=$(newest_file "$RECORDS_DIR"/remote_*.plist)
  if [ -n "$STORED" ]; then
    if cp "$STORED" "$DOCS_DIR/$PAIRING_FILE" 2>/dev/null; then
      PAIRED=1
    fi
  fi
fi

if [ -n "$PAIRED" ]; then
  echo "✓ ペアリング済みです"
else
  # ペアリング用の内部ツールを用意する（表示はしない）。
  PMD3=""
  if command -v pymobiledevice3 >/dev/null 2>&1; then
    PMD3="pymobiledevice3"
  elif [ -x "$DOCS_DIR/bin/pymobiledevice3" ]; then
    PMD3="$DOCS_DIR/bin/pymobiledevice3"
  fi
  if [ -z "$PMD3" ]; then
    echo "セットアップの準備をしています…"
    PIPLOG="$WORK/altcontainer-pip.log"
    if command -v pip3 >/dev/null 2>&1; then
      pip3 install pymobiledevice3 >"$PIPLOG" 2>&1 </dev/null
    elif command -v pip >/dev/null 2>&1; then
      pip install pymobiledevice3 >"$PIPLOG" 2>&1 </dev/null
    fi
    rm -f "$PIPLOG"
    if command -v pymobiledevice3 >/dev/null 2>&1; then
      PMD3="pymobiledevice3"
    elif [ -x "$DOCS_DIR/bin/pymobiledevice3" ]; then
      PMD3="$DOCS_DIR/bin/pymobiledevice3"
    fi
  fi
  if [ -z "$PMD3" ]; then
    echo ""
    echo "セットアップを続けられませんでした。"
    echo "ネットワークを確認して、もう一度実行してください。"
    exit 1
  fi

  echo "設定アプリでペアリングします："
  echo "  設定 → プライバシーとセキュリティ → デベロッパモード"
  echo "  → 「Pair with AltContainer」をタップしてください"
  echo "（待っています… 中断は Ctrl+C）"

  MARKER="$WORK/altcontainer-pair.marker"
  touch "$MARKER"
  PAIRLOG="$WORK/altcontainer-pair.log"
  : > "$PAIRLOG"
  PYTHONUNBUFFERED=1 "$PMD3" remote pair-host --name "AltContainer" --timeout 900 >"$PAIRLOG" 2>&1 </dev/null &
  PAIR_PID=$!
  CODE_SHOWN=""
  RECORD_PATH=""
  while :; do
    if [ -z "$CODE_SHOWN" ]; then
      RAW=$(grep "Enter this code on your device:" "$PAIRLOG" 2>/dev/null | head -n 1 | sed 's/.*device://' | tr -d ' \t')
      if [ -n "$RAW" ]; then
        DIGITS=$(printf %s "$RAW" | tr -cd '0-9')
        echo ""
        if [ "${#DIGITS}" -eq 6 ]; then
          echo "  ペアリングコード"
          echo ""
          echo "    $(printf %s "$DIGITS" | cut -c1-3) $(printf %s "$DIGITS" | cut -c4-6)"
          echo ""
          echo "  端末の画面でこのコードを入力してください"
        else
          echo "  ペアリングコード: $RAW"
          echo "  端末の画面でこのコードを入力してください"
        fi
        CODE_SHOWN=1
      fi
    fi
    RECORD_PATH=$(grep "Pairing record written to " "$PAIRLOG" 2>/dev/null | head -n 1 | sed 's/.*written to //')
    if [ -n "$RECORD_PATH" ]; then
      break
    fi
    if ! kill -0 "$PAIR_PID" 2>/dev/null; then
      break
    fi
    sleep 2
  done
  wait "$PAIR_PID" 2>/dev/null
  if [ -z "$RECORD_PATH" ]; then
    STORED=$(newest_file "$RECORDS_DIR"/remote_*.plist)
    if [ -n "$STORED" ] && [ "$STORED" -nt "$MARKER" ]; then
      RECORD_PATH="$STORED"
    fi
  fi
  rm -f "$PAIRLOG" "$MARKER"
  if [ -n "$RECORD_PATH" ] && [ -f "$RECORD_PATH" ]; then
    cp "$RECORD_PATH" "$DOCS_DIR/$PAIRING_FILE" 2>/dev/null
    echo "✓ ペアリングが完了しました"
  else
    echo ""
    echo "ペアリングが完了しませんでした。"
    echo "設定のペアリング画面を開いたまま、もう一度実行してください。"
    exit 1
  fi
fi
echo ""

# ---------------- [3/4] ダウンロード ----------------
echo "[3/4] ダウンロード"
SRC_JSON="$WORK/altcontainer-source.json"
if ! curl -fsSL "$SOURCE_URL" -o "$SRC_JSON" 2>/dev/null; then
  echo ""
  echo "ダウンロードを始められませんでした。"
  echo "ネットワーク（LocalDevVPN の接続）を確認して、もう一度実行してください。"
  echo "$CURL_HINT"
  exit 1
fi
IPA_URL="$NIGHTLY_IPA_URL"
VERSION=""
if command -v python3 >/dev/null 2>&1; then
  VERSION=$(python3 -c "import json; d=json.load(open('$SRC_JSON')); print(d['apps'][0].get('version',''))" 2>/dev/null)
  PARSED_URL=$(python3 -c "import json; d=json.load(open('$SRC_JSON')); print(d['apps'][0].get('downloadURL',''))" 2>/dev/null)
  if [ -n "$PARSED_URL" ]; then
    IPA_URL="$PARSED_URL"
  fi
fi
rm -f "$SRC_JSON"
if [ -n "$VERSION" ]; then
  echo "最新版（バージョン $VERSION）をダウンロードしています…"
else
  echo "最新版をダウンロードしています…"
fi
if ! curl -fL -# "$IPA_URL" -o "AltContainer.ipa"; then
  echo ""
  echo "ダウンロードに失敗しました。"
  echo "ネットワークを確認して、もう一度実行してください。"
  echo "$CURL_HINT"
  exit 1
fi
echo "✓ ダウンロードが完了しました"
echo ""

# ---------------- [4/4] インストール ----------------
echo "[4/4] インストール"
echo ""
echo "================ 完了 ================"
echo ""
echo "  AltContainer.ipa を E-Sign / AltStore で開いて"
echo "  インストールしてください"
echo ""
echo "======================================"
echo "※ ペアリングファイル（$PAIRING_FILE）も同じフォルダに保存しました。"
echo "  AltContainer の設定から取り込むと、次回からペアリングは不要です。"
echo "※ ターミナル内でのインストール自動化は開発中です。"
