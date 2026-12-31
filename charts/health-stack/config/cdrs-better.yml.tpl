
# Better's CDR (better.enabled=true), that of tenant org-c.
- id: better
  name: Better CDR
  baseUrl: http://better:8080/better/rest
  authMethod: oauth2
  oauth2:
    tokenUrl: http://keycloak:8080/auth/realms/freshehr/protocol/openid-connect/token
    clientId: hapi-svc
    clientSecret: __KC_HAPI_SVC_SECRET__
    authMethod: basic
