#!/bin/bash
# deploy/pull.sh を、仮のリポジトリと仮の置き場で試す（bash deploy/test-pull.sh）。pull.sh を直したら、必ず通す。
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
w="$(cd "$(mktemp -d)" && pwd -P)" # 置き場までの道にリンクがあると断るので、実体のパスで試す（macOS の /var はリンク）
trap 'rm -rf "$w"' EXIT
export LS_REPO_DIR="$w/clone" LS_SITE_DIR="$w/liveshare.bli.co.jp" LS_LOG_FILE="$w/log"
ok() { echo "ok：$1"; }
ng() { echo "NG：$1" >&2; exit 1; }

git init -q --bare -b main "$w/origin.git"
git clone -q "$w/origin.git" "$w/src" 2>/dev/null
cd "$w/src"
git config user.name t && git config user.email t@example.com
mkdir deploy .github
cp "$here/pull.sh" "$here/htaccess" deploy/
echo '<p>v1</p>' > index.html
echo 'body{}' > style.css
echo 'x' > .github/secret.txt
echo 'x' > .gitignore
git add -A && git commit -qm v1 && git push -q origin main
git clone -q "$w/origin.git" "$w/clone"
run() { bash "$here/pull.sh"; }

# 1. 置き場が無いうちは、何もしない
run; if [ ! -e "$w/liveshare.bli.co.jp" ] && [ ! -e "$w/log" ]; then ok "置き場が無いうちは何もしない"; else ng "置き場が無いのに動いた"; fi

# 2. 置き場ができたら置く。deploy/ と「.」で始まる物は出さず、.htaccess は deploy/htaccess
mkdir "$w/liveshare.bli.co.jp"
echo keep > "$w/liveshare.bli.co.jp/default_page.png"; mkdir "$w/liveshare.bli.co.jp/.well-known"; echo keep > "$w/liveshare.bli.co.jp/.well-known/a"; echo old > "$w/liveshare.bli.co.jp/old.html"
run
[ "$(cat "$w/liveshare.bli.co.jp/index.html")" = '<p>v1</p>' ] || ng "index.html が置かれていない"
cmp -s "$w/liveshare.bli.co.jp/.htaccess" "$here/htaccess" || ng ".htaccess が deploy/htaccess と違う"
[ ! -e "$w/liveshare.bli.co.jp/deploy" ] && [ ! -e "$w/liveshare.bli.co.jp/.github" ] && [ ! -e "$w/liveshare.bli.co.jp/.gitignore" ] || ng "出してはいけない物が出た"
[ ! -e "$w/liveshare.bli.co.jp/old.html" ] || ng "リポジトリに無い物が残った"
[ -f "$w/liveshare.bli.co.jp/default_page.png" ] && [ -f "$w/liveshare.bli.co.jp/.well-known/a" ] || ng "サーバーの物を消した"
[ "$(awk 'END{print $3}' "$w/log")" = "$(git rev-parse --short=7 HEAD)" ] || ng "ログの版が違う"
ok "置き場ができたら、ページだけを置く（サーバーの物は残す）"

# 3. 同じ版なら何もしない（秒をまたいでも、ログが増えず、ファイルの時刻も変わらない）
n="$(wc -l < "$w/log")"; t0="$(ls -l --time-style=+%s "$w/liveshare.bli.co.jp/index.html" 2>/dev/null || stat -f '%m' "$w/liveshare.bli.co.jp/index.html")"
sleep 1.1; run
t1="$(ls -l --time-style=+%s "$w/liveshare.bli.co.jp/index.html" 2>/dev/null || stat -f '%m' "$w/liveshare.bli.co.jp/index.html")"
if [ "$(wc -l < "$w/log")" = "$n" ] && [ "$t0" = "$t1" ]; then ok "同じ版では何もしない"; else ng "同じ版で置き直した"; fi

# 3b. 公開しない物（deploy/ など）だけを変えた新しい版では、ページの時刻もログも変えない
sleep 1.1; echo x > deploy/note.txt && git add deploy/note.txt && git commit -qm deploy-only && git push -q origin main
run
t2="$(ls -l --time-style=+%s "$w/liveshare.bli.co.jp/index.html" 2>/dev/null || stat -f '%m' "$w/liveshare.bli.co.jp/index.html")"
if [ "$(wc -l < "$w/log")" = "$n" ] && [ "$t0" = "$t2" ]; then ok "公開しない物だけの版では何もしない"; else ng "公開しない物だけの版で置き直した"; fi

