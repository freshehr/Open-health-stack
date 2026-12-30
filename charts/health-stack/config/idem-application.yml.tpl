# Idem, the central PIX manager (idem.enabled=true). Mirrors docker/idem/application.yml.
# __DOMAIN__ comes from ingress.host; the database login comes from the Idem Secret.
# HAPI's openFHIR interceptor reports every EHR here (ITI-104), and both HAPI and
# Unio look them up (ITI-83).

spring:
  datasource:
    # EHRbase and the others share this Postgres, which allows 100 connections.
    hikari:
      maximum-pool-size: 10
      minimum-idle: 2
  security:
    oauth2:
      resourceserver:
        jwt:
          issuer-uri: https://__DOMAIN__/auth/realms/__REALM__

idem:
  # Where Unio finds it: the https port of the nginx container in the same pod.
  base-url: https://idem:8443/fhir
  security:
    # Every caller needs a token of the freshehr realm with the scope of what it
    # does: ITI-83 (look up) or ITI-104 (report).
    inbound-mode: jwt
  # An identifier of any other system is stored, but never returned.
  domains:
    - system: http://fhir.nl/fhir/NamingSystem/bsn
      name: BSN
      trusted: true
      one-per-person: true
    # interceptor.pix.patient-id-system in application.yml.tpl
    - system: http://hapi:8080/fhir/Patient
      name: HAPI Patient id
      trusted: true
    # One per CDR: <baseUrl>/openehr/ehr-id with the baseUrl of cdrs.yml.tpl,
    # which is <baseUrl>/ehr-id with the one in Unio's registry. All three must
    # agree, or Unio reports the patient as having no EHR there.
    # Only source-client-id may report EHRs of a CDR; anyone else gets a 403.
    - system: http://ehrbase:8080/ehrbase/rest/openehr/ehr-id
      name: EHRbase
      source-client-id: hapi-svc
    - system: http://ehrbase2:8080/ehrbase2/rest/openehr/ehr-id
      name: EHRbase 2
      source-client-id: hapi-svc
