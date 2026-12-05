#!/usr/bin/env bash
#
# build_and_release.sh — Mac でビルドして、そのまま GitHub
# リリースへ公開するまでを1コマンドで完結させるスクリプト。
#
#   curl -fsSL https://raw.githubusercontent.com/d51youkun/StickContainer/rebuild/scripts/build_and_release.sh | bash
#
# やること:
#   1. ~/StickContainer が無ければ clone、あれば rebuild
#      ブランチを最新に pull（git 操作は全部スクリプト任せ）
#   2. scripts/build_local.sh で未署名 IPA をビルド
#   3. タグ rebuild-<バージョン> の prerelease を作成
#      （既存ならアセットを差し替え）して IPA を添付
#   4. ソース JSON を更新して nightly リリースへ再アップロード
#      （StickStore のソースから新版が見える状態にする）
#
# GitHub への公開は gh CLI を使います（トークンは埋め込みません）。
# 初回だけ gh のインストールと認証が必要です（下の前提チェックで
# 案内します）。
#
# チェックアウト先は環境変数 STICKCONTAINER_DIR で変更できます。
#
set -euo pipefail

REPO="d51youkun/StickContainer"
REPO_URL="https://github.com/${REPO}.git"
BRANCH="rebuild"
CHECKOUT_DIR="${STICKCONTAINER_DIR:-$HOME/StickContainer}"

step() { printf '\n=== %s ===\n' "$1"; }
die() { printf 'エラー: %s\n' "$1" >&2; exit 1; }

# ----------------------------------------------------------------
step "前提チェック"
# ----------------------------------------------------------------
[ "$(uname -s)" = "Darwin" ] || die "このスクリプトは macOS 専用です。"
for tool in git curl python3; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool が見つかりません。Xcode Command Line Tools（xcode-select --install）を確認してください。"
done

# 公開に使う gh は、長いビルドに入る前に確認して止まる。
if ! command -v gh >/dev/null 2>&1; then
    cat >&2 <<'EOF'
エラー: GitHub CLI（gh）が見つかりません。初回だけ以下を実行してください:

  brew install gh
  gh auth login

gh auth login では GitHub.com → HTTPS → ブラウザで認証、の順に選んでください。
終わったら、もう一度このコマンドを実行してください。
EOF
    exit 1
fi
if ! gh auth status >/dev/null 2>&1; then
    cat >&2 <<'EOF'
エラー: gh が GitHub に認証されていません。初回だけ以下を実行してください:

  gh auth login

GitHub.com → HTTPS → ブラウザで認証、の順に選んでください。
終わったら、もう一度このコマンドを実行してください。
EOF
    exit 1
fi
echo "gh: 認証済み"

# ----------------------------------------------------------------
step "リポジトリの取得 / 更新（$CHECKOUT_DIR）"
# ----------------------------------------------------------------
if [ -d "$CHECKOUT_DIR/.git" ]; then
    git -C "$CHECKOUT_DIR" fetch origin "$BRANCH"
    git -C "$CHECKOUT_DIR" checkout "$BRANCH"
    if ! git -C "$CHECKOUT_DIR" pull --ff-only origin "$BRANCH"; then
        die "pull に失敗しました。$CHECKOUT_DIR に未コミットの変更がある可能性があります。変更を退避するか、フォルダをリネームしてから再実行してください（再実行すると clone し直します）。"
    fi
elif [ -e "$CHECKOUT_DIR" ]; then
    die "$CHECKOUT_DIR が既に存在しますが git リポジトリではありません。フォルダをリネームするか、STICKCONTAINER_DIR で別の場所を指定してください。"
else
    git clone --branch "$BRANCH" "$REPO_URL" "$CHECKOUT_DIR"
fi
cd "$CHECKOUT_DIR"

VERSION="$(grep -o 'CFBundleShortVersionString [0-9.]*' packaging/build_package.sh | head -n 1 | awk '{print $2}')"
[ -n "$VERSION" ] || die "バージョンを読み取れませんでした（packaging/build_package.sh）。"
TAG="rebuild-$VERSION"
echo "バージョン: $VERSION（タグ: $TAG）"

