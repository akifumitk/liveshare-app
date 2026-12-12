#!/bin/bash
# エックスサーバー（blisite）の上で 1 分ごとに動く（cron は flock で重なりを防いでいる）。
# GitHub の main の中身から公開するページを作り、https://liveshare.bli.co.jp/ の置き場と違えば、置き場ごと入れ替える。
# サーバーでは ~/bin/liveshare-app-pull.sh に写して使う（このファイルを直したら、merge のあと写し直す）。
# 会社サイト（bli-site）の取り込みとは、別の作業フォルダ・別の鍵（Deploy key）・別の flock の鍵で動く。
#
# 置く物：main のうち、deploy/・どの階層でも「.」で始まる物・default_page.png を除いた全部と、
# deploy/htaccess（置き場の .htaccess として）。
# 入れ替え方：新しい版を、公開の外の ~/liveshare-app-stage/next で完成させ、置き場とページの中身が違うときだけ、
# mv で置き場と入れ替える。前の版は ~/liveshare-app-stage/prev に残る。
# 置き場には直接書かないので、作る途中で失敗しても、前の版がそのまま残る。新旧が混ざることもない。
# 入れ替えは 2 回の mv（置き場を prev へ、next を置き場へ）で、その間のごく短い時間だけ、置き場が無い。
# その間に止まったときは、次の回が prev を置き場に戻す（~/liveshare-app-stage/swapping の印で見分ける）。
# サーバーが置き場に置く物（SSL の確認用の .well-known など）は、入れ替えの前に写し、入れ替えの後にも
# prev から写し足す（写した後に書かれた物も引き継ぐ）。これらの変化だけでは入れ替えない。
# 消えた・書き換わったページも、次の 1 分で元に戻る。入れ替えたときだけ、ログに 1 行書く。
# 置き場（サブドメインのフォルダ）がまだ無いうちは、何もしない。
# 場所はすべて $HOME から決める（変える設定は持たない。deploy/test-pull.sh は、仮の HOME で試す）。
set -euo pipefail
umask 022 # cron の umask に左右されず、ページを読めるようにする

REPO_DIR="$HOME/liveshare-app"
PARENT_DIR="$HOME/bli.co.jp/public_html"
SITE_DIR="$PARENT_DIR/liveshare.bli.co.jp"
STAGE_DIR="$HOME/liveshare-app-stage"
LOG_FILE="$HOME/liveshare-app-deploy.log"
next="$STAGE_DIR/next"
prev="$STAGE_DIR/prev"
src="$STAGE_DIR/src"
SWAP_MARK="$STAGE_DIR/swapping" # 入れ替えの途中を示す印
# サーバーが置き場に置く物。リポジトリからは出さず、入れ替えのときに前の置き場から引き継ぐ
SERVER_FILES=(.well-known .user.ini default_page.png)
sha=""
fail() { echo "$(date '+%F %T') 置かなかった（${sha:0:7}）：$1" >&2; exit 1; }
# そのパスが、リンクでない本物のフォルダで、そこまでの道にもリンクが無いこと
real_dir() { [ ! -L "$1" ] && [ -d "$1" ] && [ "$(cd "$1" && pwd -P)" = "$1" ]; }

[ -d "$PARENT_DIR" ] || exit 0 # 会社サイトの公開フォルダが無い（このサーバーでない）
real_dir "$PARENT_DIR" || fail "置き場の親までの道にリンクがある：$PARENT_DIR"
mkdir -p "$STAGE_DIR"
real_dir "$STAGE_DIR" || fail "作業の置き場までの道にリンクがある：$STAGE_DIR"

# 前の回が、置き場を prev へ移した直後に止まっていたら（印が残り、置き場が無い）、prev を戻す
if [ -e "$SWAP_MARK" ] && [ ! -e "$SITE_DIR" ] && [ ! -L "$SITE_DIR" ]; then
  real_dir "$prev" || fail "入れ替えの途中で止まっていたが、prev が本物のフォルダでないので戻せない"
  mv "$prev" "$SITE_DIR"
  echo "$(date '+%F %T') 入れ替えの途中で止まっていたので、前の版を置き場に戻した" >> "$LOG_FILE"
