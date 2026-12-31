#!/usr/bin/env bash
# Data-plane verification suite — the gate `make smoke` is not.
#
# smoke proves the AUTH layer (right HTTP codes bare vs Bearer). It stays green
# even when the openFHIR mapping chain is completely broken — the documented
# silent failure where $tofhir answers 200 with a bare Composition and
# no clinical resources (README "Mapping sets collide"). This suite proves the
# DATA plane: templates registered, mappings visible to the freshehr tenant,
# a FHIR bundle actually lands in the CDR, AQL finds it, and $tofhir produces
# clinical resources — not just a 200.
#
# Prereqs: `make up` (+ `make template` + `make bootstrap` once per fresh CDR).
# Usage:  scripts/verify.sh    (or: make verify)         Exit 0 = all green.
#
# FEDERATION=1 adds section 10: a patient with an EHR in both CDRs, found through
# Idem, and one query through Unio that returns rows from both. BETTER=1 adds
# community 2 to those checks: Better's CDR and an Idem of its own.
#
# Fixture provenance: scripts/fixtures/eps.example.bundle.json is copied from
# ../freshehr-nictiz-ui/fixtures/eps.example.bundle.json with one change — a
# Composition.subject referencing Patient/stack-verify-patient (the source
# fixture has no subject, and without one the interceptor cannot resolve an
# EHR: "No EHR ID found for patient").
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib.sh"

BOOTSTRAP_DIR="$ROOT/docker/openfhir/bootstrap"
BUNDLE_FIXTURE="$SCRIPT_DIR/fixtures/eps.example.bundle.json"
FLAT_FIXTURE="$BOOTSTRAP_DIR/eps.example.flat.json"
PATIENT_ID="stack-verify-patient"

# ── 1. Healthy gate ──────────────────────────────────────────────────────────
"$SCRIPT_DIR/wait-healthy.sh" || exit 1
echo

# ── 2. Auth matrix (unchanged smoke, already exits non-zero) ─────────────────
echo "Auth matrix (make smoke):"
if make -C "$ROOT" --no-print-directory smoke; then
  pass "auth matrix"
else
  fail "auth matrix (make smoke)"
fi
echo

require_token

# ── 3. Templates present in EHRbase ──────────────────────────────────────────
# `make template` prints HTTP codes but asserts nothing; this does.
templates=$(curl -sk -H "Authorization: Bearer $TOKEN" -H 'Accept: application/json' \
  "$EDGE/ehrbase/rest/openehr/v1/definition/template/adl1.4")
for opt in "$BOOTSTRAP_DIR"/*.opt; do
  [ -e "$opt" ] || continue
  tid=$(grep -m1 -A2 '<template_id>' "$opt" | sed -n 's/.*<value>\(.*\)<\/value>.*/\1/p')
  if [ -z "$tid" ]; then fail "template id not extractable from $(basename "$opt")"; continue; fi
  if printf '%s' "$templates" | grep -qF "\"$tid\""; then
    pass "template '$tid' registered in EHRbase"
  else
    fail "template '$tid' missing from EHRbase — run: make template"
  fi
done

# ── 4. openFHIR mapping state (freshehr tenant) ──────────────────────────────
# The engine's own STARTUP bootstrap writes under an internal tenant that is
# invisible to freshehr callers; only `make bootstrap` loads the visible set.
contexts=$(curl -sk -H "Authorization: Bearer $TOKEN" "$EDGE/openfhir/fc/context")
if [ -n "$contexts" ] && [ "$contexts" != "[]" ] && printf '%s' "$contexts" | grep -qiE 'eps'; then
  pass "openFHIR fc/context non-empty and mentions EPS"
else
  fail "openFHIR fc/context empty or missing EPS context — run: make bootstrap"
fi

# ── 4b. hades terminology data plane ─────────────────────────────────────────
# smoke already proves /terminology's auth codes; this proves hades actually
# HAS content (the fhir.db bootstrap ran), same spirit as the tofhir
# entry-count check. NOTE: hades serializes Parameters with the value BEFORE
# the name ({"valueString":"Male","name":"display"}), so match the value key,
# not a display:Male pair.
lookup=$(curl -sk -w '\n%{http_code}' -H "Authorization: Bearer $TOKEN" \
  "$EDGE/terminology/fhir/CodeSystem/\$lookup?system=http://hl7.org/fhir/administrative-gender&code=male")
