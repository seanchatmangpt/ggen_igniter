defmodule GgenIgniter.LandingPipeline.Stage.ConvergenceCap do
  @moduledoc """
  Stage 6 (`:convergence_cap`) — bounded review-convergence gate. A real
  `mix ggen_igniter.review.convergence --sha <worktree_sha> --diff <tmp> --json`
  subprocess over the `git diff --unified=3 <base_sha>` patch and
  `GgenIgniter.Convergence.run/2`'s round state machine (terminal states are
  final — no round 4 ever). Exit-code mapping per that task's contract: 0 (passed) → `:pass`; 1 (escalated — review findings did
  not converge within the cap) → `:block`; 2 (bad invocation) → `:refused`.
  The `:pass` embeds the real captured task output — a vacuous pass blocks
  by design.
  """

  @behaviour GgenIgniter.LandingPipeline.Stage

  alias GgenIgniter.LandingPipeline.Stage

  @impl true
  def name, do: :convergence_cap

  @impl true
  def order, do: 6

  @impl true
  @spec run(Stage.t()) ::
          {:pass, map()} | {:block, term(), map()} | {:refused, term()}
  def run(%Stage{} = ctx) do
    case System.cmd("git", ["diff", "--unified=3", ctx.base_sha], stderr_to_stdout: true) do
      {diff_text, 0} ->
        run_with_diff(ctx, diff_text)

      {out, _code} ->
        {:refused, {:convergence_diff_unavailable, String.trim(out)}}
    end
  end

  defp run_with_diff(ctx, diff_text) do
    diff_path =
      Path.join(System.tmp_dir!(), "convergence-diff-#{System.unique_integer([:positive])}.patch")

    File.write!(diff_path, diff_text)

    capture =
      try do
        Stage.capture("mix", [
          "ggen_igniter.review.convergence",
          "--sha",
          ctx.worktree_sha,
          "--diff",
          diff_path,
          "--max-rounds",
          "1",
          "--json"
        ])
      after
        File.rm(diff_path)
      end

    case capture["exit"] do
      0 ->
        {:pass, %{"output" => %{"commands" => [capture]}}}

      1 ->
        {:block, {:review_escalated, capture["exit"]}, %{"output" => %{"commands" => [capture]}}}

      2 ->
        {:refused, {:convergence_invocation_failed, capture["stdout_tail"]}}

      other ->
        {:refused, {:convergence_unexpected_exit, other, capture["stdout_tail"]}}
    end
  end
end
