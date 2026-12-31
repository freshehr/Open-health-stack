# freshehr-open-health-stack — working notes for Claude

## What this repo is

An openEHR → FHIR health-data stack in three IaC layers, all driven from the
root `Makefile` (run `make help`):

1. **docker-compose** (`docker/`) — the whole 8-service stack locally. This is
   the **verification environment**: every upgrade is proven here.
2. **Helm chart** (`charts/health-stack/`) — the same topology for Kubernetes.
   Verified via `make helm-lint` / `make helm-render` only (no live cluster
   needed for routine changes).
3. **Terraform** (`terraform/`) — Hetzner k3s provisioning that installs the
   chart.

Services: HAPI FHIR (+ openFHIR interceptor), EHRbase, openFHIR engine, hades
(FHIR terminology server, `/terminology` at the edge), Keycloak, oauth2-proxy,
one shared Postgres, nginx. With `FEDERATION=1` also **Unio** (openEHR federation
gateway + console, private image), **Idem** (PIX manager: which EHR a patient has in
each CDR, private image) and **ehrbase2** (a second CDR). With `BETTER=1`, which implies
`FEDERATION=1`, also a second community: **Better's CDR** (private registry, licence) with its own
OpenSearch, and **idem2**, the Idem of that community. Off by default: the default stack must work without a GHCR
login. On in `values-hetzner.yaml`.

## Gitignored prerequisites (needed before anything builds/runs)

