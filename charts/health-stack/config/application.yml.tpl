# HAPI FHIR + openFHIR interceptor configuration.
# Mounted read-only at /app/config/application.yml.
#
# Rendered by templates/configmaps.yaml with __KC_HAPI_SVC_SECRET__ substituted
# from secrets.values.keycloak.HAPI_SVC_SECRET — it carries a credential, so it
# ships as a Secret (same pattern as cdrs.yml.tpl), NOT a ConfigMap.
#
# Values default to the local docker-compose topology but honour env overrides
# (${VAR:default}).
spring:
  datasource:
    # HAPI's JPA store lives in the `hapi` DB, created by ehrbase/init-db.sql
    # inside the single shared Postgres.
    url: jdbc:postgresql://postgres:5432/hapi
    username: ${HAPI_DB_USER:hapi}
    password: ${HAPI_DB_PASS:hapi}
    driverClassName: org.postgresql.Driver
  jpa:
    properties:
      hibernate:
        dialect: ca.uhn.fhir.jpa.model.dialect.HapiFhirPostgres94Dialect
        search:
          enabled: false

hapi:
  fhir:
    fhir_version: R4
    server_address: http://localhost:8080/fhir
    # Load the openFHIR interceptor beans shipped in the extra-classes JAR.
    custom_bean_packages: com.syntaric
    custom_interceptor_classes: com.syntaric.hapi.PatientInterceptor

# ── openFHIR engine ────────────────────────────────────────────────────────
# The in-cluster engine (k8s Service `openfhir`), running as an OAuth2 resource
# server (openfhir.protected=true) — the HAPI→openFHIR hop is authenticated
# with the same hapi-svc client_credentials account as the HAPI→EHRbase hop
# (cdrs.yml). token-url is the IN-CLUSTER Keycloak Service on purpose — see the
# cdrs.yml.tpl comment (canonical `iss` is stamped regardless of Host header).
#
# ⚠ The interceptor's OAuth rule is ALL-OR-NONE: it only attempts a token
# request when token-url, client-id AND client-secret are all non-blank
# (ClientCredentialsConfig.isConfigured()). A partial block makes every store
# fail with "Token request failed ... invalid_client" — never set a subset.
#
# scope=openfhir.map is the one scope the mapping operations ($tofhir,
# $toopenehr — the legacy /openfhir/* API pre-3.0.0) demand; hapi-svc holds it
# as a default client scope, the explicit request keeps the hop
# least-privilege and self-documenting.
openfhir:
  base-url: ${OPENFHIR_BASE_URL:http://openfhir:8080}
  oauth2:
    token-url: http://keycloak:8080/auth/realms/freshehr/protocol/openid-connect/token
    client-id: hapi-svc
    client-secret: __KC_HAPI_SVC_SECRET__
    scope: openfhir.map

# ── Interceptor routing ──────────────────────────────────────────────────────
interceptor:
  # FHIR create → openEHR store. Any POST whose resource meta.profile matches
  # one of these URLs is forwarded to the CDR via openFHIR.
  fhir-create-filter:
    intercepted-profiles:
      - http://hl7.org/fhir/uv/ips/StructureDefinition/Composition-uv-ips

  # FHIR query → openEHR query. Rules evaluated in order; first match wins.
  # _resourceType matches the last path segment; * matches any non-absent value.
  fhir-query-filter:
    rules:
      - template-id: EPS Patient Summary
        fhir-query:
          _resourceType: AllergyIntolerance
      - template-id: International Patient Summary
        fhir-query:
          _resourceType: Condition
          verification-status: confirmed
      - template-id: International Patient Summary
        fhir-query:
          _resourceType: MedicationStatement

  # CDR connection registry (EHRbase). See cdrs.yml.
  cdrs-config-file: /etc/cdrs.yml

  # Where the EHR a patient has in each CDR is kept. `local`: on the Patient in HAPI only.
  # With federation it is `pixm`, see below.
  pix:
    mode: local

  ips:
    template-id: International Patient Summary

# ── Organisations (federation only) ──────────────────────────────────────────
# With federation, HAPI holds the patients of several organisations, each in a tenant of its
# own: /fhir/org-a/Patient, /fhir/org-b/Patient. An organisation has its own CDR, its own
# patient ids and its own client at the Idem of its community. /fhir/Patient then
# answers 400. The tenants themselves are made by create-tenants.sh.
#
# Which of these parts count is in SPRING_PROFILES_ACTIVE (templates/hapi.yaml): `federation` with
# idem.enabled, and then `ehrbase2` and `better` when those CDRs are enabled.
# The server doesn't start if a tenant names a CDR that isn't in cdrs.yml.
---
spring:
  config:
    activate:
      on-profile: federation

hapi:
  fhir:
    partitioning:
      request_tenant_partitioning_mode: true
    # Not HAPI's own numbers. Unio refuses a query by patient id if the id occurs anywhere in
    # what it sends to a CDR, and a short number is soon part of an EHR id.
    server_id_strategy: UUID

interceptor:
  pix:
    # In Idem, so that Unio can find the EHRs too. HAPI then can't create patients or
    # store openEHR data while Idem is down.
    mode: pixm
    base-url: http://idem:8080/fhir
    # Name, birth date and gender are reported as well.
    reported-identifier-systems:
      - http://fhir.nl/fhir/NamingSystem/bsn
    # A tenant only adds its own client.
    oauth2:
      token-url: http://keycloak:8080/auth/realms/freshehr/protocol/openid-connect/token
      scope: ITI-83 ITI-104
  tenants:
    # Each patient-id-system is a domain in idem-application.yml.tpl, and each client the
    # source-client-id of the ehr-id domain of the CDR.
    org-a:
      cdrs: [local]
      pix:
        patient-id-system: http://hapi:8080/fhir/org-a/Patient
        oauth2:
          client-id: org-a-svc
          client-secret: __KC_ORG_A_SVC_SECRET__
---
spring:
  config:
    activate:
      on-profile: ehrbase2

interceptor:
  tenants:
    org-b:
      cdrs: [ehrbase2]
      pix:
        patient-id-system: http://hapi:8080/fhir/org-b/Patient
        oauth2:
          client-id: org-b-svc
          client-secret: __KC_ORG_B_SVC_SECRET__
---
spring:
  config:
    activate:
      on-profile: better

interceptor:
  tenants:
    # Community 2: another Idem, with its domains in idem2-application.yml.tpl.
    org-c:
      cdrs: [better]
      pix:
        base-url: http://idem2:8080/fhir
        # An OID, because patient discovery can't carry anything else.
        patient-id-system: urn:oid:2.999.2.1
        oauth2:
          client-id: org-c-svc
          client-secret: __KC_ORG_C_SVC_SECRET__
