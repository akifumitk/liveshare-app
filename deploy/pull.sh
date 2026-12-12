#!/bin/bash
# エックスサーバー（blisite）の上で 1 分ごとに動く（cron は flock で重なりを防いでいる）。
# GitHub の main にある、下の一覧のファイルだけを、https://liveshare.bli.co.jp/ の置き場へ置く。
# サーバーでは ~/bin/liveshare-app-pull.sh に写して使う（このファイルを直したら、merge のあと写し直す）。
# 会社サイト（bli-site）の取り込みとは、別の作業フォルダ・別の鍵（Deploy key）・別の flock の鍵で動く。
#
# 置き方：中身が違うファイルだけを、置き場の一時ファイルに書き、中身を確かめてから rename で置き換える
# （ファイルごとに一度で替わる。ページの間で数秒だけ新旧が混ざることはある）。
# 一覧に無い物（サーバーの .well-known・.user.ini など）には触らない。何か置いた・消したときだけ、ログに 1 行書く。
# 場所はすべて $HOME から決める（deploy/test-pull.sh は、仮の HOME で試す）。
set -euo pipefail
umask 022

REPO_DIR="$HOME/liveshare-app"
SITE_DIR="$HOME/bli.co.jp/public_html/liveshare.bli.co.jp"
LOG_FILE="$HOME/liveshare-app-deploy.log"
# 置くファイル（「リポジトリの中の名前 置き場での名前」）。ページを足すときは、ここに 1 行足す PR を出す
FILES=(
  "index.html index.html"
  "privacy.html privacy.html"
  "terms.html terms.html"
  "style.css style.css"
  "deploy/htaccess .htaccess"
)
# 一覧から外したファイル（置き場での名前）。置き場にあれば消す
REMOVED=()

fail() { echo "$(date '+%F %T') 置かなかった：$1" >&2; exit 1; }
# rename(2) そのもの。置き先がリンクでも辿らず、フォルダなら失敗する（mv は、フォルダやリンクの中へ移してしまう）
rename_to() { perl -e 'rename($ARGV[0], $ARGV[1]) or die "rename $ARGV[1]: $!\n"' "$1" "$2"; }

[ -e "$SITE_DIR" ] || [ -L "$SITE_DIR" ] || exit 0 # サーバーパネルでサブドメインを足すまでは、何もしない
if [ -L "$SITE_DIR" ] || [ ! -d "$SITE_DIR" ] || [ "$(cd "$SITE_DIR" && pwd -P)" != "$SITE_DIR" ]; then
  fail "置き場が、リンクの無い本物のフォルダでない：$SITE_DIR"
fi

cd "$REPO_DIR"
git fetch -q origin +refs/heads/main:refs/remotes/origin/main
sha="$(git rev-parse refs/remotes/origin/main)"
tmp="$(mktemp -d)"
t=""
trap 'rm -rf "$tmp"; if [ -n "$t" ]; then rm -f "$t"; fi' EXIT

# 先に、一覧のファイルをすべて取り出し、置き先とあわせて確かめる（1 つでも引っかかったら、何も置かない）
for i in "${!FILES[@]}"; do
  from="${FILES[$i]% *}"
  mode="$(git ls-tree "$sha" -- "$from" | cut -d' ' -f1)"
  [ "$mode" = 100644 ] || [ "$mode" = 100755 ] || fail "$from が無いか、ふつうのファイルでない（${sha:0:7}）"
  git cat-file blob "$sha:$from" > "$tmp/$i"
  # 置き先が、リンクでないフォルダになっていたら、何も置かずに止まる（rename で置き換えられないため）
  dest="$SITE_DIR/${FILES[$i]#* }"
  if [ -d "$dest" ] && [ ! -L "$dest" ]; then fail "置き先がフォルダになっている：$dest"; fi
done

changed=no
for i in "${!FILES[@]}"; do
  dest="$SITE_DIR/${FILES[$i]#* }"
  if [ -f "$dest" ] && [ ! -L "$dest" ] && cmp -s "$tmp/$i" "$dest" &&
    [ "$(stat -c %a "$dest" 2>/dev/null || stat -f %Lp "$dest")" = 644 ]; then continue; fi
  t="$(mktemp "$SITE_DIR/.liveshare-tmp.XXXXXX")"
  if ! cp "$tmp/$i" "$t" || ! chmod 644 "$t" || ! cmp -s "$tmp/$i" "$t"; then fail "一時ファイルを書けなかった：$dest"; fi
  rename_to "$t" "$dest" || fail "置けなかった：$dest"
  t=""
  changed=yes
done
for f in ${REMOVED[@]+"${REMOVED[@]}"}; do
  if [ -f "$SITE_DIR/$f" ] || [ -L "$SITE_DIR/$f" ]; then rm -f -- "$SITE_DIR/$f"; changed=yes; fi
done
if [ "$changed" = yes ]; then
  echo "$(date '+%F %T') ${sha:0:7} $(git log -1 --format=%s "$sha")" >> "$LOG_FILE"
fi
