#!/usr/bin/env bash
# release.sh — releases ash_authentication_agentspaces when CHANGELOG.md's first heading is a
# version that is not released yet: pushes this directory to its GitHub mirror with the tag
# vX.Y.Z, and publishes the package and its docs to hex.pm. The version is the maintainer's
# call, made by renaming "## Unreleased" to "## X.Y.Z" (a strategy's DSL has no spec to
# derive a bump from, as space_env's has); while the first heading is "## Unreleased" there
# is nothing to release. hex.pm may stage the publish for approval (on its dashboard): the
# tag counts as the release from then on. Run by CI on main (sdk-ash-auth:release), from
# sdk/ash_authentication_agentspaces. Does nothing until the mirror and hex.pm are set up:
#
#   HEX_API_KEY          a hex.pm key allowed to publish ash_authentication_agentspaces
#   GITHUB_MIRROR_TOKEN  a GitHub token that may push to $GITHUB_MIRROR
#   GITHUB_MIRROR        owner/repo (default agent-spaces-eu/ash-authentication-agentspaces)
#   GITHUB_MIRROR_URL    the mirror's git URL instead (the tests: a local repository)
#   HEX_RELEASES_URL     where a release's page is, $HEX_RELEASES_URL/<version> (default
#                        hex.pm's API; the tests: a directory)
#
# Idempotent: a version already tagged on GitHub with this content is not pushed again, and
# once hex.pm has it with its docs there is nothing to release. hex.pm takes the package
# before its docs: a release there without docs gets only its docs, from this directory
# when it is the tagged source. A version that is not a plain X.Y.Z or not
# above the mirror's latest tag, a package that does not build, or a tag already on GitHub
# with other content stops it before anything is pushed or published.
set -euo pipefail

