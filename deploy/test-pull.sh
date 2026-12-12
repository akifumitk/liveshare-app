#!/bin/bash
# deploy/pull.sh を、仮の HOME（仮のリポジトリと仮の置き場）で試す（bash deploy/test-pull.sh）。pull.sh を直したら、必ず通す。
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmpd="$(mktemp -d)" || exit 1 # 作れなければ、ここで止める（消す対象を取り違えないため）
[ -n "$tmpd" ] && [ -d "$tmpd" ] || exit 1
w="$(cd "$tmpd" && pwd -P)" # 置き場までの道にリンクがあると断るので、実体のパスで試す（macOS の /var はリンク）
trap 'chmod -R u+w "$w" 2>/dev/null; rm -rf "$w"' EXIT
h="$w/home"
site="$h/bli.co.jp/public_html/liveshare.bli.co.jp"
log="$h/liveshare-app-deploy.log"
ok() { echo "ok：$1"; }
ng() { echo "NG：$1" >&2; exit 1; }
run() { HOME="$h" bash "$here/pull.sh"; }
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
lines() { if [ -f "$log" ]; then wc -l < "$log" | tr -d ' '; else echo 0; fi; }
push() { git add -A && git commit -qm "$1" && git push -q origin main; }

mkdir -p "$h/bli.co.jp/public_html"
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
push v1
git clone -q "$w/origin.git" "$h/liveshare-app"

# 1. 置き場が無いうちは、何もしない
run
if [ ! -e "$site" ] && [ "$(lines)" = 0 ]; then ok "置き場が無いうちは何もしない"; else ng "置き場が無いのに動いた"; fi

# 2. 置き場ができたら置く。deploy/ と「.」で始まる物は出さず、.htaccess は deploy/htaccess。サーバーの物は残す
mkdir "$site"
echo keep > "$site/default_page.png"; mkdir "$site/.well-known"; echo keep > "$site/.well-known/a"; echo ini > "$site/.user.ini"; echo old > "$site/old.html"
run
[ "$(cat "$site/index.html")" = '<p>v1</p>' ] || ng "index.html が置かれていない"
cmp -s "$site/.htaccess" "$here/htaccess" || ng ".htaccess が deploy/htaccess と違う"
[ ! -e "$site/deploy" ] && [ ! -e "$site/.github" ] && [ ! -e "$site/.gitignore" ] || ng "出してはいけない物が出た"
[ ! -e "$site/old.html" ] || ng "リポジトリに無い物が残った"
[ "$(cat "$site/default_page.png")" = keep ] && [ "$(cat "$site/.well-known/a")" = keep ] && [ "$(cat "$site/.user.ini")" = ini ] || ng "サーバーの物を消した"
[ "$(cat "$h/liveshare-app-stage/prev/old.html")" = old ] || ng "前の版が prev に残っていない"
[ "$(awk 'END{print $3}' "$log")" = "$(git rev-parse --short=7 HEAD)" ] || ng "ログの版が違う"
ok "置き場ができたら、ページだけを置く（サーバーの物は残し、前の版は prev に残す）"

# 3. 同じ版なら何もしない（秒をまたいでも、ログが増えず、ファイルの時刻も変わらない）
n="$(lines)"; t0="$(mtime "$site/index.html")"
sleep 1.1; run
if [ "$(lines)" = "$n" ] && [ "$(mtime "$site/index.html")" = "$t0" ]; then ok "同じ版では何もしない"; else ng "同じ版で入れ替えた"; fi

# 3b. 公開しない物（deploy/ など）だけを変えた新しい版でも、何もしない
sleep 1.1; echo x > deploy/note.txt && push deploy-only
run
if [ "$(lines)" = "$n" ] && [ "$(mtime "$site/index.html")" = "$t0" ]; then ok "公開しない物だけの版では何もしない"; else ng "公開しない物だけの版で入れ替えた"; fi

# 4. main が進んだら入れ替える
echo '<p>v2</p>' > index.html && push v2
run; if [ "$(cat "$site/index.html")" = '<p>v2</p>' ]; then ok "main が進んだら入れ替える"; else ng "v2 が出ない"; fi