# ----------------------------------------------------------------
step "IPA のビルド（scripts/build_local.sh）"
# ----------------------------------------------------------------
bash scripts/build_local.sh

OUT_DIR="$CHECKOUT_DIR/.local-build/out"
IPA="$OUT_DIR/StickContainer.ipa"
[ -f "$IPA" ] || die "IPA が見つかりません: $IPA"
ASSETS=("$IPA")
[ -f "$OUT_DIR/StickContainer-Lite.ipa" ] && ASSETS+=("$OUT_DIR/StickContainer-Lite.ipa")
[ -f "$OUT_DIR/StickContainer-Refresh.shortcut" ] && ASSETS+=("$OUT_DIR/StickContainer-Refresh.shortcut")

NOTES_FILE="release_notes/$VERSION.txt"
if [ ! -f "$NOTES_FILE" ]; then
    NOTES_FILE="$(mktemp -t stickcontainer-notes)"
    cat > "$NOTES_FILE" <<EOF
StickContainer $VERSION（rebuild preview）

Mac ローカルビルドから公開したリリースです。

■ インストール方法
・StickStoreのソースから更新できます（このリリースが最新として表示されます）。
・IPAを直接入れる場合: https://github.com/$REPO/releases/download/$TAG/StickContainer.ipa
・ターミナル（a-Shell）から:
curl -fsSL https://github.com/$REPO/releases/download/nightly/install.sh | sh
EOF
    echo "注意: release_notes/$VERSION.txt が無いため、簡易リリースノートを使います。"
fi

# ----------------------------------------------------------------
step "GitHub リリースへ公開（$TAG）"
# ----------------------------------------------------------------
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    echo "既存のリリース $TAG のアセットを差し替えます。"
    gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO" --clobber
    gh release edit "$TAG" --repo "$REPO" --prerelease \
        --title "StickContainer $VERSION (rebuild preview)" \
        --notes-file "$NOTES_FILE"
else
    gh release create "$TAG" "${ASSETS[@]}" --repo "$REPO" \
        --target "$BRANCH" --prerelease \
        --title "StickContainer $VERSION (rebuild preview)" \
        --notes-file "$NOTES_FILE"
fi
echo "公開しました: https://github.com/$REPO/releases/tag/$TAG"

# ----------------------------------------------------------------
step "ソース JSON の更新"
# ----------------------------------------------------------------
# CI のリリースジョブと同じ手順: JSON を書き換えて nightly
# アセットへ再アップロードし、ブランチにもコミットして戻す。
python3 scripts/update_sources.py \
    --version "$VERSION" \
    --ipa "$IPA" \
    --notes "$NOTES_FILE" \
    --repo-dir "$CHECKOUT_DIR"
gh release upload nightly \
    .github/apps_altcontainerplus.json \
    .github/apps_esign.json \
    .github/AppIcon1024.png \
    --repo "$REPO" --clobber
if [ -f "$OUT_DIR/StickContainer-Refresh.shortcut" ]; then
    gh release upload nightly "$OUT_DIR/StickContainer-Refresh.shortcut" --repo "$REPO" --clobber
fi
git add .github/apps_altcontainerplus.json .github/apps_esign.json
if git diff --cached --quiet; then
    echo "ソース JSON に変更はありませんでした。"
elif git commit -m "Sources: StickContainer $VERSION"; then
    if git push origin "HEAD:$BRANCH"; then
        echo "ソース JSON のコミットを $BRANCH へ push しました。"
    else
        echo "注意: ソース JSON の push に失敗しました。nightly アセットは更新済みなのでストアからは新版が見えますが、次回 CI リリース前に手動確認をお願いします。" >&2
    fi
else
    echo "注意: ソース JSON のコミットに失敗しました（git の user.name / user.email 未設定など）。nightly アセットは更新済みです。" >&2
fi

# ----------------------------------------------------------------
step "完了"
# ----------------------------------------------------------------
echo "StickContainer $VERSION を公開しました:"
echo "  リリース: https://github.com/$REPO/releases/tag/$TAG"
echo "  IPA:      https://github.com/$REPO/releases/download/$TAG/StickContainer.ipa"
echo "StickStore のソースからも最新版として見えるはずです。"
