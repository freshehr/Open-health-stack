---
name: upgrade-stack
description: Per-cycle runbook for bumping the stack's container images (EHRbase, Postgres, openFHIR, Keycloak, HAPI, hades, oauth2-proxy, nginx) — discovery, changelog checklist, pinning both layers, clean-start verification, and the upgrade report. Use when asked to upgrade, bump, or update the stack's container/image versions.
---

# /upgrade-stack — container upgrade runbook

Work through the steps in order. Do not skip the changelog checklist (step 4):
every constraint in it has already broken this stack once.

## 1. Preflight

- `git status` clean in BOTH repos (this one and `../freshehr-nictiz-ui`).
- Gitignored prerequisites present: `docker/openfhir/license/openfhir-license.json`, for federation
  also `docker/unio/license/license.jwt` and `docker/idem/license/license.jwt`, not expired.

## 2. Record "before"

Run `make versions` and save the table — it is the "before" half of the report.

## 3. Discover latest releases

| Component | Sources |
|---|---|
| EHRbase | https://github.com/ehrbase/ehrbase/releases + `https://hub.docker.com/v2/repositories/ehrbase/ehrbase/tags/?page_size=25` |
| ehrbase-v2-postgres | the tag the target EHRbase release documents (release notes / its docker-compose) — do NOT bump independently |
| HAPI | `https://hub.docker.com/v2/repositories/hapiproject/hapi/tags/?page_size=25` |
| openFHIR interceptor | `https://api.github.com/repos/openFHIR/openfhir-hapi-interceptor/releases` — pick the newest release that ships an `openfhir-hapi-interceptor-<ver>.jar` **asset** (check each release's `assets[]`; releases ≥ 2.0.0 do, older tags publish none). Confirm its `hapi.fhir.version` in the tag's `pom.xml` is compatible with the HAPI base you're pinning. |
| Keycloak | `https://quay.io/api/v1/repository/keycloak/keycloak/tag/?limit=25` + https://github.com/keycloak/keycloak/releases |
| oauth2-proxy | https://github.com/oauth2-proxy/oauth2-proxy/releases |
| openFHIR | `https://hub.docker.com/v2/repositories/openfhir/openfhir-enterprise/tags/?page_size=25` — enterprise ONLY; if the vendor publishes only `latest`, pin by digest and note it |
| hades | https://github.com/wardle/hades/releases (or `https://api.github.com/repos/wardle/hades/releases/latest`) |
| Unio | `https://hub.docker.com/v2/repositories/syntaric/unio/tags/?page_size=25` (1.9.0 and later) |
| Idem | `https://hub.docker.com/v2/repositories/syntaric/idem/tags/?page_size=25` (1.3.0 and later) |
| nginx | newest stable `-alpine` line (https://nginx.org/en/download.html) |

## 4. Changelog checklist (per component, before touching any pin)

- **EHRbase**: which `MANAGEMENT_ENDPOINT_HEALTH_*` property does the new
  version's bundled application.yml use? (≥2.35 `ACCESS`, ≤2.28 `ENABLED`;
  wrong one = startup crash; must match in compose AND chart.) Flyway/DB
  migration notes? Compatible `ehrbase-v2-postgres` tag?
- **Keycloak**: realm-import behavior or `kc.sh` flag changes? If the realm
  JSON needs touching, edit BOTH copies
  (`docker/keycloak/realm-freshehr.json` +
  `charts/health-stack/config/realm-freshehr.json.tpl`).
- **oauth2-proxy**: flag renames/removals (check the CHANGELOG for the
  `OAUTH2_PROXY_*` vars used in compose + chart).
- **HAPI + openFHIR interceptor** (two coupled pins, both in
  `docker/hapi/Dockerfile`):
  - The interceptor is compiled against a specific HAPI FHIR **library** version
    (its deps are `provided`-scope, resolved at runtime from the base image), so
    `ARG INTERCEPTOR_VERSION` and `ARG HAPI_BASE` must stay compatible. Check the
    interceptor tag's `pom.xml` `hapi.fhir.version` against the HAPI server image
    tag's bundled library (server image `vX.Y.0-*` bundles HAPI FHIR `X.Y.0`).
    Prefer a HAPI base whose library matches the interceptor's target exactly.
  - The interceptor JAR is fetched at build time via `curl -f` from the GitHub
    **release asset** — there is no local file and no mvn build. Only bump
    `INTERCEPTOR_VERSION` to a tag that publishes a
    `openfhir-hapi-interceptor-<ver>.jar` asset; a tag without one FAILS the
    build by design (that is the intended signal — do not fall back to building
    from source). Upstream ships **no `.sha256`** asset, so there's no checksum
    to pin (unlike hades).
- **hades**: Java baseline still 21? CLI flag changes to `install`/`serve`
  (used by `docker/hades/entrypoint.sh` and `make hades-snomed`)? On bump,
  update `ARG HADES_VERSION` **and** `ARG HADES_SHA256` in
  `docker/hades/Dockerfile` in lockstep — fetch the release's `.jar.sha256`
  asset for the checksum. The image tag in compose/chart is the TEAM tag
  (`ghcr.io/freshehr/hades:IMAGE_TAG`), not the upstream version.
- **Unio** (`FEDERATION=1` only): renamed or removed `unio.*` settings in
  `docker/unio/application.yml` and the chart's `unio-application.yml.tpl`?
  Changes to its Keycloak realm or to the registry import format?
- **Idem** (`FEDERATION=1` only): renamed or removed `idem.*` settings in
  `docker/idem/application.yml` and `community-2.yml`, and the chart's `idem-application.yml.tpl`
  and `idem2-application.yml.tpl`?
  Changes to the scopes (`ITI-83`, `ITI-104`) or to how it answers a lookup? HAPI's
  interceptor and Unio both depend on that. Does its changelog say "every node
  stopped", or that the first start migrates the database? Then follow step 12,
  "Upgrading Idem", and put it in the report. Changes to the
  client or role of IDEM Admin (both copies of `realm-idem-operators.json`)?
- **Better** (`BETTER=1` only): tags are in Better's own registry (`docker login
  hub.better.care`; list them with the registry API, `/v2/<repository>/tags/list`).
  Take a plain version, not one with a suffix (`-A14`, `-RG11`): those are
  pre-releases or builds for one customer. **5.x is a different setup**: other paths in
  the image, `application.yml` instead of `system.properties`, and a first admin account
  (`CDR_ADMIN_PASSWORD`). 5.0.0-A14 also could not do its first start with our licence.
  Which OpenSearch does the new version ask for? Better asks for Postgres 17 and uses our shared
  16, which was tested with 4.12.2 only: let a new version make its schema on 16, and run
  `make verify BETTER=1`. If it needs 17, it needs a Postgres of its own. There is no way back
  once Better has changed its database.
- **ehrbase-v2-postgres**: did the vendor's `createdb.sql` change? The `ehrbase2`
  block in `docker/ehrbase/init-db.sql` and in the chart repeats it.
- **nginx**: config syntax deprecations affecting `docker/nginx/nginx.conf` or
  the chart's `config/idem-nginx.conf` (Idem's https port)?

## 5. Apply the pins — every location, BOTH layers

- `docker/docker-compose.yml` (ehrbase, keycloak, oauth2-proxy, postgres,
  openfhir default, unio, idem, nginx, and the two of Better)
- `docker/hapi/Dockerfile` (`ARG HAPI_BASE` + `ARG INTERCEPTOR_VERSION`)
- `docker/hades/Dockerfile` (`ARG HADES_VERSION` + `ARG HADES_SHA256`, in lockstep)
- `charts/health-stack/values.yaml` (same tags as compose)
- Only if a team image changed (`docker/hapi`, `docker/hades`, `docker/openfhir/bootstrap`):
  its new release tag in `charts/health-stack/values.yaml` **and**
  `charts/health-stack/values-hetzner.yaml`, whose `images:` block wins on Hetzner; for
  hades also the default tag in `docker/docker-compose.yml`
- **Bump `charts/health-stack/Chart.yaml` `version:`** (terraform no-ops otherwise)

## 6. Clean start (compose = the verification environment)

```bash
make destroy && make build && make up && WAIT_TIMEOUT=420 make wait && make template && make bootstrap
```

(`make destroy` wipes the local db volume — acceptable: template/bootstrap/seed
recreate everything. It also wipes `hades-data`: the first `make up` afterwards
re-bootstraps fhir.db from the public package registry — takes minutes and
needs egress, hence the `WAIT_TIMEOUT=420` — and **any imported SNOMED/LOINC
db is lost and must be re-imported** with `make hades-snomed SNOMED_ZIP=...`.)

## 7. Stack gate

`make verify` must exit 0. On the bare-Composition tofhir failure: stale
mappers — `make destroy` and redo step 6.

If `ehrbase`, `postgres`, `keycloak`, `nginx`, HAPI, `curl`, `unio` or `idem` was bumped, repeat steps 6-7
with federation (needs both licences of step 1): `FEDERATION=1` on `up`, `wait`,
`template`, `verify` and `versions`, and `make unio-registry` before `make verify`.
If one of Better's two images or `postgres` was bumped, do the same with `BETTER=1` instead, on
`unio-registry` too (also needs Better's licence and `docker login hub.better.care`).

## 8. UI gate

`cd ../freshehr-nictiz-ui/app && npm run stack:verify` must exit 0. If the stack runs with
`FEDERATION=1` or `BETTER=1`, put the same in front: HAPI has no patients without an
organisation then.

## 9. Chart gate

`make helm-lint && make helm-render ENV=dev` (hetzner render needs
out-of-band secrets; lint covers both values files).

## 10. Report

- Before/after `make versions` tables.
- Test results (verify + stack:verify + helm gates).
- Changelog notes that mattered (step 4 findings).
- Deferred items (components deliberately NOT bumped, and why).

## 11. Rollback

```bash
git checkout -- docker/docker-compose.yml docker/hapi/Dockerfile \
  docker/hades/Dockerfile \
  charts/health-stack/values.yaml charts/health-stack/Chart.yaml
make destroy && make build && make up
```

## 12. Deploy to Hetzner (only when asked)

1. **Publish the team images** if one changed. `terraform apply` with a tag that GHCR
   doesn't have leaves the pod in `ImagePullBackOff`.

   ```bash
   git tag v<version> && git push origin v<version>   # CI (build-images.yml) pushes all three as <version>
   # or by hand, with a token that has write:packages:
   make images-push IMAGE_TAG=<version>
   ```

   GHCR creates a new package as private: make it public once, in its settings.
2. **Realm changes** reach a running Keycloak only by hand: "Changing a realm" in the
   chart README.
3. **Upgrading Idem?** Two versions must never run side by side, and an older one must
   not run on a migrated database. Stop it and make a backup before step 4. HAPI can't
   create patients until the new one runs.

   ```bash
   for i in idem idem2; do                               # idem2 only if it runs
     kubectl scale deploy/$i -n health-stack --replicas=0
     kubectl wait --for=delete pod -l app.kubernetes.io/name=$i -n health-stack --timeout=2m
     kubectl exec -n health-stack postgres-0 -- pg_dump -U postgres -Fc $i > $i.dump
   done
   ```

   Helm starts it again. The first start migrates the database;
   `idem.startupFailureThreshold` allows 10 minutes. To go back: stop Idem, restore the
   dump, and only then deploy the older version.

   ```bash
   kubectl exec -i -n health-stack postgres-0 -- pg_restore -U postgres -d idem --clean --if-exists < idem.dump   # and idem2
   ```
4. **Apply**, and check that every pod has the new image. "No changes" means that the
   version in `Chart.yaml` wasn't bumped.

   ```bash
   terraform -chdir=terraform/envs/hetzner apply
   kubectl get pods -n health-stack -o custom-columns=NAME:.metadata.name,IMAGE:.spec.containers[*].image
   ```

   **Coming from a chart older than 0.10.0, with Unio or Idem?** Their images come from Docker Hub now, and
   need a licence instead of the pull secret `ghcr-pull`.

   *Before applying*, create the Secrets `unio-license` and `idem-license` (chart README, "Federation").
   Without them those pods never start, HAPI can't create patients, and the apply fails after 15 minutes.
   Idem is upgraded too, so do step 3 as well.

   *While applying*, every pod that has `ghcr-pull` in its definition restarts, Postgres included. The stack is
   down for a few minutes.

   *After applying*, look for `is licensed to` in the logs:

   ```bash
   for d in unio idem idem2; do kubectl logs -n health-stack deploy/$d -c ${d%2} | grep 'is licensed to'; done   # idem2 only with Better
   ```

   Once everything works, delete the Secret `ghcr-pull` and revoke its GitHub token, if nothing else uses them.
   Until then you can go back: GHCR still has the older versions, and the older chart needs that Secret. For
   Idem, restore the backup of step 3 as well.

   **Coming from a chart older than 0.9.0, with Idem?** Two things changed. HAPI has a tenant
   per organisation, and Better's CDR is a community of its own, with `idem2`. Until the steps
   below are done, the demo EHR shows no patients and can't create one.

   *Before applying*, with Better, save which patients have an EHR in Better. `idem` forgets them after the
   upgrade, because `idem2` doesn't know them yet. The file holds BSNs: delete it afterwards.

   ```bash
   kubectl exec -n health-stack postgres-0 -- psql -U postgres -d idem -AtF' ' -c "
     SELECT p.reg_value, b.value FROM patient p JOIN patient_identifier b ON b.patient_id = p.id
       AND b.kind <> 'REPLACED' AND b.system = 'http://fhir.nl/fhir/NamingSystem/bsn'
     WHERE p.status = 'ACTIVE' AND p.reg_system = 'http://better:8080/better/rest/openehr/ehr-id'" > better-patients.txt
   ```

   Also make a backup of the database `idem` (step 3) and of `hapi`:
   `kubectl exec -n health-stack postgres-0 -- pg_dump -U postgres -Fc hapi > hapi.dump`.
   With Better, create the database `idem2` with
   `init-db-idem2.sql.tpl` (chart README, "Turning it on in a running cluster").

   *After applying*, in this order:

   1. Bring both realms up to date (step 2). New in `freshehr`: the scopes `ITI-93` and
      `ITI-94`, and the clients `org-a-svc`, `org-b-svc`, `org-c-svc`, `idem-1` and `idem-2`.
      `hapi-svc` no longer needs `ITI-83` and `ITI-104`. In `idem-operators`: the
      `/idem2/ui/` addresses of `idem-ui`. The realm files that the cluster has now, secrets
      included, are in the Secret `keycloak-realm`. Not before applying: until then it holds
      the old ones.
   2. Run the commands of "Unio's registry" in the chart README. They move the source
      `better` to the new community, and define `client_secret` and `D`, used below.
   3. Move HAPI's patients to organisation A ("Turning it on in a running cluster" in the chart
      README), once no HAPI pod of the old version is left. Then report them to `idem` under their
      new patient id, as organisation A. Every line should give a 200, and there should be as many
      as organisation A has patients with an EHR; this reads the first 200. Without this, a patient
      without a BSN can't get any new data.

      ```bash
      token() { curl -s "https://$D/auth/realms/freshehr/protocol/openid-connect/token" -d grant_type=client_credentials \
        -d client_id="$1" -d client_secret="$(client_secret freshehr "$1")" | jq -r .access_token; }
      TOKEN=$(token org-a-svc)
      S=http://ehrbase:8080/ehrbase/rest/openehr/ehr-id
      curl -s "https://$D/fhir/org-a/Patient?_count=200" -H "Authorization: Bearer $(token api-client)" |
        jq -c --arg s "$S" '.entry[]?.resource | (.identifier[]? | select(.system == "http://openehr.org/NamingSystem/ehr-id"
            and .assigner.display == "local").value) as $ehr
          | {resourceType, active: true, name, gender, birthDate, identifier: ([{system: $s, value: $ehr},
              {system: "http://hapi:8080/fhir/org-a/Patient", value: .id}]
              + [.identifier[] | select(.system == "http://fhir.nl/fhir/NamingSystem/bsn") | {system, value}])}
          | del(.. | nulls)' |
        while read -r patient; do
          kubectl exec -i -n health-stack deploy/idem -c idem -- curl -sS -o /dev/null -w '%{http_code}\n' -X PUT \
            -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/fhir+json' --data-binary @- \
            "http://localhost:8080/fhir/Patient?identifier=$S%7C$(jq -r '.identifier[0].value' <<< "$patient")" <<< "$patient"
        done
      ```
      An EHR that such a patient also has in EHRbase 2 or Better isn't organisation A's any more.
      Unio still finds it by BSN (Better: after step 5). HAPI does once the person is registered at
      organisation B or C with the same BSN. Without a BSN neither can.
   4. Deploy version 1.1.0 or later of the demo EHR, with its `values-hetzner.yaml`, which lists the
      organisations. An older version needs the address of organisation A, and works for A only:
      `helm upgrade nictiz-ui … --reuse-values --set upstreams.fhirBase=http://hapi:8080/fhir/org-a`.
   5. With Better, report the saved patients to `idem2`, as organisation C. Every line should give a 201. The
      token is valid for 5 minutes; running it again does no harm (200).

      ```bash
      TOKEN=$(token org-c-svc)
      S=http://better:8080/better/rest/openehr/ehr-id
      while read -r ehr bsn; do
        jq -n --arg s "$S" --arg e "$ehr" --arg b "$bsn" '{resourceType: "Patient", active: true, identifier: [
            {system: $s, value: $e}, {system: "http://fhir.nl/fhir/NamingSystem/bsn", value: $b}]}' |
          kubectl exec -i -n health-stack deploy/idem2 -c idem -- curl -sS -o /dev/null -w '%{http_code}\n' -X PUT \
            -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/fhir+json' --data-binary @- \
            "http://localhost:8080/fhir/Patient?identifier=$S%7C$ehr"
      done < better-patients.txt
      ```

   Patients without a BSN aren't in the file. Unio no longer finds their data in Better.
