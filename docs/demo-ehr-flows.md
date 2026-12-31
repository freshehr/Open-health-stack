# The stack and the Nictiz demo EHR

How the demo EHR (`nictiz-demo.freshehr.com`, repo `freshehr-nictiz-ui`) uses this stack on Hetzner. For servers, pods
and ingress details, see [hetzner.md](hetzner.md).

## The functional picture

Every organisation has its own EHR, patient store and CDR. Organisations that share an Idem are a "community": A and B are
one, C is another. Unio asks the Idem of each.

```mermaid
flowchart TB
  asker(["Someone who needs the whole picture<br/>of a patient"])

  unio["<b>Unio</b><br/>the gateway<br/><i>asks every CDR, merges the answers</i>"]
  idem["<b>Idem of community 1</b><br/>the patient index of A and B<br/><i>which EHR in which CDR is this person?</i>"]
  idem2["<b>Idem of community 2</b><br/>the patient index of C"]

  subgraph orgA["ORGANISATION A"]
    ehrA["<b>EHR application</b><br/>Nictiz demo EHR"]
    patA["<b>Patient store</b><br/>HAPI, tenant A<br/><i>name, birth date, BSN</i>"]
    cdrA[("<b>CDR</b><br/>EHRbase<br/><i>clinical data</i>")]
    ehrA --> patA
    ehrA --> cdrA
  end

  subgraph orgB["ORGANISATION B"]
    ehrB["<b>EHR application</b><br/>not in our demo"]
    patB["<b>Patient store</b><br/>HAPI, tenant B"]
    cdrB[("<b>CDR</b><br/>EHRbase 2<br/><i>clinical data</i>")]
    ehrB --> patB
    ehrB --> cdrB
  end

  subgraph orgC["ORGANISATION C"]
    ehrC["<b>EHR application</b><br/>not in our demo"]
    patC["<b>Patient store</b><br/>HAPI, tenant C"]
    cdrC[("<b>CDR</b><br/>Better<br/><i>clinical data</i>")]
    ehrC --> patC
    ehrC --> cdrC
  end

  asker -->|"1 · all data for<br/>this BSN"| unio
  unio -->|"2 · which EHRs has<br/>this person?"| idem
  unio -->|"2 · and here?"| idem2
  idem <-.->|"no BSN: anyone with this name,<br/>birth date and gender?"| idem2
  patA ==>|"registers its patients"| idem
  patB ==>|"registers its patients"| idem
  patC ==>|"registers its patients"| idem2
  unio -->|"3 · query"| cdrA
  unio -->|"3 · query"| cdrB
  unio --> cdrC

  linkStyle 6,7,8,13,14,15 stroke:#4a90d9,stroke-width:2px
  linkStyle 9,10,11,12 stroke:#d98a2b,stroke-width:3px
  classDef org fill:#1e3a5f,stroke:#4a90d9,color:#fff
  classDef common fill:#5a3a12,stroke:#d98a2b,color:#fff
  classDef missing fill:#f4f4f4,stroke:#999,color:#555,stroke-dasharray:5 4
  class ehrA,patA,cdrA,patB,cdrB,patC,cdrC org
  class unio,idem,idem2 common
  class ehrB,ehrC missing
```

- **The patient store** belongs to one organisation and is the source for its patients. All three are one HAPI, with a
  tenant per organisation (`/fhir/org-a`, `org-b` and `org-c`), which saves running three. A tenant sees nothing of another.
