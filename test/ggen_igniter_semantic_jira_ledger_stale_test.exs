defmodule GgenIgniterSemanticJiraLedgerStaleTest do
  use ExUnit.Case, async: false

  alias GgenIgniter.SemanticJira.TransitionLog

  @old {{2020, 1, 1}, {0, 0, 0}}

  setup do
    root =
      Path.join(System.tmp_dir!(), "sj-ledger-stale-#{System.unique_integer([:positive])}")

    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf(root) end)
    {:ok, root: root}
  end

  defp event(n), do: %{"kind" => "standing_transition_event", "identity" => "wo-#{n}"}

  # The digest `append/3` will stamp on an empty ledger (epoch 0).
  defp stamped_digest(event),
    do: TransitionLog.event_digest(Map.put(event, "epoch", 0))

  defp claim_path(dir, digest),
    do: Path.join(dir, "digest-#{String.slice(digest, 7, 64)}.claim")

  test "fresh orphan digest claim refuses with stale_claim, never {:ok, nil, _}", %{root: root} do
    dir = Path.join(root, "dirledger")
    File.mkdir_p!(dir)
    ev = event(1)
    File.write!(claim_path(dir, stamped_digest(ev)), "")

    result = TransitionLog.append(dir, ev)
    assert {:error, {:stale_claim, digest}} = result
    assert digest == stamped_digest(ev)
  end

  test "claim older than the stale window is reaped and the append succeeds", %{root: root} do
    dir = Path.join(root, "dirledger")
    File.mkdir_p!(dir)
    ev = event(2)
    claim = claim_path(dir, stamped_digest(ev))
    File.write!(claim, "")
    File.touch!(claim, @old)

    assert {:ok, stamped, :appended} = TransitionLog.append(dir, ev)
    assert stamped["identity"] == "wo-2"
    assert [%{"identity" => "wo-2"}] = TransitionLog.read(dir)
  end

  test "stale file-ledger lock is reaped and append succeeds", %{root: root} do
    path = Path.join(root, "ledger.ndjson")
    lock = path <> ".lock"
    File.write!(lock, "99999 0\n")
    File.touch!(lock, @old)

    assert {:ok, _stamped, :appended} = TransitionLog.append(path, event(3))
    assert [%{"identity" => "wo-3"}] = TransitionLog.read(path)
    refute File.exists?(lock)
  end

  test "fresh file-ledger lock is still refused", %{root: root} do
    path = Path.join(root, "ledger.ndjson")
    lock = path <> ".lock"
    File.write!(lock, "#{System.pid()} #{System.os_time(:millisecond)}\n")

    assert {:error, {:ledger_locked, ^lock}} = TransitionLog.append(path, event(4))
    assert File.exists?(lock)
    assert TransitionLog.read(path) == []
  end
end
