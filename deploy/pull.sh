#!/bin/bash
# エックスサーバー（blisite）の上で 1 分ごとに動く（cron は flock で重なりを防いでいる）。
# GitHub の main の中身から公開するページを作り、https://liveshare.bli.co.jp/ の置き場を、それと同じ中身にそろえる。
# サーバーでは ~/bin/liveshare-app-pull.sh に写して使う（このファイルを直したら、merge のあと写し直す）。
# 会社サイト（bli-site）の取り込みとは、別の作業フォルダ・別の鍵（Deploy key）・別の flock の鍵で動く。
#
# 置く物：main のうち、deploy/・どの階層でも「.」で始まる物・default_page.png を除いた全部と、
# deploy/htaccess（置き場の .htaccess として）。
# 毎分、置き場をこの中身にそろえる（rsync --checksum --delete）。消えた・書き換わった・リンクに替わったファイルも、
# 次の 1 分で元に戻る。ファイルが変わったときだけ、ログに 1 行書く。
# 置き場（サブドメインのフォルダ）がまだ無いうちは、何もしない。
# 試すとき用に、LS_REPO_DIR・LS_SITE_DIR・LS_LOG_FILE で場所を変えられる（deploy/test-pull.sh が使う）。
set -euo pipefail

REPO_DIR="${LS_REPO_DIR:-$HOME/liveshare-app}"
SITE_DIR="${LS_SITE_DIR:-$HOME/bli.co.jp/public_html/liveshare.bli.co.jp}" # フォルダ名は liveshare.bli.co.jp に限る（下で確かめる）
LOG_FILE="${LS_LOG_FILE:-$HOME/liveshare-app-deploy.log}"

# 場所は絶対パスだけを受け付ける（相対パスだと、cd の後に rsync --delete が別の場所を消すことがあるため）
for d in "$REPO_DIR" "$SITE_DIR" "$LOG_FILE"; do
  case "$d" in /*) ;; *) echo "絶対パスでない：$d" >&2; exit 1 ;; esac
done
[ -d "$SITE_DIR" ] || exit 0 # サーバーパネルでサブドメインを足すまでは、何もしない
repo_real="$(cd "$REPO_DIR" && pwd -P)"

cd "$REPO_DIR"
# 取り込む先の参照を明示する（remote.origin.fetch の設定に左右されないように）
git fetch -q origin +refs/heads/main:refs/remotes/origin/main
sha="$(git rev-parse refs/remotes/origin/main)"
fail() { echo "$(date '+%F %T') 置かなかった（${sha:0:7}）：$1" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
src="$tmp/src"
site="$tmp/site"
mkdir "$src" "$site"
# 作業ツリーは使わず、コミットの中身だけを取り出す（手で置いた物や、消し忘れた物を出さないため）
git archive -o "$tmp/main.tar" "$sha"
tar -x -f "$tmp/main.tar" -C "$src"
[ -z "$(find "$src" -type l)" ] || fail "シンボリックリンクがある（公開の外のファイルを出してしまうことがある）"
[ -f "$src/deploy/htaccess" ] || fail "deploy/htaccess が無い"
# （rsync は、1 つでも写せなければ失敗で終わるので、欠けたまま置くことはない）
rsync -rl --exclude '/deploy' --exclude '.*' --exclude '/default_page.png' "$src/" "$site/"
cp -p "$src/deploy/htaccess" "$site/.htaccess"
[ -f "$site/index.html" ] || fail "index.html が無い"

# 置き場は rsync --delete で中身を入れ替えるので、取り違えると別の物を消す。
# 置き場へ移ってから、そこが次の 3 つに当たることを確かめ、そのフォルダにいたまま「./」へそろえる
# （確かめた後に、置き場のパスが別の物に替えられても、確かめたフォルダにだけ書く）。
# ・置き場までの道にリンクが無いこと（置き場が同じ名前の別のフォルダへのリンクに替わっていたら、止まる）
# ・フォルダの名前が liveshare.bli.co.jp であること（会社サイトの public_html やホームを指していない）
# ・作業フォルダと重ならないこと
cd "$SITE_DIR"
site_real="$(pwd -P)"
[ "$site_real" = "$(pwd -L)" ] || fail "置き場までの道にリンクがある：$SITE_DIR → $site_real"
[ "$(basename "$site_real")" = liveshare.bli.co.jp ] || fail "置き場のフォルダ名が liveshare.bli.co.jp でない：$site_real"
case "$repo_real/" in "$site_real"/*) fail "置き場が作業フォルダを含んでいる：$site_real" ;; esac
case "$site_real/" in "$repo_real"/*) fail "置き場が作業フォルダの中にある：$site_real" ;; esac

# 置き場をそろえる。サーバーが置いた物（SSL の確認用・PHP の設定・初期のページの画像）は残す。
# 置き場の中のリンクは、作った中身（リンクを含まない）で置き換わる。
# 中身を照らし合わせて（--checksum）、違うファイルだけを置く。時刻はそろえない（-t を付けない）ので、
# 中身の同じファイルは触らず、Last-Modified も変わらない。時刻だけの違いは、変わった物として数えない
# （macOS の rsync は、-t が無くても時刻の違いを .f..T のように出すため）。
# 送り終えてから、まとめて差し替え・削除する（--delay-updates・--delete-delay。送る途中で失敗したら、前の版が残る）。
# 差し替えはファイルごとの rename なので、その一瞬に止まると新旧が混ざりうるが、次の 1 分で中身を照らし合わせて
# そろえ直す。置き場ごと一度に切り替える形（置き場をリンクにして付け替える）は、置き場がサーバーパネルの管理で、
# SSL の確認用ファイルも置かれるため、採らない
# rsync が失敗したら、ここで止まる（set -e）。出力を受けてから、時刻だけの行を除く
out="$(rsync -rlpi --checksum --delay-updates --delete-delay --chmod=Du=rwx,Dgo=x,Fu=rw,Fgo=r \
  --exclude '/.well-known' --exclude '/.user.ini' --exclude '/default_page.png' \
  "$site/" ./)"
changes="$(grep -Ev '^\.[a-zL]\.\.[tT]\.*[[:space:]]' <<<"$out" || true)"
if [ -n "$changes" ]; then
  echo "$(date '+%F %T') ${sha:0:7} $(git -C "$REPO_DIR" log -1 --format=%s "$sha")" >> "$LOG_FILE"
fi
