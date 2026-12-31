
# Better's CDR (better.enabled=true). With Idem on, HAPI can't create EHRs in it: they belong to community 2, whose
# Idem HAPI doesn't report to, so `X-OpenEhrCdr: better` gives a 500. Keep the entry: for a
# name that isn't here, HAPI stores in the default CDR without a message.
- id: better
  name: Better CDR
  baseUrl: http://better:8080/better/rest
  authMethod: oauth2
  oauth2:
    tokenUrl: http://keycloak:8080/auth/realms/freshehr/protocol/openid-connect/token
    clientId: hapi-svc
    clientSecret: __KC_HAPI_SVC_SECRET__
    authMethod: basic