# 4. main が進んだら置き直す
echo '<p>v2</p>' > index.html && git commit -qam v2 && git push -q origin main
run; if [ "$(cat "$w/liveshare.bli.co.jp/index.html")" = '<p>v2</p>' ]; then ok "main が進んだら置き直す"; else ng "v2 が出ない"; fi

# 5. 置き場の中身が消されたら、同じ版でも置き直す
rm "$w/liveshare.bli.co.jp/index.html"; run; if [ -f "$w/liveshare.bli.co.jp/index.html" ]; then ok "消されたら置き直す"; else ng "消されたまま"; fi

# 5b. index.html 以外（規約など）が 1 つだけ消されても、同じ版のまま置き直す
rm "$w/liveshare.bli.co.jp/style.css"; run; if [ -f "$w/liveshare.bli.co.jp/style.css" ]; then ok "規約などが 1 つ消されても置き直す"; else ng "style.css が消されたまま"; fi

# 5b2. 大きさと時刻を同じにしたまま中身だけ書き換えられても、元に戻す（--checksum）
f="$w/liveshare.bli.co.jp/style.css"; orig="$(cat "$f")"; touch -r "$f" "$w/ref"
printf '%s\n' "$(printf '%s' "$orig" | tr '[:lower:]' '[:upper:]')" > "$f"; touch -r "$w/ref" "$f"
run; if [ "$(cat "$f")" = "$orig" ]; then ok "中身だけ書き換えられても元に戻す"; else ng "書き換えられたまま"; fi

# 5c. 相対パスの置き場は断る（何も消さない）
if (cd "$w/liveshare.bli.co.jp" && LS_SITE_DIR=. bash "$here/pull.sh" 2>/dev/null); then ng "相対パスで動いた"; fi
if [ -d "$w/clone/.git" ] && [ -f "$w/clone/deploy/pull.sh" ]; then ok "相対パスの置き場は断る"; else ng "相対パスで作業フォルダを消した"; fi

# 5d. 名前の違う置き場（会社サイトの public_html など）と、作業フォルダを指す置き場は断る（何も消さない）
mkdir "$w/public_html"; echo company > "$w/public_html/index.html"
if LS_SITE_DIR="$w/public_html" bash "$here/pull.sh" 2>/dev/null; then ng "名前の違う置き場で動いた"; fi
if [ "$(cat "$w/public_html/index.html")" = company ]; then ok "名前の違う置き場は断る"; else ng "名前の違う置き場を書き換えた"; fi
mkdir "$w/clone/liveshare.bli.co.jp"
if LS_SITE_DIR="$w/clone/liveshare.bli.co.jp" bash "$here/pull.sh" 2>/dev/null; then ng "作業フォルダの中の置き場で動いた"; fi
if [ -d "$w/clone/.git" ] && [ -z "$(ls -A "$w/clone/liveshare.bli.co.jp")" ]; then ok "作業フォルダの中の置き場は断る"; else ng "作業フォルダの中に置いた"; fi
rmdir "$w/clone/liveshare.bli.co.jp"
# 置き場が、同じ名前の別のフォルダ（控えなど）へのリンクに替わっていたら断る（リンク先を消さない）
mkdir -p "$w/backup/liveshare.bli.co.jp" && echo keep > "$w/backup/liveshare.bli.co.jp/only-in-backup.txt"
mkdir "$w/l2" && ln -s "$w/backup/liveshare.bli.co.jp" "$w/l2/liveshare.bli.co.jp"
if LS_SITE_DIR="$w/l2/liveshare.bli.co.jp" bash "$here/pull.sh" 2>/dev/null; then ng "リンクの置き場で動いた"; fi
if [ "$(cat "$w/backup/liveshare.bli.co.jp/only-in-backup.txt")" = keep ] && [ ! -e "$w/backup/liveshare.bli.co.jp/index.html" ]; then ok "リンクの置き場は断る（リンク先を消さない）"; else ng "リンク先を書き換えた"; fi

# 5e. 日本語の名前のファイルがあっても、同じ版で毎分置き直さない
echo '<p>ja</p>' > 'お知らせ.html' && git add 'お知らせ.html' && git commit -qm ja && git push -q origin main
run; n="$(wc -l < "$w/log")"; run
if [ -f "$w/liveshare.bli.co.jp/お知らせ.html" ] && [ "$(wc -l < "$w/log")" = "$n" ]; then ok "日本語の名前のファイルでも、同じ版では何もしない"; else ng "日本語の名前で置き直しが続く"; fi

