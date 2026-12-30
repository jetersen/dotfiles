# shellcheck shell=bash
# Exercise the patched upstream CLI through its actual gh boundary.
set -euo pipefail
export PATH="$TMPDIR:$PATH"
sed -e 's/time.sleep(self.interval)/time.sleep(0.01)/' \
    -e 's/^CHECK_REGISTRATION_SECONDS = .*/CHECK_REGISTRATION_SECONDS = 1/' \
    babysit-pr/scripts/pr-wait > "$TMPDIR/watch"
echo "#!$BASH" > "$TMPDIR/gh"
cat >> "$TMPDIR/gh" <<'SH'
set -eu
case "$1 $2" in
  'pr view'|*protection*) ;;
  *rules/branches*) printf %s "$required" ;;
  'api graphql')
    jq -n --arg decision "$decision" --argjson reviews "$reviews" '
      {data:{viewer:{login:"me"},repository:{pullRequest:{
      state:"OPEN",headRefOid:"first",baseRefName:"main",isDraft:false,mergeStateStatus:"CLEAN",
      reviewDecision:$decision, latestOpinionatedReviews:{nodes:$reviews},
      comments:{nodes:[]},reviews:{nodes:[]},reviewThreads:{nodes:[]}}}}}'
    ;;
  'pr checks')
    if [[ -f $HOME/late ]]; then rm "$HOME/late"; echo '[]'; else echo "$checks"; fi ;;
  *) exit 2 ;;
esac
SH
chmod +x "$TMPDIR/gh" "$TMPDIR/watch"
export required="" decision="" reviews='[]' checks
run() {
  export HOME="$TMPDIR/$1"
  mkdir -p "$HOME"
  if [[ $1 == late ]]; then touch "$HOME/late"; fi
  status=0
  timeout 8 "$TMPDIR/watch" 1 --repo owner/repo --until ready > "$HOME/log" 2>&1 || status=$?
  cat "$HOME/log"
  test "$status" = "$2"
  grep -F "$3" "$HOME/log"
}
checks='[{"name":"build","bucket":"pass"}]'
run clean 0 'ready on first'
decision=APPROVED run approved 0 'ready on first'
decision=REVIEW_REQUIRED run rules 1 'check team exemptions on main'
reviews='[{"state":"CHANGES_REQUESTED","author":{"__typename":"User"}}]' run changes 1 'changes requested'
required=build run late 0 'ready on first'
required=$'build\ndeploy' run missing 1 'required checks missing on first: deploy'
checks='[]' run empty 1 'no CI checks'
checks='[{"name":"build","bucket":"pass"},{"name":"Greptile","bucket":"fail","link":"url"},{"name":"Macroscope","bucket":"pending"}]'
run optional 0 'ready on first'
required=Greptile run bot 1 'required check failed: Greptile'
