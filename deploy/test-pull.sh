#!/bin/bash
# deploy/pull.sh を、仮のリポジトリと仮の置き場で試す（bash deploy/test-pull.sh）。pull.sh を直したら、必ず通す。
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
w="$(mktemp -d)"
trap 'rm -rf "$w"' EXIT
export LS_REPO_DIR="$w/clone" LS_SITE_DIR="$w/site" LS_STATE_FILE="$w/deployed" LS_LOG_FILE="$w/log"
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
run; if [ ! -e "$w/site" ] && [ ! -e "$w/deployed" ]; then ok "置き場が無いうちは何もしない"; else ng "置き場が無いのに動いた"; fi

# 2. 置き場ができたら置く。deploy/ と「.」で始まる物は出さず、.htaccess は deploy/htaccess
mkdir "$w/site"
echo keep > "$w/site/default_page.png"; mkdir "$w/site/.well-known"; echo keep > "$w/site/.well-known/a"; echo old > "$w/site/old.html"
run
[ "$(cat "$w/site/index.html")" = '<p>v1</p>' ] || ng "index.html が置かれていない"
cmp -s "$w/site/.htaccess" "$here/htaccess" || ng ".htaccess が deploy/htaccess と違う"
[ ! -e "$w/site/deploy" ] && [ ! -e "$w/site/.github" ] && [ ! -e "$w/site/.gitignore" ] || ng "出してはいけない物が出た"
[ ! -e "$w/site/old.html" ] || ng "リポジトリに無い物が残った"
[ -f "$w/site/default_page.png" ] && [ -f "$w/site/.well-known/a" ] || ng "サーバーの物を消した"
[ "$(cat "$w/deployed")" = "$(git rev-parse HEAD)" ] || ng "置いた版の記録が違う"
ok "置き場ができたら、ページだけを置く（サーバーの物は残す）"

# 3. 同じ版なら何もしない（ログが増えない）
n="$(wc -l < "$w/log")"; run; if [ "$(wc -l < "$w/log")" = "$n" ]; then ok "同じ版では何もしない"; else ng "同じ版で置き直した"; fi

# 4. main が進んだら置き直す
echo '<p>v2</p>' > index.html && git commit -qam v2 && git push -q origin main
run; if [ "$(cat "$w/site/index.html")" = '<p>v2</p>' ]; then ok "main が進んだら置き直す"; else ng "v2 が出ない"; fi

# 5. 置き場の中身が消されたら、同じ版でも置き直す
rm "$w/site/index.html"; run; if [ -f "$w/site/index.html" ]; then ok "消されたら置き直す"; else ng "消されたまま"; fi

# 5b. index.html 以外（規約など）が 1 つだけ消されても、同じ版のまま置き直す
rm "$w/site/style.css"; run; if [ -f "$w/site/style.css" ]; then ok "規約などが 1 つ消されても置き直す"; else ng "style.css が消されたまま"; fi

# 5c. 相対パスの置き場は断る（何も消さない）
if (cd "$w/site" && LS_SITE_DIR=. bash "$here/pull.sh" 2>/dev/null); then ng "相対パスで動いた"; fi
if [ -d "$w/clone/.git" ] && [ -f "$w/clone/deploy/pull.sh" ]; then ok "相対パスの置き場は断る"; else ng "相対パスで作業フォルダを消した"; fi

# 6. シンボリックリンクがある版は置かない（前の版のまま・失敗で終わる・次の 1 分でまた試す）
ln -s /etc/passwd leak.html && git add leak.html && git commit -qm link && git push -q origin main
if run 2>/dev/null; then ng "リンクのある版で成功した"; fi
[ ! -e "$w/site/leak.html" ] && [ "$(cat "$w/site/index.html")" = '<p>v2</p>' ] || ng "リンクのある版を置いた"
ok "シンボリックリンクのある版は置かない"
echo "すべて通った"
