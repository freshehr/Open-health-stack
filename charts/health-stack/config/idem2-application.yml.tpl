# Idem of community 2 (organisation C, whose CDR is Better's), with idem.enabled=true and
# better.enabled=true. Mirrors docker/idem/community-2.yml. It knows C's patients and
# nobody else's. Community 1's Idem finds them here by name when they have no BSN, and
# Unio asks both Idems. Settings that are not explained here are the same as in
# idem-application.yml.tpl.

spring:
  datasource:
    hikari:
      maximum-pool-size: 10
      minimum-idle: 2
  security:
    oauth2:
      resourceserver:
        jwt:
          issuer-uri: https://__DOMAIN__/auth/realms/__REALM__
  ssl:
    bundle:
      pem:
        internal:
          truststore:
            certificate: file:/certs/ca.crt
        # The certificate of the port below. Every certificate of the CA gets a
        # connection; certificate-subject says which one is community 1's.
        xcpd:
          keystore:
            certificate: file:/certs/tls.crt
            private-key: file:/certs/tls.key
          truststore:
            certificate: file:/certs/ca.crt

idem:
  base-url: https://idem2:8443/fhir
  security:
    inbound-mode: jwt
  console:
    enabled: __CONSOLE__
    # The realm and its admins are shared with community 1's Idem.
    issuer-uri: https://__DOMAIN__/auth/realms/idem-operators
    jwk-set-uri: http://keycloak:8080/auth/realms/idem-operators/protocol/openid-connect/certs
    public-path: /idem2
  domains:
    - system: http://fhir.nl/fhir/NamingSystem/bsn
      name: BSN
      trusted: true
      one-per-person: true
    # patient-id-system of HAPI's tenant org-c. Has to be an OID, because XCPD can't
    # carry anything else.
    - system: urn:oid:2.999.2.1
      name: "Organisation C: patient id"
      trusted: true
    # As in Unio's registry.
    - system: http://better:8080/better/rest/openehr/ehr-id
      name: "Organisation C: EHR id"
      source-client-id: org-c-svc
      release-to: [org-c-svc, unio, community-1]
  subscriptions:
    # Where changes may be sent: community 1's Idem.
    allowed-hosts: [idem]
    ssl-bundle: internal
  # Answers patient discovery on a port of its own, which asks for a client certificate.
  xcpd:
    enabled: true
    port: 9443
    ssl-bundle: xcpd
    home-community-id: urn:oid:2.999.2
    patient-id-domain: urn:oid:2.999.2.1
  communities:
    - id: urn:oid:2.999.1
      name: community-1
      client-id: idem-1
      # The subject of the certificate idem-gateway-tls (templates/idem.yaml).
      certificate-subject: CN=gateway,O=Community 1
      oauth2:
        token-uri: https://idem2:8443/auth/realms/__REALM__/protocol/openid-connect/token
        client-id: idem-2
        client-secret: ${KC_IDEM_2_CLIENT_SECRET}
