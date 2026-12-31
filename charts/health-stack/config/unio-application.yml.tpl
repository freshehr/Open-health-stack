# Unio federation gateway (unio.enabled=true). Mirrors docker/unio/application.yml.
# __DOMAIN__ comes from ingress.host; the ${...} values come from the Unio Secret.
#
# The CDRs are NOT listed here: Unio keeps its registry in its database. See
# "After the first install" in the chart README for loading it.

spring:
  datasource:
    url: jdbc:postgresql://postgres:5432/unio
    username: ${UNIO_DB_USER}
    password: ${UNIO_DB_PASS}
    hikari:
      maximum-pool-size: 10
      minimum-idle: 2
  security:
    oauth2:
      resourceserver:
        jwt:
          # /v1: the same tokens as /fhir and /ehrbase (`make token`).
          issuer-uri: https://__DOMAIN__/auth/realms/__REALM__

unio:
  # The Ingress publishes Unio under this path and takes it off (templates/ingress.yaml).
  # The unio-ui client in realm-unio-operators.json.tpl has it as well.
  public-path: /unio
  federation:
    id: freshehr
    name: freshEHR federation
    organisation: freshEHR
  security:
    inbound-mode: jwt
    # The caller's own token goes on to each CDR; both accept the freshehr realm.
    default-outbound-profile: passthrough
    # /admin and the console. NEVER leave the issuer empty: Unio then serves
    # /admin without any authentication. The signing keys come from the in-cluster
    # Service, so validating them needs no trip through the load balancer.
    operator-issuer-uri: https://__DOMAIN__/auth/realms/unio-operators
    operator-jwk-set-uri: http://keycloak:8080/auth/realms/unio-operators/protocol/openid-connect/certs
    registry-secret-key: ${UNIO_REGISTRY_SECRET_KEY}
  identity:
    # Which EHR a patient has in each CDR comes from the PIX manager (Idem) of its
    # community in the registry.
    mode: pixm
    # The identifiers that may be sent to every community.
    shared-domains:
      - http://fhir.nl/fhir/NamingSystem/bsn
    # The system of a patient identifier that a query gives without one.
    default-namespace: http://fhir.nl/fhir/NamingSystem/bsn
    # How long a patient's EHRs are remembered, and so how long a corrected BSN
    # still finds the patient by the old one. The default is 5m.
    binding-ttl: 1m
    ref-hash-secret: ${UNIO_REF_HASH_SECRET}
    # The Idems and Keycloak are called through https://idem:8443 and https://idem2:8443,
    # whose certificates come from a CA of their own (templates/idem.yaml).
    tls:
      trust-store: /trust/truststore.p12
      trust-store-password: changeit
  # Tools for setting up and demonstrating. JSON, from unio.diagnostics in the values.
  diagnostics: __UNIO_DIAGNOSTICS__