- **Idem** links the patients of its community: this BSN is EHR `x` in CDR A and `y` in CDR B. It holds no clinical data.
- **The two Idems** need each other only for a patient without a BSN, see the
  [README](../README.md#a-second-community-with-betters-cdr).
- **Unio** holds no patients. Without Idem it doesn't know which EHR to ask for in each CDR.
- **An organisation's own EHR** needs neither for its daily work on its own data. In our setup, HAPI does need Idem to
  create a patient.

In our demo, organisations B and C have no EHR application: the demo EHR works for A only, with `/fhir/org-a` as its FHIR
address (`upstreams.fhirBase` in its chart, `FHIR_BASE` locally). Patients at B and C are created through HAPI's API.

C has a CDR from another vendor, [Better](../charts/health-stack/README.md#betters-cdr), to show that the federation
isn't tied to EHRbase: Unio talks to all three through the same openEHR REST API and with the same tokens.

## Architecture

Blue is what the demo EHR uses. Olive is the rest of the stack.

```mermaid
flowchart TB
  user(["Clinician's browser"])
  apps(["API clients and admins"])

  subgraph demo["nictiz-demo.freshehr.com"]
    proxy1["oauth2-proxy<br/>browser login"]
    bff["<b>nictiz-ui</b><br/>web app + its backend (BFF)"]
  end

  edge["<b>ingress-nginx</b><br/>freshehr.syntaric.com<br/>/fhir /ehrbase /ehrbase2 /openfhir<br/>/terminology /unio /idem /idem2 /auth<br/>/better/rest/openehr/v1"]

  subgraph fhir["FHIR"]
    hapi["<b>HAPI FHIR</b><br/>Patients with names, FHIR Bundles,<br/>per organisation<br/>+ openFHIR interceptor"]
    openfhir["<b>openFHIR</b><br/>maps openEHR ⇄ FHIR"]
    hades["<b>hades</b><br/>terminology"]
  end

  subgraph fed["Federation"]
    idem["<b>Idem</b><br/>PIX manager: identifiers → EHR ids"]
    idem2["<b>Idem 2</b><br/>the one of community 2 (Better)"]
    unio["<b>Unio</b><br/>one AQL query over all CDRs"]
  end

  subgraph cdr["openEHR CDRs"]
    ehr1[("<b>EHRbase</b><br/>EHRs, compositions")]
    ehr2[("<b>EHRbase 2</b><br/>second CDR")]
    ehr3[("<b>Better</b><br/>third CDR")]
  end

  user --> proxy1
  proxy1 --> bff
  apps -.-> edge
  edge -.-> fhir
  edge -.-> fed
  edge -.-> cdr

  bff -->|"Patient, Bundle"| hapi
  bff -->|"$tofhir"| openfhir
  bff -->|"EHR_STATUS, compositions, AQL"| ehr1
  hapi -->|"look up and report<br/>patients of A and B"| idem
  hapi -->|"create EHR"| ehr1
  hapi -.->|"IPS documents<br/>posted to HAPI"| openfhir
  hapi -.->|"create EHR<br/>for B"| ehr2
  hapi -.->|"create EHR<br/>for C"| ehr3
  hapi -.->|"patients of C"| idem2
  unio -.->|"which EHRs<br/>has this BSN?"| idem
  unio -.->|AQL| ehr1
  unio -.->|AQL| ehr2
  unio -.->|AQL| ehr3
  unio -.->|"and here?"| idem2
  idem -.->|"patients without<br/>a BSN"| idem2

  linkStyle 0,1,6,7,8,9,10 stroke:#4a90d9,stroke-width:3px
  linkStyle 2,3,4,5,11,12,13,14,15,16,17,18,19,20 stroke:#a0a040,stroke-width:1.5px
  classDef used fill:#1e3a5f,stroke:#4a90d9,color:#fff
  classDef other fill:#3d3d2a,stroke:#b0b04a,color:#fff
  class bff,proxy1,hapi,openfhir,idem,ehr1 used
  class edge,hades,unio,idem2,ehr2,ehr3 other
```

Not drawn:

- **Keycloak** issues every token. The backend of the demo EHR calls EHRbase and openFHIR as `nictiz-ui-svc`, HAPI calls
  the CDRs and openFHIR as `hapi-svc`, and Idem as the organisation of the patient (`org-a-svc`). Unio passes on the token of whoever asks. The demo EHR calls HAPI without a token, inside the cluster.
- **Postgres** is shared, with a database per service. Better also has an OpenSearch (its search index),
  and hades has its own files.
- The demo EHR asks hades only whether it is up.

Who holds what about a patient:

| | Name, birth date, gender | BSN | HAPI Patient id | EHR id | Clinical data |
|---|---|---|---|---|---|
| HAPI | yes | yes | yes | yes, a copy | FHIR Bundles made from compositions |
| Idem | yes, no address or phone number | yes | yes | yes, one record per CDR | no |
| EHRbase | no | no | yes, as the EHR's subject | yes | compositions |
| EHRbase 2 | no | no | no, only HAPI and Idem have the link | yes | compositions |
| Idem 2 | as Idem, of C's patients | yes | yes | yes | no |
| Better | no | no | no, only HAPI and Idem 2 have the link | yes | compositions |

## 1. A patient is created

```mermaid
sequenceDiagram
  autonumber
  actor U as Browser
  participant B as nictiz-ui backend
  participant H as HAPI + interceptor
  participant I as Idem
  participant E as EHRbase

  U->>B: POST /api/patients (name, birth date, gender, BSN)
  B->>H: POST /fhir/org-a/Patient (everything)
  Note over H: Patient saved, not yet committed
  H->>I: ITI-83: EHR id for this Patient id? And for this BSN?
  I-->>H: not found
  H->>E: POST /ehr (empty, no subject)
  E-->>H: EHR id
  H->>H: add the EHR id to the Patient
  H->>I: ITI-104: PUT Patient with its EHR id, HAPI Patient id, BSN,<br/>name, birth date and gender
  I-->>H: stored
  Note over H: commit
  H-->>B: 201, Patient with its EHR id
  B->>E: GET, then PUT ehr_status<br/>(subject = HAPI Patient id, namespace "fhir")
  E-->>B: ok
  B-->>U: 201 (Patient id, EHR id)
```

- If Idem or EHRbase fails before the commit, HAPI rolls the patient back.
- If Idem already knows an EHR for the BSN, HAPI links that one and creates none.
- Without a BSN, Unio finds the patient by the HAPI Patient id only.

## 2. A composition is created

Idem, Unio and HAPI's interceptor have no part in this.

```mermaid
sequenceDiagram
  autonumber
  actor U as Browser
  participant B as nictiz-ui backend
  participant E as EHRbase
  participant O as openFHIR
  participant H as HAPI

  Note over U,B: The form is open: EHR id and web template came from EHRbase
  U->>B: save (FLAT composition)
  B->>E: POST /ehr/{id}/composition (PUT for an edit)
  Note over E: validates against the template
  E-->>B: 201, composition uid
  B-->>U: saved
  U->>B: read it back (FLAT, then canonical)
  B->>E: GET composition
  E-->>B: composition
  B-->>U: composition
  U->>B: map it to FHIR
  B->>O: POST /$tofhir (canonical composition)
  O-->>B: FHIR Bundle
  B-->>U: Bundle
  U->>B: store the Bundle
  Note over B: removes the IPS profile, adds the Patient id<br/>and the composition uid
  B->>H: POST /fhir/org-a/Bundle
  H-->>B: 201, Bundle id
  B-->>U: Bundle id
```

- The composition is saved from step 3 on. If the mapping fails after that, only the FHIR summary is missing.
- The backend removes the IPS profile because the interceptor would otherwise turn the Bundle into a second composition.

## 3. Compositions are queried

The demo EHR queries the first EHRbase directly. It doesn't use Unio, so it never shows data from EHRbase 2 or
Better.

```mermaid
sequenceDiagram
  autonumber
  actor U as Browser
  participant B as nictiz-ui backend
  participant H as HAPI
  participant E as EHRbase

  U->>B: open the patient
  B->>H: GET /fhir/org-a/Patient/{id}
  H-->>B: name, birth date, BSN
  B-->>U: patient header
  par which EHR?
    U->>B: GET /api/patients/{id}/ehr
    B->>E: GET /ehr?subject_id={id}&subject_namespace=fhir
    E-->>B: EHR id
    B-->>U: EHR id
  and which templates?
    U->>B: GET /api/templates
    B->>E: GET /definition/template/adl1.4
    E-->>B: templates
    B-->>U: templates
  and which FHIR Bundles?
    U->>B: GET /api/patients/{id}/bundles
    B->>H: GET /fhir/org-a/Bundle?identifier={id}
    H-->>B: Bundles
    B-->>U: Bundles
  end
  U->>B: GET /api/ehr/{ehrId}/compositions
  B->>E: POST /query/aql (compositions of this EHR)
  E-->>B: uid, name, start time, template
  B-->>U: list, grouped by template
  alt open a composition
    U->>B: GET composition
    B->>E: GET /ehr/{ehrId}/composition/{uid} (FLAT)
    E-->>B: composition
    B-->>U: filled form
  else open its FHIR summary
    U->>B: GET Bundle
    B->>H: GET /fhir/org-a/Bundle/{id}
    H-->>B: Bundle
    B-->>U: patient summary
  end
```