# 4b. 置いた後にサーバーが足した物（SSL の確認用など）は、入れ替えても引き継ぐ。
#     比べてから入れ替えるまでの間に書かれた物も引き継ぐ。サーバーの物が変わっただけでは、入れ替えない
echo b > "$site/.well-known/b"; n="$(lines)"; run
if [ "$(lines)" = "$n" ]; then ok "サーバーの物が変わっただけでは入れ替えない"; else ng "サーバーの物の変化で入れ替えた"; fi
echo '<p>v2a</p>' > index.html && push v2a
mkdir -p "$w/bin2" && real_rsync="$(command -v rsync)"
# 比べる rsync（-rlpin）の直後に、置き場へ SSL の確認用のファイルを書く、偽の rsync
# shellcheck disable=SC2016  # 偽の rsync の中身なので、$@ などはそのままの文字で書く
printf '#!/bin/bash\n"%s" "$@"; rc=$?\ncase " $* " in *" -rlpin "*) echo race > "%s/.well-known/race" ;; esac\nexit $rc\n' "$real_rsync" "$site" > "$w/bin2/rsync"
chmod +x "$w/bin2/rsync"
PATH="$w/bin2:$PATH" run
if [ "$(cat "$site/index.html")" = '<p>v2a</p>' ] && [ "$(cat "$site/.well-known/b")" = b ] && [ "$(cat "$site/.well-known/race")" = race ] &&
  [ "$(cat "$site/.well-known/a")" = keep ]; then ok "サーバーの物は、入れ替えの途中で書かれた物も引き継ぐ"; else ng "サーバーの物を引き継がなかった"; fi
echo '<p>v2</p>' > index.html && push back-to-v2 && run

# 5. 置き場のファイルが消された・中身だけ書き換えられた・フォルダやリンクに替えられたら、元に戻す
rm "$site/index.html"; run
if [ -f "$site/index.html" ]; then ok "消されたら元に戻す"; else ng "消されたまま"; fi
orig="$(cat "$site/style.css")"; touch -r "$site/style.css" "$w/ref"
printf '%s\n' "$(printf '%s' "$orig" | tr '[:lower:]' '[:upper:]')" > "$site/style.css"; touch -r "$w/ref" "$site/style.css"
run; if [ "$(cat "$site/style.css")" = "$orig" ]; then ok "中身だけ書き換えられても元に戻す"; else ng "書き換えられたまま"; fi
rm "$site/style.css" && mkdir "$site/style.css"; run
if [ -f "$site/style.css" ]; then ok "フォルダに替わったら元に戻す"; else ng "フォルダのまま"; fi
mv "$site/.htaccess" "$w/other-htaccess" && ln -s "$w/other-htaccess" "$site/.htaccess"; run
if [ ! -L "$site/.htaccess" ] && cmp -s "$site/.htaccess" "$here/htaccess"; then ok "リンクに替わったら元に戻す"; else ng "リンクのまま"; fi

# 6. 下の階層の「.」で始まる物・default_page.png・日本語の名前があっても止まらず、出す物だけを出す
mkdir -p assets && echo x > assets/.gitkeep && echo '<p>img</p>' > assets/a.html && echo png > default_page.png && echo '<p>ja</p>' > 'お知らせ.html'
push dots
run
if [ -f "$site/assets/a.html" ] && [ ! -e "$site/assets/.gitkeep" ] && [ "$(cat "$site/default_page.png")" = keep ] && [ -f "$site/お知らせ.html" ]; then
  ok "隠しファイルなどは出さず、ほかは出す"
else ng "隠しファイルなどの扱いが違う"; fi
n="$(lines)"; run
if [ "$(lines)" = "$n" ]; then ok "そのあと同じ版では何もしない"; else ng "同じ版で入れ替えが続く"; fi

# 7. 置き場がリンク（同じ名前の控えのフォルダなど）に替わっていたら止まり、リンク先を触らない
mv "$site" "$w/real-site"
mkdir -p "$w/backup/liveshare.bli.co.jp" && echo keep > "$w/backup/liveshare.bli.co.jp/only-in-backup.txt"
ln -s "$w/backup/liveshare.bli.co.jp" "$site"
if run 2>/dev/null; then ng "リンクの置き場で動いた"; fi
if [ -L "$site" ] && [ "$(ls "$w/backup/liveshare.bli.co.jp")" = only-in-backup.txt ]; then ok "リンクの置き場は断る（リンク先を触らない）"; else ng "リンクの置き場を入れ替えた"; fi
rm "$site" && mv "$w/real-site" "$site"

