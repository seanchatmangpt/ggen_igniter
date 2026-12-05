defmodule Mix.Tasks.Pm4pytestTest do
  # Chicago: asserts on final state (exit tuple) of the real Mix task. No mocks.
  use ExUnit.Case, async: false
  @moduletag :integration

  @env_var "PM4PYTEST_BIN"

  setup do
    on_exit(fn -> System.delete_env(@env_var) end)
    :ok
  end

  test "refuses with exit 2 when PM4PYTEST_BIN points at a missing file" do
    System.put_env(@env_var, "/nonexistent/pm4pytest")

    ExUnit.CaptureIO.capture_io(:stderr, fn ->
      assert catch_exit(Mix.Task.rerun("pm4pytest", ["check-conformance"])) == {:shutdown, 2}
    end)

    ExUnit.CaptureIO.capture_io(:stderr, fn ->
      assert catch_exit(Mix.Task.rerun("pm4pytest", [])) == {:shutdown, 2}
    end)
  end
end
