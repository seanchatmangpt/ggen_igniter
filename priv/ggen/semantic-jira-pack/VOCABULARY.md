# semantic-jira-pack vocabulary reduction — OSLC CM 3.0 / dcterms / PROV-O

> **Status in this tree: UNSUPPORTED (deferred ontology content).** This document was adopted
> with the WO-03 restore (FRI-T6) WITHOUT the ontology/shape hunks it describes. Present here:
> the closed `@definition_fields` take in `GgenIgniter.SemanticJira` (tested by
> `test/ggen_igniter_semantic_jira_event_sourcing_kernel_test.exs`). NOT present: the
> dual-path `{ a sj:WorkOrder } UNION { a oslc_cm:ChangeRequest }` gate targeting (removed from
> gates 010/020/046/050 by V23-T6R round 2: no pack ontology or shape declares `oslc_cm`
> typing, so a ChangeRequest-only order would pass the gates unchecked by
> `sj:WorkOrderShape`; pinned by the pack test "work-order gates select only SHACL-checked
> sj:WorkOrder nodes"), the dual typing on the canonical work orders, the event-sourcing terms
> (`sj:transitionId`,
> `sj:transitionWorkOrder`, ...), their SHACL shapes, the graph→kernel extraction (the removed
> `GgenIgniter.Crown`), and `test/ggen_igniter_semantic_jira_vocabulary_test.exs`. Every
> "enforced"/"proven" claim below refers to that deferred content, which stays reachable from
> `preserve/v26.9.22/wo-03-wip` (2d1fadb) and is successor `v23:GC-26.9.24` (V23-T6R receipt).
>
> **Update 2026-09-24 (v26.9.24, SJ-002 / ADR-012).** The origin-authority terms ARE present
> in this tree now, and they are residue by the analysis below: `sj:CodeWorkAuthority` (with
> `sj:StrategicObjective` and `sj:GoalCheckpoint` as `rdfs:subClassOf` it), the standalone
> `sj:ProseObservation` class, `sj:originAuthority` (exactly 1 per WorkOrder), optional
> `sj:originObservation`, and `sj:admissionDigest` widened to witness authorities as well
> (for admitted propositions still present exactly when `sj:candidateStanding` is absent),
> enforced by the `sj:WorkOrderOriginShape` / `sj:AdmissionDigestShape` shapes in
> `shapes/work-order.shacl.ttl` and `GgenIgniter.SemanticJira.Authority` (typed ≠ admitted).

Mission: the work/change/provenance semantics of this pack map to PUBLIC
vocabularies — OSLC CM 3.0, Dublin Core Terms (dcterms), and W3C PROV-O.
`sj:` is retained ONLY where an exact public equivalent is absent; every such
retention is residue and is documented below. SHACL
(`shapes/work-order.shacl.ttl`) remains the admission mechanism; nothing in
this document is authority-bearing.

Dispositions used in this document:

- **public-carried** — the fact is dual-asserted: once in public terms, once
  in `sj:` terms, same subject, same value. Admission (gates, SHACL) matches
  either form (dual-path), so a graph asserting a carried fact ONLY via the
  public term admits, and a legacy `sj:`-only graph admits unchanged.
- **residue** — `sj:`-only, no exact public equivalent, with the failed public
  candidates recorded (a near-miss is topology, not permission).
- **deprecated** — retired entirely. Zero this wave (conservative: carried +
  residue over retirement). Candidates are flagged in the residue notes.

<!-- machine-checkable sections: the "Carried (dual-asserted)" and
     "Residue (sj:-only)" tables below are compared against the canonical
     graph by test/ggen_igniter_semantic_jira_vocabulary_test.exs. -->

## Authority citations

- **OSLC CM 3.0** (OASIS, Committee Specification 01):
  - Part 2 Vocabulary — `https://docs.oasis-open-projects.org/oslc-op/cm/v3.0/change-mgt-vocab.html`
    (class `oslc_cm:ChangeRequest`; state vocabulary `oslc_cm:State` with
    individuals Closed/Inprogress/Fixed/Approved/Reviewed/Verified).
  - Part 3 Constraints — `https://docs.oasis-open-projects.org/oslc-op/cm/v3.0/change-mgt-shapes.html`
    §2.1 ChangeRequest shape: `dcterms:identifier` exactly-one, `dcterms:title`
    exactly-one, `dcterms:description` zero-or-one, `dcterms:creator`
    zero-or-many, `dcterms:created` zero-or-one (read-only),
    `oslc:serviceProvider` zero-or-many, `rdf:type` zero-or-many.
  - Part 1 Specification §2.9: `oslc_cm:status` is deprecated;
    `oslc_cm:state` + the state predicates (`oslc_cm:closed`,
    `oslc_cm:inProgress`, `oslc_cm:fixed`, `oslc_cm:approved`,
    `oslc_cm:reviewed`, `oslc_cm:verified`) are preferred.
  - Namespace: `http://open-services.net/ns/cm#` (`oslc_cm:`).
- **dcterms** — DCMI Metadata Terms, `https://www.dublincore.org/specifications/dublin-core/dcmi-terms/`.
  Namespace `http://purl.org/dc/terms/` (`dcterms:`).
- **PROV-O** — W3C Recommendation `https://www.w3.org/TR/prov-o/` (2013-04-30).
  Namespace `http://www.w3.org/ns/prov#` (`prov:`). Key slots used:
  `prov:Activity`, `prov:Entity`, `prov:Agent`, `prov:SoftwareAgent`
  (subclass of `prov:Agent`), `prov:used` (Activity → Entity),
  `prov:wasGeneratedBy` (Entity → Activity), `prov:wasAssociatedWith`
  (Activity → Agent), `prov:atTime` (Activity, xsd:dateTime).
- **SHACL** — W3C Recommendation `https://www.w3.org/TR/shacl/`. **SHACL 1.2
  Rules (W3C Working Draft) is NOT authority-bearing for this pack**: the
  admission court executes SHACL-core plus SELECT-only `sh:sparql`
  constraints as fixed by the SHACL 1.0 Recommendation surface, fails closed
  on constructs outside its supported surface, and borrows nothing (no
  SHACL Rules, no `sh:rule`, no inference) from the 1.2 Working Draft. A
  Working Draft confers no admission authority; only the executed shapes file
  does.

## Dual-typing law

A carried fact is asserted in BOTH vocabularies on the SAME subject with the
SAME value:

- every work order is `a sj:WorkOrder, oslc_cm:ChangeRequest`;
- every standing transition is `a sj:StandingTransition, prov:Activity` with
  `prov:used` mirroring `sj:transitionEvidence`;
- every receipt is `a sj:Receipt, prov:Entity`.

Consequences, all enforced:

1. **Dual-path admission.** Gates and SHACL target/accept either form.
   - Work-order identity: `{ a sj:WorkOrder } UNION { a oslc_cm:ChangeRequest }`.
   - Transition identity: `a sj:StandingTransition` OR carrying the residue
     anchor `sj:transitionId` (see below).
   - Receipt identity: `a sj:Receipt` OR `a prov:Entity`.
2. **Carried facts travel together.** A transition that carries `prov:used`
   must point at a `prov:Entity`-typed receipt; a receipt that carries
   `prov:wasGeneratedBy` must point at a `prov:Activity`. Carrying the public
   relation while refusing the public typing on the target is a SHACL
   violation.
3. **The residue anchor.** `sj:transitionId` stays on every transition in
   every lawful graph (it has no public equivalent); the transition shape
   targets `sh:targetClass sj:StandingTransition` and
   `sh:targetSubjectsOf sj:transitionId`, so the transition law (progression,
   immutability, chain anchoring) applies in legacy, dual, and public-only
   graphs alike. Targeting `prov:Activity` instead would over-target the
   provenance-only Activity nodes (fabric/worker runs), which carry no
   transition fields — refused by design, not pruned silently.
4. **Digest stability.** The immutable definition digest is BLIND to public
   dual-assertions. Kernel law: `GgenIgniter.SemanticJira @definition_fields`
   is a closed take (`Map.take/2`) — a field not in the list cannot enter the
   hash, so `rdf:type oslc_cm:ChangeRequest`, `prov:used`,
   `prov:wasAssociatedWith`, `prov:wasGeneratedBy`, and every other public
   assertion are excluded by construction. Graph law (deferred with the
   removed `GgenIgniter.Crown`, see the status note above): the graph→kernel
   extraction reads only the enumerated `sj:`/`dcterms:` definition predicates. Therefore adding a
   public triple to a work order never moves its definition digest; changing
   a residue/identity fact (e.g. `dcterms:title`, `sj:promotionRule`) moves
   it exactly as `@definition_fields` dictates. Proven both directions by
   `test/ggen_igniter_semantic_jira_vocabulary_test.exs`.
5. **No fabrication.** A public term is carried only when a persisted value
   exists. `oslc:serviceProvider` (ChangeRequest, zero-or-many) has no
   persisted service-provider identity in this pack — asserting a placeholder
   IRI would fabricate, so it is deferred, not pruned. `prov:atTime` requires
   a persisted timestamp; the kernel's `standing_transition_event` carries no
   timestamp field today (event order is the time), so none is asserted; the
   day the event grows a persisted timestamp, `prov:atTime` is carried from
   it — never from the wall clock of a renderer.

## Carried (dual-asserted)

| sj: term | disposition | public term | authority + note |
|---|---|---|---|
| `a sj:WorkOrder` | public-carried | `a oslc_cm:ChangeRequest` | OSLC CM 3.0 Part 2 Vocabulary, class ChangeRequest; Part 3 §2.1 allows `rdf:type` zero-or-many (dual typing is the spec-shaped use) |
| `a sj:StandingTransition` | public-carried | `a prov:Activity` | PROV-O §2.1 Activity: "occurs over a period of time and acts upon or with entities"; an append-only standing event is exactly a provenance activity |
| `a sj:Receipt` | public-carried | `a prov:Entity` | PROV-O §2.1 Entity |
| `sj:transitionEvidence` | public-carried | `prov:used` | PROV-O `prov:used`, domain Activity, range Entity — same subject (the transition), same value (the receipt) |
| (no sj: counterpart) | public-carried (additive) | `prov:wasAssociatedWith` | PROV-O, Activity → Agent: the reconciler `prov:SoftwareAgent` associated with the standing-transition activity. The Activity→Agent slot is the lawful rendering of "the reconciler produced this event" (`prov:wasGeneratedBy` runs Entity→Activity and cannot legally point at an Agent) |
| (no sj: counterpart) | public-carried (additive) | `prov:wasGeneratedBy` | PROV-O, Entity → Activity: each receipt is generated by the fabric verification run (a `prov:Activity`) that produced it; that run `prov:wasAssociatedWith` the worker `prov:SoftwareAgent` |
| `dcterms:identifier` / `dcterms:title` / `dcterms:description` | already public (native dcterms; kept) | same | OSLC CM 3.0 Part 3 §2.1 ChangeRequest shape constrains exactly these; the pack carried them before this reduction — the change requests were already OSLC-shaped below the `sj:` typing |
| `rdfs:label` on receipts/transitions | public-carried (additive) | `dcterms:title` | DCMI Terms; `dcterms:title` mirrors the persisted label value on receipt and transition rows so the public projection is self-describing. Both are asserted (dual), neither is fabricated |

Residue count below is measured against the canonical graph by the
vocabulary test: every `sj:` predicate the canonical graph uses, minus the
carried set above, must appear in the residue table (and vice versa).

## Residue (sj:-only)

Failed-edge law: each row records the nearest public candidates that were
considered and WHY they are not exact. `failed(edge) ≠ failed(G)`; a future
wave may carry an edge where the vocabulary or a persisted value arrives.

| sj: term | why no exact public equivalent (failed public candidates) |
|---|---|
| `sj:standing` | The DfCM standing ladder (UNKNOWN/PARTIAL_ALIVE/ALIVE/BLOCKED/BUILD_BROKEN/UNSUPPORTED/REFUSED(...)) is an evidence-and-receipt standing, not a change-request lifecycle. OSLC CM 3.0 `oslc_cm:state` individuals (Closed/Inprogress/Fixed/Approved/Reviewed/Verified) and the boolean state predicates (`oslc_cm:closed`, `oslc_cm:approved`, `oslc_cm:verified`, ...) assert lifecycle facts we cannot witness; `oslc_cm:status` is deprecated by CM 3.0 Part 1 §2.9; `dcterms:type` is a genre/resource-class term, not a state. Asserting `oslc_cm:verified` for ALIVE would fabricate a lifecycle claim. Failed edges: oslc_cm:state, oslc_cm:verified, dcterms:type. |
| `sj:subject` | The exact execution subject identity. `dcterms:subject` is topical keywords ("subject of the resource"), not an executable-subject binding. Failed edge: dcterms:subject. |
| `sj:repository` / `sj:baseSha` / `sj:candidateSha` / `sj:subjectSha` / `sj:finalHead` | Repository/commit identity has no OSLC CM 3.0 or PROV-O property. `oslc_cm:tracksChangeSet` links to an `oslc_config:ChangeSet` resource (outside the authorized set and a link, not the base identity); `dcterms:relation`/`rdfs:seeAlso` carry no identity discipline. sha256/40-hex identities are DfCM exact-head law. Failed edges: oslc_cm:tracksChangeSet, dcterms:relation, rdfs:seeAlso. |
| `sj:evidenceCeiling` / `sj:authorityCeiling` / `sj:authorityRequirement` / `sj:authority` / `sj:authorityClaim` / `sj:lease` / `sj:worker` | Authority/ceiling vocabulary is DfCM 権 law; OSLC CM 3.0 has no authorization ceiling concept; PROV-O agents carry no ceiling. |
| `sj:promotionRule` / `sj:replayIdentity` / `sj:requiresGitGroundTruth` / `sj:pathScope` / `sj:falsifier` | Promotion/replay/falsifier obligations are DfCM 偽/証 law; no public equivalent (OSLC CRs have no promotion rule; PROV has no falsifier). |
| `sj:requiresCourt` / `sj:requiresEvidence` / `sj:requiresReceiptClass` / `sj:receiptClass` / `sj:receipt` / `sj:nextAction` / `sj:nextCheckpoint` | Courts, evidence requirements, receipt classes, and the required action/checkpoint ladder are DfCM 証 law. `prov:wasInfluencedBy` was considered for `sj:receipt` and rejected: it is an untyped, undisciplined link (any-to-any), whereas the admission law requires exactly one typed receipt. `prov:hadRole`/`prov:qualifiedAssociation` describe agent roles, not evidence requirements. Failed edges: prov:wasInfluencedBy, prov:hadRole. |
| `sj:acceptance` | Acceptance criteria are neither OSLC requirements nor PROV entities in this graph. The natural OSLC carry (`oslc_cm:tracksRequirement` onto `oslc_rm:Requirement`-typed criteria) requires dual-typing acceptance criteria into the OSLC RM vocabulary — outside this wave's authorized set (OSLC CM 3.0, dcterms, PROV-O). Recorded as the next failed edge to revisit, not pruned. Failed edge: oslc_cm:tracksRequirement (blocked on oslc_rm authorization). |
| `sj:falsifier`'s class `sj:Falsifier`, `sj:Court`, `sj:EvidenceRequirement`, `sj:AcceptanceCriterion`, `sj:Action`, `sj:Checkpoint`, `sj:Projection`, `sj:ProjectionSpec`, `sj:Subject`, `sj:RepositorySubject`, `sj:DependencyEdge`, `sj:LeaseRequest`, `sj:PreparedAuthorityReceipt`, `sj:Actuation`, `sj:MachineExperience`, `sj:ProcessFinding`, `sj:RepairLineage`, `sj:Refusal`, `sj:Prediction` | DfCM-specific classes. Nearest candidates rejected: `prov:Plan` for `sj:Action` (a Plan is an Entity consulted by an activity, not a required next action); `oslc_cm:relatedChangeRequest` for `sj:DependencyEdge`/`sj:dependsOn` (untyped, symmetric, "no specific meaning" per the vocabulary — the pack's edges are typed and directional); `prov:Plan` again for ProjectionSpec (a deterministic manufacture spec is not a plan entity). `sj:Projection` (legacy, used only by SJ-001) vs `sj:ProjectionSpec` (the typed fabric) is a real duplication — flagged deprecated-candidate for a future wave, NOT retired this wave (conservative rule). |
| `sj:dependsOn` / `sj:dependencyType` / `sj:upstreamWorkOrder` / `sj:requiredStanding` / `sj:requiredReceiptDigest` | See `oslc_cm:relatedChangeRequest` failed edge above; also `dcterms:relation` (no typing). |
| `sj:projection` / `sj:projectionType` / `sj:extension` / `sj:generatorIdentity` | Deterministic projection specifications; PROV-O could model a manufactured ticket as an Entity with `prov:wasGeneratedBy` the pack, but the pack's projections are REQUIRED outputs (spec-side), not generated artifacts (receipt-side) — no exact slot. Failed edge: prov:wasGeneratedBy (spec-vs-consequence mismatch). |
| `sj:definitionDigest` / `sj:snapshotDigest` / `sj:workOrderDigest` / `sj:transitionId` | sha256 digests have no OSLC/PROV slot. `prov:quotation` was analyzed and REJECTED: it takes an Entity (a quoted take on an Entity), not a hash literal, and asserts take-down semantics, not content identity. `prov:value` (a qualified-generation placeholder Entity) would require reifying each digest as an Entity node — cost with no admission value. `sj:transitionId` additionally serves as the RESIDUE ANCHOR (dual-typing law §3): transition law keys on it, so it must remain `sj:` in every lawful graph. Failed edges: prov:quotation, prov:value. |
| `sj:fromStanding` / `sj:toStanding` / `sj:observedStanding` | The standing ladder itself is residue (see `sj:standing`), so its transition endpoints are residue with it. PROV-O has no state-machine vocabulary (PROV-PROV-N state extensions are not in scope). |
| `sj:witnessedBy` | Receipt-bound witnessing fact minted by the CROWN2 provisioning wave (W9-G5): an observation WorkOrder carries `sj:witnessedBy` the committed regression-guard test that must stay RED at the base head for the provisioning to be lawful. `prov:wasInformedBy`/`dcterms:references` were considered and rejected: the link is a typed witnessing obligation on an exact test artifact, not an influence or bibliographic reference. Failed edges: prov:wasInformedBy, dcterms:references. |
| `sj:concurrencyKey` / `sj:active` / `sj:exclusive` / `sj:candidateOnly` / `sj:normativeMutation` / `sj:transitionWorkOrder` | Lease fencing and event binding are DfCM 並/記 law. `sj:transitionWorkOrder`'s nearest slot, PROV-O `prov:wasInformedBy` (Activity→Activity), would assert the work order is itself an Activity — a type confusion the admission court must refuse. Failed edge: prov:wasInformedBy. |
| the `sj:EvidenceRequirement` individuals (`sj:source-evidence`, `sj:receipt-evidence`, `sj:replay-evidence`, and siblings) | Typed DfCM evidence individuals; no OSLC/PROV individual vocabulary for evidence classes at this granularity. |
| `sj:CodeWorkAuthority` (+ `sj:StrategicObjective`, and `sj:GoalCheckpoint` as `rdfs:subClassOf` it) | The class of ADMITTED work authorities — authority held by law (admission + witness digest), not by fact. `prov:Agent` holds authority in fact (it participated in an activity), not in law; `org:Role` and `foaf:Group` model organizational structure, not admitted authority (org:/foaf: are outside the authorized set besides). Failed edges: prov:Agent, org:Role, foaf:Group. |
| `sj:ProseObservation` | The observation discipline over accepted prose (propositions observed, zero orders manufactured). `prov:Entity` types the observed artifact, not the observation discipline; there is no PROV class for "an observation that cannot originate work". Failed edge: prov:Entity. |
| `sj:originAuthority` | Exactly-one admitted authority an order originates from. `prov:wasAttributedTo` is provenance attribution (who was involved), not admission-gated authority; `dcterms:provenance` is an untyped statement-about. The exactly-one cardinality plus the SHACL admission-witness law have no public slot. Failed edges: prov:wasAttributedTo, dcterms:provenance. |
| `sj:originObservation` | The optional observation an order was manufactured from. `prov:wasDerivedFrom` is too strong: it asserts the order is a transformation of the observation, whereas the observation is motivation evidence the order cites, not a thing the order is derived from by transformation. Failed edge: prov:wasDerivedFrom. |
| `sj:admissionDigest` (widened 2026-09-24, SJ-002) | Now witnesses admitted authorities as well as admitted propositions (for propositions, still present exactly when `sj:candidateStanding` is absent). The hash-slot analysis is unchanged from the digest row above: sha256 digests have no OSLC/PROV slot (`prov:quotation` takes an Entity, `prov:value` needs reification). Failed edges: prov:quotation, prov:value (unchanged). |

