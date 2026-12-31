
# The second EHRbase (ehrbase2.enabled=true), the CDR of tenant org-b. Without Idem there are
# no tenants, and a request goes here only when its X-OpenEhrCdr header names `ehrbase2`.
- id: ehrbase2
  name: EHRbase 2 (federation)
  baseUrl: http://ehrbase2:8080/ehrbase2/rest
  authMethod: oauth2
  oauth2:
    tokenUrl: http://keycloak:8080/auth/realms/freshehr/protocol/openid-connect/token
    clientId: hapi-svc
    clientSecret: __KC_HAPI_SVC_SECRET__
    authMethod: basic