lcode=$(printf '%s' "$lookup" | tail -n1)
lbody=$(printf '%s' "$lookup" | sed '$d')
if [ "$lcode" = 200 ] && printf '%s' "$lbody" | grep -qF '"valueString":"Male"'; then
  pass "hades \$lookup administrative-gender male → display Male"
else
  fail "hades \$lookup (HTTP $lcode) — empty hades? check 'docker compose logs hades' for the fhir.db bootstrap"
fi

# ── 5. EPS ingest through HAPI (+ interceptor) ───────────────────────────────
# With federation HAPI has a tenant per organisation, and no patients outside of them.
FHIR=$EDGE/fhir
FIXTURE_ID=$PATIENT_ID
if [ "${FEDERATION:-}" = 1 ]; then
  FHIR=$EDGE/fhir/org-a
  # An id of its own: HAPI refuses one that exists outside of the tenant, also when that
  # patient is deleted, as a run without federation leaves it.
  PATIENT_ID=$PATIENT_ID-org-a
fi
# Patient first: the fixture Composition's subject references it, and without
# an existing Patient the interceptor answers "No EHR ID found for patient".
pcode=$(curl -sk -o /dev/null -w '%{http_code}' -X PUT \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/fhir+json' \
  -d "{\"resourceType\":\"Patient\",\"id\":\"$PATIENT_ID\",\"identifier\":[{\"system\":\"http://fhir.nl/fhir/NamingSystem/bsn\",\"value\":\"999990019\"}],\"name\":[{\"family\":\"StackVerify\",\"given\":[\"Test\"]}]}" \
  "$FHIR/Patient/$PATIENT_ID")
case "$pcode" in
  200|201) pass "PUT ${FHIR#"$EDGE"}/Patient/$PATIENT_ID ($pcode)";;
  *)       fail "PUT ${FHIR#"$EDGE"}/Patient/$PATIENT_ID (HTTP $pcode)";;
esac

