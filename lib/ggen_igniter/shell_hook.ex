defmodule GgenIgniter.ShellHook do
  @moduledoc """
  Real subprocess execution for a template's `sh_before:`/`sh_after:`
  frontmatter fields (`GgenIgniter.Frontmatter.sh_before`/`sh_after`) --
  the one function this module exists for is `run/3`.

  New module, not folded into `GgenIgniter.Actuate`: `Actuate`'s own
  moduledoc frames its scope as "writes a rendered source string to a
  file" -- a shell command is neither a file write nor an EEx/eval
  actuation path, and giving it its own module keeps `Actuate`'s three
  real actuation paths (`write_new_file!/2`, `write_file!/3`,
  `inject_content!/5`) from growing a fourth, semantically unrelated one.
  `Mix.Tasks.GgenIgniter.Sync` and `GgenIgniter.Reactors.ReconcileReactor`
  both call this module directly (two genuinely separate call sites, per
  their own moduledocs on `sh_before:`/`sh_after:` wiring) rather than
  through `Actuate`.

  ## Scope -- disclosed, intentional, matching `sh_before:`/`sh_after:`'s
  own scope limitation

  This module knows nothing about frontmatter, admission, or compensation.
  It is a plain subprocess-execution primitive: given a command string and
  a working directory, run it for real and report back the real exit code
  and combined stdout+stderr. `Mix.Tasks.GgenIgniter.Sync.run_via_reactor/3`,
  `GgenIgniter.Reactors.ReconcileReactor.run/1`, and
  `GgenIgniter.Reactors.ReconcileReactor`'s `:render`/`actuate_one/2` are
  where the real `--allow-sh` fail-closed gate, the per-row/per-target
  failure-tolerance policy, and `GgenIgniter.Receipt.commands` population
  live -- see those modules' moduledocs for the full, disclosed
  admission-gate/compensation exclusion this module's callers document.

  ## Real subprocess, real timeout

  `sh -c <cmd>` runs the command for real, through a real POSIX shell, with
  stderr merged into the same output stream `Mix.Tasks.GgenIgniter.Doctor`'s
  own `System.cmd/3` call sites already merge (`check_qlever_reachable/2`
  et al.) -- same convention, not a new one.

  No existing `System.cmd/3` call site in this repo (`ReconcileReactor`'s
  own `:verify` `mix compile` subprocess, `doctor.ex`'s three checks) has
  ever needed a timeout -- they all run to completion unbounded. A
  template-authored `sh_before:`/`sh_after:` command is different: it is
  arbitrary, untrusted-relative-to-this-pipeline shell text (the same real
  trust boundary a template's own EEx body already is -- see
  `GgenIgniter.Actuate.eval_code!/2`'s moduledoc for the precedent), and an
  unbounded hang here would hang the entire `sync`/reconciliation run with
  no way to interrupt just this one step. `run/3` wraps the real
  `System.cmd/3` call in a real `Task.async/1` + `Task.yield/2`/
  `Task.shutdown/2` timeout (the standard Elixir `Task` idiom for a
  boundable blocking call), defaulting to #{60_000}ms
  (`default_timeout_ms/0`), overridable via `opts[:timeout_ms]` (clamped to
  at least 1ms; the wrapper's seconds argument to at least 0.001).

  Two timeout paths, both killing grandchildren:

    * coreutils `timeout`/`gtimeout` on PATH: it kills the process group
      (`-k 1`). Exit 124/137 is reported as `:sh_timeout` only when the wall
      clock also reached the deadline; a command's own early exit 124/137 stays
      `{:sh_exit, code, out}`. Residual ambiguity: a command that exits 124/137
      by itself at/after the deadline is read as a timeout.
    * no wrapper (or `timeout_wrapper: :none`): the command runs via
      `perl -e 'setpgrp(0,0); exec @ARGV' sh -c <cmd>` in an Erlang port; at
      the deadline `kill -s KILL -- -<os_pid>` kills the whole group (exit
      status checked; on failure a single-pid KILL is attempted). A command's
      own exit 124 is always `:sh_exit` here. Without perl too, a plain
      `sh -c` under a Task deadline is used and grandchildren may orphan.

  With a `timeout` wrapper and perl both present, the wrapper itself also runs
  in its own process group, so the grace-period backstop kills the group too.

  Caveats: a child that calls `setsid`/`setpgrp` itself escapes the group kill
  and may orphan; if the port is already closed when its pid is queried
  (`Port.info/2` returns nil) no kill is attempted, since the child has exited
  and its buffered output/exit status are drained normally. Without perl, the
  wrapped and plain paths cannot kill grandchildren on a backstop/deadline.
  """

  @default_timeout_ms 60_000
  @timeout_grace_ms 5_000

  @typedoc """
  `{:ok, combined_output}` on a real zero exit; `{:error, {:sh_exit, code,
  combined_output}}` on a real nonzero exit; `{:error, :sh_timeout}` when
  the command did not finish within `opts[:timeout_ms]` (its whole process
  group is killed, not left running; see the moduledoc). `run/3` also takes
  `timeout_wrapper: :none` to force the perl process-group path.
  """
  @type result ::
          {:ok, String.t()}
          | {:error, {:sh_exit, integer() | :crashed, String.t()}}
          | {:error, :sh_timeout}

  @doc "The default timeout (ms) `run/3` uses when `opts[:timeout_ms]` is not given."
  @spec default_timeout_ms() :: pos_integer()
  def default_timeout_ms, do: @default_timeout_ms

  @doc """
  Runs `cmd` for real via `sh -c`, `cd:`'d into `project_dir`, with a real
  timeout (`opts[:timeout_ms]`, default `#{@default_timeout_ms}`ms).

  ## Examples

      iex> {:ok, output} = GgenIgniter.ShellHook.run("echo hi", File.cwd!())
      iex> String.trim(output)
      "hi"

      iex> {:error, {:sh_exit, 1, _output}} = GgenIgniter.ShellHook.run("exit 1", File.cwd!())

      iex> GgenIgniter.ShellHook.run("sleep 5", File.cwd!(), timeout_ms: 50)
      {:error, :sh_timeout}

  """
  @spec run(String.t(), String.t(), keyword()) :: result()
  def run(cmd, project_dir, opts \\ []) when is_binary(cmd) and is_binary(project_dir) do
    timeout_ms = max(Keyword.get(opts, :timeout_ms, @default_timeout_ms), 1)

    exe =
      case Keyword.get(opts, :timeout_wrapper, :auto) do
        :none -> nil
        _auto -> timeout_executable()
      end

    case exe do
      nil -> run_group(cmd, project_dir, timeout_ms)
      exe -> run_wrapped(exe, cmd, project_dir, timeout_ms)
    end
  end

  # Coreutils `timeout` owns the deadline and kills the child's process group
  # (exit 124, or 137 when `-k` escalates to KILL); the Task deadline only
  # backstops it after a grace period. A 124/137 exit counts as a timeout only
  # when the wall clock also reached the deadline, so a command that exits 124
  # on its own early stays a `:sh_exit`.
  defp run_wrapped(exe, cmd, project_dir, timeout_ms) do
    secs = :erlang.float_to_binary(max(timeout_ms / 1000, 0.001), decimals: 3)
    started = System.monotonic_time(:millisecond)

    case System.find_executable("perl") do
      nil -> run_wrapped_task(exe, cmd, secs, project_dir, timeout_ms, started)
      perl -> run_wrapped_group(perl, exe, cmd, secs, project_dir, timeout_ms, started)
    end
  end

  # The wrapper itself runs in its own process group, so if the wrapper hangs
  # past the grace deadline the backstop kills the whole group (wrapper and
  # grandchildren), not just the Erlang port.
  defp run_wrapped_group(perl, exe, cmd, secs, project_dir, timeout_ms, started) do
    {port, os_pid} =
      open_group(
        perl,
        ["-e", "setpgrp(0,0); exec @ARGV", exe, "-k", "1", secs, "sh", "-c", cmd],
        project_dir
      )

    deadline = System.monotonic_time(:millisecond) + timeout_ms + @timeout_grace_ms

    case collect(port, os_pid, deadline, []) do
      {:error, {:sh_exit, code, output}} when code in [124, 137] ->
        if System.monotonic_time(:millisecond) - started >= timeout_ms,
          do: {:error, :sh_timeout},
          else: {:error, {:sh_exit, code, output}}

      other ->
        other
    end
  end

  defp run_wrapped_task(exe, cmd, secs, project_dir, timeout_ms, started) do
    task =
      Task.async(fn ->
        System.cmd(exe, ["-k", "1", secs, "sh", "-c", cmd],
          cd: project_dir,
          stderr_to_stdout: true
        )
      end)

    case Task.yield(task, timeout_ms + @timeout_grace_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, {output, code}} when code in [124, 137] ->
        if System.monotonic_time(:millisecond) - started >= timeout_ms,
          do: {:error, :sh_timeout},
          else: {:error, {:sh_exit, code, output}}

      {:ok, {output, 0}} ->
        {:ok, output}

      {:ok, {output, code}} ->
        {:error, {:sh_exit, code, output}}

      {:exit, reason} ->
        {:error, {:sh_exit, :crashed, inspect(reason)}}

      nil ->
        {:error, :sh_timeout}
    end
  end

  # No timeout binary: run under its own process group via perl (`setpgrp`
  # then `exec`, so the OS pid of the port equals the group id) and on the
  # deadline kill the whole group, grandchildren included. Without perl, falls
  # back to a plain `sh -c` under a Task deadline (grandchildren may orphan).
  defp run_group(cmd, project_dir, timeout_ms) do
    case System.find_executable("perl") do
      nil -> run_plain(cmd, project_dir, timeout_ms)
      perl -> run_perl(perl, cmd, project_dir, timeout_ms)
    end
  end

  defp run_perl(perl, cmd, project_dir, timeout_ms) do
    {port, os_pid} =
      open_group(perl, ["-e", "setpgrp(0,0); exec @ARGV", "sh", "-c", cmd], project_dir)

    deadline = System.monotonic_time(:millisecond) + timeout_ms
    collect(port, os_pid, deadline, [])
  end

  # `Port.info(port, :os_pid)` is nil when the port already closed (the child
  # exited before we asked); the exit_status/data messages are still in the
  # mailbox, so `collect/4` drains them, and `os_pid == nil` means there is no
  # group left to kill.
  defp open_group(exe, args, project_dir) do
    port =
      Port.open({:spawn_executable, exe}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        :hide,
        {:cd, project_dir},
        {:args, args}
      ])

    os_pid =
      case Port.info(port, :os_pid) do
        {:os_pid, pid} -> pid
        nil -> nil
      end

    {port, os_pid}
  end

  defp kill_group(_port, nil), do: :ok

  defp kill_group(port, os_pid) do
    # A closed port means the os_pid may already be recycled: skip both kills.
    if Port.info(port) == nil do
      :ok
    else
      case safe_kill(["-s", "KILL", "--", "-#{os_pid}"]) do
        :ok ->
          :ok

        :failed ->
          # Group already gone or not a group leader: single-pid kill, but only
          # while the pid is still this port's own (else the pid may be recycled).
          if Port.info(port, :os_pid) == {:os_pid, os_pid} do
            safe_kill(["-s", "KILL", "#{os_pid}"])
          end

          :ok
      end
    end
  end

  # `System.cmd/3` raises ErlangError when `kill` cannot be spawned; the
  # caller's Port.close/flush must still run.
  defp safe_kill(args) do
    case System.cmd("kill", args, stderr_to_stdout: true) do
      {_, 0} -> :ok
      {_, _} -> :failed
    end
  rescue
    ErlangError -> :failed
  end

  defp collect(port, os_pid, deadline, acc) do
    remaining = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {^port, {:data, data}} ->
        collect(port, os_pid, deadline, [acc | data])

      {^port, {:exit_status, 0}} ->
        {:ok, IO.iodata_to_binary(acc)}

      {^port, {:exit_status, code}} ->
        {:error, {:sh_exit, code, IO.iodata_to_binary(acc)}}
    after
      remaining ->
        kill_group(port, os_pid)

        try do
          Port.close(port)
        rescue
          ArgumentError -> :ok
        end

        flush(port)
        {:error, :sh_timeout}
    end
  end

  defp flush(port) do
    receive do
      {^port, _} -> flush(port)
    after
      0 -> :ok
    end
  end

  defp run_plain(cmd, project_dir, timeout_ms) do
    task =
      Task.async(fn -> System.cmd("sh", ["-c", cmd], cd: project_dir, stderr_to_stdout: true) end)

    case Task.yield(task, timeout_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, {output, 0}} -> {:ok, output}
      {:ok, {output, code}} -> {:error, {:sh_exit, code, output}}
      {:exit, reason} -> {:error, {:sh_exit, :crashed, inspect(reason)}}
      nil -> {:error, :sh_timeout}
    end
  end

  @doc false
  # Absolute path of a coreutils-compatible `timeout` (`gtimeout` on macOS
  # with Homebrew coreutils), or `nil` when neither is installed.
  @spec timeout_executable() :: String.t() | nil
  def timeout_executable do
    System.find_executable("timeout") || System.find_executable("gtimeout")
  end
end
