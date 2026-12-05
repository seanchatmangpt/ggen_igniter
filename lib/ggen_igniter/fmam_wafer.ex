defmodule GgenIgniter.FmamWafer do
  @moduledoc """
  Hardened sans-I/O Elixir/Wasmex motherboard for the single unified 5-pin `fmam.wasm` wafer
  (`FMAM-SPEC-26.11.26`: `fmam_alloc(len, align)`, `fmam_free(ptr, len, align)`,
  `fmam_call(op, ptr, len)`, `fmam_verify(witness_ptr, len, trust_root_ptr)`,
  `fmam_tick(session_id, op, ptr, len, now_ns)`).

  ## Containment (non-optional, no bypass flag)

  - Empty deny-by-default `WasiOptions` (zero preopened dirs, zero env vars, zero sockets)
  - `StoreLimits`: linear memory 256 MiB, 8 tables, 100_000 table elements, 4 instances
  - Instruction fuel metering: `5_000_000` for `verify`, `500_000_000` for `call`/`tick`
  - Deadline: a bounded `Task` timeout around every operation (`100 ms` for `verify`,
    `5_000 ms` for `call`/`tick`); on expiry the task is killed and the `Store` discarded
  - Any trap, fuel exhaustion, deadline expiry or task exit discards the `Store` and the next
    operation re-instantiates a fresh `Store` from the cached compiled `Module`

  Per-call `:fuel` / `:timeout_ms` options can only tighten the limits (`min/2` against the
  constants); they can never raise them.

  ## Wafer admission (fail-closed, before any Wasmex call)

  After the resolution law below resolves the wafer path, no byte reaches Wasmex until the
  wafer is admitted: the file's SHA-256 (`:crypto.hash(:sha256, ...)`), lowercase hex, must
  exactly equal the entry for the wafer's file name in the published `SHA256SUMS` file.
  The sums file is read beside the wafer (same directory, named `SHA256SUMS`) or at the
  path given by the `FMAM_SHA256SUMS_PATH` environment variable when set. The fmam build
  publishes `dist/SHA256SUMS` only after its import-allowlist, closure and parity gates
  pass, so a digest match against that file is an admission by a wafer that passed every
  gate. There is no bypass flag and no fallback that instantiates an unverified wafer.

  Typed refusals from `start_link/1` (`{:error, reason}`, raised before the engine, store,
  module or instance exist):

  - `{:wafer_sums_missing, sums_path}` — no sums file at the resolved location
  - `{:wafer_sums_unreadable, sums_path, file_reason}` — sums file exists but cannot be read
  - `{:wafer_sums_malformed_line, line}` — a non-blank line is not `<64 hex chars><whitespace><path>`
  - `{:wafer_sums_entry_missing, file_name}` — no entry names the wafer's file name
  - `{:wafer_sums_ambiguous_entry, file_name, count}` — more than one entry names it
  - `{:wafer_digest_mismatch, wasm_path, pinned_hex, actual_hex}` — exact lowercase-hex compare failed

  ## Epoch interruption

  `epoch: :unsupported_by_wasmex`. The installed Wasmex exposes no epoch API
  (`Wasmex.EngineConfig` has no epoch option, there is no `set_epoch_deadline`). The wall-clock
  deadline is therefore enforced by fuel plus the bounded `Task` timeout described above, which
  kills the task and discards the `Store`. There is no `require_epoch` option.

  ## Process model

  `start_link/1` returns a host `GenServer` pid. It owns the Wasmex engine, the cached `Module`
  and the current Wasmex instance. Operations are serialized through it.
  """

  use GenServer

  import Bitwise

  @default_wasm_path "/Users/sac/fmam/dist/fmam.wasm"
  @sums_file_name "SHA256SUMS"
  @sums_path_env "FMAM_SHA256SUMS_PATH"
  @sums_line_regex ~r|^([0-9a-fA-F]{64})[ \t]+\*?(.+)$|
  @header_len 64
  @alloc_align 64
  @pccf_len 736
  @max_wafer_bytes 134_217_728
  @known_statuses [
    0x0000,
    0xE501,
    0xE502,
    0xE503,
    0xE504,
    0xE505,
    0xE506,
    0xE507,
    0xE508,
    0xE509,
    0xE50A
  ]

  @max_memory_bytes 256 * 1024 * 1024
  @startup_fuel 500_000_000
  @verify_fuel 5_000_000
  @call_fuel 500_000_000
  @verify_timeout_ms 100
  @call_timeout_ms 5_000

  @max_tables 8
  @max_table_elements 100_000
  @max_instances 4

  def pccf_len, do: @pccf_len
  def alloc_align, do: @alloc_align

  @doc """
  Reports the enforced containment profile. `epoch: :unsupported_by_wasmex` is a typed fact
  (see moduledoc); the deadline is enforced via fuel plus a bounded Task timeout that kills and
  discards the Store.
  """
  @spec containment() :: map()
  def containment do
    %{
      memory_bytes: @max_memory_bytes,
      tables: @max_tables,
      table_elements: @max_table_elements,
      instances: @max_instances,
      verify: %{fuel: @verify_fuel, deadline_ms: @verify_timeout_ms},
      call_tick: %{fuel: @call_fuel, deadline_ms: @call_timeout_ms},
      epoch: :unsupported_by_wasmex,
      deadline_enforcement: :fuel_and_bounded_task_timeout,
      admission: %{digest: :sha256, sums_file: @sums_file_name, sums_env: @sums_path_env}
    }
  end

  @doc """
  Starts the contained host for the wafer resolved in order: the `:wasm_path` opt, then
  the `FMAM_WASM_PATH` environment variable, then `/Users/sac/fmam/dist/fmam.wasm` (the
  same law as the Node, Bun, browser, Python, Go, CLI and MCP hosts). An explicit
  `FMAM_WASM_PATH` naming a missing or unreadable file is a hard failure in `init/1`
  (`{:error, reason}` from `start_link/1`) — never a fallback to the default path. After
  resolution the wafer is admitted only if its SHA-256 equals the `SHA256SUMS` entry for
  its file name (see the *Wafer admission* section); otherwise `start_link/1` returns the
  typed refusal tuple and no Wasmex resource is ever created.
  """
  @spec start_link(keyword()) :: {:ok, pid()} | {:error, term()}
  def start_link(opts \\ []) do
    wasm_path = resolve_wasm_path(opts)
    GenServer.start_link(__MODULE__, wasm_path)
  end

  # Resolution law (parity with every other FMAM host): explicit `:wasm_path` opt, then
  # the `FMAM_WASM_PATH` environment variable, then the built default. A missing or
  # unreadable explicit path fails hard in `init/1` through `File.read/1` — there is no
  # fallback to `@default_wasm_path`.
  defp resolve_wasm_path(opts) when is_list(opts) do
    opts[:wasm_path] || System.get_env("FMAM_WASM_PATH") || @default_wasm_path
  end

  # Wafer admission (fail-closed): the resolved wafer's SHA-256 must exactly equal the
  # entry for its file name in the published SHA256SUMS — beside the wafer, or the path
  # in FMAM_SHA256SUMS_PATH when set. Runs in `init/1` before the engine/store/module/
  # instance exist, so a refused wafer never reaches any Wasmex call.
  defp admit_wafer(wasm_path, bytes) do
    name = Path.basename(wasm_path)
    actual = Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
    sums_path = resolve_sums_path(wasm_path)

    with {:ok, text} <- read_sums(sums_path),
         {:ok, entries} <- parse_sums(text),
         {:ok, pinned} <- pin_entry(entries, name) do
      if pinned == actual do
        :ok
      else
        {:error, {:wafer_digest_mismatch, wasm_path, pinned, actual}}
      end
    end
  end

  defp resolve_sums_path(wasm_path) do
    System.get_env(@sums_path_env) || Path.join(Path.dirname(wasm_path), @sums_file_name)
  end

  defp read_sums(path) do
    case File.read(path) do
      {:ok, text} -> {:ok, text}
      {:error, :enoent} -> {:error, {:wafer_sums_missing, path}}
      {:error, reason} -> {:error, {:wafer_sums_unreadable, path, reason}}
    end
  end

  defp parse_sums(text) do
    text
    |> String.split("\n")
    |> Enum.reject(&(String.trim(&1) == ""))
    |> Enum.reduce_while({:ok, []}, fn line, {:ok, acc} ->
      case Regex.run(@sums_line_regex, String.trim_trailing(line, "\r")) do
        [_, hex, entry_path] ->
          {:cont,
           {:ok, [{String.downcase(hex), Path.basename(String.trim_trailing(entry_path))} | acc]}}

        nil ->
          {:halt, {:error, {:wafer_sums_malformed_line, line}}}
      end
    end)
  end

  defp pin_entry(entries, name) do
    case Enum.filter(entries, fn {_hex, entry_name} -> entry_name == name end) do
      [] -> {:error, {:wafer_sums_entry_missing, name}}
      [{hex, _name}] -> {:ok, hex}
      matches -> {:error, {:wafer_sums_ambiguous_entry, name, length(matches)}}
    end
  end

  @spec stop(pid()) :: :ok
  def stop(pid) when is_pid(pid) do
    if Process.alive?(pid) do
      GenServer.stop(pid, :normal)
    end

    :ok
  catch
    :exit, _ -> :ok
  end

  @doc """
  Calls `fmam_call(op_u16, in_ptr, in_len)` with fuel/deadline enforcement and post-trap
  Store disposal (the next call runs on a fresh Store).
  """
  @spec call(pid(), non_neg_integer(), binary(), keyword()) :: {:ok, map()} | {:error, term()}
  def call(pid, op, input \\ <<>>, opts \\ [])
      when is_pid(pid) and is_integer(op) and is_binary(input) and is_list(opts) do
    fuel = clamp(Keyword.get(opts, :fuel, @call_fuel), @call_fuel)
    timeout_ms = clamp(Keyword.get(opts, :timeout_ms, @call_timeout_ms), @call_timeout_ms)
    run(pid, {:call, op, input, fuel}, timeout_ms)
  end

  @doc """
  Calls zero-allocation `fmam_verify(witness_ptr, witness_len, trust_root_ptr)` -> u32 (`0` = ALIVE).
  """
  @spec verify(pid(), binary(), binary() | nil, keyword()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def verify(pid, witness, trust_root \\ nil, opts \\ [])
      when is_pid(pid) and is_binary(witness) and is_list(opts) do
    fuel = clamp(Keyword.get(opts, :fuel, @verify_fuel), @verify_fuel)
    timeout_ms = clamp(Keyword.get(opts, :timeout_ms, @verify_timeout_ms), @verify_timeout_ms)

    case trust_root do
      nil ->
        run(pid, {:verify, witness, nil, fuel}, timeout_ms)

      tr when is_binary(tr) and byte_size(tr) == 32 ->
        run(pid, {:verify, witness, tr, fuel}, timeout_ms)

      tr when is_binary(tr) ->
        {:error, {:invalid_trust_root_length, byte_size(tr)}}
    end
  end

  @doc """
  Calls `fmam_tick(session_id, op_u16, signal_ptr, signal_len, now_ns)` with containment guards.
  """
  @spec tick(pid(), non_neg_integer(), non_neg_integer(), binary(), non_neg_integer(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def tick(
        pid,
        session_id,
        op,
        signal \\ <<>>,
        now_ns \\ System.monotonic_time(:nanosecond),
        opts \\ []
      )
      when is_pid(pid) and is_integer(session_id) and is_integer(op) and is_binary(signal) and
             is_integer(now_ns) and is_list(opts) do
    fuel = clamp(Keyword.get(opts, :fuel, @call_fuel), @call_fuel)
    timeout_ms = clamp(Keyword.get(opts, :timeout_ms, @call_timeout_ms), @call_timeout_ms)
    run(pid, {:tick, session_id, op, signal, now_ns, fuel}, timeout_ms)
  end

  defp clamp(value, cap) when is_integer(value) and value >= 0, do: min(value, cap)

  defp run(pid, request, timeout_ms) do
    GenServer.call(pid, {:run, request, timeout_ms}, :infinity)
  end

  # --- host GenServer -------------------------------------------------------------------

  @impl GenServer
  def init(wasm_path) do
    Process.flag(:trap_exit, true)

    engine_cfg = %Wasmex.EngineConfig{consume_fuel: true, cranelift_opt_level: :speed}

    with {:ok, bytes} <- File.read(wasm_path),
         true <- byte_size(bytes) > 0 and byte_size(bytes) <= @max_wafer_bytes,
         :ok <- admit_wafer(wasm_path, bytes),
         {:ok, engine} <- Wasmex.Engine.new(engine_cfg),
         {:ok, store} <- new_store(engine),
         {:ok, module} <- Wasmex.Module.compile(store, bytes),
         {:ok, wasm} <- Wasmex.start_link(%{store: store, module: module}) do
      {:ok, %{engine: engine, module: module, wasm: wasm}}
    else
      false -> {:stop, {:invalid_wasm_size, wasm_path}}
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl GenServer
  def handle_call({:run, request, timeout_ms}, _from, state) do
    case ensure_instance(state) do
      {:ok, state} ->
        wasm = state.wasm
        task = Task.async(fn -> exec(request, wasm, timeout_ms) end)

        case Task.yield(task, timeout_ms) || Task.shutdown(task, :brutal_kill) do
          {:ok, {:error, {:trapped_and_disposed, _}} = trapped} ->
            {:reply, trapped, discard(state)}

          {:ok, result} ->
            {:reply, result, state}

          {:exit, reason} ->
            {:reply, {:error, {:trapped_and_disposed, {:task_exit, reason}}}, discard(state)}

          nil ->
            {:reply, {:error, {:trapped_and_disposed, :deadline_exceeded}}, discard(state)}
        end

      {:error, reason} ->
        {:reply, {:error, {:instantiate_failed, reason}}, state}
    end
  end

  @impl GenServer
  def handle_info({:EXIT, pid, _reason}, %{wasm: pid} = state),
    do: {:noreply, %{state | wasm: nil}}

  def handle_info(_msg, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, state), do: _ = discard(state)

  defp new_store(engine) do
    limits = %Wasmex.StoreLimits{
      memory_size: @max_memory_bytes,
      table_elements: @max_table_elements,
      instances: @max_instances,
      tables: @max_tables,
      memories: 2
    }

    with {:ok, store} <- Wasmex.Store.new_wasi(%Wasmex.Wasi.WasiOptions{}, limits, engine),
         :ok <- Wasmex.StoreOrCaller.set_fuel(store, @startup_fuel) do
      {:ok, store}
    end
  end

  defp ensure_instance(%{wasm: pid} = state) when is_pid(pid), do: {:ok, state}

  defp ensure_instance(%{engine: engine, module: module} = state) do
    with {:ok, store} <- new_store(engine),
         {:ok, wasm} <- Wasmex.start_link(%{store: store, module: module}) do
      {:ok, %{state | wasm: wasm}}
    end
  end

  defp discard(%{wasm: pid} = state) when is_pid(pid) do
    stop(pid)
    %{state | wasm: nil}
  end

  defp discard(state), do: state

  # --- operations (run inside the bounded Task) ---------------------------------------------

  defp exec(request, pid, timeout_ms) do
    do_exec(request, pid, timeout_ms)
  catch
    :exit, reason -> trapped(reason)
  end

  defp do_exec({:call, op, input, fuel}, pid, timeout_ms) do
    invoke_with_input(pid, input, fuel, timeout_ms, fn in_ptr, in_len ->
      Wasmex.call_function(pid, "fmam_call", [band(op, 0xFFFF), in_ptr, in_len], timeout_ms)
    end)
  end

  defp do_exec({:tick, session_id, op, signal, now_ns, fuel}, pid, timeout_ms) do
    invoke_with_input(pid, signal, fuel, timeout_ms, fn in_ptr, in_len ->
      Wasmex.call_function(
        pid,
        "fmam_tick",
        [band(session_id, 0xFFFF_FFFF), band(op, 0xFFFF), in_ptr, in_len, now_ns],
        timeout_ms
      )
    end)
  end

  defp do_exec({:verify, witness, trust_root, fuel}, pid, timeout_ms) do
    in_len = byte_size(witness)

    with {:ok, store} <- Wasmex.store(pid),
         {:ok, memory} <- Wasmex.memory(pid),
         :ok <- Wasmex.StoreOrCaller.set_fuel(store, fuel),
         {:ok, in_ptr} <- alloc_and_write(pid, store, memory, witness, in_len, timeout_ms),
         {:ok, tr_ptr} <- alloc_trust_root(pid, store, memory, trust_root, timeout_ms) do
      case Wasmex.call_function(pid, "fmam_verify", [in_ptr, in_len, tr_ptr], timeout_ms) do
        {:ok, [code]} ->
          free_quiet(pid, tr_ptr, if(tr_ptr != 0, do: 32, else: 0), timeout_ms)
          free_quiet(pid, in_ptr, in_len, timeout_ms)
          {:ok, band(code, 0xFFFF_FFFF)}

        {:error, reason} ->
          trapped(reason)
      end
    else
      {:error, reason} -> trapped(reason)
    end
  end

  defp invoke_with_input(pid, input, fuel, timeout_ms, fun) do
    in_len = byte_size(input)

    if in_len > @max_wafer_bytes do
      {:error, {:input_too_large, in_len, @max_wafer_bytes}}
    else
      with {:ok, store} <- Wasmex.store(pid),
           {:ok, memory} <- Wasmex.memory(pid),
           :ok <- Wasmex.StoreOrCaller.set_fuel(store, fuel),
           {:ok, in_ptr} <- alloc_and_write(pid, store, memory, input, in_len, timeout_ms) do
        case fun.(in_ptr, in_len) do
          {:ok, [packed]} ->
            u64 = band(packed, 0xFFFF_FFFF_FFFF_FFFF)
            out_ptr = bsr(u64, 32)
            out_len = band(u64, 0xFFFF_FFFF)
            mem_size = Wasmex.Memory.size(store, memory)

            if out_len > @max_wafer_bytes + @header_len or out_ptr + out_len > mem_size do
              free_quiet(pid, in_ptr, in_len, timeout_ms)
              trapped({:refused_output_bounds, out_ptr, out_len, mem_size})
            else
              raw = Wasmex.Memory.read_binary(store, memory, out_ptr, out_len)
              free_quiet(pid, out_ptr, out_len, timeout_ms)
              free_quiet(pid, in_ptr, in_len, timeout_ms)
              decode_envelope(raw)
            end

          {:error, reason} ->
            trapped(reason)
        end
      else
        {:error, reason} -> trapped(reason)
      end
    end
  end

  defp trapped(reason), do: {:error, {:trapped_and_disposed, reason}}

  defp free_quiet(_pid, ptr, len, _timeout_ms) when ptr == 0 or len == 0, do: :ok

  defp free_quiet(pid, ptr, len, timeout_ms) do
    _ = Wasmex.call_function(pid, "fmam_free", [ptr, len, @alloc_align], timeout_ms)
    :ok
  catch
    :exit, _ -> :ok
  end

  defp alloc_trust_root(_pid, _store, _memory, nil, _timeout_ms), do: {:ok, 0}

  defp alloc_trust_root(pid, store, memory, tr, timeout_ms)
       when is_binary(tr) and byte_size(tr) == 32 do
    alloc_and_write(pid, store, memory, tr, 32, timeout_ms)
  end

  defp alloc_and_write(_pid, _store, _memory, <<>>, 0, _timeout_ms), do: {:ok, 0}

  defp alloc_and_write(pid, store, memory, input, len, timeout_ms) do
    with {:ok, [ptr]} <- Wasmex.call_function(pid, "fmam_alloc", [len, @alloc_align], timeout_ms) do
      if ptr == 0 do
        {:error, :alloc_failed}
      else
        case Wasmex.Memory.write_binary(store, memory, ptr, input) do
          :ok ->
            {:ok, ptr}

          {:error, _} = err ->
            free_quiet(pid, ptr, len, timeout_ms)
            err
        end
      end
    end
  end

  @doc """
  Decodes the mandatory 64-byte `FMAM` output header plus payload and preserves `raw`.
  """
  @spec decode_envelope(binary()) :: {:ok, map()} | {:error, term()}
  def decode_envelope(
        <<"FMAM", status::little-unsigned-16, op::little-unsigned-16,
          payload_len::little-unsigned-32, flags::little-unsigned-32,
          receipt_blake3::binary-size(32), lease_epoch_lo::little-unsigned-64,
          nullifier_lo::little-unsigned-64, rest::binary>> = raw
      )
      when status in @known_statuses and payload_len <= @max_wafer_bytes and
             byte_size(rest) >= payload_len do
    <<payload::binary-size(^payload_len), _::binary>> = rest

    {:ok,
     %{
       status: status,
       op: op,
       payload_len: payload_len,
       flags: flags,
       receipt_blake3: receipt_blake3,
       lease_epoch_lo: lease_epoch_lo,
       nullifier_lo: nullifier_lo,
       payload: payload,
       raw: raw
     }}
  end

  def decode_envelope(raw) when byte_size(raw) < @header_len do
    {:error, {:invalid_envelope_length, byte_size(raw)}}
  end

  def decode_envelope(_raw) do
    {:error, :invalid_envelope_magic_or_truncation}
  end
end
