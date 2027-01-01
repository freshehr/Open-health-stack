# health-stack Helm chart

The services of [freshehr-open-health-stack](../../README.md) for Kubernetes. The templates don't depend on the cloud
provider. Two values files come with the chart:

| Values file | For | Storage class | Ingress |
|---|---|---|---|
| `values-hetzner.yaml` | Hetzner k3s, everything turned on | `hcloud-volumes` | TLS with Let's Encrypt |
| `values-dev.yaml` | kind / minikube, placeholder passwords | the cluster's default | plain HTTP, and HAPI on NodePort 30080 |

## Installing

On Hetzner, Terraform installs the chart, see [docs/hetzner.md](../../docs/hetzner.md). This section is for installing it
yourself. All commands in this file run from the root of the repo.

The cluster needs:

- an **ingress controller** (ingress-nginx) that matches `ingress.className`
- **cert-manager**, with `ingress.tls.enabled` or `idem.enabled`
- a **storage class** that matches `storage.className`

Create the Secret with the openFHIR license first:

```bash
kubectl create namespace health-stack
kubectl create secret generic openfhir-license -n health-stack \
  --from-file=openfhir-license.json=docker/openfhir/license/openfhir-license.json
```

`values-dev.yaml` creates the other Secrets with placeholders. For any other install, make them from
[`secrets.example.yaml`](secrets.example.yaml):

```bash
cp charts/health-stack/secrets.example.yaml charts/health-stack/secrets.yaml   # ignored by git
# Fill it in, and remove the entry openfhir-license, or it replaces the real one.
kubectl apply -n health-stack -f charts/health-stack/secrets.yaml
```

