#!/bin/bash
# deploy/pull.sh を、仮の HOME（仮のリポジトリと仮の置き場）で試す（bash deploy/test-pull.sh）。pull.sh を直したら、必ず通す。
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmpd="$(mktemp -d)" || exit 1 # 作れなければ、ここで止める（消す対象を取り違えないため）
[ -n "$tmpd" ] && [ -d "$tmpd" ] || exit 1
w="$(cd "$tmpd" && pwd -P)" # 置き場までの道にリンクがあると止まるので、実体のパスで試す（macOS の /var はリンク）
trap 'rm -rf "$w"' EXIT
h="$w/home"
site="$h/bli.co.jp/public_html/liveshare.bli.co.jp"
log="$h/liveshare-app-deploy.log"
ok() { echo "ok：$1"; }
ng() { echo "NG：$1" >&2; exit 1; }
run() { HOME="$h" bash "$here/pull.sh"; }
lines() { if [ -f "$log" ]; then wc -l < "$log" | tr -d ' '; else echo 0; fi; }
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
perm() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
push() { git add -A && git commit -qm "$1" && git push -q origin main; }

mkdir -p "$h/bli.co.jp/public_html"
git init -q --bare -b main "$w/origin.git"
git clone -q "$w/origin.git" "$w/src" 2>/dev/null
cd "$w/src"
git config user.name t && git config user.email t@example.com
mkdir deploy .github assets
cp "$here/pull.sh" "$here/htaccess" deploy/
echo '<p>v1</p>' > index.html
echo 'body{}' > style.css
echo '<p>old</p>' > old.html
echo '<p>a</p>' > assets/a.html
echo x > assets/.gitkeep
echo x > .github/secret.txt
echo png > default_page.png
echo '<p>ja</p>' > 'お知らせ.html'
push v1
git clone -q "$w/origin.git" "$h/liveshare-app"

# 1. 置き場が無いうちは、何もしない
run
if [ ! -e "$site" ] && [ "$(lines)" = 0 ]; then ok "置き場が無いうちは何もしない"; else ng "置き場が無いのに動いた"; fi

# 2. 置き場ができたら、公開用のファイルだけを 644 で置く。サーバーの物と、一覧に無い物には触らない
mkdir "$site"
mkdir "$site/.well-known" && echo keep > "$site/.well-known/a"
echo ini > "$site/.user.ini"; echo keep > "$site/default_page.png"; echo mine > "$site/someone.html"
(umask 077; run)
[ "$(cat "$site/index.html")" = '<p>v1</p>' ] && [ -f "$site/assets/a.html" ] && [ -f "$site/お知らせ.html" ] || ng "ページが置かれていない"
cmp -s "$site/.htaccess" "$here/htaccess" || ng ".htaccess が deploy/htaccess と違う"
[ ! -e "$site/deploy" ] && [ ! -e "$site/.github" ] && [ ! -e "$site/assets/.gitkeep" ] || ng "出してはいけない物が出た"
[ "$(cat "$site/default_page.png")" = keep ] && [ "$(cat "$site/.well-known/a")" = keep ] && [ "$(cat "$site/.user.ini")" = ini ] && [ "$(cat "$site/someone.html")" = mine ] || ng "サーバーの物か、一覧に無い物を変えた"
[ "$(perm "$site/index.html")" = 644 ] && [ "$(perm "$site/assets/a.html")" = 644 ] && [ "$(perm "$site/assets")" = 711 ] || ng "権限が違う"
[ -z "$(find "$site" -name '.liveshare-tmp.*')" ] || ng "一時ファイルが残った"
ok "公開用のファイルだけを置き、ほかの物には触らない（umask 077 でも 644）"

# 3. 同じ版なら何もしない（秒をまたいでも、ログが増えず、ファイルの時刻も変わらない）
n="$(lines)"; t0="$(mtime "$site/index.html")"
sleep 1.1; run
if [ "$(lines)" = "$n" ] && [ "$(mtime "$site/index.html")" = "$t0" ]; then ok "同じ版では何もしない"; else ng "同じ版で置き直した"; fi

# 4. main が進んだら、変わったファイルを置き、リポジトリから消えたファイルだけを消す
echo '<p>v2</p>' > index.html && git rm -q old.html && push v2
run
if [ "$(cat "$site/index.html")" = '<p>v2</p>' ] && [ ! -e "$site/old.html" ] && [ "$(cat "$site/someone.html")" = mine ] && [ "$(cat "$site/.user.ini")" = ini ]; then
  ok "変わった物を置き、消えた物だけを消す"
else ng "置き方か消し方が違う"; fi

