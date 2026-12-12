#!/bin/bash
# エックスサーバー（blisite）の上で 1 分ごとに動く（cron は flock で重なりを防いでいる）。
# GitHub の main が進んでいたら、公開するページを https://liveshare.bli.co.jp/ の置き場へ置く。
# サーバーでは ~/bin/liveshare-app-pull.sh に写して使う（このファイルを直したら、merge のあと写し直す）。
# 会社サイト（bli-site）の取り込みとは、別の作業フォルダ・別の鍵（Deploy key）・別の flock の鍵で動く。
#
# 置く物：リポジトリの中身のうち、deploy/ と「.」で始まる物を除いた全部と、deploy/htaccess（置き場の .htaccess として）。
# 静かに終わる場合：置き場（サブドメインのフォルダ）がまだ無い／前に置いた版と同じ。
# 使い方：pull.sh [force]    force＝前に置いた版と同じでも置き直す
# 試すとき用に、LS_REPO_DIR・LS_SITE_DIR・LS_STATE_FILE・LS_LOG_FILE で場所を変えられる（deploy/test-pull.sh が使う）。
set -euo pipefail

REPO_DIR="${LS_REPO_DIR:-$HOME/liveshare-app}"
SITE_DIR="${LS_SITE_DIR:-$HOME/bli.co.jp/public_html/liveshare.bli.co.jp}" # フォルダ名は liveshare.bli.co.jp に限る（下で確かめる）
STATE_FILE="${LS_STATE_FILE:-$HOME/.liveshare-app.deployed}"
LOG_FILE="${LS_LOG_FILE:-$HOME/liveshare-app-deploy.log}"

# 場所は絶対パスだけを受け付ける（相対パスだと、cd の後に rsync --delete が別の場所を消すことがあるため）
for d in "$REPO_DIR" "$SITE_DIR" "$STATE_FILE" "$LOG_FILE"; do
  case "$d" in /*) ;; *) echo "絶対パスでない：$d" >&2; exit 1 ;; esac
done
[ -d "$SITE_DIR" ] || exit 0 # サーバーパネルでサブドメインを足すまでは、何もしない
# 置き場は rsync --delete で中身を入れ替えるので、取り違えると別の物を消す。
# 実体のフォルダの名前が liveshare.bli.co.jp であること（会社サイトの public_html やホームを指していない）と、
# 作業フォルダと重ならないことを確かめてから進む
site_real="$(cd "$SITE_DIR" && pwd -P)"
repo_real="$(cd "$REPO_DIR" && pwd -P)"
[ "$(basename "$site_real")" = liveshare.bli.co.jp ] || { echo "置き場のフォルダ名が liveshare.bli.co.jp でない：$site_real" >&2; exit 1; }
case "$repo_real/" in "$site_real"/*) echo "置き場が作業フォルダを含んでいる：$site_real" >&2; exit 1 ;; esac
case "$site_real/" in "$repo_real"/*) echo "置き場が作業フォルダの中にある：$site_real" >&2; exit 1 ;; esac
SITE_DIR="$site_real"

cd "$REPO_DIR"
git fetch -q origin main
sha="$(git rev-parse origin/main)"
deployed="$(cat "$STATE_FILE" 2>/dev/null || true)"
# 置くのは、main が前に置いた版から動いたとき・force のとき・置き場から公開するファイルが 1 つでも消えたとき。
# 置いた版は、置き終えてから記録する（途中で失敗したら、次の 1 分でもう一度置く）
if [ "$sha" = "$deployed" ] && [ "${1:-}" != "force" ] && [ -f "$SITE_DIR/.htaccess" ]; then
  missing=no
  # ファイル名は NUL 区切りで読む（日本語などの名前が、引用符つきで出てこないように）
  while IFS= read -r -d '' f; do
    # 出さない物（下の rsync と同じ：deploy/・「.」で始まる物・サーバーに任せる default_page.png）は見ない
    case "/$f" in /deploy/* | */.* | /default_page.png) continue ;; esac
    # ふつうのファイルとして在ること（同じ名前のフォルダやリンクに替わっていたら、置き直す）
    if [ ! -f "$SITE_DIR/$f" ] || [ -L "$SITE_DIR/$f" ]; then missing=yes; break; fi
  done < <(git ls-tree -r -z --name-only "$sha")
  [ "$missing" = yes ] || exit 0
fi
fail() { echo "$(date '+%F %T') 置かなかった（${sha:0:7}）：$1" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# 作業ツリーは使わず、コミットの中身だけを取り出す（手で置いた物や、消し忘れた物を出さないため）
src="$tmp/src"
site="$tmp/site"
mkdir "$src" "$site"
git archive "$sha" | tar -x -C "$src"
[ -z "$(find "$src" -type l)" ] || fail "シンボリックリンクがある（公開の外のファイルを出してしまうことがある）"
[ -f "$src/deploy/htaccess" ] || fail "deploy/htaccess が無い"
# deploy/ と、どの階層でも「.」で始まる物（.github・.gitignore・.gitkeep など）と、サーバーに任せる default_page.png は出さない
# （rsync は、1 つでも写せなければ失敗で終わるので、欠けたまま置くことはない）
rsync -rl --exclude '/deploy' --exclude '.*' --exclude '/default_page.png' "$src/" "$site/"
cp -p "$src/deploy/htaccess" "$site/.htaccess"
[ -f "$site/index.html" ] || fail "index.html が無い"

rm -f "$STATE_FILE" # 置いている途中で失敗したら、次の 1 分で置き直す
# サーバーが置いた物（SSL の確認用・PHP の設定・初期のページの画像）は残す
rsync -rlp --checksum --delete --chmod=Du=rwx,Dgo=x,Fu=rw,Fgo=r \
  --exclude '/.well-known' --exclude '/.user.ini' --exclude '/default_page.png' \
  "$site/" "$SITE_DIR/"
echo "$(date '+%F %T') ${sha:0:7} $(git log -1 --format=%s "$sha")" >> "$LOG_FILE"
echo "$sha" > "$STATE_FILE" # ログを書けたあとで、置いた版を確定する
