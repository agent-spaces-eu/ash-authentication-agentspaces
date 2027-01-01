defmodule AshAuthentication.AgentSpaces.ReleaseScriptTest do
  # scripts/release.sh against a local mirror, a directory for hex.pm's release pages and a
  # stand-in for mix that logs hex.publish (with what it would ship).
  use ExUnit.Case, async: true

  @moduletag :tmp_dir

  @mix """
  #!/usr/bin/env bash
  set -euo pipefail
  case "$1" in
    hex.publish)
      tags=$(git ls-remote --tags "$GITHUB_MIRROR_URL" | grep -vc '\\^{}' || true)
      echo "hex.publish ${*:2} version=$(cat VERSION) tags=$tags" >> "$STUB_LOG"
      if [[ "$2" != --dry-run && -n "${STUB_PUBLISH_FAIL:-}" ]]; then exit 1; fi
      if [[ "$2" != --dry-run && -n "${STUB_STAGED:-}" ]]; then
        echo "Package staged for approval at https://hex.pm/dashboard/staged-releases/hexpm/ash_authentication_agentspaces/$(cat VERSION) (expires at 2026-12-31T16:45:52Z)"
        echo "Documentation staged for approval at https://hex.pm/dashboard/staged-releases/hexpm/ash_authentication_agentspaces/$(cat VERSION) (expires at 2026-12-31T16:45:52Z)"
      fi ;;
    *) echo "unexpected: mix $*" >&2; exit 2 ;;
  esac
  """

  setup %{tmp_dir: tmp} do
    pkg = Path.join(tmp, "pkg")
    File.mkdir_p!(pkg)

    for entry <- (Mix.Project.config()[:package][:files] -- ["VERSION"]) ++ ["scripts"],
        do: File.cp_r!(entry, Path.join(pkg, entry))

    # Build output is not part of the mirror.
    File.mkdir_p!(Path.join(pkg, "_build/dev"))
    File.write!(Path.join(pkg, "erl_crash.dump"), "crash")

    File.write!(Path.join(tmp, "bin/mix") |> tap(&File.mkdir_p!(Path.dirname(&1))), @mix)
    File.chmod!(Path.join(tmp, "bin/mix"), 0o755)

    mirror = Path.join(tmp, "mirror.git")
    {_, 0} = System.cmd("git", ["init", "--quiet", "--bare", "-b", "main", mirror])

    hex = Path.join(tmp, "hex")
    File.mkdir_p!(hex)

    env = [
      {"PATH", Path.join(tmp, "bin") <> ":" <> System.get_env("PATH")},
      # No git identity, like CI's runner.
      {"HOME", tmp},
      {"GIT_CONFIG_NOSYSTEM", "1"},
      {"XDG_CONFIG_HOME", tmp},
      {"HEX_API_KEY", "test"},
      {"GITHUB_MIRROR_TOKEN", "test"},
      {"GITHUB_MIRROR_URL", mirror},
      {"HEX_RELEASES_URL", "file://" <> hex},
      {"STUB_LOG", Path.join(tmp, "mix.log")},
      {"STUB_PUBLISH_FAIL", nil},
      {"STUB_STAGED", nil}
    ]

    %{pkg: pkg, mirror: mirror, hex: hex, env: env, log: Path.join(tmp, "mix.log")}
  end

  defp release(ctx, heading, env \\ []) do
    changelog = Path.join(ctx.pkg, "CHANGELOG.md")
    File.write!(changelog, "# Changelog\n\n## #{heading}\n\n- Something.\n\n## 0.0.1\n\n- Old.\n")

    System.cmd("bash", ["scripts/release.sh"],
      cd: ctx.pkg,
      env: ctx.env ++ env,
      stderr_to_stdout: true
    )
  end

  defp tags(ctx), do: git(ctx, ["tag"]) |> String.split()

  defp git(ctx, args) do
    {out, 0} = System.cmd("git", ["--git-dir", ctx.mirror | args])
    out
  end

  defp publishes(ctx) do
    case File.read(ctx.log) do
      {:ok, log} -> String.split(log, "\n", trim: true)
      {:error, :enoent} -> []
    end
  end

  defp change(ctx, text), do: File.write!(Path.join(ctx.pkg, "README.md"), text, [:append])

  test "the changelog's version is checked, tagged and published", ctx do
    assert {out, 0} = release(ctx, "0.1.0")
    assert out =~ "Releasing ash_authentication_agentspaces 0.1.0"
    assert tags(ctx) == ["v0.1.0"]
    assert git(ctx, ["show", "v0.1.0:VERSION"]) == "0.1.0\n"
    assert git(ctx, ["log", "-1", "--format=%an", "v0.1.0"]) == "AgentSpaces CI\n"

    files = git(ctx, ["ls-tree", "--name-only", "v0.1.0"]) |> String.split()
    assert "mix.exs" in files and "lib" in files and "scripts" in files
    refute "_build" in files or "erl_crash.dump" in files

    assert publishes(ctx) == [
             "hex.publish --dry-run --yes version=0.1.0 tags=0",
             "hex.publish --yes version=0.1.0 tags=1"
           ]
  end

  test "Unreleased: nothing tagged or published", ctx do
    assert {out, 0} = release(ctx, "Unreleased")
    assert out =~ "Nothing to release: CHANGELOG.md's first heading is 'Unreleased'"
    assert tags(ctx) == []
    assert publishes(ctx) == []
  end

  test "without the keys: nothing tagged or published", ctx do
    assert {out, 0} = release(ctx, "0.1.0", [{"HEX_API_KEY", nil}])
    assert out =~ "not releasing"
    assert tags(ctx) == []
    assert publishes(ctx) == []
  end

  defp on_hex(ctx, version, docs?),
    do: File.write!(Path.join(ctx.hex, version), ~s({"version":"#{version}","has_docs":#{docs?}}))

  test "a version on hex.pm with its docs: nothing to release", ctx do
    on_hex(ctx, "0.1.0", true)
    assert {out, 0} = release(ctx, "0.1.0")
    assert out =~ "Nothing to release: ash_authentication_agentspaces 0.1.0 is on hex.pm."
    assert tags(ctx) == []
    assert publishes(ctx) == []
  end

  test "a version on hex.pm without its docs: the tagged source publishes only the docs", ctx do
    assert {_, 0} = release(ctx, "0.1.0")
    on_hex(ctx, "0.1.0", false)

    assert {out, 0} = release(ctx, "0.1.0")
    assert out =~ "ash_authentication_agentspaces 0.1.0 is on hex.pm without its docs"
    assert List.last(publishes(ctx)) == "hex.publish docs --yes version=0.1.0 tags=1"
    assert Enum.count(publishes(ctx), &String.starts_with?(&1, "hex.publish --yes")) == 1
  end

  test "docs missing on hex.pm, but this is not the tagged source: nothing published", ctx do
    assert {_, 0} = release(ctx, "0.1.0")
    on_hex(ctx, "0.1.0", false)
    change(ctx, "Changed.\n")
    before = publishes(ctx)

    assert {out, status} = release(ctx, "0.1.0")
    assert status != 0
    assert out =~ "v0.1.0 is on GitHub with other content: not publishing its docs"

    assert Enum.drop(publishes(ctx), length(before)) == [
             "hex.publish --dry-run --yes version=0.1.0 tags=1"
           ]
  end

  test "docs missing on hex.pm and no tag: nothing published", ctx do
    on_hex(ctx, "0.1.0", false)

    assert {out, status} = release(ctx, "0.1.0")
    assert status != 0
    assert out =~ "v0.1.0 is not on GitHub: not publishing its docs"
    assert tags(ctx) == []
    refute Enum.any?(publishes(ctx), &(&1 =~ ~r/hex.publish (docs )?--yes/))
  end

  test "hex.pm unreachable: stops before anything is tagged", ctx do
    assert {out, status} = release(ctx, "0.1.0", [{"HEX_RELEASES_URL", "http://127.0.0.1:1"}])
    assert status != 0
    assert out =~ "Could not ask hex.pm whether 0.1.0 is released"
    assert tags(ctx) == []
    assert publishes(ctx) == []
  end

  test "a release page hex.pm answers that is not JSON: stops before anything is tagged", ctx do
    File.write!(Path.join(ctx.hex, "0.1.0"), "<html>Service Unavailable</html>")

    assert {out, status} = release(ctx, "0.1.0")
    assert status != 0
    assert out =~ "Could not ask hex.pm whether 0.1.0 is released"
    assert tags(ctx) == []
    assert publishes(ctx) == []
  end

  for bad <- ["0.3", "v0.3.2", "0.3.2-rc.1", "0.03.2"] do
    test "a version that is not X.Y.Z (#{bad}) stops before anything is tagged", ctx do
      assert {out, status} = release(ctx, unquote(bad))
      assert status != 0
      assert out =~ "Not a release version"
      assert tags(ctx) == []
      assert publishes(ctx) == []
    end
  end

  test "a version not above the mirror's latest release stops", ctx do
    assert {_, 0} = release(ctx, "0.2.0")
    # Tags that are not a release do not count.
    git(ctx, ["tag", "vnext", "v0.2.0"])
    change(ctx, "Changed.\n")

    assert {out, status} = release(ctx, "0.1.9")
    assert status != 0
    assert out =~ "0.1.9 is not above the mirror's latest release, 0.2.0"
    assert tags(ctx) == ["v0.2.0", "vnext"]

    assert {_, 0} = release(ctx, "0.10.0")
    assert "v0.10.0" in tags(ctx)
  end

  test "a version tagged on GitHub with other content is not published", ctx do
    # Tagged, but hex.pm did not take it: the next run finds the tag.
    assert {_, status} = release(ctx, "0.1.0", [{"STUB_PUBLISH_FAIL", "1"}])
    assert status != 0
    change(ctx, "Changed.\n")

    assert {out, status} = release(ctx, "0.1.0")
    assert status != 0
    assert out =~ "already on GitHub with other content"
    assert Enum.count(publishes(ctx), &String.starts_with?(&1, "hex.publish --yes")) == 1
  end

  test "after a failed publish, a run with the same content publishes the tagged version",
       ctx do
    assert {_, status} = release(ctx, "0.1.0", [{"STUB_PUBLISH_FAIL", "1"}])
    assert status != 0
    assert tags(ctx) == ["v0.1.0"]

    assert {out, 0} = release(ctx, "0.1.0")
    assert out =~ "v0.1.0 is already on GitHub."
    assert List.last(publishes(ctx)) == "hex.publish --yes version=0.1.0 tags=1"
  end

  test "a publish hex.pm stages for approval says so, once", ctx do
    assert {out, 0} = release(ctx, "0.1.0", [{"STUB_STAGED", "1"}])

    assert out =~
             "ash_authentication_agentspaces 0.1.0 is staged on hex.pm: it goes out once approved at " <>
               "https://hex.pm/dashboard/staged-releases/hexpm/ash_authentication_agentspaces/0.1.0\n"
  end
end
