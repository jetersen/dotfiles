#!/usr/bin/env bash
set -euo pipefail

sync=$(cd "$(dirname "$0")/.." && pwd)/scripts/sync-homelab
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
export GIT_CONFIG_GLOBAL="$work/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file
git config --global user.name Tester
git config --global user.email test@example.org
git config --global url."$work/deploy".insteadOf git@forgejo.jetersen.dev:jetersen/homelab.git
git init -q -b main --bare deploy
git init -q -b main --bare iac
git init -q -b main upstream
mkdir -p upstream/{kubernetes,infrastructure,.agents}
echo first > upstream/kubernetes/manifest
echo backend > upstream/infrastructure/cloud
echo skill > upstream/.agents/skill
echo '{}' > upstream/package.json
echo deployment > upstream/README.md
git -C upstream add .
git -C upstream commit -qm 'feat: add manifest'
git -C upstream tag unrelated
git -C upstream push -q ../deploy main --tags

git init -q -b main source
cd source
echo local > README.md
git add README.md
git commit -qm 'chore: base'
git fetch -q --no-tags ../deploy main
tip=$(git rev-parse FETCH_HEAD)
git read-tree --prefix=.homelab/ -u "$tip"
git mv .homelab/{kubernetes,infrastructure,.agents,package.json} .
git commit -qm 'chore: import homelab' --trailer "Homelab-Upstream: $tip"
ln -s ../.agents .homelab/.agents
git add .homelab/.agents
git commit -qm 'chore: link agents'
git push -q ../iac main
cd ..
git clone -q iac checkout
cd checkout
"$sync" check
[[ -z $(git tag) ]]
echo second >> kubernetes/manifest
echo updated >> .homelab/README.md
echo private >> README.md
git commit -qam 'feat: update manifest'
"$sync" check
"$sync" push
[[ $(git -C ../deploy rev-parse HEAD) == "$tip" ]]
git push -q origin main
"$sync" push
[[ $(git -C ../deploy rev-parse HEAD:README.md) == "$(git rev-parse HEAD:.homelab/README.md)" ]]
[[ $(git -C ../deploy rev-parse HEAD:kubernetes) == "$(git rev-parse HEAD:kubernetes)" ]]
[[ $(git -C ../deploy rev-parse HEAD:.agents) == "$(git rev-parse HEAD:.agents)" ]]
[[ $(git -C ../deploy rev-list --count HEAD) == 2 ]]
git clone -q ../iac ../second
(cd ../second && "$sync" check)

git -C ../upstream pull -q --ff-only ../deploy main
git -C ../upstream rm -q package.json
git -C ../upstream commit -qm 'chore: remove manifest'
echo new > ../upstream/kubernetes/chart
echo upstream >> ../upstream/README.md
git -C ../upstream add .
git -C ../upstream -c user.name='renovate[bot]' \
  -c user.email='29139614+renovate[bot]@users.noreply.github.com' commit -qm 'chore: add chart'
git -C ../upstream push -q ../deploy main
if "$sync" check; then exit 1; fi
git switch -q --detach
if "$sync" pull; then exit 1; fi
git switch -q main
touch dirty
if "$sync" pull; then exit 1; fi
rm dirty
"$sync" pull
[[ -L .homelab/.agents && ! -e package.json && -f kubernetes/chart ]]
[[ $(tail -1 README.md) == private && $(tail -1 .homelab/README.md) == upstream ]]
[[ $(git show -s --format='%an %ae %cn %ce') == "$(git -C ../upstream show -s --format='%an %ae %cn %ce')" ]]
[[ -z $(git rev-list --merges HEAD) ]]
"$sync" check

echo local >> kubernetes/chart
git commit -qam 'feat: local'
git push -q origin main
echo remote >> ../upstream/kubernetes/chart
git -C ../upstream commit -qam 'feat: remote'
git -C ../upstream push -q ../deploy main
for operation in check pull push; do
  if "$sync" "$operation"; then exit 1; fi
done
[[ $(git rev-parse HEAD:kubernetes/chart) != "$(git -C ../deploy rev-parse HEAD:kubernetes/chart)" ]]