fi
rm -f "$SWAP_MARK"
[ -e "$SITE_DIR" ] || [ -L "$SITE_DIR" ] || exit 0 # サーバーパネルでサブドメインを足すまでは、何もしない
real_dir "$SITE_DIR" || fail "置き場が本物のフォルダでない（リンクなど）：$SITE_DIR"
# mv が 1 回の rename で済むこと（別のファイルシステムだと、写してから消すことになり、一度に切り替わらない）
devno() { stat -c %d "$1" 2>/dev/null || stat -f %d "$1"; }
[ "$(devno "$STAGE_DIR")" = "$(devno "$SITE_DIR")" ] || fail "作業の置き場と置き場が、別のファイルシステムにある"

cd "$REPO_DIR"
# 取り込む先の参照を明示する（remote.origin.fetch の設定に左右されないように）
git fetch -q origin +refs/heads/main:refs/remotes/origin/main
sha="$(git rev-parse refs/remotes/origin/main)"

rm -rf "$next" "$src" # 前の回の残り（途中で止まった物）
mkdir "$next" "$src"
trap 'rm -rf "$src" "$next"' EXIT
# 作業ツリーは使わず、コミットの中身だけを取り出す（手で置いた物や、消し忘れた物を出さないため）
git archive "$sha" | tar -x -C "$src"
[ -z "$(find "$src" -type l)" ] || fail "シンボリックリンクがある（公開の外のファイルを出してしまうことがある）"
[ -f "$src/deploy/htaccess" ] || fail "deploy/htaccess が無い"
# （rsync は、1 つでも写せなければ失敗で終わるので、欠けたまま置くことはない）
rsync -rl --exclude '/deploy' --exclude '.*' --exclude '/default_page.png' "$src/" "$next/"
cp "$src/deploy/htaccess" "$next/.htaccess"
# 権限は、作り終えてから決める（ページは誰でも読める 644、フォルダは中を見せない 711。cron の umask や rsync の違いに左右されない）
find "$next" -type d -exec chmod 711 {} +
find "$next" -type f -exec chmod 644 {} +
[ -f "$next/index.html" ] || fail "index.html が無い"

# 今の置き場とページ（中身・種類・権限・リンク）が同じなら、入れ替えない（ページの時刻も変えない）。
# サーバーの物は比べない。時刻だけの違いは数えない（macOS の rsync は、-t が無くても .f..T のように出すため）
excludes=()
for f in "${SERVER_FILES[@]}"; do excludes+=(--exclude "/$f"); done
diff_out="$(rsync -rlpin --checksum --delete "${excludes[@]}" "$next/" "$SITE_DIR/")"
if [ -z "$(grep -Ev '^\.[a-zL]\.\.[tT]\.*[[:space:]]' <<<"$diff_out" || true)" ]; then exit 0; fi

# サーバーの物を、今の置き場から写す（入れ替えの後にも、写し足す）
carry_server_files() {
  for f in "${SERVER_FILES[@]}"; do
    if [ -d "$1/$f" ] && [ ! -L "$1/$f" ]; then
      mkdir -p "$2/$f"
      rsync -rlpt --ignore-existing "$1/$f/" "$2/$f/"
    elif [ -e "$1/$f" ] || [ -L "$1/$f" ]; then
      [ -e "$2/$f" ] || [ -L "$2/$f" ] || cp -a "$1/$f" "$2/$f"
    fi
  done
}
carry_server_files "$SITE_DIR" "$next"

# 入れ替える。置き場を prev へ移し、next を置き場へ移す。2 回目が失敗したら、prev を戻す
rm -rf "$prev"
touch "$SWAP_MARK"
mv "$SITE_DIR" "$prev"
if ! mv "$next" "$SITE_DIR"; then
  mv "$prev" "$SITE_DIR"
  rm -f "$SWAP_MARK"
  fail "置き場を入れ替えられなかった（前の版に戻した）"
fi
rm -f "$SWAP_MARK"
# 写した後から入れ替えまでの間に、前の置き場へ書かれたサーバーの物（SSL の確認用など）を写し足す
carry_server_files "$prev" "$SITE_DIR"
echo "$(date '+%F %T') ${sha:0:7} $(git log -1 --format=%s "$sha")" >> "$LOG_FILE"
