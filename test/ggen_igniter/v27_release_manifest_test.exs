defmodule GgenIgniter.V27ReleaseManifestTest do
  use ExUnit.Case, async: true

  alias GgenIgniter.UnderwriterCourt
  alias GgenIgniter.V27ReleaseManifest

  describe "unified v27.1.1 release manifest" do
    test "exposes version 27.1.1 with 5 layers, 4 flagship verticals, and deterministic digest" do
      manifest = V27ReleaseManifest.manifest()

      assert manifest.version == "27.1.1"
      assert V27ReleaseManifest.release_version() == "27.1.1"
      assert manifest.ecosystem == "sovereign_ecosystem"
      assert length(manifest.layers) == 5
      assert Enum.map(manifest.layers, & &1.index) == [1, 2, 3, 4, 5]
      assert length(manifest.verticals) == 4
      assert byte_size(manifest.digest) == 64
      assert manifest.digest == V27ReleaseManifest.manifest().digest
    end

    test "every vertical references only declared layer IDs and satisfies 0% custody / 0.00% rent" do
      manifest = V27ReleaseManifest.manifest()
      layer_ids = MapSet.new(manifest.layers, & &1.id)

      for vertical <- manifest.verticals do
        assert vertical.custody_pct == 0.0
        assert vertical.rent_pct == 0.0
        assert Enum.all?(vertical.layers_required, &MapSet.member?(layer_ids, &1))
      end

      assert {:ok, %{standing: :admitted, custody_pct: +0.0, rent_pct: +0.0}} =
               V27ReleaseManifest.verify_invariants(manifest)
    end
  end

  describe "0% custody / 0.00% rent invariant verification" do
    test "admits exact zero custody and zero rent" do
      assert {:ok, %{standing: :admitted, custody_pct: +0.0, rent_pct: +0.0}} =
               V27ReleaseManifest.verify_invariants(%{custody_pct: 0, rent_pct: 0.0})
    end

    test "refuses non-zero custody or non-zero rent" do
      assert {:error, {:refused, :invariants, reasons}} =
               V27ReleaseManifest.verify_invariants(%{custody_pct: 0.01, rent_pct: 2.5})

      assert {:nonzero_invariant, :custody_pct, 0.01} in reasons
      assert {:nonzero_invariant, :rent_pct, 2.5} in reasons
    end

    test "refuses missing invariants fail-closed" do
      assert {:error, {:refused, :invariants, reasons}} =
               V27ReleaseManifest.verify_invariants(%{})

      assert {:missing_invariant, :custody_pct} in reasons
      assert {:missing_invariant, :rent_pct} in reasons
    end
  end

  describe "SB 923 (45-day deletion) compliance court" do
    test "admits verified deletion at the 45-day boundary" do
      assert {:ok,
              %{
                court: :sb923,
                standing: :admitted,
                deletion_days: 45,
                max_days: 45,
                verified_erasure: true
              }} =
               V27ReleaseManifest.evaluate_sb923(%{
                 deletion_days: 45,
                 verified_erasure: true
               })
    end

    test "admits verified deletion computed from Date and DateTime timestamps" do
      assert {:ok, %{standing: :admitted, deletion_days: 30}} =
               V27ReleaseManifest.evaluate_sb923(%{
                 requested_at: ~D[2026-01-01],
                 deleted_at: ~D[2026-01-31],
                 verified_erasure: true
               })

      assert {:ok, %{standing: :admitted, deletion_days: 45}} =
               V27ReleaseManifest.evaluate_sb923(%{
                 requested_at: ~U[2026-01-01 00:00:00Z],
                 deleted_at: ~U[2026-02-15 00:00:00Z],
                 verified_erasure: true
               })
    end

    test "refuses deletion exceeding 45 days (including by 1 second)" do
      assert {:error, {:refused, :sb923, [{:exceeds_sb923_45_day_limit, 46}]}} =
               V27ReleaseManifest.evaluate_sb923(%{
                 deletion_days: 46,
                 verified_erasure: true
               })

      assert {:error, {:refused, :sb923, [{:exceeds_sb923_45_day_limit, 46}]}} =
               V27ReleaseManifest.evaluate_sb923(%{
                 requested_at: ~U[2026-01-01 00:00:00Z],
                 deleted_at: ~U[2026-02-15 00:00:01Z],
                 verified_erasure: true
               })
    end

    test "refuses unverified erasure and negative deletion windows" do
      assert {:error, {:refused, :sb923, reasons}} =
               V27ReleaseManifest.evaluate_sb923(%{
                 deletion_days: -1,
                 verified_erasure: false
               })

      assert :unverified_erasure in reasons
      assert {:negative_deletion_window, -1} in reasons
    end
  end

  describe "EU Data Act Art. 29 (zero cloud-switching egress fee) compliance court" do
    test "admits zero egress fee and zero switching fee" do
      assert {:ok,
              %{
                court: :eu_data_act_art29,
                standing: :admitted,
                egress_fee_eur: +0.0,
                switching_fee_eur: +0.0
              }} =
               V27ReleaseManifest.evaluate_eu_data_act_art29(%{
                 egress_fee_eur: 0.0,
                 switching_fee_eur: 0
               })
    end

    test "refuses non-zero egress fee, non-zero switching fee, or blocked portability" do
      assert {:error, {:refused, :eu_data_act_art29, reasons}} =
               V27ReleaseManifest.evaluate_eu_data_act_art29(%{
                 egress_fee_eur: 0.09,
                 switching_fee_eur: 15.0,
                 data_portability_blocked: true
               })

      assert {:nonzero_fee, :egress_fee_eur, 0.09} in reasons
      assert {:nonzero_fee, :switching_fee_eur, 15.0} in reasons
      assert :data_portability_blocked in reasons
    end

    test "refuses missing egress_fee_eur fail-closed" do
      assert {:error, {:refused, :eu_data_act_art29, [{:missing_fee, :egress_fee_eur}]}} =
               V27ReleaseManifest.evaluate_eu_data_act_art29(%{})
    end
  end

  describe "EU Data Act Art. 34 (in-parallel multi-cloud) compliance court" do
    test "admits in-parallel multi-cloud with >= 2 distinct providers and zero interoperability fee" do
      assert {:ok,
              %{
                court: :eu_data_act_art34,
                standing: :admitted,
                parallel_providers: [:azure, :hetzner],
                in_parallel_enabled: true,
                interoperability_fee_eur: +0.0
              }} =
               V27ReleaseManifest.evaluate_eu_data_act_art34(%{
                 parallel_providers: [:azure, :hetzner],
                 in_parallel_enabled: true,
                 interoperability_fee_eur: 0.0
               })
    end

    test "refuses single provider, duplicate providers, disabled in-parallel, nonzero fee, or lock-in barriers" do
      assert {:error, {:refused, :eu_data_act_art34, reasons}} =
               V27ReleaseManifest.evaluate_eu_data_act_art34(%{
                 parallel_providers: [:azure],
                 in_parallel_enabled: false,
                 interoperability_fee_eur: 4.5,
                 lock_in_barriers_present: true
               })

      assert :in_parallel_not_enabled in reasons
      assert {:insufficient_parallel_providers, 1} in reasons
      assert {:nonzero_fee, :interoperability_fee_eur, 4.5} in reasons
      assert :lock_in_barriers_present in reasons

      assert {:error, {:refused, :eu_data_act_art34, dup_reasons}} =
               V27ReleaseManifest.evaluate_eu_data_act_art34(%{
                 parallel_providers: [:azure, :azure],
                 in_parallel_enabled: true
               })

      assert :invalid_or_duplicate_parallel_providers in dup_reasons
    end

    test "refuses missing fields fail-closed" do
      assert {:error, {:refused, :eu_data_act_art34, reasons}} =
               V27ReleaseManifest.evaluate_eu_data_act_art34(%{})

      assert :in_parallel_not_enabled in reasons
      assert :missing_parallel_providers in reasons
    end
  end

  describe "EU AI Act Annex I (SELECT != CONSTRUCT != DO) compliance court" do
    test "admits pairwise distinct SELECT, CONSTRUCT, and DO actors" do
      assert {:ok,
              %{
                court: :eu_ai_act_annex1,
                standing: :admitted,
                select: :planner_agent,
                construct: :ggen_compiler,
                do: :brce_actuator,
                separation_invariant: "SELECT != CONSTRUCT != DO"
              }} =
               V27ReleaseManifest.evaluate_eu_ai_act_annex1(%{
                 select: :planner_agent,
                 construct: :ggen_compiler,
                 do: :brce_actuator
               })
    end

    test "refuses phase collisions and unreceipted actuation" do
      assert {:error, {:refused, :eu_ai_act_annex1, reasons}} =
               V27ReleaseManifest.evaluate_eu_ai_act_annex1(%{
                 select: :same_agent,
                 construct: :same_agent,
                 do: :same_agent,
                 unreceipted_actuation: true
               })

      assert {:phase_collision, :select, :construct, :same_agent} in reasons
      assert {:phase_collision, :construct, :do, :same_agent} in reasons
      assert {:phase_collision, :select, :do, :same_agent} in reasons
      assert :unreceipted_actuation in reasons
    end

    test "refuses missing or empty phase actors fail-closed" do
      assert {:error, {:refused, :eu_ai_act_annex1, reasons}} =
               V27ReleaseManifest.evaluate_eu_ai_act_annex1(%{select: "  "})

      assert {:invalid_phase_actor, :select, "  "} in reasons
      assert {:missing_phase_actor, :construct} in reasons
      assert {:missing_phase_actor, :do} in reasons
    end
  end

  describe "unified compliance court" do
    test "admits a fully compliant v27.1.1 bundle" do
      assert {:ok, verdict} =
               V27ReleaseManifest.evaluate_compliance_court(%{
                 sb923: %{deletion_days: 14, verified_erasure: true},
                 eu_data_act_art29: %{egress_fee_eur: 0.0},
                 eu_data_act_art34: %{
                   parallel_providers: [:azure, :smalt_edge],
                   in_parallel_enabled: true
                 },
                 eu_ai_act_annex1: %{
                   select: :planner,
                   construct: :compiler,
                   do: :actuator
                 }
               })

      assert verdict.standing == :admitted
      assert verdict.manifest_version == "27.1.1"
      assert verdict.refusals == []
      assert {:ok, %{court: :eu_data_act_art34}} = verdict.checks.eu_data_act_art34
      assert {:ok, %{court: :eu_ai_act_annex1}} = verdict.checks.eu_ai_act_annex1
    end

    test "refuses a bundle when any statutory court or invariant fails" do
      assert {:error, {:refused, :compliance_court, verdict}} =
               V27ReleaseManifest.evaluate_compliance_court(%{
                 invariants: %{custody_pct: 5.0, rent_pct: 0.0},
                 sb923: %{deletion_days: 60, verified_erasure: true},
                 eu_data_act_art29: %{egress_fee_eur: 1.0},
                 eu_data_act_art34: %{parallel_providers: [:azure], in_parallel_enabled: false},
                 eu_ai_act_annex1: %{select: :agent, construct: :agent, do: :actuator}
               })

      assert verdict.standing == :refused
      assert Keyword.has_key?(verdict.refusals, :invariants)
      assert Keyword.has_key?(verdict.refusals, :sb923)
      assert Keyword.has_key?(verdict.refusals, :eu_data_act_art29)
      assert Keyword.has_key?(verdict.refusals, :eu_data_act_art34)
      assert Keyword.has_key?(verdict.refusals, :eu_ai_act_annex1)
    end
  end

  describe "UnderwriterCourt + V27ReleaseManifest integration" do
    test "seals and verifies a 736-byte PCCf witness envelope bound to an admitted v27.1.1 compliance verdict" do
      manifest = V27ReleaseManifest.manifest()

      assert {:ok, verdict} =
               V27ReleaseManifest.evaluate_compliance_court(%{
                 invariants: manifest,
                 sb923: %{deletion_days: 30, verified_erasure: true},
                 eu_data_act_art29: %{egress_fee_eur: 0.0, switching_fee_eur: 0.0}
               })

      assert verdict.standing == :admitted
      assert verdict.manifest_digest == manifest.digest
      assert {:ok, 736} = UnderwriterCourt.pccf_len()

      digest_bytes = Base.decode16!(verdict.manifest_digest, case: :lower)
      assert byte_size(digest_bytes) == 32

      header =
        <<27_1_1::little-unsigned-64>> <>
          binary_part(digest_bytes, 0, 16) <>
          digest_bytes <>
          <<0::little-unsigned-64>>

      raw_envelope = header <> :binary.copy(<<0xB3>>, 672)
      assert byte_size(raw_envelope) == 736

      assert {:ok, sealed} = UnderwriterCourt.seal(raw_envelope)
      assert byte_size(sealed) == 736
      assert "ALIVE" == UnderwriterCourt.verify(sealed)
      assert {:ok, "ALIVE"} == UnderwriterCourt.verify_detailed(sealed)

      # Anti-vacuity: flipping 1 bit in the manifest-bound witness flips standing to REFUSED.
      <<prefix::binary-size(24), byte, rest::binary>> = sealed
      tampered = <<prefix::binary, Bitwise.bxor(byte, 0x01), rest::binary>>
      assert "REFUSED" == UnderwriterCourt.verify(tampered)

      assert {:error, {"REFUSED", {:wasm_refused, 736}}} ==
               UnderwriterCourt.verify_detailed(tampered)
    end
  end
end