## ADR-011 step 4 mappings

Added 2026-09-28. Step 4 of ADR-011 is ADDITIVE: `rdfs:subClassOf` /
`rdfs:subPropertyOf` from `sj:` terms to public terms in `ontology.ttl`; no
`sj:` term is removed or retyped, no instance is dual-typed (the dual-typing
law above stays deferred content). Only edges FROM `sj:` TO public terms
exist, so `sh:targetClass sj:X` (which follows `rdfs:subClassOf*` downward)
selects the same instances as before and no shape targets a public class
(SJ-002 R3; pinned by `test/ggen_igniter_semantic_jira_vocab_mapping_test.exs`).

### Asserted

| edge | equivalence argument (subsumption, not synonymy) |
|---|---|
| `sj:WorkOrder rdfs:subClassOf oslc_cm:ChangeRequest` | OSLC CM 3.0 Part 3 sec 2.1 constrains a ChangeRequest to `dcterms:identifier` and `dcterms:title` exactly-one and `dcterms:description` zero-or-one; `sj:WorkOrderShape` requires all three exactly-one on every work order, so every admitted work order satisfies the ChangeRequest shape. A work order is a unit of change work on a repository subject, which is what a change request requests. Subsumption only: the converse (every ChangeRequest is a work order) is false and is not asserted; `oslc_cm:` carries no origin authority, ceilings or receipts, which stay `sj:` residue. |
| `sj:Receipt rdfs:subClassOf prov:Entity` | PROV-O sec 2.1 defines Entity as a physical, digital, conceptual or other kind of thing; a receipt is a persisted, digest-identified record (`sj:workOrderDigest`, `sj:receiptClass`), a digital thing. Subsumption only: PROV gives no receipt-class or exact-head discipline, so those properties stay `sj:`. |

