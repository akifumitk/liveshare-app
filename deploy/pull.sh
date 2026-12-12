#!/bin/bash
# エックスサーバー（blisite）の上で 1 分ごとに動く（cron は flock で重なりを防いでいる）。
# GitHub の main にある公開用のファイルを、https://liveshare.bli.co.jp/ の置き場へ置く。
# サーバーでは ~/bin/liveshare-app-pull.sh に写して使う（このファイルを直したら、merge のあと写し直す）。
# 会社サイト（bli-site）の取り込みとは、別の作業フォルダ・別の鍵（Deploy key）・別の flock の鍵で動く。
#
# 置く物：main のうち、deploy/・名前が「.」で始まる物・default_page.png を除いたファイルと、
# deploy/htaccess（置き場の .htaccess として）。
# 置き方：中身が違うファイルだけを、同じフォルダの一時ファイルに書いてから rename で置き換える（ファイルごとに一度で替わる）。
# 消すのは、前の回に置いた一覧（~/.liveshare-app.manifest）にあって、今回は無いファイルだけ（空になったフォルダも消す）。
# サーバーが置いた物（.well-known・.user.ini など）や、一覧に無い物には触らない。
# ページの間で数秒だけ新旧が混ざることはあるが、各ファイルは壊れない。何か置いた・消したときだけ、ログに 1 行書く。
# 場所はすべて $HOME から決める（deploy/test-pull.sh は、仮の HOME で試す）。
set -euo pipefail
umask 022

REPO_DIR="$HOME/liveshare-app"
SITE_DIR="$HOME/bli.co.jp/public_html/liveshare.bli.co.jp"
MANIFEST="$HOME/.liveshare-app.manifest"
LOG_FILE="$HOME/liveshare-app-deploy.log"
sha=""
fail() { echo "$(date '+%F %T') 止めた（${sha:0:7}）：$1" >&2; exit 1; }
# rename(2) そのもの。置き先がリンクでも辿らず、フォルダなら失敗する（mv は、フォルダやリンクの中へ移してしまう）
rename_to() { perl -e 'rename($ARGV[0], $ARGV[1]) or die "rename $ARGV[1]: $!\n"' "$1" "$2"; }
# 置き場の中のそのフォルダまでの道に、リンクが無いこと（リンクの先へ書いたり消したりしないため）
safe_dir() { [ ! -L "$1" ] && [ -d "$1" ] && [ "$(cd "$1" && pwd -P)" = "$1" ]; }
# 置き場の中にフォルダを、1 段ずつ確かめながら作る（途中にリンクがあれば、その先には作らない）
make_dir() {
  local d="$SITE_DIR" part parts
  IFS=/ read -r -a parts <<<"$1" # 「/」で分けるだけで、ワイルドカードとしては広げない
  for part in "${parts[@]}"; do
    d="$d/$part"
    [ -e "$d" ] || [ -L "$d" ] || mkdir -m 711 "$d"
    safe_dir "$d" || return 1
  done
}
# 一覧（1 行 1 つ）を、一時ファイルに書いてから rename で置き換える
save_manifest() { cat "$@" | LC_ALL=C sort -u > "$MANIFEST.tmp" || fail "一覧を書けなかった"; rename_to "$MANIFEST.tmp" "$MANIFEST"; }

[ -e "$SITE_DIR" ] || [ -L "$SITE_DIR" ] || exit 0 # サーバーパネルでサブドメインを足すまでは、何もしない
safe_dir "$SITE_DIR" || fail "置き場が、リンクの無い本物のフォルダでない：$SITE_DIR"

cd "$REPO_DIR"
git fetch -q origin +refs/heads/main:refs/remotes/origin/main
sha="$(git rev-parse refs/remotes/origin/main)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/src" "$tmp/pub"
git archive "$sha" | tar -x -C "$tmp/src"
[ -z "$(find "$tmp/src" -type l)" ] || fail "シンボリックリンクがある"
[ -f "$tmp/src/deploy/htaccess" ] || fail "deploy/htaccess が無い"
rsync -rl --exclude '/deploy' --exclude '.*' --exclude '/default_page.png' "$tmp/src/" "$tmp/pub/"
cp "$tmp/src/deploy/htaccess" "$tmp/pub/.htaccess"
[ -f "$tmp/pub/index.html" ] || fail "index.html が無い"
# 名前は NUL 区切りで 1 つずつ確かめる。改行などの制御文字を含む版は、置き場に触る前に断る
: > "$tmp/list"
while IFS= read -r -d '' f; do
  f="${f#./}"
  [[ "$f" != *[[:cntrl:]]* ]] || fail "名前に制御文字（改行など）があるファイルがある"
  printf '%s\n' "$f" >> "$tmp/list"
done < <(cd "$tmp/pub" && find . -type f -print0)
LC_ALL=C sort -o "$tmp/list" "$tmp/list"
touch "$MANIFEST"

# 置き始める前に、前の回の一覧と今回の一覧を合わせて記録する（途中で止まっても、置いた物を次の回に回収できる）
save_manifest "$MANIFEST" "$tmp/list"
changed=no

# 先に、一覧にあって今回は無いファイルを消す。空になったフォルダも消す（中にほかの物があるフォルダは残す）
while IFS= read -r f; do
  grep -Fqx -- "$f" "$tmp/list" && continue
  case "/$f/" in */../* | */./* | //*) fail "一覧の名前がおかしい：$f" ;; esac
  dest="$SITE_DIR/$f"
  safe_dir "$(dirname -- "$dest")" || continue # フォルダが無い・リンクに替わっている物は触らない
  if [ -f "$dest" ] || [ -L "$dest" ]; then rm -f -- "$dest"; changed=yes; fi
  d="$(dirname -- "$f")"
  while [ "$d" != . ] && rmdir -- "$SITE_DIR/$d" 2>/dev/null; do d="$(dirname -- "$d")"; done
done < "$MANIFEST"

# 中身が違うファイルだけを、同じフォルダの一時ファイルに書いてから rename で置き換える
while IFS= read -r f; do
  sub="$(dirname -- "$f")"
  dir="$SITE_DIR"
  if [ "$sub" != . ]; then
    make_dir "$sub" || fail "置き先のフォルダまでの道に、リンクかファイルがある：$f"
    dir="$SITE_DIR/$sub"
  fi
  dest="$SITE_DIR/$f"
  if [ -f "$dest" ] && [ ! -L "$dest" ] && cmp -s "$tmp/pub/$f" "$dest" &&
    [ "$(stat -c %a "$dest" 2>/dev/null || stat -f %Lp "$dest")" = 644 ]; then continue; fi
  t="$(mktemp "$dir/.liveshare-tmp.XXXXXX")"
  if ! cp "$tmp/pub/$f" "$t" || ! chmod 644 "$t"; then rm -f "$t"; fail "一時ファイルを書けなかった：$f"; fi
  rename_to "$t" "$dest" || { rm -f "$t"; fail "置けなかった：$f"; }
  changed=yes
done < "$tmp/list"

# 置き終えたので、一覧を今回の物だけにする
save_manifest "$tmp/list"
if [ "$changed" = yes ]; then
  echo "$(date '+%F %T') ${sha:0:7} $(git log -1 --format=%s "$sha")" >> "$LOG_FILE"
fi
