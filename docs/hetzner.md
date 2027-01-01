# The stack on Hetzner

[`terraform/envs/hetzner/`](../terraform/envs/hetzner/) creates a k3s cluster on Hetzner Cloud, installs the add-ons and
then the [Helm chart](../charts/health-stack/README.md) with
[`values-hetzner.yaml`](../charts/health-stack/values-hetzner.yaml). That turns on everything: federation, Better's CDR and
the front page.

**As it comes, this is a demo for fictional patients.** IDEM Admin and Unio's
[demo tools](../charts/health-stack/README.md#demo-tools) are on, and each shows patient data to whoever has its password.

## What gets created

```mermaid
flowchart TB
  client([Client]) -->|DNS A record| lb["<b>Load balancer</b><br/>:80 → :30080 · :443 → :30443"]

  subgraph net["Private network 10.0.0.0/16"]
    cp["<b>Control plane</b> · cx23<br/>k3s server, also runs pods"]
    a1["<b>Agent</b> · cx33"]
    a2["<b>Agent</b> · cx33"]
  end

  lb -->|"to the node that<br/>runs ingress-nginx"| net
  vol[("Volumes<br/>Postgres, hades, OpenSearch")] -.->|each attached to one node| net
```

- Three servers by default. An agent is a k3s worker node. The control plane isn't tainted, so it runs pods as well.
- The load balancer has every node as a target, on NodePorts 30080 and 30443. Only the node that runs ingress-nginx answers
  there (`externalTrafficPolicy: Local`, one replica), so all traffic comes in through that node.
- The firewall lets SSH and the Kubernetes API in from `admin_ssh_cidrs` only. Ports 30000 to 32767 are open to everyone, so
  ingress-nginx also answers on the public address of its node.
- The add-ons are Hetzner's cloud controller and volume driver, ingress-nginx, and cert-manager with Let's Encrypt.
- HAPI runs with 2 replicas, everything else with 1.

Routing, authentication and the Ingress objects are described in the
[chart README](../charts/health-stack/README.md#routing-and-authentication).

## Deploying

You need `terraform`, `kubectl`, `helm`, `jq`, a Hetzner Cloud project, a domain, and the licences and the registry login of
step 3. Terraform fetches the kubeconfig over SSH, with the key of `ssh_public_key_path` (`~/.ssh/id_ed25519.pub` by
default). It must be loaded in your ssh-agent: `ssh-add ~/.ssh/id_ed25519`.

**DNS must resolve before step 4**, or Let's Encrypt can't issue the certificate and soon blocks further attempts.

### 1. Configure

```bash
cd terraform/envs/hetzner
cp terraform.tfvars.example terraform.tfvars
```

Fill in at least:

```hcl
hcloud_token      = "<token>"           # Console → Security → API Tokens, Read & Write
domain            = "health.example.com"
letsencrypt_email = "you@example.com"
admin_ssh_cidrs   = ["<your.ip>/32"]    # for SSH and the Kubernetes API
```

When your IP address changes, `kubectl` and `terraform apply` time out. Update `admin_ssh_cidrs` and apply the firewall
alone, because a complete apply asks the Kubernetes API first:

```bash
terraform apply -target=module.cluster.hcloud_firewall.this
```

To change `domain` later, follow [Changing the domain](../charts/health-stack/README.md#changing-the-domain).

### 2. Create the cluster and the DNS record

```bash
terraform init
terraform apply -var 'install_apps=false'
export KUBECONFIG=$PWD/kubeconfig
kubectl get nodes                       # all Ready
terraform output load_balancer_ipv4
```

Create an A record for your domain with that address, and wait until `dig +short health.example.com` shows it.

### 3. Create the licence and registry Secrets

Terraform generates all other credentials.

```bash
kubectl create namespace health-stack
kubectl create secret generic openfhir-license -n health-stack \
  --from-file=openfhir-license.json=../../../docker/openfhir/license/openfhir-license.json
# Unio, and both Idems
kubectl create secret generic unio-license -n health-stack \
  --from-file=license.jwt=../../../docker/unio/license/license.jwt
kubectl create secret generic idem-license -n health-stack \
  --from-file=license.jwt=../../../docker/idem/license/license.jwt
# Better's CDR
kubectl create secret generic better-license -n health-stack \
  --from-file=BetterEhrServer.license=../../../docker/better/license/BetterEhrServer.license
kubectl create secret docker-registry better-pull -n health-stack \
  --docker-server=hub.better.care --docker-username=<user> --docker-password=<password>
```

The [repo README](../README.md) says where to get the licences. If you have none for Better, set `better.enabled: false` in `values-hetzner.yaml`.

### 4. Install the add-ons and the chart

```bash
terraform apply
kubectl get pods -n health-stack        # all Running after some minutes
kubectl get certificate -n health-stack # READY=True
```

### 5. Load the templates, the mappings and Unio's registry

Follow [After the first install](../charts/health-stack/README.md#after-the-first-install) in the chart README. Its
commands run from the root of the repo.

### 6. Check

From the root of the repo too. Get a new token: one is valid for 5 minutes, and the last one of step 5 is for Unio's
registry only. The scope `fc.r` is for openFHIR.

```bash
D=health.example.com
TOKEN=$(curl -s "https://$D/auth/realms/freshehr/protocol/openid-connect/token" \
  -d grant_type=client_credentials -d client_id=api-client -d scope=fc.r \
  -d client_secret="$(terraform -chdir=terraform/envs/hetzner output -raw kc_api_client_secret)" | jq -r .access_token)
for path in fhir/metadata ehrbase/rest/status openfhir/fc/context terminology/fhir/metadata; do
  curl -s -o /dev/null -w "$path: %{http_code} without token, " "https://$D/$path"
  curl -s -o /dev/null -w "%{http_code} with token\n" -H "Authorization: Bearer $TOKEN" "https://$D/$path"
done
```

With a token all answer 200. Without one, `/ehrbase` and `/openfhir` answer 401, and `/fhir` and `/terminology` answer 302, to
the login page of oauth2-proxy (`ingress.auth.signin: false` makes that a 401). `https://$D/` shows the front page, with
links to the consoles.

To see whether a problem is in a service or in the routing, ask the service from inside the cluster:

```bash
kubectl run tmp --rm -it --restart=Never --image=curlimages/curl:8.10.1 -n health-stack -- \
  curl -sS http://openfhir:8080/health
kubectl logs -n health-stack deploy/hapi | grep -i 'registering custom interceptor'
```

If that last line isn't there, HAPI runs without the openFHIR interceptor and stores everything itself.

### Removing it

`terraform destroy` deletes the servers, the network and the load balancer. **It doesn't delete the volumes**: the volume
driver made them, not Terraform, and Kubernetes keeps those of Postgres and OpenSearch when their pods go. Look under
Volumes in the Hetzner Console afterwards and delete what is left. Until then the data is still there, and the volumes cost
money.

A new cluster gets another IP address, so DNS has to change too.

## Credentials

Terraform generates every password and passes it to the chart:

```bash
terraform output -json credentials | jq            # all of them
terraform output -raw kc_api_client_secret         # client secret of api-client, for API calls
terraform output -raw keycloak_admin_password      # https://<domain>/auth/admin/, user admin
```

- **Terraform's state has them in plain text**, and Kubernetes Secrets are only base64. Keep `terraform.tfstate` private: who
  can read it has every password. The same goes for `kubeconfig`, which is an administrator of the cluster, and for
  `terraform.tfvars` with the Hetzner token. That is fine for a test deployment. For production, use something like External
  Secrets, Vault or Sealed Secrets, with encryption at rest and restricted access to Secrets.
- **Database passwords are set when the volume is first created.** To change one later, also run `ALTER USER … PASSWORD`.

## Sizing

| | 3 servers (default) | 1 server (`agent_count = 0`) |
|---|---|---|
| An agent fails | its pods start on another node after about 5 minutes | – |
| The node with ingress-nginx fails | nothing is reachable until that pod runs on another node | down |
| The node with Postgres or OpenSearch fails | that one is down until the server is back, or until you delete the node: only then does it start elsewhere, with its volume | down |
| The control plane fails | pods on the agents continue, but nothing is scheduled: what ran on the control plane stays down | down |

More servers give you room and restarts, **not high availability**: Postgres is a single pod on a volume that attaches to
one node, ingress-nginx is a single pod, and there is one control plane. Any pod can run on any node, the control plane
included: `kubectl get pods -A -o wide` shows where they are.

For a test environment, one larger server is simpler, and avoids network traffic between the services. The complete stack
needs more than 8 GB of memory:

```hcl
control_plane_type = "cx43"   # 8 vCPU, 16 GB
agent_count        = 0
```

To grow, in this order:

1. **More room:** raise `agent_count`, or choose larger server types.
2. **Services that survive the loss of a node:** set `replicas` to 2 or more for EHRbase and openFHIR, with pod
   anti-affinity (`affinity` in the chart values). hades must stay at 1. ingress-nginx needs a second replica as well, in the
   module `k8s-apps`. Keycloak, oauth2-proxy, Unio and both Idems still have one pod each then.
3. **A database that does:** replace the Postgres StatefulSet with a replicated operator such as CloudNativePG, or a managed
   Postgres. Until then it is the single point of failure. See [Database topology](../README.md#database-topology).
4. **A cluster that does:** three control-plane nodes with embedded etcd. This needs a change in the module `hcloud-cluster`.

## Terraform modules

- `hcloud-network`, `hcloud-cluster`, `hcloud-lb`: network, servers with firewall, load balancer.
- `k8s-apps`: the add-ons and the chart.

For another cloud, write a module that creates a cluster and a kubeconfig, add a root in `terraform/envs/`, and a values file
with its storage class. The chart itself doesn't depend on the provider.