Both classes are declared `a rdfs:Class` locally so the graph is
self-contained; that declaration asserts nothing about the public vocabulary
beyond its existence.

### dcterms

No new dcterms edge. Work-order identity, title and description already use
native `dcterms:identifier` / `dcterms:title` / `dcterms:description`
(no `sj:` twin exists to map). The remaining `sj:` identity-like properties
are not sub-properties of a dcterms term (see rejected list).

### Rejected candidates (not asserted, each pinned by the falsifier test)

| candidate edge | reason it is not asserted |
|---|---|
| `sj:StandingTransition` sub-class of `prov:Activity` | The class is a transition INTENT ("Standing transition intent"); a PROV Activity is something that occurred. Subsumption would assert that an unappended intent already happened, which the append-only log law forbids. Revisit only for the log-entry class, not the intent class. |
| `sj:ProseObservation` sub-class of `prov:Entity` | Would type the observation discipline as a thing; already recorded as failed edge in the residue table (`prov:Entity` types the observed artifact, not the discipline). |
| `sj:EvidenceRequirement` sub-class of `prov:Entity` | A requirement is a demand for evidence, not evidence; the receipt is the evidence. Typing requirements as Entities would let a requirement satisfy `sh:class prov:Entity` where a receipt is meant. |
| `sj:Action` sub-class of `prov:Plan`; `sj:ProjectionSpec` sub-class of `prov:Plan` | A Plan is an Entity consulted by an activity; an `sj:Action` is a required next action and a ProjectionSpec a deterministic manufacture spec. Adjacent, not subsumed. |
| `sj:CodeWorkAuthority` sub-class of `prov:Agent` | Authority in law (admission + witness digest) is not agency in fact; a `prov:Agent` need not be admitted. Subsumption would make every Agent a candidate authority in the wrong direction of inference. |
| `sj:PreparedAuthorityReceipt` / `sj:Checkpoint` sub-class of `prov:Entity` | `sj:PreparedAuthorityReceipt` is not declared a sub-class of `sj:Receipt` in the pack, so the receipt argument does not transfer; a checkpoint is a goal marker, not a recorded artifact. No argument written, so no edge. |
| `sj:replayIdentity` sub-property of `dcterms:identifier` | Would entail a work order has two identifiers where `WorkOrderShape` (mirroring CM Part 3) allows exactly one `dcterms:identifier`; replay identity names a replay stream, not the resource. |
| `sj:subject` sub-property of `dcterms:subject` | `dcterms:subject` is topical; `sj:subject` binds the exact execution subject. |
| `sj:dependsOn` sub-property of `oslc_cm:relatedChangeRequest` | Untyped and symmetric in the CM vocabulary; pack edges are typed and directional. |
| `sj:receipt` sub-property of `prov:wasInfluencedBy` | Any-to-any influence; the pack requires exactly one typed receipt. |
| `sj:originObservation` sub-property of `prov:wasDerivedFrom`; `sj:originAuthority` sub-property of `prov:wasAttributedTo` | Derivation is too strong for motivation evidence; attribution is fact of involvement, not admission-gated authority (see residue table). |
| `sj:transitionEvidence` sub-property of `prov:used` | The `sj:transitionEvidence` property is not declared in this tree's ontology (deferred content); nothing to map. |