# 8. 新しい版を作る途中で失敗したら（ファイルがフォルダに替わる版でも）、置き場は前の版のまま
echo '<p>v3</p>' > index.html && git rm -q style.css && mkdir style.css && echo x > style.css/a.css && push v3
mkdir "$w/bin" && real_rsync="$(command -v rsync)"
# 新しい版を作る rsync（--exclude '/deploy' を付けた物）だけが失敗する、偽の rsync
printf '#!/bin/bash\ncase " $* " in *" /deploy "*) echo "わざと失敗" >&2; exit 23 ;; esac\nexec "%s" "$@"\n' "$real_rsync" > "$w/bin/rsync"
chmod +x "$w/bin/rsync"
n="$(lines)"
if PATH="$w/bin:$PATH" run 2>/dev/null; then ng "作る途中で失敗したのに成功した"; fi
if [ "$(cat "$site/index.html")" = '<p>v2</p>' ] && [ -f "$site/style.css" ] && [ "$(lines)" = "$n" ]; then ok "作る途中で失敗したら、前の版のまま"; else ng "失敗で置き場が変わった"; fi
run
if [ "$(cat "$site/index.html")" = '<p>v3</p>' ] && [ -f "$site/style.css/a.css" ]; then ok "次の回で新しい版に入れ替える"; else ng "v3 が出ない"; fi

# 9. 入れ替えの途中（置き場を prev へ移した直後）で止まっていたら、次の回で前の版を戻し、そのうえで最新にする
echo '<p>v4</p>' > index.html && push v4
rm -rf "$h/liveshare-app-stage/prev" && mv "$site" "$h/liveshare-app-stage/prev" && touch "$h/liveshare-app-stage/swapping"
run
if [ "$(cat "$site/index.html")" = '<p>v4</p>' ] && [ ! -e "$h/liveshare-app-stage/swapping" ] && grep -q 前の版を置き場に戻した "$log"; then ok "入れ替えの途中で止まっていたら戻す"; else ng "途中で止まったまま"; fi

# 9b. 途中で止まっていても、prev がリンクなら戻さずに止まる（リンク先を置き場にしない）
mv "$site" "$w/kept-site" && rm -rf "$h/liveshare-app-stage/prev" && mkdir -p "$w/elsewhere" && echo x > "$w/elsewhere/x.html"
ln -s "$w/elsewhere" "$h/liveshare-app-stage/prev" && touch "$h/liveshare-app-stage/swapping"
if run 2>/dev/null; then ng "リンクの prev を戻して成功した"; fi
if [ ! -e "$site" ] && [ ! -L "$site" ] && [ "$(ls "$w/elsewhere")" = x.html ]; then ok "リンクの prev は戻さない"; else ng "リンクの prev を置き場にした"; fi
rm "$h/liveshare-app-stage/prev" && rm -f "$h/liveshare-app-stage/swapping" && mv "$w/kept-site" "$site"

# 9c. umask が厳しくても、ページは誰でも読める権限で置く
echo '<p>v4b</p>' > index.html && mkdir -p sub && echo s > sub/s.html && push v4b
(umask 077; run)
perm() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
if [ "$(perm "$site/index.html")" = 644 ] && [ "$(perm "$site/sub/s.html")" = 644 ] && [ "$(perm "$site/sub")" = 711 ] && [ "$(perm "$site")" = 711 ]; then
  ok "umask が厳しくても、ページの権限は 644・フォルダは 711"
else ng "権限が違う：$(perm "$site/index.html") $(perm "$site/sub/s.html") $(perm "$site/sub") $(perm "$site")"; fi
echo '<p>v4</p>' > index.html && git rm -rq sub && push back-to-v4 && run

# 10. シンボリックリンクのある版は置かない（前の版のまま・失敗で終わる）
echo '<p>v5</p>' > index.html && ln -s /etc/passwd leak.html && push link
if run 2>/dev/null; then ng "リンクのある版で成功した"; fi
if [ ! -e "$site/leak.html" ] && [ "$(cat "$site/index.html")" = '<p>v4</p>' ]; then ok "シンボリックリンクのある版は置かない"; else ng "リンクのある版を置いた"; fi
echo "すべて通った"
