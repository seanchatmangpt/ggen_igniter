defmodule GgenIgniter.UnderwriterCourt do
  @moduledoc """
  Real WASM-backed PCCf underwriter court.

  Executes the canonical `pccf_verifier_wasm.wasm` module bundled in
  `:code.priv_dir(:ggen_igniter)` via `Wasmex` against a 736-byte PCCf witness
  envelope. Returns the binary `"ALIVE"` when the WASM verifier admits the
  envelope (exact 736 bytes, valid `PCCF0001` magic header, and valid BLAKE3
  digest over the payload) and `"REFUSED"` when the WASM verifier refuses it
  (wrong length, all-zero frame, 1-bit-flipped/tampered frame, or missing/unusable
  WASM artifact).
  """

  @verify_export "verifyPccfEnvelope_dea7199ff5f1c40b"
  @pccf_len_export "pccfLen_dea7199ff5f1c40b"
  @seal_export "sealPccfEnvelope_dea7199ff5f1c40b"

  @doc "Canonical path to the compiled `pccf_verifier_wasm.wasm` artifact in `priv/`."
  @spec wasm_path() :: String.t()
  def wasm_path do
    :ggen_igniter
    |> :code.priv_dir()
    |> to_string()
    |> Path.join("pccf_verifier_wasm.wasm")
  end

  @doc """
  Queries the canonical WASM module's `pccfLen` export and returns the pinned
  PCCf envelope length in bytes (`736`).
  """
  @spec pccf_len(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def pccf_len(path \\ wasm_path()) do
    with {:ok, pid} <- start_wasm(path) do
      try do
        case Wasmex.call_function(pid, @pccf_len_export, []) do
          {:ok, [len]} when is_integer(len) -> {:ok, len}
          {:error, reason} -> {:error, reason}
        end
      after
        GenServer.stop(pid, :normal)
      end
    end
  end

  @doc """
  Seals a 736-byte PCCf envelope using the canonical WASM module's
  `sealPccfEnvelope` export (writes `PCCF0001` magic header + BLAKE3 digest).
  """
  @spec seal(binary(), String.t()) :: {:ok, binary()} | {:error, term()}
  def seal(envelope, path \\ wasm_path()) when is_binary(envelope) do
    with {:ok, pid} <- start_wasm(path) do
      try do
        run_seal(pid, envelope)
      after
        GenServer.stop(pid, :normal)
      end
    end
  end

  @doc """
  Verifies a PCCf witness envelope by executing the real `pccf_verifier_wasm.wasm`
  module via `Wasmex`.

  Returns `"ALIVE"` on a valid sealed 736-byte envelope and `"REFUSED"` on any
  wrong-length, all-zero, or tampered envelope.
  """
  @spec verify(binary(), String.t()) :: String.t()
  def verify(envelope, path \\ wasm_path()) when is_binary(envelope) do
    case verify_detailed(envelope, path) do
      {:ok, "ALIVE"} -> "ALIVE"
      _ -> "REFUSED"
    end
  end

  @doc """
  Reads a PCCf witness envelope from `witness_path` and verifies it via `verify/2`.

  Returns `"ALIVE"` when the file exists and its bytes are admitted by the WASM
  verifier, and `"REFUSED"` when the file cannot be read or is refused.
  """
  @spec verify_file(Path.t(), String.t()) :: String.t()
  def verify_file(witness_path, path \\ wasm_path()) when is_binary(witness_path) do
    case File.read(witness_path) do
      {:ok, bytes} -> verify(bytes, path)
      {:error, _reason} -> "REFUSED"
    end
  end

  @doc """
  Detailed verification entry point returning `{:ok, "ALIVE"}` on admission or
  `{:error, {"REFUSED", reason}}` on refusal.
  """
  @spec verify_detailed(binary(), String.t()) ::
          {:ok, String.t()} | {:error, {String.t(), term()}}
  def verify_detailed(envelope, path \\ wasm_path()) when is_binary(envelope) do
    with {:ok, pid} <- start_wasm(path) do
      try do
        run_verify(pid, envelope)
      after
        GenServer.stop(pid, :normal)
      end
    else
      {:error, reason} -> {:error, {"REFUSED", reason}}
    end
  end

  defp run_seal(pid, envelope) do
    len = byte_size(envelope)

    with {:ok, store} <- Wasmex.store(pid),
         {:ok, memory} <- Wasmex.memory(pid),
         {:ok, [retptr]} <- Wasmex.call_function(pid, "__wbindgen_malloc", [16, 4]),
         {:ok, data_ptr} <- alloc_and_write(pid, store, memory, envelope, len) do
      try do
        case Wasmex.call_function(pid, @seal_export, [retptr, data_ptr, len]) do
          {:ok, _} ->
            <<out_ptr::little-unsigned-32, out_len::little-unsigned-32,
              _err_ref::little-unsigned-32, is_err::little-unsigned-32>> =
              Wasmex.Memory.read_binary(store, memory, retptr, 16)

            if is_err == 0 do
              sealed = Wasmex.Memory.read_binary(store, memory, out_ptr, out_len)
              Wasmex.call_function(pid, "__wbindgen_free", [out_ptr, out_len, 1])
              {:ok, sealed}
            else
              {:error, {:wasm_seal_refused, len}}
            end

          {:error, reason} ->
            {:error, reason}
        end
      after
        Wasmex.call_function(pid, "__wbindgen_free", [retptr, 16, 4])

        if len > 0 do
          Wasmex.call_function(pid, "__wbindgen_free", [data_ptr, len, 1])
        end
      end
    end
  end

  defp run_verify(pid, envelope) do
    len = byte_size(envelope)

    with {:ok, store} <- Wasmex.store(pid),
         {:ok, memory} <- Wasmex.memory(pid),
         {:ok, [retptr]} <- Wasmex.call_function(pid, "__wbindgen_malloc", [8, 4]),
         {:ok, data_ptr} <- alloc_and_write(pid, store, memory, envelope, len) do
      try do
        case Wasmex.call_function(pid, @verify_export, [retptr, data_ptr, len]) do
          {:ok, _} ->
            <<_err_ref::little-unsigned-32, is_err::little-unsigned-32>> =
              Wasmex.Memory.read_binary(store, memory, retptr, 8)

            if is_err == 0 do
              {:ok, "ALIVE"}
            else
              {:error, {"REFUSED", {:wasm_refused, len}}}
            end

          {:error, reason} ->
            {:error, {"REFUSED", reason}}
        end
      after
        Wasmex.call_function(pid, "__wbindgen_free", [retptr, 8, 4])

        if len > 0 do
          Wasmex.call_function(pid, "__wbindgen_free", [data_ptr, len, 1])
        end
      end
    else
      {:error, reason} -> {:error, {"REFUSED", reason}}
    end
  end

  defp alloc_and_write(_pid, _store, _memory, <<>>, 0), do: {:ok, 0}

  defp alloc_and_write(pid, store, memory, envelope, len) do
    with {:ok, [ptr]} <- Wasmex.call_function(pid, "__wbindgen_malloc", [len, 1]),
         :ok <- Wasmex.Memory.write_binary(store, memory, ptr, envelope) do
      {:ok, ptr}
    end
  end

  defp start_wasm(path) do
    with {:ok, bytes} <- File.read(path) do
      try do
        Wasmex.start_link(%{bytes: bytes, imports: wbindgen_imports()})
      rescue
        e -> {:error, {:wasm_load_failed, Exception.message(e)}}
      end
    end
  end

  defp wbindgen_imports do
    %{
      "__wbindgen_placeholder__" => %{
        "__wbindgen_describe" => {:fn, [:i32], [], fn _ctx, _v -> nil end},
        "__wbindgen_describe_generic_import" =>
          {:fn, [:i32, :i32], [:i32], fn _ctx, _a, _b -> 0 end}
      },
      "__wbindgen_externref_xform__" => %{
        "__wbindgen_externref_statics_end" => {:fn, [], [:i32], fn _ctx -> 0 end},
        "__wbindgen_externref_table_grow" => {:fn, [:i32], [:i32], fn _ctx, _delta -> 0 end},
        "__wbindgen_externref_table_set_null" => {:fn, [:i32], [], fn _ctx, _idx -> nil end}
      }
    }
  end
end