package=ash_authentication_agentspaces
mirror=${GITHUB_MIRROR:-agent-spaces-eu/ash-authentication-agentspaces}
releases=${HEX_RELEASES_URL:-https://hex.pm/api/packages/$package/releases}

if [[ -z "${HEX_API_KEY:-}" || -z "${GITHUB_MIRROR_TOKEN:-}" ]]; then
  echo "HEX_API_KEY or GITHUB_MIRROR_TOKEN is not set: not releasing."
  exit 0
fi

heading=$(sed -n 's/^## //p' CHANGELOG.md | sed -n 1p)
if [[ "$heading" == Unreleased || -z "$heading" ]]; then
  echo "Nothing to release: CHANGELOG.md's first heading is '${heading:-none}', not a version."
  exit 0
fi
version=$heading
if ! [[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "Not a release version: '$version' (CHANGELOG.md's first heading). Nothing tagged or published." >&2
  exit 1
fi

# Whether hex.pm has the release: 0 yes with its docs, 3 yes without them, 1 no, 2 could
# not tell (stops the release), also for a page that is not a JSON object. With Erlang's own client: CI's image has no curl. A file://
# URL is a directory of the release pages (the tests).
on_hex() {
  elixir -e '
    [url] = System.argv()
    docs = fn body ->
      case JSON.decode(body) do
        {:ok, %{"has_docs" => true}} -> System.halt(0)
        {:ok, %{}} -> System.halt(3)
        other -> IO.puts(:stderr, "hex.pm: #{inspect(other)}"); System.halt(2)
      end
    end
    case url do
      "file://" <> path ->
        case File.read(path) do
          {:ok, body} -> docs.(body)
          {:error, :enoent} -> System.halt(1)
          other -> IO.puts(:stderr, "hex.pm: #{inspect(other)}"); System.halt(2)
        end
      _ -> :ok
    end
    {:ok, _} = Application.ensure_all_started([:inets, :ssl])
    ssl = [verify: :verify_peer, cacerts: :public_key.cacerts_get(), depth: 3,
           customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]]
    case :httpc.request(:get, {String.to_charlist(url), [{~c"user-agent", ~c"ash_authentication_agentspaces-release"}]}, [ssl: ssl, timeout: 30_000], body_format: :binary) do
      {:ok, {{_, 200, _}, _, body}} -> docs.(body)
      {:ok, {{_, 404, _}, _, _}} -> System.halt(1)
      other -> IO.puts(:stderr, "hex.pm: #{inspect(other)}"); System.halt(2)
    end
  ' "$1"
}

# hex.pm has it with its docs: released (the tag was pushed before the publish).
status=0
on_hex "$releases/$version" || status=$?
docs_only=
if ((status == 2)); then
  echo "Could not ask hex.pm whether $version is released: not releasing." >&2
  exit 1
elif ((status == 0)); then
  echo "Nothing to release: $package $version is on hex.pm."
  exit 0
elif ((status == 3)); then
  echo "$package $version is on hex.pm without its docs: publishing them."
  docs_only=1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

url=${GITHUB_MIRROR_URL:-"https://x-access-token:${GITHUB_MIRROR_TOKEN}@github.com/${mirror}.git"}
git clone --quiet "$url" "$work/mirror"
latest=$(git -C "$work/mirror" tag -l 'v*' --sort=-v:refname |
  { grep -E '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' || true; } | sed -n 1p)
if [[ -n "$latest" && "$latest" != "v$version" ]] &&
  [[ "$(printf '%s\n' "${latest#v}" "$version" | sort -V | tail -1)" != "$version" ]]; then
  echo "$version is not above the mirror's latest release, ${latest#v}: nothing tagged or published." >&2
  exit 1
fi

echo "Releasing $package $version"
echo "$version" > VERSION

# The package as hex.pm will get it, checked (version, metadata, files) before the tag.
mix hex.publish --dry-run --yes

# The mirror: this directory as it is published (no build output), committed and tagged.
find "$work/mirror" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
tar --exclude=./_build --exclude=./deps --exclude=./doc --exclude=./tmp --exclude=./cover --exclude=./erl_crash.dump \
  --exclude="./$package-*.tar" -cf - . | tar -C "$work/mirror" -xf -
git -C "$work/mirror" add -A
if tagged=$(git -C "$work/mirror" rev-parse -q --verify "refs/tags/v$version^{tree}"); then
  if [[ -n "$docs_only" && "$tagged" != "$(git -C "$work/mirror" write-tree)" ]]; then
    echo "v$version is on GitHub with other content: not publishing its docs from here." >&2
    exit 1
  elif [[ "$tagged" != "$(git -C "$work/mirror" write-tree)" ]]; then
    echo "v$version is already on GitHub with other content: not publishing it." >&2
    exit 1
  fi
  echo "v$version is already on GitHub."
elif [[ -n "$docs_only" ]]; then
  echo "v$version is not on GitHub: not publishing its docs." >&2
  exit 1
else
  # The commit's and the annotated tag's author: CI's runner has no git identity.
  export GIT_AUTHOR_NAME="AgentSpaces CI" GIT_AUTHOR_EMAIL="ci@agent-spaces.eu"
  export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
  git -C "$work/mirror" commit --quiet --allow-empty -m "$package $version" \
    -m "From ${CI_PROJECT_URL:-the AgentSpaces repository} ${CI_COMMIT_SHA:-}"
  git -C "$work/mirror" tag -a "v$version" -m "$package $version"
  git -C "$work/mirror" push --quiet origin HEAD:main "v$version"
fi

if [[ -n "$docs_only" ]]; then
  mix hex.publish docs --yes
  exit 0
fi

mix hex.publish --yes | tee "$work/publish"
if staged=$(grep -o 'https://hex.pm/dashboard/staged-releases/[^ ]*' "$work/publish" | sed -n 1p); [[ -n "$staged" ]]; then
  echo "$package $version is staged on hex.pm: it goes out once approved at $staged"
fi
