defmodule GgenIgniter.V27ReleaseManifest do
  @moduledoc """
  Sovereign Ecosystem `v27.1.1` unified release manifest and statutory compliance court.

  Defines the canonical 5-layer architecture, 4 flagship verticals, and zero-custody /
  zero-rent economic invariants (`0%` custody, `0.00%` rent) for the `v27.1.1` release,
  together with fail-closed compliance courts for:

    * **SB 923** — verified data deletion within `<= 45` days.
    * **EU Data Act Art. 29** — zero cloud-switching egress fee (`0.00` EUR).
    * **EU Data Act Art. 34** — in-parallel multi-cloud interoperability (`>= 2` providers, zero interoperability fee, no lock-in barriers).
    * **EU AI Act Annex I** — strict phase separation (`SELECT != CONSTRUCT != DO`).
  """

  @release_version "27.1.1"
  @ecosystem "sovereign_ecosystem"
  @sb923_max_deletion_days 45
  @eu_data_act_max_egress_fee_eur 0.0
  @eu_data_act_art34_min_parallel_providers 2
  @eu_ai_act_annex1_separation "SELECT != CONSTRUCT != DO"
  @max_custody_pct 0.0
  @max_rent_pct 0.0

  @type standing :: :admitted | :refused
  @type refusal_reason :: atom() | {atom(), term()}

  @type layer :: %{
          index: pos_integer(),
          id: atom(),
          name: String.t(),
          repositories: [String.t()],
          pillars: [String.t()],
          standing: :alive | :partial_alive
        }

  @type vertical :: %{
          id: atom(),
          name: String.t(),
          layers_required: [atom()],
          custody_pct: float(),
          rent_pct: float()
        }

  @type invariants :: %{
          custody_pct: float(),
          rent_pct: float(),
          sb923_max_deletion_days: pos_integer(),
          eu_data_act_art29_max_egress_fee_eur: float(),
          eu_data_act_art34_min_parallel_providers: pos_integer(),
          eu_ai_act_annex1_separation: String.t()
        }

  @type manifest :: %{
          version: String.t(),
          ecosystem: String.t(),
          layers: [layer()],
          verticals: [vertical()],
          invariants: invariants(),
          digest: String.t()
        }

  @layers [
    %{
      index: 1,
      id: :cryptographic_receipt_substrate,
      name: "Cryptographic & PQC Receipt Substrate",
      repositories: ["cgap"],
      pillars: ["FIPS 203 ML-KEM-768", "FIPS 204 ML-DSA-65", "PQC forensic receipts"],
      standing: :alive
    },
    %{
      index: 2,
      id: :ontology_manufacture,
      name: "Semantic Ontology & Code Manufacture",
      repositories: ["ggen", "ggen_igniter"],
      pillars: ["ash_r2rml O* policy bridge", "EphemeralProjection", "v27.1.1 release manifest"],
      standing: :alive
    },
    %{
      index: 3,
      id: :graphlaw_policy_enforcement,
      name: "GraphLaw & SQLRDF-17 Policy Enforcement",
      repositories: ["ash_graphlaw", "ash_r2rml"],
      pillars: ["SQLRDF-17 raw SQL refusal", "sql-ast.ttl Turtle AST admission"],
      standing: :alive
    },
    %{
      index: 4,
      id: :tenant_authority_state,
      name: "Multi-Tenant Agent Authority & Durable State",
      repositories: ["ash_a2a", "ash_pplan"],
      pillars: ["TenantLaw isolation", "fail-closed Authority.PEP", ":gen_statem 4-tuple mirror"],
      standing: :alive
    },
    %{
      index: 5,
      id: :sovereign_cloud_parity,
      name: "Sovereign Offline Cloud Parity & FFB Shims",
      repositories: ["smalt"],
      pillars: ["10 Azure cloud offline parity", "7 @fnox/* FFB shims"],
      standing: :alive
    }
  ]

  @verticals [
    %{
      id: :sovereign_finance,
      name: "Sovereign Finance & Settlement",
      layers_required: [
        :cryptographic_receipt_substrate,
        :ontology_manufacture,
        :graphlaw_policy_enforcement,
        :tenant_authority_state,
        :sovereign_cloud_parity
      ],
      custody_pct: 0.0,
      rent_pct: 0.0
    },
    %{
      id: :sovereign_healthcare,
      name: "Sovereign Healthcare & Clinical Records",
      layers_required: [
        :cryptographic_receipt_substrate,
        :ontology_manufacture,
        :graphlaw_policy_enforcement,
        :tenant_authority_state,
        :sovereign_cloud_parity
      ],
      custody_pct: 0.0,
      rent_pct: 0.0
    },
    %{
      id: :sovereign_legal_compliance,
      name: "Sovereign Legal & Statutory Compliance",
      layers_required: [
        :cryptographic_receipt_substrate,
        :ontology_manufacture,
        :graphlaw_policy_enforcement,
        :tenant_authority_state
      ],
      custody_pct: 0.0,
      rent_pct: 0.0
    },
    %{
      id: :sovereign_cloud_infrastructure,
      name: "Sovereign Cloud & Edge Infrastructure",
      layers_required: [
        :cryptographic_receipt_substrate,
        :ontology_manufacture,
        :tenant_authority_state,
        :sovereign_cloud_parity
      ],
      custody_pct: 0.0,
      rent_pct: 0.0
    }
  ]

  @doc "Returns the release version string (`\"27.1.1\"`)."
  @spec release_version() :: String.t()
  def release_version, do: @release_version

  @doc "Returns the 5 canonical layers of the Sovereign Ecosystem `v27.1.1` release."
  @spec layers() :: [layer()]
  def layers, do: @layers

  @doc "Returns the 4 flagship verticals of the Sovereign Ecosystem `v27.1.1` release."
  @spec verticals() :: [vertical()]
  def verticals, do: @verticals

  @doc "Returns the canonical economic and statutory invariants."
  @spec invariants() :: invariants()
  def invariants do
    %{
      custody_pct: @max_custody_pct,
      rent_pct: @max_rent_pct,
      sb923_max_deletion_days: @sb923_max_deletion_days,
      eu_data_act_art29_max_egress_fee_eur: @eu_data_act_max_egress_fee_eur,
      eu_data_act_art34_min_parallel_providers: @eu_data_act_art34_min_parallel_providers,
      eu_ai_act_annex1_separation: @eu_ai_act_annex1_separation
    }
  end

  @doc """
  Returns the unified `v27.1.1` release manifest with a deterministic SHA-256 digest.
  """
  @spec manifest() :: manifest()
  def manifest do
    body = %{
      version: @release_version,
      ecosystem: @ecosystem,
      layers: @layers,
      verticals: @verticals,
      invariants: invariants()
    }

    Map.put(body, :digest, compute_digest(body))
  end

  @doc """
  Verifies the `0%` custody and `0.00%` rent invariants on a manifest or claim map.

  Fail-closed: missing, non-numeric, negative, or non-zero values are refused.
  """
  @spec verify_invariants(map()) ::
          {:ok, %{standing: :admitted, custody_pct: float(), rent_pct: float()}}
          | {:error, {:refused, :invariants, [refusal_reason()]}}
  def verify_invariants(%{invariants: inv, verticals: verticals})
      when is_map(inv) and is_list(verticals) do
    inv_errors = check_zero_rates(inv)

    vertical_errors =
      Enum.flat_map(verticals, fn vertical ->
        case check_zero_rates(vertical) do
          [] -> []
          errs -> Enum.map(errs, fn err -> {:vertical, Map.get(vertical, :id), err} end)
        end
      end)

    case inv_errors ++ vertical_errors do
      [] ->
        {:ok, %{standing: :admitted, custody_pct: 0.0, rent_pct: 0.0}}

      reasons ->
        {:error, {:refused, :invariants, reasons}}
    end
  end

  def verify_invariants(claim) when is_map(claim) do
    case check_zero_rates(claim) do
      [] ->
        {:ok, %{standing: :admitted, custody_pct: 0.0, rent_pct: 0.0}}

      reasons ->
        {:error, {:refused, :invariants, reasons}}
    end
  end

  def verify_invariants(_invalid) do
    {:error, {:refused, :invariants, [:invalid_claim_shape]}}
  end

  @doc """
  SB 923 compliance court: verifies data deletion within `<= 45` calendar days.

  Accepts either:
    * `%{deletion_days: integer(), verified_erasure: true}`
    * `%{requested_at: Date.t() | DateTime.t(), deleted_at: Date.t() | DateTime.t(), verified_erasure: true}`
  """
  @spec evaluate_sb923(map()) ::
          {:ok,
           %{
             court: :sb923,
             standing: :admitted,
             deletion_days: non_neg_integer(),
             max_days: pos_integer(),
             verified_erasure: true
           }}
          | {:error, {:refused, :sb923, [refusal_reason()]}}
  def evaluate_sb923(claim) when is_map(claim) do
    days_result = extract_deletion_days(claim)
    erasure_ok? = Map.get(claim, :verified_erasure) === true

    reasons =
      []
      |> maybe_add_reason(not erasure_ok?, :unverified_erasure)
      |> add_days_reasons(days_result)

    case {reasons, days_result} do
      {[], {:ok, days}} ->
        {:ok,
         %{
           court: :sb923,
           standing: :admitted,
           deletion_days: days,
           max_days: @sb923_max_deletion_days,
           verified_erasure: true
         }}

      {errs, _} ->
        {:error, {:refused, :sb923, Enum.reverse(errs)}}
    end
  end

  def evaluate_sb923(_invalid) do
    {:error, {:refused, :sb923, [:invalid_claim_shape]}}
  end

  @doc """
  EU Data Act Art. 29 compliance court: verifies zero cloud-switching egress fee (`0.00` EUR)
  and unobstructed data portability.

  Accepts a map containing `:egress_fee_eur` (must be `0` or `0.0`), optional
  `:switching_fee_eur` (defaults to `0.0`, must be `0` or `0.0`), and optional
  `:data_portability_blocked` (must not be `true`).
  """
  @spec evaluate_eu_data_act_art29(map()) ::
          {:ok,
           %{
             court: :eu_data_act_art29,
             standing: :admitted,
             egress_fee_eur: float(),
             switching_fee_eur: float()
           }}
          | {:error, {:refused, :eu_data_act_art29, [refusal_reason()]}}
  def evaluate_eu_data_act_art29(claim) when is_map(claim) do
    egress_fee = Map.get(claim, :egress_fee_eur)
    switching_fee = Map.get(claim, :switching_fee_eur, 0.0)
    portability_blocked? = Map.get(claim, :data_portability_blocked, false) === true

    reasons =
      []
      |> validate_zero_fee(:egress_fee_eur, egress_fee)
      |> validate_zero_fee(:switching_fee_eur, switching_fee)
      |> maybe_add_reason(portability_blocked?, :data_portability_blocked)

    case reasons do
      [] ->
        {:ok,
         %{
           court: :eu_data_act_art29,
           standing: :admitted,
           egress_fee_eur: 0.0,
           switching_fee_eur: 0.0
         }}

      errs ->
        {:error, {:refused, :eu_data_act_art29, Enum.reverse(errs)}}
    end
  end

  def evaluate_eu_data_act_art29(_invalid) do
    {:error, {:refused, :eu_data_act_art29, [:invalid_claim_shape]}}
  end

  @doc """
  EU Data Act Art. 34 compliance court: verifies in-parallel multi-cloud interoperability.

  Fail-closed: requires `in_parallel_enabled: true`, at least 2 distinct non-empty
  `:parallel_providers`, zero `:interoperability_fee_eur` (defaults to `0.0`), and
  `:lock_in_barriers_present` not `true`.
  """
  @spec evaluate_eu_data_act_art34(map()) ::
          {:ok,
           %{
             court: :eu_data_act_art34,
             standing: :admitted,
             parallel_providers: [atom() | String.t()],
             in_parallel_enabled: true,
             interoperability_fee_eur: float()
           }}
          | {:error, {:refused, :eu_data_act_art34, [refusal_reason()]}}
  def evaluate_eu_data_act_art34(claim) when is_map(claim) do
    providers = Map.get(claim, :parallel_providers)
    in_parallel_ok? = Map.get(claim, :in_parallel_enabled) === true
    interop_fee = Map.get(claim, :interoperability_fee_eur, 0.0)
    barriers_present? = Map.get(claim, :lock_in_barriers_present, false) === true

    {provider_errors, valid_providers} = validate_parallel_providers(providers)

    reasons =
      []
      |> maybe_add_reason(not in_parallel_ok?, :in_parallel_not_enabled)
      |> Kernel.++(provider_errors)
      |> validate_zero_fee(:interoperability_fee_eur, interop_fee)
      |> maybe_add_reason(barriers_present?, :lock_in_barriers_present)

    case reasons do
      [] ->
        {:ok,
         %{
           court: :eu_data_act_art34,
           standing: :admitted,
           parallel_providers: valid_providers,
           in_parallel_enabled: true,
           interoperability_fee_eur: 0.0
         }}

      errs ->
        {:error, {:refused, :eu_data_act_art34, Enum.reverse(errs)}}
    end
  end

  def evaluate_eu_data_act_art34(_invalid) do
    {:error, {:refused, :eu_data_act_art34, [:invalid_claim_shape]}}
  end

  @doc """
  EU AI Act Annex I compliance court: verifies strict `SELECT != CONSTRUCT != DO`
  authority phase separation.

  Fail-closed: requires distinct, non-empty actor identifiers for `:select`, `:construct`,
  and `:do`, and refuses `:unreceipted_actuation == true`.
  """
  @spec evaluate_eu_ai_act_annex1(map()) ::
          {:ok,
           %{
             court: :eu_ai_act_annex1,
             standing: :admitted,
             select: atom() | String.t(),
             construct: atom() | String.t(),
             do: atom() | String.t(),
             separation_invariant: String.t()
           }}
          | {:error, {:refused, :eu_ai_act_annex1, [refusal_reason()]}}
  def evaluate_eu_ai_act_annex1(claim) when is_map(claim) do
    select_actor = Map.get(claim, :select)
    construct_actor = Map.get(claim, :construct)
    do_actor = Map.get(claim, :do)
    unreceipted? = Map.get(claim, :unreceipted_actuation, false) === true

    reasons =
      []
      |> validate_phase_actor(:select, select_actor)
      |> validate_phase_actor(:construct, construct_actor)
      |> validate_phase_actor(:do, do_actor)
      |> check_phase_separation(select_actor, construct_actor, do_actor)
      |> maybe_add_reason(unreceipted?, :unreceipted_actuation)

    case reasons do
      [] ->
        {:ok,
         %{
           court: :eu_ai_act_annex1,
           standing: :admitted,
           select: select_actor,
           construct: construct_actor,
           do: do_actor,
           separation_invariant: @eu_ai_act_annex1_separation
         }}

      errs ->
        {:error, {:refused, :eu_ai_act_annex1, Enum.reverse(errs)}}
    end
  end

  def evaluate_eu_ai_act_annex1(_invalid) do
    {:error, {:refused, :eu_ai_act_annex1, [:invalid_claim_shape]}}
  end

  @doc """
  Runs the full `v27.1.1` compliance court across economic invariants (`0%` custody,
  `0.00%` rent), SB 923 (45-day deletion), EU Data Act Art. 29 (zero egress fee),
  and—when present in the bundle—EU Data Act Art. 34 (in-parallel multi-cloud) and
  EU AI Act Annex I (`SELECT != CONSTRUCT != DO`).
  """
  @spec evaluate_compliance_court(map()) ::
          {:ok, map()} | {:error, {:refused, :compliance_court, map()}}
  def evaluate_compliance_court(bundle) when is_map(bundle) do
    inv_claim = Map.get(bundle, :invariants, manifest())
    sb923_claim = Map.get(bundle, :sb923)
    eu_claim = Map.get(bundle, :eu_data_act_art29)

    inv_res = verify_invariants(inv_claim)
    sb923_res = evaluate_sb923(sb923_claim)
    eu_res = evaluate_eu_data_act_art29(eu_claim)

    m = manifest()

    checks =
      %{
        invariants: inv_res,
        sb923: sb923_res,
        eu_data_act_art29: eu_res
      }
      |> maybe_put_check(bundle, :eu_data_act_art34, &evaluate_eu_data_act_art34/1)
      |> maybe_put_check(bundle, :eu_ai_act_annex1, &evaluate_eu_ai_act_annex1/1)

    refusals =
      Enum.reduce(checks, [], fn
        {_k, {:ok, _}}, acc -> acc
        {k, {:error, {:refused, _court, reasons}}}, acc -> [{k, reasons} | acc]
      end)
      |> Enum.reverse()

    verdict = %{
      manifest_version: m.version,
      manifest_digest: m.digest,
      standing: if(refusals == [], do: :admitted, else: :refused),
      checks: checks,
      refusals: refusals
    }

    if refusals == [] do
      {:ok, verdict}
    else
      {:error, {:refused, :compliance_court, verdict}}
    end
  end

  def evaluate_compliance_court(_invalid) do
    {:error, {:refused, :compliance_court, %{standing: :refused, refusals: [:invalid_bundle]}}}
  end

  # -- Private helpers --

  defp check_zero_rates(map) do
    []
    |> validate_zero_rate(:custody_pct, Map.get(map, :custody_pct))
    |> validate_zero_rate(:rent_pct, Map.get(map, :rent_pct))
    |> Enum.reverse()
  end

  defp validate_zero_rate(acc, field, value) when is_number(value) do
    if value == 0 do
      acc
    else
      [{:nonzero_invariant, field, value} | acc]
    end
  end

  defp validate_zero_rate(acc, field, nil), do: [{:missing_invariant, field} | acc]
  defp validate_zero_rate(acc, field, other), do: [{:invalid_invariant, field, other} | acc]

  defp validate_zero_fee(acc, field, value) when is_number(value) do
    if value == 0 do
      acc
    else
      [{:nonzero_fee, field, value} | acc]
    end
  end

  defp validate_zero_fee(acc, field, nil), do: [{:missing_fee, field} | acc]
  defp validate_zero_fee(acc, field, other), do: [{:invalid_fee, field, other} | acc]

  defp extract_deletion_days(%{deletion_days: days}) when is_integer(days), do: {:ok, days}

  defp extract_deletion_days(%{requested_at: %Date{} = req, deleted_at: %Date{} = del}) do
    {:ok, Date.diff(del, req)}
  end

  defp extract_deletion_days(%{requested_at: %DateTime{} = req, deleted_at: %DateTime{} = del}) do
    diff_seconds = DateTime.diff(del, req, :second)

    if diff_seconds < 0 do
      {:ok, -1}
    else
      # Ceiling to full calendar days so 45 days + 1 second exceeds the 45-day ceiling.
      days = div(diff_seconds + 86_399, 86_400)
      {:ok, days}
    end
  end

  defp extract_deletion_days(_), do: {:error, :missing_or_invalid_deletion_window}

  defp add_days_reasons(acc, {:error, reason}), do: [reason | acc]

  defp add_days_reasons(acc, {:ok, days}) when days < 0 do
    [{:negative_deletion_window, days} | acc]
  end

  defp add_days_reasons(acc, {:ok, days}) when days > @sb923_max_deletion_days do
    [{:exceeds_sb923_45_day_limit, days} | acc]
  end

  defp add_days_reasons(acc, {:ok, _days}), do: acc

  defp maybe_add_reason(acc, true, reason), do: [reason | acc]
  defp maybe_add_reason(acc, false, _reason), do: acc

  defp maybe_put_check(checks, bundle, key, evaluator) do
    if Map.has_key?(bundle, key) do
      Map.put(checks, key, evaluator.(Map.get(bundle, key)))
    else
      checks
    end
  end

  defp validate_parallel_providers(nil), do: {[:missing_parallel_providers], []}

  defp validate_parallel_providers(providers) when is_list(providers) do
    valid =
      providers
      |> Enum.filter(&valid_identifier?/1)
      |> Enum.uniq()

    cond do
      length(valid) != length(providers) ->
        {[:invalid_or_duplicate_parallel_providers], valid}

      length(valid) < @eu_data_act_art34_min_parallel_providers ->
        {[{:insufficient_parallel_providers, length(valid)}], valid}

      true ->
        {[], valid}
    end
  end

  defp validate_parallel_providers(other), do: {[{:invalid_parallel_providers, other}], []}

  defp validate_phase_actor(acc, phase, nil), do: [{:missing_phase_actor, phase} | acc]

  defp validate_phase_actor(acc, phase, actor) do
    if valid_identifier?(actor) do
      acc
    else
      [{:invalid_phase_actor, phase, actor} | acc]
    end
  end

  defp check_phase_separation(acc, select_actor, construct_actor, do_actor) do
    acc
    |> maybe_add_collision(:select, :construct, select_actor, construct_actor)
    |> maybe_add_collision(:construct, :do, construct_actor, do_actor)
    |> maybe_add_collision(:select, :do, select_actor, do_actor)
  end

  defp maybe_add_collision(acc, phase_a, phase_b, actor_a, actor_b) do
    if valid_identifier?(actor_a) and valid_identifier?(actor_b) and actor_a == actor_b do
      [{:phase_collision, phase_a, phase_b, actor_a} | acc]
    else
      acc
    end
  end

  defp valid_identifier?(v) when is_atom(v) and v not in [nil, true, false], do: true
  defp valid_identifier?(v) when is_binary(v), do: String.trim(v) != ""
  defp valid_identifier?(_), do: false

  defp compute_digest(term) do
    term
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