The chart also puts the client secrets, the console passwords and the database passwords (except EHRbase's) into the realms
and the init SQL. Give it the same ones under `secrets.values`, in a values file of your own that you don't commit.

```bash
helm upgrade --install health-stack charts/health-stack -n health-stack \
  -f charts/health-stack/values-hetzner.yaml -f <your values>.yaml \
  --set ingress.host=health.example.com --timeout 15m

# or on kind / minikube:
helm upgrade --install health-stack charts/health-stack -n health-stack \
  -f charts/health-stack/values-dev.yaml --timeout 15m
```

With `secrets.create: true` the chart makes the Secrets itself from `secrets.values`. Terraform uses that with generated
passwords, `values-dev.yaml` with placeholders.

## After the first install

EHRbase and openFHIR start empty. Load the templates into every CDR, then the mappings and ConceptMaps into openFHIR:

```bash
D=health.example.com
SECRET=$(terraform -chdir=terraform/envs/hetzner output -raw kc_api_client_secret)   # or your own API_CLIENT_SECRET
TOKEN=$(curl -s "https://$D/auth/realms/freshehr/protocol/openid-connect/token" \
  -d grant_type=client_credentials -d client_id=api-client -d client_secret="$SECRET" \
  --data-urlencode "scope=opt.c opt.r opt.u opt.d fc.c fc.r fc.u fc.d conceptmap.c conceptmap.r conceptmap.u conceptmap.d openfhir.map openfhir.insights" |
  jq -r .access_token)     # valid for 5 minutes

for cdr in ehrbase ehrbase2 better; do                    # only the ones you have turned on
  for opt in docker/openfhir/bootstrap/*.opt; do
    curl -sS -X POST "https://$D/$cdr/rest/openehr/v1/definition/template/adl1.4" -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/xml' -H 'Accept: application/xml' --data-binary @"$opt" \
      -o /dev/null -w "$cdr: $opt %{http_code}\n"         # 201, or 409 if it is there already
  done
done

curl -sS -X POST "https://$D/openfhir/\$bootstrap" -H "Authorization: Bearer $TOKEN" -o /dev/null -w 'bootstrap %{http_code}\n'
find docker/openfhir/bootstrap -name '*_conceptmap.json' | while read -r cm; do
  curl -sS -X POST "https://$D/openfhir/terminology/fhir/ConceptMap" -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' --data-binary @"$cm" \
    -o /dev/null -w "$cm %{http_code}\n"                  # 2xx, or 500 if it is there already
done
```

### Unio's registry

Unio has no CDRs until its registry is loaded. The registry must have each CDR's own `system_id`, and the address of Idem
differs from compose, so these commands read both from the cluster and adapt
[`docker/unio/registry.json`](../../docker/unio/registry.json) and, for the second community,
[`registry-better.json`](../../docker/unio/registry-better.json). Run them again after changing a file.

```bash
secret() { kubectl get secret "$1" -n health-stack -o json | jq -r --arg k "$2" '.data[$k] | @base64d'; }
client_secret() { secret keycloak-realm "realm-$1.json" | jq -r --arg c "$2" '.clients[] | select(.clientId == $c).secret'; }
SYSTEM1=$(secret ehrbase-secret SERVER_NODENAME)
SYSTEM2=$(kubectl get deploy ehrbase2 -n health-stack -o json |
  jq -r '.spec.template.spec.containers[0].env[] | select(.name == "SERVER_NODENAME").value')
TOKEN=$(curl -s "https://$D/auth/realms/unio-operators/protocol/openid-connect/token" \
  -d grant_type=client_credentials -d client_id=unio-registry \
  -d client_secret="$(client_secret unio-operators unio-registry)" | jq -r .access_token)

for file in registry registry-better; do                  # registry-better only with better.enabled
  REGISTRY=$(jq --arg s1 "$SYSTEM1" --arg s2 "$SYSTEM2" '(.nodes[] | select(.nodeId=="ehrbase")).systemId = $s1
    | (.nodes[] | select(.nodeId=="ehrbase2")).systemId = $s2
    | .communities[] |= (.fhirBaseUrl |= (sub("//nginx:8443"; "//idem:8443") | sub("//nginx:8444"; "//idem2:8443"))
      | .oauthTokenEndpoint |= sub("//nginx:"; "//idem:"))' "docker/unio/$file.json")

  echo "$REGISTRY" | curl -sS -X POST "https://$D/unio/admin/registry/import" -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' --data-binary @- -w '\n%{http_code}\n'

  # An import can't contain secrets. Without this one Unio can't ask that Idem, and finds none of its patients.
  echo "$REGISTRY" | jq --arg s "$(client_secret freshehr unio)" '.communities[0] + {oauthClientSecret: $s}' |
    curl -sS -X PUT "https://$D/unio/admin/registry/communities/$(echo "$REGISTRY" | jq -r '.communities[0].communityId')" \
      -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' --data-binary @- -o /dev/null -w '%{http_code}\n'
done
```

## Routing and authentication

ingress-nginx annotations apply to a whole Ingress, so routes with different needs have an Ingress of their own:

| Ingress | Paths | Service | Token checked by |
|---|---|---|---|
| `health-stack` | `/fhir` | HAPI | oauth2-proxy, at the edge |
| `health-stack-terminology` | `/terminology` | hades | oauth2-proxy, at the edge |
| `health-stack-ehrbase` | `/ehrbase`, `/ehrbase2`, `/better/rest/openehr/v1/` | the CDRs | the CDR |
| `health-stack-openfhir` | `/openfhir` | openFHIR | openFHIR; `/openfhir/health` is public |
| `health-stack-auth` | `/auth`, `/oauth2` | Keycloak, oauth2-proxy | public |
| `health-stack-unio` | `/unio/v1`, `/unio/ui`, `/unio/admin` | Unio | Unio |
| `health-stack-idem` | `/idem/ui`, `/idem/admin`, `/idem2/ui`, `/idem2/admin` | IDEM Admin of each community | Idem |
| `health-stack-landing` | `/` only | front page | public |

- **HAPI and hades have no authentication of their own**, so never turn `ingress.auth.enabled` off on a public host: an open
  `/fhir` accepts anonymous writes, which HAPI passes on to EHRbase.
- **What isn't in the table isn't published**: Postgres, Idem's FHIR API, the `/actuator` endpoints and the rest of `/better`.
- `health-stack-idem` writes no access log, because a request can have a BSN in its query.
- **The issuer** of all tokens is `https://<ingress.host>/auth/realms/freshehr`. The services look it up through the load
  balancer and restart until Keycloak and DNS are reachable.
- Inside the cluster, HAPI calls the CDRs and openFHIR with tokens of `hapi-svc`, and Idem with those of the organisation whose
  patient it is (`org-a-svc`, `org-b-svc`, `org-c-svc`).

Clients, roles and scopes are described in the [repo README](../../README.md#authentication).

## Values

[`values.yaml`](values.yaml) has all of them, with comments. The most important ones:

| Key | Default | Purpose |
|---|---|---|
| `ingress.host` | `health.local` | host name; also part of the token issuer |
| `ingress.className` | `nginx` | ingress class |
| `ingress.tls.enabled` / `.clusterIssuer` | `false` / `letsencrypt-prod` | TLS with cert-manager |
| `ingress.auth.enabled` | `false` (Hetzner: `true`) | token check at the edge for `/fhir` and `/terminology` |
| `ingress.auth.signin` | `true` | without a token, redirect to the login page instead of answering 401 |
| `clusterIssuer.create` | `false` | also create the Let's Encrypt issuer |
| `storage.className` | `""` | storage class of all volumes |
| `postgres.storage` / `hades.storage` | `5Gi` (Hetzner: `20Gi` / `10Gi`) | volume sizes |
| `images.hapi` / `.ipsMappings` / `.hades` | pinned | the team images; `ipsMappings` is the EPS mapping set |
| `imagePullSecrets` | `[]` | for every pod; only needed if you take the images from a private registry |
| `hapi.replicas` / `hapi.resources` | `1` / `{}` (Hetzner: `2`) | HAPI sizing |
| `hades.env.JAVA_OPTS` | `-Xmx1g` (Hetzner: `-Xmx2g`) | heap; use 2 GB with SNOMED CT |
| `unio.enabled`, `idem.enabled`, `ehrbase2.enabled` | `false` (Hetzner: `true`) | [federation](#federation) |
| `ehrbase2.nodeName` | `""` | its openEHR `system_id`; empty means `ehrbase2.<ingress.host>` |
| `idem.console.enabled` | `false` (Hetzner, dev: `true`) | IDEM Admin at `/idem/ui/` and `/idem2/ui/` |
| `unio.diagnostics.*` | `false` (Hetzner, dev: `true`) | [demo tools](#demo-tools) |
| `better.enabled` | `false` (Hetzner: `true`) | [Better's CDR](#betters-cdr) and, with Idem on, a second community |
| `landing.enabled` | `false` (Hetzner: `true`) | front page at `/`; needs federation and IDEM Admin |
| `secrets.create` | `false` | create the Secrets from `secrets.values` |

**Volume sizes and the storage class only apply to the first install.** To enlarge a volume later, patch its PVC, if the
storage class allows it:

```bash
kubectl patch pvc data-postgres-0 -n health-stack -p '{"spec":{"resources":{"requests":{"storage":"20Gi"}}}}'
```

The configuration files in [`config/`](config/) are copies of the ones in `docker/`, kept in sync by hand. When they change,
the affected pods restart by themselves.

## Federation

What Unio, Idem and the second EHRbase do is described in the [repo README](../../README.md#federation). On the cluster:

- `unio.enabled` needs `idem.enabled`. With Idem on, HAPI reports every EHR to it, and can't create patients or store openEHR
  data while it is down.
- With `idem.enabled`, HAPI has a tenant per organisation: `/fhir/org-a`, and with `ehrbase2.enabled` and `better.enabled` also
  `org-b` and `org-c`. The Job `hapi-tenants` makes them after every install and upgrade. It waits up to
  10 minutes for HAPI, and Helm waits for the Job; if that fails, `kubectl logs -n health-stack job/hapi-tenants` says why. Applications next to the stack need
  the tenant in their FHIR address. freshehr-nictiz-ui has a list for that, `organisations` (version 1.1.0 or later).
- Unio and Idem each need [a licence](../../README.md#federation), and both Idems use the same one. Create the two Secrets
  **before** you turn them on, or their pods don't start. The key must be `license.jwt`.

  ```bash
  kubectl create secret generic unio-license -n health-stack --from-file=license.jwt=docker/unio/license/license.jwt
  kubectl create secret generic idem-license -n health-stack --from-file=license.jwt=docker/idem/license/license.jwt
  ```

- Unio only calls Idem over https. An nginx container in Idem's pod provides that, with a certificate from cert-manager that
  only Unio and the other Idem trust.
- The three services need about 1.8 GB of memory together.

The consoles are at `/unio/ui/` (user `admin@unio`) and `/idem/ui/` (user `admin@idem`, also
for `/idem2/ui/`). Terraform has their passwords as
`unio_admin_password` and `idem_admin_password` in `terraform output -json credentials`.

**IDEM Admin shows and changes every patient record**, with one password, on the internet. Set `idem.console.enabled: false`
before real patient data comes in. All consoles share one host, so a script injected into one could take the token of another.

### Better's CDR

`better.enabled` adds Better's EHR Server and an OpenSearch, together about 2.5 GB of memory. It works without Unio too. With
`idem.enabled` it is a [community of its own](../../README.md#a-second-community-with-betters-cdr), with a second Idem (`idem2`,
about 600 MB, set up like the first one through `idem.*`). The two talk inside the cluster only: `idem2` answers patient
discovery on port 9443, to the client certificate that cert-manager makes for `idem`.

Create its two Secrets **before** you turn it on, or its pod doesn't start:

```bash
kubectl create secret generic better-license -n health-stack \
  --from-file=BetterEhrServer.license=docker/better/license/BetterEhrServer.license
kubectl create secret docker-registry better-pull -n health-stack \
  --docker-server=hub.better.care --docker-username=<user> --docker-password=<password>
```

Its openEHR `system_id` is always `default`; no setting changes it.

To remove it, set `better.enabled: false` and set the source `better` to excluded in the Unio console. Its database, the one of
`idem2` and the volume of its OpenSearch stay until you delete them.

### Demo tools

`unio.diagnostics` is for demos with fictional patients. The Unio console then shows the content of every request and answer,
has a playground for queries, and can make a CDR look slow or broken.

- The playground needs a token of the `freshehr` realm in "Clinical access token", for example one of `api-client`. The
  CDRs don't accept the token of the console login.
- **Turn all four switches off before real patient data comes in.** Captured payloads hold unmasked patient data, and a
  simulated failure changes the answers every client gets. Starting with `payload-capture: false` deletes what was stored.

### Turning it on in a running cluster

The databases are only created on an empty Postgres volume. If a part was off during the first install, create its database
**before** you turn it on, from `init-db-unio`, `init-db-idem`, `init-db-ehrbase2` or `init-db-better` in
[`config/`](config/). With both Idem and Better, `init-db-idem2` as well. For example for Idem, where `PW` is `IDEM_POSTGRES_PASSWORD`:

```bash
sed "s/__IDEM_DB_PASS__/$PW/" charts/health-stack/config/init-db-idem.sql.tpl |
  kubectl exec -i -n health-stack postgres-0 -- psql -v ON_ERROR_STOP=1 -U postgres
```

With `idem.enabled`, patients that HAPI already has belong to no organisation, and HAPI doesn't show them. **After** turning it
on, this moves them to organisation A, with their ids and their EHRs in EHRbase:

```bash
kubectl exec -i -n health-stack postgres-0 -- psql -v ON_ERROR_STOP=1 -U postgres -d hapi < scripts/patients-to-org-a.sql
kubectl rollout restart deploy/hapi -n health-stack
```

## Operations

### Changing a realm

Keycloak imports a realm only if it doesn't exist yet. A changed realm file therefore reaches a running cluster in one of two
ways. Both start with a login:

```bash
KC() { kubectl exec -i -n health-stack deploy/keycloak -- /opt/keycloak/bin/kcadm.sh "$@"; }
KC config credentials --server http://localhost:8080/auth --realm master --user admin \
  --password "$(terraform -chdir=terraform/envs/hetzner output -raw keycloak_admin_password)"
```

- **Make the same change by hand** with `KC create`, `KC update` and `KC add-roles`, or in the admin console at `/auth/admin/`.
  Nobody notices anything.
- **Delete the realm and import it again.** The secrets of the stack's own clients stay the same, but all sessions end, and
  clients and users that applications have registered are gone until those are installed again.

  ```bash
  KC delete realms/freshehr
  kubectl rollout restart deploy/keycloak -n health-stack
  ```

### Changing the domain

Everything follows `ingress.host`, which Terraform sets from `domain`, except two things:

- **The openEHR `system_id` of EHRbase must stay as it is.** It is part of every composition id and in Unio's registry.
- **The clients in Keycloak** have to be told about the new host.

All tokens become invalid, because the host is in their issuer.

1. **Create the DNS record** for the new host, and wait until it resolves.
2. **Keep the `system_id`** in `terraform.tfvars`. It is the first domain this installation had:

   ```hcl
   domain            = "new.example.com"
   ehrbase_node_name = "old.example.com"
   ```

   Without Terraform: `SERVER_NODENAME` in `ehrbase-secret`, and `ehrbase2.nodeName`, which is `ehrbase2.<old domain>`.
3. **Add the new addresses** to the clients, next to the old ones. Define `KC` and log in as in
   [Changing a realm](#changing-a-realm), then:

   ```bash
   NEW=new.example.com
   # add_urls <realm> <client> <path>: allows https://$NEW<path> for login and logout
   add_urls() {
     KC get clients -r "$1" -q clientId="$2" | jq --arg new "https://$NEW" --arg path "$3" '.[0]
       | .redirectUris = (.redirectUris + [$new + $path] | unique) | .webOrigins = (.webOrigins + [$new] | unique)
       | if (.attributes["post.logout.redirect.uris"] // "+") != "+" then   # + means: the same as for login
           .attributes["post.logout.redirect.uris"] |= (split("##") + [$new + $path] | unique | join("##")) else . end' > client.json
     KC update "clients/$(jq -r .id client.json)" -r "$1" -f - < client.json && rm client.json
   }
   add_urls freshehr       oauth2-proxy /oauth2/callback
   add_urls unio-operators unio-ui      '/unio/ui/*'
   add_urls idem-operators idem-ui      /idem/ui/      # this and the one above only with federation
   add_urls idem-operators idem-ui      /idem2/ui/     # only with Better as well
   ```

4. **Read `terraform plan`, then apply.** `SERVER_NODENAME` must not change. If the apply times out while the certificate is
   being issued, run it again.
5. **Update applications next to the stack**, which have the issuer in their own configuration. For freshehr-nictiz-ui:
   `helm upgrade nictiz-ui … --reuse-values --set oidc.issuerUrl=https://<new>/auth/realms/freshehr`.
6. **Check** that `/auth/realms/freshehr/.well-known/openid-configuration` shows the new host, an existing composition still
   has the same id, and one Unio query returns rows from every CDR.
7. **Remove the old addresses** from the clients, and the old DNS record. Until then, setting `domain` back undoes it all.

### Importing SNOMED CT or LOINC

[Where to get them](../../README.md#snomed-ct-and-loinc). An import takes 30 to 60 minutes and about 4 GB of memory, so it
runs as a Job, not in the pod of hades. The SNOMED CT database needs 3 to 4 GB on the volume `hades-data`; enlarge that first if
it is still 5 GB.

1. Stop hades, because only one pod can use the volume:

   ```bash
   kubectl scale deploy/hades -n health-stack --replicas=0
   ```

2. Copy the release zip to `/data/import/snomed.zip` with `kubectl cp`, through a temporary pod that mounts the volume. Or let
   hades download it, by using `install` instead of `import` in the Job: `install /data/snomed.db --dist ihtsdo.mlds/<member>
   --username … --password <file>` for MLDS, or `--dist uk.nhs/sct-monolith --api-key <file>` for TRUD.

3. Run the Job:

   ```yaml
   apiVersion: batch/v1
   kind: Job
   metadata:
     name: hades-snomed-import
     namespace: health-stack
   spec:
     backoffLimit: 0
     template:
       spec:
         restartPolicy: Never
         containers:
           - name: import
             image: ghcr.io/freshehr/hades:<tag>   # the one in images.hades
             command: ["java", "-Xmx4g", "-jar", "/app/hades.jar",
                       "import", "/data/snomed.db", "/data/import/snomed.zip"]
             resources:
               requests: {memory: 4Gi}
               limits:   {memory: 5Gi}
             volumeMounts:
               - {name: data, mountPath: /data}
         volumes:
           - name: data
             persistentVolumeClaim: {claimName: hades-data}
   ```

4. Start hades again. It serves every `.db` file in `/data`.

   ```bash
   kubectl wait --for=condition=complete job/hades-snomed-import -n health-stack --timeout=2h
   kubectl scale deploy/hades -n health-stack --replicas=1
   ```

For LOINC, use `import /data/loinc.db <zip>`. The data is only on this volume: if you delete it, import again.