### Digest and gate effect (measured)

Definition and work-order digests are computed by `GgenIgniter.SemanticJira`
from the kernel map (`@definition_fields` closed take), never from raw graph
triples, so TBox additions cannot move them. The SHACL verdict is identical
with and without the two edges (test "shape verdict is identical ...").

## prov: nodes minted by this pack (public additions)

| node | type | role |
|---|---|---|
| `sj:reconciler-agent` | `prov:SoftwareAgent` | The graph reconciler that manufactures and appends standing-transition events (`prov:wasAssociatedWith` from each transition Activity) |
| `sj:fabric-worker-agent` | `prov:SoftwareAgent` | The fabric/worker that executed the verification producing a receipt |
| `sj:fabric-run-crown-001` | `prov:Activity` | The fabric verification run that generated `sj:receipt-crown-001` (`prov:wasGeneratedBy` source), associated with `sj:fabric-worker-agent` |

`prov:SoftwareAgent rdfs:subClassOf prov:Agent` (a true public axiom, PROV-O
§2.1.2) is asserted in the ontology so `sh:class prov:Agent` resolves
SoftwareAgent-typed agents under the SHACL-core `rdfs:subClassOf*` rule.

## Fleet-matrix terms

`sj:`-retained declarations (ontology.ttl, after `sj:observedAt`); no public equivalent for
checkpoint-requirement or exact-SHA observation identity. Declarations only.