# 5f. 下の階層の「.」で始まる物・.site・default_page.png があっても止まらず、それらは出さず、ほかは出す
mkdir -p assets .site && echo x > assets/.gitkeep && echo '<p>img</p>' > assets/a.html && echo x > .site/x && echo png > default_page.png
git add -A && git commit -qm dots && git push -q origin main
run
if [ -f "$w/liveshare.bli.co.jp/assets/a.html" ] && [ ! -e "$w/liveshare.bli.co.jp/assets/.gitkeep" ] && [ ! -e "$w/liveshare.bli.co.jp/.site" ] &&
  [ "$(cat "$w/liveshare.bli.co.jp/default_page.png")" = keep ]; then ok "隠しファイルなどは出さず、ほかは出す"; else ng "隠しファイルなどの扱いが違う"; fi
n="$(wc -l < "$w/log")"; run
if [ "$(wc -l < "$w/log")" = "$n" ]; then ok "default_page.png があっても、同じ版では何もしない"; else ng "default_page.png で置き直しが続く"; fi

# 5g. 公開したファイルが同じ名前のフォルダに替わったら、置き直す
rm "$w/liveshare.bli.co.jp/style.css" && mkdir "$w/liveshare.bli.co.jp/style.css"
run; if [ -f "$w/liveshare.bli.co.jp/style.css" ]; then ok "フォルダに替わったら置き直す"; else ng "フォルダのまま"; fi

# 5h. 置いた後に、.htaccess や下のフォルダがリンクに替えられても、元に戻す
mv "$w/liveshare.bli.co.jp/.htaccess" "$w/other-htaccess" && ln -s "$w/other-htaccess" "$w/liveshare.bli.co.jp/.htaccess"
mkdir "$w/fake" && echo '<p>fake</p>' > "$w/fake/a.html" && rm -r "$w/liveshare.bli.co.jp/assets" && ln -s "$w/fake" "$w/liveshare.bli.co.jp/assets"
run
if [ ! -L "$w/liveshare.bli.co.jp/.htaccess" ] && cmp -s "$w/liveshare.bli.co.jp/.htaccess" "$here/htaccess" &&
  [ ! -L "$w/liveshare.bli.co.jp/assets" ] && [ "$(cat "$w/liveshare.bli.co.jp/assets/a.html")" = '<p>img</p>' ] &&
  [ "$(cat "$w/fake/a.html")" = '<p>fake</p>' ]; then ok "リンクに替えられても元に戻す（リンク先は触らない）"; else ng "リンクのまま、またはリンク先を書き換えた"; fi

# 5i. 置き場へ書けないとき（rsync の失敗）は、失敗で終わり、ログに書かない
n="$(wc -l < "$w/log")"; echo '<p>v2b</p>' > index.html && git commit -qam v2b && git push -q origin main
# 置き場へそろえる rsync（--delay-updates を付けた物）だけが失敗する、偽の rsync を先に置く
mkdir "$w/bin" && real_rsync="$(command -v rsync)"
printf '#!/bin/bash\ncase " $* " in *" --delay-updates "*) echo "わざと失敗" >&2; exit 23 ;; esac\nexec "%s" "$@"\n' "$real_rsync" > "$w/bin/rsync"
chmod +x "$w/bin/rsync"
if PATH="$w/bin:$PATH" run 2>/dev/null; then rc=ok; else rc=ng; fi
if [ "$rc" = ng ] && [ "$(wc -l < "$w/log")" = "$n" ]; then ok "置けないときは失敗で終わる"; else ng "置けないのに成功した"; fi
run; if [ "$(cat "$w/liveshare.bli.co.jp/index.html")" = '<p>v2b</p>' ]; then ok "書けるようになったら置く"; else ng "v2b が出ない"; fi
echo '<p>v2</p>' > index.html && git commit -qam back-to-v2 && git push -q origin main && run

# 6. シンボリックリンクがある版は置かない（前の版のまま・失敗で終わる・次の 1 分でまた試す）
echo '<p>v3</p>' > index.html && ln -s /etc/passwd leak.html && git add -A && git commit -qm link && git push -q origin main
if run 2>/dev/null; then ng "リンクのある版で成功した"; fi
[ ! -e "$w/liveshare.bli.co.jp/leak.html" ] && [ "$(cat "$w/liveshare.bli.co.jp/index.html")" = '<p>v2</p>' ] || ng "リンクのある版を置いた"
ok "シンボリックリンクのある版は置かない"
echo "すべて通った"