headers=$(mktemp); body=$(mktemp)
bcode=$(sed "s/$FIXTURE_ID/$PATIENT_ID/" "$BUNDLE_FIXTURE" | curl -sk -o "$body" -D "$headers" -w '%{http_code}' -X POST \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/fhir+json' \
  --data-binary @- "$FHIR")
location=$(sed -n 's/^[Ll]ocation:[[:space:]]*//p' "$headers" | tr -d '\r' | head -1)
if [ "$bcode" = 201 ]; then
  # A 201 whose Location is a stored Bundle means stock HAPI JPA handled it —
  # i.e. the openFHIR interceptor did NOT load (check `docker compose logs hapi`
  # for "registering custom interceptor").
  case "$location" in
    */Bundle/*) fail "EPS bundle POST: plain HAPI JPA response (Location $location) — interceptor not loaded";;
    *)          pass "EPS bundle POST → 201 (Location: ${location:-none})";;
  esac
else
  fail "EPS bundle POST → HTTP $bcode (want 201): $(head -c 300 "$body")"
fi
rm -f "$headers" "$body"

# ── 6. AQL round-trip: the composition is queryable in the CDR ───────────────
aql=$(curl -sk -w '\n%{http_code}' -X POST \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -H 'Accept: application/json' \
  -d '{"q":"SELECT c/uid/value, c/archetype_details/template_id/value FROM EHR e CONTAINS COMPOSITION c"}' \
  "$EDGE/ehrbase/rest/openehr/v1/query/aql")
acode=$(printf '%s' "$aql" | tail -n1)
abody=$(printf '%s' "$aql" | sed '$d')
if [ "$acode" = 200 ] && printf '%s' "$abody" | grep -qF 'EPS Patient Summary'; then
  pass "AQL round-trip: ≥1 composition with template 'EPS Patient Summary'"
else
  fail "AQL round-trip (HTTP $acode, EPS row present: no)"
fi

# ── 7. $tofhir entry count — the silent-failure killer ───────────────────────
# 200 alone is NOT success: with stale/colliding mappers the engine still
# answers 200 but the Bundle is bare {Bundle, Composition} with zero clinical
# resources. Assert real content.
# Probes the root-level $tofhir operation — what the HAPI interceptor and the
# nictiz-ui BFF call since openFHIR 3.0.0 — not the legacy raw-flat-JSON
# /openfhir/tofhir API. The operation wants a Parameters resource whose
# `composition` parameter is the STRINGIFIED flat composition, so the fixture
# is JSON-escaped inline (backslashes, quotes, then newlines dropped — legal:
# they are inter-token whitespace in the embedded JSON). Pure sed/tr, keeping
# the repo's no-jq rule. A healthy Bundle now also carries an engine-generated
# Provenance entry on top of the clinical resources.
escaped=$(sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' "$FLAT_FIXTURE" | tr -d '\n\r\t')
printf '{"resourceType":"Parameters","parameter":[{"name":"composition","valueString":"%s"}]}' \
  "$escaped" > "$SCRIPT_DIR/.tofhir-params.json.tmp"
tof=$(curl -sk -w '\n%{http_code}' -X POST \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/fhir+json' \
  --data-binary @"$SCRIPT_DIR/.tofhir-params.json.tmp" \
  "$EDGE/openfhir/\$tofhir?templateId=EPS%20Patient%20Summary")
rm -f "$SCRIPT_DIR/.tofhir-params.json.tmp"
tcode=$(printf '%s' "$tof" | tail -n1)
tbody=$(printf '%s' "$tof" | sed '$d')
rcount=$(printf '%s' "$tbody" | grep -o '"resourceType"' | wc -l | tr -d ' ')
if [ "$tcode" = 200 ] && [ "$rcount" -ge 3 ] \
  && printf '%s' "$tbody" | grep -qE '"resourceType"[[:space:]]*:[[:space:]]*"(AllergyIntolerance|Condition|Procedure|Device)"'; then
  pass "\$tofhir: $rcount resourceTypes incl. clinical resources"
else
  fail "\$tofhir: HTTP $tcode, $rcount resourceTypes, clinical resources missing — bare {Bundle, Composition} means stale/colliding mappers: run make destroy and rebootstrap"
fi

# ── 8. FHIR read-back ────────────────────────────────────────────────────────
case "$location" in
  http*://*/fhir/*) target="$location";;
  /fhir/*)          target="$EDGE$location";;
  *)                target="$FHIR/Patient/$PATIENT_ID";;
esac
gcode=$(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $TOKEN" "$target")
assert_eq "FHIR read-back GET $target" 200 "$gcode"

# ── 9. Cleanup ───────────────────────────────────────────────────────────────
# Remove the verify Patient: it has no UI-created EHR link, and leaving it in
# the HAPI patient list breaks the nictiz-ui e2e suite (its selectPatient
# helper picks the LAST listed patient and then waits forever for a
# composition view this patient can't render).
dcode=$(curl -sk -o /dev/null -w '%{http_code}' -X DELETE \
  -H "Authorization: Bearer $TOKEN" "$FHIR/Patient/$PATIENT_ID")
case "$dcode" in
  200|204) pass "cleanup: deleted Patient/$PATIENT_ID";;
  *)       fail "cleanup: DELETE Patient/$PATIENT_ID (HTTP $dcode)";;
esac

# ── 10. Federation (FEDERATION=1 only) ───────────────────────────────────────
# One person at every organisation, each time as a Patient of that organisation's own HAPI
# tenant: HAPI creates an EHR in the organisation's CDR and reports it to the Idem of its
# community, and Unio finds them all. With new BSNs on every run, because Unio remembers
# the ones from earlier runs.
if [ "${FEDERATION:-}" = 1 ]; then
  echo
  # Per organisation: its HAPI tenant, its CDR's id in HAPI, the CDR's context path, which is
  # its host name as well, and the port of its community's Idem behind nginx.
  ORGS="org-a:local:ehrbase:8443 org-b:ehrbase2:ehrbase2:8443"
  [ "${BETTER:-}" != 1 ] || ORGS="$ORGS org-c:better:better:8444"
  echo "Federation (Idem + Unio; organisations: $(for o in $ORGS; do printf '%s ' "${o%%:*}"; done | sed 's/ $//')):"
  BSN_SYSTEM=http://fhir.nl/fhir/NamingSystem/bsn
  run=$(printf '%08d' $(( $(date +%s) % 100000000 )))
  BSN=9$run; NEW_BSN=8$run
  started=$(date +%s)
  # HAPI's answers, one file per Patient.
  fed=$(mktemp -d)

  # org <n> <organisation> → field n of its entry in ORGS
  org() { for o in $ORGS; do case "$o" in "$2":*) printf '%s' "$o" | cut -d: -f"$1";; esac; done; }
  ehr_system() { printf 'http://%s:8080/%s/rest/openehr/ehr-id' "$(org 3 "$1")" "$(org 3 "$1")"; }
  patient_system() { if [ "$1" = org-c ]; then printf urn:oid:2.999.2.1; else printf 'http://hapi:8080/fhir/%s/Patient' "$1"; fi; }

  # token_for <client> <secret> <scopes>
  token_for() { KC_API_CLIENT_ID=$1 KC_API_CLIENT_SECRET=$2 KC_TOKEN_SCOPES=$3 fetch_token; }
  # The token Unio itself asks the Idems with, and the ones HAPI reports with.
  UNIO_TOKEN=$(token_for unio "${KC_UNIO_CLIENT_SECRET:-dev-unio-client-secret}" ITI-83)
  ORG_A_TOKEN=$(token_for org-a-svc "${KC_ORG_A_SVC_SECRET:-dev-org-a-svc-secret}" ITI-104)
  ORG_B_TOKEN=$(token_for org-b-svc "${KC_ORG_B_SVC_SECRET:-dev-org-b-svc-secret}" ITI-104)
  ORG_C_TOKEN=$(token_for org-c-svc "${KC_ORG_C_SVC_SECRET:-dev-org-c-svc-secret}" ITI-104)
  for t in "unio:$UNIO_TOKEN" "org-a-svc:$ORG_A_TOKEN" "org-b-svc:$ORG_B_TOKEN" "org-c-svc:$ORG_C_TOKEN"; do
    [ -n "${t#*:}" ] || fail "no token for the client ${t%%:*} — is it in the realm? An existing realm is never updated: make destroy, or add it by hand"
  done
  org_token() { case "$1" in org-a) printf '%s' "$ORG_A_TOKEN";; org-b) printf '%s' "$ORG_B_TOKEN";; org-c) printf '%s' "$ORG_C_TOKEN";; esac; }

  # Idem has no route from the host. This takes the one Unio uses, certificate check included.
  idem() {
    docker exec freshehr-nginx curl -sS --cacert /etc/nginx/certs/internal.crt "$@"
  }
  # idem_lookup <port of the Idem> <token> <system of the id> <id> <system wanted>
  # → its answer, HTTP code on the last line
  idem_lookup() {
    idem -G -w '\n%{http_code}' -H "Authorization: Bearer $2" "https://nginx:$1/fhir/Patient/\$ihe-pix" \
      --data-urlencode "sourceIdentifier=$3|$4" --data-urlencode "targetSystem=$5"
  }
  # unio_query <bsn>, or unio_query <id> <system of the id> → the answer, HTTP code on the last line
  unio_query() {
    local patient="e/ehr_status/subject/external_ref"
    curl -sk -w '\n%{http_code}' -X POST -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/json' -H 'Accept: application/json' \
      -d "{\"q\":\"SELECT c/uid/value AS uid FROM EHR e CONTAINS COMPOSITION c WHERE $patient/id/value = '$1'${2:+ AND $patient/namespace = '$2'}\"}" \
      "$EDGE/unio/v1/query/aql"
  }
  # hapi <method> <path under /fhir> [curl options] → the answer, HTTP code on the last line
  hapi() {
    local method=$1 path=$2; shift 2
    curl -sk -w '\n%{http_code}' -X "$method" -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/fhir+json' "$@" "$EDGE/fhir/$path"
  }
  # register <organisation> <name for its file> <identifiers> <names>. A POST, so that HAPI
  # assigns the id: it only creates an EHR for a new Patient, and a PUT of a deleted id isn't one.
  register() {
    hapi POST "$1/Patient" -d "{\"resourceType\":\"Patient\",\"identifier\":[$3],\"name\":[$4],
      \"gender\":\"female\",\"birthDate\":\"1985-06-12\"}" | sed '$d' | tr -d ' \n' > "$fed/$2"
  }
  id_of() { sed -n 's/^{"resourceType":"Patient","id":"\([^"]*\)".*/\1/p' "$fed/$1"; }
  # The EHR ids on the Patient, as <ehr_id>=<id of the CDR>.
  ehrs_of() {
    grep -o 'ehr-id","value":"[^"]*","assigner":{"display":"[^"]*"' "$fed/$1" \
      | sed 's/ehr-id","value":"\([^"]*\)","assigner":{"display":"\([^"]*\)"/\1=\2/'
  }
  ehr_of() { ehrs_of "$1" | sed 's/=.*//;q'; }
  # store_eps <organisation> <name of the Patient's file> → where its composition is
  store_eps() {
    sed "s/$FIXTURE_ID/$(id_of "$2")/" "$BUNDLE_FIXTURE" | hapi POST "$1" -o /dev/null -D - --data-binary @- \
      | sed -n 's/^[Ll]ocation:[[:space:]]*//p' | tr -d '\r'
  }
  bsn() { printf '{"system":"%s","value":"%s"}' "$BSN_SYSTEM" "$1"; }

  # 10a. Registering the person creates an EHR in the organisation's own CDR, and the Idem of
  # its community knows it.
  for o in $ORGS; do
    name=${o%%:*}
    register "$name" "$name" "$(bsn "$BSN")" '{"family":"StackVerifyFederation"}'
    assert_contains "Patient at $name → one EHR, in $(org 2 "$name")" "^[^=]+=$(org 2 "$name")\$" \
      "$(ehrs_of "$name" | tr '\n' ' ' | sed 's/ $//')" "$(head -c 300 "$fed/$name")"
    assert_contains "The Idem of $name knows that EHR" "\"$(ehr_of "$name" | grep . || echo none)\"" \
      "$(idem_lookup "$(org 4 "$name")" "$UNIO_TOKEN" "$BSN_SYSTEM" "$BSN" "$(ehr_system "$name")")"
  done

  # 10b. Data stored at every organisation comes back from one Unio query.
  uids=""
  for o in $ORGS; do
    name=${o%%:*}; host=$(org 3 "$name")
    loc=$(store_eps "$name" "$name")
    case "$loc" in
      *"/$host/"*/composition/*) pass "EPS bundle at $name → stored in $host"; uids="$uids $host=${loc##*/}";;
      *) fail "EPS bundle at $name → Location '${loc:-none}' (want one under /$host/)";;
    esac
  done
  # assert_rows <description> <Unio answer> — every composition, from its CDR
  assert_rows() {
    local uid
    assert_eq "$1: HTTP" 200 "$(printf '%s' "$2" | tail -n1)" "$(printf '%s' "$2" | head -c 300)"
    assert_contains "$1: every CDR answered" '"complete":true' "$2" \
      "run: make unio-registry. After BETTER=1: set the source better to excluded in Unio"
    # HAPI gives the uid without ::<system>::<version>, Unio with it
    for uid in $uids; do
      assert_contains "$1: composition from ${uid%%=*}" "\"${uid#*=}(::|\")" "$2"
    done
  }
  assert_rows "Unio query by BSN" "$(unio_query "$BSN")"
  assert_contains "Unio: an unknown patient is reported as not-resolved, with no rows" \
    '"rows":\[\].*"not-resolved"' "$(unio_query "7$run")"

  # 10c. The organisations' patients are apart in HAPI.
  code_of() { tail -n1; }
  a_id=$(id_of org-a)
  assert_eq "HAPI: A's patient at org-a" 200 "$(hapi GET "org-a/Patient/$a_id" | code_of)"
  assert_eq "HAPI: A's patient isn't at org-b" 404 "$(hapi GET "org-b/Patient/$a_id" | code_of)"
  assert_eq "HAPI: no patients without an organisation" 400 "$(hapi GET Patient | code_of)"
  assert_eq "HAPI: org-a can't use another organisation's CDR" 400 \
    "$(hapi POST org-a/Patient -H 'X-OpenEhrCdr: ehrbase2' -d '{"resourceType":"Patient"}' | code_of)"

  # 10d. A corrected BSN replaces the old one everywhere.
  # change <organisation> <name of the Patient's file> <sed script> → HTTP code
  change() {
    sed "$3" "$fed/$2" | hapi PUT "$1/Patient/$(id_of "$2")" --data-binary @- | code_of
  }
  for o in $ORGS; do
    assert_eq "HAPI Patient update at ${o%%:*} with a corrected BSN" 200 \
      "$(change "${o%%:*}" "${o%%:*}" "s/\"$BSN\"/\"$NEW_BSN\"/")"
  done
  assert_rows "Unio query by the corrected BSN" "$(unio_query "$NEW_BSN")"
  for o in $ORGS; do
    assert_eq "The Idem of ${o%%:*} no longer knows the old BSN" 404 \
      "$(idem_lookup "${o##*:}" "$UNIO_TOKEN" "$BSN_SYSTEM" "$BSN" "$(ehr_system "${o%%:*}")" | code_of)"
  done

  # 10e. Who may do what in Idem.
  code_for() { idem -o /dev/null -w '%{http_code}' "$@"; }
  # report <port of the Idem> <token> <organisation whose EHR it is> → HTTP code
  report() {
    code_for -X PUT -H "Authorization: Bearer $2" -H 'Content-Type: application/fhir+json' \
      "https://nginx:$1/fhir/Patient?identifier=$(ehr_system "$3")%7Cverify-$run" -d "{\"resourceType\":\"Patient\",
        \"active\":true,\"identifier\":[{\"system\":\"$(ehr_system "$3")\",\"value\":\"verify-$run\"}],\"name\":[{\"family\":\"StackVerify\"}]}"
  }
  # unreport <organisation> <ehr_id> → HTTP code
  unreport() {
    code_for -X DELETE -H "Authorization: Bearer $(org_token "$1")" \
      "https://nginx:$(org 4 "$1")/fhir/Patient?identifier=$(ehr_system "$1")%7C$2"
  }
  assert_eq "Idem without a token" 401 "$(code_for 'https://nginx:8443/fhir/Patient/$ihe-pix')"
  assert_eq "Idem: a token without its scopes" 403 "$(idem_lookup 8443 "$TOKEN" "$BSN_SYSTEM" "$NEW_BSN" "$(ehr_system org-a)" | code_of)"
  assert_eq "Idem: Unio may not report an EHR" 403 "$(report 8443 "$UNIO_TOKEN" org-a)"
  assert_eq "Idem: organisation A may report an EHR of A" 201 "$(report 8443 "$ORG_A_TOKEN" org-a)"
  assert_contains "cleanup: that EHR" '^20[04]$' "$(unreport org-a "verify-$run")"
  # 400, not 403: Idem doesn't tell B that it knows the domain (release-to).
  assert_eq "Idem: organisation B may not report an EHR of A" 400 "$(report 8443 "$ORG_B_TOKEN" org-a)"
  assert_contains "Idem tells organisation A the EHR id of A" "\"$(ehr_of org-a)\"" \
    "$(idem_lookup 8443 "$ORG_A_TOKEN" "$BSN_SYSTEM" "$NEW_BSN" "$(ehr_system org-a)")"
  # For a lookup, 403 is IHE's code for a domain that doesn't exist. The answers are the same word for word.
  refused=$(idem_lookup 8443 "$ORG_B_TOKEN" "$BSN_SYSTEM" "$NEW_BSN" "$(ehr_system org-a)")
  assert_eq "Idem doesn't tell organisation B" 403 "$(printf '%s' "$refused" | code_of)"
  assert_eq "Idem: to organisation B, that domain is unknown" \
    "$(idem_lookup 8443 "$ORG_B_TOKEN" "$BSN_SYSTEM" "$NEW_BSN" http://nowhere.example/ehr-id | sed 's|http://nowhere.example/ehr-id|SYSTEM|g')" \
    "$(printf '%s' "$refused" | sed "s|$(ehr_system org-a)|SYSTEM|g")"
  assert_eq "Idem has no published port" "" "$(docker port freshehr-idem)$(docker port freshehr-nginx 8443 2>/dev/null)"

  if [ "${BETTER:-}" = 1 ]; then
    # 10f. Better: only with a token that has its roles, and only its openEHR API.
    better_aql() {
      curl -sk -o /dev/null -w '%{http_code}' "$@" -H 'Content-Type: application/json' \
        -d '{"q":"SELECT e/ehr_id/value FROM EHR e LIMIT 1"}' "$EDGE/better/rest/openehr/v1/query/aql"
    }
    assert_eq "Better with a token" 200 "$(better_aql -H "Authorization: Bearer $TOKEN")"
    assert_eq "Better without a token" 401 "$(better_aql)"
    assert_eq "Better: a token without its roles" 403 "$(better_aql -H "Authorization: Bearer $UNIO_TOKEN")"
    assert_eq "Better: no username and password" 401 "$(better_aql -u admin:admin)"
    assert_eq "Better's health is not published" 404 "$(curl -sk -o /dev/null -w '%{http_code}' "$EDGE/better/health")"
    assert_eq "Better has no published port" "" \
      "$(for c in better better-opensearch; do docker port "freshehr-$c"; done)"
    # The system_id in a composition id has to be the one in Unio's registry.
    assert_contains "Better's system_id is the one in Unio's registry" \
      "::$(sed -n 's/.*"systemId": "\([^"]*\)".*/\1/p' "$ROOT/docker/unio/registry-better.json")::" "$(unio_query "$NEW_BSN")"

    # 10g. Two communities: a person without a BSN, who is known at A and at C. The maiden
    # names are there to be looked for in the databases. Idem 2 sends C's to Idem 1 when that
    # asks for the person, which it doesn't do with a nickname or an old name.
    family=NoBsn$run
    for o in a c; do
      register "org-$o" "nobsn-$o" "" "{\"family\":\"$family\",\"given\":[\"Test\"]},{\"use\":\"maiden\",\"family\":\"$o$run\"}"
    done
    a2=$(id_of nobsn-a); a2_system=$(patient_system org-a); c_ehr_system=$(ehr_system org-c); c2_ehr=$(ehr_of nobsn-c)
    a2_uid=$(store_eps org-a nobsn-a); a2_uid=${a2_uid##*/}
    c2_uid=$(store_eps org-c nobsn-c); c2_uid=${c2_uid##*/}
    assert_contains "A person without a BSN, with a composition at A and at C" '^[^ ]+ [^ ]+ [^ ]+$' "$c2_ehr $a2_uid $c2_uid"
    # until_idem1_says <regex> → Idem 1's last answer for C's EHR of A's patient. It asks
    # Idem 2 in the background, hence the wait.
    idem1_on_c() { idem_lookup 8443 "$UNIO_TOKEN" "$a2_system" "$a2" "$c_ehr_system"; }
    until_idem1_says() {
      local answer deadline=$(( $(date +%s) + 30 ))
      while answer=$(idem1_on_c); \
        ! printf '%s' "$answer" | grep -qE "$1" && [ "$(date +%s)" -lt "$deadline" ]; do sleep 1; done
      printf '%s' "$answer"
    }
    # Unio's question makes Idem 1 look, so before it there is nothing on record.
    no_ehr='^\{"resourceType":"Parameters"\}'
    assert_contains "Idem 1 doesn't know C's EHR yet" "$no_ehr" "$(idem1_on_c)"
    # Right after a start, the first search takes about as long as Idem waits for one (2s).
    deadline=$(( $(date +%s) + 15 ))
    while found=$(unio_query "$a2" "$a2_system"); \
      ! printf '%s' "$found" | grep -qE "\"${c2_uid:-none}(::|\")" && [ "$(date +%s)" -lt "$deadline" ]; do sleep 1; done
    assert_contains "Unio finds the patient at C by name, asked by A's patient id" "\"${c2_uid:-none}(::|\")" "$found" \
      "$(printf '%s' "$found" | head -c 600)"
    assert_contains "Idem 1 keeps the match, with C's EHR id" "\"${c2_ehr:-none}\"" "$(until_idem1_says "$c2_ehr")"
    # C's maiden name must be in Idem 2's database and not in Idem 1's.
    in_database() {
      docker exec freshehr-postgres sh -c "pg_dump -U \"\$POSTGRES_USER\" --data-only $1" 2>/dev/null | grep -ci "$2"
    }
    assert_contains "Idem 2's database has C's maiden name of the patient" '^[1-9]' "$(in_database idem2 "c$run")"
    assert_contains "Idem 1's database has A's" '^[1-9]' "$(in_database idem "a$run")"
    assert_eq "Idem 1's database doesn't have C's" 0 "$(in_database idem "c$run")"
    # HAPI looks up the EHRs of a changed patient, and must leave the one at C alone.
    assert_eq "HAPI: the patient gets a BSN at A, after the match" 200 \
      "$(change org-a nobsn-a "s/\"identifier\":\[/&$(bsn "6$run" | sed 's|/|\\/|g'),/")"
    assert_contains "Idem 1 still has C's EHR id" "\"${c2_ehr:-none}\"" "$(idem1_on_c)"

    assert_eq "Idem 2: organisation A may not report an EHR of C" 400 "$(report 8444 "$ORG_A_TOKEN" org-c)"
    assert_eq "Idem 1: organisation C may not report an EHR of A" 400 "$(report 8443 "$ORG_C_TOKEN" org-a)"
    assert_eq "Idem 1: nobody may report an EHR of C there" 400 "$(report 8443 "$ORG_C_TOKEN" org-c)"
    # The same request twice, so that only the client certificate can make the difference.
    # nginx's container has no client key, hence idem for the second one.
    assert_eq "Idem 2: no patient discovery without a client certificate" 000 \
      "$(docker exec freshehr-idem curl -s --cacert /certs/idem2.crt -o /dev/null -w '%{http_code}' https://idem2:9443/xcpd)"
    assert_contains "Idem 2: with community 1's certificate it answers" '^[1-5][0-9][0-9]$' \
      "$(docker exec freshehr-idem curl -s --cacert /certs/idem2.crt --cert /certs/gateway.crt --key /certs/gateway.key \
        -o /dev/null -w '%{http_code}' https://idem2:9443/xcpd)"
    assert_eq "Idem 2 has no published port" "" "$(docker port freshehr-idem2)$(docker port freshehr-nginx 8444 2>/dev/null)"

    # HAPI doesn't report a delete, so this script does, as C's client.
    assert_contains "Organisation C deletes the patient in Idem 2" '^20[04]$' "$(unreport org-c "$c2_ehr")"
    assert_contains "Idem 1 follows: C's EHR is gone there" "$no_ehr" "$(until_idem1_says "$no_ehr")"
  fi

  # 10h. A lookup has the BSN in its address, which must not end up in nginx's log.
  nginx_log=$(docker logs --since "$started" freshehr-nginx 2>&1)
  assert_contains "nginx logs the lookups in Idem" '"GET /fhir/Patient/(\$|%24)ihe-pix HTTP' "$nginx_log"
  assert_eq "nginx's log has no BSN" 0 "$(printf '%s' "$nginx_log" | grep -cE "$BSN|$NEW_BSN")"

  # 10i. Last, because Unio remembers the lookup of the old BSN for binding-ttl (1m).
  deadline=$(( $(date +%s) + 75 ))
  while old=$(unio_query "$BSN"); ! printf '%s' "$old" | grep -q '"rows":\[\]' && [ "$(date +%s)" -lt "$deadline" ]; do
    sleep 3
  done
  assert_contains "Unio: the old BSN no longer finds the patient" '"rows":\[\].*"not-resolved"' "$old"
  if [ "${BETTER:-}" = 1 ]; then
    while gone=$(unio_query "$a2" "$a2_system"); printf '%s' "$gone" | grep -q "$c2_uid" && [ "$(date +%s)" -lt "$deadline" ]; do
      sleep 3
    done
    assert_eq "Unio: what C deleted is no longer found" 0 "$(printf '%s' "$gone" | grep -c "$c2_uid")"
    assert_contains "Unio: C's Idem answered that it has no such patient" '"id":"better","status":"not-resolved"' "$gone"
    assert_contains "Unio: what A has still is" "\"${a2_uid:-none}(::|\")" "$gone"
  fi

  # In Idem as well, or IDEM Admin would show these people after every run.
  for f in "$fed"/*; do
    f=${f##*/}; case "$f" in nobsn-*) name=org-${f#nobsn-};; *) name=$f;; esac
    [ "$f" = nobsn-c ] || assert_contains "cleanup: $f in Idem" '^20[04]$' "$(unreport "$name" "$(ehr_of "$f")")"
    assert_eq "cleanup: $f in HAPI" 200 "$(hapi DELETE "$name/Patient/$(id_of "$f")" | code_of)"
  done
  rm -f "$fed"/org-* "$fed"/nobsn-*; rmdir "$fed"
fi

finish
