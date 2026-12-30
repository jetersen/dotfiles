# shellcheck shell=bash
set -euo pipefail
[[ ${NIX_BUILD_TOP:-} == "$PWD" && $HOME == "$TMPDIR/home" ]] || exit 2
export remote=$TMPDIR/remote
mkdir -p "$remote"/.config/{kargo,argocd}
echo "#!$BASH" >bin/tailscale
cat >>bin/tailscale <<'SH'
[[ $1 == ssh && $2 == desktop && ${!#} == 'bash -s' ]] || exit 1
export HOME=$remote
exec bash -s
SH
echo "#!$BASH" > bin/wl-paste
cat >>bin/wl-paste <<'SH'
case ${!#} in
  --list-types) printf '%s\n' image/jpeg UTF8_STRING image/png ;;
  image/png) printf '\x89PNG\0\n' ;;
  UTF8_STRING) printf 'text\n\n' ;;
  *) exit 1 ;;
esac
SH
chmod +x bin/*
clip() { bash -euo pipefail clip desktop "$@"; }
clip -o - > image
printf '\x89PNG\0\n' | cmp - image
path=$(clip --type text --no-copy -o 'test folder/')
printf 'text\n\n' | cmp - "$path"
test "$(stat -c %a "$path")" = 600
sso() { bash -euo pipefail sso "$1" desktop --copy-only --config login "${@:2}"; }
kargo=$remote/.config/kargo/config
echo '{"apiAddress":"https://demo","authMethod":"sso","bearerToken":"new","project":"other","ignored":true}' >"$kargo"
echo '{"apiAddress":"https://demo/","project":"mine","refreshToken":"expired"}' >login
sso kargo --server demo --port 0
yq -o=json login | jq -e '.project == "mine" and .bearerToken == "new" and (.refreshToken == null and .ignored == null)'
test "$(stat -c %a login)" = 600
cp login before
if sso kargo --server wrong; then exit 1; fi
if sso kargo --port 65536; then exit 1; fi
cmp login before
sso kargo --server demo
echo '{"contexts":[{"name":"old","server":"one","user":"me"}],"users":[{"name":"me","auth-token":"old"}],"servers":[{"server":"one"}]}' >login
argo=$remote/.config/argocd/config
cat > "$argo" <<'JSON'
{"current-context":"dev","contexts":[{"name":"dev","server":"two","user":"me"}],
 "servers":[{"server":"two"}],"users":[{"name":"me","auth-token":"new"}]}
JSON
sso argocd --context dev
sso argocd --server two
yq -o=json login | jq -e '(.contexts|length)==2 and .users == [{"name":"me","auth-token":"old"},{"name":"me@dev","auth-token":"new"}] and .contexts[1].user == "me@dev"'
cp login before
sed -i 's/two/one/g;s/"servers":\[{/"servers":[{"insecure":true,/' "$argo"
if sso argocd; then exit 1; fi
cmp login before
# Exercise the streamed login command with a synthetic desktop and browser.
printf '#!%s\necho %s\n' "$BASH" "'{\"WAYLAND_DISPLAY\":\"wayland-test\"}'" >bin/systemctl
echo "#!$BASH" >bin/kargo
cat >>bin/kargo <<'SH'
[[ $WAYLAND_DISPLAY == wayland-test && $* == 'login https://demo --sso --port 8086' ]] || exit 1
touch "$HOME/logged-in"
echo 'browser progress'
SH
chmod +x bin/systemctl bin/kargo
bash -euo pipefail sso kargo desktop --config login --server demo
test -e "$remote/logged-in"
