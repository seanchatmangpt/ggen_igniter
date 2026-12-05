defmodule GgenIgniter.CgapBridge do
  @moduledoc """
  Ash-free production bridge integrating `~/cgap` wire contracts with
  `GgenIgniter.Receipt` and `GgenIgniter.SemanticJira.LlmBridge`:

    * `cgap-receipt` — forensic machine-witness header parsing/rendering,
      `receipt_print` CLI exit-ABI mapping (`0`/`1`/`2`/`64`), release-profile
      enforcement, and attachment to `GgenIgniter.Receipt` metadata.
    * `cgap-mcp` — MCP JSON-RPC 2.0 bounded-line (`1 MiB`) & `echo` tool
      (`4080 B`) validation, WIR0 binary frame codec (16 B BE header + IEEE
      CRC-32), and admission into `GgenIgniter.SemanticJira.LlmBridge`.
    * `cgap-gate` — 128-byte `CgapFrameHeader` + embedded 80-byte
      `P28LicenseAttestation` penstock ingress validation and L1 escalation.
    * `pccf-verifier-wasm` — 736-byte PCCf hot-path envelope structural
      verification (`64 B` LE header + `672 B` Bulletproof, `PCCF-R01` refusal).
  """

  import Bitwise

  alias GgenIgniter.Receipt
  alias GgenIgniter.SemanticJira.LlmBridge

  # ---------------------------------------------------------------------------
  # cgap-receipt (crates/cgap-receipt/src/lib.rs & src/bin/receipt_print.rs)
  # ---------------------------------------------------------------------------

  @disqualified_profile "DISQUALIFIED_PROFILE"
  @receipt_exit_ok 0
  @receipt_exit_disqualified 1
  @receipt_exit_capture_fail 2
  @receipt_exit_missing_env 64

  # ---------------------------------------------------------------------------
  # cgap-mcp & wire-shm (crates/cgap-mcp/src/lib.rs & wire.rs)
  # ---------------------------------------------------------------------------

  @mcp_protocol_version "2024-11-05"
  @mcp_server_name "cgap-mcpd"
  @mcp_tools ["echo"]
  @mcp_max_line_bytes 1 <<< 20
  @mcp_parse_error -32700
  @mcp_invalid_request -32600
  @mcp_method_not_found -32601
  @mcp_invalid_params -32602
  @mcp_internal_error -32603

  @wir0_magic "WIR0"
  @wir0_header_len 16
  @wir0_max_payload 4080

  # ---------------------------------------------------------------------------
  # cgap-gate (crates/cgap-gate/src/penstock.rs)
  # ---------------------------------------------------------------------------

  @gate_header_len 128
  @gate_magic "CGAP"
  @gate_header_version 1
  @gate_off_magic 0
  @gate_off_version 4
  @gate_off_flags 5
  @gate_off_reserved 6
  @gate_off_payload_byte_len 8
  @gate_off_oabi_digest 16
  @gate_off_attestation 48
  @gate_oabi_digest_len 32
  @gate_attestation_len 80

  @gate_flag_arrow 0x01
  @gate_flag_parquet 0x02
  @gate_flag_bn3 0x04
  @gate_flag_gitpack 0x08
  @gate_flags_reserved_mask 0xF0
  @gate_escalate_mask 0x00F0

  @p28_license_magic "P28S"
  @p28_version 1
  @p28_safe_harbor_ceiling_cents 5_000_000_000
  @p28_flag_root 1 <<< 0
  @p28_flag_derivative 1 <<< 1
  @p28_flag_transpiled 1 <<< 2
  @p28_lineage_mask 0x0007
  @p28_reserved_mask 0xFFF8
  @p28_license_urn "urn:avec:license:p28-sil:v2.1.0-sovereign"
  @zero_32 <<0::256>>

  @cgap_ok 0x0000_0000
  @cgap_err_invalid_magic 0x4347_0001
  @cgap_err_oabi_mismatch 0x4347_0002
  @cgap_err_p28_spoliation 0x5032_38FF

  # ---------------------------------------------------------------------------
  # pccf-verifier-wasm (crates/pccf-verifier-wasm/src/envelope.rs)
  # ---------------------------------------------------------------------------

  @pccf_len 736
  @pccf_header_len 64
  @pccf_bulletproof_len 672
  @pccf_off_marking 0
  @pccf_off_aid 8
  @pccf_off_epoch_digest 24
  @pccf_off_epoch_gamma 56
  @pccf_off_bulletproof 64

  # ---------------------------------------------------------------------------
  # Constant accessors
  # ---------------------------------------------------------------------------

  @spec receipt_constants() :: map()
  def receipt_constants do
    %{
      disqualified_profile: @disqualified_profile,
      exit_ok: @receipt_exit_ok,
      exit_disqualified: @receipt_exit_disqualified,
      exit_capture_fail: @receipt_exit_capture_fail,
      exit_missing_env: @receipt_exit_missing_env
    }
  end

  @spec mcp_constants() :: map()
  def mcp_constants do
    %{
      protocol_version: @mcp_protocol_version,
      server_name: @mcp_server_name,
      tools: @mcp_tools,
      max_line_bytes: @mcp_max_line_bytes,
      max_payload: @wir0_max_payload,
      wir0_magic: @wir0_magic,
      wir0_header_len: @wir0_header_len,
      parse_error: @mcp_parse_error,
      invalid_request: @mcp_invalid_request,
      method_not_found: @mcp_method_not_found,
      invalid_params: @mcp_invalid_params,
      internal_error: @mcp_internal_error
    }
  end

  @spec gate_constants() :: map()
  def gate_constants do
    %{
      header_len: @gate_header_len,
      magic: @gate_magic,
      header_version: @gate_header_version,
      off_magic: @gate_off_magic,
      off_version: @gate_off_version,
      off_flags: @gate_off_flags,
      off_reserved: @gate_off_reserved,
      off_payload_byte_len: @gate_off_payload_byte_len,
      off_oabi_digest: @gate_off_oabi_digest,
      off_attestation: @gate_off_attestation,
      oabi_digest_len: @gate_oabi_digest_len,
      attestation_len: @gate_attestation_len,
      flag_arrow: @gate_flag_arrow,
      flag_parquet: @gate_flag_parquet,
      flag_bn3: @gate_flag_bn3,
      flag_gitpack: @gate_flag_gitpack,
      flags_reserved_mask: @gate_flags_reserved_mask,
      escalate_mask: @gate_escalate_mask,
      p28_license_magic: @p28_license_magic,
      p28_version: @p28_version,
      p28_safe_harbor_ceiling_cents: @p28_safe_harbor_ceiling_cents,
      p28_flag_root: @p28_flag_root,
      p28_flag_derivative: @p28_flag_derivative,
      p28_flag_transpiled: @p28_flag_transpiled,
      p28_lineage_mask: @p28_lineage_mask,
      p28_reserved_mask: @p28_reserved_mask,
      p28_license_urn: @p28_license_urn,
      cgap_ok: @cgap_ok,
      cgap_err_invalid_magic: @cgap_err_invalid_magic,
      cgap_err_oabi_mismatch: @cgap_err_oabi_mismatch,
      cgap_err_p28_spoliation: @cgap_err_p28_spoliation
    }
  end

  @spec pccf_constants() :: map()
  def pccf_constants do
    %{
      pccf_len: @pccf_len,
      pccf_header_len: @pccf_header_len,
      pccf_bulletproof_len: @pccf_bulletproof_len,
      off_marking: @pccf_off_marking,
      off_aid: @pccf_off_aid,
      off_epoch_digest: @pccf_off_epoch_digest,
      off_epoch_gamma: @pccf_off_epoch_gamma,
      off_bulletproof: @pccf_off_bulletproof
    }
  end

  # ---------------------------------------------------------------------------
  # 1. cgap-receipt + GgenIgniter.Receipt integration
  # ---------------------------------------------------------------------------

  @doc """
  Parses a `cgap-receipt` machine-witness header block into a structured map.
  Fails closed if required fields are missing or `build-profile` is not `"release"`.
  """
  @spec parse_receipt_header(String.t()) :: {:ok, map()} | {:error, term()}
  def parse_receipt_header(text) when is_binary(text) do
    fields =
      text
      |> String.split("\n", trim: true)
      |> Enum.reduce(%{}, fn line, acc ->
        case String.split(line, ": ", parts: 2) do
          [k, v] -> Map.put(acc, String.trim(k), String.trim(v))
          _ -> acc
        end
      end)

    required = ["plane", "git-sha", "target-binary", "build-profile", "cores", "load-avg", "utc"]
    missing = Enum.reject(required, &Map.has_key?(fields, &1))

    cond do
      missing != [] ->
        {:error, {:missing_fields, missing}}

      fields["build-profile"] != "release" ->
        {:error, {:disqualified_profile, fields["build-profile"]}}

      true ->
        case Integer.parse(fields["cores"]) do
          {cores, ""} when cores > 0 ->
            {:ok,
             %{
               "plane" => fields["plane"],
               "git_sha" => fields["git-sha"],
               "target_binary" => fields["target-binary"],
               "build_profile" => fields["build-profile"],
               "cores" => cores,
               "alloc_signature" => Map.get(fields, "alloc-signature"),
               "load_avg" => fields["load-avg"],
               "utc" => fields["utc"]
             }}

          _ ->
            {:error, {:invalid_cores, fields["cores"]}}
        end
    end
  end

  @doc """
  Renders a witness map back into the byte-faithful `cgap-receipt` header format.
  """
  @spec render_receipt_header(map()) :: {:ok, String.t()} | {:error, term()}
  def render_receipt_header(
        %{
          "plane" => plane,
          "git_sha" => git_sha,
          "target_binary" => target_binary,
          "build_profile" => "release",
          "cores" => cores,
          "load_avg" => load_avg,
          "utc" => utc
        } = witness
      )
      when is_binary(plane) and is_binary(git_sha) and is_binary(target_binary) and
             is_integer(cores) and cores > 0 and is_binary(load_avg) and is_binary(utc) do
    lines =
      [
        "plane: #{plane}",
        "git-sha: #{git_sha}",
        "target-binary: #{target_binary}",
        "build-profile: release",
        "cores: #{cores}"
      ] ++
        case Map.get(witness, "alloc_signature") do
          sig when is_binary(sig) and sig != "" -> ["alloc-signature: #{sig}"]
          _ -> []
        end ++
        [
          "load-avg: #{load_avg}",
          "utc: #{utc}"
        ]

    {:ok, Enum.join(lines, "\n") <> "\n"}
  end

  def render_receipt_header(%{"build_profile" => profile}) when profile != "release" do
    {:error, {:disqualified_profile, profile}}
  end

  def render_receipt_header(_), do: {:error, :invalid_witness_header}

  @doc """
  Invokes the `cgap-receipt` `receipt_print` CLI and maps its fail-closed exit ABI:
    * `0` -> `{:ok, parsed_witness}`
    * `1` -> `{:error, {:disqualified_profile, output}}`
    * `2` -> `{:error, {:capture_failed, output}}`
    * `64` -> `{:error, {:missing_env, output}}`
  """
  @spec capture_receipt_witness(String.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def capture_receipt_witness(plane, target_binary, opts \\ [])
      when is_binary(plane) and is_binary(target_binary) and is_list(opts) do
    bin = Keyword.get(opts, :receipt_print_bin) || receipt_print_executable()
    runner = Keyword.get(opts, :cmd_runner, &System.cmd/3)

    if is_binary(bin) do
      env =
        [{"CGAP_PLANE", plane}, {"CGAP_TARGET", target_binary}]
        |> maybe_env("CGAP_ALLOC_SIG", Keyword.get(opts, :alloc_signature))
        |> maybe_env("CGAP_REPO_DIR", Keyword.get(opts, :repo_dir))

      case runner.(bin, [], env: env, stderr_to_stdout: true) do
        {output, @receipt_exit_ok} -> parse_receipt_header(output)
        {output, @receipt_exit_disqualified} -> {:error, {:disqualified_profile, output}}
        {output, @receipt_exit_capture_fail} -> {:error, {:capture_failed, output}}
        {output, @receipt_exit_missing_env} -> {:error, {:missing_env, output}}
        {output, code} -> {:error, {:unexpected_exit, code, output}}
      end
    else
      {:error, {:unsupported, :receipt_print_not_found}}
    end
  end

  @doc """
  Attaches a verified `cgap-receipt` witness map to a `GgenIgniter.Receipt`
  under `metadata["cgap_witness"]` and recomputes `receipt_hash`.
  """
  @spec attach_witness_to_receipt(Receipt.t(), map()) ::
          {:ok, Receipt.t()} | {:error, term()}
  def attach_witness_to_receipt(%Receipt{} = receipt, %{"build_profile" => "release"} = witness) do
    updated = %{receipt | metadata: Map.put(receipt.metadata, "cgap_witness", witness)}
    {:ok, %{updated | receipt_hash: Receipt.compute_receipt_hash(updated)}}
  end

  def attach_witness_to_receipt(%Receipt{}, %{"build_profile" => profile}) do
    {:error, {:disqualified_profile, profile}}
  end

  def attach_witness_to_receipt(%Receipt{}, _), do: {:error, :invalid_witness_header}

  @spec receipt_print_executable() :: String.t() | nil
  def receipt_print_executable do
    System.find_executable("receipt_print") ||
      (
        fallback = Path.expand("~/cgap/target/release/receipt_print")
        if File.exists?(fallback), do: fallback, else: nil
      )
  end

  defp maybe_env(env, _key, nil), do: env
  defp maybe_env(env, _key, ""), do: env
  defp maybe_env(env, key, val) when is_binary(val), do: env ++ [{key, val}]

  # ---------------------------------------------------------------------------
  # 2. cgap-mcp + WIR0 framing + GgenIgniter.SemanticJira.LlmBridge
  # ---------------------------------------------------------------------------

  @doc """
  Validates a line-delimited MCP JSON-RPC 2.0 message against `cgap-mcp`'s
  `MAX_LINE_BYTES` (1 MiB) bound and JSON object structure.
  """
  @spec validate_mcp_line(String.t()) :: {:ok, map()} | {:error, {integer(), String.t()}}
  def validate_mcp_line(line) when is_binary(line) do
    trimmed = String.trim_trailing(line, "\r\n")

    cond do
      byte_size(trimmed) > @mcp_max_line_bytes ->
        {:error, {@mcp_invalid_request, "request line exceeds #{@mcp_max_line_bytes} bytes"}}

      true ->
        case Jason.decode(trimmed) do
          {:ok, %{} = map} ->
            {:ok, map}

          {:ok, _other} ->
            {:error, {@mcp_invalid_request, "JSON-RPC payload must be an object"}}

          {:error, _reason} ->
            {:error, {@mcp_parse_error, "parse error"}}
        end
    end
  end

  @doc """
  Validates an MCP `tools/call` invocation against `cgap-mcp`'s static tool
  registry (`["echo"]`) and `wire-shm` `MAX_PAYLOAD` (`4080` bytes).
  """
  @spec validate_mcp_tool_call(String.t(), binary()) ::
          :ok | {:error, {integer(), String.t()}}
  def validate_mcp_tool_call(tool_name, message)
      when is_binary(tool_name) and is_binary(message) do
    cond do
      tool_name not in @mcp_tools ->
        {:error, {@mcp_invalid_params, "unknown tool: #{tool_name}"}}

      byte_size(message) > @wir0_max_payload ->
        {:error,
         {@mcp_invalid_params, "message exceeds wire MAX_PAYLOAD (#{@wir0_max_payload} bytes)"}}

      true ->
        :ok
    end
  end

  @doc """
  Encodes a payload and u32 ordinal into a WIR0 binary frame matching
  `cgap-mcp::wire::encode_frame_into`:
  `[magic "WIR0" (4B)][crc32 IEEE (4B BE)][len (4B BE)][ordinal (4B BE)][payload]`.
  """
  @spec encode_wir0_frame(binary(), non_neg_integer()) ::
          {:ok, binary()} | {:error, term()}
  def encode_wir0_frame(payload, ordinal)
      when is_binary(payload) and is_integer(ordinal) and ordinal >= 0 and ordinal <= 0xFFFF_FFFF do
    len = byte_size(payload)

    if len > @wir0_max_payload do
      {:error, {:frame_too_large, len, @wir0_max_payload}}
    else
      crc = :erlang.crc32(payload)

      {:ok,
       <<@wir0_magic, crc::unsigned-big-32, len::unsigned-big-32, ordinal::unsigned-big-32,
         payload::binary>>}
    end
  end

  def encode_wir0_frame(_payload, _ordinal), do: {:error, :invalid_wir0_args}

  @doc """
  Decodes and verifies a WIR0 binary frame (magic, payload length, IEEE CRC-32).
  """
  @spec decode_wir0_frame(binary()) ::
          {:ok, %{ordinal: non_neg_integer(), crc32: non_neg_integer(), payload: binary()}}
          | {:error, term()}
  def decode_wir0_frame(
        <<@wir0_magic, crc::unsigned-big-32, len::unsigned-big-32, ordinal::unsigned-big-32,
          payload::binary>>
      ) do
    cond do
      len > @wir0_max_payload ->
        {:error, {:frame_too_large, len, @wir0_max_payload}}

      byte_size(payload) != len ->
        {:error, {:truncated_payload, byte_size(payload), len}}

      :erlang.crc32(payload) != crc ->
        {:error, {:crc32_mismatch, crc, :erlang.crc32(payload)}}

      true ->
        {:ok, %{ordinal: ordinal, crc32: crc, payload: payload}}
    end
  end

  def decode_wir0_frame(bytes) when is_binary(bytes) and byte_size(bytes) < @wir0_header_len do
    {:error, {:short_header, byte_size(bytes)}}
  end

  def decode_wir0_frame(<<magic::binary-size(4), _rest::binary>>) when magic != @wir0_magic do
    {:error, {:invalid_magic, magic}}
  end

  @doc """
  Validates an MCP JSON-RPC line under `cgap-mcp` bounds and routes its payload
  into `GgenIgniter.SemanticJira.LlmBridge.admit_llm_candidate/3`.
  """
  @spec admit_mcp_llm_line(String.t(), String.t(), keyword()) ::
          {:ok, term()} | {:error, term()}
  def admit_mcp_llm_line(work_order_id, mcp_line, opts \\ [])
      when is_binary(work_order_id) and is_binary(mcp_line) and is_list(opts) do
    with {:ok, decoded} <- validate_mcp_line(mcp_line) do
      payload = Map.get(decoded, "params", decoded)
      LlmBridge.admit_llm_candidate(work_order_id, payload, opts)
    end
  end

  # ---------------------------------------------------------------------------
  # 3. cgap-gate (128B CgapFrameHeader + 80B P28LicenseAttestation penstock)
  # ---------------------------------------------------------------------------

  @doc """
  Validates a 128-byte `CgapFrameHeader` (plus optional trailing payload) in
  `cgap-gate::penstock` normative order:
    1. Length >= 128 B & magic == `"CGAP"` & version == `1` (`CGAP_ERR_INVALID_MAGIC`)
    2. Embedded 80 B `P28LicenseAttestation` (`CGAP_ERR_P28_SPOLIATION`)
    3. L1 escalation bit (`flags &&& 0xF0 != 0` stays `CGAP_OK` with `escalate: true`)
  """
  @spec gate_ingress(binary()) ::
          {:ok, map()} | {:error, {non_neg_integer(), atom()}}
  def gate_ingress(
        <<@gate_magic, @gate_header_version::unsigned-8, flags::unsigned-8,
          _reserved::binary-size(2), payload_byte_len::little-unsigned-64,
          oabi_digest::binary-size(32), attestation::binary-size(80), rest::binary>>
      ) do
    with :ok <- validate_p28_attestation(attestation) do
      if byte_size(rest) > 0 and byte_size(rest) != payload_byte_len do
        {:error, {@cgap_err_oabi_mismatch, :payload_length_mismatch}}
      else
        {:ok,
         %{
           status: @cgap_ok,
           version: @gate_header_version,
           flags: flags,
           escalate: (flags &&& @gate_flags_reserved_mask) != 0,
           payload_byte_len: payload_byte_len,
           oabi_digest: oabi_digest
         }}
      end
    end
  end

  def gate_ingress(bytes) when is_binary(bytes) do
    {:error, {@cgap_err_invalid_magic, :invalid_header}}
  end

  defp validate_p28_attestation(
         <<@p28_license_magic, @p28_version::little-unsigned-16, att_flags::little-unsigned-16,
           ceiling_cents::little-unsigned-64, origin_digest::binary-size(32),
           upstream_receipt::binary-size(32)>>
       ) do
    lineage = att_flags &&& @p28_lineage_mask
    reserved = att_flags &&& @p28_reserved_mask

    single_lineage? =
      lineage in [@p28_flag_root, @p28_flag_derivative, @p28_flag_transpiled]

    upstream_valid? =
      case lineage do
        @p28_flag_root -> upstream_receipt == @zero_32
        @p28_flag_derivative -> upstream_receipt != @zero_32
        @p28_flag_transpiled -> upstream_receipt != @zero_32
        _ -> false
      end

    cond do
      reserved != 0 ->
        {:error, {@cgap_err_p28_spoliation, :reserved_flags_nonzero}}

      not single_lineage? ->
        {:error, {@cgap_err_p28_spoliation, :invalid_lineage_bits}}

      ceiling_cents > @p28_safe_harbor_ceiling_cents ->
        {:error, {@cgap_err_p28_spoliation, :ceiling_exceeded}}

      origin_digest == @zero_32 ->
        {:error, {@cgap_err_p28_spoliation, :zero_origin_digest}}

      not upstream_valid? ->
        {:error, {@cgap_err_p28_spoliation, :invalid_upstream_receipt}}

      true ->
        :ok
    end
  end

  defp validate_p28_attestation(_), do: {:error, {@cgap_err_p28_spoliation, :invalid_attestation}}

  # ---------------------------------------------------------------------------
  # 4. pccf-verifier-wasm (736B hot-path envelope)
  # ---------------------------------------------------------------------------

  @doc """
  Verifies a 736-byte PCCf hot-path envelope and returns its parsed `PccfView` map.
  Any length other than 736 fails closed with `PCCF-R01`.
  """
  @spec verify_pccf_envelope(binary()) ::
          {:ok, map()} | {:error, {:pccf_r01_bad_length, String.t()}}
  def verify_pccf_envelope(
        <<marking_le::little-unsigned-integer-size(64), aid_slot::binary-size(16),
          epoch_anchor_digest::binary-size(32), epoch_gamma::binary-size(8),
          bulletproof::binary-size(672)>>
      ) do
    {:ok,
     %{
       marking_le: marking_le,
       aid_slot: aid_slot,
       epoch_anchor_digest: epoch_anchor_digest,
       epoch_gamma: epoch_gamma,
       bulletproof: bulletproof
     }}
  end

  def verify_pccf_envelope(bytes) when is_binary(bytes) do
    got = byte_size(bytes)
    {:error, {:pccf_r01_bad_length, "PCCF-R01 BadLength got=#{got} want=#{@pccf_len}"}}
  end

  @doc """
  Encodes a `PccfView` map into an exact 736-byte PCCf envelope binary.
  """
  @spec encode_pccf_envelope(map()) :: {:ok, binary()} | {:error, :invalid_pccf_fields}
  def encode_pccf_envelope(%{
        marking_le: marking_le,
        aid_slot: aid_slot,
        epoch_anchor_digest: epoch_anchor_digest,
        epoch_gamma: epoch_gamma,
        bulletproof: bulletproof
      })
      when is_integer(marking_le) and marking_le >= 0 and marking_le <= 0xFFFF_FFFF_FFFF_FFFF and
             is_binary(aid_slot) and byte_size(aid_slot) == 16 and
             is_binary(epoch_anchor_digest) and byte_size(epoch_anchor_digest) == 32 and
             is_binary(epoch_gamma) and byte_size(epoch_gamma) == 8 and
             is_binary(bulletproof) and byte_size(bulletproof) == @pccf_bulletproof_len do
    {:ok,
     <<marking_le::little-unsigned-integer-size(64), aid_slot::binary-size(16),
       epoch_anchor_digest::binary-size(32), epoch_gamma::binary-size(8),
       bulletproof::binary-size(672)>>}
  end

  def encode_pccf_envelope(_), do: {:error, :invalid_pccf_fields}
end
