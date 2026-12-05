defmodule GgenIgniter.ShellHookTest do
  @moduledoc """
  Chicago-style: real `sh -c` subprocesses (via `System.cmd/3` under the
  coreutils `timeout` wrapper, or an Erlang `Port` under `perl setpgrp` with a
  process-group KILL on the deadline), no mocking anywhere. `GgenIgniter.ShellHook.run/3` is the single function under
  test.
  """

  use ExUnit.Case, async: false
  doctest GgenIgniter.ShellHook

  alias GgenIgniter.ShellHook

  describe "run/3 (real success)" do
    test "runs a real command and returns its real combined output" do
      assert {:ok, output} = ShellHook.run("echo hello_from_shell_hook", File.cwd!())
      assert output =~ "hello_from_shell_hook"
    end

    test "cd:'s into the given project_dir for real" do
      dir =
        Path.join(
          System.tmp_dir!(),
          "ggen_igniter_shell_hook_cd_#{System.unique_integer([:positive])}"
        )

      File.rm_rf!(dir)
      File.mkdir_p!(dir)

      # macOS: System.tmp_dir!() is /var/... while the manifest/actuation
      # layer stores realpath'd (/private/var/...) keys -- return the real
      # path so expectations match the SUT's canonical storage everywhere.
      dir = RealDir.real_dir!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:ok, output} = ShellHook.run("pwd", dir)
      # Resolve both sides through a real symlink-expansion (`File.cwd!()`-
      # style) comparison -- macOS `/tmp` is itself a symlink to
      # `/private/tmp`, and `pwd`'s real stdout reflects the resolved path.
      assert String.trim(output) == Path.expand(dir)
    end
  end

  describe "run/3 (real nonzero exit)" do
    test "reports the real exit code and real combined stdout+stderr" do
      assert {:error, {:sh_exit, 7, output}} =
               ShellHook.run("echo boom >&2; exit 7", File.cwd!())

      assert output =~ "boom"
    end
  end

  describe "run/3 (real timeout)" do
    test "kills a genuinely slow command and returns :sh_timeout, fast and deterministic" do
      {elapsed_us, result} =
        :timer.tc(fn -> ShellHook.run("sleep 5", File.cwd!(), timeout_ms: 50) end)

      assert result == {:error, :sh_timeout}
      # Real proof this test is fast, not just correct: it must return well
      # before the real `sleep 5` would have finished on its own.
      assert elapsed_us < 2_000_000
    end
  end

  describe "run/3 (timeout leaves no orphan, V2611-107)" do
    @no_group_killer System.find_executable("timeout") == nil and
                       System.find_executable("gtimeout") == nil and
                       System.find_executable("perl") == nil
    @no_perl System.find_executable("perl") == nil

    @tag skip: @no_group_killer && "neither timeout/gtimeout nor perl on PATH"
    test "a backgrounded grandchild of a timed-out command is killed too" do
      assert_grandchild_killed([])
    end

    @tag skip: @no_perl && "perl not on PATH"
    test "forced fallback (timeout_wrapper: :none) kills the grandchild via process group" do
      assert_grandchild_killed(timeout_wrapper: :none)
    end

    @tag skip: @no_perl && "perl not on PATH"
    test "fallback keeps a command's own exit 124 as :sh_exit" do
      assert {:error, {:sh_exit, 124, _}} =
               ShellHook.run("exit 124", File.cwd!(), timeout_wrapper: :none)
    end

    test "timeout_ms below 1 is clamped, not crashed" do
      assert {:error, :sh_timeout} = ShellHook.run("sleep 5", File.cwd!(), timeout_ms: 0)
    end
  end

  defp assert_grandchild_killed(extra_opts) do
    dir =
      Path.join(
        System.tmp_dir!(),
        "ggen_igniter_shell_hook_orphan_#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:error, :sh_timeout} =
             ShellHook.run(
               "sleep 30 & echo $! > child.pid; wait",
               dir,
               [timeout_ms: 500] ++ extra_opts
             )

    pid = dir |> Path.join("child.pid") |> File.read!() |> String.trim()
    deadline = System.monotonic_time(:millisecond) + 5_000
    assert wait_dead?(pid, deadline), "grandchild #{pid} still alive after timeout"
  end

  # Bounded poll on the real observable (`kill -0`), deadline-checked.
  defp wait_dead?(pid, deadline) do
    {_, status} = System.cmd("kill", ["-0", pid], stderr_to_stdout: true)

    cond do
      status != 0 -> true
      System.monotonic_time(:millisecond) >= deadline -> false
      true -> wait_dead?(pid, deadline)
    end
  end

  describe "default_timeout_ms/0" do
    test "is a real, positive default" do
      assert ShellHook.default_timeout_ms() == 60_000
    end
  end
end
