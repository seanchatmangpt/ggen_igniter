defmodule Mix.Tasks.GgenIgniter.Underwrite do
  @shortdoc "Verify a PCCf witness file via GgenIgniter.UnderwriterCourt"

  @moduledoc """
  Verifies a 736-byte PCCf witness envelope file using
  `GgenIgniter.UnderwriterCourt.verify_file/1`, prints the binary verdict
  (`"ALIVE"` or `"REFUSED"`), and returns it.

      mix ggen_igniter.underwrite <witness_path>
  """

  use Mix.Task

  @impl Mix.Task
  @spec run([String.t()]) :: String.t()
  def run([witness_path]) when is_binary(witness_path) and byte_size(witness_path) > 0 do
    verdict = GgenIgniter.UnderwriterCourt.verify_file(witness_path)
    Mix.shell().info(verdict)
    verdict
  end

  def run(_args) do
    Mix.shell().info("REFUSED")
    "REFUSED"
  end
end