- `docker/openfhir/license/openfhir-license.json` — vendor license
  (request at https://open-fhir.com#access).

- `docker/better/license/BetterEhrServer.license` — only for `BETTER=1`, plus
  `docker login hub.better.care`. The repo is public: never write down the name on it.

## Documentation

READMEs and `docs/` describe the repo as it is now: no history, no steps for coming from an older version, no
verification log. How to upgrade belongs in the `/upgrade-stack` skill, and constraints with their reasons here. Each topic has one home:
`README.md` (overview, local stack, auth, federation), `charts/health-stack/README.md` (values, routing, operations),
`docs/hetzner.md` (deploying, credentials, sizing).

## Image pins — every location

Compose and chart MUST declare the same tag for shared components;
`make versions` fails on any mismatch.

| Component        | Compose                            | Chart                                | Notes |
|------------------|------------------------------------|--------------------------------------|-------|
| ehrbase          | `docker/docker-compose.yml:94`     | `charts/health-stack/values.yaml:244`| version-coupled env, see below. `ehrbase2` uses the same pin in both layers |
| keycloak         | `docker/docker-compose.yml:363`    | `charts/health-stack/values.yaml:553`| |
| oauth2-proxy     | `docker/docker-compose.yml:445`    | `charts/health-stack/values.yaml:583`| |
| postgres         | `docker/docker-compose.yml:476`    | `charts/health-stack/values.yaml:597`| must stay the ehrbase vendor image |
| openfhir         | `docker/docker-compose.yml:517`    | `charts/health-stack/values.yaml:482`| must stay `openfhir-enterprise` |
| unio             | `docker/docker-compose.yml:338`    | `charts/health-stack/values.yaml:341`| private image; only runs with `FEDERATION=1` / `unio.enabled` |
| idem             | `docker/docker-compose.yml:279`    | `charts/health-stack/values.yaml:448`| never run two versions at once, see below; private image; only runs with `FEDERATION=1` / `idem.enabled` |
| better           | `docker/docker-compose.yml:197`     | `charts/health-stack/values.yaml:302`| stays 4.x for now, see below; private registry; only runs with `BETTER=1` / `better.enabled` |
| better-opensearch | `docker/docker-compose.yml:251`    | `charts/health-stack/values.yaml:325`| Better's search index |
| nginx            | `docker/docker-compose.yml:583`    | `charts/health-stack/values.yaml:454`| the chart uses it for Idem's https port and the front page; its edge is ingress-nginx |
| hapi (upstream)  | `docker/hapi/Dockerfile:25` (`ARG HAPI_BASE`) | —                         | the real HAPI pin; compose builds locally |
| hapi (interceptor) | `docker/hapi/Dockerfile:22` (`ARG INTERCEPTOR_VERSION`) | — | openFHIR interceptor; fetched at build from the GitHub release asset (`releases ≥ 2.0.0` ship the jar; older tags have none → build fails). No sha256 asset published upstream. |
| hapi (pushed)    | —                                  | `charts/health-stack/values.yaml:96` + `values-hetzner.yaml:50` (prod override — the tag terraform actually deploys) | team image on `ghcr.io/freshehr` (CI `build-images.yml`); chart pins an explicit release tag, not the chart version — produced by CI's `type=semver` on the `v<version>` git tag (or `make images-push IMAGE_TAG=<version>`). **`values-hetzner.yaml` overrides win for prod — bump the tag THERE too.** Publish the tag before `terraform apply`. |
| eps-mappings     | —                                  | `charts/health-stack/values.yaml:104` + `values-hetzner.yaml:53` | team image on `ghcr.io/freshehr`; same explicit-tag rule as hapi (pushed) |
| hades (jar)      | `docker/hades/Dockerfile:21` (`ARG HADES_VERSION` + `HADES_SHA256`, bumped in lockstep) | — | the real upstream pin; fetch the release's `.jar.sha256` asset |
| hades (pushed)   | `docker/docker-compose.yml:561`    | `charts/health-stack/values.yaml:111` + `values-hetzner.yaml:56` | team image `ghcr.io/freshehr/hades`; same explicit-tag rule as hapi (pushed) |

## Hard constraints (learned the hard way — do not "simplify" these away)

- **openFHIR must stay `openfhir/openfhir-enterprise`**, never the community
  `openfhir` image: only enterprise ships the Postgres repository
  (`openfhir.db.type=postgres`); community is Mongo-only and dies with
  "No qualifying bean … FhirConnectModelRepository".
- **`SPRING_CONFIG_ADDITIONAL_LOCATION: file:/app/application.yaml`** on the
  openfhir service is load-bearing: the Docker Hub image sets no WORKDIR, so
  the mounted config is silently ignored without it (symptom is a bean error,
  not a config error). See the comment at `docker/docker-compose.yml:525`.
- **Postgres must stay `ehrbase/ehrbase-v2-postgres`** — EHRbase needs the
  extensions/roles that vendor image pre-provisions.
- **Our init SQL is mounted with a `zz-` prefix** because scripts run in
  alphabetical order and the vendor's is `createdb.sql`; the `ehrbase2` block
  uses the roles it creates. `keycloak` must stay the last database created: the
  healthcheck waits for it. Init scripts only run on an empty volume.
- **The `ehrbase2` SQL repeats the vendor's `createdb.sql`** — compare them when
  the Postgres tag changes. It exists twice, as do the configs of Unio and both Idems and their two realms:
  `docker/` and `charts/health-stack/config/`, synced by hand.
- **Unio's `operator-issuer-uri` must never be empty**: Unio then serves `/admin`
  without authentication.
- **With federation, a CDR's ehr-id system must be the same in three places**:
  `<baseUrl>/openehr/ehr-id` of HAPI's `cdrs.yml`, a domain in Idem's config, and
  `<baseUrl>/ehr-id` of Unio's registry (its `baseUrl` ends in `/openehr`). If they
  differ, HAPI gets errors from Idem or Unio reports `not-resolved`. A new CDR needs
  all three.
- **Better stays on 4.x until a 5.x can start with our licence.** 5.0.0-A14 counts the EHRs for the
  limit in the licence before it has made its index, and stops. 5.x also reads other settings.
- **Better uses the shared Postgres 16, though it asks for 17.** Tested with 4.12.2 only: test a new version on 16
  before upgrading. Its pool is 40 by default; `-Ddb.pool.maxActive=10` in both layers keeps it small.
- **`max_connections=200` on the shared Postgres must stay**, in both layers: the pools of all services together
  can go over the default of 100.
- **Better gets its rights from realm roles `BETTER_ROLE_*`**, four of them inside `USER`. It takes the
  prefix off and knows only its own names. A realm that doesn't have them yet needs them added by hand (chart README, "Changing a realm").
- **Better accepts tokens only** (`AUTH_ALLOWED_TYPES: OAUTH2`). Never add `BASIC`: its built-in accounts
  would work then.
- **Only `/better/rest/openehr/v1/` is published**, in nginx.conf and ingress.yaml, never `/better`:
  `/better/health` shows the licence without a token. `make smoke FEDERATION=1` checks that.
- **Better's `system_id` is `default`** and can't be set. It is in every composition id and in
  `docker/unio/registry-better.json`, which is a separate file: Unio would report Better as missing
  when only `FEDERATION=1` runs. The file is also community 2.
- **HAPI needs interceptor ≥ 2.1.0 for `pixm`.** An older one ignores the setting
  without a message: HAPI works, but Unio finds nobody. `INTERCEPTOR_PIX_MODE` comes
  from the Makefile, so a plain `docker compose up` always means `local`.
- **Idem accepts reports for a CDR from one client only** (`source-client-id`): `hapi-svc` for both
  EHRbases, `org-c-svc` for Better at `idem2`. Any other client gets a 403.
- **A CDR belongs to one community.** Better's ehr-id system is `source-client-id: org-c-svc` at `idem2`, and
  `community:` at `idem`, which then refuses every report for it. So HAPI, which reports to `idem`, can't
  create EHRs in Better: `X-OpenEhrCdr: better` gives a 500. It stays in `cdrs.yml` for that reason: HAPI stores
  under an unknown name in the default CDR without a message. For the same reason HAPI gives a 500 for a change of
  the identifiers of a patient whom `idem` has matched at C: it wants to report the change for Better too.
- **Better's patient id domain must be an OID** (`urn:oid:2.999.2.1`): XCPD can't carry anything else. It is in the
  configuration of both Idems and in `registry-better.json`.
- **Patient discovery (`idem2:9443`) must not go through nginx**: Idem reads the client certificate itself, and
  `certificate-subject` must equal the subject of the certificate (Makefile, `templates/idem.yaml`).
- **`IDEM_DISCOVERY_ENABLED` comes from the Makefile**, so that `idem` doesn't look for a community that isn't there.
- **Two versions of Idem must never run at once** (1.1 and 1.2 for example: records written by
  the older one can't be found by name). Hence `strategy: Recreate` in the chart, and the
  startup probe: the first start migrates the database and answers nothing until then. Steps
  in the `/upgrade-stack` skill, "Deploy to Hetzner".
- **Never log the query of a request to Idem**: a lookup has the BSN in it. In front of Idem,
  nginx uses `log_format without_query` and `error_log … crit` (its error messages quote the
  whole request), and the Ingress has no access log. `make verify FEDERATION=1` checks nginx's log.
- **`public-path` of Unio (`/unio`) and Idem (`/idem`, `/idem2`) must match** the route (nginx.conf,
  ingress.yaml), which takes the path off, and the redirect addresses in their realm. Only
  `/ui`, `/admin` and Unio's `/v1` are published; Idem's `/fhir` and both `/actuator` stay inside.
- **The front page's Ingress path must stay `/$`**, never `/`: every path on that host is a regex,
  and `/` would publish a page where `/idem/fhir` and both `/actuator` must give a 404. The page itself
  (`charts/health-stack/config/landing.html`, also mounted by compose with `FEDERATION=1`) is
  written by `docs/architecture/build.py`: edit that.
- **EHRbase's openEHR `system_id` never follows the domain**: it is in every composition id and in
  Unio's registry. On Hetzner `ehrbase_node_name` in `terraform.tfvars` keeps the old one.
  See "Changing the domain" in `charts/health-stack/README.md`.
- **Unio calls Idem over https only**, and never sends its client secret over http.
  The Idems do the same. That is what nginx's unpublished ports 8443 (`idem`, Keycloak) and 8444 (`idem2`) are for
  (`docker/nginx/internal.conf`, only loaded with `FEDERATION=1`; chart: the nginx container in each Idem pod). The registry import can't
  contain secrets, so `make unio-registry` stores the one for each Idem in a second call.
- **EHRbase `MANAGEMENT_ENDPOINT_HEALTH_*` is version-coupled to the image tag
  and must match in BOTH layers**: ≥2.35 needs `…HEALTH_ACCESS: READ_ONLY`,
  ≤2.28 needs `…HEALTH_ENABLED: "true"`; Spring treats the pair as mutually
  exclusive, so the wrong one for the image generation crashes EHRbase at
  startup. Locations: `docker/docker-compose.yml` ehrbase env +
  `charts/health-stack/values.yaml` ehrbase.env.
- **Bump `charts/health-stack/Chart.yaml` `version:` on EVERY chart change** —
  terraform's helm provider only re-renders when that version changes;
  without a bump `terraform apply` silently reports "No changes".
- **Keycloak `--import-realm` never updates an existing realm.** The realm
  JSON is duplicated in `docker/keycloak/realm-freshehr.json` AND
  `charts/health-stack/config/realm-freshehr.json.tpl` — synced BY HAND; edit
  both. The same goes for `realm-unio-operators` and `realm-idem-operators`. To pick up realm changes: compose = `make destroy` (volume wipe);
  live cluster = "Changing a realm" in `charts/health-stack/README.md`.
- **The interceptor JAR is compiled against a specific HAPI FHIR library
  version** (its deps are `provided`-scope, so they bind to whatever the HAPI
  base image ships at runtime). Keep `ARG INTERCEPTOR_VERSION` compatible with
  `ARG HAPI_BASE`: a major HAPI bump means pinning a newer interceptor release
  built against that generation — NOT rebuilding from source. The JAR is fetched
  from the release asset (`curl -f`), so a version with no published `.jar`
  asset (anything below `2.0.0`) fails the build by design.
- **`make destroy` wipes hades' terminology data too** (`hades-data` volume).
  fhir.db self-restores on the next boot (entrypoint bootstrap — takes minutes;
  use `WAIT_TIMEOUT=420 make wait`), but any imported SNOMED/LOINC db is lost
  and must be re-imported (`make hades-snomed SNOMED_ZIP=...`).

## Known silent failure

Stale/colliding openFHIR mappers (reused Postgres volume, or IPS + EPS sets
loaded together) keep `$tofhir` answering **200** — but with a bare
`{Bundle, Composition}` and zero clinical resources. `make smoke` stays green
through this; **only `make verify` catches it** (`$tofhir` entry-count check).
Fix: `make destroy`, clean start.

## Canonical clean start

```bash
make destroy && make build && make up && make wait && make template && make bootstrap && make verify
```

With federation: pass `FEDERATION=1` to `up`, `wait`, `template`, `smoke`,
`verify` and `versions`, and run `make unio-registry` before `make verify`. With Better: `BETTER=1` on all of
these, `unio-registry` included.

## Test commands

| Command | What it proves |
|---|---|
| `make wait` | every service answers (incl. HAPI, which has no compose healthcheck, and hades via `/terminology`) |
| `make smoke` | auth matrix: 401 bare / 200 Bearer (incl. `/terminology/fhir/metadata`), health + discovery public |
| `make verify` | data plane: templates, tenant-visible mappings, EPS ingest → 201, AQL row, tofhir with real clinical resources, hades `$lookup` content, read-back |
| `make verify FEDERATION=1` | also: an EHR in each CDR through HAPI, EPS stored per CDR, one Unio query returning rows from both, a corrected BSN, and who may use Idem |
| `make verify BETTER=1` | also: a patient in all three CDRs, who may use Better, and the second community: a patient without a BSN found by name, no demographics of C at `idem`, and a deletion that is followed |
| `make versions` | declared pins (compose/Dockerfile/chart) vs running; fails on compose↔chart drift |
| `make helm-lint` / `make helm-render ENV=dev` | chart sanity (`ENV=hetzner` render needs out-of-band secrets) |
| UI: `cd ../freshehr-nictiz-ui/app && npm run stack:verify` | unit tests + register + seed + full Playwright e2e against the running stack |

## Upgrading container versions

Use the `/upgrade-stack` skill (`.claude/skills/upgrade-stack/SKILL.md`) — the
per-cycle runbook: discover releases, changelog checklist, pin both layers,
clean start, `make verify`, UI `stack:verify`, report.

## Follow-ups (recorded, out of scope so far)

- Pin the four unpinned terraform add-on Helm charts
  (`terraform/modules/k8s-apps/main.tf`).
- Stack e2e stays local-only (CI builds images and lints the chart, but the
  full compose e2e needs the gitignored license/JAR).
