defmodule GgenIgniter.UnderwriterCourtTest do
  use ExUnit.Case, async: true

  alias GgenIgniter.UnderwriterCourt

  defp build_pccf_envelope(marking) do
    header =
      <<marking::little-unsigned-64>> <>
        :binary.copy(<<0xA1>>, 16) <>
        :binary.copy(<<0x00>>, 32) <>
        <<0::little-unsigned-64>>

    bulletproof = :binary.copy(<<0xB3>>, 672)
    raw = header <> bulletproof
    assert byte_size(raw) == 736
    {:ok, sealed} = UnderwriterCourt.seal(raw)
    assert byte_size(sealed) == 736
    sealed
  end

  defp flip_bit(bin, byte_offset, bit_mask \\ 0x01) do
    <<prefix::binary-size(^byte_offset), byte, rest::binary>> = bin
    <<prefix::binary, Bitwise.bxor(byte, bit_mask), rest::binary>>
  end

  test "canonical priv pccf_verifier_wasm.wasm exists, is < 250 KB, and reports pccfLen == 736" do
    wasm = UnderwriterCourt.wasm_path()
    assert String.ends_with?(wasm, "/priv/pccf_verifier_wasm.wasm")
    assert File.exists?(wasm)
    %{size: size} = File.stat!(wasm)
    assert size > 0 and size < 256_000
    assert {:ok, 736} = UnderwriterCourt.pccf_len(wasm)
  end

  test "returns binary ALIVE on valid sealed 736-byte PCCf witness envelope" do
    envelope = build_pccf_envelope(123_456)
    assert "ALIVE" == UnderwriterCourt.verify(envelope)
    assert {:ok, "ALIVE"} == UnderwriterCourt.verify_detailed(envelope)
  end

  test "anti-vacuity: all-zero 736-byte envelope returns REFUSED" do
    zeros = :binary.copy(<<0>>, 736)
    assert "REFUSED" == UnderwriterCourt.verify(zeros)
    assert {:error, {"REFUSED", {:wasm_refused, 736}}} == UnderwriterCourt.verify_detailed(zeros)
  end

  test "anti-vacuity: 1-bit-flipped valid 736-byte envelope returns REFUSED" do
    valid = build_pccf_envelope(99_001)
    assert "ALIVE" == UnderwriterCourt.verify(valid)

    for offset <- [0, 16, 24, 56, 64, 400, 735] do
      mutated = flip_bit(valid, offset, 0x01)
      assert byte_size(mutated) == 736
      assert "REFUSED" == UnderwriterCourt.verify(mutated)

      assert {:error, {"REFUSED", {:wasm_refused, 736}}} ==
               UnderwriterCourt.verify_detailed(mutated)
    end
  end

  test "returns binary REFUSED on wrong-length or tampered envelopes" do
    valid = build_pccf_envelope(7)

    # Truncated by 1 byte (735 B)
    truncated = binary_part(valid, 0, 735)
    assert "REFUSED" == UnderwriterCourt.verify(truncated)

    assert {:error, {"REFUSED", {:wasm_refused, 735}}} ==
             UnderwriterCourt.verify_detailed(truncated)

    # Extended by 1 byte (737 B)
    extended = valid <> <<0xFF>>
    assert "REFUSED" == UnderwriterCourt.verify(extended)

    assert {:error, {"REFUSED", {:wasm_refused, 737}}} ==
             UnderwriterCourt.verify_detailed(extended)

    # Empty envelope (0 B)
    assert "REFUSED" == UnderwriterCourt.verify(<<>>)
    assert {:error, {"REFUSED", {:wasm_refused, 0}}} == UnderwriterCourt.verify_detailed(<<>>)
  end

  describe "verify_file/1 and mix ggen_igniter.underwrite" do
    @tag :tmp_dir
    test "returns binary ALIVE on valid sealed witness file", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "valid.pccf")
      File.write!(path, build_pccf_envelope(202_609))

      assert "ALIVE" == UnderwriterCourt.verify_file(path)

      output =
        ExUnit.CaptureIO.capture_io(fn ->
          assert "ALIVE" == Mix.Tasks.GgenIgniter.Underwrite.run([path])
        end)

      assert String.trim(output) == "ALIVE"
    end

    @tag :tmp_dir
    test "returns binary REFUSED on tampered, missing, or omitted witness file", %{
      tmp_dir: tmp_dir
    } do
      tampered_path = Path.join(tmp_dir, "tampered.pccf")
      File.write!(tampered_path, flip_bit(build_pccf_envelope(77), 100))

      assert "REFUSED" == UnderwriterCourt.verify_file(tampered_path)

      tampered_out =
        ExUnit.CaptureIO.capture_io(fn ->
          assert "REFUSED" == Mix.Tasks.GgenIgniter.Underwrite.run([tampered_path])
        end)

      assert String.trim(tampered_out) == "REFUSED"

      missing_path = Path.join(tmp_dir, "does_not_exist.pccf")
      assert "REFUSED" == UnderwriterCourt.verify_file(missing_path)

      missing_out =
        ExUnit.CaptureIO.capture_io(fn ->
          assert "REFUSED" == Mix.Tasks.GgenIgniter.Underwrite.run([missing_path])
        end)

      assert String.trim(missing_out) == "REFUSED"

      empty_out =
        ExUnit.CaptureIO.capture_io(fn ->
          assert "REFUSED" == Mix.Tasks.GgenIgniter.Underwrite.run([])
        end)

      assert String.trim(empty_out) == "REFUSED"
    end
  end

  describe "fault injection: corrupted or missing WASM path" do
    @tag :tmp_dir
    test "refuses valid envelope when WASM artifact is corrupted or missing", %{tmp_dir: tmp_dir} do
      valid = build_pccf_envelope(314_159)
      witness_path = Path.join(tmp_dir, "valid.pccf")
      File.write!(witness_path, valid)

      corrupted_wasm = Path.join(tmp_dir, "corrupted.wasm")
      File.write!(corrupted_wasm, <<0x00, 0x61, 0x73, 0x6D, 0xFF, 0xFF, 0x00, 0x00, "corrupt">>)

      assert "REFUSED" == UnderwriterCourt.verify(valid, corrupted_wasm)

      assert {:error, {"REFUSED", _reason}} =
               UnderwriterCourt.verify_detailed(valid, corrupted_wasm)

      assert "REFUSED" == UnderwriterCourt.verify_file(witness_path, corrupted_wasm)
      assert {:error, _reason} = UnderwriterCourt.pccf_len(corrupted_wasm)

      missing_wasm = Path.join(tmp_dir, "missing.wasm")
      assert "REFUSED" == UnderwriterCourt.verify(valid, missing_wasm)

      assert {:error, {"REFUSED", :enoent}} ==
               UnderwriterCourt.verify_detailed(valid, missing_wasm)

      assert "REFUSED" == UnderwriterCourt.verify_file(witness_path, missing_wasm)
      assert {:error, :enoent} == UnderwriterCourt.pccf_len(missing_wasm)
    end
  end
end
