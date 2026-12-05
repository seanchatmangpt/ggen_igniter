defmodule GgenIgniter.PackTarEntriesTest do
  @moduledoc """
  Chicago-style: real tar archives written to a real tmp dir with
  `:erl_tar.create/2`, real `GgenIgniter.Pack.check_tar_entries!/2` and
  `GgenIgniter.Pack.extract_archive!/3`; assertions on raised refusals and on
  whether an escaping file actually landed on disk (V2611-527).
  """

  use ExUnit.Case, async: true

  alias GgenIgniter.Pack

  setup do
    dir =
      Path.join(
        System.tmp_dir!(),
        "ggen_igniter_tar_entries_#{System.unique_integer([:positive])}"
      )

    File.rm_rf!(dir)
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir}
  end

  defp make_tar!(dir, name, entries) do
    path = Path.join(dir, name)
    :ok = :erl_tar.create(to_charlist(path), entries, [:compressed])
    path
  end

  test "accepts a benign archive", %{dir: dir} do
    tar = make_tar!(dir, "ok.tar.gz", [{~c"repo-main/a.txt", "a"}])
    assert Pack.check_tar_entries!(tar, [:compressed]) == :ok
  end

  test "refuses a `..` entry", %{dir: dir} do
    tar = make_tar!(dir, "bad.tar.gz", [{~c"repo-main/../evil.txt", "x"}])

    assert_raise ArgumentError, ~r/unsafe entry path/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "extract_archive! refuses an escaping archive and writes nothing outside", %{dir: dir} do
    tar = make_tar!(dir, "bad2.tar.gz", [{~c"../escaped.txt", "x"}])
    dest = Path.join(dir, "dest")

    assert_raise ArgumentError,
                 ~r/refusing archive: unsafe entry path "\.\.\/escaped\.txt"/,
                 fn ->
                   Pack.extract_archive!(File.read!(tar), dest, strip_top_dir: false)
                 end

    refute File.exists?(dest)
    refute File.exists?(Path.join(dir, "escaped.txt"))
  end

  # Malicious archives below are built with raw 512-byte ustar headers: this
  # keeps the fixtures independent of whether `:erl_tar.create/2` would itself
  # accept `..`, absolute, or link entries.
  defp raw_tar(entries) do
    blocks =
      for {name, typeflag, linkname, data} <- entries do
        [raw_header(name, typeflag, linkname, byte_size(data)), pad512(data)]
      end

    IO.iodata_to_binary([blocks, <<0::size(8192)>>])
  end

  defp raw_header(name, typeflag, linkname, size),
    do: raw_header(name, typeflag, linkname, octal(size, 12), "")

  defp raw_header(name, typeflag, linkname, size_field, prefix)
       when byte_size(size_field) == 12 do
    fields =
      [
        pad_to(name, 100),
        "0000644\0",
        "0000000\0",
        "0000000\0",
        size_field,
        "00000000000\0",
        "        ",
        <<typeflag>>,
        pad_to(linkname, 100),
        "ustar\0",
        "00",
        pad_to("", 32),
        pad_to("", 32),
        pad_to("", 8),
        pad_to("", 8),
        pad_to(prefix, 155)
      ]
      |> IO.iodata_to_binary()

    header = fields <> <<0::size(12 * 8)>>
    sum = header |> :binary.bin_to_list() |> Enum.sum()
    chk = String.pad_leading(Integer.to_string(sum, 8), 6, "0") <> <<0, ?\s>>
    binary_part(header, 0, 148) <> chk <> binary_part(header, 156, 356)
  end

  defp octal(n, width), do: String.pad_leading(Integer.to_string(n, 8), width - 1, "0") <> <<0>>
  defp pad_to(s, n), do: s <> :binary.copy(<<0>>, n - byte_size(s))

  defp pad512(<<>>), do: <<>>
  defp pad512(data), do: data <> :binary.copy(<<0>>, rem(512 - rem(byte_size(data), 512), 512))

  defp write_gz!(dir, name, entries) do
    path = Path.join(dir, name)
    File.write!(path, :zlib.gzip(raw_tar(entries)))
    path
  end

  test "refuses an absolute entry", %{dir: dir} do
    tar = write_gz!(dir, "abs.tar.gz", [{"/etc/evil.txt", ?0, "", "x"}])

    assert_raise ArgumentError, ~r/unsafe entry path "\/etc\/evil\.txt"/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "accepts a benign raw-header archive (builder sanity)", %{dir: dir} do
    tar = write_gz!(dir, "rawok.tar.gz", [{"repo/a.txt", ?0, "", "a"}])
    assert Pack.check_tar_entries!(tar, [:compressed]) == :ok
  end

  test "refuses a symlink with an absolute target", %{dir: dir} do
    tar = write_gz!(dir, "sym.tar.gz", [{"repo/link", ?2, "/etc/passwd", ""}])

    assert_raise ArgumentError, ~r/unsafe link target "\/etc\/passwd"/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "refuses a hardlink whose target has `..`", %{dir: dir} do
    tar =
      write_gz!(dir, "hard.tar.gz", [
        {"repo/a.txt", ?0, "", "a"},
        {"repo/hard", ?1, "../../outside", ""}
      ])

    assert_raise ArgumentError, ~r/unsafe link target "\.\.\/\.\.\/outside"/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "accepts a link with a safe relative target", %{dir: dir} do
    tar =
      write_gz!(dir, "safelink.tar.gz", [
        {"repo/a.txt", ?0, "", "a"},
        {"repo/link", ?2, "a.txt", ""}
      ])

    assert Pack.check_tar_entries!(tar, [:compressed]) == :ok
  end

  defp pax_record(key, value) do
    body = " #{key}=#{value}\n"
    base = byte_size(body)
    len = Enum.find(base..(base + 10), fn l -> l == base + byte_size(Integer.to_string(l)) end)
    Integer.to_string(len) <> body
  end

  defp blocks(parts), do: IO.iodata_to_binary([parts, <<0::size(8192)>>])

  defp write_blocks!(dir, name, parts) do
    path = Path.join(dir, name)
    File.write!(path, :zlib.gzip(blocks(parts)))
    path
  end

  defp entry(header, data \\ ""), do: [header, pad512(data)]

  test "refuses a symlink whose target is only in a pax linkpath record", %{dir: dir} do
    pax = pax_record("linkpath", "/etc/passwd")

    tar =
      write_blocks!(dir, "paxlink.tar.gz", [
        entry(raw_header("PaxHeader", ?x, "", byte_size(pax)), pax),
        entry(raw_header("repo/link", ?2, "harmless", 0))
      ])

    assert_raise ArgumentError, ~r/unsafe link target "\/etc\/passwd"/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "refuses a pax path record containing `..`", %{dir: dir} do
    pax = pax_record("path", "repo/../../evil.txt")

    tar =
      write_blocks!(dir, "paxpath.tar.gz", [
        entry(raw_header("PaxHeader", ?x, "", byte_size(pax)), pax),
        entry(raw_header("repo/ok.txt", ?0, "", 1), "x")
      ])

    assert_raise ArgumentError, ~r/unsafe entry path/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "a pax global header linkpath applies to later links", %{dir: dir} do
    pax = pax_record("linkpath", "../../outside")

    tar =
      write_blocks!(dir, "paxglobal.tar.gz", [
        entry(raw_header("global", ?g, "", byte_size(pax)), pax),
        entry(raw_header("repo/link", ?2, "fine", 0))
      ])

    assert_raise ArgumentError, ~r/unsafe link target/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "refuses a GNU K long linkname with an absolute target", %{dir: dir} do
    long = "/etc/shadow\0"

    tar =
      write_blocks!(dir, "gnuk.tar.gz", [
        entry(raw_header("././@LongLink", ?K, "", byte_size(long)), long),
        entry(raw_header("repo/link", ?2, "fine", 0))
      ])

    assert_raise ArgumentError, ~r/unsafe link target "\/etc\/shadow"/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "refuses a GNU L long name containing `..`", %{dir: dir} do
    long = "repo/../../evil.txt\0"

    tar =
      write_blocks!(dir, "gnul.tar.gz", [
        entry(raw_header("././@LongLink", ?L, "", byte_size(long)), long),
        entry(raw_header("short", ?0, "", 1), "x")
      ])

    assert_raise ArgumentError, ~r/unsafe entry path/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "honors the ustar prefix field when judging entry paths", %{dir: dir} do
    bad =
      write_blocks!(dir, "prefix_bad.tar.gz", [
        entry(raw_header("f.txt", ?0, "", octal(1, 12), "../up"), "x")
      ])

    assert_raise ArgumentError, ~r/unsafe entry path/, fn ->
      Pack.check_tar_entries!(bad, [:compressed])
    end

    good =
      write_blocks!(dir, "prefix_ok.tar.gz", [
        entry(raw_header("f.txt", ?0, "", octal(1, 12), "sub/dir"), "x")
      ])

    assert Pack.check_tar_entries!(good, [:compressed]) == :ok
  end

  test "GNU base-256 sizes keep the scanner in sync so a later bad link is found", %{dir: dir} do
    base256 = <<0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3>>

    tar =
      write_blocks!(dir, "b256.tar.gz", [
        entry(raw_header("repo/a.bin", ?0, "", base256, ""), "abc"),
        entry(raw_header("repo/link", ?2, "/etc/passwd", 0))
      ])

    assert_raise ArgumentError, ~r/unsafe link target "\/etc\/passwd"/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "negative and signed sizes are typed ArgumentError, not MatchError", %{dir: dir} do
    negative = <<0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF>>
    odd_lead = <<0x81, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3>>

    for {name, field, re} <- [
          {"neg256", negative, ~r/negative size field/},
          {"lead81", odd_lead, ~r/unsupported base-256 size field/},
          {"minus", "-0000000001\0", ~r/signed size field/},
          {"plus", "+0000000001\0", ~r/signed size field/}
        ] do
      tar =
        write_blocks!(dir, name <> ".tar.gz", [
          entry(raw_header("repo/a", ?0, "", field, ""), "x")
        ])

      assert_raise ArgumentError, re, fn ->
        Pack.check_tar_entries!(tar, [:compressed])
      end
    end
  end

  test "truncated archives are refused (data short, partial header, no terminator)", %{dir: dir} do
    full =
      IO.iodata_to_binary(entry(raw_header("repo/a.txt", ?0, "", 600), :binary.copy("a", 600)))

    header = binary_part(full, 0, 512)

    cases = [
      {"short_data", header <> binary_part(full, 512, 100)},
      {"partial_header", full <> binary_part(header, 0, 100)},
      {"no_terminator", full}
    ]

    for {name, raw} <- cases do
      path = Path.join(dir, name <> ".tar")
      File.write!(path, raw)

      assert_raise ArgumentError, "refusing archive: truncated/desynced tar", fn ->
        Pack.check_tar_entries!(path, [])
      end
    end
  end

  test "a single zero block ends the archive; short zero tail or nonzero garbage after is refused",
       %{dir: dir} do
    full = IO.iodata_to_binary(entry(raw_header("repo/a.txt", ?0, "", 1), "a"))

    for {name, tail} <- [
          {"one_block", <<0::size(4096)>>},
          {"two_blocks_plus", <<0::size(8192 + 80)>>}
        ] do
      path = Path.join(dir, name <> ".tar")
      File.write!(path, full <> tail)
      assert Pack.check_tar_entries!(path, []) == :ok
    end

    # A <512-byte zero tail has no full zero terminator block at all and is
    # refused as truncated (matching OTP `:erl_tar.table/2`'s `:eof` refusal).
    short = Path.join(dir, "short_zero_tail.tar")
    File.write!(short, full <> <<0::size(800)>>)

    assert_raise ArgumentError, "refusing archive: truncated/desynced tar", fn ->
      Pack.check_tar_entries!(short, [])
    end

    garbage = Path.join(dir, "garbage.tar")
    File.write!(garbage, full <> <<0::size(4096)>> <> "junk")

    assert_raise ArgumentError, "refusing archive: nonzero data after end-of-archive", fn ->
      Pack.check_tar_entries!(garbage, [])
    end

    garbage2 = Path.join(dir, "garbage2.tar")
    File.write!(garbage2, full <> <<0::size(8192)>> <> "junk")

    assert_raise ArgumentError, "refusing archive: nonzero data after end-of-archive", fn ->
      Pack.check_tar_entries!(garbage2, [])
    end
  end

  test "hard link or directory header with nonzero size is refused", %{dir: dir} do
    for {name, flag} <- [{"hard", ?1}, {"dir", ?5}] do
      raw =
        IO.iodata_to_binary([
          raw_header("repo/x", flag, "repo/a.txt", 512),
          :binary.copy(<<0>>, 512),
          <<0::size(8192)>>
        ])

      path = Path.join(dir, name <> "_size.tar")
      File.write!(path, raw)

      assert_raise ArgumentError, ~r/hard link or directory header with nonzero size 512/, fn ->
        Pack.check_tar_entries!(path, [])
      end
    end
  end

  test "gzip: inflate cap, invalid stream, and second member are refused", %{dir: dir} do
    gz = :zlib.gzip(:binary.copy(<<0>>, 100_000))

    assert byte_size(Pack.bounded_gunzip!(gz)) == 100_000

    assert_raise ArgumentError, ~r/inflated size exceeds 1000 bytes/, fn ->
      Pack.bounded_gunzip!(gz, 1000)
    end

    bad = Path.join(dir, "notgzip.tar.gz")
    File.write!(bad, "this is not a gzip stream at all")

    assert_raise ArgumentError, ~r/invalid gzip stream/, fn ->
      Pack.check_tar_entries!(bad, [:compressed])
    end

    two = Path.join(dir, "twomember.tar.gz")
    File.write!(two, :zlib.gzip(raw_tar([{"repo/a.txt", ?0, "", "a"}])) <> :zlib.gzip("zzzz"))

    assert_raise ArgumentError, ~r/trailing gzip member/, fn ->
      Pack.check_tar_entries!(two, [:compressed])
    end

    padded = Path.join(dir, "padded.tar.gz")
    File.write!(padded, :zlib.gzip(raw_tar([{"repo/a.txt", ?0, "", "a"}])) <> <<0, 0, 0, 0>>)

    assert_raise ArgumentError, ~r/trailing gzip member/, fn ->
      Pack.check_tar_entries!(padded, [:compressed])
    end
  end

  test "gzip: truncated streams are refused with a typed error" do
    gz = :zlib.gzip(:crypto.strong_rand_bytes(50_000))

    for cut <- [20, div(byte_size(gz), 2), byte_size(gz) - 8, byte_size(gz) - 1] do
      truncated = binary_part(gz, 0, cut)

      err = assert_raise ArgumentError, fn -> Pack.bounded_gunzip!(truncated) end
      assert err.message =~ ~r/truncated gzip stream|invalid gzip stream|trailing gzip member/
    end
  end

  test "a link chained through an earlier symlink is refused", %{dir: dir} do
    # r/d/up -> ../.. resolves to the archive root; the hard link r/e ->
    # r/d/up/.. would then point above it. Hard links skip dotdot_after_name?,
    # so only the symlink-set tracking can refuse this.
    chain =
      write_gz!(dir, "chain.tar.gz", [
        {"r/d/up", ?2, "../..", ""},
        {"r/e", ?1, "r/d/up/..", ""}
      ])

    assert_raise ArgumentError, ~r/unsafe link target "r\/d\/up\/\.\."/, fn ->
      Pack.check_tar_entries!(chain, [:compressed])
    end

    # No `..` in the second target: refused only because it traverses r/d/up.
    through =
      write_gz!(dir, "through.tar.gz", [
        {"r/d/up", ?2, "../..", ""},
        {"r/f", ?2, "d/up/x", ""}
      ])

    assert_raise ArgumentError, ~r/unsafe link target "d\/up\/x"/, fn ->
      Pack.check_tar_entries!(through, [:compressed])
    end

    # A hard link whose root-relative target traverses the symlink is refused too.
    hard =
      write_gz!(dir, "hardthrough.tar.gz", [
        {"r/d/up", ?2, "../..", ""},
        {"r/h", ?1, "r/d/up/x", ""}
      ])

    assert_raise ArgumentError, ~r/unsafe link target "r\/d\/up\/x"/, fn ->
      Pack.check_tar_entries!(hard, [:compressed])
    end
  end

  test "a symlink target with `..` after a name segment is refused", %{dir: dir} do
    tar = write_gz!(dir, "dotdot_mid.tar.gz", [{"r/a/link", ?2, "x/../y", ""}])

    assert_raise ArgumentError, ~r/unsafe link target "x\/\.\.\/y"/, fn ->
      Pack.check_tar_entries!(tar, [:compressed])
    end
  end

  test "a hard link with a root-relative target is accepted", %{dir: dir} do
    tar =
      write_gz!(dir, "hardok.tar.gz", [
        {"repo/a.txt", ?0, "", "a"},
        {"repo/sub/hard", ?1, "repo/a.txt", ""}
      ])

    assert Pack.check_tar_entries!(tar, [:compressed]) == :ok
  end

  test "pax values keep a trailing newline (only the record terminator is stripped)",
       %{dir: dir} do
    bad = pax_record("linkpath", "/etc/passwd\n")

    refused =
      write_blocks!(dir, "paxnl_bad.tar.gz", [
        entry(raw_header("PaxHeader", ?x, "", byte_size(bad)), bad),
        entry(raw_header("repo/link", ?2, "fine", 0))
      ])

    assert_raise ArgumentError, ~r/unsafe link target "\/etc\/passwd\\n"/, fn ->
      Pack.check_tar_entries!(refused, [:compressed])
    end

    ok = pax_record("linkpath", "a.txt")

    accepted =
      write_blocks!(dir, "pax_ok.tar.gz", [
        entry(raw_header("PaxHeader", ?x, "", byte_size(ok)), ok),
        entry(raw_header("repo/link", ?2, "fine", 0))
      ])

    assert Pack.check_tar_entries!(accepted, [:compressed]) == :ok

    # `parse_pax!` also keeps a trailing `\n` in safe targets (so it does not
    # fail with `malformed pax header` or `unsafe link target`), then hands off
    # to OTP's `:erl_tar.table/2` which rejects embedded newlines in PAX values.
    ok_nl = pax_record("linkpath", "a.txt\n")

    accepted_nl =
      write_blocks!(dir, "paxnl_ok.tar.gz", [
        entry(raw_header("PaxHeader", ?x, "", byte_size(ok_nl)), ok_nl),
        entry(raw_header("repo/link", ?2, "fine", 0))
      ])

    assert_raise ArgumentError, "refusing archive: :malformed_pax_record", fn ->
      Pack.check_tar_entries!(accepted_nl, [:compressed])
    end
  end

  test "extract_hex_tarball! extracts a benign package and returns dest", %{dir: dir} do
    inner = :zlib.gzip(raw_tar([{"lib/a.txt", ?0, "", "hello"}]))
    outer = Path.join(dir, "hexok.tar")
    :ok = :erl_tar.create(to_charlist(outer), [{~c"contents.tar.gz", inner}])
    dest = Path.join(dir, "hexok_dest")

    assert Pack.extract_hex_tarball!(File.read!(outer), dest) == dest
    assert File.read!(Path.join(dest, "lib/a.txt")) == "hello"
  end

  test "intra-tree `../shared` symlink is accepted; escaping one is refused", %{dir: dir} do
    ok =
      write_gz!(dir, "intra.tar.gz", [
        {"repo/shared/x.txt", ?0, "", "x"},
        {"repo/sub/link", ?2, "../shared", ""}
      ])

    assert Pack.check_tar_entries!(ok, [:compressed]) == :ok

    bad = write_gz!(dir, "escape.tar.gz", [{"repo/sub/link", ?2, "../../../out", ""}])

    assert_raise ArgumentError, ~r/unsafe link target "\.\.\/\.\.\/\.\.\/out"/, fn ->
      Pack.check_tar_entries!(bad, [:compressed])
    end
  end

  test "pax size applies to regular files only, not to links or metadata", %{dir: dir} do
    # pax size=1 on a regular file whose header says 0: data block is 1 byte.
    pax = pax_record("size", "1")

    ok =
      write_blocks!(dir, "paxsize_ok.tar.gz", [
        entry(raw_header("PaxHeader", ?x, "", byte_size(pax)), pax),
        entry(raw_header("repo/a.txt", ?0, "", 0), "x"),
        entry(raw_header("repo/link", ?2, "/etc/passwd", 0))
      ])

    assert_raise ArgumentError, ~r/unsafe link target "\/etc\/passwd"/, fn ->
      Pack.check_tar_entries!(ok, [:compressed])
    end

    # pax size=512 on a symlink is ignored (links carry no data), so the next
    # entry is still found in sync and its bad link is caught.
    big = pax_record("size", "512")

    linked =
      write_blocks!(dir, "paxsize_link.tar.gz", [
        entry(raw_header("PaxHeader", ?x, "", byte_size(big)), big),
        entry(raw_header("repo/link", ?2, "fine", 0)),
        entry(raw_header("repo/link2", ?2, "/etc/shadow", 0))
      ])

    assert_raise ArgumentError, ~r/unsafe link target "\/etc\/shadow"/, fn ->
      Pack.check_tar_entries!(linked, [:compressed])
    end
  end

  test "extract_hex_tarball! refuses a symlink with an absolute target in contents.tar.gz",
       %{dir: dir} do
    inner = :zlib.gzip(raw_tar([{"lib/link", ?2, "/etc/passwd", ""}]))
    outer = Path.join(dir, "hexlink.tar")
    :ok = :erl_tar.create(to_charlist(outer), [{~c"contents.tar.gz", inner}])
    dest = Path.join(dir, "hexlink_dest")

    assert_raise ArgumentError, ~r/unsafe link target/, fn ->
      Pack.extract_hex_tarball!(File.read!(outer), dest)
    end

    refute File.exists?(dest)
  end

  test "extract_hex_tarball! refuses a `..` entry inside contents.tar.gz", %{dir: dir} do
    inner = :zlib.gzip(raw_tar([{"lib/../../evil.txt", ?0, "", "x"}]))
    outer = Path.join(dir, "hex.tar")
    :ok = :erl_tar.create(to_charlist(outer), [{~c"contents.tar.gz", inner}])
    dest = Path.join(dir, "hex_dest")

    assert_raise ArgumentError, ~r/unsafe entry path/, fn ->
      Pack.extract_hex_tarball!(File.read!(outer), dest)
    end

    refute File.exists?(dest)
    refute File.exists?(Path.join(dir, "evil.txt"))
  end
end
