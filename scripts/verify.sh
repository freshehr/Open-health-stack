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
# Better's CDR to those checks as the third one.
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
# Patient first: the fixture Composition's subject references it, and without
# an existing Patient the interceptor answers "No EHR ID found for patient".
pcode=$(curl -sk -o /dev/null -w '%{http_code}' -X PUT \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/fhir+json' \
  -d "{\"resourceType\":\"Patient\",\"id\":\"$PATIENT_ID\",\"identifier\":[{\"system\":\"http://fhir.nl/fhir/NamingSystem/bsn\",\"value\":\"999990019\"}],\"name\":[{\"family\":\"StackVerify\",\"given\":[\"Test\"]}]}" \
  "$EDGE/fhir/Patient/$PATIENT_ID")
case "$pcode" in
  200|201) pass "PUT /fhir/Patient/$PATIENT_ID ($pcode)";;
  *)       fail "PUT /fhir/Patient/$PATIENT_ID (HTTP $pcode)";;
esac

headers=$(mktemp); body=$(mktemp)
bcode=$(curl -sk -o "$body" -D "$headers" -w '%{http_code}' -X POST \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/fhir+json' \
  --data-binary @"$BUNDLE_FIXTURE" "$EDGE/fhir")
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
  *)                target="$EDGE/fhir/Patient/$PATIENT_ID";;
esac
gcode=$(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $TOKEN" "$target")
assert_eq "FHIR read-back GET $target" 200 "$gcode"

# ── 9. Cleanup ───────────────────────────────────────────────────────────────
# Remove the verify Patient: it has no UI-created EHR link, and leaving it in
# the HAPI patient list breaks the nictiz-ui e2e suite (its selectPatient
# helper picks the LAST listed patient and then waits forever for a
# composition view this patient can't render).
dcode=$(curl -sk -o /dev/null -w '%{http_code}' -X DELETE \
  -H "Authorization: Bearer $TOKEN" "$EDGE/fhir/Patient/$PATIENT_ID")
case "$dcode" in
  200|204) pass "cleanup: deleted Patient/$PATIENT_ID";;
  *)       fail "cleanup: DELETE Patient/$PATIENT_ID (HTTP $dcode)";;
esac

