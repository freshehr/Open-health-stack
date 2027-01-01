# freshehr-open-health-stack

An **openEHR → FHIR** health-data stack: HAPI FHIR, EHRbase, the openFHIR mapping engine, a terminology server and
Keycloak, with optional federation over several openEHR CDRs. It ships as three layers that build on each other:

| Layer | Path | What it stands up |
|---|---|---|
| Local | [`docker/`](docker/) | the whole stack with `docker compose` |
| Kubernetes | [`charts/health-stack/`](charts/health-stack/) | the same services as a Helm chart ([chart README](charts/health-stack/README.md)) |
| Cloud | [`terraform/envs/hetzner/`](terraform/envs/hetzner/) | a Hetzner k3s cluster with the chart installed ([docs/hetzner.md](docs/hetzner.md)) |

## Architecture

```mermaid
flowchart LR
    client([Client])
    subgraph edge[Edge]
        nginx[nginx / ingress-nginx]
        o2p[oauth2-proxy]
    end
    hapi[HAPI FHIR<br/>+ openFHIR interceptor]
    kc[Keycloak<br/>realm freshehr]
    openfhir[openFHIR engine]
    ehrbase[EHRbase CDR]
    hades[hades<br/>terminology server]
    pg[(Postgres<br/>one database per service)]

    client --> nginx
    nginx -->|/fhir| hapi
    nginx -->|/ehrbase| ehrbase
    nginx -->|/openfhir| openfhir
    nginx -->|/terminology| hades
    nginx -->|/auth| kc
    nginx -.->|"auth_request for<br/>/fhir and /terminology"| o2p
    o2p -.->|validate token| kc
    hapi -->|map EPS| openfhir
    hapi -->|openEHR REST| ehrbase
    openfhir -->|openEHR REST| ehrbase
    hapi & ehrbase & openfhir & kc --- pg
```

