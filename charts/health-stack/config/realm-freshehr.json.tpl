{
  "realm": "freshehr",
  "enabled": true,
  "sslRequired": "external",
  "accessTokenLifespan": 300,
  "roles": {
    "realm": [
      {
        "name": "USER",
        "description": "Access to the CDRs: EHRbase non-admin API (SECURITY_OAUTH2USERROLE), and Better through the roles below",
        "composite": true,
        "composites": {
          "realm": [
            "BETTER_ROLE_READ",
            "BETTER_ROLE_WRITE",
            "BETTER_ROLE_WRITE_EHR",
            "BETTER_ROLE_QUERY"
          ]
        }
      },
      {
        "name": "BETTER_ROLE_READ",
        "description": "Better CDR: read. Better takes off the prefix BETTER_"
      },
      {
        "name": "BETTER_ROLE_WRITE",
        "description": "Better CDR: store compositions"
      },
      {
        "name": "BETTER_ROLE_WRITE_EHR",
        "description": "Better CDR: create and change EHRs"
      },
      {
        "name": "BETTER_ROLE_QUERY",
        "description": "Better CDR: run AQL"
      },
      {
        "name": "BETTER_ROLE_TEMPLATE_ADMIN",
        "description": "Better CDR: upload templates"
      },
      {
        "name": "ADMIN",
        "description": "EHRbase /rest/admin/** access (SECURITY_OAUTH2ADMINROLE)"
      },
      {
        "name": "admin",
        "description": "openFHIR $purge access (engine checks ROLE_admin, lowercase)"
      }
    ]
  },
  "clients": [
    {
      "clientId": "api-client",
      "name": "External API callers (curl, tests)",
      "description": "client_credentials service account for host-side callers hitting nginx routes. openFHIR scopes attach as OPTIONAL scopes and are requested via scope= — see the realm-import comment in templates/keycloak.yaml.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__KC_API_CLIENT_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": true,
      "protocolMappers": [
        {
          "name": "oauth2-proxy-audience",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-audience-mapper",
          "consentRequired": false,
          "config": {
            "included.custom.audience": "oauth2-proxy",
            "access.token.claim": "true",
            "id.token.claim": "false"
          }
        },
        {
          "name": "openfhir-tenant",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-hardcoded-claim-mapper",
          "consentRequired": false,
          "config": {
            "claim.name": "tenant",
            "claim.value": "freshehr",
            "jsonType.label": "String",
            "access.token.claim": "true",
            "id.token.claim": "false",
            "userinfo.token.claim": "false"
          }
        },
        {
          "name": "realm-roles",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-usermodel-realm-role-mapper",
          "consentRequired": false,
          "config": {
            "claim.name": "realm_access.roles",
            "jsonType.label": "String",
            "multivalued": "true",
            "access.token.claim": "true",
            "id.token.claim": "false",
            "userinfo.token.claim": "false"
          }
        }
      ],
      "optionalClientScopes": [
        "opt.c",
        "opt.r",
        "opt.u",
        "opt.d",
        "fc.c",
        "fc.r",
        "fc.u",
        "fc.d",
        "conceptmap.c",
        "conceptmap.r",
        "conceptmap.u",
        "conceptmap.d",
        "openfhir.map",
        "openfhir.insights"
      ]
    },
    {
      "clientId": "hapi-svc",
      "name": "HAPI openFHIR interceptor",
      "description": "client_credentials service account the HAPI interceptor uses for the HAPI->EHRbase and HAPI->openFHIR hops. Least privilege: optional scope openfhir.map.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__KC_HAPI_SVC_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": true,
      "protocolMappers": [
        {
          "name": "oauth2-proxy-audience",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-audience-mapper",
          "consentRequired": false,
          "config": {
            "included.custom.audience": "oauth2-proxy",
            "access.token.claim": "true",
            "id.token.claim": "false"
          }
        },
        {
          "name": "openfhir-tenant",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-hardcoded-claim-mapper",
          "consentRequired": false,
          "config": {
            "claim.name": "tenant",
            "claim.value": "freshehr",
            "jsonType.label": "String",
            "access.token.claim": "true",
            "id.token.claim": "false",
            "userinfo.token.claim": "false"
          }
        },
        {
          "name": "realm-roles",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-usermodel-realm-role-mapper",
          "consentRequired": false,
          "config": {
            "claim.name": "realm_access.roles",
            "jsonType.label": "String",
            "multivalued": "true",
            "access.token.claim": "true",
            "id.token.claim": "false",
            "userinfo.token.claim": "false"
          }
        }
      ],
      "optionalClientScopes": [
        "openfhir.map"
      ]
    },
    {
      "clientId": "unio",
      "name": "Unio federation gateway",
      "description": "client_credentials service account Unio looks patients up in Idem with. ITI-83 only: it may not report EHRs. No roles, so no access to a CDR: queries go there with the caller's own token.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__KC_UNIO_CLIENT_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": false,
      "defaultClientScopes": [
        "ITI-83"
      ]
    },
    {
      "clientId": "org-a-svc",
      "name": "Organisation A",
      "description": "client_credentials service account that reports organisation A's patients to the Idem of community 1, and looks them up there.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__KC_ORG_A_SVC_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": false,
      "defaultClientScopes": [
        "ITI-83",
        "ITI-104"
      ]
    },
    {
      "clientId": "org-b-svc",
      "name": "Organisation B",
      "description": "client_credentials service account that reports organisation B's patients to the Idem of community 1, and looks them up there.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__KC_ORG_B_SVC_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": false,
      "defaultClientScopes": [
        "ITI-83",
        "ITI-104"
      ]
    },
    {
      "clientId": "org-c-svc",
      "name": "Organisation C",
      "description": "client_credentials service account that reports organisation C's patients to the Idem of community 2, and to no other.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__KC_ORG_C_SVC_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": false,
      "defaultClientScopes": [
        "ITI-83",
        "ITI-104"
      ]
    },
    {
      "clientId": "idem-1",
      "name": "Idem of community 1",
      "description": "client_credentials service account for its calls to the Idem of community 2: look a patient up, and be told of changes.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__KC_IDEM_1_CLIENT_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": false,
      "defaultClientScopes": [
        "ITI-83",
        "ITI-94"
      ]
    },
    {
      "clientId": "idem-2",
      "name": "Idem of community 2",
      "description": "client_credentials service account it tells the Idem of community 1 of changes with.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__KC_IDEM_2_CLIENT_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": false,
      "defaultClientScopes": [
        "ITI-93"
      ]
    },
    {
      "clientId": "oauth2-proxy",
      "name": "oauth2-proxy (ingress auth-url edge validator)",
      "description": "Standard-flow client oauth2-proxy authenticates as; also the audience Bearer tokens must carry.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__OAUTH2_PROXY_CLIENT_SECRET__",
      "serviceAccountsEnabled": false,
      "standardFlowEnabled": true,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": true,
      "redirectUris": [
        "https://__DOMAIN__/oauth2/callback"
      ],
      "webOrigins": [
        "https://__DOMAIN__"
      ],
      "protocolMappers": [],
      "defaultClientScopes": [
        "roles",
        "email",
        "profile"
      ]
    }
  ],
  "users": [
    {
      "username": "service-account-api-client",
      "enabled": true,
      "serviceAccountClientId": "api-client",
      "realmRoles": [
        "USER",
        "admin",
        "BETTER_ROLE_TEMPLATE_ADMIN"
      ]
    },
    {
      "username": "service-account-hapi-svc",
      "enabled": true,
      "serviceAccountClientId": "hapi-svc",
      "realmRoles": [
        "USER"
      ]
    }
  ],
  "clientScopes": [
    {
      "name": "opt.c",
      "description": "openFHIR: create operational templates (/opt)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "opt.r",
      "description": "openFHIR: read operational templates (/opt)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "opt.u",
      "description": "openFHIR: update operational templates (/opt)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "opt.d",
      "description": "openFHIR: delete operational templates (/opt)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "fc.c",
      "description": "openFHIR: create FHIR Connect mappers/contexts (/fc)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "fc.r",
      "description": "openFHIR: read FHIR Connect mappers/contexts (/fc)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "fc.u",
      "description": "openFHIR: update FHIR Connect mappers/contexts (/fc)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "fc.d",
      "description": "openFHIR: delete FHIR Connect mappers/contexts (/fc)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "conceptmap.c",
      "description": "openFHIR: create ConceptMaps (/terminology/fhir/ConceptMap)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "conceptmap.r",
      "description": "openFHIR: read ConceptMaps (/terminology/fhir/ConceptMap)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "conceptmap.u",
      "description": "openFHIR: update ConceptMaps (/terminology/fhir/ConceptMap)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "conceptmap.d",
      "description": "openFHIR: delete ConceptMaps (/terminology/fhir/ConceptMap)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "openfhir.map",
      "description": "openFHIR: run mappings ($tofhir, $toopenehr)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "openfhir.insights",
      "description": "openFHIR: mapping insights API",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "ITI-83",
      "description": "Idem: look up a patient's identifiers (IHE PIXm query)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "ITI-93",
      "description": "Idem: tell another Idem of a changed patient (IHE Mobile Patient Identity Feed)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "ITI-94",
      "description": "Idem: subscribe to changes of a patient (IHE Subscribe to Patient Updates)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "ITI-104",
      "description": "Idem: report a patient's identifiers (IHE Patient Identity Feed FHIR)",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      }
    },
    {
      "name": "roles",
      "description": "Minimal recreation of Keycloak's built-in `roles` scope (defining clientScopes suppresses the built-ins): maps realm roles into realm_access.roles. Realm-wide default so companion-registered clients keep working.",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "false",
        "display.on.consent.screen": "false"
      },
      "protocolMappers": [
        {
          "name": "realm roles",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-usermodel-realm-role-mapper",
          "consentRequired": false,
          "config": {
            "claim.name": "realm_access.roles",
            "jsonType.label": "String",
            "multivalued": "true",
            "access.token.claim": "true",
            "id.token.claim": "false",
            "userinfo.token.claim": "false"
          }
        }
      ]
    },
    {
      "name": "email",
      "description": "Minimal recreation of Keycloak's built-in `email` scope (defining clientScopes suppresses the built-ins). Needed for the oauth2-proxy browser flow, which requests scope=openid email profile.",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      },
      "protocolMappers": [
        {
          "name": "email",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-usermodel-property-mapper",
          "consentRequired": false,
          "config": {
            "user.attribute": "email",
            "claim.name": "email",
            "jsonType.label": "String",
            "access.token.claim": "true",
            "id.token.claim": "true",
            "userinfo.token.claim": "true"
          }
        },
        {
          "name": "email verified",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-usermodel-property-mapper",
          "consentRequired": false,
          "config": {
            "user.attribute": "emailVerified",
            "claim.name": "email_verified",
            "jsonType.label": "boolean",
            "access.token.claim": "true",
            "id.token.claim": "true",
            "userinfo.token.claim": "true"
          }
        }
      ]
    },
    {
      "name": "profile",
      "description": "Minimal recreation of Keycloak's built-in `profile` scope (defining clientScopes suppresses the built-ins). Needed for the oauth2-proxy browser flow, which requests scope=openid email profile.",
      "protocol": "openid-connect",
      "attributes": {
        "include.in.token.scope": "true",
        "display.on.consent.screen": "false"
      },
      "protocolMappers": [
        {
          "name": "username",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-usermodel-property-mapper",
          "consentRequired": false,
          "config": {
            "user.attribute": "username",
            "claim.name": "preferred_username",
            "jsonType.label": "String",
            "access.token.claim": "true",
            "id.token.claim": "true",
            "userinfo.token.claim": "true"
          }
        },
        {
          "name": "given name",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-usermodel-property-mapper",
          "consentRequired": false,
          "config": {
            "user.attribute": "firstName",
            "claim.name": "given_name",
            "jsonType.label": "String",
            "access.token.claim": "true",
            "id.token.claim": "true",
            "userinfo.token.claim": "true"
          }
        },
        {
          "name": "family name",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-usermodel-property-mapper",
          "consentRequired": false,
          "config": {
            "user.attribute": "lastName",
            "claim.name": "family_name",
            "jsonType.label": "String",
            "access.token.claim": "true",
            "id.token.claim": "true",
            "userinfo.token.claim": "true"
          }
        },
        {
          "name": "full name",
          "protocol": "openid-connect",
          "protocolMapper": "oidc-full-name-mapper",
          "consentRequired": false,
          "config": {
            "access.token.claim": "true",
            "id.token.claim": "true",
            "userinfo.token.claim": "true"
          }
        }
      ]
    }
  ],
  "defaultDefaultClientScopes": [
    "roles",
    "email",
    "profile"
  ]
}