# 5. 置き場のファイルが消された・中身だけ書き換えられた・リンクに替えられたら、元に戻す（リンク先は触らない）
rm "$site/style.css"
echo 'BODY{}' > "$site/assets/a.html"
echo other > "$w/other" && rm "$site/.htaccess" && ln -s "$w/other" "$site/.htaccess"
run
if [ -f "$site/style.css" ] && [ "$(cat "$site/assets/a.html")" = '<p>a</p>' ] && [ ! -L "$site/.htaccess" ] && [ "$(cat "$w/other")" = other ]; then
  ok "消された・書き換えられた・リンクに替えられた物を元に戻す"
else ng "元に戻らない"; fi

# 6. 置き場や、その中のフォルダがリンクに替わっていたら、リンクの先に書かない・消さない
mv "$site/assets" "$w/assets-real" && mkdir "$w/elsewhere" && echo keep > "$w/elsewhere/a.html" && ln -s "$w/elsewhere" "$site/assets"
echo '<p>a2</p>' > assets/a.html && push v3
if run 2>/dev/null; then ng "リンクのフォルダで成功した"; fi
if [ "$(cat "$w/elsewhere/a.html")" = keep ]; then ok "中のフォルダがリンクなら、その先に書かない"; else ng "リンクの先に書いた"; fi
rm "$site/assets" && mv "$w/assets-real" "$site/assets"
mv "$site" "$w/site-real" && ln -s "$w/elsewhere" "$site"
if run 2>/dev/null; then ng "リンクの置き場で成功した"; fi
if [ "$(ls "$w/elsewhere")" = a.html ]; then ok "置き場がリンクなら止まる"; else ng "リンクの置き場に書いた"; fi
rm "$site" && mv "$w/site-real" "$site" && run

# 7. 置き先が同じ名前のフォルダに替わっていたら、その中へ置かずに止まる
rm "$site/style.css" && mkdir "$site/style.css"
if run 2>/dev/null; then ng "フォルダの置き先で成功した"; fi
if [ -d "$site/style.css" ] && [ -z "$(ls -A "$site/style.css")" ]; then ok "置き先がフォルダなら、中へ置かずに止まる"; else ng "フォルダの中へ置いた"; fi
rmdir "$site/style.css" && run

# 7b. ファイルとフォルダが入れ替わる版（guide → guide/index.html → guide）でも進む
echo '<p>g</p>' > guide && push guide-file && run
git rm -q guide && mkdir guide && echo '<p>g2</p>' > guide/index.html && push guide-dir && run
[ "$(cat "$site/guide/index.html")" = '<p>g2</p>' ] || ng "ファイルからフォルダへ替わらない"
git rm -rq guide && echo '<p>g3</p>' > guide && push guide-file2 && run
if [ "$(cat "$site/guide")" = '<p>g3</p>' ]; then ok "ファイルとフォルダが入れ替わる版でも進む"; else ng "フォルダからファイルへ替わらない"; fi
git rm -q guide && push no-guide && run

# 7c. 途中で止まった版で置いた物も、次の回で取り消せる（置く前に一覧へ記録している）
mkdir "$site/zz.html" && echo mine > "$site/zz.html/keep" # zz.html は、一覧に無いフォルダ（触らない物）
echo '<p>aa</p>' > aa.html && echo '<p>zz</p>' > zz.html && push aa-zz
if run 2>/dev/null; then ng "置き先がフォルダなのに成功した"; fi
[ -f "$site/aa.html" ] || ng "aa.html が先に置かれていない（試しの前提が違う）"
git rm -q aa.html zz.html && push no-aa-zz && run
if [ ! -e "$site/aa.html" ] && [ "$(cat "$site/zz.html/keep")" = mine ]; then ok "途中で止まった版で置いた物も、次の回で取り消す"; else ng "途中で置いた物が残った"; fi
rm -r "$site/zz.html"

# 7d. 名前に改行があるファイルを含む版は、置き場に触る前に断る
echo '<p>v5</p>' > index.html && printf 'x' > "$(printf 'a\nb.html')" && push newline
if run 2>/dev/null; then ng "改行の名前で成功した"; fi
if [ "$(cat "$site/index.html")" = '<p>v2</p>' ] && [ ! -e "$site/a" ] && [ ! -e "$site/b.html" ]; then ok "改行のある名前の版は、置き場に触らない"; else ng "改行のある名前の版で置き場を変えた"; fi
git rm -q "$(printf 'a\nb.html')" && echo '<p>v2</p>' > index.html && push no-newline && run

# 8. シンボリックリンクのある版は置かない（前の版のまま・失敗で終わる）
echo '<p>v4</p>' > index.html && ln -s /etc/passwd leak.html && push link
if run 2>/dev/null; then ng "リンクのある版で成功した"; fi
if [ ! -e "$site/leak.html" ] && [ "$(cat "$site/index.html")" = '<p>v2</p>' ]; then ok "シンボリックリンクのある版は置かない"; else ng "リンクのある版を置いた"; fi
echo "すべて通った"
