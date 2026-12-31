# health-stack Helm chart

The **freshehr-open-health-stack** application layer as a Helm chart: HAPI FHIR
(with the openFHIR interceptor), EHRbase, the openFHIR engine, hades (FHIR
terminology server), Keycloak (OIDC IdP, realm `freshehr`), oauth2-proxy (edge
Bearer validator), and their shared Postgres backend.

Runs on any Kubernetes cluster. Two values files ship with it — `values-hetzner.yaml`
(prod) and `values-dev.yaml` (kind/minikube). The templates never branch on the cloud
provider, so targeting another one is a new values file setting mostly the **storage
class**, plus the **ingress host** and a few **image tag / sizing** knobs.

## Install

Installed from this repo, not from a chart registry — Terraform's `k8s-apps`
module points `helm_release.chart` at this directory. CI validates the chart on
every change (`.github/workflows/helm-lint.yml`) but publishes nothing.

```bash
helm upgrade --install health-stack charts/health-stack \
  -n health-stack --create-namespace \
  -f charts/health-stack/values-hetzner.yaml \
  --set ingress.host=health.yourdomain.com
```

> Terraform installs this chart for you (see `terraform/envs/hetzner`); the manual
> commands above are for standalone / non-Terraform installs.

## Install matrix

| Environment | Values file | `storage.className` | `ingress` Service | openFHIR |
|-------------|-------------|---------------------|-------------------|----------|
| Hetzner k3s | `values-hetzner.yaml` | `hcloud-volumes` | NodePort (hcloud LB fronts it) | in-cluster |
| kind / dev | `values-dev.yaml` | *(cluster default)* | NodePort 30080, no TLS | in-cluster |

Prod uses ingress-nginx + cert-manager + Let's Encrypt.

### Routing and auth — five Ingress objects, two for federation and one for the front page

`auth-url` and `rewrite-target` are **Ingress-level** annotations, not per-path, so
each route with a different annotation set needs its own object:

| Ingress | Path | Backend | Edge OAuth (auth-url) | Rewrite |
|---|---|---|---|---|
| `health-stack` | `/fhir` | HAPI | ✅ | — |
| `health-stack-ehrbase` | `/ehrbase` | EHRbase | ❌ (validates natively) | — |
| | `/ehrbase2` | second EHRbase (only when [enabled](#federation-unio-idem--a-second-ehrbase)) | ❌ (validates natively) | — |
| `health-stack-openfhir` | `/openfhir` | openFHIR | ❌ (validates natively, per-API scopes) | strips prefix |
| `health-stack-terminology` | `/terminology` | hades | ✅ (no app-level auth; SNOMED licensing) | strips prefix |
| `health-stack-auth` | `/auth`, `/oauth2` | Keycloak / oauth2-proxy | public | — |
| `health-stack-unio` | `/unio/v1`, `/unio/ui`, `/unio/admin` | Unio (`unio.enabled`) | ❌ (validates natively) | strips prefix |
| `health-stack-idem` | `/idem/ui`, `/idem/admin` | IDEM Admin (`idem.console.enabled`) | ❌ (validates natively) | strips prefix |
| `health-stack-landing` | `/` only | front page (`landing.enabled`) | public | — |

The ones for Unio and Idem let nothing else through: Idem's `/fhir` and both `/actuator` give a 404. `health-stack-idem` writes no access
log, because a request sent with *Try it out* can have a BSN in its query.

hades serves its FHIR API under `/fhir/...` on its own port, and `/fhir` at the
edge belongs to HAPI — so the public shape is
`https://<host>/terminology/fhir/CodeSystem/$lookup` (prefix stripped, like
`/openfhir`). It carries the same edge gate as `/fhir`: hades has no
application-level auth, and once SNOMED CT is imported its license terms
preclude serving it openly.

The whole stack authenticates against the in-cluster **Keycloak** (realm
`freshehr`, imported from
[`config/realm-freshehr.json.tpl`](config/realm-freshehr.json.tpl) with client
secrets substituted from `secrets.values.keycloak`). HAPI has
**no application-level auth** — an open `/fhir` accepts anonymous writes, and
the openFHIR interceptor carries them into EHRbase. Hence the edge gate on
`/fhir`: ingress-nginx sends an `auth-url` subrequest to **oauth2-proxy**,
which validates the Bearer JWT (signature, issuer, `aud=oauth2-proxy`).

`/ehrbase` and `/openfhir` are exempt on purpose: both validate every request
themselves (`SECURITY_AUTHTYPE=OAUTH` for EHRbase; `openfhir.protected=true`
for the engine, which additionally enforces fine-grained per-API scopes —
`opt.*`, `fc.*`, `conceptmap.*`, `openfhir.map`, `openfhir.insights` — and
keys its data store by the JWT `tenant` claim, hardcoded to `freshehr` on
every service client). An edge gate would double-validate the same token for
no gain. The engine's `/health`, `/status` and swagger stay `permitAll`, so
kubelet probes are unaffected.

The canonical issuer is the **public** URL `https://<ingress.host>/auth/realms/freshehr`
(`KC_HOSTNAME`): every token carries it, and EHRbase/oauth2-proxy fetch OIDC
discovery through the LB (they crash-loop harmlessly until Keycloak + DNS are
reachable). The HAPI interceptor fetches its `hapi-svc` tokens from the
in-cluster `keycloak` Service — Keycloak answers under any Host header but
always stamps the canonical `iss`.

Edge auth applies to **ingress traffic only** — kubelet probes hit the pod IP,
so they need no credentials. The in-network HAPI→openFHIR call goes through the
`openfhir` Service but IS authenticated (the engine validates natively): the
interceptor fetches a `hapi-svc` client-credentials token with
`scope=openfhir.map` (`openfhir.oauth2.*` in `config/application.yml.tpl`,
shipped as the `hapi-config` Secret).

## Prerequisites on the cluster

The chart deploys the **app**, not the cluster add-ons. These must already be
installed (Terraform's `k8s-apps` module does this):

- An **ingress controller** (`ingress-nginx`) matching `ingress.className`.
- **cert-manager** (when `ingress.tls.enabled=true` or `idem.enabled=true`) — provides the issuer and certificate CRDs.
- A **CSI driver + StorageClass** matching `storage.className` (hcloud-csi on Hetzner).

## Secrets (required, created out-of-band)

With `secrets.create=true` the chart **renders** these Secrets from
`.Values.secrets.values` — which is how the Terraform path works: it generates every
password and passes them in, so nothing is hand-maintained (see the repo README →
Credentials).

For a **standalone** install (`secrets.create=false`, the default) the chart only
**references** Secrets by name. Create them yourself from
[`secrets.example.yaml`](secrets.example.yaml):

```bash
cp charts/health-stack/secrets.example.yaml charts/health-stack/secrets.yaml
# edit real values, then:
kubectl apply -n health-stack -f charts/health-stack/secrets.yaml
```

Required Secrets: `postgres-secret`, `ehrbase-secret`, `hapi-secret`,
`openfhir-secret`, `keycloak-secret`, `oauth2-proxy-secret`, and the
vendor-issued **`openfhir-license`** (the engine will not start without it).
The OIDC client secrets additionally have to be passed as chart values
(`secrets.values.keycloak.*`) so they can be substituted into the realm import
and `cdrs.yml` — see the notes in `secrets.example.yaml`:

```bash
kubectl create secret generic openfhir-license -n health-stack \
  --from-file=openfhir-license.json=./docker/openfhir/license/openfhir-license.json
```

For **dev only**, `secrets.create=true` renders placeholder credentials (the
`values-dev.yaml` file enables this). **Never** use that in a real environment.

## openFHIR engine

The engine **always runs in-cluster** — the stack is self-contained and has no
hosted-sandbox mode. It requires the vendor `openfhir-license` Secret (see above);
the Deployment will not start without it.

Uses an **`openfhir-enterprise`** image: the Postgres repository implementation ships
only there, and the community `openfhir` image is Mongo-only.

## Key values

| Key | Default | Purpose |
|-----|---------|---------|
| `storage.className` | `""` | Postgres PVC storage class |
| `ingress.host` | `health.local` | Ingress hostname |
| `ingress.className` | `nginx` | Ingress class |
| `ingress.tls.enabled` | `false` | cert-manager TLS |
| `ingress.tls.clusterIssuer` | `letsencrypt-prod` | Issuer name referenced by the Ingress |
| `ingress.auth.enabled` | `false` | Edge OAuth (`auth-url` → oauth2-proxy) on `/fhir` + `/terminology` (**on** in `values-hetzner.yaml`; `/ehrbase` and `/openfhir` validate natively) |
| `ingress.auth.signin` | `true` | Also emit `auth-signin` (browser redirect into the oauth2-proxy login flow) |
| `keycloak.enabled` / `oauth2Proxy.enabled` | `true` | The OIDC IdP + edge validator workloads |
| `secrets.values.keycloak.*` | dev values | Admin/DB creds + OIDC client secrets. **Blanked in `values-hetzner.yaml`** so a bare prod render fails (`required`); Terraform supplies generated values |
| `clusterIssuer.create` | `false` | Also render a Let's Encrypt ClusterIssuer |
| `images.hapi.*` / `images.ipsMappings.*` / `images.hades.*` | `:latest` | Custom image repo/tag (pin per env) |
| `hapi.replicas` / `hapi.resources` | `1` / `{}` | HAPI sizing |
| `hades.enabled` | `true` | The hades terminology server workload (PVC + Deployment + Service + Ingress) |
| `hades.storage` | `5Gi` | PVC size for hades' terminology `.db` files (raise **before** importing SNOMED) |
| `hades.env.JAVA_OPTS` | `-Xmx1g` | hades heap (`-Xmx2g` in `values-hetzner.yaml` for SNOMED-loaded sizing) |
| `hades.startupFailureThreshold` | `60` | First-boot budget: 10s × this while hades bootstraps its FHIR packages |
| `unio.enabled` / `idem.enabled` / `ehrbase2.enabled` | `false` | (**on** in `values-hetzner.yaml`) Federation gateway / patient identity manager / second EHRbase, see [Federation](#federation-unio-idem--a-second-ehrbase) |
| `idem.console.enabled` | `false` | (**on** in `values-hetzner.yaml` and `values-dev.yaml`) [IDEM Admin](#idem-admin) at `/idem/ui/`. Its password is `secrets.values.idem.ADMIN_PASSWORD` |
| `idem.startupFailureThreshold` | `60` | 10s × this for Idem to start, which includes migrating its database after an upgrade |
| `ehrbase2.nodeName` | `""` | openEHR `system_id` of the second EHRbase; empty = `ehrbase2.<ingress.host>`. Set it before [changing the domain](#runbook-changing-the-domain) |
| `unio.diagnostics.*` | `false` | Unio's demo tools: `payload-capture`, `query-tools`, `fault-simulation`, `viewer-access` (**all on** in `values-hetzner.yaml` and `values-dev.yaml`), and the playground's `example-queries`. See [Demo tools](#demo-tools) |
| `landing.enabled` | `false` | (**on** in `values-hetzner.yaml`) The front page at `/`: what each part does, with links to them, and an inventory of the public addresses (no passwords: the page is public). Needs federation and `idem.console.enabled`. Written by `docs/architecture/build.py`; the address of the demo EHR is in there too |
| `imagePullSecrets` | `[]` | (`ghcr-pull` in `values-hetzner.yaml`) Applied to every pod; needed for the private images of Unio and Idem |
| `postgres.storage` | `5Gi` | PVC size for the shared Postgres |
| `secrets.create` | `false` | Render placeholder Secrets (dev only) |

See [`values.yaml`](values.yaml) for the full, commented contract.

## Federation (Unio, Idem + a second EHRbase)

What these services do is described in the repo README → Federation. All are off by default, and on in
`values-hetzner.yaml`:

- `unio.enabled` adds the openEHR federation gateway and its console. It needs `idem.enabled`; without it the render fails.
- `idem.enabled` adds the patient identity (PIX) manager, and makes HAPI report every EHR to it. From then on HAPI can't
  create patients or store openEHR data while Idem is down.
- `ehrbase2.enabled` adds a second EHRbase to query.

Only IDEM Admin has an Ingress, Idem's FHIR API has none. HAPI calls it on `http://idem:8080`. Unio only accepts https, so an nginx container in Idem's pod
provides `https://idem:8443`. **cert-manager** must be installed for its certificate, which comes from a CA of its own that
only Unio trusts.

The three Java services need about 1.8 GB of memory together.

### Setting it up

If the cluster already runs this chart without federation, do the
[runbook](#runbook-turning-federation-on-in-an-existing-cluster) below before step 3.

1. **Create the pull secret** for the private images of Unio and Idem, with a GitHub token (classic) that has the
   `read:packages` scope. It goes on every pod and replaces a pull secret of the service account, so if the team images
   are private, the token must be able to read those too.

   ```bash
   kubectl create secret docker-registry ghcr-pull -n health-stack \
     --docker-server=ghcr.io --docker-username=<github user> --docker-password=<token>
   ```

   On a new cluster the namespace doesn't exist until the chart is being installed. Run
   `kubectl create namespace health-stack` first, or create the secret while `terraform apply` waits: the pods retry.

2. **Turn it on.** `values-hetzner.yaml` already does. Other values files need this, and a standalone install also needs
   `unio-secret`, `idem-secret` and the chart values named in [`secrets.example.yaml`](secrets.example.yaml):

   ```yaml
   imagePullSecrets: [{ name: ghcr-pull }]
   unio: { enabled: true }
   idem: { enabled: true }
   ehrbase2: { enabled: true }
   ```

3. **Install or upgrade** the chart, with `terraform apply` or Helm.

4. **Upload the templates to `ehrbase2`** in the same way as to `ehrbase`, with `/ehrbase2` in the URL:

   ```bash
   D=health.yourdomain.com
   TOKEN=$(curl -s https://$D/auth/realms/freshehr/protocol/openid-connect/token -d grant_type=client_credentials \
     -d client_id=api-client -d client_secret="$(terraform -chdir=terraform/envs/hetzner output -raw kc_api_client_secret)" |
     jq -r .access_token)
   for opt in docker/openfhir/bootstrap/*.opt; do
     curl -sS -X POST https://$D/ehrbase2/rest/openehr/v1/definition/template/adl1.4 -H "Authorization: Bearer $TOKEN" \
       -H 'Content-Type: application/xml' --data-binary @"$opt" -o /dev/null -w "$opt %{http_code}\n"   # 201, or 409 if there
   done
   ```

5. **Load Unio's registry.** Each `systemId` must be the CDR's own `SERVER_NODENAME`. Terraform sets them to
   `ehrbase_node_name` and `ehrbase2.<ehrbase_node_name>`, where `ehrbase_node_name` is the domain unless you set it. The address of Idem differs from compose.
   The commands read all of this from the cluster, so they work without Terraform too.
   An import can't contain secrets, so a second call stores the one that Unio asks Idem with. Without it Unio can't find
   patients. Run both again after changing the registry.

   ```bash
   D=health.yourdomain.com
   secret() { kubectl get secret "$1" -n health-stack -o json | jq -r --arg k "$2" '.data[$k] | @base64d'; }
   client_secret() { secret keycloak-realm "realm-$1.json" | jq -r --arg c "$2" '.clients[] | select(.clientId == $c).secret'; }
   SYSTEM1=$(secret ehrbase-secret SERVER_NODENAME)
   SYSTEM2=$(kubectl get deploy ehrbase2 -n health-stack -o json |
     jq -r '.spec.template.spec.containers[0].env[] | select(.name == "SERVER_NODENAME").value')
   TOKEN=$(curl -s https://$D/auth/realms/unio-operators/protocol/openid-connect/token \
     -d grant_type=client_credentials -d client_id=unio-registry \
     -d client_secret="$(client_secret unio-operators unio-registry)" | jq -r .access_token)
   REGISTRY=$(jq --arg s1 "$SYSTEM1" --arg s2 "$SYSTEM2" '(.nodes[] | select(.nodeId=="ehrbase")).systemId = $s1
     | (.nodes[] | select(.nodeId=="ehrbase2")).systemId = $s2
     | .communities[] |= (.fhirBaseUrl |= sub("//nginx:"; "//idem:") | .oauthTokenEndpoint |= sub("//nginx:"; "//idem:"))' \
     docker/unio/registry.json)

   echo "$REGISTRY" | curl -sS -X POST https://$D/unio/admin/registry/import -H "Authorization: Bearer $TOKEN" \
     -H 'Content-Type: application/json' --data-binary @- -w '\n%{http_code}\n'
   echo "$REGISTRY" | jq --arg s "$(client_secret freshehr unio)" '.communities[0] + {oauthClientSecret: $s}' |
     curl -sS -X PUT https://$D/unio/admin/registry/communities/freshehr -H "Authorization: Bearer $TOKEN" \
       -H 'Content-Type: application/json' --data-binary @- -o /dev/null -w '%{http_code}\n'
   ```

The console is at `https://<ingress.host>/unio/ui/`, user `admin@unio`, with the password `unio_admin_password` from
`terraform output -json credentials`.

### IDEM Admin

At `https://<ingress.host>/idem/ui/`, user `admin@idem`, with the password `idem_admin_password` from
`terraform output -json credentials`. Its admins are in the realm `idem-operators`.

**An admin sees and can change every patient record**, and one password protects it on the internet. Set
`idem.console.enabled: false` before real patient data comes in. All consoles share one host, so to a browser they are one
site: a script injected into one could take an admin's token of another.

### Runbook: turning federation on in an existing cluster

The init scripts only run on an empty volume, and Keycloak never updates a realm it already has. So the databases and the
additions to the `freshehr` realm have to be there **before** the upgrade. Without them the new pods keep restarting,
`terraform apply` fails, and HAPI can't create patients. The running version doesn't notice any of it.

Check the memory first with `kubectl top nodes`: during the upgrade old and new pods run side by side.

Let Terraform generate the three passwords this needs, and nothing else:

```bash
cd terraform/envs/hetzner && export KUBECONFIG=$PWD/kubeconfig
terraform apply -target=random_password.unio_db -target=random_password.idem_db -target=random_password.kc_unio
cd ../../..
```

Then run this in bash, from the root of the repo. Run it once: a second time it stops at the first database.

```bash
pw() { jq -r --arg n "$1" '.resources[] | select(.type == "random_password" and .name == $n)
  | .instances[0].attributes.result' terraform/envs/hetzner/terraform.tfstate; }

C=charts/health-stack/config
{
  sed "s/__UNIO_DB_PASS__/$(pw unio_db)/" $C/init-db-unio.sql.tpl
  sed "s/__IDEM_DB_PASS__/$(pw idem_db)/" $C/init-db-idem.sql.tpl
  cat $C/init-db-ehrbase2.sql.tpl
} | kubectl exec -i -n health-stack postgres-0 -- psql -v ON_ERROR_STOP=1 -U postgres

KC() { kubectl exec -i -n health-stack deploy/keycloak -- /opt/keycloak/bin/kcadm.sh "$@"; }
id() { KC get "$1" -r freshehr --fields "id,$2" | jq -r ".[] | select(.$2 == \"$3\").id"; }
REALM=$(sed "s/__KC_UNIO_CLIENT_SECRET__/$(pw kc_unio)/" $C/realm-freshehr.json.tpl)
KC config credentials --server http://localhost:8080/auth --realm master --user admin --password "$(pw keycloak_admin)"
HAPI=$(id clients clientId hapi-svc)
for s in ITI-83 ITI-104; do
  echo "$REALM" | jq ".clientScopes[] | select(.name == \"$s\")" | KC create client-scopes -r freshehr -f -
  KC update "clients/$HAPI/optional-client-scopes/$(id client-scopes name $s)" -r freshehr -b '{}'
done
echo "$REALM" | jq '.clients[] | select(.clientId == "unio")' | KC create clients -r freshehr -f -
```

The realms `unio-operators` and `idem-operators` need nothing: Keycloak imports them when its pod restarts, because they
don't exist yet.
Without Terraform, let `pw` print the passwords that you put into the Secrets.

Then continue with step 3 above. Patients from before Idem are reported the first time data is stored for them. Until then
Unio can't find them.

### Runbook: upgrading Idem

**Two versions of Idem must never run side by side.** Records that 1.1 writes while 1.2 runs can't be found by name in IDEM
Admin. The Deployment has `strategy: Recreate` for this, which already works for the upgrade from chart 0.5.1. Stop Idem
yourself all the same, so that the backup below is complete. HAPI can't create patients until the new one runs.

1. Read Idem's changelog for "every node stopped", and for how long the first start takes. It migrates the database and
   answers nothing until that is done. `idem.startupFailureThreshold` allows 10 minutes.
2. Stop it, wait until the pod is gone, and back up its database. An older Idem must not run on a migrated one, so this is
   the only way back:

   ```bash
   kubectl scale deploy/idem -n health-stack --replicas=0
   kubectl wait --for=delete pod -l app.kubernetes.io/name=idem -n health-stack --timeout=2m
   kubectl exec -n health-stack postgres-0 -- pg_dump -U postgres -Fc idem > idem.dump
   ```

3. Upgrade. Helm sets the replicas back to 1.

   ```bash
   terraform -chdir=terraform/envs/hetzner apply
   ```

To go back, stop Idem, restore the dump, and only then deploy the older version:

```bash
kubectl exec -i -n health-stack postgres-0 -- pg_restore -U postgres -d idem --clean --if-exists < idem.dump
```

**From chart 0.5.1 or older**, Unio also moves from `/ui`, `/admin` and `/v1` to `/unio/…`. Add the new address of its
console before the upgrade, as in step 3 of the next runbook. The old addresses stop working.

### Demo tools

`values-hetzner.yaml` and `values-dev.yaml` turn on `unio.diagnostics`, for demos with fictional patients: the console shows
the content of every request and answer, has a playground for queries, and can make a CDR look slow or broken.

- **The playground needs a token of the `freshehr` realm** pasted into "Clinical access token", for example one of
  `api-client`. The console login doesn't work for this: the CDRs need the caller's own token, and they don't accept
  tokens of the `unio-operators` realm.
- **Turn everything off before real patient data comes in.** Captured payloads hold unmasked patient data, and a simulated
  failure changes the answers every client gets. Set the four switches to `false` in the values file, for Terraform
  together with a new `Chart.yaml` version. Unio restarts, and starting with `payload-capture: false` deletes everything it
  had stored.

## Config-change rollouts

Config files live in [`config/`](config/) (kept in sync with `docker/`) and are
mounted as ConfigMaps — or Secrets when they carry credentials (`application.yml`,
`cdrs.yml`, `init-db.sql`, the realm import). Every pod carries a `checksum/config` annotation over the
rendered config, so changing a config file rolls the affected pods automatically —
the same behavior Kustomize's ConfigMap name-hashing gave, without the name churn.

## Runbook: updating the realm on a LIVE cluster (openFHIR native OAuth)

`--import-realm` only imports realms that don't exist yet, so realm-JSON
changes (the openFHIR client scopes, `tenant`/realm-roles mappers, optional
scope attachments) do **not** reach an already-installed cluster via
`helm upgrade` alone. Two options, run inside the keycloak pod
(`kubectl exec -n health-stack deploy/keycloak -- …`):

**Option A — delete + reimport (simplest; drops sessions only).** Client
secrets are identical afterwards, since they're the same generated values the
chart substitutes into the import:

```bash
kubectl exec -n health-stack deploy/keycloak -- /opt/keycloak/bin/kcadm.sh \
  config credentials --server http://localhost:8080/auth --realm master \
  --user "$KC_ADMIN" --password "$KC_ADMIN_PASSWORD"
kubectl exec -n health-stack deploy/keycloak -- /opt/keycloak/bin/kcadm.sh \
  delete realms/freshehr
kubectl rollout restart deployment/keycloak -n health-stack   # reimports on boot
```

**Option B — additive kcadm one-shot** (no session loss): create the 14 client
scopes (`kcadm.sh create client-scopes -r freshehr …`), attach them as optional
scopes to `api-client`/`hapi-svc`, and add the `openfhir-tenant` +
`realm-roles` protocol mappers to both clients — mirroring
[`config/realm-freshehr.json.tpl`](config/realm-freshehr.json.tpl) exactly.

**After either option**, re-home the openFHIR mapping data: rows bootstrapped
while the engine was unprotected (or by the engine's startup bootstrap, which
runs outside any request context) live under a different tenant than
`freshehr` and are invisible to API callers. Run one authenticated bootstrap —
`POST /$bootstrap` plus the `*_conceptmap.json` POSTs, i.e. the equivalent of
`make bootstrap` against `https://<host>` — with a freshehr-realm token. Old
rows are orphaned, not migrated.

## Runbook: changing the domain

Everything follows `ingress.host`, which Terraform sets from `domain`, except two things that you have to look after:

- **The openEHR `system_id` of EHRbase must stay as it is.** It is part of every composition id and in Unio's registry.
- **Keycloak never updates a realm it already has**, so its clients have to be told about the new host.

All tokens become invalid, because the host is in their issuer. Everybody logs in again, and services that check tokens
restart until the new certificate is there.

1. **Create the DNS record** for the new host, pointing to the same load balancer, and wait until it resolves. Let's Encrypt
   needs it.
2. **Keep the `system_id`** in `terraform.tfvars`. It is the first domain this installation had:

   ```hcl
   domain            = "new.example.com"
   ehrbase_node_name = "old.example.com"
   ```

   Without Terraform: `secrets.values.ehrbase.SERVER_NODENAME` (or the key in your own `ehrbase-secret`) and
   `ehrbase2.nodeName`, which is `ehrbase2.<old domain>`.
3. **Add the new addresses** to the clients, next to the old ones. Users notice nothing yet.

   ```bash
   OLD=old.example.com; NEW=new.example.com
   KC() { kubectl exec -i -n health-stack deploy/keycloak -- /opt/keycloak/bin/kcadm.sh "$@"; }
   KC config credentials --server http://localhost:8080/auth --realm master --user admin \
     --password "$(terraform -chdir=terraform/envs/hetzner output -raw keycloak_admin_password)"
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
   add_urls idem-operators idem-ui      /idem/ui/      # not if this realm doesn't exist yet
   ```

4. **Read `terraform plan`, then apply.** `SERVER_NODENAME` must not change. If the apply times out while the certificate is
   being issued, run it again.
5. **Applications next to the stack** have the issuer in their own configuration. For freshehr-nictiz-ui, as soon as the
   certificate is ready: `helm upgrade nictiz-ui … --reuse-values --set oidc.issuerUrl=https://<new>/auth/realms/freshehr`.
6. **Check:** the issuer in `/auth/realms/freshehr/.well-known/openid-configuration` is the new host, a composition from
   before still has the same id, and one Unio query returns rows from both CDRs. Unio's registry needs no change.
7. **Remove the old addresses** from the clients, and the old DNS record. Until then, setting `domain` back undoes it all.

## Runbook: importing SNOMED CT into hades (one-off Job)

Out of the box hades serves the FHIR core packages only (bootstrapped on first
boot, no license needed). SNOMED CT is an optional operator import — free
licenses via [MLDS](https://mlds.ihtsdotools.org/) (member territories) or
[NHS TRUD](https://isd.digital.nhs.uk/) (UK). Run the import as a **Job**, not
`kubectl exec` into the serving pod: an import runs 30–60 min and needs its
own ~4Gi heap, which would blow the serving pod's 3Gi limit.

1. **Expand the PVC first** if needed (hcloud CSI supports online expansion;
   snomed.db Intl edition is ≈ 3–4 GiB), then release it — the PVC is RWO and
   the Job needs it:

   ```bash
   kubectl -n health-stack patch pvc hades-data \
     -p '{"spec":{"resources":{"requests":{"storage":"10Gi"}}}}'
   kubectl -n health-stack scale deploy/hades --replicas=0
   ```

2. **Get the release onto the volume** — either let hades auto-download it
   (MLDS: `install /data/snomed.db --dist ihtsdo.mlds/<member> --username ...
   --password file`, TRUD: `--dist uk.nhs/sct-monolith --api-key file`, creds
   from an out-of-band Secret mounted into the Job), or `kubectl cp` a local
   RF2 zip into `/data/import/` via a temporary pod mounting the PVC and run
   `import /data/snomed.db /data/import/snomed.zip`.

3. **Job skeleton** — same image, entrypoint overridden with the one-shot
   import command:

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
             image: ghcr.io/freshehr/hades:<tag>   # match images.hades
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

4. **Wait, then scale back up** — the entrypoint's `serve /data/*.db` picks up
   the new file automatically:

   ```bash
   kubectl -n health-stack wait --for=condition=complete job/hades-snomed-import --timeout=2h
   kubectl -n health-stack scale deploy/hades --replicas=1
   ```

   Consider raising `hades.env.JAVA_OPTS` to `-Xmx2g` (already the
   `values-hetzner.yaml` default) for SNOMED-loaded serving.

LOINC works the same way with a manually-downloaded `Loinc_X.zip` and
`import /data/loinc.db ...`.

⚠️ The terminology data lives only on the `hades-data` PVC: deleting it means
re-importing SNOMED/LOINC (the FHIR core packages re-bootstrap themselves).

## Caveat: storage class is install-time

`volumeClaimTemplates` is immutable on an existing StatefulSet. `storage.className`
and `postgres.<db>.storage` therefore only take effect on **first install** — you
cannot change them via `helm upgrade` on a running cluster (delete + recreate the
StatefulSet, or migrate the data, to change them).
