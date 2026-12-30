# shellcheck shell=bash
set -euo pipefail
audit=$1
export HOME=$TMPDIR/fixture T3CODE_HOME=$TMPDIR/t3
mkdir -p "$HOME" "$T3CODE_HOME/userdata"
db=$T3CODE_HOME/userdata/statev2.sqlite
sqlite3 "$db" 'CREATE TABLE orchestration_v2_projection_threads(payload_json, deleted_at)'
cd "$HOME"
git init -b main repo
cd repo
git config user.name test
git config user.email test@example.org
echo ignored >.gitignore
git add .
git commit -m initial
git update-ref refs/remotes/origin/main HEAD
git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
link="$HOME/linked checkout"
git worktree add -b feature "$link"

expect() { jq -se ".[-1] | $1" >/dev/null; }
if "$audit" missing . >../rows; then exit 1; fi
jq -se '.[0].error and (.[1].hold | contains(["primary","current"])) and .[2].hold == []' ../rows
mkdir "$link/target"
echo fixture > "$link/target/out"
ln -s "$link/target" "$link/Library"
"$audit" --storage | expect '.storage | length == 1 and (.[0].path | endswith("/target")) and .[0].allocated_bytes >= 0'
rm "$link/Library" "$link/target/out"
rmdir "$link/target"
echo local > "$link/ignored"
touch "$link/"$'new\nfile'
echo more >> "$link/.gitignore"
index=$(git -C "$link" rev-parse --git-path index)
cp "$index" ../index
"$audit" "$link" . | jq -se 'length == 2 and .[1].changes == {tracked:1,untracked:1,ignored:1}'
cmp "$index" ../index
test -s "$link/ignored"
git -C "$link" restore .gitignore
rm -- "$link/ignored" "$link/"$'new\nfile'
git commit --allow-empty -m new
git -C "$link" merge --no-ff --no-commit main
"$audit" | expect '.hold | index("git-operation")'
git -C "$link" merge --abort
for f in alpha beta; do
  touch "$link/$f"
  git -C "$link" add "$f"
  git -C "$link" commit -m "$f"
done
"$audit" | expect '.integration == "differs" and .outside_remotes == 2'
git merge --squash feature
touch unrelated
git add unrelated
git commit -m squash
"$audit" --base main | expect '.integration == "matching-paths" and (.hold | index("local-commits"))'
git revert --no-edit HEAD
"$audit" --base main | expect '.integration == "differs"'
sqlite3 "$db" <<SQL
INSERT INTO orchestration_v2_projection_threads VALUES
('{"worktreePath":"$link","pinnedAt":"today","settledOverride":"settled"}',NULL),
('{"worktreePath":"$link"}',NULL);
SQL
"$audit" | expect '.t3 == ["pinned","unsettled"] and (.hold | index("t3"))'
sqlite3 "$db" 'DROP TABLE orchestration_v2_projection_threads'
"$audit" | expect '.t3 == ["unknown"] and (.hold | index("t3"))'
rm "$db"
git -C "$link" switch --detach
git worktree lock "$link"
if "$audit" --base missing >../rows; then exit 1; fi
expect '.hold | contains(["detached","locked","t3","unknown-base"])' <../rows
test ! -e "$db"
