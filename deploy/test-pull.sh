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
script="$here/pull.sh"
ok() { echo "ok：$1"; }
ng() { echo "NG：$1" >&2; exit 1; }
run() { HOME="$h" bash "$script"; }
lines() { if [ -f "$log" ]; then wc -l < "$log" | tr -d ' '; else echo 0; fi; }
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
perm() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
push() { git add -A && git commit -qm "$1" && git push -q origin main; }

mkdir -p "$h/bli.co.jp/public_html"
git init -q --bare -b main "$w/origin.git"
git clone -q "$w/origin.git" "$w/src" 2>/dev/null
cd "$w/src"
git config user.name t && git config user.email t@example.com
mkdir deploy
cp "$here/pull.sh" "$here/htaccess" deploy/
for f in index privacy terms; do echo "<p>$f v1</p>" > "$f.html"; done
echo 'body{}' > style.css
echo '<p>not listed</p>' > other.html
push v1
git clone -q "$w/origin.git" "$h/liveshare-app"

# 1. 置き場が無いうちは、何もしない
run
if [ ! -e "$site" ] && [ "$(lines)" = 0 ]; then ok "置き場が無いうちは何もしない"; else ng "置き場が無いのに動いた"; fi

# 2. 置き場ができたら、一覧のファイルだけを 644 で置く。一覧に無い物（サーバーの物など）には触らない
mkdir "$site" "$site/.well-known" && echo keep > "$site/.well-known/a" && echo ini > "$site/.user.ini" && echo mine > "$site/someone.html"
(umask 077; run)
[ "$(cat "$site/index.html")" = '<p>index v1</p>' ] && [ -f "$site/privacy.html" ] && [ -f "$site/terms.html" ] && [ -f "$site/style.css" ] || ng "ページが置かれていない"
cmp -s "$site/.htaccess" "$here/htaccess" || ng ".htaccess が deploy/htaccess と違う"
[ ! -e "$site/other.html" ] && [ ! -e "$site/deploy" ] || ng "一覧に無い物を置いた"
[ "$(cat "$site/.well-known/a")" = keep ] && [ "$(cat "$site/.user.ini")" = ini ] && [ "$(cat "$site/someone.html")" = mine ] || ng "一覧に無い物を変えた"
[ "$(perm "$site/index.html")" = 644 ] && [ "$(perm "$site/.htaccess")" = 644 ] || ng "権限が 644 でない"
[ -z "$(find "$site" -name '.liveshare-tmp.*')" ] || ng "一時ファイルが残った"
[ "$(lines)" = 1 ] || ng "初めて置いたのに、ログが 1 行になっていない"
ok "一覧のファイルだけを置き、ほかの物には触らない（umask 077 でも 644）"

# 3. 同じ版なら何もしない（秒をまたいでも、ログが増えず、ファイルの時刻も変わらない）
n="$(lines)"; t0="$(mtime "$site/index.html")"
sleep 1.1; run
if [ "$(lines)" = "$n" ] && [ "$(mtime "$site/index.html")" = "$t0" ]; then ok "同じ版では何もしない"; else ng "同じ版で置き直した"; fi

# 4. main が進んだら置き直す。置き場で消された・書き換えられた・リンクに替えられた物も元に戻す（リンク先は触らない）
echo '<p>index v2</p>' > index.html && push v2
rm "$site/terms.html"; echo 'BODY{}' > "$site/style.css"
echo other > "$w/other" && rm "$site/.htaccess" && ln -s "$w/other" "$site/.htaccess"
run
if [ "$(cat "$site/index.html")" = '<p>index v2</p>' ] && [ -f "$site/terms.html" ] && [ "$(cat "$site/style.css")" = 'body{}' ] &&
  [ ! -L "$site/.htaccess" ] && cmp -s "$site/.htaccess" "$here/htaccess" && [ "$(cat "$w/other")" = other ]; then ok "新しい版を置き、崩された物も元に戻す"; else ng "元に戻らない"; fi

# 5. 一覧のファイルが欠けた版・リンクになった版は、何も置かない（前の版のまま・失敗で終わる）
echo '<p>index v3</p>' > index.html && git rm -q terms.html && push no-terms
if run 2>/dev/null; then ng "欠けた版で成功した"; fi
[ "$(cat "$site/index.html")" = '<p>index v2</p>' ] || ng "欠けた版で index.html を置いた"
git rm -q style.css && ln -s /etc/passwd style.css && echo '<p>terms</p>' > terms.html && push link
if run 2>/dev/null; then ng "リンクの版で成功した"; fi
if [ "$(cat "$site/index.html")" = '<p>index v2</p>' ] && [ "$(cat "$site/style.css")" = 'body{}' ]; then ok "欠けた版・リンクの版は何も置かない"; else ng "欠けた版・リンクの版で置いた"; fi
rm style.css && echo 'body{}' > style.css && push fixed && run

# 6. 一時ファイルの中身が確かめられなければ、公開せずに止まる
mkdir "$w/bin" && real_cp="$(command -v cp)"
# shellcheck disable=SC2016  # 偽の cp の中身なので、$@ などはそのままの文字で書く
printf '#!/bin/bash\n"%s" "$@" && for a; do :; done && case "$a" in *.liveshare-tmp.*) : > "$a" ;; esac\n' "$real_cp" > "$w/bin/cp" # 一時ファイルを空にする偽の cp
chmod +x "$w/bin/cp"
echo '<p>index v4</p>' > index.html && push v4
if PATH="$w/bin:$PATH" run 2>/dev/null; then ng "中身の違う一時ファイルで成功した"; fi
if [ "$(cat "$site/index.html")" = '<p>index v3</p>' ] && [ -z "$(find "$site" -name '.liveshare-tmp.*')" ]; then ok "一時ファイルの中身が違えば、公開せずに止まる"; else ng "壊れた一時ファイルを公開した"; fi
run

# 7. 置き場がリンク・置き先がフォルダなら、その先や中へは置かずに止まる
echo '<p>index v5</p>' > index.html && push v5
rm "$site/style.css" && mkdir "$site/style.css"
if run 2>/dev/null; then ng "フォルダの置き先で成功した"; fi
[ -z "$(ls -A "$site/style.css")" ] || ng "フォルダの中へ置いた"
[ "$(cat "$site/index.html")" = '<p>index v4</p>' ] || ng "置き先にフォルダがあるのに、ほかのページを先に置いた"
rmdir "$site/style.css" && run
mv "$site" "$w/site-real" && mkdir "$w/elsewhere" && ln -s "$w/elsewhere" "$site"
if run 2>/dev/null; then ng "リンクの置き場で成功した"; fi
if [ -z "$(ls -A "$w/elsewhere")" ]; then ok "置き場がリンク・置き先がフォルダなら止まる"; else ng "リンクの先に置いた"; fi
rm "$site" && mv "$w/site-real" "$site"

# 8. 一覧から外したファイル（REMOVED）は、置き場から消す
# 試し用の写しで、REMOVED の配列の宣言のすぐ後に someone.html を足す（すでに行があっても効く）
sed 's/^REMOVED=(/REMOVED=(someone.html /' "$here/pull.sh" > "$w/pull-removed.sh"
grep -q '^REMOVED=(someone.html ' "$w/pull-removed.sh" || ng "試し用の写しに someone.html を足せなかった"
script="$w/pull-removed.sh" run
if [ ! -e "$site/someone.html" ] && [ "$(cat "$site/.user.ini")" = ini ]; then ok "一覧から外したファイルだけを消す"; else ng "消し方が違う"; fi
echo "すべて通った"
