defmodule GgenIgniter.SemanticJiraCliInvalidFlagsTest do
  @moduledoc "Chicago-style: real `Cli.invalid_flags/2` fed real `OptionParser` output."
  use ExUnit.Case, async: true

  alias GgenIgniter.SemanticJira.Cli

  describe "invalid_flags/2" do
    test "shapes OptionParser invalid pairs and leftover args" do
      {_parsed, rest, invalid} =
        OptionParser.parse(["--bogus", "--ledger", "x", "stray"], strict: [ledger: :string])

      assert Cli.invalid_flags(invalid, rest) == %{
               "status" => "invalid_invocation",
               "reason" => "unknown_or_malformed_flags",
               "invalid" => ["--bogus"],
               "unexpected" => ["stray"]
             }
    end

    test "empty inputs" do
      assert %{"invalid" => [], "unexpected" => []} = Cli.invalid_flags([], [])
    end

    test "value-carrying pairs render as strings and result is JSON-encodable" do
      result = Cli.invalid_flags([{"--n", "3"}], [])
      assert result["invalid"] == ["--n=3"]
      assert {:ok, _} = Jason.encode(result)
    end
  end
end
