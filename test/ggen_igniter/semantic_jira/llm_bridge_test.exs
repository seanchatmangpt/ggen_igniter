defmodule GgenIgniter.SemanticJira.LlmBridgeTest do
  use ExUnit.Case, async: true

  alias GgenIgniter.SemanticJira.LlmBridge

  describe "available?/0" do
    test "reports live collaborator availability map" do
      avail = LlmBridge.available?()
      assert is_boolean(avail.ash_a2a_llm_boundary)
      assert is_boolean(avail.ash_a2a_pplan)
      assert is_boolean(avail.ash_pplan_sj_bridge)
      # ash_a2a is a dev/test dep of ggen_igniter, so LlmBoundary is live here.
      assert avail.ash_a2a_llm_boundary == true
    end
  end

  describe "admit_llm_candidate/3 against live AshA2A.Semantic.LlmBoundary" do
    test "admits clean LLM output strictly as :candidate with :none authority" do
      payload = %{"summary" => "Wire ash_pplan durable run", "files" => ["lib/foo.ex"]}

      assert {:ok, resolution} = LlmBridge.admit_llm_candidate("WO-42", payload)
      assert resolution.standing == :candidate
      assert resolution.authority == :none
    end

    test "structurally refuses LLM output claiming standing or authority" do
      adversarial = %{"summary" => "Done", "standing" => "ALIVE"}

      assert {:error, refusal} = LlmBridge.admit_llm_candidate("WO-43", adversarial)
      assert refusal.standing == "REFUSED"
      assert refusal.broken_term == "mu_on_O"
      assert refusal.hop == "llm_boundary"
      assert refusal.reason.code == :llm_standing_claim_refused
      assert refusal.reason.key == "standing"
    end
  end

  describe "run_llm_work_order/4 end-to-end orchestration" do
    test "fails closed with :unsupported when ash_pplan is not loaded" do
      assert {:error, refusal} =
               LlmBridge.bridge_standing("PARTIAL_ALIVE", sj_bridge: NonExistent.SjBridge)

      assert refusal.standing == "REFUSED"
      assert refusal.hop == "standing_bridge"
      assert refusal.reason == {:unsupported, :ash_pplan}
    end

    test "dispatch_pplan/4 fails closed with :unsupported when pplan_exec is unavailable" do
      assert {:error, refusal} =
               LlmBridge.dispatch_pplan("WO-44", %{text: "execute"}, [],
                 pplan_exec: NonExistent.PPlanExec
               )

      assert refusal.standing == "REFUSED"
      assert refusal.broken_term == "R_missing_authority"
      assert refusal.hop == "pplan_dispatch"
      assert refusal.reason == {:unsupported, :ash_pplan}
    end
  end

  describe "actuate_zcode/2 and run_zcode_work_order/4" do
    test "resolves installed zcode executable" do
      assert is_binary(LlmBridge.zcode_executable())
      assert LlmBridge.available?().zcode_cli == true
    end

    @tag :zcode_live
    test "LIVE end-to-end: real zcode-cli -> real AshA2A.Semantic.LlmBoundary -> real AshPPlan.Standing.SjBridge" do
      assert :ok = LlmBridge.ensure_pplan_loaded()
      assert LlmBridge.available?().ash_pplan_sj_bridge == true

      prompt =
        ~s(Reply with only valid JSON: {"summary":"live semantic jira loop","work_order":"WO-LIVE-E2E"})

      assert {:ok, result} =
               LlmBridge.run_zcode_work_order("WO-LIVE-E2E", prompt, %{text: "execute"},
                 mode: "build",
                 disallowed_tools: ["Bash", "Edit", "Write"],
                 sj_status: "PARTIAL_ALIVE"
               )

      assert is_binary(result.zcode_output["sessionId"])
      assert result.candidate.standing == :candidate
      assert result.candidate.authority == :none
      assert result.standing_bridge.status == "PARTIAL_ALIVE"
      assert result.standing_bridge.standing.value == "PARTIAL_ALIVE"
      assert result.standing_bridge.standing.derived_from =~ "PARTIAL_ALIVE"
    end
  end
end
