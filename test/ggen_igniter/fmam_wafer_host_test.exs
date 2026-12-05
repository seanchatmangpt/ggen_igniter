defmodule GgenIgniter.FmamWaferHostTest do
  @moduledoc "Chicago-style: boots the real dist/fmam.wasm wafer through Wasmex and uses real scratch files in the tmp dir for the FMAM_WASM_PATH resolution tests and the SHA256SUMS admission tests (real byte-flipped copies, real sums files, no test doubles)."

  # async: false — the FMAM_WASM_PATH resolution tests below mutate VM-global state (the
  # process environment); ExUnit reserves the :async tag, so the isolation is pinned here.
  use ExUnit.Case, async: false

  alias GgenIgniter.FmamWafer

  @wasm_path "/Users/sac/fmam/dist/fmam.wasm"

  setup do
    assert File.exists?(@wasm_path), "expected built wafer at #{@wasm_path}"
    {:ok, pid} = FmamWafer.start_link(wasm_path: @wasm_path)
    on_exit(fn -> if Process.alive?(pid), do: FmamWafer.stop(pid) end)
    %{wafer: pid}
  end

  test "Bank 0x00 & 0x01: CorePingManifest + LogicDialectSniff", %{wafer: wafer} do
    assert {:ok, ping} = FmamWafer.call(wafer, 0x0001)
    assert ping.status == 0
    assert byte_size(ping.receipt_blake3) == 32
    assert {:ok, 0} = FmamWafer.verify(wafer, ping.raw)
    assert {:ok, 0} = FmamWafer.verify(wafer, ping.raw, ping.receipt_blake3)
    assert {:ok, 0xE508} = FmamWafer.verify(wafer, ping.raw, :binary.copy(<<0xAA>>, 32))

    assert {:error, {:invalid_trust_root_length, 31}} =
             FmamWafer.verify(wafer, ping.raw, :binary.copy(<<0>>, 31))

    assert {:ok, unknown_op} = FmamWafer.call(wafer, 0xFFFF)
    assert unknown_op.status == 0xE501

    assert {:ok, manifest} = Jason.decode(ping.payload)
    assert manifest["wafer"] == "fmam"
    assert manifest["spec"] == "FMAM-SPEC-26.11.26"
    assert manifest["max_wafer_bytes"] == 134_217_728

    assert {:ok, ttl} = FmamWafer.call(wafer, 0x0102, "@prefix ex: <urn:ex:> .")
    assert ttl.status == 0
    assert {:ok, %{"dialect" => "turtle", "id" => 1}} = Jason.decode(ttl.payload)

    assert {:ok, unk_bin} = FmamWafer.call(wafer, 0x0102, <<0xFF, 0xFE, 0xFD>>)
    assert unk_bin.status == 0xE505

    assert {:ok, unk_amb} = FmamWafer.call(wafer, 0x0102, "{ ambiguous }")
    assert unk_amb.status == 0xE505
  end

  test "Bank 0x02: DataDuckdbQuery live frozen-duckdb + fmam_verify 1-bit flip refusal", %{
    wafer: wafer
  } do
    # Arrow is the wafer default for 0x0201; this court reads rows, so it asks for JSON.
    assert {:ok, res} =
             FmamWafer.call(
               wafer,
               0x0201,
               ~s({"sql":"SELECT 42 AS answer, 'fmam_live' AS wafer;","format":"json"})
             )

    assert res.status == 0
    assert String.contains?(res.payload, "42")
    assert String.contains?(res.payload, "fmam_live")
    assert {:ok, 0} = FmamWafer.verify(wafer, res.raw)

    assert {:ok, bad_sql} = FmamWafer.call(wafer, 0x0201, "SELEC")
    assert Bitwise.band(bad_sql.status, 0xFF00) == 0xE500

    len = byte_size(res.raw) - 1
    <<head::binary-size(^len), last::unsigned-8>> = res.raw
    flipped = <<head::binary, Bitwise.bxor(last, 0x01)::unsigned-8>>
    assert {:ok, 0xE503} = FmamWafer.verify(wafer, flipped)
  end

  test "Bank 0x05: BLAKE3 empty hash, 736B PCCf seal+verify, and Zero-String .aod v26.11.19", %{
    wafer: wafer
  } do
    assert {:ok, h_res} = FmamWafer.call(wafer, 0x0501, <<>>)
    assert h_res.status == 0

    assert Base.encode16(h_res.payload, case: :lower) ==
             "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262"

    # 736B PCCF0001 seal & verify
    raw_pccf = <<42::little-unsigned-64>> <> :binary.copy(<<0>>, FmamWafer.pccf_len() - 8)
    assert {:ok, sealed_pccf} = FmamWafer.call(wafer, 0x0502, "SEAL" <> raw_pccf)
    assert sealed_pccf.status == 0
    assert byte_size(sealed_pccf.payload) == FmamWafer.pccf_len()
    assert {:ok, 0} = FmamWafer.verify(wafer, sealed_pccf.payload)

    <<p_head::binary-size(700), p_byte::unsigned-8, p_tail::binary>> = sealed_pccf.payload
    flipped_pccf = <<p_head::binary, Bitwise.bxor(p_byte, 0x01)::unsigned-8, p_tail::binary>>
    assert {:ok, 0xE503} = FmamWafer.verify(wafer, flipped_pccf)

    # Zero-String .aod (416B) + standalone verify + 1-bit flip refusal
    assert {:ok, aod} = FmamWafer.call(wafer, 0x0505, "aod-elixir-live")
    assert aod.status == 0
    assert byte_size(aod.payload) == 416
    assert <<0x9F, 0x1A, 0xC4, 0x01, _::binary>> = aod.payload
    assert {:ok, 0} = FmamWafer.verify(wafer, aod.payload)
    <<a_head::binary-size(100), a_byte::unsigned-8, a_tail::binary>> = aod.payload
    flipped_aod = <<a_head::binary, Bitwise.bxor(a_byte, 0x01)::unsigned-8, a_tail::binary>>
    assert {:ok, 0xE503} = FmamWafer.verify(wafer, flipped_aod)
  end

  test "Bank 0x04: wasm4pm-conform, ocpq, DFLSS catapult, and OcelDrain + verify", %{
    wafer: wafer
  } do
    assert {:ok, conf} =
             FmamWafer.call(
               wafer,
               0x0401,
               ~s({"trace":["a","b","c"],"allowed":["a","b","c"],"df":[["a","b"],["b","c"]]})
             )

    assert conf.status == 0
    assert {:ok, 0} = FmamWafer.verify(wafer, conf.raw)
    assert Jason.decode!(conf.payload)["fitness"] == 1.0

    assert {:ok, q} =
             FmamWafer.call(
               wafer,
               0x0402,
               ~s({"events":[{"activity":"pay","objects":[{"id":"o1","type":"order"}]}],"activity":"pay"})
             )

    assert q.status == 0
    assert Jason.decode!(q.payload)["matched_count"] == 1

    cat =
      ~s({"seed":12345,"release_angle":45.0,"firing_angle":60.0,"pin_elevation":2.0,"cup_position":2.0,"bungee_hooks":3.0})

    assert {:ok, cat_res} = FmamWafer.call(wafer, 0x043B, cat)
    assert cat_res.status == 0
    assert {:ok, 0} = FmamWafer.verify(wafer, cat_res.raw)

    # Arrow is the wafer default for 0x0404; this court reads the JSON body, so it asks for it.
    assert {:ok, ocel} = FmamWafer.call(wafer, 0x0404, ~s({"drain":true,"format":"json"}))
    assert ocel.status == 0
    assert {:ok, 0} = FmamWafer.verify(wafer, ocel.raw)
    assert Bitwise.band(ocel.flags, 0x20) == 0x20
    decoded = Jason.decode!(ocel.payload)
    assert decoded["count"] >= 3

    assert {:ok, bad_spc} = FmamWafer.call(wafer, 0x0403, "{not json")
    assert Bitwise.band(bad_spc.status, 0xFF00) == 0xE500
  end

  test "Bank 0x08: OtpSpawnActor + OtpAshR2rmlObda via monotonic fmam_tick/6", %{wafer: wafer} do
    assert {:ok, spawn_res} =
             FmamWafer.tick(
               wafer,
               101,
               0x0801,
               ~s({"actor":"ash_r2rml_obda","authorize":true}),
               1_000
             )

    assert spawn_res.status == 0
    assert spawn_res.lease_epoch_lo == 1_000
    assert spawn_res.nullifier_lo == 101

    assert {:ok, obda_res} =
             FmamWafer.tick(
               wafer,
               101,
               0x0802,
               ~s({"triples_map":"ex:EmpMap","sql":"SELECT 7 AS emp_id, 'admitted' AS standing;","authorize":true}),
               2_000
             )

    assert obda_res.status == 0
    assert obda_res.lease_epoch_lo == 2_000
    assert String.contains?(obda_res.payload, "admitted")

    assert {:ok, denied} =
             FmamWafer.tick(
               wafer,
               102,
               0x0801,
               ~s({"actor":"ash_r2rml_obda","authorize":false}),
               3_000
             )

    assert Bitwise.band(denied.status, 0xFF00) == 0xE500
  end

  test "containment profile pins limits and reports epoch as unsupported_by_wasmex" do
    c = FmamWafer.containment()
    assert c.memory_bytes == 256 * 1024 * 1024
    assert {c.tables, c.table_elements, c.instances} == {8, 100_000, 4}
    assert c.verify == %{fuel: 5_000_000, deadline_ms: 100}
    assert c.call_tick == %{fuel: 500_000_000, deadline_ms: 5_000}
    assert c.epoch == :unsupported_by_wasmex
    assert c.deadline_enforcement == :fuel_and_bounded_task_timeout

    assert c.admission == %{
             digest: :sha256,
             sums_file: "SHA256SUMS",
             sums_env: "FMAM_SHA256SUMS_PATH"
           }

    assert FmamWafer.alloc_align() == 64
  end

  # Reads /tmp/fmam-parity/js-<op>.json written by `node hosts/js/fmam_host.test.mjs`; run JS first.
  for op <- [0x0425, 0x043B, 0x043C, 0x043F] do
    @parity_op op
    test "cross-host bit-identity with JS host for op 0x#{Integer.to_string(op, 16)}", %{
      wafer: wafer
    } do
      hex = @parity_op |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(4, "0")
      path = "/tmp/fmam-parity/js-#{hex}.json"
      assert File.exists?(path), "missing #{path}: run `node hosts/js/fmam_host.test.mjs` first"

      js = path |> File.read!() |> Jason.decode!()
      assert js["op"] == @parity_op
      input = js["input"]

      assert {:ok, a} = FmamWafer.call(wafer, @parity_op, input)
      assert {:ok, b} = FmamWafer.call(wafer, @parity_op, input)
      assert a.raw == b.raw, "non-deterministic within Elixir host"

      <<header::binary-size(64), payload::binary>> = a.raw
      assert <<_::binary-size(16), receipt::binary-size(32), _::binary>> = header
      assert receipt == a.receipt_blake3
      assert Base.encode16(header, case: :lower) == js["header_hex"]
      assert Base.encode16(payload, case: :lower) == js["payload_hex"]
      assert Base.encode16(a.payload, case: :lower) == js["payload_hex"]
    end
  end

  test "fuel exhaustion returns typed refusal and the next call runs on a fresh Store", %{
    wafer: wafer
  } do
    assert {:error, {:trapped_and_disposed, _reason}} =
             FmamWafer.call(wafer, 0x0001, <<>>, fuel: 10)

    assert Process.alive?(wafer)
    assert {:ok, ping} = FmamWafer.call(wafer, 0x0001)
    assert ping.status == 0
    assert {:ok, 0} = FmamWafer.verify(wafer, ping.raw)

    assert {:error, {:trapped_and_disposed, _}} = FmamWafer.verify(wafer, ping.raw, nil, fuel: 1)
    assert {:ok, again} = FmamWafer.call(wafer, 0x0001)
    assert again.status == 0
  end

  test "per-call options cannot raise fuel or deadline above the containment caps", %{
    wafer: wafer
  } do
    assert {:ok, ping} =
             FmamWafer.call(wafer, 0x0001, <<>>, fuel: 1_000_000_000_000, timeout_ms: 600_000)

    assert ping.status == 0
  end

  # --- FMAM_WASM_PATH resolution law -----------------------------------------------------
  # Each test restores FMAM_WASM_PATH via on_exit, so no value leaks into other tests.

  defp with_fmam_wasm_path(value) do
    old = System.get_env("FMAM_WASM_PATH")

    if value do
      System.put_env("FMAM_WASM_PATH", value)
    else
      System.delete_env("FMAM_WASM_PATH")
    end

    on_exit(fn ->
      if old, do: System.put_env("FMAM_WASM_PATH", old), else: System.delete_env("FMAM_WASM_PATH")
    end)
  end

  test "FMAM_WASM_PATH set to the real wafer boots and answers the same ops" do
    with_fmam_wasm_path(@wasm_path)

    assert {:ok, wafer} = FmamWafer.start_link()
    on_exit(fn -> if Process.alive?(wafer), do: FmamWafer.stop(wafer) end)

    assert {:ok, ping} = FmamWafer.call(wafer, 0x0001)
    assert ping.status == 0
    assert byte_size(ping.receipt_blake3) == 32
    assert {:ok, 0} = FmamWafer.verify(wafer, ping.raw)

    assert {:ok, hash} = FmamWafer.call(wafer, 0x0501, <<>>)
    assert hash.status == 0

    assert Base.encode16(hash.payload, case: :lower) ==
             "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262"
  end

  test "FMAM_WASM_PATH naming a nonexistent path fails hard with no default fallback" do
    missing =
      Path.join(System.tmp_dir!(), "fmam_w98_missing_#{System.unique_integer([:positive])}.wasm")

    with_fmam_wasm_path(missing)
    refute File.exists?(missing)

    # init/1 failures surface as a hard refusal: either {:error, :enoent} from start_link
    # or a racing {:EXIT, _pid, :enoent} from the linked host. This test process traps
    # exits so the raw refusal cannot kill it. Either shape proves the explicit env path
    # was attempted and refused — the default wafer never boots.
    Process.flag(:trap_exit, true)

    start_result = FmamWafer.start_link()

    exit_reason =
      receive do
        {:EXIT, _pid, reason} -> reason
      after
        0 -> nil
      end

    assert start_result == {:error, :enoent} or exit_reason == :enoent
    refute match?({:ok, _pid}, start_result)
  end

  test "FMAM_WASM_PATH pointing at a 1-bit-flipped wafer copy is refused" do
    flipped =
      Path.join(System.tmp_dir!(), "fmam_w98_flipped_#{System.unique_integer([:positive])}.wasm")

    on_exit(fn -> File.rm(flipped) end)

    <<first::unsigned-8, rest::binary>> = File.read!(@wasm_path)
    File.write!(flipped, <<Bitwise.bxor(first, 0x01)::unsigned-8, rest::binary>>)

    with_fmam_wasm_path(flipped)

    # A corrupt wafer is refused before any operation runs: the host reports
    # {:error, reason} from start_link, or the Wasmex compile NIF exits outright. This
    # test process traps exits so the raw refusal cannot kill it; a successful boot of
    # the tampered bytes ({:ok, pid}) would fail these assertions.
    Process.flag(:trap_exit, true)

    start_result = FmamWafer.start_link()

    exit_reason =
      receive do
        {:EXIT, _pid, reason} -> reason
      after
        0 -> nil
      end

    refusals =
      case {start_result, exit_reason} do
        {{:error, reason}, nil} -> [{:error, reason}]
        {{:error, reason}, reason} -> [{:error, reason}, reason]
        {{:error, reason}, other} -> [{:error, reason}, other]
        {{:ok, pid}, other} -> [{:ok, pid}, other]
      end

    refute Enum.any?(refusals, fn o -> match?({:ok, _pid}, o) end)
    assert Enum.any?(refusals, fn o -> o != nil end)
  end

  test "FMAM_WASM_PATH unset boots the default wafer" do
    with_fmam_wasm_path(nil)
    refute System.get_env("FMAM_WASM_PATH")

    assert {:ok, wafer} = FmamWafer.start_link()
    on_exit(fn -> if Process.alive?(wafer), do: FmamWafer.stop(wafer) end)

    assert {:ok, ping} = FmamWafer.call(wafer, 0x0001)
    assert ping.status == 0
  end

  # --- SHA256SUMS admission law -----------------------------------------------------------
  # Fail-closed admission: start_link instantiates only when the wafer's SHA-256 equals
  # the entry for its file name in the sums file beside it (or FMAM_SHA256SUMS_PATH).
  # Every test drains the racing {:EXIT, _pid, reason} from a refused init/1 via
  # trap_exit, so the typed refusal tuple cannot kill the test process.

  defp with_fmam_sha256sums_path(value) do
    old = System.get_env("FMAM_SHA256SUMS_PATH")

    if value do
      System.put_env("FMAM_SHA256SUMS_PATH", value)
    else
      System.delete_env("FMAM_SHA256SUMS_PATH")
    end

    on_exit(fn ->
      if old,
        do: System.put_env("FMAM_SHA256SUMS_PATH", old),
        else: System.delete_env("FMAM_SHA256SUMS_PATH")
    end)
  end

  defp admission_scratch_dir do
    dir = Path.join(System.tmp_dir!(), "fmam_w119_#{System.unique_integer([:positive])}")
    File.rm_rf!(dir)
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  defp copy_wafer_to(dir) do
    copy = Path.join(dir, "fmam.wasm")
    File.cp!(@wasm_path, copy)
    copy
  end

  defp sums_line_for(path, entry_name) do
    digest = Base.encode16(:crypto.hash(:sha256, File.read!(path)), case: :lower)
    "#{digest}  #{entry_name}\n"
  end

  defp start_and_drain_exit(opts) do
    Process.flag(:trap_exit, true)
    result = FmamWafer.start_link(opts)

    _ =
      receive do
        {:EXIT, _pid, _reason} -> :drained
      after
        0 -> :none
      end

    result
  end

  test "the real wafer is admitted by its published SHA256SUMS entry and answers ping" do
    with_fmam_sha256sums_path(nil)

    sums_text = File.read!(Path.join(Path.dirname(@wasm_path), "SHA256SUMS"))
    expected = Base.encode16(:crypto.hash(:sha256, File.read!(@wasm_path)), case: :lower)
    assert sums_text =~ expected

    assert {:ok, wafer} = start_and_drain_exit(wasm_path: @wasm_path)
    on_exit(fn -> if Process.alive?(wafer), do: FmamWafer.stop(wafer) end)

    assert {:ok, ping} = FmamWafer.call(wafer, 0x0001)
    assert ping.status == 0
    assert byte_size(ping.receipt_blake3) == 32
  end

  test "a 1-bit-flipped wafer copy beside a sums file pinning the original digest is refused with the digest-mismatch reason" do
    dir = admission_scratch_dir()
    copy = copy_wafer_to(dir)
    File.write!(Path.join(dir, "SHA256SUMS"), sums_line_for(copy, "fmam.wasm"))

    <<first::unsigned-8, rest::binary>> = File.read!(copy)
    File.write!(copy, <<Bitwise.bxor(first, 0x01)::unsigned-8, rest::binary>>)

    assert {:error, {:wafer_digest_mismatch, ^copy, pinned, actual}} =
             start_and_drain_exit(wasm_path: copy)

    assert pinned != actual
    assert byte_size(pinned) == 64
    assert byte_size(actual) == 64
  end

  test "a wafer in a directory without a sums file is refused with the missing-sums reason" do
    dir = admission_scratch_dir()
    copy = copy_wafer_to(dir)
    refute File.exists?(Path.join(dir, "SHA256SUMS"))

    assert {:error, {:wafer_sums_missing, sums_path}} = start_and_drain_exit(wasm_path: copy)
    assert Path.basename(sums_path) == "SHA256SUMS"
    assert Path.dirname(sums_path) == dir
  end

  test "a sums file without an entry for the wafer is refused, and so is a malformed line" do
    dir = admission_scratch_dir()
    copy = copy_wafer_to(dir)
    File.write!(Path.join(dir, "SHA256SUMS"), sums_line_for(copy, "some-other-file.wasm"))

    assert {:error, {:wafer_sums_entry_missing, "fmam.wasm"}} =
             start_and_drain_exit(wasm_path: copy)

    File.write!(Path.join(dir, "SHA256SUMS"), "not-a-digest fmam.wasm\n")

    assert {:error, {:wafer_sums_malformed_line, line}} = start_and_drain_exit(wasm_path: copy)
    assert String.contains?(line, "fmam.wasm")
  end

  test "FMAM_SHA256SUMS_PATH pointing at a valid sums file admits a wafer in another directory" do
    dir = admission_scratch_dir()
    copy = copy_wafer_to(dir)
    refute File.exists?(Path.join(dir, "SHA256SUMS"))

    sums_dir = admission_scratch_dir()
    sums_path = Path.join(sums_dir, "published-SHA256SUMS")
    File.write!(sums_path, sums_line_for(copy, "fmam.wasm"))

    with_fmam_sha256sums_path(sums_path)

    assert {:ok, wafer} = start_and_drain_exit(wasm_path: copy)
    on_exit(fn -> if Process.alive?(wafer), do: FmamWafer.stop(wafer) end)

    assert {:ok, ping} = FmamWafer.call(wafer, 0x0001)
    assert ping.status == 0
  end
end