| term | type | role |
|---|---|---|
| `sj:requiredForCheckpoint` | `rdf:Property` | Checkpoint a work order / fleet-matrix row is required for |
| `sj:observedSha` | `rdf:Property` | 40-hex git SHA at which the subject was observed |
| `sj:landedCommit` | `rdf:Property` | 40-hex commit SHA that landed the work order (repeatable) |
| `sj:workOrderId` | `rdf:Property` | `dcterms:identifier` of the referenced work order |
| `sj:FleetMatrixRow` | `rdfs:Class` | One fleet-matrix row |
| `sj:ExecutionDescriptor` | `rdfs:Class` | Execution descriptor; authority-free |

## Open carries (blocked, never silently pruned)

- `oslc:serviceProvider` — permitted zero-or-many by CM 3.0 Part 3 §2.1; no
  persisted service-provider identity exists in this pack. Blocked on a real
  service-provider resource, not on vocabulary work.
- `prov:atTime` — blocked on a persisted timestamp in the kernel event
  (`standing_transition_event` has none; log order is time). Never asserted
  from a renderer's wall clock.
- `oslc_cm:tracksRequirement` — blocked on dual-typing acceptance criteria as
  `oslc_rm:Requirement` (OSLC RM outside this wave's authorized set).
- `dcterms:creator` / `dcterms:created` on work orders — CM 3.0 Part 3
  permits them; the pack has persisted generator identity only at the
  ProjectionSpec level, not per work order. Blocked on persisted per-row
  provenance, which the reconciler may write in a future wave.

## Epoch boundary terms (2026-09-27, epoch-law wave)

`sj:`-retained (no exact public equivalent for a CalVer implementation-epoch
boundary as a manufacturing constraint; instant reuses public `dcterms:issued`):

| term | type | role |
|---|---|---|
| `sj:EpochBoundary` | `rdfs:Class` | One admitted CalVer epoch boundary; implementation files authored before its watermark are legacy evidence, not future implementation |
| `sj:epochLabel` | `rdf:Property` | CalVer label of the epoch beginning at the boundary (e.g. `v26.10.1`) |
| `sj:watermarkTree` | `rdf:Property` | 40-hex git tree SHA of the stamped pre-epoch implementation tree |
| `sj:similarityThreshold` | `rdf:Property` | Jaccard refusal threshold of the freshness court (default 0.9 code-side) |
| `sj:implementationGlob` | `rdf:Property` | Implementation-plane glob the boundary stamps (default `lib/**/*.ex`) |
| `sj:epoch` | `rdf:Property` | WorkOrder → epoch label; presence opts the order into the epoch admission gate |
| `sj:planTouches` | `rdf:Property` | WorkOrder → repo-relative path the plan touches (repeatable) |

`dcterms:issued` is REUSED for the watermark instant (public-carried
disposition: no new instant predicate where dcterms already speaks).
Enforcement lives in `gates/epoch_boundary.rq`,
`GgenIgniter.EpochWatermark`, `GgenIgniter.EpochFreshness` and
`GgenIgniter.SemanticJira.EpochPlan`; nothing in this section is
authority-bearing by itself.