- **HAPI FHIR** is the FHIR server. The
  [openFHIR interceptor](https://github.com/openFHIR/openfhir-hapi-interceptor) in it sends patient summaries through
  openFHIR into the CDR, and creates an EHR for every new patient. All other FHIR traffic goes to HAPI's own store.
- **EHRbase** is the openEHR CDR, the system of record for clinical data.
- **openFHIR** maps between openEHR and FHIR. It ships with the mappings for one template, `EPS Patient Summary`, in
  [`docker/openfhir/bootstrap/`](docker/openfhir/bootstrap/).
- **hades** ([wardle/hades](https://github.com/wardle/hades)) serves FHIR terminology operations such as `$lookup` and
  `$expand`. It comes with the FHIR core packages; [SNOMED CT and LOINC](#snomed-ct-and-loinc) are optional. No other
  service calls it yet.
- **Keycloak** issues all tokens, and **oauth2-proxy** checks them at the edge for the services that can't do it themselves.

Optional, see [Federation](#federation): **Unio** (one query over several CDRs), **Idem** (which EHR a patient has in each
CDR), a second EHRbase, and a second community with Better's CDR.

How a real application uses all this is described in [docs/demo-ehr-flows.md](docs/demo-ehr-flows.md).

## Running it locally

You need Docker with Compose, `make`, and an **openFHIR license**: the engine doesn't start without it. Request one at
<https://open-fhir.com#access> and save it as `docker/openfhir/license/openfhir-license.json`.

```bash
make build                    # HAPI and hades images
make up                       # also creates docker/.env and the TLS certificates
WAIT_TIMEOUT=420 make wait    # the first start of hades downloads its FHIR packages, which takes minutes
make template                 # uploads the templates to EHRbase
make bootstrap                # loads the mappings and ConceptMaps into openFHIR
make verify                   # posts a patient summary and checks it all the way through
```

`make template` and `make bootstrap` are needed once per fresh stack. `make down` stops the stack, `make destroy` also
deletes all data, and `make help` lists everything else. Settings are in `docker/.env`, made from
[`.env.example`](.env.example).

```bash
curl -k -H "Authorization: Bearer $(make token)" https://localhost/fhir/metadata
```

| Route | Service | Who checks the token |
|---|---|---|
| `/fhir` | HAPI FHIR | nginx, with oauth2-proxy |
| `/ehrbase` | EHRbase | EHRbase |
| `/openfhir` | openFHIR | openFHIR, with a scope per API; `/openfhir/health` is public |
| `/terminology/fhir` | hades | nginx, with oauth2-proxy |
| `/auth` | Keycloak | public |

Without a token the first four answer 401. `make smoke` checks that.

[`docker-compose.override.yml`](docker/docker-compose.override.yml) also publishes the services directly: HAPI on 8080,
EHRbase on 8082, openFHIR on 8083 and hades on 8084. **HAPI and hades have no authentication there.** Rename the file to run
without these ports.

### When something fails

| Symptom | Cause |
|---|---|
| `422 Could not retrieve template` | the template isn't in the CDR: `make template` |
| `No such … ConceptMap exists`, or no context found | the mappings aren't loaded: `make bootstrap` |
| `No EHR ID found for patient …` | the chain works, but this Patient isn't in HAPI yet |
| `Token request failed … invalid_client` | the `openfhir.oauth2` block of HAPI is incomplete; it needs token URL, client id and secret |
| openFHIR: `No qualifying bean of type FhirConnectModelRepository` | the image must be `openfhir-enterprise`; the community one has no Postgres support |
| `$tofhir` answers 200 with only a `Composition` in the Bundle | mapping sets collide, see below |

**Mapping sets collide.** openFHIR keys its mappers by archetype, not by template, so the EPS and IPS sets can't be loaded
together. The bootstrap response then lists the losers as `FAILED`, while `$tofhir` keeps answering 200 without any clinical
resources. `make verify` catches this. `make destroy` and a clean start fix it.

## Authentication

Everything uses tokens of the Keycloak realm `freshehr`, which is imported from
[`realm-freshehr.json`](docker/keycloak/realm-freshehr.json) on the first start. Its clients:

| Client | Used by |
|---|---|
| `api-client` | external callers and `make token`; may request every openFHIR scope |
| `hapi-svc` | HAPI, for its calls to the CDRs and openFHIR (`openfhir.map`) |
| `unio` | Unio's patient lookups in Idem (`ITI-83`) |
| `org-a-svc`, `org-b-svc`, `org-c-svc` | HAPI, for the patients of each organisation in Idem (`ITI-83`, `ITI-104`); only with `FEDERATION=1`, C only with `BETTER=1` |
| `idem-1`, `idem-2` | the Idem of each community, for its calls to the other (`ITI-83` and `ITI-94`; `ITI-93`); only with `BETTER=1` |
| `oauth2-proxy` | the check at the edge; also the audience of every service token |

- **openFHIR's scopes must be requested**: `opt.*`, `fc.*` and `conceptmap.*` (each `c`, `r`, `u` or `d`), `openfhir.map`
  and `openfhir.insights`. `make token` requests all of them.
- **openFHIR stores its data per tenant**, taken from the `tenant` claim, which is `freshehr` for every client here. What
  the engine loads by itself at startup lands in another tenant, which is why `make bootstrap` is needed.
- **EHRbase** needs the role `USER`, and `ADMIN` for `/rest/admin/**`. It also accepts any token with the scope `profile`
  on its other endpoints.
- **The issuer** is `http://keycloak:8080/auth/realms/freshehr` in compose, also for tokens fetched from
  `http://localhost:8081/auth/…`. Browser logins to this realm therefore don't work locally. The admin console does:
  <http://localhost:8081/auth/admin/>, `admin` / `admin`.
- **Applications** next to the stack, such as [freshehr-nictiz-ui](https://github.com/freshehr/Nictiz-ui), register their
  own clients and users in the realm when they are installed.

The passwords and secrets in this repo are for local development only.

## Federation

Off by default. `FEDERATION=1` adds three services:

- **Unio**, an openEHR federation gateway: one AQL query returns a patient's data from every connected CDR.
- **Idem**, a patient identity (PIX) manager. It knows which EHR a patient has in each CDR.
- **ehrbase2**, a second EHRbase, so that there is something to federate.

It also splits HAPI into **organisations**. Each has its own patients and its own CDR, and sees nothing of the others:

| Organisation | Its patients | Its CDR |
|---|---|---|
| A | `/fhir/org-a/Patient` | EHRbase |
| B | `/fhir/org-b/Patient` | EHRbase 2 |
| C (`BETTER=1`) | `/fhir/org-c/Patient` | Better |

They are HAPI tenants, which saves running a HAPI for each. An address without one, such as `/fhir/Patient`, answers 400.
Every token gets into all three: tenants keep the data apart, not the callers.

Unio and Idem each need a **licence** of their own, and don't start without it. Write to info@syntaric.com to get them. Save
them under these names, and pass `FEDERATION=1` to every command:

```bash
cp <your Unio licence> docker/unio/license/license.jwt   # ignored by git
cp <your Idem licence> docker/idem/license/license.jwt   # ignored by git
make build && make up FEDERATION=1 && WAIT_TIMEOUT=420 make wait FEDERATION=1
make template FEDERATION=1 && make bootstrap
make unio-registry            # tells Unio about the CDRs and Idem
make verify FEDERATION=1
```

| Route | Service | Access |
|---|---|---|
| `/unio/v1/query/aql` | Unio | `freshehr` token, passed on to each CDR |
| `/unio/ui/` | Unio console | `admin@unio` / `admin` or `viewer@unio` / `viewer` |
| `/unio/admin/` | Unio's registry API | token of the realm `unio-operators` |
| `/idem/ui/` | IDEM Admin, every patient record | `admin@idem` / `admin` |
| `/idem/admin/` | API of IDEM Admin | token of the realm `idem-operators` |
| `/ehrbase2` | second EHRbase | `freshehr` token |
| `/better/rest/openehr/v1/` | Better's CDR (`BETTER=1`) | `freshehr` token |
| `/idem2/ui/`, `/idem2/admin/` | IDEM Admin of the second community (`BETTER=1`) | as for `/idem` |

Register the same person at both organisations, then query both CDRs by BSN:

```bash
for org in org-a org-b; do
  curl -k -X POST https://localhost/fhir/$org/Patient \
    -H "Authorization: Bearer $(make token)" -H 'Content-Type: application/fhir+json' \
    -d '{"resourceType":"Patient","identifier":[{"system":"http://fhir.nl/fhir/NamingSystem/bsn","value":"999990020"}],"name":[{"family":"Test"}]}'
done

curl -k -X POST https://localhost/unio/v1/query/aql \
  -H "Authorization: Bearer $(make token)" -H 'Content-Type: application/json' \
  -d "{\"q\":\"SELECT c/uid/value AS uid FROM EHR e CONTAINS COMPOSITION c WHERE e/ehr_status/subject/external_ref/id/value = '999990020'\"}"
```

`rows` stays empty until data is stored for the patient; `meta.federation` shows which CDRs were queried.

**How Unio finds a patient.** The person above is two patients in HAPI, each with an EHR in another CDR. HAPI reports every
EHR it creates to Idem, together with the patient's BSN, name, birth date and gender. Idem links the two by the BSN, and
Unio asks it for the EHRs that go with a BSN.

- Unio and Idem stop when their licence expires. Both consoles show the date, and warn from 30 days before it. To renew one,
  replace the file; no restart is needed.
- While Idem is down, HAPI can't create patients or store openEHR data (it answers 500 and leaves nothing behind), and Unio
  answers 424.
- Unio remembers a lookup for a minute, so a corrected BSN takes that long to have effect.
- Patients created while the stack ran without federation belong to no organisation, and HAPI doesn't show them. This
  moves them to organisation A, with their ids and their EHRs in EHRbase:

  ```bash
  docker exec -i freshehr-postgres psql -U postgres -d hapi < scripts/patients-to-org-a.sql && docker restart freshehr-hapi
  ```

  Unio finds each of them by BSN once data is stored for them again. By their patient id it often can't: it refuses an id as
  short as the ones HAPI gave them (`FED_IDENTIFIER_HYGIENE`). With federation, new patients get longer ones.
- An organisation reports only its own EHRs to Idem, and only Unio and the organisation itself are told an EHR id
  (`source-client-id` and `release-to` in [`idem/application.yml`](docker/idem/application.yml)).
- HAPI doesn't report it when a patient is deleted. Idem keeps them until somebody removes them there.
- Idem's FHIR API has no public route. Unio only calls it over https, through an unpublished port of nginx. nginx logs the
  requests to Idem without their query, because a lookup has the BSN in it.

### A second community, with Better's CDR

`BETTER=1` adds a second community: organisation C, with Better's CDR (which has an OpenSearch of its own) and an Idem that
knows only C's patients. Community 1 is organisations A (EHRbase) and B (EHRbase 2). It includes `FEDERATION=1`. You need a
licence from Better and a login for their registry.

```bash
cp <your licence> docker/better/license/BetterEhrServer.license   # ignored by git
docker login hub.better.care
make down                     # if the stack runs: HAPI and Idem only read their configuration when they start
make up BETTER=1 && WAIT_TIMEOUT=420 make wait BETTER=1
make template BETTER=1 && make bootstrap
make unio-registry BETTER=1
make verify BETTER=1
```

**How a patient of C is found.** Unio asks the Idem of each community, and starts from community 1.

- With a BSN, both Idems know the patient by it. They don't need each other.
- Without one, Unio can ask with a patient id of community 1. That community's Idem then looks at community 2 for somebody with
  the same name, birth date and gender (IHE XCPD). If there is exactly one, it keeps their identifiers there, but no name or
  address, and follows changes from then on: when C deletes the patient, Unio no longer finds them.
- The first search after a start takes about two seconds, which is as long as Idem waits. If C is missing from the answer, ask
  again.

About Better's CDR:

- Better takes its rights from the token. The role `USER` contains its roles for reading, writing and querying. Its own
  accounts and its admin console are switched off.
- Only its openEHR API is published, because `/better/health` shows details of the licence without a token.
- It asks for Postgres 17, but 4.12.2 works on the shared 16. Ask Better whether they support that before you put real data
  in it.
- Its openEHR `system_id` is always `default`, and is in every composition id.
- The licence limits the number of EHRs. `docker exec freshehr-nginx curl -s http://better:8080/better/health` shows how many
  are in use and until when the licence is valid.
- When you go back to `FEDERATION=1`, set the source `better` to excluded in the Unio console. Otherwise Unio reports it as
  missing in every answer.

## SNOMED CT and LOINC

Both need a licence of your own, and must never be baked into a published image. SNOMED CT releases are free from
[MLDS](https://mlds.ihtsdotools.org/) (member countries) or [NHS TRUD](https://isd.digital.nhs.uk/) (UK):

```bash
make hades-snomed SNOMED_ZIP=/path/to/SnomedCT_RF2_release.zip
```

Afterwards raise `HADES_JAVA_OPTS` to `-Xmx2g` in `docker/.env`. On Kubernetes, see the
[chart README](charts/health-stack/README.md#importing-snomed-ct-or-loinc), which covers LOINC too. `make destroy` deletes
imported terminology.

## Database topology

All services share **one Postgres**, each with its own database: `ehrbase`, `hapi`, `openfhir` and `keycloak`, and for
federation `unio`, `idem`, `idem2`, `ehrbase2` and `better`. They are created on an empty volume by
[`init-db.sql`](docker/ehrbase/init-db.sql). The image must stay `ehrbase/ehrbase-v2-postgres`, which has the extensions and
roles EHRbase needs.

**This is not a production setup.** There, give at least the CDR a Postgres of its own: it is the system of record, so it
needs its own backups, replication and access rules, and a problem in another service shouldn't take it down. That is a
matter of other datasource URLs.

## Limitations

- Only machine clients at the level of the stack, with two roles (`USER` and `ADMIN`). No rights per user, and no audit
  trail.
- No high availability, see [Sizing](docs/hetzner.md#sizing).
- hades reports its base URL as `https://<host>/fhir`, without `/terminology`. Its operations work normally.

## Repository

```
docker/                compose file, Dockerfiles, configuration, realms, mappings
charts/health-stack/   Helm chart, with values for Hetzner and for kind/minikube
terraform/             Hetzner: modules, cloud-init and envs/hetzner
scripts/               behind make wait, verify and versions
docs/                  Hetzner, the demo EHR, and the generator of the front page
```

CI lints the chart on every change and builds the three team images: HAPI, the mappings and hades. The chart itself isn't
published; Terraform installs it from this repo.

Versions are pinned in compose and in the chart, and `make versions` compares them with what runs. To upgrade, follow
[`/upgrade-stack`](.claude/skills/upgrade-stack/SKILL.md), a Claude Code skill that also reads as a runbook.

Secrets never go into git: `.env`, `*.tfvars`, Terraform state, kubeconfigs, licences and certificates are ignored. The
`*.example` files show what to provide.
