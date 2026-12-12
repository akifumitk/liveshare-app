#!/bin/bash
# エックスサーバー（blisite）の上で 1 分ごとに動く（cron は flock で重なりを防いでいる）。
# GitHub の main の中身から公開するページを作り、https://liveshare.bli.co.jp/ の置き場と違えば、置き場ごと入れ替える。
# サーバーでは ~/bin/liveshare-app-pull.sh に写して使う（このファイルを直したら、merge のあと写し直す）。
# 会社サイト（bli-site）の取り込みとは、別の作業フォルダ・別の鍵（Deploy key）・別の flock の鍵で動く。
#
# 置く物：main のうち、deploy/・どの階層でも「.」で始まる物・default_page.png を除いた全部と、
# deploy/htaccess（置き場の .htaccess として）。
# 入れ替え方：新しい版を、公開の外の ~/liveshare-app-stage/next で完成させ（サーバーが置き場に置いた物も写す）、
# 置き場と中身が違うときだけ、mv で置き場と入れ替える。前の版は ~/liveshare-app-stage/prev に残る。
# 置き場には直接書かないので、途中で失敗しても、前の版がそのまま残る。新旧が混ざることもない。
# 入れ替えは 2 回の mv（置き場を prev へ、next を置き場へ）で、その間のごく短い時間だけ、置き場が無い。
# その間に止まったときは、次の回が prev を置き場に戻す（~/liveshare-app-stage/swapping の印で見分ける）。
# 消えた・書き換わったファイルも、次の 1 分で元に戻る。入れ替えたときだけ、ログに 1 行書く。
# 置き場（サブドメインのフォルダ）がまだ無いうちは、何もしない。
# 場所はすべて $HOME から決める（変える設定は持たない。deploy/test-pull.sh は、仮の HOME で試す）。
set -euo pipefail

REPO_DIR="$HOME/liveshare-app"
SITE_DIR="$HOME/bli.co.jp/public_html/liveshare.bli.co.jp"
STAGE_DIR="$HOME/liveshare-app-stage"
LOG_FILE="$HOME/liveshare-app-deploy.log"
# サーバーが置き場に置く物。リポジトリからは出さず、入れ替えのときに前の置き場から写して残す
SERVER_FILES=(.well-known .user.ini default_page.png)

SWAP_MARK="$STAGE_DIR/swapping" # 入れ替えの途中を示す印

# 前の回が、置き場を prev へ移した直後に止まっていたら（印が残り、置き場が無い）、prev を戻す
if [ -e "$SWAP_MARK" ] && [ ! -e "$SITE_DIR" ] && [ ! -L "$SITE_DIR" ] && [ -d "$STAGE_DIR/prev" ]; then
  mv "$STAGE_DIR/prev" "$SITE_DIR"
  echo "$(date '+%F %T') 入れ替えの途中で止まっていたので、前の版を置き場に戻した" >> "$LOG_FILE"
fi
rm -f "$SWAP_MARK"
[ -e "$SITE_DIR" ] || [ -L "$SITE_DIR" ] || exit 0 # サーバーパネルでサブドメインを足すまでは、何もしない

cd "$REPO_DIR"
# 取り込む先の参照を明示する（remote.origin.fetch の設定に左右されないように）
git fetch -q origin +refs/heads/main:refs/remotes/origin/main
sha="$(git rev-parse refs/remotes/origin/main)"
fail() { echo "$(date '+%F %T') 置かなかった（${sha:0:7}）：$1" >&2; exit 1; }

# 置き場は、リンクでない本物のフォルダで、そこまでの道にもリンクが無いこと（取り違えた場所を入れ替えないため）
[ ! -L "$SITE_DIR" ] && [ -d "$SITE_DIR" ] || fail "置き場が本物のフォルダでない：$SITE_DIR"
[ "$(cd "$SITE_DIR" && pwd -P)" = "$SITE_DIR" ] || fail "置き場までの道にリンクがある：$SITE_DIR"
mkdir -p "$STAGE_DIR"
[ ! -L "$STAGE_DIR" ] && [ "$(cd "$STAGE_DIR" && pwd -P)" = "$STAGE_DIR" ] || fail "作業の置き場までの道にリンクがある：$STAGE_DIR"
# mv が 1 回の rename で済むこと（別のファイルシステムだと、写してから消すことになり、一度に切り替わらない）
[ "$(stat -c %d "$STAGE_DIR" 2>/dev/null || stat -f %d "$STAGE_DIR")" = "$(stat -c %d "$SITE_DIR" 2>/dev/null || stat -f %d "$SITE_DIR")" ] ||
  fail "作業の置き場と置き場が、別のファイルシステムにある"

next="$STAGE_DIR/next"
prev="$STAGE_DIR/prev"
rm -rf "$next" # 前の回の残り（途中で止まった物）
mkdir "$next"
src="$STAGE_DIR/src"
rm -rf "$src"
mkdir "$src"
trap 'rm -rf "$src" "$next"' EXIT
# 作業ツリーは使わず、コミットの中身だけを取り出す（手で置いた物や、消し忘れた物を出さないため）
git archive "$sha" | tar -x -C "$src"
[ -z "$(find "$src" -type l)" ] || fail "シンボリックリンクがある（公開の外のファイルを出してしまうことがある）"
[ -f "$src/deploy/htaccess" ] || fail "deploy/htaccess が無い"
# （rsync は、1 つでも写せなければ失敗で終わるので、欠けたまま置くことはない）
rsync -rl --chmod=Du=rwx,Dgo=x,Fu=rw,Fgo=r --exclude '/deploy' --exclude '.*' --exclude '/default_page.png' "$src/" "$next/"
cp "$src/deploy/htaccess" "$next/.htaccess"
chmod 644 "$next/.htaccess"
chmod 711 "$next"
[ -f "$next/index.html" ] || fail "index.html が無い"
# サーバーが置いた物を、今の置き場から写す
for f in "${SERVER_FILES[@]}"; do
  if [ -e "$SITE_DIR/$f" ] || [ -L "$SITE_DIR/$f" ]; then cp -a "$SITE_DIR/$f" "$next/$f"; fi
done

# 今の置き場と中身（ファイルの中身・種類・権限・リンク）が同じなら、入れ替えない（ページの時刻も変えない）。
# 時刻だけの違いは数えない（macOS の rsync は、-t が無くても .f..T のように出すため）
diff_out="$(rsync -rlpin --checksum --delete "$next/" "$SITE_DIR/")"
if [ -z "$(grep -Ev '^\.[a-zL]\.\.[tT]\.*[[:space:]]' <<<"$diff_out" || true)" ]; then exit 0; fi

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
echo "$(date '+%F %T') ${sha:0:7} $(git log -1 --format=%s "$sha")" >> "$LOG_FILE"
