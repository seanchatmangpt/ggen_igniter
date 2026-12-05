defmodule GgenIgniter.CgapBridgeTest do
  use ExUnit.Case, async: true

  alias GgenIgniter.CgapBridge
  alias GgenIgniter.Receipt

  @sample_witness_text """
  plane: ggen-igniter-prod
  git-sha: 0123456789abcdef0123456789abcdef01234567
  target-binary: ggen_igniter
  build-profile: release
  cores: 16
  alloc-signature: allocs=0/1k
  load-avg: 1.25 1.10 0.95
  utc: 2026-11-26T14:00:00Z
  """

  describe "cgap-receipt & GgenIgniter.Receipt integration" do
    test "parses and round-trips a release witness header" do
      assert {:ok, witness} = CgapBridge.parse_receipt_header(@sample_witness_text)
      assert witness["plane"] == "ggen-igniter-prod"
      assert witness["cores"] == 16
      assert witness["alloc_signature"] == "allocs=0/1k"
      assert {:ok, rendered} = CgapBridge.render_receipt_header(witness)
      assert rendered == @sample_witness_text
    end

    test "refuses non-release build-profile fail-closed" do
      debug_text =
        String.replace(@sample_witness_text, "build-profile: release", "build-profile: debug")

      assert {:error, {:disqualified_profile, "debug"}} =
               CgapBridge.parse_receipt_header(debug_text)
    end

    test "attaches verified witness to GgenIgniter.Receipt and recomputes receipt_hash" do
      {:ok, witness} = CgapBridge.parse_receipt_header(@sample_witness_text)
      receipt = Receipt.new(standing: :alive, recipe_key: "r1", tool_version: "26.11.18")
      old_hash = receipt.receipt_hash

      assert {:ok, updated} = CgapBridge.attach_witness_to_receipt(receipt, witness)
      assert updated.metadata["cgap_witness"] == witness
      assert updated.receipt_hash != old_hash
      assert updated.receipt_hash == Receipt.compute_receipt_hash(updated)

      assert {:error, {:disqualified_profile, "debug"}} =
               CgapBridge.attach_witness_to_receipt(receipt, %{"build_profile" => "debug"})
    end
  end

  describe "cgap-mcp, WIR0 framing & LlmBridge integration" do
    test "exposes pinned MCP & WIR0 constants" do
      c = CgapBridge.mcp_constants()
      assert c.protocol_version == "2024-11-05"
      assert c.server_name == "cgap-mcpd"
      assert c.tools == ["echo"]
      assert c.max_line_bytes == 1_048_576
      assert c.max_payload == 4080
      assert c.wir0_magic == "WIR0"
      assert c.wir0_header_len == 16
      assert c.parse_error == -32700
      assert c.invalid_request == -32600
      assert c.method_not_found == -32601
      assert c.invalid_params == -32602
      assert c.internal_error == -32603
    end

    test "validates MCP line bounds and JSON-RPC object shape" do
      assert {:ok, %{"method" => "tools/list"}} =
               CgapBridge.validate_mcp_line(~s({"jsonrpc":"2.0","id":1,"method":"tools/list"}\n))

      oversize = String.duplicate("a", 1_048_577)
      assert {:error, {-32600, _}} = CgapBridge.validate_mcp_line(oversize)
      assert {:error, {-32700, _}} = CgapBridge.validate_mcp_line("{bad json")
    end

    test "validates echo tool registry and 4080B payload bound" do
      assert :ok = CgapBridge.validate_mcp_tool_call("echo", "hello")
      assert {:error, {-32602, _}} = CgapBridge.validate_mcp_tool_call("unknown", "hello")

      assert {:error, {-32602, _}} =
               CgapBridge.validate_mcp_tool_call("echo", :binary.copy(<<1>>, 4081))
    end

    test "round-trips WIR0 binary frames and rejects corruption" do
      payload = "cgap-mcp-echo-payload"
      assert {:ok, frame} = CgapBridge.encode_wir0_frame(payload, 42)
      assert byte_size(frame) == 16 + byte_size(payload)
      assert {:ok, %{ordinal: 42, payload: ^payload}} = CgapBridge.decode_wir0_frame(frame)

      # Corrupt last byte -> CRC-32 mismatch
      prefix_len = byte_size(frame) - 1
      <<prefix::binary-size(^prefix_len), last::unsigned-8>> = frame
      corrupted = <<prefix::binary, Bitwise.bxor(last, 0xFF)::unsigned-8>>
      assert {:error, {:crc32_mismatch, _, _}} = CgapBridge.decode_wir0_frame(corrupted)

      assert {:error, {:frame_too_large, 4081, 4080}} =
               CgapBridge.encode_wir0_frame(:binary.copy(<<0>>, 4081), 0)
    end
  end

  describe "cgap-gate penstock ingress" do
    defp build_gate_header(opts \\ []) do
      magic = Keyword.get(opts, :magic, "CGAP")
      version = Keyword.get(opts, :version, 1)
      flags = Keyword.get(opts, :flags, 0x01)
      payload_len = Keyword.get(opts, :payload_len, 0)
      oabi_digest = Keyword.get(opts, :oabi_digest, :binary.copy(<<0xAA>>, 32))
      p28_magic = Keyword.get(opts, :p28_magic, "P28S")
      p28_ver = Keyword.get(opts, :p28_ver, 1)
      p28_flags = Keyword.get(opts, :p28_flags, 1)
      ceiling = Keyword.get(opts, :ceiling, 1_000_000)
      origin = Keyword.get(opts, :origin, :binary.copy(<<0x11>>, 32))
      upstream = Keyword.get(opts, :upstream, <<0::256>>)

      <<magic::binary-size(4), version::unsigned-8, flags::unsigned-8, 0::16,
        payload_len::little-unsigned-64, oabi_digest::binary-size(32), p28_magic::binary-size(4),
        p28_ver::little-unsigned-16, p28_flags::little-unsigned-16, ceiling::little-unsigned-64,
        origin::binary-size(32), upstream::binary-size(32)>>
    end

    test "admits valid 128B header and marks L1 escalation on reserved header flags" do
      assert {:ok, %{status: 0, escalate: false}} = CgapBridge.gate_ingress(build_gate_header())

      assert {:ok, %{status: 0, escalate: true}} =
               CgapBridge.gate_ingress(build_gate_header(flags: 0x11))
    end

    test "refuses bad magic and P28 spoliation conditions" do
      c = CgapBridge.gate_constants()

      assert {:error, {c.cgap_err_invalid_magic, :invalid_header}} ==
               CgapBridge.gate_ingress(build_gate_header(magic: "NOPE"))

      assert {:error, {c.cgap_err_p28_spoliation, :ceiling_exceeded}} ==
               CgapBridge.gate_ingress(build_gate_header(ceiling: 5_000_000_001))

      assert {:error, {c.cgap_err_p28_spoliation, :reserved_flags_nonzero}} ==
               CgapBridge.gate_ingress(build_gate_header(p28_flags: 0x0009))
    end
  end

  describe "pccf-verifier-wasm 736B envelope" do
    test "round-trips and verifies exact 736B envelope" do
      fields = %{
        marking_le: 42,
        aid_slot: :binary.copy(<<0x01>>, 16),
        epoch_anchor_digest: :binary.copy(<<0x02>>, 32),
        epoch_gamma: :binary.copy(<<0x03>>, 8),
        bulletproof: :binary.copy(<<0x04>>, 672)
      }

      assert {:ok, bin} = CgapBridge.encode_pccf_envelope(fields)
      assert byte_size(bin) == 736
      assert {:ok, ^fields} = CgapBridge.verify_pccf_envelope(bin)
    end

    test "refuses non-736B binaries with PCCF-R01" do
      assert {:error, {:pccf_r01_bad_length, "PCCF-R01 BadLength got=735 want=736"}} =
               CgapBridge.verify_pccf_envelope(<<0::735*8>>)

      assert {:error, {:pccf_r01_bad_length, "PCCF-R01 BadLength got=737 want=736"}} =
               CgapBridge.verify_pccf_envelope(<<0::737*8>>)
    end
  end
end
