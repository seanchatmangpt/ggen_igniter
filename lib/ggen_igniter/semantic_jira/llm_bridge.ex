defmodule GgenIgniter.SemanticJira.LlmBridge do
  @moduledoc """
  Probe-first integration bridge connecting Semantic Jira (`GgenIgniter.SemanticJira`)
  with `~/ash_a2a` (`AshA2A.Semantic.LlmBoundary`, `AshA2A.Execution.PPlan`) and
  `~/ash_pplan` (`AshPPlan.Standing.SjBridge`) for LLM-assisted work orders.

  ## Design invariants

    * **Zero compile-time coupling:** `ggen_igniter` stays Ash-free in production;
      `ash_a2a` and `ash_pplan` modules are probed via `Code.ensure_loaded?/1` and
      invoked via `apply/3`. Missing collaborators fail closed with typed
      `{:error, %{standing: "REFUSED", broken_term: ..., hop: ..., reason: {:unsupported, ...}}}`.
    * **RFC S40 (`LLMOutput => Candidate`, never `Standing`):** Raw LLM output
      MUST enter through `admit_llm_candidate/3`, which routes through
      `AshA2A.Semantic.LlmBoundary.candidate/3` and `fence/1`. Any payload claiming
      standing, authority, canonical identity, or execution is structurally refused
      (`broken_term: "mu_on_O"`).
    * **Durable `ash_pplan` dispatch:** Admitted work orders dispatch through
      `AshA2A.Execution.PPlan.run/3` keyed by the work-order identity.
    * **Non-lifting standing bridge:** Standing strings map through
      `AshPPlan.Standing.SjBridge.map/2` or `map/3` without ever lifting a ladder rung.
  """

  @llm_boundary AshA2A.Semantic.LlmBoundary
  @unknown_mod AshA2A.Semantic.Unknown
  @pplan_exec AshA2A.Execution.PPlan
  @sj_bridge AshPPlan.Standing.SjBridge

  @type refusal :: %{
          standing: String.t(),
          broken_term: String.t(),
          hop: String.t(),
          reason: term()
        }

  @doc """
  Reports live availability of the three cross-repo collaborators.
  """
  @spec available?() :: %{
          ash_a2a_llm_boundary: boolean(),
          ash_a2a_pplan: boolean(),
          ash_pplan_sj_bridge: boolean(),
          zcode_cli: boolean()
        }
  def available? do
    %{
      ash_a2a_llm_boundary:
        Code.ensure_loaded?(@llm_boundary) and Code.ensure_loaded?(@unknown_mod),
      ash_a2a_pplan: Code.ensure_loaded?(@pplan_exec) and apply(@pplan_exec, :available?, []),
      ash_pplan_sj_bridge: Code.ensure_loaded?(@sj_bridge),
      zcode_cli: zcode_executable() != nil
    }
  end

  @doc """
  Resolves the `zcode` executable (`System.find_executable("zcode")` or
  `~/zcode-cli/bin/zcode.js`). Returns `nil` if unavailable.
  """
  @spec zcode_executable() :: String.t() | nil
  def zcode_executable do
    System.find_executable("zcode") ||
      (
        fallback = Path.expand("~/zcode-cli/bin/zcode.js")
        if File.exists?(fallback), do: fallback, else: nil
      )
  end

  @doc """
  Invokes `~/zcode-cli` (`zcode --prompt <prompt> --json --no-color`) as the
  MCP/A2A LLM actuation subprocess, returning the decoded JSON map.

  Raw output from `zcode` is strictly `O` (never `O*` or standing) and MUST
  pass through `admit_llm_candidate/3` before any downstream actuation.

  Options:
    * `:cwd` — working directory for `zcode` (default `File.cwd!()`)
    * `:mode` — permission mode (`"build"`, `"edit"`, or `"yolo"`, default `"build"`)
    * `:resume` — optional `sess_...` session id to resume
    * `:disallowed_tools` — optional list of tool names to disallow
    * `:zcode_bin` — explicit binary path override
    * `:cmd_runner` — `(bin, argv, opts) -> {stdout, exit_code}` override for tests
  """
  @spec actuate_zcode(String.t(), keyword()) :: {:ok, map()} | {:error, refusal()}
  def actuate_zcode(prompt, opts \\ []) when is_binary(prompt) and is_list(opts) do
    bin = Keyword.get(opts, :zcode_bin) || zcode_executable()

    if is_binary(bin) do
      cwd = Keyword.get_lazy(opts, :cwd, &File.cwd!/0)
      mode = Keyword.get(opts, :mode, "build")
      runner = Keyword.get(opts, :cmd_runner, &System.cmd/3)

      argv =
        ["--prompt", prompt, "--json", "--no-color", "--cwd", cwd, "--mode", mode]
        |> maybe_flag("--resume", Keyword.get(opts, :resume))
        |> maybe_disallowed_tools(Keyword.get(opts, :disallowed_tools))

      case runner.(bin, argv, stderr_to_stdout: false) do
        {stdout, 0} when is_binary(stdout) ->
          case decode_zcode_json(stdout) do
            {:ok, map} when is_map(map) ->
              {:ok, map}

            {:error, reason} ->
              {:error, refuse("mu_on_O", "zcode_actuation", {:invalid_json, reason})}
          end

        {stdout, code} ->
          {:error, refuse("mu_on_O", "zcode_actuation", {:exit_status, code, stdout})}
      end
    else
      {:error, refuse("R_missing_authority", "zcode_actuation", {:unsupported, :zcode_cli})}
    end
  end

  @doc """
  Appends a local `~/ash_pplan` compiled `ebin` directory to the BEAM code path
  when `AshPPlan.Standing.SjBridge` is not already loaded. Returns `:ok` if
  `AshPPlan.Standing.SjBridge` is loadable, or `{:error, :ash_pplan_not_found}`.
  """
  @spec ensure_pplan_loaded(String.t()) :: :ok | {:error, :ash_pplan_not_found}
  def ensure_pplan_loaded(pplan_root \\ "~/ash_pplan") do
    if Code.ensure_loaded?(@sj_bridge) do
      :ok
    else
      root = Path.expand(pplan_root)

      candidates = [
        Path.join([root, "_build", "dev", "lib", "ash_pplan", "ebin"]),
        Path.join([root, "_build", "test", "lib", "ash_pplan", "ebin"])
      ]

      case Enum.find(candidates, &File.dir?/1) do
        nil ->
          {:error, :ash_pplan_not_found}

        ebin ->
          Code.append_path(ebin)
          if Code.ensure_loaded?(@sj_bridge), do: :ok, else: {:error, :ash_pplan_not_found}
      end
    end
  end

  @doc """
  Full 4-hop Semantic Jira LLM execution via `~/zcode-cli`:
    1. `actuate_zcode/2` (`zcode --prompt ... --json`)
    2. `admit_llm_candidate/3` (`AshA2A.Semantic.LlmBoundary`)
    3. `dispatch_pplan/4` (`AshA2A.Execution.PPlan` -> `ash_pplan`)
    4. `bridge_standing/2` (`AshPPlan.Standing.SjBridge`)
  """
  @spec run_zcode_work_order(String.t(), String.t(), term(), keyword()) ::
          {:ok,
           %{zcode_output: map(), candidate: term(), dispatch: map(), standing_bridge: map()}}
          | {:error, refusal()}
  def run_zcode_work_order(work_order_id, prompt, message, opts \\ [])
      when is_binary(work_order_id) and is_binary(prompt) and is_list(opts) do
    with {:ok, zcode_output} <- actuate_zcode(prompt, opts),
         payload = extract_zcode_payload(zcode_output),
         {:ok, result} <- run_llm_work_order(work_order_id, payload, message, opts) do
      {:ok, Map.put(result, :zcode_output, zcode_output)}
    end
  end

  @doc """
  Unwraps a `zcode --json` envelope (`%{"response" => json_string, "sessionId" => ...}`)
  into a candidate map so `AshA2A.Semantic.LlmBoundary` scans the LLM's actual
  structured response keys (not just the outer CLI envelope).
  """
  @spec extract_zcode_payload(map()) :: map()
  def extract_zcode_payload(%{"response" => resp} = envelope) when is_binary(resp) do
    meta =
      envelope
      |> Map.take(["sessionId", "traceId", "turnId"])
      |> Map.new(fn {k, v} -> {"zcode_" <> k, v} end)

    case Jason.decode(String.trim(resp)) do
      {:ok, %{} = inner} -> Map.merge(meta, inner)
      _ -> Map.put(meta, "response", resp)
    end
  end

  def extract_zcode_payload(other) when is_map(other), do: other

  defp maybe_flag(argv, _flag, nil), do: argv
  defp maybe_flag(argv, flag, value), do: argv ++ [flag, to_string(value)]

  defp maybe_disallowed_tools(argv, nil), do: argv
  defp maybe_disallowed_tools(argv, []), do: argv

  defp maybe_disallowed_tools(argv, tools) when is_list(tools) do
    argv ++ ["--disallowed-tools", Enum.join(tools, ",")]
  end

  defp decode_zcode_json(stdout) do
    trimmed = String.trim(stdout)

    case Jason.decode(trimmed) do
      {:ok, %{} = map} ->
        {:ok, map}

      _ ->
        trimmed
        |> String.split("\n", trim: true)
        |> Enum.reverse()
        |> Enum.find_value({:error, :no_json_object}, fn line ->
          case Jason.decode(line) do
            {:ok, %{} = map} -> {:ok, map}
            _ -> nil
          end
        end)
    end
  end

  @doc """
  Routes raw LLM output through `AshA2A.Semantic.LlmBoundary.candidate/3` and
  `fence/1`, guaranteeing `standing: :candidate, authority: :none`.

  Options:
    * `:resolver` — resolver kind atom (default `:llm`)
    * `:class` — `AshA2A.Semantic.Unknown` class atom (default `:semantic_jira_work_order`)
    * `:llm_boundary` — override module (for deterministic tests)
    * `:unknown_mod` — override `Unknown` struct module (for deterministic tests)
  """
  @spec admit_llm_candidate(String.t(), map(), keyword()) ::
          {:ok, term()} | {:error, refusal()}
  def admit_llm_candidate(work_order_id, raw_payload, opts \\ [])
      when is_binary(work_order_id) and is_list(opts) do
    boundary = Keyword.get(opts, :llm_boundary, @llm_boundary)
    unknown_mod = Keyword.get(opts, :unknown_mod, @unknown_mod)
    resolver = Keyword.get(opts, :resolver, :llm)
    class = Keyword.get(opts, :class, :semantic_jira_work_order)

    if Code.ensure_loaded?(boundary) and Code.ensure_loaded?(unknown_mod) do
      unknown = struct(unknown_mod, class: class, subject: work_order_id)

      with {:ok, resolution} <- apply(boundary, :candidate, [unknown, resolver, raw_payload]),
           :ok <- apply(boundary, :fence, [resolution]) do
        {:ok, resolution}
      else
        {:error, reason} ->
          {:error, refuse("mu_on_O", "llm_boundary", reason)}
      end
    else
      {:error, refuse("R_missing_authority", "llm_boundary", {:unsupported, :ash_a2a})}
    end
  end

  @doc """
  Dispatches or resumes a durable `ash_pplan` run keyed by `work_order_id`
  via `AshA2A.Execution.PPlan.run/3`.

  Options:
    * `:pplan_exec` — override execution adapter module (default `AshA2A.Execution.PPlan`)
  """
  @spec dispatch_pplan(String.t(), term(), keyword(), keyword()) ::
          {:ok, map()} | {:error, refusal()}
  def dispatch_pplan(work_order_id, message, execution_config, opts \\ [])
      when is_binary(work_order_id) and is_list(execution_config) and is_list(opts) do
    exec_mod = Keyword.get(opts, :pplan_exec, @pplan_exec)

    if Code.ensure_loaded?(exec_mod) and apply(exec_mod, :available?, []) do
      case apply(exec_mod, :run, [work_order_id, message, execution_config]) do
        {:ok, result} ->
          {:ok, result}

        {:error, reason} ->
          {:error, refuse("R_missing_consequence", "pplan_dispatch", reason)}
      end
    else
      {:error, refuse("R_missing_authority", "pplan_dispatch", {:unsupported, :ash_pplan})}
    end
  end

  @doc """
  Maps a Semantic Jira standing string through `AshPPlan.Standing.SjBridge.map/2`
  (value-family, standing-free) or `map/3` (when `:run` evidence is provided).
  """
  @spec bridge_standing(String.t(), keyword()) :: {:ok, map()} | {:error, refusal()}
  def bridge_standing(sj_status, opts \\ []) when is_binary(sj_status) and is_list(opts) do
    bridge_mod = Keyword.get(opts, :sj_bridge, @sj_bridge)
    run = Keyword.get(opts, :run)
    bridge_opts = Keyword.get(opts, :bridge_opts, [])

    if Code.ensure_loaded?(bridge_mod) do
      result =
        if is_map(run) do
          apply(bridge_mod, :map, [sj_status, run, bridge_opts])
        else
          apply(bridge_mod, :map, [sj_status, bridge_opts])
        end

      case result do
        {:ok, mapped} -> {:ok, mapped}
        {:error, reason} -> {:error, refuse("R_missing_standing", "standing_bridge", reason)}
      end
    else
      {:error, refuse("R_missing_standing", "standing_bridge", {:unsupported, :ash_pplan})}
    end
  end

  @doc """
  End-to-end LLM Semantic Jira hop:
    1. `admit_llm_candidate/3` (`AshA2A.Semantic.LlmBoundary`)
    2. `dispatch_pplan/4` (`AshA2A.Execution.PPlan` -> `ash_pplan`)
    3. `bridge_standing/2` (`AshPPlan.Standing.SjBridge`)

  Fails closed at the first refused hop.
  """
  @spec run_llm_work_order(String.t(), map(), term(), keyword()) ::
          {:ok, %{candidate: term(), dispatch: map(), standing_bridge: map()}}
          | {:error, refusal()}
  def run_llm_work_order(work_order_id, raw_llm_payload, message, opts \\ [])
      when is_binary(work_order_id) and is_list(opts) do
    execution_config = Keyword.get(opts, :execution_config, [])
    sj_status = Keyword.get(opts, :sj_status, "PARTIAL_ALIVE")

    with {:ok, candidate} <- admit_llm_candidate(work_order_id, raw_llm_payload, opts),
         {:ok, dispatch} <- dispatch_pplan(work_order_id, message, execution_config, opts),
         {:ok, standing_bridge} <- bridge_standing(sj_status, opts) do
      {:ok,
       %{
         candidate: candidate,
         dispatch: dispatch,
         standing_bridge: standing_bridge
       }}
    end
  end

  defp refuse(broken_term, hop, reason) do
    %{
      standing: "REFUSED",
      broken_term: broken_term,
      hop: hop,
      reason: reason
    }
  end
end
