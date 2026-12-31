# Idem of community 1 (organisations A and B), its PIX manager (idem.enabled=true). Mirrors
# docker/idem/application.yml. __DOMAIN__ comes from ingress.host, __CONSOLE__ from
# idem.console.enabled and __DISCOVERY__ from better.enabled; the logins come from Secrets.
# HAPI's openFHIR interceptor reports every EHR of A and B here (ITI-104), and both HAPI and
# Unio look them up (ITI-83). Community 2 (organisation C) has an Idem of its own, see
# idem2-application.yml.tpl.

spring:
  datasource:
    # EHRbase and the others share this Postgres, which allows 200 connections.
    hikari:
      maximum-pool-size: 10
      minimum-idle: 2
  security:
    oauth2:
      resourceserver:
        jwt:
          issuer-uri: https://__DOMAIN__/auth/realms/__REALM__
  # All from the CA in templates/idem.yaml.
  ssl:
    bundle:
      pem:
        # Trusts the https ports of both Idem pods.
        internal:
          truststore:
            certificate: file:/certs/ca.crt
        # The client certificate that community 2 knows this community by.
        gateway:
          keystore:
            certificate: file:/certs/tls.crt
            private-key: file:/certs/tls.key
          truststore:
            certificate: file:/certs/ca.crt

idem:
  # Where Unio finds it: the https port of the nginx container in the same pod.
  base-url: https://idem:8443/fhir
  security:
    # Every caller needs a token of the freshehr realm with the scope of what it
    # does: ITI-83 (look up) or ITI-104 (report).
    inbound-mode: jwt
  # IDEM Admin at /idem/ui/. An admin sees and can change every patient record.
  console:
    enabled: __CONSOLE__
    # The signing keys come from the in-cluster Service, so validating them needs no
    # trip through the load balancer.
    issuer-uri: https://__DOMAIN__/auth/realms/idem-operators
    jwk-set-uri: http://keycloak:8080/auth/realms/idem-operators/protocol/openid-connect/certs
    # The Ingress publishes the UI under this path and takes it off
    # (templates/ingress.yaml). The idem-ui client in realm-idem-operators.json.tpl has
    # it as well.
    public-path: /idem
  # An identifier of any other system is stored, but never returned.
  domains:
    - system: http://fhir.nl/fhir/NamingSystem/bsn
      name: BSN
      trusted: true
      one-per-person: true
    # patient-id-system of the tenants in application.yml.tpl
    - system: http://hapi:8080/fhir/org-a/Patient
      name: "Organisation A: patient id"
      trusted: true
    - system: http://hapi:8080/fhir/org-b/Patient
      name: "Organisation B: patient id"
      trusted: true
    # One per CDR: <baseUrl>/openehr/ehr-id with the baseUrl of cdrs.yml.tpl,
    # which is <baseUrl>/ehr-id with the one in Unio's registry. All three must
    # agree, or Unio reports the patient as having no EHR there.
    # Only source-client-id may report EHRs of a CDR.
    # An EHR id is told to the organisation itself and to Unio. To anyone else the
    # domain is unknown (release-to).
    - system: http://ehrbase:8080/ehrbase/rest/openehr/ehr-id
      name: "Organisation A: EHR id"
      source-client-id: org-a-svc
      release-to: [org-a-svc, unio]
    - system: http://ehrbase2:8080/ehrbase2/rest/openehr/ehr-id
      name: "Organisation B: EHR id"
      source-client-id: org-b-svc
      release-to: [org-b-svc, unio]
    # Community 2's domains (better.enabled=true). Only its own Idem takes reports for
    # them. Here they are kept for the patients that were found there, without a name.
    - system: urn:oid:2.999.2.1
      name: "Organisation C: patient id"
      trusted: true
      community: urn:oid:2.999.2
    - system: http://better:8080/better/rest/openehr/ehr-id
      name: "Organisation C: EHR id"
      community: urn:oid:2.999.2
      release-to: [unio]
  # For all calls to elsewhere, except patient discovery.
  subscriptions:
    ssl-bundle: internal
  # Looks for a patient without a BSN at community 2, by name, birth date and gender
  # (IHE XCPD), when Unio asks for that community's patient id. The timeouts are Idem's
  # and Unio's defaults, which fit each other.
  discovery:
    enabled: __DISCOVERY__
    callers: [unio]
    home-community-id: urn:oid:2.999.1
    ssl-bundle: gateway
    # Remembers who was found, and then follows their changes at community 2.
    record-matches: true
  # 2.999 is the OID arc for examples.
  communities:
    - id: urn:oid:2.999.2
      name: community-2
      # Its Idem, when it reports a change here.
      client-id: idem-2
      fhir-base-url: https://idem2:8443/fhir
      oauth2:
        token-uri: https://idem:8443/auth/realms/__REALM__/protocol/openid-connect/token
        client-id: idem-1
        client-secret: ${KC_IDEM_1_CLIENT_SECRET}
      # Not through nginx: the client certificate has to reach Idem itself.
      xcpd-url: https://idem2:9443/xcpd
      patient-id-domain: urn:oid:2.999.2.1