# ── 10. Federation (FEDERATION=1 only) ───────────────────────────────────────
# One patient through the whole chain: HAPI creates an EHR in each CDR and reports
# it to Idem, Unio finds them there. With new BSNs on every run, because Idem and
# Unio remember the ones from earlier runs.
if [ "${FEDERATION:-}" = 1 ]; then
  echo
  # Per CDR: its id in HAPI and its context path, which is its host name as well.
  CDRS="local:ehrbase ehrbase2:ehrbase2"
  [ "${BETTER:-}" != 1 ] || CDRS="$CDRS better:better"
  cdr_ids=$(for cdr in $CDRS; do printf ',%s' "${cdr%%:*}"; done)
  echo "Federation (Idem + Unio; CDRs: ${cdr_ids#,}):"
  BSN_SYSTEM=http://fhir.nl/fhir/NamingSystem/bsn
  run=$(printf '%08d' $(( $(date +%s) % 100000000 )))
  BSN=9$run; NEW_BSN=8$run
  started=$(date +%s)

  # The token Unio itself asks Idem with.
  UNIO_TOKEN=$(KC_API_CLIENT_ID=unio KC_API_CLIENT_SECRET="${KC_UNIO_CLIENT_SECRET:-dev-unio-client-secret}" \
    KC_TOKEN_SCOPES=ITI-83 fetch_token)
  [ -n "$UNIO_TOKEN" ] || fail "no token for the client unio — is it in the realm? An existing realm is never updated: make destroy, or add it by hand"
  # Idem has no route from the host. This takes the one Unio uses, certificate check included.
  idem() {
    docker exec freshehr-nginx curl -sS --cacert /etc/nginx/certs/internal.crt "$@"
  }
  # idem_lookup <bsn> <ehr-id system> → the answer, HTTP code on the last line
  idem_lookup() {
    idem -G -w '\n%{http_code}' -H "Authorization: Bearer $UNIO_TOKEN" 'https://nginx:8443/fhir/Patient/$ihe-pix' \
      --data-urlencode "sourceIdentifier=$BSN_SYSTEM|$1" --data-urlencode "targetSystem=$2"
  }
  # unio_query <bsn> → the answer, HTTP code on the last line
  unio_query() {
    curl -sk -w '\n%{http_code}' -X POST -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/json' -H 'Accept: application/json' \
      -d "{\"q\":\"SELECT c/uid/value AS uid FROM EHR e CONTAINS COMPOSITION c WHERE e/ehr_status/subject/external_ref/id/value = '$1'\"}" \
      "$EDGE/unio/v1/query/aql"
  }

  # 10a. Creating a Patient creates an EHR in each CDR, and Idem knows them.
  # POST, so HAPI assigns a new id: the interceptor only creates EHRs when a
  # Patient is created, and re-PUTting a deleted id counts as an update.
  patient=$(curl -sk -X POST -H "Authorization: Bearer $TOKEN" -H "X-OpenEhrCdr: ${cdr_ids#,}" \
    -H 'Content-Type: application/fhir+json' \
    -d "{\"resourceType\":\"Patient\",\"identifier\":[{\"system\":\"$BSN_SYSTEM\",\"value\":\"$BSN\"}],\"name\":[{\"family\":\"StackVerifyFederation\"}]}" \
    "$EDGE/fhir/Patient" | tr -d ' \n')
  FED_PATIENT_ID=$(printf '%s' "$patient" | sed -n 's/^{"resourceType":"Patient","id":"\([^"]*\)".*/\1/p')
  # <cdr id> → the ehr_id HAPI stored for it on the Patient.
  ehr_id_for() {
    printf '%s' "$patient" | sed -n "s/.*ehr-id\",\"value\":\"\([^\"]*\)\",\"assigner\":{\"display\":\"$1\"}.*/\1/p"
  }
  ehr_ids=$(for cdr in $CDRS; do echo "$(ehr_id_for "${cdr%%:*}")"; done)
  assert_eq "HAPI Patient create → a different EHR in each CDR" "$(echo $CDRS | wc -w)" \
    "$(printf '%s\n' "$ehr_ids" | grep . | sort -u | wc -l)" "$(printf '%s' "$patient" | head -c 300)"
  for cdr in $CDRS; do
    host=${cdr#*:}; ehr=$(ehr_id_for "${cdr%%:*}")
    assert_contains "Idem knows the EHR in $host" "\"${ehr:-none}\"" \
      "$(idem_lookup "$BSN" "http://$host:8080/$host/rest/openehr/ehr-id")" \
      "does HAPI run in pixm mode? make up FEDERATION=1"
  done

  # 10b. Data stored in every CDR comes back from one Unio query.
  uids=""
  for cdr in $CDRS; do
    set -- "${cdr%%:*}" "/${cdr#*:}/"
    loc=$(sed "s/$PATIENT_ID/$FED_PATIENT_ID/" "$BUNDLE_FIXTURE" | curl -sk -o /dev/null -D - -X POST \
      -H "Authorization: Bearer $TOKEN" -H "X-OpenEhrCdr: $1" -H 'Content-Type: application/fhir+json' \
      --data-binary @- "$EDGE/fhir" | sed -n 's/^[Ll]ocation:[[:space:]]*//p' | tr -d '\r')
    case "$loc" in
      *"$2"*/composition/*) pass "EPS bundle with X-OpenEhrCdr: $1 → stored in $1"; uids="$uids $1=${loc##*/}";;
      *) fail "EPS bundle with X-OpenEhrCdr: $1 → Location '${loc:-none}' (want one under $2)";;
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

  # 10c. A corrected BSN replaces the old one everywhere.
  ucode=$(printf '%s' "$patient" | sed "s/\"$BSN\"/\"$NEW_BSN\"/" | curl -sk -o /dev/null -w '%{http_code}' -X PUT \
    -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/fhir+json' --data-binary @- \
    "$EDGE/fhir/Patient/$FED_PATIENT_ID")
  assert_eq "HAPI Patient update with a corrected BSN" 200 "$ucode" "interceptor older than 2.1.0?"
  assert_rows "Unio query by the corrected BSN" "$(unio_query "$NEW_BSN")"
  assert_eq "Idem no longer knows the old BSN" 404 \
    "$(idem_lookup "$BSN" http://ehrbase:8080/ehrbase/rest/openehr/ehr-id | tail -n1)"
  # 10d. Who may do what in Idem.
  code_for() { idem -o /dev/null -w '%{http_code}' "$@"; }
  assert_eq "Idem without a token" 401 "$(code_for 'https://nginx:8443/fhir/Patient/$ihe-pix')"
  assert_eq "Idem: Unio may not report an EHR" 403 "$(code_for -X PUT -H "Authorization: Bearer $UNIO_TOKEN" \
    -H 'Content-Type: application/fhir+json' -d '{"resourceType":"Patient"}' \
    "https://nginx:8443/fhir/Patient?identifier=http://ehrbase:8080/ehrbase/rest/openehr/ehr-id%7Cverify")"
  assert_eq "Idem: a token without its scopes" 403 "$(code_for -G -H "Authorization: Bearer $TOKEN" \
    'https://nginx:8443/fhir/Patient/$ihe-pix' --data-urlencode "sourceIdentifier=$BSN_SYSTEM|$NEW_BSN")"
  assert_eq "Idem has no published port" "" "$(docker port freshehr-idem)$(docker port freshehr-nginx 8443 2>/dev/null)"

  # 10e. Better: only with a token that has its roles, and only its openEHR API.
  if [ "${BETTER:-}" = 1 ]; then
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
  fi

  # 10f. A lookup has the BSN in its address, which must not end up in nginx's log.
  nginx_log=$(docker logs --since "$started" freshehr-nginx 2>&1)
  assert_contains "nginx logs the lookups in Idem" '"GET /fhir/Patient/(\$|%24)ihe-pix HTTP' "$nginx_log"
  assert_eq "nginx's log has no BSN" 0 "$(printf '%s' "$nginx_log" | grep -cE "$BSN|$NEW_BSN")"

  # 10g. Last, because Unio remembers the lookup of the old BSN for binding-ttl (1m).
  deadline=$(( $(date +%s) + 75 ))
  while old=$(unio_query "$BSN"); ! printf '%s' "$old" | grep -q '"rows":\[\]' && [ "$(date +%s)" -lt "$deadline" ]; do
    sleep 3
  done
  assert_contains "Unio: the old BSN no longer finds the patient" '"rows":\[\].*"not-resolved"' "$old"

  dcode=$(curl -sk -o /dev/null -w '%{http_code}' -X DELETE \
    -H "Authorization: Bearer $TOKEN" "$EDGE/fhir/Patient/$FED_PATIENT_ID")
  assert_eq "cleanup: deleted Patient/$FED_PATIENT_ID" 200 "$dcode"
fi

finish
